import { Server, Socket, createConnection, createServer } from "node:net";
import { existsSync, lstatSync, unlinkSync } from "node:fs";
import { setTimeout as delay } from "node:timers/promises";
import { usesNamedPipe } from "./ipc.js";
import { acquireElectionLock } from "./election_lock.js";

const MAX_ATTEMPTS = 20;
const BASE_BACKOFF_MS = 30;
const JITTER_MS = 70;
const PROBE_TIMEOUT_MS = 500;

export type ElectionResult =
  | { role: "leader"; server: Server }
  | { role: "follower"; socket: Socket };

/**
 * Connect to a live broker, otherwise serialize stale re-probe/unlink/bind
 * under a per-socket, cross-process ownership lock. The initial failed probe
 * is NOT evidence that the pathname is still stale after another contender
 * binds. Windows pipes need no filesystem cleanup/lock: the kernel removes
 * them on owner exit and arbitrates bind without an unlink race.
 * Returns the role + the live handle (server for leader, socket for follower).
 */
export async function joinOrLead(sockPath: string, signal?: AbortSignal): Promise<ElectionResult> {
  const pipe = usesNamedPipe();
  for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
    signal?.throwIfAborted();
    if (pipe || existsSync(sockPath)) {
      const sock = await _tryConnect(sockPath, signal);
      if (sock) return { role: "follower", socket: sock };
    }
    const release = pipe ? () => {} : await acquireElectionLock(sockPath, signal);
    try {
      signal?.throwIfAborted();
      let canBind = true;
      if (!pipe && existsSync(sockPath)) {
        // A timeout/permission error is not proof of a dead listener. Only a
        // refused/missing endpoint permits stale cleanup, still under ownership.
        let stale = false;
        const sock = await _tryConnect(sockPath, signal, error => {
          stale = error.code === "ECONNREFUSED" || error.code === "ENOENT";
        });
        if (sock) return { role: "follower", socket: sock };
        canBind = stale;
        if (stale) _removeStaleSock(sockPath);
      }
      if (canBind) {
        const server = await _tryBind(sockPath, signal);
        if (server) return { role: "leader", server };
      }
    } finally {
      // Bind cancellation/deadline closes the handle before ownership release.
      release();
    }
    await delay(BASE_BACKOFF_MS + Math.random() * JITTER_MS, undefined, { signal });
  }
  throw new Error(`leader election failed after ${MAX_ATTEMPTS} attempts: ${sockPath}`);
}

/**
 * Probes a UDS path: if a live listener responds, returns the connected
 * socket; otherwise returns null (timeout or ECONNREFUSED). Exported so
 * the cwd-lock primitive can reuse it without duplicating the OS dance.
 */
export function tryConnect(
  sockPath: string, signal?: AbortSignal, onFailure?: (error: NodeJS.ErrnoException) => void,
): Promise<Socket | null> {
  return _tryConnect(sockPath, signal, onFailure);
}

/**
 * Attempts to bind a UDS server on `sockPath`. Returns the live server on
 * success, null when the path is already held (EADDRINUSE) or any other
 * bind error. Caller is responsible for `unlink`ing a stale sock file
 * before retrying.
 */
export function tryBind(sockPath: string): Promise<Server | null> {
  return _tryBind(sockPath);
}

/** Unlinks the sock file if it exists and is actually a socket. No-op
 *  otherwise. Used to clear stale sockets left behind by a crashed peer. */
export function removeStaleSock(sockPath: string): void {
  _removeStaleSock(sockPath);
}

function _tryConnect(
  sockPath: string, signal?: AbortSignal, onFailure?: (error: NodeJS.ErrnoException) => void,
): Promise<Socket | null> {
  signal?.throwIfAborted();
  return new Promise((resolve, reject) => {
    const sock = createConnection({ path: sockPath });
    let settled = false;
    const settle = (val: Socket | null) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
      if (!val) sock.destroy();
      resolve(val);
    };
    const onAbort = () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
      sock.destroy();
      reject(signal?.reason);
    };
    const timer = setTimeout(() => settle(null), PROBE_TIMEOUT_MS);
    signal?.addEventListener("abort", onAbort, { once: true });
    sock.once("connect", () => settle(sock));
    sock.once("error", (error: NodeJS.ErrnoException) => { onFailure?.(error); settle(null); });
  });
}

function _tryBind(sockPath: string, signal?: AbortSignal): Promise<Server | null> {
  signal?.throwIfAborted();
  return new Promise((resolve, reject) => {
    const server = createServer();
    const binding = new AbortController();
    let settled = false;
    const settle = (val: Server | null, error?: unknown) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
      if (val) {
        resolve(val);
      } else {
        // Node's listen signal cancels even a pending listen. Await close before
        // the election lock is released: late path cleanup must not hit a new
        // owner. The callback also fires if the server never started listening.
        binding.abort();
        server.close(() => error === undefined ? resolve(null) : reject(error));
      }
    };
    const onAbort = () => settle(null, signal?.reason);
    const timer = setTimeout(() => settle(null), PROBE_TIMEOUT_MS);
    signal?.addEventListener("abort", onAbort, { once: true });
    server.once("error", () => settle(null));
    try {
      server.listen({ path: sockPath, signal: binding.signal }, () => settle(server));
    } catch (error) {
      settle(null, error);
    }
  });
}

function _removeStaleSock(sockPath: string): void {
  try {
    const stat = lstatSync(sockPath);
    if (stat.isSocket()) unlinkSync(sockPath);
  } catch {
    // ENOENT or not-a-socket — nothing to clean up.
  }
}
