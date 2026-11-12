// Plan/57 — Bridge @eko24ive/pi-ask clarification flows to the paired app over
// the extension_ui_request/response contract.
//
// pi-ask (when installed) runs ask_user in the Pi TUI on the desktop AND emits
// a same-process event contract on `pi.events` (docs/remote-events.md):
//
//   @eko24ive/pi-ask:started      { flowId, toolCallId?, source, title?, questions[] }
//   @eko24ive/pi-ask:submit       { requestId, flowId, response }   // we emit this
//   @eko24ive/pi-ask:submit-result{ requestId, flowId, ok, error? } // pi-ask emits
//   @eko24ive/pi-ask:completed    { flowId, result }
//
// This module subscribes to those events and translates them into the SDK's
// extension_ui_request/response wire shapes (mirrored from
// `pi --mode rpc`'s RpcExtensionUIRequest/Response) so the mobile app renders
// ask_user natively. pi-ask's richer schema rides in an optional `ask` envelope.
//
// Inert when pi-ask is absent: no events fire, nothing breaks. ask_user without
// pi-ask doesn't exist, so this bridge is strictly opt-in.

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import type { PlainPeerChannel } from "./transport/peer_channel.js";
import type {
  AskAnswerWire,
  AskEnrichmentWire,
  AskOptionWire,
  AskQuestionWire,
  AskQuestionWireType,
  AskResponseEnrichmentWire,
  ExtensionUiResponseWire,
  ServerMessage,
} from "./protocol/types.js";

const PI_ASK_STARTED = "@eko24ive/pi-ask:started";
const PI_ASK_COMPLETED = "@eko24ive/pi-ask:completed";
const PI_ASK_SUBMIT = "@eko24ive/pi-ask:submit";
const PI_ASK_SUBMIT_RESULT = "@eko24ive/pi-ask:submit-result";

// LOCAL PATCH 2026-11-12: adapter for @juicesharp/rpiv-ask-user-question.
// This machine runs rpiv's ask_user (event contract `rpiv:ask-user:*`), not
// @eko24ive/pi-ask. The listeners below map rpiv prompt/answer-result/blocked
// onto the same extension_ui_request surface so the paired app renders BOTH
// ask_user providers identically, and emits `rpiv:ask-user:answer` to feed
// the app answers back. Re-applying after a remote-pi upgrade is a no-op if
// upstream absorbs this contract.
const RPIV_PROMPT = "rpiv:ask-user:prompt";
const RPIV_ANSWER = "rpiv:ask-user:answer";
const RPIV_RESULT = "rpiv:ask-user:answer-result";
const RPIV_BLOCKED = "rpiv:ask-user:blocked";

/** Drop a flow from `activeFlows` if pi-ask never resolves it (e.g. a flow
 *  disposed on session_shutdown — pi-ask does not emit `completed` for those).
 *  Bounds memory; generous vs. a human answer time. */
const FLOW_TTL_MS = 10 * 60 * 1000;

/** Minimal view of `pi.events` this bridge needs. */
type EventBus = ExtensionAPI["events"];

/** One ask_user flow we've surfaced to the app and are awaiting an answer for. */
interface ActiveFlow {
  flowId: string;
  toolCallId: string | null;
  source: string;
  title: string | null;
  questions: AskQuestionWire[];
  /** LOCAL PATCH v2: present only on rpiv-owned flows — the RAW prompt
   *  questions, kept because answer routing maps app values back to option
   *  INDEXES against this original shape (rpiv has no option values). */
  rpivQuestions?: RpivQuestion[];
}

/** Raw rpiv prompt question (third-party shape, defensive-optional):
 *  { question, header, multiSelect, options:[{label, description?,
 *  hasPreview?}] } — no id and no option value, so ids are positional and
 *  option values fall back to the label. */
interface RpivOption {
  label?: string;
  description?: string;
  preview?: string;
}

interface RpivQuestion {
  question?: string;
  header?: string;
  multiSelect?: boolean;
  id?: string;
  options?: Array<RpivOption | null | undefined>;
}

export interface ExtensionUiBridge {
  /** Route an inbound `extension_ui_response` from a peer back to pi-ask. */
  respond(msg: ExtensionUiResponseWire): void;
  /**
   * Requests for flows still awaiting an answer, for `session_sync` to replay.
   *
   * The `started` broadcast fires exactly once. A peer that connects *after*
   * a flow opened never saw it: history replayed, but the interactive frame
   * did not, so the phone showed the ask_user tool call as plain text while
   * the desktop sat blocked on the TUI dialog. Replaying on sync closes that
   * hole — the common real-world case is the agent asking while the app is
   * closed.
   */
  pendingRequests(): ServerMessage[];
  /** Drop all subscriptions + state (best-effort teardown). */
  dispose(): void;
}

/**
 * Wire pi-ask's event contract to the relay's extension_ui_request/response
 * frames. Returns `null` only if the SDK exposes no usable `events` bus (defensive
 * — modern Pi always has one); callers stay null-safe.
 */
export function createExtensionUiBridge(
  pi: ExtensionAPI,
  broadcast: (msg: ServerMessage) => void,
): ExtensionUiBridge | null {
  const eventsRaw = (pi as { events?: EventBus }).events;
  if (
    !eventsRaw ||
    typeof eventsRaw.on !== "function" ||
    typeof eventsRaw.emit !== "function"
  ) {
    return null;
  }
  // Assign to a freshly-typed const so the narrowed (non-undefined) type is
  // preserved inside nested closures below (TS re-widens the raw capture).
  const events: EventBus = eventsRaw;

  // flowId → flow. Kept so a label-only (degraded) response can map back to the
  // option value, and so completed/submit-result can be tolerated if they arrive
  // after the app already answered.
  const activeFlows = new Map<string, ActiveFlow>();
  // Per-flow TTL timers (FLOW_TTL_MS). pi-ask disposes flows on session_shutdown
  // WITHOUT emitting `completed`, so without this the `activeFlows` map would
  // leak one entry per abandoned flow. Bounded, defensive.
  const flowTimers = new Map<string, ReturnType<typeof setTimeout>>();

  // LOCAL PATCH v2 (rpiv): flow ids owned by @juicesharp/rpiv-ask-user-question
  // plus unsubscribe handles for its listeners (torn down in dispose()).
  const rpivFlows = new Set<string>();
  const rpivUnsubs: Array<() => void> = [];

  function clearFlowTtl(flowId: string): void {
    const t = flowTimers.get(flowId);
    if (t !== undefined) {
      clearTimeout(t);
      flowTimers.delete(flowId);
    }
  }
  function armFlowTtl(flowId: string): void {
    clearFlowTtl(flowId);
    flowTimers.set(
      flowId,
      setTimeout(() => {
        if (!activeFlows.delete(flowId)) return; // already resolved
        flowTimers.delete(flowId);
        // Tell the app the bridge forgot this flow instead of stranding its
        // modal silently: a matching WARNING notify keeps the modal open with
        // a retry hint. Rich clients can still retry (the response carries
        // flow_id and pi-ask's flow may still be pending on the desktop);
        // degraded clients at least get closure.
        broadcast({
          type: "extension_ui_request",
          id: flowId,
          method: "notify",
          message:
            "Clarification expired on the bridge — retry or answer on desktop.",
          notify_type: "warning",
        });
      }, FLOW_TTL_MS),
    );
  }

  const unsubStarted = events.on(PI_ASK_STARTED, (raw: unknown) => {
    const event = parseStartedEvent(raw);
    if (!event) return;
    const flow: ActiveFlow = {
      flowId: event.flowId,
      toolCallId: event.toolCallId ?? null,
      source: event.source ?? "tool",
      title: event.title ?? null,
      questions: event.questions,
    };
    activeFlows.set(flow.flowId, flow);
    armFlowTtl(flow.flowId);
    broadcast(requestForFlow(flow));
  });

  const unsubCompleted = events.on(PI_ASK_COMPLETED, (raw: unknown) => {
    const e = raw as { version?: number; flowId?: unknown } | null;
    if (!e || e.version !== 1 || typeof e.flowId !== "string") return;
    const flowId = e.flowId;
    clearFlowTtl(flowId);
    activeFlows.delete(flowId);
    // Same id as the originating request (the flowId). The app treats a `notify`
    // whose id matches an open interactive request as "that flow resolved —
    // dismiss it". Covers the non-submitting owner in a multi-owner setup.
    broadcast({
      type: "extension_ui_request",
      id: flowId,
      method: "notify",
      message: "Clarification resolved.",
    });
  });

  // submit-result is per-request feedback. On error (invalid answer / flow
  // gone) surface a warning so the submitting owner can retry. The notify reuses
  // the flowId as its id (same as the originating request) so the app correlates
  // it to its open modal; notify_type "warning" distinguishes it from the
  // `completed` dismiss (same id, absent/other notify_type). Success is covered
  // by `completed`, so ok is a no-op here.
  const unsubResult = events.on(PI_ASK_SUBMIT_RESULT, (raw: unknown) => {
    const e = raw as {
      version?: number;
      requestId?: unknown;
      flowId?: unknown;
      ok?: unknown;
      error?: unknown;
      message?: unknown;
    } | null;
    if (!e || e.version !== 1 || e.ok === true) return;
    const message =
      typeof e.message === "string"
        ? e.message
        : typeof e.error === "string"
          ? e.error
          : "Clarification answer was not accepted.";
    const flowId =
      typeof e.flowId === "string"
        ? e.flowId
        : activeFlows.size === 1
          // Defensive: pi-ask always carries flowId. If it's ever absent, an
          // unambiguous single active flow is a safe attribution; with zero or
          // several, the warning is uncorrelatable and the app ignores
          // unmatched notifies — drop it instead of broadcasting a random id
          // no client can act on.
          ? activeFlows.keys().next().value
          : undefined;
    if (!flowId) return;
    broadcast({
      type: "extension_ui_request",
      id: flowId,
      method: "notify",
      message,
      notify_type: "warning",
    });
  });

  // ── LOCAL PATCH v2: @juicesharp/rpiv-ask-user-question adapter ──────────
  // This machine runs rpiv's ask_user (contract `rpiv:ask-user:*`), not (only)
  // @eko24ive/pi-ask. The listeners below surface rpiv prompts on the same
  // extension_ui_request surface and feed app answers back via
  // `rpiv:ask-user:answer`.

  function rpivResolved(flowId: string, message: string): void {
    clearFlowTtl(flowId);
    activeFlows.delete(flowId);
    rpivFlows.delete(flowId);
    broadcast({
      type: "extension_ui_request",
      id: flowId,
      method: "notify",
      message,
    });
  }

  rpivUnsubs.push(
    events.on(RPIV_PROMPT, (raw: unknown) => {
      if (!isRecord(raw)) return;
      const flowId = typeof raw.toolCallId === "string" ? raw.toolCallId : null;
      if (!flowId || !Array.isArray(raw.questions) || raw.questions.length === 0)
        return;
      const questions = raw.questions as RpivQuestion[];
      const first = questions[0];
      const flow: ActiveFlow = {
        flowId,
        toolCallId: flowId,
        source: "tool",
        // rpiv's request title prefers the short header, then the full text.
        title:
          typeof first?.header === "string" && first.header
            ? first.header
            : typeof first?.question === "string"
              ? first.question
              : null,
        questions: questions.map(rpivQuestionToWire),
        rpivQuestions: questions,
      };
      rpivFlows.add(flowId);
      activeFlows.set(flowId, flow);
      armFlowTtl(flowId);
      // Same rich surface as pi-ask flows: requestForFlow maps every question
      // (label/description/preview) into the ask envelope, so the paired app
      // renders real choice cards instead of a label-only list.
      broadcast(requestForFlow(flow));
    }),
  );

  rpivUnsubs.push(
    events.on(RPIV_RESULT, (raw: unknown) => {
      if (!isRecord(raw)) return;
      let flowId = typeof raw.toolCallId === "string" ? raw.toolCallId : undefined;
      if (raw.ok === true) {
        if (flowId) rpivResolved(flowId, "Clarification resolved.");
        return;
      }
      const detail =
        typeof raw.reason === "string"
          ? raw.reason
          : String(raw.code ?? "rejected");
      if (raw.code === "not_found" && flowId) {
        rpivResolved(flowId, `Clarification closed: ${detail}`);
        return;
      }
      if (!flowId && activeFlows.size === 1)
        flowId = activeFlows.keys().next().value;
      if (!flowId) return;
      broadcast({
        type: "extension_ui_request",
        id: flowId,
        method: "notify",
        message: `Clarification answer was not accepted: ${detail}`,
        notify_type: "warning",
      });
    }),
  );

  rpivUnsubs.push(
    events.on(RPIV_BLOCKED, (raw: unknown) => {
      if (!isRecord(raw) || raw.active !== false) return;
      const flowId = typeof raw.toolCallId === "string" ? raw.toolCallId : null;
      if (!flowId || !rpivFlows.has(flowId) || !activeFlows.has(flowId)) return;
      // Wait ended without a bridge answer (TUI answered/cancelled on desktop).
      rpivResolved(flowId, "Clarification resolved.");
    }),
  );

  function respond(msg: ExtensionUiResponseWire): void {
    const ask = msg.ask;

    // Explicit cancel — with or without the ask envelope. A strict client
    // (no envelope) only carries the request id, which IS the flowId by this
    // bridge's contract; confirm via activeFlows before trusting it.
    if (
      ("cancelled" in msg && msg.cancelled === true) ||
      (ask !== undefined && ask.kind === "cancel")
    ) {
      const flowId =
        ask?.flow_id ?? (activeFlows.has(msg.id) ? msg.id : null);
      if (!flowId) return;
      emitSubmit(msg.id, flowId, { kind: "cancel" });
      return;
    }

    // Rich path: the ask envelope carries the structured answer (option values).
    if (ask !== undefined && ask.kind === "answer") {
      emitSubmit(msg.id, ask.flow_id, {
        kind: "answer",
        mode: ask.mode,
        answers: ask.answers,
      });
      return;
    }

    // Degraded path: a response without the ask envelope (e.g. a generic client
    // that rendered only the SDK `select`). Map the chosen label back to the
    // option value for the flow's first question.
    const flow = activeFlows.get(msg.id);
    if (!flow || flow.questions.length === 0) return;
    const question = flow.questions[0];
    if (!question) return;
    const label = "value" in msg ? String(msg.value) : "";
    // NB: pi-ask's schema doesn't forbid duplicate labels — on a collision the
    // first match wins. Inherent ambiguity of a label-only (degraded) client.
    const match = question.options.find((o) => o.label === label);
    const answers: Record<string, AskAnswerWire> = {
      [question.id]: match
        ? { values: [match.value] }
        : label
          ? { customText: label }
          : {},
    };
    emitSubmit(msg.id, flow.flowId, {
      kind: "answer",
      mode: "submit",
      answers,
    });
  }

  function emitSubmit(
    requestId: string,
    flowId: string,
    response:
      | {
          kind: "answer";
          mode?: "submit" | "elaborate";
          answers: Record<string, AskAnswerWire>;
        }
      | { kind: "cancel" },
  ): void {
    // LOCAL PATCH v2: rpiv-owned flows route to the rpiv answer contract.
    if (rpivFlows.has(flowId)) {
      emitRpivAnswer(flowId, requestId, response);
      return;
    }
    try {
      events.emit(PI_ASK_SUBMIT, {
        version: 1,
        requestId,
        flowId,
        response,
      });
    } catch {
      // pi-ask not installed or bus gone — nothing useful to do; the flow will
      // either resolve locally (desktop TUI) or time out on its own.
    }
  }

  /** LOCAL PATCH v2: map an app answer (rich record or legacy array) back onto
   *  the rpiv `rpiv:ask-user:answer` contract — positional question indexes and
   *  option indexes (rpiv options have no values). Mirrors the dist patch. */
  function emitRpivAnswer(
    flowId: string,
    requestId: string,
    response:
      | {
          kind: "answer";
          mode?: "submit" | "elaborate";
          answers: Record<string, AskAnswerWire> | unknown[];
        }
      | { kind: "cancel" },
  ): void {
    const flow = activeFlows.get(flowId);
    if (!flow) return;
    const questions = flow.rpivQuestions ?? [];
    if (response.kind === "cancel") {
      try {
        events.emit(RPIV_ANSWER, {
          toolCallId: flowId,
          requestId,
          cancel: true,
        });
      } catch {
        /* bus gone */
      }
      return;
    }

    // Answers arrive per question (the app renders every rpiv question and
    // keys them by the positional ids we advertised). Unanswered questions are
    // omitted: rpiv refuses all-or-nothing anyway, and its answer-result
    // warning tells the user to retry.
    const answers: Array<{
      questionIndex: number;
      optionIndexes?: number[];
      text?: string;
    }> = [];
    if (response.kind === "answer" && Array.isArray(response.answers)) {
      // Legacy array form (pi-ask rpc shape): positional, so it can only ever
      // answer the FIRST question. Multi-question flows yield nothing here and
      // fall through to the empty-answer hint below.
      if (questions.length === 1) {
        const values: Array<{ index?: number; label?: string }> = [];
        for (const a of response.answers) {
          if (!isRecord(a)) continue;
          if (Array.isArray(a.optionIndexes))
            values.push(
              ...(a.optionIndexes as number[]).map((i) => ({ index: i })),
            );
          else if (Array.isArray(a.values))
            values.push(...(a.values as unknown[]).map((v) => ({ label: String(v) })));
          else if (typeof a.text === "string") values.push({ label: a.text });
        }
        const options = questions[0]?.options ?? [];
        const indexes: number[] = [];
        let text: string | undefined;
        for (const v of values) {
          if (v.index !== undefined) {
            if (
              Number.isInteger(v.index) &&
              v.index >= 0 &&
              v.index < options.length
            )
              indexes.push(v.index);
            continue;
          }
          const label = v.label ?? "";
          const idx = options.findIndex(
            (o) => (o?.label ?? undefined) === label,
          );
          if (idx >= 0) indexes.push(idx);
          else if (label) text = label; // custom "Type something." row
        }
        if (indexes.length > 0 || text !== undefined) {
          const entry: { questionIndex: number; optionIndexes?: number[]; text?: string } = {
            questionIndex: 0,
          };
          if (indexes.length > 0) entry.optionIndexes = indexes;
          if (text !== undefined) entry.text = text;
          answers.push(entry);
        }
      }
    } else if (response.kind === "answer") {
      // Rich record form { [questionId]: { values?, customText? } } — one rpiv
      // answer entry per answered question, in flow order. Option values match
      // (value ?? label) then label; an unmatched non-empty value degrades to
      // that question's custom text (same leniency as the single-question
      // path).
      const record = response.answers as Record<string, unknown>;
      questions.forEach((question, i) => {
        const q = question ?? {};
        const entry = record[q.id ?? String(i)];
        if (!isRecord(entry)) return;
        const options = Array.isArray(q.options) ? q.options : [];
        const indexes: number[] = [];
        let text: string | undefined;
        if (Array.isArray(entry.values)) {
          for (const rawValue of entry.values) {
            const label = String(rawValue);
            const idx = options.findIndex(
              (o) => (typeof o?.label === "string" ? o.label : undefined) === label,
            );
            if (idx >= 0) indexes.push(idx);
            else if (label) text = label;
          }
        }
        if (typeof entry.customText === "string" && entry.customText)
          text = entry.customText;
        if (indexes.length === 0 && text === undefined) return; // unanswered
        const out: { questionIndex: number; optionIndexes?: number[]; text?: string } = {
          questionIndex: i,
        };
        if (indexes.length > 0) out.optionIndexes = indexes;
        if (text !== undefined) out.text = text;
        answers.push(out);
      });
    }
    if (answers.length === 0) {
      broadcast({
        type: "extension_ui_request",
        id: flowId,
        method: "notify",
        message: "Clarification answer was empty — retry.",
        notify_type: "warning",
      });
      return;
    }
    try {
      events.emit(RPIV_ANSWER, { toolCallId: flowId, requestId, answers });
    } catch {
      /* bus gone */
    }
  }

  return {
    respond,
    // Insertion order = the order the flows opened, so a client replaying more
    // than one renders them oldest-first. pi-ask resolves one flow at a time in
    // practice, so this is a defensive detail rather than a live case.
    pendingRequests: () => [...activeFlows.values()].map(requestForFlow),
    dispose() {
      unsubStarted();
      unsubCompleted();
      unsubResult();
      // LOCAL PATCH v2: release rpiv adapter listeners too.
      for (const un of rpivUnsubs) un();
      rpivUnsubs.length = 0;
      rpivFlows.clear();
      for (const t of flowTimers.values()) clearTimeout(t);
      flowTimers.clear();
      activeFlows.clear();
    },
  };
}

/** Build the single extension_ui_request that represents a whole ask flow. */
function requestForFlow(flow: ActiveFlow): ServerMessage {
  const first = flow.questions[0];
  const title = flow.title ?? first?.prompt ?? "Clarification";
  const options = first ? first.options.map((o) => o.label) : [];
  const ask: AskEnrichmentWire = {
    flow_id: flow.flowId,
    tool_call_id: flow.toolCallId,
    source: flow.source,
    title: flow.title,
    questions: flow.questions,
  };
  // A pure-text question (pi-ask allows an empty options array) degrades to
  // `input` — a strict client renders a text field instead of an empty select.
  if (options.length === 0) {
    return {
      type: "extension_ui_request",
      // One request per flow → reuse the flowId as the correlation id. The
      // app's response carries the same id (and ask.flow_id) for routing.
      id: flow.flowId,
      method: "input",
      title,
      placeholder: first?.prompt,
      ask,
    };
  }
  return {
    type: "extension_ui_request",
    // One request per flow → reuse the flowId as the correlation id. The app's
    // response carries the same id (and ask.flow_id) so the bridge can route.
    id: flow.flowId,
    method: "select",
    title,
    options,
    ask,
  };
}

// ── pi-ask event parsing (defensive — shapes come from a third-party package) ──

interface StartedEvent {
  flowId: string;
  toolCallId?: string;
  source?: string;
  title?: string;
  questions: AskQuestionWire[];
}

function parseStartedEvent(raw: unknown): StartedEvent | null {
  if (!isRecord(raw)) return null;
  if (raw.version !== 1) return null;
  if (typeof raw.flowId !== "string") return null;
  if (!Array.isArray(raw.questions)) return null;
  const questions: AskQuestionWire[] = [];
  for (const q of raw.questions) {
    const parsed = parseQuestion(q);
    if (!parsed) return null;
    questions.push(parsed);
  }
  if (questions.length === 0) return null;
  return {
    flowId: raw.flowId,
    toolCallId: asString(raw.toolCallId),
    source: asString(raw.source),
    title: asString(raw.title),
    questions,
  };
}

function parseQuestion(value: unknown): AskQuestionWire | null {
  if (!isRecord(value)) return null;
  if (typeof value.id !== "string" || typeof value.prompt !== "string") return null;
  if (!Array.isArray(value.options)) return null;
  const options: AskOptionWire[] = [];
  for (const o of value.options) {
    const opt = parseOption(o);
    if (!opt) return null;
    options.push(opt);
  }
  // Empty options is valid: pi-ask's schema has no minItems — a question can be
  // pure text (custom answer only). The request degrades to `input` upstream.
  return {
    id: value.id,
    label: typeof value.label === "string" ? value.label : value.prompt,
    prompt: value.prompt,
    type: asQuestionType(value.type) ?? "single",
    required: value.required === true,
    presentedType: asQuestionType(value.presentedType),
    requestedType: asQuestionType(value.requestedType),
    options,
  };
}

function parseOption(value: unknown): AskOptionWire | null {
  if (!isRecord(value)) return null;
  // pi-ask's schema marks value/label Optional on input, but a started event
  // always carries resolved values. Be lenient: fall back label→value.
  const val = typeof value.value === "string" ? value.value : asString(value.label);
  const label = typeof value.label === "string" ? value.label : val;
  if (!val || !label) return null;
  return {
    value: val,
    label,
    description: asString(value.description),
    preview: asString(value.preview),
    freeform: value.freeform === true ? true : undefined,
  };
}

/** LOCAL PATCH v2: map a raw rpiv prompt question onto the wire shape. rpiv
 *  has no ids and no option values, so ids are positional and option values
 *  fall back to the label — the answer mapper (emitRpivAnswer) reverses this
 *  against the untouched raw questions in ActiveFlow.rpivQuestions. */
function rpivQuestionToWire(q: RpivQuestion, index: number): AskQuestionWire {
  const options: AskOptionWire[] = (q.options ?? [])
    .filter((o): o is RpivOption => !!o)
    .map((o) => ({
      value: o.label ?? "",
      label: o.label ?? "",
      ...(o.description ? { description: String(o.description) } : {}),
      ...(o.preview ? { preview: String(o.preview) } : {}),
    }));
  return {
    id: q.id ?? String(index),
    label:
      typeof q.header === "string" && q.header
        ? q.header
        : typeof q.question === "string" && q.question
          ? q.question
          : `Question ${index + 1}`,
    prompt:
      typeof q.question === "string" && q.question
        ? q.question
        : typeof q.header === "string" && q.header
          ? q.header
          : "",
    type: q.multiSelect ? "multi" : "single",
    required: false,
    options,
  };
}

function asQuestionType(value: unknown): AskQuestionWireType | undefined {
  return value === "single" || value === "multi" || value === "preview"
    ? value
    : undefined;
}

function asString(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

// Re-exported so callers (and tests) can build responses without re-deriving the
// pi-ask response shape.
export type { AskResponseEnrichmentWire, ExtensionUiResponseWire };
