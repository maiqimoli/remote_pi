# Plan 109 — Compactar a barra inferior do chat Android

## Contexto

用户在搭载 Plan 107/108 的 HONOR PGT-AN20 上看到「运行中」时，觉得底部停止方块所在的整条输入栏太高（m02571、m02583）。只做垂直密度调整，不改中继。真机键盘收起时，停止控件语义尺寸 168×168 px，设备密度 560 dpi，即 48×48 dp。`app/lib/ui/chat/widgets/input_bar.dart:358` 的外层 padding 为 `EdgeInsets.fromLTRB(14, 10, 14, 22)`；页面系统安全区由 `app/lib/ui/chat/chat_page.dart:65` 的 `SafeArea` 处理。

## Estrutura esperada e passos

1. App：沿用当前 `InputBar`，把额外上/下留白从 `10/22` dp 改为 `6/10` dp（同构状态整体减少 16 dp）；左右边距和父级系统安全区不变。输入行可随多行草稿扩展，不设固定总高。
2. 停止方块的 48×48 dp 点击区、18 dp 图标、色彩、本地化语义、tooltip 和回调不变。运行中、待发送、待语音共用同一组垂直边距；不改独立停止、附件、语音、重发、消息状态、回最新、工具卡或中继。
3. Widget 验证旧 padding 下高度断言失败、新 padding 下相同输入状态收回 16 dp；至少覆盖窄屏下的空输入运行中和空闲、横纵未溢出、系统下安全区未侵占，以及单点停止一次。补查多行草稿和/或模拟键盘避让，保持原有相关测试。回执记录文件、尺寸和测试实测；本轮仅改代码并验证，不打包安装。

## Definition of Done

- [x] 输入栏上下合计少 16 dp：220dp widget 中空闲、运行中均从 173dp 降到 157dp；停止触控 48×48dp、语义及系统安全区不变。
- [x] 2 项聚焦测试和 160 项 Chat／中继选择回归通过；375dp 模拟键盘与多行输入通过。证据 `.orchestration/results/109-chat-compact-composer.md`、`app/.dart_tool/plan109/`。
- [x] 已构建并核对原签名 APK：`app/build/app/outputs/flutter-apk/app-debug-compact-composer-update.apk`，SHA-256 `dfe089361a6d306f410249842d888066fd650398a51edfcca64e4616fda3d891`。构建回执 `.orchestration/results/109-android-update.md`。
- [x] 荣耀覆盖安装并验证应用在前台正常打开：首次返回 `INSTALL_FAILED_ABORTED: User rejected permissions`；重试时桌面 ADB 超时，但手机会话 `118568769` 仍在，机主在系统提示中完成身份验证后更新成功。19:39 +08 真机 APK SHA-256 与产物一致，appId、数据目录和首次安装时间不变，`MainActivity` 在前台且 `am start -W` 返回 `Status: ok`（已在运行，未强停做冷启动）。证据和旧包：`~/.cache/remote-pi-plan109/deploy/`。

## Próximos planos

真机下一步：在聊天里对比键盘收起时的底栏高度，再检查展开键盘和运行中停止按钮；Widget 验收通过，真机交互尚未验收。中继、工具卡不在本轮。
