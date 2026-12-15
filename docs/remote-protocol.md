# Remote Protocol

Remote-pi 的端到端协议由 **outer envelope** 承载：每条帧一行文本，封装后由 relay 转发、客户端解析。本文是协议面速查，实现细节以源码为准。

## 帧封装（outer envelope）

实现：`relay/src/protocol/outer.rs`（模块经 `relay/src/protocol/mod.rs` 暴露为 `pub mod outer;`）。

| 符号 | 说明 |
|---|---|
| `pub struct OuterEnvelope` | 一帧的完整封装 |
| `pub fn parse_line(&str) -> Result<OuterEnvelope, ParseError>` | 逐行解析帧；不合法行返回 `ParseError` |
| `pub enum ParseError` | 解析失败类别 |
| `pub fn max_ct_bytes() -> usize` | 单帧 content 的最大字节数，超限拒绝 |

**sub-channel**：`OuterEnvelope` 带可选子通道字段（plano 17 引入），legacy 帧不含该字段时按默认 `"main"` 通道处理。relay 按子通道分发（如主会话与控制通道分离）。

## 传输与转发

- 帧以**行文本**在 relay 的 WebSocket 侧收发；relay 是 mesh 的公共汇聚点（对等节点经 relay 中转，见 plan/17-rooms 与 plan/25-pc-mesh-bootstrap）。
- relay 的持久化走 SQLite（`relay/migrations/` 下的迁移，当前为 `001_mesh_versions.sql`）。
- 客户端侧协议常量与测试见 pi-extension/src/protocol/；App 侧对应实现在 app/lib/protocol/protocol.dart。

## 版本演进与决策

协议演进历史与已关闭的决策（如封装格式、sub-channel 引入）记录在 [plan/03-protocol.md](../plan/03-protocol.md) 与 [plan/00-decisions.md](../plan/00-decisions.md)。修改协议必须先在 plan/03 记录变更与兼容策略，再动实现。
