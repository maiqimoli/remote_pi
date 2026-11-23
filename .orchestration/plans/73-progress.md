
## 2026-11-23 plan/74 W0 (history store)

- quota_history.ts + onSample + index wiring done; vitest 892 passed | 3 skipped (46 files), typecheck clean.
- plan/74-quota-history.md landed. W1 (Pi tool read history) / W2 (app sparkline needs Flutter) not started.
- notebook tool unavailable (Unknown Pi tool); this file remains the log.

## plan/74 W1

- /remote-pi quota command landed (lastKnown + history tail). typecheck clean, quota tests 27/27.
- Pitfall: python triple-quoted strings turn \n into real newlines and break TS string literals — write the TS snippet to a file and splice.
