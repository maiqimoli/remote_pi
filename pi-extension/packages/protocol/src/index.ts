/**
 * @remote-pi/protocol — single source of truth for the remote-pi wire protocol.
 *
 * Every frame that crosses a transport (relay WebSocket, local UDS broker,
 * cockpit pipe) is declared here as a zod schema. TypeScript types are
 * inferred from the schemas (no hand-written duplicates), and
 * `pnpm gen:schema` emits canonical JSON Schema for the Rust relay and the
 * Flutter app under `schema/`.
 *
 * Rules:
 *  - JSON field names are snake_case at the frame level, EXCEPT inside the
 *    pi-ask `ask` envelope, which mirrors pi-ask's own camelCase schema
 *    verbatim (see AskAnswerWire below).
 *  - Receivers tolerate unknown fields (zod strips them by default) and
 *    unknown enum-ish strings where the old hand-written types did
 *    (e.g. ErrorCode). Never turn a formerly-optional field required.
 *  - `schema_version` is optional on every top-level frame (additive,
 *    current value PROTOCOL_SCHEMA_VERSION). Old peers ignore it; new
 *    peers accept frames without it.
 */
import { z } from "zod";

/** Bump on wire-visible changes. Optional field on every frame. */
export const PROTOCOL_SCHEMA_VERSION = 2;

const frame = <T extends string, S extends z.ZodRawShape>(type: T, shape: S) =>
  z.object({
    type: z.literal(type),
    schema_version: z.number().int().optional(),
    ...shape,
  });

// ── Shared primitives ─────────────────────────────────────────────────────

export const StreamingBehaviorSchema = z.literal("steer");

export const ThinkingKindSchema = z.literal("thinking");

export const ThinkingLevelSchema = z.enum([
  "off",
  "minimal",
  "low",
  "medium",
  "high",
  "xhigh",
]);

export const ByeReasonSchema = z.enum(["peer_stop", "session_replaced", "shutdown"]);

export const PairErrorCodeSchema = z.enum([
  "token_expired",
  "token_consumed",
  "token_unknown",
  "internal_error",
]);

/** Plan/30 — one inline image attachment on a user_message. */
export const WireImageSchema = z.object({
  /** Base64-encoded image bytes (compressed app-side). */
  data: z.string(),
  /** MIME type, e.g. "image/jpeg". Maps to the SDK's mimeType. */
  mime: z.string(),
});

export const UsageSchema = z.object({
  input_tokens: z.number(),
  output_tokens: z.number(),
});

export const QueuedMessageItemSchema = z.object({
  id: z.string(),
  text: z.string(),
  editable: z.boolean(),
  created_at: z.number(),
});

/** Plan/28 — wire shape for one model entry in the app's model picker. */
export const WireModelSchema = z.object({
  /** Stable identifier inside the provider's catalog, e.g. "claude-opus-4-7". */
  id: z.string(),
  /** Display name for the picker row, e.g. "Claude Opus 4.7". */
  name: z.string(),
  /** Provider slug, e.g. "anthropic", "openai". */
  provider: z.string(),
  /** Whether the model supports the thinking surface. */
  reasoning: z.boolean(),
  /** Context window in tokens, for the picker subtitle. */
  context_window: z.number(),
  /** Plan/30 — true when the model accepts image input. */
  vision: z.boolean(),
});

// ── KnownErrorCode / ErrorCode ────────────────────────────────────────────

export const KnownErrorCodeSchema = z.enum([
  "tool_approval_required",
  "invalid_message",
  "unsupported_type",
  "too_large",
  "rate_limited",
  "timeout",
  "internal_error",
]);

/** Open enum for forward-compat: receivers tolerate unknown codes. */
export const ErrorCodeSchema = z.string();

// ── Plan/57 — extension_ui bridge (pi-ask envelope) ──────────────────────

export const ExtensionUiMethodSchema = z.enum(["select", "confirm", "input", "editor", "notify"]);

export const AskQuestionWireTypeSchema = z.enum(["single", "multi", "preview"]);

export const AskOptionWireSchema = z.object({
  value: z.string(),
  label: z.string(),
  description: z.string().optional(),
  /** Preview-pane content (preview questions only). */
  preview: z.string().optional(),
  /** pi-ask addition: option allows freeform custom entry. */
  freeform: z.boolean().optional(),
});

export const AskQuestionWireSchema = z.object({
  id: z.string(),
  label: z.string(),
  prompt: z.string(),
  type: AskQuestionWireTypeSchema,
  required: z.boolean(),
  /** pi-ask addition: type actually presented after live toggle / policy. */
  presentedType: AskQuestionWireTypeSchema.optional(),
  /** pi-ask addition: type originally requested by the model. */
  requestedType: AskQuestionWireTypeSchema.optional(),
  options: z.array(AskOptionWireSchema),
});

/** Optional pi-ask enrichment on an extension_ui_request. */
export const AskEnrichmentWireSchema = z.object({
  flow_id: z.string(),
  tool_call_id: z.string().nullable(),
  /** pi-ask RemoteAskSource: "tool" | "answer" | "answer:again" | "ask:replay". */
  source: z.string(),
  title: z.string().nullable(),
  questions: z.array(AskQuestionWireSchema),
});

/** pi-ask RemoteAskAnswer — one question's answered parts.
 *
 *  CASING EXCEPTION: keys mirror pi-ask's own schema VERBATIM (camelCase)
 *  so the bridge forwards the response without a remap pass. */
export const AskAnswerWireSchema = z.object({
  values: z.array(z.string()).optional(),
  customText: z.string().optional(),
  note: z.string().optional(),
  optionNotes: z.record(z.string(), z.string()).optional(),
});

export const AskResponseEnrichmentWireSchema = z.union([
  z.object({
    flow_id: z.string(),
    kind: z.literal("answer"),
    mode: z.enum(["submit", "elaborate"]).optional(),
    answers: z.record(z.string(), AskAnswerWireSchema),
  }),
  z.object({
    flow_id: z.string(),
    kind: z.literal("cancel"),
  }),
]);

// ── ExtensionUiRequestWire (ServerMessage side) ──────────────────────────

export const ExtensionUiRequestVariants = [
  frame("extension_ui_request", {
    id: z.string(),
    method: z.literal("select"),
    title: z.string().optional(),
    options: z.array(z.string()),
    ask: AskEnrichmentWireSchema.optional(),
  }),
  frame("extension_ui_request", {
    id: z.string(),
    method: z.literal("confirm"),
    title: z.string(),
    message: z.string(),
    ask: AskEnrichmentWireSchema.optional(),
  }),
  frame("extension_ui_request", {
    id: z.string(),
    method: z.literal("input"),
    title: z.string().optional(),
    placeholder: z.string().optional(),
    ask: AskEnrichmentWireSchema.optional(),
  }),
  frame("extension_ui_request", {
    id: z.string(),
    method: z.literal("editor"),
    title: z.string(),
    prefill: z.string().optional(),
    ask: AskEnrichmentWireSchema.optional(),
  }),
  frame("extension_ui_request", {
    id: z.string(),
    method: z.literal("notify"),
    message: z.string(),
    notify_type: z.enum(["info", "warning", "error"]).optional(),
  }),
];

export const ExtensionUiRequestWireSchema = z.union(ExtensionUiRequestVariants);

// ── ExtensionUiResponseWire (ClientMessage side) ─────────────────────────
// NOT cleanly discriminated: routing keys off ask.kind BEFORE any
// discriminator is read. Union order encodes that precedence — value /
// confirmed / cancelled variants first, rich pi-ask answer last.

export const ExtensionUiResponseVariants = [
  frame("extension_ui_response", {
    id: z.string(),
    value: z.string(),
    ask: AskResponseEnrichmentWireSchema.optional(),
  }),
  frame("extension_ui_response", {
    id: z.string(),
    confirmed: z.boolean(),
    ask: AskResponseEnrichmentWireSchema.optional(),
  }),
  frame("extension_ui_response", {
    id: z.string(),
    cancelled: z.literal(true),
    ask: AskResponseEnrichmentWireSchema.optional(),
  }),
  // Rich pi-ask answer: submits ONLY the envelope — the structured answers
  // supersede value/confirmed/cancelled.
  frame("extension_ui_response", {
    id: z.string(),
    ask: AskResponseEnrichmentWireSchema,
  }),
];

export const ExtensionUiResponseWireSchema = z.union(ExtensionUiResponseVariants);

// ── ClientMessage (app / cockpit → pi) ───────────────────────────────────

export const ActionNameSchema = z.enum(["session_new", "session_compact", "model_set", "thinking_set", "daemon_restart"]);

export const ClientMessageVariants = [
  frame("pair_request", { id: z.string(), token: z.string(), device_name: z.string() }),
  // Plan/30: optional images carry inline base64 attachments.
  frame("user_message", {
    id: z.string(),
    text: z.string(),
    images: z.array(WireImageSchema).optional(),
    streaming_behavior: StreamingBehaviorSchema.optional(),
  }),
  frame("queued_message_set", { id: z.string(), text: z.string() }),
  frame("queued_message_clear", { id: z.string(), target_id: z.string().optional() }),
  frame("approve_tool", { id: z.string(), tool_call_id: z.string(), decision: z.enum(["allow", "deny"]) }),
  // Item 9 — per-device permission tiers (policy.json "devices").
  frame("device_policy_set", { id: z.string(), device_id: z.string(), role: z.enum(["readonly", "chat", "tools", "full"]), tool_confirm: z.boolean().optional() }),
  frame("device_policy_get", { id: z.string() }),
  // Item 6 — @ file picker: list the session workspace cwd (relative
  // names only; the Pi resolves against the active room's cwd).
  frame("fs_list", { id: z.string(), path: z.string().optional() }),
  frame("cancel", { id: z.string(), target_id: z.string() }),
  // LOCAL PATCH (room scoping): the room the app is currently viewing.
  frame("ping", { id: z.string(), room: z.string().optional() }),
  frame("session_sync", {
    id: z.string(),
    limit: z.number().int().optional(),
    // Plan/115 — opt in to task progress only for this exact room.
    task_progress_room: z.string().min(1).optional(),
  }),
  // Plan/28 — typed app actions on the paired Pi session.
  frame("session_new", { id: z.string() }),
  frame("session_compact", { id: z.string() }),
  frame("model_set", { id: z.string(), provider: z.string(), model_id: z.string() }),
  frame("thinking_set", { id: z.string(), level: ThinkingLevelSchema }),
  frame("list_models", { id: z.string() }),
  // Reload the daemon process so on-disk changes (dist rebuild, settings,
  // pi-zcode registration) take effect without touching the machine.
  frame("daemon_restart", { id: z.string() }),
  ...ExtensionUiResponseVariants,
];

export const ClientMessageSchema = z.union(ClientMessageVariants);

// ── SessionHistoryEvent ──────────────────────────────────────────────────

export const SessionHistoryEventVariants = [
  frame("user_input", { ts: z.number(), id: z.string(), text: z.string(), images: z.array(WireImageSchema).optional() }),
  frame("tool_request", {
    ts: z.number(),
    tool_call_id: z.string(),
    tool: z.string(),
    args: z.record(z.string(), z.unknown()),
  }),
  frame("tool_result", {
    ts: z.number(),
    tool_call_id: z.string(),
    result: z.unknown().optional(),
    error: z.string().optional(),
  }),
  frame("agent_message", {
    ts: z.number(),
    in_reply_to: z.string(),
    text: z.string(),
    kind: ThinkingKindSchema.optional(),
    usage: UsageSchema.optional(),
  }),
  // Plan/32 — context-compaction marker, replayed in history.
  frame("compaction", { ts: z.number(), summary: z.string(), tokens_before: z.number() }),
];

export const SessionHistoryEventSchema = z.union(SessionHistoryEventVariants);

// Plan/115 — bounded replacement snapshots, not chat history or session state.
export const TASK_PROGRESS_MAX_RUNS = 16;
export const TASK_PROGRESS_MAX_STAGES = 16;
const TaskProgressIdSchema = z.string().regex(/^[0-9a-f]{32}$/);
const TaskProgressStateSchema = z.enum([
  "queued", "running", "complete", "failed", "paused", "stopped", "rejected", "unknown",
]);
const TaskProgressStageSchema = z.object({
  id: TaskProgressIdSchema,
  state: TaskProgressStateSchema,
  label: z.string().max(16),
});
const TaskProgressRunSchema = z.object({
  id: TaskProgressIdSchema,
  state: TaskProgressStateSchema,
  label: z.string().max(16),
  stages: z.array(TaskProgressStageSchema).max(TASK_PROGRESS_MAX_STAGES),
});

// ── ServerMessage (pi → app / cockpit) ───────────────────────────────────

export const HarnessInfoSchema = z.object({
  name: z.string(),
  version: z.string(),
});

export const ServerMessageVariants = [
  frame("pair_ok", {
    in_reply_to: z.string(),
    session_name: z.string(),
    session_started_at: z.number(),
    room_id: z.string(),
    // Plan/27 Wave A — identifies the host coding agent. Optional so
    // app-side parsing tolerates older Pi builds.
    harness: HarnessInfoSchema.optional(),
    // os.hostname() of the machine the Pi runs on.
    hostname: z.string().optional(),
  }),
  frame("pair_error", { in_reply_to: z.string(), code: PairErrorCodeSchema, message: z.string() }),
  frame("user_input", { id: z.string(), text: z.string(), streaming_behavior: StreamingBehaviorSchema.optional() }),
  // Echo of an app-originated user_message, broadcast to every owner.
  frame("user_message", {
    id: z.string(),
    text: z.string(),
    images: z.array(WireImageSchema).optional(),
    streaming_behavior: StreamingBehaviorSchema.optional(),
  }),
  frame("queued_message_state", {
    id: z.string().optional(),
    text: z.string().optional(),
    items: z.array(QueuedMessageItemSchema).optional(),
  }),
  frame("steer_consumed", { id: z.string() }),
  frame("agent_chunk", {
    in_reply_to: z.string(),
    delta: z.string(),
    kind: ThinkingKindSchema.optional(),
  }),
  frame("agent_done", { in_reply_to: z.string(), usage: UsageSchema.optional() }),
  frame("agent_message", { in_reply_to: z.string(), text: z.string(), usage: UsageSchema.optional() }),
  // Plan/32 — pushed after a context compaction (live + replayed).
  frame("compaction", { summary: z.string(), tokens_before: z.number(), ts: z.number().optional() }),
  frame("tool_request", { tool_call_id: z.string(), tool: z.string(), args: z.record(z.string(), z.unknown()) }),
  frame("tool_result", { tool_call_id: z.string(), result: z.unknown().optional(), error: z.string().optional() }),
  frame("error", { in_reply_to: z.string().optional(), code: ErrorCodeSchema, message: z.string() }),
  frame("cancelled", { in_reply_to: z.string(), target_id: z.string() }),
  frame("pong", { in_reply_to: z.string() }),
  frame("bye", { reason: ByeReasonSchema }),
  frame("session_history", {
    in_reply_to: z.string(),
    session_started_at: z.number(),
    events: z.array(SessionHistoryEventSchema),
    eos: z.boolean(),
    truncated: z.boolean(),
  }),
  frame("task_progress", {
    room: z.string().min(1),
    session_id: TaskProgressIdSchema,
    in_reply_to: z.string().optional(),
    runs: z.array(TaskProgressRunSchema).max(TASK_PROGRESS_MAX_RUNS),
  }),
  // Plan/28 — replies for typed app actions.
  frame("action_ok", { in_reply_to: z.string(), action: ActionNameSchema }),
  frame("action_error", { in_reply_to: z.string(), action: ActionNameSchema, error: z.string() }),
  frame("models_list", { in_reply_to: z.string(), models: z.array(WireModelSchema), current: WireModelSchema.optional() }),
  // Item 9 — per-device policy: current tiers pushed on set and on get.
  frame("policy_current", { in_reply_to: z.string().optional(), devices: z.array(z.object({ id: z.string(), role: z.enum(["readonly", "chat", "tools", "full"]), tool_confirm: z.boolean().optional() })) }),
  frame("fs_list_result", { in_reply_to: z.string().optional(), cwd: z.string(), entries: z.array(z.object({ name: z.string(), dir: z.boolean() })) }),
  ...ExtensionUiRequestVariants,
];

export const ServerMessageSchema = z.union(ServerMessageVariants);

// ── Mesh membership wire schemas (plan/24) ───────────────────────────────
// Wire shape is snake_case; the TS mesh module exposes camelCase and
// converts at the (de)serialization boundary. owner_pk is base64 of the
// raw 32-byte Ed25519 key; blob/sig are base64 of the canonical JSON and
// its 64-byte Ed25519 signature.

export const MeshMemberWireSchema = z.object({
  remote_epk: z.string(),
  relay_url: z.string(),
  paired_at: z.string(),
  // null is accepted and treated as absent — matches the hand-rolled
  // verifier this schema replaced (relays send null for cleared nicknames).
  nickname: z.string().nullish(),
});

export const MeshHeaderWireSchema = z.object({
  version: z.number().int(),
  issued_at: z.number().int(),
  owner_pk: z.string(),
  members: z.array(MeshMemberWireSchema),
});

export const MeshEnvelopeWireSchema = z.object({
  blob: z.string(),
  sig: z.string(),
});

// ── Relay control plane (presence / rooms) ───────────────────────────────
// Frames exchanged with the relay for presence tracking and room (cwd-scoped
// session) announcements. These are a third frame family — neither
// ClientMessage nor ServerMessage — and historically lived only as hand
// structs in the relay and rooms.ts. Covered by fixtures
// presence*.jsonl / rooms*.jsonl / room_*.jsonl / peer_*.jsonl.

/** plan/74 W1: compact quota trend — a coarse down-sample of the local
 *  history so the app tile can draw a sparkline without asking for the
 *  whole series. Bounded on purpose: at most 24 buckets, each 0..100 pct
 *  of `total` (or of the first bucket's baseline when total is unknown).
 *  Never put a full sample log on the wire. */
export const QuotaTrendWireSchema = z.object({
  /** Bucket span in seconds (e.g. 3600 = one hour per bucket). */
  span: z.number().optional(),
  /** Percent remaining per bucket, oldest → newest, values 0..100. */
  pct: z.array(z.number()).max(24),
});

/** plan/73: provider quota snapshot carried inside room meta. Every field
 *  is optional — senders publish partial balance info and consumers treat
 *  missing fields as unknown. window="plan" = whole-plan bucket (no
 *  rolling window). */
export const QuotaWireSchema = z.object({
  remaining: z.number().optional(),
  total: z.number().optional(),
  unit: z.enum(["tokens", "prompts"]).optional(),
  window: z.enum(["5h", "day", "month", "plan"]).optional(),
  updated_at: z.number().optional(),
  /** plan/74 W1 — coarse sparkline buckets (max 24). Absent = no history. */
  trend: QuotaTrendWireSchema.optional(),
});

/** Room metadata as carried on the relay control plane: `room_meta_update`
 *  (pi → relay) and `room_meta_updated` (relay → peers) share this
 *  merge-patch shape — the relay's RoomMeta/RoomMetaPatch pair consumes it.
 *  Semantics: absent key = unchanged, present key = wholesale replace, so
 *  meta.quota absent = quota unchanged, meta.quota present = replaces the
 *  whole quota object, meta.quota null = explicit clear (tile drops it). Legacy keys (model/working/thinking/…) keep flowing
 *  untyped via the open additionalProperties (was: bare string record). */
export const RoomMetaWireSchema = z.looseObject({
  quota: QuotaWireSchema.nullable().optional(),
});

export const RoomRowWireSchema = z.object({
  room_id: z.string(),
  name: z.string().nullish(),
  cwd: z.string(),
  started_at: z.number(),
});

export const PresenceStateWireSchema = z.object({
  peer: z.string(),
  online: z.boolean(),
  since_ts: z.number().nullable(),
  /** plan/15 LAN-direct probing: the peer's advertised listener (ip:port),
   *  when it shared one in its relay hello. Absent = unknown/none. */
  lan_addr: z.string().optional(),
});

export const RelayControlMessageVariants = [
  frame("peer_online", { peer: z.string(), lan_addr: z.string().optional() }),
  frame("peer_offline", { peer: z.string(), since_ts: z.number() }),
  frame("presence", { states: z.array(PresenceStateWireSchema) }),
  frame("presence_check", { peers: z.array(z.string()) }),
  frame("rooms", { peer: z.string(), rooms: z.array(RoomRowWireSchema) }),
  frame("rooms_check", { peers: z.array(z.string()) }),
  frame("room_announced", {
    peer: z.string(),
    room_id: z.string(),
    name: z.string().nullish(),
    cwd: z.string(),
    started_at: z.number(),
  }),
  frame("room_ended", { peer: z.string(), room_id: z.string(), since_ts: z.number() }),
  frame("room_meta_updated", {
    peer: z.string(),
    room_id: z.string(),
    meta: RoomMetaWireSchema,
  }),
  frame("subscribe_presence", { peers: z.array(z.string()) }),
  frame("unsubscribe_presence", { peers: z.array(z.string()) }),
  frame("subscribe_rooms", { peers: z.array(z.string()) }),
  frame("unsubscribe_rooms", { peers: z.array(z.string()) }),
];

export const RelayControlMessageSchema = z.union(RelayControlMessageVariants);

export type RoomRowWire = z.infer<typeof RoomRowWireSchema>;
export type PresenceStateWire = z.infer<typeof PresenceStateWireSchema>;
export type RelayControlMessage = z.infer<typeof RelayControlMessageSchema>;
export type RoomMetaWire = z.infer<typeof RoomMetaWireSchema>;
export type QuotaWire = z.infer<typeof QuotaWireSchema>;
export type QuotaTrendWire = z.infer<typeof QuotaTrendWireSchema>;
// ── Inferred TS types (the protocol's public vocabulary) ─────────────────

export type PairErrorCode = z.infer<typeof PairErrorCodeSchema>;
export type StreamingBehavior = z.infer<typeof StreamingBehaviorSchema>;
export type QueuedMessageItem = z.infer<typeof QueuedMessageItemSchema>;
export type ExtensionUiMethod = z.infer<typeof ExtensionUiMethodSchema>;
export type AskQuestionWireType = z.infer<typeof AskQuestionWireTypeSchema>;
export type AskOptionWire = z.infer<typeof AskOptionWireSchema>;
export type ThinkingKind = z.infer<typeof ThinkingKindSchema>;
export type AskQuestionWire = z.infer<typeof AskQuestionWireSchema>;
export type AskEnrichmentWire = z.infer<typeof AskEnrichmentWireSchema>;
export type AskAnswerWire = z.infer<typeof AskAnswerWireSchema>;
export type AskResponseEnrichmentWire = z.infer<typeof AskResponseEnrichmentWireSchema>;
export type ExtensionUiRequestWire = z.infer<typeof ExtensionUiRequestWireSchema>;
export type ExtensionUiResponseWire = z.infer<typeof ExtensionUiResponseWireSchema>;
export type ClientMessage = z.infer<typeof ClientMessageSchema>;
export type WireImage = z.infer<typeof WireImageSchema>;
export type Usage = z.infer<typeof UsageSchema>;
export type KnownErrorCode = z.infer<typeof KnownErrorCodeSchema>;
export type ErrorCode = z.infer<typeof ErrorCodeSchema>;
export type SessionHistoryEvent = z.infer<typeof SessionHistoryEventSchema>;
export type ServerMessage = z.infer<typeof ServerMessageSchema>;
export type TaskProgressMessage = Extract<ServerMessage, { type: "task_progress" }>;
export type ActionName = z.infer<typeof ActionNameSchema>;
export type ThinkingLevel = z.infer<typeof ThinkingLevelSchema>;
export type WireModel = z.infer<typeof WireModelSchema>;
export type ByeReason = z.infer<typeof ByeReasonSchema>;
export type MeshMemberWire = z.infer<typeof MeshMemberWireSchema>;
export type MeshHeaderWire = z.infer<typeof MeshHeaderWireSchema>;
export type MeshEnvelopeWire = z.infer<typeof MeshEnvelopeWireSchema>;

// ── Frame-type registries (single source for codec whitelists) ───────────

function extractFrameTypes(union: { options: readonly unknown[] }): string[] {
  const out = new Set<string>();
  for (const opt of union.options) {
    const lit = (opt as { shape?: { type?: { values?: readonly unknown[] } } }).shape?.type;
    for (const v of lit?.values ?? []) out.add(String(v));
  }
  return [...out];
}

/** Every ClientMessage discriminator value, derived from the schema. */
export const CLIENT_MESSAGE_TYPES: readonly string[] = extractFrameTypes(
  ClientMessageSchema as unknown as { options: readonly unknown[] },
);

/** Every ServerMessage discriminator value, derived from the schema. */
export const SERVER_MESSAGE_TYPES: readonly string[] = extractFrameTypes(
  ServerMessageSchema as unknown as { options: readonly unknown[] },
);

/** Relay control-plane (presence/rooms) frame types, derived from the schema. */
export const RELAY_CONTROL_TYPES: readonly string[] = extractFrameTypes(
  RelayControlMessageSchema as unknown as { options: readonly unknown[] },
);
