// Plan/36 — stable per-install device id for push registration.
//
// Generated once on first launch and persisted in the durable `device` Hive
// box, so token rotation (FCM onTokenRefresh) reuses the same device row and
// a reinstall naturally gets a new identity.

import 'dart:math';

import 'package:app/data/local/boxes.dart';

const String kDeviceIdKey = 'device_id';

/// Returns the persisted device id, generating a UUID v4 on first call.
Future<String> ensureDeviceId(LocalBoxes boxes) async {
  final box = boxes.deviceBox();
  final existing = box.get(kDeviceIdKey);
  if (existing is String && existing.isNotEmpty) return existing;
  final id = newDeviceId();
  await box.put(kDeviceIdKey, id);
  return id;
}

/// Fresh random UUID v4 (lowercase, canonical 8-4-4-4-12).
String newDeviceId() {
  final rnd = Random.secure();
  final b = List<int>.generate(16, (_) => rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // RFC 4122 variant
  String hex(int start, int end) => b
      .sublist(start, end)
      .map((x) => x.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}
