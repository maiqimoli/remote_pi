import 'package:flutter/services.dart';

import 'package:cockpit/app/core/utils/platform_kind.dart';

/// Plan 123 / L1 — hand a session directory over to the Remote Pi app.
///
/// The Android side (`MainActivity.openRemotePi`) starts the Remote Pi
/// activity with a `target_cwd` extra; that app matches the cwd against its
/// synced rooms (remote-pi app/lib/pairing/deeplink.dart) and opens the chat
/// bound to it. Only same-device hand-offs make sense: desktop Cockpit has no
/// such channel and returns false.
const MethodChannel _intentChannel = MethodChannel('cockpit/intent');

/// Target cwd the Remote Pi app handed to THIS app, or null when there is
/// none. Drains the pending value: a second call returns null until a new
/// hand-off arrives (onNewIntent).
Future<String?> takeRemotePiTarget() async {
  if (!isMobilePlatform) return null;
  try {
    return await _intentChannel.invokeMethod<String>('takeTarget');
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// True when the Remote Pi app was started, false when it is missing or the
/// hand-off is not supported on this platform.
Future<bool> openRemotePiSession(String cwd) async {
  if (!isMobilePlatform || cwd.isEmpty) return false;
  try {
    final started = await _intentChannel.invokeMethod<bool>('openRemotePi', {
      'cwd': cwd,
    });
    return started ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
