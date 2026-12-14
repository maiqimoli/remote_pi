# Plan 126 — 会话/模型/稳定 下一批产品化（搜索 · 置顶 · 模型直达 · 长按菜单 · TUNNEL 去重 · 后台通知）

## Contexto
用户 m01923/m01924：先做 1–4，再 5–6。上一批 plan/125 已提交 628eca6c（warm cache / drafts / prefetch / fast-ping）。
分支 clawedu；flutter 3.50.2；analyze 0 issue；全量 852 绿。

## 1. AppBar 模型一键切（先做）
- chat_page.dart ~172/311 已展示 `room?.model` 文本；改成可点（chip/TextButton）。
- 点开 `showModelPickerSheet(context)`（app/lib/ui/chat/quick_actions/widgets/model_picker_sheet.dart）。
- 不传 vm 时内部 `context.read<SessionSelection>()` 自建；也可 `QuickActionsViewModel(injector.get<IActionsRepository>())`。
- 选择成功后 AppBar 立即反映新 model（room.model 来自 rooms stream / RoomInfo，setModel 走 model_set）。
- AppBar 现有 onOpenQuickActions 保留不动。

## 2. 首页会话搜索
- home_page.dart:322 HomeFilterTabs 上方加搜索框（AppBar 下 pinned 区域）。
- HomeList（home_state.dart:65）加 `final String query;` 默认 ''，copyWith 带上。
- HomeViewModel 加 `setSearch(String q)`；visibleItems 在 filter 之后再按 query 过滤。
- 匹配字段（不区分大小写）：displayName、peer.nickname、peer.sessionName、room.cwd、room.model、room.roomId。
- 空 query = 不过滤。清空按钮。不新增依赖。

## 3. 会话置顶
- key = `'${peer.remoteEpk}:${room.roomId}'`。
- Preferences 存 `Set<String>` / JSON string list（看 preferences.dart 现有 setter 风格，保持一致）。
- home_page.dart:406 _showSessionMenu 加「置顶/取消置顶」。
- visibleItems 排序：pinned 在前，组内保持原顺序（live 优先逻辑若已有则不破坏）。
- tile 左上或名字旁一个小 pin 图标（lucide Pin）。

## 4. 消息长按菜单
- message_bubble.dart 外层加 onLongPress（现在只有 copy/delete 小按钮，:257/:297）。
- ChatPage 传入回调；长按底部弹层：复制全文 / 引用到输入框 / 重试（仅失败或 unconfirmed 用户消息）/ 删除（沿用现有 delete 门控）。
- 引用 = 把该条文本塞进 InputBar（可走 vm.composerDraft 或新 quoteToComposer；前缀 `> ` 换行）。
- 重试用现有 retryCandidate / retryLastFailure（chat_page.dart:595-612）。
- 删除沿用 chat_page.dart:794 confirm 流程，不新开权限。

## 5. TUNNEL chip 去重
- settings_page.dart ~243 `followingLabels = ['NET', 'NETV6']` → 加 'TUNNEL'。
- kRelayPresets 已有 TUNNEL: 'TUNNEL'（relay_config.dart）。历史里多条 TUNNEL 只留 canonical（tunnel.clawedu.xin）。

## 6. 后台来消息本地通知
- pubspec 目前没有 flutter_local_notifications；Android 侧已有 ConfirmNotifier.kt / KeepAliveService.kt / BackgroundConfirmBridge（plan/72-C）。
- 优先复用现有 platform channel + NotificationManager，不引新插件。
- 触发：app 在后台（BackgroundConfirmBridge._foreground == false）且收到非活跃房间的新 agent 消息 / turn 完成。
- 行为：系统通知「<房间名> 有新回复」，点击进对应 chat；前台不响。活跃房间正在看时不通知。
- 未读已有 UnreadStore；通知只是后台提示，不改未读逻辑。
- 需要通知权限（Android 13+ POST_NOTIFICATIONS）；MainActivity 已有确认通知通道可参考。

## 顺序与验收
1→2→3→4 提交一次；5→6 提交一次（或各自独立 commit）。
每步 `flutter analyze` 0 issue；新增测试尽量跟上（搜索/置顶排序/去重纯逻辑可测；通知/长按 UI 用 widget test）。
不动 relay/桥。不 bump 版本。

## 工具坑
- fabric_exec TS 模板里 Dart `${x}` 会被插值：写文件用数组 join 或 python。
- pi.edit 不支持 all:true；同锚点多处用 python replace。
- 路由器 busybox 无 timeout；与本任务无关。

## Open
- 1.2.14+4061 已于 2026-12-14 出包并装到 OnePlus 6T `718b4b09`：`versionName=1.2.14` / `versionCode=4061`。
- TEST chip 不是遗留项：它在 2026-12-13 随 Tencent VPS 退役一起下线（`app/lib/data/transport/relay_config.dart:61`、`app/lib/data/transport/relay_fallback.dart:23`），只剩测试夹具 `app/test/data/transport/relay_fallback_test.dart:227`，无需处理。
- 实机手感：2026-12-14 已在 OnePlus 6T `718b4b09`（Android 15）上逐项验过，无遗留手感问题。

## 状态
- 步 1-5 已实现并提交（clawedu 分支）。`flutter analyze` 0 issue；当时 `flutter test` 855 全绿（现基线见下）。
- 顺带修的反应性缺陷（必须留在历史里）：HomeList 的 `==` 只比旧字段，`setSearch` / `togglePin` 改出的新状态与旧状态相等被吞，搜索与置顶不重建；`_onUnreadChanged` / `_onStatus` 用「构造全同实例」同样被 `==` 吞，未读角标与在线点不刷新。统一改法：HomeList 补 `query`、`pinned` 进 `==`/`hashCode`（`setEquals`），热更新路径改走新增的 `HomeViewModel.notify()`。
- TUNNEL chip 去重有 widget test 兜底：`app/test/ui/settings/settings_page_test.dart`「duplicate TUNNEL labels paint a single chip」——同 label 只画一个、canonical preset URL 胜出、长按删的是 canonical 且旧 URL 留在 history 作 fallback。
- 步 6（后台来消息本地通知）已实现（单独 commit）：SyncService 在 `_onBackgroundMessage` 的 `_unread.record` 之后广播 `backgroundMessages`（`BackgroundAgentMessage{epk, room, preview}`），不碰未读语义；Dart 侧 `BackgroundMessageBridge` 只看前台标志（`setForeground` 由 `main.dart` 生命周期驱动，与 confirm 桥同一条路径），后台才发；Android 侧新增 `MessageNotifier.kt`（`remotepi/message` channel，`tag = msg_<epk>:<room>`，同一房间重复消息替换旧通知而不是叠加，点击经 `target_cwd` 直达该房间 chat）+ `MainActivity` 注册第四条 channel。没有引 flutter_local_notifications，也没新增「当前房间」tracker——`_onBackgroundMessage` 本来就只收非活跃房间/非活跃 peer 的帧。
- 步 6 测试：`app/test/data/platform/android_bridge_message_test.dart`（3 例：前台静默 / 后台按房间出通知且同房间替换 / 回前台停发）+ `sync_service_test.dart` 新增「background agent messages reach the notification stream」。`flutter test` 当时 859 全绿；`:app:compileDebugKotlin` 通过。
- 深链（点击直达 chat）已在同一分支补完：`BackgroundMessageBridge` 增可选注入 `resolveCwd`（`PairingStorage.loadRooms` 按 roomId 取房间 cwd），通知 args 带 `cwd`；`MessageNotifier.notify` 不再用裸 `getLaunchIntentForPackage`，改 `Intent(context, MainActivity::class.java)` + `FLAG_ACTIVITY_NEW_TASK or FLAG_ACTIVITY_SINGLE_TOP` + `putExtra("target_cwd", cwd)`；`MainActivity` 现有 `target_cwd → pending → takeTarget/onNewTarget` 通路与 `main.dart` `_runDeeplink()` + `deeplink.dart` `matchRoomByCwd` 原样复用，Dart 侧零新增 handler。测试 5 例（含「cwd 已知时随通知带出」「cwd 查不到仍发通知，点击只开 App」）。
- 现基线（深链提交后）：`flutter test` 共 861 例，`flutter analyze` 0 issue。全量并发下有两个稳定 flaky：`chat_page_history_gate_test.dart`「the VM fallback releases the gate when no snapshot ever arrives」和 `actions_repository_test.dart`「external room_meta_updated with new model invalidates listModels cache」——单独并跑 24 例全绿，两轮全量各失败其一，与本次改动无关（时序抖动，非回归）。
- 已知边界：通知标题只给到房间 id（`main` 之类）与预览，未带设备名；多房间角标仍由 UnreadStore 表达；深链只在房间 cwd 与通知里的 cwd 能匹配时落点准确（`matchRoomByCwd` 的 basename fallback 兜底）。


### 真机验证（2026-12-14 / OnePlus 6T `718b4b09` / Android 15 / APK 1.2.13+4060）
真机验出两个只有上设备才暴露的缺陷，均已修：
- #4 用户气泡长按不出菜单：`app/lib/ui/chat/widgets/message_bubble.dart` 用 `SelectableText`，平台选区工具条在 gesture arena 里抢走长按；改普通 `Text`，复制交给自研菜单（`535b992a`）。
- #6 当前房间的回复不进通知：`app/lib/data/transport/ws_transport.dart` 只按 room 分拣、`_activeRoom` 回后台时不清，导致 `SyncService._onBackgroundMessage` 的门 `bg.room == _activeRoomId` 恒真，消息被当「正在看」吞掉。修法：Dart 侧显式 `setUiForeground(bool)`（`main.dart` resumed→true、paused/hidden/detached→false，inactive 不动），守卫改 `if (_uiForeground && (sender == null || sender == _activeEpk) && bg.room == _activeRoomId) return;`（`11193912`，回归测试 `app/test/data/sync/sync_service_test.dart` 的后台通道用例）。
- 另外两个同批修：`_load()` 重建 HomeList 时丢掉 filter/query → 首页搜索词每次刷新后被清空（`6e93cdb6`）；AppBar 模型 chip 选完不刷新，根因是 `room.model` 不在 `ChatReady` 相等性内、emit 被 `==` 吞（`535b992a`，listener 改 `_recompute(); notify();`）。

逐项 CONFIRMED（设备上手动验，非测试推断）：
- #1 在模型 sheet 里选完，AppBar chip 立刻变，不用退出房间。
- #2 `qing` → 只剩 QingTeng；`zcode` → ZCode + ZCode#2；切走再回来搜索词不丢。
- #3 长按 tile 有『置顶』，置顶后重排到前且顺序稳定。
- #4 用户气泡菜单 = 复制文字 / 引用 / 删除；assistant 气泡 = 复制文字 / 引用（无删除）。
- #5 设置页只有一个 `TUNNEL …` chip。
- #6 `dumpsys notification --noredact` 里 `tag=msg_<epk>:<room>`、`channel=messages`、`flags=AUTO_CANCEL`、`importance=4`；点通知从桌面直接落进该房间（`MainActivity` 前台，不再找会话），点后该通知消失。

### 设备操作坑（下次上真机必看）
- uiautomator dump 里 Flutter 语义落在 `content-desc`，`text` 是空的；节点全空先怀疑 dump 失败读到了旧 XML，别当成 UI bug。
- 合成长按用 `input swipe x y x y 1200`；900 ms 会被列表当滚动吞掉。
- 发消息的发送键是输入框右侧那个无描述的 `View`（没有 send 语义节点，`keyevent 66` 只插换行）。
- 通知 shade 要先 `cmd statusbar expand-notifications`，sleep 4 再 dump，且最多重试 3 次（否则 `could not get idle state`）。
