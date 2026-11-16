# remote-pi 本地补丁（2026-11-12，实验性）

## 目的
手机端（remote-pi 配对 App）补齐两块能力：
1. **选项/提问**：机器上的 ask_user 由 `@juicesharp/rpiv-ask-user-question` 2.15.0 提供，
   事件契约是 `rpiv:ask-user:*`；remote-pi 0.7.0 只认 `@eko24ive/pi-ask:*`，导致手机
   收不到任何 extension_ui_request。补丁给 bridge 加了 rpiv 适配层（不需要也不建议
   再装 pi-ask，会和 rpiv 抢 ask_user 工具）。
2. **思考过程**：remote-pi 原本只转发 `text_delta`、历史只映射 text/toolCall block。
   补丁把 `thinking_delta` 以 `agent_chunk`（带 `kind:"thinking"`，💭 前缀）实时转发，
   并在 `_mapAgentMessagesToEvents` 里回放 `thinking` block（`💭 ` 前缀 agent_message）。

## 改动文件（均含 `LOCAL PATCH` 注释锚点）
- `~/.pi/agent/npm/node_modules/remote-pi/dist/extension_ui_bridge.js`
  - rpiv prompt/result/blocked 三个监听器 + requestForRpivFlow + emitRpivAnswer
  - respond() 降级路径 `match.value ?? match.label`（rpiv 选项无 .value）
  - emitSubmit() 先查 rpivFlows 再决定走 rpiv 还是 pi-ask 通道
  - dispose() 释放新增监听器
- `~/.pi/agent/npm/node_modules/remote-pi/dist/index.js`
  - `_thinkingChunkOpen` 状态（agent_start 重置）
  - message_update：thinking_delta → 💭 头 + chunk 转发；text 前补换行
  - 历史映射：`block.type === "thinking"` → 💭 agent_message

## 备份
- `dist/index.js.bak-pre-patch-20261112`
- `dist/extension_ui_bridge.js.bak-pre-patch-20261112`

## 回滚
```bash
cd ~/.pi/agent/npm/node_modules/remote-pi/dist
cp index.js.bak-pre-patch-20261112 index.js
cp extension_ui_bridge.js.bak-pre-patch-20261112 extension_ui_bridge.js
```

## 升级 remote-pi 后需重打
`npm update`/`pi update` 会覆盖 dist。备份文件若版本一致可直接恢复补丁版；
版本不一致则按上文锚点手动重打（rpiv 契约按 stability policy 是稳定的）。

## 已知边界
- 多问题问卷（>1 question）手机端会提示去桌面回答（rpiv 校验是 all-or-nothing）
- 选项只传 label（description/preview 不上传，与 pi-ask 路径行为一致）
- 手机 App 若不认识 agent_chunk 的额外 `kind` 字段会忽略；若实测发现正文流被破坏，
  直接回滚 index.js
- 生效需重启承载 remote-pi 的 pi 会话（扩展代码随进程加载）

## 2026-11-12 源码固化 (15:26)

dist v2 补丁已移植回仓库源码并提交：commit c7b42a86
- pi-extension/src/extension_ui_bridge.ts — rpiv ask-user 适配层
- pi-extension/src/index.ts — thinking_delta → agent_chunk(kind) + 历史回放
- pi-extension/test/rpiv-ask.test.ts — 14 用例（全套 812 绿）
- pnpm build 产物 dist/ 行为与手补 dist 等价；未来升级后如上游未吸收，
  重新 `pnpm build` 覆盖三处 dist 副本即可（无需再手工打补丁）。

## 2026-11-12 18:00 重挂载自愈（ping 触发频道刷新）
- dist/index.js md5: 00dfc0ed937e3d9190c3d669a7d22ce8（三副本同文件）
- 改动: _installAutoListener 的 onMsg 将 inner 解码提前；对已挂载 peer 的 heartbeat ping（inner.type==="ping"）执行 _attachOwner(..., quiet=true) 刷新出站频道（App 进程重启后旧频道对象可能失联，30s 心跳内自愈）；_attachOwner 增加 _quiet 参数避免通知刷屏。
- 源码同步: pi-extension/src/index.ts（commit 25ba426d），下次上游更新后 pnpm build 即可覆盖。
- App 侧配套: 1.2.0 心跳 30s + 进房间立即首 ping。

## 2026-11-12 20:38 跨会话串扰修复（room scoping）
**问题**：同主机多个 pi 会话都通过 `_broadcastToActive` 直址投递事件且无 room 标；心跳 ping 自愈补丁使每个会话都会把设备挂载进来，导致 A 会话的 chunk 显示进 B 会话的房间。
**补丁**（index.js，标记 `LOCAL PATCH (room scoping)`，md5 b89db5646d5e2effe6d1758b377be9cc）：
1. `_broadcastToActive` 给所有广播注入 `room: _myRoomId`（浅拷贝）。
2. 已挂载 peer 的 ping：`inner.room` 为字符串且 ≠ 本会话 room → `_detachPeerChannel`（设备去了别处）；无 room（旧 App）保持原刷新行为。
3. reconnect 路径：ping 指向他房 → 不挂载直接返回。
**配套**：App 端 1.2.0+（Ping/AgentChunk/AgentDone 带 room 并按 room 过滤，心跳 ping 携带当前 roomId）——见 app 仓库。App 的 room 过滤对 `room==null` 直通（兼容旧扩展），故**旧扩展会话重启前仍会串扰**。
**生效**：重启承载 pi 会话。回滚：`cp index.js.bak-pre-patch-20261112 index.js`。

## 2026-11-12 23:05 identity 固化（两机）
- 问题：systemd --user supervisord / daemon 上下文读不到 gnome-keyring（mibook 实炸：
  YUNXI daemon 报 PairedIdentityMissingError，relay 起不来，手机连不上 daemon 会话）。
- 修复：从 keyring（service dev.remotepi.pi, account longterm-ed25519）把现有身份读出，
  写 `~/.pi/remote/identity.json`（0600，目录 0700）。文件优先级最高，两上下文一致。
  **严禁新生成身份**——会作废全部已配对设备。
- 读取脚本（需 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/<uid>/bus，node --input-type=module）：
  import dist/pairing/storage.js 的 getOrCreateEd25519Keypair() → 序列化 {pk,sk}(base64) 落盘。
- 已固化：kali pk=quuH6OrbG3mW…、mibook pk=yNEJ4wveQNmM…（两机身份各自独立）。
- 注意：升级 remote-pi / 清理 ~/.pi 时**不要删 identity.json**；keyring 之后恢复可读也不会
  遮蔽文件身份（storage.js Path 0 短路）。验证：`env -u DBUS_SESSION_BUS_ADDRESS node -e`
  调 getOrCreateEd25519Keypair() 应无 PairedIdentityMissingError。

## 2026-11-12 23:45 配对宽限期（SelfRevoke 竞态修复）
**问题**：配对成功后 App 端异步发布成员信封（mesh_sync_service.dart publish 为
fire-and-forget），而配对触发的拓扑变更令机器端 self_revoke 立即 checkOnce，
拉到的信封仍是"旧成员表"→ 误判自己被移除 → conditionalRemovePeer 删掉刚配对的
peer 并广播 mesh-revoked。表现为：手机配对成功几秒内自动断开，peers.json 里新
epk 消失，反复配对反复被撤（mibook 实炸两次：vZijy0hp… 15:27:49/15:32:52）。
kali 一直正常是因为其 owner 信封早已包含 kali，不触发 pending。
**补丁**（mesh/self_revoke.js，标记 `patch 20261112-1`，md5 46a99930e3ebf151ef40fb56d4944bce）：
_retryPending 头部插入配对宽限检查——pending 中最近配对的 raw owner 距今
<120s（PAIR_GRACE_MS）则跳过本次撤销（log: revoke_grace_skipped）；
peers.json 读取失败则照常撤销（fail-closed）。App 始终不发信封时 2 分钟后
照常撤，安全模型不变。
- kali 副本：/opt/Devhub/Extensions/pi-packages/node_modules/remote-pi/dist/mesh/
  self_revoke.js（~/.pi 软链同文件）；mibook 副本：~/.pi/agent/npm/node_modules/
  remote-pi/dist/mesh/self_revoke.js（原文件备份 .bak-pre-patch-20261112）。
- 源码同步: pi-extension/src/mesh/self_revoke.ts（import fs/os/path + PAIR_GRACE_MS
  常量 + _retryPending 宽限块），下次 pnpm build 覆盖 dist 即可。
- 生效：重启承载 pi 会话 / mibook `systemctl --user restart remote-pi-supervisord`。
- 验证方法：配对后 `tail` daemon 日志应见 revoke_grace_skipped（若信封未及时到）
  且 60–120s 内 peers.json 保留新 epk、无 mesh-revoked。
- 后续根治（App 侧）：pair 成功路径同步 await publish 再返回配对完成。

## 2026-11-12 23:53 headless 配对（文件预置 token）
**问题**：配对 token 只存在于 pi 会话进程内存（qrSession.active），无法在
headless/远程场景签发——必须有人在 pi TUI 里跑 /remote-pi pair。
**补丁**（pairing/qr.js，标记 `patch 20261112-2`）：consumeToken 在内存 token
未命中时，回退读 `~/.pi/remote/pending-pair-token.json`
（{token, issuedAt, expiresAt, consumed}，0600/0700）。单次消费（文件内标
consumed）、TTL 双限（expiresAt 且 issuedAt+600s）。命中后走正常
_handlePairRequest → addPeer(paired_at=now) → 配套 grace 补丁兜住发布竞态。
- 操作流程：machine 上随机生成 token 写文件 → buildQRUri(token, epk, name, room)
  生成 URI → App 粘贴/扫码 → 10 分钟内有效。
- 副本：kali /opt/.../dist/pairing/qr.js（~/.pi 软链同源）；mibook 同路径。
- 源码同步: pi-extension/src/pairing/qr.ts（consumeToken 回退块 + fs/os/path import）。
- 生效：重启承载 pi 会话 / supervisord。回滚：cp qr.js.bak qr.js。
- 安全评估：token 仍为 16B 随机、一次性、≤10 分钟；文件仅 operator 可写。

## 2026-11-13 08:50 App v1.2.1+9（本地构建）三项修复
源码 ~/sbox/CLiLde/remote_pi/app（版本 1.2.1+9，pubspec:19）。构建
`~/flutter/bin/flutter build apk` → adb install -r 双机（.111/.237）已装。
1) 滚动空白（重复 ValueKey）：host 对一条 assistant 回复的每个 text block
   发一条 agent_message 且 in_reply_to 全同（pi-extension index.ts:5046）；
   app 行 id=inReplyTo（sync_service.dart _convertHistory）→ chat 列表
   ValueKey(msg.id) 撞 key → 滚动旧项时 SliverList element 异常 → 空白。
   修复：_convertHistory 加段计数器，第 2..n 块 id 追加 #seg<n>；同步
   幂等重放不受影响（测试锁定）。
2) 配对码解析失败静默吞（死开关）：pairing_viewmodel.onQrScanned 解析失败
   原 `return`（pairing_page._scannerActive gate 永久 false → 后续提交全无效，
   仅 App 重启可恢复）。修复：emit PairingError('无法识别的配对码…', canRetry)
   → 错误视图 + 重试按钮重建扫码态（实机验证闭环）。
3) 标题颜色：agent_markdown.dart heading() colors.text → colors.heading；
   app_colors.dart 新增 heading token（dark #FF9457 / light #C2410C，
   构造器+copyWith+lerp 全链）。
- host 侧配套：两机 systemd unit 加 Environment=REMOTE_PI_SYNC_LIMIT=200
  （默认 30 事件导致工具密集会话只剩 1-2 条可见消息）。kali 只 reload 未重启
  （承载本会话，下次自然重启生效）；mibook 已重启，新 daemon 已带 env。
- 测试：pairing_viewmodel_test invalid-QR 用例改为锁定新行为（报错+重试恢复）；
  sync_service_test 新增重复 in_reply_to 去重+幂等回归用例（32/32 过）。
- 遗留：A1 pair 成功后同步 await mesh publish（需 DI 重排，机器端 grace 已兜）；
  truncated 标志未消费（App 无提示）；kali CLI 软链缺兄弟包；App 扫码路径未实测。

## 2026-11-13 19:25 App v1.2.2→v1.2.4+12 + pi-extension 收尾（commit 8ee4f591 / cbe8d99c）
源码 ~/sbox/CLiLde/remote_pi（kali 工作树已全部提交，clean）。
**pi-extension（8ee4f591）**：self_revoke 120s 宽限 + headless pending-pair-token
文件回退（本表上方两条 2026-11-12/13 条目的源码归档提交）。
**app（cbe8d99c，pubspec 1.2.3+11→1.2.4+12）**：
1) 扫码器迁移：mobile_scanner → flutter_zxing ^3.1.1（配对页+onboarding pair_step
   两个入口）。原因：多机型 MLKit registrar NoSuchMethodException→NPE（厂商归因
   未证实，不作结论）；zxing 零 Google 依赖，.212/.237 实机相机+识别通过。
2) 多房间未读角标（LOCAL 20261113-4/-9/-10/-11 全链）：
   - UnreadStore（Hive rp_v2/unread.hive，键 epk:room，preview≤80，cap 999）
     → HomeViewModel.changes → SessionTile 头像右上角角标（描边+阴影，99+ 截断），
     打开会话即清（activate 先 clear 再同房早退）。
   - BackgroundFrame.sender（relay outer.peer）贯穿 ws_transport/channel/
     peer_channel/pair_request_flow，跨 peer 房间归因正确。
   - SyncService 计数活跃 turn：agent_chunk 正文增量按 (epk,room,turn) 缓冲
     （thinking 跳过），agent_done 收口记录一条，done-only 兜底 '(new message)'；
     旧 AgentMessage 路径保留。
   - LOCAL11 断连窗口修复：_onStatus 改为仅 channel 对象变化时重绑订阅
     （identity gate）。原实现每个状态事件都取消订阅 → broadcast 流无监听者
     时事件蒸发 → 跨 StatusRetrying 窗口的 turn 丢全部 chunk 只剩 done
     （preview 退化为 '(new message)'）。worker 诊断（decode 接缝 6/6 无罪、
     relay 对称无罪）+ 回归测试锁定。
   - connection_manager.adopt 仅在旧 channel ≠ 新 channel 时 close（重放
     adopt 不再杀活流）；channel.close() 3s 防挂超时保留。
3) 历史截断 banner：_truncatedRooms + truncatedChanges 仅翻转时发（误
   checkout 丢失后重建）；_convertHistory #seg 去重恢复（确定性）。
**真机验证（.237 荣耀 Magic5，debug 包）**：unread.hive 0→记录（真实 preview
如 'mibook Agent Zcode deepseek-v4.1-flash…'）→ 首页角标渲染 → 打开清除，
全链闭环；两 daemon 轮 + kali 会话轮均复现。
**测试基线（如实记录）**：sync_service 37/37；全量 552 通过 + 2 失败：darwin
SoundLevelScale（Linux host 预存基线失败）+ connection_manager rooms 偶发
flaky（isolate 重跑通过）；analyze 71 条全 info（deprecation 类）。
**遗留**：extension 侧发送队列/原子 attach（诊断 artifact 候选②）未做；
.111 装机配对等 adb 端口；断连窗口修复的实际效果待日常使用观察。

## 2026-11-13 19:40 .111/.212 补装 v1.2.4+12 debug 包
- .212 (OnePlus6T, :5555)：安装 Success，启动后 Relay 已连接，rp_v2 正常初始化，
  3 个 mibook 房间在线（RainGrok/YUNXI/Zcode），配对状态保留无需重扫。
- .111 (:42113)：安装 Success，启动后 Relay 已连接，13 会话（kali+mibook 双配对
  均保留），unread.hive 已建（0 字节正常）。至此三机 (.212/.111/.237) 全部
  运行 v1.2.4+12。此前"遗留：.111 等端口/.212 需重装"两项完成。

## pi-usage-panel（2026-11-15）
跨机 token/usage 只读面板，单文件零依赖，不碰 remote-pi dist。
- 本文件 `patches/pi-usage-panel.js`：`--serve`=面板(127.0.0.1:18789)，`--json`=collector(SSH 拉取用)
- 已部署 Mi-Book 同路径 `~/.pi/remote-pi/patches/pi-usage-panel.js`（collector 模式，由本机经 ssh mibook 拉取，30s 缓存）
- 数据源：`~/.pi/agent/sessions/<proj>/<ts>_<uuid>.jsonl` 顶层文件（自动排除 subagent-artifacts/嵌套 run 目录），近 30 天
- supervisor 状态复用 `remote-pi/dist/daemon/control_protocol.js`（{op:"status"}，缺失则原始 JSON 行降级）
- 启动：`cd ~/.pi/remote-pi/patches && nohup node pi-usage-panel.js --serve > pi-usage-panel.log 2>&1 &`
- 页面 http://127.0.0.1:18789 · API /api/report · 每 30s 自动刷新
- Mi-Book 侧无需常驻进程：本机 SSH 拉取时才执行 --json

## v2 增强（2026-11-15，P1+P2+P3）
- P1：/api/report 增加 models{}（按模型汇总）与 daily{}（按日汇总）；面板新增模型汇总表、近14日趋势条、会话行点击 → /session 会话原文页（user/assistant/💭thinking/🔧toolCall 渲染；local 前缀校验、mibook 走 ssh cat）
- P2 写入通道：POST /api/act {token,host,op,id,text,cwd}，token 在 .panel-token(0600)，错误 403；CTL_OPS 白名单 list/status/start_all/stop_all/restart_all/start/stop/restart/send/register；host=local 走 supervisor.sock，host=mibook 经 ssh --ctl b64:。--ctl 模式支持 json 或 b64: 前缀。daemon 注册为面板显式按钮触发，不自动 spawn
- P3：/api/relay 经 ssh youjia 拉 relay 的 ss established/listener + ufw status（60s 缓存）；面板加 relay 卡片
- 价目估算：usage-prices.json 可选配置，形如 {"模型子串":{"in":$/Mtok,"out":$/Mtok,"cacheRead":$/Mtok}}，未配置不估算
- 2026-11-15 观测：youjia relay 曾从 127.0.0.1:3000(pid 2308801) 变为 *:3000(pid 2421457)，疑被重启/改配置，relay 卡片可长期观察
