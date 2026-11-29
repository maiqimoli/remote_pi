# Plan 118 — 设置页行样式统一（方案 A）

## Contexto

- 用户（m00825/26）确认按方案 A 执行：行右侧直接显示当前值，长提示收进弹层，副标题只留一行。不做分组重排（B）和主题/字号弹层化（C）。
- 现状：`app/lib/ui/settings/settings_page.dart` 显示分组里 `chatDeviceLabel`（:548）与 `sendUndo`（:573）两个 ListTile 把当前值放 subtitle Column 第一行、hint 第二行，行高偏大、信息冗余；主题/字号/语言是 SegmentedButton 块（保持不动）；hideToolCalls 开关行不动。

## Passos

1. 两行改为：`trailing` = 当前值（muted、maxLines 1 ellipsis，设备名空时显示 chatDeviceLabelDefault）+ chevronRight；`subtitle` = 单行 hint（ellipsis）。弹层/对话框内已有提示的确认存在（send_undo_sheet 补 hint 若缺）。
2. 更新 `settings_page_test.dart` 受影响断言；聚焦测试全绿，analyze 无新增 warning/error。
3. 重建两个安装包：`remote-pi-send-undo-settings-arm64-debug.apk` / `...-release.apk`，记录 SHA-256；版本/证书校验同 Plan 117（debug 2019 / release 19，证书 212bcffc…）。
4. 不改行为：onTap 流程、持久化、Plan 116/117 逻辑零改动。

## DoD

- [x] 两行 trailing 显示值，subtitle 单行
- [x] 测试全绿 + analyze 无新增告警
- [x] 两个 APK 构建并校验
- [x] Honor 安装验证（授权已给）；PGP110 等端口

## Verificação (2026-11-29 08:55 +08)

- adb Wi-Fi 连接 PGT-AN20（192.168.31.237:40313），`adb install -r` Streamed Install **Success**。
- 装机版本 `dumpsys package`：versionCode **2019** / versionName **1.2.11** ✓。
- 实机 uiautomator dump 设置页：设备名行 `消息显示名称→…→Magic`、撤销行 `发送撤销时间→…→无撤销`，均为 trailing 值 + 单行 hint 结构 ✓。
- 截图证据：`​.orchestration/results/p118-honor-settings-rows.png`。

## Execução (2026-11-29)

- 代码改动已在工作树（重启前完成）：chatDeviceLabel 与 sendUndo 两行均已是 trailing 值+chevron、subtitle 单行 hint（settings_page.dart :548/:585）。
- 测试：`flutter test test/ui/settings/` 19 passed；`flutter analyze` 83 info / 0 warning / 0 error（info 全为项目既有）。
- APK（2026-11-29 08:31 构建，app/build/app/outputs/flutter-apk/）：
  - `remote-pi-send-undo-settings-arm64-debug.apk` 146388559 B，SHA-256 `aca83b4d1f54e4aa1edd423542df15ab282b5b09897b3f6ee8f0e39349d74df5`，versionCode 2019 / versionName 1.2.11 / minSdk 34 / targetSdk 36。
  - `remote-pi-send-undo-settings-arm64-release.apk` 53461598 B，SHA-256 `1b1720080c175b36d6cae3da4dd2ca09970fe46580f657b1466e50c67f526ebf`，versionCode 19 / versionName 1.2.11。
  - 两包签名证书 SHA-256 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`（与 Plan 111/117 一致）；118 release 与 117 release（`30ebfcf6…`）指纹不同，确认非旧包错拷。
- 未完成：Honor 真机安装验证（adb 当前无设备）。
