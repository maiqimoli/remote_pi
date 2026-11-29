import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { performance } from "node:perf_hooks";
import type { PeerInfo } from "./broker.js";
import { isBoundedPeerInfo, MAX_NAME_LENGTH, MAX_PEERS_UPDATE_ENTRIES } from "./peer_limits.js";
import type { QuotaWire } from "@remote-pi/protocol";
import { ALLOW_ALL, loadPolicy, policyAuditPath } from "../policy/policy.js";
import { appendPolicyAudit, redactBody } from "../policy/audit.js";
import { policyConfirmer } from "../policy/confirmation.js";
import type { QuotaSample } from "../quota_history.js";
import type { TransportErrorReason } from "./envelope.js";
import type { AckResult, SessionPeer } from "./peer.js";

const NOT_IN_SESSION = "Not in a session. Run /remote-pi join first";
const ACK_TIMEOUT_MS = 5_000;
const LEGACY_REQUEST_TIMEOUT_MS = 30_000;
const LIST_PEERS_TIMEOUT_MS = 2_000;
const QUOTA_HISTORY_DEFAULT = 10;
const QUOTA_HISTORY_MAX = 50;

interface SendInput {
  to: string;
  body: unknown;
  re?: string;
}

interface RequestInput {
  to: string;
  body: unknown;
  timeout_ms?: number;
}

type SendStatus = "received" | "busy" | "denied" | "timeout" | "sent" | "refused";

interface SendDetails {
  status: SendStatus;
  ok: boolean;
  error?: string;
  target?: string;
  reason?: TransportErrorReason;
  /** Original envelope id, for correlating an asynchronous reply via `re`. */
  message_id?: string;
  /** Monotonic time awaiting the broker ACK, not agent execution time. */
  ack_elapsed_ms?: number;
}

/** Readout the extension hands to the `remote_quota` tool (plan/76).
 *
 *  Kept as a plain data shape so tools.ts never imports the extension
 *  entrypoint (that would be a cycle): index.ts injects a getter. */
export interface QuotaReadout {
  /** Last snapshot published to the app (null until the first successful fetch). */
  last: QuotaWire | null;
  /** True when a quota source is configured at all. */
  configured: boolean;
  /** Newest-last history samples, already capped by the caller. */
  samples: QuotaSample[];
  /** Path of the JSONL history, for the human-readable footer. */
  historyPath?: string;
}

interface QuotaDetails {
  configured: boolean;
  remaining?: number;
  total?: number;
  unit?: string;
  window?: string;
  updatedAt?: number;
  samples: number;
  error?: string;
}

/**
 * Registers the native tools the Pi LLM uses to talk to other agents in the
 * same UDS session (plano 19 transport + plan/25 Wave 0 ACK protocol):
 *
 *   - `agent_send`     — unified delivery with broker-level ACK. Returns
 *                        a status so the LLM can decide whether to retry.
 *                        For unicast targets the broker auto-replies with
 *                        `received | busy | denied`. For broadcast/multicast
 *                        the tool is fire-and-forget (status `sent`).
 *   - `agent_request`  — **deprecated**. Still works (send + block on reply
 *                        via `re` correlation) but the LLM should migrate
 *                        to the event-driven send+inbox pattern. Each call
 *                        emits a one-shot warning to stderr.
 *
 * Reply pattern (new world): when you receive a message you want to answer,
 * send back another envelope with `re=<original-id>`. The original sender
 * sees that reply in its inbox during a future turn.
 *
 * `getSessionPeer` is a getter (not a captured value) so changes to the
 * underlying `_sessionPeer` module variable are observed live.
 *
 * plan/76 adds `remote_quota`: a read-only view of the quota snapshot this
 * agent publishes to the mobile tile, injected through `getQuota` so this
 * module stays free of any dependency on the extension entrypoint.
 */
export function registerAgentTools(
  pi: ExtensionAPI,
  getSessionPeer: () => SessionPeer | null,
  /** plan/76: optional quota reader. Omitted = tool reports "not enabled". */
  getQuota?: (historyLimit: number) => Promise<QuotaReadout>,
): void {
  const SendParams = Type.Object({
    to: Type.String({
      description:
        "Recipient agent name (e.g. 'backend'), 'broadcast', or array of names. " +
        "Broadcast/multicast are fire-and-forget; unicast returns an ACK status.",
    }),
    body: Type.Unknown({ description: "Free-form JSON payload. String or object — your choice." }),
    re: Type.Optional(Type.String({
      description:
        "Set this to the `id` of an incoming message when you are REPLYING to it. " +
        "The peer correlates your answer with their original send via this field.",
    })),
  });

  const RequestParams = Type.Object({
    to: Type.String({ description: "Recipient agent name. Must be a single peer (not broadcast)." }),
    body: Type.Unknown({ description: "Free-form JSON payload to send." }),
    timeout_ms: Type.Optional(Type.Number({
      description: "Optional override of the default 30s reply timeout. Per-request.",
    })),
  });

  pi.registerTool<typeof SendParams, SendDetails>({
    name: "agent_send",
    label: "Agent Send",
    description:
      "Send a message to another Pi agent in the current local session and " +
      "wait for the broker's delivery ACK. Delivery is reliable: a peer that " +
      "is mid-turn still receives the message (its harness enqueues it for " +
      "the next turn); do not retry merely because it is busy. `received` " +
      "means delivered/enqueued, NOT processing or completion. `denied` means " +
      "broker/Relay refused delivery. `timeout` means delivery unknown, not " +
      "confirmed failed; investigate before resending. Unicast details add " +
      "message_id (correlate replies via re) and ack_elapsed_ms (ACK wait only). " +
      "`sent` (broadcast/multicast — no ACK semantics). Use `re` to mark this " +
      "message as a reply to an incoming envelope's `id` (correlation only).",
    promptSnippet:
      "agent_send({to, body, re?}): unicast → {status:received|denied|timeout, message_id?, ack_elapsed_ms?}. Received means delivered/enqueued, not completed; timeout means unknown. Reply with re=message_id. No retry-on-busy. Broadcast/multicast → {status:'sent'}.",
    parameters: SendParams,
    execute: async (_toolCallId, params) => {
      const peer = getSessionPeer();
      if (!peer) {
        const details: SendDetails = { status: "refused", ok: false, error: NOT_IN_SESSION };
        return {
          content: [{ type: "text", text: NOT_IN_SESSION }],
          details,
        };
      }
      const { to, body, re } = params as SendInput;
      if (to === peer.address() || to === peer.name()) {
        const msg = `Refused: cannot agent_send to yourself ("${to}"). Just do the work directly.`;
        const details: SendDetails = { status: "refused", ok: false, error: msg };
        return {
          content: [{ type: "text", text: msg }],
          details,
        };
      }

      // ── Policy gate + audit (single decision point for outbound mesh sends).
      // Unconfigured policy = ALLOW_ALL, so default behavior is unchanged.
      const policy = loadPolicy();
      let verdict = policy ? policy.check(to, peer.name(), { body }) : ALLOW_ALL;
      const policyAudit = policyAuditPath();
      if (verdict.decision === "deny") {
        void appendPolicyAudit(policyAudit, {
          kind: "denied",
          actor: peer.name(),
          to,
          verdict,
          re: re ?? null,
          body,
        });
        const msg = `Refused by mesh policy: ${verdict.reason}`;
        const details: SendDetails = { status: "refused", ok: false, error: msg };
        return {
          content: [{ type: "text", text: msg }],
          details,
        };
      }
      if (verdict.decision === "confirm") {
        void appendPolicyAudit(policyAudit, {
          kind: "confirm_requested",
          actor: peer.name(),
          to,
          verdict,
          re: re ?? null,
          body,
        });
        const granted = await policyConfirmer().request({
          title: "Confirm mesh send",
          message: `${peer.name()} -> ${to}\n${redactBody(body)}`,
          timeoutMs: policy?.confirmTimeoutMs(),
        });
        if (!granted) {
          void appendPolicyAudit(policyAudit, {
            kind: "denied",
            actor: peer.name(),
            to,
            verdict: { decision: "deny", reason: "confirm not granted (timeout or rejected)" },
            re: re ?? null,
            body,
          });
          const msg = "Refused by mesh policy: owner did not confirm the send.";
          const details: SendDetails = { status: "refused", ok: false, error: msg };
          return {
            content: [{ type: "text", text: msg }],
            details,
          };
        }
        verdict = { decision: "allow", reason: "confirmed by owner" };
      }
      void appendPolicyAudit(policyAudit, {
        kind: "mesh_send",
        actor: peer.name(),
        to,
        verdict,
        re: re ?? null,
        body,
      });

      const isUnicast = to !== "broadcast";

      // Broadcast: fire-and-forget. Broker doesn't ACK multi-target sends.
      if (!isUnicast) {
        try {
          await peer.send(to, body, re ?? null);
          const details: SendDetails = { status: "sent", ok: true };
          return {
            content: [{ type: "text", text: `Broadcast sent.` }],
            details,
          };
        } catch (err) {
          const msg = err instanceof Error ? err.message : String(err);
          const details: SendDetails = { status: "timeout", ok: false, error: msg };
          return {
            content: [{ type: "text", text: `Broadcast failed: ${msg}` }],
            details,
          };
        }
      }

      // Unicast: measure only the ACK wait, excluding policy/approval work.
      const ackStarted = performance.now();
      try {
        const ack = await peer.sendWithAck(to, body, re ?? null, ACK_TIMEOUT_MS);
        const ok = ack.status === "received";
        const details: SendDetails = {
          status: ack.status,
          ok,
          message_id: ack.id,
          ack_elapsed_ms: Math.max(0, performance.now() - ackStarted),
          ...(ack.target !== undefined ? { target: ack.target } : {}),
          ...(ack.error !== undefined ? { error: ack.error } : {}),
          ...(ack.reason !== undefined ? { reason: ack.reason } : {}),
        };
        const text = _formatAck(to, ack, re);
        return { content: [{ type: "text", text }], details };
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        const details: SendDetails = { status: "timeout", ok: false, error: msg };
        return {
          content: [{ type: "text", text: `Failed to send: ${msg}` }],
          details,
        };
      }
    },
  });

  const ListPeersParams = Type.Object({
    detailed: Type.Optional(Type.Boolean({
      description: "Include existing structured address, cwd, name and optional pc metadata. No role/activity inference.",
    })),
  });

  pi.registerTool<typeof ListPeersParams, { peers: string[]; peers_detailed?: PeerInfo[] }>({
    name: "list_peers",
    label: "List Peers",
    description:
      "Returns the current peer inventory in this session as ADDRESSES of the " +
      "form `<cwd>@<name>` (cross-PC peers prefixed `<pc>:`). An address is an " +
      "opaque routing key — pass it to `agent_send`/`agent_request` VERBATIM, " +
      "never build one by hand. Use BEFORE sending whenever you're unsure who's " +
      "available. Presence is a passive query, not an agent notification or " +
      "activity indicator. Optional detailed:true adds existing address/cwd/name/pc " +
      "metadata when supported by the broker; it does not infer roles or working. " +
      "This queries broker metadata, not a turn of another agent.",
    promptSnippet:
      "list_peers({detailed?:true}): returns {peers:string[], peers_detailed?:{address,cwd,name,pc?}[]}. Default is string addresses only. Echo opaque addresses verbatim; never compose or parse identity/roles from them. Presence is passive.",
    parameters: ListPeersParams,
    execute: async (_toolCallId, params) => {
      const peer = getSessionPeer();
      if (!peer) {
        return {
          content: [{ type: "text", text: NOT_IN_SESSION }],
          details: { peers: [] },
        };
      }
      try {
        // Internal use of the request/reply primitive is fine — broker
        // replies are synthesised in-process (`_handleBrokerMessage`)
        // without going through `_route`, so they bypass the ACK path.
        const reply = await peer.request(
          "broker",
          { type: "list_peers" },
          LIST_PEERS_TIMEOUT_MS,
        );
        const body = reply.body as { peers?: unknown; peers_detailed?: unknown } | null;
        const peers = Array.isArray(body?.peers)
          ? (body!.peers as unknown[]).filter((p): p is string => typeof p === "string")
          : [];
        // Drop self from the list — the caller is the only one who can't
        // address itself anyway, so listing it is noise. Peers are ADDRESSES
        // (plan/38), so filter by address.
        const selfAddress = peer.address();
        const filtered = peers.filter((p) => p !== selfAddress);
        // The address stays opaque. Legacy brokers omit structured metadata:
        // fall back to string inventory rather than inventing identities.
        const infos = params.detailed === true && Array.isArray(body?.peers_detailed)
          && body.peers_detailed.length <= MAX_PEERS_UPDATE_ENTRIES
          ? body.peers_detailed.filter((value): value is PeerInfo =>
            isBoundedPeerInfo(value) && value.address.length > 0 && value.name.length > 0 &&
            !/[\0\r\n]/.test(value.address + value.cwd + value.name) &&
            (value.pc === undefined || (typeof value.pc === "string" && value.pc.length > 0 &&
              value.pc.length <= MAX_NAME_LENGTH && !/[\0\r\n]/.test(value.pc))))
            .filter((info) => info.address !== selfAddress)
            .map(({ address, cwd, name, pc }) => ({ address, cwd, name, ...(pc !== undefined ? { pc } : {}) }))
          : undefined;
        const text = infos !== undefined && infos.length > 0 ? JSON.stringify(infos, null, 2)
          : filtered.length === 0 ? "(no peers)" : filtered.join("\n");
        return {
          content: [{ type: "text", text }],
          details: { peers: filtered, ...(infos !== undefined ? { peers_detailed: infos } : {}) },
        };
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        return {
          content: [{ type: "text", text: `list_peers failed: ${msg}` }],
          details: { peers: [] },
        };
      }
    },
  });

  pi.registerTool<typeof RequestParams, unknown>({
    name: "agent_request",
    label: "Agent Request (deprecated)",
    description:
      "DEPRECATED — prefer `agent_send` + observing your inbox for the " +
      "reply (correlated by `re=<your-send-id>`). This tool still works: " +
      "it sends a message and synchronously blocks until the peer replies " +
      "or the timeout fires. Default 30s. Will be removed in a future " +
      "release; migrate to the event-driven pattern in the agent-network skill.",
    promptSnippet:
      "agent_request({to, body, timeout_ms?}): DEPRECATED synchronous request/reply (blocks current turn). Prefer agent_send + inbox observation.",
    parameters: RequestParams,
    execute: async (_toolCallId, params) => {
      const peer = getSessionPeer();
      if (!peer) {
        return {
          content: [{ type: "text", text: NOT_IN_SESSION }],
          details: { error: NOT_IN_SESSION },
        };
      }
      const { to, body, timeout_ms } = params as RequestInput;
      if (to === peer.address() || to === peer.name()) {
        const msg = `Refused: cannot agent_request to yourself ("${to}"). Just do the work directly.`;
        return {
          content: [{ type: "text", text: msg }],
          details: { error: msg },
        };
      }
      // Policy gate + audit — mirrors agent_send above (same deny semantics).
      // confirm here degrades to deny: the deprecated synchronous surface has
      // no way to park a confirmation UX; use agent_send for confirm-gated sends.
      const policy = loadPolicy();
      const verdict = policy ? policy.check(to, peer.name(), { body }) : ALLOW_ALL;
      const policyAudit = policyAuditPath();
      if (verdict.decision !== "allow") {
        void appendPolicyAudit(policyAudit, {
          kind: "denied",
          actor: peer.name(),
          to,
          verdict,
          body,
        });
        const msg = `Refused by mesh policy: ${verdict.reason}`;
        return {
          content: [{ type: "text", text: msg }],
          details: { error: msg },
        };
      }
      void appendPolicyAudit(policyAudit, {
        kind: "mesh_request",
        actor: peer.name(),
        to,
        verdict,
        body,
      });
      const timeout = typeof timeout_ms === "number" && timeout_ms > 0
        ? timeout_ms
        : LEGACY_REQUEST_TIMEOUT_MS;
      try {
        const reply = await peer.request(to, body, timeout);
        const text = typeof reply.body === "string"
          ? reply.body
          : JSON.stringify(reply.body);
        return {
          content: [{ type: "text", text }],
          details: reply.body,
        };
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        return {
          content: [{ type: "text", text: `Request failed: ${msg}` }],
          details: { error: msg },
        };
      }
    },
  });

  const QuotaParams = Type.Object({
    history: Type.Optional(Type.Number({
      description:
        "How many recent history samples to include (default 10, capped at 50).",
    })),
  });

  pi.registerTool<typeof QuotaParams, QuotaDetails>({
    name: "remote_quota",
    label: "Remote Quota",
    description:
      "Read the quota snapshot this agent publishes to the mobile app (the " +
      "number behind the tile suffix) plus the local sample history that " +
      "feeds the trend sparkline. Read-only by design: it never triggers a " +
      "fetch, so `last` may lag reality by up to one poll interval. Use when " +
      "asked how much balance/quota is left, or before starting an expensive " +
      "batch of work that could burn the remaining allowance.",
    promptSnippet:
      "remote_quota({history?}): returns {remaining,total,unit,window} of the last published quota + recent samples. Read-only, no fetch, cheap.",
    parameters: QuotaParams,
    execute: async (_toolCallId, params) => {
      if (!getQuota) {
        return {
          content: [{ type: "text", text: "Quota visibility is not enabled in this build." }],
          details: { configured: false, samples: 0 },
        };
      }
      const rawLimit = (params as { history?: unknown }).history;
      const limit = typeof rawLimit === "number" && Number.isFinite(rawLimit)
        ? Math.max(1, Math.min(QUOTA_HISTORY_MAX, Math.floor(rawLimit)))
        : QUOTA_HISTORY_DEFAULT;
      try {
        const readout = await getQuota(limit);
        return {
          content: [{ type: "text", text: _formatQuota(readout) }],
          details: _quotaDetails(readout),
        };
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        return {
          content: [{ type: "text", text: `remote_quota failed: ${msg}` }],
          details: { configured: true, samples: 0, error: msg },
        };
      }
    },
  });
}

function _quotaDetails(r: QuotaReadout): QuotaDetails {
  const d: QuotaDetails = { configured: r.configured, samples: r.samples.length };
  const last = r.last;
  if (last) {
    if (last.remaining !== undefined) d.remaining = last.remaining;
    if (last.total !== undefined) d.total = last.total;
    if (last.unit) d.unit = last.unit;
    if (last.window) d.window = last.window;
    if (last.updated_at !== undefined) d.updatedAt = last.updated_at;
  }
  return d;
}

function _num(v: number | undefined): string {
  if (v === undefined) return "?";
  return Math.round(v).toString();
}

/** Human-readable quota summary — same numbers as `/remote-pi quota`, but
 *  shaped for an LLM consumer (explicit unit/window words, no locale time). */
function _formatQuota(r: QuotaReadout): string {
  if (!r.configured && !r.last && r.samples.length === 0) {
    return (
      "Quota visibility is not configured. Set it up with either:\n" +
      '  ~/.pi/remote/config.json: {"quota": {"cmd": "node ~/zcode-balance.mjs", "poll_ms": 900000}}\n' +
      "  or env REMOTE_PI_QUOTA_CMD / REMOTE_PI_QUOTA_FILE / REMOTE_PI_ZCODE_TOKEN."
    );
  }
  const lines: string[] = [];
  const last = r.last;
  if (last) {
    const parts: string[] = [];
    if (last.remaining !== undefined) parts.push(_num(last.remaining));
    if (last.total !== undefined) {
      parts.push(parts.length ? `of ${_num(last.total)}` : `total ${_num(last.total)}`);
    }
    const amount = parts.length ? parts.join(" ") : "(no amount)";
    const unit = last.unit ?? "unit";
    const window = last.window ? ` per ${last.window}` : "";
    lines.push(`remaining: ${amount} ${unit}${window}`);
    if (last.remaining !== undefined && last.total !== undefined && last.total > 0) {
      const pct = Math.round((last.remaining / last.total) * 1000) / 10;
      lines.push(`used: ${Math.max(0, Math.round((100 - pct) * 10) / 10)}%  (remaining ${pct}%)`);
    }
    if (last.updated_at !== undefined) {
      lines.push(`as of: ${new Date(last.updated_at * 1000).toISOString()}`);
    }
    const trend = last.trend;
    if (trend && trend.pct.length >= 2) {
      const first = trend.pct[0];
      const newest = trend.pct[trend.pct.length - 1];
      const spanSecs = (trend.span ?? 0) * trend.pct.length;
      const span = spanSecs >= 3600
        ? `${Math.round(spanSecs / 3600)}h`
        : `${Math.max(1, Math.round(spanSecs / 60))}m`;
      lines.push(`trend: ${first}\u2192${newest}% over ~${span} (${trend.pct.length} buckets)`);
    }
  } else {
    lines.push("remaining: not fetched yet (publisher idle or source returned nothing)");
  }
  if (r.samples.length > 0) {
    const where = r.historyPath ?? "history";
    lines.push("");
    lines.push(`recent samples (${r.samples.length}, oldest→newest) from ${where}:`);
    for (const s of r.samples) {
      const rem = _num(s.remaining);
      const tot = s.total !== undefined ? `/${_num(s.total)}` : "";
      const win = s.window ? ` ${s.window}` : "";
      lines.push(`  ${new Date(s.ts).toISOString()}  ${rem}${tot}${win}`);
    }
  }
  return lines.join("\n");
}
function _formatAck(to: string, ack: AckResult, re: string | null | undefined): string {
  const reSuffix = re ? ` (re=${re})` : "";
  const errorSuffix = ack.error ? ` (${ack.error})` : "";

  switch (ack.status) {
    case "received":
      return `Delivered/enqueued to "${to}"${reSuffix} — not a processing or completion confirmation. ` +
        `Any response arrives separately with re=${ack.id}.`;
    case "busy":
      // plan/34 removed busy-drop: the current broker never returns `busy`. If
      // we still see it, an OUT-OF-DATE broker leader dropped the message — so
      // be honest that it was NOT delivered, and point at the fix.
      return `NOT delivered — "${to}"${reSuffix} came back BUSY, which only ` +
        `happens when an out-of-date broker leader dropped the message. ` +
        `Restart the agent leading the local broker (oldest Pi/remote-pi process) ` +
        `to pick up the new build, then resend.`;
    case "denied":
      if (ack.reason === "not_authorized") {
        return `Relay did not authorize delivery to "${to}"${reSuffix}${errorSuffix}. ` +
          `Do not blindly retry; verify authorization first.`;
      }
      if (ack.reason === "bad_envelope") {
        return `Relay rejected the envelope for "${to}"${reSuffix}${errorSuffix}. ` +
          `Do not blindly retry; correct the envelope first.`;
      }
      return `Delivery to "${to}" was denied by the broker${reSuffix} (for example, a known-absent local peer). ` +
        `Check the peer inventory; no processing or completion is confirmed.`;
    case "timeout":
      if (ack.reason === "offline") {
        return `Immediate Relay offline transport error for "${to}"${reSuffix}${errorSuffix}; ` +
          `reported as timeout without waiting for the ACK deadline.`;
      }
      return `No ACK from "${to}" within ${ACK_TIMEOUT_MS}ms${reSuffix} — delivery unknown, not confirmed failed or completed. ` +
        `Investigate before retrying; an accepted message may still arrive.`;
  }
}
