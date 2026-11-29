# Plan 106 — 工具卡只显示一次「完成」

## Contexto

用户看到工具卡顶部已有「完成」，底部又显示「✓ 完成」，只要求去掉底部重复项。`app/lib/ui/chat/widgets/tool_request_card.dart:75-77,88,170-175` 确认两处来自同一个 `ToolEventStatus.completed`。真机检查时该卡不在当前可见区域，代码和现有 widget 测试确认重复渲染。

## Estrutura esperada

仅修改 App 工具卡及对应测试。完成态保留顶部「完成」及现有绿色标识，整行省略底部「✓ 完成」及专属间距。命令摘要、输出/结果入口、运行中、失败/取消文案、触摸及语义行为维持原样；不改聊天其他状态、协议和设置。

## Passos e aceite

1. 更新工具卡测试：完成态顶部状态一次、底部勾选文字零次，覆盖中英文和现有主题/关键状态；保留失败等旧断言。
2. 最小化调整完成态渲染。不只隐藏文字，移除重复行及对应空隙。运行工具卡和相关聊天 widget 回归，检查没有新增分析诊断。

## Definition of Done

- [x] 完成态只有顶部状态，去掉底部重复行和 8dp 间距；摘要和其他状态不变。
- [x] 10 项专项、48 项聊天组件回归通过；分析仅有原有两项 info。日志：`app/.dart_tool/plan106/`；回执：`.orchestration/results/106-tool-card-single-completion.md`。

## Próximos planos

后续按用户授权重建并原签名覆盖安装：`app/build/app/outputs/flutter-apk/app-debug-single-completion-update.apk`，SHA-256 `96d7bc36d3788dcb02de8ceeb16a09b7b33ade2175f1cc5872ac6bcc3e2ff1f1`。2026-11-27 17:06:03 (+08) 荣耀安装后实际 base.apk 哈希一致，UID 与首次安装时间不变，冷启动成功。构建回执 `.orchestration/results/106-android-update.md`；回滚与部署记录 `/home/moli/.cache/remote-pi-plan106/deploy/`。本轮不修改中继、失败通知或工具转发。

### 后续实测（2026-11-27，荣耀 Wi-Fi）

- **Fabric 原生工具卡已确认。** 真机无障碍树命中 1 个以 `FABRIC_EXEC` 开头的原生标题节点（非粘贴的终端摘要）；本轮最新测试的工具事件 ID 也在手机本地消息记录中找到。回执：`/home/moli/.cache/remote-pi-plan106/deploy/ui-fabric-current.txt`。当前视口未独立确认完成态标签数量，该项以中英文 widget 测试为准。
- **NET 在该 Wi-Fi 上的失败位于域名路径。** 同一手机直连 LAN `192.168.31.11:3000` 和 NET 当前公网 AAAA `2408:8215:5019:1430::11`（相同 Host）都得到 `/health` HTTP 200。走 `relay.clawedu.xin:3000` 则先得到 `198.18.0.151` 后超时，复测报 `No address associated with hostname`。App 的 NETV6 预设是另一旧地址 `2408:8215:5014:de70::11`，本次也未返回 HTTP。未改中继或网络配置，未验证 NET WebSocket。
- 后续建议先排查该 Wi-Fi 的 DNS/代理是否正确返回并转发此域名的 AAAA；修通后验收实际 NET 会话收发。NETV6 固定预设单独核对，不把本次公网 AAAA 当作长期地址写死。
