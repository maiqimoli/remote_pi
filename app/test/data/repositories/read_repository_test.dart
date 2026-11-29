// Plan/31 — read repos project the DB reactively. Write to a box → the watch
// stream emits the updated list (incremental projection).

import 'dart:async';
import 'dart:io';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/local/records/runtime_record.dart';
import 'package:app/data/local/records/session_index_record.dart';
import 'package:app/data/repositories/home_read_repository.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

int _c = 0;
late Directory _dir;

MessageRecord _msg(int seq, String id, String text) => MessageRecord(
  id: id,
  seq: seq,
  role: MsgRole.user,
  text: text,
  ts: DateTime.fromMillisecondsSinceEpoch(seq + 1),
);

class _OpenGate {
  final requested = Completer<void>();
  final result = Completer<Box<dynamic>>();
}

class _GatedBoxes extends LocalBoxes {
  final gates = <String, _OpenGate>{};

  _OpenGate gate(String room) => gates.putIfAbsent(room, _OpenGate.new);

  @override
  Future<Box<dynamic>> msgsBox(String epk, String roomId) {
    final opening = gate(roomId);
    opening.requested.complete();
    return opening.result.future;
  }
}

/// Observe both attachment and work below the repository stream. A canceled
/// consumer can hide a leak even while the box still publishes to the reader.
class _WatchProbe implements Box<dynamic> {
  _WatchProbe(this.box);

  final Box<dynamic> box;
  StreamSubscription<BoxEvent>? _source;
  int attachments = 0;
  int active = 0;
  int delivered = 0;
  int snapshots = 0;
  StateError? cancelFailure;

  @override
  Iterable<dynamic> get keys {
    snapshots++;
    return box.keys;
  }

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      box.get(key, defaultValue: defaultValue);

  @override
  Stream<BoxEvent> watch({dynamic key}) {
    late final StreamController<BoxEvent> events;
    events = StreamController<BoxEvent>(
      onListen: () {
        attachments++;
        active++;
        _source = box.watch(key: key).listen((event) {
          delivered++;
          events.add(event);
        });
      },
      onCancel: () async {
        await dispose();
        active--;
        final failure = cancelFailure;
        if (failure != null) throw failure;
      },
    );
    return events.stream;
  }

  Future<void> dispose() async {
    await _source?.cancel();
    _source = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _drainEvents() => Future<void>.delayed(Duration.zero);

void main() {
  setUpAll(() async {
    _dir = Directory.systemTemp.createTempSync('rp_v2_read_');
    await LocalBoxes.initForTest(_dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await _dir.delete(recursive: true);
  });

  test(
    'watchMessages emits the current snapshot then updates on write',
    () async {
      final boxes = LocalBoxes();
      final repo = SessionReadRepository(boxes);
      final epk = 'epk_read_${++_c}';
      final box = await boxes.msgsBox(epk, 'main');
      await box.put(0, _msg(0, 'a', 'first').toJson());

      final stream = repo.watchMessages(epk, 'main');
      final emissions = <List<MessageRecord>>[];
      final sub = stream.listen(emissions.add);

      await Future<void>.delayed(Duration.zero);
      expect(emissions.last, hasLength(1));
      expect(emissions.last.first.text, 'first');

      // Incremental update: a single new row → next emit has both, ordered.
      await box.put(1, _msg(1, 'b', 'second').toJson());
      await Future<void>.delayed(Duration.zero);
      expect(emissions.last, hasLength(2));
      expect(emissions.last.map((m) => m.text), ['first', 'second']);

      await sub.cancel();
    },
  );

  group('Plan 113 message subscription', () {
    const epk = 'd2xjLWVway0xMTM=';
    const timeout = Duration(seconds: 3);

    Future<_WatchProbe> probe(String room) async {
      final probe = _WatchProbe(await LocalBoxes().msgsBox(epk, room));
      addTearDown(probe.dispose);
      return probe;
    }

    test('cancel during open does not attach or read the old box', () async {
      const room = 'cancel-pending';
      final box = await probe(room);
      final boxes = _GatedBoxes();
      final opening = boxes.gate(room);
      final received = <List<MessageRecord>>[];
      final sub = SessionReadRepository(
        boxes,
      ).watchMessages(epk, room).listen(received.add);
      await opening.requested.future.timeout(timeout);
      await sub.cancel().timeout(timeout); // Must not wait for an I/O result.
      opening.result.complete(box);
      await _drainEvents();
      await box.box.put(0, _msg(0, 'late', 'old room write').toJson());
      await _drainEvents();
      expect(
        (box.attachments, box.active, box.snapshots, box.delivered),
        (0, 0, 0, 0),
      );
      expect(received, isEmpty);
    });

    test('cancel after attachment removes the Hive listener', () async {
      const room = 'cancel-active';
      final box = await probe(room);
      final boxes = _GatedBoxes();
      final opening = boxes.gate(room);
      final received = <List<MessageRecord>>[];
      final sub = SessionReadRepository(
        boxes,
      ).watchMessages(epk, room).listen(received.add);
      addTearDown(sub.cancel);
      await opening.requested.future.timeout(timeout);
      opening.result.complete(box);
      await _drainEvents();
      expect(received, [isEmpty]);
      expect(box.active, 1);
      await sub.cancel().timeout(timeout);
      await box.box.put(0, _msg(0, 'late', 'old room write').toJson());
      await _drainEvents();
      expect((box.attachments, box.active, box.delivered), (1, 0, 0));
      expect(received, hasLength(1));
    });

    test(
      'switch A to B while A opens; only B gets snapshot and edits',
      () async {
        const roomA = 'switch-a';
        const roomB = 'switch-b';
        final a = await probe(roomA);
        final b = await probe(roomB);
        await b.box.put(3, _msg(3, 'third', 'third').toJson());
        await b.box.put(1, _msg(1, 'first', 'first').toJson());
        final boxes = _GatedBoxes();
        final repo = SessionReadRepository(boxes);
        final openingA = boxes.gate(roomA);
        final openingB = boxes.gate(roomB);
        final old = <List<MessageRecord>>[];
        final current = <List<String?>>[];
        final subA = repo.watchMessages(epk, roomA).listen(old.add);
        addTearDown(subA.cancel);
        await openingA.requested.future.timeout(timeout);
        await subA.cancel().timeout(timeout);
        final subB = repo.watchMessages(epk, roomB).listen((rows) {
          current.add([for (final row in rows) row.text]);
        });
        addTearDown(subB.cancel);
        await openingB.requested.future.timeout(timeout);
        openingB.result.complete(b);
        await _drainEvents();
        expect(b.active, 1);

        openingA.result.complete(
          a,
        ); // Old open finishes after B is already live.
        await _drainEvents();
        await a.box.put(0, _msg(0, 'late', 'old room write').toJson());
        await b.box.put(2, _msg(2, 'second', 'second').toJson());
        await _drainEvents();
        await b.box.put(2, _msg(2, 'second', 'updated').toJson());
        await _drainEvents();
        await b.box.delete(1);
        await _drainEvents();
        expect(current, [
          ['first', 'third'],
          ['first', 'second', 'third'],
          ['first', 'updated', 'third'],
          ['updated', 'third'],
        ]);
        expect(old, isEmpty);
        expect(
          (a.attachments, a.active, a.snapshots, a.delivered),
          (0, 0, 0, 0),
        );
        expect((b.attachments, b.snapshots, b.delivered), (1, 1, 3));
        await subB.cancel().timeout(timeout);
        expect(b.active, 0);
      },
    );

    for (final cancelFirst in [false, true]) {
      test(
        'failed open reports only to a live listener (cancel=$cancelFirst)',
        () async {
          const room = 'failed-open';
          final boxes = _GatedBoxes();
          final opening = boxes.gate(room);
          final received = <List<MessageRecord>>[];
          final errors = <(Object, StackTrace)>[];
          var done = false;
          final sub = SessionReadRepository(boxes)
              .watchMessages(epk, room)
              .listen(
                received.add,
                onError: (Object error, StackTrace stack) =>
                    errors.add((error, stack)),
                onDone: () => done = true,
              );
          addTearDown(sub.cancel);
          await opening.requested.future.timeout(timeout);
          if (cancelFirst) await sub.cancel().timeout(timeout);
          final failure = const FileSystemException('fixture: open rejected');
          final stack = StackTrace.current;
          opening.result.completeError(failure, stack);
          await _drainEvents();
          expect(received, isEmpty);
          if (cancelFirst) {
            expect(errors, isEmpty);
          } else {
            expect(errors, hasLength(1));
            expect(errors.single.$1, same(failure));
            expect(errors.single.$2, same(stack));
          }
          expect(done, !cancelFirst);
        },
      );
    }

    test(
      'failed detach is returned to the cancel caller, not the stream',
      () async {
        const room = 'failed-detach';
        final box = await probe(room);
        final failure = StateError('fixture: detach failed after cleanup');
        box.cancelFailure = failure;
        final boxes = _GatedBoxes();
        final opening = boxes.gate(room);
        final received = <List<MessageRecord>>[];
        final sub = SessionReadRepository(
          boxes,
        ).watchMessages(epk, room).listen(received.add);
        await opening.requested.future.timeout(timeout);
        opening.result.complete(box);
        await _drainEvents();
        expect(box.active, 1);
        await expectLater(
          sub.cancel().timeout(timeout),
          throwsA(same(failure)),
        );
        await box.box.put(0, _msg(0, 'late', 'old room write').toJson());
        await _drainEvents();
        expect((box.attachments, box.active, box.delivered), (1, 0, 0));
        expect(received, hasLength(1));
      },
    );
  });

  test('watchRuntime reflects writes for the (epk, room) key', () async {
    final boxes = LocalBoxes();
    final repo = SessionReadRepository(boxes);
    final epk = 'epk_rt_${++_c}';
    final got = <RuntimeRecord>[];
    final sub = repo.watchRuntime(epk, 'main').listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect(got.last.connection, RuntimeConnection.connecting); // default

    await boxes.runtimeBox().put(
      LocalBoxes.sessionKey(epk, 'main'),
      const RuntimeRecord(
        connection: RuntimeConnection.online,
        presence: RuntimePresence.alive,
      ).toJson(),
    );
    await Future<void>.delayed(Duration.zero);
    expect(got.last.connection, RuntimeConnection.online);
    expect(got.last.presence, RuntimePresence.alive);
    await sub.cancel();
  });

  test('watchSessions emits the session index reactively', () async {
    final boxes = LocalBoxes();
    final repo = HomeReadRepository(boxes);
    final epk = 'epk_idx_${++_c}';
    final got = <List<SessionIndexRecord>>[];
    final sub = repo.watchSessions().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    final initialCount = got.last.length;

    await boxes.sessionsIndexBox().put(
      '$epk:main',
      SessionIndexRecord(
        epk: epk,
        roomId: 'main',
        status: SessionActivity.working,
      ).toJson(),
    );
    await Future<void>.delayed(Duration.zero);
    expect(got.last.length, initialCount + 1);
    expect(
      got.last.where((r) => r.epk == epk).single.status,
      SessionActivity.working,
    );
    await sub.cancel();
  });
}
