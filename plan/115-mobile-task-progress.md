# Plan 115 — 移动端后台任务进度

## 背景与范围

桌面上的 `async subagent · background` 在主会话空闲后仍可运行。App 的会话状态点和工具调用的返回结果都不能代表后台任务进度。本计划只做聊天内的后台任务行：`app/lib/ui/chat/chat_page.dart` 与 `app/lib/ui/home/widgets/session_tile.dart` 中现有会话点的位置、样式、提示和判定原样保留。不改 Relay、全局 Pi 配置或现用手机数据；隔离开发阶段不碰真机安装，真机覆盖按下方验收顺序进行。首版只呈现状态，不新增暂停、恢复、重试等控制。

## 展示规则

| 状态 | 收起的状态位 | 判定 |
| --- | --- | --- |
| 待执行 | 静止空心圆 `○` | 后台明确已排队；没有数据不算排队 |
| 运行中 | 只放一个循环变帧的 `⠦`，不加可见状态字、阶段点、计数或百分比 | 当前有效连接内，后台最新状态确认正在执行 |
| 已暂停 | 琥珀色静止 `⠸` | 后台明确支持并报告暂停；等待、无输出和断线都不算暂停 |
| 已完成 | 绿色静止带勾圆点 | 后台确认整个任务成功，不用 `⠏` 代替勾，也不把工具返回或进程退出当成成功 |
| 失败 | 红色静止 `×` 加简短原因，如「构建失败」；原因未知则显示「任务失败」 | 后台确认失败；只映射安全、可本地化的错误类型，不转发原始错误 |
| 已取消 | 静止取消符号，读屏和详情标「已取消」 | 后台确认取消，不与失败或暂停合并 |
| 断线／恢复中，结果未确认 | 灰色静止断链图标；详情显示最后一次已知状态 | 只覆盖尚未确定终态的旧记录，直到收到有效的新快照；保留已确认的成功、失败和取消 |

- 动画只表达运行，不表达比例或剩余时间。点阵选用与静止 `⠸` 不同的减弱动效帧；开了「减少动态效果」时不启动动画，读屏仍可读出「运行中」。用图形、动效和读屏标签区分，不依赖颜色；动画帧本身不触发读屏播报。
- 收起态保留任务名与固定宽度状态位，状态切换不推挤布局；其余信息点开看。只有后台给出真实有序阶段才绘制 `●` 已通过、`◉` 当前、`○` 待执行；失败阶段用 `×` 加文字。没有阶段就不画假阶段，不把同一流程里的并行任务强行排成一条进度。
- 明暗主题用现有主题色，保证图形可辨；验证大字、窄屏、颜色不易辨认和读屏操作。没有后台任务时，不出现占位行。

## 预期结构与数据规则

`pi-subagents` 公开状态 API → Pi Extension 会话级快照 → 现有加密连接 → App 当前房间的任务列表 → 状态图标。复用现有消息与连接机制；不另建 daemon、任务系统、数据库或日志转发。

- **单一事实来源。** 公开生命周期事件只用于触发重读，不直接映射结果。连上、切会话和重连时取一次完整快照；并发通知合并，语义没变化就不发。已确认有公开通知和 `status` 接口；具体暂停/阶段/终态字段以实际能力探测和样本验证为准，未证实的能力不展示。
- **最小、有界投影。** 只带会话/任务稳定标识、真实状态、可选安全标签及阶段；不带命令、路径、提示词、日志或凭据。活动任务优先，历史只留提供方返回的有界终态；没有持久历史就不作持久保留承诺。
- **按会话与连接隔离。** 复用可信连接的 peer／会话标识，按任务 ID 合并；切房或重连后不接收旧连接/旧会话的迟到结果，同一连接内不回退到更旧快照。列表缺项、暂时读不到数据或旧 Extension 不发数据，不代表任务成功、失败或取消。无提供方时保持原有聊天体验，不显示伪任务行。
- **动画不触发数据刷新。** 网络更新是事件驱动；只有状态位逐帧重绘，不刷新任务列表、会话列表或消息历史。非当前页面、不可见的行和 App 去后台时停止动画；回来按当前有效数据恢复。不预先引入共享定时器，只有实测发现多行开销才进一步合并。

## 实施顺序和验收

1. **Extension：先定契约。** 收集公开 API 的排队、运行、阶段推进及终态样本，确定可投影字段；用真实结构样本制作共享夹具。测试两会话隔离、突发通知合并、无变化不发包、慢请求期间切房、重连、提供方缺失。暂停与取消单独验证；提供方不支持就不宣称覆盖。验收：普通工具结束不终止运行图标，进程退出但结果未确认不显示完成；新 Extension 搭配旧 App 不影响聊天。
2. **App：状态归并与渲染分开。** 先测快照解析、去重、过期隔离和断线，再接独立任务行组件。Widget 覆盖各状态、阶段展开、减少动态效果、读屏、窄屏大字和图标仅在运行时变帧。旧 Extension 搭配新 App 不出现空卡、不影响聊天；首页会话点和聊天室会话点照旧。
3. **跨端：按用户场景验收。** 隔离会话实际跑成功与失败任务；主会话空闲后任务仍在转；检测到断线后立即静止，重连后只以新快照恢复，任务若在断线期间完结则直接进入终态。再做切房、两个任务同时跑、快照乱序与重复、已完成后断线，以及后台→前台。对照复查没有串会话、重复行、假成功或旧数据覆盖。
4. **性能：同一环境做前后对照。** 固定消息历史并比较无任务、单任务和多任务运行时的状态投影次数、消息列表 rebuild 和 Flutter build/raster P95；测试静态快照不发送，动画帧不 build 消息列表，退后台无动画 tick。真机帧指标另记设备、构建、场景与实际数据，不用 Widget 测试冒充真机。
5. **最新授权：真机覆盖验证。** 用户已授权回归、跨端联调和安装新版。App 回归与隔离传输预检通过后，同一冻结源码构建两个独立命名的 arm64 APK：隔离包用独立 application ID 和新数据，借助临时 ADB reverse 接入回环实验 Relay；现用包保持原包名和签名。先在隔离包验证任务状态，再覆盖现用包；不卸载现用包，不清数据，不更改现用 Relay。升级后核对已装 APK 散列、首次安装时间与数据目录，并验证能按原配置启动和重连。清理仅限实验包及本次临时 reverse 映射。若只能用合成后台任务、不能在真机重演某情况、或未采集 Profile 指标，分别记录，不把它们算作通过。

## Definition of Done

- [x] 公开数据来源、跨端契约、配套夹具及不支持的状态有可复查证据。
- [x] 收起态运行只转点阵，静止状态不用颜色作唯一线索；无假进度、假暂停、假完成。
- [x] 两端协议、Widget、隔离端到端及性能检查分别记结果；关闭系统动效与读屏行为可核对。
- [x] 会话点、现用 Relay、手机数据与全局配置均未修改；真机安装和实测单独记录。

### 正式房间实时路径补验（2026-11-29 10:32-10:47 +08）

- 环境事实：带修复的扩展只存在于 rollout 覆盖（dist/index.js SHA `2b1508fda3eb4c7b` 与 11-28 记录一致，task_progress 16 处）；本会话（KALI 配对，pi 6881）跑的是全局共享旧构建（11-22 dist，task_progress 0 处）——对照实验天然成立：旧扩展派两个真实子代理任务，手机只显示会话级「运行中…」，进度面板从未出现。
- 新 pi 会话（pid 83319，从 /home/moli/sbox/CLiLde 起，继承覆盖）激活回执 `2026-11-29T02:32:04.400Z reason:startup`；手机出现新配对「CLiIde · P83319 · 在线」。
- 用户在新会话派发真实任务（sleep 40/25 各一轮）：**进度面板「后台任务」在手机聊天页实时出现（watcher PANEL-SEEN），这是正式房间实时路径的直接证据**（旧扩展下同流程面板从未出现）。
- 截图：.orchestration/results/p115-live2-running-a/b.png、p115-r4-running-a/b.png、p115-r4-final.png。局限如实记录：a/b 两帧无差异——抓屏落在排队期（worker 启动期静止态）且手机多次自动锁屏/导航漂移，转帧动画的设备级连续帧证据未抓到；该行为由 widget 测试 collapsed running uses only one moving glyph and stable semantics 与 reduced-motion 测试确定性覆盖。完成态绿勾的独立截图未捕获（面板在任务结束后按快照生命周期撤下）；用户在场目视确认。
- 测试记录：widget 5/5、协议 6/6、全量 739/739（当日）。
- 清理与回退：新会话与配对由用户决定去留；扩展覆盖回退=手工移除 settings.json 中 plan115-rollout 两项覆盖后 /reload（settings.before 已不在 rollout 目录，照 11-28 配方手工执行）。

## 下一步

Extension 阶段已完成：契约及真实 `queued → running → complete` 夹具见 [Extension 交接](../pi-extension/docs/mobile-task-progress.md)。工作端报告 schema 生成、类型检查、265 项定向测试及隔离的 pi-subagents 0.84.0 冒烟通过；仅收到进程退出成功信号时没有发出完成帧。

**隔离传输预检通过（未接 Flutter 或安装）**：真实 Pi、已安装的 pi-subagents 0.84.0、独立 Rust Relay 和协议探针完成新配对；两次真实子进程分别成功、失败（模型为本地夹具），空闲父会话收到实时阶段，重连后收到相同的完整快照，旧客户端和错房请求仍收到历史但无进度。命令与证据见 `/tmp/plan115-acceptance.iktG9d/README.md`、`/tmp/plan115-acceptance.iktG9d/verify.QQ3Sny/frames.jsonl`。荣耀手机 ADB reverse 单次 HTTP 200 双向验证通过，撤销映射；这不是 App 联调或真机 UI 验收。

**App 接入与本地回归已通过**：全量 716 项通过（新增 13 项），定向分析 0 错误、0 警告（7 条信息）；两处会话状态点、常规工具卡与消息发送逻辑未改。收起态运行只动画点阵，只有字形刷新；减少动效时静止，读屏标签稳定。此结果不代表 Android 真机联调或帧性能已通过。

App 按现有契约接入：初始响应核对当前 attachment、最新请求 ID 和 room；后续快照还需匹配已经确认的 `session_id`。断线时旧画面只能作同一选择范围内的冻结展示（非终态改用断链图标），不得视为新连接数据；切房、切 peer 或确认会话已变更就清除。未知类型不能误报完成。`stopped` 和 `rejected` 保留不同含义，不统称用户取消；泛化标签由 App 本地化，不补造任务名和失败原因。

### 主机重启后的恢复（2026-11-28 14:11 +08）

- 上述 `/tmp/` 证据与尚未安装的 APK 随重启丢失；预检是上一会话记录，不是本轮复跑。已派发恢复工作流 `b1a48b1a-b224-4621-8e4d-ddfb3e7a3665`（mission `42460b3b-9833-48d8-8c74-cbf480654a59`），重新生成双 APK 和独立 Relay 实验台，产物改存不受重启影响的私有、忽略目录。
- 荣耀 `PGT-AN20`（Android API 36）已通过无线 ADB 重连。现用 `work.jacobmoura.remotepi` 仍为 `1.2.11/2019`，首次安装 `2026-11-12 18:19:08`、数据目录 `/data/user/0/work.jacobmoura.remotepi`。机上 APK 与 `app/build/app/outputs/flutter-apk/app-plan113-arm64-v8a-debug.apk` 的 SHA-256 一致：`1736451deeae6623b6e0ffd47b84838dd74a0daea1a8aa7a29fbcbb54e9d3855`。没有实验包或 ADB reverse 残留，未覆盖安装。
- 恢复顺序不变：核对双包签名和版本 → 实验包连隔离 Relay 做真机 UI 验收并收集证据 → 仅在通过后原位升级，保留现有数据和 Relay。

### Android 真机隔离验收（2026-11-28 14:55 +08）

- 荣耀 PGT-AN20（API 36）已安装独立应用 `work.jacobmoura.remotepi.plan115lab`，双 ARM64 APK 的版本、签名与 SHA-256 见 [私有构建回执](../app/.dart_tool/plan115-acceptance/receipt.md)。正式应用未覆盖，APK SHA-256、首次安装时间和 CE 数据 inode `2690810` 均未变。
- 真机与独立 Rust Relay、真实 Pi + pi-subagents 0.84.0 配对成功；任务行可展开；断线显示「重连中…」并冻结同一会话已有任务，恢复后不用重新配对，收到一次快照，显示一条已完成、一条运行中；父会话无消息。
- **真机门禁未通过，不升级正式包。** 成功任务在原聊天页停留为「运行中」，重进后变为「已完成」；失败任务未在原页实时出现，重连见到「运行中」，模拟模型错误返回后多次重进仍为「运行中」。这与先前 host wire 验证通过不同，尚不能断定故障在生产者、投影/订阅或客户端。Android 减少动效、读屏及 Profile 帧时间尚未验证。
- [私有验收证据](../pi-extension/.plan115-lab/serve.wrZfbV/)：`android-pass-post-release.txt`/`android-pass-reopen.txt`、`android-disconnected.txt`/`android-reconnected.txt`、`android-fail-reopen-later.txt` 和 `receipt.jsonl`。实验 Relay 与 Pi 已停止，新增 ADB reverse 与临时配对材料已移除；仅保留隔离包和验收证据。
- 实时问题的静态证据：`app/lib/ui/chat/viewmodels/chat_viewmodel.dart:205` 进入聊天时发心跳、每 30 秒续发；同房 `ping` 在 `pi-extension/src/index.ts:2111` 触发 `_attachOwner`，旧 channel 解绑时 `pi-extension/src/index.ts:1353` 同时删掉任务订阅。旧 host 探针没有发此心跳。回归应在 opt-in 后插入同房心跳，要求原页仍收实时终态；真断线重连、错房与不 opt-in 仍保留原隔离边界。失败任务终态另查生产者权威状态，Pi 进程退出码 0 不能证明逻辑成功或失败。
- App 侧独立复核：385 项冻结构建输入与现存源码哈希一致，105 个定向 Flutter 测试通过，未发现独立 App 缺陷，未改动/重打 APK。`app/lib/data/sync/sync_service.dart:311–356` 验证 active channel、房间、请求和 session 后才发布；`app/lib/protocol/protocol.dart:1358–1366` 与 `app/lib/ui/chat/widgets/task_progress_panel.dart:119` 能解码并显示合法 `failed`。下一轮须区分「生产者未输出」「Extension 未发送」「App 已收但未显示」，不要用 App 轮询掩盖上游丢失。

### Android 重启后复测（2026-11-28 16:13 +08）

- 采用房间心跳修复后的 Extension 和同一隔离 APK。新配对后第一个任务在原页实时「运行中 → 已完成」，父会话始终无消息（`Nothing here`）。同页的第二个任务运行与失败均未出现；生产者已报告 `asyncComplete`、`exitCode: 1` 和 `[complete, failed]`。重进同一聊天立即恢复「任务失败」及「已完成」。重进后再触发一个成功任务，原页也未收到；不是失败状态专属，也不是卡片折叠导致。
- **真机门禁仍未通过，不升级正式包。** 这轮仅确认重进恢复快照，不等同于新一轮断线/重连通过。后续需同窗对照 Android 心跳、Relay 下行快照和 UI；生产者已到终态，Extension 是否发送、App 是否应用尚未区分。
- [私有验收证据](../pi-extension/.plan115-lab/serve.HubFrA/)：`android-running-pass.txt`、`android-complete-pass.txt`、`android-running-fail.txt`、`android-failed.txt`、`android-fail-reopen.txt`、`android-next-after-reopen-{running,complete}.txt`、`producer-receipt.jsonl`。已验证本轮 Relay/Pi 停止、31152 ADB reverse 已移除、临时运行及配对材料已删除；正式 APK SHA-256 与首次安装时间未变。

### Android 同页推送与断线恢复复验（2026-11-28 16:41 +08）

- **根因已确认（Extension）：** Android 的 25 秒活性检查发无房间 Ping（`app/lib/data/transport/connection_manager.dart:1414`），独立于 Chat 的带房间心跳。修前的 [真机 WS 摘要](../pi-extension/.plan115-lab/wire.XHoEXK/wire.jsonl) 中 stream 10 在首个任务完成、无房间 Ping 获得 Pong 后便不再收到任务推送，而生产者已产生后续运行/失败。无房间 Ping 原先重走 `_attachOwner`，替换原 attachment 时清掉了任务订阅。`pi-extension/src/index.ts:2129–2140` 让同源、无房间和同源、同房间 Ping 都复用原 attachment；跨来源和显式换房规则不变。`pi-extension/src/extension.test.ts:1352–1364` 同时断言两类心跳的 Pong 和保持实时推送。
- **隔离真机门禁通过：** 荣耀 `PGT-AN20`、同一实验 APK、真实 Pi/pi-subagents 子进程（本地模型响应夹具）。不离开聊天页，首个任务实时「运行中 → 已完成」；等 31 秒跨过两类心跳，第二个任务实时「运行中 → 任务失败」，父会话仍是 `Nothing here`。第三个任务运行时切断实验 Relay，App 显示「重连中…」，不再报告正在运行；断线期间让任务完成，恢复 Relay 后未重开 App 或重配对，同页直接显示两个「已完成」和一个「任务失败」。[修后 WS 摘要](../pi-extension/.plan115-lab/gate-fixed.wHwP0R/wire.jsonl) 的 stream 5 在两类心跳后仍送后续状态，stream 9 第一条相关快照为 `[complete, failed, complete]`；[脱敏 UI 与生产者证据](../pi-extension/.plan115-lab/serve.6n4sAJ/) 含 `fixed-*.txt` 和 `producer-receipt.jsonl`。
- Pi 定向 212 项及类型检查通过；全量 1044 项通过、3 项跳过、5 项超时，超时集中在 `pi-extension/src/session/mesh_stability.test.ts`；独立源码副本只还原本次心跳条件后，仍复现同 5 项超时（[基线日志](../pi-extension/.plan115-lab/mesh-before.K0FcYX.log)）。全量仍未绿。本轮未采集 Flutter 帧指标，也未在生产 Relay 验证任务推送。
- 实验 Relay/Pi、临时端口映射、一次性配对材料已清理，保留实验 App。现用包未覆盖：仍为 `1.2.11/2019`，SHA-256 `1736451deeae6623b6e0ffd47b84838dd74a0daea1a8aa7a29fbcbb54e9d3855`，首次安装时间和 CE 数据 inode `2690810` 未变。待安装的正常包与已验隔离包是同一 App 冻结源码、同一签名的双包；本轮只验证 Android 隔离门禁，不等同于正式发布。

### Android 后续门禁（2026-11-28 17:09 +08）

- **并发、切房和前后台通过。** 荣耀 `PGT-AN20`、隔离 App、同一个隔离 Relay 的两个真实 Pi 房间：A 同时显示两条「运行中」；切到 B，A 一条任务变为完成之前和之后 B 都无任务、无消息；返回 A 恢复「运行中 + 已完成」；按 Home 确认 App 退出前台，放行第二条失败，再回 App 直接恢复「任务失败 + 已完成」，没有保留「运行中」。[脱敏 UI 与清理证据](../pi-extension/.plan115-lab/edge-run.5LqkHl/)，实验 Relay/Pi 和本次临时反向端口已清理。UI 无障碍树含两个独立的「运行中」状态节点；未等同于 TalkBack 实际语音验证。

### Android Profile 与正式升级预检（2026-11-28 17:30 +08）

- **固定历史 Profile 通过。** 同一荣耀 `PGT-AN20` / API 36、单一隔离房间，固定 80 轮、160 条合成历史；三个阶段均重复 3 对同方向交替滑动。使用隔离 `plan115profile` APK（SHA-256 `cfedd0a429a1210f3fb6b599f2b77e50228ce362445414b398e28ef38f3fc39c`）；仅此 APK 在 app 私有缓存记录 Flutter `FrameTiming`、任务投影和消息列表 build，采集后从原始数据重算校验。无任务 / 单任务 / 双任务的滚动 Flutter build P95 分别为 **1.63 / 2.29 / 2.38 ms**，raster P95 为 **3.90 / 4.31 / 4.83 ms**（282 / 349 / 360 帧）。每段滚动消息列表都 build 6 次，静止各段都是 0；新增任务阶段各投影 2 次且消息列表 build 为 0；静止及滚动阶段任务投影为 0。双任务静置 6.13 秒为 368 帧，开启系统「减少动态效果」后双任务仍为运行中，静置 6.10 秒 **0 帧**。这是单设备、单次合成历史对照，不代表线上性能基准或实际读屏播报。[对照表](../pi-extension/.plan115-lab/profile-run.0kLx7z/summary.tsv) · [脱敏数据、场景和 UI](../pi-extension/.plan115-lab/profile-run.0kLx7z/)。
- **清理通过。** Android 三项动画比例恢复 `1.0`；临时实验 Relay、端口 `31152`/`31153` 监听和本次反向映射、配对 URI/就绪文件均已清理；仅保留隔离测试包及证据。正式 App 仍为原 APK，SHA-256 和 CE inode `2690810` 与前述基线一致，首次安装时间仍为 `2026-11-12 18:19:08`；既有 LAN Relay `/health` 为 `ok` / `0.3.3`。
- **正式升级未执行。** 正常候选 APK 与旧包同签，旧 APK 已留作回滚；修复版 Extension 已私下编译（`pi-extension/.plan115-lab/extension-build.TB8PxT/dist/index.js`），未替换共享 npm 包。当前未建立「正式 App 已配对 Pi → 实际 Pi 主机/运行入口 → 确认已加载修复」的对应证据。本机共享 `remote-pi` 0.7.0 的 `dist/index.js` 不是已验证的正式 Pi 目标，也没有任务进度实现；不能仅升级 App 后宣称正式链路修复。

- **正式主机定位补证（17:34 +08）：** 当前 `kali` 上 `CLiLde` Pi 进程已有到正式 Relay 的活动 TCP 连接。Pi 使用 `relay.clawedu.xin:3000`，本机 TUN 将其解析为 `198.18.0.109`；Android 使用 `192.168.31.11:3000`。两条路径同时查询的 Relay 版本、运行时间和连接数均一致，实际后端是同一 LAN Relay。此前仅检查直连 IPv4 漏掉了 TUN 路径，不需要再找另一台机器。仍需核对手机上的具体目标会话，并确认该 Pi 进程已单独加载修复；另有本机 Pi 会话连接同一 Relay，未覆盖共享 Extension 或重启任何会话。

### 正式 CLiIde 会话部署准备（2026-11-28）

- 正式 Android 首页同时列出 `CLiIde · P3760` 与 `ZCode · P78019`；当前终端就是前者，后者不在本次变更范围。
- `/home/moli/sbox/CLiLde/.pi/settings.json` 已应用项目级覆盖：精确禁用全局包的 `dist/index.js`，新入口为 `/home/moli/sbox/CLiLde/.pi/plan115-rollout.OqWmLB/extension/activate.js`。隔离 `DefaultResourceLoader` 通过：只装载一个 `remote-pi` 命令，无冲突。注意 `autoload:false` 与空 `extensions:[]` 组合没有覆盖效果，实测会加载两个实例，不能用。
- 修复二进制 SHA256 `2b1508fda3eb4c7b8ca3fe0ebc7bd97bafac6014d79de36aff790a23ee8e0dc4`。共享 npm 包未写，Pi 正式进程未终止，Relay 和 Android 均未改。覆盖生效需要当前 `CLiIde` 终端空闲后执行 `/reload`；激活回执 `/home/moli/sbox/CLiLde/.pi/plan115-rollout.OqWmLB/activated.jsonl` 只能证明该 PID 已运行修复入口，仍须验证原房间在线和任务进度。回执未出现以前不升级 Android。
- 回退只限该项目：先确认 `/home/moli/sbox/CLiLde/.pi/settings.json` 仍与同目录 rollout 的 `settings.after.json` 一致（如用户后来改动则仅移除两项覆盖），从 `/home/moli/sbox/CLiLde/.pi/plan115-rollout.OqWmLB/settings.before.json` 恢复并重新 `/reload`，验证原房间上线；不改共享安装或 Relay。

### 正式热加载与 Android 原位升级（2026-11-28）

- CLiIde 原 Pi PID `3760` 的激活回执记录 `2026-11-28T09:47:37.636Z`、`reason: reload`；原 Relay Socket 恢复。`ZCode` PID `78019` 和共享 npm 安装未改。
- 正式包 `work.jacobmoura.remotepi` 已用 `adb install -r --no-streaming` 原位升级，APK SHA256 `574466d5bb3b541be0e5309225de3fd4d6e87220421d7936494432acfeae71ee`；CE 目录 inode `2690810` 和首次安装时间 `2026-11-12 18:19:08` 不变。App 启动后恢复原 `CLiIde` 对话并显示已有历史，没有重新配对或更换 Relay。回执在 `/home/moli/sbox/CLiLde/.pi/plan115-rollout.OqWmLB/android-upgrade-receipt.txt`。正式房间新建任务的实时状态路径尚未验证；隔离真机串行成功/失败、断线恢复及边缘验收仍通过。


