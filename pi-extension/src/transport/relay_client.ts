import { EventEmitter } from "node:events";
import WebSocket from "ws";
import { ed25519Sign } from "../pairing/crypto.js";
import type { Ed25519Keypair } from "../pairing/crypto.js";
import type { QuotaWire } from "@remote-pi/protocol";

const AUTH_TIMEOUT_MS = 5_000;

/**
 * Liveness watchdog. The relay sends a WS Ping every ~25s (relay `peer.rs`),
 * so a healthy connection sees inbound frames at least that often. If NOTHING
 * arrives for this long the socket is silently dead — NAT/router idle drop,
 * laptop sleep, or the relay/Cloudflare reaping the connection WITHOUT a clean
 * close frame. That half-open case never fires `close`, so reconnect never
 * triggers and a background daemon sits "online" but dead after a few idle
 * hours. We force-close on timeout so `close` drives the caller's reconnect.
 */
const LIVENESS_TIMEOUT_MS = 70_000;  // ~2.8 missed relay pings → confidently dead
const LIVENESS_CHECK_MS = 20_000;

/** Relay control messages (sent/received during auth). */
interface HelloMsg {
  type: "hello";
  pubkey: string;
  room_id?: string;
  room_meta?: RoomMeta;
  /** plan/15 LAN-direct probing: advertised listener address (ip:port). */
  lan_addr?: string;
}
interface ChallengeMsg { type: "challenge"; nonce: string }
interface AuthMsg { type: "auth"; sig: string }

export interface RoomMeta {
  name: string;
  cwd: string;
  /** Friendly model name (e.g. "claude-sonnet-4.5"). Optional — pi-ext sends
   *  when `ExtensionContext.model` is available; relay/app tolerate absence. */
  model?: string;
  /** Process identifier (pid) of the announcing pi instance. Lets the app
   *  disambiguate same-name rooms (subagents, parallel terminals).
   *  Optional - older relays strip it, older apps ignore it. */
  instance?: string;
  /** plan/73: provider quota snapshot (all fields optional — send what is
   *  known). Seeded in the hello when available; updates flow as
   *  room_meta_update patches. Older relays/apps ignore it. */
  quota?: QuotaWire | null;
  /** plan/122: how this daemon is hosted — "headless" (pi --mode rpc,
   *  e.g. supervisor-managed) or "tui" (interactive terminal). Lets the
   *  app badge tiles so backend-run daemons are visible as such. */
  run_mode?: "tui" | "headless";
  /** plan/122: true when pi-supervisord spawned this daemon
   *  (REMOTE_PI_DAEMON=1). Undefined = legacy/hand-launched. */
  supervised?: boolean;
}

/** Control frame sent to relay (not routed to app peer). */
export interface RoomMetaUpdateFrame {
  type: "room_meta_update";
  room_id: string;
  /** Merge-patch semantics: absent key = unchanged; quota present =
   *  wholesale replace of the whole quota object. */
  meta: { model?: string; quota?: QuotaWire | null };
}

export interface ConnectOptions {
  roomId?: string;
  roomMeta?: RoomMeta;
  /** plan/15 LAN-direct probing: this peer's LAN listener (ip:port), when a
   *  direct socket is up. Advertised in the hello so the relay includes it in
   *  peer_online/presence and same-LAN peers can bypass the relay. */
  lanAddr?: string;
}

/** Relay rejected hello because another peer already holds (pubkey, room_id). */
export class RoomAlreadyOpenError extends Error {
  constructor(public readonly roomId: string | undefined) {
    super(
      roomId
        ? `relay rejected hello: room ${roomId} already open for this peer`
        : "relay rejected hello: peer already connected",
    );
    this.name = "RoomAlreadyOpenError";
  }
}

export interface RelayClientEvents {
  /** A single JSONL line delivered by the relay (outer envelope). */
  message: [line: string];
  close: [];
  error: [err: Error];
}

/**
 * Thin WebSocket client for the Remote Pi relay.
 *
 * Lifecycle:
 *   const relay = new RelayClient(url, ed25519Keypair)
 *   await relay.connect()          // opens WS + runs Ed25519 challenge-response
 *   relay.on("message", line => …) // outer envelopes: { peer, ct }
 *   relay.send(jsonLine)           // write to relay
 *   relay.close()
 *
 * Auth sequence (pairing.md §Challenge-response):
 *   → { type:"hello",     pubkey: "<Ed25519 pubkey base64>" }
 *   ← { type:"challenge", nonce:  "<32 bytes base64>" }
 *   → { type:"auth",      sig:    "<Ed25519 sig base64>" }
 */
export class RelayClient extends EventEmitter {
  private ws: WebSocket | null = null;
  /** Epoch ms of the last inbound frame (message / relay ping / pong). */
  private lastActivityAt = 0;
  private livenessTimer: ReturnType<typeof setInterval> | null = null;

  constructor(
    private readonly url: string,
    private readonly keypair: Ed25519Keypair,
  ) {
    super();
  }

  // ── Public API ──────────────────────────────────────────────────────────────

  /**
   * Remote address of the established socket (IPv6 in bracketed form), or
   * null before open / after close. Feeds relay-path classification
   * (plan/126): LAN vs WAN-v6-direct vs tunnel. `ws` exposes it on the
   * underlying net socket; guarded because the field is not in ws's types.
   */
  get remoteAddress(): string | null {
    const sock = (this.ws as unknown as { _socket?: { remoteAddress?: string } } | null)?._socket;
    return sock?.remoteAddress ?? null;
  }

  /**
   * Connects and completes Ed25519 auth.  Resolves when relay is ready.
   *
   * `options.roomId` (12-char id derived from cwd, see `src/rooms.ts`) is
   * included in the hello so the relay can multiplex N concurrent peers
   * with the same Ed25519 pubkey but different rooms (one pi-ext per cwd).
   * Omitting `roomId` is backward-compat with old relays (treated as the
   * default "main" room server-side).
   *
   * Throws `RoomAlreadyOpenError` if the relay rejects the hello because
   * another peer already holds the (pubkey, room_id) tuple. Caller (e.g.
   * `_cmdStart`) maps that to a clearer UI message.
   */
  async connect(options: ConnectOptions = {}): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      const ws = new WebSocket(this.url);
      this.ws = ws;

      ws.on("error", (err) => reject(err));

      ws.on("open", async () => {
        try {
          await this._authenticate(ws, options);

          // Auth done — wire persistent message handler. Every inbound frame
          // (data, plus the relay's keepalive ping/pong below) refreshes the
          // liveness clock.
          this.lastActivityAt = Date.now();
          ws.on("message", (raw) => {
            this.lastActivityAt = Date.now();
            const text = Buffer.isBuffer(raw) ? raw.toString() : String(raw);
            for (const line of text.split("\n")) {
              const trimmed = line.trim();
              if (trimmed) this.emit("message", trimmed);
            }
          });
          // The relay pings every ~25s; `ws` auto-replies Pong (keeping the
          // relay's view of us alive). The relay ignores client pings rather
          // than ponging, so these inbound pings — not a ping/pong we initiate
          // — are our liveness signal.
          ws.on("ping", () => { this.lastActivityAt = Date.now(); });
          ws.on("pong", () => { this.lastActivityAt = Date.now(); });

          ws.on("close", () => {
            this._stopLiveness();
            this.emit("close");
          });
          this._startLiveness(ws);
          resolve();
        } catch (err) {
          ws.terminate();
          reject(err);
        }
      });
    });
  }

  /** True only while the authenticated Relay WebSocket is currently open. */
  isOpen(): boolean {
    return this.ws?.readyState === WebSocket.OPEN;
  }

  /** Sends a raw line to the relay (caller is responsible for framing). */
  send(line: string): void {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) {
      throw new Error("relay: not connected");
    }
    this.ws.send(line);
  }

  /**
   * Sends a control frame to the relay (not routed to app peer). Used for
   * out-of-band metadata updates like `room_meta_update`. Silently no-ops if
   * the WS isn't open (best-effort: control frames are observational; we
   * don't want them throwing inside SDK event callbacks).
   */
  sendControl(frame: object): void {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    this.ws.send(JSON.stringify(frame));
  }

  close(): void {
    this._stopLiveness();
    this.ws?.close();
    this.ws = null;
  }

  // ── Liveness watchdog ─────────────────────────────────────────────────────

  /** Force-close the WS when no inbound frame has arrived for
   *  `LIVENESS_TIMEOUT_MS` — see the constant's doc for why. `terminate()`
   *  fires `close`, which the owner turns into a reconnect. */
  private _startLiveness(ws: WebSocket): void {
    this._stopLiveness();
    this.livenessTimer = setInterval(() => {
      if (Date.now() - this.lastActivityAt > LIVENESS_TIMEOUT_MS) {
        this._stopLiveness();
        ws.terminate();
      }
    }, LIVENESS_CHECK_MS);
  }

  private _stopLiveness(): void {
    if (this.livenessTimer) {
      clearInterval(this.livenessTimer);
      this.livenessTimer = null;
    }
  }

  // ── Auth ────────────────────────────────────────────────────────────────────

  private async _authenticate(ws: WebSocket, opts: ConnectOptions): Promise<void> {
    const pubkeyB64 = Buffer.from(this.keypair.publicKey).toString("base64");
    const hello: HelloMsg = { type: "hello", pubkey: pubkeyB64 };
    if (opts.roomId) hello.room_id = opts.roomId;
    if (opts.roomMeta) hello.room_meta = opts.roomMeta;
    if (opts.lanAddr) hello.lan_addr = opts.lanAddr;
    this._rawSend(ws, JSON.stringify(hello));

    const challengeRaw = await this._nextMsg(ws);
    let challenge: ChallengeMsg | { type: "error"; code?: string; message?: string };
    try {
      challenge = JSON.parse(challengeRaw) as typeof challenge;
    } catch {
      throw new Error(`relay auth_failed: not JSON: ${challengeRaw}`);
    }
    if (challenge.type === "error") {
      const code = (challenge as { code?: string }).code ?? "";
      if (code === "room_already_open") {
        throw new RoomAlreadyOpenError(opts.roomId);
      }
      throw new Error(`relay rejected hello: ${code || (challenge as { message?: string }).message || "unknown"}`);
    }
    if (challenge.type !== "challenge" || !(challenge as ChallengeMsg).nonce) {
      throw new Error(`relay auth_failed: expected challenge, got ${challengeRaw}`);
    }

    const nonce = Buffer.from((challenge as ChallengeMsg).nonce, "base64");
    const sig = ed25519Sign(this.keypair.secretKey, nonce);
    const auth: AuthMsg = {
      type: "auth",
      sig: Buffer.from(sig).toString("base64"),
    };
    this._rawSend(ws, JSON.stringify(auth));

    // Relay does not send an explicit "ok" — it simply starts routing.
    // Proceed immediately after sending auth.
  }

  /** Waits for the next single WS message with a timeout. */
  private _nextMsg(ws: WebSocket): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      const timer = setTimeout(
        () => reject(new Error("relay auth timeout")),
        AUTH_TIMEOUT_MS,
      );
      ws.once("message", (raw) => {
        clearTimeout(timer);
        resolve(Buffer.isBuffer(raw) ? raw.toString() : String(raw));
      });
    });
  }

  private _rawSend(ws: WebSocket, data: string): void {
    ws.send(data);
  }
}
