// LOCAL(20261113-4) — UnreadStore unit tests.
import 'dart:io';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('rp_v2_unread_');
    await LocalBoxes.initForTest(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('record accumulates count, truncates preview, fires changes', () async {
    final store = UnreadStore(LocalBoxes());
    final events = <void>[];
    final sub = store.changes.listen(events.add);
    await store.record('epk1', 'roomA', 'hello');
    await store.record('epk1', 'roomA', 'x' * 120);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final rec = store.get('epk1', 'roomA')!;
    expect(rec.count, 2);
    expect(rec.preview.length, 80);
    expect(events.length, 2);
    await sub.cancel();
  });

  test('clear removes the record; clear of missing key is a no-op', () async {
    final store = UnreadStore(LocalBoxes());
    await store.record('epk1', 'roomB', 'bye');
    await store.clear('epk1', 'roomB');
    expect(store.get('epk1', 'roomB'), isNull);
    await store.clear('epk1', 'roomB'); // idempotent
    expect(store.get('epk1', 'roomB'), isNull);
  });

  test('records survive a box re-open (durable)', () async {
    final store = UnreadStore(LocalBoxes());
    await store.record('epk2', 'roomC', 'persist me');
    await Hive.close();
    await LocalBoxes.initForTest(dir.path);
    final store2 = UnreadStore(LocalBoxes());
    expect(store2.get('epk2', 'roomC')!.preview, 'persist me');
    expect(store2.get('epk2', 'roomC')!.count, 1);
    await store2.clear('epk2', 'roomC');
  });
}
