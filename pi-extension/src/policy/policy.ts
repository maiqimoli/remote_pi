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
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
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

/** Per-device permission tier (item 9 of the usability list). Enforcement
 *  lives at the inbound gates: a "readonly" device's chat messages are
 *  refused and its approval responses ignored; "chat" adds approvals;
 *  "tools"/"full" currently behave the same (no admin surface yet).
 *  Absent -> "full", so existing setups are behavior-preserving. */
export type DeviceRole = "readonly" | "chat" | "tools" | "full";

export interface DeviceRule {
  /** App peer id (PlainPeerChannel.remoteId). Exact match or "*". */
  id: string;
  role: DeviceRole;
  /** Item 7 — when true, tool calls in turns originating from this device
   *  are parked behind an owner confirmation (on("tool_call") gate).
   *  Optional; default false (SDK auto-approve as before). */
  tool_confirm?: boolean;
}

export interface PolicyConfig {
  default?: PolicyDecision;
  /** How long a `confirm` verdict waits for the owner before defaulting to
   *  deny. Seconds-precision integer, default 120000 ms. */
  confirm_timeout_ms?: number;
  rules?: PolicyRule[];
  /** Per-device tiers; first matching id wins, "*" matches any device. */
  devices?: DeviceRule[];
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
  for (const d of cfg.devices ?? []) {
    if (!d || typeof d.id !== "string" || d.id.length === 0) {
      throw new Error("policy: every device entry needs a non-empty id");
    }
    if (d.role !== "readonly" && d.role !== "chat" && d.role !== "tools" && d.role !== "full") {
      throw new Error('policy: device role must be "readonly", "chat", "tools" or "full"');
    }
    if (d.tool_confirm !== undefined && typeof d.tool_confirm !== "boolean") {
      throw new Error("policy: device tool_confirm must be a boolean");
    }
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
  private readonly devices: DeviceRule[];

  constructor(config: PolicyConfig) {
    this.rules = [...(config.rules ?? [])];
    this.fallback = config.default ?? "allow";
    this.confirmTimeout = config.confirm_timeout_ms ?? DEFAULT_CONFIRM_TIMEOUT_MS;
    this.devices = [...(config.devices ?? [])];
  }

  /** Permission tier for a device id; first matching entry wins (exact or
   *  "*"), no policy or no match -> "full" (behavior-preserving default). */
  deviceRole(deviceId: string): DeviceRole {
    for (const d of this.devices) {
      if (d.id === deviceId || d.id === "*") return d.role;
    }
    return "full";
  }

  /** Item 7 — per-device tool-approval gate. First matching entry wins
   *  (exact before wildcard via scan order); default false. */
  toolConfirmFor(deviceId: string): boolean {
    for (const d of this.devices) {
      if (d.id === deviceId || d.id === "*") return d.tool_confirm ?? false;
    }
    return false;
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

function policyFilePath(): string {
  return process.env["REMOTE_PI_POLICY_PATH"] ?? defaultPolicyPath();
}

/** Item 9 — read-modify-write the policy file's devices section, then drop
 *  the cache so the next gate reads the new tier. Creates the file when
 *  absent (allow-all config + the one device rule). Throws on I/O failure
 *  so the caller can surface an error frame to the app. */
export function setDeviceRoleOnDisk(deviceId: string, role: DeviceRole): DeviceRule[] {
  const path = policyFilePath();
  let cfg: PolicyConfig = {};
  try {
    cfg = JSON.parse(readFileSync(path, "utf8")) as PolicyConfig;
  } catch {
    // absent / unreadable -> fresh config, devices-only
  }
  const devices = [...(cfg.devices ?? [])];
  const idx = devices.findIndex((d) => d.id === deviceId);
  // Merge — preserve unrelated per-device flags (e.g. tool_confirm).
  if (idx >= 0) devices[idx] = { ...devices[idx], id: deviceId, role };
  else devices.push({ id: deviceId, role });
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, `${JSON.stringify({ ...cfg, devices }, null, 2)}\n`);
  cached = null;
  return devices;
}

/** Item 7 — flip the per-device tool-approval gate on disk (same
 *  read-modify-write + cache-reset contract as [setDeviceRoleOnDisk]). */
export function setDeviceToolConfirmOnDisk(deviceId: string, flag: boolean): DeviceRule[] {
  const path = policyFilePath();
  let cfg: PolicyConfig = {};
  try {
    cfg = JSON.parse(readFileSync(path, "utf8")) as PolicyConfig;
  } catch {
    // absent -> fresh config with just this entry
  }
  const devices = [...(cfg.devices ?? [])];
  const idx = devices.findIndex((d) => d.id === deviceId);
  if (idx >= 0) devices[idx] = { ...devices[idx], id: deviceId, tool_confirm: flag };
  else devices.push({ id: deviceId, tool_confirm: flag, role: "full" });
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, `${JSON.stringify({ ...cfg, devices }, null, 2)}\n`);
  cached = null;
  return devices;
}

/** Item 9 — devices as currently persisted (empty when no file). */
export function currentDeviceRules(): DeviceRule[] {
  try {
    const cfg = JSON.parse(readFileSync(policyFilePath(), "utf8")) as PolicyConfig;
    return [...(cfg.devices ?? [])];
  } catch {
    return [];
  }
}

/** Test hook — drop the cached policy. */
export function resetPolicyCache(): void {
  cached = null;
}

/** NDJSON audit log next to the broker's routing audit. */
export function policyAuditPath(): string {
  return join(sessionsDir(), LOCAL_SESSION_NAME, "policy-audit.jsonl");
}
