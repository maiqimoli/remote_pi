import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Plan/93 — display name of THIS device, for the label under bubbles sent
/// from this App. Resolved once per process through `remotepi/device` on
/// Android; every other platform, and a device without a name, stay null so
/// the label falls back to a platform name. Local only: the name is never
/// sent to the Relay, the Pi or another client.
class DeviceDisplayName {
  DeviceDisplayName._();

  static const _channel = MethodChannel('remotepi/device');

  /// The resolved name, or null while unknown / unavailable.
  static final ValueNotifier<String?> name = ValueNotifier<String?>(null);

  static Future<void>? _resolving;

  /// Idempotent — every caller shares the first read.
  static Future<void> resolve() => _resolving ??= _read();

  static Future<void> _read() async {
    final value = await _platformName();
    final name_ = (value ?? '').trim();
    name.value = name_.isEmpty ? null : name_;
  }

  static Future<String?> _platformName() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _channel.invokeMethod<String>('displayName');
    } on MissingPluginException {
      // No native side (tests, older engine): the label falls back.
      return null;
    } on PlatformException catch (e) {
      debugPrint('[device-name] unavailable: ${e.code}');
      return null;
    }
  }

  /// Test seam — forget the cached read so the next [resolve] asks again.
  @visibleForTesting
  static void debugReset() {
    _resolving = null;
    name.value = null;
  }
}
