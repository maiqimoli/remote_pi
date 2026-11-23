import { describe, expect, it, vi, afterEach } from "vitest";
import {
	QuotaPublisher,
	createCommandSource,
	createEnvQuotaSource,
	createFileSource,
	createQuotaSource,
	createZplayHttpSource,
	parseQuota,
	quotaEquals,
} from "./quota.js";
import type { QuotaWire } from "@remote-pi/protocol";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

afterEach(() => {
	vi.restoreAllMocks();
});

describe("parseQuota", () => {
	it("accepts a flat QuotaWire", () => {
		expect(parseQuota({ remaining: 1, total: 2, unit: "tokens", window: "month" })).toEqual({
			remaining: 1,
			total: 2,
			unit: "tokens",
			window: "month",
		});
	});

	it("accepts a {quota} wrapper", () => {
		expect(parseQuota({ quota: { remaining: 5 } })).toEqual({ remaining: 5 });
	});

	it("reads zcode balances[] remaining_units", () => {
		const env = {
			code: 0,
			msg: "",
			data: { server_time: 1, plans: [], balances: [{ remaining_units: 360, total_units: 500 }] },
		};
		expect(parseQuota(env)).toEqual({ remaining: 360, total: 500 });
	});

	it("returns null for junk / empty balances", () => {
		expect(parseQuota(null)).toBeNull();
		expect(parseQuota("x")).toBeNull();
		expect(parseQuota({ code: 0, data: { balances: [] } })).toBeNull();
		expect(parseQuota({})).toBeNull();
		expect(parseQuota({ remaining: "many" })).toBeNull();
	});
});

describe("quotaEquals", () => {
	it("ignores updated_at", () => {
		expect(quotaEquals({ remaining: 1 }, { remaining: 1, updated_at: 9 })).toBe(true);
	});
	it("detects remaining change", () => {
		expect(quotaEquals({ remaining: 1 }, { remaining: 2 })).toBe(false);
	});
	it("null vs value", () => {
		expect(quotaEquals(null, { remaining: 1 })).toBe(false);
		expect(quotaEquals(null, null)).toBe(true);
	});
});

describe("sources", () => {
  it("file source reads JSON", async () => {
    const { mkdtemp, writeFile } = await import("node:fs/promises");
    const { tmpdir } = await import("node:os");
    const { join } = await import("node:path");
    const dir = await mkdtemp(join(tmpdir(), "quota-"));
    const file = join(dir, "q.json");
    await writeFile(file, JSON.stringify({ remaining: 7, unit: "tokens", window: "month" }));
    await expect(createFileSource(file).fetchQuota()).resolves.toEqual({
      remaining: 7,
      unit: "tokens",
      window: "month",
    });
    await expect(createFileSource(join(dir, "missing.json")).fetchQuota()).resolves.toBeNull();
  });

  it("command source parses stdout JSON", async () => {
    await expect(createCommandSource("echo").fetchQuota()).resolves.toBeNull();
    const ok = createCommandSource(
      'node -e "process.stdout.write(JSON.stringify({remaining_units:12}))"',
    );
    await expect(ok.fetchQuota()).resolves.toEqual({ remaining: 12 });
    await expect(createCommandSource("false").fetchQuota()).resolves.toBeNull();
  });
});

describe("QuotaPublisher", () => {
	it("emits on change, skips repeats, fills updated_at", async () => {
		const seen: QuotaWire[] = [];
		let n = 0;
		const pub = new QuotaPublisher({
			source: {
				fetchQuota: async () => (n++ === 0 ? { remaining: 10, total: 20 } : { remaining: 10, total: 20 }),
			},
			send: (q) => (seen.push(q), true),
			now: () => 1_765_000_000_000,
		});
		await expect(pub.refresh()).resolves.toBe(true);
		await expect(pub.refresh()).resolves.toBe(false);
		expect(seen).toHaveLength(1);
		expect(seen[0]!.updated_at).toBe(1_765_000_000);
		pub.stop();
		await expect(pub.refresh()).resolves.toBe(false);
	});

	it("start/stop is re-entrant and change still emits after restart", async () => {
		let n = 0;
		const seen: QuotaWire[] = [];
		const pub = new QuotaPublisher({
			source: { fetchQuota: async () => ({ remaining: ++n }) },
			send: (q) => (seen.push(q), true),
			pollMs: 10_000,
		});
		pub.start();
		pub.start();
		await vi.waitFor(() => expect(seen).toHaveLength(1));
		pub.stop();
		pub.start(); // restart after stop
		await vi.waitFor(() => expect(seen).toHaveLength(2));
		pub.stop();
	});

	it("env source: cmd wins, token enables http, none disables", () => {
		expect(createEnvQuotaSource({} as NodeJS.ProcessEnv)).toBeNull();
		expect(
			createEnvQuotaSource({ REMOTE_PI_QUOTA_CMD: "true", REMOTE_PI_ZCODE_TOKEN: "t" } as NodeJS.ProcessEnv),
		).not.toBeNull();
		const http = createEnvQuotaSource({ REMOTE_PI_ZCODE_TOKEN: "t" } as NodeJS.ProcessEnv);
		expect(http).not.toBeNull();
	});

	it("zplay http parses envelope", async () => {
		const fetchImpl = vi.fn(async () =>
			new Response(
				JSON.stringify({ code: 0, data: { balances: [{ remaining_units: 3, total_units: 4 }] } }),
				{ status: 200 },
			),
		) as unknown as typeof fetch;
		const src = createZplayHttpSource({ token: "t", fetchImpl });
		const q = await src.fetchQuota();
		expect(q).toEqual({ remaining: 3, total: 4 });
	});

	it("zplay http null on non-2xx", async () => {
		const fetchImpl = vi.fn(async () => new Response("no", { status: 401 })) as unknown as typeof fetch;
		const src = createZplayHttpSource({ token: "t", fetchImpl });
		await expect(src.fetchQuota()).resolves.toBeNull();
	});
});

describe("plan/73 hardening", () => {
	it("filters negative/NaN numbers, keeps valid siblings", () => {
		expect(parseQuota({ remaining: -5, total: 10 })).toEqual({ total: 10 });
		expect(parseQuota({ remaining: 5, total: -1 })).toEqual({ remaining: 5 });
		expect(parseQuota({ remaining: Number.NaN })).toBeNull();
	});

	it("rejects nested quota wrappers", () => {
		expect(parseQuota({ quota: { quota: { remaining: 1 } } })).toBeNull();
		expect(parseQuota({ quota: { remaining: 2 } })).toEqual({ remaining: 2 });
	});

	it("config file: cmd + poll_ms", async () => {
		const dir = mkdtempSync(join(tmpdir(), "qcfg-"));
		const cfgPath = join(dir, "config.json");
		writeFileSync(
			cfgPath,
			JSON.stringify({ quota: { cmd: "echo '" + JSON.stringify({ remaining: 42 }) + "'", poll_ms: 123456 } }),
		);
		const { source, pollMs } = createQuotaSource({} as NodeJS.ProcessEnv, cfgPath);
		expect(pollMs).toBe(123456);
		expect(await source!.fetchQuota()).toEqual({ remaining: 42 });
	});

	it("config file: missing quota block → null source; env still works", () => {
		const dir = mkdtempSync(join(tmpdir(), "qcfg-"));
		const cfgPath = join(dir, "config.json");
		writeFileSync(cfgPath, JSON.stringify({ lan: true }));
		expect(createQuotaSource({} as NodeJS.ProcessEnv, cfgPath).source).toBeNull();
		expect(
			createQuotaSource({ REMOTE_PI_QUOTA_FILE: "/tmp/x.json" } as NodeJS.ProcessEnv, cfgPath).source,
		).not.toBeNull();
	});

	it("config file wins over env for the same slot", () => {
		const dir = mkdtempSync(join(tmpdir(), "qcfg-"));
		const cfgPath = join(dir, "config.json");
		const jsonPath = join(dir, "q.json");
		writeFileSync(jsonPath, JSON.stringify({ remaining: 7 }));
		writeFileSync(
			cfgPath,
			JSON.stringify({ quota: { cmd: "echo '" + JSON.stringify({ remaining: 9 }) + "'" } }),
		);
		const { source } = createQuotaSource(
			{ REMOTE_PI_QUOTA_CMD: "exit 1" } as NodeJS.ProcessEnv,
			cfgPath,
		);
		return expect(source!.fetchQuota()).resolves.toEqual({ remaining: 9 });
	});

	it("zplay retries 503 then succeeds", async () => {
		vi.useFakeTimers();
		try {
			let calls = 0;
			const fetchImpl = vi.fn(async () => {
				calls += 1;
				if (calls === 1) return new Response("busy", { status: 503 });
				return new Response(
					JSON.stringify({ code: 0, data: { balances: [{ remaining_units: 7 }] } }),
					{ status: 200 },
				);
			}) as unknown as typeof fetch;
			const src = createZplayHttpSource({ token: "t", fetchImpl });
			const pending = src.fetchQuota();
			await vi.advanceTimersByTimeAsync(2_000);
			await expect(pending).resolves.toEqual({ remaining: 7 });
			expect(calls).toBe(2);
		} finally {
			vi.useRealTimers();
		}
	});

	it("publisher clamps pollMs to 60s floor", () => {
		const pub = new QuotaPublisher({
			source: { fetchQuota: async () => null },
			send: () => true,
			pollMs: 1_000,
		});
		expect(pub.pollMs).toBe(60_000);
		pub.stop();
	});

	it("onSample fires on every successful fetch, even unchanged (plan/74)", async () => {
		const samples: number[] = [];
		const sent: number[] = [];
		const pub = new QuotaPublisher({
			source: { fetchQuota: async () => ({ remaining: 5, updated_at: 1 }) },
			send: (q) => (sent.push(q.remaining ?? -1), true),
			onSample: (q) => samples.push(q.remaining ?? -1),
		});
		await pub.refresh();
		await pub.refresh();
		expect(sent).toEqual([5]);
		expect(samples).toEqual([5, 5]);
		pub.stop();
	});

	it("swallowed send does not mark lastSent — next refresh retries (plan/73 W2)", async () => {
		const seen: QuotaWire[] = [];
		let accept = false;
		const pub = new QuotaPublisher({
			source: { fetchQuota: async () => ({ remaining: 42 }) },
			send: (q) => {
				if (!accept) return false;
				seen.push(q);
				return true;
			},
		});
		await expect(pub.refresh()).resolves.toBe(false);
		expect(pub.lastKnown).toBeNull();
		accept = true;
		await expect(pub.refresh()).resolves.toBe(true);
		expect(seen).toHaveLength(1);
		expect(pub.lastKnown?.remaining).toBe(42);
		pub.stop();
	});

	it("republish() re-sends lastKnown without the equality gate (plan/73 W2)", async () => {
		const seen: QuotaWire[] = [];
		const pub = new QuotaPublisher({
			source: { fetchQuota: async () => ({ remaining: 7 }) },
			send: (q) => (seen.push(q), true),
		});
		expect(pub.republish()).toBe(false); // nothing yet
		await pub.refresh();
		expect(seen).toHaveLength(1);
		expect(pub.republish()).toBe(true);
		expect(seen).toHaveLength(2);
		expect(seen[1]?.remaining).toBe(7);
		pub.stop();
	});

	it("setTrend rides along on the next frame and can re-send an update (plan/74 W1)", async () => {
		const seen: QuotaWire[] = [];
		const pub = new QuotaPublisher({
			source: { fetchQuota: async () => ({ remaining: 10, total: 100 }) },
			send: (q) => (seen.push(q), true),
		});
		// No snapshot yet -> setTrend only stores it.
		expect(pub.setTrend({ span: 60, pct: [100, 80] })).toBe(false);
		expect(seen).toHaveLength(0);
		await pub.refresh();
		expect(seen[0]?.trend).toEqual({ span: 60, pct: [100, 80] });
		// Same trend again -> no-op (idempotent).
		expect(pub.setTrend({ span: 60, pct: [100, 80] })).toBe(false);
		expect(seen).toHaveLength(1);
		// Changed trend -> immediate re-send without waiting for a burn-down.
		expect(pub.setTrend({ span: 60, pct: [100, 70, 60] })).toBe(true);
		expect(seen).toHaveLength(2);
		expect(seen[1]?.trend).toEqual({ span: 60, pct: [100, 70, 60] });
		expect(seen[1]?.remaining).toBe(10);
		// Clearing drops the key from the wire frame.
		expect(pub.setTrend(undefined)).toBe(true);
		expect(seen[2]?.trend).toBeUndefined();
		pub.stop();
	});
});
