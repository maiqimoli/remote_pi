# 75 — relay dual-stack bind (IPv4 + IPv6)

Date: 2026-11-23 · Status: W0 landed (code + manual LAN verification)

## 目标

本机自托管 relay 之前只绑 `0.0.0.0` → 手机在同一 IPv6 /64 内**无法**直连 PC，
必须 `adb reverse tcp:3000 tcp:3000` 才能连上（真机验证时踩到）。
本波把 relay 改成默认双栈监听，让手机走**纯 LAN 直连**（v4 或 v6 皆可），
relay 地址不再依赖 USB 隧道。

## 设计

绑定解析三级优先级（`relay/src/main.rs` `bind_listener()`）：

1. `REMOTEPI_RELAY_BIND`（显式 `host:port`）— 最高优先，绑不上就 fail（不静默回退，
   配置笔误必须炸出来）。给需要只绑某张网卡 / 某一家族的部署用。
2. `[::]:<port>` — 双栈。Linux 默认 `net.ipv6.bindv6only=0`，同一 socket 同时接受
   IPv4 与 IPv6 客户端。这是默认路径。
3. `0.0.0.0:<port>` — 没有可用 IPv6 栈的机器回退（`warn!` 记录原因），保证不退化。

其他约束：

- **不加依赖**：用字符串形式 `[::]` bind，不引入 `socket2`。
- **handler 零改动**：`relay/src/handlers/peer.rs` 只把 peer_addr 用于日志，无 IP 族分支。
- **测试不受影响**：`relay/tests/common/mod.rs` 固定 `127.0.0.1:0`。
- 启动日志改用 `listener.local_addr()`，因此会打印实际绑定形态（`[::]:3000` vs
  `0.0.0.0:3000`），部署时可直接从日志判断是否双栈。

## 验收（已通过）

- [x] `cargo fmt && cargo build --locked` 通过。
- [x] `ss -ltn` 显示 `*:3000`（通配 = 双栈），而不是 `0.0.0.0:3000`。
- [x] 本机四路 `curl /health` 全 200：`127.0.0.1`、`[::1]`、
      `[2408:8215:5019:1430::963]`、`192.168.31.169`。
- [x] **真机纯 LAN 直连**：`adb reverse --remove-all` 后手机 curl
      `[2408:8215:5019:1430::963]:3000/health` → 200，
      `192.168.31.169:3000/health` → 200。
- [x] App 内 relay 设为 `http://192.168.31.169:3000`，重启后
      `/health` conns 1→2，首页 `Relay · 已连接 · NET`、`在线 1`、
      tile `QuotaTest · GLM-5.3-Flash · P804309 · 剩3.5亿/月`。

## 排查记录：为什么最初以为是 sing-box TUN

真机验证早期把「手机连不上 `192.168.31.169:3000`」归因为手机上常驻的
sing-box TUN（`moe.nb4a`）拦截出站 v4 TCP，于是全程用 `adb reverse` 绕过。
plan/75 期间用 tcpdump 抓包，看到手机 SYN **确实到达 PC**（v6 与 v4 都有），
但没有 SYN-ACK → 丢包发生在主机侧防火墙，与 TUN 无关。

主机是**双层防火墙并存**：

- nft `table inet filter`（`/etc/nftables.conf`，手写，`chain input` policy drop，
  末尾有 `limit rate 3/minute ... log prefix "nft-input-drop: "` + `counter drop`）。
- ufw 生成的 `table ip filter` / `table ip6 filter`（`iptables -P INPUT DROP`）。

**ufw allow 写的是它自己那张表，被上游 inet filter 的 policy drop 遮蔽**
（`ufw allow ... 3100` 之后 `nft list chain inet filter input | grep 3100` 仍然为空，
手机继续超时）。手工 `nft insert rule inet filter input ... tcp dport 3100 counter accept`
插到 chain 头部后，手机 v4/v6 立刻双双 200 —— 这是确认「唯一原因是防火墙」的决定性实验。

永久修复：`/etc/nftables.conf` 增加 `trusted_v6` set（`2408:8215:5019:1430::/64`）
与两条 `tcp dport 3000 accept`（v4 走已有 `trusted_v4`，v6 走新 set），
`nft -c -f` 校验 → `systemctl restart nftables` → 确认规则落在手写白名单区。

> 注意：`relay.clawedu.xin` 只有 AAAA 记录（`2408:8215:5019:1430::11`），
> 指向**另一台机器**；本机是 `::963`。两者别混。修好双栈 + 防火墙后，
> 手机既可以用公网名（走 v6 到 .11 那台）也可以直连本机 LAN 地址。

## 已知缺口 / 后续

- [x] `/etc/nftables.conf` 里为验证临时放行过的 3100 规则可以清掉（现在正式端口是 3000）。2026-12-16 实测：3100 不在 nftables.conf（69 行手写），而在 UFW 运行时（ufw-user-input [20] 192.168.31.0/24 与 ufw6-user-input [31] 2408:8215:5019:1430::/64）。两条 `ufw delete allow … port 3100 proto tcp` 已删；`ufw status` 无 3100；nftables.conf 的 3000 v4/v6 accept 保留；本机无 3100 listener。
- [x] 清理本机遗留：曾被误认为「TUN 拦截」而一直挂着的 `adb reverse` 已移除，但 6 个 pi 进程各占 47500–47505 的 LAN listener 仍在（历史实例，非本波引入）。2026-12-16 复核：`adb reverse --list` 为空；pi 47500–47505 仍在（pid 1559026/1559027/1559029/2117038/3764969/38294）——活跃 agent，未杀。
- [ ] relay 目前无 TLS，跨公网用要自己做前置（与本次改动无关，原有约束）。
