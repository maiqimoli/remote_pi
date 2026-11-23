import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { QuotaHistory, toSample } from "./quota_history.js";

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
