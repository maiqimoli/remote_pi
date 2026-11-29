# Plan 101 — 聊天运行状态去重

## Contexto

Honor PGT-AN20 真机（1312×2848，560dpi）确认聊天顶部已有「运行中…」，输入区上方同时出现横跨消息区的空蓝框。实测旧 APK SHA-256 `97b5f134fb4f79e96d0138bc2b530f6cdfde36796a02f47970843d7070e4d67c`，未安装 Plan 99B/100；根因在当前源仍存在：`app/lib/ui/chat/chat_page.dart:649` 按工作状态插入流式行，`app/lib/ui/chat/widgets/streaming_bubble.dart:27-48` 无文本也渲染带蓝边背景与省略号的容器。右侧蓝方块是输入为空时的停止本轮操作（`app/lib/ui/chat/widgets/input_bar.dart:933-955`），不是蓝框的一部分。

## Estrutura esperada e passos

1. **流式内容**：保留顶部可访问的「运行中」状态。正文与思考均为空时不构建流式行，连同该行的间距一起去掉；不影响历史消息与原有空会话布局。只有思考时仍显示原有思考卡；正文到来后沿用原有流式 Markdown 直接显示，无整行蓝框、蓝背景或空光标行。保留后台/排队、实时内容、完成/error 提示、滚动锚点及 Plan 100 密度。
2. **停止操作**：保留原停止回调；输入为空且运行时改成无蓝底/发光、可见的本地化「停止」/`Stop` 按钮，点击区域至少 48dp，并有单一可访问标签。输入有文字或图片时保留现有发送/steer 和已有独立停止入口，空闲时发送/麦克风样式与行为不变。测试 220/375dp、不重叠及禁用/忙碌状态。

不改协议、存储、模型/中继、重发规则或消息语义。本计划不打包或安装；后续真机验证独立执行。已有 Plan 96 蓝色运行状态保留在顶部，仅去掉重复的整行蓝框。

## DoD

- [x] 先测红、后测绿：运行未出字无流式占位，顶部状态仍在；思考与正文能显示且没有蓝框；结束、滚动和 99B 紧凑错误继续工作。
- [x] 停止按钮可见、有语义、点击区域至少 48dp，实际回调触发一次；覆盖 220/375dp 和发送/草稿/steering。
- [x] 7 项聚焦与 159 项相关回归通过（排除已知旧中继状态用例），scoped analyzer 无新增诊断。证据 `app/.dart_tool/plan101-chat-running-indicator/`，回执 `.orchestration/results/101-chat-running-indicator.md`。

## 部署与真机复验

- [x] Android 同签名包 `app/build/app/outputs/flutter-apk/app-debug-running-update.apk`（1.2.11/19，含 99B/100/101），APK SHA-256 `ce0987dd78fe487bd2d19892194b1e38d7e7719aa6052fea0b6dd76f3d8008d9`，唯一签名证书 SHA-256 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`。构建与 550 项 payload 对照见 `.orchestration/results/101-android-update-pkg.md`。
- [x] 2026-11-27 14:39:35 +08 Honor PGT-AN20 `adb install -r` 成功；设备 `base.apk` SHA-256 与新包一致，原 appId/dataDir/firstInstallTime 不变，MainActivity 冷启动正常。以真机正在运行的聊天检查：顶部 1 个「运行中…」、底部 1 个可点「停止」(168×168 像素 / 48×48dp)；像素检查未见原横跨蓝条或停止蓝底。未点停止或重发。安装与脱敏证据及上版回退包：`/home/moli/.cache/remote-pi-plan101/deploy-Z56Pap/`。

## Próximo

新 APK 构建、旧签名覆盖安装和真机复验另行授权；不跨计划改其它界面。
