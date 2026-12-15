# Plan 124 — 49.235.25.198 退役评估：38.244.44.29 当第二前门（TUNNEL 后段 + v4 兜底）

## Contexto

49.235.25.198（腾讯云，国内，ping 21ms）即将到期，它同时承担四件事：
家路由器 192.168.31.11 的 ssh -R 桥（`0.0.0.0:3000` 明文 TEST 道 + `0.0.0.0:8443` TLS，
即 NET 的 IPv4 入口 `relay.clawedu.xin` 的 A 记录）、`relay-test.service`(:13000)、
`p2wlan-live-control.service`、`p2wlan-live-relay.service`(:18081 → p2wlan-daemon 10.21.1.3:39278)。

Rainyun `38.244.44.29`（海外，ping 188ms）已有 tunnel.clawedu.xin 的 nginx 反代，是 TUNNEL 道的前门。
本次要回答的是：38 能不能接 49 的班。

**结论（实测）：38 能接 TUNNEL 后段，不能接 NET v4 前门。** 原因不是配置，是物理：
家 relay 在国内，海外前门让每个握手包多走一次 188ms，再套 ssh 的 TCP-in-TCP 把握手放大到 4–8 个 RTT。

## Estrutura（已落地的改动）

### 38 侧（adminops + 免密 sudo）
1. `/etc/ssh/sshd_config.d/50-gatewayports.conf` → `GatewayPorts clientspecified`
   （38 原本没有这行，默认 `no`，`-R 0.0.0.0:8443` 会绑失败）。`sshd -t` → reload ssh。
2. `adminops@38:~/.ssh/authorized_keys` 追加一条受限项（备份 `authorized_keys.bak-20261213`）：
   `restrict,port-forwarding,permitlisten="0.0.0.0:8443",command="cat >/dev/null"` + 路由器桥公钥
   （2026-12-14 由 `command="sleep 2147483647"` 改过来，备份 `authorized_keys.bak-20261214`：
   `sleep` 不读 stdin，会话断开后不退出，38 上堆了十几个孤儿；`cat` 靠 stdin EOF 随会话退出，
   客户端因此必须给 ssh 一个没人写的 FIFO 当 stdin，见路由器侧）
   `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKCF/ptgdW8n4beoLykfenDaVuvegygJvgUJTmTNTfjv router-relay-bridge`。
   只给 8443，不给 3000。
3. `ufw allow 8443/tcp`（原规则仅 22/80/443/59773/53512，policy DROP）。回滚 `ufw delete allow 8443/tcp`。
4. `/etc/nginx/sites-available/tunnel.clawedu.xin`：`proxy_pass https://49.235.25.198:8443` →
   `https://127.0.0.1:8443`（备份同目录 `.bak-20261213-49`）。`nginx -t` → reload nginx。
   vhost 自带 `proxy_ssl_verify off`（relay 证书 CN 是 relay.clawedu.xin，与 SNI 不符）。
5. `/etc/ssh/sshd_config.d/60-clientalive.conf`（2026-12-14）：`ClientAliveInterval 30` + `ClientAliveCountMax 3`，
   死对端 90s 内回收，`0.0.0.0:8443` 才能及时让给重拨的新会话。影响全机 sshd（默认 0 = 不探活）。
   回滚：删该文件 + `systemctl reload ssh`。

### 路由器侧（192.168.31.11，iStoreOS 6.6.119 aarch64）
- 新增 `/usr/bin/relay-bridge38.sh`：`ssh -y -T -K 30 -I 0 -i /root/.ssh/id_ed25519_vps -p 22`
  → `adminops@38.244.44.29`，只 `-R 0.0.0.0:8443:127.0.0.1:8443`；
  watchdog 每 30s `curl -s -m 20 -k https://38.244.44.29:8443/health`，连续 2 次非 200 才重拨
  （直连 TLS 握手约 0.7s、偶有 SYN 丢包；沿用 49 那条的 15s/-m 5 窗口会误杀）。
  2026-12-14 重写（旧版留作 `relay-bridge38.sh.bak-20261214`），补了旧版没有的四件事：
  `logger -t relay-bridge38` 记 `started` / `ssh up` / `probe failed`（code + streak + errormsg）/ `redial` / `ssh gone rc=`；
  阻塞命令一律 `cmd & wait $!` 并 `trap` TERM/INT（procd 的 stop/restart 能顺手收掉 ssh，不再留孤儿）；
  `-o ExitOnForwardFailure=yes`（8443 被旧会话占着时立刻退出走 10s 重试，不空跑无转发的会话）；
  stdin 接没人写的 FIFO `/tmp/relay-bridge38.in`（`exec 3<>` 后 `<&3`），配合 38 侧的 `cat`。
  04:28 再补（v4）：探活输出分段计时 `tcp= tls= total=` 与 `errormsg`，失败时附一个不经隧道的旁证（直连 `38:22` 的
  TCP 建连时间 → `path=ok tcp=…` / `path=down`），区分「到 38 的路断了」和「路通但隧道死了」；dbclient 的 stderr 落
  `/tmp/relay-bridge38.ssherr`，`ssh gone` 那行带 `why=[最后两行]`（退出原因只在这里）。
- **必须以 gid 65534（nogroup）跑**。路由器上 OpenClash 是 `fake-ip-tun` + `rule` 模式，路由器自身出站默认被 nft
  `openclash_mangle_output` 打上 mark `0x162` 送进 `utun`；38.244.44.29 不在 `china_ip_route` 里，落在 `Match` 兜底规则，
  从「FreePool」免费节点出去（12-14 抓到桥会话的 `chains=["🇭🇰 中国香港 (Hong Kong) 130","🆓 FreePool","🚀 手动选择"]`，
  38 看到的来源是东京 `202.144.192.76`，不是家宽）。OpenClash 对 `skgid 65534` 一律 `return`（它自己的核心就这么跑，
  `/etc/init.d/openclash` 里 `procd_set_param group "nogroup"`），桥照抄：`/etc/init.d/relay-bridge38` 的 `start_service`
  加 `procd_set_param user root` + `procd_set_param group nogroup`（备份 `.bak-20261214`）。删掉这两行 = 回到被接管。
  在路由器上手工验证同理：root 身份直接 `curl` 会被接管（`time_connect` 0.001s 就是特征），要用
  `start-stop-daemon -S -b -c root:nogroup …` 起一个 nogroup 进程再 curl。
- 新增 `/etc/init.d/relay-bridge38`（START=99 STOP=10 USE_PROCD=1，respawn 3600 5 0），已 enable + start。
- `/root/.ssh/known_hosts` 追加 38 的 ed25519 host key
  `AAAAC3NzaC1lZDI1NTE5AAAAIIVS17UhmEcNBUT4YlmRzpmee9n626smWfjEpA6YbA28`。
- 49 那条 `relay-bridge`（`-R 3000` + `-R 8443` → `49:3022`）已于 2026-12-13 `stop` + `disable`，残留的 ssh 已 kill，
  `ubus call service list '{"name":"relay-bridge"}'` 为空。脚本文件没删（`/usr/bin/relay-bridge.sh` 及 `.v1`、
  `/root/relay-bridge.sh.bak-8443-20261211`），探活仍指向 `49:3000`：**不要再 enable**，除非把探活和 `-R` 一起改掉。

## 实测数据（家里，curl --noproxy '*'）

| 路径 | TLS 握手 | total |
|---|---|---|
| `49.235.25.198:8443`（国内直连桥，NET v4 前门，已退役） | 0.010s | **0.017–0.022s** |
| `38.244.44.29:8443`（海外 ssh 桥，端到端 TLS，**联通直连**） | 0.69–0.75s | **1.04–1.14s** |
| `tunnel.clawedu.xin`（12-14 12:12 前：38 nginx → TLS `127.0.0.1:8443` → 桥 → 家 nginx） | 0.33–0.39s | **1.05–1.15s** |
| `tunnel.clawedu.xin`（12-14 12:12 后：38 nginx → 明文 `127.0.0.1:18443` → 桥 → 家 relay :3000，单层 TLS） | 0.32–0.39s | **0.81–0.91s** |

2026-12-14 04:31 复测，5 轮 × 2 个请求全部 200：PC 用 `--interface wlan0` 绑定接口直出（绕开本机 mihomo TUN），
`tunnel` 用 `--resolve` 指到 38。到 38 的 TCP 建连 0.147–0.188s（RTT 约 150–190ms）。路由器自己的探活同量级：
`200 tcp=0.15–0.18 tls=0.71–0.76 total=1.06–1.14`。

**更正**：12-13 评估时写的「`38:8443` total 2.3–5.0s、TUNNEL 改后 2.3–3.2s、改后反而涨 2 倍」是桥流量被 OpenClash
接管、走 FreePool 免费节点时测的，不是 38 的真实表现。改直连后：38 当 v4 前门仍比 49 慢两个数量级
（约 50 倍，绝对值 1.1s），「不能接 NET v4 前门」的结论不变；TUNNEL 是 1.05–1.15s，和 12-13 的「改前 1.12–2.44s」
同一水平，没有变慢。12:12 拆掉内层 TLS 后 TUNNEL 再降到 0.81–0.91s（省约 0.25–0.3s，即内层那次 TLS 握手的 RTT）。
wrapper 探活同 步改盯真实用户路径（`--resolve tunnel.clawedu.xin:443:38 → https://tunnel.clawedu.xin/health`，
不再探 `38:8443` 那条备用 TLS）；探活失败时再看桥自己的 8443，还 200 就判 nginx 问题、不杀 ssh
（重拨救不了 nginx，只会白闪一次隧道）。

## Aceite

- [x] 38 `ss -ltn` 出现 `0.0.0.0:8443`；`curl -sk https://127.0.0.1:8443/health` = 200。
- [x] 外部 `https://38.244.44.29:8443/health` = 200，body 与家 relay 一致
      （`conns`/`git_commit`/`uptime_secs`/`version` 逐项相同）= 隧道真的通到家 relay，不是 38 本地服务。
- [x] `https://tunnel.clawedu.xin/health` = 200（后段已切 127.0.0.1:8443）。
- [x] 路由器上到 38 的 ssh 会话单实例（清理过 `restart` 遗留的孤儿会话：procd 只杀 wrapper，
      子 `ssh` 会存活并占着 8443 导致第二条绑不上；用 `/proc/<pid>/cmdline` 匹配 `38.244.44.29` 再 kill）。

## Decisões

1. **NET v4 前门必须留在国内**。要么续 49，要么换一台最便宜的国内轻量只跑 sshd 桥。
   海外前门在架构上就不适合（relay 在国内 + ssh 隧道握手放大）。
2. **TUNNEL 后段保持 38 → 127.0.0.1:8443**（不回滚到 49）：49 下线后这条本来就会断，
   现在切掉可提前验证，且不再依赖腾讯云那条链路（12-12 那次未备案域名阻断的教训）。
   代价是 TUNNEL 从 ~1.2s 变 ~2.5s；它是兜底道，可接受。回滚：把 vhost 的 proxy_pass 换回
   `https://49.235.25.198:8443` 并 reload nginx（备份在同目录）。
3. **3000 明文道随 49 一起退役**，不做迁移：它只服务 app 的 TEST 预设（`kTestRelayUrl`，
   非一等预设、不参与自动 walk）。路由器 49 那条脚本里的 `-R 3000` 到停用 49 时一起删。
4. 38 上的桥不是白做：它给 TUNNEL 一条不依赖 49 的后段，也是 v4 的最后兜底（慢但通）。

### Decisões finais（2026-12-13 用户拍板，12-13/14 执行）

上面的 1–4 是评估期的建议，最终以这里为准：

- **49 不续费**，到期即弃，不另买国内机。决定 1 作废。
- **NET v4 道下掉**：Cloudflare 上 `relay.clawedu.xin` 的 A 记录（`49.235.25.198`，id `8135df685427824468353fb67e004428`）
  已删除，NET 变 AAAA-only（`2408:8214:501c:6c40::11`；DDNS 脚本只维护 AAAA，不会把 A 建回）。
  纯 v4 网络由 TUNNEL 覆盖（`38:443` nginx → 明文 `127.0.0.1:18443` → 桥 → 家），`38:8443` 是 v4 的最后兜底（保留未删）。
  代价：v4-only 网络下 TUNNEL 握手 2–5s（原 49 直连 0.02s）。
- **TUNNEL 后段**：12-13 切到 38 → `127.0.0.1:8443`；12-14 12:12 改为 38 nginx → 明文 `127.0.0.1:18443` → 桥 → 家 relay :3000（单层 TLS）。
  当年走 `https://127.0.0.1:8443` 是为了躲腾讯对 49 明文 HTTP 的未备案域名阻断；49 退役后这个理由没了。
  `38:8443` 的端到端 TLS 转发保留作回滚，nginx 备份 `tunnel.clawedu.xin.bak-20261214-2tls`。
- **`relay-test` / `p2wlan-live-*` 不迁**，随 49 消亡。核实过没有依赖：Remote-pi 的 app / pi-extension / relay 代码、
  plan、`~/.pi/agent` 配置都不引用 `:13000`；P2WLan 本机配置的 `server_url` 是 `https://youjia.clawedu.xin`，
  源码与文档里没有 49。需要时在别处重建。
- **app 侧 TEST 预设退役**：`kTestRelayUrl` 删除，`49.235.25.198` 进 `_retiredRelayHosts`（commit `8d6d0a1d`；
  `flutter analyze` 0 issue，`flutter test` 840 全过）。

## 稳定性修复（2026-12-14）

**更正**：评估期写过「5.5 小时只重拨 1 次」，是错的。38 的 journal 里 `Accepted publickey for adminops` 显示
12-13 22:24 – 12-14 03:23 之间桥会话重建了十几次（00:32、01:05、01:30、01:34、01:40、01:42、01:55、02:18、
02:20、02:20、02:21、02:30、03:23 …），每次 = TUNNEL / v4 中断 12–130s。当时只看了路由器上 ssh 进程的
PID 递增，没看服务端。

两个结构性缺陷（都会让 8443 被占、重拨绑不上）：

- 38 侧 forced command 是 `sleep 2147483647`：无 pty 会话断开时它收不到 SIGHUP、也不读 stdin，永远不退出；
  sshd 又没开 ClientAlive（默认 0），死对端要等约 2h 的 TCP keepalive 才回收。清理时 38 上有 17 个 ppid=1 的孤儿 `sleep`。
- 路由器侧旧 wrapper 没有 trap：procd `stop`/`restart` 只杀 wrapper，子 `ssh` 变孤儿继续占着 8443；
- **桥流量本身走的是 OpenClash 免费节点**（第三个缺陷，前两个修完才暴露）：12-14 发现路由器 → 38 的 `ssh -R` 被
  `fake-ip-tun` 接管，从 FreePool 的香港免费节点出去（38 上看到的桥会话来源是东京 `202.144.192.76`，不是家宽）。
  免费节点一抖隧道就断，这最可能就是夜里十几次重建的直接原因，也是当时「38:8443 握手 1.5–3s」的来源。
  之前写「路由器 → 38 直连、不经 utun」是错的：不带 mark 的 `ip route get` 显示走 `br-lan`，但出站包实际被 nft
  打了 mark `0x162`（`ip route get 38.244.44.29 mark 0x162` → `dev utun table 354`）。修法见路由器侧的 gid nogroup。

修法即 38 侧第 2、5 项、路由器侧的重写，以及 `relay-bridge38` 以 gid nogroup 运行。验证（04:16–04:17）：

- [x] `start` → `logread` 出现 `started` / `ssh up pid=443`；38 上 `0.0.0.0:8443` 由新 sshd-session 持有，子进程是 `cat`；
      路由器 → `38:8443/health` 200（1.4–1.5s），`tunnel.clawedu.xin/health` 200（1.4–1.6s）。
- [x] `stop` → 日志 `stopping: closing ssh 443`；路由器上无 `relay-bridge38.sh` / 指向 38 的 ssh 残留；
      38 上监听立即消失、无孤儿 `cat`。`start` → 12s 内恢复 200。
- [x] 抖动的触发原因 → 最可能是桥流量被 OpenClash 接管去走免费节点（上面第三个缺陷）。旧日志缓冲只有 990 行、
      旧脚本不记日志，夜里的现场已丢，所以是「最可能」而非确证。改直连后的观测（04:24:58 切换）：
      - 第一条会话 30s 后 `rc=1` 退出（当时还是旧日志格式，没有 `why=`；同一时段直连探测有 SYN 25s 无应答、
        一次 TLS 失败），10s 后重拨，之后到 04:28:40 正常。
      - 04:28:40 换 v4 重启后自发重拨 0 次、探活失败 0 次（截至 04:43）。
      - 演练（04:36:36）：在 38 上 kill 掉桥会话的远端 `cat` → 隧道继续通了约 20s，04:36:58 dbclient 退出，
        日志 `ssh gone pid=26192 rc=143 why=[Terminated ]`，10s 后重拨，04:37:08 `ssh up`，探活回到 200（total 1.12s）。
        另起一条同样的会话单测：远端命令被杀后 dbclient 1s 内退出、stderr 就是 `Terminated`、rc=143。
        即远端侧挂掉时 TUNNEL / v4 中断约 32s 后自愈，且 `why=` 能记下原因。
      - 切换后头 40 秒直连有过一阵丢包，之后 10 轮采样全部正常：到 38 的 TCP 建连 0.147–0.187s，
        ping 0% 丢包、RTT 184–187ms。

## 未决 / 下一步

- [x] 49 续不续 → 不续（用户 2026-12-13 决定）。到期日没核实：49 的 ssh（`:3022` / `:22`）自 12-14 起连不上
      （`kex_exchange_identification: Connection closed by remote host`），要去腾讯云控制台看。
- [x] `relay-test` / `p2wlan-live-*` → 不迁，随 49 消亡。
- [x] A 记录 → 直接下掉 NET v4 道（不是改 38）；49 桥已 stop + disable。
- [x] app 侧 → TEST 预设连同 `kTestRelayUrl` 一起删了（commit `8d6d0a1d`）。设备上现装的 4060 不含这次改动，
      装下一个包后 TEST chip 在加载时自动被丢弃（`preferences.dart` 的 `isRetiredRelayUrl` 过滤），不用手动删。不为它单独出包：并进下一次发版（bump 到 1.2.14+4061；用户 12-14 决定）。
      迁移后实机复核（12-14 04:53）：6T 上现装的 4060 冷启动后首屏「Relay 已连接 NET」。该机的流量先经它自己的
      TUN 代理（fake-ip，socket 对端是 198.18.0.4:8443），设备上看不到最终出口；但 49 的 8443 已拒连，所以只能是
      经 AAAA 到家。平板当时 App 在后台，未复核。
- [x] 38 上每 10 分钟一次的 `adminops` 登录 —— **发起方已定位（12-15 09:41 现场抓源）**：PC 上的
      `grok-monitor.timer` 巡检脚本。
      现场证据（CONFIRMED）：`/tmp/w171.sh` 在节拍时刻连续 21 次采到同两条进程（09:40:53–09:41:13）：
      · pid 1546516 = `ssh -i /home/moli/.ssh/id_ed25519_rainyun_38_244_44_29 -o BatchMode=yes
        -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new -o ControlMaster=auto
        -o ControlPath=/tmp/grokmon-cm-%C -o ControlPersist=1800 -o ProxyJump=youjia
        adminops@38.244.44.29 "<cmd>"`，其中 `<cmd>` = `systemctl is-active grok2api nginx | tr '\n' ' ';
        df --output=pcent / | tail -1 | tr -d ' %'; free -m | awk '/Mem:/{print $7}'`；
      · pid 1546517 = `ssh -W [38.244.44.29]:22 youjia`（ProxyJump 的跳板子进程）。
      调用者 `check_grok.py:178` `def c_vps()`（路径 `/home/moli/Project/TimeWork/Delivery/ONE2API/Grok/grok-monitor/`）：
      `:180-184` 拼 ssh 参数、`:185-187` 非空 `ssh_proxy_jump` 则加 `-o ProxyJump=<jump>`、
      `:188-191` 目标 + 探活命令、`:192` `subprocess.run(..., timeout=40)`、
      `:193-197` 输出不足 3 段则 `time.sleep(3)` 重试一次；`:179` 注释说明复用 ControlMaster 是为
      避开 VPS 侧 SSH 握手限流。配置 `config.json:8` `"ssh_target": "adminops@38.244.44.29"`、
      `:9` `"ssh_key"`（即 PC 的 `id_ed25519_rainyun_38_244_44_29`）、`:10` `"ssh_proxy_jump": "youjia"`。
      调度 `/home/moli/.config/systemd/user/grok-monitor.timer`：`OnCalendar=*:0/10`、`AccuracySec=30s`、
      `RandomizedDelaySec=20`、`Persistent=false`；`systemctl --user list-timers --all` 实测
      `LAST 09:40:12 / NEXT 09:50:10`。这同时解释了 `:00/:10/:20` 节拍、秒数抖动与偶缺轮。
      出口 IP 轮换的解释：`ProxyJump=youjia` 走 OpenClash 免费池节点，故 `Accepted publickey` 的
      `from` 在 `123.128.47.67` 与 `80.174.118.x`/`147.45.50.220`/`162.35.179.68`/`164.37.224.239`/
      `172.245.106.236`/`79.182.55.37` 之间跳（12-15 06:00 前 6h 计数：`123.128.47.67` 21、
      `162.35.179.68` 5、`147.45.50.220` 4、`80.174.118.99` 3、`164.37.224.239` 3、`80.174.118.45` 2、
      `80.174.118.36/63`、`79.182.55.37`、`172.245.106.236` 各 1）。
      **更正此前两条结论**：①「会话寿命 < 0.3s」不成立 —— 实测该轮 09:40:53–09:41:14 共约 21s
      （ProxyJump 跳板 + 3 条远端命令 + ControlMaster 复用）；旧蹲守失败是因为在 38 上用
      `ps -u adminops` 采样，本地 `ps` 看不到远端短会话，且往返本就跨跳板。②「发起方是第三台
      持有该私钥副本的机器或程序」错误，实为本机 PC 的用户级 systemd timer。
      也**不是桥**：桥钥匙是 `SHA256:N2kquamJiHNe0ZkpnKfPteHlqNR9y289/OjPUxKghOk router-relay-bridge`
      （`restrict` + `permitlisten` 8443/18443 + `command="cat >/dev/null"`），长连，与本条无关。
- [x] 桥稳定性观察 —— **12-15 09:41 复核：健康**（此前只有 v4 上线后头 36 分钟样本，
      现已跨夜连续运行）。本轮路由器侧读数：`pgrep -f relay-bridge38.sh` → pid **18706**
      （旧记录的 25207/25232 已不存在，桥进程中途重启过，pid 请以实时 `pgrep` 为准）；
      `/tmp/relay-bridge38.code` = `200 tcp=0.167933 tls=0.469788 total=0.956391`，
      `/tmp/relay-bridge38.ssherr` 为 **0 字节**（无错误输出）；路由器 conntrack 里到 38:22 的
      连接只有 `192.168.31.11` 一条长连 ESTABLISHED（packets 30976 / 双向 5.3MB+6.4MB），
      无反复重拨。查询口径照旧：
      `sudo journalctl -u ssh | grep "Accepted publickey for adminops from 123.128.47.67"`，每次 = 一次拨号；
      再对照路由器 `logread | grep relay-bridge38` 的 `ssh gone … why=[…]` 与 `probe failed … path=` 判定原因。
      注意：现在 `123.128.47.67` 那条 grep 也会命中上面 grok-monitor 的 `adminops` 登录，读日志时按
      「寿命 <30s 且带 3 条探活命令」与「长连、桥钥匙指纹」区分。
- [x] 路由器 `logread` 只留几分钟 —— **已查明，刷屏源已变**（12-15 04:05 复核）。
      缓冲容量 `uci get system.@system[0].log_size` = **128**（KB），980 行 / 约 7 分钟（首 03:59:17 末 04:06:30），
      这是环形缓冲的容量上限，不是新的故障。旧 note 说的 mihomo-kele（pid 8660）狂刷**已不存在**：
      `logread | grep -c mihomo-kele` = 2（现 `pgrep -f mihomo-kele` 得 5129、21899）。
      当前 top 来源：kernel 260 / avahi-daemon 151 / gitea_server 136 / homesocks 73 / openvpn 69 / dnsmasq 32。
      192.168.31.30 板子走失效免费节点那条 `[TCP] dial … connect error` 本次未再出现在窗口内；
      若再出现，按「那台板的出站规则被 OpenClash 分到失效节点」处理。要延长窗口只能调 `log_size`（未做，非必要）。

- [x] 路由器自身解析 `tunnel.clawedu.xin` 为 NXDOMAIN —— **根因已查明（12-15 04:40 只读排查）**：
      dnsmasq 侧 `noresolv='1'` 且 `server='127.0.0.1#7874'`（OpenClash 的仅上游），而 OpenClash
      配置里又有 `nameserver-policy "+.clawedu.xin" → 127.0.0.1:53`（打回路由器自身 dnsmasq），
      两者构成**解析自环**：`*.clawedu.xin` 的查询在 dnsmasq 与 mihomo 之间来回打转后被判 NXDOMAIN。
      旁证：`dig @223.5.5.5 tunnel.clawedu.xin` 与 `dig @192.168.31.1` 都正确返回 `38.244.44.29`
      （只有 A 记录、无 AAAA）；LAN 内用主路由做 DNS 的客户端不受影响，桥探活走 IP 字面量也不受影响
      —— 只影响「在路由器本机上按域名解析」的场景。
      ~~修法（三种，均未实施）~~ → **12-15 10:07 已按用户授权修复，但落点不是上面三种**，见下节。
      历史方案（保留备查）：① 改 `/etc/openclash/custom/openclash_custom_hosts.list`；② 把 OpenClash
      `nameserver-policy` 的 `+.clawedu.xin` 改成直连 `223.5.5.5`；③ dnsmasq `address=/tunnel.clawedu.xin/38.244.44.29`。
- [x] **修复已经实施（12-15 10:07–10:10，用户 m04781「完成修复 192.168.31.11 吧」明确授权；此前是只读排查）**
      —— 落点：路由器 dnsmasq 的 **第二份 addn-hosts**，不是上面三种里的任何一个。
      ① 方案①被否：`/etc/openclash/custom/openclash_custom_hosts.list` 已是**死配置**
         （mtime Dec 3 08:36、内容还是旧前缀 `2408:8215:5019:1430::x`、
         `grep -rl openclash_custom_hosts /root /etc/init.d /usr/share/openclash` 无写入者），
         改它还得重启 OpenClash（影响全 LAN 出站），且完全不解决 dnsmasq 侧自环。
      ② 方案③ `address=` **试过并通过 A 查询，但被撤掉**：`address=` 对 AAAA 查询返回 **NXDOMAIN**
         （不是 NODATA）。对只查 A 的客户端无害，但严格解析器会把 NXDOMAIN 当成「域名不存在」而整体失败，
         语义不干净。
      **最终实现（两步，均为持久化 UCI，重启不丢）**：
      1. 新建静态 hosts 文件 `/etc/clawedu-tunnel.hosts`（644），内容单行 `38.244.44.29 tunnel.clawedu.xin`；
      2. `uci add_list dhcp.@dnsmasq[0].addnhosts='/etc/clawedu-tunnel.hosts'` → `uci commit dhcp` →
         `/etc/init.d/dnsmasq restart`（约 1s，远小于重启 OpenClash 的影响面）。
      改前备份：`cp -p /etc/config/dhcp /etc/config/dhcp.bak-20261215-100647`（1193 B；旧的
      `dhcp.bak-v6ra-20261120` 未动）。生成配置 `/var/etc/dnsmasq.conf.cfg01411c:17-19` 现有三行：
      `addn-hosts=/tmp/hosts`、`addn-hosts=/etc/clawedu-ddns.hosts`、`addn-hosts=/etc/clawedu-tunnel.hosts`。
      **为什么这么做**：hosts 表命中后 dnsmasq 直接权威应答，绕开 `noresolv='1'`+`server=127.0.0.1#7874`
      与 OpenClash `nameserver-policy` 的自环；且 AAAA 查询得到正常 NODATA 而非 NXDOMAIN。
      独立文件不受 `/root/clawedu-fw-sync.sh` 每分钟重写 `/etc/clawedu-ddns.hosts` 的干扰——该脚本原本
      只抓 CF 的 AAAA（白名单不含 `tunnel`），**12-15 10:12 起已扩展为同时抓 A 记录并自动维护这条
      `tunnel` 行**（见下面最后一条）。
      **验证（12-15 10:12 全绿）**：路由器 `nslookup tunnel.clawedu.xin 127.0.0.1` → `38.244.44.29`，
      AAAA → 「Non-authoritative answer:」0 条（NODATA）；PC `dig @192.168.31.11` → A `NOERROR/ANSWER:1`、
      AAAA `NOERROR/ANSWER:0`，`getent ahosts tunnel.clawedu.xin` → `38.244.44.29`（修复前两侧都是 NXDOMAIN）；
      无回归：`nslookup -type=AAAA relay.clawedu.xin 127.0.0.1` 仍 `2408:8214:501c:6c40::11`；
      桥在 dnsmasq 重启后仍健康：`/tmp/relay-bridge38.code` = `200 tcp=0.174949 tls=0.498031 total=1.025502`、
      `.ssherr` 0 字节。副作用：重启 dnsmasq 触发 udhcpc 重新续租 192.168.31.11（lease 43200），无害。
      **维护**：~~若 A 记录将来变了要手工改 hosts~~ → **已自动化**：`/root/clawedu-fw-sync.sh` 每分钟
      从 CF 拉 `type=A` 记录，匹配 `tunnel.<zone>` 且 `proxied=false`、内容只含 `[0-9.]` 的行写入
      `/etc/clawedu-tunnel.hosts`（内容不变则不写、不重启；变了才写 + 统一重启一次 dnsmasq）。
      桥探活本身走 IP 字面量，不受影响。路由器 busybox **没有 `dig`**，在路由器上验证只能用 `nslookup`。
- [x] **tunnel A 记录接入自动同步（12-15 10:12–10:13，用户 m04851「可以」授权改路由器脚本）**
      —— 改 `/root/clawedu-fw-sync.sh`（137 → 186 行）。原文件备份 `/root/clawedu-fw-sync.sh.bak-20261215-1015`
      （6067 B，原 `-rwx------`、mtime Dec 3 15:07）；新版 `-rwx------` 8011 B、md5
      `1d4e7dc5ca388b89cab1130e1957ae18`、本地/路由器 `sh -n` 均通过，用 `cat > …new` + 原子 `mv -f` 部署。
      改动三处：① AAAA hosts 块不再内联重启，只置 `dns_dirty=1`；② 新增 A 记录块（`curl … dns_records?type=A`）
      写 `tunnel_file=${TUNNEL_HOSTS_FILE:-/etc/clawedu-tunnel.hosts}`，缺记录时保留旧文件并打 warning；
      ③ 末尾按 `dns_dirty` 统一重启一次 dnsmasq（失败只 warning，不再因 `set -e` 中断）。
      **验证（三分支，全 CONFIRMED）**：① 内容不变 → `rc=0`、无任何 `[fw-sync]` 输出、两 hosts 文件
      mtime/size/md5 全不变（未重写、未重启）；② 无匹配记录（把副本的 `tunnel_host` 改成 `nope.$zone` 模拟）→
      `rc=0` 且预置的 sentinel 内容与 mtime 未变（保留旧文件）；③ 有匹配且目标文件为空（`TUNNEL_HOSTS_FILE=/tmp/pos.hosts`）→
      输出 `[fw-sync] tunnel A record -> 38.244.44.29 tunnel.clawedu.xin`，文件 32 B 644，dnsmasq pid 797 → 9792
      （**恰好一次**重启，证明 `dns_dirty` 汇总生效），之后 `nslookup tunnel.clawedu.xin 127.0.0.1` 仍 38.244.44.29。
      `--check` 模式也覆到了 A 块：6 行全 ok，末行 `tunnel.clawedu.xin ok (38.244.44.29 tunnel.clawedu.xin)`。
      桥在验证窗口内仍健康：`/tmp/relay-bridge38.code` = `200 tcp=0.173244 tls=0.474021 total=0.989422`、
      `.ssherr` 0 字节、进程 pid 25207 存活；PC `curl -k https://192.168.31.11:8443/health` → 200。
      **探活口径纠错**：桥是 `-R 0.0.0.0:8443:127.0.0.1:8443`（38 上 nginx 反代到本机 8443）+ `-R 127.0.0.1:18443:127.0.0.1:3000`；
      `18443` 是 38 侧回连端口，**路由器上不监听**，从 PC 直连 `https://38.244.44.29:18443/health` 或对应 v6 地址都是
      `TLS connect error: error:0A000126:SSL routines::unexpected eof while reading`（code=000）；对外健康检查只能用 8443
      或读脚本自写的 `/tmp/relay-bridge38.code`。
