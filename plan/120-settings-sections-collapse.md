# Plan 120 — 设置页分段折叠展开（中继/显示/会话/配对）

## Contexto

- 用户（m00507）提议：设置页各段增加折叠展开，进一步压纵向空间、组织页面。
- 现状（Plan 119 后）：四段平铺，一屏刚好放下；中继段最高、设置后最少改动。
- 方案：段头变可点行（保留原样式 + 右侧 chevronUp/Down），点击切换折叠，AnimatedSize 200ms 动画；折叠集合持久化到 Preferences（key `prefs.collapsed_sections`，逗号连接 id 集合），默认全展开。

## Passos

1. `preferences.dart`：`_kCollapsedSectionsKey` + `Set<String> _collapsedSections` + `isSectionCollapsed(id)` + `setSectionCollapsed(id, collapsed)`（写 join(',')）+ load() 水合（手工集合比较，不引 collection 包）。
2. `settings_page.dart`：新增 `_CollapsibleSection`（无状态，watch prefs；InkWell 段头行 + chevron + AnimatedSize 折叠体）；三段组件移除内置 _SectionHeader；build() 中四段（含配对）用 _CollapsibleSection 包裹，id=relay/display/conversation/pairings；删除孤儿 _SectionHeader 类。
3. 测试：新用例——点 RELAY 段头→URL 字段消失→再点恢复→重载 prefs 断言 isSectionCollapsed('relay')；既有几何断言按段头行高变化校准。
4. 构建两包 `remote-pi-settings-collapse-arm64-{debug,release}.apk`（debug 2019 / release 19，证书 212bcffc…），记录 SHA-256。
5. 真机验证：安装 debug，dump 四段头 + 折叠交互 + 截图。

## DoD

- [x] 四段头可点折叠/展开，chevron 状态正确，动画顺滑
- [x] 折叠状态跨启动持久（prefs.collapsed_sections）
- [x] 测试全绿 + analyze 无新增告警
- [x] 两个 APK 构建并校验（SHA-256 落盘）
- [x] Honor 真机安装验证 + dump/截图证据

## Verificação (2026-11-29 09:45–10:12 +08)

- 测试：聚焦 **21/21**（新增 Plan/120 折叠用例：点 RELAY 段头→'Use default Relay' 消失→重载 prefs 断言已折叠→再点恢复→断言 false）；**全量 739/739** 全绿；analyze 0 warning / 0 error。
- APK：debug `remote-pi-settings-collapse-arm64-debug.apk` SHA-256 `3b189899e00ba1b7b7ee95295dcc0c4158dfe0358d70f348887138100fdd2894`（versionCode 2019，已装机）；release `remote-pi-settings-collapse-arm64-release.apk`（versionCode 19，--target-platform android-arm64）见下方记录。
- 真机（PGT-AN20）：安装弹窗确认后 Success；折叠状态跨 force-stop 重启持久（dump：重启后中继体缺失）；最终恢复全展开默认态。
- 教训：adb 无线装机首次会弹系统确认框（INSTALL_FAILED_ABORTED: User rejected permissions = 被拒/超时），重试需机主守着点允许；uiautomator dump 为单行 XML，段头节点 content-desc 在 InkWell 合并节点上，bounds 提取函数内 $1 必须用双引号展开（单引号内不展开导致三轮空转）。
- release 终验：`96abd5d695d94c3ab5ace46efc8c5b2b0b3471d89c6b013cc4d91644775bff87` versionCode 19 / 证书 212bcffc… 一致。
- 截图：.orchestration/results/p120-honor-collapse.png