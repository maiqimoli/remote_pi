# Plan 108 — 聊天一键回到最新

## Contexto

长对话翻阅旧消息后，目前只能手动滚回底部。`app/lib/ui/chat/chat_page.dart:799-805` 有意使用 `reverse: true` 保持最新消息锚点，并去掉了曾导致直播回复跳动的自动滚动。新增入口是用户主动导航，不恢复自动滚动。NET/Wi-Fi 继续搁置。与 Plan 107 串行派发，避免一起改聊天测试。

## Estrutura esperada

在聊天消息列表内放一个不占行高的右下角箭头，位于输入区之上，不动输入栏、历史提示、会话标题和消息样式。复用现有 Flutter 滚动能力、应用主题和本地化；无依赖、协议、网络或数据变更。不构建、不安装。

## Passos e aceite

1. 保持反向列表的轴和现有键，离最新端超过约一屏的小段距离（采用 280dp）才显示箭头，阈值内、短列表和空列表不留空间。图标可小但点击目标至少 48×48dp，主题匹配，有 `回到最新` / `Jump to latest` 及项目其他现有语言对应的语义/提示。
2. 点击只把当前会话列表滚到实际最新端（反向列表的最小偏移），随后按钮隐藏。翻旧消息时收到新消息、工具事件或流式增量不自动拉到底；用户停在底部时保留现有跟随行为。处理列表缩短、窗口变小及跨会话/离页生命周期，不共享旧会话按钮状态，不引入滚动异常。小屏上不覆盖操作栏。
3. 先写行为测试：长列表翻旧消息出现按钮，流式更新不会抢走阅读位置，点击回到底部；短列表/未离底/阈值以内不显示；会话切换不残留；220/375dp 可点击且不撞输入栏。运行相关 Chat widgets 回归和 scoped analyze，对比基线。

## Definition of Done

- [x] 长对话手动回到底部通过；距最新超过 280dp 时才显示 48×48dp 触控入口，短会话或停在底部不显示。
- [x] 新消息、工具和流式更新不抢阅读位置；220/375dp 点击、会话切换及窗口尺寸变化通过。专项 3 项、含 Plan 107 在内的相关回归 211 项通过，无新增静态诊断。
- [x] App 回执 `.orchestration/results/108-chat-jump-to-latest.md` 与 `app/.dart_tool/plan108/` 保留测试证据；未打包、未安装、未做 Android 真机验收。

## Android 真机更新

- 已将 Plan 107 + 108 合入 `app/build/app/outputs/flutter-apk/app-debug-chat-state-jump-update.apk`（SHA-256 `934ca1caf7e08228a5d86633e8befc7b2e5a4c1e98de9bbae80e4bbb36bbd400`），用原签名覆盖安装在 HONOR PGT-AN20。手机安装包哈希一致，应用 ID、版本、数据目录、首次安装时间不变，冷启动成功。
- 构建回执 `.orchestration/results/108-android-update.md`。部署证据和上版可回退包在 `~/.cache/remote-pi-plan108/deploy/`。冷启动验证不代替两个功能各自的真机交互验收；NET 未改。
