# 主机安装与升级（Remote Pi daemon + Cockpit 远程主机）

面向"把这台机器接入 Cockpit / Remote Pi"的操作手册。覆盖四个前提层：**pi CLI → remote-pi 包（三个 bin）→ supervisor 常驻 → SSH 与配对**。

> 平台验证范围（重要，别把未验证当已验证）
> | 平台 | 状态 | 依据 |
> | --- | --- | --- |
> | Linux x86_64（Kali，systemd --user） | **已实测** | 2026-12-03/04 全链路：安装、supervisor、CLI 六个操作、崩溃退避、Cockpit 真机 |
> | macOS（launchd `~/Library/LaunchAgents/dev.remotepi.supervisord.plist`） | 未实测 | 仅见 `plan/26-daemon-mode.md:108,229` 的设计描述 |
> | Windows（per-user named pipe） | 未实测 | 仅见 `plan/40` 与 `pi-extension/src/daemon/supervisor.ts:67` 的分支 |

## 1. 主机前提

1. **Node + pi CLI 可用**：`pi --version` 必须能在**非交互 shell**里解析到同一个二进制。systemd/launchd 启动的服务不读你的 `.bashrc`，这是 supervisor 起不来的第一大原因（见 §3 的 `Environment=PATH`）。
2. **SSH 服务端**：Cockpit 移动端是通过 SSH 在主机上执行 `remote-pi-daemon` 的，所以主机必须跑 sshd，端口记下来（本机是 `3022`）。
3. **安装包**：
   ```bash
   pi install npm:remote-pi      # README.md:95
   ```
   装完会得到三个 bin（`pi-extension/package.json`）：
   | bin | 入口 | 作用 |
   | --- | --- | --- |
   | `remote-pi` | `dist/index.js` | pi 扩展本体（聊天/Relay） |
   | `pi-supervisord` | `dist/bin/supervisord.js` | 常驻 supervisor，spawn N 个 `pi --mode rpc` |
   | `remote-pi-daemon` | `dist/bin/daemon.js` | 非交互 CLI，Cockpit 走 SSH 调它 |

## 2. 校验安装

```bash
which remote-pi-daemon pi-supervisord
remote-pi-daemon list          # 没有 supervisor 时应报连接失败，而不是 command not found
```

## 3. supervisor 常驻（Linux systemd --user）

前台先跑一次确认能起来：

```bash
pi-supervisord
# 另开一个终端
remote-pi-daemon list
```

然后落成 user unit：`~/.config/systemd/user/remote-pi-supervisord.service`

```ini
[Unit]
Description=Remote Pi daemon supervisor (plan/26)
After=default.target

[Service]
Type=simple
ExecStart=/usr/local/lib/nodejs/node-v26.8.1-linux-x64/bin/node /opt/Devhub/Extensions/pi-packages/node_modules/remote-pi/dist/bin/supervisord.js
Restart=on-failure
RestartSec=5s
StandardOutput=journal
StandardError=journal
# 关键：让 `pi --mode rpc` 解析到和交互 shell 同一个二进制
Environment="PATH=<你的 pi 所在目录>:<常用 PATH>"
Environment="HOME=/home/<user>"

[Install]
WantedBy=default.target
```

```bash
systemctl --user daemon-reload
systemctl --user enable --now remote-pi-supervisord.service
systemctl --user status remote-pi-supervisord.service --no-pager
journalctl --user -u remote-pi-supervisord -n 50 --no-pager   # 看日志
```

> `ExecStart` 用**绝对路径的 node**：systemd 的 PATH 里不一定有你 shell 里的 node（nvm/volta 装的尤其容易踩）。
> 想让 unit 在未登录时也跑：`loginctl enable-linger <user>`。

## 4. CLI 语义（Cockpit 通过 SSH 调它）

```bash
remote-pi-daemon list | status
remote-pi-daemon start <id> | stop <id> | restart <id>
remote-pi-daemon start_all | stop_all | restart_all
remote-pi-daemon register <cwd> | unregister <id>
```

- 传输：JSONL over UDS，默认 `~/.pi/remote/supervisor.sock`；用 `REMOTE_PI_SUPERVISOR_SOCK` 可指向别处（多实例/测试用）。
- 单次请求超时 **10s**（`pi-extension/src/bin/daemon.ts` `REPLY_TIMEOUT_MS`）；只有 `ok:true` 才退出码 0。Cockpit 侧把非 0 当成动作失败展示。
- 状态取值（`pi-extension/src/daemon/control_protocol.ts:19`）：`running` / `stopped` / `starting` / `crashed`。
- **崩溃自动重启**：意外退出（非零码或信号）按 `RESTART_BACKOFFS_MS = [1_000, 5_000, 30_000, 300_000]`（`supervisor.ts:63`）退避重拉；四次用尽后停在 `crashed` 等人工处理（`supervisor.ts:642`）。`restart_count` 只统计这种自动重拉。
- **主动 stop 不会触发自动重启**（`rpc_child.ts:218-226` 的 `_stopping` 门控）。
- **应用内 `/new`** 走退出码 42（`EXIT_DAEMON_FRESH_SESSION`），立即重拉且不消耗退避预算。
- 手工 `restart` **不增加** `restart_count`，PID 一定会变——验收时用 PID 比对，不要看 `restart_count`。

## 5. Cockpit 侧（手机/桌面）

1. **注册主机**：设置 → 远程主机 → 添加。字段对应 `cockpit/lib/app/cockpit/domain/entities/remote_host.dart:18-55`：
   - `name` 显示名；`sshTarget` = `user@host`；`port` 默认 22（本机 3022）。
   - `auth=key` + `identityFile`：桌面端用 `-i <path> -o IdentitiesOnly=yes`；**移动端没有 identityFile**，私钥来自系统 Keychain。
2. **公钥要真的在主机上**：`~/.ssh/authorized_keys` 追加 Cockpit 那把公钥，权限 `700/600`。验证：`ssh -p 3022 -i <key> user@host 'remote-pi-daemon list'` 能出 JSON。
3. **网络可达性**：手机必须能直拨主机的 SSH 端口。纯蜂窝下若域名只有 AAAA 记录，Android 默认地址族选择可能失败（plan/123 W10 的坑）——用 `toybox nc -6 <host> 3022` 验证能拿到 `SSH-2.0-...` 横幅。
4. **管理 Pi 会话**入口：设置 → 远程主机 → 主机卡片 → `管理 Pi 会话`（工作区 rail 的主机行**不是**入口，长按也没有菜单）。

## 6. 远程聊天（Relay + 配对）

- Relay 地址填 `wss://relay.clawedu.xin:8443`（nginx TLS 终结 → 127.0.0.1:3000，同一个后端；:3000 是明文，别在公网用）。
- 配对完成、`NETS` 显示 `已连接` 才算通；`NETS` 断开只影响聊天，不影响 Cockpit 的 SSH 终端。

## 7. 升级流程

主机侧：

```bash
pi install npm:remote-pi            # 升级包
systemctl --user restart remote-pi-supervisord.service
remote-pi-daemon list               # 四个 daemon 应为 running，PID 全变
journalctl --user -u remote-pi-supervisord -n 30 --no-pager
```

- 升级会重启 supervisor → 所有子 daemon 换 PID，**正在进行的 Pi 会话会断**，先确认没人在跑长任务。
- 升级前留基线：`cp -a ~/.pi/remote ~/.pi/remote.bak.$(date +%s)`。

手机侧（Cockpit）：

- **同签名**覆盖安装：`adb install --streaming -r <apk>`，数据与配对保留（`firstInstallTime` 不变，`lastUpdateTime` 更新）。
- **换签名**必须先卸载：数据（主机卡片、Keychain 里的私钥）会丢，需要重新配对。

## 8. 验收清单（复制即用）

```bash
systemctl --user is-active remote-pi-supervisord          # active
remote-pi-daemon list | jq -r '.data.daemons[] | "\(.id) \(.state) \(.pid)"'
mkdir -p /tmp/rp-probe && remote-pi-daemon register /tmp/rp-probe   # 拿 id
remote-pi-daemon start <id> && remote-pi-daemon stop <id> && remote-pi-daemon unregister <id>
rmdir /tmp/rp-probe
```

Cockpit 端验收（真机）：`管理 Pi 会话` 里 启动 → `运行中 · PID N`；停止 → `已停止`（UI 比 CLI 慢几秒，属 apply+refresh 往返）；重启 → PID 变；外部 `kill -9` 四次后 → `已崩溃`，再点启动可恢复。

## 9. 故障排查

| 现象 | 先查 | 常见原因 |
| --- | --- | --- |
| `remote-pi-daemon list` 连接失败 | `systemctl --user status` | supervisor 没起 / socket 路径被 `REMOTE_PI_SUPERVISOR_SOCK` 改过 |
| daemon 立刻 `crashed` | `journalctl` 里 `spawn … ENOENT` | unit 的 PATH 里没有 `pi`；Windows 上拿到了无扩展名的 shim |
| Cockpit 显示主机离线 | `ssh -p <port> user@host 'remote-pi-daemon list'` | 公钥没装 / 端口没放行 / 蜂窝下 DNS 只回 AAAA |
| 目录选择器 15s 超时后自己恢复 | 属修复后的预期 | 半死 SSH 连接被丢弃并自动重连一次（`onStale` + `_retriedStale`） |
| 聊天不通但终端正常 | `NETS` 状态 | Relay 地址/配对问题，与 SSH 通道无关 |
