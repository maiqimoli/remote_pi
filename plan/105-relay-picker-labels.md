# 105 — 中继切换菜单：清楚区分同名 LAN

## 背景

Plan 95 已处理设置快捷区的重复 LAN。Plan 102 之后首页和聊天共用 `app/lib/ui/settings/settings_sheet.dart` 的 `showRelaySwitchSheet`，但该菜单仍按原始历史显示标签；真机曾出现 `NET, LAN, LAN, NETv6`，设置快捷区只有一个 LAN。收到继续做其他本地优化的要求；手机离开局域网，本阶段不依赖真机。

## 预期结构和范围

App 的共用菜单做纯展示整理，不改设置页、页头、种子补齐、当前 URL 解析、存储、连接/回退顺序或切换回调。保持所有已保存的地址可选择。优先复用现有命名或定义，不新增依赖和第二套选择器。

## 步骤与验收

1. 主选项按 `LAN → NET → NETV6`，缺项跳过；`NETv6` 在此菜单显示为 `NETV6`，不改保存名称。已命名 LAN 有多条时，沿用设置页首选规则：标准 LAN 地址仍名为 `LAN` 则用它，否则用历史中第一条 `LAN`。其余地址仍留在后方，余项保持彼此原有顺序；额外的同名 LAN 行以其 URL 为标题，不重复列出同一 URL，也不再显示第二个 `LAN` 标题。保留其他自定义标签及地址提示。
2. 每行仍按自身 URL 确定选中和切换目标。覆盖非主 LAN 已处于活动状态的情况，不能错误地在主 LAN 行打勾，也不能让备用地址变得无法手动选择。
3. 在 App worker 写回归：同名两条、NETV6 大小写、主菜单顺序、没有 LAN/仅自定义 LAN、真正切到备用 URL、同一 URL 不重复连接、打开/取消不改当前地址。复跑 Home/Chat 两个入口及设置/回退相关用例，记录既有诊断和未验证边界。

## DoD

- [x] 两处菜单只有一个 `LAN` 主标题，备用地址仍可见可选，当前项按 URL 正确；首页及中英文聊天入口通过组件测试。
- [x] 6 项聚焦、125 项总回归通过；无设置持久化、种子、回退或连接逻辑改动，静态分析无新增诊断。证据：`.orchestration/results/105-relay-picker-labels.md`、`app/.dart_tool/plan105/`。

## 后续

2026-11-27 16:42 +08，原签名 APK `app/build/app/outputs/flutter-apk/app-debug-relay-menu-failure-update.apk` 覆盖安装到荣耀 PGT-AN20；实际设备 SHA-256 `00ba69f9906650978a9fb8fa00de4b1ec5d93c0665b8b0131aef8125fef97ce6`，`appId`、数据目录与首次安装时间不变，冷启动成功。聊天顶部 LAN 打开菜单，真机从上到下仅一次 LAN / NET / NETV6，第 4 条额外地址只显示 URL；退回后仍为 LAN，未切换线路。首页共用同一菜单实现，未单独在真机点开。NET 在 Wi-Fi 下无数据的原因未验证，也未改路由或 fallback。脱敏设备记录：`/home/moli/.cache/remote-pi-plan105/deploy-30YLrkIP/`。
