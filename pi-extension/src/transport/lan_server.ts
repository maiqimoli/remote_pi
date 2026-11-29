/**
 * plan/15 — LAN-direct WebSocket listener (mini-relay for same-LAN clients).
 *
 * Mirrors the remote relay's wire protocol exactly — challenge-response
 * Ed25519 auth (client sends hello first, we answer {challenge,nonce}, verify
 * {auth,sig} over the RAW nonce bytes), `{peer, room?, ct}` envelope routing
 * keyed (peer, room|"main"), presence/rooms control frames, ~25s WS pings —
 * so any existing client (the paired app, another PC's RelayClient) can
 * connect with zero client-side changes by pointing at
 * `ws://<lan-ip>:<port>` instead of the remote relay URL.
 *
 * Scope: serves THIS pi's direct clients. Envelopes addressed to our own
 * pubkey are re-emitted as "message" lines — the same event the relay path
 * feeds _installAutoListener — so pair/session/confirm flows work unchanged.
 * Envelopes addressed to another connected client are forwarded
 * peer-to-peer. Control frames are answered from local registry state:
 * our self-room plus live client connections.
 *
 * Best-effort by design: start() failure never blocks the relay path, and
 * _goIdle() stops the listener (LAN owners detach like relay owners do).
 */
import { EventEmitter } from "node:events";
import { randomBytes } from "node:crypto";
import os from "node:os";
import { WebSocketServer, type WebSocket } from "ws";
import { ed25519Verify } from "../pairing/crypto.js";

const DEFAULT_ROOM = "main";
const HELLO_TIMEOUT_MS = 30_000;
const PING_INTERVAL_MS = 25_000;

interface LanConn {
  ws: WebSocket;
  /** b64 Ed25519 pubkey — identical to the peer_id the relay derives. */
  pubkey: string;
  roomId: string;
  lanAddr?: string;
  sinceTs: number;
  name?: string;
  cwd?: string;
  subscribedPeers: Set<string>;
}

export interface SelfRoomInfo {
  pubkey: string;
  roomId: string;
  name?: string | null;
  cwd?: string | null;
  startedAt: number;
}

interface HelloFrame {
  type?: string;
  pubkey?: string;
  room_id?: string;
  lan_addr?: string;
  room_meta?: { name?: string; cwd?: string } | null;
}

interface AuthFrame {
  type?: string;
  sig?: string;
}

function b64ToBytes(b64: string): Uint8Array | null {
  try {
    const buf = Buffer.from(b64, "base64");
    return buf.length > 0 ? new Uint8Array(buf) : null;
  } catch {
    return null;
  }
}

/** First non-internal IPv4 address on this host, or null. */
export function pickLanAddress(): string | null {
  for (const ifaces of Object.values(os.networkInterfaces())) {
    for (const iface of ifaces ?? []) {
      if (iface.family === "IPv4" && !iface.internal) return iface.address;
    }
  }
  return null;
}

export class LanServer extends EventEmitter {
  private wss: WebSocketServer | null = null;
  private port = 0;
  private conns = new Set<LanConn>();
  private self: SelfRoomInfo | null = null;
  private pingTimer: ReturnType<typeof setInterval> | null = null;

  /**
   * Binds and starts. Resolves with the ACTUAL port (callers that pass 0 get
   * an ephemeral one). Throws on bind failure — callers treat LAN as
   * best-effort and fall back to relay-only.
   */
  async start(port: number, host = "0.0.0.0"): Promise<number> {
    if (this.wss) return this.port;
    const wss = new WebSocketServer({ port, host });
    await new Promise<void>((resolve, reject) => {
      wss.once("error", reject);
      wss.once("listening", () => resolve());
    });
    this.wss = wss;
    const addr = wss.address();
    this.port = typeof addr === "object" && addr ? addr.port : port;
    wss.on("connection", (ws: WebSocket) => { void this._onConnection(ws); });
    this.pingTimer = setInterval(() => {
      for (const conn of this.conns) {
        try { conn.ws.ping(); } catch { /* dying conn — liveness handles it */ }
      }
    }, PING_INTERVAL_MS);
    this.pingTimer.unref?.();
    return this.port;
  }

  stop(): void {
    if (this.pingTimer) { clearInterval(this.pingTimer); this.pingTimer = null; }
    for (const conn of this.conns) {
      try { conn.ws.terminate(); } catch { /* already gone */ }
    }
    this.conns.clear();
    try { this.wss?.close(); } catch { /* best-effort */ }
    this.wss = null;
    this.port = 0;
  }

  /** Registers our own room so clients see it in rooms/presence answers. */
  setSelfRoom(info: SelfRoomInfo): void {
    this.self = info;
  }

  /** `ip:port` to advertise in the relay hello (null when not running). */
  advertisedAddr(): string | null {
    if (!this.wss) return null;
    const ip = pickLanAddress();
    return ip ? `${ip}:${this.port}` : null;
  }

  /**
   * Outbound sink duck-typed by PlainPeerChannel in place of RelayClient.
   * Routes a wire line: envelopes for our pubkey are re-emitted as
   * "message" (pi consumes); others are forwarded to matching conns.
   */
  send(line: string): void {
    let outer: { peer?: string; room?: string; ct?: string };
    try { outer = JSON.parse(line); } catch { return; }
    if (!outer?.peer) return;
    if (this.self && outer.peer === this.self.pubkey) {
      this.emit("message", line);
      return;
    }
    const room = outer.room ?? DEFAULT_ROOM;
    const exact: LanConn[] = [];
    const samePubkey: LanConn[] = [];
    for (const conn of this.conns) {
      if (conn.pubkey !== outer.peer) continue;
      samePubkey.push(conn);
      if (conn.roomId === room) exact.push(conn);
    }
    const targets = exact.length > 0 ? exact : samePubkey;
    for (const conn of targets) {
      try { conn.ws.send(line); } catch { /* drop; client reconnects */ }
    }
  }

  // ── Connection lifecycle ────────────────────────────────────────────────────

  private async _onConnection(ws: WebSocket): Promise<void> {
    let settled = false;
    let conn: LanConn | null = null;

    // Single dispatcher, attached BEFORE the client speaks. The 'ws' package
    // delivers frames sent in one burst as synchronous events within a single
    // macrotask — a once-per-auth-frame reader consumes frame 1 and only
    // attaches a general handler in the following microtask, dropping frames
    // 2..n. So: auth frames route to the pending resolver; post-auth frames
    // route to _onClientLine.
    let authResolver: ((line: string) => void) | null = null;
    let authRejecter: ((err: Error) => void) | null = null;
    let authTimer: ReturnType<typeof setTimeout> | null = null;
    // Frames that arrive in the same burst as the auth handshake — after the
    // last auth frame resolved the wait but before the registration
    // continuation ran — are buffered here and flushed on register.
    const pendingLines: string[] = [];
    const clearAuthWait = (): void => {
      authResolver = null;
      authRejecter = null;
      if (authTimer) { clearTimeout(authTimer); authTimer = null; }
    };
    const fail = (reason: string): void => {
      if (settled) return;
      settled = true;
      clearAuthWait();
      try { ws.send(JSON.stringify({ type: "error", code: reason })); } catch {}
      try { ws.close(); } catch {}
    };
    const nextAuthFrame = (timeoutMs: number): Promise<string> =>
      new Promise<string>((resolve, reject) => {
        authResolver = resolve;
        authRejecter = reject;
        authTimer = setTimeout(() => {
          clearAuthWait();
          reject(new Error("lan auth timeout"));
        }, timeoutMs);
      });

    ws.on("message", (raw) => {
      const text = Buffer.isBuffer(raw) ? raw.toString() : String(raw);
      for (const line of text.split("\n")) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        if (authResolver) {
          const resolve = authResolver;
          clearAuthWait();
          resolve(trimmed);
        } else if (settled && conn) {
          this._onClientLine(conn, trimmed);
        } else {
          pendingLines.push(trimmed);
        }
      }
    });
    ws.on("close", () => {
      if (authRejecter) {
        const reject = authRejecter;
        clearAuthWait();
        reject(new Error("closed during auth"));
      }
      if (!conn) return;
      this.conns.delete(conn);
      const peer = conn.pubkey;
      if (![...this.conns].some((other) => other.pubkey === peer)) {
        this.emit("message", JSON.stringify({ type: "peer_offline", peer, since_ts: Date.now() }));
      }
      for (const other of this.conns) {
        if (other.subscribedPeers.has(conn.pubkey)) {
          this._sendTo(other, { type: "peer_offline", peer: conn.pubkey, since_ts: Date.now() });
        }
      }
    });
    ws.on("error", () => { try { ws.terminate(); } catch {} });

    // 1) client speaks first: {hello, pubkey, room_id?, lan_addr?, room_meta?}
    let hello: HelloFrame;
    try {
      hello = JSON.parse(await nextAuthFrame(HELLO_TIMEOUT_MS)) as HelloFrame;
    } catch { return void fail("auth_timeout"); }
    const pubkeyB64 = hello.pubkey ?? "";
    const pk = b64ToBytes(pubkeyB64);
    if (!pk || pk.length !== 32) return void fail("invalid_pubkey");

    // Reject a duplicate (pubkey, room) AT HELLO TIME — parity with the relay,
    // which answers the hello with {error: room_already_open} instead of a
    // challenge, so RelayClient.connect() surfaces RoomAlreadyOpenError.
    const roomId = hello.room_id ?? DEFAULT_ROOM;
    for (const c of this.conns) {
      if (c.pubkey === pubkeyB64 && c.roomId === roomId && c.ws.readyState === 1) {
        return void fail("room_already_open");
      }
    }

    // 2) challenge (32 random bytes, b64)
    const nonce = new Uint8Array(randomBytes(32));
    try { ws.send(JSON.stringify({ type: "challenge", nonce: Buffer.from(nonce).toString("base64") })); } catch { return; }

    // 3) {auth, sig} over the raw nonce bytes
    let sigB64: string | undefined;
    try {
      sigB64 = (JSON.parse(await nextAuthFrame(HELLO_TIMEOUT_MS)) as AuthFrame).sig;
    } catch { return void fail("auth_timeout"); }
    const sig = sigB64 ? b64ToBytes(sigB64) : null;
    if (!sig || sig.length !== 64 || !ed25519Verify(pk, nonce, sig)) {
      return void fail("invalid_sig");
    }

    // 4) register.
    conn = {
      ws,
      pubkey: pubkeyB64,
      roomId,
      lanAddr: hello.lan_addr,
      sinceTs: Date.now(),
      name: hello.room_meta?.name,
      cwd: hello.room_meta?.cwd,
      subscribedPeers: new Set<string>(),
    };
    settled = true;
    clearAuthWait();
    this.conns.add(conn);

    // Tell the newcomer about us + who else is here (best-effort parity with
    // the relay's presence fan-out on subscribe).
    this._announceSelfTo(conn);
    for (const other of this.conns) {
      if (other !== conn) {
        this._sendTo(conn, { type: "peer_online", peer: other.pubkey, lan_addr: other.lanAddr });
      }
    }
    for (const other of this.conns) {
      if (other !== conn && other.subscribedPeers.has(conn.pubkey)) {
        this._sendTo(other, { type: "peer_online", peer: conn.pubkey, lan_addr: conn.lanAddr });
      }
    }

    // Same-burst frames (buffered between auth resolution and registration).
    const buffered = pendingLines.splice(0);
    for (const line of buffered) this._onClientLine(conn, line);
  }
  private _onClientLine(conn: LanConn, line: string): void {
    let frame: Record<string, unknown>;
    try { frame = JSON.parse(line) as Record<string, unknown>; } catch { return; }

    // Envelope → route. Own pubkey = pi consumes via the "message" event.
    if (typeof frame.peer === "string" && typeof frame.ct === "string") {
      this.send(line);
      return;
    }

    // Control plane (presence/rooms), answered from local state.
    switch (frame.type) {
      case "pi_envelope": {
        // plan/72 PC→PC direct dial: mirror the relay's pi_forward
        // semantics. Addressed to us → convert to pi_envelope_in and feed
        // the local pi via the "message" event (same stream the relay path
        // uses). Addressed to another connected client → deliver the
        // converted frame to that conn (LAN transit for 3+ siblings).
        const toPc = typeof frame.to_pc === "string" ? frame.to_pc : "";
        const env = frame.envelope;
        if (!toPc || !env || typeof env !== "object") return;
        const inbound = { type: "pi_envelope_in", from_pc: conn.pubkey, envelope: env };
        if (this.self && toPc === this.self.pubkey) {
          this.emit("message", JSON.stringify(inbound));
          return;
        }
        for (const other of this.conns) {
          if (other.pubkey === toPc) this._sendTo(other, inbound);
        }
        return;
      }
      case "presence_check": {
        const wanted = Array.isArray(frame.peers) ? (frame.peers as string[]) : [];
        const states = wanted.map((peer) => this._presenceOf(peer));
        this._sendTo(conn, { type: "presence", states });
        return;
      }
      case "rooms_check": {
        this._sendTo(conn, { type: "rooms", peer: conn.pubkey, rooms: this._roomRows() });
        return;
      }
      case "subscribe_presence": {
        const peers = Array.isArray(frame.peers) ? (frame.peers as string[]) : [];
        for (const p of peers) conn.subscribedPeers.add(p);
        this._sendTo(conn, { type: "presence", states: peers.map((p) => this._presenceOf(p)) });
        return;
      }
      case "unsubscribe_presence": {
        const peers = Array.isArray(frame.peers) ? (frame.peers as string[]) : [];
        for (const p of peers) conn.subscribedPeers.delete(p);
        return;
      }
      default:
        return; // unknown control frame — ignore (relay parity: best-effort)
    }
  }

  // ── Local registry views ──────────────────────────────────────────────────

  private _presenceOf(peer: string): {
    peer: string; online: boolean; since_ts: number | null; lan_addr?: string;
  } {
    if (this.self && peer === this.self.pubkey) {
      return { peer, online: true, since_ts: this.self.startedAt, lan_addr: this.advertisedAddr() ?? undefined };
    }
    for (const conn of this.conns) {
      if (conn.pubkey === peer) {
        return { peer, online: true, since_ts: conn.sinceTs, lan_addr: conn.lanAddr };
      }
    }
    return { peer, online: false, since_ts: null };
  }

  private _roomRows(): Array<{ room_id: string; name: string | null; cwd: string; started_at: number }> {
    const rows: Array<{ room_id: string; name: string | null; cwd: string; started_at: number }> = [];
    if (this.self) {
      rows.push({
        room_id: this.self.roomId,
        name: this.self.name ?? null,
        cwd: this.self.cwd ?? "",
        started_at: this.self.startedAt,
      });
    }
    for (const conn of this.conns) {
      rows.push({ room_id: conn.roomId, name: conn.name ?? null, cwd: conn.cwd ?? "", started_at: conn.sinceTs });
    }
    return rows;
  }

  private _announceSelfTo(conn: LanConn): void {
    if (!this.self) return;
    this._sendTo(conn, {
      type: "room_announced",
      peer: this.self.pubkey,
      room_id: this.self.roomId,
      name: this.self.name ?? null,
      cwd: this.self.cwd ?? "",
      started_at: this.self.startedAt,
    });
  }

  private _sendTo(conn: LanConn, frame: Record<string, unknown>): void {
    try { conn.ws.send(JSON.stringify(frame)); } catch { /* drop */ }
  }
}
