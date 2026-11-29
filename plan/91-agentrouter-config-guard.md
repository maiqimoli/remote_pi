# Plan 91 — AgentRouter 配置防回退守卫

**Status:** 事故已修复（2026-11-26 08:40 +08），根因 CONFIRMED；守卫工具已实现并在隔离目录完整验证，定时检查已启用。写入者源头 UNKNOWN，不猜测、不据此改动任何子项目。当前 `smoke` 为 WARN（上游容量窗口），不是配置故障。

## Contexto

2026-11-26 08:32（+08）起 pi 走 agentrouter 持续报 `no_capacity`，用户报告"重启前可用，重启一遍后不行"。错误时间戳 `20261126003230…` 为 UTC，对应 08:32 +08。

**CONFIRMED — 根因链：**

- pi 只在启动时读取 `~/.pi/agent/models.json`；运行中的进程保留旧配置。这解释了"重启前可用、重启后不行"——配置在重启前已被改坏，但内存里还是旧的。
- `models.json` 中 4 个 agentrouter provider（`agentrouter` / `-2` / `-3` / `-4`）被改动三处：
  - `baseUrl`：`https://ps.air-outer.com/v1` → `http://127.0.0.1:8791/v1`。8791 是 `agentrouter-proxy`，把 UA 强制改成 `claude-cli/2.0.0`，目标换成了 `agentrouter.org`。
  - 主 provider `apiKey`：从 `null`（回退读 `auth.json` 里的 `sk-6D2…`）被硬编码成 AR2 的 `sk-Tgc…`，与 AR2 重复。
  - `models[].maxTokens`：128000 → 32768。
- 实测（最小请求 `"reply with OK only"`）：坏配置下主 provider 与 AR3 均 `no_capacity`；极短请求同样失败，排除"请求过大"假设。精准回退后 `agentrouter/gpt-6.1-sol` 返回 `OK`。
- `agentrouter-proxy.service`（systemd user）的 `ExecStart` 没有 `AGENTROUTER_EGRESS`，出口固定 `127.0.0.1:7890`；历史启动日志全部为 `via 127.0.0.1:7890`。因此"重启导致出口环境变量丢失"假设被证伪，不是根因。
- 备份文件 mtime 与文件名时间戳不一致：`models.json.bak-ua-fix-20261126-074407` 的 mtime 是 11-25 07:11；`routes.json.bak-fp-cleanup-20261126-080330` 的 mtime 是 11-24 08:35。说明这些"备份"来自旧快照的复制/同步，不是当时变更的真实留痕。

**GUESS / UNKNOWN：**

- 写入者无法唯一定位。今早 Remote-pi 目录的 pi 会话（`11-25T23:47Z` / `23:55Z` / `11-26T00:02Z`）内容是规划与 "只回复OK" 连通性测试，未见配置写操作；`~/.zsh_history` 有一条从 mibook 同步配置的记录（`ssh mibook 'cp ~/.pi/agent/models.json.bak-sync-* ~/.pi/agent/models.json'`）。候选为同主机另一 agent 会话或外部同步，均无法证实。不要在无证据时归因。
- 备用 key `agentrouter-2/-3/-4` 当前仍 `no_capacity`，属"按 key+model+区域滚动"的上游窗口，正常轮换范畴，不在本 plan 处理。`gpt-6-astra` 的 503「无可用渠道」是另一问题。

**CONFIRMED — 模型换代（2026-11-26 14:51 +08）：**

- `/v1/models` 现在只返回 `gpt-6.2-sol` 与 `gpt-6.2-astra`；旧的 `gpt-5.6-sol` / `gpt-6.1-sol` / `gpt-6-astra` 全部下架。
- 因此 `gpt-6.1-sol` 长期 `no_capacity` 的根因是**模型下架**，不是高峰期限流；08:57 时 `gpt-5.6-sol` 的 `OK` 是换代前的最后窗口。
- 实测：`gpt-6.2-sol` → `OK`；`gpt-6.2-astra` → 403 `insufficient_user_quota`，余额 `$0.896066` < 单次 `$1.476480`。随后余额降到 `$0.627084`，连 `gpt-6.2-sol` 的单次 `$0.666204` 也不够——额度耗尽，模型配置本身无误。403 响应同时是可用的余额读取通道（`user quota` / `need quota`）。
- 已把 4 个 agentrouter provider 的 `models` 同步为 6.2 系列，guard 的 smoke 模型改为 `gpt-6.2-sol`，新基线 `20261126-145129`，`verify` / `smoke` 全绿。
- 排查顺序：先 `/v1/models` 确认模型存在 → 换模型 → 换 key → 换 provider。pi 无持久 fallback 配置（`--models` 只控制 Ctrl+P 循环），靠规约与人工切换。

**已执行的修复（仅本次，可回滚）：**

- 当前配置备份：`~/.pi/agent/models.json.bak-no-capacity-20261126-084041`。
- 从 `models.json.bak-ua-fix-20261126-074407` 精准恢复 4 个 agentrouter provider 的 `baseUrl` / `apiKey` / `models`；其余 24 个 provider 与所有备份未改动。
- 实测 `agentrouter/gpt-6.1-sol` → `OK`。配置是持久化文件，下次重启不会复发。

## 实现记录（2026-11-26）

- 工具：`~/.pi/agent/.config-guard/config-guard.py`，四个子命令 `snapshot` / `verify` / `smoke` / `rollback`。apiKey 只存 SHA256 指纹，快照文件权限 600；支持 `PI_AGENT_ROOT` 指向临时目录做隔离测试。
- 修复时基线 `20261126-084924`：`models.json` sha256 `6663d848…`、`auth.json` `16f77e33…`、`net/routes.json` `c2466774…`。
- 模型换代后的当前基线 `20261126-145129`：`models.json` sha256 `b9f1ad41…`、`auth.json` 不变、`net/routes.json` 不变。
- 隔离验证（`PI_AGENT_ROOT=/tmp/guard-test/agent`）：用坏样本 `models.json.bak-no-capacity-20261126-084041` 替换后，`verify` 报出 10 处 DRIFT（4 个 provider 的 `baseUrl` / `maxTokens` + 主 `apiKey`），`rollback` 后 `verify` 恢复 OK。无关 provider / host 未改动。
- `smoke` 退出码：`OK=0` / `no_capacity` 上游容量 `WARN=2` / `insufficient_user_quota` 余额不足 `WARN=3` / `401|503|Error|ECONNREFUSED|timed out` 配置或网络故障 `FAIL=1`。模型换代后 smoke 改用 `gpt-6.2-sol`；刚切完时返回 `OK`，随后因余额耗尽返回 WARN(3)，两种都不是配置故障。
- 规约：`~/.pi/agent/AGENTS.md`（pi 会加载的全局配置规约），写清改前 snapshot、改后 verify + smoke、禁止 `cp -p` 覆盖、禁止把 `baseUrl` 静默切到 8791。
- 余额状态栏：`~/.pi/agent/extensions/agentrouter-balance.ts`，通过 `model_select` / `session_start` 事件触发一次读取，`ctx.ui.setStatus("agentrouter:balance", ...)` 显示。探测发 `gpt-6.2-sol` + `max_output_tokens=2e9` 的必失败请求，从 403 `user quota` 解析余额（全角 `＄`），预扣失败不扣费。必须用 `node:http` 而非全局 `fetch`，否则 undici 默认头会被判 `unauthorized client detected`。按 provider 显示 `LD` / `GH`；实测 `LD $0.63` / `GH $873.75`。
- 2026-11-26 15:05 清理：`agentrouter-2` / `agentrouter-3` 已从 `models.json`、`auth.json`、`agentrouter-keys.json` 移除（与主 key 共享 linuxdo_76965 额度池，无独立价值），只保留 `agentrouter` 与 `agentrouter-4`。备份后缀 `*.bak-cleanup-ar23-20261126-150454`。守卫 PROVIDERS 同步为 2 个，新基线 `20261126-150532`，`verify` 绿、`smoke` WARN(3)（主 key 余额不足，非配置问题）。
- 2026-11-26 15:07 按账号来源重命名：`agentrouter` → `agentrouter-LD`，`agentrouter-4` → `agentrouter-GH`，同步 `models.json` / `auth.json` / `agentrouter-keys.json` / guard PROVIDERS / smoke provider / 状态栏标签。备份后缀 `*.bak-rename-20261126-150721`。新基线 `20261126-150801`，`verify` 绿，`smoke` WARN(3)（LD 余额不足），`agentrouter-GH` 实测 `OK`。代价：旧会话记录的旧 provider id 恢复时需重选模型。
- 2026-11-26 15:36 AnyRouter 限流：Fabric 并发（默认 `agents.maxConcurrent=4`）跑任务时 `gpt-6.1-sol` 在 eastus2 报 `rate_limit_exceeded: exceeded token rate limit`，非 key 失效（单请求实测 OK）。已创建 `~/.pi/agent/fabric.json` 设 `agents.maxConcurrent=2` 降低触发概率；持续限流则等窗口、换 `agentrouter-GH/gpt-6.2-sol` 或减小请求。用户同时贴的 Fabric `Type errors; Object literal may only specify known properties` 是 fabric_exec 传了不存在字段的独立类型问题，与限流无关。
- 2026-11-26 15:29 新增 AnyRouter provider：provider id `anyrouter`，`https://anyrouter.top/v1`，`openai-responses`，模型 `gpt-6.1-sol`，由 `~/.pi/agent/extensions/anyrouter-provider.ts` 的 `pi.registerProvider()` 注册（pi 的 `models.json` 只能覆盖已注册 provider，单独写会报 `Unknown provider`）。key 在 `auth.json` 的 `anyrouter` 条目且必须带 `"type":"api_key"`。端点要求 `/v1/responses` + 数组 input + `prompt_cache_key`（pi 自动带），`/v1/chat/completions` 404。实测 `pi -p --provider anyrouter --model gpt-6.1-sol` → `OK`。新基线 `20261126-152859`。备份后缀 `*.bak-anyrouter-20261126-152242`。
- 2026-11-26 15:12 跨账号切换故障：在同一 Responses 会话里从 LD 切到 GH 会报 `400 The requested item was created under a different OpenAI resource`——旧 response id 属于 LD 的 resource，GH 无权访问。解法：pi 的 `/new` 清上下文（等价 `handleClearCommand`）后重选模型，或退出重开不带 `-c`/`-r`。已写入 AGENTS.md 作为强制操作顺序。
- 定时：`~/.config/systemd/user/config-guard.service` + `.timer`，每日 00:00 +08 运行 `verify`，输出 append 到 `.config-guard/alerts.log`；已 `enable --now`。检查只 verify 不改配置，避免覆盖用户有意改动。
- 限制：未做 pi 会话启动钩子（无现成 hook 约定，不臆造）；`no_capacity` 的上游窗口不在本工具修复范围，只能提示换 key/model 或等窗口恢复。

## Estrutura esperada / escopo mínimo

目标是把 pi 的关键配置从"改了才知道坏了"变成"变更前留基线、变更后冒烟、异常可精准回滚"。不修改 pi 本体、不修改任何子项目代码、不碰 wire/协议/配对。

- 受保护文件：`~/.pi/agent/models.json`、`~/.pi/agent/auth.json`、`~/.pi/agent/net/routes.json`。
- 受保护字段：`agentrouter*` 的 `baseUrl` / `apiKey` / `headers.User-Agent` / `models[].maxTokens`；`routes.json` 的 `hosts.agentrouter.org` 与 `hosts.ps.air-outer.com` 候选顺序。
- 单一工具 `~/.pi/agent/.config-guard/config-guard.py`，四个子命令：
  - `snapshot` — 生成基线（受保护字段 + SHA256 + 真实时间戳），存到 `.config-guard/baseline/`。
  - `verify` — 对比当前配置与基线，发现受保护字段变化则打印精确 diff 与时间戳，退出非零。
  - `smoke` — 用 `pi -p --no-extensions --no-session --provider agentrouter-LD --model gpt-6.2-sol "reply with OK only"` 做最小真实请求，断言输出为 `OK` 且不含 `no_capacity` / `401` / `503`。
  - `rollback <snapshot>` — 只恢复受保护字段，保留无关 provider / 无关 host 的改动。
- 告警落地：失败写 `.config-guard/alerts.log`，并在会话启动或 systemd user timer 检查时输出提示；**不自动回滚**（避免覆盖用户正在进行的有意改动），只给出明确的 rollback 命令。
- 规约写入 pi 会加载的 `~/.pi/agent/AGENTS.md`：改受保护字段前必须 `snapshot`，改后必须 `verify` + `smoke`。
- 明确禁止：用 `cp -p` / `rsync -a` 从旧备份覆盖当前配置；备份必须保留真实 mtime 并在文件名与内容里标明来源。

## Passos com critério de aceite

### 1. 固化好配置基线

在已修复的当前配置上运行 `snapshot`，记录三个受保护文件的 SHA256 与受保护字段指纹。验收：连续两次 snapshot 结果一致；基线文件权限只读；记录真实 mtime。

### 2. verify 能抓住本次事故的三类坏配置

以 `models.json.bak-no-capacity-20261126-084041` 作为坏样本，`verify` 必须报出：`baseUrl` 被改成 8791、主 `apiKey` 被换成 `sk-Tgc…`、`maxTokens` 变成 32768，并给出字段级 diff。验收：三类全部命中且无漏报；对无关 provider 的改动不告警。

### 3. smoke 作为变更后门禁

当前好配置上 `smoke` 通过；临时把 `baseUrl` 改回 8791 后 `smoke` 失败（`no_capacity`）。验收：两种结果可复现；测试后配置恢复；smoke 不产生会话文件、不加载扩展（`--no-session --no-extensions`）。

### 4. rollback 只动受保护字段

在临时副本上验证 `rollback <snapshot>`：2 个 agentrouter provider 回到基线，其余 26 个 provider 字节一致；`routes.json` 无关 host 不变。验收：diff 仅含受保护字段。

### 5. 定时/启动检查与告警

加入 systemd user timer（每日）与 pi 会话启动钩子调用 `verify` + `smoke`；失败写 `alerts.log` 并提示。验收：人为破坏一份临时配置后，下一次 check 产生告警条目；不自动改写用户配置。

### 6. 操作规约落地

把"改受保护字段前 snapshot、改后 verify + smoke、禁止 cp -p 覆盖"写入 `~/.pi/agent/AGENTS.md`。验收：文档存在；pi 会话启动时能加载到该文件。

## Definition of Done

- [x] 事故根因 CONFIRMED，主链路已修复并实测 `OK`，修复范围与备份路径已记录。
- [x] 好配置基线与 SHA256 清单建立，时间戳真实（`20261126-084924`；模型换代后更新为 `20261126-145129`）。
- [x] `verify` 检出本次三类坏配置并打印字段级 diff（隔离目录实测 10 处 DRIFT）。
- [x] `smoke` 区分 OK / 上游容量 WARN / 配置错误 FAIL；当前上游窗口实测 WARN=2，未误判为配置故障。
- [x] `rollback` 只恢复受保护字段，无关配置零改动（隔离目录实测）。
- [x] 定时检查与告警落地（systemd user timer 每日 `verify` → `alerts.log`）；会话启动钩子未做，非阻塞。
- [x] 操作规约写入 pi 会加载的 `~/.pi/agent/AGENTS.md`。

## Próximos planos

- 写入者源头仍为 UNKNOWN；若再次发生配置漂移，用 guard 的 diff 与 mtime 定位实际写入者，不靠猜测归因。
- Plan/83（agent 错误可见性）与 plan/73/74/76/77（quota 可见性/历史/工具/本地化）是独立线，本 plan 不替代、不取消。
- 备用 key 轮换与上游窗口不在本 plan 范围；`gpt-6-astra` 的 503 无渠道需单独调查。
- 本仓库根目录仍为 planning-only；实现不得在根目录直接改动子项目代码。
