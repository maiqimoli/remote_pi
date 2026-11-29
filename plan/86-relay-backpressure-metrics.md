# 86 — Relay: 背压可观测性 counters（/stats 暴露队列满踢人与写期限停滞）

**Status:** concluído e aceito independentemente em 2026-11-25 — 树内门禁 rc0，TOTAL passed=125 failed=0 ignored=0，父级复核 sha/porcelain/关键行全过

## Contexto

plan84 给 relay 加了背压下限（队列满踢慢连接 + socket 写期限），但运营只能靠 grep 日志观察。`FirehoseMetrics` 已是贯穿 registry 与 ws_handler 的单一 `Arc`（main.rs:43 一处创建、两处 clone），`/stats` 端点已存在且有 token 门（RELAY_STATS_TOKEN，未配置返回 404）。缺的只是：两个背压事件没有计数器、/stats 不暴露。

## Estrutura esperada

- `src/metrics.rs`：FirehoseMetrics 增加累计计数器 `queue_full_evictions`、`write_deadline_stalls`（AtomicU64），新增 `inc_*` 与 `backpressure_snapshot() -> (u64, u64)`。**语义决定**：这两个是累计值，`report_and_reset()` 不清零（firehose 6 计数器保持 10s 窗口语义不变）——运营要的是自启动以来的总量，单事件日志已由现有 warn! 提供。
- `src/peers/registry.rs`：自由函数 `enqueue` 增加参数 `metrics: &FirehoseMetrics`，`TrySendError::Full` 分支递增 queue_full_evictions（warn! 旁）；3 个调用点（forward_to_room / forward_to_all_rooms_of / forward_to_peer）传 `&self.metrics`。
- `src/handlers/peer.rs`：`send_within_deadline` 增加参数 `metrics: &FirehoseMetrics`，deadline 到期分支递增 write_deadline_stalls；7 个调用点统一传 `&state.metrics`（其中 114 行在 metrics 局部 clone 之前，用 state 直接传）。
- `src/handlers/stats.rs`：`Stats` 增加 `queue_full_evictions: u64`、`write_deadline_stalls: u64`，get_stats 从 `state.metrics.backpressure_snapshot()` 填充。鉴权面不变。
- `tests/backpressure_test.rs`：新增集成测试 `stats_exposes_backpressure_counters`——置 RELAY_STATS_TOKEN → GET /stats 断言两字段为 u64（修复前此断言失败 = RED）→ 跑既有洪水停滞场景（复用 FLOOD_FRAMES/FLOOD_CT_BYTES/REAP_WITHIN）→ 断言两计数器增量各 ≥1。
- 新单元测试：metrics.rs（累计语义：inc 后 snapshot 反映，report_and_reset 不清零）；registry.rs（真实 enqueue 满路径 → queue_full_evictions == 1）。
- 不改：协议、鉴权、依赖、Cargo.lock（reqwest 已在 [dependencies]，测试可直接用）。

## Passos com critério de aceite

1. 隔离副本（/tmp/plan86-scratch，基于当前含 plan84 未提交改动的树）先写测试 → `cargo test --test backpressure_test` 必须打印 `test result: FAILED. 3 passed; 1 failed;`（RED，字段不存在）。
2. 同副本补源码 → 全量 `cargo test` 通过且总数恰为 125（122 + 3 新测试），`cargo fmt -- --check` / `cargo clippy --locked -- -D warnings` rc0（GREEN）。
3. 冻结补丁包：A-tests.patch（仅测试文件 diff）、B-source.patch（4 个源文件 diff）、SHA256SUMS（5 文件 B 后内容 sha）、A-RESULT.sha256（A 应用后测试文件 sha，供续跑校验）。
4. 树内套用（分离启动器 + `RESUME_A` 续跑模式，worker 只点火不等待；干净守卫 = porcelain 恰为 plan84 的 4 行状态）：RED 形状 → B → sha -c → 四门 → DONE。
5. 父代理独立核对：5 文件 SHA 对清单、门 rc0、TOTAL 125、porcelain 恰为 4+1 行（plan84 的 4 行 + 本计划改的 4 文件中与 plan84 重叠者按内容计）、无暂存、Cargo.lock 不变。

## DoD

- [x] 因果测试：集成测试在源码未动时因 /stats 缺字段而失败（RED 形状 3 passed; 1 failed），补源码后全绿；洪水停滞场景实测两计数器增量各 ≥1。
- [x] 计数器落地：enqueue Full 分支与 deadline 到期分支各递增累计计数器，/stats 暴露两字段；累计语义（report_and_reset 不清零）有注释依据并有单元测试钉住。
- [x] 全量门（test/fmt/clippy -D warnings/build --locked）在最终源码 rc0，总数恰 125。
- [x] 保留性：改动文件清单 = 预期 5 文件；无依赖/协议/鉴权变化；plan84 未提交改动原样保留；root planning-only 未破坏。
- [x] 正式报告 `.orchestration/results/86-relay-backpressure-metrics.md` ≤8KB：设计决定（累计 vs 窗口）、因果证据、门 receipt、局限。

## Próximos planos

- 可选：把 counters 接进 10s firehose 汇总行（delta 语义）或 /metrics Prometheus 面（需新依赖，暂不做）。

## Observações

- 实现沿用已接受的 native fallback：单 writer、cwd `relay/`、分离启动器（worker shell 调用 ~60s 上限的既知问题）、父代理只做独立核对。
- /stats 鉴权不变：token 来自 RELAY_STATS_TOKEN，未配置时 404（功能关闭），配置错误 401。集成测试在进程内 set_var（edition 2024 unsafe block，仅测试使用）。
- 114 行调用点在 metrics 局部 clone 之前——统一传 `&state.metrics` 消除作用域差异。
