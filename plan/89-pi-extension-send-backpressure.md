# 89 — pi-extension agent_send 发送侧背压（有界出站写）

**Status:** concluído e aceito independentemente em 2026-11-25 — verdict **accepted-with-limits** (`.orchestration/results/89-pi-extension-send-backpressure.md`), 20 novos testes causais (RED→GREEN), gates in-tree rc0 (vitest 1021+3skip/1024 em 53 arquivos, tsc, typecheck dedicado do teste, build), bundle SHA 7/7, porcelain canônico INITIAL19/RESUME20, 134 originais não-tocados byte-iguais (fingerprint `99281530ab94…`), N1 sandbox negativo verificado independentemente (`/tmp/plan89-scratch/n1-independent-review.md`). Limites: ambiente local Linux/Node26, cap+um frame (não é limite de body/memória do processo), broker outbound fora do escopo, `timeout` = entrega desconhecida sem retry automático.

## Contexto

plan80 保证了本地 broker ACK 延迟（P95 ≈0.26ms），但没有约束**发送方出站缓冲**。`Peer._writeEnvelope`
（src/session/peer.ts:554-559）对 socket 裸 `write(serialize(env))`：接收端（broker/Relay 慢链路）停滞时，
Node userland 缓冲无界增长 —— 与 plan84 修复前的 Relay firehose 同型问题，在 pi-extension 侧的镜像。
大 body（agent_send 大文本/文件片段）放大风险。

## 范围冻结（防蔓延）

- **改**：`peer.ts` 的 `_writeEnvelope` + 常量 + 标签化错误类。仅此。
- **不改**：tools.ts（既有 catch 已把 rejection 映射为诚实状态）、broker.ts 任何 write 点（broker 本地
  unix socket；其独立背压风险留待下一计划，plan84 并未覆盖本地 broker 出站缓冲）、envelope/wire/ACK 契约（不加新 ACK 状态）。无新依赖。

## 设计

- `OUTBOUND_BUFFER_CAP_BYTES = 4 MiB`：写前 `sock.writableLength > cap` → 立即拒绝 `MeshBackpressureError`
  （fail fast，什么都不写）。此限制仅针对已缓冲字节，不是单帧/body 大小上限。
- `OUTBOUND_DRAIN_TIMEOUT_MS = 10 s`（对齐 Relay plan84 的 WRITE_STALL_TIMEOUT）：`write()` 返回 false →
  等 `'drain'`，与 `'error'`/`'close'` 竞速，超时拒绝 `MeshBackpressureError`。
- `MeshBackpressureError extends Error`（instanceof 可辨）。rejection 语义：`sendWithAck` 既有
  `.catch` → `{status:'timeout'}`（delivery unknown，诚实）；broadcast 既有 try/catch →
  `{status:'timeout', error}`。上层零改动。
- 每 socket 最多一个 drain 等待；已在等待时的新发送立即拒绝，既不追加写入，也不新增监听器/计时器/应用层队列。drain/error/close/timeout 结束均清理，状态按 socket 身份隔离，不能影响后继连接。
- 不变量：本路径的 socket userland 缓冲 ≤ cap + 单帧大小，且最多一组等待资源；不是整进程内存或单帧大小的硬上限。既有 ACK 5s 超时仍表示 delivery unknown；drain 10s 等待无自动重发。
- 2026-11-25 复核证据：初版每个 false write 都创建一组监听器/计时器，五个通过的 fake-socket 用例未覆盖并发资源增长。先对初版跑真实 RED，再补最小 per-socket admission guard。

## Passos（critério de aceite）

1. RED：新增 `src/session/peer_backpressure.test.ts` —— 5 测试：cap 违规 fail-fast 抛
   MeshBackpressureError 且未写任何字节；write 返回 true 立即 resolve；write false + drain 事件 →
   resolve；write false 无 drain（fake timers 10s）→ MeshBackpressureError；cap 违规下
   sendWithAck → `{status:'timeout'}` 不挂起。真实树跑不动实现（vitest run 定向文件红）。
2. GREEN：peer.ts 锚点编辑（常量入 :48-52 块、错误类、_writeEnvelope 重写）；定向测试绿。
3. 原始 5 个用例外，新增并发拒绝、drain/error/close/timeout 清理、旧 socket 作用域、真实暂停读取 socket 的本地回归。scratch 全量 `vitest run` + `tsc --noEmit` rc0，新增测试文件单独类型检查；实际数量据日志记录，不锁死为 +5。
4. bundle（pi-extension 相对路径 diff + SHA256SUMS）+ apply 脚本（pre-state 守卫 = 当前继承脏树
   的确切 porcelain；sha 幂等续跑；patch --batch -N --fuzz=0；门禁 vitest full + tsc --noEmit）。
5. shim 4 分支验证（P/R/N1/N4，假 vitest/tsc）。沙盒 = git archive HEAD pi-extension + 工作树叠加。
6. 单一 Extension worker 在子项目 cwd 内执行有界树内套用和门禁；父级独立 reviewer 只读核对正确性、sha/porcelain/关键行/进程。使用 subagent 的 `task` + `cwd`，不是无效的 `prompt` 字段。
7. 关闭：本文件 Status+DoD、result 文件、notebook 证据。

## DoD

- [x] RED 真实（定向测试在实现前失败，失败信息指向缺失的 cap/drain 逻辑）
- [x] GREEN 全绿：vitest 全量 + tsc --noEmit rc0，新测试类型检查 rc0，测试数量和新增量有原始凭证
- [x] 树内 apply 门禁全 rc0，porcelain 与预期完全一致，父级复核通过
- [x] wire/ACK/tools.ts/broker.ts 零改动（diff 仅 peer.ts + 新测试文件）
- [x] result + notebook 落盘，限制明示（本地门禁、无真实慢链路设备验证）

## Próximos planos

- broker 侧出站写背压（若 Relay 侧经验证明需要）；agent_send 大 body 分块/上限（产品面，另行讨论）。
