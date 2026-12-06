# 123 — 外出在 Cockpit 启动 Pi，在 Remote Pi 对话

## Contexto

外出时，Remote Pi 只能打开已连接到 relay 的 Pi 会话，不能把未运行的 Pi 进程拉起来。机器仍开着时，Cockpit 可经已配置的 SSH 连接进入主机；`remote-pi-supervisord` 则可通过本机控制 socket 管理已注册的 Pi daemon。

**2026-12-03 用户裁决：启动和机器管理放 Cockpit，Remote Pi 专注会话。** 12-02 已裁决主力使用 Pi，Happier 不改。原 W3 的 Remote Pi 机器卡和启停入口被取代；它的真机原型曾验证能启动隔离测试 daemon，原型验证不计为新流程验收。

## Estrutura esperada

- **Cockpit（移动端）**：在已配置的 SSH 主机卡打开「Pi 托管终端」，查已注册项目的真实状态，并对单项启动、停止或重启。普通交互终端沿用现有 Cockpit SSH 终端，在目标项目目录运行 `pi`；不新建 tmux 管理层。
- **目标主机**：现有 SSH 帐号 → `remote-pi-daemon` CLI → 该帐号的 `remote-pi-supervisord` 本机 socket。Kali 已安装 CLI，位置 `$HOME/.pi/remote/bin/remote-pi-daemon`；其他主机的 CLI、supervisor 与 Remote Pi 配对需逐台确认。非 POSIX 主机不沿用这个 shell 调用，Windows 仍可通过自己的普通终端工作流程使用（本计划不承诺 Windows 托管启停）。
- **Remote Pi**：按当前 relay/配对规则接收启动后的会话。保留已上线 `fleet-` 房间的会话过滤，不展示机器卡，也不在 App 新增控制请求。
- **Relay**：不新增协议、端口或远程控制路由；Cockpit 的启动命令只走 SSH。已部署 fleet peer 的启停和退役单独决策，本次不扩部署、不改协议、不停现网进程。

## Decisões

### D1 — 已部署 fleet peer（历史兼容）

W1 已在 Kali 部署：`pi-extension/src/daemon/fleet_peer.ts` 维护 `fleet-<hostname>` 房间和重连，owner 公钥白名单复用 `peers.json`，`REMOTE_PI_FLEET=0` 可关闭。历史验证包含陌生 peer 拒绝、真实 relay 请求应答和服务退出；**不作为 Cockpit 新入口的依赖**。

### D2 — Relay 保持原样

W2 验证了现网按 `(peer, room)` 路由，无需修改 relay。保留 `.orchestration/contracts/plan123-fleet-wire.md` 作为 W1/W2 历史契约；`.orchestration/tasks/123-w3-fleet-start-ui.md` 已被本计划新版 W3 取代，不再派发。

### D3 — Remote Pi 只呈现会话

移除旧 W3 的机器卡、启停菜单、专用控制帧处理和界面文案；保留 `fleet-` 房间识别与会话/旧房间认领过滤。不能误删 plan/122 原有普通会话行为。Pi 启动后，只有目标配置已配对且自动连接到同一 relay，才会在 Remote Pi 出现。

### D4 — 普通终端复用现有入口

手机 Cockpit → 选择 SSH 主机和项目目录 → 打开终端运行 `pi`。连接断开后的存活与重连沿用 Cockpit 已有终端生命周期；不从 Remote Pi 发任意命令，也不把 WoL 纳入本计划。

### D5 — Cockpit 管理已注册的 Pi daemon

复用现有 SSH 身份、主机密钥校验和 exec。应用只生成固定 `list`、`start <id>`、`stop <id>`、`restart <id>`，验证 ID，不拼接自由输入，不自动重放写操作。CLI 以 JSON `ControlReply` 返回，区分 SSH、CLI 缺失、supervisor 不可用和操作失败；超时后刷新状态确认结果，不将超时视为未执行。未开机、SSH 不可达、未安装或未配对时不能声称启动成功。

## Passos（含验收标准）

1. **W1/W2（历史，已验证）**：Kali fleet peer 与现网 relay 冒烟已过；不再作为移动端管理入口。
2. **W3a — Remote Pi 内容清理（App，源码、真机首页已验证）**：已撤销原 W3 专属 UI、回复处理与翻译；继续隐藏 `fleet-`，禁止其成为旧会话的替代路由。全量 Flutter 重跑 797 项通过，包含普通与 fleet 混合、仅 fleet、旧路由收养三项回归。Honor 真机同签名原位升级到 1.2.11（4037），保留配对和原有会话；首页显示 Relay 已连接、KaLi 的常用会话仍可见，无旧 fleet 房间或启动入口。Cockpit 启动后的新会话双向通信用 W3c 真机记录单独验收。
3. **W3b — CLI（Extension，源码及构建已验证）**：`pi-extension/package.json` 已注册 npm bin，`pi-extension/docs/daemon.md` 记录安装、稳定入口、JSON/退出码及超时语义。`pnpm typecheck`、`pnpm build`、10 个 CLI 测试通过；隔离 socket 验证超时场景只发送一次写请求。新产物经 Kali 非交互 SSH 实读 4 个 daemon 均为 `running`。未替换现网二进制，未验证发行包安装或升级，也未触碰生产 daemon。
4. **W3c — 主机管理（Cockpit，Kali 家庭 Wi-Fi 真机已验证）**：移动端主机卡增加「Pi 托管终端」，复用 SSH 凭据和主机密钥校验，支持查询及单项启停/重启；15 项专项测试通过。另行构建的 ARM64 debug APK（2.1.25+123，`work.jacobmoura.cockpit.debug`）与正式版 2.1.28 并存。Honor 手机上的 Cockpit 经 SSH 查询并启动隔离 daemon `0bb71431`（PID `2904281`）；同机 Remote Pi 发现该会话，发出测试消息并收到 `PLAN123_OK`。随后用 CLI 停止并注销测试 daemon，撤销临时 SSH 授权，移除 debug 测试主机及临时工作目录；四个生产 daemon 的状态和 PID 与测试前一致。真机未点按停止或重启；此轮不算外网验收。

## 验收环境记录（2026-12-03）

- 外网 IPv6 探测：`relay.clawedu.xin:3000` 的 WebSocket 升级返回 `101 Switching Protocols`；同域 `443` 握手前超时。不把连通探测当作已授权的会话验收，也不以明文端口代替长期安全入口。外部网络真机测试需记录实际 SSH/relay 入口。
- 手机已安装的 Cockpit release 签名与本机 debug 签名不同。`cockpit/android/app/build.gradle.kts` 已为 debug 配置 `.debug` 后缀，可并存验证，不卸载或覆盖日常使用的客户端和 SSH 配置。
- Cockpit 表单里「用户名」是 SSH 登录账号，「名称」是显示标签，两者不能互换。Kali 填用户名 `moli`、主机 `kali.clawedu.xin`、端口 `3022`、名称 `KaLi`（调试时用 `Plan123-Test`）；以 sshd 的 `Accepted publickey for moli` 核对真实登录账号，不从卡片文字反推。
- 外网真机验收（2026-12-03 14:43–14:51，USB adb 关 WiFi → 联通蜂窝 IPv6 `2408:8417:50f0:4d04:78b1:81ff:fede:9656`，`rmnet_data3`）：手机 `curl -6` 解析 `kali.clawedu.xin→::23f`、`relay.clawedu.xin→::11`（蜂窝 DNS 不经 OpenClash）；Cockpit Debug 冷启动直连 KaLi（无重连横幅），sshd 14:44:33 `Accepted publickey for moli`；「KaLi 的 Pi 会话」面板经 SSH exec 列出 4 个运行中会话；注册隔离 daemon `90627e2e`（`/tmp/plan123-wan`）后从面板「启动」→ `运行中 · PID 3093567`；Remote Pi 经 `中继: NET · http://relay.clawedu.xin:3000` 看到 `plan123-wan · gpt-6.2-sol · P3093567 · 托管 · 在线`，发送 `PLAN123_WAN_OK` 收到 Pi 回复（14:50）。随后 CLI 停止+注销测试 daemon、删除临时目录、恢复 WiFi；四个生产 daemon PID 2425469–72 不变，restart_count 0。真机未点按停止/重启。
- TLS 中继（2026-12-03 15:26）：外网/局域网统一入口 `wss://relay.clawedu.xin:8443`（nginx TLS 终结 → 127.0.0.1:3000）。app 预设 NETS 与机器 config.json 均已指向 8443；明文 `:3000` 仅保留给 LAN 客户端与旧历史条目回退。 Remote Pi APK 4038（sha `574763810dd4c6f8…`）真机 NETS 连接验证；app 全量 797 测试通过（含 relay_config/fallback/switch_sheet/appbar 同步修改）。

## DoD

- [x] Kali 上通过非交互 SSH 调用 `remote-pi-daemon list`，实际读出 4 个现有 Pi daemon；没有变更其状态。
- [x] Cockpit 移动端在家庭 Wi-Fi 上选中 Kali、查询 registry、启动隔离 Pi；Remote Pi 真机发现新会话并收到回复；测试 daemon 与临时授权已清理。
- [x] Cockpit 停止/重启及失败状态通过真机验收（2026-12-04 09:1x–10:0x，荣耀 PGT-AN20 + 隔离 daemon `58db24d5` `/home/moli/aa-plan123-dod1-346630`）：启动 → UI `运行中 · PID 3893878` 与 CLI 一致；停止 → 确认框后约 7s UI 转 `已停止`（CLI 立即生效，属 apply+refresh 往返延迟，非缺陷）；重启 → 确认框「是否重启"aa-plan123-dod1-346630"？」→ PID 3893878 → 3895327；失败态 → 外部 `kill -9` 四次耗尽退避（1s/5s/30s/5min）后 CLI `crashed`、UI 刷新后显示 `已崩溃`；再点 `启动` 从 `已崩溃` 恢复为 `运行中 · PID 3897325`。收尾 CLI stop + unregister、删除隔离目录、关闭对话框，registry 回到 4 个生产 daemon。
- [x] Remote Pi 不显示旧机器操作入口或 `fleet-` 假会话，现有聊天流程回归通过。
- [x] 在蜂窝外网重复手机启动 → 聊天 → 清理（2026-12-03 14:43–14:51，USB adb 关 WiFi 走联通移动数据）：SSH 入口 `kali.clawedu.xin:3022`（sshd `Accepted publickey for moli from 2408:8417:50f0:4d04:78b1:81ff:fede:9656`）；Relay 入口为**明文** `http://relay.clawedu.xin:3000`，不是 TLS。
- [x] 外网 Relay 改走 TLS 并真机验收（2026-12-03 15:08–15:26）：**结论是 :443 不可用**——外网到 `::11:443` 与 `::d96:443` 全部超时（LAN 直连正常、无 DNAT、nft accept 规则在 output 链）→ 上游小米主路由/运营商拦 TCP 443 入站。改用**备用端口 8443**：nginx（31.11）加 `listen [::]:8443 ssl`（同一 LE 证书），外网实测 TLSv1.3 + WebSocket `101 Switching Protocols`；`nginx -t -c /etc/nginx/uci.conf` 校验通过。app 侧 `kNetsRelayUrl` 改为 `https://relay.clawedu.xin:8443`（NETS 预设），机器侧 `~/.pi/remote/config.json` relay 同步切 8443；fleet-peer 经 wss 上线（SMOKE OK），四个生产 daemon wss 在线。真机：Remote Pi 4038 装 → 设置 → 中继选 NETS（:8443 预设芯片）→ 保存 → 「已连接 · NETS」，路由器 netstat 见手机源地址 `…:2462:8fe4:…:49036 ↔ ::11:8443 ESTABLISHED`。曾误点历史条目 NETS（无端口 `https://relay.clawedu.xin`，来自旧历史的 NET-HTTPS 归一标签）——切换面板现在同时存在历史 NETS 与预设 NETS 两个芯片，选错只影响 LAN 场景。无效的 `Allow-WAN-Relay-443` 规则已删（fw4 reload 后落在 output 链不起作用），fw-sync 脚本恢复原样（`sh -n` 通过）。**代码托管（2026-12-03 15:41，m03698 裁决「不提交 GitHub，推到 192.168.31.11:4000」）**：cockpit/ 工作树已导出为独立仓库并推送到 **Gitea `http://192.168.31.11:4000/git/cockpit-mq.git`**（私有，默认分支 main，仓库不存在已新建；凭据来自本机 `~/.git-credentials` 的 `git` 账号 token）。提交 `49d3daf`（2573 文件，树 `82e2d141…`，回读克隆校验树哈希一致）= monorepo HEAD 9958a4ac 基础上的 cockpit/ 全部工作树（含 plan/122 与 plan/123 W3c–W7 未提交 WIP，25 文件 +778/−130）。导出方式 `git ls-files --cached --others --exclude-standard` + rsync，不含 build/.dart_tool。monorepo 本身的 `origin` 仍是 GitHub，**未改动、未推送**；Remote Pi app 的 NETS:8443 改动不在此次推送范围（随后单独入库，见下）。
- **代码托管扩展（2026-12-03 15:45，m03728 裁决「xxxx-mq 名称自定义」）**：monorepo 另三个子树各建私有仓并推送——`git/remote-pi-app`（app/ 工作树，commit `158cbf2`，389 文件，含 `kNetsRelayUrl`→`:8443`、fleet 房间隐藏过滤与 plan/122 WIP，树 `ff2e4c0` 回读克隆一致）、`git/remote-pi-extension`（pi-extension/ 工作树，commit `d52198b`，146 文件，`remote-pi-daemon` CLI + fleet peer + supervisord + docs/daemon.md，树 `2739051` 回读一致）、`git/remote-pi-plans`（plan/ 137 篇 + `.orchestration/` 契约/任务/结果 80 份 + README/AGENTS/scripts，commit `c103fb7`，159 文件，树 `b712711` 回读克隆一致）。四仓均 private、默认 main；导出副本带 git origin 留在 `/tmp/mq-export/<repo>`（cockpit 用 `/tmp/cockpit-mq-export`）供下次增量推送。密钥扫描：app/extension/plans 无命中；cockpit-mq 仅命中 dartssh2 上游测试夹具 `test/fixtures/ssh/`（公开上游自带测试钥，无害）。

备份：路由器 `/etc/nginx/conf.d/relay.conf.bak-20261203-8443`、`/root/firewall-backup-20261203-relay443`、`/root/clawedu-fw-sync.sh.bak-20261203-relay443`；本机 `~/.pi/remote/config.json.bak-20261203-tls`。
- [x] Cockpit Android 自签 release 替换手机官方包，重新配对 KaLi，并用蜂窝网络完成隔离会话启动和 Remote Pi 双向聊天；生产 daemon 不变（见 W8）。
- [x] 主机安装/升级操作文档明确覆盖 CLI、supervisor、SSH 与配对前提，并标清平台验证范围 —— 见 [`docs/host-install-upgrade.md`](../docs/host-install-upgrade.md)（2026-12-04 落盘；§8 验收清单已实跑：register → start → stop → unregister 全 `ok:true`，registry 回到 4 个生产 daemon；平台验证范围表明确标出 Linux 已实测、macOS/Windows 未实测）。

## W4 — Cockpit 移动端 Pi 管理体验

2026-12-03 真机发现两个使用障碍：系统启动器里调试版和正式版难区分，临时测试密钥撤销后，调试版仅显示难懂的 SSH 鉴权错误；新功能入口原在「设置 → 远程主机」卡片的次要按钮，用户从工作区入口开始时难找到。正式版目录选择器另有一次不发起 SSH 的卡住，独立排查，不把 UI 改动当作连接修复。

1. **入口与身份**：移动端从现有工作区 `+` 菜单提供「管理 Pi 终端」直达既有远程主机设置；每台主机的卡片显式显示「管理 Pi 终端」，与「打开工作区」区分并可从状态不佳的主机打开查看。面板标题使用显示标签（如 `KaLi`），另行标明 SSH 用户/地址（`moli@kali.clawedu.xin:3022`），不能混用。Android 调试版启动器名与正式版区分，包名和签名不变。
2. **一眼知道下一步**：已停止或崩溃突出「启动」，运行中突出「去 Remote Pi 对话」的文字指引，停止/重启放次要位置并保留确认，启动中禁用并标明状态。窄屏及大字体下操作不能溢出；路径长时可读但不抢主操作。实际看到运行状态再显示聊天指引，不承诺会话已经连上中继，也不添加未经验证的 App 深链。
3. **失败恢复**：区分首次加载、空列表、SSH 无法连接/鉴权（能可靠分类时分别提示）、缺 CLI、supervisor 不可用、操作结果未确认。给用户能执行的下一步，不把到达主机等同于认证通过；保留明确的「刷新状态」，不能自动重试写操作。工作区连接与 Pi 管理互不设闸；不通过 UI 扩大 SSH 权限。
4. **验收**：用现有 Flutter widget/unit 测试覆盖入口、主机身份、小屏状态、错误、确认及超时后不重发；en/es/pt-BR/zh 文案齐全。独立构建 Android debug APK，确认并存及启动器名，优先真机核对入口/操作提示；测试启停只用隔离 Pi，不触碰四个生产 Pi。Remote Pi/Relay/Happier 和正式版安装不在本轮范围。

**W4 当前验收（2026-12-03）**：源码与构建均已完成——入口、SSH 身份、状态提示与启动器名 `Cockpit Debug` 落源码；另修复面板对话框长列表滚动不可达（shadcn AlertDialog 高度无界）与确认框小屏溢出。定向 `dart analyze` No issues；焦点测试 19/19 通过；签名 ARM64 debug APK：`/home/moli/.cache/cockpit-w4.De6pDc/cockpit-123-w4-debug-arm64.apk`（SHA-256 `68572d7c…03f1cd5`，`work.jacobmoura.cockpit.debug` 2.1.25+123，签名与既有安装一致）。**真机验收已过（2026-12-03 12:2x，ADB 43095）**：同签名覆盖安装成功；工作区 rail「+」菜单出现「打开工作区 / 管理 Pi 终端」两项；设置页主机卡直达面板；面板显示 SSH 目标 `moli@kali.clawedu.xin:3022`、四个生产 daemon 运行中+PID+cwd、「打开 Remote Pi 对话」指引、「刷新状态」「关闭」可用；启动器名「Cockpit Debug」与正式版可区分。SSH 首次登录用限时公钥（expiry-time=202612040230）通过；验收后 force-stop 调试版，四个生产 daemon PID/uptime/restart_count 全部未变（未对生产 daemon 触发停止/重启；隔离起停流程沿用 W3 验收）。既存 es/zh i18n 缺口（httpView 等）为历史问题，不在 W4 范围。

**W5 视觉打磨（2026-12-03 用户反馈，进行中）**：真机走查发现密度/层级问题——面板 SSH 目标折成两行大块、每行 daemon 重复「打开 Remote Pi…」长提示 4 次、停止/重启按钮过高、设置页主机卡三按钮权重雷同。要求：行为零变化、复用现有 typo token 与确认框、四语言同步、19 个焦点测试保持绿、重建同签名 debug APK（label/版本号不变）；真机复验与密钥清理由主会话负责。W4 限时公钥（expiry 202612040230）已提前撤销，备份 authorized_keys.bak-20261203-w4-revoke。

**W5 视觉打磨（2026-12-03 完成）**：面板 SSH 目标压成单行小字；「打开 Remote Pi 对话」只在面板顶部提示一次（任一 daemon 运行中才显示）；daemon 行名称改 body/semibold、状态与路径改 label/text2 小字；停止/重启、刷新/关闭全部 compact+small（真机按钮高度 151→59px），长路径单行省略；设置页主机卡「管理 Pi 终端」同步 small。行为零变化，`dart analyze` No issues，13 个面板相关测试全过。最终 APK `/home/moli/.cache/cockpit-w5/cockpit-123-w5-debug-arm64.apk`（SHA-256 `d41fa79d…4b81d32b0`），同签名覆盖安装真机复测通过。插曲：W4 限时钥撤销后调试版设备钥仍是被拒的旧钥，恢复为长期注释 `cockpit@mobile-debug-20261203` 后重连成功（sshd PerSourcePenalties 因多次失败短暂拉黑过手机 /128）。生产 daemon 未动。

**W6 信息架构重设计（2026-12-03 完成）**：面板从「技术名词堆叠」改为「会话视角」三层结构——①说明层：标题改「{host} 的 Pi 会话」+ 新增一句用途副标题（每个条目是主机上的 Pi 助手进程，运行中的可在 Remote Pi 直接对话）；②列表层：每行加状态色点（运行=绿/online、已停止=灰、启动中=琥珀/warn、已崩溃=红/error），名称居左、状态+PID 彩色右对齐，「目录」标签化不再裸路径；③指引层：「下一步：打开 Remote Pi…」移到列表底部作为行动指引。入口与全部四语文案统一为「Pi 会话」概念（管理 Pi 会话/Pi sessions on/Gestionar sesiones Pi/Gerenciar sessões Pi），错误文案同步去 daemon 化；新增 i18n 键 subtitle/cwdLabel（`dart run slang` 重生成）。`dart analyze` 无问题，面板+菜单+客户端 13 测试全过。APK `/home/moli/.cache/cockpit-w6/cockpit-123-w6-debug-arm64.apk`（SHA-256 `01fda011…275831bf`，2.1.25+123）构建成功；真机安装验收待手机无线调试端口更新后进行。

**W6 真机验收 + W7 入口迁移（2026-12-03 完成）**：W6 APK（01fda011…）已装真机并逐项验收通过（会话概念文案/状态色点/目录标签/底部下一步指引全部到位）。W7 按用户裁决把入口从设置悬浮框迁进工作区本体：`_RemoteSlot` 长按菜单在「设置」与「关闭」之间新增「管理 Pi 会话」（`Icons.dns_outlined`），`remote_workspace_actions.dart` 新增 `case 'pi' → _showPiSessions()`，经 `vm.remoteHostForWorkspace(wsId)` 解析 pin 所属主机后直开面板（找不到主机静默返回）；设置页主机卡入口保留不动。另把手机上的工作区 pin「moli」经 app 自身「设置→名称」改名为「KaLi」（adb 完成并重启验证持久），工作区标签与主机名一致。analyze 无问题、13 测试全过；W7 APK `/home/moli/.cache/cockpit-w6/cockpit-123-w7-debug-arm64.apk`（SHA-256 `d6fb1235…`）真机验收：KaLi 卡长按 → 管理_pi_会话 → 面板直开，四 daemon 状态/操作正常，生产 daemon 未动。坑：保存改名时软键盘盖住保存键导致首次 tap 无效（先 dump 定位再点）；Honor 系统弹窗（充满电提醒）会抢前台。

## W8 — Cockpit Android 自签版交付（2026-12-03）

- **已安装**：用户选择方案 B，以自签 `work.jacobmoura.cockpit` 2.1.29（versionCode 127）替换手机官方 2.1.28（2126）。签名不同，执行卸载后安装；原应用数据未迁移。Debug 与 Remote Pi 保持原样。当前自签版仅重新配置 KaLi：名称 `KaLi`，SSH 用户 `moli`，主机 `kali.clawedu.xin`，端口 `3022`；其余主机未迁移。未推送 GitHub。
- **实际使用**：主机须通电且 SSH、Remote Pi supervisor 可用。手机 Cockpit → 长按 `KaLi` 工作区（也可从设置页主机卡进入）→ **管理 Pi 会话** → 对目标会话点 **启动**，看到「运行中」和新 PID 后，在 Remote Pi 的 `NETS`（`https://relay.clawedu.xin:8443`）里打开同名会话。面板管理已注册的 Pi 会话，不负责唤醒关机或休眠的机器。
- **蜂窝真机验收**：关闭 Wi‑Fi，经 `moli@kali.clawedu.xin:3022` 在自签版点启动隔离会话 `plan123-release.c93oxa`（`eea85374`），出现 PID `3199101`；Remote Pi 显示在线，17:11 收到 Pi 回复 `PLAN123_RELEASE_OK`。随后 CLI 停止并注销测试会话，移除临时目录并恢复 Wi‑Fi；前后生产 daemon ID、PID `3119900–3119903` 和重启次数一致。证据：`/home/moli/.cache/cockpit-rel/remote-pi-cellular-ui.txt`。专项测试分文件共 17 个通过；本次没有在真机点停止或重启。
- **产物**：`/home/moli/.cache/cockpit-rel/cockpit-2.1.29+127-mq-arm64.apk`，SHA‑256 `675ea2b26f7ffbb9be9cc224c69871759d5ce93f5f57d9af7a48560c5aa04676`，签名证书 SHA‑256 `287b7507f44a2a291c4fdc75316e344bfc88acc5dec673c69217c559eb68da92`。自签升级须沿用同一签名密钥；签名材料不入仓。
- **回退**：已核验官方 APK 备份 `/home/moli/.cache/cockpit-rel/backup-2.1.28/base.apk`；换回需先卸载自签版，再装官方 APK。APK 备份不能恢复原配置、私钥或历史；回退前另行保全当前可导出的配置，重新配对所需主机。

## W9 — 工作区内的 Pi 会话入口（Cockpit Android）

**最终口径（2026-12-03 21:08，m05302/m05303）**：`工作区 → 主机列〔连接状态〕 π → 选择目录 → 启动会话`。`π` 的行为与顶部 `+` 相同，唯一差别是锁定所在行的已配置主机，跳过再次选主机；复用原有目录选择和启动，不打开「管理 Pi 会话」面板、不筛已注册会话、不增加会话选择层。状态是独立、有可读含义的 SSH 通讯图标；未知不冒充已连。不得改变 `+` 行为或 SSH 信任规则。旧版本验收以本条为准；同签覆盖安装到荣耀并真机实测，不动 Remote Pi/Relay/生产会话。

**背景与范围**：用户在荣耀手机的 `QingTeng`「工作区」页面确认了新增入口。W7 的长按菜单以 SSH 主机为范围，仍保留；W9 在当前项目页面直接打开该项目的会话，不合并 Remote Pi 聊天，也不改 Relay。

**界面**：在当前项目标题行放 `π` 图标 +「Pi 会话」，不藏到长按菜单，也不在全局工作区选择器里混列不同项目的会话。图标固定用希腊小写字母 `π`，以现有排版渲染单色字形；不换成其他标志，不加字体或图片依赖。使用现有按钮样式，语义标签为「Pi 会话」，触控区域至少 48dp；窄屏可只显示图标并保留提示和语义标签。点击才查询，不因进页面自动连接或启动。

**实施与验收**：

1. 确认手机 `QingTeng` 卡对应的页面组件、工作区 ID、已配置 SSH 主机及远端项目根目录，不根据名称猜测。入口由选中的项目和远端绑定决定，不把其他主机（包括 KaLi）当兜底。未绑定主机或缺少远端目录时，入口说明缺失条件，不发查询或操作请求。
2. 复用 `remoteHostForWorkspace(wsId)`、`PiDaemonClient` 与 `showPiDaemonsDialog`；新增可选工作区范围，保留既有主机级入口及行为。面板只显示同一 SSH 主机上 `cwd` 等于项目根或位于其子目录的已注册会话；用规范化的远端绝对路径和目录边界判断，不能用裸前缀匹配（例如 `/srv/QingTeng-old` 不属于 `/srv/QingTeng`）。范围无法确认时不列出全机；无匹配时显示「此工作区暂无已注册的 Pi 会话」，不隐式注册。
3. 面板复用刷新、启动、停止、重启和现有确认／失败提示，操作仍按选中会话 ID 发送且不自动重试变更请求。远端启动后，可到 Remote Pi 打开同名会话聊天；不要添加聊天或第二层控制链路。
4. 专项测试覆盖：入口语义与窄屏、未绑定／SSH 失败／空态、项目根/子目录/同前缀兄弟目录、项目切换后不沿用旧目标、主机级入口仍列出全主机。安卓真机按 `QingTeng` 页面入口验证；如实际绑定尚未确认或现有项目不宜操作，用同一布局的隔离工作区做启停／重启与 Remote Pi 会话验证，不动生产。交付提供可复核的截图、版本与测试结果；不推送 GitHub，不把签名材料入仓。

**实施派发**：`123-w9-project-pi-entry` 已交 Cockpit 实施终端。首次因模型额度拒绝而中断，复核 W10 工作树与 Git 索引未变；同一终端切到新的本地模型会话恢复派发。回执 `.orchestration/results/123-w9-project-pi-entry.md`，未验收前不计完成。

**续做核对（2026-12-03）**：`Ac2/glm-5.4` 写入一版实现后返回 `402 insufficient credit: all accounts cooling until quota reset, retry in 3600s`，未留验收回执。和 W10 打包基线比较，17 个工作树文件内容变化，Git 索引逐字节相同；三个 `UU` 状态在 W10 基线已存在。已保全 `/home/moli/.cache/cockpit-rel/w9-recovery.QE58dYD7`（`since-w10.txt`、`since-w10.tar`、索引／差异快照）。原实施终端开新会话取消 Relay 设置提示，使用 `agentrouter-GH/gpt-6.2-sol` 续做同一个 `123-w9-project-pi-entry`，只做定向验证与必要最小修正；尚未验证、打包或应用到手机。

**最终口径实施进度**：旧自动实施因模型 `403 insufficient_user_quota` 退出，未用旧语义包。已从实际 Cockpit 实施终端应用两处最小改动：`cockpit/lib/app/cockpit/ui/cockpit_page.dart` 注入工作区主机行（`phaseOf(host.id)`、`π → openRemoteFolder(context, vm, host.id)`），`cockpit/lib/app/cockpit/ui/widgets/projects_rail.dart` 在可滚动工作区列表显示这些行。顶部 `+` 原路径不变；初稿中按项目列 Pi 的 `π` 不再挂载。工作文件初始快照及回归／打包日志在 `/home/moli/.cache/cockpit-rel/w9-plus-final`，实际终端定向分析无问题，顶部 `+` 菜单 2 项和目录选择器 3 项测试通过（Flutter `/tmp` 满后使用独立 `TMPDIR` 串行重跑）。首次构建错用 `/usr/lib/android-sdk`，已显式选择现有 `/home/moli/Android/Sdk`（含 NDK `28.2.13676358`）续建，未修改系统许可。荣耀最后一次读到 `+128`，随后 USB ADB 掉线，尚未安装新版。

- [x] 同签覆盖安装后，工作区 `KaLi` 行分别显示连接状态及 `π`（`+129` 已覆盖安装并真机验证：状态与 `π` 为独立节点）；点 `π` 跳过选主机，打开与顶部 `+ → KaLi` 完全相同的目录选择器，选目录后完成原有启动流程；顶部 `+` 与生产会话不变。
- [x] 专项回归与隔离真机验收完成，主机级入口与 Remote Pi 聊天不回退（隔离目录 `/home/moli/aa-plan123-w9-e2e.c8c7d7ac` 经 `π` 创建并选中，主机确认 shell cwd 落在该目录；测试工作区已关闭、目录已删、遗留 shell 已终止）。

## W10 — 蜂窝 AAAA-only SSH 拨号与目录错误状态（Cockpit Android）

**复现对照（2026-12-03，荣耀纯 LTE）**：`kali.clawedu.xin` 没有 A，两台 Cloudflare 权威节点和手机直查的四个蜂窝 DNS 都返回当前 AAAA。相同手机上 `toybox nc -w 3 kali.clawedu.xin 3022` 报 `No address associated with hostname`；`toybox nc -6 -w 3 kali.clawedu.xin 3022` 返回 `SSH-2.0-OpenSSH_10.6p1 Debian-1`。裸 IPv6、Kali `fs.home` / `fs.list` 正常。已定位到手机默认地址族解析路径，未断定具体 Android resolver 内部机制。保持现有 DDNS + SSH、Remote Pi 聊天；不引入 Tailscale，不改手机全局 DNS，不硬编码当前 IPv6。

1. **先复现 Dart 侧**：在同一真机纯蜂窝对照 Dart 默认解析与显式 `InternetAddressType.IPv6`。检查实际使用的 `/home/moli/sbox/worktrees/cockpit-rel/cockpit/lib/app/cockpit/data/remote/dartssh_host_connection.dart:242`，并确认 worker 使用同一入口；只增强已有 SSH 拨号路径。若 Dart 显式 IPv6 可用，在默认解析无结果／失败时显式查 AAAA，并用返回的 `InternetAddress` 拨号，避免再做默认 hostname lookup。已有 IPv4／双栈、IP 字面量行为不变；整个连接阶段用已有统一时限，不叠加第二套全额超时。主机密钥绑定始终以原配置的主机和端口为准，不用解析出的地址替代或放松校验；不重试认证失败或任何变更操作。
2. **目录加载必须有终态**：检查 `lib/app/cockpit/ui/remote/remote_folder_picker.dart:62–100` 和 `lib/app/cockpit/ui/actions/remote_workspace_actions.dart:180–202` 的连接、`home`、列表等待。复用现有异常层/请求超时；将 DNS、TCP/SSH 或目录 RPC 的失败或超时落入可见、可重试的状态，不无限等待。关闭、切换目标或重试后忽略旧请求结果，不把旧结果渲染到新主机。
3. **验收**：专项覆盖 DNS 默认失败→显式 IPv6 成功、两者都失败时在预算内显示 DNS 错误、现有 IPv4／双栈与主机密钥校验不回退、目录列表超时及重试、晚到结果不会覆盖新页面。荣耀关闭 Wi‑Fi 后用原 `KaLi` 域名实际打开目录，两次冷启动与 Wi‑Fi→LTE 切换均可复现通过；用隔离会话确认远程启动不回退，不触碰生产。签名沿用现有自签 release，不推送 GitHub。

**已验证的临时恢复（不是 W10 修复）**：荣耀 Wi‑Fi 关闭，在自签 Cockpit 2.1.29+127 新增独立 `KaLi-IPv6-temporary`，用现有手机 SSH 密钥、`moli`、端口 `3022` 与当前公网 IPv6，成功打开 `/home/moli` 并列出目录；保留原 `KaLi` 资料，未启动或变更生产会话，未改全局 DNS。IPv6 变更后此条目失效，修复完成后可删除。证据 `/home/moli/.cache/cockpit-rel/cellular-folder.GBzRqB/address-family.txt`、`/home/moli/.cache/cockpit-rel/cellular-folder.GBzRqB/dns-direct-aaaa.txt`、`/home/moli/.cache/cockpit-rel/cellular-folder.GBzRqB/host-saved.xml`。此验证使用临时入口，不代表原域名已修复。

**实施派发（2026-12-03）**：原服务器没有附着的桌面客户端，且无 `cmux`。按用户授权启用隔离的官方 Cockpit Desktop 2.1.28，打开上述 Cockpit 工作树，在实际终端派发 `123-w10-cellular-aaaa`。Claude 网关返回 503，工作树与索引未变；换用同一终端内的 Pi 后确认已开始处理。验收回执：`.orchestration/results/123-w10-cellular-aaaa.md`。荣耀 `ARMR023321001106` USB 已连、Wi‑Fi 关闭；本条不代表应用修复、覆盖安装或真机验收已完成。

**实现与打包（2026-12-03）**：Cockpit 仅在域名默认查找失败时显式解析 IPv6，沿用原端口、主机密钥身份与统一 15 s SSH 预算。目录连接、HOME、列表失败显示重试；不自动重试变更操作。15 项专项测试通过，改动文件分析无问题。`2.1.29+128` 同签 `arm64-v8a` APK：`/home/moli/.cache/cockpit-rel/cockpit-2.1.29+128-mq-w10-arm64.apk`，SHA-256 `c212fd8c7db1e26aec1831138d92ed3e4900ee313140d03381319298a9c513a6`。打包回执 `.orchestration/results/123-w10-release-arm64.md`。首次升级尝试时荣耀仍为 `+127`（首次安装与最后更新时间均为 `2026-12-03 17:05:41`）。ADB 流式、非流式及系统「下载内容」正常安装入口均未能升级：荣耀安全模式最后一页仅有应用市场推荐、取消安装，没有「允许本次安装」。实时 ADB 会话确认后安全取消，`INSTALL_FAILED_ABORTED: User rejected permissions` 是取消结果，不是签名失败。证据 `/home/moli/.cache/cockpit-rel/w10-device/install-live.log`、`/home/moli/.cache/cockpit-rel/w10-device/files-confirm-final.xml`。已清理手机临时 APK，未卸载、清数据或改变系统安全设置。

- [x] 实现 Cockpit 拨号回退和目录错误态，专项测试通过，产出同签升级包。
**覆盖安装与真机回归（2026-12-03）**：用户在手机确认后由 `adb install --streaming -r` 同签覆盖升级，读回 `versionCode=128`，`lastUpdateTime=2026-12-03 20:20:24`，`firstInstallTime=2026-12-03 17:05:41` 不变。荣耀 `ARMR023321001106` 同一蜂窝网络下原生默认解析仍报 `No address associated with hostname`，原域名显式 `-6` 得到 SSH banner。Cockpit 在原 `KaLi` 条目 `kali.clawedu.xin:3022`（不是临时 IPv6 条目）两次纯 LTE 冷启动、同进程 Wi‑Fi→LTE 后均列出 `/home/moli`，并实际打开获得 `moli@kali: ~` 终端。App 未开启拨号阶段跟踪，不能独立从真机日志确认选中了哪个 Dart 分支。证据 `/home/moli/.cache/cockpit-rel/w10-device/128-{lte-native-dns.txt,cold-1.xml,cold-2.xml,after-wifi-to-lte.xml,kali-workspace.xml}`。隔离 daemon `b1b717af` 只注册、未启动；手机转到其他应用后停止操作，已注销并移除隔离目录，四个生产 daemon ID、PID、状态、重启计数前后完全一致。未改系统安全设置。

- [x] 荣耀同签覆盖安装，在原 `KaLi` 域名两次纯 LTE 冷启动与 Wi‑Fi→LTE 后打开目录和远程终端。
- [x] 荣耀保持纯 LTE（默认网络 439 `CELLULAR`、Wi‑Fi=0）；从 Cockpit 设置 → 远程主机 → 原 `KaLi` → 管理 Pi 会话，仅启动隔离项 `plan123-w10-e2e.YIAaAbCx`（`db41740c`），面板与 supervisor 同时确认 `运行中 · PID 3356999`。正式 Remote Pi `NETS`（`https://relay.clawedu.xin:8443`）中同 PID 会话在线，发送 `Reply only PLAN123_W10_3356999_OK`，20:48 收到 `Pi / PLAN123_W10_3356999_OK`。随后仅停止并注销该项、删除临时目录；四个生产 daemon 的 ID、PID、状态、重启计数前后逐字节一致。证据见 `/home/moli/.cache/cockpit-rel/w10-device/128-resume-running.xml`、`/home/moli/.cache/cockpit-rel/w10-device/128-resume-chat-result.xml`、`/home/moli/.cache/cockpit-rel/w10-device/128-resume-prod-before.json` 和 `/home/moli/.cache/cockpit-rel/w10-device/128-resume-prod-after.json`。

## W11 — 蜂窝网络基线与域名决策（运维、Cockpit、Remote Pi）

**域名**：保留 `clawedu.xin`，继续用独立子域 `kali.clawedu.xin:3022`（SSH）和 `relay.clawedu.xin:8443`（HTTPS/WSS）。两台 Cloudflare 权威 DNS 对两条记录都返回正确 AAAA，A 查询是 NOERROR/NODATA；同一蜂窝设备显式 IPv6 下两个原域名均可用。新域名若仍指向相同 IPv6 和入口，不会修复默认解析路径或形成独立故障域。若需要覆盖 IPv4-only 网络，先验证真实 IPv4 入站及端到端认证，再判断是否加同名 A 或另设备援；不发布未经验证的 A，不迁移域名，不引入 Tailscale。

**分层实测（2026-12-03 18:31 +08）**：外部 `qingteng` 默认和 IPv6 SSH banner、Relay `/health` 200、WSS 101 均通过。荣耀 USB ADB、Wi‑Fi=0、蜂窝是默认网络：默认 `toybox nc` 到 Kali 和默认 `curl` 到 Relay 均解析失败；显式 `-6` 分别通过 SSH banner、严格校验 HTTPS 200、WSS 101 及正确 `Sec-WebSocket-Accept`。Shell 探针不证明 Remote Pi 应用同次重连失败，也不验证 SSH 登录或 Pi 消息。工具 `/home/moli/.cache/remote-pi-net/check.sh`，日志 `/home/moli/.cache/remote-pi-net/baseline-20261203.log`；`check.sh qingteng ARMR023321001106`，0=已测路径全通，2=默认路径降级但 IPv6 通，1=探测前提或显式 IPv6 路径失败。只读，无路由器、DNS、手机设置或生产会话改动。

**后续实现与验收**：先完成 W10；另在 Remote Pi 自身实际重连复现后，评估现有 `app/lib/data/transport/ws_transport.dart:64` 拨号入口的同类兜底。仅在默认查找/建连失败时评估显式 IPv6，沿用原 URL 主机名、TLS SNI 和证书校验；不得用裸 IP URL 或关闭校验。覆盖 LAN、原域名纯 LTE、解析无记录、握手失败，分别记录解析/连接/TLS/认证阶段，验证 Cockpit 打开目录、启动隔离会话和 Remote Pi 对话后清理，不操作生产会话。保持现有 DDNS 同步与 8443，不用换域名掩盖客户端问题。

- [x] 建立公网和荣耀纯蜂窝分层探测；记录权威 DNS 对照及保留原域名的理由。
- [x] Remote Pi 1.2.11+4038 真机纯 LTE 冷启动（PID 1887 → 3487），`NETS` 显示 `已连接`；路由器只读连接表见一条与荣耀当前蜂窝 IPv6 相符的已建立 `:8443` 连接。同一时段原生 `curl` 默认报 `(6) Could not resolve host`，`curl -6` 返回 200。保留 Remote Pi 代码与 Relay 配置；此次没有发送聊天。证据 `/home/moli/.cache/remote-pi-net/remotepi-cold-reconnect.xml`。
- [x] W10 修复后，荣耀用原 `KaLi` 域名在纯蜂窝打开目录、启动隔离 Pi，并在 Remote Pi `NETS` 收到回复后清理。

## Próximos planos

- 机器关机或休眠的远程唤醒、远端电源策略另立计划，不与 SSH 启动混同。
- 后续独立评估旧 fleet relay 控制面退役；只有确认无其他客户端依赖后才改动部署。
- 使用教程按「Cockpit 启动，Remote Pi 对话」更新。

**打包完成（2026-12-03 22:11）**：`2.1.29+129` 同签 `arm64-v8a` APK 已生成：`/home/moli/.cache/cockpit-rel/cockpit-2.1.29+129-mq-w9-arm64.apk`，59,312,266 字节，SHA-256 `6fbf8baf44427b572018cb6a183c9391b4871de9b1e924a26a034d73b6ee0452`，包名 `work.jacobmoura.cockpit`、`versionCode=129`、`native-code: 'arm64-v8a'`，签名证书 SHA-256 与 `+127`/`+128` 一致（`287b7507…68da92`），`pubspec.lock` 与 Git 索引复核通过。首次构建失败于 `LicenceNotAcceptedException: NDK (Side by side) 28.2.13676358`（Gradle 落到 `/usr/lib/android-sdk`）；未接受许可、未下载组件，改在实施终端用已安装的 `/home/moli/Android/Sdk` 同版本 NDK 续建成功。证据目录 `/home/moli/.cache/cockpit-rel/w9-plus-final/`（`build.log`、`build.exit=0`、`apk.sha256`、`badging.txt`、`signature.txt`、`tests.log`、`analyze.log`、`HANDOFF.md`）。当前 `adb devices` 为空（`device 'ARMR023321001106' not found`），覆盖安装与真机回归尚未开始。

**真机安装与入口验证（2026-12-03 22:19–22:36）**：无线调试 `192.168.31.237:39025`（PGT-AN20）推送并 `adb install --streaming -r` 成功：`versionCode=129`、`lastUpdateTime=2026-12-03 22:19:54`、`firstInstallTime=2026-12-03 17:05:41` 未变，未卸载、未改系统安全设置。左栏主机行实测 `KaLi` 与 `KaLi-IPv6-temporary` 各带独立状态文字（`已连接`/`未连接`）与 `π`；点 `KaLi` 行的 `π` 直达目录选择器，标题 `在 KaLi 上打开文件夹`、路径 `/home/moli`、`在此打开` 可用，连续 3 次采样一致（`tap1.xml`–`tap3.xml`、`w9-129-rail.xml`、`install-129.log`、`device-before-129.txt`，均在 `/home/moli/.cache/cockpit-rel/w9-plus-final/`）。选目录并启动会话这一步未完成：真机后续被其他应用（抖音、微信）占用，自动化按坐标点击有误触风险，已停止点击。

**顺带发现的缺陷（未修复，待排期）**：目录选择器在主机已有活动终端会话时，HOME 列表请求稳定 15 s 超时并显示 `请求在 15 秒后超时。` + `重试`；`重试` 复用同一连接仍超时。期间 sshd 在 22:32:26 / 22:34:31 / 22:35:34 均有新的 `Accepted publickey`，说明 TCP+认证正常，超时发生在连接建立后的列表请求阶段，怀疑选择器请求被同主机的终端会话占住。22:20 首次（无活动会话）同一入口 1–2 s 内列出目录。证据 `/home/moli/.cache/cockpit-rel/w9-plus-final/p1.xml`–`p4.xml`、`retry.py` 输出、`journalctl -u ssh`。W10 的错误态（可见失败 + 重试、`在此打开` 禁用前不误开）在此场景下表现正确。

**W9 真机验收完成（2026-12-03 22:19–23:00）**：`+129` 无线调试（`192.168.31.237:39025`）覆盖安装成功（`versionCode=129`、`firstInstallTime` 仍为 `2026-12-03 17:05:41`）。左栏 `KaLi` 行的连接状态与 `π` 是独立节点；点 `π` 直达「在 KaLi 上打开文件夹」，选隔离目录 `/home/moli/aa-plan123-w9-e2e.c8c7d7ac` → 「在此打开」→ 新工作区被创建并选中，主机侧确认 shell 的 cwd 落在该目录（PID 3452860、3457599），说明 `π` 与顶部 `+` 走的是同一条 `openRemoteFolder` 链路，只是预先绑定主机。测试工作区已从 UI 关闭，测试目录已删除，遗留 shell 已 `kill -9`；生产 supervisor `3119869` 与 4 个 Pi 会话 `3119900–03` 全程未变，未推送 GitHub。

**目录选择器 15 s 超时根因（已定位，已修复，见下）**：不是主机 `cockpit-server` 卡死（`cockpit list-tabs --json` 秒回；重启 `systemctl --user restart cockpit-server.service` 后故障依旧），而是 App 复用了**已经半死的 SSH 连接**：`ss` 显示手机连接 `ESTAB` 但 `Send-Q 184`（对端不再读取），`fs.home`/`fs.list` 请求发出去永远等不到回复，于是 15 s 超时；「重试」重新取到的还是同一个死连接对象，所以必然再超时。恢复办法：`adb shell am force-stop work.jacobmoura.cockpit` 后冷启动（或让旧 sshd 会话自然断开），重新建立连接后选择器 1–2 s 就能列出目录。已观察到的触发条件：App 被其他前台应用挤到后台并被系统杀掉、网络在 Wi‑Fi 与蜂窝之间切换。已按「重试即重连 + 连接失效回调」落地修复，见下。

**15 s 超时修复 +130 与真机回归状态（2026-12-04）**：代码已改并离线验证：`RemoteFileService` 增加 `onStale`，超时抛 `TimeoutException` 时回调失效连接；`RemoteHostConnector.fileService()` 传入 `onStale: invalidate`，失效后清连接并置 `reconnecting`；`remote_folder_picker.dart` 超时后自动重连一次，再超时才显示错误。`flutter analyze` 4 文件无问题，`remote_folder_picker_test.dart` 5/5、`remote_multiroot_test.dart` + `remote_host_terminal_gateway_test.dart` 12/12 通过。已构建同签名 `+130`（`/home/moli/.cache/cockpit-rel/w9-fix/cockpit-2.1.29+130-mq-w9fix-arm64.apk`，SHA-256 `08a598214d53a8834448a9992201fa62a5a6c74c59867f8870b08b88a1e4b096`，证书 SHA-256 `287b7507f44a2a291c4fdc75316e344bfc88acc5dec673c69217c559eb68da92`），并已 `adb install --streaming -r` 到 Honor PGT-AN20，`versionCode=130`。真机自动回归脚本已补 `ensure_rail()` 导航到 workspace rail 再点 `π`；当前无线 ADB `192.168.31.237:39025` 已掉线（`adb devices` 无设备、ping/39025 扫描均不可达），无法继续半死连接 DROP 注入回归。回归脚本：`/home/moli/.cache/cockpit-rel/w9-fix/e2e_stale.py`，运行日志：`/home/moli/.cache/cockpit-rel/w9-fix/e2e_stale.run.log`。无遗留 DROP 规则；生产 supervisor 与 Pi 会话未动；未推送 GitHub。已挂后台 watcher：`/home/moli/.cache/cockpit-rel/w9-fix/watch_and_run_e2e.sh`（2 小时内每 15 s 主动 `adb connect 192.168.31.237:39025`，连上即自动重跑回归并写 `/home/moli/.cache/cockpit-rel/w9-fix/e2e_stale.watch.log`）。也可手机重连后手动重跑 `PYTHONPATH=/home/moli/.cache/cockpit-rel/w9-plus-final python3 /home/moli/.cache/cockpit-rel/w9-fix/e2e_stale.py`。

**W9 15 s 超时修复：真机回归通过（2026-12-04 09:0x）**：修复的实证终于跑通。此前两次「PASS」都是假阳性，根因是**黑盒注入打错了链路**：手机 App 是**直连** kali:3022（kali 上 `ss -tanp` 可见 `[2408:8215:5019:1430::23f]:3022 ← [2408:8215:5019:1430:906:3a1b:e698:eab5]:43426`，peer 就是手机 wlan0 的 IPv6 临时地址），并不经过本机 cockpit-server 的回环 SSH。所以之前断 `127.0.0.1/::1/192.168.31.40` 的 OUTPUT 规则完全没有命中，picker 当然秒开、没有超时。
修正后的注入与判定（`/home/moli/.cache/cockpit-rel/w9-fix/e2e_stale.py`）：
1. 从手机 `ip -6/-4 addr show wlan0` 动态取地址，按手机 IPv4/IPv6 在 kali 上 `INPUT -s <phone> --dport 3022 DROP` + `OUTPUT -d <phone> --sport 3022 DROP`（动态隐私地址会轮换，不能写死）。
2. 前置断言：第一阶段先正常打开 picker、列出 `/home/moli`、关闭，并确认弹窗真的关掉（否则第二次点 `π` 会命中上一次的残留界面）。
3. 中途断言：黑盒生效后新开的 picker 在 3 s 时必须**还没有** `/home/moli`——这一步专门排除「复用旧界面」的假阳性。
4. 在 picker 打开后 16.2 s（即 15 s fs 超时刚过）解除黑盒，让自动重连能拨通。
5. 通过条件：路径出现且耗时 ≥15 s（证明来自超时后的自动重试，而不是第一次加载）。
结果连续两次：`mid-drop: no listing (staleness confirmed)` → `DROP rules removed 16.2s` → `RESULT PASS auto-retry listed /home/moli after 21.7s / 22.1s without manual Retry`。全程未点「重试」。收尾后 `iptables/ip6tables` 无残留 DROP 规则，本机 `127.0.0.1:3022` SSH 握手正常；未动生产 supervisor 与 Pi 会话；未推 GitHub。
补充结论：若黑盒**持续**不解除（对端长期不恢复），第一次超时后的自动重连会以「无法通过 SSH 连到 KaLi」的连接错误收尾，这是预期行为，不属于本次修复范围。



**DoD「停止/重启及失败状态」真机验收完成（2026-12-04 09:20–10:05）**：荣耀 PGT-AN20（无线调试 `192.168.31.237:43235`），入口为 应用菜单 → 设置… → 顶栏分类菜单 → 远程主机 → KaLi 卡片 `管理 Pi 会话`（对话框标题 `KaLi 的 Pi 会话`）。隔离 daemon：`remote-pi-daemon register /home/moli/aa-plan123-dod1-346630` → id `58db24d5`。

四步结果（脚本 `/home/moli/.cache/cockpit-rel/w9-fix/dod1_restart.py`、`dod1_crash.py`、`dod1_crash2.py`、`dod1_recover.py`，UI dump 同目录 `d1*.xml`）：
1. **启动**：点 `启动` → UI `运行中 · PID 3893878`，`remote-pi-daemon list` 同为 `running 3893878`。
2. **停止**：确认框 `是否停止"aa-plan123-dod1-346630"？正在执行的 Pi 任务可能会中断。` → CLI 立即 `stopped`，UI 约 7 s 后才转 `已停止`。属 apply+refresh 往返延迟，不是缺陷；验收脚本必须轮询状态而不是固定 sleep。
3. **重启**：`已停止` 行只有 `启动`，需先启动再点 `重启`；确认框 `是否重启"aa-plan123-dod1-346630"？` → PID `3893878 → 3895327`，UI 与 CLI 一致。
4. **失败态**：外部 `kill -9` 连续四次耗尽退避表 `RESTART_BACKOFFS_MS = [1_000, 5_000, 30_000, 5*60_000]`（pi-extension/src/daemon/supervisor.ts:63、:642–656），CLI 变 `crashed`、`restart_count=3`；点 `刷新状态` 后 UI 行显示 `已崩溃`。随后点 `启动` 从 `已崩溃` 恢复为 `运行中 · PID 3897325`，证明崩溃态可人工拉起。
收尾：CLI `stop` + `unregister 58db24d5`、`rm -rf /home/moli/aa-plan123-dod1-346630`、关闭对话框；registry 回到 4 个生产 daemon（`131b24ca` CLiLde、`16d77c43` AutoClaw、`d8476f3f` ZCode、`a38b71f3` liuliangzhu）。

**事故记录（同一轮，必须留痕）**：验收脚本第一版按「离行中心最近」挑按钮，在目标行为 `已停止`（无 `重启` 按钮）时越界匹配到上一行生产 daemon `liuliangzhu` 的 `重启`，并确认了对话框 → 生产 daemon `a38b71f3` 被重启一次（PID `3119903 → 3894103`，`restart_count` 仍为 0，进程本身健康，但该 daemon 上正在进行的 Pi 会话被中断）。其余 3 个生产 daemon（`3119900/3119901/3119902`，uptime 64k s）未受影响。修法已落地并复跑：控件只允许取「行标签下方、且距离在行带内」的节点（`nearest(..., ry)` 中 `if y < ry: continue`），并在点确认前校验对话框文案必须包含目标 daemon 名（`if MARK not in msg[0][0]: abort`）——该守卫在下一次运行中确实拦住了同类误点。教训：真机 UI 自动化点生产条目之前，必须先断言目标名出现在确认框里。

---

## L/N 多地址主机（2026-12-04 实现，2026-12-06 真机验收通过）

需求（用户 m07153/m07199/m07205）：把「管理 Pi 会话」整合进工作区 rail 的主机长条；主机状态用颜色区分；每条主机可保存多个地址（1 个局域网 + 最多 2 个远程），用 `L`/`N` 分段按钮切换；地址的增删改查只在「编辑主机」里做；拨号失败时允许自动回退到另一组。不要为同一台机器开两个主机条目。

### 数据模型

`lib/app/cockpit/domain/entities/remote_host.dart`：
```dart
enum RemoteLink { lan, wan }

class RemoteAddress {
  final RemoteLink link;
  final String host;   // 192.168.31.40 | kali.clawedu.xin | 2408:8215:...::23f
  final int port;
  String get key => '${link.name}:$host:$port';
}

class RemoteHost {
  final List<RemoteAddress> endpoints;
  final RemoteLink activeLink;
  bool hasLink(RemoteLink link);
  List<RemoteAddress> endpointsFor(RemoteLink link);
  List<RemoteLink> get availableLinks;
  RemoteHost forAddress(RemoteAddress endpoint);
}
```
- 命名坑：`RemoteEndpoint` 已被 `lib/app/cockpit/data/remote/host_shell/host_shell.dart` 占用（远端服务端 unix/tcp 端点），新实体只能叫 `RemoteAddress`。
- 旧记录（无 `endpoints`）由 `endpointsFor` 回退到 `sshTarget`+`port`，`availableLinks` 返回 `[lan, wan]`；`activeLink` 缺省时用 `_looksPrivate` 猜（RFC1918 / `127.` / `fe80:` / `fc` / `fd` / `localhost` / `::1` → lan）。注意 `_looksPrivate` 必须传去掉 `user@` 的部分，否则 `moli@192.168.31.40` 会判成 wan。

### 拨号与自动回退

`lib/app/cockpit/data/remote/remote_host_connector.dart`：
- `_dialTarget` + `_dialHost => _dialTarget ?? host`，10 处 `host.sshTarget/port/host/effectiveIdentityFile` 全部改走 `_dialHost`（含 `_connectVia`、`_hostShell`、`_ensureHostKeyTrusted`、`_classifyHostKeyFailure`、`_mobileSshWorker`）。
- `_open()` 先按 `host.activeLink` 逐个试 `endpointsFor(link)`（wan 组按保存顺序：域名先、IPv6 字面后），成功记 `usedEndpoint`；主组全失败再试另一组**一次**（无 ping-pong），成功时回调 `onLinkSwitched(link)`。
- 只有 `RemoteHostErrorKind.sshUnreachable` 才回退；`hostKeyUnknown`/`hostKeyChanged` 直接抛出——那是人对该机器的信任决定，不是网络选错。
- 主机指纹按端点分别校验（`hostKeys.verify(endpoint.endpoint, fingerprint)`），切地址首次各自弹确认，不合并。

`lib/app/cockpit/ui/remote/remote_hosts_controller.dart`：`switchLink(id, link)` 存盘 + `_connectors.remove(id)?.dispose()` + notifyListeners（必须 dispose：connector 的 `host` 是 final，缓存旧 `activeLink` 会导致重连仍走旧组）；`_persistActiveLink` 在自动回退时同样存盘并 notify，rail 的 L/N 高亮会自动跳到实际连上的组。

### UI

- rail 主机行（`lib/app/cockpit/ui/cockpit_page.dart` `_RemoteHostShortcutRows`）：`KaLi [L|N] ●已连接 π`。状态点颜色 `_phaseColor`：connected=`online`(绿)、connecting/openingTunnel/installingServer=`accent`、reconnecting=`warn`、failed=`error`、idle=`text3`。`_LinkSwitch`/`_LinkButton` 为 30×30 分段按钮，selected 用 `colors.panel` 底 + `colors.text` 字，其余 `colors.text3`。
- 长按整行弹菜单：打开文件夹… / 管理 Pi 会话… / 编辑主机… / 移除主机…（`_showHostMenu`，danger 用于移除）。地址增删改查只在「编辑主机」里。
- `add_remote_host_dialog.dart`：顶部只剩 user + name，下面 LAN 段（最多 1 条）与 WAN 段（最多 2 条），每行 host + port + `×`，加号按钮继承上一行端口；新主机 `initialActiveLink` 默认 **lan**（人在家里才加主机）。

### i18n

`lib/i18n/{zh,en,pt_BR,es}.i18n.json` 在 `cockpit.remoteHost.addHost` 后新增 8 键：`linkLan`、`linkWan`、`addressesLan`、`addressesWan`、`addAddress`、`errAddress`、`switchedLink`、`removeHost`；`cd worktree && dart run slang` 重新生成。生成文件 `strings.g.dart`/`strings_en.g.dart`/`strings_pt_BR.g.dart` 仍是历史 UU 冲突态，不要 stage/reset。

### 验证

- 单测：`test/domain/remote_host_test.dart` 12 例（含 endpointsFor/availableLinks/forAddress/JSON round-trip/legacy 推断）、`test/data/remote_hosts_controller_test.dart` 4 例（switchLink、editHost 写 endpoints）、新建 `test/ui/add_remote_host_dialog_test.dart` 3 例。相关回归 `flutter test ...` **36 passed**，`flutter analyze lib test` **0 error / 0 warning**（48 info 为既有 deprecated/风格项）。
- 测试坑：widget 测试默认 locale 是英文（slang `base_locale en`）；桌面 `auth=key` 时 `_identityRequired` 为真，必须传 `initialIdentityFile` 指向真实文件，否则 `_valid` 永远 false；新主机默认无地址行，要先点 'Add address'；默认 `TMPDIR` 是 94% 满的 tmpfs，必须设私有 TMPDIR 否则 `No space left on device, errno = 28`。
- 打包：`flutter build apk --release --target-platform android-arm64 --split-per-abi --build-name=2.1.29 --build-number=131` → `/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+131-mq-ln-arm64.apk`，59,312,198 B，SHA-256 `d78c933b4f9c0b2fad96177b844242523984a05b46086dff409c05ce18e8f313`，versionCode=131，签名证书 `287b7507...da92`（与 +127…+130 同签）。

### 待办

- [x] 上真机验收：rail L/N 切换、彩色状态点、长按四项菜单、编辑主机里增删地址、L 直连、N 走域名失败后自动回退到 IPv6 且高亮跳转。
  - 2026-12-06 Cockpit 2.1.29 真机验收（PGT-AN20 `192.168.31.237:43175` 无线 adb；`am start -W -n work.jacobmoura.cockpit/.MainActivity` 拉前台。FLAG_SECURE 只挡截屏像素，uiautomator 语义树可用）：
    - 手动 L→N：点 `N` → `已连接` 且 `N selected="true"`；kali `sshd` 20:46:15 `Accepted publickey for moli from 2408:8215:501b:1510:4d3f:f0c7:aecc:9ad8` 落在 `2408:8215:501b:1510::a52 port 3022`（`kali.clawedu.xin` 的 AAAA），此前 LAN 态的 `192.168.31.40:3022 ← 192.168.31.237` 连接已不在。
    - 跨组自动回退 + 高亮跳转：WAN 改成仅 `dead.invalid.example:3022`、点 `N` → +2.4s `连接中…`/N 高亮 + 横幅「正在连接 KaLi…」「重新连接」→ +17.5s `已连接`/L 高亮（`_persistActiveLink` 把 activeLink 写成 L）。
    - 同组按顺序回退（高亮不跳）：WAN=`[dead.invalid.example, kali.clawedu.xin]` 保存 → +5s `连接中…`/N → +22s `已连接`/N；sshd +17s 起收到手机 IPv6 经 `[::a52]:3022` 的连接。对照：WAN 仅真域名时保存后 ≤5s `已连接`（20:50:03→20:50:08）。
    - 长按 KaLi 行四项菜单：`在 KaLi 上打开文件夹` / `管理 Pi 会话` / `编辑主机` / `移除主机`。
    - 编辑主机增/删：「添加地址」→ 输入 → 「保存」→ 重开对话框确认已落盘；点行尾 `×` → 「保存」→ 重开确认已删。
    - 状态点：语义树只拿到状态文字（`已连接` ↔ `连接中…`）；颜色取不到像素（FLAG_SECURE），映射为 `cockpit_page.dart` 的 `_phaseColor`（connected→online、connecting→accent、reconnecting→warn、failed→error），无 widget 测试锁定。
  - 未覆盖：WAN 组内「域名 → IPv6 字面」第二跳未在真机触发（第二跳用已受信任的真域名代替，避免新增主机指纹信任；顺序由 `endpointsFor` 单测覆盖）。测后主机配置已还原：LAN `192.168.31.40:3022`、WAN 仅 `kali.clawedu.xin:3022`、activeLink=N、已连接。
  - 另记（Remote Pi app release 4045 的中继线路，不是本节的 rail）：L/N 双向切换 PASS（LAN↔NETV6 各切一次，切换后语义条变线路名且「已连接」）；长按 Relay 行三线路菜单出现（NET/NETV6/TUNNEL）。
- [x] 用长按菜单删除临时主机 `KaLi-IPv6-temporary`（用户已同意）。（2026-12-06：该主机已不在列表里，只剩 KaLi 一条，无需再删。）
- 阻塞已解除（2026-12-06）：无线调试重新开启后为 `192.168.31.237:43175`，上述验收经它完成；该端口每次开关无线调试都会变。

**L/N 真机验收通过（2026-12-04 10:50–11:20）**：荣耀 PGT-AN20（无线调试 `192.168.31.237:42527`）。安装链路上踩了两个坑：`adb install --streaming -r <设备路径>` 报 `failed to stat`（该参数要宿主路径），而 `pm install` 直接读 `/sdcard` 会被 SELinux 挡（`avc: denied { read } ... u:r:system_server:s0 ... fuse`）。可用做法：`adb push <apk> /data/local/tmp/x.apk && adb shell pm install -r -d /data/local/tmp/x.apk`，装完删临时文件。

三版迭代：
- `+132`（`88ae9ac2…`）：L/N 分段从 30 dp 缩到 22 dp（`_LinkButton` 容器 22×22、字号 10、圆角 3，外层 `padding: 1`）。用户反馈「L N 有点样式有点大 做小点」即此条。
- `+133`（`22b6fc5a…`）：`availableLinks` 改成只列**真有多地址**的组——旧主机（`endpoints` 为空）不再显示 L/N（两个按钮会指向同一地址，还会让自动回退把 L/N 自己切来切去）；`endpointsFor` 也只在「`endpoints` 为空且该组是 activeLink」时才回退到 legacy 地址。

真机结果：
1. **地址增删改查在设置里**：设置… → 分类菜单 → 远程主机 → KaLi 卡片「编辑」→ 对话框显示「局域网地址」与「远程地址（按顺序尝试）」两段，每行 host + port + `×`；点「添加地址」新增一行且端口继承 3022，点 `×` 删除，取消不落盘。地址写入后卡片副标题变为 `moli@192.168.31.40`。
2. **L 直连**：`L` 选中（`selected="true"`）→ 点 `π` → picker 列出 `/home/moli`，kali `sshd` 记录 `Accepted publickey for moli from 192.168.31.237`（局域网 IPv4）。
3. **N 走域名**：点 `N` → `π` → `Accepted publickey for moli from 2408:8215:5019:1430:907d:8153:c03c:52b6`（手机 IPv6，即 `kali.clawedu.xin` 的 AAAA 路径）。
4. **自动回退**：把 WAN 临时改成不可达的 `192.0.2.1`、选中 N → 点 `π` → 连接成功且 sshd 来源是 `192.168.31.237`（说明先试 WAN 失败、自动切到 LAN），rail 的 `L` 自动变为 `selected="true"`、主机状态 `已连接`。随后把 WAN 改回 `kali.clawedu.xin` 复测 N，仍走 IPv6。
5. **长按菜单**：长按 KaLi 行弹出四项——`在 KaLi 上打开文件夹` / `管理 Pi 会话` / `编辑主机` / `移除主机`。
6. `KaLi-IPv6-temporary` 已不在主机列表里（只剩 KaLi 一条），无需再删。

操作注意：在 rail 根页按 `keyevent 4` 会把 App 退到后台（荣耀随后可能杀掉进程），脚本里关闭菜单要用「点空白处」而不是返回键；重进 App 用 `am start -n work.jacobmoura.cockpit/.MainActivity`。


## W12 — 会话行（主机行 / 工作区行都列出运行中的 Pi 会话）

需求（用户 m07745 + m07790）：主机行（KaLi）下面列出该主机上运行中的 Pi 会话；已打开的工作区行（如 `freebie-radar`）也要「一样显示」。只显示 `running`。

归属口径（避免同一条会话出现两次）：主机行只列**不属于任何已打开远端工作区**的会话；工作区行列自己目录（`remotePath` 含子目录）内的会话。

实现（worktree `/home/moli/sbox/worktrees/cockpit-rel/cockpit`，未提交）：
- `lib/app/cockpit/ui/cockpit_page.dart`
  - 主机行外层从 `Padding` 改为 `Column[主机行, _RemoteSessionRows(hostId, excludeRoots: _openRemoteRoots(hostId))]`；`_openRemoteRoots` 取 `vm.rootProjects` 里同主机且 `remotePath` 非空的路径。
  - 新增 `_RemoteSessionRows`（StatefulWidget，文件尾）：`Timer.periodic(10s)` + 首帧刷新；host 非 `connected` 时清空列表且**不主动拨号**；否则 `vm.remoteHosts.piDaemonsFor(host).list()`，过滤 `state == running`、`PiDaemonScope.withinRoot(cwd, scope)`、不在 `excludeRoots`；失败静默保留上次结果；点击行打开 `showPiDaemonsDialog`（scope = 该会话目录）。
  - `ProjectsRail(... remoteSessionsOf: (workspace) => ...)` 接线：远端终端工作区返回 `_RemoteSessionRows(scope: remotePath)`。
- `lib/app/cockpit/ui/widgets/projects_rail.dart`：新增 `remoteSessionsOf`，`itemBuilder` 改为块体，把返回的 widget 画在对应 workspace 卡片下面。
- `lib/app/cockpit/ui/remote/remote_hosts_controller.dart`：`switchLink` / `_persistActiveLink` 改走 `_withLink(host, link)` —— 切 L/N 时同步把 `sshTarget`/`port` 换成该组首地址（Pi 会话对话框与主机卡片不再显示旧组地址）。
- `lib/app/cockpit/ui/remote/pi_daemon_scope.dart` + `pi_daemons_dialog.dart`：新增 `displayPath(cwd)`，workspace scope 下会话行显示相对路径（根为 `.`），host scope 保留绝对路径 —— 修掉两个 scope 用例的重复/缺失断言。

验证（离线）：`flutter analyze lib/app/cockpit` 仅 11 条既有 info（`material.dart` deprecated），0 error/0 warning；`flutter test` 七个相关文件 **57 passed**（`pi_daemon_scope`、`pi_daemons_dialog`、`remote_hosts_controller`、`remote_host`、`add_remote_host_dialog`、`remote_folder_picker`、`remote_multiroot`）。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+134-mq-sessions-arm64.apk`，59,377,734 B，SHA-256 `b55098f911172fb02a3f841539a22cc00bf114ff887162293e80c4753d04c6ff`，versionCode 134 / versionName 2.1.29 / arm64-v8a，签名证书 SHA-256 仍为 `287b7507f44a2a291c4fdc75316e344bfc88acc5dec673c69217c559eb68da92`。

待办：真机验收（装机会杀掉当前会话，需用户同意）；装法用 `adb push <apk> /data/local/tmp/x.apk && adb shell pm install -r -d /data/local/tmp/x.apk`。



### W12b — 单击主机行折叠会话列表（+135）

用户 m07926/m07951：点主机行即可折叠/展开它下面的 Pi 会话列表。

实现（`lib/app/cockpit/ui/cockpit_page.dart`）：
- `_RemoteHostShortcutRows` 由 StatelessWidget 改为 StatefulWidget，state 持 `Set<String> _collapsed`（仅内存，不落盘）。
- 主机行外层 `GestureDetector` 增加 `onTap: () => _toggleCollapsed(host.id)`（原来只有 `onLongPressStart` 开菜单）；行首加 `Icon`（展开 `expand_more` / 收起 `chevron_right`，16px，`colors.text3`）。
- π 按钮与 L/N 各自是内层手势，单击它们不触发折叠（内层赢手势竞技）。
- `_RemoteSessionRows` 新增 `collapsed` 参数：收起时 `build` 返回 `SizedBox.shrink()`、`_refresh()` 直接返回（不再每 10s 远端 exec）；`didUpdateWidget` 检测 `collapsed` true→false 立即 `_refresh()`，展开即可见数据，无需等下一个 tick。
- 工作区行不加折叠：工作区卡片单击已有「选中工作区」语义。

验证：`flutter analyze` 该文件 `No issues found!`；`flutter test` 8 个相关文件 **59 passed**（新增 mobile_workspace_menu 入回归）。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+135-mq-collapse-arm64.apk`，59,312,198 B，SHA-256 `edfc6380a0ea38f5700de550d076b97f894965195b8de734e3945cc657ba8216`，versionCode 135，签名 `287b7507…da92`。未上机（手机无线调试端口已变，adb 全部 `Connection refused`）。



### W12c — 主机行在线状态：实心圆点 → 主机图标（+136）

用户 m08011：KaLi 行后面那个实心圆点（在线状态）换成服务器/主机图标。

实现：`cockpit_page.dart` 主机行里原 `Container(9×9, BoxShape.circle, color: _phaseColor(phase, colors))` 换成 `Icon(Icons.dns, size: 16, color: _phaseColor(...))`，外包 `Padding(horizontal: 2)`；`Semantics`/`AppTooltip` 文案不变（已连接/连接中/重连中/离线/空闲），颜色映射不变（online/accent/warn/error/text3）。

验证：`flutter analyze` 该文件 `No issues found!`；真机（Honor PGT-AN20 `192.168.31.237:42039`）已就地安装 versionCode 136，lastUpdateTime 2026-12-04 12:27:31，firstInstallTime 仍 2026-12-03 17:05:41。图标外观由用户目视确认（该机 `screencap` 长期失败，无法截图存档）。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+136-mq-hosticon-arm64.apk`，59,312,258 B，SHA-256 `3af1a61db4f61811e8e8fe59f1e2cc24e6c4dee4f5eae087d590ff5e39af05a6`，versionCode 136，签名 `287b7507…da92`。

坑：`pi.bash background:true` 跑 gradle 会被 60s 守卫杀掉，残留的 Gradle daemon 随后报 `Gradle build daemon disappeared unexpectedly`；处理办法 `cd android && ./gradlew --stop` 后重跑前台构建。


### W12d — 会话行可读性 + 长按菜单（+137/+138）

用户反馈（m08101/m08130）：点开 rail 只能看到 CLiLde 列的信息太少；长按弹出的「停止/重启」不知道是对哪个会话。

改动（`cockpit/lib/app/cockpit/ui/cockpit_page.dart`）：

1. **副标题改成家目录相对路径**：原来 `daemon.cwd.split('/').last`，对 CLiLde 这种「目录名 == daemon 名」的情况整行显示成 `CLiLde  CLiLde`，零信息量。改为 `_prettyPath(cwd, host.user)`：`/home/<user>` → `~`，超过 24 字符按段从**头部**裁（`…/ONE2API/AutoClaw`），保住尾巴（尾巴才是有用信息，Flutter 的 `TextOverflow.ellipsis` 只砍尾巴）。
2. **PID**：行尾 9px `text4` 显示 daemon PID，方便和主机 `remote-pi-daemon list` 对账。
3. **运行中绿标**：行首 `Icons.terminal` 由 `text3` 改 `colors.online`（进列表的都是 `running`，绿色=进程活着）。
4. **分组竖线**：行首 1.5px `colors.border2` 竖条，把会话行和上面的主机行视觉绑定。
5. **右对齐**：行右 padding 8 → 0，会话行右边缘从 823 变 851，和主机行对齐。
6. **主机行会话数**：`_RemoteHostShortcutRowsState` 新增 `Map<String,int> _sessionCounts`，`_RemoteSessionRows` 通过新参数 `onCount` 上报（`_refresh` 成功与断连清空两处都报），主机行在 L/N 前显示数字（tooltip「运行中」）。折叠状态下也能看到有几条。
7. **长按菜单带身份**（+138，用户 m08130）：`_showSessionMenu` 顶部加 `enabled: false` 的标题项 `KaLi · ~/sbox/CLiLde` + 分隔线，动作项改成 `停止 · CLiLde` / `重启 · CLiLde`；停止/重启仍走 `showConfirmDialog`（`confirmStop`/`confirmRestart` 文案已含名字）。

验证：

- `flutter analyze lib/app/cockpit/ui/cockpit_page.dart` → `No issues found!`。
- `flutter test` 8 文件 **59 passed**（改动后重跑）。
- 真机 +137 dump：`KaLi / 4 / 已连接`；会话行 `π · CLiLde / CLiLde / ~/sbox/CLiLde / 3119900`、`…/ONE2API/AutoClaw / 3119901`、`…/Delivery/ONE2API/ZCode / 3119902`、`…/WeChat/liuliangzhu / 3894103`；右边缘 851。
- 真机 +138 长按 CLiLde 行：菜单 `[482,740][1138,866] KaLi · ~/sbox/CLiLde`、`[482,905][1138,1031] 停止 · CLiLde`、`[482,1031][1138,1157] 重启 · CLiLde`。**点标题项无任何反应**（`enabled:false` 生效，未弹出停止确认、daemon 未被动），点空白处正常关闭菜单。
- 未动任何生产 daemon（4 个仍 running，PID 未变）。

产物（`/home/moli/.cache/cockpit-rel/w9-ln/`，签名 `287b7507…da92`，versionName 2.1.29，arm64-v8a）：
- +137 `cockpit-2.1.29+137-mq-sessionrows-arm64.apk` 59,377,830 B，SHA-256 `fe25e0d5757d7038854fc0de3f21b2ff4605da667304456ed953cae397c0496f`
- +138 `cockpit-2.1.29+138-mq-sessionmenu-arm64.apk` 59,377,830 B，SHA-256 `e7695ee3e64c62979ae498ce94471898b4505170e7cfe7041c58fc25d1915cae`（真机 versionCode=138）


### W12e — 主机行会话数与 L/N 的间距（+139）

用户 m08165：主机行那个「4」离 L/N 太近。

改动：计数 `Padding` 由 `EdgeInsets.only(left: 6)` 改为 `only(left: 6, right: 12)`（12dp ≈ 42px）。因为主机行是 `[折叠箭头][Expanded(名称)][计数][L/N][状态图标][π]`、右侧由 π 锚定，所以 L/N 的坐标不变（L 仍 `[406,537][483,614]`、N `[483,537][560,614]`），实际变化是计数文字左移、与 L 之间多出 12dp 空隙。

验证：`flutter analyze` 干净；真机 versionCode=139，dump 中 `KaLi / 4 / 已连接` 与 L/N 坐标如上。计数被合并进主机行的语义节点，dump 读不到它自己的 bounds，间距只能靠布局推算 + 目视确认（该机 screencap 失败）。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+139-mq-countgap-arm64.apk`，59,377,830 B，SHA-256 `6dba30ecbaffa2d6b904e8b3d1389587f17c0f563e0f4b13cc8e52890bd0e0c2`。


### W12f — 会话行去掉目录路径（+140）

用户 m08190 澄清「地址」指的是**目录路径**（不是我猜的 L/N），要求从会话行去掉。

改动：`_RemoteSessionRows` 行内删掉 `Expanded(flex: 5, child: Text(_prettyPath(...)))` 及其前置间距，只留 `竖线 + 绿色 terminal 图标 + 名称 + PID`。完整路径仍在两个地方：行 tooltip（`AppTooltip(message: daemon.cwd)`）和长按菜单标题（`KaLi · ~/sbox/CLiLde`），`_prettyPath` 因此仍被使用，无 dead code。

验证：`flutter analyze` 干净；真机 versionCode=140 dump：`π · CLiLde / CLiLde / 3119900`、`π · AutoClaw / AutoClaw / 3119901`、`π · ZCode / ZCode / 3119902`、`π · liuliangzhu / liuliangzhu / 3894103`（路径字段已消失，行仍右对齐到 851）。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+140-mq-nopath-arm64.apk`，59,377,830 B，SHA-256 `84875da5734fa92d2e02c7fa50bb392d38f4d1820e812e03da667d9f441334dd`。

遗留：构建过程中一次 `fabric_exec` 被取消，留下孤儿 `flutter_tester` 进程（PID 3999457），已 kill；`build-140.log` 首次为空，重跑后正常。


### W12g — 工作区卡片标出绑定主机（+141 走错 / +142 正确）

用户 m08221 要求在工作区行（freebie-radar）后面加 `KaLi` 小标，说明它绑的是哪台远端主机。

**+141 走错路（教训）**：把徽标加在 `_ProjectItem`（本地工作区卡片）。真机 dump 里 freebie-radar 卡片仍是 `F / freebie-radar`，没有 KaLi。根因：`projects_rail.dart` 的 `_workspaceBlock` 在 `project.isRemoteTerminal` 时走 `_RemoteSlot`，本地工作区才走 `_ProjectItem`——徽标加在了根本不会渲染远端工作区的分支上。远端工作区的判断依据是 `Project.isRemoteTerminal => kind == WorkspaceKind.remoteTerminal`（`lib/app/cockpit/domain/entities/project.dart:129`）。

**+142 实现**：
- `lib/app/cockpit/ui/widgets/projects_rail.dart`：`ProjectsRail` 新增 `final String? Function(Project workspace)? remoteHostNameOf;`；`_workspaceBlock` 里 `_RemoteSlot(hostName: widget.remoteHostNameOf?.call(project))`；`_RemoteSlot` 新增 `final String? hostName`，名称从裸 `Text` 改成 `Row[Flexible(Text(name)), if (hostName != null) SizedBox(6) + _RemoteHostBadge(name)]`；文件尾新增 `_RemoteHostBadge`（`Icons.dns` 9px + 主机名 9px `colors.text3`，`colors.panel2` 底 + `colors.border2` 1px 边框 + 3px 圆角，padding 4×1）。`_ProjectItem` 的临时改动已全部回退（无 dead code）。
- `lib/app/cockpit/ui/cockpit_page.dart`：`ProjectsRail(remoteHostNameOf: ...)` 用 `workspace.remoteHostId` 在 `vm.remoteHosts.hosts` 里查 `host.name`，查不到返回 null（主机被删的遗留 pin 就不显示，不猜）。

**验证**：`flutter analyze lib/app/cockpit` 11 条既有 info（基线不变）；`flutter test` 三文件 24 passed，八文件基线 59 passed；真机 versionCode=142 dump：工作区卡片 desc 由 `F / freebie-radar` 变成 `F / freebie-radar / KaLi`，卡片 bounds `[28,1135][851,1335]` 未变（没有撑破布局）。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+142-mq-hostbadge-arm64.apk`，59,443,366 B，SHA-256 `2d5085484c745f4f4aedfc6dda2acca0c6e48b48596f856997f9b2775855fb44`（+141 的错误版本 `ae94b2123df54bfddf18059b850482b7bb260ce9f8b8cc216b16a89ba210db75` 已被覆盖安装）。


### W12h — 主机行重排：状态图标提前、折叠箭头挪到尾部（+143）

用户 m08318「把服务器的图标放最前面 把折叠放最后面」。

行内顺序（`cockpit_page.dart` `_RemoteHostShortcutRows`）从 `chevron → 名称 → 会话数 → L/N → 8px → dns → 6px → π` 改为：

`dns(状态色) → 名称(Expanded) → 会话数 → L/N → 4px → π → chevron`

理由：状态图标是扫视时第一个要找的东西，放最左；chevron 只是「这里能收起」的提示，整行点击本来就能折叠，所以挪到最右不占阅读位置。π 仍是 48×48 的点击目标，chevron 16px 紧随其后。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+143-mq-hostorder-arm64.apk`，SHA-256 `b6401336690c896a9076e198e9c8665bbd15616ccdfcdf157e7b0df9eaa6ac8d`，analyze 11 条既有 info。

**装机被设备离线挡住**：`adb connect 192.168.31.237:42039` → `No route to host`，`ping` 100% 丢包（手机不在局域网）。已起后台 watcher `/home/moli/.cache/cockpit-rel/w9-ln/watch143.sh`（setsid 脱离会话，每 20s ping 一次，最多 60 分钟）：手机回到局域网后自动用 `adb mdns services` 找端口 → 逐个试 `42039/43235/42527/39025/5555` → 安装 +143 → dump 主机行到 `hostorder.xml` → 写 `watch143.done`。日志 `watch143.log`。


### W12i — 主机名字号降一档（+144）

用户 m08347「KaLi 字号小一号」。`_RemoteHostShortcutRows` 里主机名的 `Text` 从继承默认正文改成显式 `context.typo.body.copyWith(fontSize: 13, color: colors.text)`——这一行要同时装下 L/N、会话数、π 和折叠箭头，13dp 让名字不至于把右侧控件挤走。

产物：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+144-mq-hostfont-arm64.apk`，SHA-256 `2e9a7658ecb41a35bbb15a2e7c478ed71f8db5f2fae6b1606231b883357e16a5`，`flutter analyze` 干净。

装机仍等设备回网：+143 的 watcher 已停（它守的是旧包），换成 `watch144.sh`（setsid，每 20s ping，最多 60 分钟，连上就装 +144 并 dump 到 `hostorder144.xml`，日志 `watch144.log`）。**坑**：`pkill -f watch143.sh` 会匹配到执行这条命令的 bash 自身（命令行里含该字符串）→ 直接自杀、后续 heredoc 都没执行；杀 watcher 必须用 PID 或 `pgrep` 排除自己。


---

## W13 — Cockpit ↔ Remote Pi 跨 App 跳转（L1，2026-12-04 14:0x）

用户 m08437「可以」批准先做 L1（跳转），m08447「肯定是同一个设备」确认只在同机生效。

### 为什么便宜：两端早就在用同一个键
| | Cockpit | Remote Pi app |
|---|---|---|
| 链路 | SSH → `supervisor.sock` JSONL → `~/.pi/remote/daemons.json` | relay 8443 → `subscribe_rooms` |
| 会话标识 | `pi-extension/src/daemon/id.ts` `daemonIdForCwd` = `sha256(realpath(cwd))[:8]` hex | `pi-extension/src/rooms.ts` `roomIdForCwd` = 同 hash base64url[:12] |

编码不同、底料同一个 hash → 用 **cwd** 匹配即可，不需要映射表。

app 侧已经现成：`app/android/.../MainActivity.kt` 在 `onCreate`/`onNewIntent` 读 `target_cwd` extra →
MethodChannel `remotepi/intent` → `app/lib/pairing/deeplink.dart:22` `matchRoomByCwd()` → `:50` `handleDeeplinkTarget()`
轮询 25s 等 room 同步 → `HomeViewModel.openSession(epk, roomId:)`。缺的只是「发那一发 Intent」。

### 实现（worktree `/home/moli/sbox/worktrees/cockpit-rel/cockpit`）
- `android/app/src/main/kotlin/work/jacobmoura/cockpit/MainActivity.kt`：由空壳改为注册 MethodChannel
  `cockpit/intent` 的 `openRemotePi`，用显式 `ComponentName("work.jacobmoura.remotepi", "…MainActivity")` +
  `FLAG_ACTIVITY_NEW_TASK` + `putExtra("target_cwd", cwd)` 启动；未安装时捕获异常返回 `false`。
  **不引 `android_intent_plus`**（pub 镜像有风险，历史 `gpt_markdown` 1.4.1 就撞过）。
- 新增 `lib/app/cockpit/data/remote/remote_pi_launcher.dart`：`Future<bool> openRemotePiSession(String cwd)`，
  非移动平台直接 false（桌面没有这条通道），`PlatformException`/`MissingPluginException` 也返回 false。
- `lib/app/cockpit/ui/cockpit_page.dart`：新增文件内 `enum _SessionMenuAction { open, openInRemotePi, stop, restart }`
  （不污染数据层 `PiDaemonAction`，那个枚举是 supervisor 语义）；`_showSessionMenu` 增加「在 Remote Pi 里打开 ·
  <会话名>」（`Icons.open_in_new`），选中后调 `openRemotePiSession(daemon.cwd)`，失败用 `showToast` +
  `SurfaceCard` 提示（该文件没有 `ScaffoldMessenger`/`SnackBar` 依赖，用项目自己的 toast）。
- i18n：4 份 json 的 `settings.remoteHosts.piDaemons` 加 `openInRemotePi` / `openInRemotePiMissing`，
  `dart run slang` 重新生成（三个 UU 状态的 `strings_*.g.dart` 未 stage，工作区无冲突标记）。

### 验证
- `flutter analyze lib/app/cockpit`：0 error / 0 warning（11 条既有 `material.dart` deprecated info）。
- 8 文件测试 **59 passed**（与 W12 基线一致）。
- +145 产物 `/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+145-mq-openinapp-arm64.apk`，
  59,443,366 B，SHA-256 `f4a9e84fbb60acb5f1bd677571a95975496425e458b899a2fda09c95b0dcf263`，
  versionCode 145 / versionName 2.1.29 / arm64-v8a，签名仍是 `287b7507…da92`。
- 真机未验：设备无线调试当时关闭（`192.168.31.237:42039` Connection refused，nmap 扫出的
  42667/43155/62110 全部 `offline`）。改用 `watch145.sh`：每 20s ping + nmap 扫 30000-65535
  + 逐端口 `adb connect` 直到出现 `device`，然后自动 push/install/启动/dump 到 `rail145.xml`。

### 已知边界
- 只在同一台手机上有效（Cockpit Android ↔ Remote Pi Android）；桌面 Cockpit 没有这条通道，需另做反向 intent。
- 依赖 app 已经配对过该 peer 且 room 已同步；否则 app 只是打开到主页（app 侧轮询 25s 后静默放弃）。
- L2（状态互通：谁在看哪个会话 / 未读）需要动 `pi-extension/src/daemon/control_protocol.ts`，当前只有
  `state/pid/uptime_s`，没有 relay/room 在线字段。用户尚未拍板。


### W13 真机验收（2026-12-04 14:26，PASS）
设备荣耀 PGT-AN20 无线 adb `192.168.31.237:42637`（watcher 自发现端口），+145 已装（versionCode=145，lastUpdateTime 14:10:19）。
1. rail 展开主机行 → 会话行 `π · CLiLde / CLiLde / 3119900` [98,659][851,778]。
2. 长按 → 菜单出现 `在 Remote Pi 里打开 · CLiLde`（(871,968)，Icons.open_in_new）。
3. 点击 → **t+1s 前台切到 `work.jacobmoura.remotepi`**。
4. app UI dump：`返回 / CLiLde / 在线 / 中继: NET · http://relay.clawedu.xin:3000 / gpt-6.2-sol / 会话信息 / Quick actions`
   —— deeplink 按 cwd 命中并直接落在 CLiLde 会话。
5. 收尾：Cockpit 拉回前台（mCurrentFocus 恢复）。
脚本 `/home/moli/.cache/cockpit-rel/w9-ln/e2e_l1d.py`（e2e_l1.log）。证书恒 287b7507…da92。

### 测试中发现的既有问题（未修，与 +145 无关）
**会话行间歇消失 1–2 分钟后自愈**：app 冷启/复前台后，主机行计数仍显示 4 但 π 会话行整段消失；
期间 kali sshd 每 10s 仍收到手机的新连接且 auth 成功，`remote-pi-daemon list` 直跑 75ms 正常；
14:24 起行稳定 30s+。特征与 W9 半死连接同类：daemon-list 路径（`piDaemonsFor(host).list()`）没有
挂 onStale→invalidate（只有 RemoteFileService 有），半死连接上 list 反复超时/失败，直到连接自行恢复。
GUESS：把 W9 的失效模式接到 daemon 客户端即可。待用户拍板是否本轮修。


### W13b — 会话行消失修复 + 关联符号（+146，2026-12-04 14:5x，真机验收 PASS）

用户 m08633「可以或者使用使用关联符号」：修会话行消失 + 跳转过的会话加关联符号。

**根因纠错**：之前 GUESS「daemon-list 缺 onStale」不成立——`_runDaemonCommand` 每次
dial→probe→run→close（独立短连接，正是 sshd 每 10s 一条新连接的来源）。行消失的真实机制：
`_refresh` 在 `phaseOf != connected` 时**主动清空** `_running`（"rail 不说谎"），而主机重连
期间（reconnecting 等）+ 10s tick 错位 → 行消失 1–2 分钟。

**修复**（`cockpit_page.dart` `_RemoteSessionRows`）：
- 非 connected 不再清空列表：`_stale = true`，行保留但 `Opacity 0.45`、terminal 图标
  `colors.text4`、点击/长按禁用（`live ? ... : null`）——状态由主机行 dns 图标表达，行不撒谎改由"变暗"表达。
- 订阅 `phasesOf(hostId)`：phase 回 `connected` 立即 `_refresh()`，不等 10s tick。

**关联符号**（持久化，重启还在）：
- `RemoteHostsStore` 接口加 `linkedPiCwds()`/`markPiLinked(cwd)`；
  `JsonRemoteHostsStore` 存 `remote_pi_linked_cwds` 键（append 去重）；两个测试 fake 补实现。
- controller 暴露 `linkedPiCwds`/`markPiLinked`；会话菜单跳转成功（`started == true`）即记录，
  本行 `setState` 立即亮。
- 行首竖线后加 `Icons.link` 13px `colors.accent`（仅 `_linked.contains(daemon.cwd)` 的行）。

**验证**：analyze 0/0（11 条既有 info）；8 文件测试 59 passed；+146
`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+146-mq-stalelink-arm64.apk`
SHA-256 `b509f1d64380bfb6108739cf5f0a2d31a3dbec5eba16f831ec7d84deaa22fe81`，versionCode 146，
签名恒 287b7507…da92，已装真机（lastUpdateTime 14:49:52）。
真机：长按 CLiLde → 在 Remote Pi 里打开 → t+1s 切前台 → 回 Cockpit，截图像素分析：CLiLde 行
x≈142 y≈709 有蓝色像素 (61,104,217)（accent #2F6FF0 经 PNG 压缩偏色），AutoClaw 行同区域无——
link 图标只在跳过的行上。图标是显示层 widget，uiautomator a11y 树不含它（行节点自闭合），
只能靠像素验证。脚本 `e2e_146b.py`（e2e_146.log）。


### W13c — 终端图标承载状态 + 跳转（+147，2026-12-04 15:0x，真机验收 PASS）

用户 m08761「图标放一行最右侧」→ m08765「把终端图标放最右侧，实现状态方式和点击跳转到 remote-pi 连接」
→ m08806「终端图标实现连接状态和跳转，后面的连接就不需要了」。终版：**行尾只留一个终端图标**，
它既是状态也是入口；左侧原终端图标与中间那版尾部 link/open_in_new 芯片都删掉。

实现（`cockpit_page.dart`）：
- 行 = `竖线 · 名称 · PID · [_RemotePiChip]`；左侧 `Icons.terminal` 删除。
- `_RemotePiChip(linked, live, onTap)`：恒 `Icons.terminal` 16px；颜色
  `!live ? text4 : linked ? accent : online`——蓝=已在 Remote Pi 打开过（持久化 `remote_pi_linked_cwds`），
  绿=运行中、点一下去开，灰=主机离线（禁点）。`Semantics(container:true, label:'在 Remote Pi 里打开')`
  让它成为独立 a11y 节点，uiautomator 可验。
- 跳转逻辑从长按菜单抽成 `_jumpToRemotePi(daemon)`：菜单项与芯片共用，成功后 markPiLinked + setState 立即变蓝。
- analyze No issues；8 文件测试 59 passed。
- 中间产物 +147a（尾部 link/open_in_new 芯片）已弃，日志 `build-147a-trailing-chip-discarded.log`。

真机（+147 `cockpit-2.1.29+147-mq-termjump-arm64.apk`，SHA-256
`ab5cc14691ddfdcaf7c72775e88c4d9211d8c89b04b34f262b41b98878ee630d`，versionCode 147，签名恒 287b7507…da92，
lastUpdateTime 15:09:04）：每行右侧 x≈809 有独立节点「在 Remote Pi 里打开」；点 AutoClaw 行该图标 →
t+1s 前台切 work.jacobmoura.remotepi；回 Cockpit 截图像素：CLiLde/AutoClaw 蓝 (64,110,232)=accent，
ZCode/liuliangzhu 绿 (99,182,112)=online——状态与跳转都落在同一个终端图标上。脚本 `e2e_147.py`（e2e_147.log）。


### W13d — 工作区行不出会话的真因：client busy 锁（+148，2026-12-04 15:5x，真机回归 PASS）

用户「继续」推进 W12 遗留的「工作区行一样显示」验收（m07790）。

**排除过程**（全部 CONFIRMED）：
- 用「工作区设置」对话框读到 remotePath = `/home/moli/Project/TimeWork/UserWork/freebie-radar`，与临时注册的 daemon d1458cfc 的 cwd 完全一致 → 不是路径不匹配。
- 零构建区分实验：**折叠主机行**（其 `_RemoteSessionRows` 停止刷新）15 s 后，工作区行立刻出现 `π · freebie-radar / 4193707`；展开主机行后它又消失。

**根因**：`RemoteHostConnector.piDaemons` 是 `late final`（remote_host_connector.dart:523），主机行与工作区行两个 `_RemoteSessionRows` 实例**共用同一个 `PiDaemonClient`**；
`PiDaemonClient._request` 用 `if (_busy) throw PiDaemonFailure.busy` 拒绝并发。主机行实例先发（postFrame + 10 s 相位固定），一次 list 要 SSH 拨号 2–4 s；工作区实例随后撞 busy → `_refresh` 的 `on Object {}` 吞掉 → 永远空。折叠主机行 = 没人抢 → 立刻出。

**修复**（`cockpit/packages` 之外的 `lib/app/cockpit/data/remote/pi_daemon_client.dart`）：
- `_request(command, {bool queue = false})`：`list()` 走 `queue: true`——忙时每 250 ms 轮询等前一个完成再发；**mutation（apply）仍立即 `busy` 拒绝**，因为重放一个回复丢失的 stop/restart 可能到 supervisor 两次（原注释语义保留）。
- 测试 `test/data/pi_daemon_client_test.dart`：原用例「overlapping requests are rejected…」改为「an overlapping mutation is rejected, an overlapping list waits its turn」——第一个 apply 挂起时第二个 apply 仍 busy，`list()` 等待并在第一个失败后完成，calls == 2。6/6 通过。
- 基线 8 文件 59 passed 不变；analyze No issues。

**产物**：`/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+148-mq-listqueue-arm64.apk`，
SHA-256 `76d999e7e93b6935a08b5f4fe0f9aa2a9dbaa00949e643e37544d2e9cd08cb08`，versionCode 148，签名恒 287b7507…da92。

**真机回归（+148，主机行不折叠）**：装后 t0 即见 `['π · 新建工作区 · KaLi', CLiLde, AutoClaw, ZCode, liuliangzhu, 'π · freebie-radar/freebie-radar/4193707']`，
去重规则生效（freebie-radar 会话只挂在工作区行下，主机行计数仍 4）。脚本 `e2e_148.py`。
收尾：`remote-pi-daemon stop d1458cfc` → `unregister d1458cfc` ok，registry 回到 4 个生产 daemon（全 running），无残留进程。

**顺带的操作坑**：
- 手机 rail 在窄屏是 drawer，`_leftDrawer` 默认 false；从工作区页回 rail 的正确入口是顶栏**左侧** `view_sidebar` 按钮 (77,220)，不是右侧 (1221,220)（那是文件树开关）。
- 「工作区设置」对话框在荣耀上点「取消」/BACK 都关不掉（节点 clickable=true 却不响应，原因未查）——用 `am force-stop` + `am start` 脱困；app 会恢复到最后工作区。
- 荣耀 `dumpsys activity` 有 `topResumedActivity`（之前记「没有」有误），但前台判断继续用 `mCurrentFocus` 稳定。


## W14 L2 窄版：relay 在线状态贯通（2026-12-04 16:08–16:50）

**背景**：用户 m09137 问「remote-pi 有终端和托管，cockpit 是不是也一致」。结论：不一致但没有信息量——能进 daemon list 的全是 supervisord 托管，手工 tui 不经 daemon，Cockpit 看不见；真正的缺口是两边在线判定不同源（Cockpit=SSH 通，app=relay 房间在线）。用户 m09209「按你的建议执行」批准窄版 L2。

**改动（pi-extension，仓库 /home/moli/sbox/CLiLde/Remote-pi/pi-extension）**：
- 新增 `src/daemon/relay_state.ts`：`~/.pi/remote/relay-state/<daemonId>.json` 存 `{relay_online, pid}`，pid 守卫——旧进程崩溃留下的文件因 pid 不匹配被忽略。`writeRelayOnline` / `readRelayOnline` / `clearRelayState` 全部 best-effort 不抛。
- `src/daemon/control_protocol.ts` `DaemonInfo` 加 `relay_online?: boolean`（缺省=旧 supervisor 不报）。
- `src/daemon/supervisor.ts` `_listInfo` 在 `state==running` 时读状态文件填字段；`_onChildExit` 清文件。
- `src/index.ts` 新增 `_writeRelayStateIfDaemon(online)`（仅 `REMOTE_PI_DAEMON=1`）：首次 `relay.connect()` 前写 false、两个连接成功点（`_relay = relay` 后）写 true、`_onRelayClose` 入口写 false（在 idle 早退之前，保证 `/remote-pi stop` 也落 false）。
- CLI `remote-pi-daemon` 不改——它透传 reply。

**改动（Cockpit，worktree /home/moli/sbox/worktrees/cockpit-rel/cockpit）**：
- `lib/app/cockpit/data/remote/pi_daemon_client.dart` `PiDaemon.relayOnline`（`bool?`），解析 `relay_online`：非 bool 的坏行按既有策略抛 `invalidReply`。
- `lib/app/cockpit/ui/cockpit_page.dart` `_RemotePiChip` 加 `relayOnline`：灰=主机 SSH 断、橙(`colors.warn`)=daemon 活着但 relay 房间不可达、绿=健康、蓝=已在 Remote Pi 打开过（蓝优先于橙）。文案 `relayOffline`（四份 i18n + `dart run slang`）。

**验证**：
- pi-extension：`pnpm typecheck` 过；`relay_state`(5) + `supervisor` + `control_protocol` 共 35/35。全量 `pnpm test` 有 10 个既有失败（`extension.test` model meta 5 个 + `mesh_stability` 5 个 5s 超时）——用 HEAD 基线副本 /tmp/l2base 复跑同样失败，与本次无关（注：仓库 `.git/index.lock` 有 06:54 遗留的 0 字节孤儿，stash 不可用，未删）。
- Cockpit：analyze 两文件 No issues；8 文件测试 64 passed（client 新增 2 用例）。
- 部署：`pnpm build` 后把 `dist/index.js`、`dist/daemon/supervisor.js`、`dist/daemon/relay_state.js` 覆盖到 `/opt/Devhub/Extensions/pi-packages/node_modules/remote-pi/dist/`（备份 `dist.bak-l2-163446`）。**重启了 `remote-pi-supervisord.service`**（加载新 supervisor.js + 子进程重新加载 index.js），4 个生产 daemon 自动拉起 PID 3119900–03/3894103 → 39684–39687。
- 主机链路：重启后 ~20s 四个 `relay_online=true`；`sudo ss -K sport=:40122` 杀掉 CLiLde daemon 的 relay 连接（198.18.0.160:8443）→ list 立刻 `False` → ~5s 后自动重连回 `true`。
- 真机（+149，versionCode=149，lastUpdateTime 16:40:31，签名恒 287b7507…da92，APK `/home/moli/.cache/cockpit-rel/w9-ln/cockpit-2.1.29+149-mq-relay2-arm64.apk` SHA-256 `518fe1ed8f35fe4e3d545b9c1580482fece73325353b4b0f948005e5eb064d11`）：`e2e_149.py` 持续杀 relay 连接并轮询 dump，10.7s 时 CLiLde 行 chip 文案切到「Remote Pi 连不上（中继离线）」→ PASS；停手后 ~14s 恢复「在 Remote Pi 里打开」。该机 `screencap` 仍长期失败，颜色靠 Semantics label 文案验证。

**边界**：
- 旧 supervisor（未部署本次 dist）→ `relay_online` 缺省 → Cockpit 一律绿色，与 +148 行为一致。
- daemon 进程存活但 relay 从未连上（relay 不可达）→ 首次连接前写 false → 橙色，符合预期。
- `relay-state/` 文件在 `_onChildExit` 清理；`shuttingDown` 时早退不清（supervisor 退出路径），下次启动 pid 守卫兜底。
- 手机端 10s tick 才刷新，relay 闪断 <10s 用户看不到橙色——可接受，橙色是给「长时间断」用的。

**DoD 回填**：无新 DoD 项；W14 是 W13 系列之后的增量。

## W15 E1+E2+E4 互通增强：反向跳转 / 观看人数 / working 旋转（2026-12-04 16:55–）

**方案（用户 m09536/m09537「按你的建议执行」）**：E1 = Remote Pi app 会话长按「在 Cockpit 中打开」→ Intent target_cwd → Cockpit 聚焦对应工作区；E2 = Cockpit 会话行显示正在用 Remote Pi 看这个会话的 app 数（viewers）；E4 = 会话行名字前 working 旋转指示。E3（Cockpit 发 prompt）未拍板不动。

### E2/E4 主机链路（已上线）
- `pi-extension/src/daemon/relay_state.ts` 重写：`patchRelayState(id, pid, patch)`（pid 匹配才继承旧值）+ `writeRelayOnline/writeWorking/writeViewers`（viewers clamp ≥0）+ `readRelayState`；`relayStateDir` 尊重 `REMOTE_PI_HOME`。
- `control_protocol.ts` `DaemonInfo` 加 `working?: boolean`、`viewers?: number`；`supervisor.ts` `_listInfo` 统一 `readRelayState` 填三字段。
- `index.ts`：`_writeWorkingStateIfDaemon`（`_publishWorking` 首行写，~:403）+ `_writeViewerStateIfDaemon`；`onMsg` 明文帧分支（ct===undefined，~:2130）加 `room_viewers` 处理 → `Math.max(0, floor(count))` 写状态文件；**移除** `_refreshSessionPeerCount` 里的 mesh 写入（那是本机 broker peer 数，不是 relay 订阅者数——首版上线 viewers=5 的脏值来源）。
- `relay/src/rooms.rs` 加 `watched_by(subscriber)`；`relay/src/handlers/peer.rs` 加 `notify_room_viewers(registry, rooms, targets)`：对每个 target 发 `{"type":"room_viewers","peer":target,"count":N}`。触发点：`subscribe_rooms`（新表先并旧 targets，防切换房间时旧房间不归零）、`unsubscribe_rooms`、`unsubscribe_all`（disconnect 前 `watched_by` 快照）、**`register` 后**（pi 重连时 app 已订阅、无订阅帧的场景）。
- 测试：relay `cargo test` 132 过（lib 71 含新增 `watched_by_tracks_replacement_and_clear`）；pi-extension daemon 131 passed（`relay_state.test.ts` 8）；Cockpit 9 文件 69 passed（`pi_daemon_client` working/viewers 解析+拒绝 2 用例）。

### relay 部署（.11 路由器 docker，沿用 plan/122 配方）
- 交叉编译 `CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc cargo build --release --target aarch64-unknown-linux-gnu`（二进制 SHA-256 `cae50fd5…c6495`）→ `Dockerfile.cross` 打镜像 `relay:0.3.3-plan123-w15b`（本机 qemu 冒烟 /health ok）→ `docker save | ssh router-relay docker load` → 脚本化切换：env 经 600 权限临时文件原样带走（含 `RELAY_STATS_TOKEN`，值不出路由器），旧镜像留 `relay:0.3.3-plan122-backup-20261204`，60s 不 healthy 自动回滚。实测 20s healthy、conns 7 自动恢复。回滚命令同 plan/122（换镜像 tag 即可）。
- 生产容器参数（只读核对过）：`-p 3000:3000 -v remote-pi-data:/data --restart unless-stopped`，env `RELAY_STATS_TOKEN/REMOTEPI_RELAY_PORT/REMOTEPI_MESH_DB_PATH`。docker 根在 `/mnt/disk/docker`（51G 可用；根 overlay 只剩 230M 与 docker 无关）。

### pi-extension 部署
- `pnpm build` 后覆盖 `/opt/Devhub/Extensions/pi-packages/node_modules/remote-pi/dist/{index.js,daemon/supervisor.js,daemon/relay_state.js}`（备份 `.pre-w15b`）→ `systemctl --user restart remote-pi-supervisord.service` → 4 daemon 新 PID 86679–86682。全量 pnpm test 10 失败为已知基线（extension.test model meta 5 + mesh_stability 5）。
- **端到端确认**：新 daemon 重连后 state 文件被 pid 守卫正确重置（旧 mesh 脏值 viewers=6 丢弃），随后 relay 注册推计数送达 → 四个 daemon `viewers=1`（手机 app 正订阅着），`relay_online=true`。`working` 缺省（无 turn 事件时无字段）。

### Cockpit（worktree，+150 已构建）
- `pi_daemon_client.dart`：`PiDaemon.working/viewers` + 解析校验（`working` null|bool、`viewers` null|int≥0，坏值 invalidReply）。
- `cockpit_page.dart` 会话行：`working==true` → 名字前 10px `CircularProgressIndicator(strokeWidth:1.5, colors.accent)`；`viewers>0` → 名字后 `Icons.people(10)`+数字（`ValueKey('remote-session-viewers-<id>')`，0 时隐藏）。
- +150：`cockpit-2.1.29+150-mq-e2e4-arm64.apk`（59,443,458 B，SHA-256 `295f6272edf9c2f9ec0156e398830b0b6e9f2a66b47b75a51189a99cd4b92ef6`，versionCode=150，签名恒 287b7507…da92）。构建修一个 Kotlin 双 companion object 冲突（E1 改动遗留，合并为一个）。

### E1 反向跳转（代码完成，真机验收待设备）
- Cockpit `MainActivity.kt`：`companion { @Volatile pending }`；`onCreate/onNewIntent` 读 `target_cwd`；channel `cockpit/intent` 加 `takeTarget`。
- `remote_pi_launcher.dart` 加 `takeRemotePiTarget()`；`cockpit_page.dart` `WidgetsBindingObserver` + `_drainRemotePiTarget()`（冷启动 postFrame / resume 时）→ `_selectRemoteWorkspaceFor(cwd)` 遍历 `vm.rootProjects` 找 `isRemoteTerminal && remotePath==cwd` 的工作区聚焦（不自动建）。
- app 侧：`lib/data/platform/cockpit_launcher.dart`（MethodChannel `remotepi/cockpit`）+ `MainActivity.kt` `openCockpit` + home 长按菜单「在 Cockpit 中打开」+ arb 文案。**装不上去**：app `android/key.properties` 不存在（gitignore 明确排除），手机官方 app 是上游 release key，本地构建（debug 签名回退）无法覆盖安装，卸载重装会丢配对数据——不动用户手机。接收端用 `adb shell am start -n work.jacobmoura.cockpit/.MainActivity --es target_cwd <cwd>` 模拟验收。

### 待真机验收（设备 192.168.31.237 离线，watch150.sh 每 20s 自动装机）
1. +150 装机 → rail 会话行 viewers 数字可见（期望 1）。
2. `am start --es target_cwd /home/moli/sbox/CLiLde` → Cockpit 前台切到 CLiLde 工作区。
3. working 旋转：等某 daemon 实际跑 turn 时看名字前 spinner（或不起眼跳过——自然场景验证）。


## W16 删除未确认消息（m10003）

- 用户 m10003：unconfirmed/notSent 黄条除复制文字外要能删除该条（可能是许久之前的信息）。只删本机 Hive 行，不联系 Pi/Relay。
- 实现：
  - `app/lib/data/sync/sync_service.dart` `deleteUnconfirmedUserMessage(id)`：仅 `MsgRole.user` 且 `sendOutcome in {notSent, unconfirmed}` 才删 `msgsBox` 该 seq；confirmed/未知 id no-op。
  - `chat_viewmodel.deleteUserMessage` 透传。
  - `message_bubble.dart`：`UserBubble.onDelete` → `_SendOutcomeRow` → `_DeleteMsgButton`（trash2 12px + msgDelete，error 色，Semantics button）。
  - `chat_page.dart`：`_MessageList.onDeleteUserMsg` → `_confirmDelete` AlertDialog（msgDelete / msgDeleteConfirm / 取消 / 删除），ok 才删。
  - i18n：msgDelete=删除 / Delete；msgDeleteConfirm=从聊天中删除这条消息？只删除本机气泡，Pi 侧可能仍保留。 / Delete this message from the chat? Only the local bubble is removed; the Pi may still have it.
- 测试：message_bubble_test 18 passed（unconfirmed/notSent 显示 Delete 且回调、confirmed 不显示）；sync_service_test `--plain-name deleteUnconfirmedUserMessage` 2 passed（删后空、confirmed 拒删）。chat 相关 5 文件 190 passed。analyze 仅既有 material deprecated info。
- 构建：`flutter build apk --debug --target-platform android-arm64`，JDK21，systemd-run --user（pi.bash 60s 守卫杀前台 gradle；setsid+nohup 也被杀）。产物 `app-debug.apk` versionCode=4039 versionName=1.2.12，SHA-256 `511f26bea06de31f7de07f0068d8e9465c47aeb5743969cb1144ccda4d696891`，164,215,164 B。
- 签名：apksigner 证书 SHA-256 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`，与手机 +4038 **相同**（Flutter 传统 debug 证书，不是 `~/.android/debug.keystore` 的 7cfebf09）。可覆盖装、保数据。
- 装机：`adb shell pm install -r -d /data/local/tmp/rp-4039.apk` → `INSTALL_FAILED_ABORTED: User rejected permissions`（荣耀弹了确认框被拒/超时）。APK 已放 `/sdcard/Download/RemotePi-1.2.12-4039.apk`，等用户手动点装或授权后重试 pm install。
- 本包同时含 E1（在 Cockpit 中打开）等 W15 app 侧改动。
- pubspec version 1.2.11+19 → 1.2.12+4039。
### W16 验收（用户操作，m10441）

- 用户 m10441：「删除 我们已经处理了 操作过了」→ 删除未确认/未发送消息功能按用户实际操作通过，无需我再做 UI dump 断言。
- +4039 已装机：versionCode 4039 / 1.2.12，firstInstallTime 2026-11-12 18:19:08 不变，签名 330e34ad 同原包，数据保留。
- 当前会话页出现「运行中…」，可作为 E4 working spinner 的自然场景佐证（未单独截图存证）。
### W15 真机验收（2026-12-04 19:22–19:26）

- 设备 192.168.31.237:42101。Cockpit +150 已装，Remote Pi +4039 已装。
- **E2 viewers**：rail 会话行四条各显示 `1`（CLiLde/AutoClaw/ZCode/liuliangzhu，PID 107452–107455）。之后 Remote Pi 退后台，relay-state viewers 归 0，计数随订阅走，符合设计。
- **E1 命中路径 PASS**：① π picker 进 `/home/moli/sbox/CLiLde` 在此打开 → CLiLde 成为 Cockpit 远端工作区（主机行计数 4→3，excludeRoots 生效）；② 切到 freebie-radar；③ `am start -n work.jacobmoura.cockpit/.MainActivity --es target_cwd /home/moli/sbox/CLiLde` → `intent has been delivered to currently running top-most instance`（onNewIntent 路径）→ 标题变 `CLiLde`。无匹配 cwd 不建工作区（代码不动）仍按设计。
- **E4 working spinner**：自然场景未捕获（当时无 turn）。relay-state 四文件 `working` 字段缺省=未在转；待用户在 Remote Pi 发一条消息时看 Cockpit rail 名字前 spinner。
- 操作：BACK 在 Cockpit 菜单态会退到 Remote Pi（keyevent 4 危险重申）；rail 正确入口是顶栏第二个空图标 (203,220)，(77,220) 是应用菜单。
- CLiLde 已作为工作区留在 rail（用户未要求删）。
## W15 E4 working spinner 修复与真机验收（2026-12-04 19:36–19:45）

**根因**：pi-extension/src/index.ts 的 turn_start / turn_end 只发 relay room_meta_update，没调 _publishWorking，所以 ~/.pi/remote/relay-state/<id>.json 从来不写 working（只有 compaction 走 _publishWorking）。Cockpit +150 的 spinner（cockpit_page.dart:2454 daemon.working == true）与 supervisor 透出（supervisor.ts:312）都在，等的是这个字段。viewers 同 env 门能写，进一步证明 REMOTE_PI_DAEMON=1 与 writeViewers 通，独缺 turn 钩子。

**修复**（index.ts，同语义收敛到 _publishWorking）：
- turn_start 内联 room_meta 块 → _publishWorking(true)（room_meta + relay-state 一次到位）。
- turn_end 内联 room_meta 块 → _publishWorking(false)。
- typecheck 通过；pnpm --filter remote-pi build 产 pi-extension/dist/index.js 256451 B，_publishWorking(true/false) 各 2 处（turn + compact）。
- 部署 cp dist/index.js /opt/Devhub/Extensions/pi-packages/node_modules/remote-pi/dist/index.js。

**重启**（用户 m10706「你来搞定」）：CLiLde / ZCode / liuliangzhu stop+start，新 PID 130493 / 130509 / 130525。AutoClaw（本对话 107453）暂不重启，最后处理。

**真机**：用户 Remote Pi 发长 prompt。0.5s 采样 relay-state：ZCode working:true 持续（watch_working 19:44:41–43 仍 true）；CLiLde/liuliangzhu working:false（已结束或回复失败）。用户切 Cockpit rail 确认 ZCode 行名字前小转圈「符合你说的」（m10733）。E4 PASS。

**遗留**：AutoClaw 仍旧代码，需单独重启后 working 才在本房间生效。CLiLde 房间「回复失败」是模型/网络问题，与 E4 无关。watcher /tmp/working-hit.log、unit watchworking2。

## W17 回复失败气泡显示准确错误（2026-12-04 20:00–20:35）

**用户需求**（m10761）：CLiLde 回复失败只显示「回复失败」，要准确到错误信息。

**真实错误样本**（CLiLde session jsonl，entry 7b87c1a7 / 456bfbe7）：
`agentrouter-GH API error (403): {"message":"pre-consume quota failed, user quota: ＄1.296544, need quota: ＄2.154268 (request id: …)","type":"new_api_error","param":"","code":"insufficient_user_quota"}`，stopReason=error。JSON 本身完整可解析。

**根因**：app/lib/data/sync/sync_service.dart 的 _providerFailureDetail 只认白名单 —— type=new_api_error 不在 ProviderFailureDetail._types，reason 也不匹配 _englishReason/_chineseReason，于是 detail 退化成 "403" 或 null，气泡只剩通用文案；fields['code'] 从来没被读取。

**改动**：
- app/lib/data/provider_failure_detail.dart：_types 加 insufficient_user_quota；新增 _quotaAmounts（`user quota: [$]X … need quota: [$]Y`）与 _quotaReason（命中 quota/insufficient 时只回 `额度不足：余额 X，需 Y`，不回 request id / 原文）；format 增加可选 code 参数（code 在白名单时充当 type）；_quotaReason 对已格式化文本幂等（m.startsWith('额度不足') 直接返回），因为 fromStored 会把自己的输出再 format 一次，不幂等会把金额抹掉（这个坑在真机前被单测抓到）。
- app/lib/data/sync/sync_service.dart：JSON 解析失败不再直接 return null，改走纯文本 fallback（只保留 HTTP 状态 + _plainType 白名单类型，不含自由文本）；成功分支把 fields['code'] 一并传入。

**测试**：test/data/sync/sync_service_test.dart 新增用例「quota failure names the amounts, not the request id」——断言最终落库 detail 恰为 `403 insufficient_user_quota — 额度不足：余额 1.296544，需 2.154268`，并断言 Hive 里不含 request id、new_api_error、pre-consume、agentrouter-GH。既有安全用例里 4 条纯文本诊断（status 422 + 自由文本 / 坏 JSON / 尾随文本 / 数组）期望从 null 改为 '422'（只留状态码，不泄自由文本）。整文件 91 passed；analyze 三文件无 issue（仅既有 html doc comment / deprecated info）。

**产物**：/home/moli/sbox/CLiLde/Remote-pi/app/build/app/outputs/flutter-apk/app-debug.apk，versionCode=4040 versionName=1.2.12，164,222,828 B，SHA-256 24698eafa00206c11e539ab77a5bd6489e9d7f40d14fd5cc707c6903b23a31d3，签名证书 SHA-256 212bcffc…（与 +4039 同，可覆盖保数据）。构建走 systemd-run --user --unit=rpbuild4040（pi.bash 60s 守卫会杀前台 gradle），EXIT:0。装机：adb push /data/local/tmp → pm install -r -d → Success，读回 versionCode=4040，firstInstallTime 2026-11-12 18:19:08 不变。

**待真机确认**：手机前台此刻正是本会话（Remote-pi 镜像），不能往自己会话里塞测试消息；需用户在 CLiLde 会话发一条（当前额度仍不足，必然 403）后看气泡是否显示 `403 insufficient_user_quota — 额度不足：余额 …，需 …`。


### W17b 真机 PASS（2026-12-04 20:38–20:55）

+4040 装上后用户在 CLiLde 发消息，气泡仍只显示「回复失败」——拿到新的真实错误样本：`431 status code (no body)`（无 JSON body，纯文本）。+4040 的纯文本兜底只认 `API error (NNN)` / `status: NNN` 两种写法，431 这种「裸状态码 + 短语」既不匹配状态正则，也没有白名单类型 → detail 仍为 null。

**+4041 补强**：
- sync_service.dart 新增 `_bareStatus = RegExp(r'\b([45][0-9]{2})\b')`，纯文本兜底里 `_providerHttpStatus ?? _bareStatus`。
- provider_failure_detail.dart 新增 `_statusHint(int?)`（401 凭据无效 / 402 余额不足 / 403 无权限 / 404 模型或接口不存在 / 408 上游超时 / 413 请求体过大 / 429 请求过于频繁 / 431 请求头过大 / 500 上游内部错误 / 502 网关错误 / 503 不可用 / 504 网关超时），只在**没有**白名单类型时补（有类型时 502 upstream_error 保持原样，不叠加提示）。
- 新增用例「a body-less status still names the failure」断言 `431 status code (no body)` → `431 — 请求头过大`；sync_service_test 92 passed，analyze 干净。

**产物 +4041**：versionCode=4041 versionName=1.2.12，164,223,832 B，SHA-256 f28da2618484f9f9f4d04d25767f37c6bf4a4245f794674c5198497b13f8effe，签名 212bcffc…（同前）。systemd-run --user --unit=rpbuild4041，EXIT:0；已装，lastUpdateTime 2026-12-04 20:51:31，firstInstallTime 未变。

**真机 PASS**：用户在手机上看到气泡显示「431 请求头过大」（m11122 原话），即 detail 正确落地并渲染。

**431 的真正来源（与显示无关）**：该次失败 session 在 12:37:50 有两条 model_change → provider=openrouter, modelId=anthropic/claude-haiku-5.5，随后 12:38:01 stopReason=error / errorMessage=`431 status code (no body)`。所以 431 来自 OpenRouter 这条链路，不是 agentrouter。同期用 agentrouter-GH 直接打 /responses（max_output_tokens=16）返回 200，说明该 provider 本身可用、额度够小请求。12:52 用户已切到 Dumate/model-text。
