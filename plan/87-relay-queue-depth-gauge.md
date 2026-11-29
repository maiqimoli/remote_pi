# 87 — Relay：出站队列实时深度 gauge（queued_frames）

**Status:** concluído e aceito independentemente em 2026-11-25 — 树内门禁 rc0，TOTAL passed=127 failed=0 ignored=0，父级复核 sha/porcelain/关键行全过

## Contexto

plan84 给出站队列加了硬上限 + 逐条写 deadline，plan86 在 /stats 暴露了**事后**累计计数
（queue_full_evictions / write_deadline_stalls）。缺的是**实时水位**：驱逐发生前，操作员看不到
哪个连接正在积压。gauge 让压力可观测，而不是只有事故可追溯。

## 设计

- `FirehoseMetrics` 增 `queued_frames: AtomicU64`（gauge，非计数器）与
  `inc_queued()` / `dec_queued()` / `sub_queued(n)`（saturating）+ `queued_frames()` 读取。
- registry `enqueue` 成功 arm → `inc_queued`（metrics 参数 plan86 已传入，Full/Closed arm 不动——
  被拒帧从未入队）。
- peer.rs 出站 drain 循环（rx.recv()，~450 行）每收到一帧 → `dec_queued`；handle_peer 退出时
  `sub_queued(rx.len())` flush 残余（连接死亡时 rx 里还没 drain 的帧）。tokio 1.52 有
  `Receiver::len()`。
- /stats 增字段 `queued_frames: u64`，RELAY_STATS_TOKEN 门控不变。

不变式：gauge = Σ(已入队 − 已送达 − 已 flush)。evict 后 sender 换成 closed，残余帧仍走 recv 递减，
任务结束 flush 归零；连接 unregister 后其残余随 rx 生命周期被 flush。

## Passos

1. RED：revert stats/registry/peer 到 plan86 后状态，保留 metrics gauge 方法 + metrics 单测 +
   集成测试（引用 Stats.queued_frames → 编译失败 = RED 证据）。
2. GREEN：实现 4 文件改动；单测覆盖 inc/dec/sub 饱和语义 + registry 入队计数；集成测试：健康
   peer 收完 100 帧后轮询 /stats queued_frames 回到 0（≤5s），基线 0 断言。
3. 门禁：fmt / build --locked / clippy -D warnings / cargo test --locked，TOTAL passed=127 failed=0。
4. bundle + apply 脚本（沿用 plan86 模板：pre-state 守卫 = plan86 后状态，sha 校验，resume 幂等）。
5. 树内套用（detached launcher + worker），父级独立复核（sha/porcelain/关键行）。

## DoD

- [x] metrics 单测：inc/dec/sub 饱和 + getter
- [x] registry 单测：enqueue 成功 → gauge 递增；evict 路径不误计
- [x] 集成：/stats.queued_frames 存在，健康消费后归 0
- [x] 门禁全绿，TOTAL passed=127 failed=0 ignored=0
- [x] 父级复核 + plan 关闭 + result/notebook 写入

## Limites

仅 Linux 本地门禁；gauge 是进程内近似（recv 与 flush 间窗口），不做跨进程/跨重启保证。
无新依赖；协议/鉴权/ACK 语义不动。
