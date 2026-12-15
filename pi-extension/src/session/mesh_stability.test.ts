import { afterEach, describe, expect, test, vi } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir, platform, release, arch } from "node:os";
import { basename, join } from "node:path";
import { Socket } from "node:net";
import { performance } from "node:perf_hooks";
import { SessionPeer } from "./peer.js";
import { Broker } from "./broker.js";
import * as election from "./leader_election.js";
import { ipcAddress } from "./ipc.js";
import { envelope, type Envelope } from "./envelope.js";

type State = {
  socket: Socket | null;
  broker: Broker | null;
  recovery: AbortController | null;
  joinPromise: Promise<string> | null;
  _preAckListener: unknown;
  ackPending: Map<string, unknown>;
  pending: Map<string, unknown>;
};
const state = (p: SessionPeer) => p as unknown as State;
const peers: SessionPeer[] = [];
const dirs: string[] = [];
function socketPath(): string {
  const dir = mkdtempSync(join(tmpdir(), "pi-plan80-")); dirs.push(dir);
  return ipcAddress(`plan80-${basename(dir)}`, join(dir, "broker.sock"));
}
async function peer(path: string, name: string, cwd?: string): Promise<SessionPeer> {
  const p = new SessionPeer({ sockPath: path, name, cwd }); peers.push(p);
  await p.start(); return p;
}
function reconnected(p: SessionPeer): Promise<void> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => { off(); reject(new Error("recovery exceeded 3s")); }, 3000);
    const off = p.onReconnect(() => { clearTimeout(timer); off(); resolve(); });
  });
}
afterEach(async () => {
  vi.restoreAllMocks();
  for (const p of peers.splice(0).reverse()) await p.leave();
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});
function cleared(p: SessionPeer): void {
  expect(state(p).socket).toBeNull(); expect(state(p).broker).toBeNull();
  expect(state(p).recovery).toBeNull(); expect(state(p).joinPromise).toBeNull();
  expect(state(p)._preAckListener).toBeNull();
  expect(state(p).ackPending.size).toBe(0); expect(state(p).pending.size).toBe(0);
}
function stats(values: number[]) {
  const sorted = [...values].sort((a, b) => a - b);
  return { count: sorted.length, min_ms: sorted[0], median_ms: (sorted[49]! + sorted[50]!) / 2,
    p95_ms: sorted[94], max_ms: sorted.at(-1) };
}

describe("plan/80 isolated socket regressions", () => {
  test("real broker recovers after two transient election failures within 3s", async () => {
    const path = socketPath(); const leader = await peer(path, "leader");
    const follower = await peer(path, "alice");
    const original = election.joinOrLead;
    const attempts = vi.spyOn(election, "joinOrLead")
      .mockRejectedValueOnce(new Error("controlled failure 1"))
      .mockRejectedValueOnce(new Error("controlled failure 2"))
      .mockImplementation(original);
    const hook = vi.fn(); follower.onReconnect(hook);
    const recovered = reconnected(follower); const start = performance.now();
    await leader.leave(); await recovered;
    const elapsed = performance.now() - start;
    expect(attempts).toHaveBeenCalledTimes(3); expect(hook).toHaveBeenCalledTimes(1);
    expect(elapsed).toBeLessThanOrEqual(3000);
    expect(follower.name()).toBe("alice");
    const reply = await follower.request("broker", { type: "list_peers" });
    expect((reply.body as { peers: string[] }).peers).toEqual(["alice"]);
    console.log("PLAN80_RECOVERY", JSON.stringify({ elapsed_ms: elapsed, attempts: attempts.mock.calls.length }));
  });

  test("30 start/failover/rename/leave cycles leave no peers or lifecycle handles", async () => {
    for (let cycle = 0; cycle < 30; cycle++) {
      const path = socketPath(); const leader = await peer(path, "leader");
      const follower = await peer(path, "alice");
      const old = state(follower).socket!;
      const recovered = reconnected(follower); await leader.leave(); await recovered;
      await follower.rename("bob");
      // Late close from the old connection must not create a ghost registration.
      old.emit("close");
      const reply = await follower.request("broker", { type: "list_peers" });
      expect((reply.body as { peers: string[] }).peers).toEqual(["bob"]);
      const broker = state(follower).broker!;
      await follower.leave(); cleared(leader); cleared(follower);
      expect((broker as unknown as { peers: Map<string, unknown> }).peers.size).toBe(0);
      expect(old.destroyed).toBe(true);
    }
  }, 15000);

  test("leave aborts an in-flight election without a late ghost connection", async () => {
    const path = socketPath(); const p = new SessionPeer({ sockPath: path, name: "alice" }); peers.push(p);
    vi.spyOn(election, "joinOrLead").mockImplementation((_path, signal) =>
      new Promise((_resolve, reject) => signal!.addEventListener("abort", () => reject(new Error("cancelled")), { once: true })));
    const starting = p.start(); const rejected = expect(starting).rejects.toThrow("cancelled");
    await p.leave(); await rejected; cleared(p);
  });

  test.each(["pre-aborted", "pending-bind", "pending-probe"])(
    "election cancellation during %s does not retain a socket/server", async (phase) => {
      const path = socketPath();
      const existing = phase === "pending-probe" ? await peer(path, "existing") : null;
      const controller = new AbortController();
      if (phase === "pre-aborted") controller.abort(new Error("controlled cancellation"));
      const attempting = election.joinOrLead(path, controller.signal);
      const rejected = expect(attempting).rejects.toThrow("controlled cancellation");
      if (!controller.signal.aborted) controller.abort(new Error("controlled cancellation"));
      await rejected;
      // Yield once so the OS close event can complete, then prove a fresh
      // client/election succeeds without ghost registration or a retained bind.
      await new Promise<void>((resolve) => setTimeout(resolve, 0));
      const fresh = await peer(path, "fresh");
      const reply = await fresh.request("broker", { type: "list_peers" });
      expect((reply.body as { peers: string[] }).peers.sort()).toEqual(
        existing ? ["existing", "fresh"] : ["fresh"]);
      await fresh.leave(); cleared(fresh);
      if (existing) { await existing.leave(); cleared(existing); }
    });

  test("100 established local ACKs and 100 absent-local negative ACKs plus separate requests", async () => {
    const path = socketPath(); const sender = await peer(path, "sender");
    const receiver = await peer(path, "receiver");
    const received: string[] = []; receiver.onMessage((env) => received.push(env.id));
    const ackIds: string[] = [];
    let ackBuffer = "";
    state(sender).socket!.on("data", (chunk: string) => {
      ackBuffer += chunk;
      const lines = ackBuffer.split("\n");
      ackBuffer = lines.pop()!;
      for (const line of lines) {
        const env = JSON.parse(line) as Envelope;
        if ((env.body as { type?: string }).type === "ack") ackIds.push(env.re!);
      }
    });
    const positive: number[] = []; const negative: number[] = []; const requests: number[] = [];
    const sentIds: string[] = []; const deniedIds: string[] = [];
    for (let n = 0; n < 100; n++) {
      const start = performance.now(); const ack = await sender.sendWithAck(receiver.address(), "x");
      positive.push(performance.now() - start); expect(ack.status).toBe("received"); sentIds.push(ack.id);
    }
    for (let n = 0; n < 100; n++) {
      const start = performance.now(); const ack = await sender.sendWithAck("absent", "x", null, 5000);
      negative.push(performance.now() - start); expect(ack.status).toBe("denied"); deniedIds.push(ack.id);
    }
    for (let n = 0; n < 100; n++) {
      const start = performance.now(); await sender.request("broker", { type: "list_peers" });
      requests.push(performance.now() - start);
    }
    expect(received).toHaveLength(100); expect(new Set(received).size).toBe(100);
    expect(new Set(sentIds).size).toBe(100); expect(new Set(deniedIds).size).toBe(100);
    expect(ackIds).toHaveLength(200); expect(new Set(ackIds).size).toBe(200);
    expect(received).toEqual(sentIds); expect(state(sender).ackPending.size).toBe(0);
    expect(state(sender).pending.size).toBe(0);
    console.log("PLAN80_MEASUREMENTS", JSON.stringify({
      environment: { node: process.version, platform: platform(), release: release(), arch: arch(),
        transport: process.platform === "win32" ? "named pipe" : "temporary Unix socket",
        established: true, sequential: true, payload: "x", clock: "performance.now", live_mesh_used: false },
      local_ack: { ...stats(positive), losses: 0, duplicates: 0 },
      absent_local_ack: { ...stats(negative), losses: 0, duplicates: 0 },
      broker_request: stats(requests),
    }));
  }, 30_000);

  test.each(["absent", "/tmp/project:colon@absent", "C:\\project@absent", "\\\\server\\project@absent"])(
    "known-absent local destination %s denies without pending leftovers", async (target) => {
      const p = await peer(socketPath(), "sender");
      const ack = await p.sendWithAck(target, "x", null, 5000);
      expect(ack).toMatchObject({ status: "denied", target });
      expect(state(p).ackPending.size).toBe(0);
    }, 10_000);

  test("unknown PC alias and self-loop remain unknown, not falsely denied", async () => {
    const p = await peer(socketPath(), "sender");
    for (const to of ["unknown-pc:absent", p.address()]) {
      expect((await p.sendWithAck(to, "x", null, 30)).status).toBe("timeout");
      expect(state(p).ackPending.size).toBe(0);
    }
  });

  test.each(["ack-first", "reply-first"])("ACK/reply ordering %s keeps transport and semantic correlation separate", async (order) => {
    const sender = await peer(socketPath(), "sender"); const broker = sender.localBroker()!;
    broker.setRemoteRouter({
      listRemotePeers: () => [], listRemotePeerInfos: () => [],
      tryRouteOutbound: (outbound) => {
        const ack = envelope("other:broker", sender.address(),
          { type: "ack", status: "received", target: "remote" }, outbound.id);
        const reply = envelope("other:remote", sender.address(), "semantic-reply", outbound.id);
        for (const env of order === "ack-first" ? [ack, reply] : [reply, ack]) {
          expect(broker.injectFromRemote(env)).toBe("received");
        }
        return true;
      },
    });
    const response = await sender.request("other:remote", "question", 1000);
    expect(response.body).toBe("semantic-reply");
    let resolveReply!: (env: Envelope) => void;
    const replySeen = new Promise<Envelope>((resolve) => { resolveReply = resolve; });
    const off = sender.onMessage(resolveReply);
    const ack = await sender.sendWithAck("other:remote", "question", null, 1000);
    const reply = await replySeen; off();
    expect(ack.status).toBe("received"); expect(reply.body).toBe("semantic-reply");
    expect(reply.re).toBe(ack.id);
    expect(state(sender).ackPending.size).toBe(0); expect(state(sender).pending.size).toBe(0);
    broker.setRemoteRouter(null);
  });

  test("ambiguous socket write failure stays timeout, never denied", async () => {
    const path = socketPath(); const sender = await peer(path, "sender");
    const receiver = await peer(path, "receiver");
    const connections = (state(sender).broker as unknown as { peers: Map<string, { socket: Socket }> }).peers;
    vi.spyOn(connections.get(receiver.address())!.socket, "write").mockImplementation(() => {
      throw new Error("ambiguous accepted write");
    });
    expect((await sender.sendWithAck(receiver.address(), "x", null, 30)).status).toBe("timeout");
    expect(state(sender).ackPending.size).toBe(0);
  });
});
