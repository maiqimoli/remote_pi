# 72 — LAN 直连传输（plan/15 design，服务器半边已落地）

Date: 2026-11-22 · Status: server half shipped (0c3e1bd2)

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

## 未落地（客户端半边，下一步）

1. **app Dart 直连**：app 端扫到 presence.lan_addr（schema peer_online/
   presence.states 已有可选字段，relay 端透传已实现）→ 尝试 ws://lan_addr 直连，
   失败回退 relay。
2. **PC→PC direct dial**：peer_channel 对目标 peer 探测其 lan_addr，可达则
   直连，否则走 relay（消息流经 relay 但不落公网的多余一跳）。
3. challenge 时的直发加密 OuterEnvelope 与 relay 通道同款（无需新加密方案）。

## 验证记录

- solo tsc + 全项目 tsc 干净；6/6 LanServer 测试 + 853 全量通过。
- daemon 重启后 supervisor.sock mtime 更新、log "[pi-supervisord] up"。
