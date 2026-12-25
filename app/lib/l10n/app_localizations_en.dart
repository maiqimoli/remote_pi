// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get providerRestrictionFailure => 'Content restricted';

  @override
  String get providerGenericFailure => 'Reply failed';

  @override
  String get providerFailureNoReason => 'No specific reason was recorded.';

  @override
  String get chatOperationFailure => 'An error occurred in this chat.';

  @override
  String get draftLocalWriteFailed =>
      'Couldn\'t save the message on this device. It wasn\'t sent.';

  @override
  String get composerSending => 'Sending…';

  @override
  String get composerUndoSend => 'Undo';

  @override
  String get languageLabel => 'Language';

  @override
  String get appTitle => 'QH Dev';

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
  String get stopResponse => 'Stop';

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
  String get sectionConversation => 'Conversation';

  @override
  String get themeHint => 'Follow the system or pin light/dark';

  @override
  String get textSizeHint => 'Adjust text size across the app';

  @override
  String get languageHint => 'Follow the system or pin the UI language';

  @override
  String get addNewPairing => 'Add new pairing';

  @override
  String get relayUpdated => 'Relay updated';

  @override
  String get relaySwitchTitle => 'Switch relay';

  @override
  String get autoRelayFallbackLabel => 'Auto relay fallback';

  @override
  String get autoRelayFallbackSubtitle =>
      'When the current relay can\'t connect, automatically try the other saved relays';

  @override
  String get relayDiagnosticsButton => 'Diagnose relays';

  @override
  String get relayDiagnosticsRunning => 'Testing relays…';

  @override
  String get relayDiagnosticsHint =>
      'Probes /health on each saved relay in parallel';

  @override
  String get relayDiagnosticsOk => 'OK';

  @override
  String get relayDiagnosticsFail => 'Unavailable';

  @override
  String get relayDiagnosticsTimeout => 'Timeout';

  @override
  String relayCurrentHelper(String url) {
    return 'Current: $url';
  }

  @override
  String get saveLabel => 'Save';

  @override
  String get useDefaultRelay => 'Default';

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
  String get chatDeviceLabel => 'Name on messages';

  @override
  String get chatDeviceLabelHint =>
      'Only changes the name on messages sent from this app.';

  @override
  String get chatDeviceLabelDefault => 'Device name (default)';

  @override
  String get chatDeviceLabelReset => 'Use device name';

  @override
  String get sendUndoLabel => 'Send undo duration';

  @override
  String get sendUndoHint =>
      'How long a just-sent message can still be undone. 0 sends immediately.';

  @override
  String get sendUndoNone => 'No undo';

  @override
  String sendUndoSecondsValue(int n) {
    return '${n}s';
  }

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

  @override
  String get onlineLabel => 'Online';

  @override
  String get offlineLabel => 'Offline';

  @override
  String get welcomeTagline => 'Control your Pi agent from anywhere';

  @override
  String get welcomeBody =>
      'Pair this app with the Pi running on your computer (Mac, Linux, or Windows) so you can chat with it even when you\'re away from home.';

  @override
  String get getStarted => 'Get started';

  @override
  String get pairTitle => 'Pair device';

  @override
  String pairConnectingTo(String name) {
    return 'Connecting to $name…';
  }

  @override
  String get pairScanHint =>
      'Point camera at the QR shown in your computer terminal';

  @override
  String get pairPasteInstead => 'Can\'t scan? Paste code instead';

  @override
  String get retryLabel => 'Try again';

  @override
  String get pasteTitle => 'Paste pairing code';

  @override
  String get pasteHint =>
      'Can\'t scan the QR? Paste the text from your computer terminal below. It starts with remotepi://pair?…';

  @override
  String get pasteFromClipboard => 'Paste from clipboard';

  @override
  String get pairButton => 'Pair';

  @override
  String get nameThisDevice => 'Name this computer';

  @override
  String get nicknamePickHint =>
      'Pick a label so this device is easy to spot in your list. You can change it later from the home screen.';

  @override
  String get skipLabel => 'Skip';

  @override
  String get relayMissing =>
      'Enter a URL or clear the field to use the default relay.';

  @override
  String get relayInvalidScheme =>
      'Use http:// or https:// (not ws:// or wss:// — the app converts to WebSocket automatically).';

  @override
  String get relayInvalidGeneric =>
      'Enter a valid URL starting with https:// (or http:// for local relays).';

  @override
  String get editNickname => 'Edit nickname';

  @override
  String get updateAvailable => 'Update available';

  @override
  String get dismissLabel => 'Dismiss';

  @override
  String get syncTitle => 'Sync required';

  @override
  String get syncWhyIcloud =>
      'QH Dev keeps your Ed25519 owner key in iCloud Keychain so you can switch iPhones or pair your iPad without scanning a new QR.';

  @override
  String get syncWhyBlockstore =>
      'QH Dev keeps your Ed25519 owner key in Google Block Store so you can restore it on a new device through Google Backup without losing your paired Pis.';

  @override
  String get syncEnableSteps => 'To enable, on this device:';

  @override
  String get syncCheckAgain => 'Check again';

  @override
  String get syncStepScreenLock => 'Set up a screen lock';

  @override
  String get syncStepScreenLockPath => 'Settings › Security › Screen lock';

  @override
  String get syncStepScreenLockNote =>
      'PIN, pattern or biometrics — required by Block Store.';

  @override
  String get syncStepGoogleBackup => 'Turn on Google Backup';

  @override
  String get syncStepGoogleBackupPath =>
      'Settings › System › Backup\n(Samsung: Settings › Accounts and backup › Backup data)';

  @override
  String get syncStepGoogleAccount => 'Sign in to a Google account';

  @override
  String get syncStepGoogleAccountPath =>
      'Settings › Passwords & accounts › Add account › Google';

  @override
  String get syncStepIcloud => 'Sign in to iCloud';

  @override
  String get syncStepIcloudPath => 'Settings › [your name]';

  @override
  String get syncStepIcloudNote =>
      'If you see \"Sign in to your iPhone\" at the top, tap it.';

  @override
  String get syncStepKeychain => 'Turn on iCloud Keychain';

  @override
  String get syncStepKeychainPath =>
      'Settings › [your name] › iCloud › Passwords and Keychain';

  @override
  String get syncStepKeychainNote => 'Toggle \"Sync this iPhone\" on.';

  @override
  String get settingsTooltip => 'Settings';

  @override
  String get statusConnected => 'Connected';

  @override
  String get statusAwaitingPairing => 'Awaiting pairing';

  @override
  String get statusOffline => 'Offline';

  @override
  String get renameSession => 'Rename session';

  @override
  String get openInCockpit => 'Open in Cockpit';

  @override
  String get openInCockpitMissing => 'Cockpit is not installed on this device.';

  @override
  String openInCockpitNoWorkspace(Object cwd) {
    return 'Cockpit has no workspace for $cwd yet. Open it there once.';
  }

  @override
  String get deleteSessionLocal => 'Delete session (local only)';

  @override
  String get deleteUnavailableHint => 'Only available when the room is offline';

  @override
  String get deleteSessionTitle => 'Delete session?';

  @override
  String get deleteSessionBody =>
      'Removes locally only. If the session comes back online on the Pi, it reappears in the list.';

  @override
  String get deleteLabel => 'Delete';

  @override
  String get filterAll => 'All';

  @override
  String get filterArchived => 'Archived';

  @override
  String get saveImage => 'Save to gallery';

  @override
  String get savedToGallery => 'Saved to gallery (Pictures/RemotePi)';

  @override
  String get saveFailed => 'Could not save the image';

  @override
  String get expandLongMessage => 'Show full message';

  @override
  String get forwardAction => 'Forward';

  @override
  String get forwardPickSession => 'Forward to…';

  @override
  String get forwardNoTargets => 'No other sessions to forward to';

  @override
  String get multiForwardAction => 'Select & forward';

  @override
  String multiForwardSelected(Object n) {
    return '$n selected';
  }

  @override
  String get roleReadonly => 'Read-only';

  @override
  String get roleChat => 'Can chat';

  @override
  String get roleTools => 'Can approve';

  @override
  String get roleFull => 'Full access';

  @override
  String get policyQuickTitle => 'Approval policy';

  @override
  String get policyUnknown => 'Unknown (Pi offline or old version)';

  @override
  String get atPickSession => '@ session (switch)';

  @override
  String get atPickFile => '@ file (insert path)';

  @override
  String get filePickerTitle => 'Workspace';

  @override
  String get filePickerUp => 'Up';

  @override
  String get filePickerEmpty => 'Empty directory';

  @override
  String get filePickerFailed => 'Listing failed — is the Pi reachable?';

  @override
  String atFileInserted(Object path) {
    return 'Inserted @$path';
  }

  @override
  String get toolConfirmToggle => 'Confirm tools before execution';

  @override
  String get toolConfirmSubtitle =>
      'Turns from this device ask you before any tool runs';

  @override
  String get sectionSecurity => 'Security';

  @override
  String get rotateKeyTitle => 'Rotate owner key';

  @override
  String get rotateKeyConfirm => 'Rotate now';

  @override
  String get rotateKeySubtitle => 'New identity; all pairings must re-pair';

  @override
  String get rotateKeyBody =>
      'This generates a brand-new owner identity. EVERY paired device loses its pairing and must re-pair by scanning a new QR. Continue?';

  @override
  String forwardPrefilled(Object title) {
    return 'Forwarded to “$title” — review and send';
  }

  @override
  String get emptyArchivedTitle => 'No archived sessions';

  @override
  String get emptyArchivedBody =>
      'Sessions you archive live here. Long-press a session and choose Archive to stash it out of the working tabs.';

  @override
  String get archiveAction => 'Archive';

  @override
  String get unarchiveAction => 'Unarchive';

  @override
  String get filterOnline => 'Online';

  @override
  String get filterOffline => 'Offline';

  @override
  String get emptyOnlineTitle => 'No sessions online';

  @override
  String get emptyOnlineBody =>
      'Live sessions appear here when a paired Pi is active.';

  @override
  String get emptyOfflineTitle => 'No offline sessions';

  @override
  String get emptyOfflineBody =>
      'Sessions you\'ve seen before that aren\'t live show up here.';

  @override
  String get emptyAllTitle => 'Nothing here…';

  @override
  String get emptyAllBody =>
      'When a paired Pi opens a session, it shows up here.';

  @override
  String lastPaired(String time) {
    return 'Last paired: $time';
  }

  @override
  String get justNow => 'just now';

  @override
  String minutesAgo(num count) {
    return '${count}m ago';
  }

  @override
  String hoursAgo(num count) {
    return '${count}h ago';
  }

  @override
  String daysAgo(num count) {
    return '${count}d ago';
  }

  @override
  String get backTooltip => 'Back';

  @override
  String get statusWorking => 'working…';

  @override
  String get statusReconnecting => 'reconnecting…';

  @override
  String get statusOnline => 'online';

  @override
  String get statusOfflinePill => 'offline';

  @override
  String get sessionInfoTitle => 'Session info';

  @override
  String get historyTruncatedTitle => 'History truncated';

  @override
  String get chatJumpToLatest => 'Jump to latest';

  @override
  String get historyTruncatedBody =>
      'Only the most recent events were loaded. For earlier messages, open this session on your computer.';

  @override
  String get infoName => 'Name';

  @override
  String get infoPath => 'Path';

  @override
  String get infoOwner => 'Owner';

  @override
  String get infoModel => 'Model';

  @override
  String get infoRoom => 'Room';

  @override
  String get infoPaired => 'Paired';

  @override
  String get attachCamera => 'Camera';

  @override
  String get attachPhotos => 'Photo Library';

  @override
  String get toolRunning => 'RUNNING';

  @override
  String get toolDone => 'DONE';

  @override
  String get toolFailed => 'FAILED';

  @override
  String get toolDenied => 'DENIED';

  @override
  String get toolExpired => 'EXPIRED';

  @override
  String get quickActionsTitle => 'Quick actions';

  @override
  String get qaCompactContext => 'Compact context';

  @override
  String get qaCompactSubtitle => 'Summarize old turns to free room.';

  @override
  String get qaNewSession => 'New session';

  @override
  String get qaNewSessionSubtitle => 'Clears the conversation on the Pi.';

  @override
  String get tileRunModeSupervised => 'managed';

  @override
  String get tileRunModeHeadless => 'backend';

  @override
  String get tileRunModeTui => 'terminal';

  @override
  String get qaRestartDaemon => 'Restart daemon';

  @override
  String get qaRestartDaemonSubtitle =>
      'Reload extensions, config and account registration from disk.';

  @override
  String get qaRestartConfirmTitle => 'Restart this daemon?';

  @override
  String get qaRestartConfirmBody =>
      'The Pi process restarts to reload on-disk state. Any running turn is interrupted and the link drops for a few seconds.';

  @override
  String get qaRestartConfirmAction => 'Restart';

  @override
  String get qaRestarting => 'Daemon restarting — reconnecting…';

  @override
  String get qaConfirmTitle => 'Start a new session?';

  @override
  String get qaConfirmBody =>
      'This clears the Pi-side conversation history. The current thread cannot be resumed.';

  @override
  String get qaStartNew => 'Start new';

  @override
  String get modelsLastKnown => 'Last known catalogue';

  @override
  String get modelsLoadFailed => 'Failed to load models';

  @override
  String get qaResendFailed => 'Resend failed message';

  @override
  String get chooseModel => 'Choose a model';

  @override
  String get noModels => 'No models available';

  @override
  String get slideToCancel => 'slide to cancel';

  @override
  String get releaseToCancel => 'release to cancel';

  @override
  String get selectSession => 'Select a session';

  @override
  String get selectSessionHint =>
      'Pick a session on the left to open its chat.';

  @override
  String get pairErrTimeout =>
      'Timed out — make sure /remote-pi is running on your computer';

  @override
  String get pairErrTokenExpired =>
      'QR expired — generate a new one on your computer';

  @override
  String get pairErrTokenConsumed => 'QR already used — generate a new one';

  @override
  String get pairErrTokenUnknown =>
      'QR not recognized — re-run /remote-pi pair';

  @override
  String get unrecognizedCode => 'Code not recognized';

  @override
  String get attachmentCardTitle => 'Photo attachment';

  @override
  String get attachmentLoading => 'Loading image…';

  @override
  String get attachmentLoadFailed => 'Image failed to load';

  @override
  String get chatImageLabel => 'Image';

  @override
  String get pairErrRelayMismatch =>
      'QR points to a different relay — update it in Settings or generate a new QR on the computer.';

  @override
  String quotaLabel(String value, String window) {
    return '$value left$window';
  }

  @override
  String quotaValuePrompts(String value) {
    return '$value prompts';
  }

  @override
  String get quotaWindowMonth => '/mo';

  @override
  String get quotaWindowDay => '/d';

  @override
  String get quotaWindow5h => '/5h';

  @override
  String get quotaWindowPlan => ' plan';

  @override
  String quotaTrendSpanDays(String count) {
    return '${count}d';
  }

  @override
  String quotaTrendSpanHours(String count) {
    return '${count}h';
  }

  @override
  String quotaTrendSpanSeconds(String count) {
    return '${count}s';
  }

  @override
  String get msgNotSent => 'Not sent';

  @override
  String get msgDeliveryUnconfirmed =>
      'Delivery unconfirmed. Pi may have received it.';

  @override
  String get msgCopyText => 'Copy text';

  @override
  String get msgCopied => 'Copied';

  @override
  String get msgDelete => 'Delete';

  @override
  String get msgDeleteConfirm =>
      'Delete this message from the chat? Only the local bubble is removed; the Pi may still have it.';

  @override
  String get msgDeviceAndroid => 'Android';

  @override
  String get msgDeviceIos => 'iPhone';

  @override
  String get msgDeviceGeneric => 'Mobile';

  @override
  String get taskProgressTask => 'Background task';

  @override
  String get taskProgressDismiss => 'Hide background task';

  @override
  String get taskProgressClearAction =>
      'Clear background task from this device';

  @override
  String get taskProgressSwipeHide => 'Hide';

  @override
  String get taskProgressSwipeClear => 'Clear';

  @override
  String get taskProgressUndoClear => 'Undo clear';

  @override
  String taskProgressUndoClearNumber(int number) {
    return 'Undo clear $number';
  }

  @override
  String get taskClearUndoLabel => 'Task clear undo duration';

  @override
  String get taskClearUndoHint =>
      'How long you can undo clearing a task on this device. 0 disables task clear undo.';

  @override
  String taskProgressShowHidden(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show $count hidden background tasks',
      one: 'Show $count hidden background task',
    );
    return '$_temp0';
  }

  @override
  String taskProgressHideHidden(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Hide $count hidden background tasks',
      one: 'Hide $count hidden background task',
    );
    return '$_temp0';
  }

  @override
  String get taskProgressMinimizeActive => 'Minimize active tasks';

  @override
  String get taskProgressShowActive => 'Show active tasks';

  @override
  String taskProgressActiveSummary(int count) {
    return 'Background tasks · $count in progress';
  }

  @override
  String taskProgressActiveDisconnected(int count) {
    return 'Background tasks · $count (disconnected)';
  }

  @override
  String get taskProgressQueued => 'Queued';

  @override
  String get taskProgressRunning => 'Running';

  @override
  String get taskProgressComplete => 'Complete';

  @override
  String get taskProgressFailed => 'Task failed';

  @override
  String get taskProgressPaused => 'Paused';

  @override
  String get taskProgressStopped => 'Stopped';

  @override
  String get taskProgressRejected => 'Rejected';

  @override
  String get taskProgressUnknown => 'Unknown status';

  @override
  String get taskProgressDisconnected => 'Disconnected';

  @override
  String taskProgressLastKnown(String status) {
    return 'Last known status: $status';
  }

  @override
  String taskProgressStage(int number, String status) {
    return 'Stage $number: $status';
  }

  @override
  String get searchSessionsHint => 'Search sessions';

  @override
  String get pinSession => 'Pin to top';

  @override
  String get unpinSession => 'Unpin';

  @override
  String get msgRetry => 'Retry';

  @override
  String get notifNewReplyTitle => 'New reply';

  @override
  String notifNewReplyBody(String room) {
    return '$room has a new reply';
  }
}
