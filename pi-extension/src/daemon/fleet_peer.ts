import { hostname } from "node:os";
import { RelayClient, type RoomMeta } from "../transport/relay_client.js";
import type { Ed25519Keypair } from "../pairing/crypto.js";
import { canonicalizeEd25519PublicKey } from "../mesh/encoding.js";

/**
 * Fleet peer (plan/123 D1) — the supervisor's permanent relay presence.
 *
 * The supervisor itself never had a relay connection: when every daemon is
 * stopped (or before the first one starts), the app sees NOTHING for this
 * machine — no rooms, no way to ask anything. The fleet peer fixes that:
 * a small RelayClient owned by the supervisord process that
 *
 *   - joins the machine's fleet room (`fleet-<hostname>`) so the relay
 *     registry holds a stable `(pubkey, room)` address for the machine
 *     (relay `forward` matches on the exact pair — see peers/registry.rs);
 *   - accepts `fleet_request` frames from paired Owner devices and executes
 *     them through the SAME `_handleRequest` dispatcher the CLI UDS uses,
 *     replying `fleet_reply` (or `fleet_error`);
 *   - reconnects with exponential backoff; its online/offline transitions
 *     are the relay's "machine is awake" signal (plan/124 will build on it).
 *
 * Wire contract (W1; W2 formalizes relay-side routing/policy):
 *   app → fleet: outer `{ peer: <fleet pubkey>, room: <fleet room>, ct }`
 *                inner `{ type: "fleet_request", req_id, req: ControlRequest }`
 *   fleet → app: outer `{ peer: <app pubkey>, ct }`   (roomless — the app's
 *                connection is roomless, mirroring index.ts reply paths)
 *                inner `{ type: "fleet_reply", req_id, reply }` |
 *                       `{ type: "fleet_error", req_id, error }`
 *
 * `ct` is base64 of the inner JSON (same envelope encoding index.ts uses —
 * the relay routes it opaquely and rewrites `peer` so we see the sender).
 *
 * Authorization: the outer envelope's `peer` (sender Ed25519 pubkey, standard
 * base64 per relay peer.rs) must be one of the Owner pubkeys already paired
 * on this machine (peers.json `remote_epk`) — the same trust set interactive
 * sessions use. No new pairing ceremony. Comparison goes through
 * `canonicalizeEd25519PublicKey` so std/urlsafe/padded encodings all match.
 */

export interface FleetTransport {
  connect(opts?: { roomId?: string; roomMeta?: RoomMeta }): Promise<void>;
  send(line: string): void;
  close(): void;
  on(event: string, cb: (...args: unknown[]) => void): unknown;
  off(event: string, cb: (...args: unknown[]) => void): unknown;
}

export type FleetTransportFactory = (
  url: string,
  keypair: Ed25519Keypair,
) => FleetTransport;

export interface FleetPeerOptions {
  relayUrl: string;
  keypair: Ed25519Keypair;
  /** Executes one ControlRequest (as a plain object) through the supervisor's
   *  `_handleRequest` dispatcher and resolves with its ControlReply. */
  handleRequest: (req: unknown) => Promise<unknown>;
  /** Owner pubkey allowlist (base64). Defaults to peers.json owners via
   *  `listOwnerPubkeys`. Re-read at most once per OWNER_CACHE_MS. */
  ownerPubkeys?: () => Promise<unknown[]>;
  /** Transport seam for tests. Defaults to `new RelayClient(url, keypair)`. */
  transportFactory?: FleetTransportFactory;
  /** Machine label for the room id/meta. Defaults to `os.hostname()`. */
  machineName?: string;
  /** Per-request wall clock budget (ms) — a hung supervisor op must not
   *  wedge the peer. Defaults to 30s. */
  requestTimeoutMs?: number;
  /** Reconnect backoff tuning (ms) — exposed for tests. */
  reconnectBaseMs?: number;
  reconnectMaxMs?: number;
  /** Log sink. Defaults to stderr with a `[fleet-peer]` prefix. */
  log?: (line: string) => void;
}

const FLEET_ROOM_PREFIX = "fleet-";
const OWNER_CACHE_MS = 60_000;
const DEFAULT_REQUEST_TIMEOUT_MS = 30_000;
const DEFAULT_RECONNECT_BASE_MS = 1_000;
const DEFAULT_RECONNECT_MAX_MS = 60_000;

/** Stable per-machine fleet room id: `fleet-<sanitized hostname>`. */
export function fleetRoomIdFor(machineName: string): string {
  const sane = machineName
    .toLowerCase()
    .replace(/[^a-z0-9.-]+/g, "-")
    .replace(/^[.-]+|[.-]+$/g, "");
  return FLEET_ROOM_PREFIX + (sane || "host");
}

/** Inner frame the app device sends to the fleet peer. */
export interface FleetRequestFrame {
  type: "fleet_request";
  req_id: string;
  req: unknown;
}

/** Inner frame the fleet peer replies with on success. */
export interface FleetReplyFrame {
  type: "fleet_reply";
  req_id: string;
  reply: unknown;
}

/** Inner frame the fleet peer replies with on failure. */
export interface FleetErrorFrame {
  type: "fleet_error";
  req_id: string;
  error: string;
}

type FleetInnerFrame = FleetRequestFrame | FleetReplyFrame | FleetErrorFrame;

export class FleetPeer {
  readonly roomId: string;
  private readonly baseMs: number;
  private readonly maxMs: number;
  private readonly requestTimeoutMs: number;
  private readonly machineName: string;
  private readonly log: (line: string) => void;
  private transport: FleetTransport | null = null;
  private running = false;
  private loopPromise: Promise<void> | null = null;
  private backoffMs: number;
  /** Pending-backoff wakeup so stop() exits the loop promptly. */
  private wakeStop: (() => void) | null = null;
  private ownerCache: { at: number; keys: Set<string> } | null = null;

  constructor(private readonly opts: FleetPeerOptions) {
    this.machineName = opts.machineName ?? hostname();
    this.roomId = fleetRoomIdFor(this.machineName);
    this.baseMs = opts.reconnectBaseMs ?? DEFAULT_RECONNECT_BASE_MS;
    this.maxMs = opts.reconnectMaxMs ?? DEFAULT_RECONNECT_MAX_MS;
    this.backoffMs = this.baseMs;
    this.requestTimeoutMs = opts.requestTimeoutMs ?? DEFAULT_REQUEST_TIMEOUT_MS;
    this.log = opts.log ?? ((line) => process.stderr.write(`[fleet-peer] ${line}\n`));
  }

  isRunning(): boolean {
    return this.running;
  }

  /** Idempotent. Resolves once the connect loop is parked (never rejects). */
  async start(): Promise<void> {
    if (this.running) return;
    this.running = true;
    this.backoffMs = this.baseMs;
    this.loopPromise = this._loop();
    await Promise.race([this._firstAuth(), Promise.resolve()]);
  }

  /** Idempotent. Closes the live transport (if any) and parks the loop. */
  async stop(): Promise<void> {
    this.running = false;
    this.transport?.close();
    this.transport = null;
    this.wakeStop?.();
    this.wakeStop = null;
    await this.loopPromise?.catch(() => { /* loop never rejects */ });
    this.loopPromise = null;
  }

  /** Resolves once the first transport reports a successful (authed) connect,
   *  or null if the peer stopped / failed before that. Test convenience. */
  private firstAuthResolve: (() => void) | null = null;
  private _firstAuth(): Promise<void> | null {
    return this.firstAuthResolve
      ? new Promise((resolve) => this.firstAuthResolve = resolve)
      : null;
  }
  private _markFirstAuth(): void {
    const r = this.firstAuthResolve;
    this.firstAuthResolve = null;
    r?.();
  }
  private _armFirstAuth(): void {
    if (!this.firstAuthResolve) {
      let resolver: (() => void) | null = null;
      this.firstAuthResolve = () => resolver?.();
      resolver = () => this.firstAuthResolve = null;
    }
  }

  private async _loop(): Promise<void> {
    const factory: FleetTransportFactory =
      this.opts.transportFactory ??
      ((url, kp) => new RelayClient(url, kp) as unknown as FleetTransport);
    while (this.running) {
      const t = factory(this.opts.relayUrl, this.opts.keypair);
      this.transport = t;
      const closed = new Promise<void>((resolve) => t.on("close", () => resolve()));
      t.on("message", (line) => void this._onLine(t, String(line)));
      t.on("error", (err) => {
        this.log(`transport error: ${String((err as Error)?.message ?? err)}`);
      });
      try {
        this._armFirstAuth();
        await t.connect({ roomId: this.roomId, roomMeta: this._roomMeta() });
        this._markFirstAuth();
        this.backoffMs = this.baseMs; // a full hello+auth cycle succeeded
        this.log(`online (room ${this.roomId})`);
        await closed;
        this.log("connection closed");
      } catch (err) {
        this._markFirstAuth();
        this.log(`connect failed: ${String((err as Error)?.message ?? err)}`);
        try { t.close(); } catch { /* already dead */ }
      }
      this.transport = null;
      if (!this.running) return;
      await this._sleep(this.backoffMs);
      this.backoffMs = Math.min(this.backoffMs * 5, this.maxMs);
    }
  }

  private _roomMeta(): RoomMeta {
    return {
      name: `${this.machineName} fleet`,
      cwd: "~",
      // plan/122 fields, reused honestly: the peer is headless and owned by
      // the supervisor. W2/W3 decide how the app renders fleet rooms.
      run_mode: "headless",
      supervised: true,
    };
  }

  private _sleep(ms: number): Promise<void> {
    return new Promise((resolve) => {
      const timer = setTimeout(() => { this.wakeStop = null; resolve(); }, ms);
      this.wakeStop = () => { clearTimeout(timer); this.wakeStop = null; resolve(); };
    });
  }

  private async _onLine(t: FleetTransport, line: string): Promise<void> {
    let outer: { peer?: unknown; ct?: unknown };
    try { outer = JSON.parse(line) as { peer?: unknown; ct?: unknown }; }
    catch { return; } // not an envelope — ignore
    if (typeof outer.peer !== "string" || typeof outer.ct !== "string") return;

    let inner: FleetInnerFrame;
    try {
      inner = JSON.parse(Buffer.from(outer.ct, "base64").toString("utf8")) as FleetInnerFrame;
    } catch { return; } // undecodable inner — ignore
    if (inner?.type !== "fleet_request") return; // not ours; stay quiet

    const reqId = typeof inner.req_id === "string" ? inner.req_id : "";
    if (!reqId || inner.req === null || typeof inner.req !== "object") {
      this._reply(t, outer.peer, { type: "fleet_error", req_id: reqId, error: "malformed fleet_request" });
      return;
    }

    if (!(await this._isOwner(outer.peer))) {
      this.log(`rejected fleet_request from non-owner peer …${outer.peer.slice(-8)}`);
      this._reply(t, outer.peer, {
        type: "fleet_error",
        req_id: reqId,
        error: "forbidden: sender is not a paired owner",
      });
      return;
    }

    try {
      const reply = await this._withTimeout(this.opts.handleRequest(inner.req));
      this._reply(t, outer.peer, { type: "fleet_reply", req_id: reqId, reply });
    } catch (err) {
      this._reply(t, outer.peer, {
        type: "fleet_error",
        req_id: reqId,
        error: String((err as Error)?.message ?? err),
      });
    }
  }

  private _reply(t: FleetTransport, toPeer: string, inner: FleetReplyFrame | FleetErrorFrame): void {
    const ct = Buffer.from(JSON.stringify(inner)).toString("base64");
    try { t.send(JSON.stringify({ peer: toPeer, ct })); }
    catch (err) {
      this.log(`reply send failed: ${String((err as Error)?.message ?? err)}`);
    }
  }

  private async _isOwner(peerB64: string): Promise<boolean> {
    const now = Date.now();
    if (!this.ownerCache || now - this.ownerCache.at > OWNER_CACHE_MS) {
      const raw = this.opts.ownerPubkeys
        ? await this.opts.ownerPubkeys()
        : (await this._defaultOwners()) as unknown[];
      const keys = new Set<string>();
      for (const k of raw) {
        if (typeof k !== "string" || k.length === 0) continue;
        try { keys.add(canonicalizeEd25519PublicKey(k)); } catch { continue; }
      }
      this.ownerCache = { at: now, keys };
    }
    try {
      return this.ownerCache.keys.has(canonicalizeEd25519PublicKey(peerB64));
    } catch {
      return false; // not even a valid pubkey — never an owner
    }
  }

  private _defaultOwners(): Promise<unknown[]> {
    // Imported lazily to keep the module graph light for tests that inject
    // ownerPubkeys and never touch the keyring-backed storage.
    return import("../pairing/storage.js").then((m) => m.listOwnerPubkeys());
  }

  private _withTimeout(p: Promise<unknown>): Promise<unknown> {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(
        () => reject(new Error(`fleet_request timed out after ${this.requestTimeoutMs}ms`)),
        this.requestTimeoutMs,
      );
      p.then(
        (v) => { clearTimeout(timer); resolve(v); },
        (e) => { clearTimeout(timer); reject(e); },
      );
    });
  }
}
