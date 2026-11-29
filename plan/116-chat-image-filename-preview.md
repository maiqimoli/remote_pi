# Plan 116 — 图片文件名与点按预览

## 背景与范围

聊天记录的内联图片会推开大量文字；用户确认保留发送前缩略图，发出后改成可点按的文件名，点开才显示大图。只调整图片展示和必要的文件名元数据；发送撤销计时、配文、图片内容和模型输入照旧。

## 预期结构与数据边界

- 草稿继续显示现有缩略图与移除按钮，不由预览修改草稿。相册文件名取选择器返回的名字；只保留安全的 basename，不展示路径。没有可信名称（包括某些相机/远端/历史图片）时用本地化「图片」，不根据扩展名或缓存名捏造。
- 图片消息的数据模型允许缺省的文件名。将本机新发的名字保存在既有消息记录上，使用既有消息 ID 关联和合并，确保送达回执、重进或重连不清掉已知名字。除非现有协议存在可兼容的真实元数据通路，否则本次不为跨手机同步增加协议或单独数据库；从旧端收到的无名图片正常回退。
- 图片气泡只显示图标、可点按文件名和原配文；文件名长时省略但仍可读屏，失败状态仍可识别。点开用现有 Flutter 路由/对话框、`BoxFit.contain` 和 `InteractiveViewer`；关闭/系统返回回到原聊天位置。无效图片显示错误占位，不影响聊天。

## 实施和验收

1. App：确定 picker → 草稿 → 消息 → 本地记录（含镜像回声）路径；对可选字段执行缺省兼容。验收：新发真实名称在送达并重开后保留；旧记录仍可加载，只有 basename。
2. App：发送后用紧凑行代替内联缩略图，配文独立显示；实现按需解码的大图预览和缩放。验收：文件名/通用回退均能打开，关闭还原滚动，长名和坏图行为可预期。
3. 执行定向及聊天/本地持久化回归，覆盖现有 3 秒撤销、图片和配文保留；再从 App 子项目构建 Android arm64 APK、确认签名和身份，不打断用户当前真机操作。

## Definition of Done

- [x] 有名/无名消息、配文、预览打开关闭和损坏数据通过测试
- [x] 新文件名经过已有发送回执和落库仍保留，旧记录兼容；不把名称发给模型
- [x] 发送撤销回归通过；APK 完成、签名核对；手机应用状态如实报告

## 下一步

单独完成真机图片撤销、预览和 Plan 115 正式新任务进度的补测；不将这些未跑的真机项记作已通过。

## 重启后的续做记录（2026-11-28 21:02 +08）

- 宿主 20:47 重启后，图片实现与测试修改仍在 `app/`；上一构建 worker `23d4d511-5ca1-4c55-a6b8-775a292951f2` 无法恢复，新 APK 尚未落盘。Cockpit 无应用 socket、cmux 不在 PATH，已用原先的 App 专用 worker 续跑（当前任务 `2ef97515-fd0f-43ef-b2c9-c9bb7faeac6a`）。继续前先查任务结果与产物，勿重复启动构建。
- 预期产物 `app/build/app/outputs/flutter-apk/remote-pi-image-preview-arm64-debug.apk`；SDK `/home/moli/sbox/flutter/bin/flutter`。需收取定向测试结果、APK SHA-256，并对比上一版 `remote-pi-send-undo-arm64-debug.apk` 签名。
- 荣耀已用原无线 ADB 地址重连；正式 App `work.jacobmoura.remotepi` 在前台（1.2.11 / 2019，20:02:40 更新）。本次只读检查，未改手机、配对或 Relay，真机三项仍待补测。

## App 侧验收结果（2026-11-28）

- 12 个定向测试套件共 210 项通过。预览和坏图：`app/test/ui/chat/image_bubble_test.dart:50`；回执、历史重放和 Hive 重开：`app/test/data/sync/sync_service_test.dart:1236`；旧记录兼容：`app/test/data/local/records_test.dart:15`；发送撤销及图片草稿恢复：`app/test/ui/chat/input_bar_test.dart:39`、`app/test/ui/chat/chat_page_appbar_test.dart:554`。
- `app/build/app/outputs/flutter-apk/remote-pi-image-preview-arm64-debug.apk` 已生成，SHA-256 `e14a16d2d7a1c84d891643c843b038b8c2e73983daa76b36314a8f4f7a6f73da`。独立核对包名 `work.jacobmoura.remotepi`、版本 `1.2.11`（2019）、仅 `arm64-v8a`、APK v2 签名有效，与上一版 Debug 证书一致。
- App 侧验收时仅交付 APK，尚未安装。见下方独立安装记录。

## 荣耀原位安装（2026-11-28 21:19:50 +08）

- 用户授权后对 `work.jacobmoura.remotepi` 执行 `adb install -r --no-streaming`，返回 `Success`。设备上 `base.apk` SHA-256 与本次制品一致；App 冷启动成功并到达前台。
- 未卸载或清数据。凭据加密数据目录 inode `2690810` 和首次安装时间 `2026-11-12 18:19:08` 均未变化。上一版 `app/build/app/outputs/flutter-apk/remote-pi-send-undo-arm64-debug.apk` 保留，安装前已核对其 SHA-256 与手机原 `base.apk` 一致。
- 本轮仅验收安装和启动；真机图片预览、图片撤销及 Plan 115 正式房间新任务进度仍未验证。

## 第二台 Android：Release 更新

- 用户已授权原位更新 `192.168.31.111:41849`。ADB 已确认设备型号 `PGP110`、arm64、API 35，已装 `work.jacobmoura.remotepi` Release `1.2.11`（19），首次安装 `2026-11-16 20:46:58`。不能用 `run-as` 读取其私有目录：`run-as: package not debuggable: work.jacobmoura.remotepi`。
- 回滚基线 `app/build/app/outputs/flutter-apk/app-release.apk` 与设备原 `base.apk` 的 SHA-256 完全一致：`90dd8886eeb0b118fc4db4443606ca4c93623d5254737b21a8a1559530e3ed02`，证书 `212bcffc00029839a07b37091b56212cbb4a144d54e494b5d7a493a58535cbe5`。
- 构建任务 `8cfa9cda-99d0-49ff-b030-1d32e2bc0df6` 交付 `app/build/app/outputs/flutter-apk/remote-pi-image-preview-arm64-release.apk`（非 debuggable、arm64、`1.2.11` / 19；v2 验签通过，证书同上）。独立复核后于 `2026-11-28 21:37:13 +08` 用 `adb install -r --no-streaming` 原位升级，返回 `Success`。设备 APK SHA-256 与新制品一致：`e0efb6a8ffcf6fb307337767a6c2e8fcef3d1621bfe9a211a8b4c2003ae35ade`；首次安装时间不变，未卸载或清数据。
- App 进程已启动，但界面处于 Android `GrantPermissionsActivity`，手机随后进入 Dozing。未代用户授予权限，主界面与图片真机链路未验收。回滚副本：`app/build/rollback/remote-pi-pre-plan116-release-rollback.apk`（与升级前设备 APK 哈希一致）。
