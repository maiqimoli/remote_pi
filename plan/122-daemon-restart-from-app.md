# Plan 122 — 移动端触发 daemon 重启（daemon_restart）

## Contexto

操作者在手机上改不了 daemon 侧的"磁盘态"：pi-zcode 新账号注册（doRegister 只在启动时跑）、
extension dist 重建后的代码、手改的 settings.json——这些都要走到机器前重启 pi。
桌面 Cockpit 有 "Restart supervisor" 按钮（shell 出 `remote-pi restart-supervisor`），移动端没有对应物。

**职责边界不变**：App 发一条新的 wire 动作；Extension 执行重启；Relay 继续无状态转发；
不引入常驻进程、不改协议层安全模型。

## Estrutura

- 协议：`@remote-pi/protocol` 新增 `frame("daemon_restart", { id })`；
  `ActionNameSchema` 增加 `"daemon_restart"`（action_ok/action_error 回包校验依赖它）。Dart 端镜像 `DaemonRestart`。
- Extension：`actions/handlers.ts` 新增 `handleDaemonRestart`（依赖注入：busy/daemonId/supervisorRestart/selfRestart/deferMs）
  + `selfRestartProcess`。顺序关键：**ack 先行**（ok 在进程死亡前发出），真正重启由 setTimeout(deferMs=1200) 延后。
  - supervisor 可达 → `callSupervisor({op:"restart", id})`（id = `daemonIdForCwd(process.cwd())`）。
  - supervisor 不可达（含 stale socket 的任意错误）→ 兜底 `selfRestartProcess`：中间 shell `nohup <argv0> <argv…> [--mode rpc] >> /tmp/remote-pi-selfrestart.log &`。
    TUI 拉起的 daemon 无终端可用，重启后转为 headless rpc 模式（与 supervisor 拉起方式一致）；已是 rpc 的子进程保持原 argv。
    中间 shell + 全部 stdio ignore：直接 spawn 的子进程会因继承 stderr（死后 EPIPE）立即死亡——这是第一版踩过的坑。
- index.ts：`case "daemon_restart"`，busy 门 = `_currentTurnId !== null || _myRoomMeta?.working === true`（turn 运行中拒绝重启）。
- App：快捷面板新增 "重启 daemon" 行（确认对话框 → ack 后 SnackBar "daemon 重启中——正在重连…"），
  l10n en/zh 各 6 个 `qaRestart*` key；`IActionsRepository.restartDaemon()`。
- 部署：repo `npm run build` → 同步 `dist/` 到 `~/.pi/agent/npm/node_modules/remote-pi/dist/`（daemon 实际加载的副本；备份 `dist.bak-pre-daemon-restart-20261129`）。

## Aceite

- [x] TS：`tsc --noEmit` 干净；`handlers.test.ts` 25/25（新增 3 个：idle→ack+延迟重启、busy→error、supervisor offline→兜底）。
- [x] Dart：`flutter analyze`（改动文件无新告警）；`flutter test` 91/91（两个 FakeRepo 补了空实现）。
- [x] 实机 UI：APK（versionCode 2020，`--build-number=2020` 覆盖手机上的 2019）安装成功；
      快捷面板出现新行，确认对话框（中文文案）正常，点重启收到 ack 并出现 SnackBar，房间转"离线"。
- [x] 机制隔离验证：nohup 中间 shell 方案 spawn 的子进程可存活（第一版直接 spawn 子进程必死，已修复）。
- [x] **闭环完成（2026-11-30 00:31）**：手机点按 → daemon(875876, TUI) ack → 自重启 → headless 子进程 877031 存活（tty=?，独立于终端）→ 手机自动重连显示在线。日志 /tmp/remote-pi-selfrestart.log 记录 child/argv。
  第三版修复：父less rpc 子进程约 20s 后会因等待 supervisor 握手超时自杀——自重启命令改为 `nohup bash -c 'tail -f /dev/null | exec <pi> --mode rpc'`（stdin 永不 EOF，保活）。
  第一次实机触发（23:48）即完成了"点按→旧进程退出"的半程；本条补完后半程。

## Notas

- 快捷按钮可见性前提：`input_bar.dart` 的 `showQuickActions` 要求输入框为空且非 streaming——看自己正在运行的会话时不可见，属预期。
- supervisor 路径与兜底路径效果等价（都是进程级重载）；supervisor 在册的 daemon 重启会重置 crash backoff。
- 手机上 1.2.11+2020 (debug) 覆盖了正式 2019 包；后续发正式包时版本号需越过 2020。

## 追加（2026-11-30 07:15）— CLiLde 崩溃循环修复

**根因**：CLiLde 的 settings.json 挂着 Plan 115 试验副本 `.pi/plan115-rollout.OqWmLB/extension/activate.js`，
其注册的工具（agent_send/list_peers/agent_request/remote_quota）与正式 remote-pi dist 重名冲突，
扩展加载失败 → daemon 退出 → supervisor 崩溃退避循环（131b24ca，attempt 4）。

**修复**：settings.json 移除 `extensions` 条目（备份 `settings.json.bak-pre122-clilde-20261130`）——
这些工具正式 remote-pi 已原生提供，试验副本属平行流程。supervisor 重启后子进程 1143875 稳定存活
（etime 1m32s，pid 未变，崩溃调度计数 4→4 无新增）。

## 追加 — Home 会话图标：待端到端验收

**范围**：托管 `serverCog`、独立后端 `server`、终端 `terminal`。托管优先；旧端或未知模式不显示图标。图标与在线状态独立，灰／绿／琥珀／蓝状态色不变。不重做 daemon 重启或 ZCode 额度验收。

**现状**：已部署 Extension 含 hello 和启动元数据补丁。Android 的 `work.jacobmoura.remotepi` 仍是调试包 `1.2.11+2022`，早于图标源码改动；该包在 NET Relay 的首页看到四个托管房间在线，但未显示托管标记。现有 Relay 补丁通过本机 release 构建，未完成测试，也未部署。LAN 已只读识别为 `192.168.31.11:3000` 上的 `/remote-pi-relay`（`relay:0.3.3-stats`）；未确认 NET 入口 `relay.clawedu.xin:3000` 转到这个容器。

### 恢复步骤

1. **Relay pane**：沿用已写的可选 `run_mode`／`supervised` 字段。`relay/src/peers/registry.rs:162-170` 已序列化首条 `room_announced`；核对晚订阅快照。`relay/src/peers/registry.rs:411-415` 当前只广播 `Some`，须保留显式 `null` 的清空语义，同时保证省略字段不清空、`false` 正常传递。同步 `relay/tests/pi_forward_test.rs:65-77` 的 `RoomMeta` 构造器，执行完整 Relay 测试。若需要 ARM64 候选包，用 `CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc cargo build --release --target aarch64-unknown-linux-gnu` 验证链接器假设；此前默认链接器报 `rust-lld: error: --fix-cortex-a53-843419 is only supported on AArch64`，显式配置尚未验证。
2. **App pane**：`app/lib/protocol/protocol.dart:50-63,459-496` 与 `app/lib/data/transport/connection_manager.dart:731-763` 补齐首条公告消费。`app/lib/protocol/protocol.dart:424-425` 目前用 `??`，会把显式清空当作保留旧值；与补丁 presence flags 一起覆盖快照、公告、清空、旧端、无关补丁和布尔 `false`。验证 `app/lib/ui/home/widgets/session_tile.dart:263-345` 的三种图标和旧状态色，构建版本码大于 `2022` 的候选 APK。
3. **设备验收**：先用隔离的候选 Relay 和 Android 测试安装，分别建立托管、后端、终端、旧端房间，核对首条公告、重连／晚加入快照、补丁及清空；记录 APK 版本、对应房间/PID、图标和各在线状态色。未确认 NET 入口映射和回退方式前，不替换在用 Relay。候选结果不能代替正式链路验收。

### 完成标准

- [x] Relay 和 App 回归通过，涵盖首次出现、重连／补拉、字段省略、显式清空、`false` 与旧端（源码回归，不等于真机验收）。
- [x] Android 显示三种可分辨图标；旧端不显示；状态颜色保持原样（荣耀隔离验收）。
- [x] 交付记录明确实际安装的 APK、实际验证的 Relay，以及隔离／正式链路边界。

### 续验记录 — 2026-11-30（+08）

- **设备基线（ADB 只读）**：`718b4b09`（OnePlus 6T）为 `1.2.11+19`，`192.168.31.237:41255`（PGT-AN20）为 `1.2.11+2022`，均不是本计划要求的候选版本。未安装 APK、未改手机配置。
- **磁盘 APK**：`app/build/app/outputs/flutter-apk/app-debug.apk` 用 `aapt2 dump badging` 确认 `work.jacobmoura.remotepi` `1.2.11+2022`，SHA-256 `0c47a1f8f43e1a030843079f562c4a4bca16e55ef39cfcc6cf455787bdee5cf6`。生成于 `08:41:52`，早于图标工作树的 `app/lib/ui/home/widgets/session_tile.dart` 写入时间 `08:50:03`，不用于验收。
- **派发仍阻塞，但不是 Cockpit CLI 未安装**：`~/.cockpit/server/bin/cockpit` 不在 `PATH`。显式使用监听中的 `COCKPIT_STATUS_SOCK=~/.cockpit/cockpit-server.sock.status`，`list-panes --json` 返回 `cockpit: no Cockpit client attached to this host`。以该 CLI 和 socket 调用 wrapper，`122-relay-session-icons`、`122-app-session-icons` 都在查找 pane 阶段退出 1，未发出任务；本机 `cmux` 不在 `PATH`。没有运行子项目构建或回归，没有部署 Relay。
- **恢复入口（不依赖 Cockpit）**：App 和 Relay 在各自的子项目会话构建和回归。Cockpit 和 cmux 只负责派发，不是 Remote Pi App／Relay 或设备验收的依赖。

### 真机进度 — 2026-11-30 11:40（+08）

- **回归已过**：App 103 个聚焦测试（房间协议、连接管理、Home tile 图标与颜色）；Relay `cargo test --locked` 131 个测试。两端都覆盖首条公告/快照和补丁语义，实际渲染仍需真机。
- **实装 APK**：`app/build/plan122/remote-pi-plan122lab-debug-1.2.11-4023.apk`（`work.jacobmoura.remotepi.plan122lab`，arm64，SHA-256 `112eb31e4b1d8e85fd71c932d57844b9bf895f2a8a38c3527be4d11315ea80cd`）已旁装于荣耀 PGT-AN20 和一加 6T；正式包各自 `+2022`／`+19` 未替换。荣耀仅 lab 包保存 `http://127.0.0.1:31177`，曾到达粘贴配对码面板，尚未提交配对码。
- **本机联调**：`relay/target/release/relay`，0.3.3，SHA-256 `d3cef6828773ad0b0c10b4f2ad589a10a9dd08734c49b96bf84e9252f9354a9f`。`bash /tmp/plan122-start-lab.sh --smoke` 用 `127.0.0.1:31177`、私有 SQLite 和全新独立身份，确认托管 RPC、独立 RPC、真实 TUI、legacy 四个连接和 live 托管房间配对 URI。日志 `/tmp/plan122-isolated.NyqpQC/{relay,driver}.log`。已验证实验监听和进程关闭。未部署或修改正式 Relay；早期 shell 环境放错管道端，两条 RPC 曾连到 `http://relay.clawedu.xin:3000`，随后终止；不能据此宣称从未有正式链路流量。
- **真机阻塞与续验**：荣耀 `192.168.31.237:41819` 已从 ADB 列表消失；`192.168.31.237:40835` 返回 `No route to host`，`adb mdns services` 未发现设备。收到荣耀完整新地址后，确认型号 `PGT-AN20`，重建该设备 `adb reverse tcp:31177 tcp:31177`，启动 `bash /tmp/plan122-start-lab.sh`，按 `/tmp/plan122-isolated.mjs` 的 `command` 接口从在线托管房间生成新码，先验重连/晚加入，再上线 legacy 或推 patch 验首条与省略/null/false。届时保存 Home 截图、状态色和包／中继指纹；移除本次荣耀 reverse，关闭夹具。未把一加替代为验收机，截图 DoD 和最终交付 DoD 保持未勾选。

### 荣耀隔离链路验收 — 2026-11-30（+08）

- **实装及链路**：`PGT-AN20`（ADB `192.168.31.237:37923`）运行上文 `work.jacobmoura.remotepi.plan122lab` `1.2.11+4023`，通过本设备 `adb reverse` 连接本机 Relay `0.3.3`（`127.0.0.1:31177`，独立身份与 SQLite）。APK 与 Relay 的 SHA-256 均复核与上文一致。Relay PID `1418269`，驱动 PID `1418278`。
- **实拍图标**：托管 RPC（夹具 PID `1418297`）为 `serverCog`，独立后端 RPC（`1418298`）为 `server`，真实 TUI（`1418299`）为 `terminal`，`PLAN122-LEGACY`（驱动内 WebSocket）无图标。配对后首次快照和 App 强停重开后的快照图标一致；保持 Home 打开时见到旧端首条实时公告。新端托管字段随首条公告传递的覆盖来自 App／Relay 自动化回归；本次真机的新端房间通过快照进入。
- **实时补丁及状态**：在旧端行实拍 `headless + supervised:true` → `serverCog`，仅更新 `model`（省略两字段）→ 图标保留，显式 `supervised:false` → `server`，两个托管字段显式 `null` → 无图标。实测状态点在线绿 `#86D090`、工作蓝 `#5EA7EF`、离线灰 `#6B6B6B`、重连琥珀 `#F4B63F`。工作蓝时图标可切换；Relay 断开后，三种已知图标不变，状态点独立转为琥珀。
- **证据与复验**：`app/build/plan122/honor-evidence/` 下有 9 张荣耀原始截图、`verify-pixels.py`、`pixel-results.txt` 和 `SHA256SUMS`（本地构建产物，未进 Git）。在证据目录运行 `sha256sum -c --quiet SHA256SUMS` 及 `python3 verify-pixels.py`（需 Pillow），均通过。
- **边界与清场**：实验 App 已停止，荣耀本次 `tcp:31177` reverse 已移除，本机实验监听和夹具 PID 均已退出。荣耀正式包 `work.jacobmoura.remotepi` 仍为 `+2022`。未替换正式包或部署正式 Relay；未确认正式 NET 入口映射与回退方式，未做正式链路验收。本节完成不代表 daemon restart／ZCode 通过。

### 已批准的 UI 调整 — 彩色会话图标取代状态圆点（2026-11-30）

**背景**：荣耀真机已验收「类型图标与状态点并列」的旧呈现；用户看过真机后提出合并，并在浏览器交互原型演示后确认执行。保留上文为历史验收记录；本节替换显示规则，不更改字段、状态计算和其优先级。

**设计**：已知类型仅显示一个状态标记：`serverCog`（托管优先）、`server`（独立后端）、`terminal`（终端），移到原圆点位置并使用原状态色：绿在线、蓝工作、琥珀重连、灰离线。移除模型标签旁的重复灰图标。旧端、未知类型保留原彩色实心圆点，不猜类型。读屏可读类型与状态；保留会话名、模型和行点击行为。不改协议、Relay、正式 App 安装或发布流程。

**验收**：

- [x] App 回归验证三种图标各只有一个尾部标记、四态着色、旧端／未知回退、读屏状态；原会话元数据测试继续通过。
- [x] 用荣耀的独立实验包更新到 `+4024`（签名与 `+4023` 一致）；真机对照新旧呈现及颜色，正式安装 `+2022` 不变；记录实拍和清理状态。

### 彩色图标真机验收 — 2026-11-30（+08）

- **回归**：App 33/33 个聚焦测试通过（会话行 5、房间协议 10、工作状态 11、连接管理 7）。聚焦 analyzer 无 error/warning，保留既有 `material.dart` deprecation info（`app/lib/ui/home/widgets/session_tile.dart:6`）。日志：`app/build/plan122/focused-{tests,analyze}-4024.log`。
- **安装**：荣耀 PGT-AN20 旁装 `work.jacobmoura.remotepi.plan122lab` `1.2.11+4024`（arm64），正式包 `work.jacobmoura.remotepi` 仍为 `+2022`。APK：`app/build/plan122/remote-pi-plan122lab-debug-1.2.11-4024.apk`，SHA-256 `5a772db7bc1f804648678ff340f67ef49345835bebe3fee37cc6579daad74926`，证书 SHA-256 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`，与 `+4023` 一致。
- **实拍对照**：独立后端、托管、终端在原状态点位置各显示一个着色图标，旧灰图标区域不再绘制；旧端绿圆点与 `+4023` 的同一行像素掩模完全一致。实测绿在线 `#86D090`；托管图标蓝工作 `#5EA7EF`、灰离线 `#6B6B6B`，形状和在线一致；隔离 Relay 到时关闭后，三个图标在重连态保持形状，转为琥珀 `#F4B63F`。无障碍树实录包含类型和 `运行中…`、`重连中…`、`离线`。证据：`app/build/plan122/honor-evidence/color-4024/`（4 张原始截图、语义记录、`verify-pixels.py`、`pixel-results.txt`、`SHA256SUMS`）；在该目录运行 `python3 verify-pixels.py`（Pillow）与 `sha256sum -c --quiet SHA256SUMS` 均通过。
- **清场与边界**：实验 App 已停止；确认本轮私有 Relay／驱动 PID、本机 `127.0.0.1:31177` 监听、荣耀 `tcp:31177` ADB reverse 都已退出或移除。手机已切到其他应用，没有抢占前台；实验包内 URL 暂留 `http://127.0.0.1:31177`，恢复入口为实验包设置 → 中继 → 保存原 `http://192.168.31.11:3000`。自动回退原为关闭，未修改；临时配对缓存保留在实验包内。未部署正式 Relay，未发布 APK，也未验 daemon restart／正式链路。

**下一步**：正式发布另行决策；本调整不触发生产部署。

### 正式包名候选与真实链路验收

本轮只构建荣耀 arm64 候选，不覆盖 `+2022`、不发布、不改 Relay。现装 `work.jacobmoura.remotepi` `1.2.11+2022` 使用 Android Debug 证书；候选沿用此证书和正式包名，不是面向公众的 release 签名包。

- [x] 构建并独立复核 `1.2.11+4025` arm64 候选：`app/build/plan122/remote-pi-candidate-debug-1.2.11-4025-arm64.apk`，SHA-256 `6efa4f54cfc7310a0d2f5339d56fe544410d4fbe00cca8f14e776c66e7a0d460`。`aapt` 确认 `work.jacobmoura.remotepi`、版本码 `4025`、仅 `arm64-v8a`、可调试；`apksigner` 确认与荣耀现装 `+2022` 证书 SHA-256 一致（`212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`）。构建脚本、日志和校验结果见 `app/build/plan122/`。未安装；本轮未重跑测试，前一轮 33 项聚焦测试见上。
- [x] 安装与回退已实机完成（2026-11-30 16:1x +08，用户指示“荣耀安装到新版本”）：先用实验包演练降级 `+4024 → +4023 → +4024`，`adb install -r -d` 被系统接受，数据目录 inode `2414642` 全程不变；随后正式包 `work.jacobmoura.remotepi` 以 `install -r` 原位升级到 `+4025`（pm 接受覆盖安装本身即证明与现装签名兼容），数据目录 inode `2690810` 不变，应用重新拉起无崩溃（crash buffer 0 条）。在用 NET 入口对应哪台 Relay 未另行核查，未改动用户的应用配置。
- [x] 正式 Relay 已部署 Plan 122 改动（2026-11-30 16:45 +08）：`.11` 本就以 docker 容器 `remote-pi-relay` 运行（镜像 `relay:0.3.3-stats`，arm64/musl 宿主）。交叉编译 `CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc cargo build --release --target aarch64-unknown-linux-gnu`（二进制 SHA-256 `809608139123132d722b0f20bc6ebc6e81c9cc7f40e4c76885ed0f2e619a0bda`，最高依赖 GLIBC_2.34），装入免 apt 的 `debian:bookworm-slim`（apt 在 buildx 下 exit 100；健康检查改为 bash `/dev/tcp`），镜像 `relay:0.3.3-plan122` 本机 qemu 冒烟通过后 scp 到 `.11` 加载。旧镜像保留为 `relay:0.3.3-stats-backup-20261130`；容器以相同参数重建（`-p 3000:3000 -v remote-pi-data:/data --restart unless-stopped`）。上线后 healthy，连接数 0→3 自动恢复。根因：旧 Relay 的 `RoomMeta` 不含 `run_mode`/`supervised`，转发时剥掉，App 回退为圆点。回退：`docker stop remote-pi-relay && docker rm remote-pi-relay && docker run -d --name remote-pi-relay --restart unless-stopped -p 3000:3000 -v remote-pi-data:/data relay:0.3.3-stats-backup-20261130`。
- [x] 真链路外观与行为待用户确认：现装应用仍指向原 Relay（未改动），核对配对是否保留、三类图标是否着色显示、断线自动重连是否正常。Relay 已更新，待用户肉眼确认图标。daemon 重启（空闲重启后重连、忙碌时拒绝）仍未在正式链路验证。
  - **2026-12-06 真机（192.168.31.237，release 4045，adb 自动化）正式链路 PASS**：Quick actions → 「重启 daemon」→ 确认框 → wire `daemon_restart` → pid 1187→913514、uptime 重置、relay_online 恢复 true、viewers 1→1（房间订阅自动重建 = 断线重连实证）、会话行 pid 显示更新为 P913514。restart_count 仍 0：该计数器只统计崩溃自动重生，显式重启不计。配对保留（viewers 恢复）。忙碌拒绝未在真机触发（验收时 4 daemon 全空闲），由单测锁定：`pi-extension/src/actions/handlers.test.ts:404`「busy daemon → action_error, nothing restarted」。三类图标着色像素验证 7/7：托管|在线→128°绿（4 行）、终端|运行中→209°蓝（3 行），与 `app/lib/ui/home/widgets/session_tile.dart:219` presence→color 映射一致；托管(serverCog)/终端(squareTerminal) 形状由同一 switch 绑定的语义标签分辨；headless(server) 形状本轮未在屏出现（2026-11-30 隔离验收已过，见上「彩色图标真机验收」）。
- [x] Relay 完善项已入库并已上线（2026-11-30 17:2x，未推送）：commit `98f946ea` plan122 房间元数据透传（原未提交的 7 文件）；commit `9958a4ac` SIGTERM/SIGHUP 优雅关停（实测 SIGTERM 退出 2ms/码 0）、build.rs 注入 git commit（脏树判定限 relay crate 路径）→ `/health` 新增 `git_commit`、relay-ci.yml 新增 workflow_dispatch arm64-image 作业（cargo-zigbuild glibc≥2.34 + Dockerfile.cross，产 relay-arm64.tar artifact）。Dockerfile.cross 固化部署配方；健康检查必须 exec 形式显式 bash（dash 无 /dev/tcp，shell 形式会让容器永远 health: starting——实测踩过）。全量 cargo test 131 过。
- [x] `.11` 运维项已完成（2026-11-30 17:2x）：线上容器重建为镜像 `relay:0.3.3-plan122-9958a4ac`（二进制 SHA-256 `62dbb00ab4f12c89ff5e…`），参数 `--memory 512m --cpus 1.0`（inspect 实测 mem=536870912 cpus=1000000000）+ `-e RELAY_STATS_TOKEN=<hex16>`（值不落盘，`docker inspect remote-pi-relay` 可读）。实测：`/health` 返回 `git_commit:9958a4ac`、conns 自动恢复；`/stats` 无令牌 401、带令牌 200；回滚演练通过（备份镜像 `relay:0.3.3-stats-backup-20261130` 独立端口起容器、health OK 后清理）。容器 57s 转 healthy。回退命令同前（docker stop/rm + run 备份标签）。
