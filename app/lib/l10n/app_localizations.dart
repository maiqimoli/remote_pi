import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @languageLabel.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get languageLabel;

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Remote Pi'**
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
  /// **'Use default Relay'**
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
