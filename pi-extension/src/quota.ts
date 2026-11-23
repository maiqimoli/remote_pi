import { exec } from "node:child_process";
import { homedir } from "node:os";
import { readFile } from "node:fs/promises";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import type { QuotaTrendWire, QuotaWire } from "@remote-pi/protocol";

/** plan/73: PC-side quota visibility. Sources are pluggable; nothing here
 *  decrypts zcode credentials — token injection is explicit. */

export const DEFAULT_QUOTA_POLL_MS = 15 * 60 * 1000;

export interface QuotaSource {
	fetchQuota(): Promise<QuotaWire | null>;
}

function num(v: unknown): number | undefined {
	if (typeof v !== "number" || !Number.isFinite(v) || v < 0) return undefined;
	return v;
}

function pickQuota(o: Record<string, unknown>): QuotaWire | null {
	const remaining = num(o.remaining) ?? num(o.remaining_units) ?? num(o.remainingUnits);
	const total = num(o.total) ?? num(o.total_units) ?? num(o.totalUnits);
	const unit = o.unit === "prompts" ? "prompts" : o.unit === "tokens" ? "tokens" : undefined;
	const window =
		o.window === "5h" || o.window === "day" || o.window === "month" || o.window === "plan"
			? o.window
			: undefined;
	const updated_at = num(o.updated_at);
	if (remaining === undefined && total === undefined && unit === undefined && window === undefined) {
		return null;
	}
	const out: QuotaWire = {};
	if (remaining !== undefined) out.remaining = remaining;
	if (total !== undefined) out.total = total;
	if (unit !== undefined) out.unit = unit;
	if (window !== undefined) out.window = window;
	if (updated_at !== undefined) out.updated_at = updated_at;
	return out;
}

/** Accepts a QuotaWire, a {quota: ...} wrapper, or a zcode billing envelope
 *  ({code, data: {balances|plans: [...]}}). Returns null when nothing usable. */
export function parseQuota(payload: unknown): QuotaWire | null {
	if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null;
	const o = payload as Record<string, unknown>;
	const direct = pickQuota(o);
	if (direct) return direct;
	if (o.quota && typeof o.quota === "object" && !Array.isArray(o.quota)) {
		const inner = o.quota as Record<string, unknown>;
		if (inner.quota !== undefined) return null; // nested wrapper — reject
		return pickQuota(inner);
	}
	const data = o.data;
	if (!data || typeof data !== "object" || Array.isArray(data)) return null;
	const d = data as Record<string, unknown>;
	for (const key of ["balances", "plans"]) {
		const list = d[key];
		if (!Array.isArray(list)) continue;
		for (const item of list) {
			if (!item || typeof item !== "object" || Array.isArray(item)) continue;
			const q = pickQuota(item as Record<string, unknown>);
			if (q) return q;
		}
	}
	return pickQuota(d);
}

/** Equality for change-detection. updated_at is ignored so a re-fetch of the
 *  same numbers does not re-broadcast. */
export function quotaEquals(a: QuotaWire | null, b: QuotaWire | null): boolean {
	if (a === b) return true;
	if (!a || !b) return false;
	return (
		a.remaining === b.remaining &&
		a.total === b.total &&
		a.unit === b.unit &&
		a.window === b.window
	);
}

export function createCommandSource(cmd: string): QuotaSource {
	return {
		fetchQuota: () =>
			new Promise((resolve) => {
				exec(cmd, { timeout: 10_000, encoding: "utf8" }, (err, stdout) => {
					if (err) {
						resolve(null);
						return;
					}
					try {
						resolve(parseQuota(JSON.parse(stdout)));
					} catch {
						resolve(null);
					}
				});
			}),
	};
}

export function createFileSource(path: string): QuotaSource {
	return {
		fetchQuota: async () => {
			try {
				const raw = await readFile(path, "utf8");
				return parseQuota(JSON.parse(raw));
			} catch {
				return null;
			}
		},
	};
}

export interface ZplayHttpOptions {
	token: string;
	url?: string;
	appVersion?: string;
	deviceMid?: string;
	fetchImpl?: typeof fetch;
	/** 429/5xx retries before giving up (default 2). */
	retries?: number;
}

export const ZPLAY_BALANCE_URL = "https://zcode.z.ai/api/v1/zcode-plan/billing/balance";

export class TransientQuotaError extends Error {
	constructor(
		message: string,
		readonly retryAfterMs?: number,
	) {
		super(message);
		this.name = "TransientQuotaError";
	}
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

function backoffDelayMs(attempt: number, retryAfterMs?: number): number {
	if (retryAfterMs && retryAfterMs > 0) return Math.min(retryAfterMs, 5 * 60_000);
	return Math.min(1000 * 2 ** attempt, 30_000);
}

export function createZplayHttpSource(opts: ZplayHttpOptions): QuotaSource {
	const url = opts.url ?? ZPLAY_BALANCE_URL;
	const doFetch = opts.fetchImpl ?? fetch;
	const retries = opts.retries ?? 2;
	return {
		async fetchQuota() {
			let attempt = 0;
			for (;;) {
				const u = new URL(url);
				if (opts.appVersion) u.searchParams.set("app_version", opts.appVersion);
				const headers: Record<string, string> = {
					authorization: "Bearer " + opts.token,
				};
				if (opts.deviceMid) headers["x-device-mid"] = opts.deviceMid;
				try {
					const res = await doFetch(u, {
						headers,
						signal: AbortSignal.timeout(15_000),
					});
					if (res.ok) return parseQuota(await res.json());
					if (res.status === 429 || res.status >= 500) {
						const raw = res.headers.get("retry-after");
						const ra = raw === null ? NaN : Number(raw);
						const retryAfterMs =
							Number.isFinite(ra) && ra > 0 ? ra * 1000 : undefined;
						if (attempt < retries) {
							await sleep(backoffDelayMs(attempt, retryAfterMs));
							attempt += 1;
							continue;
						}
					}
					return null;
				} catch (err) {
					if (err instanceof TransientQuotaError) throw err;
					if (attempt < retries) {
						await sleep(backoffDelayMs(attempt));
						attempt += 1;
						continue;
					}
					return null;
				}
			}
		},
	};
}

/** Env-driven source selection. First match wins:
 *  REMOTE_PI_QUOTA_CMD > REMOTE_PI_QUOTA_FILE > REMOTE_PI_ZCODE_TOKEN.
 *  Returns null when none configured (publisher stays idle). */
export function createEnvQuotaSource(
	env: NodeJS.ProcessEnv = process.env,
): QuotaSource | null {
	const cmd = env.REMOTE_PI_QUOTA_CMD;
	if (cmd) return createCommandSource(cmd);
	const file = env.REMOTE_PI_QUOTA_FILE;
	if (file) return createFileSource(file);
	const token = env.REMOTE_PI_ZCODE_TOKEN;
	if (token) {
		return createZplayHttpSource({
			token,
			appVersion: env.REMOTE_PI_ZCODE_APP_VERSION,
			deviceMid: env.REMOTE_PI_ZCODE_DEVICE_MID,
		});
	}
	return null;
}

export interface QuotaPublisherOptions {
	source: QuotaSource;
	/** Return true when the quota actually went out (e.g. room is up).
	 *  Returning false keeps lastSent untouched so the next refresh retries. */
	send: (quota: QuotaWire) => boolean;
	pollMs?: number;
	now?: () => number;
	/** plan/74: every successful fetch (even unchanged) — history hook. */
	onSample?: (q: QuotaWire) => void;
}

/** Polls the source, dedupes concurrent fetches, and emits only on change. */
export class QuotaPublisher {
	private timer?: NodeJS.Timeout;
	private lastSent: QuotaWire | null = null;
	private inFlight = false;
	private stopped = false;
	/** plan/74 W1 — compact sparkline buckets attached to every outgoing frame. */
	private trend?: QuotaTrendWire;
	readonly pollMs: number;

	constructor(private readonly opts: QuotaPublisherOptions) {
		// Floor at 60s: z play balance is rate-limited (plan/73 W0 risk note).
		this.pollMs = Math.max(opts.pollMs ?? DEFAULT_QUOTA_POLL_MS, 60_000);
	}

	start(): void {
		if (this.timer) return;
		this.stopped = false;
		void this.refresh();
		this.timer = setInterval(() => void this.refresh(), this.pollMs);
		this.timer.unref?.();
	}

	stop(): void {
		this.stopped = true;
		if (this.timer) {
			clearInterval(this.timer);
			this.timer = undefined;
		}
	}

	get lastKnown(): QuotaWire | null {
		return this.lastSent;
	}

	/** Force-send the last accepted sample without the equality gate.
	 *  Used after a relay reconnect: a restarted relay loses in-memory room
	 *  meta, so the phone needs a fresh room_meta_update (plan/73 W2). */
	republish(): boolean {
		const q = this.lastSent;
		if (!q) return false;
		return this.opts.send(q);
	}

	/** plan/74 W1 — attach (or clear) the compact trend that rides along with
	 *  every outgoing quota frame. When the buckets actually changed and a
	 *  snapshot was already published, re-send so the app's sparkline updates
	 *  immediately instead of waiting for the next burn-down. */
	setTrend(trend: QuotaTrendWire | undefined): boolean {
		if (JSON.stringify(trend ?? null) === JSON.stringify(this.trend ?? null)) {
			return false;
		}
		this.trend = trend;
		if (!this.lastSent) return false;
		const { trend: _drop, ...rest } = this.lastSent;
		this.lastSent = trend ? { ...rest, trend } : rest;
		return this.opts.send(this.lastSent);
	}

	/** Returns true when a changed quota was sent. */
	async refresh(): Promise<boolean> {
		if (this.inFlight || this.stopped) return false;
		this.inFlight = true;
		try {
			const q = await this.opts.source.fetchQuota();
			if (!q) return false;
			try { this.opts.onSample?.(q); } catch { /* history must not break publish */ }
			if (quotaEquals(q, this.lastSent)) return false;
			const now = Math.floor((this.opts.now?.() ?? Date.now()) / 1000);
			const next: QuotaWire = {
				...q,
				updated_at: q.updated_at ?? now,
				...(this.trend ? { trend: this.trend } : {}),
			};
			// plan/73 W2 fix: a swallowed send (room not up / relay down) must
			// not mark the sample as published — otherwise the next refresh
			// sees an unchanged quota and never retries.
			if (!this.opts.send(next)) return false;
			this.lastSent = next;
			return true;
		} catch {
			return false;
		} finally {
			this.inFlight = false;
		}
	}
}

/** plan/73 增强: file config (~/.pi/remote/config.json) alongside LAN keys.
 *  Example:
 *  {"quota": {"cmd": "node ~/zcode-balance.mjs", "poll_ms": 900000}}
 *  or {"quota": {"file": "/tmp/quota.json"}}
 *  or {"quota": {"token": "...", "app_version": "3.18.2"}} */
export interface QuotaFileConfig {
	cmd?: unknown;
	file?: unknown;
	token?: unknown;
	zplay_token?: unknown;
	poll_ms?: unknown;
	url?: unknown;
	app_version?: unknown;
	device_mid?: unknown;
}

export function readQuotaConfig(
	path: string = join(homedir(), ".pi", "remote", "config.json"),
): QuotaFileConfig | null {
	try {
		const raw = JSON.parse(readFileSync(path, "utf8")) as { quota?: unknown };
		if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
		const q = raw.quota;
		if (!q || typeof q !== "object" || Array.isArray(q)) return null;
		return q as QuotaFileConfig;
	} catch {
		return null;
	}
}

const strOpt = (v: unknown): string | undefined =>
	typeof v === "string" && v.trim().length > 0 ? v.trim() : undefined;
const posNum = (v: unknown): number | undefined =>
	typeof v === "number" && Number.isFinite(v) && v > 0 ? v : undefined;

/** Unified source resolution. Config file wins over env for the same slot;
 *  slot order is cmd > file > zplay token. `pollMs` only from config. */
export function createQuotaSource(
	env: NodeJS.ProcessEnv = process.env,
	configPath?: string,
): { source: QuotaSource | null; pollMs?: number } {
	const cfg = readQuotaConfig(configPath);
	const cmd = strOpt(cfg?.cmd) ?? strOpt(env.REMOTE_PI_QUOTA_CMD);
	if (cmd) return { source: createCommandSource(cmd), pollMs: posNum(cfg?.poll_ms) };
	const file = strOpt(cfg?.file) ?? strOpt(env.REMOTE_PI_QUOTA_FILE);
	if (file) return { source: createFileSource(file), pollMs: posNum(cfg?.poll_ms) };
	const token =
		strOpt(cfg?.token) ?? strOpt(cfg?.zplay_token) ?? strOpt(env.REMOTE_PI_ZCODE_TOKEN);
	if (token) {
		return {
			source: createZplayHttpSource({
				token,
				url: strOpt(cfg?.url) ?? strOpt(env.REMOTE_PI_ZCODE_URL),
				appVersion:
					strOpt(cfg?.app_version) ?? strOpt(env.REMOTE_PI_ZCODE_APP_VERSION),
				deviceMid:
					strOpt(cfg?.device_mid) ?? strOpt(env.REMOTE_PI_ZCODE_DEVICE_MID),
			}),
			pollMs: posNum(cfg?.poll_ms),
		};
	}
	return { source: null };
}
