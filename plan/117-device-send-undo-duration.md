# Plan 117 — 发送撤销时间设置（0 = 无撤销）

## Contexto

- 用户请求（m00717 延续 m00690）：设备 UI 优化，为发送撤销增加时间选择；**0 表示无撤销动作**（立即发送，不出现撤销按钮）。
- 现状 CONFIRMED：撤销窗口硬编码 3 秒，`app/lib/ui/chat/widgets/input_bar.dart:173` `Timer(const Duration(seconds: 3), ...)`；`_undoSend` 在 `:186`，按钮 `:447`。撤销仅取消本地 Timer，未触及 Pi/本地 outbox（`input_bar.dart:171-174` 注释），因此改窗口时长不影响协议。
- 偏好持久化模式 CONFIRMED：`app/lib/data/preferences/preferences.dart` 用键值写入（如 `_kChatDeviceLabelKey` = `prefs.chat_device_label`，set/load/delete + notifyListeners，`:345-356`）。设置页已有同类行可仿照：`app/lib/ui/settings/settings_page.dart:551-577`（chatDeviceLabel 行 + `_editChatDeviceLabel` 对话框 `:577+`）。
- l10n：`app/lib/l10n/app_en.arb` / `app_zh.arb` + 生成文件同目录（Plan 116 已在本机成功生成过）。
- 测试基线：`app/test/ui/chat/input_bar_test.dart` 已有 12 处 undo 用例可扩展；偏好测试仿照 records/preferences 现有用例。

## Estrutura esperada

1. `Preferences` 新增 `int sendUndoSeconds`（默认 3，合法值 0/1/3/5/10，越界回退默认），键 `prefs.send_undo_seconds`，`setSendUndoSeconds(int)` 持久化 + notifyListeners。
2. `InputBar`：读取偏好时长。0 → 直接 `_sendDraft`，无 pending 状态、无撤销按钮；>0 → `Timer(Duration(seconds: n))`。不改动 `_sendDraft`/协议/附件逻辑。
3. 设置页在「消息显示名称」同一分组下新增「发送撤销时间」行，点开选择 0/1/3/5/10（0 显示为「无撤销」），持久化即时生效。
4. l10n：en/zh 各 3 个键（标题、提示、无撤销文案）；秒数用「{n} 秒」/"{n}s"。

## Passos com critério de aceite

1. RED：input_bar 测试新增——0 秒提交后无撤销按钮且消息已发出；5 秒窗口下按钮在窗口内存在；默认（未设置）仍为 3 秒。Preferences 测试：默认 3、set 0/5/10 roundtrip、非法值回退。
2. 实现 1-4；`InputBar` 取偏好方式沿用 chat 页现有 Preferences 注入路径（查 chat_page/dependencies.dart 现有传递，不新造 DI）。
3. GREEN：`/home/moli/sbox/flutter/bin/flutter test` 聚焦 input_bar / preferences / settings 相关文件全绿；`flutter analyze` 不新增 warning/error（现存 82 条 info 不计）。

## DoD

- [x] 0 = 立即发送且无撤销 UI；3 默认不变；1/5/10 生效
- [x] 设置项持久化，重启保留；en/zh 文案齐全
- [x] 聚焦测试全绿 + analyze 无新增告警（0 warning/error，仅 +1 存量同类 deprecated-import info）
- [x] 不修改协议、同步、附件、Plan 116 文件名预览行为

## Próximos

- 物理设备验证（PGT-AN20 / PGP110）需用户授权安装，另行进行。
