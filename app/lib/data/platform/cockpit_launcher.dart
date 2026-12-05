import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Plan 123 / E1 — hand a session directory over to the Cockpit app.
///
/// Mirrors Cockpit's `remote_pi_launcher.dart` (which starts THIS app with a
/// `target_cwd` extra): here we start Cockpit's MainActivity with the same
/// extra so it focuses the remote workspace bound to [cwd]. Only meaningful on
/// the same Android device; every other platform reports [supported] == false.
class CockpitLauncher {
  static const _ch = MethodChannel('remotepi/cockpit');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// True when Cockpit was started, false when it is missing (or cannot be
  /// started). Never throws.
  static Future<bool> openWorkspace(String cwd) async {
    if (!supported || cwd.isEmpty) return false;
    try {
      final ok = await _ch.invokeMethod<bool>('openCockpit', {'cwd': cwd});
      return ok ?? false;
    } catch (e) {
      debugPrint('[cockpit] open failed: $e');
      return false;
    }
  }
}
