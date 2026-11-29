import { randomUUID } from "node:crypto";
import { lstatSync, mkdirSync, readdirSync, renameSync, rmdirSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { performance } from "node:perf_hooks";
import { setTimeout as delay } from "node:timers/promises";

const LOCK_TIMEOUT_MS = 5_000;
const OWNER = /^owner-([1-9]\d*)-[0-9a-f-]{36}$/;
const code = (error: unknown): string | undefined => (error as NodeJS.ErrnoException).code;

/**
 * POSIX per-socket election coordination, shared by independent processes.
 * Publish a private, already NON-EMPTY directory by atomic rename. A rename
 * cannot replace a non-empty owner directory. Never unlink the lock pathname:
 * cleanup removes only an exact unique owner marker, then rmdir (empty only).
 * Thus a stale reaper or delayed release cannot delete a successor's marker
 * or directory, even if ownership changes between its reads and cleanup.
 * PID liveness is fail-closed (including EPERM/reused PIDs); no age-based theft.
 */
export async function acquireElectionLock(sockPath: string, signal?: AbortSignal): Promise<() => void> {
  signal?.throwIfAborted();
  const lockPath = `${sockPath}.election-lock`;
  // An owner killed before publishing can leave a private candidate. It never
  // blocks election, but the next contender also reaps these exact dead owners.
  const prefix = `${basename(lockPath)}.`;
  for (const entry of readdirSync(dirname(lockPath))) {
    if (!entry.startsWith(prefix)) continue;
    const token = entry.slice(prefix.length);
    if (deadOwner(token)) discard(join(dirname(lockPath), entry), token);
  }
  const token = `owner-${process.pid}-${randomUUID()}`;
  const candidate = `${lockPath}.${token}`;
  mkdirSync(candidate, { mode: 0o700 });
  let acquired = false;
  try {
    writeFileSync(join(candidate, token), "", { flag: "wx", mode: 0o600 });
    const deadline = performance.now() + LOCK_TIMEOUT_MS;
    for (;;) {
      signal?.throwIfAborted();
      try {
        renameSync(candidate, lockPath);
        acquired = true;
        signal?.throwIfAborted();
        let released = false;
        return () => {
          if (released) return;
          released = true;
          discard(lockPath, token);
        };
      } catch (error) {
        if (acquired || (code(error) !== "EEXIST" && code(error) !== "ENOTEMPTY")) throw error;
      }
      reclaim(lockPath);
      if (performance.now() >= deadline) throw new Error(`election lock timed out: ${sockPath}`);
      await delay(30 + Math.random() * 20, undefined, { signal });
    }
  } catch (error) {
    if (acquired) discard(lockPath, token);
    throw error;
  } finally {
    if (!acquired) discard(candidate, token);
  }
}

function deadOwner(token: string): boolean {
  const match = OWNER.exec(token);
  if (!match) return false;
  try {
    process.kill(Number(match[1]), 0);
    return false;
  } catch (error) {
    return code(error) === "ESRCH";
  }
}

function reclaim(lockPath: string): void {
  try {
    if (!lstatSync(lockPath).isDirectory()) return;
    const entries = readdirSync(lockPath);
    if (entries.length === 0) {
      // A releaser/crash may have removed its marker but not yet its directory.
      try { rmdirSync(lockPath); } catch { /* successor is non-empty, or gone */ }
    } else if (entries.length === 1 && deadOwner(entries[0]!)) {
      discard(lockPath, entries[0]!);
    }
  } catch { /* path changed; retry the atomic claim */ }
}

function discard(directory: string, token: string): void {
  // Private crash candidates are discovered by name, not necessarily ours.
  // Never follow a symlink while removing a marker inside a candidate/lock.
  try { if (!lstatSync(directory).isDirectory()) return; } catch { return; }
  try { unlinkSync(join(directory, token)); } catch (error) {
    if (code(error) !== "ENOENT" && code(error) !== "ENOTDIR") return;
  }
  // Not recursive! A successor/unknown entry makes this fail harmlessly.
  try { rmdirSync(directory); } catch { /* non-empty successor, or already gone */ }
}
