# Plan 77 — Localized quota labels (no more `localeName` branching)

**Status**: landed (2026-11-23)

**Implementation commit**: `bf17dfcf` (9 app files). This plan was omitted from
that commit and is being versioned in the documentation follow-up. The test
results below describe that implementation's local verification, not a new run
or hosted CI execution.

## Why

plan/73 and plan/74 shipped two pieces of quota UI that were only
half-localized:

- `app/lib/ui/home/widgets/session_tile.dart` `_quotaSuffix()` folded the
  magnitude with hand-written branches (`亿`/`万` vs `B`/`M`/`K`) and picked
  the wording through `l10n.localeName.startsWith('zh')`.
- `app/lib/ui/home/widgets/quota_sparkline.dart` `trendSummary()` hardcoded
  `d`/`h`/`s` span suffixes.

Two problems with that: adding a third locale silently falls back to English
wording, and the `zh` branch was documented as unavoidable because
"`flutter gen-l10n` is unavailable in this environment" — that turned out to
be false (it runs in ~0.9s here), so the excuse is gone.

## Non-goals

- No new locale (still `en` + `zh`). Nothing here needs a translator; the
  entries are short unit strings.
- No change to what the tile shows or when: same wire fields
  (`quota.remaining/total/unit/window`), same null semantics.

## Design

**Split magnitude folding from wording.** `intl`'s
`NumberFormat.compact(locale: l10n.localeName)` already produces each
locale's own units. Verified against the previous hand-rolled output:

| input | en | zh |
|---|---|---|
| 360000000 | `360M` | `3.6亿` |
| 12345 | `12.3K` | `1.23万` |
| 1500000 | `1.5M` | `150万` |
| 999 | `999` | `999` |

So the folding is delegated; the arb files only carry word order and unit
words. Nine keys:

```json
en: quotaLabel={value} left{window}   quotaValuePrompts={value} prompts
    quotaWindowMonth=/mo  quotaWindowDay=/d  quotaWindow5h=/5h
    quotaWindowPlan=" plan"  quotaTrendSpanDays={count}d
    quotaTrendSpanHours={count}h  quotaTrendSpanSeconds={count}s
zh: quotaLabel=剩{value}{window}     quotaValuePrompts={value}次
    quotaWindowMonth=/月  quotaWindowDay=/日  quotaWindow5h=/5h
    quotaWindowPlan=" 套餐"  quotaTrendSpanDays={count}天
    quotaTrendSpanHours={count}小时  quotaTrendSpanSeconds={count}秒
```

`quotaLabel` takes the window as a **placeholder**, not adjacent
concatenation, because the suffix sits after `left` in en but right after
`剩N` in zh — different word order, one key.

`quotaValuePrompts` is only a unit swap, but it still takes `{value}` so the
prompt count keeps the locale's digit grouping without a second pass.

Trend summary stays deliberately language-neutral apart from the span unit:
`24h · 100% → 70% · −29.5%` is mathematics, not prose. Only `d`/`h`/`s`
become `quotaTrendSpan*` (`1天`, `3小时`, `30秒`).

## Steps

- [x] Add the nine arb keys to `app/lib/l10n/app_en.arb` / `app_zh.arb`
- [x] `flutter gen-l10n` (regenerates the three committed `app_localizations*` files)
- [x] `_quotaSuffix` → `NumberFormat.compact` + arb keys; renamed to public
      `quotaSuffix` so tests can drive it without a widget tree
- [x] `trendSummary(l10n, quota)` takes the localization object; span unit via
      `quotaTrendSpan*`
- [x] `home_page.dart` sheet builder passes `AppLocalizations.of(sheetCtx)!`
- [x] New test `app/test/ui/home/quota_label_test.dart` (9 cases, both locales)
- [x] Delete the throwaway `NumberFormat.compact` probe test

## Acceptance

- `flutter analyze lib/` → 0 errors, and the previously known
  `session_tile.dart` `unnecessary_non_null_assertion` warning is gone
  (`_truncateModel(model!)` → `_truncateModel(model)`).
- `flutter test` → **574 passed / 0 failed** (was 565 + 9 new).
- No locale-dependent language branching remains in the quota UI:
  `grep -rn "startsWith('zh')" app/lib` → no hits. `l10n.localeName`
  remains an input to `NumberFormat.compact`, not a language-selection branch.
- Rendering unchanged for the two existing locales: `剩3.6亿/月` /
  `360M left/mo`; `1天 · 100% → 70% · −30.0%` / `1d · …`.

## Notes / gotchas

- intl's compact formatter rounds differently from the old `toStringAsFixed(1)`
  in a couple of corners (`zh` keeps `1000`, old code gave `1.0K`; `zh 12345`
  → `1.23万` vs old `1.2万`). Accepted: the intl output is the correct
  CLDR form for each locale, and the old values were hand-picked.
- The generated `app_localizations*.dart` files are committed, so checkout
  does not require a separate localization-generation step before building.
  The Flutter SDK and resolved dependencies are still required.
- Span rounding: `span` is *per bucket* seconds, so a two-bucket `span: 3600`
  trend reads `2h`. The tests encode that so nobody "fixes" it blindly.

## Next

- `hub /admin/api` quota proxy (still unstarted)
- App-level real quota source wiring (user-side `z play`)