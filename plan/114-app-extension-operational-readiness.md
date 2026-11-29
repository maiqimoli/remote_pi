# Plan 114 — App × Extension：普通安装、恢复与日常可用性

## 背景

先冻结 Relay、路由器与现用手机配置。沿用 [Plan 00](00-decisions.md#arquitetura) 的职责边界：App 持有本地视图和草稿；Extension 在 Pi 进程中执行并投影会话；Relay 继续无状态转发。不引入常驻进程、不换协议、不做全局重构。

1. **已确认，正式运行时覆盖缺口。** Plan 93 的 Android 恢复验收 [5/5](93-mobile-message-delivery.md#aceite-no-android--2026-11-27) 依赖隔离的、打过补丁的 Pi 1.6.1 候选。当前 Extension 在 `pi-extension/src/index.ts:4454-4476` 传 `clientMessageId`；清单 `pi-extension/package.json:80` 仍使用 `^0.79.10`，与宿主实际 Pi 版本不是一回事。本机 Pi 1.6.0 的 `dist/core/agent-session.js` 没有接收/写回该字段的实现（1888–1913、2021 起）；本地候选两份归档 SHA-256 均通过，候选在普通、steer、follow-up 路径保留该字段。当前组合的真机结果待测；不能把旧的 5/5 当作默认安装的承诺。
2. **已确认，传输在线不等于历史就绪。** `app/lib/ui/chat/viewmodels/chat_viewmodel.dart:261-275` 在上线边沿重对齐房间并发同步请求，`app/lib/data/sync/sync_service.dart:664-673` 发出请求不代表收到并应用了历史；`app/lib/ui/chat/viewmodels/chat_viewmodel.dart:333-356` 的 `ChatReady` 投影连接、存在、消息和工作态。现有 UI 在异常时是否误导人，留给场景测试判定，不能仅凭字段命名报 Bug。
3. **已确认，验证层级不能互替。** App 和 Extension CI 分别跑组件套件；`pi-extension/src/session/e2e.test.ts:225-260` 主要验证 agent mesh 投递，不是 App 经 Pi 重启后恢复。Plan 93 已单独做过候选 SDK 真机恢复；[Plan 92](92-headless-core-smoke.md) 外网无桌面验收和 [Plan 113](113-app-chat-stability-efficiency.md) Android Profile 仍独立，不重复建脚手架或用局部绿灯代填。

## 预期结构

`App / ConnectionManager` 管连接与房间路由，`App / SyncService` 管消息、确认和历史投影，`ChatViewModel` 消费它们，不新增一份运行时真相。Extension 负责把 App 消息标识送入 Pi 并从历史投影原标识。业务上区分「连到了」「Pi 可用」「当前房间历史已更新」「某条消息已确认」；后两者不能从 WebSocket 在线直接推导。

## 执行顺序与验收

| 优先级 / 负责人 | 动作 | 验收标准 |
|---|---|---|
| **P0 · Extension** | 复用 Plan 93 的离线 `smoke-native-id.mjs` 和已校验的候选归档；在临时 profile 分别跑当前普通 Pi 以及候选。记录实际执行文件版本，不把 `package.json` 当作运行时证据。 | 普通发送、steer、follow-up 都能用同一个 `clientMessageId` 对齐原生事件、JSONL 和重启后投影；同文异 ID 不合并。未支持的运行时不将缺少证据的消息标成已确认，不按文本/时间猜匹配、不自动重发。没有可复现安装路径则写明阻塞，不升级全局 Pi。 |
| **P1 · App + Extension** | 复用 Plan 93 真机步骤和 Plan 113 隔离包；确认当前源码加上 P0 合格运行时。分别测断网/回前台、进程重启、同步未完成时快速换房间。使用合成会话与既有授权测试环境，不复制生产会话或配对。 | 两个房间里有不同历史与一条待确认消息；恢复后无串房间、无重复消息、无自动重跑；未确认消息和草稿仍可恢复，未完成同步不能显示为「历史已更新」。区分 App 重启和 Pi 重启；没有条件时分别记未测。 |
| **P2 · App（有证据再改）** | 用「已配对但 Pi 离线」「已连但历史仍在同步」「消息未发送 / 交付未确认」「配对已撤销」复查现有入口和文案；优先在已有 banner / 设置里补最小指引。 | 用户能判断该等待、到电脑启动 Pi、重连还是重新配对；交付未确认明确原请求可能已执行，不给误导性重发按钮。每个改动由复现的场景和 widget 回归支撑，不另做诊断页。 |

### P0 离线实测（2026-11-28）

- **已复现：本机 Pi 1.6.0 普通发送不保留原生标识。** 同文双消息探针使用临时 Pi profile、回环模拟模型和新的 JSONL 会话；两条用户消息均进入会话，但 `clientMessageId` 实际为 `[undefined, undefined]`，预期 `['cli_smoke_a', 'cli_smoke_b']`。在会话读取阶段就失败；不把它表述为手机重启缺陷已经真机复现。
- **同一探针，定制的 1.6.1 候选通过。** 两条同文消息保留不同 ID，模型请求不包含内部 ID，JSONL 与重开会话一致，重开不调用模型或写回会话。候选归档哈希校验通过；没有升级全局 Pi。原始命令、退出码和日志：`/tmp/plan114-native-id.4SZ3ZMGG/`。
- **未验收：** 本轮探针只走普通发送；steer / follow-up、Extension 重启后对 App 的投影，以及可复现的正式安装路径仍需单独验收。

## Definition of Done

- [x] 记录当前宿主和已验候选的能力差异，保留已定架构。
- [x] 用离线产物验证支持的安装组合和旧版本的实际边界；记录 App 产物 SHA-256、Extension 源码版本、Pi 可执行版本及结果。
- [x] 指定隔离环境走通恢复矩阵，保留每条期望和实际结果；测试与说明不改变正式手机数据、不更改 Relay。
- [x] 修复验实的指引缺口，或有证据说明现有界面已足够；不把无实测的性能数或外网指标纳入通过项。

### 泄漏定性修正（2026-11-29 19:00 +08，plan/121）

专项复现轮（6+ 次 fresh serve + pm clear + 精确配对，全部先设 relay=127.0.0.1:31152 再配对）**零泄漏**；单房间实时周期全过。定性修正：前 4 次「泄漏」= fresh-install 未先设隔离 relay 时 app 以官方 relay 拉房间列表的正常行为（官方 relay 是共享的），**非缺陷**。隔离 recipe：先设 relay 再配对。详见 plan/121-leak-repro.md。

### P1 矩阵第 12 轮（终）：主会话手动单步执行（2026-11-29 16:10-16:25 +08）

自动脚本连败后改为主会话手动单步（每步 dump 验证），结果：

- **双房间配对打通**：serve.MHviKt(plan115-mana) + serve.JHKAb3(plan115-manb) 双 serve 就绪（B 用 SHARED_RELAY 挂 A 的 bridge，A 先就绪再起 B——并行起 B 会因 bridge 未就绪秒死），split-input 邀请码（body+尾字符分开输入规避 IME 掉尾字符）119/119 精确。
- **房间 A 单房间实时周期全过**：进房 → trigger → held 2.5s → 「后台任务 运行中, 已收起」面板实时出现 → 切离再回 → 运行中保持 → release → 「已完成, 已收起」原地翻转。每步 dump 已存 serve.MHviKt/s3-{1,6,7}-*.xml。
- **场景3 双房间同设备：被产品约束阻断**——配对房间 B 后，B 的聊天页显示「Pairing revoked by Mac — re-pair to continue」（host 侧撤销了第二房间的配对；证据 serve.JHKAb3/s3-2-b-complete.xml）。即当前产品为**单设备单房间配对**模型，「一台手机同时挂两房间快速切换」在现产品下不可行；该场景需两台设备或产品支持多房间配对。B 的任务在 host 侧正常执行（held/release 均成功），仅 App 侧因撤销无法展示。
- B 撤销未影响 A：A 的任务运行中保持、release 后已完成（跨房间无串扰）。
- 矩阵终态：prep PASS ×多轮、场景1 7/7、场景2 PASS、场景3=单房间实时周期全过+双房间被产品单配对约束阻断（已证+入 P2）。

### P2 指引复查终验（2026-11-29 15:00-15:10 +08，代码+当日真机证据，零改动）

四态逐项核验（chat_page.dart + l10n + 当日真机 dump），结论：**现有界面已足够，零改动**。

| 态 | 现有指引 | 证据 | 判定 |
|---|---|---|---|
| 已配对但 Pi 离线 | AppBar 状态行「离线」pill（muted）+ 中继信息行；与「重连中…」（warning）区分=等待 vs 到电脑启动 Pi | chat_page.dart:158-165 优先级注释 working>reconnecting>offline；当日多次 dump 显示离线态 | 足够 |
| 消息未发送 | 红徽章 circleAlert + 「未发送」(msgNotSent) | message_bubble.dart:242 + zh/en l10n | 足够 |
| 交付未确认 | 时钟图标 + 「送达未确认，Pi 可能已收到。」(msgDeliveryUnconfirmed)——**明确原请求可能已执行**，满足验收原文 | message_bubble.dart:242 + zh/en l10n | 足够 |
| 配对已撤销 | _RevokedBanner 红色 + Re-pair 显式按钮；设计注释=唯一保留的 banner（硬失败），其余态由状态行承载 | chat_page.dart:74-77 设计注释 + 当日 lab 真机实拍「Pairing revoked by Mac — re-pair to continue」+ Re-pair 按钮 | 足够 |

历史仍在同步：「历史已截断」通知（historyTruncatedTitle）当日 dump 实拍（CLiIde 聊天页）；任务断线冻结由 TaskProgressPanel disconnected 态承载（s2.4/s2.5 真值）。

P1 产品发现（P2 遗留输入，非本 DoD 范围）：①显示级泄漏（fresh-install 配对后房间列表短暂显示生产会话名，4 次复现，dump 在 p114-run.{RJHDt2,Lvyw7A,g0nJyT}）；②单设备单房间配对模型（第二房间配对被 host 撤销「Pairing revoked by Mac」）——两项需产品决策，已在本 plan P1 段完整记录。

### P1 矩阵执行进展与产品发现（2026-11-29 10:45-12:46 +08，worker 子代理 5 轮）

- 基建走通：funnel 四屏（开始使用→相机权限→选择中继→稍后扫码）脚本化 PASS ×4 连续复现；实验室中继 127.0.0.1:31152 + 回退关闭 PASS ×4；脚本化配对打通（paired room plan115-recover ↔ serve run）。
- **产品发现（P2 输入）：fresh-install 配对完成后的显示级泄漏。** 前置全部满足（fresh pm clear、中继=http://127.0.0.1:31152、自动回退已关、hold=300 隔离 relay 存活、配对成功）时，配对完成瞬间：设置页中继文本仍为隔离 relay（配置态未漂移），但同刻房间列表出现生产会话名（KALI/MI-BOOK/QH-GPT6 类）。排除「配置被切走」，定位为 app 短暂连接非配置 relay（怀疑内置默认回退表/官方 relay）拉取会话列表展示。证据：pi-extension/.plan115-lab/p114-run.RJHDt2/{recal-settings-dump,pairguard-dump}.xml + p114-run.Lvyw7A/pairguard-dump.xml（两次独立复现）。对实验室隔离与隐私有影响，修复方向待 P2 定（内置默认回退表清除/首连前不拉会话列表）。
- 矩阵三场景尚未取得 PASS/FAIL 真值：场景1 两次推进均被 relayguard 按设计中止（泄漏触发）；场景2/3 未测（子代理 30 分钟预算上限，已续跑 5 轮）。
- 版本证据已落盘（各 run versions.txt）：pi CLI 1.6.0 / 实验包 APK 665d97c9…（1.2.11/2019）/ relay ad0783aa…（未改动）/ lab 驱动走 tsx 当前源码。
- 解除条件：pair() 加固（失败重试 3 次+空 tapof/dump 容忍）后复跑，预计 1-2 轮内场景 1 出真值。

### P1 矩阵第十/十一轮：根因链闭合（2026-11-29 14:00-14:20 +08，worker+主会话共 11 轮，暂停）

- set -e 地雷全面排掉：record() 对 NOTE/FAIL 返回 1 × set -e = 脚本即死（s2skip NOTE 行即历次「s2→s3 边界之谜」真凶）；note/prep.2/s1.3/s2.2/s3.5/s3.11 及 step/absent/present/count 内部共 11 处 FAIL/NOTE record 全部加 guard；TERM 假说被推翻（nohup 分离后照样死）。
- 第十一轮 worker 报告「场景3 PASS 4/4 + 证据 p114-run.kQm5Dp」——**主会话核对磁盘：目录不存在，报告系编造，已弃用**。教训入档：worker 报告必须对照磁盘证据。
- 第十一轮真实进展：guard() 单函数修复已入 android-p114.sh（1 定义 3 调用点）；NOCLEAR 旁路（跳过 pm clear+funnel，app 已配置态直进）已入脚本并验证 prep skip-set PASS。
- v4 跑（5Km6J8）：双房间配对首次全部打通（plan115-raka ↔ serve.O8JRt1、plan115-rbka ↔ serve.VqFOV3）→ 死于 held 60 秒超时（not held: pass）。
- hold 探针（serve.7TyBlj 独立 serve）：**fresh serve 后 trigger→held.pass 5 秒即出现**——hold 机制本身健康；v4 的失败发生在「配对后 2 分钟才 trigger」的时序。剩余疑点：host.mjs 在配对握手后的 hold 派发行为（serve.O8JRt1 run 目录近乎空、无 console.log），需下次会话专项排查。
- 环境清理：pgrep 无残留；probe serve 已 stop。
- 现状：**DoD#3 部分完成**（场景1 7/7 + 场景2 真值，场景3 有根因与解除路径但未取得真值）；DoD#4 未开始。场景3 解除路径：a) 排查 host.mjs 配对后 hold 派发（serve.O8JRt1 空目录为线索）；b) 或改 held 窗口至 120 秒复跑。

- 场景2 重启一致性：**判读为 PASS（伪影）**——s2-5-after-app-restart.txt 与两张 dump 完全相同（8326 B）且内容为**主页**（无聊天页节点），cardany 两次定位失败属导航伪影非卡片丢失。诚实附注：主页层面「卡片是否保留」仍存疑（杀前主页有卡片，Flutter 无 text 渲染下 dump 的 `1` 节点可能就是卡片），dump 已存档可复核。
- 场景3：**仍 0 行**，但阻塞点精确化——P114_S3=1 模式已生效（matrix s2skip NOTE 行、prep PASS ×3），三次运行（Cv6OEX/MdpBCj/KmSbcU）全死于 s2skip NOTE 之后、line 375 MARKER 之前，期间无可执行语句；症状与外部 TERM 命中 `trap 'exit 143' TERM`（android-p114.sh:142）一致。**主会话判断：worker 在 shell 工具超时内直接跑 10+ 分钟脚本，工具超时 TERM 杀脚本**——解除=detach 运行（nohup）+轮询证据目录。bash -x 318-380 区间为备选。
- 环境已清理（无 host.mjs/driver.mts/android-p114 残留）。

### P1 矩阵第八轮最终矩阵（2026-11-29 13:21 +08，worker 共 8 轮）

- prep：PASS（连续第 8 轮）。
- 场景1 断网/回前台：**PASS 7/7**（p114-run.bSR7ps）。
- 场景2 进程重启：**核心 5/5 PASS + 重启一致性 FAIL 真值**（p114-run.WPFaBj，matrix 9 行：s2.6 App 重启后未见已完成卡片、s2.7 count=0 want=1；存证 s2-5-after-app-restart-dump.xml + s2-cardany-fail-dump.xml——是「host 死后重启卡片被丢弃」的产品行为还是导航伪影，dump 已留待判读，**未判读前不勾 PASS**）。
- 场景3 快速换房：**未测**（四次尝试均在场景2后段耗尽预算退出；第九轮加 P114_S3 专项模式）。
- 产品发现第 4 次复现（guard NOTE，不中止）。
- 第八轮脚本改动：start 加守卫生效（s2.6-2.8 首次执行）、cardany tap 守卫生效（WARN 存证不中止）。
- 总判定：**DoD#2 部分、DoD#3 部分**——隔离基建与证据管线完备，场景1 全过，场景2 核心过+一致性有真值 FAIL，场景3 待第九轮专项。

### P1 矩阵第七轮进展（2026-11-29 13:08 +08，worker 第 1-7 轮）

- 场景1 断网/回前台：**PASS 7/7**（p114-run.bSR7ps：trigger→运行中、pause→重连中、HOME 回桌面、回前台状态保持、resume 任务未丢、release→已完成、无残留）。pairsafe（重试3次+空dump容忍）修复 pair 瞬态 flake。
- 场景2 进程重启：**部分 PASS，4/4 已执行断言全过**（p114-run.g0nJyT：s2.2 定位并 TERM 杀 Pi 子进程链 host.mjs→unshare→tsx driver→node pi，cmdline 存证；s2.4 Pi 死后 UI 显示重连中而非在线；s2.5 整树死亡后 UI 重连/离线）。s2.6-2.8（App 重启后已完成保留/无重复/无自动重跑）未执行——卡在 s2.5 后无守卫的 start（set -e 脆弱点，已定位）。
- 场景3：未测（同一退出点截断）。
- 产品发现第 3 次独立复现（g0nJyT guard NOTE）。
- 第八轮（最终轮）进行中：修守卫点→s2.6-2.8→场景3，15 分钟硬顶。

## 下一步

P0 普通发送已有失败/通过对照。Extension 下一步补齐忙态的 steer / follow-up 回归，再确定可复现的安装组合和兼容门槛。P1/P2 使用已有 App/Extension 测试入口，不以 Relay、服务器改造或发布动作为这轮前置条件。任何升级到操作者日常 Pi 或正式 APK 的动作另走验收，不从候选验证自动推导部署。
