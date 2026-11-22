import { describe, expect, test, vi, afterEach } from "vitest";
import WebSocket from "ws";
import { LanServer } from "./lan_server.js";
import { RelayClient } from "./relay_client.js";
import { LanAddrRegistry, LanMeshDial, LanMeshRouter } from "./lan_mesh_dial.js";
import { PiForwardClient } from "./pi_forward_client.js";
import { generateEd25519Keypair, ed25519Sign, type Ed25519Keypair } from "../pairing/crypto.js";
import type { Envelope } from "../session/envelope.js";

const b64 = (b: Uint8Array): string => Buffer.from(b).toString("base64");

const cleanup: Array<() => void> = [];
afterEach(() => {
  while (cleanup.length) cleanup.pop()?.();
});

function track(client: RelayClient): RelayClient {
  cleanup.push(() => client.close());
  return client;
}

function trackWs(ws: WebSocket): WebSocket {
  cleanup.push(() => { try { ws.close(); } catch { /* gone */ } });
  return ws;
}

async function waitFor(cond: () => boolean, ms = 3000, what = "condition"): Promise<void> {
  const start = Date.now();
  while (!cond()) {
    if (Date.now() - start > ms) throw new Error(`waitFor timeout: ${what}`);
    await new Promise((r) => setTimeout(r, 25));
  }
}

/** Collect "message" lines from a relay-side client. */
function collect(client: RelayClient): string[] {
  const lines: string[] = [];
  client.on("message", (line: string) => lines.push(line));
  return lines;
}

/**
 * Raw wire handshake against a LanServer — the same 3-step the LanServer
 * mirror expects (hello → challenge → auth over the RAW nonce bytes).
 */
async function rawJoin(url: string, kp: Ed25519Keypair, lanAddr?: string): Promise<WebSocket> {
  const ws = new WebSocket(url);
  await new Promise<void>((res, rej) => {
    ws.once("open", () => res());
    ws.once("error", (e) => rej(e));
  });
  const hello: Record<string, unknown> = { type: "hello", pubkey: b64(kp.publicKey) };
  if (lanAddr) hello.lan_addr = lanAddr;
  ws.send(JSON.stringify(hello));
  const challengeLine = await new Promise<string>((res) =>
    ws.once("message", (m) => res(Buffer.isBuffer(m) ? m.toString() : String(m))),
  );
  const { nonce } = JSON.parse(challengeLine) as { nonce: string };
  const nonceBytes = new Uint8Array(Buffer.from(nonce, "base64"));
  ws.send(JSON.stringify({ type: "auth", sig: b64(ed25519Sign(kp.secretKey, nonceBytes)) }));
  await new Promise<string>((res) => ws.once("message", (m) => res(String(m))));
  return ws;
}

function makeEnvelope(from: string): Envelope {
  return { from, to: "pi-dest", id: `id-${Math.random().toString(36).slice(2)}`, re: null, body: { kind: "test" } };
}

function parseEnvelopeIn(line: string): { from_pc?: string; envelope?: Envelope } {
  return JSON.parse(line) as { from_pc?: string; envelope?: Envelope };
}

describe("LanAddrRegistry (plan/72)", () => {
  test("parses peer_online and presence snapshots, subscribes, detaches", () => {
    // Minimal real-behavior relay: listener set + recorded sendControl.
    const listeners = new Set<(line: string) => void>();
    const sendControl = vi.fn();
    const relay = {
      on: (_: string, l: (line: string) => void) => listeners.add(l),
      off: (_: string, l: (line: string) => void) => listeners.delete(l),
      sendControl,
    } as unknown as RelayClient;
    const feed = (line: string): void => {
      for (const l of [...listeners]) l(line);
    };
    const registry = new LanAddrRegistry(relay);

    registry.setSiblings(["PC-X", "PC-Y"]);
    expect(sendControl).toHaveBeenCalledWith({ type: "subscribe_presence", peers: ["PC-X", "PC-Y"] });
    expect(listeners.size).toBe(1);

    feed(JSON.stringify({ type: "peer_online", peer: "PC-X", lan_addr: "192.168.1.5:47500" }));
    feed(JSON.stringify({
      type: "presence",
      states: [{ peer: "PC-Y", online: true, lan_addr: "192.168.1.6:47500" }],
    }));
    feed("not json at all");
    expect(registry.addrFor("PC-X")).toBe("192.168.1.5:47500");
    expect(registry.addrFor("PC-Y")).toBe("192.168.1.6:47500");
    expect(registry.addrFor("PC-Z")).toBeNull();

    registry.detach();
    expect(listeners.size).toBe(0);
    // Detached feeds no longer mutate state.
    feed(JSON.stringify({ type: "peer_online", peer: "PC-X", lan_addr: "9.9.9.9:1" }));
    expect(registry.addrFor("PC-X")).toBe("192.168.1.5:47500");
    registry.setSiblings([]);
    expect(sendControl).toHaveBeenCalledTimes(1); // no re-subscribe after detach
  });
});

describe("LAN direct dial end-to-end (real LanServer + RelayClient)", () => {
  test("cold trySend falls back to relay, warm dial then carries direct traffic", async () => {
    // target = sibling B's own LanServer (the thing we dial directly).
    const kpB = generateEd25519Keypair();
    const target = new LanServer();
    const port = await target.start(0, "127.0.0.1");
    target.setSelfRoom({ pubkey: b64(kpB.publicKey), roomId: "room-b", name: "pi-b", cwd: "/tmp", startedAt: Date.now() });
    cleanup.push(() => target.stop());
    const targetAddr = `127.0.0.1:${port}`;
    const targetLines: string[] = [];
    target.on("message", (line: string) => targetLines.push(line));

    // relay stand-in M hosts our client A + a raw announcer claiming B's
    // lan_addr (exactly the peer_online frame a real relay pushes).
    const relayNode = new LanServer();
    const rPort = await relayNode.start(0, "127.0.0.1");
    cleanup.push(() => relayNode.stop());

    const kpA = generateEd25519Keypair();
    const pcA = b64(kpA.publicKey);
    const peerB = b64(kpB.publicKey);
    const a = track(new RelayClient(`ws://127.0.0.1:${rPort}`, kpA));
    await a.connect({ roomId: "room-a" });
    // Attach BEFORE the announcer joins, and subscribe exactly like the
    // bridge does — peer_online about a new conn only reaches conns that
    // subscribed to that peer (relay presence fan-out semantics).
    const registry = new LanAddrRegistry(a);
    registry.setSiblings([peerB]);
    trackWs(await rawJoin(`ws://127.0.0.1:${rPort}`, kpB, targetAddr));
    const router = new LanMeshRouter(kpA, (pc) => registry.addrFor(pc));
    cleanup.push(() => registry.detach());
    cleanup.push(() => router.detach());
    const piForward = new PiForwardClient(a, router);
    cleanup.push(() => piForward.detach());

    // Registry learns B's endpoint from the broadcast peer_online.
    await waitFor(() => registry.addrFor(peerB) === targetAddr, 3000, "registry learns lan_addr");

    // 1) Cold: no socket yet → relay fallback, and the async warm-up dial
    //    starts. (The fallback frame rides M toward whoever holds B's
    //    pubkey there — not asserted here.)
    piForward.sendEnvelopeToPi(peerB, makeEnvelope("cold"));
    // 2) Probe with trySend until the warm dial lands — the first true
    //    invocation itself delivers over the direct socket.
    const warm = makeEnvelope("warm");
    await waitFor(
      () => router.trySend(peerB, JSON.stringify({ type: "pi_envelope", to_pc: peerB, envelope: warm })),
      3000,
      "warm direct delivery on target",
    );
    await waitFor(
      () => targetLines.some((l) => parseEnvelopeIn(l).envelope?.from === "warm"),
      1000,
      "frame surfaced on target",
    );
    // Direct frames re-enter B as pi_envelope_in with A as from_pc.
    const got = targetLines
      .map(parseEnvelopeIn)
      .filter((f) => f.envelope?.from === "warm")[0] as { from_pc: string; envelope: Envelope };
    expect(got.from_pc).toBe(pcA);
    expect(got.envelope.body).toEqual({ kind: "test" });

    // 3) Hot socket: trySend delivers synchronously and returns true.
    expect(router.trySend(peerB, JSON.stringify({ type: "pi_envelope", to_pc: peerB, envelope: makeEnvelope("hot") }))).toBe(true);
    await waitFor(
      () => targetLines.some((l) => parseEnvelopeIn(l).envelope?.from === "hot"),
      3000,
      "hot direct delivery",
    );
  });

  test("unknown lan_addr falls back to relay and the LanServer transits to the destination", async () => {
    // M hosts A and C; C's lan_addr is unknown → A must fall back and M
    // transits the converted frame to C (3-sibling transit semantics).
    const relayNode = new LanServer();
    const rPort = await relayNode.start(0, "127.0.0.1");
    cleanup.push(() => relayNode.stop());

    const kpA = generateEd25519Keypair();
    const kpC = generateEd25519Keypair();
    const peerC = b64(kpC.publicKey);
    const a = track(new RelayClient(`ws://127.0.0.1:${rPort}`, kpA));
    await a.connect({ roomId: "room-a" });
    const c = track(new RelayClient(`ws://127.0.0.1:${rPort}`, kpC));
    await c.connect({ roomId: "room-c" });
    const cLines = collect(c);

    const registry = new LanAddrRegistry(a);
    const router = new LanMeshRouter(kpA, (pc) => registry.addrFor(pc));
    cleanup.push(() => registry.detach());
    cleanup.push(() => router.detach());
    const piForward = new PiForwardClient(a, router);
    cleanup.push(() => piForward.detach());

    // No peer_online with a lan_addr for C ever arrives → registry empty.
    await new Promise((r) => setTimeout(r, 150));
    expect(registry.addrFor(peerC)).toBeNull();

    const env = makeEnvelope("transit");
    piForward.sendEnvelopeToPi(peerC, env);
    await waitFor(
      () => cLines.some((l) => parseEnvelopeIn(l).envelope?.from === "transit"),
      3000,
      "transit delivery at C",
    );
    const got = cLines.map(parseEnvelopeIn).filter((f) => f.envelope?.from === "transit")[0] as { from_pc: string; envelope: Envelope };
    expect(got.from_pc).toBe(b64(kpA.publicKey));
    expect(got.envelope).toEqual(env);
  });

  test("pi_envelope addressed to the LanServer self re-enters as a message event", async () => {
    const kpSelf = generateEd25519Keypair();
    const server = new LanServer();
    const port = await server.start(0, "127.0.0.1");
    server.setSelfRoom({ pubkey: b64(kpSelf.publicKey), roomId: "room-self", name: "pi-self", cwd: "/tmp", startedAt: Date.now() });
    cleanup.push(() => server.stop());

    const selfLines: string[] = [];
    server.on("message", (line: string) => selfLines.push(line));

    const kpA = generateEd25519Keypair();
    const a = track(new RelayClient(`ws://127.0.0.1:${port}`, kpA));
    await a.connect({ roomId: "room-a" });

    const env = makeEnvelope("inbound");
    a.send(JSON.stringify({ type: "pi_envelope", to_pc: b64(kpSelf.publicKey), envelope: env }));
    await waitFor(
      () => selfLines.some((l) => parseEnvelopeIn(l).envelope?.from === "inbound"),
      3000,
      "self-addressed pi_envelope",
    );
    const got = selfLines.map(parseEnvelopeIn).filter((f) => f.envelope?.from === "inbound")[0] as { from_pc: string; envelope: Envelope };
    expect(got.from_pc).toBe(b64(kpA.publicKey));

    // Malformed frames are ignored, not fatal.
    const before = selfLines.length;
    a.send(JSON.stringify({ type: "pi_envelope" }));
    a.send("{not json");
    await new Promise((r) => setTimeout(r, 120));
    expect(selfLines.length).toBe(before);
  });

  test("dead endpoint: dial failure cools down and detach stops all mesh activity", async () => {
    const kpA = generateEd25519Keypair();
    // Port 1 on loopback is closed in test environments.
    let calls = 0;
    const router = new LanMeshRouter(kpA, () => {
      calls++;
      return "127.0.0.1:1";
    });

    expect(router.trySend("PC-X", "line-1")).toBe(false);
    await waitFor(() => calls === 1, 1000, "first warm dials");
    // Within the cooldown / pending dial window: no re-dial storm.
    for (let i = 0; i < 5; i++) expect(router.trySend("PC-X", `line-${i}`)).toBe(false);
    expect(calls).toBe(1);

    router.detach();
    expect(router.trySend("PC-X", "after-detach")).toBe(false);
  });
});

describe("PiForwardClient direct mesh (plan/72)", () => {
  function fakeRelay() {
    return { send: vi.fn(), on: vi.fn(), off: vi.fn() } as unknown as RelayClient;
  }

  test("direct socket wins, fallback hits the relay, acceptLine parses inbound", () => {
    const relay = fakeRelay();
    const trySend = vi.fn(() => true);
    const onLine = vi.fn();
    const offLine = vi.fn();
    const direct = { trySend, onLine, offLine };
    const piForward = new PiForwardClient(relay, direct);

    const env = makeEnvelope("pc-src");
    piForward.sendEnvelopeToPi("PC-DST", env);
    expect(trySend).toHaveBeenCalledWith("PC-DST", JSON.stringify({ type: "pi_envelope", to_pc: "PC-DST", envelope: env }));
    expect(relay.send).not.toHaveBeenCalled();

    trySend.mockReturnValue(false);
    piForward.sendEnvelopeToPi("PC-DST", env);
    expect(relay.send).toHaveBeenCalledTimes(1);
    expect((relay.send as ReturnType<typeof vi.fn>).mock.calls[0][0]).toBe(
      JSON.stringify({ type: "pi_envelope", to_pc: "PC-DST", envelope: env }),
    );

    // Direct inbound lines parse like relay lines.
    const seen: Array<[Envelope, string]> = [];
    piForward.on("envelope", (e, fromPc) => seen.push([e, fromPc]));
    piForward.acceptLine(JSON.stringify({ type: "pi_envelope_in", from_pc: "PC-SRC", envelope: env }));
    expect(seen).toEqual([[env, "PC-SRC"]]);

    piForward.detach();
    expect(relay.off).toHaveBeenCalledTimes(1);
    expect(offLine).toHaveBeenCalledTimes(1);
    piForward.acceptLine(JSON.stringify({ type: "pi_envelope_in", from_pc: "LATE", envelope: env }));
    expect(seen.length).toBe(1); // detached → ignored
  });

  test("no direct mesh configured → behaves exactly as before", () => {
    const relay = fakeRelay();
    const piForward = new PiForwardClient(relay);
    const env = makeEnvelope("legacy");
    piForward.sendEnvelopeToPi("PC-DST", env);
    expect(relay.send).toHaveBeenCalledTimes(1);
    piForward.detach();
    expect(relay.off).toHaveBeenCalledTimes(1);
  });
});
