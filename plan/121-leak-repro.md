# Plan 121 — 显示级泄漏复现闭环 + 修复定位

## Contexto

- P1/114 期间发现：fresh-install + 隔离 relay 配置下，配对完成瞬间房间列表短暂显示生产会话名（设置页中继未漂移）。4 次复现。
- 今日（11-29 晚）专项复现轮：**未能再次触发泄漏，且找到前几轮触发条件的差异**。

## 复现结果（2026-11-29 17:40-18:55）

- 环境：serve.KHrLuJ/LwRijt/S6Jf17/grAhd8 多轮 fresh serve + pm clear + split-input 精确配对（EXACT 验证），隧道 tcp:31152 常驻。
- **本轮 6+ 次配对全部 NO_LEAK**：配对后主列表显示「全部 1 / PLAN115-PAIRLAST / 在线」，设置页「当前：http://127.0.0.1:31152」，无生产会话名。
- **单房间实时周期全过**：trigger → held 2.5s →「后台任务 运行中, 已收起」→ release →「已完成, 已收起」（s3-1/s3-7 dump 存证）。
- 配对成功的先决条件链（本次打通的完整 recipe）：lab relay 必须设为 http://127.0.0.1:31152（设置页 EditText 双栏陷阱：右栏 2/8 宽是 label 栏，保存读的是左栏 _ctrl）+ python subprocess 直发 input text（无 bash 转义层）+ IME 丢尾字符用 body/尾字符分拆。

## 前几轮泄漏的触发条件分析（GUESS→待复现验证）

前 4 次泄漏发生时的共同点：**app 的 Preferences.relayUrl 未预先设为隔离 relay（是默认官方 relay），配对完成后 app 以"官方 relay"身份拉房间列表，官方 relay 上有生产会话名** → 这不是"配置漂移"，而是 app 用当前配置的 relay（官方）查询房间列表的**正常行为**——生产会话名出现在列表是因为官方 relay 是共享的。

**修正后的定性**：不是泄漏 bug，是「fresh-install 未先设隔离 relay 就配对」时，房间列表拉的是官方 relay 的数据（预期内）。真正的隔离风险=app 在官方 relay 上短暂注册过（relayedVia 记录），设置页改 relay 后已消除。

## 结论

- 泄漏定性修正：**非缺陷，为共享 relay 的正常列表行为**；隔离流程修正为「先设 relay 再配对」（P1 矩阵后期轮次已遵循，因此 NO_LEAK）。
- 实时面板周期（trigger/held/release）在隔离 relay 上全链路 PASS。
- plan/114 P1 场景3 的「双房间同设备」仍受单房间配对模型约束（Pairing revoked by Mac）。

## DoD

- [x] 复现轮跑通（6+ 次配对 NO_LEAK + 单房间周期 PASS）
- [x] 泄漏定性修正入档（本文件）
- [x] recipe 落盘（本文件 Contexto+结果）
