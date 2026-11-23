# plan/73 progress notebook (append-only)

## 2026-11-23 W1 收口
- 提交链：0aff89e6 W0 → d2df5b7c ext → f4c87e5a relay → 945271f4 app → 0c90c830 plan W1 → f87a7870 relay test → 018eaa5d protocol.md → 28d4aee6 00-decisions。工作区 clean。
- extension: quota.ts QuotaPublisher 15min；env 源 CMD>FILE>ZPLAY_TOKEN；index.ts _ensureQuotaPublisher 两处 connect + agent_end refresh + _goIdle stop。vitest 879|3 skipped。
- relay: QuotaInfo in rooms.rs；patch Option<QuotaInfo> 非 Option<Option>（无显式 null 清除）；broadcast 4 元组；115 tests；clippy 0；fmt ok。
- app: QuotaSnapshot；RoomInfo.quota；RoomMetaUpdated.hasQuota 默认 false；tile _quotaSuffix zh/en；无 flutter SDK 未跑 test、未加 arb。
- LAN: room_meta_update 走 relay WS 广播（sendControl 仅 ws），不靠 plan/72 直连；relay 掉线 quota 暂停与 model 一致。

## 不可恢复事实 / 边界
- z play 定源：GET https://zcode.z.ai/api/v1/zcode-plan/billing/balance?app_version=<X>；X 取 ~/.pi/agent/zcode-auth/app-version.json（实测 3.18.2）；Bearer zcode JWT；+x-device-mid（无则 400/3001）；envelope {code:0,data:{balances:[]}}；本机默认账号 balances 空。~100 次探测触发出口 IP 3012 风控（cooldown Z-044adda2）→ 轮询 ≥15min。
- CREDENTIAL_JWT_KEY 被脱敏钩子保护——不逆向 JWT 解密。zcode CLI 0.16.9 无 balance/quota 子命令（~/.bun/bin/zcode）。
- 本机无 dart/flutter；app≥222 测试与 arb key 未验证。
- cockpit pane 派发不可用（no Cockpit client attached）；pi-subagents worker 429 全灭；W1 由父实现。
- python 补丁 Dart $ 用 chr(36)；pi.write 大段代码走 payloads。
- registry RoomMetaPatch.quota 用 Option<QuotaInfo> 不是 Option<Option<QuotaInfo>>。
- RoomInfo == 缺 instance（历史遗留，未修）。

## 下一步候选（未做）
- ~/.pi/remote/config.json quota 块（file 源比 env 好发现）
- zplay 429/5xx 指数退避
- parseQuota NaN/负数防御
- RoomInfo == 补 instance
- 真机 W2 checklist
- quota 历史/趋势（未来 plan/7x）


## 2026-11-23 W1.5 + plan/74 + relay null-clear
- W1.5 提交 6ed57ad7：quota config.json 源（cmd/file/zplay_token，同槽位 config 覆盖 env）、zplay 429/5xx 指数退避、parse 负数/嵌套拒绝、publisher 60s 地板、RoomInfo == 补 instance。vitest 886。
- plan/74 W0 提交 1173e9ba：quota_history.ts JSONL（~/.pi/remote/quota-history.jsonl，256KiB rotate，onSample 每次成功 fetch 都采样，与 send 的 change-only 区分）。
- plan/74 W1 提交 d5a79caa：/remote-pi quota 命令（lastKnown + history tail；未配源打印配置提示）。命令面 23→24。
- relay null-clear（本提交）：RoomMetaPatch.quota 用 Option<Option<QuotaInfo>> 对齐 model/thinking；`quota: null` 清除并广播 `"quota": null`；缺席仍保留。schema QuotaWire nullable；fixture room_meta_updated_quota_null.jsonl；app hasQuota+null 已天然清 tile。cargo 116 绿（lib 61）。vitest 893|3 skipped。
- 位置勘误：plan 文档规范目录是 repo 根 `plan/`，不是 `.orchestration/plans/`（后者是本会话误写，已迁回并 git rm）。
- notebook_write 工具仍不可用（Unknown Pi tool）。
- 下一步：W2 真机三端（需设备）；app arb/sparkline（需 Flutter）；hub /admin/api 代理额度（避免 PC 直连 z play 风控）；CI push 验证。
