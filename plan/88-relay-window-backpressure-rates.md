# 88 — Relay firehose 10s 窗口接入背压事件与每秒速率

**Status:** concluído e aceito independentemente em 2026-11-25 — 树内门禁 rc0，TOTAL passed=130 failed=0 ignored=0，父级复核 sha/porcelain/关键行全过

## Contexto

plan84 加了有界队列 + 驱逐 + 写死线；plan86 在 /stats 暴露**累积**计数（queue_full_evictions / write_deadline_stalls，不随窗口重置）；plan87 加了实时水位 gauge。缺口：firehose 10s 窗口日志只统计 6 个帧型计数器（peer_online/presence/rooms 的 emitted/suppressed），普通帧转发与驱逐/死线事件**都不在其中** —— 纯驱逐风暴的窗口是静默的（total==0 → 不打日志）。逐事件 warn! 有，但缺聚合速率视图。

## 目标

把背压事件接进 10s 窗口：窗口内驱逐/死线计数（随 report 重置）纳入 quiet-window 判定与结构化日志行，并给出每秒速率；窗口时长单一来源（`FIREHOSE_WINDOW_SECS` 常量，main.rs 的 interval 共用）。/stats 保持不变（累积计数已覆盖）。

## Estrutura esperada

- `src/metrics.rs`：新增 `evictions_window` / `stalls_window`（AtomicU64）+ `pub const FIREHOSE_WINDOW_SECS: u64 = 10`；`inc_queue_full_eviction` / `inc_write_deadline_stall` 同时累加累积对与窗口对；`report_and_reset` 返回 `bool`（是否打日志），swap 窗口对并入 total 与 info! 行（evictions/stalls + *_per_sec）；`#[cfg(test)] backpressure_window()` getter。
- `src/main.rs`：reporter interval 时长改用 `relay::metrics::FIREHOSE_WINDOW_SECS`。

## Passos

1. RED：/tmp/plan88-scratch 先加 3 个单测（窗口计数与累积同步递增；report 重置窗口但不动累积；静默窗口返回 false、有驱逐返回 true），跑出真失败（E0599）。
2. GREEN：最小实现（字段 + 常量 + inc 接线 + report 改造 + main.rs 常量）。
3. 门禁：fmt / build --locked / clippy --locked --all-targets -D warnings / test --locked 全 rc0，TOTAL passed=130 failed=0 ignored=0（127 + 3 新）。
4. bundle（patch+SHA256SUMS）+ apply 脚本（预态守卫 = plan87 后态：5 M + 1 ??）+ shim 四分支（P/R/N1/N4）验证。
5. 树内套用（detached launcher + 仅跑 launch 的 worker）+ 父级独立复核（sha/porcelain/关键行/无残留进程）。
6. 关闭：plan/88 Status+DoD、.orchestration/results/88-*.md、证据 notebook。

## DoD

- [x] RED 真实：3 个新单测在实现前失败（E0599）
- [x] GREEN：四门禁 rc0，TOTAL passed=130 failed=0 ignored=0
- [x] 窗口语义：report 重置窗口对、保留累积对；quiet 判定纳入 evictions/stalls（返回 bool 可测）
- [x] bundle+apply 守卫/shim 四分支验证通过
- [x] 树内套用 rc0 + 父级独立复核全过
- [x] plan/88、result、notebook 关闭落盘

## Próximos planos

plan80 已列的 agent_send 发送方大消息背压（pi-extension 侧）。
