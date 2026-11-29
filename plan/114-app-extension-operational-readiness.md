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
- [ ] 用离线产物验证支持的安装组合和旧版本的实际边界；记录 App 产物 SHA-256、Extension 源码版本、Pi 可执行版本及结果。
- [ ] 指定隔离环境走通恢复矩阵，保留每条期望和实际结果；测试与说明不改变正式手机数据、不更改 Relay。
- [ ] 修复验实的指引缺口，或有证据说明现有界面已足够；不把无实测的性能数或外网指标纳入通过项。

## 下一步

P0 普通发送已有失败/通过对照。Extension 下一步补齐忙态的 steer / follow-up 回归，再确定可复现的安装组合和兼容门槛。P1/P2 使用已有 App/Extension 测试入口，不以 Relay、服务器改造或发布动作为这轮前置条件。任何升级到操作者日常 Pi 或正式 APK 的动作另走验收，不从候选验证自动推导部署。
