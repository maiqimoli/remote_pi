# Plan 103 — Compact chat icons

## Contexto

Honor 上“历史已截断”是聊天顶部的辅助入口：本机仅加载最近事件，更早消息请在电脑端查看；不是删除记录。用户要求图标小一点，并让底部停止等控件用图标。沿用 Plan 100/101/102，不改 chat、relay、retry 或语音逻辑。

## Estrutura esperada

1. 顶部截断：现有 16dp 图案和 36×32dp 描边胶囊改为 14dp 无描边图标，用现有 warning 色。视觉缩小，不缩 48×48dp 触控/键盘区域；按钮仍仅截断时出现，保留本地化 tooltip、语义、原详情弹窗，不改变列表高度。可复用标准 IconButton，勿新增主题或公共组件。
2. 底部空输入且正在运行：“停止”文字改成中性方块图标（复用 composer 已有 `LucideIcons.square600`，约 18dp），无蓝色填充；保留 48×48dp、`input-bar-action` key 及同一 onCancel/disabled 行为。保留一个本地化“停止”无障碍名称及 tooltip；输入有文字/图片时原独立停止已是图标，不改。发送、话筒、附件、重发、快捷操作本来已是图标，不挪位置，不新增入口。
3. 验收：英文与中文、窄屏：截断图标小于原来且无描边，48dp 仍可打开原说明、只在截断时出现；停止为可识别图标而非常驻文字，EN/ZH 语义、48dp、每次点一下只回调一次；运行时文字/附件、空闲话筒、Plan 102 重发/顶部中继保留。针对性 Flutter 测试及差异检查。

## DoD

- [x] App 完成：14dp 无框历史图标、18dp 中性停止方块，均保留 48×48dp 触控及本地化提示。3 项针对测试、86 项回归通过；scoped analysis 无新诊断。回执 `.orchestration/results/103-chat-compact-icons.md`，日志 `app/.dart_tool/plan103/`。未生成新 APK、未安装、未做真机验收。

## Próximos planos

用户追加授权重建和安装：使用原签名验证后覆盖安装至 Honor，不卸载、不清数据。验收实际设备 APK 哈希、应用身份与启动；不切换真实中继、不发送或取消真实会话。

- [x] Android 新包已验证并安装。`app/build/app/outputs/flutter-apk/app-debug-compact-icons-update.apk` SHA-256 `11639c7adadcd5a8c1cf451d5cf14f9aed885b72331758d068cdb3d1a64a3fad`，原证书 v2。2026-11-27 15:43:50 +08 Honor PGT-AN20 `adb install -r` 成功；手机 `base.apk` 哈希匹配，appId、数据目录和首次安装时间未变，MainActivity 冷启动并前台。构建回执 `.orchestration/results/103-android-update.md`；部署记录和旧包备份 `/home/moli/.cache/remote-pi-plan103-deploy-LB3pn0/`。未在真机会话中点按停止。
