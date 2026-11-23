import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { QuotaHistory, buildTrend, toSample } from "./quota_history.js";

describe("QuotaHistory (plan/74)", () => {
	it("appends jsonl samples and reads them back", async () => {
		const dir = mkdtempSync(join(tmpdir(), "qh-"));
		const h = new QuotaHistory(join(dir, "quota-history.jsonl"));
		await h.append({ remaining: 1, total: 2, unit: "tokens", window: "month" }, 1000);
		await h.append({ remaining: 3 }, 2000);
		expect(await h.read()).toEqual([
			{ ts: 1000, remaining: 1, total: 2, unit: "tokens", window: "month" },
			{ ts: 2000, remaining: 3 },
		]);
	});

	it("read() is empty when the file does not exist", async () => {
		const h = new QuotaHistory(join(tmpdir(), "qh-missing", "x.jsonl"));
		expect(await h.read()).toEqual([]);
	});

	it("rotates to a tail that fits the byte budget", async () => {
		const dir = mkdtempSync(join(tmpdir(), "qh-"));
		const path = join(dir, "h.jsonl");
		const h = new QuotaHistory(path, 200);
		for (let i = 0; i < 40; i++) {
			await h.append({ remaining: i }, 1700000000000 + i);
		}
		const rows = await h.read();
		expect(rows.length).toBeLessThan(40);
		expect(rows[rows.length - 1]?.remaining).toBe(39);
		// Newest sample survives; samples are ordered.
		for (let i = 1; i < rows.length; i++) {
			expect(rows[i]!.ts).toBeGreaterThan(rows[i - 1]!.ts);
		}
	});

	it("skips corrupt tail lines", async () => {
		const dir = mkdtempSync(join(tmpdir(), "qh-"));
		const path = join(dir, "h.jsonl");
		const h = new QuotaHistory(path);
		await h.append({ remaining: 7 }, 5);
		const { appendFileSync } = await import("node:fs");
		appendFileSync(path, "not-json\n");
		const rows = await h.read();
		expect(rows).toEqual([{ ts: 5, remaining: 7 }]);
	});

	it("toSample drops negative numbers", () => {
		expect(toSample({ remaining: -1, total: 10 }, 5)).toEqual({ ts: 5, total: 10 });
	});
});

describe("buildTrend (plan/74 W1)", () => {
	it("buckets samples into a bounded percent series", () => {
		const t = buildTrend(
			[
				{ ts: 0, remaining: 100 },
				{ ts: 1000, remaining: 90 },
				{ ts: 2000, remaining: 80 },
				{ ts: 3000, remaining: 70 },
			],
			4,
		)!;
		expect(t).toBeDefined();
		expect(t.pct.length).toBeLessThanOrEqual(24);
		expect(t.pct[0]).toBe(100);
		expect(t.pct[t.pct.length - 1]).toBe(70);
		expect(t.span).toBeGreaterThan(0);
	});

	it("returns undefined for fewer than two usable samples", () => {
		expect(buildTrend([])).toBeUndefined();
		expect(buildTrend([{ ts: 0, remaining: 5 }])).toBeUndefined();
		expect(buildTrend([{ ts: 0 }, { ts: 10 }])).toBeUndefined();
	});

	it("returns undefined when the time span is zero", () => {
		expect(buildTrend([{ ts: 5, remaining: 10 }, { ts: 5, remaining: 9 }])).toBeUndefined();
	});

	it("never exceeds 24 buckets even when asked for more", () => {
		const samples = Array.from({ length: 60 }, (_, i) => ({ ts: i * 1000, remaining: 100 - i }));
		const t = buildTrend(samples, 100)!;
		expect(t.pct.length).toBeLessThanOrEqual(24);
	});

	it("clamps percentages into 0..100 against the reported total", () => {
		const t = buildTrend(
			[
				{ ts: 0, remaining: 50, total: 100 },
				{ ts: 1000, remaining: 200, total: 100 },
				{ ts: 2000, remaining: 100, total: 100 },
			],
			3,
		)!;
		for (const p of t.pct) {
			expect(p).toBeGreaterThanOrEqual(0);
			expect(p).toBeLessThanOrEqual(100);
		}
	});

	it("falls back to the peak remaining when no total is known", () => {
		const t = buildTrend(
			[
				{ ts: 0, remaining: 40 },
				{ ts: 1000, remaining: 80 },
			],
			2,
		)!;
		expect(t.pct[0]).toBe(50);
		expect(t.pct[t.pct.length - 1]).toBe(100);
	});
});
