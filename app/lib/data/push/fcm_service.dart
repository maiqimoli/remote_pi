// Plan/36 DoD 5 — App-side FCM.
//
// Server half (Central `POST /push` + relay `notify_event` → push) is
// already landed. This file owns the client:
//
//   1. Firebase init from `android/app/google-services.json` (Android only;
//      no GoogleService-Info.plist in the repo → other platforms no-op).
//   2. Stable `device_id` (Hive) + FCM token → `register_push_token` on the
//      already-authenticated relay WS, re-sent on every Online transition
//      and on `onTokenRefresh`.
//   3. Foreground silence: `onMessage` never paints a banner — the in-app
//      WS already delivered the message, and the user is looking at the
//      room (or Home) anyway.
//   4. Tap (background / terminated) → resolve `room_id` against the local
//      session index + peer records (`push_routing.dart`) → open that
//      session. 0 matches → Home list; >1 → latest lastMessageAt wins.

import 'dart:async';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/records/session_index_record.dart';
import 'package:app/data/push/device_identity.dart';
import 'package:app/data/push/push_routing.dart';
import 'package:app/data/transport/channel.dart'; // IControlLink
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/domain/contracts/service.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Background isolate entry point. Must be a top-level function.
///
/// Notification-payload messages are painted by the system tray without
/// waking Dart. Data-only background messages land here; we intentionally
/// do nothing beyond a log — tap routing runs in the main isolate via
/// [FirebaseMessaging.onMessageOpenedApp] / `getInitialMessage`.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  debugPrint('[fcm] bg ${message.messageId} data=${message.data}');
}

class FcmService extends Service {
  FcmService({
    required ConnectionManager conn,
    required LocalBoxes boxes,
    required PairingStorage storage,
  }) : _conn = conn,
       _boxes = boxes,
       _storage = storage;

  final ConnectionManager _conn;
  final LocalBoxes _boxes;
  final PairingStorage _storage;

  final _openController = StreamController<PushSessionTarget>.broadcast();
  PushSessionTarget? _initialTarget;
  StreamSubscription<ConnectionStatus>? _statusSub;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _openedSub;
  String? _lastToken;
  bool _initialized = false;
  bool _bgRegistered = false;

  /// Tap targets resolved to a local session. Main-isolate UI listens.
  Stream<PushSessionTarget> get openTargets => _openController.stream;

  /// Cold-start tap (notification that launched the app). Consumed once.
  PushSessionTarget? takeInitialTarget() {
    final t = _initialTarget;
    _initialTarget = null;
    return t;
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    // No GoogleService-Info.plist, no macOS/Windows/Linux Firebase config
    // in the repo. Push is Android-only until those land.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      debugPrint('[fcm] skipped: non-android');
      return;
    }

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
    } catch (e) {
      debugPrint(
        '[fcm] initializeApp failed (missing google-services.json?): $e',
      );
      return;
    }

    if (!_bgRegistered) {
      _bgRegistered = true;
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    }

    final fm = FirebaseMessaging.instance;

    // POST_NOTIFICATIONS is already requested once at MainActivity boot
    // (plan 72-C). Do NOT prompt again here — Android 13+ would flash a
    // second dialog. Denied permission still allows token registration;
    // banners just stay hidden until the user grants it in Settings.

    // Foreground silence (plan/36 D).
    FirebaseMessaging.onMessage.listen((m) {
      debugPrint('[fcm] fg silenced ${messageIdOf(m)} data=${m.data}');
    });

    // Tap while backgrounded.
    _openedSub = FirebaseMessaging.onMessageOpenedApp.listen((m) {
      unawaited(_routeMessage(m));
    });

    // Tap while terminated — app was launched by the notification.
    try {
      final initial = await fm.getInitialMessage();
      if (initial != null) {
        final t = await _resolve(initial);
        if (t != null) _initialTarget = t;
      }
    } catch (e) {
      debugPrint('[fcm] getInitialMessage: $e');
    }

    // Token rotation → re-register.
    _tokenSub = fm.onTokenRefresh.listen((token) async {
      debugPrint('[fcm] token refresh (${token.length} chars)');
      _lastToken = token;
      await _tryRegister();
    });

    // getToken() can hit the network on first launch — do not block the
    // first frame on it. onTokenRefresh + statusStream will still register
    // once the token arrives.
    unawaited(() async {
      try {
        final token = await fm.getToken();
        if (token != null && token.isNotEmpty) {
          _lastToken = token;
          await _tryRegister();
        }
      } catch (e) {
        debugPrint('[fcm] getToken: $e');
      }
    }());

    // Every Online transition (first connect, reconnect, switch peer)
    // replays register_push_token — the UPSERT is idempotent, and a fresh
    // pairing or relay restart must not leave a stale/no token row.
    _statusSub = _conn.statusStream.listen((s) {
      if (s is! StatusOnline) return;
      unawaited(_tryRegister());
    });
  }

  Future<void> _tryRegister() async {
    final token = _lastToken;
    if (token == null || token.isEmpty) return;
    final s = _conn.status;
    if (s is! StatusOnline) return;
    final ch = s.channel;
    if (ch is! IControlLink) return;
    // Same cast pattern as ConnectionManager._watchControl: IControlLink is
    // not a subtype of IChannel, so `is` does not promote here.
    final link = ch as IControlLink;
    try {
      final deviceId = await ensureDeviceId(_boxes);
      link.sendControl(
        registerPushTokenFrame(deviceId: deviceId, fcmToken: token),
      );
      debugPrint('[fcm] register_push_token sent (device=$deviceId)');
    } catch (e) {
      debugPrint('[fcm] register failed: $e');
    }
  }

  /// Resolve a push payload's `room_id` and emit an open-target.
  /// Unresolvable room → Home list (no crash, no wrong chat).
  Future<void> _routeMessage(RemoteMessage m) async {
    final t = await _resolve(m);
    if (t == null) {
      debugPrint('[fcm] tap: no local match for room=${roomIdOf(m)}');
      return;
    }
    _openController.add(t);
  }

  Future<PushSessionTarget?> _resolve(RemoteMessage m) async {
    final roomId = roomIdOf(m);
    if (roomId.isEmpty) return null;
    final sessions = <SessionIndexRecord>[];
    final box = _boxes.sessionsIndexBox();
    for (final k in box.keys) {
      final r = box.get(k);
      if (r is Map) {
        try {
          sessions.add(
            SessionIndexRecord.fromJson(r.cast<String, dynamic>()),
          );
        } catch (_) {
          // Corrupt row — skip; push_routing still matches via peers.
        }
      }
    }
    final peers = await _storage.listPeers();
    final targets = resolvePushTargets(
      roomId,
      sessions: sessions,
      peers: peers,
    );
    if (targets.isEmpty) return null;
    if (targets.length == 1) return targets.first;
    // Rare: same room_id on two paired Pis. Prefer the session the user
    // last touched (latest lastMessageAt); otherwise the first match.
    final byKey = <String, DateTime?>{
      for (final s in sessions) '${s.epk}:${s.roomId}': s.lastMessageAt,
    };
    final ranked = [...targets]..sort((a, b) {
      final ta = byKey[a.key];
      final tb = byKey[b.key];
      if (ta == null && tb == null) return 0;
      if (ta == null) return 1;
      if (tb == null) return -1;
      return tb.compareTo(ta); // newest first
    });
    return ranked.first;
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _tokenSub?.cancel();
    _openedSub?.cancel();
    unawaited(_openController.close());
    super.dispose();
  }
}

String roomIdOf(RemoteMessage m) {
  final raw = m.data['room_id'] ?? m.data['roomId'];
  if (raw == null) return '';
  return raw is String ? raw : raw.toString();
}

String messageIdOf(RemoteMessage m) => m.messageId ?? '';
