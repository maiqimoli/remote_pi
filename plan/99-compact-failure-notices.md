# Plan 99 — 折叠连续相同的失败提示

## 目标
真机聊天同一轮/相邻位置重复出现 7 条一模一样的 `服务提供方未能完成此次回复。你可以在准备好后手动重新发送消息。`，占满半屏。仅在 UI 折叠视觉重复，不改存储、同步、重发、Plan 96 颜色、Plan 97/98 归因。

## 范围
- App only：`app/lib/ui/chat/chat_page.dart` `_MessageList`（必要时新增轻量 presentation 结构，不进 domain）。
- 连续 `AssistantMsg` 且 `failure`、`failureCode`、`failureDetail` 三者全等才合并；`text` 不参与（失败气泡不显示正文）。
- 中间出现 `UserMsg`/`ToolEvent`/`CompactionMsg`/`StreamingMessage` 或不同 failure 即断开。
- 代表气泡取该段**最新**一条；显示 `×N`（N≥2），语言中立，不强制新增 l10n。
- 422 详情行、`provider_error`/`chat_error` code 行保留在代表气泡。
- `showMeta` / turn-start 逻辑不得因折叠把 user turn 标到错误消息上。
- 不合并历史里被其他消息隔开的同名失败。
- 不改 Hive/protocol/sync_service/provider_failure_detail。
- 不自动重发、不清聊天。实现后真机安装另做。

## 验收
- Widget 测试：5 条相同 providerError → 1 个红框 + ×5；不同 code/detail 不合并；user 消息隔开不合并。
- 既有 message_bubble / chat_page 测试不回退（已知 `relay working=false` 用例除外）。
- analyzer 与 Plan 98 基线同量级。

回执：`.orchestration/results/99-compact-failure-notices.md`

## 用户补充 (m01107)
红色边框卡片太占空间。失败提示改为轻量行内样式：
- 不要整块边框+底色卡片
- 文字用 `colors.error` 红色
- 前缀 `❗ `
- 仍按 Plan 99 折叠 ×N
- code/detail 仍可跟在下方小号 mono，不再撑大边框
- Plan 96 语义色不回退：这属于 failure 的呈现密度优化
- 仅 `MessageFailure.providerError` 用红色 ❗ 紧凑行。`chatError` 保持 Plan 97 中性色（不像发送失败）。`providerRestriction` 维持原有独立文案，不套红色❗。

## 用户补充 (m01119) — 显示原因
旧的 7 条通用提示是 Plan 95 时期写入的，本地没存原始原因，不能事后补。新失败要尽量让人看懂：
- `providerError` 仍只取结构化 `API error (NNN)` + JSON `type`/`message`。
- `ProviderFailureDetail` 不再只允许 session-id 一句：`message` 经 sanitize 后可显示（≤240、无控制符、不像密钥/Bearer/长 base64/带 query 的 URL/堆栈）。不通过就只显示 `NNN type`，绝不回显原始整段。
- 仍不落盘原始 JSON、ID、stack、用户内容。
- UI：❗红字标题下一行小号 mono 显示 `422 invalid_request_error — 原因`；没有原因就只显示 `422 invalid_request_error`。
- SDK 只给 `Provider error` 时 App 无法编造原因（index.ts:2556-2563 用 errorMessage || "Provider error"）。
- 同步层 `_providerFailureDetail` 与 hydration 同步放宽，测试覆盖：422 fixture 完整显示；密钥在 message 中被丢；只有 status+type 也显示；旧 detail null 不变。

## 用户补充 (m01136) — 仿桌面终端折叠详情
参考桌面 `✗ Fabric ↳ Runtime error: {…} • click to show more`：
- 默认一行：`❗ ` + 截断的原因（有 reason 用 reason；没有用 `422 invalid_request_error`；再没有用现 localized provider 标题）。`maxLines:1`，ellipsis。
- 尾部或下方提示可展开（`• 点击查看更多` / 语义 expand）。
- 点开才显示完整 status/type/reason 小块；再点收起。不默认展开，不占半屏。
- 连续相同仍折叠 ×N。
- 展开内容仍走 sanitize，不放大原始 JSON。

## 用户补充 (m01142) — 看 type 判断是不是服务商问题
桌面会出现 `Error: {"type":"error","error":{"type":"upstream_error","message":"上游流传输中断"}}`。
- `_providerFailureDetail` 需解包这层 `{type:'error', error:{type,message}}`（以及 `error` 为对象时的 type/message）。
- `_types` 增加常用项：`upstream_error`、`timeout_error`、`request_too_large`、`service_unavailable`、`too_many_requests`。
- 折叠行优先显示 `❗ <type> — <message>`（例：`❗ upstream_error — 上游流传输中断`），一眼区分服务商/上游 vs App 内部。
- `provider_error` 用红色❗；`internal_error`/chatError 保持中性色但也显示已知 type，不冒充服务商故障。
- 中文 message 属于上游原文，短句可显示；不做翻译。
