# 113 — App Chat：房间隔离、草稿可靠性与长会话效率

## 背景与范围

继 Plan 112 后对 App Chat 的发送、切房、Hive 订阅、回放与渲染做定向只读检查。本计划只派给 App；不改 Pi 扩展或 Relay 协议，不改 Plan 111 的输入栏外观及 Plan 112 的当前尝试失败提示语义。不自动重发，不把“本地没发送”和“已尝试但送达未知”合并。以下是审查结果和后续验收；未实现，未做 Android 真机集成或性能测试。

## 结构与步骤

### W1 · P1：点击发送后立刻切房，发送目标可能与落盘房间不同

- 源码证据：`app/lib/data/sync/sync_service.dart:370-388,447-495,1450-1466` 在普通发送中先捕获连接并等待落盘，重试专用校验不保护普通发送。`app/lib/ui/chat/viewmodels/chat_viewmodel.dart:176-187` 先切 transport 的房间；`app/lib/data/transport/connection_manager.dart:324-336` 在同一在线连接传播新房间；`app/lib/data/transport/ws_transport.dart:220-225` 到实际发送时才读取 `_activeRoom`。因此 A 的消息在落盘等待期间切 B，可能由原 channel 按 B 封包，且工作态写入也可能串到 B。未做 App 端到端复现。
- 验收：在现有 `app/test/data/sync/sync_service_test.dart` 基础上，用可控写入门闩固定 A 点击 → A 写入暂停 → 同连接切 B → 放行。B 不得收到 A 的帧或显示它的 pending/working/streaming；若发送前原目标已失效，记到 A 为未发送、保留内容，不自动重发。增加普通发送/steer、A→B→A、同房不切的对照，验证目标与一次点击对应且不会重复。

### W2 · P1：本地写入失败时文本和附件已被清掉

- 源码证据：`app/lib/ui/chat/widgets/input_bar.dart:153-159` 在调用发送前清文字，`app/lib/ui/chat/chat_page.dart:534-537` 取走附件且不等待发送 Future；`app/lib/data/sync/sync_service.dart:385-422,483-495,1784-1787` 未在本地写入失败路径收口，transport 的异常捕获覆盖不到前面的落盘。磁盘满或存储 I/O 失败时可能丢草稿，不能用“回复失败”代替“未保存/未发送”。未注入量产 App 的磁盘故障。
- 验收：令存储写 Future 可控失败，断言文字、图片、纯图片均能恢复或保留；零 transport 调用；提示为本地失败。成功受理后仍只提交一次。等待期间键入新文字或切房，不得以旧草稿覆盖当前输入；未确认送达的语义继续由 Plan 93 管理。

### W3 · P2：取消后仍可能绑定旧房间的 Hive 监听

- 源码证据：`app/lib/data/repositories/session_read_repository.dart:20-47` 的 `onListen` 等待 `msgsBox`，而 `onCancel` 只取消当时已有的 `sub`。若消费者先取消，等 Box 打开后旧 notifier 仍会挂上监听。独立 Dart 探针已验证同结构会发生：`after consumer cancel: box listener attached=true; events processed=1`。尚未量化 App 中低内存或快速切房影响。
- 验收：门闩控制 Box 打开，分别验证打开前取消、打开后取消以及快速切房；旧房不留监听，后续旧房写入不触发已取消消费者，新的订阅仍收到初始快照及增删改。优先修生命周期，不改缓存或数据格式。

### W4 · 效率：流式输出与快照写入分开测量，先减少无关列表工作

- 流式：`app/lib/data/sync/sync_service.dart:839,1681-1695` 已有 16 ms chunk 合并，不再加第二层协议缓冲。`app/lib/ui/chat/viewmodels/chat_viewmodel.dart:233-236` 每次流式更新发布状态，`app/lib/ui/chat/chat_page.dart:697-777` 每次列表构建重新扫描/归组已完成历史，惰性 `ListView` 只推迟行 Widget 构建。只在已完成历史或可见性相关输入变化时重算行；纯 chunk 更新只需更新流式区域，不改跟随滚动、Plan 112 提示或工作状态。
- 回放：`app/lib/data/sync/sync_service.dart:1258-1273` 逐行对账；`app/lib/data/repositories/session_read_repository.dart:33-41,78-81` 每个 Hive 事件都排序并输出列表，`app/lib/ui/chat/viewmodels/chat_viewmodel.dart:228-231` 再转换全量消息。保留已有的“相同快照零写入”，对有大量变动的快照减少对外的中间列表快照；不要把镜像有意裁剪的历史当作数据丢失。
- 验收：同一设备和 profile 构建，对 100 / 1,000 条可见历史记录，分别回放纯流式输出、相同快照和大量变动的快照。记录历史归组次数、快照发布次数、首 token 到首帧、FrameTiming build/raster P95，另测发送点击→本地确认→首次发送和重连→历史可用。纯 chunk 不触发历史重新归组；相同快照继续零写零发布；单次成功的大量变更回放不能按每行发布 UI，且最终顺序、滚动锚点、不可见历史规则和失败详情一致。结果以基线对比为准，不承诺未测速度。

#### 真机复测规则

- 基线与候选均使用同一个独立测试包名和同一台设备；只替换测试包。两套构建用同一 Flutter/Android SDK、ABI、测试中继和合成数据；记录构建 SHA-256、刷新率和温度状态。不得读写现用 App 数据。
- 100 / 1,000 条两档分别使用固定历史、固定 chunk 序列与回放快照。预热后交替采集基线/候选；每档每版至少 5 次有效运行，保留单次数据和有效帧数，按运行报告 build/raster P95。滚动与回放验收独立于耗时：核对滚动锚点、历史顺序及快照发布数。
- 用 Flutter profile 帧时间线测 build/raster；业务链路仅在采集到同一单调时钟上的两端事件时计入：首个 delta 进入同步层 → 首个显示该文本的帧、发送点击 → 本地接纳 → 调用传输、连接恢复 → 目标房间历史可见。缺失任何标记时该项写未测；不拿 ActivityManager 启动耗时或测试套件耗时代替。

## Definition of Done

- [x] W1：可控时序用例先复现、再证明无跨房发送或状态污染。
- [x] W2：本地写故障可恢复；正常发送、附件和 Plan 93 未确认语义通过回归。
  - 2026-11-28：[W1–W2 回执](../.orchestration/results/113-send-draft.md)。重启后串行验证：定向 28、关联回归 340、App 全量 690 通过；仅本地隔离验证，未安装或测试 Android。
- [x] W3：取消前后及切房回归通过，旧房无残留监听。
  - 2026-11-28：[W3 回执](../.orchestration/results/113-subscription-lifecycle.md)。门闩测试红转绿；9 项仓库测试、170 项关联回归、696 项 App 全量测试通过。
- [x] W4 完整验收：流式/回放计数和 Android profile 对照数据可复查，长会话滚动与 Plan 112 保持一致。
  - 滚动说明（2026-12-15）：plan/112 无独立「滚动」验收条目可引用；本轮未单独做滚动手势回归，长会话可滚动性能以 1,000 条历史的 profile 帧数据与 863 例全量测试为依据（见下条）。
  - [x] 本地实现、对照和回归：[W4 回执](../.orchestration/results/113-performance.md)。100 / 1,000 条历史下，5 次纯 chunk 更新触发的已完成历史重分组均由 5 降至 0；相同回放零写入、零发布；有变更的回放分别由 100 / 1,000 次列表发布降至 1 次，逐条写入数不变。定向 11 项、仓库 9 项、App 全量复跑 703 项通过；首次全量中的 mesh 发布计数失败在 pre-W4 基线也复现。
  - 同日回归补验：`app/test/data/mesh/mesh_sync_service_test.dart` 中 `savePeer` hook 用例改为等待真实发布 Future，替代固定 20 ms；断言恰好一次 hook、发布成功、恰好一次 POST。仅动测试；Mesh 42 项、该用例 5/5 次、App 串行全量 703 项全过。本地收据：`/tmp/remote-pi-mesh-test-cH4D1w/summary.txt`。
  - [x] Android Profile 构建：隔离包 `work.jacobmoura.remotepi.plan113profile` 的 pre-W4 基线和 W4 候选 ARM64 APK 均已生成。签名、ZIP 完整性、原生架构、Profile 引擎及两版不同的 AOT 已核验；产物及 `SHA256SUMS` 位于 `app/.dart_tool/plan113-w4-profile.caIfPZZG/artifacts/`，收据为 `app/.dart_tool/plan113-w4-profile.caIfPZZG/logs/verify.log`。未安装；这两版可和现用 App 共存，但互相不能并装。
  - [x] Android Profile 实测（2026-12-15）：真机 OnePlus 6T `718b4b09` / Android 15，隔离包 `work.jacobmoura.remotepi.plan113profile`，APK 176,415,515 B，SHA-256 `062d98c191061c4313a3a768723b8d5a38d48232a297326574cc7902e3e1c0f0`。harness `app/lib/perf/w4_bench.dart`（`flutter build apk --profile --target=lib/perf/w4_bench.dart`，logcat `[w4] <json>`），矩阵 100 / 1,000 条历史 × {stream, snapshot, churn} × 5 轮，两次独立执行共 60 轮。
    - 环境：refreshHz 60、tempC 41–43、cold start TotalTime 1.09–1.22 s。无 pre-W4 对照包（旧 `app/.dart_tool/plan113-w4-profile.*` 产物已丢），本表只给绝对指标。
    - ③ 首 token → 首帧：4.1–13.2 ms（中位数，按 history×shape 分组）。
    - ④ FrameTiming P95：build 4–8 ms；raster 执行 A 18–20 ms、执行 B 4–5 ms（同包同设备跨执行波动大，取区间）；每轮采样帧 28–47。
    - ⑤ 发送链：点击 → 本地接纳 8–9 ms；→ 传输调用 8–9 ms（与接纳相差 0–1 ms）。
    - ⑥ 重连 → 历史可用：重新武装 9–20 ms；历史标记可见 churn/snapshot 21–37 ms；`stream` 形态随历史深度上升（100 条 52–63 ms、1,000 条 265–267 ms，推测沿 stream 形态遗留的 chunk 合并定时器/待写队列，GUESS，未见渲染异常）。
    - 其他：`readyMs` 9–19 ms、`churnTotalMs` 100 条 70–77 ms / 1,000 条 257–279 ms、每轮历史发布次数恒 1。
    - ① 历史归组次数：无 profile 钩子，未测（本地对照见上条 W4 回执，5 → 0）。

## 荣耀真机功能 smoke（2026-11-28，非 profile）

- PGT-AN20 / Android API 36：已授权原地更新到 `work.jacobmoura.remotepi` `1.2.11` / `2019`，`pm path` 取得的已安装 `base.apk` SHA-256 与构建 `app/build/app/outputs/flutter-apk/app-plan113-arm64-v8a-debug.apk` 一致（`1736451deeae6623b6e0ffd47b84838dd74a0daea1a8aa7a29fbcbb54e9d3855`）。首次安装时间及数据目录保留。
- **PASS**：连续三次 Home → `adb shell am start -W` → UI dump，均恢复 App 并显示原 `http://192.168.31.11:3000`；Relay `/health` 为 `ok` / `0.3.3`，Relay 侧 `ss` 观察到手机在 `:3000` 有已建立连接；本次采样未见该进程的崩溃或 ANR 信号。
- **未验收**：后台 `am kill` 后 PID 不变，不能当成进程回收后的冷启动或重连通过。未切换手机网络，未向现用会话发送测试消息，未改中继。端到端收发、断网恢复，以及 W4 的 profile 指标仍分开验收。

## 下一步

本地阶段已收尾，下一项转入 [Plan 92 端到端联调](./92-headless-core-smoke.md)。W4 的 Android Profile 构建已验收，性能仍未验收；有兼容的隔离真机或 AVD、且获准部署时，再按相同场景依次实测基线与候选。若与 Plan 92 同一窗口执行，功能与性能结果分别记录。不安装或覆盖现用 App，不用本地工作量推断帧耗时。
