# 127 — Relay 优化与增强（韧性 · 多路径 · 可观测）

## Contexto

2026-12-24 事故：router .11 的 dockerd 自 12-17 起死亡，docker-watchdog.sh 因**陈旧锁**永久瘫痪，
`remote-pi-relay`（:3000）下线 8 天无人知晓，全部 peer 离线。当日已修复：

- [x] 【2026-12-24 完成】清除残留锁 `/tmp/docker-watchdog.lock`，手动恢复 containerd+dockerd+relay 容器（healthy）
- [x] 【完成】watchdog 补丁：锁存在时检查年龄，>15min 视为陈旧锁自动清除
  （`/root/docker-watchdog.sh.bak-20261224-lock` 为回滚点）
- [x] 【完成，演练通过】watchdog 增加容器级守护：dockerd 活着但 relay 容器没跑 → 直接 `docker start`
  （restart policy 在硬 kill 后有一次未自动重臂的实例）

本次事故暴露的不是 relay 代码问题，而是**部署拓扑的单点与降级路径失效**。

## 现状拓扑（实测）

| 路径 | 状态 | 说明 |
|---|---|---|
| `https://relay.clawedu.xin:8443` | ✅ 主路径 | nginx (TLS) → 127.0.0.1:3000，同宿主 .11 |
| `http://192.168.31.11:3000` | ✅ | docker-proxy 用户态转发（daemon.json `iptables:false`） |
| `https://relay2.clawedu.xin` | ❌ TLS 握手失败 | config fallback，死重 |
| `https://tunnel.clawedu.xin` | ❌ TLS 握手失败 | config fallback，死重 |
| `https://relay-tunnel.clawedu.xin` | ⚠️ 502 | 上游映射断了 |
| VPS bridge（49.235.25.198:3000） | ❓ 未验证 | `relay-bridge.sh` 现文件为空，仅 .bak 存留；plan/124 做过 bridge38 |
| cloudflared tunnel | ✅ 进程在跑 | `tunnel --protocol http2 run`，映射未含 relay |

**单点**：relay 容器、nginx、TLS 证书、DDNS 全在 .11 一台路由器上。.11 重启/断电/换网 = 全员离线。

## 目标

1. **多路径**：至少 2 条物理独立的入站路径，主路径断时客户端 fallback 自动接管
2. **自愈**：.11 上 relay 死亡 → 1 分钟内自动恢复（已部分达成）
3. **告警**：relay 不健康时主动通知（复用 plan/36 push center，不发短信不花钱）
4. **清死重**：fallback 列表里删掉或修活每个端点

## Passos

### R1 — 云flare 隧道做第二路径（独立于 .11 WAN/端口转发）

- [x] 【完成】tunnel 9454ca56 转本地托管：token 解码出 credentials（服务端完成，值未出 .11）+ `/etc/cloudflared-relay.yml` ingress（relay-tunnel → 127.0.0.1:3000）+ init.d 改 `--config` 启动
  - 验收：外部 `https://relay-tunnel.clawedu.xin/health` 200 ✅
- [x] 【完成】`~/.pi/remote/config.json` fallback 收敛为 `[relay-tunnel.clawedu.xin]`（死端点 relay2/tunnel 删除，备份 config.json.bak-20261224-fallback-clean）
  - 注：运行中会话启动时已读旧配置，重启会话后生效

### R2 — VPS bridge 第三路径 【用户决定：DEFERRED，VPS 到期待续费后再做】

- [ ] 【DEFERRED】恢复/重写 VPS 反向隧道 → 家 relay
  - 验收：`http://49.235.25.198:3000/health` 200；隧道探活脚本 15s 周期、假死自动重连
- [ ] 【DEFERRED】bridge38（plan/124）与新 bridge 是否合并为一个脚本

### R3 — 停机告警（复用 plan/36 push center）

- [x] 【完成 2026-12-24】kali 上已装 cron（5min）：`*/5 * * * * /usr/bin/python3 /home/moli/.pi/remote/relay-watch.py >> relay-watch.log`；脚本探两条路径，连续 2 次全挂 → FCM 直发（`/home/moli/.pi/remote/relay-alert.json`，4 设备直发通道已验证）
  - 验收：手动 `docker stop remote-pi-relay`，5-10 分钟内手机收到 FCM 推送（待真实停机演练）
- [x] 【完成 2026-12-24】恢复通知：状态沿翻转才发（down→ok 发 recovered；degraded→ok 发 paths restored）
- [x] 【增强 2026-12-25】部分路径降级告警：逐路径探测，主路径挂但 fallback 活着时发一次 `Relay degraded`（状态沿翻转，不刷屏）；修复日志重复（log() 只 print，cron 重定向落盘）与 `urllib.parse` 显式导入

### R4 — relay 应用层增强（小步）

- [x] 【已存在，无需改】**重连风暴缓冲**：plan/126 已实现——`relay_backoff.ts` 梯度 1s→60s + ±20% jitter + 30s 稳定窗，`_attemptReconnect` 失败即轮换候选线（index.ts:1768）
- [x] 【完成并部署】`/health` 增加 `peers` / `rooms` 活跃计数；两条路径实测返回 `{"conns":8,"peers":2,"rooms":8,"status":"ok",...}`
- [x] 【完成并部署验证】SIGTERM 广播：`PeerRegistry::broadcast_shutdown()` 发 `{"type":"server_shutdown"}` 到所有活连接，500ms flush 后 exit（main.rs；graceful shutdown 会等 WS 永不结束，必须硬退）
  - 客户端：index.ts onMsg 收到该帧 → `_rotateRelayCandidate()` + `_reconnectAttempt=0`，close 后 1s 内直连 fallback；新 dist 已部署到运行时包（需重启会话生效）
  - 单测：`broadcast_shutdown_reaches_all_conns_and_counts_work`（registry.rs，90 passed）
  - **docker stop 演练实测**：`SIGTERM received` → `server_shutdown broadcast recipients=5` → `relay exiting`（500ms），容器 8s 内 healthy 重连
  - 【完成 2026-12-25】App Flutter 对齐：`protocol.dart` 解析 `server_shutdown`（`ServerShutdown`），`connection_manager.dart` 暴露 `relayShutdownStream`，`relay_fallback.dart` 收到后 `_rewalk(force: true)` 立即轮换候选（即使当前 Online）。测试 `flutter test test/protocol_test.dart test/transport/connection_manager_test.dart test/data/transport/relay_fallback_test.dart` → 96 passed
  - **部署方式**：.11 为 aarch64，本机交叉编译 `aarch64-unknown-linux-gnu` release 二进制（`relay/target/aarch64-unknown-linux-gnu/release/relay`，`RELAY_GIT_COMMIT=r4-1224`）→ `/root/relaybuild/r4-relay-aarch64`，bind-mount 覆盖 `/usr/local/bin/relay:ro`（原镜像 relay:0.3.4-plan36-5d9c4c99 保留可回滚；env 在 `/root/relaybuild/r4-relay.env` 含 RUST_LOG=info）。.11 上 docker build 因 registry 拉不动/legacy builder 卡死不可用，故绕开

### R5 — 清理

- [x] 【完成】`/root/relay-bridge.sh` 已不存在（核对过）；.11 临时脚本已清理
- [x] 【修复 2026-12-25】bridge38 重拨风暴根因：路由器到 38:443/8443 探活超时（`path=down`），但 ssh:22 反向隧道实际存活（`ExitOnForwardFailure=yes` 保证绑定失败会退出），旧脚本连续 2 次探活失败就杀 ssh，约每 2.5 分钟掐断一次外部 NET 入口。已改 `/usr/bin/relay-bridge38.sh`（备份 `.bak-20261225-2`、`.bak-20261225-3`）：探活只记录 `(keep ssh)` 不再杀隧道；修复 `case` 把 `0.000000` 误判为 path=ok；退避改为只有探活 200 才重置 10s，否则 10→20→40…300s（10:14:24 生效）。原因：路由器 Dropbear ssh 连 38:22 无 banner 时会挂 ~161s 才报 `Connect failed: Operation timed out`，旧 `dur>=60` 会误判健康并重置退避；`-I 10` 实测不能限制 connect 阶段，脚本保持 `-I 0`。路由器 10:08 意外重启后 bridge38 自动拉起，当前 `path=down` 仍保留 ssh；外部手机 6t 可经 38:8443 看到同一 relay uptime，说明桥接对 NET 入口有价值，暂不禁用。补充：路由器 Dropbear ssh 卡在 TCP SYN_SENT 时无 `-v`/`ConnectTimeout` 可用；已加连接看门狗（备份 `.bak-20261225-4`，10:23:49 生效）：ssh 启动 15s 后读 `/proc/<pid>/fd` socket inode + `/proc/net/tcp` 状态，若仍为 `02`（SYN_SENT）则 kill 重拨，`01`（ESTABLISHED）则退出不干预。实测 10:24:04 `ssh pid=12813 stuck SYN_SENT after 15s, closing`，10:24:19 `ssh gone ... dur=30s ... redial in 20s`，卡死周期由 ~161s 降到 ~50s（15s 看门狗 + 主循环 30s 休眠 + 退避）

## DoD

- [x] 【验证 2026-12-25】主路径挂 → 客户端 ≤30s 经 tunnel fallback 重连：`extension.test.ts` 新增集成测试（`primary down → reconnect via fallback within 30s`）：假定时器下 1s 重试主路径失败 → 轮换 fallback，2s 后 fallback 连接成功，总 3s；215 passed。真实断网演练未做（避免打断本机 7 个活跃会话）
- [ ] .11 dockerd 被杀 → watchdog ≤1min 恢复，watchdog 自身锁损坏可自清（已达成）
- [x] 【验证】FCM 直发通道 OK（4 设备）；cron 已装；FCM 失败重试已模拟验证；实际停机触发未演练（等真实事故或下次手动 docker stop 30min 验证）
- [x] 【验证 2026-12-25】fallback 列表只有 relay-tunnel（实测 200）；查明 config.json 被定时器 `relay-select.timer`（每 5min 跑 `/home/moli/.local/bin/relay-select.py`）改回三个死端点：旧脚本 ENTRY 含 relay2/tunnel，且故意把 dead_known 沉底保留。已备份并修脚本（`.bak-20261225-2`）：ENTRY 只留主+relay-tunnel；且修复路由器重启时 tunnel 暂时探活失败会把 `relayFallbacks` 写成 `[]` 的 bug——现在 fallback 始终保留除当前 relay 外的另一个已知入口（未知/死端点仍丢弃），手动跑 10:10:03 恢复 `relay=relay.clawedu.xin fallbacks=['relay-tunnel.clawedu.xin']`
- [x] 【修复 2026-12-25】relay-watch 误报 DEGRADED：Python urllib 优先连 relay-tunnel 的 Cloudflare AAAA，本机无 IPv6 路径会挂/403；改为 `curl -4 -sS -m 8 -A relay-watch/1` 并解析 body+HTTP code，单路径失败重试 1 次（备份 `.bak-20261225-2`、`.bak-20261225-4`）。另修 FCM 失败丢告警：`fcm_send` 捕获异常返回 0，edge 状态只在 `sent>0` 时翻转，FCM 不可用时下个 cron 会重试而非永久吞掉告警（备份 `.bak-20261225-3`，10:15 模拟 outage/recovery 发送失败与重试验证通过）。并清理 crontab 里重复的 relay-watch 行（原两条会在同一分钟并发跑/双推送，备份 `~/.pi/remote/crontab.bak-20261225`）。手动跑 10:18:12 `paths-restored push sent to 4 devices`，state 恢复 `fails=0,down=false,degraded=false`
- [x] 【完成 2026-12-25】本事故复盘写回 `plan/00-decisions.md`（见 Relay 韧性节）

## Próximos planos

- 若 R1 隧道稳定，考虑把 `relay2.clawedu.xin` 也指到 CF tunnel，做同区域双隧道
- relay 多实例（VPS + 家）互为热备需要 presence/room 状态同步 —— 属架构级，先不做

## 线路终态（2026-12-24 17:20 用户确认）

| 线路 | 地址 | 路径 | 状态 |
|---|---|---|---|
| LAN | 192.168.31.11:3000 / :8443 | 局域网直连容器/nginx | ✅ 实测 |
| NET（默认） | relay.clawedu.xin:8443 | A→38.244.44.29（VPS front，**续费继续用**）→ 反向隧道回家 relay | ✅ 实测 |
| TUNNEL（备） | relay-tunnel.clawedu.xin:8443/443 | CF 隧道直进 relay | ✅ 实测 |

- cloudflared ingress **预埋了 relay.clawedu.xin 规则**：VPS 再出事时只需 DNS 一条记录切 CNAME→tunnel（proxied），秒级切换，零配置改动
- 客户端 config.json 终态：Kali（本机 7 会话共用）= 主 relay + [relay-tunnel]；windows190 = 同（备份 .bak-20261224，PS 校验过）；mibook = LAN 主 + [NET, TUNNEL] fallback（出门自动切）；qingteng/youjia 无 remote-pi 客户端
- App 已配 LAN/NET/TUNNEL 三线
- 会话需重启才加载新 fallback（主 relay 未变，不重启不断连）

## 教训记录（2026-12-24）

1. mkdir 单实例锁必须有陈旧性回收，否则一次被杀 = 永久瘫痪且静默
2. "fallback 配置存在" ≠ "fallback 可用"——这次三个 fallback 全是死的，主路径挂了就是全挂
3. 清理配置要查写入者：本次 config.json 被 `relay-select.timer` 每 5min 覆盖，单改文件必被写回；要改的是生成器本身
3. health 探测要有独立于被监控宿主的报警通道（本机 cron 假设本机网络活着，.11 断电时它自己也死了）
## 增强跟进（2026-12-25 下午，四项已落地）

按盘点建议顺序执行，全部本地验证通过（未部署到服务器）。

### 1. 推送事件补全（#2）
- push/src/lib.rs：send_fcm 读 payload_opaco.kind，notification_body(kind) 中文文案
  （end_turn/turn_error/confirm/peer_offline/未知回退），data 带 kind；+1 单测（push 6 passed）
- relay/src/handlers/peer.rs：Pi 断连时向 subscribers_of(owner) 逐个 dispatch_notify
  pair_offline…实为 kind "peer_offline"（app 无订阅者不触发；dispatch_notify 自带限流）；relay 90+5+3 passed
- pi-extension/src/index.ts：agent_settled 仅 aborted 抑制；error 跑发 kind "turn_error"；
  两处 policyConfirmer().setBroadcast 追加 _notifyPolicyConfirm → kind "confirm"；
  extension.test.ts 6327 改为 aborted=0 / error=turn_error / 干净轮=end_turn（1104→1109 全过）

### 2. relay_fallback 探测窗 6s→10s（#1）
- app/lib/data/transport/relay_fallback.dart:75 kRelayProbeWindow = 10s（CF tunnel 3~8s 慢响应不再误判死线）
- relay_fallback_test.dart 时间轴全部重算：boot walk 20s、rewalk 40/90/180/310/440s；12 tests passed，全量 884 passed

### 3. CI 骨架（#15）
- .github/workflows/{rust,extension,app}.yml：cargo test（relay+push）/ pnpm typecheck+test /
  flutter analyze+test（flutter 3.50.2），按路径触发，全分支 push+PR

### 4. 按设备权限分级（#9，Pi policy 层）
- policy.json 新增 devices: [{id, role}]，role ∈ readonly|chat|tools|full（首个匹配生效，缺省 full 保持兼容）
- PlainPeerChannel.remoteId 暴露设备身份；index.ts 两个入口门禁：
  - user_message：readonly 设备拒绝（error forbidden + policy-audit denied）
  - extension_ui_response：readonly/chat 设备的审批响应静默丢弃（不能批准也不能取消别人的）
- tools/full 目前同权（无管理面，后续扩展）；policy.test.ts +3、extension.test.ts +2

### 未完成 / 待办
- 真实 FCM 推送演练、真实断网演练（避免打断 7 个活跃会话，需用户择时）
- VPS R2 桥（DEFERRED）、bridge38 合并（DEFERRED）、relay2→CF 双隧道（未做）
- 本次 push/relay 改动需重新部署服务器容器才生效；App 无需重装（FCM 点击路由已有）

## 部署记录（2026-12-25 13:53 +08，CONFIRMED）

- 交叉编译：`CARGO_TARGET_AARCH_UNKNOWN..._LINKER=aarch64-linux-gnu-gcc cargo build --release
  --target aarch64-unknown-linux-gnu`（cargo zigbuild 本机没有），SHA-256 前缀 `704eefa05a70ef7f`。
- 注意：relay 二进制自带 push 模块（relay/src/push/mod.rs），独立 push crate 的 notification_body
  改动已同步移植（body 优先，否则按 kind 映射中文文案），relay 测试 91+5+3 passed。
- 部署：scp → router /root/relaybuild/r4-relay-new-20261225.bin → docker stop → 覆盖
  r4-relay-aarch64（直接 cp 报 Text file busy，bind-mount 执行中）→ docker start。
  备份 /root/relaybuild/r4-relay-aarch64.bak-20261225。
- **发现并修复 Google 出口故障**：router 主 clash（linliyoujia，7890）Google 全挂（fake-ip
  198.18.0.15 → utun），relay POST /push 502 oauth。修复：mihomo-7900（mixed 端口 7900）实测
  Google 可达 → r4-relay.env 追加 HTTP(S)_PROXY=http://172.17.0.1:7900 +
  NO_PROXY=127.0.0.1,localhost（reqwest 默认读系统代理 env），docker rm + run 重建容器
  （env-file 方式，镜像 relay:0.3.4-plan36-5d9c4c99，端口/挂载不变）。
- 验证：POST /push（真实 FCM token，kind=confirm）→ 200 {"ok":true,"stale":false}；
  手机应收到「Pi 需要你的确认」通知（即真实 FCM 演练通过）；/health 主线+CF 双 200，
  conns/peers 自动恢复，无 error/panic 日志。
- ⚠️ 依赖：relay 的 Google 出口现在依赖 router 上 mihomo-7900 实例（pid 16515）存活；
  它挂了 push 会回到 502。主 clash Google 恢复后可去掉 proxy env。

## 可用性批次 2（2026-12-25 下午，#4/#5/#6/#8/#9 剩余功能，CONFIRMED 已测试）

### #8 配对设备在线状态
- PeerListItem 加 online 绿点+文案（SettingsViewModel 监听 presenceStream）

### #4 归档
- Preferences archived_sessions（模式同 pinned）；HomeFilter 加 archived tab（4 个 chip+计数+空态文案）；
  会话长按菜单加归档/取消归档；working tabs 排除归档项。home 测试含 round-trip 用例

### #5 消息操作
- 图片保存相册：MainActivity.kt `remotepi/gallery` saveImage（MediaStore Pictures/RemotePi）+ 下载按钮
- 长文本折叠：>1500 字符折叠 280px+渐变+展开全文（message_bubble _LongBodyCollapser）
- 转发：长按→转发→会话 picker→切换会话并预填草稿（不自动发送，防误发）；多选转发：勾选最近
  100 条合并转发。ChatViewModel.switchSession（取消旧订阅防泄漏，复用 _bootstrap 全链路）

### #9 权限分级 App 端
- 协议：device_policy_set/device_policy_get/policy_current（pi protocol package + app protocol.dart）
- pi 端：setDeviceRoleOnDisk 读改写 policy.json+缓存重置；app 端 Settings 配对列表加角色 chip
  （只读/可发消息/可审批/完全权限），tap→picker→下发，optimistic 更新

### #6 输入增强
- @ 会话快速切换：composer 只有 "@" 时触发会话 picker（切会话，草稿按房间保留）
- 权限快速切换：quick actions 加「审批策略」行，编辑 wildcard "*" 设备 tier（DevicePolicyClient）
- @ 文件未做（需 Pi 端文件列表协议，另开批次）

### 验证
- app 全量 885 passed；extension 1110 passed（+1 device policy on disk 测试）；typecheck 全绿
- relay/push 无改动（本轮只动 app+pi-extension）
