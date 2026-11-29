# Plan 102 rev3 — 点聊天顶部的当前中继切换，重发贴近话筒

## Contexto

2026-11-27 在 Honor（375dp 左右）只读查看 Plan 101：输入框上面仍有「重发失败消息 / 选择模型 / 中继」整排。模型已可从快捷操作选择，不需要第二个按钮。重发移到话筒旁边。首页已有可点击的当前中继状态；用户随后说明进入聊天后也会直接在状态处切换。以此为准：聊天顶部用当前中继本身作为入口，不加固定 `L/N` 按钮或底部中继入口。真机当时已打开中继选择器，未选择任何地址。

## Estrutura esperada

- 聊天顶部会话状态旁显示当前中继，显示值本身可点，打开首页复用的中继选择器。官方 LAN/NET/NETV6 可压缩为 `L`/`N`/`N6`，实际当前值决定标签，不能固定显示 `L/N`；自定义用现有短标签按宽度截断。无障碍名称含完整实际中继。保留独立在线/离线/运行状态，不能让「运行中…」变成切换按钮。首页现有状态、选项和交互不改。
- 整行 composer shortcuts 移除；底部不再另设「选择模型」，保留快捷操作内原有模型入口和头部当前模型文字。
- 用现有重试图标放在话筒左侧（在同一行、紧贴主操作，不单独占行），无障碍名称和 tooltip 使用「重发失败消息」；仅在原有安全手动重发条件满足、且输入区没有草稿/图片/录音时显示。不另加重发入口、不自动重发。
- 仍运行时保留 Plan 101 中性的「停止」，有草稿照常发送/steer。历史提示/会话信息、列表间距、快捷操作及语音不变。

## Passos e critérios de aceite

1. App：旧快捷栏整行去掉；在聊天状态区用当前中继显示作唯一中继入口，复用 `RelaySwitcher` 和 `showRelaySwitchSheet`，用现有状态刷新看见切换或 fallback 后当前中继，无第二状态源。模型仍用既有快捷操作，重发仍在输入同行。不改 Home、协议、持久化、URL/fallback 或选择器列表。
2. 回归：375/280dp 与原 220dp 约束无溢出；LAN 与 NET 等当前值显示不同，点显示值打开原选择器；从测试执行切换后标签更新。聊天顶部仍有独立状态、会话信息和历史入口，输入区没有中继或重复模型按钮。保留安全重发、语音、图片和 Stop。
3. 回归：有可重发失败且无草稿时，重发和话筒（若支持）同一行且重发在其左侧，至少 48×48dp；无可重发、忙碌、未确认、内部错误、输入/图片草稿和录音/转录均不提供重发；原本防双击和同会话等限制有效。无底部专用快捷栏，Plan 99B/100/101 相关行为保持。

## DoD

- [x] App rev3 实现：7 项关键测试与共 86 项回归通过，scoped analyze 无新增诊断。回执 `.orchestration/results/102-chat-action-placement.md`。
- [x] App 回归通过后重建并以原签名覆盖安装。2026-11-27 15:14:13 +08，Honor PGT-AN20 的实际 `base.apk` SHA-256 为 `64867993e2130779ca626ab2c8f80da2f2160449527149cf253d3bd894eb153a`；appId、dataDir、首次安装时间未变，MainActivity 冷启动到前台。APK：`app/build/app/outputs/flutter-apk/app-debug-relay-status-update.apk`；回执 `.orchestration/results/102-android-rev3-update.md` 与 `/home/moli/.cache/remote-pi-plan102/deploy-daIzmw/`。
- [x] Honor 真机：顶部当前中继 LAN 可点，打开“切换中继”看到 LAN/NET/NETv6，退出仍为 LAN；底部旧中继/模型按钮未出现。未选真实中继、未发消息。首页原入口来自未改动的 `app/lib/ui/home/home_page.dart`，本轮未做真机点击验收；有可重发失败时的图标位置由 widget 回归覆盖。

## Próximos planos

Home 中继历史投影不在本次范围。
