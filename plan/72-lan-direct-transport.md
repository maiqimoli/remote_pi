# 72 — LAN 直连传输（plan/15 design，服务器半边已落地）

Date: 2026-11-22 · Status: server + PC mesh halves shipped (0c3e1bd2, PC mesh 2026-11-23)

## 目标

同一 LAN 内的手机 app / PC 与 pi 守护进程不绕公网 relay，直接走本机 WebSocket。
relay 兜底不变：直连失败自动回退 relay 通道，上层 (PlainPeerChannel) 无感。

## 设计要点（定稿）

- **认证**：复用 relay 同款 Ed25519 握手 — client hello{pubkey,room_id?,lan_addr?}
  → server challenge{nonce:b64(32)} → client auth{sig=ed25519Sign(sk, raw nonce)}。
  peer_id = base64(ed25519 vk bytes)，与 relay 一致。
- **传输**：LanServer（src/transport/lan_server.ts）是 relay 的 wire-protocol 镜像：
  envelope {peer, ct} 按 (peer_id, room|main) 路由、逐行 split("\n") 帧、
  每 25s ws.ping、presence/rooms 控制帧本地应答、room_already_open 在 hello 时拒绝
  （RelayClient._authenticate 才能抛 RoomAlreadyOpenError）。
- **上层无感**：PlainPeerChannel 构造参数宽化为 MessageSource 接口
  （on/off/send），RelayClient 与 LanServer 都满足 — 路由/pairing/加密逻辑零改动。
- **并发帧竞态（关键坑）**：ws 包把同批次到达的多帧同步派发；auth 续体要等微任务，
  期间到达的帧（客户端 connect 后立刻发的 pair_request）会丢。解法：连接 open 即挂
  单一 dispatcher，auth 帧路由到 pending resolver，注册前的帧进 pendingLines 缓冲，
  conns.add 后 flush。**这是正确性必需，不是测试特例。**
- **生命周期**：config 驱动（~/.pi/remote/config.json）：`"lan": false` 禁用、
  `"lan": <port>` 指定端口、`"lan_port"` 指定端口（默认 47500）。relay connect 前
  ensure（幂等刷新 selfRoom，端口占用时 +10 重试）；relay 连上后继续运行
  （直连与 relay 并行，relay 不再是唯一链路）；_goIdle 和两处 connect 失败路径
  teardown（ownerless 才停：_relay===null 且 _activePeers.size===0）。
- **listener 归属**：_installAutoListener 的 authority 判断对 LAN 用 identity
  （relay===_lanServer），不走 _relayLifecycleGeneration — relay close 会 bump
  generation，若走 generation 判断会误杀 LAN listener。

## 已落地（服务器半边，pi-extension 0c3e1bd2）

- src/transport/lan_server.ts（~370 行）：握手、路由、presence/rooms 应答、
  advertisedAddr()=pickLanAddress()+port（首个非 internal IPv4）。
- src/transport/peer_channel.ts：MessageSource 接口 + 参数宽化。
- src/index.ts：_lanServerPort/_stopLanServerIfOwnerless/_ensureLanServer +
  _attemptReconnect/_cmdStart 两处 connect 前接通 + hello 带 lan_addr +
  _goIdle teardown + _installAutoListener authority 分支。
- src/transport/lan_server.test.ts：6 测试，真实 RelayClient 连本地 LanServer
  （envelope 双向、自寻址 re-entry、invalid_sig、room_already_open、
  presence/rooms 应答、advertisedAddr）。全项目 853 passed | 3 skipped。
- 部署：两份安装副本 dist 已同步（drain 补丁 PATCHED_OK），daemon 重启 pid 495539。

## 已落地（PC mesh 半边，2026-11-23）

2. **PC→PC direct dial** ✅ — 新增 src/transport/lan_mesh_dial.ts：
   - LanAddrRegistry：订阅 relay presence（subscribe_presence，60s 重发自愈），
     解析 peer_online/presence.states 缓存 peer→lan_addr；peer_offline 不清缓存
     （LAN listener 常比 relay conn 活得久）。
   - LanMeshDial：一次性直连 WS（连接 3.5s / auth 5s 超时），单 dispatcher +
     auth 期缓冲（镜像 lan_server 的并发帧坑），error 帧=失败。
   - LanMeshRouter：trySend(toPc,line) — 活 socket 同步发返 true；否则异步
     warm（pending 去重 + 失败 60s 冷却）返 false，调用方回退 relay。
   - pi_forward_client.ts：PiDirectMesh 接口；sendEnvelopeToPi 先 direct.trySend
     成功即 return，否则 relay.send；acceptLine 公开直连入站；detach 解绑两端。
   - lan_server.ts：pi_envelope 路由（to_pc=self → pi_envelope_in re-entry；
     否则向匹配 conn 下发转换帧 = 3+ sibling transit）。
   - bridge.ts：siblings>0 时组装 registry+router，attach 失败/detach 全收。
   - mesh_node.ts/index.ts：自机 LanServer 上的 pi_envelope_in 喂给活跃
     bridge（_feedLanMeshLine，两处 teardown 同步清）。
3. **OuterEnvelope 同款语义** ✅ — 直连帧复用 pi_envelope/pi_envelope_in
   （OuterEnvelope 在 session/envelope 层不变，经 PiForwardClient 同一解析路径），
   无需新加密方案。

## 未落地（客户端半边，下一步）

1. **app Dart 直连**：app 端扫到 presence.lan_addr（schema peer_online/
   presence.states 已有可选字段，relay 端透传已实现）→ 尝试 ws://lan_addr 直连，
   失败回退 relay。

## 验证记录

- 服务器半边（2026-11-22）：solo tsc + 全项目 tsc 干净；6/6 LanServer 测试 +
  853 全量通过；daemon 重启后 supervisor.sock mtime 更新、log "[pi-supervisord] up"。
- PC mesh 半边（2026-11-23）：pnpm typecheck 干净；全项目 860 passed | 3 skipped
  （44 文件，含新增 lan_mesh_dial.test.ts 7 测试：registry 解析/订阅/detach、
  冷启动回退+warm 直连 e2e（真实 LanServer+RelayClient 无 mock）、无 lan_addr
  relay transit、自寻址 re-entry+坏帧忽略、死端口冷却+detach、direct 优先/
  fallback/acceptLine/detach、无 direct 兼容旧行为）。
- 会话级装配（2026-11-23，b267a55c）：mesh_node.test.ts 新增 describe
  "MeshNode LAN mesh feed" 3 测试——真实 attachCrossPcBridge 组装（LanMeshRouter
  作为 PiDirectMesh 注入 PiForwardClient + subscribe_presence 订阅 sibling）、
  feedLanMeshLine pass-through 语义（垃圾行原样到达 acceptLine、无 bridge 时
  no-op）、detachBridge 回收（router 关闭、feed 失活）。全量 863 passed | 3
  skipped（44 文件），typecheck 干净。
