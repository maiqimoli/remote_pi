# 85 — 交互终端可接管 mesh 名字（interactive takeover）

## Contexto

用户决策（2026-11-24）：无头 daemon 会话**默认不自动拉起**（已执行：`systemctl --user disable --now remote-pi-supervisord.service`，`daemons.json` 保留为手动清单，备份 `daemons.json.bak-20261124`）；**手动打开终端 pi 时应能进入/接管目标项目**，而不是吃 `#2` 消歧后缀。

现状机制：
- 名字按 (cwd, name) 注册（`src/session/broker.ts` `_identityForRegister`，对应 dist broker.js:295-321），撞名从 #2 递增。
- takeover 通路已存在：register 消息 `req.takeover === true` → `replaceAddress` 驱逐旧注册（broker.js:200,304-306；`mesh_node.ts` `opts.takeoverExisting`）。
- **只有 daemon 会话**能 takeover：`src/index.ts:4015` `takeoverExisting: process.env["REMOTE_PI_DAEMON"] === "1"`；交互终端硬编码 false → 只能拿 #2。方向反了。

## Estrutura esperada

- 只改 `pi-extension/`（remote-pi 包源码）：`src/index.ts` 注册处、`src/session/mesh_node.ts`/`broker.ts` 若需被驱逐方处理、config 读取处。
- 无新依赖、无 wire 协议破坏（takeover 字段已存在）；无头 daemon 侧行为不变。

## Passos com critério de aceite

1. **交互注册 takeover 开关**：新增配置读取（沿用现有 config 体系，如 `pi-remote.register_takeover`，default **false** 保持向后兼容），true 时交互注册带 `takeoverExisting:true`。env `REMOTE_PI_DAEMON=1` 行为不变（永远 true）。
2. **被驱逐方优雅退化**：daemon/旧会话被 takeover 驱逐后不得崩溃或静默失联——应重注册为 `<base>#2`（或按现有重连逻辑重试），保证 supervisor 托管会话仍可达。需测试覆盖：A 注册 → B takeover → A 被逐 → A 重连后名字为 #2，双向仍可 `agent_send`。
3. **测试**：TDD 先红后绿。fixture 覆盖：同 cwd 同名 A/B；B takeover=true 后 B 持原名、A 得 #2；无 takeover 时维持现状（#2 后缀）；跨 cwd 不互相影响。
4. **门**：`pnpm test`（全量）、typecheck/build、现有 lint 脚本（若有），全 rc0。
5. **兼容**：不改默认行为（不设新配置的老用户拿到的结果与现在一致）；dist 构建产物更新由项目脚本完成。

## DoD

- [x] 交互 takeover 配置落地 + 默认 false；daemon 路径行为不变。
- [x] 被驱逐方优雅重注册为 #2，有测试证明双向可达。
- [x] TDD 红绿证据 + 全量门 rc0。
- [x] 保留性：改动 = 预期文件集；继承的 dirty/staged/untracked 不动；无新依赖。
- [x] 正式报告 `.orchestration/results/85-interactive-takeover-fix.md` ≤8KB（3.8KB）。

## Status — CONCLUÍDO (2026-11-24, local)

Writer d0a47890（3 runs）交付，正式报告 85-interactive-takeover-fix.md（3.8KB）+ 父代独立验证：

- 实现（最小，broker.ts 零改动）：`local_config.ts` 新增 `register_takeover?: boolean`（仅 boolean，缺省 false）；`index.ts:4559` `takeoverExisting = REMOTE_PI_DAEMON===1 || effectiveRegisterTakeover(local)`；`peer.ts` `hasEverRegistered` 门控——takeover 仅随本进程首次成功注册发送，被驱逐后的 failover 重连落 `#2`，消除互踢乒乓。新测试 `src/session/takeover.test.ts`（4.7KB）。
- TDD：红 RC1（4 failed/17 passed，关键红 takeover.test.ts:96 无门控时互踢 9s 不收敛）→ 绿 21/21（5.7s）。
- 门（writer）：pnpm test 52 文件 1001 passed/3 skip rc0；typecheck/build/diff --check rc0。父代独立复跑聚焦 21/21（5.76s）。
- 保留性：5 个改动文件 SHA 全对报告；guard16（81 报告基线 2b944775）15/16 行不变，唯一变化行 = peer.ts（本任务合法编辑）；改动集 = 继承集 + local_config.ts/local_config.test.ts/takeover.test.ts；无新依赖，未 commit。
- 局限：真实多终端/多机在线接管未做 smoke；rename() 路径不经门控（现网不用于接管）；需用户显式 opt-in（pi-remote 配置 `register_takeover: true`，或 env REMOTE_PI_DIRECT_CONFIG 内联）；fixture 级验证，非生产认证。

## Próximos planos

- 86（可选）：`remote-pi daemon` CLI 进 PATH / 手动拉起单条目（`daemon add|start <cwd>`），配合本计划的「手动拉起」日常流。