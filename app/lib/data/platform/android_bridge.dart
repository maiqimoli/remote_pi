import 'dart:async';

import 'package:app/data/sync/sync_service.dart';
import 'package:app/domain/contracts/service.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Plan 72-B — Android foreground keep-alive. Started when the app leaves
/// the foreground so the Dart VM keeps its timers (WS ping, retry,
/// watchdog) running instead of being frozen by Doze. A no-op on every
/// other platform.
class KeepAliveService {
  static const _ch = MethodChannel('remotepi/keepalive');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> start() async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('start');
    } catch (e) {
      debugPrint('[keepalive] start failed: $e');
    }
  }

  static Future<void> stop() async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('stop');
    } catch (e) {
      debugPrint('[keepalive] stop failed: $e');
    }
  }
}

/// Shade-side confirm notifications (Plan 72-C). While the app is
/// backgrounded, Pi policy-confirm requests surface as heads-up
/// notifications with 允许/拒绝 actions; a decision ships the same
/// [ExtensionUiResponse] the in-app confirm sheet would send.
///
/// Single owner of the request-stream → notification mapping: the sheet
/// keeps the UI while foregrounded ([setForeground] drops any shade
/// notifications so the two never fight over the same ask).
class BackgroundConfirmBridge extends Service {
  final SyncService _sync;
  StreamSubscription<ExtensionUiRequest>? _sub;
  final Map<String, ExtensionUiRequest> _pending = {};
  bool _foreground = true;

  BackgroundConfirmBridge(this._sync) {
    _sub = _sync.extensionUiRequestStream.listen(_onRequest);
  }

  /// Wire the native → Dart decision callback. Call once at boot.
  void listen() {
    const ch = MethodChannel('remotepi/confirm');
    ch.setMethodCallHandler((call) async {
      if (call.method != 'onConfirmDecision') return;
      final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? const {};
      final id = args['id'] as String?;
      final confirmed = args['confirmed'] == true;
      if (id != null && id.isNotEmpty) _onDecision(id, confirmed);
      return null;
    });
  }

  /// True while resumed — the confirm sheet owns the UI then.
  void setForeground(bool value) {
    _foreground = value;
    if (value) {
      // The sheet replays pending frames via session_sync; drop our shade
      // notifications so the two never fight over the same ask.
      for (final id in _pending.keys.toList()) {
        ConfirmNotifications.cancel(id);
      }
      _pending.clear();
    }
  }

  void _onRequest(ExtensionUiRequest req) {
    if (req.method != ExtensionUiMethod.confirm) return;
    if (_foreground) return; // the sheet handles it
    _pending[req.id] = req;
    ConfirmNotifications.show(
      id: req.id,
      title: req.title ?? 'Remote Pi 确认',
      message: req.message ?? '确认执行操作？',
    );
  }

  void _onDecision(String id, bool confirmed) {
    final req = _pending.remove(id);
    ConfirmNotifications.cancel(id);
    // Even without the cached request (fresh engine), the id alone is
    // enough for the Pi extension to match the response.
    final resp = ExtensionUiResponse(
      id: req?.id ?? id,
      confirmed: confirmed,
    );
    _sync.respondExtensionUi(resp);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _pending.clear();
  }
}

class ConfirmNotifications {
  static const _ch = MethodChannel('remotepi/confirm');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> show({
    required String id,
    String? title,
    String? message,
  }) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('show', {'id': id, 'title': title, 'message': message});
    } catch (e) {
      debugPrint('[confirm-notif] show failed: $e');
    }
  }

  static Future<void> cancel(String id) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('cancel', {'id': id});
    } catch (e) {
      debugPrint('[confirm-notif] cancel failed: $e');
    }
  }
}

/// Shade-side message notifications (Plan 126 #6). Agent replies that land
/// while the app is backgrounded and the room is not the one on screen become
/// a per-room notification; the unread badge still owns the in-app signal.
///
/// Deliberately thin: no request/response round trip and no unread mutation.
class BackgroundMessageBridge extends Service {
  BackgroundMessageBridge(
    Stream<BackgroundAgentMessage> messages, {
    Future<String?> Function(String epk, String roomId)? resolveCwd,
  }) : _resolveCwd = resolveCwd {
    _sub = messages.listen(_onMessage);
  }

  StreamSubscription<BackgroundAgentMessage>? _sub;
  final Future<String?> Function(String epk, String roomId)? _resolveCwd;
  bool _foreground = true;

  /// True while the UI is in front. Wired from the app lifecycle.
  void setForeground(bool value) {
    _foreground = value;
  }

  Future<void> _onMessage(BackgroundAgentMessage m) async {
    if (_foreground) return; // the list badge is enough while looking
    // The frame carries no cwd, but the deeplink that opens the room on tap
    // matches rooms by cwd, so look it up from the cached room list.
    String? cwd;
    try {
      cwd = await _resolveCwd?.call(m.epk, m.room);
    } catch (e) {
      debugPrint('[msg-notif] cwd lookup failed: $e');
    }
    if (_foreground) return; // came back to the front while resolving
    MessageNotifications.show(
      id: MessageNotifications.idFor(m.epk, m.room),
      message: m.preview,
      cwd: cwd,
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sub = null;
  }
}

class MessageNotifications {
  static const _ch = MethodChannel('remotepi/message');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Stable per-room id: a second message replaces the first instead of
  /// stacking a wall of notifications.
  static String idFor(String epk, String room) => '$epk:$room';

  /// [cwd] is the room's working directory. Android puts it in the tap
  /// intent as `target_cwd`, which the activity hands to the existing
  /// deeplink path — that is what lands the user in the chat, not just in the
  /// app.
  static Future<void> show({
    required String id,
    String? title,
    String? message,
    String? cwd,
  }) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('show', {
        'id': id,
        'title': title,
        'message': message,
        'cwd': cwd,
      });
    } catch (e) {
      debugPrint('[msg-notif] show failed: $e');
    }
  }

  static Future<void> cancel(String id) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('cancel', {'id': id});
    } catch (e) {
      debugPrint('[msg-notif] cancel failed: $e');
    }
  }
}
