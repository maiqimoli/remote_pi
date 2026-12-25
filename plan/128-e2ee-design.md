# plan/128 — 消息端到端加密（E2EE）设计（立项，未实施）

日期：2026-12-25。现状：配对用 Ed25519 挑战-响应做身份认证，但会话载荷
（ClientMessage/ServerMessage）走 relay 时是 base64 明文 JSON——relay 和
网络路径可见全部消息内容。

## 目标
App ↔ Pi 的会话载荷对 relay 不可读；relay 只做路由（peer + ct 原样转发）。

## 方案（推荐：配对时 ECDH 派生对称密钥）
1. 配对完成时，双方用各自的 Ed25519 静态密钥做 X25519（crypto_scalarmult /
   ed25519→x25519 转换）得到共享密钥 K，HKDF 展开为 per-direction 的
   AES-256-GCM（或 ChaCha20-Poly1305）密钥（方向区分 app→pi / pi→app）。
2. 外层信封改为 { peer, ct, n }：ct = encrypt(K_dir, nonce(n), plaintext)，
   n 单调递增（防重放），nonce = 96bit 计数器（方向+计数器，勿随机）。
3. relay 零改动（ct 已是不透明字段）；旧 relay 直接兼容。
4. 密钥轮换：Owner 密钥轮换（plan 127 批次已交付入口）后重新配对自然换 K；
   可选加 rekey 帧（每 2^20 条消息或 24h）。

## 改动面
- app lib/protocol/codec.dart + peer_channel.dart：send/receive 加解密，
 密钥状态 per (epk, direction)；旧版本兼容：hello/配对握手协商 e2ee=true。
- pi-extension transport/peer_channel.ts：同上（node crypto）。packages/protocol
  不动（信封外层不在 zod schema 内）。
- 配对握手：pair_ok 里带双方 X25519 公钥（或独立 e2ee_handshake 帧），双方
  验证 Ed25519 签名后派生 K。
- 迁移：协议版本位（hello 里 capabilities:[e2ee]），双方都支持才启用；
  单边旧版回退明文（记录告警）。

## 风险
- 双端密钥状态机（重连/多设备/多 Pi 会话）复杂度最高——每个 (app,pi) 对独立 K。
- LAN 直连路径（LanServer）也要同样处理。
- 测试：interop 矢量 + 重放/乱序用例。

## 工作量估计
协议+双端实现+测试 ≈ 2-3 个工作日；建议单独批次执行。
