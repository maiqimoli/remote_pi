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

## 真机验证（2026-12-15，OnePlus 6T `718b4b09` · Android 15 · 1.2.14+4061）

- **草稿持久化 CONFIRMED**：输入框填 `DRAFT125A` → `am force-stop` → `am start -W`（COLD 595ms）→ 进 CLiLde，EditText 仍为 `DRAFT125A`；跨多次进出房间/重启复测均保留。
- **切房首帧（只有辅助证据）**：`screenrecord --size 540x1170` 录 5 次 warm（已热房间 CLiLde）与 5 次 cold（首开 ZCode）切换，逐帧灰度差（`/tmp/swtile.py`，30×30 tile，`-fps_mode passthrough`）取全屏过渡时刻：warm 0.85/0.90/0.89/0.86s、cold 0.92/0.95/0.95/0.92/0.86s（mean 0.875 vs 0.92）→ 差值 ~45ms 落在方法噪声内（screenrecord 启动延迟 + adb 调用开销，绝对偏移 ±0.15s）。两侧都只出现**一次**全屏过渡、无 skeleton→内容二次切换 → 这一点 CONFIRMED；「warm 更快」无法证明。`ChatWindowCache` 无任何 debugPrint，logcat 也观察不到命中。
- **断网标离线 —— 判据修正**：plan 原文「真机断网看 24s 标离线」在真机上**看不到「离线」**。
  - `svc wifi disable` 真断网（`wlan0` 无 `inet`）后 **t+1s** AppBar pill 由 `在线` 变 **`重连中…`**，此后 153s 全程无 `离线`；`svc wifi enable` 后 **≤3s** 回 `在线`（无需重启/重连）。
  - 原因（`app/lib/ui/chat/chat_page.dart:194-205`）：`isReconnecting = resolved && state is ChatReady && state.isOffline` 优先于 `isOnline` 分支 → 断网杀掉 WS → `_onChannelLost` 使 ChatReady.isOffline=true → 显示 `重连中…`。`离线`（灰）只在「传输层仍 `StatusOnline` 但 `_liveRoomIds` 已不含该 room」时出现（`app/lib/data/transport/connection_manager.dart:1189 isRoomLive`）。
  - `8s×3≈24s 标离线` 属于**另一条路径**：`connection_manager.dart:1466` `_missedPings==3 → _markActiveRoomOffline()`。WS↔relay 保活是 RFC6455 Ping/Pong（`IOWebSocketChannel.pingInterval`），协议 Ping 是 **Pi-liveness** 探针，失败只把 active room 本地标离线、WS 与其它房间照常。断网时 WS 先死，永远走不到这条分支；空闲 25s×3≈75s 同理。
  - 结论：24s 标离线由单测 `app/test/ui/chat/plan125_warm_start_test.dart:119-128` 覆盖（`setFastProbe` 周期切换），**真机未直接观测**；真机要观测需 SIGSTOP 该房间的 Pi 进程（保住 WS、掐掉 Pong）——属对另一会话的干预，未执行。
  - 顺带证伪：`cmd connectivity airplane-mode enable` 在 OnePlus 6T（OxygenOS Android 15）**不会关 Wi-Fi**（`airplane_mode_on=1` 时 `wlan0` 仍有 `inet`、relay `ping` 仍通），不能用来做断网测试。

## Próximos

- plan/113 W4 Android Profile 实测（profile APK + 采集链路需重建）。
- 下次发版一并收 TEST 预设退役（8d6d0a1d），已随 1.2.14+4061 落地。
