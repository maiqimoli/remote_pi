# Plan 111 — Consistência visual do botão Parar

## Contexto

用户确认仅优化运行态底栏的停止按钮：两种状态统一为**无底色**（不采用前一轮提议的中性圆底）。`app/lib/ui/chat/widgets/input_bar.dart` 空输入的 `_ComposerActionButton` 已是无底色、18 dp 方块、48×48 dp 命中；输入文字或选中附件时的 `_InlineStopButton` 另用 38 dp 盒子、红色圆底和描边，且未复用现有本地化提示。

## Estrutura esperada

只更新共享输入栏停止视觉和必要的回归。运行态空输入的现有停止样式作为标准：中性色 18 dp 方形停止图标，无静态底色、无边框；两种入位保留本地化停止语义和至少 48×48 dp 触控，不改 Plan 110 上下边距或键盘行为。可复用一个私有停止控件，保留现有两套 key 与回调/disabled 行为；保持正常交互反馈。发送、话筒、附件、重试本身的外观和行为不改。

## Passos e aceite

1. 以 `app/test/ui/chat/input_bar_test.dart` 现有 running + draft 用例和 `app/test/ui/chat/attachment/input_bar_image_test.dart` 已有附件路径为基础，证明原草稿停止有底/描边和尺寸差异，再验证两处停止一致，含 EN/ZH 语义；实际点停一次只触发停止，不触发发送。已存在的有草稿/附件时发送入口不消失，空闲不出现停止。
2. 检查现有 220 dp 窄屏、375 dp、键盘、多行输入及 24 dp 模拟系统安全区。增加命中区不允许拉高 Plan 110 底栏、挤没输入或溢出；保持最小修改，跑 Chat 输入、语音、附件相关回归及 scoped analysis。
3. 只改 App 并报告，不构建 APK、不装机、不提交，不改中继、聊天状态及其他按钮。

## Definition of Done

- [x] 两个运行态停止按钮均无底色/描边，方块、尺寸及本地化提示一致。
- [x] 两路行为、草稿/附件发送、窄屏与 Plan 110 高度通过回归，未改动 APK 和设备。

## Verificação

- 原实现有 3 项预期失败；重启后补跑 5 项聚焦测试、158 项 Chat 回归均通过（聚焦项包含在回归总数中）。
- 草稿/附件停止命中区由 38×38 改为 48×48 dp，无底色或描边。220/375 dp 草稿输入栏高度仍为 149/69 dp，附件场景仍为 243 dp；模拟弹键盘时单行/四行为 57/109 dp。
- 静态分析与基线一致，保留原有 3 条 Material 导入弃用提示。`git diff --check` 通过，源码验收阶段未打包、装机或提交，既有 APK 哈希未变。复查日志与独立回退补丁：`app/.dart_tool/plan111/`。

## Android — pacote de atualização

- 已打包并验签：`app/build/app/outputs/flutter-apk/app-debug-stop-icon-update.apk`（284716758 bytes），SHA-256 `9a457df77d02c2e14323baed1cdd254f85e5133dc0225dfba3b6be4fa5c3f5de`。
- 与 Plan 110 已装包的包名 `work.jacobmoura.remotepi`、版本 `1.2.11+19`、唯一 v2 签名证书一致。ZIP 完整性、对齐及 Plan 111 kernel 校验通过。旧命名包未覆盖。
- 打包阶段未执行 ADB、安装或真机检查，未提交或推送。构建回执：`.orchestration/results/111-android-update.md`；原始证据：`app/.dart_tool/plan111/android-update/`。

## Android — instalação no aparelho

- 2026-11-28 05:36 +08，已在 HONOR PGT-AN20（`192.168.31.237:40893`）用 `adb install -r` 覆盖安装，返回 `Success`；设备上的 `base.apk` SHA-256 与本轮更新包一致。
- App ID、版本 `1.2.11+19`、数据目录和首次安装时间未变；`MainActivity` 冷启动 `Status: ok` 并进入前台。仍未进行停止按钮的真机目视检查。
- 安装日志、安装前后记录和已验哈希的旧包 `previous-base.apk`：`~/.cache/remote-pi-plan111/device-update.BSl8OP/`。未执行回退。
