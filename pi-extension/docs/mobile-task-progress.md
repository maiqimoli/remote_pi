# Mobile TASK progress — Extension handoff (Plan 115)

This is a TASK-row feed, independent of the parent Pi turn and the session status dot. No App, Relay, or UI changes are part of this phase.

## App contract

On attach, reconnect, or active-room/session resync, opt in using the existing `session_sync` request and the current room:

```json
{"type":"session_sync","id":"sync-1","task_progress_room":"room-smoke"}
```

`session_history` is unchanged. If an authoritative snapshot is available, `task_progress` separately acknowledges the latest opted-in sync with `in_reply_to: "sync-1"`. Later changes carry full replacement snapshots without `in_reply_to`. On the App side, clear old progress on a room/session/connection change, accept the initial snapshot only from the current attachment for the latest request ID and room, and then accept live snapshots only for that attachment, room, and returned `session_id`. Use the opaque IDs as keys and preserve stage array order. A valid `runs: []` clears progress; a missing reply means unavailable, not success or an empty snapshot. Do not poll or infer other outcomes from absence, tool replies, stage counts, process exit or the parent session state. Old Apps omit the opt-in; an older Extension or missing/unsupported producer sends no progress frame and history works as before.

Wire states: `queued`, `running`, `complete`, `failed`, `paused`, `stopped`, `rejected`, `unknown`. Only producer `complete` maps to completion; unsupported states (including producer `partial`) map to `unknown`. At most 16 runs and 16 explicit direct stages per run (and subject to the producer's smaller upstream bounds); a stage-less run is valid. Run and stage labels are generic (`Background task`, `Stage N`); no raw producer labels, identifiers, prompts, commands, paths or logs are sent. These snapshots do not represent a complete history and missing stages/runs do not imply completion.

## Captured wire fixture

Three consecutive inner JSON frames via `PlainPeerChannel` and the server decoder, using the **installed pi-subagents 0.84.0** RPC/projection with isolated in-memory workflow state. The process-terminal success marker emitted between the second and third frames produced no frame.
```jsonl
{"type":"task_progress","room":"room-smoke","session_id":"5ba15686b608784ae075bd391ce9d453","runs":[{"id":"afc522fef2c0b7d5197e3a852d8617d9","state":"queued","label":"Background task","stages":[{"id":"da4c8f081ff7d84770cb0c4fa5f7564d","state":"queued","label":"Stage 1"},{"id":"0f5070d5a1df8bed28088948134ac838","state":"queued","label":"Stage 2"}]}],"in_reply_to":"sync-1"}
{"type":"task_progress","room":"room-smoke","session_id":"5ba15686b608784ae075bd391ce9d453","runs":[{"id":"afc522fef2c0b7d5197e3a852d8617d9","state":"running","label":"Background task","stages":[{"id":"da4c8f081ff7d84770cb0c4fa5f7564d","state":"complete","label":"Stage 1"},{"id":"0f5070d5a1df8bed28088948134ac838","state":"running","label":"Stage 2"}]}]}
{"type":"task_progress","room":"room-smoke","session_id":"5ba15686b608784ae075bd391ce9d453","runs":[{"id":"afc522fef2c0b7d5197e3a852d8617d9","state":"complete","label":"Background task","stages":[{"id":"da4c8f081ff7d84770cb0c4fa5f7564d","state":"complete","label":"Stage 1"},{"id":"0f5070d5a1df8bed28088948134ac838","state":"complete","label":"Stage 2"}]}]}
```

## Evidence and verification

- Producer (relative to `~/.pi/agent/npm/node_modules/pi-subagents`): `docs/extension-api.md:98–127` defines ping/status/ready and `status.data.asyncSnapshot`; `docs/extension-api.md:145–159` defines event-driven refresh and coalescing. `src/extension/rpc.js:306–345` advertises event names and `session.sessionId`; `src/extension/rpc.js:592–633` serves status from the active context. `src/runs/background/async-status-snapshot.js:6–22` filters jobs by owner. `src/runs/shared/async-status-projection.d.ts:3–56` defines snapshot v1; `src/runs/shared/async-status-projection.js:125–146,196–206,297–368` provides stable stage identity, explicit host-stage states and ordered children. `src/runs/background/async-job-tracker.js:829` reduces the actual task result; `docs/observability.md:266–272` distinguishes process proof from task verdict.
- Extension: `src/task_progress.ts:32–70` is the bounded projection; `src/task_progress.ts:81–121,128–213` handles subscription scopes, event invalidation, and owner ping/status/ping (status lacks its own owner field). `src/index.ts:1353,1544,1604,2684–2690,2793–2794,5110–5118` covers peer teardown, lifecycle and room-matched opt-in. `packages/protocol/src/index.ts:24,266,309–325,383–388,541` and `packages/protocol/schema/remote-pi-protocol.schema.json:238,1539` are the shared schema v2 contract. `src/extension.test.ts:1313` exercises normal history and opt-in with two attached peers.
- `pnpm --filter @remote-pi/protocol gen:schema`: passed; 17 client and 26 server frames. `pnpm typecheck`: passed.
- `pnpm exec vitest run src/task_progress.test.ts src/protocol/codec.test.ts src/extension.test.ts packages/protocol/src/index.test.ts`: 265 passed across 4 files.
- Local producer smoke: `PI_SUBAGENTS_PACKAGE="$HOME/.pi/agent/npm/node_modules/pi-subagents" pnpm exec tsx /tmp/plan115-subagents-smoke.hNnBUe/smoke.mts`: passed; actual RPC registration, projection and three captured wire frames. The temporary harness injected only memory state and resolved the installed bridge's `typebox` peer through the Extension dependency in that process. No producer files, configuration, credentials, or running sessions were changed. App parsing and rendering remain for the App phase.
