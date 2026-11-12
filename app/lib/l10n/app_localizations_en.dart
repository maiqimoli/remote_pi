// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get languageLabel => 'Language';

  @override
  String get appTitle => 'Remote Pi';

  @override
  String get back => 'Back';

  @override
  String get continueLabel => 'Continue';

  @override
  String get chooseRelay => 'Choose a relay';

  @override
  String get chooseRelaySubtitle => 'Where the app and your PC meet.';

  @override
  String get useMyOwnServer => 'Use my own server';

  @override
  String get useMyOwnServerSubtitle => 'Self-hosted. Best privacy.';

  @override
  String get communityRelay => 'Community relay';

  @override
  String get communityRelaySubtitle => 'Hosted by us. Quick to start.';

  @override
  String get relayUrlHint => 'https://my-relay.com';

  @override
  String get connectToDevice => 'Connect to your device';

  @override
  String get runPairOnComputer =>
      'On your computer (Mac, Linux, or Windows), open Pi and run:';

  @override
  String get scanQrPrompt => 'Scan the QR code that appears:';

  @override
  String get pairing => 'Pairing…';

  @override
  String get paired => 'Paired!';

  @override
  String get scanLater => 'Scan later';

  @override
  String get tryAgain => 'Try again';

  @override
  String get offlineHint => 'Offline…';

  @override
  String get steerHint => 'Steer current response…';

  @override
  String get addCaptionHint => 'Add a caption…';

  @override
  String get sendMessageHint => 'Send a message…';

  @override
  String get thinkingLabel => 'Thinking';

  @override
  String get askTitle => 'Clarification needed';

  @override
  String get askPleaseConfirm => 'Please confirm.';

  @override
  String get askRequiredBadge => 'required';

  @override
  String get askMultiBadge => 'multi';

  @override
  String get askTypeOwn => 'Type your own…';

  @override
  String get askSubmit => 'Submit';

  @override
  String get askCancel => 'Cancel';

  @override
  String get askNoResponse => 'No response from Pi yet — retry or cancel.';

  @override
  String get noPairingsYet => 'No pairings yet';

  @override
  String get tapPlusToPair => 'Tap + to pair a new Mac.';

  @override
  String get recommendedBadge => 'recommended';

  @override
  String get scanQr => 'Scan QR';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get closeLabel => 'Close';

  @override
  String get backLabel => 'Back';

  @override
  String get sectionDisplay => 'Display';

  @override
  String get sectionRelay => 'Relay';

  @override
  String get sectionPairings => 'Pairings';

  @override
  String get addNewPairing => 'Add new pairing';

  @override
  String get relayUpdated => 'Relay updated';

  @override
  String relayCurrentHelper(String url) {
    return 'Current: $url';
  }

  @override
  String get saveLabel => 'Save';

  @override
  String get useDefaultRelay => 'Use default Relay';

  @override
  String get themeLabel => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get textSizeLabel => 'Text size';

  @override
  String get fontSmall => 'Small';

  @override
  String get fontDefault => 'Default';

  @override
  String get fontLarge => 'Large';

  @override
  String get fontXL => 'XL';

  @override
  String get localeSystem => 'System';

  @override
  String get hideToolCallsLabel => 'Hide tool calls in chat';

  @override
  String get hideToolCallsSubtitle =>
      'Only show your messages and the assistant replies.';

  @override
  String get nicknameLabel => 'Nickname';

  @override
  String get nicknameLocalOnlyHint => 'Local only — the Mac is not notified.';

  @override
  String nicknameDefaultHelper(String name) {
    return 'Default: $name';
  }

  @override
  String get removeNickname => 'Remove nickname';

  @override
  String get cancelLabel => 'Cancel';

  @override
  String revokeTitle(String name) {
    return 'Revoke \"$name\"?';
  }

  @override
  String get revokeSubtitle =>
      'You\'ll need to pair again from the PC or Mac to reconnect.';

  @override
  String get revokeLabel => 'Revoke';
}
