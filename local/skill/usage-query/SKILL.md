---
name: usage-query
description: 查询 pi 跨机用量统计(会话/轮次/tokens/费用/模型分布/近7日趋势)。用户问「用量」「usage」「烧了多少 token」「花了多少」「统计」「今天用了多少」等时使用。
---

# 用量查询

数据源 = youjia hub 面板(聚合 kali + mibook 两机 pi 会话,LAN http://192.168.31.201:18789,域名兜底 http://youjia.clawedu.xin:18789,BasicAuth token 在 ~/.pi/remote-pi/patches/.hub-token)。

## 步骤

1. 运行 `bash ~/bin/usage-ask.sh`,拿到汇总文本。
2. 用中文把结果讲成人话:先答用户问的那一层(今天/7日/总账/某模型),再补一句亮点(如 Top 模型、费用估算)。
3. 费用:输出里的「记录cost」是 pi 会话文件自记的成本(多为 0/订阅制);面板「价目表估算」列才是按 usage-prices.json 的估价。订阅制模型(GLM Coding Plan 等)提示用户实际按包月计。

## 故障

- `ERR: hub unreachable` → `ssh youjia true` 检查连通;`ssh youjia "systemctl --user status pi-usage-hub"` 查服务。
- 数据为 0 → 两台机器会话目录为空或 SSH 拉取密钥失效(从 youjia 上 `ssh kali true` / `ssh mibook true` 测)。
- 新 pi 机器接入 → 在 youjia 面板脚本的 MACHINES 数组加 {key,label} + youjia ~/.ssh/config 加 Host + 对方 authorized_keys 加 panel-pull@youjia 公钥行。
