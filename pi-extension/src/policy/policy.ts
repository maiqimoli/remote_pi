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
 *     "default": "allow" | "deny",          // optional, default "allow"
 *     "rules": [
 *       { "to": "192.168.31.11@claude", "decision": "deny" },
 *       { "to": "broadcast", "decision": "allow" },
 *       { "to": "*", "decision": "deny" }
 *     ]
 *   }
 *
 * Rule matching: first matching rule wins; a missing or "*" field matches
 * anything; `to` matches the raw target string (peer address, name, or
 * "broadcast") verbatim — the same opaque string the tool received.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { LOCAL_SESSION_NAME, sessionsDir } from "../session/global_config.js";

export type PolicyDecision = "allow" | "deny";

export interface PolicyRule {
  /** Actor name; absent or "*" matches any actor. */
  from?: string;
  /** Raw target string (address, name, or "broadcast"); absent or "*" matches any. */
  to?: string;
  decision: PolicyDecision;
}

export interface PolicyConfig {
  default?: PolicyDecision;
  rules?: PolicyRule[];
}

export interface PolicyVerdict {
  decision: PolicyDecision;
  /** Human-readable why — goes to the audit log and to the refused tool call. */
  reason: string;
}

export const ALLOW_ALL: PolicyVerdict = { decision: "allow", reason: "no policy configured" };

function parseConfig(raw: string): PolicyConfig {
  const cfg = JSON.parse(raw) as PolicyConfig;
  if (cfg !== null && typeof cfg !== "object") throw new Error("policy: not an object");
  if (cfg.default !== undefined && cfg.default !== "allow" && cfg.default !== "deny") {
    throw new Error('policy: default must be "allow" or "deny"');
  }
  for (const r of cfg.rules ?? []) {
    if (!r || (r.decision !== "allow" && r.decision !== "deny")) {
      throw new Error("policy: every rule needs decision allow|deny");
    }
  }
  return cfg;
}

function fieldMatches(pattern: string | undefined, value: string): boolean {
  return pattern === undefined || pattern === "*" || pattern === value;
}

export class MeshPolicy {
  private readonly rules: PolicyRule[];
  private readonly fallback: PolicyDecision;

  constructor(config: PolicyConfig) {
    this.rules = [...(config.rules ?? [])];
    this.fallback = config.default ?? "allow";
  }

  /** First matching rule wins; otherwise the configured default. */
  check(to: string, from = ""): PolicyVerdict {
    for (const rule of this.rules) {
      if (fieldMatches(rule.to, to) && fieldMatches(rule.from, from)) {
        return {
          decision: rule.decision,
          reason: `matched rule ${rule.from ?? "*"} -> ${rule.to ?? "*"} => ${rule.decision}`,
        };
      }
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


/** NDJSON audit log next to the broker's routing audit. */
export function policyAuditPath(): string {
  return join(sessionsDir(), LOCAL_SESSION_NAME, "policy-audit.jsonl");
}

/** Test hook — drop the cached policy. */
export function resetPolicyCache(): void {
  cached = null;
}
