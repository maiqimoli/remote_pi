import { createHash, randomUUID } from "node:crypto";
import {
  TASK_PROGRESS_MAX_RUNS,
  TASK_PROGRESS_MAX_STAGES,
  type TaskProgressMessage,
} from "@remote-pi/protocol";

type TaskRuns = TaskProgressMessage["runs"];
type TaskState = TaskRuns[number]["state"];
type Progress = Pick<TaskProgressMessage, "runs" | "session_id" | "in_reply_to">;
type EventBus = {
  on(channel: string, handler: (data: unknown) => void): () => void;
  emit(channel: string, data: unknown): void;
};

const RPC = "subagents:rpc:v1:";
const SNAPSHOT_KIND = "pi-subagents.async-status-snapshot";
const CHANGE_EVENTS = ["jobsChanged", "asyncStarted", "childStatus", "asyncComplete", "processTerminal"] as const;
const REFRESH_MS = 250;
const RPC_TIMEOUT_MS = 3_000;

function record(value: unknown): Record<string, unknown> | undefined {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : undefined;
}

function opaqueId(...parts: string[]): string {
  return createHash("sha256").update(JSON.stringify(parts)).digest("hex").slice(0, 32);
}

function state(value: unknown): TaskState {
  switch (value) {
    case "queued": case "running": case "complete": case "failed":
    case "paused": case "stopped": case "rejected":
      return value;
    // The producer also uses `partial` for unrecognized/inconclusive states.
    default: return "unknown";
  }
}

function project(sessionId: string, data: unknown): TaskRuns | undefined {
  const snapshot = record(record(data)?.asyncSnapshot);
  if (snapshot?.kind !== SNAPSHOT_KIND || snapshot.version !== 1 || !Array.isArray(snapshot.runs)) return;
  const runs: TaskRuns = [];
  const seen = new Set<string>();
  for (const raw of snapshot.runs) {
    const run = record(raw);
    if (typeof run?.id !== "string" || !run.id || (run.kind !== "workflow" && run.kind !== "subagent")) continue;
    const id = opaqueId("run", sessionId, run.id);
    if (seen.has(id)) continue;
    seen.add(id);
    const stages: TaskRuns[number]["stages"] = [];
    const stageIds = new Set<string>();
    for (const rawStage of Array.isArray(run.children) ? run.children : []) {
      const step = record(rawStage);
      // The public snapshot also contains independent/nested runs; those are
      // not ordered stages of this run. Preserve the producer's stage order.
      if (typeof step?.id !== "string" || !step.id || (step.kind !== "step" && step.kind !== "host-step")) continue;
      const stageId = opaqueId("stage", id, step.kind, step.id);
      if (stageIds.has(stageId)) continue;
      stageIds.add(stageId);
      // Never forward producer labels/keys: e.g. workflow step labels can be user text.
      stages.push({ id: stageId, state: state(step.state), label: `Stage ${stages.length + 1}` });
      if (stages.length === TASK_PROGRESS_MAX_STAGES) break;
    }
    runs.push({ id, state: state(run.state), label: "Background task", stages });
    if (runs.length === TASK_PROGRESS_MAX_RUNS) break;
  }
  // Activity-only changes may reorder roots upstream. They must not trigger a push.
  return runs.sort((a, b) => a.id.localeCompare(b.id));
}

type Subscription = {
  send(progress: Progress): void;
  replyId?: string;
  delivered?: string;
};

/** One active Pi session's event-driven view of the companion's public RPC. */
export class SessionTaskProgress<Peer> {
  private readonly subscriptions = new Map<Peer, Subscription>();
  private readonly listeners = new Map<string, () => void>();
  private readonly offReady: () => void;
  private timer?: ReturnType<typeof setTimeout>;
  private cancelRpc?: () => void;
  private revision = 0;
  private reading = false;
  private disposed = false;

  constructor(
    private readonly events: EventBus,
    private readonly sessionId: string,
    private readonly isActive: () => boolean,
  ) {
    this.offReady = events.on(`${RPC}ready`, () => this.refresh());
    this.refresh();
  }

  sync(peer: Peer, replyId: string, send: Subscription["send"]): void {
    this.subscriptions.set(peer, { replyId, send });
    this.refresh();
  }

  remove(peer: Peer): void {
    this.subscriptions.delete(peer);
  }

  clearPeers(): void {
    this.subscriptions.clear();
    this.refresh();
  }

  dispose(): void {
    this.disposed = true;
    clearTimeout(this.timer);
    this.cancelRpc?.();
    this.offReady();
    for (const off of this.listeners.values()) off();
    this.listeners.clear();
    this.subscriptions.clear();
  }

  private active(): boolean {
    return !this.disposed && this.isActive();
  }

  private refresh(): void {
    if (!this.active()) return;
    this.revision++;
    this.schedule();
  }

  private schedule(): void {
    if (this.timer || this.reading || !this.active()) return;
    this.timer = setTimeout(() => {
      this.timer = undefined;
      void this.read();
    }, REFRESH_MS);
    this.timer.unref();
  }

  private rpc(method: "ping" | "status"): Promise<Record<string, unknown> | undefined> {
    return new Promise((resolve) => {
      const requestId = randomUUID();
      const finish = (data?: Record<string, unknown>) => {
        clearTimeout(timeout);
        off();
        this.cancelRpc = undefined;
        resolve(data);
      };
      const off = this.events.on(`${RPC}reply:${requestId}`, (raw) => {
        const reply = record(raw);
        if (reply?.version === 1 && reply.requestId === requestId && reply.method === method) {
          finish(reply.success === true ? record(reply.data) : undefined);
        }
      });
      const timeout = setTimeout(finish, RPC_TIMEOUT_MS);
      timeout.unref();
      this.cancelRpc = finish;
      try { this.events.emit(`${RPC}request`, { version: 1, requestId, method }); }
      catch { finish(); }
    });
  }

  private owns(ping: Record<string, unknown> | undefined): boolean {
    return ping?.version === 1 && record(ping.session)?.sessionId === this.sessionId;
  }

  private listen(ping: Record<string, unknown>): void {
    const advertised = record(ping.events);
    const names = new Set<string>();
    for (const event of CHANGE_EVENTS) {
      const name = advertised?.[event];
      if (typeof name === "string" && name.startsWith("subagent:")) names.add(name);
    }
    for (const [name, off] of this.listeners) {
      if (names.has(name)) continue;
      off();
      this.listeners.delete(name);
    }
    for (const name of names) {
      if (!this.listeners.has(name)) this.listeners.set(name, this.events.on(name, () => this.refresh()));
    }
  }

  private async read(): Promise<void> {
    if (!this.active()) return;
    this.reading = true;
    const revision = this.revision;
    const current = () => this.active() && revision === this.revision;
    try {
      const ping = await this.rpc("ping");
      if (!ping || !this.active() || !this.owns(ping)) return;
      this.listen(ping); // Subscribe before status. Event payloads are never used as state.
      if (!current()) return;
      const data = await this.rpc("status");
      if (!current()) return;
      const runs = project(this.sessionId, data);
      if (!runs) return; // No authoritative snapshot is not an empty snapshot.
      // Status has no owner field, so bracket it with the public session identity.
      if (!this.owns(await this.rpc("ping")) || !current()) return;
      const signature = JSON.stringify(runs);
      const session_id = opaqueId("session", this.sessionId);
      for (const sub of this.subscriptions.values()) {
        if (sub.replyId === undefined && sub.delivered === signature) continue;
        sub.send({ session_id, runs, ...(sub.replyId !== undefined ? { in_reply_to: sub.replyId } : {}) });
        sub.delivered = signature;
        sub.replyId = undefined;
      }
    } finally {
      this.reading = false;
      if (revision !== this.revision) this.schedule();
    }
  }
}
