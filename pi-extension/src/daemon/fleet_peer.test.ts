import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { EventEmitter } from "node:events";
import { FleetPeer, fleetRoomIdFor, type FleetTransport } from "./fleet_peer.js";

/**
 * Fleet peer (plan/123 D1). The transport is a fake RelayClient: `connect`
 * resolves immediately, `emitMessage` injects relay envelopes, `sent`
 * records what the peer wrote back. Owner checks are injected so the
 * keyring-backed storage is never touched.
 */

// Real 32-byte Ed25519-shaped pubkeys (canonicalization validates length).
const OWNER = Buffer.alloc(32, 0x11).toString("base64");
const STRANGER = Buffer.alloc(32, 0x22).toString("base64");
// Same key, URL-safe unpadded encoding — must still match (canonicalize).
const OWNER_URLSAFE = Buffer.alloc(32, 0x11).toString("base64url");

class FakeTransport extends EventEmitter implements FleetTransport {
  sent: string[] = [];
  connectCalls = 0;
  constructor(public readonly url: string, public readonly keypair: unknown) { super(); }
  async connect(): Promise<void> { this.connectCalls++; }
  send(line: string): void { this.sent.push(line); }
  close(): void { this.emit("close"); }
  emitMessage(outer: object): void { this.emit("message", JSON.stringify(outer)); }
}

function b64(inner: object): string {
  return Buffer.from(JSON.stringify(inner)).toString("base64");
}

function lastReply(t: FakeTransport): { peer: string; inner: Record<string, unknown> } {
  const raw = JSON.parse(t.sent.at(-1) ?? "null") as { peer: string; ct: string };
  return { peer: raw.peer, inner: JSON.parse(Buffer.from(raw.ct, "base64").toString("utf8")) };
}

let transports: FakeTransport[] = [];
let log: string[] = [];

type PeerOpts = ConstructorParameters<typeof FleetPeer>[0];
function makePeer(overrides: Partial<PeerOpts> = {}): FleetPeer {
  return new FleetPeer({
    relayUrl: "ws://relay.test",
    keypair: { publicKey: new Uint8Array(32), secretKey: new Uint8Array(32) },
    handleRequest: async (req) => ({ ok: true, data: { echo: req } }),
    ownerPubkeys: async () => [OWNER],
    transportFactory: () => { const t = new FakeTransport("ws://relay.test", null); transports.push(t); return t; },
    log: (l) => log.push(l),
    reconnectBaseMs: 1,
    reconnectMaxMs: 2,
    ...overrides,
  });
}

beforeEach(() => { transports = []; log = []; });

afterEach(() => {
  /* nothing persisted — the fake transport owns no files */
});

describe("fleetRoomIdFor", () => {
  test("sanitizes hostname and prefixes with fleet-", () => {
    expect(fleetRoomIdFor("Kali")).toBe("fleet-kali");
    expect(fleetRoomIdFor("MI-BOOK.local")).toBe("fleet-mi-book.local");
    expect(fleetRoomIdFor("___")).toBe("fleet-host");
  });
});

describe("FleetPeer — auth + room", () => {
  test("joins the machine fleet room with headless/supervised meta", async () => {
    const peer = makePeer({ machineName: "kali" });
    await peer.start();
    expect(peer.roomId).toBe("fleet-kali");
    expect(transports[0]!.connectCalls).toBe(1);
    await peer.stop();
    expect(transports[0]!.sent).toHaveLength(0);
  });
  test("reconnects with capped exponential backoff after close", async () => {
    const peer = makePeer();
    await peer.start();
    const first = transports[0]!;
    first.close(); // relay drops us
    await vi.waitFor(() => expect(transports.length).toBeGreaterThanOrEqual(2));
    await peer.stop();
    expect(log.some((l) => l.startsWith("online"))).toBe(true);
  }, 10_000);
});

describe("FleetPeer — request handling", () => {
  test("owner executes, stranger forbidden, malformed errors, foreign frames ignored", async () => {
    const peer = makePeer();
    await peer.start();
    const t = transports[0]!;
    // owner → executed
    t.emitMessage({ peer: OWNER, ct: b64({ type: "fleet_request", req_id: "r1", req: { op: "list" } }) });
    await vi.waitFor(() => expect(t.sent).toHaveLength(1));
    const ok = lastReply(t);
    expect(ok.peer).toBe(OWNER);
    expect(ok.inner).toMatchObject({ type: "fleet_reply", req_id: "r1", reply: { ok: true } });

    // owner in url-safe encoding → still owner
    t.emitMessage({ peer: OWNER_URLSAFE, ct: b64({ type: "fleet_request", req_id: "r1b", req: { op: "status" } }) });
    await vi.waitFor(() => expect(t.sent).toHaveLength(2));
    expect(lastReply(t).inner).toMatchObject({ type: "fleet_reply", req_id: "r1b" });

    // stranger → forbidden
    t.emitMessage({ peer: STRANGER, ct: b64({ type: "fleet_request", req_id: "r2", req: { op: "list" } }) });
    await vi.waitFor(() => expect(t.sent).toHaveLength(3));
    expect(lastReply(t).inner).toMatchObject({ type: "fleet_error", req_id: "r2", error: expect.stringContaining("not a paired owner") });

    // malformed (no req_id) → error, nothing executed
    t.emitMessage({ peer: OWNER, ct: b64({ type: "fleet_request", req_id: "", req: { op: "list" } }) });
    await vi.waitFor(() => expect(t.sent).toHaveLength(4));
    expect(lastReply(t).inner).toMatchObject({ type: "fleet_error", error: "malformed fleet_request" });

    // non-fleet frames are ignored silently
    t.emitMessage({ peer: OWNER, ct: b64({ type: "ping" }) });
    t.emitMessage({ bogus: true });
    await new Promise((r) => setTimeout(r, 20));
    expect(t.sent).toHaveLength(4);

    await peer.stop();
  });
});
