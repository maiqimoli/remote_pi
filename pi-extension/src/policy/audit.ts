/**
 * Policy audit log — append-only NDJSON next to the broker's routing audit
 * (`audit.jsonl`), named `policy-audit.jsonl` so existing routing consumers
 * keep parsing their file untouched.
 *
 * Every outbound mesh action records: who, to where, the policy verdict, and
 * a REDACTED body summary. Best-effort by design: an audit failure must never
 * break message delivery.
 */
import { appendFile, mkdir } from "node:fs/promises";
import { dirname } from "node:path";
import type { PolicyVerdict } from "./policy.js";

const SENSITIVE_KEY = /(token|password|passwd|secret|credential|api_?key|authorization|cookie)/i;
const MAX_SUMMARY = 200;
const MAX_DEPTH = 4;

/** Redact sensitive keys and clamp size. Returns a compact one-line string. */
export function redactBody(body: unknown, depth = 0): string {
  try {
    const cleaned = scrub(body, depth);
    const text = typeof cleaned === "string" ? cleaned : JSON.stringify(cleaned);
    return text.length > MAX_SUMMARY ? text.slice(0, MAX_SUMMARY) + `…(+${text.length - MAX_SUMMARY}B)` : text;
  } catch {
    return "[unserializable]";
  }
}

function scrub(value: unknown, depth: number): unknown {
  if (depth > MAX_DEPTH) return "[depth]";
  if (Array.isArray(value)) return value.slice(0, 8).map((v) => scrub(v, depth + 1));
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>).slice(0, 24)) {
      out[k] = SENSITIVE_KEY.test(k) ? "[redacted]" : scrub(v, depth + 1);
    }
    return out;
  }
  if (typeof value === "string" && value.length > 120) return value.slice(0, 120) + "…";
  return value;
}

export interface PolicyAuditEntry {
  kind: "mesh_send" | "mesh_request" | "denied" | "confirm_requested";
  actor: string;
  to: string;
  verdict: PolicyVerdict;
  re?: string | null;
  body?: unknown;
  error?: string;
}

/** Append one entry. Never throws. */
export async function appendPolicyAudit(path: string, entry: PolicyAuditEntry): Promise<void> {
  const line = JSON.stringify({
    ts: new Date().toISOString(),
    kind: entry.kind,
    actor: entry.actor,
    to: entry.to,
    decision: entry.verdict.decision,
    reason: entry.verdict.reason,
    ...(entry.re ? { re: entry.re } : {}),
    ...(entry.body !== undefined ? { body_summary: redactBody(entry.body) } : {}),
    ...(entry.error ? { error: entry.error } : {}),
  }) + "\n";
  try {
    await mkdir(dirname(path), { recursive: true });
    await appendFile(path, line, "utf8");
  } catch { /* audit best-effort */ }
}
