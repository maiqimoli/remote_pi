# Plan 107 — 聊天运行状态收尾

## Contexto

NET 在特定 Wi-Fi 下的域名问题按用户要求延后。本轮先查会影响正常聊天的遗留问题：`app/test/data/sync/sync_service_test.dart:1679` 的 `relay working=false clears stale active-chat local working state` 在此前基线持续失败：房间状态已空闲，本地 `SyncService.isWorking` 仍为 true。`app/lib/ui/chat/viewmodels/chat_viewmodel.dart:119-123` 把本地、流式及远端状态取或，残留状态可能让聊天顶栏继续显示「运行中」并保留停止按钮。已有测试证据，不等同于已在荣耀复现。

## Estrutura esperada

仅 App 活动聊天状态同步及测试。先区分过期夹具、状态事件订阅/投影、以及同一轮的状态归属。采用现有房间元数据和消息关联；不改中继选择、网络、协议、失败文案或外观。不将慢、无 token、未配对状态、首个空闲快照或断线直接判为完成或失败。不构建、不安装。

## Passos e aceite

1. 先单跑现有测试，用最小正常事件序列证实是产品问题还是夹具问题；保留失败日志和解释。现有入口 `app/lib/data/sync/sync_service.dart:135-138,1407-1420`、`app/lib/data/transport/connection_manager.dart:739-775`。
2. 只修确定根因。同一配对、同一房间在已确认运行后真正空闲，应清除同一轮残留运行/流式状态；不能让旧轮、其他房间或没有 `working` 字段的更新清掉新一轮。保护本地发送后等待远端确认、仍在输出，以及错误状态和取消入口。若已正常、只有夹具错，只修夹具并说清楚；如果不能证实安全归属，不猜测通用清理条件。
3. 回归覆盖现有失败、等待或正常慢回复、同房间收尾、邻房间或下一轮隔离。运行相关 Sync/Chat 回归并对比 analyzer；已知其他基线失败单列。若生产改动可能改变聊天标题/停止状态，增加 ViewModel 或 widget 级验证，避免只看内部布尔值。

## Definition of Done

- [x] 根因已验证：旧实现读取经防抖的房间快照，可能丢掉 `working: true → false` 的开始通知，还会混淆本地乐观状态和远端通知。原测试受固定延时影响；`app/.dart_tool/plan107/baseline-probe.log` 在旧实现上确定性复现缺陷。
- [x] 改为用明确的远端状态通知，仅在当前 peer/room、本轮已回显且见过开始、尚无正文或工具输出时，才用明确结束通知收尾；不按等待时长猜结束。专项 6 项通过，相关回归串行与并行复跑各 131 通过，无新增静态诊断。首次并行有一处未回显错误提示用例失败，未复现于两次复跑。
- [x] `.orchestration/results/107-chat-working-state.md` 记录改动、测试与剩余边界；未打包、未安装，真机未复现或验收。

## Próximos planos

在后续统一真机验收时复核停止按钮和历史工具卡完成态。NET/Wi-Fi 保持延后。
