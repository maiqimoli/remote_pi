# 73 — Quota visibility: PC 额度 → 移动端 tile 实时显示

## Contexto

用户观察（2026-11-23）：PC 终端显示模型额度还剩 3.6亿（走 z play plan），移动端 tile 却无额度信息（用户感知为「未知额度」），且移动端与 PC 的元数据同步「不及时」。

侦察结论（本 plan 的事实基础）：

- **quota 链路完全缺失**：`relay/src/rooms.rs:8-32` `RoomMeta` 只有 name/cwd/model/instance/thinking/working/started_at——无任何额度字段；`RoomMetaPatch`（rooms.rs:44）同样没有。pi-extension/src 无 quota 采集（grep 零命中）；pi-extension/packages/protocol 与 app/lib 亦无「额度/quota」字符串（arb 也没有）。
- **已存在的 usage 粒度**：per-message `usage {input, output}` 随 `agent_message`/`agent_done` 帧流转（protocol/src/index.ts:295,342-343；pi-extension/src/index.ts:857,5185-5214），app message_bubble 可显示单条 token 数——这是「本轮用了多少」，不是「plan 还剩多少」。
- **model 元数据链路已通**：pi-extension 监听 `model_select`/`getModel()` → `_relay.sendControl({type:"room_meta_update", meta:{model}})`（index.ts:311-322, 2317-2324）；hello 携带 model（relay_client.ts:35-37）；relay fan-out；app tile subtitle = model + `· P$instance`（session_tile.dart:262-283）。所以「不同步」的痛点主要是 **quota 没有数据源**，而不是传输层延迟——传输层 WS push 是实时的，PC→relay 还有 plan/72 的 LAN 直连加速。
- **未知项（Wave 0 要解决）**：PC 终端「还剩3.6亿」的具体数据源未定位。pi-core dist 里 grep 不到 quota/remaining（TUI 不自带此显示），大概率来自 z play plan 的 provider 用量接口（或用户手动跑的某命令）。**默认假设**：provider 有可轮询的用量 endpoint；若实际是别的来源，替换 quota adapter 即可，协议侧不变。

## Estrutura esperada

```
pi-extension/src/quota.ts            # 采集器：adapter 接口 + 定时轮询 + 事件钩子
pi-extension/src/quota.test.ts
protocol schema: RoomMeta.quota? / RoomMetaPatch.quota?（可选嵌套对象）
relay/src/rooms.rs                   # QuotaInfo 字段 + merge（Some 整体替换）
app session_tile.dart                # subtitle 二段式：model · 剩 X；arb zh/en
```

协议形态（草案，Wave 0 定稿）：

```json
"quota": {
  "remaining": 360000000,   // 必填？否——全可选，缺啥显示啥
  "total": 500000000,
  "unit": "tokens",          // "tokens" | "prompts"
  "window": "month",        // "5h" | "day" | "month" | "plan"
  "updated_at": 1764000000
}
```

merge-patch 语义沿用现状：`room_meta_update` 里 meta.quota 缺席 = 不变；带了 = 整体替换。

## Wave 0 定源记录（2026-11-23）

**结论：额度 API 真实可用（JWT + x-device-mid 即可轮询），退路（per-message usage 累计估算）无需启用，保留为 fallback。**

- **Endpoint**：`GET https://zcode.z.ai/api/v1/zcode-plan/billing/balance?app_version=<X>`（X 取 `~/.pi/agent/zcode-auth/app-version.json`，实测 3.18.2）。pi-core dist 无此 API（`@earendil-works/pi-ai` 只有模型端点 `https://api.z.ai/api/coding/paas/v4`）；endpoint 经 mitmproxy 从 ZCode 桌面 app 抓得（pi-zcode usage.ts 注释原文）。
- **鉴权**：`authorization: Bearer <zcode JWT>`（来源 `~/.zcode/v2/credentials.json` 加密 envelope，key=zcodejwttoken 本地解密；fallback `~/.zcode/v2/config.json` preset apiKey）+ `x-device-mid` 头（缺失 → 400/3001）+ 桌面端身份头集合（user-agent、http-referer:https://zcode.z.ai、x-title:"Z Code@electron"、x-zcode-app-version、x-platform、x-os-category、x-os-version、x-release-channel:production、x-zcode-agent:glm、x-zcode-session-type、x-request-id/x-query-id/x-zcode-trace-id、x-session-id、x-client-language、x-client-timezone、accept:*/* 等）；模型专用 `anthropic-version`/`x-api-key` 必须删除。完整头实现在 `~/.pi/agent/local-packages/pi-zcode/shared.ts` `buildZcodeHeaders`（:120-174）。
- **JSON 形状**（2026-11-23 本机单账号实测 HTTP 200）：envelope `{code:0, msg:"", data:{server_time, plans:[], balances:[]}}`；本机默认账号 balances 空 = 套餐耗尽（与 ACCOUNT-POOL-OPERATIONS.md 一致）。balances[] bucket 字段（pi-zcode usage.ts `parseZcodeBalance`）：bucket_id / plan_id / plan_priority|priority / capabilities[] / show_name / total_units / used_units / remaining_units（tokens）/ expires_at（unix 秒）；plans[] = `{plan_id, name}` 显示名表。聚合规则：每模型 capability 取 plan_priority 最高且 remaining>0 的有效桶；**PC 终端「剩3.6亿」= 各有效桶 remaining_units 之和**（formatTokens：≥1e9→B、≥1e6→M、≥1e3→K）。ZCode 桌面 app usage UI 与 pi-zcode `/z quota` 同源同 endpoint。
- **获取方式**：pi-zcode usage.ts:53 `BALANCE_URL` + :258 `url.searchParams.set("app_version")`，fetch GET 15s 超时（`ZCODE_BALANCE_TIMEOUT_MS` 可覆盖）；PC 终端汇总输出来自 `zquota-all.ts`（逐账号拉 balance 打印「=== 直连池汇总: 可查额度 X/Y · 剩 fmt(grandLeft)/fmt(grandTotal) ===」）。
- **Wave 1 字段映射**：remaining_units→remaining、total_units→total、unit="tokens"、window 取 "plan"|"month"（balance API 无滚动窗口概念，"5h"/"day" 预留给其他 provider）、updated_at=data.server_time。
- **风险注意**：ACCOUNT-POOL-OPERATIONS.md 记录过 ~100 次余额探测触发出口 IP 3012 风控窗口（cooldown.json Z-044adda2 until 1795356772143）。日常对账优先 hub `/admin/api/export`（192.168.31.30:8789，需 admin key）而非逐号探测；Wave 1 adapter 轮询间隔 ≥5min 且只查本机登录账号。
## Passos com critério de aceite

### Wave 0 — 定源 + 契约（Extension pane + Orquestrador）

- [x] **定位 PC 端额度数据源**：在 Extension pane 里确认「还剩3.6亿」是哪个命令/接口输出的（z play 的用量 API endpoint、鉴权方式、返回 JSON 形状）。产出：quota adapter 的输入描述写进本 plan。若 provider 无 API，退路 = 用 per-message usage 累计 + plan 总量（配置项）估算，并在 tile 上标「估」。→ 结论见上方「Wave 0 定源记录」：zcode.z.ai billing/balance 真实可用（单账号实测 HTTP 200），退路未启用。
- [x] schema：`RoomMeta.quota?` + `RoomMetaPatch` 对应字段，gen:schema 重生成；fixture 加 2 条（quota 全量 / quota 缺席）；mjs 门禁 + relay typify 门禁双绿。验证 2026-11-23：contract-check 33 files/39 lines exit 0；pi-extension typecheck 干净；vitest 865 passed|3 skipped（修 extension.test.ts 与 codec.test.ts 的 31→33 计数）。
- [x] `00-decisions.md` 若涉及 UX 决策（tile 显示格式）补一条。→ W1 已补 UI/produto 表：`model · P$pid · 剩X/窗`，无 quota lastPaired 兜底。→ W0 判定：tile 显示格式属 Wave 1 app 实现（`model · 剩X/窗`），届时与 W1 验证一并决策；本文件更新规则禁止静默编辑 00-decisions。

### Wave 1 — 三端实现

- [x] **pi-extension（Extension pane）**：`src/quota.ts`——adapter 接口 `{ fetchQuota(): Promise<QuotaInfo|null> }`；z play adapter（Wave 0 定源后实现）；触发时机：room_announced 前、每次 agent_end 后、5min 定时轮询（可配）；变化才发 `room_meta_update {meta:{quota}}`（抖动：数值不变不发）。测试：adapter mock + 触发时机，vitest 全绿。
- [x] **relay（Relay pane）**：rooms.rs `QuotaInfo` + `RoomMetaPatch.quota: Option<Option<QuotaInfo>>`，merge 整体替换；room_announced 带 meta 原样下发；cargo test 全绿（含 typify gate 自动吃到新 schema）。
- [x] **app（App pane）**：session_tile subtitle：有 quota 时 `model · 剩3.6亿/月`（unit/window 本地化，亿/万中文缩写，arb zh/en 都加）；无 quota 保持现状（lastPaired 兜底不变——不显示「未知额度」字样，跟现状一致）；app 测试 +7 左右全绿。

**Wave 1 验证记录（2026-11-23）**

- 提交：d2df5b7c（extension quota publisher）、f4c87e5a（relay RoomMeta.quota）、945271f4（app tile suffix）。
- extension 偏差：默认轮询 15min 非 5min（z play 余额 API 风控，见 W0）；不内置 z play 抓取（JWT 本地解密密钥被脱敏钩子保护，不逆向），改 REMOTE_PI_QUOTA_CMD > REMOTE_PI_QUOTA_FILE > REMOTE_PI_ZCODE_TOKEN 三级 env 源，未配置则 publisher 不启动。QuotaPublisher.start() 立即 refresh 一次再 setInterval，连接后首个 quota 走 room_meta_update 跟上（hello room_meta 可能先于首次 fetch）。quotaEquals 忽略 updated_at。vitest 879 passed|3 skipped（45 files）≥870。
- relay 偏差：RoomMetaPatch.quota 用 Option<QuotaInfo> 非 Option<Option<QuotaInfo>>——不支持显式 null 清除（缺席=保留，出席=整体替换），与 TS merge-patch 语义一致。room_announced 是 RoomMeta Serialize 扁平带 quota。cargo test 114 绿，clippy 0 警告，fmt --check 过，typify gate 自动吃新 schema。
- app 偏差：无 flutter/dart SDK，未加 arb key、未加 +7 测试（DoD app≥222 未验证）；_quotaSuffix 用 localeName.startsWith('zh') 切 剩X亿/月 vs X M left/mo。tile：有 model → `model · P$inst · 剩3.6亿/月`；无 model 有 quota → 仅 quota；都无 → lastPaired。

### Wave 2 — 端到端验证

- [ ] 三端手动：改 model → tile 秒级跟随（现状已好，回归确认）；quota 轮询到点 → tile 更新；断网重连 → room_announced 带最新 quota，tile 不闪「空」。→ 待真机（本环境无 Flutter/真机；代码路径已由 unit 测试覆盖 publisher→sendControl 与 relay 广播）。
- [x] LAN 直连路径：room_meta_update 走 relay WS 广播（sendControl 仅 ws.open 才发），与 model 同路径；plan/72 直连 dial 只承载 pi_envelope 点对点，不改变 meta 广播语义。relay 掉线时 quota 暂停（与 model 一致），直连不兜底 meta。已由 registry quota 测试 + pi_forward direct 测试覆盖各自半边。

## DoD

- [x] 协议：schema + fixtures + mjs gate + typify gate 四处同步（本机 node tools/protocol-contract-check.mjs → 33 files/39 lines；cargo test --test protocol_schema 2 passed；protocol.md 三行已补 quota）。CI 需 push 后看 relay-ci / pi-extension-ci。
- [x] 三端测试：vitest 879 passed|3 skipped（45 files，≥870）；relay cargo 115 tests 绿（59 lib 含 quota_patch_broadcasts_and_replaces + 其余套件）；app ≥222 未验证（无 flutter SDK，未加新 Dart 测试）。
- [ ] 移动端 tile 显示真实额度，PC 断连/无配额时优雅回退 → 代码已落（qSuffix null → lastPaired 兜底），待真机确认。
- [ ] plan/18 的 Wave 2/3（model-in-tile 手动场景 + docs）可顺手在本 plan 的验证里一并勾掉 → 未勾：plan/18 W0-W1 复选框整体滞后（代码已在 HEAD），Wave 2 手动 roundtrip 仍需真机；不静默批量勾陈旧清单。

## Próximos planos

- quota 历史/趋势（近7日曲线）依赖本 plan 的采集落地 → 未来 plan/7x
- usage-query 跨机统计与本 quota 采集的数据源统一

---

## 执行 dispatch（Orquestrador 备注）

Wave 0 定源 + schema：先 Extension（`scripts/cockpit-dispatch.sh --wait Extension 73-w0 "..."`），schema 定稿后 Relay 与 App 可并行 W1。契约变更走 plan/14 的四点纪律（integer/required/签名/重签）。

### Wave 1.5 — 增强（用户 m01457 如何继续完善和增强）

- [x] config.json 源：~/.pi/remote/config.json `quota` 块（cmd/file/token|zplay_token/poll_ms/url/app_version/device_mid）。createQuotaSource 统一解析：同槽位 config 覆盖 env，槽序 cmd > file > zplay token。poll_ms 仅来自 config，QuotaPublisher 钳 60s 地板（z play 风控）。
- [x] zplay 429/5xx 指数退避：1s→2s→4s…30s 上限，Retry-After 秒优先（5min 上限），默认重试 2 次；非 429/5xx 的 4xx 不重试。
- [x] parseQuota 防御：负数/NaN 丢弃该字段、保留合法兄弟字段；嵌套 {quota:{quota:…}} 整体拒绝。
- [x] RoomInfo ==/hashCode 补 instance（历史遗漏；quota 变更触发 tile 重建依赖 ==）。
- 验证：pnpm typecheck 干净；vitest 886 passed|3 skipped（45 files，quota.test.ts 21/21）。真机 W2 仍待。
