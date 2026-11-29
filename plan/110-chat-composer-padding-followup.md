# Plan 110 — Ajuste fino da altura do compositor Android

## Contexto

Plan 109 已安装在 HONOR PGT-AN20，用户反馈整条聊天输入栏还要再矮一点（m02773）。现行 `app/lib/ui/chat/widgets/input_bar.dart:358` 的共享垂直 padding 是上 6 / 下 10 dp。荣耀键盘打开时，系统 IME 的顶部 y=1927，输入框和停止按钮底部 y=1892，相差 35 px，即 560 dpi 下的 10 dp；停止按钮实测仍为 168×168 px（48×48 dp）。这次只减留白，不缩控件。

## Estrutura esperada

在 `app/lib/ui/chat/widgets/input_bar.dart` 把外层 padding 从 `EdgeInsets.fromLTRB(14, 6, 14, 10)` 改为 `EdgeInsets.fromLTRB(14, 4, 14, 4)`：同一输入状态再少 8 dp。复用 `app/test/ui/chat/chat_page_appbar_test.dart` 内已有的窄屏、SafeArea 和 IME 回归夹具；保持横向间距、输入/停止/发送/录音行为、键盘避让、系统安全区、语言语义、工具卡和中继不变。

## Passos e aceite

1. 同一窄屏 fixture 下先验证 Plan 109 比目标高 8 dp，再做最小修改。保持空闲和运行 48×48 dp 停止命中区，实际点按只触发一次，且没有溢出。
2. 复用现有 375dp、模拟 IME、多行输入和系统下安全区回归；只更新由本次外距变化引起的期望。跑相关输入栏、语音/附件和聊天回归；回执列旧/新同夹具高度、真实测试数及未测项。
3. 只实现、验证并报告，不自动打包、安装或操作真机，不提交。

## Definition of Done

- [x] 同状态总高度再减 8 dp：220 dp 窄屏空闲/运行均 157 → 149 dp；停止触控区仍为 48×48 dp，底部 24 dp 模拟系统安全区不变。
- [x] 375 dp 模拟键盘开启时单行 65 → 57 dp、四行 117 → 109 dp，仍贴齐键盘顶部；2 项聚焦、157 项聊天回归通过（含输入、附件、语音）。无中继、工具卡或其他外观改动。回执 `.orchestration/results/110-chat-composer-padding-followup.md`，日志 `app/.dart_tool/plan110/`。

## Entrega Android e aceite no aparelho

- 已打包 `app/build/app/outputs/flutter-apk/app-debug-composer-149dp-update.apk`，构建回执 `.orchestration/results/110-android-update.md`。使用原唯一证书；APK SHA-256 `d8d12421bacda5c6f0d2f913a17df3e383f2f418bf7e51dfc253b57d139c49a7`。
- 2026-11-27 20:12 +08，HONOR PGT-AN20 `192.168.31.237:42775` 执行 `adb install -r` 返回 `Success`，安装包哈希相符；appId、版本、数据目录及首次安装时间不变，`MainActivity` 冷启动 `Status: ok`。旧包和证据在 `~/.cache/remote-pi-plan110/deploy/`。
- 真机键盘打开：输入框到键盘顶部间距 35 → 14 px（4 dp），停止按钮在键盘展开/收起时均为 168×168 px（48×48 dp）。测完恢复键盘收起；未发消息、未按停止、不改中继。详细几何记录在 `~/.cache/remote-pi-plan110/deploy/honor-composer-smoke.json`。

## Próximo passo

由用户体验真机输入栏高度；停止请求与长文本输入本轮只做了本地回归，未在真机触发。
