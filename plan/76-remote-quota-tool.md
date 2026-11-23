# plan/76 — `remote_quota` LLM tool

Status: **landed** — read-only quota tool shared by the extension's own command
path and the agent network tools module.

## Why

plan/73 ships the quota snapshot to the phone and plan/74 keeps a local sample
log, but both are only reachable by a human: the tile suffix on the app, and
`/remote-pi quota` in the Pi TUI. An agent coordinating a long run ("should I
start another 200k-token job?") has no way to ask. This plan exposes the same
data as an LLM tool.

## Non-goals

- **Not a fetch.** The tool reads `QuotaPublisher.lastKnown` and the local
  history file. It never hits z play, so calling it in a loop is free and cannot
  get the egress IP rate-limited (the 3012 cooldown from plan/73).
- No writes, no source reconfiguration. Changing the source stays a human
  action (`/remote-pi quota` prints the setup hint).

## Design

Dependency direction: `tools.ts` must not import `index.ts` (cycle). So the
entrypoint injects a getter:

```ts
export interface QuotaReadout {
  last: QuotaWire | null;
  configured: boolean;
  samples: QuotaSample[];
  historyPath?: string;
}
registerAgentTools(pi, getSessionPeer, getQuota?: (historyLimit: number) => Promise<QuotaReadout>)
```

- `history` parameter is clamped to 1..50, default 10 (`QUOTA_HISTORY_DEFAULT`
  / `QUOTA_HISTORY_MAX`) before it reaches the getter, so the tool cannot be
  asked to read the whole 256 KiB log.
- The text body mirrors `/remote-pi quota`: amount, human percentage, as-of
  timestamp, trend span, then the newest samples oldest→newest.
- `details` carries the structured shape (`configured`, `remaining`, `total`,
  `unit`, `window`, `updatedAt`, `samples`, optional `error`) so a caller can
  branch without parsing prose.
- A build with no quota module wired (an older host, or a stripped build) still
  registers the tool and answers `Quota visibility is not enabled in this
  build.` — the tool list must not change shape between builds.

## Steps

- [x] `pi-extension/src/session/tools.ts`: `QuotaParams` (`history?` number),
  `QuotaReadout` / `QuotaDetails` types, `remote_quota` registration, and the
  `_formatQuota` / `_quotaDetails` / `_num` helpers.
- [x] `pi-extension/src/index.ts`: `_quotaReadout(historyLimit)` +
  three-argument `registerAgentTools(...)` call.
- [x] Tests: `tools.test.ts` → `describe("remote_quota tool (plan/76)")`, 7 cases
  (snapshot render, clamp, no-publisher, no-getter, unconfigured, trend span,
  getter throws).
- [x] Docs: root `README.md` tool list, `pi-extension/README.md` agent-network
  section, `skills/agent-network/SKILL.md` "Your tools".

## Acceptance

- `pnpm typecheck` clean; `pnpm vitest run` green (46 files / 910 passed).
- `node tools/protocol-contract-check.mjs` → 35 fixture files, 41 lines.
- Calling the tool with no publisher configured prints the same setup hint as
  `/remote-pi quota`, never crashes.

## Next

- Hub `/admin/api` proxy for the same readout (browser side).
- App-side `arb` keys for the sparkline summary text (currently
  `localeName.startsWith('zh')`).
