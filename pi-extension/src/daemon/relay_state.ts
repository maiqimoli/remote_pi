/**
 * Per-daemon relay health + session activity, written by the daemon's own
 * pi process and read by the supervisor's list op (plan/123 W14 + E2/E4).
 *
 * File: ~/.pi/remote/relay-state/<daemonId>.json — { relay_online, pid,
 * working?, viewers? }. The pid lets the supervisor discard state left by a
 * previous incarnation of the same daemon id (crash without cleanup, restart
 * with a new pid). Every writer is best-effort: state reporting must never
 * break the session.
 */
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/** Resolved at call time so tests can override via `REMOTE_PI_HOME`
 *  (same convention as daemon/registry.ts). */
export function relayStateDir(): string {
  const root = process.env["REMOTE_PI_HOME"] || homedir();
  return join(root, ".pi", "remote", "relay-state");
}

export function relayStatePath(id: string): string {
  return join(relayStateDir(), id + ".json");
}

/** Patches the state file for [id], keeping fields this call does not set. */
function patchRelayState(
  id: string,
  pid: number,
  patch: { relay_online?: boolean; working?: boolean; viewers?: number },
): void {
  try {
    let prior: Record<string, unknown> = {};
    try {
      const raw = JSON.parse(readFileSync(relayStatePath(id), "utf8")) as Record<string, unknown>;
      // Only reuse the prior record if it belongs to this incarnation.
      if (raw.pid === pid && raw && typeof raw === "object") prior = raw;
    } catch { /* first write, or unreadable — start fresh */ }
    mkdirSync(relayStateDir(), { recursive: true });
    writeFileSync(
      relayStatePath(id),
      JSON.stringify({ ...prior, ...patch, pid }),
    );
  } catch { /* best-effort */ }
}

export function writeRelayOnline(id: string, pid: number, online: boolean): void {
  patchRelayState(id, pid, { relay_online: online });
}

/** Records the daemon's in-flight turn flag (plan/123 E4). */
export function writeWorking(id: string, pid: number, working: boolean): void {
  patchRelayState(id, pid, { working });
}

/** Records how many relay peers are watching the daemon's room (E2). */
export function writeViewers(id: string, pid: number, viewers: number): void {
  patchRelayState(id, pid, { viewers: Math.max(0, Math.floor(viewers)) });
}

type RelayStateFile = {
  relay_online?: unknown;
  working?: unknown;
  viewers?: unknown;
  pid?: unknown;
};

/** Returns the recorded relay state, or undefined when missing/stale/garbage.
 *  A pid mismatch means the file belongs to a previous child incarnation. */
export function readRelayState(
  id: string,
  pid: number | undefined,
): { relayOnline?: boolean; working?: boolean; viewers?: number } | undefined {
  if (pid === undefined) return undefined;
  try {
    const raw = JSON.parse(readFileSync(relayStatePath(id), "utf8")) as RelayStateFile;
    if (raw.pid !== pid) return undefined;
    const out: { relayOnline?: boolean; working?: boolean; viewers?: number } = {};
    if (typeof raw.relay_online === "boolean") out.relayOnline = raw.relay_online;
    if (typeof raw.working === "boolean") out.working = raw.working;
    if (typeof raw.viewers === "number" && Number.isFinite(raw.viewers) && raw.viewers >= 0) {
      out.viewers = Math.floor(raw.viewers);
    }
    return out;
  } catch {
    return undefined;
  }
}

/** Back-compat shim for W14 callers: just the relay WS health. */
export function readRelayOnline(id: string, pid: number | undefined): boolean | undefined {
  return readRelayState(id, pid)?.relayOnline;
}

/** Best-effort cleanup when the child exits (crash or clean stop). */
export function clearRelayState(id: string): void {
  try { rmSync(relayStatePath(id)); } catch { /* already gone */ }
}
