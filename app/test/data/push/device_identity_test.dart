// Plan/36 — device id + push routing unit tests.
import 'dart:io';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/push/device_identity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('rp_v2_device_');
    await LocalBoxes.initForTest(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('newDeviceId is a canonical UUID v4', () {
    final id = newDeviceId();
    final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    expect(re.hasMatch(id), isTrue, reason: id);
  });

  test('ensureDeviceId generates once then returns the persisted id', () async {
    final boxes = LocalBoxes();
    final a = await ensureDeviceId(boxes);
    final b = await ensureDeviceId(boxes);
    expect(a, b);
    expect(boxes.deviceBox().get(kDeviceIdKey), a);
  });

  test('device id survives a box re-open (durable)', () async {
    final id = await ensureDeviceId(LocalBoxes());
    await Hive.close();
    await LocalBoxes.initForTest(dir.path);
    expect(await ensureDeviceId(LocalBoxes()), id);
  });
}
