# Plan/14 — 协议单源 + Policy + 签名角色包 落地记录（2026-11-22）

> 起因：分析 [w01fb0ss/PiBot](https://github.com/w01fb0ss/PiBot)（基于 pi 内核的桌面多 Bot 应用）后，按「不要桌面、借鉴架构」落地四项改造。全部提交在本仓库 main 分支。

## 提交清单

| 提交 | 项 | 内容 |
|---|---|---|
| `1cc9c1e6` | P0 | `@remote-pi/protocol` 单一事实源（zod），codec 白名单由 schema 派生，修掉 6 个 frame 漏白名单 bug |
| `a965a0cd` | P3 | 根 `AGENTS.md` 单源，`scripts/sync-agents.mjs` 生成 CLAUDE.md（`--check` 供 CI） |
| `6d2d5975` | P1 | `src/policy/{policy,audit}.ts`：外发单点 policy + 脱敏审计 `policy-audit.jsonl` |
| `f0d7965d` | P1.5 | presence/rooms 帧家族入 schema；`tools/protocol-contract-check.mjs` 契约门禁；`mesh/verify.ts` 换 schema 校验 |
| （本机，未入库） | P2 | `scripts/rolepack.mjs`（已入库 `da63ef83`）；`pi-config-sync` 整包签名 + merge.mjs 验签门禁 |

测试基线：**41 文件 834 通过 / 3 跳过**；契约校验 **31 文件 37 行全过**。

## 1. 协议 schema 的正确用法

**关键事实**：relay 是加密管道（`OuterEnvelope{peer,room,ct}`，内层永不解码）。它唯一解析的协议结构是 mesh-membership 三件套（`relay/src/mesh/verify.rs`）。25+17 个 message frame 的消费方是 Dart 侧（cockpit 和 app 都是 Flutter）。

- 改协议的唯一入口：`pi-extension/packages/protocol/src/index.ts`（zod）→ `pnpm --filter @remote-pi/protocol gen:schema` → JSON Schema diff 进 PR
- 三个 frame 家族：`ClientMessage`（17）/ `ServerMessage`（25）/ `RelayControlMessage`（13，presence/rooms）
- 契约门禁（CI 可直接挂）：`node tools/protocol-contract-check.mjs`
- Rust relay codegen：**未落地**——relay 用 vendor 目录（`relay/vendor` 替换 crates-io），typify 不在 vendor 里。落地步骤：`cargo vendor typify && 按提示改 .cargo/config.toml`，然后 dev-dependencies 加 `typify = "0.4"`，建 `relay/tests/protocol_schema.rs` 用 `typify::import_json_schema!` 编译 schema 并 round-trip（现成测试代码在本 plan 的 git 历史 `f0d7965d~1`）
- Dart 侧：无成熟 schema→dart 生成器，用 fixture 对拍（31 个 `.orchestration/contracts/fixtures/*.jsonl`），dart CLI 不在本机，模板见下

```dart
// cockpit/tool/fixture_check.dart 骨架：每条 fixture 喂给 app 的消息模型
// 解析失败或字段丢失 → exit 1；CI 里和 node tools/protocol-contract-check.mjs 并排跑
```

## 2. policy 单点（已生效）

- 配置：`~/.pi/remote/sessions/local/policy.json`（或 `REMOTE_PI_POLICY_PATH`）。**进程启动时读一次，改配置要重启 daemon。**
- 规则：首条命中生效；字段缺省或 `"*"` = 任意；缺失/损坏 = 全放行（fail-open）
- 已上线的 v1：deny `broadcast`，其余 allow（观察一周再收紧）
- 审计：`~/.pi/remote/sessions/local/policy-audit.jsonl`，每条含 `{ts, kind, actor, to, decision, reason, body_summary}`；token/password/secret/credential/api_key/authorization/cookie 递归抹除
- 已验证真实生效：落地当天 audit 里已有 `actor:orq to:backend` 的生产条目

```json
{
  "default": "allow",
  "rules": [{ "to": "broadcast", "decision": "deny" }]
}
```

## 3. 签名角色包 / pi-config-sync 迁移（已生效）

- 工具：`scripts/rolepack.mjs`（零依赖）：`keygen / sign / verify / fingerprint / selftest`
- kali 签发密钥：`~/.remote-pi/role-key.pem`（私钥不出本机）；受信公钥：`~/.remote-pi/trusted/role-key.pub.pem`
- `pi-config-sync` 已整包签名（`role.json` v2 + `manifest.json` 33 文件全量 SHA-256 + `signature.json`），fingerprint `069939ebcf333890`
- `merge.mjs` 开头强制验签（内联实现，包拷去无 Remote-pi checkout 的机器也能用）：重算全部文件哈希 + Ed25519 校验，不过即退出；无受信公钥时回退内嵌公钥并打警告（证完整性、不证来源）；`--allow-unsigned` 逃生口
- 实战验证：签名后改 README 再验签，被正确拒绝；重签后 `merge.mjs --dry-run` 输出 `signature verified ok (role clilde-config-sync v2)`
- **改包内任何文件（含 merge.mjs）后必须在 kali 重签**：`node ~/sbox/CLiLde/Remote-pi/scripts/rolepack.mjs sign ~/sbox/CLiLde/pi-config-sync --key ~/.remote-pi/role-key.pem`
- 其他机器接收：`scp kali:~/.remote-pi/role-key.pub.pem ~/.remote-pi/trusted/role-key.pub.pem` 一次性
- 签名保完整性不加密：auth-30/providers-30 含密钥，传输通道照旧

## 4. mesh/verify.ts 换 schema（已生效）

结构校验交给 `MeshHeaderWireSchema`；本文件只留签名数学、`owner_pk` 32 字节检查、camelCase 投影。错误消息带 issue path（`mesh: members[1].remote_epk invalid (...)`），消费方与测试断言不变。注意：`nickname` 在 schema 里是 `.nullish()`——手工校验器原行为是「null 当作缺省」。

## 5. 部署（2026-11-22 已完成）

本机有两份安装副本，都要同步补丁（policy 门禁在**每个 agent 进程内**，不是 broker——改了工作树不等于生效）：

| 副本 | 用途 |
|---|---|
| `~/.pi/agent/npm/node_modules/remote-pi` | pi/claude 会话加载的扩展 + MCP（本会话的 agent_send 就来自这里） |
| `/opt/Devhub/Extensions/pi-packages/node_modules/remote-pi` | supervisord 服务 ExecStart 指向这里 |

已做的同步（两个副本同样处理）：

```bash
# 1) dist 补丁文件（不动 index.js —— 那里有 drain 热修 patch-remote-pi-drain.sh）
cp pi-extension/dist/policy/*       <install>/dist/policy/          # 新目录
cp pi-extension/dist/protocol/*     <install>/dist/protocol/        # types.js 已是 re-export shim
cp pi-extension/dist/mesh/verify.*  <install>/dist/mesh/
cp pi-extension/dist/session/tools.* <install>/dist/session/
cp pi-extension/dist/mcp/mesh_server.* <install>/dist/mcp/
# 2) 协议包本体（shim 的 import 目标）
cp -r pi-extension/packages/protocol <install>/node_modules/@remote-pi/protocol
# 3) 验证
node --input-type=module -e "const {loadPolicy}=await import('<install>/dist/policy/policy.js');console.log(loadPolicy().check('broadcast','x'))"
# 4) systemctl --user restart remote-pi-supervisord.service
```

验证结果：两副本 `check('broadcast')` 均返回 deny；`verify.js` 在裸 node 下可导入（@remote-pi/protocol 解析正常）；服务已重启。

**注意**：已在跑的会话（含本会话）内存里还是旧模块，**新开的 pi/claude 会话才吃到 policy 门禁**。要强制全部生效就重启对应会话。

同步前 diff 确认过安装版与工作树的差异全部来自本次提交（无未知热修会被覆盖）；index.js 未触碰，drain 补丁完好。

## PiBot 移动端/终端借鉴落地（2026-11-22 第二轮：a28927f2 + 8e32cfa3）

对照 pibot.space/cn 的移动端设计，落地三项（用户明确不要「手机直用模型」离线模式）：

- **③ 执行端逐条确认（完成）**：policy v2 新增 `decision: "confirm"` —— 发送挂起，广播
  `extension_ui_request {method:"confirm"}` 给已配对 app，复用 plan/57 既有帧，无 pi-ask 耦合；
  默认拒绝（无 app/拒绝/120s 超时）；agent_request（废弃面）与 Claude MCP 面降级为 deny 并说明原因。
  `cross_pc: true` 规则字段专打 `<pc>:...` 跨 PC 地址
- **④ 数据源开关（完成）**：policy v2 `data_sources: ["images"]` 匹配带图消息体；
  `detectBodySources()` 是后续新数据源的扩展点
- **② LAN 直连探测（探测层完成，直连传输入 plan/15）**：schema `peer_online`/presence 增 `lan_addr`；
  relay hello 接受并存储、peer_online/snapshot 广播、离线即清（陈旧端点比没有更糟）；
  `RelayClient.ConnectOptions.lanAddr` 进 auth hello。**直连 WebSocket 传输本身未做**——设计已定稿：
  LAN 监听器用 mesh 成员公钥做 challenge 认证、直发与 relay 相同的加密 OuterEnvelope（E2E 加密与传输无关，
  injectFromRemote 直接复用）、直发失败回退 relay；工作量约 300 行 TS + 测试

三个新提交：`a28927f2`（policy v2）、`8e32cfa3`（lan_addr 探测层）、本文件。

## 第三轮收尾：确认体验补强（2026-11-22：192d01c2 + 051a0db0）

**确认挂起补发（192d01c2）**：`PolicyConfirmer.pendingFrames()` 存 title/message，`session_sync` 处理时与 pi-ask bridge 的 `pendingRequests()` 并列回放挂起的 `extension_ui_request{method:confirm}`。修复缺口：confirm 弹出时手机不在线则永远看不见，120s 后静默拒绝——现在晚开 app 也能补答（窗口内）。

**confirm_timeout_ms 可配（051a0db0）**：policy.json 增 `"confirm_timeout_ms": 300000`（正整数，parseConfig 拒绝非法值=fail-open 回默认）；`MeshPolicy.confirmTimeoutMs()` 默认 `DEFAULT_CONFIRM_TIMEOUT_MS=120_000`；agent_send 传入 PolicyConfirmer。外出场景可调大窗口。

**部署（2026-11-22 07:24）**：build → 两份安装副本同步（policy/session·tools/transport·relay_client/mcp·mesh_server/mesh·verify/dist·index.js + node_modules/@remote-pi/protocol 全量重装）→ 两份 index.js 重跑 patch-remote-pi-drain.sh（均 PATCHED_OK）→ smoke 验证（deny broadcast ✓ / timeout 120000 ✓ / confirmation.js import ✓）→ 重启。备份 /tmp/rp-dist-backup-20261122-072134.tar.gz。

**重启方法实测**：守护进程由 systemd --user 管理（父 pid 902）但 kill 后不自动 respawn（unit 非 Restart=always）。重启 = `kill <pid>` + `cd /opt/Devhub/Extensions/pi-packages/node_modules/remote-pi && nohup node dist/bin/supervisord.js >> ~/.pi/remote/supervisord.log 2>&1 &`，验证 `~/.pi/remote/supervisor.sock` 时间戳与日志 "[pi-supervisord] up"。

## 过程踩坑（复用价值）

1. zod `frame()` 帮助函数参数必须 `<T extends string>`，否则 `z.literal` 推宽、`Extract<…>` 塌成 `never`
2. vitest `describe` 体重会在测试执行前跑 `rmSync(tmpdir)`——temp 目录生命周期挂 hook
3. 测试不得依赖宿主策略文件：tools.test.ts 已把 `REMOTE_PI_POLICY_PATH` 钉到不存在路径（broadcast 现在被真实 policy 拒绝，曾经红过一次）
4. JSON Schema 校验器：`integer` 是 `number` 的子集，必须显式处理；`required` 别漏
5. 签名后改包内文件 → 验签必拒（这是特性）。重签再交付

## 后续待办

- [x] 两副本 dist 同步 + 公钥分发（mibook/windows190 哈希校验 MATCH，2026-11-22）
- [x] CI dos dois lados (2026-11-23): `.github/workflows/relay-ci.yml` (cargo test --locked, incl. typify gate; CI remove a substituição vendored e resolve do crates.io) + `.github/workflows/pi-extension-ci.yml` (typecheck + vitest) — antes só releases tinham workflow
- [x] relay vendor typify → `tests/protocol_schema.rs`（2026-11-23：build-dep 路线落地——build.rs 用 typify 0.10 codegen 整份 schema 进 OUT_DIR，tests/protocol_schema.rs 把 37 行 fixture 全量对拍 ClientMessage/ServerMessage/RelayControlMessage（registry 驱动自 $defs anyOf const，非硬编码清单）；required 字段生成非 Option 证明门禁有牙齿；顺带修复 0d3c419c 遗留的三处测试编译破损（AppState.started_at、RoomMeta.instance、register 第 4 参、/health JSON 断言）——修复前 `cargo test` 全量编译不过
- [ ] cockpit/app 加 fixture 对拍 dart 测试（dart CLI 本机没有，装 Flutter SDK 后可跑）
- [ ] policy v2：按 audit 一周数据收紧到白名单模式
- [ ] 下次发版把 policy 门禁并入 remote-pi 正式包，替代手工 dist 同步
- [x] plan/15 服务器半边：LanServer + MessageSource + index 接线，见 0c3e1bd2 与 plan/72（客户端半边：app Dart 直连 + PC→PC direct dial 待做）
- [ ] policy v2 的 confirm 在手机端的确认 UI（帧已就位，app 渲染 confirm 即可用）
- [ ] `pi-config-sync/payload` 目录名含敏感文件明文，考虑改名为 `signed-package/`
- [x] mesh/verify.ts 的 `owner_pk` 32 字节检查也可下沉进 schema（`z.string().refine`）
  — **决定不下沉**（2026-11-23）：(1) zod refine 不会进 `gen:schema` 的 JSON
  Schema，TS 运行时会比 relay/app 严格，违背「单一 wire 定义」的对齐契约；
  (2) `decodeEd25519PublicKey` 的报错措辞是刻意模糊的安全设计（错误信息不含
  被拒值），schema issue 会拍平它；(3) members[].remote_epk 走同款「schema 管
  结构、encoding 管字节纪律」模式，只下沉 owner_pk 会造成不对称。维持现状。
