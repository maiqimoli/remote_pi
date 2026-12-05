// +4027 — TaskDismissalStore unit tests: durable restarts, 24h local-observation
// boundaries, bounded retention, and safe read/write failure handling.

import 'dart:convert';

import 'package:app/data/preferences/task_dismissal_store.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSecureStorage implements FlutterSecureStorage {
  _FakeSecureStorage({this.writeError = false, this.writeDelayMs = 0});

  final Map<String, String> values = {};
  bool writeError;
  final int writeDelayMs;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (writeDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: writeDelayMs));
    }
    if (writeError) throw StateError('write failure');
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.remove(key);

  @override
  Future<Map<String, String>> readAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.of(values);

  @override
  Future<void> deleteAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.clear();

  @override
  Future<bool> containsKey({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.containsKey(key);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

TaskProgressRun _terminal(String id) =>
    (id: id, status: TaskProgressStatus.failed, stages: const []);

TaskProgressRun _success(String id) =>
    (id: id, status: TaskProgressStatus.complete, stages: const []);

List<dynamic> _storedEntries(_FakeSecureStorage fake) {
  final raw = fake.values['prefs.task_dismissals'];
  if (raw == null) return const [];
  return (jsonDecode(raw) as Map)['entries'] as List<dynamic>;
}

void main() {
  group('TaskDismissalStore (+4027)', () {
    test(
      'legacy and mixed records survive restart; room restore skips clears',
      () async {
        final fake = _FakeSecureStorage();
        fake.values['prefs.task_dismissals'] = jsonEncode({
          'v': 1,
          'entries': [
            {
              'p': 'peer',
              'r': 'room',
              'i': 'hidden',
              'f': 1,
              'l': 1,
              'd': true,
              'extra': 4,
            },
            {
              'p': 'peer',
              'r': 'room',
              'i': 'mixed-clear',
              'f': 1,
              'l': 1,
              'd': true,
              'c': true,
            },
            {
              'p': 'peer',
              'r': 'room',
              'i': 'unknown',
              'f': 1,
              'l': 1,
              'd': true,
              'c': 'future',
            },
            {
              'p': 'peer',
              'r': 'room',
              'i': 'bad',
              'f': 1,
              'l': 1,
              'd': 'future',
            },
          ],
        });
        final runs = [
          'hidden',
          'mixed-clear',
          'unknown',
          'bad',
          'new-clear',
        ].map(_terminal).toList();
        final first = TaskDismissalStore(store: fake);
        await first.load();
        first.observeSnapshot('peer', 'room', runs);
        expect(first.clear('peer', 'room', 'new-clear'), isTrue);
        await Future<void>.delayed(Duration.zero);
        final restarted = TaskDismissalStore(store: fake);
        await restarted.load();
        restarted.observeSnapshot('peer', 'room', []);
        restarted.observeSnapshot('peer', 'room', runs);
        expect(restarted.hiddenCount('peer', 'room', runs), 2);
        restarted.restoreRoom('peer', 'room');
        expect(restarted.isDismissed('peer', 'room', 'hidden'), isFalse);
        expect(restarted.isDismissed('peer', 'room', 'bad'), isFalse);
        expect(restarted.isDismissed('peer', 'room', 'mixed-clear'), isTrue);
        expect(restarted.isDismissed('peer', 'room', 'new-clear'), isTrue);
        expect(restarted.isDismissed('other', 'room', 'new-clear'), isFalse);
        expect(restarted.isDismissed('peer', 'other', 'new-clear'), isFalse);
        expect(restarted.undoClear('peer', 'room', 'new-clear'), isTrue);
        expect(restarted.undoClear('peer', 'room', 'new-clear'), isFalse);
        restarted.observeSnapshot('peer', 'room', runs);
        expect(restarted.isDismissed('peer', 'room', 'new-clear'), isFalse);
        expect(restarted.isDismissed('peer', 'room', 'mixed-clear'), isTrue);
      },
    );

    test(
      'preview clear uses the existing schema and Undo restores the exact marker',
      () async {
        final fake = _FakeSecureStorage();
        var now = DateTime(2026, 1, 1);
        final store = TaskDismissalStore(store: fake, now: () => now);
        await store.load();
        store.observeSnapshot('peer', 'room', [_terminal('same-id')]);
        now = now.add(const Duration(minutes: 1));
        store.dismiss('peer', 'room', 'same-id');
        store.dismiss('peer', 'other', 'same-id');
        await Future<void>.delayed(Duration.zero);
        final before = fake.values['prefs.task_dismissals'];

        now = now.add(const Duration(hours: 2));
        expect(
          store.clearWithUndo('peer', 'room', 'same-id', fromPreview: false),
          isNull,
        );
        expect(
          store.clearWithUndo('peer', 'room', 'visible', fromPreview: true),
          isNull,
        );
        final undo = store.clearWithUndo(
          'peer',
          'room',
          'same-id',
          fromPreview: true,
        )!;
        await Future<void>.delayed(Duration.zero);
        final entries = _storedEntries(fake).cast<Map<String, dynamic>>();
        final tombstone = entries.singleWhere((entry) => entry['r'] == 'room');
        expect(tombstone['c'], isTrue);
        expect(tombstone['l'], now.millisecondsSinceEpoch);
        expect(
          entries.singleWhere((entry) => entry['r'] == 'other'),
          isNot(contains('c')),
        );
        expect(
          store.clearWithUndo('peer', 'room', 'same-id', fromPreview: true),
          isNull,
        );
        expect(undo(), isTrue);
        expect(undo(), isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(fake.values['prefs.task_dismissals'], before);
      },
    );

    test(
      'new successes become hidden on observation and survive restart',
      () async {
        final fake = _FakeSecureStorage();
        final store = TaskDismissalStore(store: fake);
        await store.load();
        final running = (
          id: 'live',
          status: TaskProgressStatus.running,
          stages: const <TaskProgressStage>[],
        );
        final initial = _success('initial');
        final live = _success('live');
        final failed = _terminal('failed');
        final stopped = (
          id: 'stopped',
          status: TaskProgressStatus.stopped,
          stages: failed.stages,
        );
        store.observeSnapshot('peer', 'room', [
          initial,
          running,
          failed,
          stopped,
        ]);
        expect(store.isHidden('peer', 'room', 'initial'), isTrue);
        expect(store.isDismissed('peer', 'room', 'live'), isFalse);
        expect(store.isDismissed('peer', 'room', 'failed'), isFalse);
        expect(store.isDismissed('peer', 'room', 'stopped'), isFalse);
        store.observeSnapshot('peer', 'room', [initial, live, failed, stopped]);
        expect(
          store.hiddenCount('peer', 'room', [initial, live, failed, stopped]),
          2,
        );
        expect(store.hiddenCount('peer', 'other', [initial, live]), 0);
        await Future<void>.delayed(Duration.zero);

        final restarted = TaskDismissalStore(store: fake);
        await restarted.load();
        expect(restarted.hiddenCount('peer', 'room', [initial, live]), 2);
      },
    );

    test(
      'legacy visible success migrates without replacing other markers',
      () async {
        final fake = _FakeSecureStorage();
        fake.values['prefs.task_dismissals'] =
            '{"v":1,"entries":['
            '{"p":"peer","r":"room","i":"legacy","f":1,"l":2,"d":false},'
            '{"p":"peer","r":"room","i":"hidden","f":1,"l":3,"d":true},'
            '{"p":"peer","r":"room","i":"cleared","f":1,"l":4,"d":true,"c":true},'
            '{"p":"peer","r":"other","i":"legacy","f":1,"l":2,"d":false}]}';
        final store = TaskDismissalStore(
          store: fake,
          now: () => DateTime.fromMillisecondsSinceEpoch(5),
        );
        await store.load();
        final runs = ['legacy', 'hidden', 'cleared'].map(_success).toList();
        expect(store.isDismissed('peer', 'room', 'legacy'), isFalse);
        expect(store.observeSnapshot('peer', 'room', runs), isTrue);
        expect(store.hiddenCount('peer', 'room', runs), 2);
        expect(store.isDismissed('peer', 'room', 'cleared'), isTrue);
        expect(store.isDismissed('peer', 'other', 'legacy'), isFalse);
        await Future<void>.delayed(Duration.zero);
        final entries = _storedEntries(fake);
        final migrated =
            entries.singleWhere((e) => e['r'] == 'room' && e['i'] == 'legacy')
                as Map;
        expect(migrated, containsPair('f', 1));
        expect(migrated, containsPair('l', 2));
        expect(migrated, containsPair('d', true));
        final hidden = entries.singleWhere((e) => e['i'] == 'hidden') as Map;
        expect(hidden, containsPair('f', 1));
        expect(hidden, containsPair('l', 3));
        final cleared = entries.singleWhere((e) => e['i'] == 'cleared') as Map;
        expect(cleared, containsPair('l', 4));
        expect(cleared, containsPair('c', true));
      },
    );

    test('dismissals survive an app restart with the same storage', () async {
      final fake = _FakeSecureStorage();
      final first = TaskDismissalStore(store: fake);
      await first.load();
      first.dismiss('peer', 'room', 'run-1');
      await Future<void>.delayed(Duration.zero);

      final second = TaskDismissalStore(store: fake);
      expect(second.hydrated, isFalse);
      await second.load();
      expect(second.hydrated, isTrue);
      expect(second.isDismissed('peer', 'room', 'run-1'), isTrue);
    });

    test('load is idempotent and observes only once', () async {
      final fake = _FakeSecureStorage();
      final store = TaskDismissalStore(store: fake);
      await store.load();
      await store.load();
      expect(store.hydrated, isTrue);
      expect(store.isDismissed('peer', 'room', 'run-1'), isFalse);
    });

    test('observeSnapshot before hydration is a no-op', () async {
      final fake = _FakeSecureStorage();
      final store = TaskDismissalStore(store: fake);
      expect(store.observeSnapshot('peer', 'room', [_terminal('a')]), isFalse);
      await store.load();
      expect(store.isDismissed('peer', 'room', 'a'), isFalse);
      expect(store.hiddenCount('peer', 'room', [_terminal('a')]), 0);
    });

    test('24h auto-clean boundary and no resurrection on replays', () async {
      var now = DateTime(2026, 1, 1, 12);
      final fake = _FakeSecureStorage();
      final store = TaskDismissalStore(store: fake, now: () => now);
      await store.load();

      expect(store.observeSnapshot('peer', 'room', [_terminal('a')]), isTrue);
      expect(store.isDismissed('peer', 'room', 'a'), isFalse);

      now = now.add(const Duration(hours: 23, minutes: 59));
      store.observeSnapshot('peer', 'room', [_terminal('a')]);
      expect(store.isDismissed('peer', 'room', 'a'), isFalse);

      now = now.add(const Duration(minutes: 1));
      store.observeSnapshot('peer', 'room', [_terminal('a')]);
      expect(store.isDismissed('peer', 'room', 'a'), isFalse); // exactly 24h

      now = now.add(const Duration(milliseconds: 1));
      expect(store.observeSnapshot('peer', 'room', [_terminal('a')]), isTrue);
      expect(store.isDismissed('peer', 'room', 'a'), isTrue);

      // Replays of the same snapshot never flip the record back.
      store.observeSnapshot('peer', 'room', [_terminal('a')]);
      expect(store.isDismissed('peer', 'room', 'a'), isTrue);
      await Future<void>.delayed(Duration.zero);

      final restarted = TaskDismissalStore(store: fake);
      await restarted.load();
      expect(restarted.isDismissed('peer', 'room', 'a'), isTrue);
    });

    test(
      'restoreRoom clears one room, resets the age, others untouched',
      () async {
        var now = DateTime(2026, 1, 1);
        final store = TaskDismissalStore(
          store: _FakeSecureStorage(),
          now: () => now,
        );
        await store.load();
        store.dismiss('peer', 'room-a', 'a1');
        store.dismiss('peer', 'room-b', 'b1');

        store.restoreRoom('peer', 'room-a');
        expect(store.isDismissed('peer', 'room-a', 'a1'), isFalse);
        expect(store.isDismissed('peer', 'room-b', 'b1'), isTrue);

        // The restored row starts a fresh 24h window when observed again.
        store.observeSnapshot('peer', 'room-a', [_terminal('a1')]);
        now = now.add(const Duration(hours: 23, minutes: 59));
        store.observeSnapshot('peer', 'room-a', [_terminal('a1')]);
        expect(store.isDismissed('peer', 'room-a', 'a1'), isFalse);
        now = now.add(const Duration(minutes: 1, milliseconds: 1));
        store.observeSnapshot('peer', 'room-a', [_terminal('a1')]);
        expect(store.isDismissed('peer', 'room-a', 'a1'), isTrue);
        // room-b was never re-observed; its record is untouched.
        expect(store.isDismissed('peer', 'room-b', 'b1'), isTrue);
      },
    );

    test(
      'records absent from snapshots expire after 24h, not before',
      () async {
        var now = DateTime(2026, 1, 1);
        final fake = _FakeSecureStorage();
        final store = TaskDismissalStore(store: fake, now: () => now);
        await store.load();
        store.observeSnapshot('peer', 'room', [_terminal('a')]);

        now = now.add(const Duration(hours: 23, minutes: 59));
        store.observeSnapshot('peer', 'room', []); // run disappeared
        await Future<void>.delayed(Duration.zero);
        expect(_storedEntries(fake), hasLength(1));

        now = now.add(const Duration(minutes: 1, milliseconds: 1));
        store.observeSnapshot('peer', 'room', []);
        await Future<void>.delayed(Duration.zero);
        expect(_storedEntries(fake), isEmpty);
      },
    );

    test('a missing or empty snapshot never evicts fresh records', () async {
      var now = DateTime(2026, 1, 1);
      final fake = _FakeSecureStorage();
      final store = TaskDismissalStore(store: fake, now: () => now);
      await store.load();
      store.dismiss('peer', 'room', 'a');
      store.dismiss('peer', 'room', 'b');

      // Empty snapshot right away: nothing is evicted.
      store.observeSnapshot('peer', 'room', []);
      await Future<void>.delayed(Duration.zero);
      expect(_storedEntries(fake), hasLength(2));
      now = now.add(const Duration(hours: 2));
      store.observeSnapshot('peer', 'room', []);
      expect(_storedEntries(fake), hasLength(2));
    });

    test(
      'hiddenCount counts dismissed rows present in the snapshot only',
      () async {
        final fake = _FakeSecureStorage();
        final store = TaskDismissalStore(store: fake);
        await store.load();
        store.dismiss('peer', 'room', 'live');
        store.dismiss('peer', 'room', 'stale');
        expect(
          store.hiddenCount('peer', 'room', [
            _terminal('live'),
            _terminal('fresh'),
          ]),
          1,
        );
        expect(store.hiddenCount('peer', 'room', []), 0);
        expect(
          store.hiddenCount('peer', 'room', [
            (id: 'live', status: TaskProgressStatus.queued, stages: const []),
          ]),
          0,
        );
      },
    );

    test('retention is bounded at 256 entries, oldest evicted first', () async {
      var now = DateTime(2026, 1, 1);
      final fake = _FakeSecureStorage();
      final store = TaskDismissalStore(store: fake, now: () => now);
      await store.load();
      for (var i = 0; i < 300; i++) {
        store.dismiss('peer', 'room', 'id-$i');
        now = now.add(const Duration(minutes: 1));
      }
      await Future<void>.delayed(Duration.zero);
      expect(_storedEntries(fake), hasLength(256));
      expect(store.isDismissed('peer', 'room', 'id-0'), isFalse);
      expect(store.isDismissed('peer', 'room', 'id-43'), isFalse);
      expect(store.isDismissed('peer', 'room', 'id-44'), isTrue);
      expect(store.isDismissed('peer', 'room', 'id-299'), isTrue);
    });

    test(
      'corrupted, wrong-version, and malformed payloads are dropped safely',
      () async {
        final fake = _FakeSecureStorage()
          ..values['prefs.task_dismissals'] = 'not-json{{';
        final broken = TaskDismissalStore(store: fake);
        await broken.load();
        expect(broken.hydrated, isTrue);
        expect(broken.isDismissed('peer', 'room', 'x'), isFalse);

        final wrong = _FakeSecureStorage()
          ..values['prefs.task_dismissals'] = '{"v":99,"entries":[]}';
        final store2 = TaskDismissalStore(store: wrong);
        await store2.load();
        expect(store2.isDismissed('peer', 'room', 'x'), isFalse);

        final mixed = _FakeSecureStorage()
          ..values['prefs.task_dismissals'] =
              '{"v":1,"entries":[{"p":1},'
              '{"p":"peer","r":"room","i":"ok","f":1,"l":1,"d":true}]}';
        final store3 = TaskDismissalStore(store: mixed);
        await store3.load();
        expect(store3.isDismissed('peer', 'room', 'ok'), isTrue);
      },
    );

    test(
      'write failures never throw; a later mutation persists the merged state',
      () async {
        final fake = _FakeSecureStorage(writeError: true);
        final store = TaskDismissalStore(store: fake);
        await store.load();
        store.dismiss('peer', 'room', 'a');
        await Future<void>.delayed(Duration.zero);
        expect(fake.values['prefs.task_dismissals'], isNull);

        fake.writeError = false;
        store.dismiss('peer', 'room', 'b');
        await Future<void>.delayed(Duration.zero);
        expect(_storedEntries(fake), hasLength(2));
      },
    );

    test('writes are serialized and never persist a stale snapshot', () async {
      final fake = _FakeSecureStorage(writeDelayMs: 30);
      final store = TaskDismissalStore(store: fake);
      await store.load();
      store.dismiss('peer', 'room', 'a');
      store.dismiss('peer', 'room', 'b');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(_storedEntries(fake), hasLength(2));
    });

    test('dismiss is deduped and replays do not rewrite the payload', () async {
      final fake = _FakeSecureStorage();
      final store = TaskDismissalStore(store: fake);
      await store.load();
      store.dismiss('peer', 'room', 'a');
      store.dismiss('peer', 'room', 'a');
      await Future<void>.delayed(Duration.zero);
      expect(_storedEntries(fake), hasLength(1));

      final raw = fake.values['prefs.task_dismissals'];
      final replayed = store.observeSnapshot('peer', 'room', [_terminal('a')]);
      // Last-seen was just written by dismiss; nothing changed.
      expect(replayed, isFalse);
      expect(fake.values['prefs.task_dismissals'], raw);
    });

    test('a dismissal recorded before hydration survives the merge', () async {
      final fake = _FakeSecureStorage()
        ..values['prefs.task_dismissals'] =
            '{"v":1,"entries":['
            '{"p":"peer","r":"room","i":"x","f":1,"l":1,"d":false},'
            '{"p":"peer","r":"room","i":"y","f":1,"l":1,"d":true}]}';
      final store = TaskDismissalStore(store: fake);
      store.dismiss('peer', 'room', 'x'); // pre-hydration
      await store.load();
      expect(store.isDismissed('peer', 'room', 'x'), isTrue);
      expect(store.isDismissed('peer', 'room', 'y'), isTrue);
    });
  });
}
