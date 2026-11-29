# 84 — Relay: 背压下限（有界队列 + 发送期限），慢接收端不再拖垮路由

**Status:** concluído e aceito independentemente em 2026-11-25 — gates in-tree rc0, TOTAL passed=122 failed=0 ignored=0

## Contexto

plan82 的 Relay 只读验证（`.orchestration/results/82-relay-validation.md`）源码确认了 P2，未修复：

- `relay/src/handlers/peer.rs:156` — 每连接出站队列 `mpsc::unbounded_channel::<Message>()`，无上限。
- `relay/src/peers/registry.rs:272` — 房间广播 `tx.send(msg.clone()).is_ok()` 对 `Vec<ConnEntry>`（registry.rs:55）逐连接克隆入队，慢连接会让队列无限增长。
- `relay/src/handlers/peer.rs:416-418` — 心跳臂 `sink.send(Message::Ping(..)).await` **无期限**；`peer.rs:176` 的 `select!` 循环里，任何一次对停滞 TCP sink 的 `send` 都可能长期挂起。
- 已有 fixture 只覆盖单条消息/drain，没有慢接收端压力用例。

**已定决策边界（不重开）**：Relay stateless、永不解密、无新 wire 字段、无持久化。背压策略是 Relay 内部传输关注点，不改协议面。

## Estrutura esperada

- 改动只落在 `relay/src/`（预期 `handlers/peer.rs`、`peers/registry.rs`、可能 `metrics`），新增测试文件 `relay/tests/` 或既有测试模块内。
- 无新依赖（tokio 已提供 `mpsc::channel`、`time::timeout`）。

## Passos com critério de aceite

1. **因果回归测试先行（RED）**：undrained receiver fixture —— 接收端 sink 从不读取，向该房间广播 N 条后：当前实现可复现「心跳臂被挂起 / 队列无界增长」；测试断言修复后期望的行为（见 2）。先跑失败，证明因果。
2. **修复（GREEN）**：
   - `unbounded_channel` → 有界 `mpsc::channel(N)`（N 取常量，建议 256，带注释说明依据：25s 心跳 × 合理消息率的上限余量）。
   - **过载策略 = 断开慢连接**：入队用 `try_send`；队列满即关闭该连接（对该 peer 发 clean close，清理 registry 注册）。理由：Relay 语义是转发而非缓冲，静默 drop-oldest 会丢密文包；健康接收端队列永远到不了 N，断开是诚实信号。
   - **发送期限**：对 sink 写入（含心跳 Ping 与 drain 臂）包 `time::timeout`（建议 10s）；超时视为对端死连接，走同一清理路径。
   - 队列满/超时路径必须与现有 registry 注销（`peer_offline` 广播等）一致，不留僵尸注册。
3. **全量门**：`cargo test`、`cargo fmt --check`、`cargo clippy -- -D warnings`、`cargo build --locked` 全过；不改 Cargo.toml 依赖集。
4. **保持面不变**：正常路径（drain 正常的 peer）行为与现状逐字节等价——不改变消息顺序、不加 wire 字段、不影响 auth/pairing。

## DoD

- [x] 因果测试：undrained-receiver fixture 修复前失败、修复后通过，断言心跳不被挂起 + 慢连接按策略被断开 + 同房间其他 peer 不受影响。
- [x] 有界队列 + try_send 满断开策略 + sink 写入 timeout 全部落地，常量有注释依据。
- [x] 全量门（test/fmt/clippy -D warnings/build --locked）在最终源码 rc0。
- [x] 保留性：改动文件清单 = 预期集合；无依赖/协议/鉴权变化；root planning-only 未被破坏。
- [x] 正式报告 `.orchestration/results/84-relay-backpressure-fix.md` ≤8KB：因果、策略选择理由、门 receipts、局限（无真实跨 LAN/WAN 慢客户端压测、非生产运维认证）。

## Próximos planos

- 85（可选）：Relay 指标——队列满/超时断开的 counters，供自托管运营观察。
- 真机/跨机 smoke 仍属端到端验证专项，不并入本计划。

## Observações

- Implementation dispatch：Cockpit/cmux 不可用时沿用已接受的 native fallback；单 writer、cwd `relay/`、formal report 路径如上。

### Status 2026-11-25 — 已验收关闭（此节保留为过程记录）

- 前因：6 个 writer 全部死在自行侦察阶段（超时 / 上游 503、流中断），`relay/` 零改动。改为「父代理在隔离副本 `/tmp/plan84-scratch/relay` 写好补丁 + 因果测试并跑通，worker 只做机械套用」。
- 设计相对计划建议值的两处修正（依据源码事实）：(1) 队列满**不删注册条目**——`unregister` 依赖条目移除来发 `room_ended`/`peer_offline`，故只把该连接的 sender 换成已关闭的，条目留给路由任务自己走正常注销；(2) 写超时**非固定 10s**——4MiB 单帧在慢链路一次写就要几十秒，改为 `10s + 帧大小 / 32KiB/s`。容量取 1024（计划写 256）：10s 内 ≤100 帧/秒的流不会先于写超时被误逐。
- 隔离副本证据：原始源码 + 新测试 = RED（1 passed / 2 failed，stalled 用例等不到 `room_ended`，对照组通过）；打补丁后 GREEN；`cargo fmt --check`、`build --locked`、`clippy --locked -- -D warnings` rc0；`cargo test` **122 passed / 0 failed**（基线 116 + 新增 6）。第二份 pristine 副本上整脚本演练同样结果。
- 冻结的套用包（`/tmp/plan84-scratch/`）：`apply-plan84.sh`、`patch/A-tests.patch`（仅测试→树内先红）、`patch/B-source.patch`（源码→转绿）、`patch/SHA256SUMS`（4 个最终文件）、`patch/BUNDLE.sha256`。涉及文件：`src/peers/registry.rs`、`src/handlers/peer.rs`、`tests/pi_forward_test.rs`、`tests/backpressure_test.rs`（新）。
- 树内套用只允许「跑脚本 + 把 `/tmp/plan84-scratch/intree/report.md` 原样拷到 `.orchestration/results/84-relay-backpressure-fix.md`」。
- 第 1 次套用（worker `dc24c943-819d-47ec-a0b4-1373e90e4f4d`）在第 1 步即停，**项目树零改动**（事后核对 `relay/` porcelain 0 行）。原因：`git apply` 在仓库子目录里运行时会静默跳过路径不以该子目录开头的补丁并返回 0；补丁路径当时写的是 `a/tests/...`，演练副本不是 git 仓库所以没暴露。修正：补丁路径改为仓库根相对（`a/relay/...`），脚本加「套用后文件必须存在」硬断言；在一个一次性 git 仓库里从 `relay/` 子目录重跑全流程，结果与隔离副本一致（RED 1/2 → GREEN → 四道门 rc0 → 122 passed，末态恰为 3 改 1 新）。
- 第 2 次套用 worker：`b97e9362-00df-4fbd-8a73-d0d7814024ac`（mission `ffc954c1-ff83-4136-8aa5-d93746ed1cb3`，cwd `relay/`，600s）。
- 已办：第 3 次套用（分离启动器 + 续跑模式）完整跑完，DONE；父代理独立核对全过：4 文件 SHA 对 SHA256SUMS 全 OK、四门 rc0、TOTAL 122/0/0、`git status` 恰好 3 M + 1 ??、暂存区空。详见 `.orchestration/results/84-relay-backpressure-fix.md`。d/untracked 不动），再勾 DoD。DoD 在此之前保持未勾。
