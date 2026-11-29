# Plan 99B — 失败提示紧凑行 + 展开 + 更宽的安全原因

前置：Plan 99 已合并（相邻同失败 ×N）。本计划只补齐 m01107 / m01119 / m01136 / m01142 没落地的 UI 与解析。不改 AppBar、间距、快捷条、Home、协议、安装。

## 必须

### A 去掉大红外框（m01107）
`message_bubble.dart` 失败分支不再是全宽 `Container` + `Border.all(colors.error)` 大卡片。
- 默认折叠成一行内联：`❗ <摘要>`，`ellipsis`，不换行撑高。
- `❗` 与文字用 `colors.error` 仅当 `MessageFailure.providerError`。
- `chatError`：中性色（`colors.text` / `colors.textMuted`），无红色 ❗，可显示已知 type。
- `providerRestriction`：维持原有文案与配色，不加 ❗。
- 保留 Plan 97 本地化标题作为折叠摘要的兜底。

### B 点按展开（m01136）
- 默认 collapsed。整行 `InkWell`/`GestureDetector` 切换 expanded。
- expanded 显示：本地化标题、`failure_code`、完整 `failureDetail`（仍是净化后的字符串，不是原始 JSON）。
- 不持久化展开状态；重建后默认折叠。
- a11y：折叠行含标题与 ×N；code/detail 仍 `ExcludeSemantics`。

### C 更宽但仍 fail-closed 的原因（m01119 + m01142）
`provider_failure_detail.dart`：
1. 解析出 HTTP 400–599 与已知 type 时，`NNN type` 一定输出（即使 reason 不可用）。
2. 已知 type 增加：`upstream_error`、`timeout_error`、`request_too_large`、`service_unavailable`、`too_many_requests`。
3. 解包嵌套 `{type:'error', error:{type,message}}` 与 `{error:{type,message}}`。
4. JSON `message` 允许作为 reason，但必须 sanitize：≤240 字符；丢弃含控制字符、`bearer `、`sk-`、长 base64、URL query、堆栈特征（`at /`、`Exception` 多行）的候选；疑似回显用户内容则丢弃。不确定就不输出 reason，只输出 `NNN type`。
5. 保留 `session-id has been removed; use x-session-id` 直通。
6. 只对 `providerError` 提取 detail；internal/unknown/restriction 不产 detail。
7. 存储仍走 `failure_detail` + hydration 重验；不存原始 JSON。

### D 折叠摘要优先级
reason > type > 本地化标题。示例：
- `❗ 422 invalid_request_error — session-id has been removed; use x-session-id`
- `❗ upstream_error — 上游流传输中断`（若 message 是该固定短语；否则只 `❗ upstream_error`）
- SDK 只给 `Provider error` 时不得编造 422。

### E ×N
保留 Plan 99 分组。折叠行尾 `×N`。不同 failure/detail 不合并。

## 测试
- 无大边框卡片（找不到外层 `Border.all(colors.error)` 包整条消息）。
- 折叠一行 ellipsis；点按后出现 code/detail；再点收起。
- providerError 红 ❗；chatError 不红不 ❗；restriction 不变。
- 嵌套 fixture 解出 type/message；恶意 message（secret/url/stack）只留 `NNN type`。
- 未知原因不发明。
- 既有 95–98 回归不破。

回执：`.orchestration/results/99b-failure-inline-expand.md`。证据 `app/.dart_tool/plan99b/`。
