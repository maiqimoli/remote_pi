import { exec } from "node:child_process";
import { readFile } from "node:fs/promises";
import type { QuotaWire } from "@remote-pi/protocol";

/** plan/73: PC-side quota visibility. Sources are pluggable; nothing here
 *  decrypts zcode credentials — token injection is explicit. */

export const DEFAULT_QUOTA_POLL_MS = 15 * 60 * 1000;

export interface QuotaSource {
	fetchQuota(): Promise<QuotaWire | null>;
}

function num(v: unknown): number | undefined {
	return typeof v === "number" && Number.isFinite(v) ? v : undefined;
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
		return pickQuota(o.quota as Record<string, unknown>);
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
}

export const ZPLAY_BALANCE_URL = "https://zcode.z.ai/api/v1/zcode-plan/billing/balance";

export function createZplayHttpSource(opts: ZplayHttpOptions): QuotaSource {
	const url = opts.url ?? ZPLAY_BALANCE_URL;
	const doFetch = opts.fetchImpl ?? fetch;
	return {
		fetchQuota: async () => {
			const u = new URL(url);
			if (opts.appVersion) u.searchParams.set("app_version", opts.appVersion);
			const headers: Record<string, string> = { authorization: "Bearer " + opts.token };
			if (opts.deviceMid) headers["x-device-mid"] = opts.deviceMid;
			try {
				const res = await doFetch(u, { headers, signal: AbortSignal.timeout(15_000) });
				if (!res.ok) return null;
				return parseQuota(await res.json());
			} catch {
				return null;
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
	send: (quota: QuotaWire) => void;
	pollMs?: number;
	now?: () => number;
}

/** Polls the source, dedupes concurrent fetches, and emits only on change. */
export class QuotaPublisher {
	private timer?: NodeJS.Timeout;
	private lastSent: QuotaWire | null = null;
	private inFlight = false;
	private stopped = false;
	readonly pollMs: number;

	constructor(private readonly opts: QuotaPublisherOptions) {
		this.pollMs = opts.pollMs ?? DEFAULT_QUOTA_POLL_MS;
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

	/** Returns true when a changed quota was sent. */
	async refresh(): Promise<boolean> {
		if (this.inFlight || this.stopped) return false;
		this.inFlight = true;
		try {
			const q = await this.opts.source.fetchQuota();
			if (!q) return false;
			if (quotaEquals(q, this.lastSent)) return false;
			const now = Math.floor((this.opts.now?.() ?? Date.now()) / 1000);
			const next: QuotaWire = { ...q, updated_at: q.updated_at ?? now };
			this.lastSent = next;
			this.opts.send(next);
			return true;
		} catch {
			return false;
		} finally {
			this.inFlight = false;
		}
	}
}
