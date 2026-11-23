import { appendFile, mkdir, readFile, rename, stat, writeFile } from "node:fs/promises";
import { dirname } from "node:path";
import type { QuotaWire } from "@remote-pi/protocol";

/** plan/74: local quota samples (JSONL) so a future tile/chart can draw
 *  5h / day / month trends. Append-only; rotated when the file grows past
 *  maxBytes (keep the newest half). Never throws to the caller. */

export interface QuotaSample {
	/** Epoch milliseconds. */
	ts: number;
	remaining?: number;
	total?: number;
	unit?: "tokens" | "prompts";
	window?: "5h" | "day" | "month" | "plan";
}

export const DEFAULT_QUOTA_HISTORY_PATH = "~/.pi/remote/quota-history.jsonl";
export const MAX_QUOTA_HISTORY_BYTES = 256 * 1024;
const KEEP_AFTER_ROTATE = 1000;

export function toSample(q: QuotaWire, now: number): QuotaSample {
	const s: QuotaSample = { ts: now };
	if (typeof q.remaining === "number" && q.remaining >= 0) s.remaining = q.remaining;
	if (typeof q.total === "number" && q.total >= 0) s.total = q.total;
	if (q.unit === "tokens" || q.unit === "prompts") s.unit = q.unit;
	if (q.window === "5h" || q.window === "day" || q.window === "month" || q.window === "plan") {
		s.window = q.window;
	}
	return s;
}

function parseLine(line: string): QuotaSample | null {
	try {
		const o = JSON.parse(line) as Partial<QuotaSample>;
		if (typeof o.ts !== "number" || !Number.isFinite(o.ts)) return null;
		const s: QuotaSample = { ts: o.ts };
		if (typeof o.remaining === "number") s.remaining = o.remaining;
		if (typeof o.total === "number") s.total = o.total;
		if (o.unit === "tokens" || o.unit === "prompts") s.unit = o.unit;
		if (o.window === "5h" || o.window === "day" || o.window === "month" || o.window === "plan") {
			s.window = o.window;
		}
		return s;
	} catch {
		return null;
	}
}

/** plan/74 W1 — coarse down-sample for the wire (bounded length).
 *
 *  Buckets the samples into at most `buckets` equal time slices and reports
 *  the average *percent remaining* per slice, oldest → newest. Percent is
 *  taken against the newest sample's `total` when present, else against the
 *  highest remaining value seen (so the chart can still show a burn-down
 *  shape when the provider never reports a total).
 *
 *  Returns undefined when there is nothing meaningful to draw (<2 samples,
 *  or a zero-length time span). Never throws. */
export function buildTrend(
	samples: QuotaSample[],
	buckets = 24,
): { span?: number; pct: number[] } | undefined {
	if (buckets < 2) buckets = 2;
	if (buckets > 24) buckets = 24;
	const pts = samples.filter(
		(s) => typeof s.remaining === "number" && Number.isFinite(s.remaining) && s.remaining >= 0,
	);
	if (pts.length < 2) return undefined;
	const first = pts[0]!;
	const last = pts[pts.length - 1]!;
	const spanMs = last.ts - first.ts;
	if (!(spanMs > 0)) return undefined;

	const newestTotal = [...pts].reverse().find((s) => (s.total ?? 0) > 0)?.total;
	const peak = pts.reduce((m, s) => Math.max(m, s.remaining ?? 0), 0);
	const baseline = (newestTotal ?? 0) > 0 ? newestTotal! : peak;
	if (!(baseline > 0)) return undefined;

	const sums = new Array<number>(buckets).fill(0);
	const counts = new Array<number>(buckets).fill(0);
	for (const s of pts) {
		const t = (s.ts - first.ts) / spanMs;
		let i = Math.floor(t * buckets);
		if (i < 0) i = 0;
		if (i >= buckets) i = buckets - 1;
		sums[i] = sums[i]! + (s.remaining ?? 0);
		counts[i] = counts[i]! + 1;
	}

	const pct: number[] = [];
	let carry = 0;
	let started = false;
	for (let i = 0; i < buckets; i++) {
		if (counts[i]! > 0) {
			carry = sums[i]! / counts[i]!;
			started = true;
		}
		if (!started) continue;
		const p = Math.round((carry / baseline) * 1000) / 10;
		pct.push(Math.max(0, Math.min(100, p)));
	}
	if (pct.length < 2) return undefined;
	return { span: Math.max(1, Math.round(spanMs / buckets / 1000)), pct };
}

export class QuotaHistory {
	private chain: Promise<void> = Promise.resolve();

	constructor(
		readonly path: string,
		private readonly maxBytes: number = MAX_QUOTA_HISTORY_BYTES,
	) {}

	/** Serialized append; errors are swallowed (history must not break publish). */
	append(q: QuotaWire, now: number = Date.now()): Promise<void> {
		this.chain = this.chain.then(() => this.writeOne(q, now)).catch(() => {});
		return this.chain;
	}

	private async writeOne(q: QuotaWire, now: number): Promise<void> {
		await mkdir(dirname(this.path), { recursive: true, mode: 0o700 });
		const line = JSON.stringify(toSample(q, now)) + "\n";
		await appendFile(this.path, line, { mode: 0o600 });
		await this.maybeRotate();
	}

	private async maybeRotate(): Promise<void> {
		const st = await stat(this.path).catch(() => null);
		if (!st || st.size < this.maxBytes) return;
		const raw = await readFile(this.path, "utf8").catch(() => "");
		const lines = raw.split("\n").filter(Boolean);
		// Keep the newest tail that fits ~half the budget (~80 B/line).
		const keepCount = Math.max(
			1,
			Math.min(KEEP_AFTER_ROTATE, Math.floor(this.maxBytes / 2 / 80)),
		);
		const keep = lines.slice(-keepCount);
		const tmp = this.path + ".tmp";
		await writeFile(tmp, keep.join("\n") + "\n", { mode: 0o600 });
		await rename(tmp, this.path);
	}

	/** Newest-last samples, at most `limit` lines, corrupt lines skipped. */
	async read(limit = 500): Promise<QuotaSample[]> {
		const raw = await readFile(this.path, "utf8").catch(() => null);
		if (raw === null) return [];
		const lines = raw.split("\n").filter(Boolean).slice(-limit);
		const out: QuotaSample[] = [];
		for (const line of lines) {
			const s = parseLine(line);
			if (s) out.push(s);
		}
		return out;
	}
}
