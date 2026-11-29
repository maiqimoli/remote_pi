# Plan 119 — 设置页分组重排（B）+ 主题/字号/语言弹层化（C）

## Contexto

- Plan 118 交付后，用户（m00142）确认执行此前被搁置的两个方向：**B 分组重排** + **C 主题/字号/语言弹层化**，叠加实施。
- 现状 `app/lib/ui/settings/settings_page.dart`（785 行）：
  - `build()` :24-83 ListView 顺序：`_RelaySection` → `_DisplaySection` → 配对段
  - `_DisplaySection` :410-683 混合了外观（主题 SegmentedButton :435、字号 :473、语言 :509）与会话行为（hideToolCalls 开关 :531、消息显示名称行 :548、发送撤销时间行 :585）
  - 既有弹层模式：`lib/ui/settings/widgets/send_undo_sheet.dart` `showSendUndoSheet`
- 红线：持久化与切换语义零改动（仅呈现层）；Plan 116/117/118 交付的两行行式不动；中继段、配对段内容不动。

## Passos

1. **B 分组重排**：`_DisplaySection` 拆两段——「显示」只留主题/字号/语言三行；新增「会话」段装 隐藏工具调用 / 消息显示名称 / 发送撤销时间。页内顺序：中继 → 显示 → 会话 → 配对。
2. **C 弹层化**：三个 SegmentedButton 块改为 Plan 118 行样式（trailing 当前值 + chevron，subtitle 单行 hint），点击弹底部单选弹层（复用 send_undo_sheet 视觉模式），当前项打勾，选中即生效并关闭。
3. l10n 同步新增/清理 key（zh + en），段标题新 key；被替换块级 label 确认无他处引用后再删。
4. 测试：`settings_page_test.dart` 增/改用例（三行 trailing 值、弹层打开与选择、段顺序）；聚焦测试全绿 + analyze 无新增 warning/error。
5. 重建两包：`remote-pi-settings-groups-arm64-debug.apk` / `...-release.apk`，记录 SHA-256；版本/证书校验同 117/118（debug 2019 / release 19，证书 212bcffc…）。
6. 真机验证：adb 安装 debug 包，uiautomator dump 断言新分组顺序与三行 trailing 值，截图留证。

## Passos 追加（2026-11-29 09:27，用户真机过目后要求）

7. **紧凑化**：设置页 5 个行控件（中继开关、_optionRow、隐藏工具调用开关、设备名、撤销）加 `visualDensity: vertical -2` + `minVerticalPadding: 12`；`_SectionHeader` padding 12/4→8/2；段尾 SizedBox 8→4；两个弹层的 RadioListTile 加 `dense: true` + density。几何断言同步：段头距 AppBar 16→12、字段距段头 6→4。

## DoD

- [x] 设置页顺序 中继→显示→会话→配对；「显示」段只有主题/字号/语言三行
- [x] 主题/字号/语言为行 + 底部弹层单选，trailing 即当前值
- [x] 测试全绿 + analyze 无新增告警
- [x] 两个 APK 构建并校验（SHA-256 落盘）
- [x] Honor 真机安装验证 + dump/截图证据
- [x] 紧凑化追加（用户 09:27）：行高/间距压缩
- [x] 激进压缩（用户 09:36「继续压（更激进」）：density -4 / minVerticalPadding 4 / 段头 6/0 / ListView 纵向 0 / 去段尾 SizedBox / 弹层头 12 / 弹层尾 4

## Verificação (2026-11-29 08:55–09:35 +08)

- 结构：真机 dump 确认 中继→显示（仅主题/字号/语言三行，SegmentedButton 已移除）→会话（隐藏工具调用/设备名 Magic/撤销 无撤销）→配对；段序断言在 20/20 聚焦测试内。
- 弹层：真机点主题行→RadioListTile 跟随系统(checked)/浅色/深色→点深色即时生效且自动关闭→还原跟随系统。单测覆盖选择落库（dark/large/en）。
- 全量 738 用例 1 个失败（home_viewmodel_test presence filter，all 2/1/1→0/0/0），单文件复跑 11/11 全过 → 判定时型 flake，与本次改动无关；聚焦 20/20、analyze 0 warning/0 error（84 info 全既有）。
- APK（build/app/outputs/flutter-apk/）：
  - `remote-pi-settings-groups-arm64-debug.apk` 紧凑化重建后 SHA-256 `83de287818564913037a6ae5b38449d08fb817b8d6f9c87a628181c8429ccbd9`，versionCode 2019 / 1.2.11。
  - `remote-pi-settings-groups-arm64-release.apk` 按 `--target-platform android-arm64` 重建（53.4MB），SHA-256 `7842a1a6c6a1287b898103b1f3ca4f014d0f40081fd971b66fbb8cf41f4f8056`，versionCode 19 / 1.2.11；两包证书 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`。
  - 坑：首轮 release fat 包 105MB 且 per-abi 产物陈旧（sha 与 118 相同、versionCode 2019）——per-abi 需显式 target-platform/split 才刷新；已按 117/118 量级重建并核过版本码。
- 真机（PGT-AN20 @192.168.31.237:40313）：三轮 adb install -r 均 Success；行高 252→224（-2 轮）→**196px（-4 终版）**，设置页含配对段一屏放下；几何断言同步 6/2。
- 终版 APK：debug `ab86563f36b41632666d734a7f4e1023a256843680ec9cb18ef0232804cff8db`（versionCode 2019，已装机）；release `82d9f894524d95e480784446ff8853079decacb4ec15afcd141fd3d1d7629159` 53396038 B（versionCode 19，-4 终版重建）。
- 上游结论（同日）：origin/main 是 2026-11-11 重根的 60 提交 cockpit 线，与 clawedu 无共同祖先，方向分叉（上游 cockpit / 本地 remote-pi），不合流；保护点=快照 81fff7f9 + 分支 pre-merge-20261129。详见记忆 remote-pi-upstream-split。
- 截图：.orchestration/results/p119-honor-before-compact.png（紧凑前）、p119-honor-after-compact.png（紧凑后）、p119-honor-after-restore.png（主题还原后）。