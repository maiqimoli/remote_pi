import { EventEmitter } from "node:events";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { PlainPeerChannel } from "./transport/peer_channel.js";
import { decodeClient, decodeServer } from "./protocol/codec.js";
import { SessionTaskProgress } from "./task_progress.js";

const rpc = "subagents:rpc:v1:";
const changeEvents = {
  jobsChanged: "subagent:jobs-changed",
  asyncStarted: "subagent:async-started",
  childStatus: "subagent:child-status",
  asyncComplete: "subagent:async-complete",
  processTerminal: "subagent:process-terminal",
};
const child = (id: string, state: string, kind = "step") => ({
  id, state, kind, label: "secret command", activity: { currentTool: "secret tool" },
});
const run = (id: string, state: string, ...children: ReturnType<typeof child>[]) => ({
  id, state, kind: "workflow", label: "secret prompt", cwd: "/private/path", children,
});
type Request = { version: 1; requestId: string; method: "ping" | "status" };

function host(withProvider = true) {
  const emitter = new EventEmitter();
  const events = {
    on(channel: string, handler: (data: unknown) => void) {
      emitter.on(channel, handler);
      return () => { emitter.off(channel, handler); };
    },
    emit(channel: string, data: unknown) { emitter.emit(channel, data); },
  };
  const mock = {
    sessionId: "session-A",
    runs: [] as ReturnType<typeof run>[],
    generatedAt: 1,
    statusCount: 0,
    delayStatus: false,
    pending: undefined as (() => void) | undefined,
    missingSnapshot: false,
  };
  const startProvider = () => emitter.on(`${rpc}request`, (request: Request) => {
    const reply = (data: unknown) => events.emit(`${rpc}reply:${request.requestId}`, {
      ...request, success: true, data,
    });
    if (request.method === "ping") {
      reply({ version: 1, session: { sessionId: mock.sessionId, cwd: "/private/path" }, events: changeEvents });
    } else {
      mock.statusCount++;
      const data = mock.missingSnapshot ? { text: "completed!" } : {
        text: "arbitrary tool status text",
        details: { result: "command finished" },
        asyncSnapshot: {
          kind: "pi-subagents.async-status-snapshot", version: 1,
          generatedAt: mock.generatedAt++, runs: mock.runs,
        },
      };
      if (mock.delayStatus) mock.pending = () => reply(data);
      else reply(data);
    }
  });
  if (withProvider) startProvider();
  return { events, mock, emitter, startProvider };
}

const tick = () => vi.advanceTimersByTimeAsync(250);
const bridges: SessionTaskProgress<string>[] = [];
function bridge(events: ReturnType<typeof host>["events"], sessionId = "session-A", active = () => true) {
  const b = new SessionTaskProgress<string>(events, sessionId, active);
  bridges.push(b);
  return b;
}

describe("Plan 115 task progress", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => {
    for (const b of bridges.splice(0)) b.dispose();
    vi.useRealTimers();
  });

  it("reads at startup, then emits the actual opt-in, correlated peer wire shape", async () => {
    const { events, mock } = host();
    mock.runs = [run("async-run", "running", child("private/key", "complete"), child("two", "running"),
      child("nested", "running", "subagent"), child("three", "queued", "host-step"))];
    const b = bridge(events);
    await tick();
    expect(mock.statusCount).toBe(1);
    const send = vi.fn<(line: string) => void>();
    const peer = new PlainPeerChannel({ on: vi.fn(), off: vi.fn(), send }, "peer1", "room1", vi.fn());
    const request = decodeClient('{"type":"session_sync","id":"sync1","task_progress_room":"room1"}');
    if (request.type !== "session_sync") throw new Error("expected session_sync");
    expect(request.task_progress_room).toBe("room1");
    b.sync("peer1", request.id, (progress) => peer.send({ type: "task_progress", room: "room1", ...progress }));
    await tick();
    const outer = JSON.parse(send.mock.calls[0][0]);
    expect(outer.peer).toBe("peer1");
    const json = Buffer.from(outer.ct, "base64").toString("utf8");
    expect(json).not.toMatch(/private|secret|async-run|currentTool|generatedAt/);
    expect(decodeServer(json)).toEqual({
      type: "task_progress", room: "room1", session_id: expect.stringMatching(/^[0-9a-f]{32}$/),
      in_reply_to: "sync1",
      runs: [{ id: expect.stringMatching(/^[0-9a-f]{32}$/), label: "Background task", state: "running", stages: [
        { id: expect.any(String), label: "Stage 1", state: "complete" },
        { id: expect.any(String), label: "Stage 2", state: "running" },
        { id: expect.any(String), label: "Stage 3", state: "queued" },
      ] }],
    });
    peer.detach();
  });

  it("coalesces bursts, ignores process/launch success, and preserves actual independent task outcomes", async () => {
    const { events, mock } = host();
    const b = bridge(events);
    const send = vi.fn();
    b.sync("phone", "first", send);
    mock.runs = [run("task-1", "running", child("build", "running")), run("task-2", "queued")];
    await tick();
    const initial = send.mock.calls[0][0].runs;
    for (const name of Object.values(changeEvents)) events.emit(name, { success: true, state: "complete" });
    mock.runs.reverse();
    await tick();
    expect(mock.statusCount).toBe(2);
    expect(send).toHaveBeenCalledTimes(1);
    const stage = ["complete", "failed", "paused", "stopped", "partial", "unrecognized"];
    for (const state of stage) {
      mock.runs = [run("task-1", state, child("build", state)), run("task-2", "queued")];
      events.emit(changeEvents.jobsChanged, { version: 1 });
      await tick();
      const expected = ["partial", "unrecognized"].includes(state) ? "unknown" : state;
      const actual = send.mock.lastCall?.[0].runs;
      expect(actual.map((entry: { id: string }) => entry.id)).toEqual(initial.map((entry: { id: string }) => entry.id));
      expect(actual.find((entry: { stages: unknown[] }) => entry.stages.length)).toMatchObject({ state: expected, stages: [{ state: expected }] });
      expect(actual.find((entry: { stages: unknown[] }) => !entry.stages.length)).toMatchObject({ state: "queued" });
    }
    expect(send.mock.lastCall?.[0]).not.toHaveProperty("in_reply_to");
  });

  it("discards invalidated in-flight reads and resyncs only the requesting/reconnected peer", async () => {
    const { events, mock } = host();
    const b = bridge(events);
    const old = vi.fn();
    const next = vi.fn();
    const other = vi.fn();
    mock.runs = [run("work", "running", child("step", "running"))];
    mock.delayStatus = true;
    b.sync("old", "old-sync", old);
    await tick();
    const finish = mock.pending;
    b.clearPeers();
    b.sync("new", "new-sync", next);
    b.sync("other", "other-sync", other);
    events.emit(changeEvents.jobsChanged, { version: 1 });
    mock.runs = [run("work", "complete", child("step", "complete"))];
    mock.delayStatus = false;
    finish?.();
    await vi.advanceTimersByTimeAsync(0);
    expect(next).not.toHaveBeenCalled();
    await tick();
    expect(old).not.toHaveBeenCalled();
    expect(next).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ in_reply_to: "new-sync", runs: [expect.objectContaining({ state: "complete" })] }));
    expect(other).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ in_reply_to: "other-sync" }));
    b.sync("new", "resync", next);
    await tick();
    expect(next).toHaveBeenCalledTimes(2);
    expect(next.mock.lastCall?.[0].in_reply_to).toBe("resync");
    expect(other).toHaveBeenCalledTimes(1);
  });

  it("does not emit a snapshot for the wrong provider session or a disposed session", async () => {
    const { events, mock, emitter } = host();
    const a = bridge(events);
    const old = vi.fn();
    a.sync("same-peer", "sync-a", old);
    mock.runs = [run("shared-raw-id", "complete")];
    mock.delayStatus = true;
    await tick();
    const finish = mock.pending;
    mock.sessionId = "session-B";
    finish?.();
    await vi.advanceTimersByTimeAsync(0);
    expect(old).not.toHaveBeenCalled(); // post-status ping observed the switch
    a.dispose();
    expect(emitter.listenerCount(changeEvents.jobsChanged)).toBe(0);
    const b = bridge(events, "session-B");
    const fresh = vi.fn();
    mock.delayStatus = false;
    mock.runs = [];
    b.sync("same-peer", "sync-b", fresh);
    await tick();
    expect(fresh).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ in_reply_to: "sync-b", runs: [] }));
    expect(old).not.toHaveBeenCalled();
  });

  it("falls back silently with no provider/snapshot and can recover from a ready notification", async () => {
    const { events, emitter, mock, startProvider } = host(false);
    const b = bridge(events);
    const send = vi.fn();
    b.sync("phone", "sync", send);
    let pendingReply: string | undefined;
    emitter.on(`${rpc}request`, (req: Request) => { pendingReply = `${rpc}reply:${req.requestId}`; });
    await vi.advanceTimersByTimeAsync(10_000);
    expect(send).not.toHaveBeenCalled();
    expect(emitter.listenerCount(pendingReply!)).toBe(0);
    startProvider();
    mock.missingSnapshot = true;
    events.emit(`${rpc}ready`, {});
    await tick();
    expect(send).not.toHaveBeenCalled();
    mock.missingSnapshot = false;
    events.emit(changeEvents.jobsChanged, { version: 1 });
    await tick();
    expect(send).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ in_reply_to: "sync", runs: [] }));
  });

  it("bounds runs and stages on the wire", async () => {
    const { events, mock } = host();
    mock.runs = Array.from({ length: 20 }, (_, n) => run(`run-${n}`, "running",
      ...Array.from({ length: 20 }, (_, m) => child(`step-${m}`, "queued"))));
    const send = vi.fn();
    bridge(events).sync("phone", "sync", send);
    await tick();
    const message = decodeServer(JSON.stringify({ type: "task_progress", room: "room1", ...send.mock.calls[0][0] }));
    if (message.type !== "task_progress") throw new Error("expected task_progress");
    expect(message.runs).toHaveLength(16);
    for (const job of message.runs) expect(job.stages).toHaveLength(16);
  });
});
