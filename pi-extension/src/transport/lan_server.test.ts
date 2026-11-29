import { describe, expect, test, afterEach } from "vitest";
import WebSocket from "ws";
import { LanServer } from "./lan_server.js";
import { RelayClient, RoomAlreadyOpenError } from "./relay_client.js";
import { generateEd25519Keypair, type Ed25519Keypair } from "../pairing/crypto.js";

const b64 = (b: Uint8Array): string => Buffer.from(b).toString("base64");

interface Setup {
  server: LanServer;
  url: string;
  selfKeypair: Ed25519Keypair;
}

async function startSetup(): Promise<Setup> {
  const server = new LanServer();
  const port = await server.start(0, "127.0.0.1");
  const selfKeypair = generateEd25519Keypair();
  server.setSelfRoom({
    pubkey: b64(selfKeypair.publicKey),
    roomId: "room-self",
    name: "pi-test",
    cwd: "/tmp",
    startedAt: Date.now(),
  });
  return { server, url: `ws://127.0.0.1:${port}`, selfKeypair };
}

/** Collect "message" lines from a connected client into an array. */
function collect(client: RelayClient): string[] {
  const lines: string[] = [];
  client.on("message", (line: string) => lines.push(line));
  return lines;
}

const cleanup: Array<() => void> = [];
afterEach(() => {
  while (cleanup.length) cleanup.pop()?.();
});

function track(client: RelayClient): RelayClient {
  cleanup.push(() => client.close());
  return client;
}

// plan/15: the LanServer is a wire-protocol mirror of the remote relay, so
// these tests drive it with the REAL RelayClient — no mocks. Whatever passes
// here is exactly what a same-LAN app or PC experiences.
describe("LanServer (plan/15 direct transport)", () => {
  test("two clients exchange envelopes peer-to-peer", async () => {
    const { server, url } = await startSetup();
    const kpA = generateEd25519Keypair();
    const kpB = generateEd25519Keypair();
    const a = track(new RelayClient(url, kpA));
    const b = track(new RelayClient(url, kpB));
    await a.connect({ roomId: "room-a" });
    await b.connect({ roomId: "room-b" });
    const bLines = collect(b);

    const peerB = b64(kpB.publicKey);
    const ct = Buffer.from(JSON.stringify({ type: "ping" })).toString("base64");
    a.send(JSON.stringify({ peer: peerB, ct }));

    await new Promise((r) => setTimeout(r, 100));
    // B legitimately also receives control frames (room_announced /
    // peer_online) around connect — assert on the envelope traffic only.
    const envelopes = bLines
      .map((l) => JSON.parse(l) as { peer?: string; ct?: string })
      .filter((f) => typeof f.ct === "string");
    expect(envelopes.length).toBe(1);
    const outer = envelopes[0] as { peer: string; ct: string };
    // Wire envelope semantics: {peer, ct} where peer is the DESTINATION
    // (routing key), mirroring the relay.
    expect(outer.peer).toBe(peerB);
    expect(Buffer.from(outer.ct, "base64").toString()).toBe(
      JSON.stringify({ type: "ping" }),
    );
    server.stop();
  });

  test("envelopes addressed to the self room re-enter as message events", async () => {
    const { server, url, selfKeypair } = await startSetup();
    const kpA = generateEd25519Keypair();
    const a = track(new RelayClient(url, kpA));
    await a.connect({ roomId: "room-a" });

    const serverLines: string[] = [];
    server.on("message", (line: string) => serverLines.push(line));

    const ct = Buffer.from(JSON.stringify({ type: "pair_request" })).toString("base64");
    a.send(JSON.stringify({ peer: b64(selfKeypair.publicKey), ct }));

    await new Promise((r) => setTimeout(r, 100));
    expect(serverLines.length).toBe(1);
    const outer = JSON.parse(serverLines[0]) as { peer: string; ct: string };
    expect(outer.peer).toBe(b64(selfKeypair.publicKey));
    server.stop();
  });

  test("reports an authenticated client disconnect to the local room", async () => {
    const { server, url } = await startSetup();
    cleanup.push(() => server.stop());
    const key = generateEd25519Keypair();
    const client = track(new RelayClient(url, key));
    await client.connect();
    const offline = new Promise<unknown>((resolve) => {
      server.once("message", (line: string) => resolve(JSON.parse(line)));
    });
    client.close();
    await expect(offline).resolves.toMatchObject({ type: "peer_offline", peer: b64(key.publicKey) });
  });

  test("rejects a bad auth signature with invalid_sig", async () => {
    const { server, url } = await startSetup();
    const got: Array<{ type?: string; code?: string }> = [];
    const closed = new Promise<void>((resolve) => {
      const ws = new WebSocket(url);
      ws.on("message", (raw) => {
        const frame = JSON.parse(String(raw)) as { type?: string; code?: string };
        got.push(frame);
        if (frame.type === "challenge") {
          ws.send(JSON.stringify({ type: "auth", sig: Buffer.alloc(64, 7).toString("base64") }));
        }
      });
      ws.on("close", () => resolve());
      ws.on("open", () => {
        ws.send(JSON.stringify({
          type: "hello",
          pubkey: b64(generateEd25519Keypair().publicKey),
          room_id: "room-x",
        }));
      });
    });
    await closed;
    expect(got.some((f) => f.type === "error" && f.code === "invalid_sig")).toBe(true);
    server.stop();
  });

  test("rejects a duplicate (pubkey, room) with room_already_open", async () => {
    const { server, url } = await startSetup();
    const kp = generateEd25519Keypair();
    const first = track(new RelayClient(url, kp));
    await first.connect({ roomId: "room-dup" });
    const second = track(new RelayClient(url, kp));
    await expect(second.connect({ roomId: "room-dup" })).rejects.toBeInstanceOf(
      RoomAlreadyOpenError,
    );
    server.stop();
  });

  test("answers presence_check and rooms_check from local state", async () => {
    const { server, url, selfKeypair } = await startSetup();
    const kpA = generateEd25519Keypair();
    const a = track(new RelayClient(url, kpA));
    await a.connect({ roomId: "room-a" });
    const lines = collect(a);
    const selfPeer = b64(selfKeypair.publicKey);

    a.send(JSON.stringify({ type: "presence_check", peers: [selfPeer] }));
    a.send(JSON.stringify({ type: "rooms_check" }));

    await new Promise((r) => setTimeout(r, 100));
    const presence = lines
      .map((l) => JSON.parse(l) as { type?: string; states?: Array<{ peer: string; online: boolean; lan_addr?: string }> })
      .find((f) => f.type === "presence");
    expect(presence?.states?.[0]).toMatchObject({ peer: selfPeer, online: true });
    expect(presence?.states?.[0]?.lan_addr).toContain(":");

    const rooms = lines
      .map((l) => JSON.parse(l) as { type?: string; rooms?: Array<{ room_id: string }> })
      .find((f) => f.type === "rooms");
    expect(rooms?.rooms?.map((r) => r.room_id)).toContain("room-self");
    expect(rooms?.rooms?.map((r) => r.room_id)).toContain("room-a");
    server.stop();
  });

  test("advertisedAddr carries a port", async () => {
    const { server } = await startSetup();
    const addr = server.advertisedAddr();
    expect(addr).toMatch(/:\d+$/);
    server.stop();
    expect(server.advertisedAddr()).toBeNull();
  });
});
