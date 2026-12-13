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
   `restrict,port-forwarding,permitlisten="0.0.0.0:8443",command="sleep 2147483647"` + 路由器桥公钥
   `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKCF/ptgdW8n4beoLykfenDaVuvegygJvgUJTmTNTfjv router-relay-bridge`。
   只给 8443，不给 3000。
3. `ufw allow 8443/tcp`（原规则仅 22/80/443/59773/53512，policy DROP）。回滚 `ufw delete allow 8443/tcp`。
4. `/etc/nginx/sites-available/tunnel.clawedu.xin`：`proxy_pass https://49.235.25.198:8443` →
   `https://127.0.0.1:8443`（备份同目录 `.bak-20261213-49`）。`nginx -t` → reload nginx。
   vhost 自带 `proxy_ssl_verify off`（relay 证书 CN 是 relay.clawedu.xin，与 SNI 不符）。

### 路由器侧（192.168.31.11，iStoreOS 6.6.119 aarch64）
- 新增 `/usr/bin/relay-bridge38.sh`：`ssh -y -T -K 30 -I 0 -i /root/.ssh/id_ed25519_vps -p 22`
  → `adminops@38.244.44.29`，只 `-R 0.0.0.0:8443:127.0.0.1:8443`；
  watchdog 每 30s `curl -s -m 20 -k https://38.244.44.29:8443/health`，连续 2 次非 200 才重拨
  （海外握手 2–3s，沿用 49 那条的 15s/-m 5 窗口会误杀）。
- 新增 `/etc/init.d/relay-bridge38`（START=99 STOP=10 USE_PROCD=1，respawn 3600 5 0），已 enable + start。
- `/root/.ssh/known_hosts` 追加 38 的 ed25519 host key
  `AAAAC3NzaC1lZDI1NTE5AAAAIIVS17UhmEcNBUT4YlmRzpmee9n626smWfjEpA6YbA28`。
- 49 那条 `relay-bridge` **未动**、仍 enabled：NET v4 目前仍走 49，DNS 未改。

## 实测数据（家里，curl --noproxy '*'）

| 路径 | TLS 握手 | total |
|---|---|---|
| `49.235.25.198:8443`（国内直连桥，NET v4 现状） | 0.010s | **0.017–0.022s** |
| `38.244.44.29:8443`（海外 ssh 桥，端到端 TLS） | 1.49–3.04s | **2.3–5.0s** |
| `tunnel.clawedu.xin` 改前（38→49:8443→家） | 0.38–0.43s | 1.12–2.44s |
| `tunnel.clawedu.xin` 改后（38→127.0.0.1:8443→家） | 0.38–0.44s | 2.3–3.2s |

即：38 当 v4 前门约比 49 慢 **150 倍**；TUNNEL 因为少了一跳（不再经腾讯云）但后段变成跨洋 ssh，
总时间反而涨了约 2 倍。两条都 200，功能通、延迟差。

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

## 未决 / 下一步

- [ ] 49 的到期日与续费价：如果只差十几块，续下来继续当 v4 前门 + 承载 relay-test / p2wlan-live-*。
- [ ] `relay-test.service`、`p2wlan-live-control.service`、`p2wlan-live-relay.service` 是否还要保留（与 49 同生共死）。
- [ ] 若确定不续 49：`relay.clawedu.xin` 的 A 记录改 38（接受 2–5s），或直接下掉 NET v4 道，
      让 TUNNEL / NETV6 / LAN 覆盖；同时改 `relay-bridge.sh` 的探活与 `-R 3000`，再停 49 桥。
- [ ] app 侧：relay history 里的 TEST chip 长按删除；`kTestRelayUrl` 字面量可留（不参与 walk）。
