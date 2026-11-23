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

## Passos com critério de aceite

### Wave 0 — 定源 + 契约（Extension pane + Orquestrador）

- [ ] **定位 PC 端额度数据源**：在 Extension pane 里确认「还剩3.6亿」是哪个命令/接口输出的（z play 的用量 API endpoint、鉴权方式、返回 JSON 形状）。产出：quota adapter 的输入描述写进本 plan。若 provider 无 API，退路 = 用 per-message usage 累计 + plan 总量（配置项）估算，并在 tile 上标「估」。
- [ ] schema：`RoomMeta.quota?` + `RoomMetaPatch` 对应字段，gen:schema 重生成；fixture 加 2 条（quota 全量 / quota 缺席）；mjs 门禁 + relay typify 门禁双绿。
- [ ] `00-decisions.md` 若涉及 UX 决策（tile 显示格式）补一条。

### Wave 1 — 三端实现

- [ ] **pi-extension（Extension pane）**：`src/quota.ts`——adapter 接口 `{ fetchQuota(): Promise<QuotaInfo|null> }`；z play adapter（Wave 0 定源后实现）；触发时机：room_announced 前、每次 agent_end 后、5min 定时轮询（可配）；变化才发 `room_meta_update {meta:{quota}}`（抖动：数值不变不发）。测试：adapter mock + 触发时机，vitest 全绿。
- [ ] **relay（Relay pane）**：rooms.rs `QuotaInfo` + `RoomMetaPatch.quota: Option<Option<QuotaInfo>>`，merge 整体替换；room_announced 带 meta 原样下发；cargo test 全绿（含 typify gate 自动吃到新 schema）。
- [ ] **app（App pane）**：session_tile subtitle：有 quota 时 `model · 剩3.6亿/月`（unit/window 本地化，亿/万中文缩写，arb zh/en 都加）；无 quota 保持现状（lastPaired 兜底不变——不显示「未知额度」字样，跟现状一致）；app 测试 +7 左右全绿。

### Wave 2 — 端到端验证

- [ ] 三端手动：改 model → tile 秒级跟随（现状已好，回归确认）；quota 轮询到点 → tile 更新；断网重连 → room_announced 带最新 quota，tile 不闪「空」。
- [ ] LAN 直连路径下同样验证（plan/72 的 dial 生效时不走 relay 也推 room_meta_update）。

## DoD

- [ ] 协议：schema + fixtures + mjs gate + typify gate 四处同步，CI（relay-ci / pi-extension-ci）全绿
- [ ] 三端测试全绿：vitest ≥870、relay cargo 全绿、app ≥222
- [ ] 移动端 tile 显示真实额度，PC 断连/无配额时优雅回退
- [ ] plan/18 的 Wave 2/3（model-in-tile 手动场景 + docs）可顺手在本 plan 的验证里一并勾掉

## Próximos planos

- quota 历史/趋势（近7日曲线）依赖本 plan 的采集落地 → 未来 plan/7x
- usage-query 跨机统计与本 quota 采集的数据源统一

---

## 执行 dispatch（Orquestrador 备注）

Wave 0 定源 + schema：先 Extension（`scripts/cockpit-dispatch.sh --wait Extension 73-w0 "..."`），schema 定稿后 Relay 与 App 可并行 W1。契约变更走 plan/14 的四点纪律（integer/required/签名/重签）。
