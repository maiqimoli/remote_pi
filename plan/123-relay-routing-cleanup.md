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
- [ ] NETV6 自动跟踪实网验证单独交付（+4048 已装机 2026-12-07 13:06 荣耀 PGT-AN20 USB，LAN 冒烟 COLD 582ms 无 FATAL，首屏 Relay 已连接 NET、8 在线/40 离线；当前 AAAA 健康时 tracker 应 no-op，但未抓到 tracker 日志，未强制触发解析；蜂窝/前缀轮换场景未做，不可勾）。
