# local/ — 我们对 remote-pi 生态的自有更新与优化

上游(jacobaraujo7/remote_pi)未包含的全部本地工作都归档在本目录,
单一权威仓库 = 本仓库(clawedu 分支 = 中文/思考流 fork + deep-link + 上游同步)。
历史快照已由 git 取代。

## panel/ — Token 用量看板(hub/collector 双形态)
| 文件 | 部署位置 | 角色 |
|---|---|---|
| pi-usage-panel-hub.js | youjia:~/.pi/remote-pi/patches/pi-usage-panel.js | hub 入口(18789, systemd pi-usage-hub) |
| panel-lib.js | youjia + kali/mibook(collector) | 引擎 |
| panel-client.js / panel-page.js | 仅 youjia | 前端 |
| pi-usage-panel.js | kali/mibook | collector 入口(--json --days) |
| usage-prices.json | 仅 youjia | 价目表 |
| pi-session-live-viewer.js | kali | 会话实时查看器 |

## skill/usage-query/ — 手机/终端问用量
SKILL.md(kali:~/.pi/agent/skills/usage-query/) + usage-ask.sh(kali:~/bin, 0700)

## ext-patches/ — pi-extension 本地补丁文档与工具
README.md(补丁锚点/回滚, 升级后需重打)、extension_ui_bridge.js.bak-v1(补丁前备份)、
backup-remote-state.sh / restore-patches.sh(备份恢复脚本)
注: rpiv 补丁已源码固化进本仓库 pi-extension/src(见其 README '2026-11-12 源码固化')。

## 密钥(不入库, 运行时读取)
youjia: .panel-token(App ?t=)/ .panel-pass(网页密码);kali: .hub-token / .secrets/cf-ddns-token

## 同步方向
改代码 → 在本仓库提交 → scp 到对应部署位 → systemctl --user restart pi-usage-hub(youjia)
