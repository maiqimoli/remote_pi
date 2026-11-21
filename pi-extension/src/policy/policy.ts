/**
 * Mesh policy — the single decision point for outbound mesh actions.
 *
 * Every agent-initiated send (pi tool surface AND the Claude MCP surface)
 * passes through here before any envelope leaves the process. Default
 * configuration is allow-all with log-only audit, so behavior is preserved
 * until an operator opts in.
 *
 * Config file (first hit wins):
 *   1. $REMOTE_PI_POLICY_PATH
 *   2. <sessionsDir>/<LOCAL_SESSION_NAME>/policy.json
 *
 * Shape:
 *   {
 *     "default": "allow" | "deny" | "confirm",   // optional, default "allow"
 *     "rules": [
 *       { "to": "192.168.31.11@claude", "decision": "deny" },
 *       { "cross_pc": true, "decision": "confirm" },
 *       { "data_sources": ["images"], "to": "broadcast", "decision": "deny" },
 *       { "to": "*", "decision": "deny" }
 *     ]
 *   }
 *
 * Rule matching: first matching rule wins; a missing or "*" field matches
 * anything; `to` matches the raw target string verbatim (peer address, name,
 * or "broadcast"). `cross_pc` filters by address shape ("<pc>:..." has a
 * colon). `data_sources` filters by what the body carries — "images" today.
 *
 * decision "confirm": the send is parked until the paired app answers an
 * extension_ui_request {method:"confirm"} (see confirmation.ts). No app
 * reachable -> deny after timeout (default-deny, audit records why).
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { LOCAL_SESSION_NAME, sessionsDir } from "../session/global_config.js";

export type PolicyDecision = "allow" | "deny" | "confirm";

export interface PolicyRule {
  /** Actor name; absent or "*" matches any actor. */
  from?: string;
  /** Raw target string (address, name, or "broadcast"); absent or "*" matches any. */
  to?: string;
  /** true -> matches only cross-PC addresses (containing ":"); false -> only local. */
  cross_pc?: boolean;
  /** Matches when the message body carries any of these sources ("images" today). */
  data_sources?: string[];
  decision: PolicyDecision;
}

export interface PolicyConfig {
  default?: PolicyDecision;
  /** How long a `confirm` verdict waits for the owner before defaulting to
   *  deny. Seconds-precision integer, default 120000 ms. */
  confirm_timeout_ms?: number;
  rules?: PolicyRule[];
}

export interface PolicySendContext {
  /** Outgoing message body, inspected for data sources (never logged raw). */
  body?: unknown;
}

export interface PolicyVerdict {
  decision: PolicyDecision;
  /** Human-readable why — goes to the audit log and to the refused tool call. */
  reason: string;
}

export const ALLOW_ALL: PolicyVerdict = { decision: "allow", reason: "no policy configured" };

/** Sources carried by a body, per the Plan/30 wire shape. Extensible: new
 *  source detectors go here, rules just name the source string. */
export function detectBodySources(body: unknown): string[] {
  const out: string[] = [];
  if (body && typeof body === "object" && !Array.isArray(body)) {
    const images = (body as Record<string, unknown>)["images"];
    if (Array.isArray(images) && images.length > 0) out.push("images");
  }
  return out;
}

function parseConfig(raw: string): PolicyConfig {
  const cfg = JSON.parse(raw) as PolicyConfig;
  if (cfg !== null && typeof cfg !== "object") throw new Error("policy: not an object");
  if (
    cfg.default !== undefined &&
    cfg.default !== "allow" &&
    cfg.default !== "deny" &&
    cfg.default !== "confirm"
  ) {
    throw new Error('policy: default must be "allow", "deny" or "confirm"');
  }
  for (const r of cfg.rules ?? []) {
    if (!r || (r.decision !== "allow" && r.decision !== "deny" && r.decision !== "confirm")) {
      throw new Error("policy: every rule needs decision allow|deny|confirm");
    }
    if (r.data_sources !== undefined && !Array.isArray(r.data_sources)) {
      throw new Error("policy: data_sources must be a string array");
    }
  }
  if (
    cfg.confirm_timeout_ms !== undefined &&
    (!Number.isInteger(cfg.confirm_timeout_ms) || cfg.confirm_timeout_ms <= 0)
  ) {
    throw new Error("policy: confirm_timeout_ms must be a positive integer");
  }
  return cfg;
}

function fieldMatches(pattern: string | undefined, value: string): boolean {
  return pattern === undefined || pattern === "*" || pattern === value;
}

export const DEFAULT_CONFIRM_TIMEOUT_MS = 120_000;

export class MeshPolicy {
  private readonly rules: PolicyRule[];
  private readonly fallback: PolicyDecision;
  private readonly confirmTimeout: number;

  constructor(config: PolicyConfig) {
    this.rules = [...(config.rules ?? [])];
    this.fallback = config.default ?? "allow";
    this.confirmTimeout = config.confirm_timeout_ms ?? DEFAULT_CONFIRM_TIMEOUT_MS;
  }

  /** Park duration for confirm verdicts. */
  confirmTimeoutMs(): number {
    return this.confirmTimeout;
  }

  /** First matching rule wins; otherwise the configured default. */
  check(to: string, from = "", ctx: PolicySendContext = {}): PolicyVerdict {
    const crossPc = to.includes(":");
    const sources = detectBodySources(ctx.body);
    for (const rule of this.rules) {
      if (!fieldMatches(rule.to, to)) continue;
      if (!fieldMatches(rule.from, from)) continue;
      if (rule.cross_pc !== undefined && rule.cross_pc !== crossPc) continue;
      if (rule.data_sources !== undefined && !rule.data_sources.some((s) => sources.includes(s))) {
        continue;
      }
      return {
        decision: rule.decision,
        reason:
          `matched rule ${rule.from ?? "*"} -> ${rule.to ?? "*"}` +
          `${rule.cross_pc !== undefined ? ` cross_pc=${rule.cross_pc}` : ""}` +
          `${rule.data_sources ? ` sources=[${rule.data_sources.join(",")}]` : ""}` +
          ` => ${rule.decision}`,
      };
    }
    return { decision: this.fallback, reason: `default (${this.fallback})` };
  }
}

let cached: MeshPolicy | null = null;

/** Default config location (second-priority path). */
export function defaultPolicyPath(): string {
  return join(sessionsDir(), LOCAL_SESSION_NAME, "policy.json");
}

/** Load and cache the policy. Returns null when nothing is configured —
 *  callers treat null as ALLOW_ALL (behavior-preserving default). */
export function loadPolicy(envPath?: string): MeshPolicy | null {
  if (cached) return cached;
  const path = envPath ?? process.env["REMOTE_PI_POLICY_PATH"] ?? defaultPolicyPath();
  try {
    cached = new MeshPolicy(parseConfig(readFileSync(path, "utf8")));
  } catch {
    cached = null; // absent / unreadable / invalid -> open mesh, log-only
  }
  return cached;
}

/** Test hook — drop the cached policy. */
export function resetPolicyCache(): void {
  cached = null;
}

/** NDJSON audit log next to the broker's routing audit. */
export function policyAuditPath(): string {
  return join(sessionsDir(), LOCAL_SESSION_NAME, "policy-audit.jsonl");
}
