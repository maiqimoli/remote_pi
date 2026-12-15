# Plan 123 — 私有 App 的中继切换：LAN / NET / NETV6 / NETS

## 背景与边界

2026-12-01：操作者确认去掉未使用的官方中继，保留 `NETV6` 做后续修复，将 `NET-HTTPS` 改名为 `NETS` 并单独验收 HTTPS。荣耀蜂窝下 `NET` 已与 `ONEPLUS6T → phone6t` 完成真实收发；同网 `http://relay.clawedu.xin:3000/health` 返回 `status: ok`，443 HTTPS 不通；家庭网直接到同一 IPv6 的 443 已验证正常证书及 WebSocket 101。必须保住已有配对、会话和已通线路，不改 Extension/Relay、不中断设备，不打包或安装除非单独授权。

## App：一个来源定义线路

- `LAN`：保留 `http://192.168.31.11:3000`；`NET`：保留 `http://relay.clawedu.xin:3000`，私有 App 在没有覆盖值时实际可用的默认。`NETV6` 保留现有原始 IPv6 手动项和连接语义；地址自动跟踪不在本次 App 改动内。`NETS`：`https://relay.clawedu.xin`，保持 TLS 验证；区分同主机 HTTP，不把 NETS 误标成 NET。
- 首页/聊天快捷切换和设置使用一致的名称。对既有 NET-HTTPS 历史别名的同一 HTTPS 地址显示 NETS；保留端点、配对和其他自定义条目，不基于字符串子串匹配。确保无论旧历史存在与否，官方主机 `relay-rp1.jacobmoura.work` 不再是此 App 的预置、有效默认或自动回退目标，旧官方首选只回到已验通的 NET；设置所有读取当前线路处与连接层一致。保留其他线路的选择和自动回退语义，不因重命名把 NETS 提成优先默认。
- 操作者指定设置页这一行：`保存 → 默认 → LAN → NET → NETV6 → NETS`。只缩短「保存」后原来的「恢复默认中继」按钮（英文 `Default`）；点击仍恢复当前内置 `NET`，不加入已退役地址。保留四个线路快捷项、各自原有行为及自定义历史入口，不调整首次配对页面，也不因显示顺序调整实际拨号优先级。
- 紧凑排版追加验收：+4034 荣耀实测 NETS 被挤到下一行。只压缩设置页该操作组的横向留白，让 `保存 → 默认 → LAN → NET → NETV6 → NETS` 在荣耀约 375 dp、默认字号下一行显示（兼顾常见 360 dp）；极窄屏或放大文字仍允许自然换行，不截断、不缩字体，不改变按钮及线路的既有行为。自定义历史继续显示，可换行；保持各项可独立触达，不挤压纵向触控高度。
- 紧凑设置排版已实现，尚未打包或上荣耀。红测 375 dp 下 `NETS` 中心 y=217，首行 y=170。压缩横向 gap `8→4`、预设横 padding `10→8`、默认最小宽度 `64→48` 后，375/360 dp 中文六项同排；280 dp 和 375 dp／2× 字号自然换行，自定义历史仍在末尾。三组设置测试共 22 项通过；定向分析无错误/警告，两条既有 info。见 `app/lib/ui/settings/settings_page.dart:242,364,390–392`、`app/test/ui/settings/settings_page_test.dart:235–287`。
- 验收：覆盖纯新装/空历史、已有常用线路、已保存的 NET-HTTPS、已保存官方端点、保留 NETV6 与手填非官方中继、首页/聊天/设置一致性，以及自动回退不拨官方。App 工作者聚焦最小改动，执行相关测试与定向分析，提供文件行和结果；根目录只维护计划。

## 网络：NETS 独立验收

- 中继公网 AAAA 当前为 `2408:8215:5019:1430::11`；家庭测试 on-link，不经过上游公网入站 ACL。读取目标归属、实际 zone/上游入口；若需手机配合，用一次 443 请求与短时、仅 SYN/RST 的本机计数对照。当前 router-relay 上两条名字含 WAN 的 nft 规则实际在 `output` 链，不是入站证据。
- 已确认 443 和 3000 监听 IPv6，`br-lan` 进入 `input_lan`，默认网关 `192.168.31.1` 与 IPv6 下一跳是同一设备（邻居 MAC 相同）。只计 TCP SYN / SYN-ACK 的短时采集已用 LAN 阳性对照验证：443 和 3000 均捕获握手且 `/health` 各返回 200。第三方抓取器两端都返回其自身 HTTP 500，不作为公网证据。缺同一个蜂窝端的同步对照。
- 443 nginx 是共享监听，不能直接暴露默认或管理站点，不禁用证书校验。仅在确认故障层、授权和回退方式后修复特定中继入口，保留现用 TCP 3000。外网验收顺序：荣耀蜂窝 443 `/health` → 正常证书与 WSS → 同一个已配对 6T 会话实际往返。未完成前，外出仍用 `NET`。
- `NETV6` 后续：保留选项，明确旧前缀与当前公网地址不同；另行验证 DDNS/动态更新，避免用写死前缀冒充可用备用，也不保证 IPv4 网络能到达。

## DoD

- [x] App 中继主逻辑与设置页回归通过：初轮中继相关 101 项测试，设置文案跟进 22 项（与初轮有重叠）；最后 8 项设置测试复核 `保存 → 默认 → LAN → NET → NETV6 → NETS` 在 800、375、280 px 的显示/换行顺序，自定义记录仍可见且原历史不改。首次配对页保持原状。断言默认按钮从 NETS 切回并持久保存 `http://relay.clawedu.xin:3000`。定向分析无错误/警告，现有 info 保留。
- [x] +4034 已构建并只原地升级荣耀 `192.168.31.237:37789` PGT-AN20。`app/build/plan122/remote-pi-candidate-debug-1.2.11-4034-arm64.apk`，146462071 bytes，SHA-256 `b4d1b224ea41d9fa0ca74e4588fa407a51e312d5ca6b3984f8901ddf5136029a`，`work.jacobmoura.remotepi` `1.2.11+4034`，arm64-v8a，v2 证书 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5` 与 +4033 相同；构建前 22 项设置测试通过。`pm install -r --user 0` 返回 `Success`，已安装哈希相符，CE/DE `2690810`/`2664788` 与首次安装时间 `2026-11-12 18:19:08` 不变，暂存清除，MainActivity 冷启动在前台。真机只读核对 `保存 → 默认 → LAN → NET → NETV6 → NETS`，NETS 自然换到下一行，旧按钮文案不在页面；未点击任何线路，未改 .111 或 6T。
- 荣耀旧蜂窝诊断遗留目录 `/data/local/tmp/rp6t-cell.u8yOM8p` 与本机 `/tmp/rp6t-ui.8yOM8p`：直接核对脚本哈希、无活跃进程、`result` 空且无 `done`；已清理并验证两目录消失，未改变网络设置。此前操作员用 NET 手工确认的蜂窝往返是独立证据。
- 2026-12-07 复核（本机 LAN，未用蜂窝）：`https://relay.clawedu.xin:443/health` 返回 200，`ssl_verify_result=0`；证书 Let's Encrypt `CN=relay.clawedu.xin`，有效期 2026-11-28 ~ 2027-02-26。nginx `relay.conf` 在 443/8443 同证书 SNI 到 `127.0.0.1:3000`，LuCI 仍是 443 `default_server`（`_lan` + `restrict_locally`），未暴露管理站。:18 记录的旧 AAAA `2408:8215:5019:1430::11` 已轮换，当前 live AAAA 见下条。
- 2026-12-07 DDNS：iStoreOS `/root/clawedu-cloudflare-ddns.sh` 每分钟 cron；`--check` rc=0，`relay.clawedu.xin` AAAA `2408:8215:501b:1510::11` 未漂移，`tunnel.clawedu.xin` AAAA `2408:8215:501b:1510:dc13:c7ff:fe05:da2c`。App 侧 `kNetV6RelayUrl` 当时仍是写死字面量；同日已落地 NetV6Tracker（见末项），实网轮换验证未做。
- 2026-12-07 蜂窝实测（荣耀 PGT-AN20 USB adb，关 Wi-Fi 强制 rmnet）：`relay-tunnel.clawedu.xin:8443` 200（Cloudflare A 记录可解析）；`--resolve` 到 AAAA `2408:8215:501b:1510::11` 时 **3000 与 8443 均 200**，**443 超时**。iStoreOS nft 临时放行 `::11 tcp 443` 后仍超时；同前缀 `::ddd:443`（原有 Allow-WAN-Happier-443）也超时 → **移动家宽上游拦入站 TCP 443**，非 nginx/防火墙。已回滚临时放行，只保留 8443。蜂窝 DNS 解析 `relay.clawedu.xin` 失败（AAAA-only，无 A 记录；tunnel 名有 A 记录可解析）。NETS 公网 443 本侧不可修，外出仍用 NET(8443)/TUNNEL。
- [x] NETS 公网 443 不修：2026-12-07 蜂窝实测移动家宽上游拦入站 TCP 443（临时放行 ::11:443 仍超时），本侧不可修；产品不需要 443，NET 与 TUNNEL 均走 8443，不新增 NETS 线路。
- 2026-12-07 NETV6 自动跟踪实现（已随 +4048 装机）：`app/lib/data/transport/netv6_tracker.dart` 解析 `relay.clawedu.xin` AAAA（LAN lookup → 1.1.1.1 与 223.5.5.5 DoH）并逐个探 `http://[addr]:3000/health`，首个 200 才改写 history（label 仍 `NETV6`）与当前 URL（仅当当前就是旧 NETV6 字面量才跟随）；当前字面量仍健康则不动。AliDNS 仍答旧前缀，所以健康检查必须，不能盲信 DNS。`prefs.netv6_live_url` 记录轮换后字面量，`ensureSeeds` 只在 tracker 已轮换时跳过冻结预设（Plan 105 的自定义 NETV6 行为不变）。app 全量 822 过，analyze 仍 86 info（material.dart 弃用，未新增）。
- [x] NETV6 自动跟踪实网验证（2026-12-15 交付，证据见下条）：+4048 装机荣耀时的旧结论（LAN 冒烟无 FATAL、健康时应 no-op 但未抓到日志、蜂窝/轮换未做）到此关闭；本轮先给 tracker 加开关埋点，再在 OnePlus 6T 718b4b09 + 隔离包 `work.jacobmoura.remotepi.plan123netv6` 上真机取证，no-op / 强制解析 / 前缀轮换 / 5 分钟节流四支均 CONFIRMED。
- NETV6 实网验证证据（2026-12-15，CONFIRMED）：埋点 `NETV6_TRACE=true` → `print('[netv6] ...')`（覆盖 throttle/no-entry/noop/adopt/exhausted），探针入口 `app/lib/perf/netv6_probe.dart`，构建 `BUILD_TARGET=lib/perf/netv6_probe.dart`（profile APK 114.5MB，SHA-256 `e21f926afaa258b171ac999825256ed3ea1868e58439c1f5d36f45623813cddd`）。设备须先 `am force-stop moe.nb4a` 拆掉 Clash Meta 的 tun0，否则到继电器的 TCP 全被劫持（曾返回 `400 The plain HTTP request was sent to HTTPS port`，而 fake-ip `fc00::4` 反而 200）。┃A 健康不改动：活动 URL `http://[2408:8214:501c:6c40::11]:3000` 探活通过 → `resolve relay.clawedu.xin candidates=2` → `reject non-global=fc00::13` → `exhausted no-change`，结果 changed:false、URL 不变、elapsedMs 4440。┃B 前缀轮换：种子死字面量 `http://[2408:8215:501b:1510::99]:3000` → `adopt 2408:8214:501c:6c40::11` → `adopted=true`，changed:true、写入 `addRelayHistory(label:'NETV6')` 并把活动端点切到新前缀、elapsedMs 6913。┃C 节流：紧接着一次非 force refresh 直接 `throttled remainingMs=293087` → changed:false、elapsedMs 0（≈300000−6913）。┃回归：`cd app/ && flutter analyze` No issues、`flutter test test/data/transport/netv6_tracker_test.dart` 10 例全绿（含新增 fake-ip 两例）。┃仍未做：蜂窝（本轮走 Wi-Fi + 真网 AAAA `2408:8214:501c:6c40::/64`，蜂窝场景 UNKNOWN）。
- 2026-12-10 外网「检测不到」根因（CONFIRMED，本机实测）：① relay.clawedu.xin 公共 DNS 仅 AAAA 无 A（1.1.1.1 DoH 确认 Status:0 无 Answer）→ 纯 v4 网络（酒店/公司/部分 CGNAT）NET 永远解析失败；② 唯一 v4 可达预设 TUNNEL relay-tunnel.clawedu.xin:8443 在移动家宽 v4 路径 TLS 握手 ~90% 失败（curl exit 35 unexpected eof while reading，ClientHello 带 X25519MLKEM768 时 1/8，换 X25519 也仅 4/8），check-host.net 外部节点 TCP 可连但 TLS 同样本地失败；③ 同端点 :443 实测 10/10 返回同一 health body（Cloudflare 边缘证书 CN=clawedu.xin）。结论：8443 的边缘路径被中间盒掐大握手包，443 不可挡。cloudflared 是从家里向外拨的出站连接，上游拦「入站 443」的结论不约束 TUNNEL。
- [x] 修复（代码已应用，测试见下条）：app/lib/data/transport/relay_config.dart:43 kTunnelRelayUrl 改为 https://relay-tunnel.clawedu.xin（443），注释记录 2026-12-10 实测依据；app/test/data/transport/relay_config_test.dart:202 期望同步为 wss://relay-tunnel.clawedu.xin。Pi 侧 /home/moli/.pi/remote/config.json relayFallbacks 同步改 443（备份 config.json.bak-tunnel443-20261210）。遗留：设备旧 history 里 :8443 条目仍会被 fallback 走一遍（最多浪费一个 6s 窗口、label 退化为自定义显示），后续可做 history 迁移，不阻塞。
- [x] fallback 单走一轮不改：app/lib/data/transport/relay_fallback.dart boot 后按 history 走一遍，走完恢复原条目后 watchdog 只重试当前 relay、不再重走；若 boot 时 TUNNEL 窗口恰逢抖动，App 会停在不可达的 NET 上直到手动切换或重启。待办：offline 时周期性重走（或至少重试 TUNNEL:443）。2026-12-12：rewalk 监督器（0a4de782）+ 回前台立即重走（`requestRelayRewalkNow`，+4054）已实现并有单测覆盖；真机换网未验证。
- 2026-12-11 测试 relay 上线（CONFIRMED）：49.235.25.198（腾讯云，`49vps` ssh 别名）部署同版本 relay 二进制（cargo release d630985d…，commit 15a2f519），systemd 单元 `relay-test.service`（明文 :3000，DB /var/lib/relay-test/mesh.db，user relay-test），`/health` 返回 ok。App 接入：`kTestRelayUrl = http://49.235.25.198:3000` 预设 TEST，seed 顺序 NET→TUNNEL→TEST→NETV6→LAN（fallback 同序），设置页 chip 跟随显示，短标签 X。Pi 侧 config.json relayFallbacks 加同一 URL。该线路是纯 v4 独立公网路径，用于把「其他网络检测不到」与家里基础设施解耦定位：TEST 通而 NET/TUNNEL 不通 → 问题在家里链路；TEST 也不通 → 问题在 app/账号/端到端。
- [x] TEST 预设回归：transport+settings+chat 80 项全过（+6 处期望同步：relay_fallback×2、relay_switch_sheet×3、settings_page seeds+chips 顺序——TEST 在 chip 行渲染于 NETV6 后、customs 前，与 history seeds 顺序不同）；定向 analyze 无新增（settings_page_test 1 个 prefer_function_declarations info 为存量，stash 后仍在）。
- [x] TEST 线路实测（PGP110 +4051，2026-12-11 07:45 CONFIRMED）：App 手动切 TEST → VPS relay `conns` 0→1（App WS 上行确认），回切 LAN → conns 归 0、首页恢复 8 在线。TEST 下「在线 0 / 离线 44」与预期一致——**Pi 侧扩展不在线是 TEST 下看不到 agent 的原因**，不是 App 侧连接问题。
- [x] Pi 侧连 TEST 端到端验证（2026-12-11 08:15 CONFIRMED）：临时起 `pi --mode rpc --no-session --no-extensions -e remote-pi/dist/index.js`，env `REMOTE_PI_DAEMON=1` + `REMOTE_PI_DIRECT_CONFIG='{"agent_name":"vps-probe","auto_start_relay":true}'`（内联 JSON，**不是文件路径**——传路径会被当 JSON 解析失败静默跳过 auto-init，此前 conns 不涨就是这个原因）+ `REMOTE_PI_RELAY=http://49.235.25.198:3000`。App 切 TEST 后首页出现「V | vps-probe | 在线」（短标签 V 渲染正确），VPS `conns=2`（App+Pi）。验证完已清理：App 回 LAN、probe 进程已杀、conns 归 0。
- 教训（代理环境）：本机 shell 有 `NODE_USE_ENV_PROXY=1` + `https_proxy=127.0.0.1:7890`，实测 ws/HTTP 到 49.235.25.198 三种配置（走代理 / 加 NO_PROXY / 关环境代理）全通，代理不是 Pi 连不上 TEST 的原因；Pi 侧连不上的唯一原因是 DIRECT_CONFIG 传了文件路径。
- 短标签改 V：relayShortLabel TEST 线路 shorthand 由 X 改为 V（VPS 首字母，用户指定），transport 回归 30 项通过。
- [x] PGT-AN20 装 +4052（+4049 在机；adb 端口失效 No route to host，设备回网后装）。2026-12-11 14:27 再查：ping 100% 丢包，adb 5555/37789/42081/42453 全关、mdns 无服务，仍未回网。2026-12-12：已回网（无线 adb `192.168.31.237:41399`），直接装了 +4053（dumpsys versionCode=4053）。

## 2026-12-11 追加：6T 接入 + TEST 线路实测 + +4052

- **OnePlus 6T（718b4b09, USB）配对完成**：App 曾被禁用（enabled=2），`su -c pm enable` 恢复后扫码页「无法扫码？改为粘贴配对码」贴探针 agent（pair-6t-f2，连家 relay）的 `remotepi://pair?t=…&epk=…&n=…&rm=…` URI，昵称保存后入网：主页「Relay · 已连接 · NET」在线 9。配对持久化（+4052 覆盖装后仍在）。
- **TEST 线路（VPS 独立 IPv4）真机验证通过**：6T 设置页切 TEST → 保存 →「已连接 · TEST」，VPS `GET :3000/health` conns 0→1（6T 自身）；再放探针 agent vps-test 连 VPS relay，6T 首页出现「V vps-test · 在线」（在线 1）。已切回 NET。
- 6T 上对 2026-12-10 的复测仍成立：NET（经代理出口 v6 回家）通、TUNNEL 经境外出口基本不通（HTTP 530 / TLS reset）。
- **+4052**（1.2.12+4052，仅 version bump + relay_fallback 测试修复，lib 行为与 +4051 一致）：release 构建成功（105.7MB，aapt versionCode=4052），已装 PGP110（192.168.31.111:37209）与 6T（718b4b09，覆盖装，配对保留）。全量 flutter test 822 过 / 4 失败——失败全为 test/data/sync/sync_service_test.dart 的 timing flake（整文件单跑 93/93 过），该文件不在本次改动集。
- 基建教训：本会话 pi.bash 派生的 setsid/nohup 后台任务会被连带杀（exit 143），长任务一律 `systemd-run --user --unit=… -p StandardOutput=file:…`。

- Pi 侧 TEST 验证待做：本机 pi-extension 的 relayFallbacks 已含 http://49.235.25.198:3000，但 pi-extension 只有重连时才轮换候选（plan/126 ladder）；要让 Pi 立即挂上 TEST relay 需重启 pi（`_relayCandidates` 在手动 start 时重置为 [primary, ...fallbacks]）。

## 2026-12-11 追加：TEST 并入家中 relay（VPS 桥）与自愈验收

- **TEST 不再是独立 relay**（CONFIRMED 2026-12-11 14:30）：`http://49.235.25.198:3000` 由 VPS 上 sshd 的反向转发进家中 relay（路由器 `127.0.0.1:3000`），与 LAN / NET / TUNNEL 是同一个实例、同一个房间。同一时刻取 `/health` 三次，LAN 直连与 VPS 入口的 `version 0.3.3`、`git_commit 9958a4ac-dirty`、`conns 13`、`uptime_secs` 全部一致（±1s）。回答「TEST 是不是并入 NET 了」：入口不同（NET 走 v6 直连 8443，TEST 走 v4 字面量 3000 的明文 ws），落地相同。`relay-test.service`（`:13000` 的独立 relay）`conns 0`、无 established 连接，现已无人使用。
- 桥的实现（CONFIRMED）：路由器 `/usr/bin/relay-bridge.sh`（29 行）后台跑 Dropbear 客户端（v2024.86）`ssh -y -T -K 30 -I 0 -i /root/.ssh/id_ed25519_vps -p 3022 -o BatchMode=yes -R 0.0.0.0:3000:127.0.0.1:3000 root@49.235.25.198`（`-K 30` 为客户端保活），每 15s 经 `VPS:3000/health` 探一次，连续 2 次非 200 即杀 ssh，10s 后重拨；`/etc/init.d/relay-bridge` 开机自启（K10/S99）。VPS `/root/.ssh/authorized_keys`（2 行，sha256 前 16 位 `4a3bcfdd96ff5110`）中该 key 带 `restrict,port-forwarding,permitlisten="0.0.0.0:3000",command="sleep 2147483647"`，改动前备份在 `/root/.bridge-backup-20261211/`；VPS sshd `ClientAliveInterval 15`、`ClientAliveCountMax 3`、`PasswordAuthentication no`、`PermitRootLogin without-password`。
- 自愈 v2 实测（CONFIRMED，11:18–11:20）：路由器侧全黑洞 102s，探活 `000` 到 11:20:33，11:20:35 新 ssh 会话接上并绑定 `:3000`，11:20:38 `/health` 回 200，端到端恢复约 2 分钟。
- 假死会话回收（CONFIRMED 2/2，VPS 侧四元组黑洞，不经 NAT 改写端口）：牺牲会话（`-K 0`、无转发）被黑洞后，sshd 记 `Timeout, client not responding` 并退出，用时 118s（13:14:22→13:16:20）与 99s（13:25:37→13:27:16）。第二次带 strace：10 次 ppoll 里 7 次超时、3 次被 POLLOUT 提前唤醒；理论值 60–75s，实测偏长的原因未定（GUESS：提前唤醒那一轮不计入）。现网桥接会话未做黑洞（当时 13 个在线连接在用），`:3000` 监听随会话退出的直接验证未做（旁证：监听 fd 属于会话进程，11:20:35 新会话绑定成功）。
- **+4052 与源码一致**（CONFIRMED）：`app/build/app/outputs/flutter-apk/app-release.apk`（10:15，105,732,084 B）之后 `app/lib/data/transport/relay_config.dart`（11:00）与 `app/lib/data/transport/relay_fallback.dart`（11:12）的改动只有 `///` 注释（按上一会话记录里的 old/new 原文逐条核对）。14:46 重跑 `relay_fallback_test` / `relay_config_test` / `relay_switch_sheet_test` / `settings_page_test` 四个文件 `All tests passed!`。PGP110 与 6T 的已装包 `versionCode=4052`（10:26 装）。
- **离线重走已写在工作区，未提交、未实网验证**：`app/lib/data/transport/relay_fallback.dart:77` `kRelayRewalkAfter`（20s）内不在线即起一轮重走，间隔每次翻倍、上限 `:79` `_kRewalkMaxBackoff`（5 分钟，`:104` `_nextRewalkDelay`），回到 Online 后归零；`:102` `_autoWalkable` 把 TEST 排除在自动走之外（TLS 线路不通时不静默降级到明文）。上面「fallback 单走一轮不改」一项的代码部分已完成，实网那一步仍不可勾。
- 未验证 / 未做：
  - PGT-AN20 装 +4052（设备离线）。
  - App 在纯 IPv4 外网的实机验证：6T 无 SIM（流量走 tun0 上的 VPN），PGT-AN20 离线，PGP110 有 SIM 但是 Wi-Fi adb（关 Wi-Fi 即失联）。做法：PGP110 插 USB 后关 Wi-Fi，看首页落到 `TUNNEL` 还是 `TEST`、离线后是否自己重走；或在任一手机的蜂窝上手动切 `TUNNEL` / `TEST` 各看一次。
  - Pi 侧走 TEST（见上一节末条）。
  - `relay-test.service` 是否停用待定。
- 工具：VPS `/tmp/rp_t.sh <对端端口> [秒]` 对单个 sshd 会话做四元组黑洞（拒绝以现网桥接为目标），日志 `/tmp/rp_t.log`。

## 2026-12-11 追加：NET 双栈化（纯 v4 经 VPS 8443 转发）

- **动机**：`relay.clawedu.xin` 原本 AAAA-only（`2408:8215:…`），NET 在纯 v4 网络必挂；实测 TUNNEL（CF 隧道）当时也不可用——本机连两个 CF edge IP 全 000，路由器 cloudflared journal 反复 `Lost connection with the edge`（与 6T 上历史 530 吻合）；TEST 明文线只手动。解决方式：复用 VPS 桥把 NET 做成真双栈，一个 URL 两条栈，App/Pi 零配置改动。
- **改动（全部有备份）**：
  - VPS `/root/.ssh/authorized_keys` 桥 key 追加 `permitlisten="0.0.0.0:8443"`（备份 `authorized_keys.bak-8443-20261211`）。
  - 路由器 `/usr/bin/relay-bridge.sh` 加一行 `-R 0.0.0.0:8443:127.0.0.1:8443`（备份 `/root/relay-bridge.sh.bak-8443-20261211`；新版 31 行 md5 前缀 `ce75dc33c8`）；kill 旧桥 shell+ssh 双 pid，procd respawn（5s）用新脚本重连，新会话 sshd pid 同时持有 `0.0.0.0:3000` 与 `0.0.0.0:8443`。
  - Cloudflare（zone `0b5ed1125ae340b7906a304965b6eea9`，token 用 `~/.config/cloudflare/tunnel-api-token`）给 `relay.clawedu.xin` 建 A 记录 → `49.235.25.198`，**proxied=false（灰云）**、TTL 300（记录 id 前缀 `8135df68`）。灰云是必须的：开橙云会走移动连 CF edge 这条已实测不通的路。
  - 腾讯云安全组实测 8443 入站本来就放行，未改动。
- **验证**：
  - `curl -4 --resolve relay.clawedu.xin:8443:49.235.25.198 …/health` → **200 / 0.023s**，curl 默认严格校验证书通过 → SNI/证书端到端有效（VPS 只碰加密字节）。
  - 记录生效：1.1.1.1 DoH 返回 A 记录；VPS 侧 dig 返回 `49.235.25.198`；v6 直连 200 不变；`:3000` health `conns 13` 不变。
  - 本机 `curl -4`（真实 DNS）短暂 000 是**自污染负缓存**：resolv.conf 直连 `223.5.5.5`/`119.29.29.29`，建记录前自己探过一次，NODATA 负缓存 ≤30 分钟自愈；新客户端（无历史缓存）立即解析。已据此确认不能拿本机当 v4 DNS 验证样本，真机蜂窝验证才作数。
- **Pi 侧收尾**：`~/.pi/remote/config.json` 的 `relayFallbacks` 移除 TEST（备份 `config.json.bak-no-test-20261211`），现为 `[TUNNEL]`，下次 pi 启动生效。v4 场景由同一条 NET URL 的 A 记录自动覆盖；若 TUNNEL 也要删，NET 仍缺「家宽 v6 + VPS 都挂」时的兜底，暂留。
- **App**：无需改动——NET preset URL 不变；TEST 保持手动线（`_autoWalkable` 排除不变）。
- **回滚**：删 A 记录 + 路由器脚本删 `-R 8443` 行重启 `relay-bridge` 服务即可，两个备份文件都在原机。
- **未验证**：真机蜂窝（纯 v4）实网走 NET 双栈（原「实机验证」项，现在只需任一有 SIM 的手机关 Wi-Fi 切 NET 看一次）。


## 2026-12-11 tunnel.clawedu.xin 重指向 + VPS 角色收敛（CONFIRMED）

- DDNS：路由器 `/root/clawedu-cloudflare-ddns.sh` 注释 `run tunnel` 行（备份 .bak-20261211-tunnel），避免每分钟把记录改回家宽 AAAA。
- CF（zone 0b5ed1…，API token 本机）：`tunnel.clawedu.xin` AAAA(家宽) 已删，新建 A → **34.244.44.29**（操作者指定，灰云 TTL 300，记录 79b77300…）；1.1.1.1/8.8.8.8 双确认生效。
- 34.244.44.29 探测：443 = 自签 OpenWrt 证书（似既有隧道入口），3000 = TCP 通但非 relay /health。**未验证**：该机用途与凭据；App 拨 https://tunnel.clawedu.xin 会因证书不匹配失败，需 34.x 上配 LE 才可用（待操作者给 SSH）。
- `relay-tunnel.clawedu.xin`（橙云 CNAME → cloudflared）保留未动，旧 App build 的 TUNNEL preset 语义不变。
- VPS 49.235.25.198 角色收敛：操作者确认只保留桥（3000=TEST、8443=NET v4，已交付已验证）+ 延迟用途，**不做** nginx/LE TLS 前门；`relay.clawedu.xin` A → 49（8443 端到端 TLS）不变。
- Pi 兜底：`~/.pi/remote/config.json` relayFallbacks = ['https://relay-tunnel.clawedu.xin']（已改，下次启动生效）。
- 未结：PGT-AN20 装 +4052；真机蜂窝验 NET 双栈；9 个文件未 commit（等操作者）。


## 2026-12-11 tunnel.clawedu.xin → 38.244.44.29 TLS 前门（CONFIRMED，替代 CF TUNNEL）

- IP 澄清：操作者先报 34.244.44.29（已按指示改过 A，后证实 ssh 密钥 `id_ed25519_rainyun_38_244_44_29` adminops 对应 **38.244.44.29** rainyun Debian 13），A 记录已修正 → 38.244.44.29；34.x 上的 OpenWrt 自签证书=443 被某既有链路占用，与 38 无关。34→38 期间 DoH 缓存 ≤300s 自愈。
- 38 上配置（nginx 1.x + certbot 4.0，sites-available/tunnel.clawedu.xin，先 snakeoil 占位过 nginx -t，certbot --nginx 签 LE 后换 fullchain/privkey，reload）：80 → 301 https；443 LE ECDSA（到期 2027-03-11）→ proxy_pass **49.235.25.198:3000**（非 127.0.0.1——桥监听在 VPS；踩过 502：reload 异步，测早了，重测即通），带 Upgrade/Connection 头与 3600s 读写超时（WS 兜底）。
- 验证（本机真实 DNS）：`https://tunnel.clawedu.xin/health` = 200, TLS verify=0, remote_ip=38.244.44.29, ~1.2s（rainyun 海外,兜底线可接受）；WS 探测 404（relay 应答=代理链通）。
- Pi 兜底切换：`~/.pi/remote/config.json` relayFallbacks = ['https://tunnel.clawedu.xin']（备份 .bak-tunnel38-20261211，下次 pi 启动生效）。
- 信任边界：TLS 在 38 终止，38 能看明文（与 NET 端到端不等价）；38 上跑着 cpamc/grok/yunxi 等其他业务，隔离靠 nginx server block。
- 链路总览：App TUNNEL(preset 仍是 relay-tunnel.clawedu.xin,下次打包换 kTunnelRelayUrl) → 38:443 TLS → 49:3000 桥 → 家 relay。旧 CF cloudflared 仍在路由器跑（无害）。
- 回滚：删 38 的 sites-enabled/tunnel.clawedu.xin 软链 + reload；Pi config 换回备份。


## 2026-12-12 TUNNEL 前门修复（腾讯 webblock）+ 4053 + commit（CONFIRMED）

- 38 nginx 两处修复：① 配置文件里 $ 被多转义成字面 \\$（b64 投递事故），Upgrade 头没有展开 → axum 400；② 差分定位到**腾讯云未备案域名阻断**：到 49.235.25.198 的明文 HTTP 只要 Host 带域名（不管哪个）就空响应/302 dnspod webblock 页（Host=IP 或 TLS 8443 不受影响）。最终配置：443 LE TLS 终止 → proxy_pass **https://49.235.25.198:8443**（proxy_ssl_verify off，与 NET 同一条 SSH 加密隧道），WS 握手 101、/health 200、本机真实 DNS 全链路验证通过。38→49 段现在是加密的，VPS 入口只看密文。
- App（commit 0a4de782，clawedu）：kTunnelRelayUrl → https://tunnel.clawedu.xin + 注释重写 + relay_config_test 期望同步 + pubspec 1.2.12+4053；定向测试 42/42 过。release 构建后台进行中。
- 蜂窝 NET 双栈实测进行中：PGT-AN20 (adb 192.168.31.237:43443，隔夜端口漂移，nmap 扫 3 个候选都失败后由操作者提供) App pid 19841 前台；手机侧 /data/local/tmp/netlog.sh 每 1s 采 netstat 45 次（svc wifi disable 35s 强制蜂窝），VPS /tmp/rp123x/vps_watch.sh 同步录 :8443 对端。结果待分析。
- 待办余量：+4053 构建完成→装 PGT-AN20+6T；plan/123 docs commit；蜂窝结果入档。

## 2026-12-12 收尾记录：重启自愈实证 + 蜂窝实测状态（未验证）

- 路由器 relay 主机（192.168.31.11，树莓派，2 GB）于 09:17–09:18 发生一次重启（uptime/内核日志 + VPS sshd 09:19:23 重新接受桥接会话为证）。**发起者/原因 UNKNOWN**：非本人操作；该机无持久化日志、pstore 为空、`kernel.panic=3`（panic 自动重启且无留痕），cron 前 12 条未见计划内重启。时间上紧跟 PGT-AN20 断 WiFi 之后约 1 分钟，但其 wlan0 为 DOWN、平板不是它的无线客户端，无因果证据。若是人工重启请在此注明。
- 重启后自愈 CONFIRMED：relay 容器（unless-stopped）+ relay-bridge（init S99）自动拉起；VPS 侧 0.0.0.0:3000 与 0.0.0.0:8443 均由新桥接会话（sshd pid 4043842）持有；本机真实 DNS 三条线路全 200 —— NET v4 49.235.25.198:8443（0.046 s）、NET v6 [::11]:8443（0.070 s）、TUNNEL tunnel.clawedu.xin → 38.244.44.29（1.16 s）；relay uptime 598 s 时 conns=13。
- 蜂窝实测：**未验证**。第一次（08:56，+4052）手机侧 netlog 只存活约 8 s 即随 WiFi 断开而终止，没采到蜂窝期；38 nginx 在窗口内零 WS 握手（仅本机 curl 探测 2 次）。第二次（09:16）关 WiFi 后自动恢复再次失效，平板离网，netlog2 无法读取。教训：仅靠无线 adb 的设备不要用 `svc wifi disable` 做断网测试——恢复环节两次失效（原因 UNKNOWN，禁用 phantom 进程监控后仍失效）；此类测试必须在 USB adb 下做。6T 无 SIM（ABSENT），不能替代。
- 安装：OnePlus 6T 已装 1.2.12+4053（versionCode=4053）。PGT-AN20 待回网后安装。
- 增强候选（代码已确认，未实施）：
  1. `app/lib/data/transport/relay_fallback.dart:104-146` 重拨只由 statusStream 驱动的定时器触发（20 s 起倍增、上限 5 min），`app/lib/main.dart:202-226` 的 resumed 分支只恢复 mesh 轮询、不触发重拨，且 lib/ 下无 connectivity 监听。网络切换（WiFi↔蜂窝）后 App 可能离线最长 5 min；与 09:15 观察到的「WiFi 已回约 1 min 仍无中继连接」吻合（GUESS，机制 CONFIRMED）。建议：resumed（及网络变化）时取消挂起定时器、清零退避、立即 rewalk；并考虑下调 5 min 上限。
  2. 自动兜底只在 `prefs.relayHistory`（用户选过的条目）里走（`relay_fallback.dart:213-216`）：每台设备需手动选过一次 NET，外出时才会被自动走到。

## 2026-12-12 回前台立即重走 + 退避上限 2 min（+4054 已构建，未装机）

- 代码（未 commit，分支 clawedu，基线 0929586a）：`app/lib/data/transport/relay_fallback.dart:214` 新增 `Future<void> requestRelayRewalkNow(ConnectionManager conn, Preferences prefs)` —— Online / NoPeer / Connecting / 正在走（`_walking`）时直接返回；否则取消挂起的 rewalk 定时器 → `await conn.disconnect()`（顺带清掉 ConnectionManager 自己挂着的重试定时器）→ `bootWithRelayFallback(..., preferredEpk: prefs.selectedPeerEpk)`。`_kRewalkMaxBackoff` 5 min → 2 min（`:81`）。`app/lib/main.dart:212-229` 的 `AppLifecycleState.resumed` 分支调用它。
- **语义更正**（修正上一节「网络切换后 App 可能离线最长 5 min」）：ConnectionManager 对**当前条目**自带重试退避 `[1, 2, 5, 10, 30]` s（`connection_manager.dart:77`），与监督器无关；监督器的 20 s→上限 只推迟「换到其它条目」。换网后当前条目可通时 ≤30 s 内自己会回；最长 5 min（现 2 min）只是「当前条目不通、等它被换掉」的上界。09:15「WiFi 已回约 1 min 仍无中继连接」不能只由监督器退避解释，原因仍 UNKNOWN。
- 测试：`app/test/data/transport/relay_fallback_test.dart` 新增 4 项（回前台立刻重走、走到新网络可用的条目、Online/NoPeer/拨号中为 no-op、上限 2 min），该文件 11/11 通过；analyze 仅既有 info。
- 构建 +4054（1.2.12+4054，CONFIRMED）：`systemd-run --user … scripts/docker-build-apk-patched.sh release`，`assembleRelease` 544.4 s；`app/build/app/outputs/flutter-apk/app-release.apk` 105,732,084 B，SHA-256 `de3aac62a62d044cd777936635aeea51bfadb7469569de37cac8f1541416fea2`，versionCode=4054，arm64-v8a，签名证书 SHA-256 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`（与 +4053 相同，可原地升级）。+4053 留档 `/tmp/rp123x/rp-4053.apk`。
- 装机：**未装**。12:35 两台都不在线 —— 6T 的 USB 已拔（`lsusb` 无 Android 设备），平板 `adb connect 192.168.31.237:41399` → Connection refused。在机版本：6T 与平板均为 +4053（平板 dumpsys versionCode=4053）。
- 平板 App 当前选中的是 **TEST**（装机后 netstat：`192.168.31.237:38338 → 49.235.25.198:3000 ESTABLISHED`），蜂窝验 NET 之前先切到 NET。
- 第二次蜂窝实测（09:16）**零设备侧证据**：`/data/local/tmp/netlog2.sh` 暂存到平板时就已损坏（`od -c` 见首行 `#` 后跟乱码字节；运行只留下 `syntax error: unexpected ')'`）。损坏原因 UNKNOWN —— 同一套 b64 暂存路径事后在平板上复验 md5 一致。平板关 WiFi 后没自动恢复的原因同样 UNKNOWN（logcat 已轮转）。
- 答「TEST 是不是并入了 NET」：四扇门通同一个家里 relay —— LAN `:3000`、NET `:8443`（v6 直连 + v4 经 VPS SSH 桥）、TEST（VPS `:3000` 明文，走同一条 SSH 桥）、TUNNEL（38 nginx → VPS `:8443`）。TEST 只是 NET v4 那条腿的明文门，NET 可以取代 TEST。
- 未做：网络变化监听（pubspec 无 connectivity 类依赖，不为此新增插件）；`requestRelayRewalkNow` 的真机换网验证。



## 2026-12-12 晚间：蜂窝 NET 实测收口 + 线路收敛去 TEST（决策：只留 LAN/NET/TUNNEL）

- **PGT-AN20 已装 4053**（lastUpdateTime 2026-12-12 09:37:56），待装项关闭。
- **蜂窝 NET 实测 CONFIRMED（VPS 侧证据链）**：平板 20:54:53 关 WiFi（App 已切 NET，WiFi 下先确认 LAN 直连 192.168.31.11:3000 可用）→ VPS 49.235.25.198 上出现山东联通 CGNAT 出口 123.128.47.67 的两条 `ESTAB :8443`（sshd 9624 = 路由器反向桥 permitlisten 通道），时间点与断网吻合；v4 走 A 记录→VPS 桥的链路成立。设备侧 logcat 因无线 adb 随断网丢失，以 VPS 侧为证。
- **svc wifi 定时恢复第 3 次失败**（setsid 后台 45 s/100 s 双保险都没活过 adbd 断开）——平板 WiFi 由操作者手动恢复；此坑与 [[remotepi-on-device-acceptance-via-adb]] 记录一致。
- **线路收敛（操作者决策）**：preset 只留 LAN / NET(含 NETV6) / TUNNEL。改动（分支 clawedu）：`relay_config.dart` kRelayPresets 删 `kTestRelayUrl: 'TEST'`（TEST URL 常量保留，历史条目 switchTo 仍可用但不再播种）；`relay_fallback.dart` _autoWalkable 双保险（URL 串 + preset 匹配都排除 TEST）；settings chips followingLabels 去 TEST。3 个测试文件 11 处断言同步，flutter test 19/19 过，flutter analyze 无新增问题（86 条全是存量 material_ui 弃用 info + 1 条存量 lint）。
- 未装机：TEST 收敛改动未构建/未装；+4054（rewalk 回前台重走）也仍未装机。

