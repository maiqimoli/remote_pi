import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @providerRestrictionFailure.
  ///
  /// In en, this message translates to:
  /// **'Content restricted'**
  String get providerRestrictionFailure;

  /// No description provided for @providerGenericFailure.
  ///
  /// In en, this message translates to:
  /// **'Reply failed'**
  String get providerGenericFailure;

  /// No description provided for @providerFailureNoReason.
  ///
  /// In en, this message translates to:
  /// **'No specific reason was recorded.'**
  String get providerFailureNoReason;

  /// No description provided for @chatOperationFailure.
  ///
  /// In en, this message translates to:
  /// **'An error occurred in this chat.'**
  String get chatOperationFailure;

  /// No description provided for @draftLocalWriteFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the message on this device. It wasn\'t sent.'**
  String get draftLocalWriteFailed;

  /// No description provided for @composerSending.
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get composerSending;

  /// No description provided for @composerUndoSend.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get composerUndoSend;

  /// No description provided for @languageLabel.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get languageLabel;

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'QH Dev'**
  String get appTitle;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @continueLabel.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueLabel;

  /// No description provided for @chooseRelay.
  ///
  /// In en, this message translates to:
  /// **'Choose a relay'**
  String get chooseRelay;

  /// No description provided for @chooseRelaySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Where the app and your PC meet.'**
  String get chooseRelaySubtitle;

  /// No description provided for @useMyOwnServer.
  ///
  /// In en, this message translates to:
  /// **'Use my own server'**
  String get useMyOwnServer;

  /// No description provided for @useMyOwnServerSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Self-hosted. Best privacy.'**
  String get useMyOwnServerSubtitle;

  /// No description provided for @communityRelay.
  ///
  /// In en, this message translates to:
  /// **'Community relay'**
  String get communityRelay;

  /// No description provided for @communityRelaySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Hosted by us. Quick to start.'**
  String get communityRelaySubtitle;

  /// No description provided for @relayUrlHint.
  ///
  /// In en, this message translates to:
  /// **'https://my-relay.com'**
  String get relayUrlHint;

  /// No description provided for @connectToDevice.
  ///
  /// In en, this message translates to:
  /// **'Connect to your device'**
  String get connectToDevice;

  /// No description provided for @runPairOnComputer.
  ///
  /// In en, this message translates to:
  /// **'On your computer (Mac, Linux, or Windows), open Pi and run:'**
  String get runPairOnComputer;

  /// No description provided for @scanQrPrompt.
  ///
  /// In en, this message translates to:
  /// **'Scan the QR code that appears:'**
  String get scanQrPrompt;

  /// No description provided for @pairing.
  ///
  /// In en, this message translates to:
  /// **'Pairing…'**
  String get pairing;

  /// No description provided for @paired.
  ///
  /// In en, this message translates to:
  /// **'Paired!'**
  String get paired;

  /// No description provided for @scanLater.
  ///
  /// In en, this message translates to:
  /// **'Scan later'**
  String get scanLater;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @offlineHint.
  ///
  /// In en, this message translates to:
  /// **'Offline…'**
  String get offlineHint;

  /// No description provided for @steerHint.
  ///
  /// In en, this message translates to:
  /// **'Steer current response…'**
  String get steerHint;

  /// No description provided for @stopResponse.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get stopResponse;

  /// No description provided for @addCaptionHint.
  ///
  /// In en, this message translates to:
  /// **'Add a caption…'**
  String get addCaptionHint;

  /// No description provided for @sendMessageHint.
  ///
  /// In en, this message translates to:
  /// **'Send a message…'**
  String get sendMessageHint;

  /// No description provided for @thinkingLabel.
  ///
  /// In en, this message translates to:
  /// **'Thinking'**
  String get thinkingLabel;

  /// No description provided for @askTitle.
  ///
  /// In en, this message translates to:
  /// **'Clarification needed'**
  String get askTitle;

  /// No description provided for @askPleaseConfirm.
  ///
  /// In en, this message translates to:
  /// **'Please confirm.'**
  String get askPleaseConfirm;

  /// No description provided for @askRequiredBadge.
  ///
  /// In en, this message translates to:
  /// **'required'**
  String get askRequiredBadge;

  /// No description provided for @askMultiBadge.
  ///
  /// In en, this message translates to:
  /// **'multi'**
  String get askMultiBadge;

  /// No description provided for @askTypeOwn.
  ///
  /// In en, this message translates to:
  /// **'Type your own…'**
  String get askTypeOwn;

  /// No description provided for @askSubmit.
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get askSubmit;

  /// No description provided for @askCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get askCancel;

  /// No description provided for @askNoResponse.
  ///
  /// In en, this message translates to:
  /// **'No response from Pi yet — retry or cancel.'**
  String get askNoResponse;

  /// No description provided for @noPairingsYet.
  ///
  /// In en, this message translates to:
  /// **'No pairings yet'**
  String get noPairingsYet;

  /// No description provided for @tapPlusToPair.
  ///
  /// In en, this message translates to:
  /// **'Tap + to pair a new Mac.'**
  String get tapPlusToPair;

  /// No description provided for @recommendedBadge.
  ///
  /// In en, this message translates to:
  /// **'recommended'**
  String get recommendedBadge;

  /// No description provided for @scanQr.
  ///
  /// In en, this message translates to:
  /// **'Scan QR'**
  String get scanQr;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @closeLabel.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get closeLabel;

  /// No description provided for @backLabel.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get backLabel;

  /// No description provided for @sectionDisplay.
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get sectionDisplay;

  /// No description provided for @sectionRelay.
  ///
  /// In en, this message translates to:
  /// **'Relay'**
  String get sectionRelay;

  /// No description provided for @sectionPairings.
  ///
  /// In en, this message translates to:
  /// **'Pairings'**
  String get sectionPairings;

  /// No description provided for @sectionConversation.
  ///
  /// In en, this message translates to:
  /// **'Conversation'**
  String get sectionConversation;

  /// No description provided for @themeHint.
  ///
  /// In en, this message translates to:
  /// **'Follow the system or pin light/dark'**
  String get themeHint;

  /// No description provided for @textSizeHint.
  ///
  /// In en, this message translates to:
  /// **'Adjust text size across the app'**
  String get textSizeHint;

  /// No description provided for @languageHint.
  ///
  /// In en, this message translates to:
  /// **'Follow the system or pin the UI language'**
  String get languageHint;

  /// No description provided for @addNewPairing.
  ///
  /// In en, this message translates to:
  /// **'Add new pairing'**
  String get addNewPairing;

  /// No description provided for @relayUpdated.
  ///
  /// In en, this message translates to:
  /// **'Relay updated'**
  String get relayUpdated;

  /// No description provided for @relaySwitchTitle.
  ///
  /// In en, this message translates to:
  /// **'Switch relay'**
  String get relaySwitchTitle;

  /// No description provided for @autoRelayFallbackLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto relay fallback'**
  String get autoRelayFallbackLabel;

  /// No description provided for @autoRelayFallbackSubtitle.
  ///
  /// In en, this message translates to:
  /// **'When the current relay can\'t connect, automatically try the other saved relays'**
  String get autoRelayFallbackSubtitle;

  /// No description provided for @relayDiagnosticsButton.
  ///
  /// In en, this message translates to:
  /// **'Diagnose relays'**
  String get relayDiagnosticsButton;

  /// No description provided for @relayDiagnosticsRunning.
  ///
  /// In en, this message translates to:
  /// **'Testing relays…'**
  String get relayDiagnosticsRunning;

  /// No description provided for @relayDiagnosticsHint.
  ///
  /// In en, this message translates to:
  /// **'Probes /health on each saved relay in parallel'**
  String get relayDiagnosticsHint;

  /// No description provided for @relayDiagnosticsOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get relayDiagnosticsOk;

  /// No description provided for @relayDiagnosticsFail.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get relayDiagnosticsFail;

  /// No description provided for @relayDiagnosticsTimeout.
  ///
  /// In en, this message translates to:
  /// **'Timeout'**
  String get relayDiagnosticsTimeout;

  /// No description provided for @relayCurrentHelper.
  ///
  /// In en, this message translates to:
  /// **'Current: {url}'**
  String relayCurrentHelper(String url);

  /// No description provided for @saveLabel.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get saveLabel;

  /// No description provided for @useDefaultRelay.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get useDefaultRelay;

  /// No description provided for @themeLabel.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get themeLabel;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @textSizeLabel.
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get textSizeLabel;

  /// No description provided for @fontSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get fontSmall;

  /// No description provided for @fontDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get fontDefault;

  /// No description provided for @fontLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get fontLarge;

  /// No description provided for @fontXL.
  ///
  /// In en, this message translates to:
  /// **'XL'**
  String get fontXL;

  /// No description provided for @localeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get localeSystem;

  /// No description provided for @hideToolCallsLabel.
  ///
  /// In en, this message translates to:
  /// **'Hide tool calls in chat'**
  String get hideToolCallsLabel;

  /// No description provided for @hideToolCallsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Only show your messages and the assistant replies.'**
  String get hideToolCallsSubtitle;

  /// No description provided for @chatDeviceLabel.
  ///
  /// In en, this message translates to:
  /// **'Name on messages'**
  String get chatDeviceLabel;

  /// No description provided for @chatDeviceLabelHint.
  ///
  /// In en, this message translates to:
  /// **'Only changes the name on messages sent from this app.'**
  String get chatDeviceLabelHint;

  /// No description provided for @chatDeviceLabelDefault.
  ///
  /// In en, this message translates to:
  /// **'Device name (default)'**
  String get chatDeviceLabelDefault;

  /// No description provided for @chatDeviceLabelReset.
  ///
  /// In en, this message translates to:
  /// **'Use device name'**
  String get chatDeviceLabelReset;

  /// No description provided for @sendUndoLabel.
  ///
  /// In en, this message translates to:
  /// **'Send undo duration'**
  String get sendUndoLabel;

  /// No description provided for @sendUndoHint.
  ///
  /// In en, this message translates to:
  /// **'How long a just-sent message can still be undone. 0 sends immediately.'**
  String get sendUndoHint;

  /// No description provided for @sendUndoNone.
  ///
  /// In en, this message translates to:
  /// **'No undo'**
  String get sendUndoNone;

  /// No description provided for @sendUndoSecondsValue.
  ///
  /// In en, this message translates to:
  /// **'{n}s'**
  String sendUndoSecondsValue(int n);

  /// No description provided for @nicknameLabel.
  ///
  /// In en, this message translates to:
  /// **'Nickname'**
  String get nicknameLabel;

  /// No description provided for @nicknameLocalOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Local only — the Mac is not notified.'**
  String get nicknameLocalOnlyHint;

  /// No description provided for @nicknameDefaultHelper.
  ///
  /// In en, this message translates to:
  /// **'Default: {name}'**
  String nicknameDefaultHelper(String name);

  /// No description provided for @removeNickname.
  ///
  /// In en, this message translates to:
  /// **'Remove nickname'**
  String get removeNickname;

  /// No description provided for @cancelLabel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancelLabel;

  /// No description provided for @revokeTitle.
  ///
  /// In en, this message translates to:
  /// **'Revoke \"{name}\"?'**
  String revokeTitle(String name);

  /// No description provided for @revokeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'You\'ll need to pair again from the PC or Mac to reconnect.'**
  String get revokeSubtitle;

  /// No description provided for @revokeLabel.
  ///
  /// In en, this message translates to:
  /// **'Revoke'**
  String get revokeLabel;

  /// No description provided for @onlineLabel.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get onlineLabel;

  /// No description provided for @offlineLabel.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offlineLabel;

  /// No description provided for @welcomeTagline.
  ///
  /// In en, this message translates to:
  /// **'Control your Pi agent from anywhere'**
  String get welcomeTagline;

  /// No description provided for @welcomeBody.
  ///
  /// In en, this message translates to:
  /// **'Pair this app with the Pi running on your computer (Mac, Linux, or Windows) so you can chat with it even when you\'re away from home.'**
  String get welcomeBody;

  /// No description provided for @getStarted.
  ///
  /// In en, this message translates to:
  /// **'Get started'**
  String get getStarted;

  /// No description provided for @pairTitle.
  ///
  /// In en, this message translates to:
  /// **'Pair device'**
  String get pairTitle;

  /// No description provided for @pairConnectingTo.
  ///
  /// In en, this message translates to:
  /// **'Connecting to {name}…'**
  String pairConnectingTo(String name);

  /// No description provided for @pairScanHint.
  ///
  /// In en, this message translates to:
  /// **'Point camera at the QR shown in your computer terminal'**
  String get pairScanHint;

  /// No description provided for @pairPasteInstead.
  ///
  /// In en, this message translates to:
  /// **'Can\'t scan? Paste code instead'**
  String get pairPasteInstead;

  /// No description provided for @retryLabel.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get retryLabel;

  /// No description provided for @pasteTitle.
  ///
  /// In en, this message translates to:
  /// **'Paste pairing code'**
  String get pasteTitle;

  /// No description provided for @pasteHint.
  ///
  /// In en, this message translates to:
  /// **'Can\'t scan the QR? Paste the text from your computer terminal below. It starts with remotepi://pair?…'**
  String get pasteHint;

  /// No description provided for @pasteFromClipboard.
  ///
  /// In en, this message translates to:
  /// **'Paste from clipboard'**
  String get pasteFromClipboard;

  /// No description provided for @pairButton.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get pairButton;

  /// No description provided for @nameThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Name this computer'**
  String get nameThisDevice;

  /// No description provided for @nicknamePickHint.
  ///
  /// In en, this message translates to:
  /// **'Pick a label so this device is easy to spot in your list. You can change it later from the home screen.'**
  String get nicknamePickHint;

  /// No description provided for @skipLabel.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skipLabel;

  /// No description provided for @relayMissing.
  ///
  /// In en, this message translates to:
  /// **'Enter a URL or clear the field to use the default relay.'**
  String get relayMissing;

  /// No description provided for @relayInvalidScheme.
  ///
  /// In en, this message translates to:
  /// **'Use http:// or https:// (not ws:// or wss:// — the app converts to WebSocket automatically).'**
  String get relayInvalidScheme;

  /// No description provided for @relayInvalidGeneric.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid URL starting with https:// (or http:// for local relays).'**
  String get relayInvalidGeneric;

  /// No description provided for @editNickname.
  ///
  /// In en, this message translates to:
  /// **'Edit nickname'**
  String get editNickname;

  /// No description provided for @updateAvailable.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get updateAvailable;

  /// No description provided for @dismissLabel.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get dismissLabel;

  /// No description provided for @syncTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync required'**
  String get syncTitle;

  /// No description provided for @syncWhyIcloud.
  ///
  /// In en, this message translates to:
  /// **'QH Dev keeps your Ed25519 owner key in iCloud Keychain so you can switch iPhones or pair your iPad without scanning a new QR.'**
  String get syncWhyIcloud;

  /// No description provided for @syncWhyBlockstore.
  ///
  /// In en, this message translates to:
  /// **'QH Dev keeps your Ed25519 owner key in Google Block Store so you can restore it on a new device through Google Backup without losing your paired Pis.'**
  String get syncWhyBlockstore;

  /// No description provided for @syncEnableSteps.
  ///
  /// In en, this message translates to:
  /// **'To enable, on this device:'**
  String get syncEnableSteps;

  /// No description provided for @syncCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get syncCheckAgain;

  /// No description provided for @syncStepScreenLock.
  ///
  /// In en, this message translates to:
  /// **'Set up a screen lock'**
  String get syncStepScreenLock;

  /// No description provided for @syncStepScreenLockPath.
  ///
  /// In en, this message translates to:
  /// **'Settings › Security › Screen lock'**
  String get syncStepScreenLockPath;

  /// No description provided for @syncStepScreenLockNote.
  ///
  /// In en, this message translates to:
  /// **'PIN, pattern or biometrics — required by Block Store.'**
  String get syncStepScreenLockNote;

  /// No description provided for @syncStepGoogleBackup.
  ///
  /// In en, this message translates to:
  /// **'Turn on Google Backup'**
  String get syncStepGoogleBackup;

  /// No description provided for @syncStepGoogleBackupPath.
  ///
  /// In en, this message translates to:
  /// **'Settings › System › Backup\n(Samsung: Settings › Accounts and backup › Backup data)'**
  String get syncStepGoogleBackupPath;

  /// No description provided for @syncStepGoogleAccount.
  ///
  /// In en, this message translates to:
  /// **'Sign in to a Google account'**
  String get syncStepGoogleAccount;

  /// No description provided for @syncStepGoogleAccountPath.
  ///
  /// In en, this message translates to:
  /// **'Settings › Passwords & accounts › Add account › Google'**
  String get syncStepGoogleAccountPath;

  /// No description provided for @syncStepIcloud.
  ///
  /// In en, this message translates to:
  /// **'Sign in to iCloud'**
  String get syncStepIcloud;

  /// No description provided for @syncStepIcloudPath.
  ///
  /// In en, this message translates to:
  /// **'Settings › [your name]'**
  String get syncStepIcloudPath;

  /// No description provided for @syncStepIcloudNote.
  ///
  /// In en, this message translates to:
  /// **'If you see \"Sign in to your iPhone\" at the top, tap it.'**
  String get syncStepIcloudNote;

  /// No description provided for @syncStepKeychain.
  ///
  /// In en, this message translates to:
  /// **'Turn on iCloud Keychain'**
  String get syncStepKeychain;

  /// No description provided for @syncStepKeychainPath.
  ///
  /// In en, this message translates to:
  /// **'Settings › [your name] › iCloud › Passwords and Keychain'**
  String get syncStepKeychainPath;

  /// No description provided for @syncStepKeychainNote.
  ///
  /// In en, this message translates to:
  /// **'Toggle \"Sync this iPhone\" on.'**
  String get syncStepKeychainNote;

  /// No description provided for @settingsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTooltip;

  /// No description provided for @statusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get statusConnected;

  /// No description provided for @statusAwaitingPairing.
  ///
  /// In en, this message translates to:
  /// **'Awaiting pairing'**
  String get statusAwaitingPairing;

  /// No description provided for @statusOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get statusOffline;

  /// No description provided for @renameSession.
  ///
  /// In en, this message translates to:
  /// **'Rename session'**
  String get renameSession;

  /// No description provided for @openInCockpit.
  ///
  /// In en, this message translates to:
  /// **'Open in Cockpit'**
  String get openInCockpit;

  /// No description provided for @openInCockpitMissing.
  ///
  /// In en, this message translates to:
  /// **'Cockpit is not installed on this device.'**
  String get openInCockpitMissing;

  /// No description provided for @openInCockpitNoWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Cockpit has no workspace for {cwd} yet. Open it there once.'**
  String openInCockpitNoWorkspace(Object cwd);

  /// No description provided for @deleteSessionLocal.
  ///
  /// In en, this message translates to:
  /// **'Delete session (local only)'**
  String get deleteSessionLocal;

  /// No description provided for @deleteUnavailableHint.
  ///
  /// In en, this message translates to:
  /// **'Only available when the room is offline'**
  String get deleteUnavailableHint;

  /// No description provided for @deleteSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete session?'**
  String get deleteSessionTitle;

  /// No description provided for @deleteSessionBody.
  ///
  /// In en, this message translates to:
  /// **'Removes locally only. If the session comes back online on the Pi, it reappears in the list.'**
  String get deleteSessionBody;

  /// No description provided for @deleteLabel.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get deleteLabel;

  /// No description provided for @filterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get filterAll;

  /// No description provided for @filterArchived.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get filterArchived;

  /// No description provided for @saveImage.
  ///
  /// In en, this message translates to:
  /// **'Save to gallery'**
  String get saveImage;

  /// No description provided for @savedToGallery.
  ///
  /// In en, this message translates to:
  /// **'Saved to gallery (Pictures/RemotePi)'**
  String get savedToGallery;

  /// No description provided for @saveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the image'**
  String get saveFailed;

  /// No description provided for @expandLongMessage.
  ///
  /// In en, this message translates to:
  /// **'Show full message'**
  String get expandLongMessage;

  /// No description provided for @forwardAction.
  ///
  /// In en, this message translates to:
  /// **'Forward'**
  String get forwardAction;

  /// No description provided for @forwardPickSession.
  ///
  /// In en, this message translates to:
  /// **'Forward to…'**
  String get forwardPickSession;

  /// No description provided for @forwardNoTargets.
  ///
  /// In en, this message translates to:
  /// **'No other sessions to forward to'**
  String get forwardNoTargets;

  /// No description provided for @multiForwardAction.
  ///
  /// In en, this message translates to:
  /// **'Select & forward'**
  String get multiForwardAction;

  /// No description provided for @multiForwardSelected.
  ///
  /// In en, this message translates to:
  /// **'{n} selected'**
  String multiForwardSelected(Object n);

  /// No description provided for @roleReadonly.
  ///
  /// In en, this message translates to:
  /// **'Read-only'**
  String get roleReadonly;

  /// No description provided for @roleChat.
  ///
  /// In en, this message translates to:
  /// **'Can chat'**
  String get roleChat;

  /// No description provided for @roleTools.
  ///
  /// In en, this message translates to:
  /// **'Can approve'**
  String get roleTools;

  /// No description provided for @roleFull.
  ///
  /// In en, this message translates to:
  /// **'Full access'**
  String get roleFull;

  /// No description provided for @policyQuickTitle.
  ///
  /// In en, this message translates to:
  /// **'Approval policy'**
  String get policyQuickTitle;

  /// No description provided for @policyUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown (Pi offline or old version)'**
  String get policyUnknown;

  /// No description provided for @atPickSession.
  ///
  /// In en, this message translates to:
  /// **'@ session (switch)'**
  String get atPickSession;

  /// No description provided for @atPickFile.
  ///
  /// In en, this message translates to:
  /// **'@ file (insert path)'**
  String get atPickFile;

  /// No description provided for @filePickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Workspace'**
  String get filePickerTitle;

  /// No description provided for @filePickerUp.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get filePickerUp;

  /// No description provided for @filePickerEmpty.
  ///
  /// In en, this message translates to:
  /// **'Empty directory'**
  String get filePickerEmpty;

  /// No description provided for @filePickerFailed.
  ///
  /// In en, this message translates to:
  /// **'Listing failed — is the Pi reachable?'**
  String get filePickerFailed;

  /// No description provided for @atFileInserted.
  ///
  /// In en, this message translates to:
  /// **'Inserted @{path}'**
  String atFileInserted(Object path);

  /// No description provided for @toolConfirmToggle.
  ///
  /// In en, this message translates to:
  /// **'Confirm tools before execution'**
  String get toolConfirmToggle;

  /// No description provided for @toolConfirmSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Turns from this device ask you before any tool runs'**
  String get toolConfirmSubtitle;

  /// No description provided for @sectionSecurity.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get sectionSecurity;

  /// No description provided for @rotateKeyTitle.
  ///
  /// In en, this message translates to:
  /// **'Rotate owner key'**
  String get rotateKeyTitle;

  /// No description provided for @rotateKeyConfirm.
  ///
  /// In en, this message translates to:
  /// **'Rotate now'**
  String get rotateKeyConfirm;

  /// No description provided for @rotateKeySubtitle.
  ///
  /// In en, this message translates to:
  /// **'New identity; all pairings must re-pair'**
  String get rotateKeySubtitle;

  /// No description provided for @rotateKeyBody.
  ///
  /// In en, this message translates to:
  /// **'This generates a brand-new owner identity. EVERY paired device loses its pairing and must re-pair by scanning a new QR. Continue?'**
  String get rotateKeyBody;

  /// No description provided for @forwardPrefilled.
  ///
  /// In en, this message translates to:
  /// **'Forwarded to “{title}” — review and send'**
  String forwardPrefilled(Object title);

  /// No description provided for @emptyArchivedTitle.
  ///
  /// In en, this message translates to:
  /// **'No archived sessions'**
  String get emptyArchivedTitle;

  /// No description provided for @emptyArchivedBody.
  ///
  /// In en, this message translates to:
  /// **'Sessions you archive live here. Long-press a session and choose Archive to stash it out of the working tabs.'**
  String get emptyArchivedBody;

  /// No description provided for @archiveAction.
  ///
  /// In en, this message translates to:
  /// **'Archive'**
  String get archiveAction;

  /// No description provided for @unarchiveAction.
  ///
  /// In en, this message translates to:
  /// **'Unarchive'**
  String get unarchiveAction;

  /// No description provided for @filterOnline.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get filterOnline;

  /// No description provided for @filterOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get filterOffline;

  /// No description provided for @emptyOnlineTitle.
  ///
  /// In en, this message translates to:
  /// **'No sessions online'**
  String get emptyOnlineTitle;

  /// No description provided for @emptyOnlineBody.
  ///
  /// In en, this message translates to:
  /// **'Live sessions appear here when a paired Pi is active.'**
  String get emptyOnlineBody;

  /// No description provided for @emptyOfflineTitle.
  ///
  /// In en, this message translates to:
  /// **'No offline sessions'**
  String get emptyOfflineTitle;

  /// No description provided for @emptyOfflineBody.
  ///
  /// In en, this message translates to:
  /// **'Sessions you\'ve seen before that aren\'t live show up here.'**
  String get emptyOfflineBody;

  /// No description provided for @emptyAllTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing here…'**
  String get emptyAllTitle;

  /// No description provided for @emptyAllBody.
  ///
  /// In en, this message translates to:
  /// **'When a paired Pi opens a session, it shows up here.'**
  String get emptyAllBody;

  /// No description provided for @lastPaired.
  ///
  /// In en, this message translates to:
  /// **'Last paired: {time}'**
  String lastPaired(String time);

  /// No description provided for @justNow.
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get justNow;

  /// No description provided for @minutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{count}m ago'**
  String minutesAgo(num count);

  /// No description provided for @hoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{count}h ago'**
  String hoursAgo(num count);

  /// No description provided for @daysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count}d ago'**
  String daysAgo(num count);

  /// No description provided for @backTooltip.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get backTooltip;

  /// No description provided for @statusWorking.
  ///
  /// In en, this message translates to:
  /// **'working…'**
  String get statusWorking;

  /// No description provided for @statusReconnecting.
  ///
  /// In en, this message translates to:
  /// **'reconnecting…'**
  String get statusReconnecting;

  /// No description provided for @statusOnline.
  ///
  /// In en, this message translates to:
  /// **'online'**
  String get statusOnline;

  /// No description provided for @statusOfflinePill.
  ///
  /// In en, this message translates to:
  /// **'offline'**
  String get statusOfflinePill;

  /// No description provided for @sessionInfoTitle.
  ///
  /// In en, this message translates to:
  /// **'Session info'**
  String get sessionInfoTitle;

  /// No description provided for @historyTruncatedTitle.
  ///
  /// In en, this message translates to:
  /// **'History truncated'**
  String get historyTruncatedTitle;

  /// No description provided for @chatJumpToLatest.
  ///
  /// In en, this message translates to:
  /// **'Jump to latest'**
  String get chatJumpToLatest;

  /// No description provided for @historyTruncatedBody.
  ///
  /// In en, this message translates to:
  /// **'Only the most recent events were loaded. For earlier messages, open this session on your computer.'**
  String get historyTruncatedBody;

  /// No description provided for @infoName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get infoName;

  /// No description provided for @infoPath.
  ///
  /// In en, this message translates to:
  /// **'Path'**
  String get infoPath;

  /// No description provided for @infoOwner.
  ///
  /// In en, this message translates to:
  /// **'Owner'**
  String get infoOwner;

  /// No description provided for @infoModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get infoModel;

  /// No description provided for @infoRoom.
  ///
  /// In en, this message translates to:
  /// **'Room'**
  String get infoRoom;

  /// No description provided for @infoPaired.
  ///
  /// In en, this message translates to:
  /// **'Paired'**
  String get infoPaired;

  /// No description provided for @attachCamera.
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get attachCamera;

  /// No description provided for @attachPhotos.
  ///
  /// In en, this message translates to:
  /// **'Photo Library'**
  String get attachPhotos;

  /// No description provided for @toolRunning.
  ///
  /// In en, this message translates to:
  /// **'RUNNING'**
  String get toolRunning;

  /// No description provided for @toolDone.
  ///
  /// In en, this message translates to:
  /// **'DONE'**
  String get toolDone;

  /// No description provided for @toolFailed.
  ///
  /// In en, this message translates to:
  /// **'FAILED'**
  String get toolFailed;

  /// No description provided for @toolDenied.
  ///
  /// In en, this message translates to:
  /// **'DENIED'**
  String get toolDenied;

  /// No description provided for @toolExpired.
  ///
  /// In en, this message translates to:
  /// **'EXPIRED'**
  String get toolExpired;

  /// No description provided for @quickActionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Quick actions'**
  String get quickActionsTitle;

  /// No description provided for @qaCompactContext.
  ///
  /// In en, this message translates to:
  /// **'Compact context'**
  String get qaCompactContext;

  /// No description provided for @qaCompactSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Summarize old turns to free room.'**
  String get qaCompactSubtitle;

  /// No description provided for @qaNewSession.
  ///
  /// In en, this message translates to:
  /// **'New session'**
  String get qaNewSession;

  /// No description provided for @qaNewSessionSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Clears the conversation on the Pi.'**
  String get qaNewSessionSubtitle;

  /// No description provided for @tileRunModeSupervised.
  ///
  /// In en, this message translates to:
  /// **'managed'**
  String get tileRunModeSupervised;

  /// No description provided for @tileRunModeHeadless.
  ///
  /// In en, this message translates to:
  /// **'backend'**
  String get tileRunModeHeadless;

  /// No description provided for @tileRunModeTui.
  ///
  /// In en, this message translates to:
  /// **'terminal'**
  String get tileRunModeTui;

  /// No description provided for @qaRestartDaemon.
  ///
  /// In en, this message translates to:
  /// **'Restart daemon'**
  String get qaRestartDaemon;

  /// No description provided for @qaRestartDaemonSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Reload extensions, config and account registration from disk.'**
  String get qaRestartDaemonSubtitle;

  /// No description provided for @qaRestartConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Restart this daemon?'**
  String get qaRestartConfirmTitle;

  /// No description provided for @qaRestartConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'The Pi process restarts to reload on-disk state. Any running turn is interrupted and the link drops for a few seconds.'**
  String get qaRestartConfirmBody;

  /// No description provided for @qaRestartConfirmAction.
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get qaRestartConfirmAction;

  /// No description provided for @qaRestarting.
  ///
  /// In en, this message translates to:
  /// **'Daemon restarting — reconnecting…'**
  String get qaRestarting;

  /// No description provided for @qaConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Start a new session?'**
  String get qaConfirmTitle;

  /// No description provided for @qaConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This clears the Pi-side conversation history. The current thread cannot be resumed.'**
  String get qaConfirmBody;

  /// No description provided for @qaStartNew.
  ///
  /// In en, this message translates to:
  /// **'Start new'**
  String get qaStartNew;

  /// No description provided for @modelsLastKnown.
  ///
  /// In en, this message translates to:
  /// **'Last known catalogue'**
  String get modelsLastKnown;

  /// No description provided for @modelsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load models'**
  String get modelsLoadFailed;

  /// No description provided for @qaResendFailed.
  ///
  /// In en, this message translates to:
  /// **'Resend failed message'**
  String get qaResendFailed;

  /// No description provided for @chooseModel.
  ///
  /// In en, this message translates to:
  /// **'Choose a model'**
  String get chooseModel;

  /// No description provided for @noModels.
  ///
  /// In en, this message translates to:
  /// **'No models available'**
  String get noModels;

  /// No description provided for @slideToCancel.
  ///
  /// In en, this message translates to:
  /// **'slide to cancel'**
  String get slideToCancel;

  /// No description provided for @releaseToCancel.
  ///
  /// In en, this message translates to:
  /// **'release to cancel'**
  String get releaseToCancel;

  /// No description provided for @selectSession.
  ///
  /// In en, this message translates to:
  /// **'Select a session'**
  String get selectSession;

  /// No description provided for @selectSessionHint.
  ///
  /// In en, this message translates to:
  /// **'Pick a session on the left to open its chat.'**
  String get selectSessionHint;

  /// No description provided for @pairErrTimeout.
  ///
  /// In en, this message translates to:
  /// **'Timed out — make sure /remote-pi is running on your computer'**
  String get pairErrTimeout;

  /// No description provided for @pairErrTokenExpired.
  ///
  /// In en, this message translates to:
  /// **'QR expired — generate a new one on your computer'**
  String get pairErrTokenExpired;

  /// No description provided for @pairErrTokenConsumed.
  ///
  /// In en, this message translates to:
  /// **'QR already used — generate a new one'**
  String get pairErrTokenConsumed;

  /// No description provided for @pairErrTokenUnknown.
  ///
  /// In en, this message translates to:
  /// **'QR not recognized — re-run /remote-pi pair'**
  String get pairErrTokenUnknown;

  /// No description provided for @unrecognizedCode.
  ///
  /// In en, this message translates to:
  /// **'Code not recognized'**
  String get unrecognizedCode;

  /// No description provided for @attachmentCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Photo attachment'**
  String get attachmentCardTitle;

  /// No description provided for @attachmentLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading image…'**
  String get attachmentLoading;

  /// No description provided for @attachmentLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Image failed to load'**
  String get attachmentLoadFailed;

  /// No description provided for @chatImageLabel.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get chatImageLabel;

  /// No description provided for @pairErrRelayMismatch.
  ///
  /// In en, this message translates to:
  /// **'QR points to a different relay — update it in Settings or generate a new QR on the computer.'**
  String get pairErrRelayMismatch;

  /// Compact remaining-quota suffix shown on a session tile. {value} is the locale-formatted amount (plus a unit word when the quota counts prompts); {window} is the reset-window suffix or empty.
  ///
  /// In en, this message translates to:
  /// **'{value} left{window}'**
  String quotaLabel(String value, String window);

  /// Quota amount counted in prompts instead of tokens.
  ///
  /// In en, this message translates to:
  /// **'{value} prompts'**
  String quotaValuePrompts(String value);

  /// Quota window suffix: allowance resets monthly.
  ///
  /// In en, this message translates to:
  /// **'/mo'**
  String get quotaWindowMonth;

  /// Quota window suffix: allowance resets daily.
  ///
  /// In en, this message translates to:
  /// **'/d'**
  String get quotaWindowDay;

  /// Quota window suffix: allowance resets every 5 hours.
  ///
  /// In en, this message translates to:
  /// **'/5h'**
  String get quotaWindow5h;

  /// Quota window suffix: whole plan allowance, no reset window.
  ///
  /// In en, this message translates to:
  /// **' plan'**
  String get quotaWindowPlan;

  /// Span of the quota sparkline, in days.
  ///
  /// In en, this message translates to:
  /// **'{count}d'**
  String quotaTrendSpanDays(String count);

  /// Span of the quota sparkline, in hours.
  ///
  /// In en, this message translates to:
  /// **'{count}h'**
  String quotaTrendSpanHours(String count);

  /// Span of the quota sparkline, in seconds.
  ///
  /// In en, this message translates to:
  /// **'{count}s'**
  String quotaTrendSpanSeconds(String count);

  /// No description provided for @msgNotSent.
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get msgNotSent;

  /// No description provided for @msgDeliveryUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Delivery unconfirmed. Pi may have received it.'**
  String get msgDeliveryUnconfirmed;

  /// No description provided for @msgCopyText.
  ///
  /// In en, this message translates to:
  /// **'Copy text'**
  String get msgCopyText;

  /// No description provided for @msgCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get msgCopied;

  /// No description provided for @msgDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get msgDelete;

  /// No description provided for @msgDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this message from the chat? Only the local bubble is removed; the Pi may still have it.'**
  String get msgDeleteConfirm;

  /// No description provided for @msgDeviceAndroid.
  ///
  /// In en, this message translates to:
  /// **'Android'**
  String get msgDeviceAndroid;

  /// No description provided for @msgDeviceIos.
  ///
  /// In en, this message translates to:
  /// **'iPhone'**
  String get msgDeviceIos;

  /// No description provided for @msgDeviceGeneric.
  ///
  /// In en, this message translates to:
  /// **'Mobile'**
  String get msgDeviceGeneric;

  /// No description provided for @taskProgressTask.
  ///
  /// In en, this message translates to:
  /// **'Background task'**
  String get taskProgressTask;

  /// No description provided for @taskProgressDismiss.
  ///
  /// In en, this message translates to:
  /// **'Hide background task'**
  String get taskProgressDismiss;

  /// No description provided for @taskProgressClearAction.
  ///
  /// In en, this message translates to:
  /// **'Clear background task from this device'**
  String get taskProgressClearAction;

  /// No description provided for @taskProgressSwipeHide.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get taskProgressSwipeHide;

  /// No description provided for @taskProgressSwipeClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get taskProgressSwipeClear;

  /// No description provided for @taskProgressUndoClear.
  ///
  /// In en, this message translates to:
  /// **'Undo clear'**
  String get taskProgressUndoClear;

  /// No description provided for @taskProgressUndoClearNumber.
  ///
  /// In en, this message translates to:
  /// **'Undo clear {number}'**
  String taskProgressUndoClearNumber(int number);

  /// No description provided for @taskClearUndoLabel.
  ///
  /// In en, this message translates to:
  /// **'Task clear undo duration'**
  String get taskClearUndoLabel;

  /// No description provided for @taskClearUndoHint.
  ///
  /// In en, this message translates to:
  /// **'How long you can undo clearing a task on this device. 0 disables task clear undo.'**
  String get taskClearUndoHint;

  /// No description provided for @taskProgressShowHidden.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Show {count} hidden background task} other{Show {count} hidden background tasks}}'**
  String taskProgressShowHidden(int count);

  /// No description provided for @taskProgressHideHidden.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Hide {count} hidden background task} other{Hide {count} hidden background tasks}}'**
  String taskProgressHideHidden(int count);

  /// No description provided for @taskProgressMinimizeActive.
  ///
  /// In en, this message translates to:
  /// **'Minimize active tasks'**
  String get taskProgressMinimizeActive;

  /// No description provided for @taskProgressShowActive.
  ///
  /// In en, this message translates to:
  /// **'Show active tasks'**
  String get taskProgressShowActive;

  /// No description provided for @taskProgressActiveSummary.
  ///
  /// In en, this message translates to:
  /// **'Background tasks · {count} in progress'**
  String taskProgressActiveSummary(int count);

  /// No description provided for @taskProgressActiveDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Background tasks · {count} (disconnected)'**
  String taskProgressActiveDisconnected(int count);

  /// No description provided for @taskProgressQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get taskProgressQueued;

  /// No description provided for @taskProgressRunning.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get taskProgressRunning;

  /// No description provided for @taskProgressComplete.
  ///
  /// In en, this message translates to:
  /// **'Complete'**
  String get taskProgressComplete;

  /// No description provided for @taskProgressFailed.
  ///
  /// In en, this message translates to:
  /// **'Task failed'**
  String get taskProgressFailed;

  /// No description provided for @taskProgressPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get taskProgressPaused;

  /// No description provided for @taskProgressStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get taskProgressStopped;

  /// No description provided for @taskProgressRejected.
  ///
  /// In en, this message translates to:
  /// **'Rejected'**
  String get taskProgressRejected;

  /// No description provided for @taskProgressUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown status'**
  String get taskProgressUnknown;

  /// No description provided for @taskProgressDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Disconnected'**
  String get taskProgressDisconnected;

  /// No description provided for @taskProgressLastKnown.
  ///
  /// In en, this message translates to:
  /// **'Last known status: {status}'**
  String taskProgressLastKnown(String status);

  /// No description provided for @taskProgressStage.
  ///
  /// In en, this message translates to:
  /// **'Stage {number}: {status}'**
  String taskProgressStage(int number, String status);

  /// No description provided for @searchSessionsHint.
  ///
  /// In en, this message translates to:
  /// **'Search sessions'**
  String get searchSessionsHint;

  /// No description provided for @pinSession.
  ///
  /// In en, this message translates to:
  /// **'Pin to top'**
  String get pinSession;

  /// No description provided for @unpinSession.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get unpinSession;

  /// No description provided for @msgRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get msgRetry;

  /// No description provided for @notifNewReplyTitle.
  ///
  /// In en, this message translates to:
  /// **'New reply'**
  String get notifNewReplyTitle;

  /// No description provided for @notifNewReplyBody.
  ///
  /// In en, this message translates to:
  /// **'{room} has a new reply'**
  String notifNewReplyBody(String room);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
