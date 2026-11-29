/**
 * plan/90 — broker outbound backpressure.
 *
 * Unit layer: a real Broker over a real net.Server whose connections are
 * controlled FakeSockets, so write() return values, writableLength, drain,
 * error and close are scriptable and every listener/timer is countable.
 *
 * Causal layer: a REAL UDS broker with a real paused reader — write()
 * returns false, the drain never comes, and the 10 s watchdog closes only
 * the stalling connection while a healthy second peer keeps receiving.
 */
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { EventEmitter } from "node:events";
import { createConnection, createServer, type Server, type Socket } from "node:net";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Broker } from "./broker.js";
import { envelope, parse, serialize } from "./envelope.js";

const CAP_BYTES = 4 * 1024 * 1024;
const DRAIN_TIMEOUT_MS = 10_000;
/** 2 MiB — far beyond any UDS kernel buffer, so a paused reader guarantees
 *  write() returns false and the drain never fires. */
const BIG = "x".repeat(2 * 1024 * 1024);

// ── controlled socket ─────────────────────────────────────────────────────

class FakeSocket extends EventEmitter {
  destroyed = false;
  writableLength = 0;
  writeResult = true;
  writeError: Error | null = null;
  readonly written: string[] = [];

  setEncoding(): void { /* framing here is string-level */ }

  write(data: string): boolean {
    if (this.writeError) throw this.writeError;
    this.written.push(data);
    return this.writeResult;
  }

  destroy(): this {
    this.destroyed = true;
    this.emit("close");
    return this;
  }
}

interface Frame { kind: string; status?: string; target?: string; name?: string }

function framesOf(sock: FakeSocket): Frame[] {
  return sock.written.map((frame) => {
    const parsed = JSON.parse(frame) as Record<string, unknown>;
    const body = parsed.body as Record<string, unknown> | undefined;
    if (body && typeof body === "object" && typeof body.type === "string") {
      return {
        kind: body.type,
        status: body.status as string | undefined,
        target: body.target as string | undefined,
        name: body.name as string | undefined,
      };
    }
    return { kind: String(parsed.type ?? "?") };
  });
}

const frames = (sock: FakeSocket, kind: string): Frame[] =>
  framesOf(sock).filter((f) => f.kind === kind);

function makeBroker(auditPath?: string): { broker: Broker; server: Server } {
  const server = createServer();
  const broker = new Broker(auditPath ? { server, auditPath } : { server });
  return { broker, server };
}

function connectFake(server: Server): FakeSocket {
  const sock = new FakeSocket();
  server.emit("connection", sock as unknown as Socket);
  return sock;
}

function sendLine(sock: FakeSocket, line: string): void {
  sock.emit("data", line + "\n");
}

function register(
  sock: FakeSocket,
  name: string,
  opts?: { takeover?: boolean; cwd?: string },
): void {
  const req: Record<string, unknown> = { type: "register", name };
  if (opts?.cwd !== undefined) req.cwd = opts.cwd;
  if (opts?.takeover) req.takeover = true;
  sendLine(sock, JSON.stringify(req));
}

/** The broker-assigned ADDRESS of a registered fake peer (differs from the
 *  name once a cwd is in play — routing keys on the address). */
function addrOf(sock: FakeSocket): string | undefined {
  const ack = sock.written.find((f) => f.startsWith('{"type":"register_ack"'));
  if (!ack) return undefined;
  return (JSON.parse(ack) as { address_assigned?: string }).address_assigned;
}

function msg(from: FakeSocket, to: string, payload: Record<string, unknown> = { type: "msg", text: "hi" }): void {
  sendLine(from, serialize(envelope(fromAddr(from), to, payload)));
}

function fromAddr(sock: FakeSocket): string {
  // legacy (no cwd) registration: address == name; not yet registered → placeholder
  return nameOf(sock) ?? "pending";
}

function nameOf(sock: FakeSocket): string | undefined {
  const ack = sock.written.find((f) => f.startsWith("{\"type\":\"register_ack\""));
  if (!ack) return undefined;
  return (JSON.parse(ack) as { name_assigned?: string }).name_assigned;
}

interface Pair { broker: Broker; server: Server; fast: FakeSocket; slow: FakeSocket }

function setupPair(auditPath?: string): Pair {
  const { broker, server } = makeBroker(auditPath);
  const fast = connectFake(server);
  const slow = connectFake(server);
  register(fast, "fast");
  register(slow, "slow");
  return { broker, server, fast, slow };
}

/** Arm the slow socket's drain gate: write() returns false and one frame is
 *  routed into it (that frame IS admitted — admission is on transport). */
function gateSlow(p: Pair): void {
  p.slow.writeResult = false;
  msg(p.fast, "slow");
}

const tick = (): Promise<void> => new Promise((r) => setImmediate(r));

// ── unit layer (controlled sockets) ───────────────────────────────────────

describe("broker outbound admission (plan/90, controlled sockets)", () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  test("write(false) admits the frame and arms exactly ONE drain waiter + timer; blocked writes are refused, not queued", async () => {
    const p = setupPair();
    gateSlow(p);
    await tick();

    // frame accepted (admission on transport), ACK received to the sender
    expect(frames(p.slow, "msg")).toHaveLength(1);
    const acks = frames(p.fast, "ack");
    expect(acks).toHaveLength(1);
    expect(acks[0]!.status).toBe("received");
    expect(acks[0]!.target).toBe("slow");

    // one waiter + one timer; listeners bounded (lifecycle 1 + watcher 1)
    expect(p.slow.listenerCount("drain")).toBe(1);
    expect(p.slow.listenerCount("error")).toBe(2);
    expect(p.slow.listenerCount("close")).toBe(2);
    expect(vi.getTimerCount()).toBe(1);

    // a second frame to the gated socket: no write, no queue, no timer pile-up, no ACK
    msg(p.fast, "slow");
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(1);
    expect(frames(p.fast, "ack")).toHaveLength(1);
    expect(vi.getTimerCount()).toBe(1);
    expect(p.slow.listenerCount("drain")).toBe(1);
  });

  test("drain settles the gate: listeners/timer cleared, accepted frame never re-sent, next write admitted", async () => {
    const p = setupPair();
    gateSlow(p);
    msg(p.fast, "slow"); // refused while gated
    p.slow.emit("drain");
    await tick();

    expect(p.slow.listenerCount("drain")).toBe(0);
    expect(p.slow.listenerCount("error")).toBe(1);
    expect(p.slow.listenerCount("close")).toBe(1);
    expect(vi.getTimerCount()).toBe(0);
    // no re-send: exactly the accepted frame; the refused one never appears
    expect(frames(p.slow, "msg")).toHaveLength(1);

    msg(p.fast, "slow");
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(2);
    expect(frames(p.fast, "ack")).toHaveLength(2);
  });

  test("over-cap (checked BEFORE write) closes only that connection; removal is identity-safe", async () => {
    const p = setupPair();
    msg(p.fast, "slow"); // delivered normally
    await tick();
    p.slow.writableLength = CAP_BYTES + 1;

    msg(p.fast, "slow");
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(1); // nothing written
    expect(frames(p.fast, "ack")).toHaveLength(1); // no ACK for a non-admitted frame
    expect(p.slow.destroyed).toBe(true);
    expect(p.broker.peerNames()).not.toContain("slow");
    expect(p.broker.peerNames()).toContain("fast");
    expect(p.fast.destroyed).toBe(false);
    expect(frames(p.fast, "peer_left")).toHaveLength(1);
  });

  test("10 s drain timeout destroys only the stalling socket and cleans all gate state", async () => {
    const p = setupPair();
    gateSlow(p);
    await vi.advanceTimersByTimeAsync(DRAIN_TIMEOUT_MS - 1);
    expect(p.slow.destroyed).toBe(false);

    await vi.advanceTimersByTimeAsync(1);
    await tick();
    expect(p.slow.destroyed).toBe(true);
    expect(p.fast.destroyed).toBe(false);
    expect(p.slow.listenerCount("drain")).toBe(0);
    expect(p.slow.listenerCount("error")).toBe(1);
    expect(p.slow.listenerCount("close")).toBe(1);
    expect(vi.getTimerCount()).toBe(0);
    expect(p.broker.peerNames()).not.toContain("slow");
    expect(p.broker.peerNames()).toContain("fast");
    expect(frames(p.fast, "peer_left")).toHaveLength(1);
  });

  test("socket close during drain settles the gate (no leak); roster updated identity-safely", async () => {
    const p = setupPair();
    gateSlow(p);
    p.slow.emit("close");
    await tick();
    expect(vi.getTimerCount()).toBe(0);
    expect(p.slow.listenerCount("drain")).toBe(0);
    expect(p.broker.peerNames()).not.toContain("slow");

    // fanout after removal reaches only the healthy peer (fast also holds
    // slow's own earlier join broadcast — count only third's)
    const third = connectFake(p.server);
    register(third, "third");
    await tick();
    expect(frames(p.fast, "peer_joined").filter((f) => f.name === "third")).toHaveLength(1);
    expect(frames(p.slow, "peer_joined")).toHaveLength(0);
  });

  test("replacement takeover: the evicted connection's watchdog never touches its replacement", async () => {
    const p = setupPair();
    const dup1 = connectFake(p.server);
    register(dup1, "dup", { cwd: "/w" });
    const dupAddr = addrOf(dup1);
    expect(dupAddr).toBeTruthy();
    dup1.writeResult = false;
    msg(p.fast, dupAddr!); // frame admitted, gate armed
    await tick();
    expect(vi.getTimerCount()).toBe(1);

    const dup2 = connectFake(p.server);
    register(dup2, "dup", { cwd: "/w", takeover: true });
    await tick();

    expect(dup1.destroyed).toBe(true);
    expect(vi.getTimerCount()).toBe(0); // watchdog settled with the old conn
    expect(frames(dup2, "register_ack")).toHaveLength(1);
    expect(p.broker.peerNames()).toContain(dupAddr!);

    // late events from the evicted connection must not disturb the replacement
    dup1.emit("drain");
    dup1.emit("close");
    await tick();
    expect(dup2.destroyed).toBe(false);
    expect(p.broker.peerNames()).toContain(dupAddr!);
    expect(frames(dup2, "register_ack")).toHaveLength(1);
  });

  test("broker shutdown leaves no drain timer or watcher listeners behind", async () => {
    const p = setupPair();
    gateSlow(p);
    await p.broker.close();
    expect(vi.getTimerCount()).toBe(0);
    for (const sock of [p.fast, p.slow]) {
      expect(sock.listenerCount("drain")).toBe(0);
      expect(sock.destroyed).toBe(true);
    }
  });

  test("writableLength exactly AT the cap is still admitted (cap is a > check before write)", async () => {
    const p = setupPair();
    p.slow.writableLength = CAP_BYTES;
    msg(p.fast, "slow");
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(1);

    p.slow.writableLength = CAP_BYTES + 1;
    msg(p.fast, "slow");
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(1); // refused
    expect(p.slow.destroyed).toBe(true);
  });

  test("write() throwing is delivery-unknown: silent, no ACK, peer not falsely denied or dropped", async () => {
    const p = setupPair();
    p.slow.writeError = new Error("boom");
    msg(p.fast, "slow");
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(0);
    expect(frames(p.fast, "ack")).toHaveLength(0);
    expect(p.broker.peerNames()).toContain("slow");
  });

  test("site 2 — register_ack on an over-cap candidate is refused; the candidate is dropped, roster unchanged", async () => {
    const p = setupPair();
    const cand = connectFake(p.server);
    cand.writableLength = CAP_BYTES + 1;
    register(cand, "cand");
    await tick();
    expect(frames(cand, "register_ack")).toHaveLength(0);
    expect(cand.destroyed).toBe(true);
    expect(p.broker.peerNames()).not.toContain("cand");
  });

  test("site 3 — observer probe reply arms the gate; a follow-up register_ack is refused (blocked), not queued", async () => {
    const p = setupPair();
    const probe = connectFake(p.server);
    probe.writeResult = false;
    sendLine(probe, JSON.stringify({ type: "list_peers" }));
    await tick();
    expect(frames(probe, "list_peers_reply")).toHaveLength(1);
    expect(vi.getTimerCount()).toBe(1);

    register(probe, "observer");
    await tick();
    expect(frames(probe, "register_ack")).toHaveLength(0);
    expect(p.broker.peerNames()).toContain("observer");
    expect(vi.getTimerCount()).toBe(1); // still ONE timer, no pile-up
  });

  test("site 5 — ACK-to-sender is refused when the sender's socket is gated", async () => {
    const p = setupPair();
    p.fast.writeResult = false; // sender stalls
    msg(p.slow, "fast"); // delivery to fast admitted under pressure (write false)
    await tick();
    expect(frames(p.fast, "msg")).toHaveLength(1);
    expect(frames(p.slow, "ack")).toHaveLength(1); // ACK to healthy sender slow

    msg(p.fast, "slow"); // delivery to slow OK, ACK to gated sender fast refused
    await tick();
    expect(frames(p.slow, "msg")).toHaveLength(1);
    expect(frames(p.fast, "ack")).toHaveLength(0);
  });

  test("site 6 — broker list_peers reply is refused for a gated requester", async () => {
    const p = setupPair();
    gateSlow(p);
    sendLine(p.slow, serialize(envelope("slow", "broker", { type: "list_peers" })));
    await tick();
    expect(frames(p.slow, "list_peers_reply")).toHaveLength(0);
    expect(frames(p.slow, "msg")).toHaveLength(1); // only the admitted frame
  });

  test("site 7 — peer_joined fanout refuses the gated peer, delivers the healthy one", async () => {
    const p = setupPair();
    gateSlow(p);
    const third = connectFake(p.server);
    register(third, "third");
    await tick();
    expect(frames(p.fast, "peer_joined").filter((f) => f.name === "third")).toHaveLength(1);
    expect(frames(p.slow, "peer_joined")).toHaveLength(0);
    expect(frames(p.slow, "msg")).toHaveLength(1);
  });

  test("site 1 — injectFromRemote: received / unknown under pressure / unknown on write error / denied on real absence", async () => {
    const dir = await mkdtemp(join(tmpdir(), "plan90-audit-"));
    try {
      const auditPath = join(dir, "audit.jsonl");
      const p = setupPair(auditPath);

      expect(p.broker.injectFromRemote(envelope("pcA:src", "fast", { type: "msg", text: "hi" }))).toBe("received");

      gateSlow(p);
      expect(p.broker.injectFromRemote(envelope("pcA:src", "slow", { type: "msg", text: "hi" }))).toBe("unknown");

      const third = connectFake(p.server);
      register(third, "third");
      third.writeError = new Error("boom");
      expect(p.broker.injectFromRemote(envelope("pcA:src", "third", { type: "msg", text: "hi" }))).toBe("unknown");

      // real absence and invalid targets stay denied
      expect(p.broker.injectFromRemote(envelope("pcA:src", "ghost", { type: "msg", text: "hi" }))).toBe("denied");
      expect(p.broker.injectFromRemote(envelope("pcA:src", "broadcast", { type: "msg", text: "hi" }))).toBe("denied");

      // _appendAudit is async (mkdir + appendFile): poll until flushed.
      // Two independent async appends may land one line at a time — keep
      // polling until both entries are visible (or the loop budget runs
      // out) instead of breaking on the first non-empty read.
      let text = '';
      for (let i = 0; i < 200; i++) {
        try {
          text = await readFile(auditPath, "utf8");
        } catch { /* not yet created */ }
        const flushed = text.trim().split("\n").filter(
          (l) => l.trim().length > 0,
        );
        if (flushed.length >= 2) break;
        await tick();
      }
      const entries = text.trim().split("\n").map(
        (l) => JSON.parse(l) as { to: string; delivered: string[]; via: string },
      );
      // only admitted deliveries are audited: local route→slow (gated write
      // still admitted), relay→fast. Nothing claims delivery for unknowns.
      expect(entries).toHaveLength(2);
      expect(entries.some((e) => e.to === "fast" && e.via === "relay" && e.delivered.includes("fast"))).toBe(true);
      expect(entries.some((e) => e.to === "slow" && e.via === "uds" && e.delivered.includes("slow"))).toBe(true);
      expect(entries.some((e) => e.delivered.length === 0)).toBe(false);
    } finally {
      await rm(dir, { recursive: true, force: true }).catch(() => {});
    }
  });
});

// ── causal layer (real UDS, real sockets) ─────────────────────────────────

interface Reader { next: () => Promise<string>; seen: string[] }

function makeReader(sock: Socket): Reader {
  const seen: string[] = [];
  const queue: string[] = [];
  const waiters: ((line: string) => void)[] = [];
  let buf = "";
  sock.setEncoding("utf8");
  sock.on("data", (chunk: string) => {
    buf += chunk;
    let nl: number;
    while ((nl = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, nl);
      buf = buf.slice(nl + 1);
      seen.push(line);
      const w = waiters.shift();
      if (w) w(line);
      else queue.push(line);
    }
  });
  return {
    next: () => queue.length > 0
      ? Promise.resolve(queue.shift()!)
      : new Promise<string>((resolve) => waiters.push(resolve)),
    seen,
  };
}

async function registerReal(sock: Socket, reader: Reader, name: string): Promise<void> {
  sock.write(JSON.stringify({ type: "register", name }) + "\n");
  const ack = JSON.parse(await reader.next()) as { type?: string };
  if (ack.type !== "register_ack") {
    throw new Error("no register_ack: " + JSON.stringify(ack));
  }
}

async function flush(times = 12): Promise<void> {
  for (let i = 0; i < times; i++) await new Promise((r) => setImmediate(r));
}

describe("broker outbound backpressure — real UDS slow reader (plan/90 causal)", () => {
  test("first frame admitted under pressure, later frames unknown; 10 s timeout closes only the slow peer", async () => {
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const dir = await mkdtemp(join(tmpdir(), "plan90-uds-"));
    let broker: Broker | null = null;
    let slow: Socket | null = null;
    let fast: Socket | null = null;
    try {
      const server = createServer();
      broker = new Broker({ server });
      const sockPath = join(dir, "broker.sock");
      await new Promise<void>((resolve) => server.listen(sockPath, resolve));
      slow = createConnection(sockPath);
      fast = createConnection(sockPath);
      const slowR = makeReader(slow);
      const fastR = makeReader(fast);
      await registerReal(slow, slowR, "slow");
      await registerReal(fast, fastR, "fast");

      slow.pause(); // the slow reader: never reads again

      expect(broker.injectFromRemote(envelope("pcA:src", "slow", { type: "msg", payload: BIG }))).toBe("received");
      expect(broker.injectFromRemote(envelope("pcA:src", "slow", { type: "msg", payload: BIG }))).toBe("unknown");
      expect(broker.injectFromRemote(envelope("pcA:src", "slow", { type: "msg", payload: BIG }))).toBe("unknown");

      // healthy peer is unaffected — no loss, no blocking
      expect(broker.injectFromRemote(envelope("pcA:src", "fast", { type: "msg", text: "ping" }))).toBe("received");
      const got = JSON.parse(await fastR.next()) as { body?: { text?: string } };
      expect(got.body?.text).toBe("ping");

      expect(broker.peerNames()).toContain("slow");

      await vi.advanceTimersByTimeAsync(DRAIN_TIMEOUT_MS);
      await flush();
      expect(broker.peerNames()).not.toContain("slow");
      expect(broker.peerNames()).toContain("fast");

      const left = JSON.parse(await fastR.next()) as { body?: { type?: string; name?: string } };
      expect(left.body?.type).toBe("peer_left");
      expect(left.body?.name).toBe("slow");
    } finally {
      vi.useRealTimers();
      slow?.destroy();
      fast?.destroy();
      if (broker) await broker.close().catch(() => {});
      await rm(dir, { recursive: true, force: true }).catch(() => {});
    }
  });

  test("drain recovery: exactly-once — accepted frame delivered once, refused frames never appear", async () => {
    const dir = await mkdtemp(join(tmpdir(), "plan90-uds-"));
    let broker: Broker | null = null;
    let slow: Socket | null = null;
    let fast: Socket | null = null;
    try {
      const server = createServer();
      broker = new Broker({ server });
      const sockPath = join(dir, "broker.sock");
      await new Promise<void>((resolve) => server.listen(sockPath, resolve));
      slow = createConnection(sockPath);
      fast = createConnection(sockPath);
      const slowR = makeReader(slow);
      const fastR = makeReader(fast);
      await registerReal(slow, slowR, "slow");
      await registerReal(fast, fastR, "fast");

      slow.pause();
      expect(broker.injectFromRemote(envelope("pcA:src", "slow", { type: "msg", payload: BIG }))).toBe("received");
      expect(broker.injectFromRemote(envelope("pcA:src", "slow", { type: "msg", payload: BIG }))).toBe("unknown");

      slow.resume();
      // The reader may surface earlier queued control frames (register_ack,
      // peer_joined) before the BIG payload — read until the payload frame.
      let env: Envelope | null = null;
      for (let i = 0; i < 5; i++) {
        env = parse(await slowR.next());
        if ((env.body as { payload?: string }).payload === BIG) break;
      }
      expect(env && (env.body as { payload?: string }).payload).toBe(BIG);

      // gate settles once the userland buffer drains; admission reopens
      const small = { type: "msg", text: "after-drain" };
      let reopened = false;
      for (let i = 0; i < 40 && !reopened; i++) {
        await new Promise((r) => setTimeout(r, 25));
        reopened = broker.injectFromRemote(envelope("pcA:src", "slow", small)) === "received";
      }
      expect(reopened).toBe(true);
      const after = JSON.parse(await slowR.next()) as { body?: { text?: string } };
      expect(after.body?.text).toBe("after-drain");

      // exactly-once: one BIG frame ever, no duplicates, no phantom frames
      expect(slowR.seen.filter((l) => l.includes(JSON.stringify("payload"))).length).toBe(1);

      // healthy peer unaffected throughout
      expect(broker.injectFromRemote(envelope("pcA:src", "fast", { type: "msg", text: "pong" }))).toBe("received");
      const pong = JSON.parse(await fastR.next()) as { body?: { text?: string } };
      expect(pong.body?.text).toBe("pong");
    } finally {
      slow?.destroy();
      fast?.destroy();
      if (broker) await broker.close().catch(() => {});
      await rm(dir, { recursive: true, force: true }).catch(() => {});
    }
  });
});
