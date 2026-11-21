/**
 * Policy confirmation — parks a `confirm` verdict until the paired app answers.
 *
 * Reuses the existing extension_ui vocabulary (plan/57): the request is an
 * `extension_ui_request {method:"confirm"}` broadcast to every paired app;
 * the answer is the matching `extension_ui_response`. No pi-ask coupling —
 * confirm-shaped frames are standard SDK RPC both apps already render.
 *
 * Default-deny: no app connected, owner rejects, or timeout -> false.
 */
import { randomUUID } from "node:crypto";

export interface ConfirmRequest {
  title: string;
  message: string;
  timeoutMs?: number;
}

interface PendingConfirm {
  title: string;
  message: string;
  resolve: (ok: boolean) => void;
  timer: ReturnType<typeof setTimeout>;
}

export type BroadcastFn = (msg: unknown) => void | Promise<void>;

/** Response frame shape (structural subset of ExtensionUiResponseWire). */
export interface ConfirmResponseLike {
  type: "extension_ui_response";
  id: string;
  value?: string;
  confirmed?: boolean;
  cancelled?: true;
  ask?: unknown;
}

const DEFAULT_CONFIRM_TIMEOUT_MS = 120_000;

export class PolicyConfirmer {
  private broadcast: BroadcastFn | null = null;
  private readonly pending = new Map<string, PendingConfirm>();

  /** Wire the frame broadcaster (called once at session setup). */
  setBroadcast(fn: BroadcastFn | null): void {
    this.broadcast = fn;
  }

  /** True while at least one confirm is parked. */
  get hasPending(): boolean {
    return this.pending.size > 0;
  }

  /** Broadcast the confirm request and wait for the matching response. */
  request(req: ConfirmRequest): Promise<boolean> {
    if (!this.broadcast) return Promise.resolve(false);
    const id = `policy-confirm-${randomUUID()}`;
    return new Promise<boolean>((resolve) => {
      const timeoutMs = req.timeoutMs ?? DEFAULT_CONFIRM_TIMEOUT_MS;
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve(false);
      }, timeoutMs);
      this.pending.set(id, { title: req.title, message: req.message, resolve, timer });
      const frame = {
        type: "extension_ui_request" as const,
        id,
        method: "confirm" as const,
        title: req.title,
        message: req.message,
      };
      try {
        const bcast = this.broadcast;
        if (!bcast) {
          clearTimeout(timer);
          this.pending.delete(id);
          resolve(false);
          return;
        }
        void bcast(frame);
      } catch {
        clearTimeout(timer);
        this.pending.delete(id);
        resolve(false);
      }
    });
  }

  /** Frames for confirms still parked, for session_sync replay: an owner
   *  that connects AFTER the confirm fired never saw the dialog, and without
   *  a replay it would silently time out to deny. Same hole the pi-ask
   *  bridge closes with pendingRequests(). */
  pendingFrames(): Array<{
    type: "extension_ui_request";
    id: string;
    method: "confirm";
    title: string;
    message: string;
  }> {
    const out: Array<{
      type: "extension_ui_request";
      id: string;
      method: "confirm";
      title: string;
      message: string;
    }> = [];
    for (const [id, entry] of this.pending) {
      out.push({
        type: "extension_ui_request",
        id,
        method: "confirm",
        title: entry.title,
        message: entry.message,
      });
    }
    return out;
  }

  /** Feed an inbound extension_ui_response. Returns true when consumed. */
  handleResponse(msg: ConfirmResponseLike): boolean {
    if (msg?.type !== "extension_ui_response") return false;
    const entry = this.pending.get(msg.id);
    if (!entry) return false;
    this.pending.delete(msg.id);
    clearTimeout(entry.timer);
    // cancelled -> reject; rich pi-ask envelope without confirmed -> reject;
    // confirmed === true (plain confirm sheet) -> approve.
    entry.resolve(msg.cancelled !== true && msg.confirmed === true);
    return true;
  }

  /** Best-effort teardown: resolve everything false, drop state. */
  dispose(): void {
    for (const entry of this.pending.values()) {
      clearTimeout(entry.timer);
      entry.resolve(false);
    }
    this.pending.clear();
    this.broadcast = null;
  }
}

const shared = new PolicyConfirmer();

/** Session-wide confirmer (one broadcast surface per pi process). */
export function policyConfirmer(): PolicyConfirmer {
  return shared;
}
