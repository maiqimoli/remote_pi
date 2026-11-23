# plan/74 — quota history (local samples)

Status: W0 store + W1 slash command landed (extension only). App chart not started (needs Flutter).

## Why

plan/73 publishes the **current** quota on the room tile. It has no memory, so
neither the PC nor the phone can show a trend (5h / day / month burn-down).
This plan adds a local, append-only sample log on the extension host. It is a
foundation: no UI yet, no protocol change.

## Non-goals (this wave)

- No new wire field, no relay change, no app change.
- No backfill from z play (we only record what the publisher already fetches).
- History is best-effort: append errors never break `QuotaPublisher`.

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
- [x] Tests: `quota_history.test.ts` (6) + publisher onSample test; vitest
  892 passed | 3 skipped (46 files); `pnpm typecheck` clean.

## Wave 1 — visibility (not started)

- [x] `/remote-pi quota` (landed): lastKnown + history tail; unconfigured
      source prints the config.json / env hint. Read-only, no fetch. No wire
      change, no new protocol field.
- [ ] Optional: publish a compact trend (last 24h min/max) as a second
      `room_meta` field — needs a protocol decision first (do **not** shove
      the whole series over the wire).

## Wave 2 — app (needs Flutter)

- [ ] Tile long-press or detail sheet sparkline. Blocked: no dart/flutter SDK
      on this host.

## Verification

```
cd pi-extension
pnpm typecheck
pnpm vitest run src/quota.test.ts src/quota_history.test.ts
```

Samples land in `~/.pi/remote/quota-history.jsonl` once a quota source is
configured (plan/73 W1.5: `config.json` `quota.cmd` / `quota.file` /
`REMOTE_PI_QUOTA_*` / `REMOTE_PI_ZCODE_TOKEN`).
