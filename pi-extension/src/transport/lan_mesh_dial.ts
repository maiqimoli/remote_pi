/**
 * plan/72 — PC→PC LAN-direct mesh dial.
 *
 * The LanServer (plan/15) mirrors the relay's wire protocol, so a sibling
 * PC can be dialed directly with zero server-side changes. This module
 * closes the mesh half: it learns sibling LAN endpoints (ip:port) from
 * relay presence (`lan_addr`), dials them lazily for `pi_envelope` traffic
 * and falls back to the relay whenever no direct socket is live. The mesh
 * layer above (BrokerRemote) stays untouched — PiForwardClient picks the
 * transport per send.
 *
 * Best-effort by design: a failed dial never blocks the relay path, it
 * only starts a cooldown before the next attempt.
 */
import { EventEmitter } from "node:events";
import WebSocket from "ws";
import { ed25519Sign, type Ed25519Keypair } from "../pairing/crypto.js";
import type { RelayClient } from "./relay_client.js";

const DIAL_CONNECT_TIMEOUT_MS = 3_500;
const DIAL_AUTH_TIMEOUT_MS = 5_000;
/** After a failed dial, wait this long before probing the same sibling again. */
const DIAL_COOLDOWN_MS = 60_000;
/** Server-side presence subscriptions die with the relay WS; re-send so a
 *  silent relay reconnect cannot leave the registry permanently stale. */
const SUBSCRIBE_REFRESH_MS = 60_000;

function b64ToBytes(b64: string): Uint8Array | null {
  try {
    const buf = Buffer.from(b64, "base64");
    return buf.length > 0 ? new Uint8Array(buf) : null;
  } catch {
    return null;
  }
}

interface PresenceState {
  peer?: string;
  online?: boolean;
  lan_addr?: string;
}

interface PresenceLine {
  type?: string;
  peer?: string;
  lan_addr?: string;
  states?: PresenceState[];
}

/**
 * Caches sibling LAN endpoints advertised in relay presence frames
 * (`peer_online` / `presence` snapshots with `lan_addr`). Subscribes to the
 * siblings' presence so the frames actually arrive.
 */
export class LanAddrRegistry {
  private readonly addrs = new Map<string, string>();
  private readonly listener: (line: string) => void;
  private siblings: readonly string[] = [];
  private subscribeTimer: ReturnType<typeof setInterval> | null = null;

  constructor(private readonly relay: RelayClient) {
    this.listener = (line: string) => this._feed(line);
    relay.on("message", this.listener);
  }

  /** Sibling keys to subscribe presence for (relay peer_id form). */
  setSiblings(keys: readonly string[]): void {
    this.siblings = keys;
    this._subscribe();
    if (!this.subscribeTimer) {
      this.subscribeTimer = setInterval(() => this._subscribe(), SUBSCRIBE_REFRESH_MS);
      this.subscribeTimer.unref?.();
    }
  }

  /** The sibling's advertised `ip:port`, or null when unknown. */
  addrFor(pc: string): string | null {
    return this.addrs.get(pc) ?? null;
  }

  detach(): void {
    this.relay.off("message", this.listener);
    if (this.subscribeTimer) {
      clearInterval(this.subscribeTimer);
      this.subscribeTimer = null;
    }
  }

  private _subscribe(): void {
    if (this.siblings.length === 0) return;
    // Best-effort — sendControl no-ops while the relay is down; the refresh
    // timer retries (and the relay backfills) after reconnect.
    this.relay.sendControl({ type: "subscribe_presence", peers: [...this.siblings] });
  }

  private _feed(line: string): void {
    let parsed: PresenceLine;
    try {
      parsed = JSON.parse(line) as PresenceLine;
    } catch {
      return;
    }
    if (!parsed || typeof parsed !== "object") return;
    if (
      parsed.type === "peer_online" &&
      typeof parsed.peer === "string" &&
      typeof parsed.lan_addr === "string" &&
      parsed.lan_addr !== ""
    ) {
      this.addrs.set(parsed.peer, parsed.lan_addr);
      return;
    }
    if (parsed.type === "presence" && Array.isArray(parsed.states)) {
      for (const state of parsed.states) {
        if (
          state &&
          typeof state.peer === "string" &&
          typeof state.lan_addr === "string" &&
          state.lan_addr !== ""
        ) {
          this.addrs.set(state.peer, state.lan_addr);
        }
      }
    }
    // peer_offline: keep the cached addr — the sibling's LAN listener often
    // outlives its relay conn; an unreachable dial (not staleness) gates the
    // relay fallback.
  }
}

/**
 * A single direct WebSocket to a sibling's LanServer. One-shot: dial once,
 * pump lines until close; reconnections are the router's business.
 */
export class LanMeshDial {
  private ws: WebSocket | null = null;

  constructor(
    private readonly keypair: Ed25519Keypair,
    private readonly addr: string,
    private readonly onLine: (line: string) => void,
    private readonly onDown: () => void,
  ) {}

  isOpen(): boolean {
    return this.ws?.readyState === WebSocket.OPEN;
  }

  /** Best-effort send; false when the socket is not open. */
  send(line: string): boolean {
    const ws = this.ws;
    if (!ws || ws.readyState !== WebSocket.OPEN) return false;
    try {
      ws.send(line);
      return true;
    } catch {
      return false;
    }
  }

  close(): void {
    const ws = this.ws;
    this.ws = null;
    if (!ws) return;
    try {
      ws.close();
    } catch {
      /* already gone */
    }
  }

  /**
   * Dial + Ed25519 challenge auth — mirror of RelayClient._authenticate
   * minus room semantics (the mesh pipe registers as a bare pubkey; the
   * LanServer defaults the room to "main").
   */
  async connect(): Promise<void> {
    const ws = new WebSocket(`ws://${this.addr}`);
    this.ws = ws;
    let phase: "auth" | "open" = "auth";
    // Frames that slip in between pump attach and phase=open (server
    // announcements racing the auth continuation — same-burst parity with
    // the LanServer's dispatcher note) buffer here and flush post-auth.
    const buffered: string[] = [];
    let authResolve: ((line: string) => void) | null = null;
    let authReject: ((err: Error) => void) | null = null;
    let authTimer: ReturnType<typeof setTimeout> | null = null;
    const clearAuthWait = (): void => {
      authResolve = null;
      authReject = null;
      if (authTimer) {
        clearTimeout(authTimer);
        authTimer = null;
      }
    };

    try {
      await new Promise<void>((resolve, reject) => {
        ws.once("open", () => resolve());
        ws.once("error", (err) => reject(err instanceof Error ? err : new Error(String(err))));
        const timer = setTimeout(
          () => reject(new Error("lan dial connect timeout")),
          DIAL_CONNECT_TIMEOUT_MS,
        );
        timer.unref?.();
      });

      // Single dispatcher attached before we speak — the 'ws' package
      // delivers a TCP burst as synchronous events; per-frame readers lose
      // frames 2..n (plan/72 correctness note).
      ws.on("message", (raw: unknown) => {
        const text = Buffer.isBuffer(raw) ? raw.toString() : String(raw);
        for (const line of text.split("\n")) {
          const trimmed = line.trim();
          if (!trimmed) continue;
          if (phase === "auth") {
            if (authResolve) {
              const resolve = authResolve;
              clearAuthWait();
              resolve(trimmed);
            } else {
              buffered.push(trimmed);
            }
          } else {
            this.onLine(trimmed);
          }
        }
      });
      ws.on("close", () => {
        if (this.ws !== ws) return; // failed pre-open — connect() cleans up
        this.ws = null;
        if (authReject) {
          const reject = authReject;
          clearAuthWait();
          reject(new Error("closed during auth"));
        }
        this.onDown();
      });
      ws.on("error", () => {
        try { ws.terminate(); } catch { /* already gone */ }
      });

      // 1) hello (client speaks first, same as the LanServer expects)
      const pubkey = Buffer.from(this.keypair.publicKey).toString("base64");
      ws.send(JSON.stringify({ type: "hello", pubkey }));
      // 2) challenge → 3) auth{sig} over the RAW nonce bytes
      const challengeLine = await new Promise<string>((resolve, reject) => {
        const bufferedLine = buffered.shift();
        if (bufferedLine !== undefined) {
          resolve(bufferedLine);
          return;
        }
        authResolve = resolve;
        authReject = reject;
        authTimer = setTimeout(() => {
          clearAuthWait();
          reject(new Error("lan dial auth timeout"));
        }, DIAL_AUTH_TIMEOUT_MS);
        authTimer.unref?.();
      });
      let challenge: { type?: string; nonce?: string; code?: string };
      try {
        challenge = JSON.parse(challengeLine) as typeof challenge;
      } catch {
        throw new Error(`lan dial: not JSON: ${challengeLine}`);
      }
      if (challenge.type === "error") {
        throw new Error(`lan dial rejected: ${challenge.code ?? "unknown"}`);
      }
      if (challenge.type !== "challenge" || typeof challenge.nonce !== "string") {
        throw new Error("lan dial: expected challenge");
      }
      const nonce = b64ToBytes(challenge.nonce);
      if (!nonce || nonce.length !== 32) {
        throw new Error("lan dial: invalid nonce");
      }
      const sig = ed25519Sign(this.keypair.secretKey, nonce);
      ws.send(JSON.stringify({ type: "auth", sig: Buffer.from(sig).toString("base64") }));
      phase = "open";
      clearAuthWait();
      for (const line of buffered.splice(0)) this.onLine(line);
    } catch (error) {
      this.ws = null;
      clearAuthWait();
      try { ws.terminate(); } catch { /* never opened */ }
      throw error;
    }
  }
}

/**
 * Per-sibling direct transport: dials lazily on first mesh traffic, rides
 * the direct socket while it lives, falls back to the relay whenever no
 * socket is up. Inbound lines (transit `pi_envelope_in` frames from a peer
 * that reached us through a third sibling's LanServer) surface on "line".
 */
export class LanMeshRouter extends EventEmitter {
  private readonly dials = new Map<string, LanMeshDial>();
  private readonly failedAt = new Map<string, number>();
  private readonly pending = new Map<string, Promise<void>>();
  private closed = false;

  constructor(
    private readonly keypair: Ed25519Keypair,
    private readonly addrFor: (pc: string) => string | null,
  ) {
    super();
  }

  /**
   * Best-effort LAN delivery; false → caller falls back to the relay.
   * A miss also kicks an async warm-up dial so later traffic rides LAN.
   */
  trySend(toPc: string, line: string): boolean {
    if (this.closed) return false;
    const dial = this.dials.get(toPc);
    if (dial?.isOpen()) return dial.send(line);
    this.warm(toPc);
    return false;
  }

  detach(): void {
    this.closed = true;
    for (const dial of this.dials.values()) dial.close();
    this.dials.clear();
    this.failedAt.clear();
    this.pending.clear();
  }

  // PiDirectMesh adapter — thin aliases over the "line" event.
  onLine(listener: (line: string) => void): void {
    this.on("line", listener);
  }

  offLine(listener: (line: string) => void): void {
    this.off("line", listener);
  }

  private warm(toPc: string): void {
    if (this.pending.has(toPc)) return;
    const failed = this.failedAt.get(toPc);
    if (failed !== undefined && Date.now() - failed < DIAL_COOLDOWN_MS) return;
    const addr = this.addrFor(toPc);
    if (!addr) return;
    const attempt = this._dial(toPc, addr).finally(() => {
      if (this.pending.get(toPc) === attempt) this.pending.delete(toPc);
    });
    this.pending.set(toPc, attempt);
  }

  private async _dial(toPc: string, addr: string): Promise<void> {
    const dial = new LanMeshDial(
      this.keypair,
      addr,
      (line) => {
        if (!this.closed) this.emit("line", line);
      },
      () => {
        if (this.dials.get(toPc) === dial) this.dials.delete(toPc);
      },
    );
    try {
      await dial.connect();
    } catch {
      this.failedAt.set(toPc, Date.now());
      dial.close();
      return;
    }
    // A concurrent attempt may have landed first; keep exactly one live dial.
    const existing = this.dials.get(toPc);
    if (existing?.isOpen()) {
      dial.close();
      return;
    }
    this.failedAt.delete(toPc);
    this.dials.set(toPc, dial);
  }
}
