/**
 * Plan/28 Wave B — typed action handlers.
 *
 * Each handler maps one `ClientMessage` action to a public Pi SDK call,
 * and replies with `action_ok` or `action_error`. Handlers take their
 * dependencies as parameters so the index.ts wiring is one-liner and
 * unit tests can pass fakes without touching global state.
 *
 * `models_list` lives next door because it shares the `ModelRegistry`
 * helper and the same wire vocabulary.
 *
 * SDK API surface used (see plan/28 Wave 0 for the full table):
 *
 *   - `ctx.compact()`            — non-blocking, fires `session_compact`
 *                                  event when done
 *   - `ctx.newSession()`         — only on `ExtensionCommandContext`;
 *                                  resolves with `{cancelled}` flag
 *   - `pi.setModel(model)`       — returns `false` if no auth configured
 *   - `pi.setThinkingLevel(lvl)` — synchronous
 *   - `ctx.getModel()`           — optional, undefined before first turn
 *   - `ModelRegistry.{refresh,getAvailable,find}` — see `registry.ts`
 */

import type {
  ClientMessage,
  ServerMessage,
  WireModel,
  ActionName,
} from "../protocol/types.js";
import { spawn } from "node:child_process";
import { callSupervisor, SupervisorOfflineError } from "../daemon/client.js";
import { daemonIdForCwd } from "../daemon/id.js";

/**
 * Structural subset of the SDK's `Model<Api>` interface (defined in
 * `@earendil-works/pi-ai`, which is a transitive dep — not re-exported by
 * `@earendil-works/pi-coding-agent`'s main entry). Capturing just the
 * fields we touch keeps the handler decoupled from the SDK's full Model
 * surface and avoids a direct dep on `pi-ai`.
 */
export interface SdkModelLike {
  id: string;
  name: string;
  provider: string;
  reasoning: boolean;
  contextWindow: number;
  /** Plan/30: accepted input modalities. The SDK's `Model.input` is
   *  `("text" | "image")[]`; we read `includes("image")` for the `vision`
   *  flag. Optional here so tests can omit it (treated as text-only). */
  input?: ("text" | "image")[];
}
// `Model` is the alias used throughout the file. Real SDK models structurally
// satisfy this — `pi.setModel(model)` accepts them because TypeScript
// validates structurally at the call site (the SDK's full Model has more
// fields than we declare here, which is fine for an input parameter).
type Model<_TApi = unknown> = SdkModelLike;

/**
 * Minimal channel surface needed to reply. Mirrors `PlainPeerChannel`'s
 * `.send` signature; tests pass an array-backed fake.
 */
export interface ActionReplySender {
  send(msg: ServerMessage): void;
}

/**
 * Narrow shape of the `ExtensionAPI` surface action handlers actually
 * call. Lets the test layer stub just these without rebuilding the full
 * SDK type (which has 30+ methods we don't use here).
 */
export interface ActionPi {
  setModel(model: Model<any>): Promise<boolean>;
  setThinkingLevel(level: import("../protocol/types.js").ThinkingLevel): void;
}

/**
 * Narrow shape of the per-call context. Drawn from the union of
 * `ExtensionContextActions` (compact, getModel) and
 * `ExtensionCommandContextActions` (newSession), since index.ts caches
 * the most-recent ctx and that's typically the command one.
 *
 * All fields are optional so a missing method (e.g. when only a plain
 * `ExtensionContext` was seen) becomes a typed `action_error` instead of
 * a runtime TypeError.
 */
export interface ActionCtx {
  compact?: (options?: object) => void;
  /**
   * Starts a new session. `withSession` is the SDK's blessed hook for
   * post-replacement work: it receives a FRESH, command-capable ctx bound to
   * the new session. The SDK marks any ctx captured BEFORE this call stale, so
   * callers must re-capture via `withSession` rather than reuse the old ctx.
   */
  newSession?: (options?: {
    withSession?: (ctx: ActionCtx) => Promise<void>;
  }) => Promise<{ cancelled: boolean }>;
  getModel?: () => Model<any> | undefined;
  /**
   * Live session registry from Pi's extension ctx. Includes providers/models
   * registered dynamically via `pi.registerProvider(...)`, unlike the fallback
   * disk-backed registry remote-pi can build on its own.
   */
  modelRegistry?: ActionModelRegistry;
}

/**
 * Minimal shape of the registry surface. Maps 1:1 onto `ModelRegistry`
 * but lets tests fake catalogs without instantiating the real one.
 */
export interface ActionModelRegistry {
  refresh(): void;
  getAvailable(): Model<any>[];
  find(provider: string, modelId: string): Model<any> | undefined;
  /**
   * Live host registry exposes this — the same auth-visibility gate as
   * setModel. Optional: the stub/fake registries don't carry it.
   */
  hasConfiguredAuth?(model: Model<any>): boolean;
}

/** Project a SDK `Model<Api>` onto the wire schema. Shared by list_models
 *  and the `current` echo, so both stay in lockstep. */
const ANSI_ESCAPE_RE = /\x1b\[[0-9;]*[A-Za-z]/g;
const CONTROL_CHARS_RE = /[\u0000-\u0008\u000b-\u001f\u007f]/g;

/** Strip terminal decorations (ANSI SGR etc.) that some gateways bake into
 *  model names — e.g. Trae2API-Hub ships ESC[32mFree ESC[39m, which renders
 *  as tofu boxes in Flutter. Falls back to the id when nothing readable
 *  remains. */
const TAG_ONLY_NAME_RE = /^(free|reasoning|\$?\d+(\.\d+)?%?)$/i;

function wireDisplayName(model: { id: string; name?: string }): string {
  const cleaned = cleanWireName(model.name ?? "", "");
  return cleaned && !TAG_ONLY_NAME_RE.test(cleaned) ? cleaned : String(model.id);
}

function cleanWireName(name: string, id: string): string {
  const cleaned = name.replace(ANSI_ESCAPE_RE, "").replace(CONTROL_CHARS_RE, "").trim();
  return cleaned || id;
}

export function wireFromModel(model: Model<any>): WireModel {
  return {
    id: model.id,
    name: wireDisplayName(model),
    provider: model.provider,
    reasoning: model.reasoning,
    context_window: model.contextWindow,
    // Plan/30: vision = model accepts image input. `Model.input` is
    // `("text" | "image")[]` at runtime (confirmed against pi-ai). `?.` guards
    // a fake/partial model in tests → treated as text-only.
    vision: model.input?.includes("image") ?? false,
  };
}

// ── ack helpers ────────────────────────────────────────────────────────────

function ok(sender: ActionReplySender, msg: { id: string }, action: ActionName): void {
  sender.send({ type: "action_ok", in_reply_to: msg.id, action });
}

function fail(
  sender: ActionReplySender,
  msg: { id: string },
  action: ActionName,
  err: unknown,
): void {
  const error = err instanceof Error ? err.message : String(err);
  sender.send({ type: "action_error", in_reply_to: msg.id, action, error });
}

/** Run a synchronous action with uniform success/failure replies. */
function runSync(
  sender: ActionReplySender,
  msg: { id: string },
  action: ActionName,
  body: () => void,
): void {
  try {
    body();
    ok(sender, msg, action);
  } catch (e) {
    fail(sender, msg, action, e);
  }
}

/** Run an async action with uniform success/failure replies. */
async function runAsync(
  sender: ActionReplySender,
  msg: { id: string },
  action: ActionName,
  body: () => Promise<void>,
): Promise<boolean> {
  try {
    await body();
    ok(sender, msg, action);
    return true;
  } catch (e) {
    fail(sender, msg, action, e);
    return false;
  }
}

// ── individual handlers ───────────────────────────────────────────────────

type SessionCompactMsg = Extract<ClientMessage, { type: "session_compact" }>;
type SessionNewMsg = Extract<ClientMessage, { type: "session_new" }>;
type ModelSetMsg = Extract<ClientMessage, { type: "model_set" }>;
type ThinkingSetMsg = Extract<ClientMessage, { type: "thinking_set" }>;
type ListModelsMsg = Extract<ClientMessage, { type: "list_models" }>;

export function handleSessionCompact(
  ctx: ActionCtx | null,
  sender: ActionReplySender,
  msg: SessionCompactMsg,
): void {
  runSync(sender, msg, "session_compact", () => {
    if (!ctx?.compact) throw new Error("compact unavailable (no active session ctx)");
    // Force the summary to English regardless of the conversation language —
    // the summary is surfaced to the app via the `compaction` message, which
    // is an English-only surface. `customInstructions` is appended to the SDK's
    // compaction prompt (best-effort: the model writes the summary).
    ctx.compact({
      customInstructions:
        "Always write the compaction summary in English, even if the conversation is in another language.",
    });
  });
}

export async function handleSessionNew(
  ctx: ActionCtx | null,
  sender: ActionReplySender,
  msg: SessionNewMsg,
  onReplaced?: (freshCtx: ActionCtx) => void,
): Promise<boolean> {
  // Returns true only when a fresh session was actually created. index.ts
  // keys the Pi-side reset (clear _messageBuffer, restamp _sessionStartedAt,
  // fan out an empty session_history) off this signal — a `cancelled`/errored
  // new-session must NOT reset, so we return runAsync's success boolean.
  return runAsync(sender, msg, "session_new", async () => {
    if (!ctx?.newSession) throw new Error("newSession unavailable (no command ctx yet)");
    // newSession marks the caller's captured ctx (index.ts's `_lastCtx`) STALE
    // — reusing it later throws "stale after session replacement" (the
    // compact-after-New-session crash). `withSession` hands back a fresh,
    // command-capable ctx bound to the new session; forward it via onReplaced
    // so the caller re-captures and keeps later actions off the stale ctx.
    const result = await ctx.newSession({
      withSession: async (freshCtx) => { onReplaced?.(freshCtx); },
    });
    // `cancelled: true` happens when the SDK's hook chain vetoes the new
    // session (e.g. an extension's `session_before_switch` returned a
    // refusal). Surface as a typed error rather than silent success.
    if (result.cancelled) throw new Error("cancelled by extension hook");
  });
}

export function handleThinkingSet(
  pi: ActionPi,
  sender: ActionReplySender,
  msg: ThinkingSetMsg,
): void {
  runSync(sender, msg, "thinking_set", () => {
    pi.setThinkingLevel(msg.level);
  });
}

export async function handleModelSet(
  pi: ActionPi,
  ctx: ActionCtx | null,
  reg: ActionModelRegistry,
  sender: ActionReplySender,
  msg: ModelSetMsg,
  onPersist?: (provider: string, modelId: string) => void,
): Promise<void> {
  await runAsync(sender, msg, "model_set", async () => {
    // Prefer Pi's LIVE session registry when available so the app sees models
    // registered dynamically by extensions via `pi.registerProvider(...)`.
    // Fall back to remote-pi's own disk-backed registry when no ctx exists.
    const liveReg = ctx?.modelRegistry ?? reg;
    // Refresh first so a model just-added via `/login` is visible.
    liveReg.refresh();
    const model = liveReg.find(msg.provider, msg.model_id);
    if (!model) {
      throw new Error(`model "${msg.provider}/${msg.model_id}" not in registry`);
    }
    const success = await pi.setModel(model);
    if (!success) throw new Error("no auth configured for this model");
    // `pi.setModel` only sets the LIVE model — it does NOT persist. Without
    // this, a model picked from the app reverts to the saved default on the
    // next Pi/daemon restart (the TUI persists because AgentSession.setModel
    // writes the default; this path doesn't). `onPersist` writes the new
    // default so the app's choice survives. Best-effort — the caller's writer
    // must not throw, so a failed settings write never fails the model change.
    onPersist?.(model.provider, model.id);
  });
}

export function handleListModels(
  ctx: ActionCtx | null,
  reg: ActionModelRegistry,
  sender: ActionReplySender,
  msg: ListModelsMsg,
): Promise<void> {
  // refresh() can throw if `models.json` is malformed — wrap in try so the
  // app gets an explicit error reply instead of a silent drop.
  return (async () => {
    try {
    // Prefer Pi's LIVE session registry when available so the app sees models
    // registered dynamically by extensions via `pi.registerProvider(...)`.
    // Fall back to remote-pi's own disk-backed registry when no ctx exists.
    const liveReg = ctx?.modelRegistry ?? reg;
    // Plan/31: the host registry's refresh() is ASYNC — it recomposes the
    // catalog and runs the availability pass (checkAuth per provider) before
    // snapshot.available is rebuilt. Fire-and-forget meant every list read
    // the PRE-refresh snapshot: device-side edits only showed up on the
    // SECOND refresh. Await it, with a timeout so a hung availability pass
    // can never wedge the reply (worst case = old stale-snapshot behavior).
    try {
      const refreshed: unknown = liveReg.refresh();
      if (refreshed && typeof (refreshed as PromiseLike<unknown>).then === "function") {
        await Promise.race([
          Promise.resolve(refreshed as PromiseLike<unknown>),
          new Promise((resolve) => setTimeout(resolve, 8_000)),
        ]);
      }
    } catch {
      // A failed refresh must not mask the (possibly still useful) snapshot.
    }
    const raw = liveReg.getAvailable() as Model<any>[] | PromiseLike<Model<any>[]>;
    const modelsRaw = Array.isArray(raw) ? raw : await raw;
    // Plan/31: belt-and-braces auth visibility — hide providers Pi itself
    // cannot use right now (same hasConfiguredAuth gate as setModel).
    // Inline-key providers (models.json apiKey field) pass, exactly like TUI.
    // Fail-open: if the predicate throws, keep the provider visible.
    const hasAuth = (liveReg as ActionModelRegistry).hasConfiguredAuth;
    const models = (typeof hasAuth === "function"
      ? modelsRaw.filter((m) => {
          try {
            return hasAuth.call(liveReg, m) !== false;
          } catch {
            return true;
          }
        })
      : modelsRaw
    ).map(wireFromModel);
    const current = ctx?.getModel?.();
    sender.send({
      type: "models_list",
      in_reply_to: msg.id,
      models,
      current: current ? wireFromModel(current) : undefined,
    });
    } catch (e) {
      sender.send({
        type: "error",
        in_reply_to: msg.id,
        code: "internal_error",
        message: e instanceof Error ? e.message : String(e),
      });
    }
  })();
}

// ── daemon_restart ───────────────────────────────────────────────────────

type DaemonRestartMsg = Extract<ClientMessage, { type: "daemon_restart" }>;

/** Dependencies for `daemon_restart`, injected so tests need no supervisor. */
export interface DaemonRestartDeps {
  /** True while a turn is running — restarting would drop it mid-flight. */
  busy: () => boolean;
  /** 8-hex supervisor id for this daemon's cwd (`daemonIdForCwd`). */
  daemonId: () => string;
  /** Ask the supervisor to restart the daemon. */
  supervisorRestart: (id: string) => Promise<unknown>;
  /** Fallback for hand-launched daemons (no supervisor): re-exec self. */
  selfRestart: () => void;
  /** Delay between the ack and the actual restart so the reply flushes. */
  deferMs?: number;
}

/** POSIX single-quote, for building the detached relaunch command. */
function shq(s: string): string {
  return "'" + s.replaceAll("'", "'\\''") + "'";
}

/**
 * Re-exec this process detached (same cwd/env) then exit — the reload path
 * for daemons launched by hand instead of `pi-supervisord`. A TUI-hosted
 * daemon cannot relaunch as a TUI (no terminal in the detached child), and
 * `pi --mode rpc` is exactly the headless shape the supervisor spawns, so
 * interactive daemons come back as headless RPC daemons; supervisor
 * children (already rpc) keep their original argv.
 *
 * The child is launched through a detached intermediate shell with nohup so
 * it owns no pipe from this (dying) process, and its output lands in
 * /tmp/remote-pi-selfrestart.log for post-mortem.
 */
export function selfRestartProcess(): void {
  const args = [...process.argv.slice(1)];
  const isRpcChild = args.some(
    (a, i) => a === "--mode" && args[i + 1] === "rpc",
  );
  if (!isRpcChild) args.push("--mode", "rpc");
  const argv0 = process.argv[0] ?? "pi";
  const inner =
    `tail -f /dev/null | exec ${shq(argv0)} ${args.map(shq).join(" ")}`;
  const script =
    `cd ${shq(process.cwd())} && nohup bash -c ${shq(inner)} >> /tmp/remote-pi-selfrestart.log 2>&1 &\n` +
    `echo "[$(date +%T)] selfrestart child=$! argv0=${shq(argv0)} args=${shq(args.join(" "))}" >> /tmp/remote-pi-selfrestart.log\n`;
  const child = spawn("/bin/bash", ["-c", script], {
    cwd: process.cwd(),
    detached: true,
    stdio: "ignore",
    env: process.env,
  });
  child.unref();
  setTimeout(() => process.exit(0), 250);
}

/**
 * `daemon_restart` — reload the daemon so on-disk changes take effect
 * (extension dist rebuilds, settings.json edits, pi-zcode account
 * registration). The ack must reach the client BEFORE the process dies,
 * so this handler only validates + acks and defers the restart by
 * `deferMs` (default 1200ms). Supervisor restart resets crash backoff and
 * respawns with the fleet's extension path; without a supervisor we
 * re-exec ourselves detached and exit.
 */
export async function handleDaemonRestart(
  sender: ActionReplySender,
  msg: DaemonRestartMsg,
  deps: DaemonRestartDeps,
): Promise<void> {
  try {
    if (deps.busy()) throw new Error("daemon is working — cancel the turn first");
    const id = deps.daemonId();
    ok(sender, msg, "daemon_restart");
    setTimeout(() => {
      void deps
        .supervisorRestart(id)
        .catch((e: unknown) => {
          if (e instanceof SupervisorOfflineError) {
            deps.selfRestart();
            return;
          }
          console.error("[remote-pi] daemon_restart failed:", e);
        });
    }, deps.deferMs ?? 1200);
  } catch (e) {
    fail(sender, msg, "daemon_restart", e);
  }
}

