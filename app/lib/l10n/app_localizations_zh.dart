// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get languageLabel => '语言';

  @override
  String get appTitle => 'Remote Pi';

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
  String get addNewPairing => '添加新配对';

  @override
  String get relayUpdated => '中继地址已更新';

  @override
  String relayCurrentHelper(String url) {
    return '当前：$url';
  }

  @override
  String get saveLabel => '保存';

  @override
  String get useDefaultRelay => '恢复默认中继';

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
}
