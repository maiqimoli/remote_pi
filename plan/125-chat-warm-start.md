# Plan 125 — 会话首帧热缓存 + 模型预热 + 活跃短 ping + 草稿持久化

## Contexto

- 用户（m01273 / m01357）：Remote-pi 产品侧优化「会话 模型 稳定速度」，已同意四项：
  1. 切会话首帧：最近房间内存热缓存，先画上次窗口再对账。
  2. 进 chat 预热 listModels（现在只有点开 quick actions 才拉）。
  3. 死链感知：working/streaming 时短 ping，空闲回 25s（现在 25s × 3 miss ≈ 75s 才标离线）。
  4. 草稿按 (epk, room) 持久化，切房 / 杀进程不丢。
- 现状 CONFIRMED：ChatViewModel 构造即空 ChatReady，首帧等 Hive 开盒 + watchMessages 首推 + historyReady 门控。InputBar 草稿只在 TextEditingController，ChatPage 用 ValueKey((epk, room)) 切房重建即丢。ConnectionManager._startPing 固定 25s，头注释仍写 2 miss / 50s（实现是 3 miss → mark offline）。listModels 有 30s 缓存但无人进 chat 预热。

## Estrutura esperada

1. app/lib/data/repositories/chat_window_cache.dart — Service，LRU 容量 6，内存 only。
2. app/lib/data/local/draft_store.dart — Service，Hive box drafts。
3. ConnectionManager.setFastProbe — idle 25s / active 8s。
4. ChatViewModel 可选 named windowCache / drafts / actions。
5. InputBar initialDraft + onDraftChange。
6. DI 注入；现有 5 参构造不破。

## Passos com critério de aceite

1. RED：cache LRU / 空 put 删 / invalidate；draft save+peek+清空；VM warm seed；fastProbe 翻转。
2. 实现 1–6。
3. GREEN：聚焦测试全绿；flutter analyze 0 issue；全量 flutter test 不回归。

## DoD

- [x] 切回最近房间首帧有上次窗口、无 spinner（进程内；warm 命中即 `_historyReady=true`，bootstrap 不重新门控）
- [x] 杀进程 / 切房草稿还在；发送成功即清（InputBar clear → onDraftChange('') → Hive delete）
- [x] working 时探活 8s × 3 ≈ 24s 标离线；空闲仍 25s（`setFastProbe` 换周期即重启 periodic timer，保留 `_missedPings`）
- [x] 进 chat 后 listModels 已在飞 / 已缓存；离线静默失败（ActionFailure 后允许下次 online edge 重试）
- [x] 现有 ChatViewModel 5 参构造与 historyReady 门控测试不破

## Implementação（2026-12-14）

- `ChatWindowCache`：`Map<String, List<ChatMessage>>` LRU，容量 6；`put` 空列表删键；`invalidate` 用于 `clearActiveSession`。内存 only，冷启动仍走门控。
- `DraftStore`：Hive `drafts` 盒，key `<epk>:<room>`；save 空文本 delete、非空立即 put（不 debounce）；peek 同步读，盒未开返回 null。
- `ConnectionManager.setFastProbe({required bool fast})` + `fastProbeActive`；`_startPing` 记 `_pingPeer/_pingChannel` 并用 `_pingInterval` 作周期；`_cancelPing` 清引用。头注释更正为 3 miss。
- `ChatViewModel` 可选 named `windowCache/drafts/actions`；构造体先 peek warm 并 `emit(ChatReady(messages: warm, historyReady: true))`；`_onMessages` 写回缓存；`composerDraft`/`saveDraft`；`_prefetchModels()` 在 bootstrap 末尾与 online edge 各试一次；`_recompute` 钩 `setFastProbe(fast: isWorking)`；dispose relax。
- `InputBar`：`initialDraft`（默认 ''）在 initState 先填再挂 listener（不回写同一串）；`onDraftChange` 只在文本真变时调。
- DI：`addService<ChatWindowCache>` + `addService<DraftStore>`；ChatViewModel 注入三者。
- 测试：`chat_window_cache_test` 4 例、`draft_store_test` 2 例、`plan125_warm_start_test` 6 例。全量 `flutter test` 852 全绿（原 840 + 12）；`flutter analyze` 0 issue。

## Próximos

- 实机（平板 / 6T）切房与杀进程手感；真机断网看 24s 标离线。
- 下次发版 1.2.14+4061 一并收 TEST 预设退役（8d6d0a1d）。
