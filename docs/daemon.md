# Daemon Mode

`remote-pi` 在终端模式之外提供常驻 daemon：由 supervisord 托管的 `remote-pi daemon` 进程，负责长跑会话、定时任务（cron）与对端（fleet）事件收发。安装与系统级托管见 [host-install-upgrade.md](./host-install-upgrade.md)；本文覆盖运行形态、控制协议与 CLI。

## 进程形态

- **supervisor**：`remote-pi daemon` 由 `remote-pi supervisor`（pi-extension/src/bin/supervisord.ts 入口）拉起并守护，崩溃后自动重启（控制协议有 `crashed` 状态事件）。
- **registry**：注册的 daemon 记录由 daemon registry（pi-extension/src/daemon/registry.ts）持久化，按 id 管理。
- **控制通道**：客户端（CLI、App 侧）经 `pi-extension/src/daemon/control_protocol.ts` 定义的帧与 daemon 通信。

## 控制协议 ops（control_protocol.ts）

| op | 说明 |
|---|---|
| `list` | 列出已注册 daemon（含状态：running / stopped / starting / crashed） |
| `register` | 注册一个 daemon |
| `restart` | 重启指定 daemon |
| `restart_all` | 重启全部 daemon |
| `cron_add` / `cron_remove` | 增删定时任务 |
| `cron_list` | 列出定时任务 |
| `cron_enable` / `cron_disable`（按源码实际命令核对） | 启停定时任务 |
| `cron_run` | 手动触发一次定时任务 |
| `cron_log` | 查询定时任务执行日志 |

状态取值：`running`、`stopped`、`starting`、`crashed`（与 host-install-upgrade.md 中引用一致）。

## CLI

- `remote-pi daemons` — 列出所有 daemon（对应 `_cmdDaemonsList`，index.ts:3088）
- `remote-pi daemon start <id>` / `daemon stop <id>` / `daemon restart <id>`（index.ts:3089-3091）
- `remote-pi daemon status`（index.ts:3092）
- `remote-pi daemon` （无子命令）为守护入口

## 定时任务（cron）

cron 由 daemon 侧的 cron_registry 持久化，支持增删、启停、手动触发与日志（cron_log）。任务执行历史写入 cron 日志，可用 `cron_log` 查询。

## 已知缺口

- `remote-pi send <id>`（向指定 daemon 主动发送消息）尚未实现——命令表无 `send` 子命令（plan/26-daemon-mode）。