// Plan/125 — DraftStore durability across (epk, room) keys.

import 'dart:io';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/draft_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 25));

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('rp_draft_store_');
    await LocalBoxes.initForTest(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('save / peek / empty-delete, scoped by epk and room', () async {
    final store = DraftStore(LocalBoxes());
    expect(store.peek('epk1', 'main'), isNull);

    store.save('epk1', 'main', 'hello draft');
    await _settle();
    expect(store.peek('epk1', 'main'), 'hello draft');

    store.save('epk1', 'side', 'other room');
    store.save('epk2', 'main', 'other peer');
    await _settle();
    expect(store.peek('epk1', 'side'), 'other room');
    expect(store.peek('epk2', 'main'), 'other peer');
    expect(store.peek('epk2', 'side'), isNull);

    // Empty text deletes only that key.
    store.save('epk1', 'main', '');
    await _settle();
    expect(store.peek('epk1', 'main'), isNull);
    expect(store.peek('epk1', 'side'), 'other room');
  });

  test('peek survives a new DraftStore on the same boxes (process restart)', () async {
    final store = DraftStore(LocalBoxes());
    store.save('epk1', 'main', 'survives restart');
    await _settle();

    final revived = DraftStore(LocalBoxes());
    expect(revived.peek('epk1', 'main'), 'survives restart');
  });
}
