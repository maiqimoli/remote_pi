// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get providerRestrictionFailure => '内容受限';

  @override
  String get providerGenericFailure => '回复失败';

  @override
  String get providerFailureNoReason => '未记录具体原因。';

  @override
  String get chatOperationFailure => '聊天中发生错误。';

  @override
  String get draftLocalWriteFailed => '无法在本机保存这条消息，未发送。';

  @override
  String get composerSending => '正在发送…';

  @override
  String get composerUndoSend => '撤销';

  @override
  String get languageLabel => '语言';

  @override
  String get appTitle => 'QH Dev';

  @override
  String get back => '返回';

  @override
  String get continueLabel => '继续';

  @override
  String get chooseRelay => '选择中继';

  @override
  String get chooseRelaySubtitle => '应用与电脑在此相遇。';

  @override
  String get useMyOwnServer => '使用自建服务器';

  @override
  String get useMyOwnServerSubtitle => '自托管，隐私最佳。';

  @override
  String get communityRelay => '社区中继';

  @override
  String get communityRelaySubtitle => '由我们托管，快速上手。';

  @override
  String get relayUrlHint => 'https://my-relay.com';

  @override
  String get connectToDevice => '连接到你的设备';

  @override
  String get runPairOnComputer => '在电脑（Mac、Linux 或 Windows）上打开 Pi 并运行：';

  @override
  String get scanQrPrompt => '扫描屏幕上出现的二维码：';

  @override
  String get pairing => '配对中…';

  @override
  String get paired => '配对成功！';

  @override
  String get scanLater => '稍后扫码';

  @override
  String get tryAgain => '重试';

  @override
  String get offlineHint => '离线…';

  @override
  String get steerHint => '接管当前回复…';

  @override
  String get stopResponse => '停止';

  @override
  String get addCaptionHint => '添加说明…';

  @override
  String get sendMessageHint => '发送消息…';

  @override
  String get thinkingLabel => '思考流';

  @override
  String get askTitle => '需要确认';

  @override
  String get askPleaseConfirm => '请确认。';

  @override
  String get askRequiredBadge => '必答';

  @override
  String get askMultiBadge => '多选';

  @override
  String get askTypeOwn => '自定义输入…';

  @override
  String get askSubmit => '提交';

  @override
  String get askCancel => '取消';

  @override
  String get askNoResponse => '尚未收到 Pi 的响应——重试或取消。';

  @override
  String get noPairingsYet => '还没有配对';

  @override
  String get tapPlusToPair => '点 + 配对新的电脑。';

  @override
  String get recommendedBadge => '推荐';

  @override
  String get scanQr => '扫码配对';

  @override
  String get settingsTitle => '设置';

  @override
  String get closeLabel => '关闭';

  @override
  String get backLabel => '返回';

  @override
  String get sectionDisplay => '显示';

  @override
  String get sectionRelay => '中继';

  @override
  String get sectionPairings => '配对';

  @override
  String get sectionConversation => '会话';

  @override
  String get themeHint => '跟随系统或固定浅色/深色。';

  @override
  String get textSizeHint => '调整应用内文字大小。';

  @override
  String get languageHint => '跟随系统或固定界面语言。';

  @override
  String get addNewPairing => '添加新配对';

  @override
  String get relayUpdated => '中继地址已更新';

  @override
  String get relaySwitchTitle => '切换中继';

  @override
  String get autoRelayFallbackLabel => '中继自动回退';

  @override
  String get autoRelayFallbackSubtitle => '当前中继连不上时，自动尝试其他已保存的中继条目';

  @override
  String get relayDiagnosticsButton => '线路诊断';

  @override
  String get relayDiagnosticsRunning => '正在探测线路…';

  @override
  String get relayDiagnosticsHint => '并行探测每个已保存线路的 /health';

  @override
  String get relayDiagnosticsOk => '可用';

  @override
  String get relayDiagnosticsFail => '不可用';

  @override
  String get relayDiagnosticsTimeout => '超时';

  @override
  String relayCurrentHelper(String url) {
    return '当前：$url';
  }

  @override
  String get saveLabel => '保存';

  @override
  String get useDefaultRelay => '默认';

  @override
  String get themeLabel => '主题';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeLight => '浅色';

  @override
  String get themeDark => '深色';

  @override
  String get textSizeLabel => '字号';

  @override
  String get fontSmall => '小';

  @override
  String get fontDefault => '默认';

  @override
  String get fontLarge => '大';

  @override
  String get fontXL => '特大';

  @override
  String get localeSystem => '跟随系统';

  @override
  String get hideToolCallsLabel => '在会话中隐藏工具调用';

  @override
  String get hideToolCallsSubtitle => '仅显示你的消息和助手的回复。';

  @override
  String get chatDeviceLabel => '消息显示名称';

  @override
  String get chatDeviceLabelHint => '仅更改从此应用发送的消息上显示的名称。';

  @override
  String get chatDeviceLabelDefault => '设备名称（默认）';

  @override
  String get chatDeviceLabelReset => '使用设备名称';

  @override
  String get sendUndoLabel => '发送撤销时间';

  @override
  String get sendUndoHint => '发送后可撤销的时间窗口，0 表示立即发送且不可撤销。';

  @override
  String get sendUndoNone => '无撤销';

  @override
  String sendUndoSecondsValue(int n) {
    return '$n 秒';
  }

  @override
  String get nicknameLabel => '昵称';

  @override
  String get nicknameLocalOnlyHint => '仅保存在本机——电脑端不会收到通知。';

  @override
  String nicknameDefaultHelper(String name) {
    return '默认：$name';
  }

  @override
  String get removeNickname => '清除昵称';

  @override
  String get cancelLabel => '取消';

  @override
  String revokeTitle(String name) {
    return '撤销配对“$name”？';
  }

  @override
  String get revokeSubtitle => '需要重新在电脑端扫码配对才能重连。';

  @override
  String get revokeLabel => '撤销配对';

  @override
  String get onlineLabel => '在线';

  @override
  String get offlineLabel => '离线';

  @override
  String get welcomeTagline => '随时随地掌控你的 Pi 智能体';

  @override
  String get welcomeBody =>
      '将本应用与电脑上运行的 Pi（Mac、Linux 或 Windows）配对，即使出门在外也能和它对话。';

  @override
  String get getStarted => '开始使用';

  @override
  String get pairTitle => '配对设备';

  @override
  String pairConnectingTo(String name) {
    return '正在连接 $name…';
  }

  @override
  String get pairScanHint => '将摄像头对准电脑终端显示的二维码';

  @override
  String get pairPasteInstead => '无法扫码？改为粘贴配对码';

  @override
  String get retryLabel => '重试';

  @override
  String get pasteTitle => '粘贴配对码';

  @override
  String get pasteHint => '无法扫码？把电脑终端输出的整段文本粘贴到下方，它以 remotepi://pair?… 开头。';

  @override
  String get pasteFromClipboard => '从剪贴板粘贴';

  @override
  String get pairButton => '配对';

  @override
  String get nameThisDevice => '给这台电脑起个名字';

  @override
  String get nicknamePickHint => '起个容易辨认的名字，之后可以在首页随时修改。';

  @override
  String get skipLabel => '跳过';

  @override
  String get relayMissing => '输入 URL，或清空以使用默认中继。';

  @override
  String get relayInvalidScheme =>
      '请使用 http:// 或 https://（不必写 ws:// 或 wss://，应用会自动转换）。';

  @override
  String get relayInvalidGeneric => '请输入以 https:// 开头的有效 URL（本地中继可用 http://）。';

  @override
  String get editNickname => '编辑昵称';

  @override
  String get updateAvailable => '有可用更新';

  @override
  String get dismissLabel => '知道了';

  @override
  String get syncTitle => '需要同步';

  @override
  String get syncWhyIcloud =>
      'QH Dev 将 Ed25519 主密钥保存在 iCloud 钥匙串中，换新 iPhone 或配对 iPad 时无需重新扫码。';

  @override
  String get syncWhyBlockstore =>
      'QH Dev 将 Ed25519 主密钥保存在 Google Block Store 中，通过 Google 备份即可在新设备上恢复，已配对的设备不会丢失。';

  @override
  String get syncEnableSteps => '请在此设备上完成以下设置：';

  @override
  String get syncCheckAgain => '再次检查';

  @override
  String get syncStepScreenLock => '设置屏幕锁';

  @override
  String get syncStepScreenLockPath => '设置 › 安全 › 屏幕锁定';

  @override
  String get syncStepScreenLockNote => 'PIN、图案或生物识别——Block Store 必需。';

  @override
  String get syncStepGoogleBackup => '开启 Google 备份';

  @override
  String get syncStepGoogleBackupPath => '设置 › 系统 › 备份\n（三星：设置 › 账户和备份 › 备份数据）';

  @override
  String get syncStepGoogleAccount => '登录 Google 账号';

  @override
  String get syncStepGoogleAccountPath => '设置 › 密码和账户 › 添加账户 › Google';

  @override
  String get syncStepIcloud => '登录 iCloud';

  @override
  String get syncStepIcloudPath => '设置 › [你的名字]';

  @override
  String get syncStepIcloudNote => '如果顶部显示“登录你的 iPhone”，点按它。';

  @override
  String get syncStepKeychain => '开启 iCloud 钥匙串';

  @override
  String get syncStepKeychainPath => '设置 › [你的名字] › iCloud › 密码与钥匙串';

  @override
  String get syncStepKeychainNote => '打开“在此 iPhone 上同步”。';

  @override
  String get settingsTooltip => '设置';

  @override
  String get statusConnected => '已连接';

  @override
  String get statusAwaitingPairing => '等待配对';

  @override
  String get statusOffline => '离线';

  @override
  String get renameSession => '重命名会话';

  @override
  String get openInCockpit => '在 Cockpit 中打开';

  @override
  String get openInCockpitMissing => '此设备未安装 Cockpit。';

  @override
  String openInCockpitNoWorkspace(Object cwd) {
    return 'Cockpit 里还没有 $cwd 的工作区，请先在那边打开一次。';
  }

  @override
  String get deleteSessionLocal => '删除会话（仅本机）';

  @override
  String get deleteUnavailableHint => '仅当房间离线时可用';

  @override
  String get deleteSessionTitle => '删除会话？';

  @override
  String get deleteSessionBody => '仅从本机移除。若该会话在 Pi 端重新上线，会再次出现在列表中。';

  @override
  String get deleteLabel => '删除';

  @override
  String get filterAll => '全部';

  @override
  String get filterArchived => '归档';

  @override
  String get saveImage => '保存到相册';

  @override
  String get savedToGallery => '已保存到相册（Pictures/RemotePi）';

  @override
  String get saveFailed => '保存失败';

  @override
  String get expandLongMessage => '展开全文';

  @override
  String get forwardAction => '转发';

  @override
  String get forwardPickSession => '转发到…';

  @override
  String get forwardNoTargets => '没有其他可转发的会话';

  @override
  String get multiForwardAction => '多选转发';

  @override
  String multiForwardSelected(Object n) {
    return '已选 $n 条';
  }

  @override
  String get roleReadonly => '只读';

  @override
  String get roleChat => '可发消息';

  @override
  String get roleTools => '可审批';

  @override
  String get roleFull => '完全权限';

  @override
  String get policyQuickTitle => '审批策略';

  @override
  String get policyUnknown => '未知（Pi 离线或版本过旧）';

  @override
  String get atPickSession => '@ 会话（切换）';

  @override
  String get atPickFile => '@ 文件（插入路径）';

  @override
  String get filePickerTitle => '工作区';

  @override
  String get filePickerUp => '上一级';

  @override
  String get filePickerEmpty => '目录为空';

  @override
  String get filePickerFailed => '列目录失败——Pi 可达吗？';

  @override
  String atFileInserted(Object path) {
    return '已插入 @$path';
  }

  @override
  String get toolConfirmToggle => '工具执行前确认';

  @override
  String get toolConfirmSubtitle => '该设备发起的对话在每次工具执行前先征求你的确认';

  @override
  String get sectionSecurity => '安全';

  @override
  String get rotateKeyTitle => '轮换 Owner 密钥';

  @override
  String get rotateKeyConfirm => '立即轮换';

  @override
  String get rotateKeySubtitle => '生成新身份，所有配对需要重新扫码';

  @override
  String get rotateKeyBody => '将生成全新的 Owner 身份。所有已配对设备都会失效，需要扫描新二维码重新配对。确定继续？';

  @override
  String forwardPrefilled(Object title) {
    return '已转发到「$title」，检查后发送';
  }

  @override
  String get emptyArchivedTitle => '没有归档会话';

  @override
  String get emptyArchivedBody => '归档的会话会收在这里。长按会话选择「归档」即可移出工作标签页。';

  @override
  String get archiveAction => '归档';

  @override
  String get unarchiveAction => '取消归档';

  @override
  String get filterOnline => '在线';

  @override
  String get filterOffline => '离线';

  @override
  String get emptyOnlineTitle => '暂无在线会话';

  @override
  String get emptyOnlineBody => '配对的 Pi 活跃时，实时会话会显示在这里。';

  @override
  String get emptyOfflineTitle => '暂无离线会话';

  @override
  String get emptyOfflineBody => '之前见过、当前不活跃的会话会显示在这里。';

  @override
  String get emptyAllTitle => '这里还是空的…';

  @override
  String get emptyAllBody => '配对的 Pi 打开会话后会显示在这里。';

  @override
  String lastPaired(String time) {
    return '上次配对：$time';
  }

  @override
  String get justNow => '刚刚';

  @override
  String minutesAgo(num count) {
    return '$count 分钟前';
  }

  @override
  String hoursAgo(num count) {
    return '$count 小时前';
  }

  @override
  String daysAgo(num count) {
    return '$count 天前';
  }

  @override
  String get backTooltip => '返回';

  @override
  String get statusWorking => '运行中…';

  @override
  String get statusReconnecting => '重连中…';

  @override
  String get statusOnline => '在线';

  @override
  String get statusOfflinePill => '离线';

  @override
  String get sessionInfoTitle => '会话信息';

  @override
  String get historyTruncatedTitle => '历史已截断';

  @override
  String get chatJumpToLatest => '回到最新';

  @override
  String get historyTruncatedBody => '仅加载最近的事件，更早的消息请在电脑端查看。';

  @override
  String get infoName => '名称';

  @override
  String get infoPath => '路径';

  @override
  String get infoOwner => '所有者';

  @override
  String get infoModel => '模型';

  @override
  String get infoRoom => '房间';

  @override
  String get infoPaired => '配对时间';

  @override
  String get attachCamera => '相机';

  @override
  String get attachPhotos => '照片图库';

  @override
  String get toolRunning => '运行中';

  @override
  String get toolDone => '完成';

  @override
  String get toolFailed => '失败';

  @override
  String get toolDenied => '已拒绝';

  @override
  String get toolExpired => '已过期';

  @override
  String get quickActionsTitle => '快捷操作';

  @override
  String get qaCompactContext => '压缩上下文';

  @override
  String get qaCompactSubtitle => '总结旧轮次以释放空间。';

  @override
  String get qaNewSession => '新会话';

  @override
  String get qaNewSessionSubtitle => '清空 Pi 端的会话记录。';

  @override
  String get tileRunModeSupervised => '托管';

  @override
  String get tileRunModeHeadless => '后端';

  @override
  String get tileRunModeTui => '终端';

  @override
  String get qaRestartDaemon => '重启 daemon';

  @override
  String get qaRestartDaemonSubtitle => '从磁盘重新加载扩展、配置与账号注册。';

  @override
  String get qaRestartConfirmTitle => '重启这个 daemon？';

  @override
  String get qaRestartConfirmBody => 'Pi 进程将重启以重新加载磁盘状态。正在运行的任务会被打断，连接会断开几秒。';

  @override
  String get qaRestartConfirmAction => '重启';

  @override
  String get qaRestarting => 'daemon 重启中——正在重连…';

  @override
  String get qaConfirmTitle => '开始新会话？';

  @override
  String get qaConfirmBody => '这会清空 Pi 端的对话历史，当前线程无法继续。';

  @override
  String get qaStartNew => '开始';

  @override
  String get modelsLastKnown => '上次已知的模型列表';

  @override
  String get modelsLoadFailed => '模型加载失败';

  @override
  String get qaResendFailed => '重发失败消息';

  @override
  String get chooseModel => '选择模型';

  @override
  String get noModels => '暂无可用模型';

  @override
  String get slideToCancel => '滑动取消';

  @override
  String get releaseToCancel => '松手取消';

  @override
  String get selectSession => '选择会话';

  @override
  String get selectSessionHint => '在左侧选择一个会话以打开聊天。';

  @override
  String get pairErrTimeout => '连接超时——请确认电脑端 /remote-pi 正在运行';

  @override
  String get pairErrTokenExpired => '二维码已过期——请在电脑端重新生成';

  @override
  String get pairErrTokenConsumed => '二维码已被使用——请重新生成';

  @override
  String get pairErrTokenUnknown => '无法识别——请重新运行 /remote-pi pair';

  @override
  String get unrecognizedCode => '无法识别的代码';

  @override
  String get attachmentCardTitle => '图片附件';

  @override
  String get attachmentLoading => '正在加载图片…';

  @override
  String get attachmentLoadFailed => '图片加载失败';

  @override
  String get chatImageLabel => '图片';

  @override
  String get pairErrRelayMismatch => '二维码指向的中继与当前配置不同——请在设置中修改，或在电脑端重新生成二维码。';

  @override
  String quotaLabel(String value, String window) {
    return '剩$value$window';
  }

  @override
  String quotaValuePrompts(String value) {
    return '$value次';
  }

  @override
  String get quotaWindowMonth => '/月';

  @override
  String get quotaWindowDay => '/日';

  @override
  String get quotaWindow5h => '/5h';

  @override
  String get quotaWindowPlan => ' 套餐';

  @override
  String quotaTrendSpanDays(String count) {
    return '$count天';
  }

  @override
  String quotaTrendSpanHours(String count) {
    return '$count小时';
  }

  @override
  String quotaTrendSpanSeconds(String count) {
    return '$count秒';
  }

  @override
  String get msgNotSent => '未发送';

  @override
  String get msgDeliveryUnconfirmed => '送达未确认，Pi 可能已收到。';

  @override
  String get msgCopyText => '复制文字';

  @override
  String get msgCopied => '已复制';

  @override
  String get msgDelete => '删除';

  @override
  String get msgDeleteConfirm => '从聊天中删除这条消息？只删除本机气泡，Pi 侧可能仍保留。';

  @override
  String get msgDeviceAndroid => 'Android';

  @override
  String get msgDeviceIos => 'iPhone';

  @override
  String get msgDeviceGeneric => '手机';

  @override
  String get taskProgressTask => '后台任务';

  @override
  String get taskProgressDismiss => '隐藏后台任务';

  @override
  String get taskProgressClearAction => '从本机清理后台任务';

  @override
  String get taskProgressSwipeHide => '隐藏';

  @override
  String get taskProgressSwipeClear => '清理';

  @override
  String get taskProgressUndoClear => '撤销清理';

  @override
  String taskProgressUndoClearNumber(int number) {
    return '撤销清理 $number';
  }

  @override
  String get taskClearUndoLabel => '任务清理撤销时间';

  @override
  String get taskClearUndoHint => '清理本机任务后可撤销的时间，0 表示不可撤销。';

  @override
  String taskProgressShowHidden(int count) {
    return '显示 $count 条已隐藏的后台任务';
  }

  @override
  String taskProgressHideHidden(int count) {
    return '收起 $count 条已隐藏的后台任务';
  }

  @override
  String get taskProgressMinimizeActive => '最小化进行中的任务';

  @override
  String get taskProgressShowActive => '显示进行中的任务';

  @override
  String taskProgressActiveSummary(int count) {
    return '后台任务 · $count 项进行中';
  }

  @override
  String taskProgressActiveDisconnected(int count) {
    return '后台任务 · $count 项（已断开连接）';
  }

  @override
  String get taskProgressQueued => '排队中';

  @override
  String get taskProgressRunning => '运行中';

  @override
  String get taskProgressComplete => '已完成';

  @override
  String get taskProgressFailed => '任务失败';

  @override
  String get taskProgressPaused => '已暂停';

  @override
  String get taskProgressStopped => '已停止';

  @override
  String get taskProgressRejected => '已拒绝';

  @override
  String get taskProgressUnknown => '状态未知';

  @override
  String get taskProgressDisconnected => '已断开连接';

  @override
  String taskProgressLastKnown(String status) {
    return '最后已知状态：$status';
  }

  @override
  String taskProgressStage(int number, String status) {
    return '阶段 $number：$status';
  }

  @override
  String get searchSessionsHint => '搜索会话';

  @override
  String get pinSession => '置顶';

  @override
  String get unpinSession => '取消置顶';

  @override
  String get msgRetry => '重试';

  @override
  String get notifNewReplyTitle => '新回复';

  @override
  String notifNewReplyBody(String room) {
    return '$room 有新回复';
  }
}
