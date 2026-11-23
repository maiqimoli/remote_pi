# plan/74 — quota history (local samples + trend + sparkline)

Status: **landed** — W0 store, W1 slash command + compact trend wire, W2 tile
sparkline. Verified on a real device (see "Wave 2 verification" below).

## Why

plan/73 publishes the **current** quota on the room tile. It has no memory, so
neither the PC nor the phone can show a trend (5h / day / month burn-down).
This plan adds a local, append-only sample log on the extension host, derives a
compact trend from it, ships that trend over the existing `room_meta` channel,
and renders it as a sparkline on the phone.

## Non-goals

- No backfill from z play (we only record what the publisher already fetches).
- History is best-effort: append errors never break `QuotaPublisher`.
- We do **not** ship the whole series over the wire — only a 24-bucket compact
  trend (see "Wire shape").

## Wave 0 — local store (landed)

- [x] `pi-extension/src/quota_history.ts`
  - `QuotaSample { ts, remaining?, total?, unit?, window? }` (negatives dropped).
  - Default path `~/.pi/remote/quota-history.jsonl`, `0o700` dir / `0o600` file.
  - Append serialized on a promise chain; failures swallowed.
  - Rotate when the file passes `MAX_QUOTA_HISTORY_BYTES` (256 KiB): keep the
    newest tail that fits ~half the budget (~80 B/line, cap 1000 lines),
    tmp+rename.
  - `read(limit = 500)` newest-last, corrupt lines skipped.
- [x] `QuotaPublisherOptions.onSample` — fired on **every** successful fetch,
  including unchanged values (unlike `send`, which is change-only). Wired in
  `index.ts` `_ensureQuotaPublisher`.
- [x] Tests: `quota_history.test.ts` (6).

## Wave 1 — visibility + compact trend (landed)

- [x] `/remote-pi quota` (`index.ts` `_cmdQuota`): lastKnown + history tail;
  unconfigured source prints the config.json / env hint. Read-only, no fetch.
- [x] **Wire shape decided**: `QuotaTrendWireSchema = z.object({ span?: number,
  pct: number[] (max 24) })`, mounted as `QuotaWire.trend?`
  (`pi-extension/packages/protocol/src/index.ts`). `span` is seconds **per
  bucket**, not total. Rationale: the app can draw a real sparkline from ≤24
  floats (~150 B) instead of the full series, and the relay stays dumb.
- [x] `buildTrend(samples, buckets = 24)` in `quota_history.ts`:
  - buckets clamped to 2..24; non-finite / negative samples dropped.
  - `< 2` points or `spanMs <= 0` → `undefined` (no trend at all).
  - baseline = newest `total` when `> 0`, else peak `remaining`; time-bucketed
    means with carry-forward; `pct = round(carry / baseline * 1000) / 10`
    clamped 0..100; `span = max(1, round(spanMs / buckets / 1000))`.
- [x] `QuotaPublisher.setTrend(trend): boolean` — idempotent (JSON compare),
  re-sends the last frame with the new trend when it changed. `refresh()`
  attaches `this.trend` to every outgoing frame.
- [x] `index.ts` `_refreshQuotaTrend()`: `history.read(240)` → `setTrend(buildTrend(...))`,
  called after every `append` and once at cold start (seed).
- [x] relay: `QuotaInfo.trend: Option<QuotaTrend>` (`relay/src/rooms.rs`),
  `QuotaTrend { span: Option<f64>, pct: Vec<f64> }`, all skip-if-none so old
  clients see byte-identical frames.
- [x] Contract fixture `.orchestration/contracts/fixtures/room_meta_updated_quota_trend.jsonl`
  (`git add -f` — `.orchestration/` is gitignored by default).

## Wave 2 — app sparkline (landed)

- [x] `app/lib/protocol/protocol.dart`: `class QuotaTrend { double? span;
  List<double> pct }` + `QuotaSnapshot.trend` + `copyWith`.
- [x] New `app/lib/ui/home/widgets/quota_sparkline.dart`:
  - `QuotaSparkline.maybe(quota, {height = 44, color})` — `null` when < 2 buckets.
  - `trendSummary(quota)` → `24h · 100% → 70.3% · −29.7%` (minus sign U+2212;
    window label derives from `span * buckets`).
  - **Adaptive Y axis** is load-bearing: real data moves 72% → 70%, which on a
    fixed 0..100 scale is a 1 px flat line inside a 56 px box. Painter computes
    `range = (hi - lo).clamp(2.0, 100.0)` around the series mid, then
    `y = h - norm * (h - 6) - 3`. Absolute percentages live in the summary
    text, not on the axis. Single bottom hairline (no mid-line).
- [x] `home_page.dart` `_showSessionMenu`: sparkline + summary row + `Divider`
  above the existing rename/delete `ListTile`s (no new route, no new l10n key).

## Wave 2 verification (real device, adb 718b4b09)

- relay rebuilt with trend deserialization (`/tmp/start-relay3000.sh`,
  `*:3000` dual-stack) + pi daemon (`/tmp/spawn6.sh`, QuotaTest room
  `huCNIIVn-yKS`).
- 48 synthetic samples (500M → 350M over 23.5 h) seeded into
  `~/.pi/remote/quota-history.jsonl` → `buildTrend` yields
  `{"span":3525,"pct":[99.7,…,70.3]}`.
- Phone logcat: `[ws-in] bytes=519 kind=control type=rooms` (was 367 B without
  trend) — the bucket array really rides the frame.
- Long-press the QuotaTest tile → sheet shows `24h · 100% → 70% · −29.5%` and a
  visible curve. Screenshot: `/tmp/w2-shots/quota-sparkline-trend.png`
  (pixel check: 185 colored rows in y=1808..2052, so it is not blank).
- Real 14-sample history yields an almost flat `pct` (72 → 70) — this is what
  motivated the adaptive Y axis.

## Verification

```
cd pi-extension && pnpm typecheck && pnpm vitest run
node ../tools/protocol-contract-check.mjs
cd ../relay && cargo test --locked
cd ../app && flutter analyze lib/
```

Samples land in `~/.pi/remote/quota-history.jsonl` once a quota source is
configured (plan/73 W1.5: `config.json` `quota.cmd` / `quota.file` /
`REMOTE_PI_QUOTA_*` / `REMOTE_PI_ZCODE_TOKEN`).

## Next

- Real z play source wiring is a user-side affair (default account has an empty
  `balances` array, and ~100 probes tripped the `3012` egress cooldown).
- Done downstream: a Pi tool `remote_quota` (plan/76) and real arb keys for
  the tile suffix + trend summary (plan/77).
- Candidates: hub `/admin/api` quota proxy (browser side).
