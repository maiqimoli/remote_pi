// Plan/31 — SyncService is the single DB writer. Drives it through a fake
// channel adopted into a real ConnectionManager and asserts box contents.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/local/records/session_index_record.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_events.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _FakeChannel implements IChannel, IControlLink {
  final _ctrl = StreamController<ServerMessage>.broadcast();
  final _control = StreamController<ControlInbound>.broadcast();

  /// LOCAL(20261113-4): background-room frames (unread feed).
  final _bgCtrl = StreamController<BackgroundMessage>.broadcast();
  @override
  Stream<BackgroundMessage> get backgroundMessages => _bgCtrl.stream;

  final List<ClientMessage> sent = [];
  final userRooms = <String>[];
  String activeRoom = 'main';
  void setActiveRoom(String room) => activeRoom = room;
  /// LOCAL(20261214-126): the demux needs the lifecycle flag, otherwise the
  /// open room's replies never reach the background lane.
  bool? uiForeground;
  void setUiForeground(bool value) => uiForeground = value;
  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;
  @override
  Stream<ControlInbound> get controlFrames => _control.stream;
  bool failUserWrite = false;
  final userWriteStarted = Completer<void>();
  Completer<void>? userWriteGate;
  @override
  Future<void> send(ClientMessage msg) async {
    sent.add(msg);
    if (msg is UserMessage) {
      userRooms.add(activeRoom);
      if (!userWriteStarted.isCompleted) userWriteStarted.complete();
      final gate = userWriteGate;
      if (gate != null) await gate.future;
      if (failUserWrite) throw StateError('simulated closed WebSocket sink');
    }
  }

  @override
  void sendControl(Map<String, dynamic> json) {}
  @override
  Future<void> close() async {
    await _ctrl.close();
    await _control.close();
  }

  void push(ServerMessage m) => _ctrl.add(m);
  void pushControl(ControlInbound m) => _control.add(m);

  /// LOCAL(20261113-4): inject a background-room frame.
  void pushBackground(BackgroundMessage m) => _bgCtrl.add(m);

  /// LOCAL(20261113-9): replay a reconnect — re-emit the SAME channel as a
  /// fresh StatusOnline, mirroring ConnectionManager.adopt → _emit.
  void emitStatusOnline() => onOnline?.call();

  /// Set by the manager when this channel is adopted.
  void Function()? onOnline;
}

class _GatedSendBoxes extends LocalBoxes {
  final entered = Completer<void>();
  final release = Completer<void>();
  bool armed = false;
  bool gatePut = false;
  bool gateAfterCommit = false;

  @override
  Future<Box<dynamic>> msgsBox(String epk, String roomId) async {
    if (armed && roomId == 'main') {
      armed = false;
      if (gatePut) {
        return _WriteGateBox(await super.msgsBox(epk, roomId), this);
      }
      entered.complete();
      await release.future;
    }
    return super.msgsBox(epk, roomId);
  }
}

class _WriteGateBox implements Box<dynamic> {
  _WriteGateBox(this.delegate, this.gate);
  final Box<dynamic> delegate;
  final _GatedSendBoxes gate;
  @override
  Iterable<dynamic> get keys => delegate.keys;
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      delegate.get(key, defaultValue: defaultValue);
  @override
  Future<void> put(dynamic key, dynamic value) async {
    if (gate.entered.isCompleted) return delegate.put(key, value);
    if (gate.gateAfterCommit) await delegate.put(key, value);
    gate.entered.complete();
    await gate.release.future;
    if (!gate.gateAfterCommit) await delegate.put(key, value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReplayProbeBoxes extends LocalBoxes {
  _ReplayBoxProbe? armed;

  @override
  Future<Box<dynamic>> msgsBox(String epk, String roomId) async {
    final probe = armed;
    if (probe != null && roomId == 'main') {
      armed = null;
      return probe;
    }
    return super.msgsBox(epk, roomId);
  }
}

class _ReplayBoxProbe implements Box<dynamic> {
  _ReplayBoxProbe(
    this.box,
    this.count, {
    required this.changed,
    this.beforePut,
    this.afterDelete,
  });
  final Box<dynamic> box;
  final int count;
  final bool changed;
  final Future<void> Function(int key)? beforePut;
  final Future<void> Function(int key)? afterDelete;
  final comparedOrWritten = Completer<void>();
  int writes = 0;
  @override
  Iterable<dynamic> get keys => box.keys;
  @override
  Iterable<dynamic> get values => box.values;
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) {
    if (!changed && key == count - 1 && !comparedOrWritten.isCompleted) {
      comparedOrWritten.complete();
    }
    return box.get(key, defaultValue: defaultValue);
  }

  @override
  Future<void> put(dynamic key, dynamic value) async {
    writes++;
    if (beforePut != null) await beforePut!(key as int);
    await box.put(key, value);
    if (changed && key == count - 1) comparedOrWritten.complete();
  }

  @override
  Future<void> delete(dynamic key) async {
    writes++;
    await box.delete(key);
    if (afterDelete != null) await afterDelete!(key as int);
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) => box.watch(key: key);
  @override
  bool containsKey(dynamic key) => box.containsKey(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage extends PairingStorage {
  @override
  Future<List<PeerRecord>> listPeers() async => const [];
}

// Cross-production mapper frame snapshot (existing optional wire id).
const _productionMapperFrames =
    r'''[{"type":"session_history","events":[{"ts":1700000000000,"type":"user_input","id":"sync_1700000000000","text":"do this"},{"ts":1700000000100,"type":"agent_message","id":"error_opaque-turn-a","in_reply_to":"sync_1700000000000","text":"Provider rejected this request (content blocked)."}]},{"type":"session_history","events":[{"ts":1700000001000,"type":"user_input","id":"sync_1700000001000","text":"do this"},{"ts":1700000001100,"type":"agent_message","in_reply_to":"sync_1700000001000","text":"Useful partial output"},{"ts":1700000001100,"type":"agent_message","in_reply_to":"sync_1700000001000","text":"💭 Useful reasoning","kind":"thinking"},{"ts":1700000001100,"type":"tool_request","tool_call_id":"tc_failure","tool":"bash","args":{"command":"ls"}},{"ts":1700000001100,"type":"agent_message","id":"error_opaque-turn-b","in_reply_to":"sync_1700000001000","text":"Provider rejected this request (content blocked)."}]},{"type":"session_history","events":[{"ts":1700000002000,"type":"user_input","id":"sync_1700000002000","text":"do this"},{"ts":1700000002100,"type":"agent_message","in_reply_to":"sync_1700000002000","text":"Provider rejected this request (content blocked)."}]}]''';

int _counter = 0;

late Directory _dir;

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

RoomMetaUpdated _workingMeta(
  String epk,
  bool working, {
  String room = 'main',
}) => RoomMetaUpdated(
  peer: epk,
  roomId: room,
  working: working,
  hasModel: false,
  hasThinking: false,
);

Future<void> _nextRoom(
  ConnectionManager conn,
  String room,
  bool Function(RoomInfo room) matches,
) async {
  await conn.roomsStream
      .firstWhere((peers) {
        return peers.values
            .expand((rooms) => rooms)
            .any((info) => info.roomId == room && matches(info));
      })
      .timeout(const Duration(seconds: 2));
}

void main() {
  setUpAll(() async {
    _dir = Directory.systemTemp.createTempSync('rp_v2_sync_');
    await LocalBoxes.initForTest(_dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await _dir.delete(recursive: true);
  });

  Future<
    ({
      ConnectionManager conn,
      _FakeChannel ch,
      SyncService sync,
      String epk,
      UnreadStore unread,
    })
  >
  setup({
    Duration pendingSendTimeout = const Duration(seconds: 20),
    LocalBoxes? sendBoxes,
  }) async {
    final ch = _FakeChannel();
    final conn = ConnectionManager(
      factory: (_, _) async => ch,
      storage: _FakeStorage(),
      emitDebounce: Duration.zero,
    );
    final boxes = sendBoxes ?? LocalBoxes();
    final unread = UnreadStore(boxes);
    final sync = SyncService(
      conn,
      boxes,
      unread,
      pendingSendTimeout: pendingSendTimeout,
    );
    // Real peers are canonical base64. Raw counter strings can decode to the
    // same identity and leak durable state between otherwise fresh fixtures.
    final epk = base64UrlEncode(utf8.encode('epk_sync_${++_counter}'));
    conn.adopt(
      ch,
      PeerRecord(
        remoteEpk: epk,
        sessionName: 'Pi',
        relayUrl: 'ws://localhost',
        pairedAt: '2026-01-01T00:00:00Z',
      ),
    );
    await _settle(); // _onlineActivated → activate(epk) settles
    // LOCAL(20261113-9): let the test drive reconnect replays on the same
    // channel (mirrors adopt → _emit(StatusOnline)).
    ch.onOnline = () => conn.adopt(
      ch,
      PeerRecord(
        remoteEpk: epk,
        sessionName: 'Pi',
        relayUrl: 'ws://localhost',
        pairedAt: '2026-01-01T00:00:00Z',
      ),
    );
    return (conn: conn, ch: ch, sync: sync, epk: epk, unread: unread);
  }

  group('Plan 115 task progress', () {
    SessionSync latest(_FakeChannel channel) =>
        channel.sent.whereType<SessionSync>().last;

    TaskProgressSnapshot snapshot({
      String room = 'main',
      String session = 'session-1',
      String? reply,
      List<String> states = const ['running'],
    }) => TaskProgressSnapshot.fromJson({
      'room': room,
      'session_id': session,
      'in_reply_to': ?reply,
      'runs': [
        for (var i = 0; i < states.length; i++)
          {'id': 'run-$i', 'state': states[i]},
      ],
    });

    PeerRecord peer(String epk) => PeerRecord(
      remoteEpk: epk,
      sessionName: 'Pi',
      relayUrl: 'ws://localhost',
      pairedAt: '2026-01-01T00:00:00Z',
    );

    test(
      'only the latest opted-in reply and confirmed room/session can mutate the view',
      () async {
        final s = await setup();
        addTearDown(() {
          s.sync.dispose();
          s.conn.dispose();
        });
        final view = s.sync.taskProgress;
        var notifications = 0;
        view.addListener(() => notifications++);
        s.sync.requestSync();
        final first = latest(s.ch);
        s.sync.requestSync();
        final newest = latest(s.ch);
        expect(newest.taskProgressRoom, 'main');
        expect(newest.id, isNot(first.id));
        s.ch.push(snapshot(reply: first.id));
        s.ch.push(snapshot(reply: newest.id, room: 'not-main'));
        s.ch.push(snapshot(states: ['complete']));
        await _settle();
        expect(view.value, isNull);
        s.ch.push(snapshot(reply: newest.id));
        await _settle();
        expect(view.value!.runs.single.status, TaskProgressStatus.running);
        s.ch.push(snapshot(reply: newest.id, states: ['complete']));
        s.ch.push(snapshot(session: 'alternate', states: []));
        s.ch.push(snapshot(room: 'not-main', states: []));
        s.ch.push(snapshot());
        await _settle();
        expect(notifications, 1);
        s.ch.push(snapshot(states: ['partial']));
        await _settle();
        expect(view.value!.runs.single.status, TaskProgressStatus.unknown);
        expect(notifications, 2);
        s.ch.push(snapshot(states: []));
        s.ch.push(snapshot(states: []));
        await _settle();
        expect(view.value!.peer, s.epk);
        expect(view.value!.room, 'main');
        expect(view.value!.runs, isEmpty);
        expect(notifications, 3);
        s.ch.push(snapshot(states: ['rejected']));
        await _settle();
        expect(view.value!.runs.single.status, TaskProgressStatus.rejected);
      },
    );

    test(
      'loss freezes only the display; reconnect and replacement revalidate the attachment',
      () async {
        final s = await setup();
        addTearDown(() {
          s.sync.dispose();
          s.conn.dispose();
        });
        final view = s.sync.taskProgress;
        s.sync.requestSync();
        final initial = latest(s.ch);
        s.ch.push(
          snapshot(
            reply: initial.id,
            states: ['running', 'complete', 'stopped'],
          ),
        );
        await _settle();
        s.ch._ctrl.addError(StateError('simulated connection loss'));
        await _settle();
        expect(s.conn.status, isA<StatusRetrying>());
        expect(view.value!.disconnected, isTrue);
        expect(view.value!.runs.map((r) => r.status), [
          TaskProgressStatus.running,
          TaskProgressStatus.complete,
          TaskProgressStatus.stopped,
        ]);
        s.ch.push(snapshot(states: []));
        final next = _FakeChannel();
        s.conn.adopt(next, peer(s.epk));
        // This is queued on the previous callback before the SyncService rebind.
        s.ch.push(snapshot(reply: initial.id, states: []));
        await _settle();
        s.sync.requestSync();
        final resync = latest(next);
        next.push(snapshot(states: ['complete']));
        next.push(snapshot(reply: initial.id, states: []));
        await _settle();
        expect(view.value!.disconnected, isTrue);
        next.push(
          snapshot(reply: resync.id, session: 'new-owner', states: ['paused']),
        );
        await _settle();
        expect(view.value!.disconnected, isFalse);
        expect(view.value!.runs.single.status, TaskProgressStatus.paused);
        final direct = _FakeChannel();
        s.conn.adopt(direct, peer(s.epk));
        next.push(snapshot(session: 'new-owner', states: ['complete']));
        await _settle();
        expect(view.value, isNull);
      },
    );

    test(
      'room/peer changes clear old progress even if a room is revisited',
      () async {
        final s = await setup();
        addTearDown(() {
          s.sync.dispose();
          s.conn.dispose();
        });
        final view = s.sync.taskProgress;
        s.sync.requestSync();
        final initial = latest(s.ch);
        s.ch.push(snapshot(reply: initial.id));
        await _settle();
        expect(view.value, isNotNull);
        s.conn.switchRoom('second');
        await s.sync.activate(s.epk, 'second');
        expect(view.value, isNull);
        s.sync.requestSync();
        expect(latest(s.ch).taskProgressRoom, 'second');
        s.ch.push(snapshot(reply: latest(s.ch).id));
        s.ch.push(snapshot(room: 'second', reply: latest(s.ch).id));
        await _settle();
        expect(view.value!.room, 'second');
        s.conn.switchRoom('main');
        await s.sync.activate(s.epk, 'main');
        s.sync.requestSync();
        s.ch.push(snapshot(reply: initial.id));
        s.ch.push(snapshot());
        await _settle();
        expect(view.value, isNull);
        s.ch.push(snapshot(reply: latest(s.ch).id));
        await _settle();
        expect(view.value, isNotNull);
        final other = base64UrlEncode(utf8.encode('epk_task_progress_other'));
        await s.sync.activate(other, 'main');
        expect(view.value, isNull);
        s.ch.push(snapshot(states: ['complete']));
        await _settle();
        expect(view.value, isNull);
      },
    );

    test(
      'old Extension history works; a session reset clears and opts in afresh',
      () async {
        final s = await setup();
        addTearDown(() {
          s.sync.dispose();
          s.conn.dispose();
        });
        final view = s.sync.taskProgress;
        s.sync.requestSync();
        final initial = latest(s.ch);
        s.ch.push(
          SessionHistory(
            inReplyTo: initial.id,
            sessionStartedAt: 100,
            events: [],
            eos: true,
          ),
        );
        await _settle();
        expect(view.value, isNull);
        s.ch.push(snapshot(reply: initial.id));
        await _settle();
        expect(view.value, isNotNull);
        s.ch.push(
          SessionHistory(
            inReplyTo: 'other-owner-reset',
            sessionStartedAt: 200,
            events: [],
            eos: true,
          ),
        );
        s.ch.push(snapshot(states: ['complete']));
        await _settle();
        expect(view.value, isNull);
        final fresh = latest(s.ch);
        expect(fresh.id, isNot(initial.id));
        expect(fresh.taskProgressRoom, 'main');
        s.ch.push(snapshot(session: 'session-2', reply: fresh.id, states: []));
        await _settle();
        expect(view.value!.room, 'main');
        expect(view.value!.runs, isEmpty);
        s.ch.push(snapshot(session: 'session-2', states: ['complete']));
        await _settle();
        expect(view.value!.runs.single.status, TaskProgressStatus.complete);
        await s.sync.clearActiveSession();
        expect(view.value, isNull);
        expect(latest(s.ch).id, isNot(fresh.id));
      },
    );
  });

  group('Plan 113 send scope', () {
    test('rejected put preserves the draft and leaves no intent', () async {
      final gate = _GatedSendBoxes()..gatePut = true;
      final s = await setup(sendBoxes: gate);
      addTearDown(() {
        s.sync.dispose();
        s.conn.dispose();
      });
      gate.armed = true;
      final send = s.sync.sendMessage('keep this draft');
      final rejected = expectLater(
        send,
        throwsA(
          isA<DraftSendRejected>().having(
            (e) => e.localWriteFailed,
            'localWriteFailed',
            isTrue,
          ),
        ),
      );
      await gate.entered.future.timeout(const Duration(seconds: 3));
      gate.release.completeError(
        const FileSystemException('fixture: disk full'),
      );
      await rejected;
      expect(s.ch.userRooms, isEmpty);
      expect((await LocalBoxes().msgsBox(s.epk, 'main')).values, isEmpty);
      expect(s.sync.isWorking, isFalse);
      expect(s.sync.streaming, isNull);
      // A storage fault does not poison the writer or consume a visible slot.
      await s.sync.sendMessage('next draft');
      final row = MessageRecord.fromJson(
        Map<String, dynamic>.from(
          (await LocalBoxes().msgsBox(s.epk, 'main')).values.single as Map,
        ),
      );
      expect(row.seq, 0);
      expect(row.text, 'next draft');
      expect(s.ch.userRooms, ['main']);
    });
    test(
      'attempted send remains unconfirmed when its channel reports failure later',
      () async {
        final s = await setup();
        addTearDown(() {
          s.sync.dispose();
          s.conn.dispose();
        });
        final release = s.ch.userWriteGate = Completer<void>();
        final send = s.sync.sendMessage('attempted before switching');
        await s.ch.userWriteStarted.future.timeout(const Duration(seconds: 3));
        s.conn.switchRoom('room-b');
        await s.sync.activate(s.epk, 'room-b');
        release.completeError(StateError('fixture: unknown delivery'));
        await send;
        final row = MessageRecord.fromJson(
          Map<String, dynamic>.from(
            (await LocalBoxes().msgsBox(s.epk, 'main')).values.single as Map,
          ),
        );
        expect(row.sendOutcome, UserMsgStatus.unconfirmed);
        expect(s.ch.userRooms, ['main']);
        expect(s.sync.isWorking, isFalse);
        expect(s.sync.streaming, isNull);
        expect((await LocalBoxes().msgsBox(s.epk, 'room-b')).values, isEmpty);
      },
    );
    for (final scenario in [
      'gap',
      'put-gap',
      'activated',
      'ABA',
      'writer-ABA',
      'peer',
      'channel',
      'migration',
      'same-room',
    ]) {
      for (final steer in [false, true]) {
        test('$scenario while saving (steer=$steer)', () async {
          final gate = _GatedSendBoxes()
            ..gatePut = scenario == 'put-gap'
            ..gateAfterCommit = scenario == 'put-gap';
          final s = await setup(sendBoxes: gate);
          addTearDown(() {
            s.sync.dispose();
            s.conn.dispose();
          });
          const image = MessageImage(data: 'AA==', mime: 'image/png');
          gate.armed = true;
          final send = s.sync.sendMessage(
            'original room draft',
            image: image,
            streamingBehavior: steer
                ? UserMessageStreamingBehavior.steer
                : null,
          );
          await gate.entered.future.timeout(const Duration(seconds: 3));
          Future<void>? activate;
          _FakeChannel? replacement;
          switch (scenario) {
            case 'gap' || 'put-gap':
              s.conn.switchRoom('room-b');
              expect(s.sync.activeRoomId, 'main');
            case 'activated':
              s.conn.switchRoom('room-b');
              activate = s.sync.activate(s.epk, 'room-b');
            case 'ABA':
              s.conn.switchRoom('room-b');
              s.conn.switchRoom('main');
            case 'writer-ABA':
              final visit = s.sync.activate(s.epk, 'room-b');
              final back = s.sync.activate(s.epk, 'main');
              activate = Future.wait([visit, back]).then((_) {});
            case 'peer' || 'channel':
              replacement = _FakeChannel();
              s.conn.adopt(
                replacement,
                PeerRecord(
                  remoteEpk: scenario == 'peer' ? '${s.epk}new' : s.epk,
                  roomId: 'main',
                  sessionName: 'Other',
                  relayUrl: 'ws://fixture.invalid',
                  pairedAt: '2026-01-01',
                ),
              );
            case 'migration':
              final announced = _nextRoom(s.conn, 'room-b', (_) => true);
              s.ch.pushControl(
                RoomAnnounced(peer: s.epk, roomId: 'room-b', startedAt: 1),
              );
              await announced;
              expect(s.conn.activeRoomId, 'room-b');
              expect(s.sync.activeRoomId, 'main');
            case 'same-room':
              s.conn.switchRoom('main');
              await s.sync.activate(s.epk, 'main');
          }
          gate.release.complete();
          await send;
          await activate;
          final stable = scenario == 'same-room';
          final origin = await LocalBoxes().msgsBox(s.epk, 'main');
          final other = await LocalBoxes().msgsBox(s.epk, 'room-b');
          expect(s.ch.userRooms, stable ? ['main'] : isEmpty);
          expect(replacement?.userRooms ?? <String>[], isEmpty);
          expect(other.values, isEmpty);
          final row = MessageRecord.fromJson(
            Map<String, dynamic>.from(origin.values.single as Map),
          );
          expect(row.text, 'original room draft');
          expect(row.image, image);
          expect(row.pending, stable);
          expect(row.sendOutcome, stable ? null : UserMsgStatus.notSent);
          expect(s.sync.isWorking, stable && !steer);
          expect(s.sync.streaming != null, stable && !steer);
          if (!stable) {
            s.conn.switchRoom('main');
            await s.sync.activate(s.epk, 'main');
            expect(s.ch.userRooms, isEmpty, reason: 'never auto resends');
          }
        });
      }
    }
  });

  group('Plan 112 late failure', () {
    late _FakeChannel ch;
    late ConnectionManager conn;
    late SyncService sync;
    late ActionsRepository actions;
    late Box<dynamic> box;
    late String epk;
    var barrierId = 0;

    setUp(() async {
      final s = await setup();
      ch = s.ch;
      conn = s.conn;
      sync = s.sync;
      epk = s.epk;
      actions = ActionsRepository(conn);
      box = await LocalBoxes().msgsBox(epk, 'main');
      addTearDown(() {
        actions.dispose();
        sync.dispose();
        conn.dispose();
      });
    });

    Future<MessageRecord> write(String id, ServerMessage frame) async {
      final written = box
          .watch()
          .firstWhere((event) {
            final row = event.value;
            return row is Map && row['id'] == id;
          })
          .timeout(const Duration(seconds: 3));
      ch.push(frame);
      final event = await written;
      return MessageRecord.fromJson(
        Map<String, dynamic>.from(event.value as Map),
      );
    }

    Future<void> barrier() async {
      final id = 'barrier-${++barrierId}';
      await write(id, AgentMessage(inReplyTo: id, text: 'write barrier'));
    }

    Future<void> echo(String id) async {
      final row = await write(id, UserInput(id: id, text: 'question'));
      expect(row.pending, isFalse);
    }

    const duplicateDiagnostic = 'API error (429) {"type":"rate_limit_error"}';

    Future<MessageRecord> fail(
      String id, {
      String diagnostic = 'API error (422) {"type":"invalid_request_error"}',
    }) async {
      final row = await write(
        'error_$id',
        ErrorMessage(
          inReplyTo: id,
          code: 'provider_error',
          message: diagnostic,
        ),
      );
      expect(row.failure, MessageFailure.providerError);
      expect(row.failureTurnId, id);
      expect(row.retryUserId, id);
      expect(row.failureDetail, '422 invalid_request_error');
      return row;
    }

    ({String id, Future<void> done}) switchModel() {
      final done = actions.setModel('provider', 'new-model');
      return (id: ch.sent.whereType<ModelSet>().last.id, done: done);
    }

    Future<void> ack(({String id, Future<void> done}) request) async {
      ch.push(
        ActionOk(
          inReplyTo: request.id,
          action: ActionName.modelSet,
          rawAction: 'model_set',
        ),
      );
      await request.done;
      await barrier();
    }

    Future<String> dispatch() async {
      await sync.sendMessage('local question');
      return ch.sent.whereType<UserMessage>().last.id;
    }

    test(
      'external switch expires the echoed attempt, not its history',
      () async {
        final announced = _nextRoom(
          conn,
          'main',
          (room) => room.model == 'old-model',
        );
        ch.pushControl(
          RoomAnnounced(
            peer: epk,
            roomId: 'main',
            startedAt: 1,
            model: 'old-model',
          ),
        );
        await announced;
        await echo('old');
        final changed = _nextRoom(
          conn,
          'main',
          (room) => room.model == 'new-model',
        );
        ch.pushControl(
          RoomMetaUpdated(peer: epk, roomId: 'main', model: 'new-model'),
        );
        await changed;
        await barrier();
        expect(
          sync.isWorking,
          isTrue,
          reason: 'model change is not turn completion',
        );
        final old = await fail('old');
        expect(sync.currentProviderFailureId, isNull);

        await echo('new');
        await fail('new');
        await echo('old');
        final duplicate = await fail('old', diagnostic: duplicateDiagnostic);
        expect(duplicate.toJson(), old.toJson());
        expect(sync.currentProviderFailureId, 'error_new');
      },
    );

    for (final echoFirst in [true, false]) {
      test(
        'pre-switch local send expires even with delayed echo (echoFirst=$echoFirst)',
        () async {
          final id = await dispatch();
          await ack(switchModel());
          if (echoFirst) await echo(id);
          final old = await fail(id);
          expect(sync.currentProviderFailureId, isNull);
          if (!echoFirst) await echo(id);
          await echo('new');
          await fail('new');
          // The old local echo still matches the optimistic row; it must not
          // replace the new attempt or clear its failure notice.
          await echo(id);
          final duplicate = await fail(id, diagnostic: duplicateDiagnostic);
          expect(duplicate.toJson(), old.toJson());
          expect(sync.currentProviderFailureId, 'error_new');
        },
      );
    }

    test(
      'ACK clears failure received before ACK for a pre-dispatch attempt',
      () async {
        await echo('old');
        final change = switchModel();
        final old = await fail('old');
        expect(sync.currentProviderFailureId, 'error_old');
        await ack(change);
        expect(sync.currentProviderFailureId, isNull);
        final duplicate = await fail('old', diagnostic: duplicateDiagnostic);
        expect(duplicate.toJson(), old.toJson());
        expect(sync.currentProviderFailureId, isNull);
      },
    );

    for (final errorBeforeAck in [true, false]) {
      test(
        'late ACK preserves a post-model-dispatch local attempt (errorBeforeAck=$errorBeforeAck)',
        () async {
          final change = switchModel();
          final id = await dispatch();
          if (errorBeforeAck) {
            await fail(id);
            expect(sync.currentProviderFailureId, 'error_$id');
          }
          await ack(change);
          if (!errorBeforeAck) {
            await echo(id);
            await fail(id);
          }
          expect(sync.currentProviderFailureId, 'error_$id');
        },
      );
    }

    test('a rejected switch cannot expire an in-flight attempt', () async {
      await echo('still-current');
      final change = switchModel();
      final rejected = expectLater(change.done, throwsA(isA<ActionFailure>()));
      ch.push(
        ActionError(
          inReplyTo: change.id,
          action: ActionName.modelSet,
          rawAction: 'model_set',
          error: 'denied',
        ),
      );
      await rejected;
      await fail('still-current');
      expect(sync.currentProviderFailureId, 'error_still-current');
    });
  });

  test(
    'background agent messages feed the unread store (LOCAL 20261113-4)',
    () async {
      final s = await setup();
      // Another room's completed agent message → recorded.
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r1', text: 'bg hello'),
        ),
      );
      await _settle();
      var rec = s.unread.get(s.epk, 'roomB');
      expect(rec, isNotNull);
      expect(rec!.count, 1);
      expect(rec.preview, 'bg hello');

      // Second message accumulates; long previews truncate to 80 chars.
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r2', text: 'x' * 100),
        ),
      );
      await _settle();
      rec = s.unread.get(s.epk, 'roomB');
      expect(rec!.count, 2);
      expect(rec.preview.length, 80);

      // The ACTIVE room's frames never land in the unread store.
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'main',
          msg: AgentMessage(inReplyTo: 'r3', text: 'active room'),
        ),
      );
      await _settle();
      expect(s.unread.get(s.epk, 'main'), isNull);

      // Opening the room clears the badge.
      await s.unread.clear(s.epk, 'roomB');
      expect(s.unread.get(s.epk, 'roomB'), isNull);

      s.sync.dispose();
      s.conn.dispose();
    },
  );

  test(
    'background agent messages reach the notification stream (plan 126 #6)',
    () async {
      final s = await setup();
      final seen = <BackgroundAgentMessage>[];
      final sub = s.sync.backgroundMessages.listen(seen.add);
      addTearDown(sub.cancel);

      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r1', text: 'bg hello'),
        ),
      );
      await _settle();
      expect(seen, hasLength(1));
      expect(seen.single.room, 'roomB');
      expect(seen.single.epk, s.epk);
      expect(seen.single.preview, 'bg hello');

      // The active room stays silent: the chat is already on screen.
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'main',
          msg: AgentMessage(inReplyTo: 'r2', text: 'active room'),
        ),
      );
      await _settle();
      expect(seen, hasLength(1));

      s.sync.dispose();
      s.conn.dispose();
    },
  );

  test(
    'ui foreground flag (LOCAL 20261214-126) gates the active-room guard',
    () async {
      final s = await setup();
      final seen = <BackgroundAgentMessage>[];
      final sub = s.sync.backgroundMessages.listen(seen.add);
      addTearDown(sub.cancel);

      // In front with the room open: the reply is already on screen.
      s.sync.setUiForeground(true);
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'main',
          msg: AgentMessage(inReplyTo: 'a1', text: 'while in front'),
        ),
      );
      await _settle();
      expect(seen, isEmpty);

      // LOCAL(20261214-126): the flag must also reach the transport demux —
      // the sync-layer guard alone cannot re-route the open room's frames.
      expect(s.ch.uiForeground, isTrue);

      // Backgrounded while the chat route stays mounted: _activeRoomId still
      // names 'main', so only the lifecycle flag can tell us nobody is
      // looking. The reply must badge AND reach the notification bridge.
      s.sync.setUiForeground(false);
      expect(s.ch.uiForeground, isFalse);
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'main',
          msg: AgentMessage(inReplyTo: 'a2', text: 'while away'),
        ),
      );
      await _settle();
      expect(seen, hasLength(1));
      expect(seen.single.room, 'main');
      expect(seen.single.preview, 'while away');
      expect(s.unread.get(s.epk, 'main')?.preview, 'while away');

      // Returning to the front clears the badge for the room on screen.
      s.sync.setUiForeground(true);
      await _settle();
      expect(s.unread.get(s.epk, 'main'), isNull);

      s.sync.dispose();
      s.conn.dispose();
    },
  );

  test(
    'background live turns (agent_chunk + agent_done) badge unread (LOCAL 20261113-9)',
    () async {
      final s = await setup();
      // Live wire format: a turn in another room streams as agent_chunk
      // frames closed by agent_done — the extension NEVER emits an
      // agent_message frame on the live path. The badge must still record
      // (this was the .237 zero-byte unread.hive failure).
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentChunk(inReplyTo: 't1', delta: 'Hello ', room: 'roomB'),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentChunk(inReplyTo: 't1', delta: 'world!', room: 'roomB'),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentDone(inReplyTo: 't1', room: 'roomB'),
        ),
      );
      await _settle();
      final rec = s.unread.get(s.epk, 'roomB');
      expect(rec, isNotNull, reason: 'live chunk+done turn must badge');
      expect(rec!.preview, 'Hello world!');

      // Thinking deltas are not preview material; body text is.
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentChunk(
            inReplyTo: 't2',
            delta: '💭 ',
            kind: 'thinking',
            room: 'roomB',
          ),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentChunk(
            inReplyTo: 't2',
            delta: 'reasoning',
            kind: 'thinking',
            room: 'roomB',
          ),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentChunk(
            inReplyTo: 't2',
            delta: 'final answer',
            room: 'roomB',
          ),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentDone(inReplyTo: 't2', room: 'roomB'),
        ),
      );
      await _settle();
      final rec2 = s.unread.get(s.epk, 'roomB');
      expect(rec2!.count, 2);
      expect(rec2.preview, 'final answer');

      // The ACTIVE room's live turn never lands in the unread store.
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'main',
          msg: AgentChunk(inReplyTo: 't3', delta: 'active', room: 'main'),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'main',
          msg: AgentDone(inReplyTo: 't3', room: 'main'),
        ),
      );
      await _settle();
      expect(s.unread.get(s.epk, 'main'), isNull);

      // Opening the room consumes the badge via activate().
      await s.sync.activate(s.epk, 'roomB');
      await _settle();
      expect(
        s.unread.get(s.epk, 'roomB'),
        isNull,
        reason: 'activate() must clear the opened room\'s badge',
      );

      s.sync.dispose();
      s.conn.dispose();
    },
  );

  test(
    'reconnect does not double-subscribe the background feed (LOCAL 20261113-9)',
    () async {
      final s = await setup();
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r1', text: 'one'),
        ),
      );
      await _settle();
      expect(s.unread.get(s.epk, 'roomB')!.count, 1);
      // A reconnect replays StatusOnline (adopt → _emit) on the SAME channel.
      // The background subscription must be REPLACED — a stacked one would
      // deliver each frame to _onBackgroundMessage twice and double-count.
      s.ch.emitStatusOnline();
      await _settle();
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r2', text: 'two'),
        ),
      );
      await _settle();
      expect(
        s.unread.get(s.epk, 'roomB')!.count,
        2,
        reason: 'stacked bg subscriptions would double-count',
      );
      s.sync.dispose();
      s.conn.dispose();
    },
  );

  test(
    'background feed survives non-online status windows (LOCAL 20261113-11)',
    () async {
      final s = await setup();
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r1', text: 'one'),
        ),
      );
      await _settle();
      expect(s.unread.get(s.epk, 'roomB')!.count, 1);
      // Drop the WS: manager sees onDone → _scheduleRetry → StatusRetrying.
      // Old code cancelled BOTH subscriptions on every status event, leaving
      // the broadcast streams listener-less until the next StatusOnline —
      // events in that window vanished (chunks streamed during a flap were
      // lost; only the closing agent_done survived → preview '(new message)').
      // The fake's background controller is NOT closed by close(), so frames
      // can still be pushed during the outage window.
      await s.ch.close();
      await _settle();
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentChunk(inReplyTo: 't1', delta: 'Hello ', room: 'roomB'),
        ),
      );
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentDone(inReplyTo: 't1', room: 'roomB'),
        ),
      );
      await _settle();
      expect(
        s.unread.get(s.epk, 'roomB')!.count,
        2,
        reason: 'the turn must badge even though it spanned the outage',
      );
      expect(
        s.unread.get(s.epk, 'roomB')!.preview,
        'Hello',
        reason: 'chunk buffer must survive the status flap',
      );
      // Re-online on the SAME channel: identity gate keeps ONE subscription.
      s.ch.emitStatusOnline();
      await _settle();
      s.ch.pushBackground(
        BackgroundMessage(
          room: 'roomB',
          msg: AgentMessage(inReplyTo: 'r3', text: 'two'),
        ),
      );
      await _settle();
      expect(
        s.unread.get(s.epk, 'roomB')!.count,
        3,
        reason: 'no stacked subs after re-online',
      );
      s.sync.dispose();
      s.conn.dispose();
    },
  );

  List<MessageRecord> messages(String epk) {
    final box = LocalBoxes().openMsgsBox(epk, 'main');
    final out = [
      for (final v in box.values)
        MessageRecord.fromJson((v as Map).cast<String, dynamic>()),
    ];
    out.sort((a, b) => a.seq.compareTo(b.seq));
    return out;
  }

  SessionIndexRecord? index(String epk) {
    final raw = LocalBoxes().sessionsIndexBox().get('$epk:main');
    return raw is Map
        ? SessionIndexRecord.fromJson(raw.cast<String, dynamic>())
        : null;
  }

  test(
    'compatible failure replay keeps typed notice; retry and cancel stay separate',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u-fail', text: 'first'));
      s.ch.push(
        ErrorMessage(
          inReplyTo: 'u-fail',
          code: 'provider_error',
          message: '400 content blocked',
        ),
      );
      await _settle();
      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync',
          sessionStartedAt: 0,
          events: const [
            UserInputEvt(ts: 1, id: 'u-fail', text: 'first'),
            AgentMessageEvt(
              ts: 2,
              inReplyTo: 'error_u-fail',
              text: 'Response failed.',
            ),
          ],
          eos: true,
        ),
      );
      await _settle();
      final replayed = messages(s.epk).singleWhere((r) => r.failure != null);
      expect(replayed.failure, MessageFailure.providerRestriction);
      expect(replayed.failureCode, MessageFailureCode.providerError);
      s.ch.push(UserInput(id: 'u-retry', text: 'edited'));
      s.ch.push(AgentChunk(inReplyTo: 'u-retry', delta: 'success'));
      s.ch.push(AgentDone(inReplyTo: 'u-retry'));
      await _settle();
      final success = messages(s.epk).singleWhere((r) => r.text == 'success');
      expect(success.failure, isNull);
      expect(success.failureTurnId, isNull);
      s.ch.push(UserInput(id: 'u-cancel', text: 'cancel'));
      s.ch.push(Cancelled(inReplyTo: 'cancel', targetId: 'u-cancel'));
      await _settle();
      expect(messages(s.epk).where((r) => r.failure != null), hasLength(1));
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test(
    'unseeded uncorrelated errors stay visible and generic 400 is not restriction',
    () async {
      final s = await setup();
      final error = ErrorMessage(
        code: 'provider_error',
        message: '400 invalid content-type request_id=private',
      );
      s.ch.push(error);
      s.ch.push(error);
      await _settle();
      final failures = messages(s.epk).where((r) => r.failure != null).toList();
      expect(failures, hasLength(1));
      expect(failures.single.failure, MessageFailure.providerError);
      expect(failures.single.failureCode, MessageFailureCode.providerError);
      expect(failures.single.text, isEmpty);
      s.ch.emitStatusOnline();
      await _settle();
      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync',
          sessionStartedAt: 0,
          events: const [],
          eos: true,
        ),
      );
      await _settle();
      expect(messages(s.epk).where((r) => r.failure != null), hasLength(1));
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test(
    'local image name survives echo, history merge and Hive reopen',
    () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final repo = SessionReadRepository(LocalBoxes());
      const image = MessageImage(
        data: 'QUJD',
        mime: 'image/jpeg',
        filename: 'chosen photo.png',
      );
      const wireImage = WireImage(data: 'QUJD', mime: 'image/jpeg');
      const caption = 'separate caption';
      Future<List<MessageRecord>> waitFor(
        bool Function(List<MessageRecord>) ready,
      ) => repo
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere(ready);

      await s.sync.sendMessage(caption, image: image);
      final outbound = s.ch.sent.whereType<UserMessage>().single;
      expect(outbound.toJson(), {
        'type': 'user_message',
        'id': outbound.id,
        'text': caption,
        'images': [wireImage.toJson()],
      });
      final optimistic = (await waitFor((rows) => rows.length == 1)).single;
      expect(optimistic.pending, isTrue);
      expect(optimistic.image, image);

      final confirmed = waitFor(
        (rows) => rows.length == 1 && !rows.single.pending,
      );
      s.ch.push(UserInput(id: outbound.id, text: caption, image: wireImage));
      final echoed = (await confirmed).single;
      expect(echoed.image, image);
      expect(echoed.localOrigin, isTrue);

      // Insert a different-ID image ahead of the match to prove the metadata
      // follows its message ID, not the old sequence, bytes, or caption.
      final replayed = waitFor((rows) => rows.length == 2);
      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync',
          sessionStartedAt: 0,
          events: [
            const UserInputEvt(
              ts: 1,
              id: 'other-device',
              text: caption,
              image: wireImage,
            ),
            UserInputEvt(
              ts: 2,
              id: outbound.id,
              text: caption,
              image: wireImage,
            ),
          ],
          eos: true,
        ),
      );
      final rows = await replayed;
      expect(rows.first.id, 'other-device');
      expect(rows.first.image?.filename, isNull);
      expect(rows.last.id, outbound.id);
      expect(rows.last.image, image);
      expect(rows.last.ts, optimistic.ts);

      await LocalBoxes().openMsgsBox(s.epk, 'main').close();
      final restoredRepo = SessionReadRepository(LocalBoxes());
      final restored =
          (await restoredRepo.watchMessages(s.epk, 'main').first)
                  .singleWhere((row) => row.id == outbound.id)
                  .toChatMessage()
              as UserMsg;
      expect(restored.status, UserMsgStatus.confirmed);
      expect(restored.image, image);
      expect(restored.text, caption);
    },
  );

  test(
    'provider detail: exact 422 survives late delivery, replay and Hive reopen',
    () async {
      const diagnostic =
          'Error: agentrouter-GH API error (422): '
          '{"message":"session-id has been removed; use x-session-id","type":"invalid_request_error","param":"","code":null}';
      const detail =
          '422 invalid_request_error — session-id has been removed; use x-session-id';
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final repo = SessionReadRepository(LocalBoxes());
      final persisted = repo
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere((rows) => rows.any((r) => r.failure != null));
      final buffered = s.sync.streamingStream
          .timeout(const Duration(seconds: 3))
          .firstWhere((stream) => stream?.buffer == 'new partial');
      s.ch.push(UserInput(id: 'old', text: 'first'));
      s.ch.push(AgentDone(inReplyTo: 'old'));
      s.ch.push(UserInput(id: 'new', text: 'second'));
      s.ch.push(AgentChunk(inReplyTo: 'new', delta: 'new partial'));
      s.ch.push(
        ServerMessage.fromJson({
          'type': 'error',
          'in_reply_to': 'old',
          'code': 'provider_error',
          'message': diagnostic,
        }),
      );
      await buffered;
      final notice = (await persisted).singleWhere((r) => r.failure != null);
      expect(notice.id, 'error_old');
      expect(notice.failure, MessageFailure.providerError);
      expect(notice.failureCode, MessageFailureCode.providerError);
      expect(notice.toJson()['failure_detail'], detail);
      expect(s.sync.workingReplyTo, 'new');
      expect(s.sync.isWorking, isTrue);
      expect(s.sync.streaming?.buffer, 'new partial');
      s.ch.push(
        ErrorMessage(
          inReplyTo: 'old',
          code: 'provider_error',
          message: 'status 500: {"type":"server_error"}',
        ),
      );
      s.ch.push(AgentDone(inReplyTo: 'new'));
      final finished = await repo
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere((rows) => rows.any((r) => r.text == 'new partial'));
      expect(finished.where((r) => r.failure != null), hasLength(1));
      final replayed = repo
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere(
            (rows) =>
                rows.length == 1 &&
                rows.single.seq == 0 &&
                rows.single.id == notice.id,
          );
      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync',
          sessionStartedAt: 0,
          events: const [],
          eos: true,
        ),
      );
      await replayed;

      final box = LocalBoxes().openMsgsBox(s.epk, 'main');
      final raw = box.values.single as Map;
      expect(raw['text'], isEmpty);
      expect(raw['failure_detail'], detail);
      expect(jsonEncode(raw), isNot(contains('agentrouter-GH')));
      expect(jsonEncode(raw), isNot(contains('param')));
      await box.close();
      final restored = (await repo.watchMessages(s.epk, 'main').first).single;
      expect(restored.failureDetail, detail);
      expect((restored.toChatMessage() as AssistantMsg).failureDetail, detail);
      expect(s.ch.sent.whereType<UserMessage>(), isEmpty);
    },
  );
  test(
    'provider detail: quota failure names the amounts, not the request id',
    () async {
      const diagnostic =
          'agentrouter-GH API error (403): '
          '{"message":"pre-consume quota failed, user quota: ＄1.296544, need quota: ＄2.154268 (request id: 20261204195451793802645bll5fpakOpfKQ)","type":"new_api_error","param":"","code":"insufficient_user_quota"}';
      const detail =
          '403 insufficient_user_quota — 额度不足：余额 1.296544，需 2.154268';
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final persisted = SessionReadRepository(LocalBoxes())
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere((rows) => rows.any((r) => r.failure != null));
      s.ch.push(UserInput(id: 'q1', text: 'hi'));
      s.ch.push(
        ServerMessage.fromJson({
          'type': 'error',
          'in_reply_to': 'q1',
          'code': 'provider_error',
          'message': diagnostic,
        }),
      );
      final notice = (await persisted).singleWhere((r) => r.failure != null);
      expect(notice.toJson()['failure_detail'], detail);
      final box = LocalBoxes().openMsgsBox(s.epk, 'main');
      final raw =
          box.values.cast<Map>().singleWhere((v) => v['failure_detail'] != null);
      expect(raw['failure_detail'], detail);
      final encoded = jsonEncode(raw);
      for (final leaked in [
        'request id',
        '20261204195451793802645bll5fpakOpfKQ',
        'new_api_error',
        'pre-consume',
        'agentrouter-GH',
      ]) {
        expect(encoded, isNot(contains(leaked)), reason: leaked);
      }
      await box.close();
    },
  );

  test(
    'provider detail: a body-less status still names the failure',
    () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final persisted = SessionReadRepository(LocalBoxes())
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere((rows) => rows.any((r) => r.failure != null));
      s.ch.push(UserInput(id: 'b1', text: 'hi'));
      s.ch.push(
        ServerMessage.fromJson({
          'type': 'error',
          'in_reply_to': 'b1',
          'code': 'provider_error',
          'message': '431 status code (no body)',
        }),
      );
      final notice = (await persisted).singleWhere((r) => r.failure != null);
      expect(notice.toJson()['failure_detail'], '431 — 请求头过大');
    },
  );
  test(
    'provider detail: token rate limit is named, not echoed',
    () async {
      const diagnostic =
          'rate_limit_exceeded: Your requests to gpt-6.1-sol for gpt-6.1-sol '
          'in eastus2 have exceeded token rate limit; please retry later.';
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final persisted = SessionReadRepository(LocalBoxes())
          .watchMessages(s.epk, 'main')
          .timeout(const Duration(seconds: 3))
          .firstWhere((rows) => rows.any((r) => r.failure != null));
      s.ch.push(UserInput(id: 'r1', text: 'hi'));
      s.ch.push(
        ServerMessage.fromJson({
          'type': 'error',
          'in_reply_to': 'r1',
          'code': 'provider_error',
          'message': diagnostic,
        }),
      );
      final notice = (await persisted).singleWhere((r) => r.failure != null);
      expect(
        notice.toJson()['failure_detail'],
        'rate_limit_exceeded — 已达速率限制',
      );
      final box = LocalBoxes().openMsgsBox(s.epk, 'main');
      final raw =
          box.values.cast<Map>().singleWhere((v) => v['failure_detail'] != null);
      expect(jsonEncode(raw), isNot(contains('eastus2')));
      await box.close();
    },
  );

  test('provider detail: only safe JSON fields reach storage', () async {
    final s = await setup();
    addTearDown(s.conn.dispose);
    addTearDown(s.sync.dispose);
    const type = 'invalid_request_error';
    const safeReason = 'session-id has been removed; use x-session-id';
    const nested = '{"type":"upstream_error","message":"上游流传输中断"}';
    String vendor(Object reason, {Object kind = type}) {
      final body = jsonEncode({
        'type': kind,
        'message': reason,
        'param': 'private-param',
        'code': 'private-code',
        'request_id': 'req_private123',
      });
      return 'status 422: $body';
    }

    final fixtures = <(String, String, String?)>[
      (
        'provider_error',
        'Error: {"type":"error","error":$nested}',
        'upstream_error — 上游流传输中断',
      ),
      (
        'provider_error',
        'Error: {"error":$nested}',
        'upstream_error — 上游流传输中断',
      ),
      (
        'provider_error',
        vendor(
          'Rate limit exceeded. Please try again later.',
          kind: 'too_many_requests',
        ),
        '422 too_many_requests — Rate limit exceeded. Please try again later.',
      ),
      (
        'provider_error',
        vendor(
          'The upstream service is temporarily unavailable.',
          kind: 'service_unavailable',
        ),
        '422 service_unavailable — The upstream service is temporarily unavailable.',
      ),
      (
        'provider_error',
        vendor('Request timed out', kind: 'timeout_error'),
        '422 timeout_error — Request timed out',
      ),
      (
        'provider_error',
        vendor('Request is too large', kind: 'request_too_large'),
        '422 request_too_large — Request is too large',
      ),
      ('provider_error', 'Provider error', null),
      (
        'provider_error',
        'status 502: {"type":"error","error":{"type":"upstream_error","message":"Bearer sk-very-private"}}',
        '502 upstream_error',
      ),
      ('internal_error', 'Error: {"type":"error","error":$nested}', null),
      for (final reason in [
        'Bearer sk-private-token',
        'See https://vendor.invalid/?token=private',
        'Request req_private123 failed',
        '#0 private stack\nat vendor.dart:42',
        'You asked: private user prompt',
        'Upstream connection timed out. Summarize the private conversation',
        'Timeout: private@example.invalid',
        'Upstream error QWxhZGRpbjpvcGVuIHNlc2FtZTEyMzQ1Ng==',
        'Service unavailable at /srv/private/app.dart:42',
        'UpstreamException\n  at /srv/private',
        'Rate limit exceeded\u2028Please try again later.',
        'Upstream service is unavailable\u202e',
        '$safeReason\u0000',
        '$safeReason ${'x' * 241}',
        ['unexpected json'],
      ])
        ('provider_error', vendor(reason), '422 $type'),
      ('provider_error', vendor('x' * 10000), null),
      ('provider_error', vendor('private', kind: 'req_private123'), '422'),
      ('provider_error', vendor('private', kind: 'private_secret'), '422'),
      ('provider_error', vendor('private', kind: 123), '422'),
      (
        'provider_error',
        'API error (429) status 422: {"type":"$type"}',
        '429 $type',
      ),
      ('provider_error', 'status 200: {"type":"$type"}', type),
      ('provider_error', '{"message":"$safeReason"}', safeReason),
      ('provider_error', '{"type":"$type","message":"status 422"}', type),
      // Plain-text diagnostics keep the status only; free text never leaks.
      ('provider_error', 'status 422: private free text', '422'),
      ('provider_error', 'status 422: {"type":"$type",}', '422'),
      (
        'provider_error',
        'status 422: {"type":"$type"} trailing private text',
        '422',
      ),
      ('provider_error', 'status 422: [{"type":"$type"}]', '422'),
      ('internal_error', vendor(safeReason), null),
      ('unknown_code', vendor(safeReason), null),
      ('content_blocked', vendor(safeReason), null),
      ('provider_error', vendor('content blocked'), null),
    ];
    final persisted = SessionReadRepository(LocalBoxes())
        .watchMessages(s.epk, 'main')
        .timeout(const Duration(seconds: 3))
        .firstWhere((rows) => rows.length == fixtures.length);
    for (final (i, (code, diagnostic, _)) in fixtures.indexed) {
      s.ch.push(
        ErrorMessage(inReplyTo: 'detail-$i', code: code, message: diagnostic),
      );
    }
    final rows = await persisted;
    final box = LocalBoxes().openMsgsBox(s.epk, 'main');
    for (final (i, (_, _, expected)) in fixtures.indexed) {
      final row = rows.singleWhere((r) => r.id == 'error_detail-$i');
      final raw = box.get(row.seq) as Map;
      expect(raw['text'], isEmpty, reason: 'fixture $i');
      expect(raw['failure_detail'], expected, reason: 'fixture $i');
      expect(raw.containsKey('failure_detail'), expected != null);
      expect(row.toJson()['failure_detail'], expected);
    }
    final serialized = jsonEncode(box.values.toList());
    for (final unsafe in ['private', 'param', 'request_id', 'status 422']) {
      expect(serialized, isNot(contains(unsafe)));
    }
  });

  test('unknown and malformed error codes never echo diagnostics', () async {
    final s = await setup();
    addTearDown(s.conn.dispose);
    addTearDown(s.sync.dispose);
    final events = <SessionEvent>[];
    final sub = s.sync.events.listen(events.add);
    addTearDown(sub.cancel);
    final codes = <Object?>[
      'future_private_code',
      'bad_unknown_peer_private_code',
      {'code': 'provider_error', 'data': 'private_code'},
      null,
      '',
      'rate_limited',
    ];
    final persisted = SessionReadRepository(LocalBoxes())
        .watchMessages(s.epk, 'main')
        .timeout(const Duration(seconds: 3))
        .firstWhere((rows) => rows.length == codes.length);
    for (final (i, code) in codes.indexed) {
      s.ch.push(
        ServerMessage.fromJson({
          'type': 'error',
          'in_reply_to': 'code-$i',
          'code': ?code,
          'message': 'content blocked: private-details',
        }),
      );
    }
    final rows = await persisted;
    for (final (i, code) in codes.indexed) {
      final row = rows.singleWhere((r) => r.id == 'error_code-$i');
      expect(row.failure, MessageFailure.chatError);
      expect(row.text, isEmpty);
      if (code == 'rate_limited') {
        expect(row.failureCode, MessageFailureCode.rateLimited);
      } else {
        expect(row.toJson().containsKey('failure_code'), isFalse);
      }
    }
    final box = LocalBoxes().openMsgsBox(s.epk, 'main');
    final serialized = jsonEncode(box.values.toList());
    expect(serialized, isNot(contains('private')));
    expect(events.whereType<PairingRevoked>(), isEmpty);

    s.ch.push(ErrorMessage(code: 'unknown_peer', message: 'private-details'));
    await _settle();
    expect(events.whereType<PairingRevoked>(), hasLength(1));
    expect(messages(s.epk), hasLength(codes.length));
  });

  test(
    'production mapper JSON keeps opaque failure id across history-first and live replay',
    () async {
      // Frozen frames from Extension mapper-fixtures.json, not a simulated SDK.
      final frames = jsonDecode(_productionMapperFrames) as List;
      for (var i = 0; i < frames.length; i++) {
        final s = await setup();
        final h = SessionHistory.fromJson({
          ...((frames[i] as Map).cast<String, dynamic>()),
          'in_reply_to': 'fixture-sync',
          'session_started_at': 0,
          'eos': true,
        });
        s.ch.push(h);
        await _settle();
        if (i < 2) {
          final turn = i == 0 ? 'opaque-turn-a' : 'opaque-turn-b';
          expect(messages(s.epk).map((r) => r.id), contains('error_$turn'));
          expect(messages(s.epk).where((r) => r.failure != null), isEmpty);
          s.ch.push(
            ErrorMessage(
              inReplyTo: turn,
              code: 'Content-Blocked',
              message: 'Provider refused private-request-id',
            ),
          );
          await _settle();
          expect(messages(s.epk).where((r) => r.failure != null), hasLength(1));
          final typed = messages(s.epk).singleWhere((r) => r.failure != null);
          expect(typed.failure, MessageFailure.providerRestriction);
          expect(typed.failureCode, MessageFailureCode.contentBlocked);
          expect(typed.text, isEmpty);
          s.ch.push(h);
          s.ch.push(h);
          await _settle();
          expect(
            messages(s.epk).where((r) => r.id == 'error_$turn'),
            hasLength(1),
          );
          expect(
            messages(s.epk).singleWhere((r) => r.id == 'error_$turn').failure,
            MessageFailure.providerRestriction,
          );
          if (i == 1) {
            expect(
              messages(s.epk).map((r) => r.text),
              contains('Useful partial output'),
            );
            expect(
              messages(
                s.epk,
              ).singleWhere((r) => r.role == MsgRole.tool).tool!.status,
              ToolEventStatus.pending,
            );
          }
        } else {
          expect(messages(s.epk).where((r) => r.failure != null), isEmpty);
          expect(
            messages(s.epk).map((r) => r.text),
            contains('Provider rejected this request (content blocked).'),
          );
        }
        s.conn.dispose();
        s.sync.dispose();
      }
    },
  );

  test(
    'provider failure preserves partial and survives history replay',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'failure-u1', text: 'hi'));
      await _settle();
      s.ch.push(AgentChunk(inReplyTo: 'failure-u1', delta: 'useful partial'));
      s.ch.push(
        ErrorMessage(
          inReplyTo: 'failure-u1',
          code: 'provider_error',
          message: '400 content blocked request_id=private-id',
        ),
      );
      s.ch.push(AgentDone(inReplyTo: 'failure-u1'));
      await _settle();
      expect(messages(s.epk).map((r) => r.text), contains('useful partial'));
      expect(
        messages(s.epk).any((r) => r.text.contains('private-id')),
        isFalse,
      );
      final ids = messages(s.epk).map((r) => r.id).toList();
      s.ch.push(
        ErrorMessage(
          inReplyTo: 'failure-u1',
          code: 'provider_error',
          message: '400 content blocked request_id=private-id',
        ),
      );
      await _settle();
      expect(messages(s.epk).map((r) => r.id).toList(), ids);
      final history = SessionHistory(
        inReplyTo: 'sync',
        sessionStartedAt: 0,
        events: const [UserInputEvt(ts: 1, id: 'failure-u1', text: 'hi')],
        eos: true,
      );
      s.ch.push(history);
      s.ch.push(history);
      await _settle();
      expect(messages(s.epk).map((r) => r.text), contains('useful partial'));
      expect(messages(s.epk).map((r) => r.id).toSet(), containsAll(ids));
      expect(s.sync.isWorking, isFalse);
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('late correlated error cannot stop a newer active turn', () async {
    final s = await setup();
    s.ch.push(UserInput(id: 'old-a', text: 'a'));
    s.ch.push(AgentDone(inReplyTo: 'old-a'));
    s.ch.push(UserInput(id: 'new-b', text: 'b'));
    s.ch.push(AgentChunk(inReplyTo: 'new-b', delta: 'new partial'));
    s.ch.push(
      ErrorMessage(
        inReplyTo: 'old-a',
        code: 'internal_error',
        message: '400 content blocked',
      ),
    );
    await _settle();
    expect(s.sync.isWorking, isTrue);
    expect(s.sync.streaming?.buffer, 'new partial');
    final notice = messages(s.epk).singleWhere((r) => r.failure != null);
    expect(notice.id, 'error_old-a');
    expect(notice.failure, MessageFailure.chatError);
    expect(notice.failureCode, MessageFailureCode.internalError);
    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'user_message echo writes one MessageRecord + updates the index',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u1', text: 'hi'));
      await _settle();

      final m = messages(s.epk);
      expect(m, hasLength(1));
      expect(m.first.role, MsgRole.user);
      expect(m.first.text, 'hi');
      expect(m.first.pending, isFalse);
      expect(index(s.epk)?.status, SessionActivity.working);
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('optimistic send + echo dedupe → exactly one record', () async {
    final s = await setup();
    await s.sync.sendMessage('hello');
    await _settle();
    expect(messages(s.epk), hasLength(1));
    expect(messages(s.epk).first.pending, isTrue);

    final id = (s.ch.sent.whereType<UserMessage>().last).id;
    s.ch.push(UserInput(id: id, text: 'hello'));
    await _settle();

    final m = messages(s.epk);
    expect(m, hasLength(1), reason: 'echo dedupes by id — no duplicate');
    expect(m.first.pending, isFalse);
    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'steer send keeps active working target and sets streaming behavior on wire',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u1', text: 'primary'));
      await _settle();

      await s.sync.sendMessage(
        'refine this',
        streamingBehavior: UserMessageStreamingBehavior.steer,
      );
      await _settle();

      final sent = s.ch.sent.whereType<UserMessage>().lastWhere(
        (m) => m.text == 'refine this',
      );
      expect(sent.streamingBehavior, UserMessageStreamingBehavior.steer);
      final steerRow = messages(s.epk).singleWhere((r) => r.id == sent.id);
      expect(steerRow.pending, isTrue);
      expect(steerRow.steering, isTrue);
      expect((steerRow.toChatMessage() as UserMsg).steering, isTrue);
      expect(s.sync.workingReplyTo, 'u1');
      expect(s.sync.streaming, isNotNull);
      expect(s.sync.streaming!.inReplyTo, 'u1');
      expect(s.sync.isWorking, isTrue);

      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('steer echo confirms row without replacing working turn', () async {
    final s = await setup();
    s.ch.push(UserInput(id: 'u1', text: 'primary'));
    await _settle();
    expect(s.sync.workingReplyTo, 'u1');

    await s.sync.sendMessage(
      'refine this',
      streamingBehavior: UserMessageStreamingBehavior.steer,
    );
    await _settle();
    final sent = s.ch.sent.whereType<UserMessage>().lastWhere(
      (m) => m.text == 'refine this',
    );

    s.ch.push(
      UserInput(
        id: sent.id,
        text: 'refine this',
        streamingBehavior: UserMessageStreamingBehavior.steer,
      ),
    );
    await _settle();

    expect(s.sync.workingReplyTo, 'u1');
    expect(s.sync.streaming, isNotNull);
    expect(s.sync.streaming!.inReplyTo, 'u1');
    expect(s.sync.isWorking, isTrue);
    final rows = messages(s.epk);
    expect(rows, hasLength(2));
    var steerRow = rows.where((r) => r.id == sent.id).single;
    expect(steerRow.pending, isFalse);
    expect(steerRow.steering, isTrue, reason: 'echo only means accepted');
    expect((steerRow.toChatMessage() as UserMsg).steering, isTrue);
    expect(index(s.epk)?.status, SessionActivity.working);
    expect(index(s.epk)?.lastMessagePreview, 'refine this');

    s.ch.push(SteerConsumed(id: sent.id));
    await _settle();

    steerRow = messages(s.epk).where((r) => r.id == sent.id).single;
    expect(steerRow.pending, isFalse);
    expect(
      steerRow.steering,
      isFalse,
      reason: 'actual queue delivery clears label',
    );
    expect((steerRow.toChatMessage() as UserMsg).steering, isFalse);

    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'steer_consumed clears one steering label, not every queued steer',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u1', text: 'primary'));
      await _settle();

      await s.sync.sendMessage(
        'first steer',
        streamingBehavior: UserMessageStreamingBehavior.steer,
      );
      await s.sync.sendMessage(
        'second steer',
        streamingBehavior: UserMessageStreamingBehavior.steer,
      );
      await _settle();
      final first = s.ch.sent.whereType<UserMessage>().lastWhere(
        (m) => m.text == 'first steer',
      );
      final second = s.ch.sent.whereType<UserMessage>().lastWhere(
        (m) => m.text == 'second steer',
      );
      for (final sent in [first, second]) {
        s.ch.push(
          UserInput(
            id: sent.id,
            text: sent.text,
            streamingBehavior: UserMessageStreamingBehavior.steer,
          ),
        );
      }
      await _settle();
      expect(
        messages(s.epk).where((r) => r.id == first.id).single.steering,
        isTrue,
      );
      expect(
        messages(s.epk).where((r) => r.id == second.id).single.steering,
        isTrue,
      );

      s.ch.push(AgentChunk(inReplyTo: 'u1', delta: 'working'));
      await _settle();
      expect(
        messages(s.epk).where((r) => r.id == first.id).single.steering,
        isTrue,
      );
      expect(
        messages(s.epk).where((r) => r.id == second.id).single.steering,
        isTrue,
      );

      s.ch.push(SteerConsumed(id: first.id));
      await _settle();

      expect(
        messages(s.epk).where((r) => r.id == first.id).single.steering,
        isFalse,
      );
      expect(
        messages(s.epk).where((r) => r.id == second.id).single.steering,
        isTrue,
      );
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('agent_done clears only its steering label as a fallback', () async {
    final s = await setup();
    s.ch.push(UserInput(id: 'u1', text: 'primary'));
    await _settle();

    await s.sync.sendMessage(
      'first steer',
      streamingBehavior: UserMessageStreamingBehavior.steer,
    );
    await s.sync.sendMessage(
      'second steer',
      streamingBehavior: UserMessageStreamingBehavior.steer,
    );
    await _settle();
    final first = s.ch.sent.whereType<UserMessage>().lastWhere(
      (m) => m.text == 'first steer',
    );
    final second = s.ch.sent.whereType<UserMessage>().lastWhere(
      (m) => m.text == 'second steer',
    );
    for (final sent in [first, second]) {
      s.ch.push(
        UserInput(
          id: sent.id,
          text: sent.text,
          streamingBehavior: UserMessageStreamingBehavior.steer,
        ),
      );
    }
    await _settle();
    expect(
      messages(s.epk).where((r) => r.id == first.id).single.steering,
      isTrue,
    );
    expect(
      messages(s.epk).where((r) => r.id == second.id).single.steering,
      isTrue,
    );

    s.ch.push(AgentDone(inReplyTo: first.id));
    await _settle();

    expect(
      messages(s.epk).where((r) => r.id == first.id).single.steering,
      isFalse,
    );
    expect(
      messages(s.epk).where((r) => r.id == second.id).single.steering,
      isTrue,
    );
    s.conn.dispose();
    s.sync.dispose();
  });

  test('streaming delta does NOT write to the DB (#7)', () async {
    final s = await setup();
    final before = messages(s.epk).length;
    s.ch.push(AgentChunk(inReplyTo: 'r1', delta: 'partial...'));
    await _settle();
    expect(messages(s.epk).length, before, reason: 'no row for a delta');
    expect(s.sync.streaming, isNotNull);
    expect(s.sync.streaming!.buffer, 'partial...');
    s.conn.dispose();
    s.sync.dispose();
  });

  test('agent_done finalizes the streamed message + flips to idle', () async {
    final s = await setup();
    s.ch.push(AgentChunk(inReplyTo: 'r1', delta: 'done text'));
    await _settle();
    s.ch.push(AgentDone(inReplyTo: 'r1'));
    await _settle();

    final assistant = messages(
      s.epk,
    ).where((m) => m.role == MsgRole.assistant).toList();
    expect(assistant, hasLength(1));
    expect(assistant.first.text, 'done text');
    expect(s.sync.streaming, isNull);
    expect(index(s.epk)?.status, SessionActivity.idle);
    s.conn.dispose();
    s.sync.dispose();
  });

  test('cancel sends a Cancel frame for the active turn target', () async {
    final s = await setup();
    s.ch.push(UserInput(id: 'u1', text: 'hi'));
    await _settle();

    await s.sync.cancel('u1');
    await _settle();

    final cancel = s.ch.sent.whereType<Cancel>().single;
    expect(cancel.targetId, 'u1');
    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'cancelled stops the turn but preserves confirmed user history',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u1', text: 'keep this'));
      await _settle();
      s.ch.push(AgentChunk(inReplyTo: 'u1', delta: 'partial'));
      s.ch.push(Cancelled(inReplyTo: 'cancel-1', targetId: 'u1'));
      await _settle();

      final rows = messages(s.epk);
      expect(
        rows.where((m) => m.id == 'u1' && m.role == MsgRole.user),
        hasLength(1),
      );
      expect(rows.singleWhere((m) => m.id == 'u1').pending, isFalse);
      expect(s.sync.streaming, isNull);
      expect(s.sync.isWorking, isFalse);
      expect(index(s.epk)?.status, SessionActivity.idle);
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('cancelled removes a still-pending optimistic user row', () async {
    final s = await setup();
    await s.sync.sendMessage('stop before echo');
    await _settle();
    final id = (s.ch.sent.whereType<UserMessage>().last).id;
    expect(messages(s.epk).single.pending, isTrue);

    s.ch.push(Cancelled(inReplyTo: 'cancel-1', targetId: id));
    await _settle();

    expect(messages(s.epk), isEmpty);
    expect(s.sync.streaming, isNull);
    expect(s.sync.isWorking, isFalse);
    expect(index(s.epk)?.status, SessionActivity.idle);
    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'current internal error clears the stream without provider or send attribution',
    () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      await s.sync.sendMessage('draft awaiting echo');
      final turn = s.ch.sent.whereType<UserMessage>().single.id;
      expect(s.sync.isWorking, isTrue);
      s.ch.push(AgentChunk(inReplyTo: turn, delta: 'partial'));
      s.ch.push(
        ErrorMessage(
          inReplyTo: turn,
          code: 'internal_error',
          message:
              'Vendor: content blocked {"request_id":"private-97"}\n#0 secret stack',
        ),
      );
      await _settle();

      expect(s.sync.streaming, isNull);
      expect(s.sync.isWorking, isFalse);
      expect(index(s.epk)?.status, SessionActivity.idle);
      final rows = messages(s.epk);
      final notice = rows.singleWhere((r) => r.failure != null);
      expect(notice.failure, MessageFailure.chatError);
      expect(notice.failureCode, MessageFailureCode.internalError);
      expect(notice.text, isEmpty);
      expect(rows.map((r) => r.text), contains('partial'));
      final attempt = rows.singleWhere((r) => r.id == turn);
      expect(attempt.sendOutcome, isNull);
      expect(attempt.pending, isTrue);
      expect(s.ch.sent.whereType<UserMessage>(), hasLength(1));

      final box = LocalBoxes().openMsgsBox(s.epk, 'main');
      final serialized = jsonEncode(box.values.toList());
      expect(serialized, isNot(contains('private-97')));
      expect(serialized, isNot(contains('secret stack')));
      await box.close();
      final hydrated = await SessionReadRepository(
        LocalBoxes(),
      ).watchMessages(s.epk, 'main').first;
      final projected =
          hydrated.singleWhere((r) => r.id == notice.id).toChatMessage()
              as AssistantMsg;
      expect(projected.failure, MessageFailure.chatError);
      expect(projected.failureCode, MessageFailureCode.internalError);
    },
  );

  test('isWorking spans the whole turn (echo → agent_done)', () async {
    final s = await setup();
    expect(s.sync.isWorking, isFalse);
    final flags = <bool>[];
    final sub = s.sync.workingStream.listen(flags.add);

    s.ch.push(UserInput(id: 'u1', text: 'hi'));
    await _settle();
    expect(s.sync.isWorking, isTrue, reason: 'working from the echo');

    s.ch.push(AgentDone(inReplyTo: 'u1'));
    await _settle();
    expect(s.sync.isWorking, isFalse, reason: 'idle after agent_done');
    expect(flags, [true, false]);

    await sub.cancel();
    s.conn.dispose();
    s.sync.dispose();
  });

  test('switching sessions resets the in-memory turn state — working/streaming '
      'do NOT leak into the next chat (plan/32)', () async {
    final s = await setup();

    // Session 1 is mid-turn: working flag + streaming buffer populated.
    s.ch.push(AgentChunk(inReplyTo: 'r1', delta: 'thinking...'));
    await _settle();
    expect(s.sync.isWorking, isTrue);
    expect(s.sync.streaming, isNotNull);
    expect(s.sync.workingReplyTo, 'r1');

    final flags = <bool>[];
    final sub = s.sync.workingStream.listen(flags.add);

    // Switch the writer to a DIFFERENT session (what the chat does on a
    // tablet session switch). Must clear the in-memory signals.
    await s.sync.activate('epk_other_session', 'main');
    await _settle();

    expect(
      s.sync.isWorking,
      isFalse,
      reason: 'chat 2 must not inherit chat 1 working',
    );
    expect(
      s.sync.streaming,
      isNull,
      reason: 'chat 1 streaming buffer must not show in chat 2',
    );
    expect(s.sync.workingReplyTo, isNull);
    expect(
      flags,
      contains(false),
      reason: 'listeners are notified the flag cleared',
    );

    // The previous session's DURABLE index must stay "working" — the Pi
    // may still be mid-turn and Home reflects it (relay broadcast + DB).
    // Clearing the in-memory signals must NOT idle the box row.
    expect(
      index(s.epk)?.status,
      SessionActivity.working,
      reason: 'switching away must not idle chat 1 in the DB',
    );

    await sub.cancel();
    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'cursor: streaming is seeded EMPTY at turn start, before any chunk',
    () async {
      final s = await setup();
      expect(s.sync.streaming, isNull);

      // Optimistic send seeds the thinking cursor (online).
      await s.sync.sendMessage('hi');
      await _settle();
      expect(s.sync.streaming, isNotNull, reason: 'cursor during thinking');
      expect(s.sync.streaming!.buffer, isEmpty);

      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test(
    'cursor: foreign echo seeds it; a text-less turn clears it on done',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u9', text: 'from terminal'));
      await _settle();
      expect(s.sync.streaming, isNotNull, reason: 'cursor before any chunk');
      expect(s.sync.streaming!.buffer, isEmpty);

      // Turn produces no text (e.g. only tool calls) → done still clears it.
      s.ch.push(AgentDone(inReplyTo: 'u9'));
      await _settle();
      expect(s.sync.streaming, isNull, reason: 'done clears the cursor');
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('cursor: a chunk appends onto the seeded empty buffer', () async {
    final s = await setup();
    s.ch.push(UserInput(id: 'u1', text: 'hi'));
    await _settle();
    s.ch.push(AgentChunk(inReplyTo: 'u1', delta: 'tok'));
    await _settle();
    expect(s.sync.streaming!.buffer, 'tok', reason: 'appended, not replaced');
    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'sequential: text → tool → text renders in chronological order',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u1', text: 'go'));
      await _settle();
      s.ch.push(AgentChunk(inReplyTo: 'u1', delta: 'let me check'));
      await _settle(); // 16ms flush settles into the streaming buffer
      s.ch.push(ToolRequest(toolCallId: 'tc1', tool: 'Read', args: {}));
      await _settle();
      s.ch.push(ToolResult(toolCallId: 'tc1', result: {'ok': true}));
      await _settle();
      s.ch.push(AgentChunk(inReplyTo: 'u1', delta: 'all done'));
      await _settle();
      s.ch.push(AgentDone(inReplyTo: 'u1'));
      await _settle();

      final m = messages(s.epk);
      expect(m.map((r) => r.role), [
        MsgRole.user,
        MsgRole.assistant,
        MsgRole.tool,
        MsgRole.assistant,
      ], reason: 'pre-tool text, then tool, then post-tool text — in order');
      expect(m[1].text, 'let me check');
      expect(m[2].tool?.tool, 'Read');
      expect(m[3].text, 'all done');
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  for (final count in [100, 1000]) {
    test('W4 counts: replay with $count visible rows', () async {
      final boxes = _ReplayProbeBoxes();
      final s = await setup(sendBoxes: boxes);
      final raw = await LocalBoxes().msgsBox(s.epk, 'main');
      addTearDown(() {
        s.sync.dispose();
        s.conn.dispose();
      });
      SessionHistory history(String prefix) => SessionHistory(
        inReplyTo: 'fixture',
        sessionStartedAt: 0,
        events: [
          for (var i = 0; i < count; i++)
            UserInputEvt(ts: i + 1, id: 'u$i', text: '$prefix $i'),
        ],
        truncated: true,
        eos: true,
      );
      final seeded = s.sync.truncatedChanges.first;
      s.ch.push(history('original'));
      await seeded.timeout(const Duration(seconds: 15));
      final initial = Completer<void>();
      var publications = 0;
      List<MessageRecord> latest = [];
      final reader = SessionReadRepository(LocalBoxes())
          .watchMessages(s.epk, 'main')
          .listen((rows) {
            latest = rows;
            if (!initial.isCompleted) {
              initial.complete();
            } else {
              publications++;
            }
          });
      addTearDown(reader.cancel);
      await initial.future.timeout(const Duration(seconds: 3));
      expect(latest, hasLength(count));
      var chunkWrites = 0;
      final chunkWatch = raw.watch().listen((_) => chunkWrites++);
      try {
        for (var i = 1; i <= 5; i++) {
          final flushed = s.sync.streamingStream.firstWhere(
            (streaming) => streaming?.buffer == 'x' * i,
          );
          s.ch.push(AgentChunk(inReplyTo: 'u${count - 1}', delta: 'x'));
          await flushed.timeout(const Duration(seconds: 3));
        }
        await Future<void>.delayed(Duration.zero);
      } finally {
        await chunkWatch.cancel();
      }
      debugPrintSynchronously(
        'W4 chunk rows $count writes=$chunkWrites publications=$publications',
      );
      expect((chunkWrites, publications), (0, 0));
      for (final changed in [false, true]) {
        publications = 0;
        final probe = _ReplayBoxProbe(raw, count, changed: changed);
        boxes.armed = probe;
        final prefix = changed ? 'changed' : 'original';
        s.ch.push(history(prefix));
        await probe.comparedOrWritten.future.timeout(
          const Duration(seconds: 15),
        );
        await Future<void>.delayed(Duration.zero);
        debugPrintSynchronously(
          'W4 replay $count changed=$changed writes=${probe.writes} publications=$publications',
        );
        expect(probe.writes, changed ? count : 0);
        expect(latest.map((row) => row.text), [
          for (var i = 0; i < count; i++) '$prefix $i',
        ]);
        expect(publications, changed ? 1 : 0);
      }
    });
  }

  SessionHistory replayHistory(
    String prefix,
    int length, {
    bool truncated = false,
  }) => SessionHistory(
    inReplyTo: 'replay-$prefix',
    sessionStartedAt: 0,
    events: [
      for (var i = 0; i < length; i++)
        UserInputEvt(ts: i + 1, id: '$prefix-$i', text: '$prefix $i'),
    ],
    truncated: truncated,
    eos: true,
  );

  test(
    'W4 batches delete/put and does not swallow live writes or cancel peers',
    () async {
      final boxes = _ReplayProbeBoxes();
      final s = await setup(sendBoxes: boxes);
      addTearDown(() {
        s.sync.dispose();
        s.conn.dispose();
      });
      final seeded = s.sync.truncatedChanges.first;
      s.ch.push(replayHistory('old', 3, truncated: true));
      await seeded.timeout(const Duration(seconds: 3));
      final raw = await boxes.msgsBox(s.epk, 'main');
      final other = await boxes.msgsBox(s.epk, 'other');
      final read = SessionReadRepository(LocalBoxes());
      final mainEmits = <List<String>>[];
      final otherEmits = <List<String>>[];
      final afterLive = Completer<void>();
      final main = read.watchMessages(s.epk, 'main').listen((rows) {
        final ids = rows.map((row) => row.id).toList();
        mainEmits.add(ids);
        if (ids.contains('follow-up') && !afterLive.isCompleted) {
          afterLive.complete();
        }
      });
      final sibling = read.watchMessages(s.epk, 'other').listen((rows) {
        otherEmits.add(rows.map((row) => row.id).toList());
      });
      var cancelledEmits = 0;
      final cancelDuringReplay = read.watchMessages(s.epk, 'main').listen((_) {
        cancelledEmits++;
      });
      addTearDown(main.cancel);
      addTearDown(sibling.cancel);
      addTearDown(cancelDuringReplay.cancel);
      await Future<void>.delayed(Duration.zero);

      final entered = Completer<void>();
      final release = Completer<void>();
      final probe = _ReplayBoxProbe(
        raw,
        2,
        changed: true,
        afterDelete: (_) async {
          entered.complete();
          await release.future;
        },
      );
      boxes.armed = probe;
      s.ch.push(replayHistory('new', 2));
      await entered.future.timeout(const Duration(seconds: 3));
      final cancelledAt = cancelledEmits;
      try {
        await cancelDuringReplay.cancel();
        final ordinary = MessageRecord(
          id: 'ordinary',
          seq: 9,
          role: MsgRole.user,
          text: 'ordinary',
          ts: DateTime.utc(2026),
        ).toJson();
        await raw.put(9, ordinary);
        await raw.delete(9);
        await other.put(9, ordinary);
        // Both a second replay and an ordinary live event queue behind the gate.
        s.ch.push(replayHistory('new', 2));
        s.ch.push(UserInput(id: 'follow-up', text: 'live'));
      } finally {
        release.complete();
      }
      await afterLive.future.timeout(const Duration(seconds: 3));
      expect(probe.writes, 3);
      expect(
        cancelledAt,
        1,
        reason: 'the committed delete did not publish a partial snapshot',
      );
      expect(cancelledEmits, cancelledAt);
      expect(otherEmits, [
        [],
        ['ordinary'],
      ]);
      expect(mainEmits, [
        ['old-0', 'old-1', 'old-2'],
        ['old-0', 'old-1', 'old-2', 'ordinary'],
        ['old-0', 'old-1', 'old-2'],
        ['new-0', 'new-1'],
        ['new-0', 'new-1', 'follow-up'],
      ]);
    },
  );

  test(
    'W4 failed replay publishes accepted rows and leaves the live queue usable',
    () async {
      final boxes = _ReplayProbeBoxes();
      final reported = Completer<Object>();
      final errorZone = Zone.current.fork(
        specification: ZoneSpecification(
          handleUncaughtError: (_, _, _, error, _) {
            if (!reported.isCompleted) reported.complete(error);
          },
        ),
      );
      final s = await errorZone.run(() => setup(sendBoxes: boxes));
      addTearDown(() {
        s.sync.dispose();
        s.conn.dispose();
      });
      final seeded = s.sync.truncatedChanges.first;
      s.ch.push(replayHistory('old', 1, truncated: true));
      await seeded.timeout(const Duration(seconds: 3));
      final raw = await boxes.msgsBox(s.epk, 'main');
      final emits = <List<String>>[];
      final afterLive = Completer<void>();
      final reader = SessionReadRepository(LocalBoxes())
          .watchMessages(s.epk, 'main')
          .listen((rows) {
            final ids = rows.map((row) => row.id).toList();
            emits.add(ids);
            if (ids.contains('after-error') && !afterLive.isCompleted) {
              afterLive.complete();
            }
          });
      addTearDown(reader.cancel);
      await Future<void>.delayed(Duration.zero);

      final entered = Completer<void>();
      final release = Completer<void>();
      const failure = FileSystemException(
        'fixture: replay disk write rejected',
      );
      boxes.armed = _ReplayBoxProbe(
        raw,
        3,
        changed: true,
        beforePut: (key) async {
          if (key != 2) return;
          entered.complete();
          await release.future;
          throw failure;
        },
      );
      s.ch.push(replayHistory('accepted', 3));
      await entered.future.timeout(const Duration(seconds: 3));
      final emissionsBeforeFailure = emits.length;
      s.ch.push(UserInput(id: 'after-error', text: 'still works'));
      release.complete();
      expect(
        await reported.future.timeout(const Duration(seconds: 3)),
        same(failure),
      );
      await afterLive.future.timeout(const Duration(seconds: 3));
      expect(emissionsBeforeFailure, 1);
      expect(emits, [
        ['old-0'],
        ['accepted-0', 'accepted-1'],
        ['accepted-0', 'accepted-1', 'after-error'],
      ]);
      expect(
        s.sync.isTruncated(s.epk, 'main'),
        isTrue,
        reason: 'failed snapshot did not publish its metadata',
      );
    },
  );

  test('re-applying an IDENTICAL SessionHistory is idempotent — no box churn, '
      'so the relay re-sending history on every reconnect no longer tears the '
      'list down and rebuilds it (plan/32 flicker fix)', () async {
    final s = await setup();
    final read = SessionReadRepository(LocalBoxes());
    var emits = 0;
    final sub = read.watchMessages(s.epk, 'main').listen((_) => emits++);
    await _settle();

    SessionHistory hist(String inReplyTo) => SessionHistory(
      inReplyTo: inReplyTo,
      sessionStartedAt: 0,
      events: const [
        UserInputEvt(ts: 1, id: 'u1', text: 'hi'),
        AgentMessageEvt(ts: 2, inReplyTo: 'a1', text: 'hello'),
        ToolRequestEvt(ts: 3, toolCallId: 'c1', tool: 'Read', args: null),
      ],
      eos: true,
    );

    s.ch.push(hist('sync1'));
    await _settle();
    final afterFirst = emits;
    expect(afterFirst, greaterThan(1), reason: 'first apply populates rows');
    expect(messages(s.epk).map((r) => r.role), [
      MsgRole.user,
      MsgRole.assistant,
      MsgRole.tool,
    ]);

    // Relay re-delivers the SAME history (different in_reply_to, identical
    // events) — the reconcile must write nothing → no watch event → no emit.
    s.ch.push(hist('sync2'));
    await _settle();
    expect(
      emits,
      afterFirst,
      reason: 'identical re-apply must not emit (no list rebuild/flicker)',
    );

    await sub.cancel();
    s.conn.dispose();
    s.sync.dispose();
  });

  // LOCAL(20261113-5): the session_history truncated flag must drive the
  // truncation-banner state: set on truncated:true, cleared on truncated:false.
  test(
    'session_history truncated flag is tracked per room (set + clear)',
    () async {
      final s = await setup();

      SessionHistory hist(String syncId, {bool truncated = false}) =>
          SessionHistory(
            inReplyTo: syncId,
            sessionStartedAt: 0,
            events: const [
              UserInputEvt(ts: 1, id: 'u1', text: 'hi'),
              AgentMessageEvt(ts: 2, inReplyTo: 'a1', text: 'hello'),
            ],
            eos: true,
            truncated: truncated,
          );

      expect(s.sync.isTruncated(s.epk, 'main'), isFalse);

      s.ch.push(hist('sync1', truncated: true));
      await _settle();
      expect(s.sync.isTruncated(s.epk, 'main'), isTrue);

      // Next delivery without truncation clears the flag again.
      s.ch.push(hist('sync2', truncated: false));
      await _settle();
      expect(s.sync.isTruncated(s.epk, 'main'), isFalse);

      s.conn.dispose();
      s.sync.dispose();
    },
  );

  // LOCAL(20261113): the host emits one agent_message event per text block,
  // all sharing in_reply_to. Duplicate row ids broke the chat list's
  // ValueKey(msg.id) while scrolling (blank viewport) — segments must get
  // unique ids, and re-applying the same history must stay idempotent.
  test(
    'history with repeated in_reply_to (multi-block assistant reply) '
    'de-duplicates row ids with #seg suffixes; re-apply stays idempotent',
    () async {
      final s = await setup();

      SessionHistory hist(String syncId) => SessionHistory(
        inReplyTo: syncId,
        sessionStartedAt: 0,
        events: const [
          UserInputEvt(ts: 1, id: 'u1', text: 'hi'),
          AgentMessageEvt(ts: 2, inReplyTo: 'a1', text: 'block one'),
          AgentMessageEvt(ts: 3, inReplyTo: 'a1', text: 'block two'),
          AgentMessageEvt(ts: 4, inReplyTo: 'a1', text: 'block three'),
        ],
        eos: true,
      );

      s.ch.push(hist('sync1'));
      await _settle();
      expect(
        messages(
          s.epk,
        ).where((r) => r.role == MsgRole.assistant).map((r) => r.id),
        ['a1', 'a1#seg1', 'a1#seg2'],
      );

      // Same events re-delivered under a new envelope id: dedupe is
      // deterministic → identical ids → reconcile must not churn the box.
      s.ch.push(hist('sync2'));
      await _settle();
      expect(
        messages(
          s.epk,
        ).where((r) => r.role == MsgRole.assistant).map((r) => r.id),
        ['a1', 'a1#seg1', 'a1#seg2'],
      );

      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test(
    'switching the writer to a new session: a late frame from the OLD '
    "connection is dropped — it neither writes the new box nor appears in the "
    "new session's read projection (plan/32f session-switch bleed)",
    () async {
      final s = await setup(); // bound to s.epk (peer A)
      s.ch.push(UserInput(id: 'a1', text: 'from chat1'));
      await _settle();
      expect(messages(s.epk), hasLength(1));

      // Switch the writer to chat 2 (epkB) WITHOUT a new channel — simulates
      // the window where the chat calls activate(epkB) before switchTo tears
      // the old peer's channel down. _activeEpk moves; the old channel (origin
      // = peer A) is still draining.
      const epkB = 'epk_chat2_zzz';
      final read = SessionReadRepository(LocalBoxes());
      final seenLens = <int>[];
      final sub = read
          .watchMessages(epkB, 'main')
          .listen((rows) => seenLens.add(rows.length));
      await s.sync.activate(epkB, 'main');
      await _settle();

      // Straggler frame on the OLD (peer A) channel.
      s.ch.push(UserInput(id: 'late', text: 'late chat1'));
      await _settle();

      expect(
        messages(epkB),
        isEmpty,
        reason: 'old-connection frame must not bleed into the new box',
      );
      expect(
        seenLens.every((n) => n == 0),
        isTrue,
        reason: "chat 2's projection never shows chat 1 rows",
      );
      expect(
        messages(s.epk),
        hasLength(1),
        reason: 'chat 1 box keeps exactly its own row (late frame dropped)',
      );

      await sub.cancel();
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test('compaction ServerMessage writes a system row that projects to a '
      'CompactionMsg system bubble (plan/32)', () async {
    final s = await setup();
    s.ch.push(
      Compaction(
        summary: 'recapped the thread',
        tokensBefore: 12000,
        ts: 1700000000000,
      ),
    );
    await _settle();

    final m = messages(s.epk);
    expect(m, hasLength(1));
    expect(m.first.role, MsgRole.compaction);
    expect(m.first.text, 'recapped the thread');
    expect(m.first.tokensBefore, 12000);
    // Projects to the domain system-bubble message.
    expect(m.first.toChatMessage(), isA<CompactionMsg>());

    s.conn.dispose();
    s.sync.dispose();
  });

  test('compaction event in session_history reconstructs the system row on '
      're-sync (plan/32)', () async {
    final s = await setup();
    s.ch.push(
      SessionHistory(
        inReplyTo: 'sync1',
        sessionStartedAt: 0,
        events: const [
          UserInputEvt(ts: 1, id: 'u1', text: 'hi'),
          AgentMessageEvt(ts: 2, inReplyTo: 'a1', text: 'hello'),
          CompactionEvt(ts: 3, summary: 'compacted', tokensBefore: 5000),
        ],
        eos: true,
      ),
    );
    await _settle();

    final m = messages(s.epk);
    expect(m.map((r) => r.role), [
      MsgRole.user,
      MsgRole.assistant,
      MsgRole.compaction,
    ]);
    expect(m.last.text, 'compacted');
    expect(m.last.tokensBefore, 5000);
    expect(m.last.toChatMessage(), isA<CompactionMsg>());

    s.conn.dispose();
    s.sync.dispose();
  });

  test(
    'clearActiveSession wipes rows, index, and in-memory turn state',
    () async {
      final s = await setup();
      s.ch.push(UserInput(id: 'u1', text: 'hi'));
      await _settle();
      expect(messages(s.epk), hasLength(1));
      expect(s.sync.isWorking, isTrue);
      expect(s.sync.streaming, isNotNull);

      await s.sync.clearActiveSession();
      await _settle();
      expect(messages(s.epk), isEmpty);
      expect(index(s.epk), isNull);
      expect(s.sync.isWorking, isFalse);
      expect(s.sync.streaming, isNull);
      s.conn.dispose();
      s.sync.dispose();
    },
  );

  test(
    'relay working=false clears stale active-chat local working state',
    () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final started = s.sync.workingStream.first.timeout(
        const Duration(seconds: 2),
      );
      s.ch.push(UserInput(id: 'u1', text: 'hi'));
      expect(await started, isTrue);

      final remoteWorking = _nextRoom(s.conn, 'main', (room) => room.working);
      s.ch.pushControl(
        RoomAnnounced(peer: s.epk, roomId: 'main', startedAt: 1),
      );
      s.ch.pushControl(_workingMeta(s.epk, true));
      await remoteWorking;
      expect(s.sync.isWorking, isTrue);

      final idle = _nextRoom(s.conn, 'main', (room) => !room.working);
      s.ch.pushControl(_workingMeta(s.epk, false));
      await idle;
      expect(s.conn.isRoomWorking(s.epk, 'main'), isFalse);
      expect(s.sync.isWorking, isFalse);
      expect(s.sync.streaming, isNull);
    },
  );

  group('active room working metadata', () {
    test('coalesced start and end settle a confirmed empty reply', () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      final started = s.sync.workingStream.first.timeout(
        const Duration(seconds: 2),
      );
      s.ch.push(UserInput(id: 'fast', text: 'hi'));
      expect(await started, isTrue);
      expect(s.sync.streaming?.inReplyTo, 'fast');
      expect(s.conn.roomsFor(s.epk), isEmpty);

      final idle = _nextRoom(s.conn, 'main', (room) => !room.working);
      s.ch.pushControl(
        RoomAnnounced(peer: s.epk, roomId: 'main', startedAt: 1),
      );
      s.ch.pushControl(_workingMeta(s.epk, true));
      s.ch.pushControl(_workingMeta(s.epk, false));
      await idle;
      expect(s.conn.isRoomWorking(s.epk, 'main'), isFalse);
      expect(s.sync.isWorking, isFalse);
      expect(s.sync.workingReplyTo, isNull);
      expect(s.sync.streaming, isNull);
    });

    test(
      'idle snapshots and sibling/model updates preserve a slow reply',
      () async {
        final s = await setup();
        addTearDown(s.conn.dispose);
        addTearDown(s.sync.dispose);
        final announced = _nextRoom(s.conn, 'main', (room) => !room.working);
        s.ch.pushControl(
          RoomAnnounced(peer: s.epk, roomId: 'main', startedAt: 1),
        );
        await announced;
        final locallyWorking = _nextRoom(
          s.conn,
          'main',
          (room) => room.working,
        );
        await s.sync.sendMessage('fresh');
        await locallyWorking;
        final fresh = s.ch.sent.whereType<UserMessage>().single;

        final firstIdle = _nextRoom(s.conn, 'main', (room) => !room.working);
        s.ch.pushControl(
          RoomsSnapshot(
            peer: s.epk,
            rooms: const [
              RoomInfo(roomId: 'main', startedAt: 1),
              RoomInfo(roomId: 'sibling', startedAt: 1, working: true),
            ],
          ),
        );
        await firstIdle;
        expect(
          s.sync.isWorking,
          isTrue,
          reason: 'local working is not a relay start',
        );
        expect(s.sync.workingReplyTo, fresh.id);
        expect(s.sync.streaming?.inReplyTo, fresh.id);
        expect(messages(s.epk).single.pending, isTrue);

        // Confirm the send, then let a tokenless turn stay cancellable until
        // the actual relay end. A working-free model update and the sibling's
        // idle edge arrive while the active room's explicit start is armed.
        final echoed = SessionReadRepository(LocalBoxes())
            .watchMessages(s.epk, 'main')
            .firstWhere(
              (rows) => rows.any((row) => row.id == fresh.id && !row.pending),
            )
            .timeout(const Duration(seconds: 2));
        s.ch.push(UserInput(id: fresh.id, text: fresh.text));
        await echoed;
        s.ch.pushControl(_workingMeta(s.epk, true));
        final siblingIdle = _nextRoom(
          s.conn,
          'sibling',
          (room) => !room.working,
        );
        s.ch.pushControl(_workingMeta(s.epk, false, room: 'sibling'));
        await siblingIdle;
        final modelUpdated = _nextRoom(
          s.conn,
          'main',
          (room) => room.model == 'test-model',
        );
        s.ch.pushControl(
          RoomMetaUpdated(
            peer: s.epk,
            roomId: 'main',
            model: 'test-model',
            hasThinking: false,
          ),
        );
        await modelUpdated;
        expect(s.sync.isWorking, isTrue);
        expect(s.sync.workingReplyTo, fresh.id);
        expect(s.sync.streaming?.buffer, isEmpty);
        final ended = s.sync.workingStream
            .firstWhere((on) => !on)
            .timeout(const Duration(seconds: 2));
        s.ch.pushControl(_workingMeta(s.epk, false));
        await ended;
        expect(s.sync.streaming, isNull);
      },
    );

    test(
      'end from a previous reply is not inherited by a fresh reply',
      () async {
        final s = await setup();
        addTearDown(s.conn.dispose);
        addTearDown(s.sync.dispose);
        final started = s.sync.workingStream.first.timeout(
          const Duration(seconds: 2),
        );
        s.ch.push(UserInput(id: 'old', text: 'old prompt'));
        await started;
        final remoteWorking = _nextRoom(s.conn, 'main', (room) => room.working);
        s.ch.pushControl(
          RoomAnnounced(peer: s.epk, roomId: 'main', startedAt: 1),
        );
        s.ch.pushControl(_workingMeta(s.epk, true));
        await remoteWorking;

        await s.sync.sendMessage('fresh while old end is pending');
        final fresh = s.ch.sent.whereType<UserMessage>().single;
        final echoed = SessionReadRepository(LocalBoxes())
            .watchMessages(s.epk, 'main')
            .firstWhere(
              (rows) => rows.any((row) => row.id == fresh.id && !row.pending),
            )
            .timeout(const Duration(seconds: 2));
        s.ch.push(UserInput(id: fresh.id, text: fresh.text));
        await echoed;
        final idle = _nextRoom(s.conn, 'main', (room) => !room.working);
        s.ch.pushControl(_workingMeta(s.epk, true)); // Repeat of the old start.
        s.ch.pushControl(_workingMeta(s.epk, false));
        await idle;
        expect(s.sync.isWorking, isTrue);
        expect(s.sync.workingReplyTo, fresh.id);
        expect(s.sync.streaming?.inReplyTo, fresh.id);
      },
    );

    test(
      'room idle does not discard partial text before the reply ends',
      () async {
        final s = await setup();
        addTearDown(s.conn.dispose);
        addTearDown(s.sync.dispose);
        final started = s.sync.workingStream.first.timeout(
          const Duration(seconds: 2),
        );
        s.ch.push(UserInput(id: 'slow', text: 'slow reply'));
        await started;
        final remoteWorking = _nextRoom(s.conn, 'main', (room) => room.working);
        s.ch.pushControl(
          RoomAnnounced(peer: s.epk, roomId: 'main', startedAt: 1),
        );
        s.ch.pushControl(_workingMeta(s.epk, true));
        await remoteWorking;
        final streamed = s.sync.streamingStream
            .firstWhere((row) => row?.buffer == 'partial')
            .timeout(const Duration(seconds: 2));
        s.ch.push(AgentChunk(inReplyTo: 'slow', delta: 'partial'));
        await streamed;

        final idle = _nextRoom(s.conn, 'main', (room) => !room.working);
        s.ch.pushControl(_workingMeta(s.epk, false));
        await idle;
        expect(s.sync.streaming?.buffer, 'partial');
        expect(s.sync.isWorking, isTrue);
        expect(s.sync.workingReplyTo, 'slow');
        final completed = SessionReadRepository(LocalBoxes())
            .watchMessages(s.epk, 'main')
            .firstWhere(
              (rows) => rows.any((row) => row.text == 'partial reply'),
            )
            .timeout(const Duration(seconds: 2));
        s.ch.push(AgentChunk(inReplyTo: 'slow', delta: ' reply'));
        s.ch.push(AgentDone(inReplyTo: 'slow'));
        await completed;
        expect(s.sync.isWorking, isFalse);
        expect(s.sync.streaming, isNull);
      },
    );
  });

  // Plan/32 safety net — a sent message whose echo never comes back must not
  // spin forever; the optimistic bubble is removed SILENTLY after the timeout.
  group('no-echo send timeout', () {
    const short = Duration(milliseconds: 60);

    test(
      'history confirms before timeout and keeps the local send time',
      () async {
        final s = await setup(
          pendingSendTimeout: const Duration(milliseconds: 300),
        );
        addTearDown(s.conn.dispose);
        addTearDown(s.sync.dispose);
        await s.sync.sendMessage('hello');
        await _settle();
        final original = messages(s.epk).single;
        expect(original.pending, isTrue);

        s.ch.push(
          SessionHistory(
            inReplyTo: 'sync1',
            sessionStartedAt: 0,
            events: [UserInputEvt(ts: 1, id: original.id, text: 'hello')],
            eos: true,
          ),
        );
        await _settle();
        expect(messages(s.epk).single.pending, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 350));
        await _settle();

        final confirmed = messages(s.epk).single;
        expect(confirmed.id, original.id);
        expect(confirmed.sendOutcome, isNull);
        expect(confirmed.localOrigin, isTrue);
        expect(confirmed.ts, original.ts);
        expect(s.ch.sent.whereType<UserMessage>(), hasLength(1));
      },
    );

    test('a failed transport write keeps the attempt unconfirmed', () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      s.ch.failUserWrite = true;

      await s.sync.sendMessage('might have arrived');
      await _settle();

      final row = messages(s.epk).single;
      expect(row.text, 'might have arrived');
      expect(row.sendOutcome, UserMsgStatus.unconfirmed);
      expect(row.pending, isFalse);
      expect(row.localOrigin, isTrue);
      expect(s.sync.isWorking, isFalse);
      expect(s.sync.streaming, isNull);
      expect(s.sync.debugPendingSendTimerCount, 0);
      expect(s.ch.sent.whereType<UserMessage>().single.id, row.id);
    });

    test('deleteUnconfirmedUserMessage drops the settled unconfirmed row', () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      s.ch.failUserWrite = true;

      await s.sync.sendMessage('might have arrived');
      await _settle();
      final row = messages(s.epk).single;
      expect(row.sendOutcome, UserMsgStatus.unconfirmed);

      await s.sync.deleteUnconfirmedUserMessage(row.id);
      await _settle();
      expect(messages(s.epk), isEmpty);

      // Unknown id is a no-op.
      await s.sync.deleteUnconfirmedUserMessage('nope');
      await _settle();
      expect(messages(s.epk), isEmpty);
    });

    // LOCAL(20261213-1): a settled local row that predates a truncated
    // snapshot's window is dead weight — it must not be preserved, or it
    // pins itself to the newest end of the chat and reappears on every open.
    test('a truncated snapshot drops settled rows older than its window', () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      s.ch.failUserWrite = true;

      await s.sync.sendMessage('stale attempt');
      await _settle();
      final stale = messages(s.epk).single;
      expect(stale.sendOutcome, UserMsgStatus.unconfirmed);

      final windowStart = stale.ts.add(const Duration(minutes: 5));
      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync-trunc',
          sessionStartedAt: 0,
          events: [
            UserInputEvt(
              ts: windowStart.millisecondsSinceEpoch,
              id: 'fresh',
              text: 'inside the window',
            ),
          ],
          eos: true,
          truncated: true,
        ),
      );
      await _settle();
      expect(messages(s.epk).map((r) => r.id), ['fresh']);
    });

    test('an untruncated snapshot still preserves a settled local row', () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      s.ch.failUserWrite = true;

      await s.sync.sendMessage('stale attempt');
      await _settle();
      final stale = messages(s.epk).single;

      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync-plain',
          sessionStartedAt: 0,
          events: [
            UserInputEvt(
              ts: stale.ts.add(const Duration(minutes: 5)).millisecondsSinceEpoch,
              id: 'fresh',
              text: 'inside the window',
            ),
          ],
          eos: true,
        ),
      );
      await _settle();
      expect(messages(s.epk).map((r) => r.id), contains(stale.id));
    });

    test('deleteUnconfirmedUserMessage refuses a confirmed turn', () async {
      final s = await setup();
      addTearDown(s.conn.dispose);
      addTearDown(s.sync.dispose);
      await s.sync.sendMessage('kept');
      await _settle();
      final original = messages(s.epk).single;
      s.ch.push(
        SessionHistory(
          inReplyTo: 'sync1',
          sessionStartedAt: 0,
          events: [UserInputEvt(ts: 1, id: original.id, text: 'kept')],
          eos: true,
        ),
      );
      await _settle();
      final row = messages(s.epk).single;
      expect(row.pending, isFalse);
      expect(row.sendOutcome, isNull);

      await s.sync.deleteUnconfirmedUserMessage(row.id);
      await _settle();
      expect(messages(s.epk), hasLength(1));
      expect(messages(s.epk).single.id, row.id);
    });

    test(
      'an unconfirmed attempt survives restart and reconciles by id',
      () async {
        final s = await setup(pendingSendTimeout: Duration.zero);
        addTearDown(s.conn.dispose);
        await s.sync.sendMessage('same text');
        await _settle();
        final original = messages(s.epk).single;
        expect(original.sendOutcome, UserMsgStatus.unconfirmed);
        s.sync.dispose();

        final reopened = SyncService(s.conn, LocalBoxes(), s.unread);
        addTearDown(reopened.dispose);
        s.ch.emitStatusOnline();
        await _settle();
        const otherId = 'other-device';
        void history({required bool includeOriginal}) {
          s.ch.push(
            SessionHistory(
              inReplyTo: 'sync',
              sessionStartedAt: 0,
              events: [
                UserInputEvt(ts: 1, id: otherId, text: 'same text'),
                if (includeOriginal)
                  UserInputEvt(ts: 2, id: original.id, text: 'same text'),
              ],
              eos: true,
            ),
          );
        }

        MessageRecord row(String id) =>
            messages(s.epk).singleWhere((r) => r.id == id);
        history(includeOriginal: false);
        await _settle();
        expect(row(original.id).sendOutcome, UserMsgStatus.unconfirmed);
        expect(row(otherId).localOrigin, isFalse);

        s.ch.push(UserInput(id: original.id, text: 'same text'));
        await _settle();
        expect(row(original.id).sendOutcome, isNull);
        history(includeOriginal: true);
        await _settle();
        expect(messages(s.epk), hasLength(2));
        expect(row(original.id).ts, original.ts);
        expect(row(original.id).localOrigin, isTrue);
        expect(row(original.id).pending, isFalse);
        expect(row(otherId).localOrigin, isFalse);
        expect(s.ch.sent.whereType<UserMessage>().single.id, original.id);
      },
    );

    test(
      '(a) no echo keeps the row and marks it delivery unconfirmed',
      () async {
        final s = await setup(pendingSendTimeout: short);
        await s.sync.sendMessage('hello');
        await _settle();
        expect(messages(s.epk), hasLength(1), reason: 'optimistic pending row');
        expect(messages(s.epk).first.pending, isTrue);
        expect(messages(s.epk).first.sendOutcome, isNull);
        expect(messages(s.epk).first.localOrigin, isTrue);
        expect(s.sync.isWorking, isTrue);
        expect(s.sync.streaming, isNotNull, reason: 'thinking cursor seeded');

        // No echo — wait past the timeout window.
        await Future<void>.delayed(const Duration(milliseconds: 140));
        await _settle();

        final row = messages(s.epk);
        expect(row, hasLength(1), reason: 'the text is never dropped');
        expect(row.first.text, 'hello');
        expect(row.first.pending, isFalse, reason: 'provisional state settled');
        expect(
          row.first.sendOutcome,
          UserMsgStatus.unconfirmed,
          reason: 'transport was called, the Pi may have received it',
        );
        expect(row.first.localOrigin, isTrue, reason: 'origin mark survives');
        expect(
          s.sync.isWorking,
          isFalse,
          reason: 'working cleared for this id',
        );
        expect(s.sync.streaming, isNull, reason: 'thinking cursor cleared');
        expect(index(s.epk)?.status, SessionActivity.idle);
        expect(s.sync.debugPendingSendTimerCount, 0);
        s.conn.dispose();
        s.sync.dispose();
      },
    );

    test(
      '(b) echo within the window confirms the row and cancels the timer',
      () async {
        final s = await setup(pendingSendTimeout: short);
        await s.sync.sendMessage('hello');
        await _settle();
        expect(s.sync.debugPendingSendTimerCount, 1, reason: 'timer armed');
        final id = s.ch.sent.whereType<UserMessage>().last.id;

        // Echo arrives promptly → confirms + disarms.
        s.ch.push(UserInput(id: id, text: 'hello'));
        await _settle();
        expect(messages(s.epk), hasLength(1));
        expect(
          messages(s.epk).first.pending,
          isFalse,
          reason: 'confirmed by echo',
        );
        expect(
          s.sync.debugPendingSendTimerCount,
          0,
          reason: 'echo cancelled timer',
        );

        // Wait PAST the timeout — the cancelled timer must NOT remove the row.
        await Future<void>.delayed(const Duration(milliseconds: 140));
        await _settle();
        expect(
          messages(s.epk),
          hasLength(1),
          reason: 'row survives the window',
        );
        expect(messages(s.epk).first.pending, isFalse);
        s.conn.dispose();
        s.sync.dispose();
      },
    );

    test(
      '(c) timers are cancelled on session switch and on dispose (no leak)',
      () async {
        // Session switch path.
        final s = await setup(pendingSendTimeout: short);
        await s.sync.sendMessage('one');
        await _settle();
        expect(s.sync.debugPendingSendTimerCount, 1);

        await s.sync.activate('epk_switch_target', 'main');
        await _settle();
        expect(
          s.sync.debugPendingSendTimerCount,
          0,
          reason: 'session switch cancels + clears pending timers',
        );

        // dispose path (fresh service so the switch above doesn't mask it).
        final s2 = await setup(pendingSendTimeout: short);
        await s2.sync.sendMessage('two');
        await _settle();
        expect(s2.sync.debugPendingSendTimerCount, 1);
        s2.sync.dispose();
        expect(
          s2.sync.debugPendingSendTimerCount,
          0,
          reason: 'dispose cancels + clears pending timers',
        );

        s.conn.dispose();
        s.sync.dispose();
        s2.conn.dispose();
      },
    );

    test('(d) an offline send is kept as not sent', () async {
      // No channel ever adopted → sendMessage takes the offline path. Nothing
      // left the device, so the row says so instead of pretending to send.
      final conn = ConnectionManager(
        factory: (_, _) async => _FakeChannel(),
        storage: _FakeStorage(),
      );
      final sync = SyncService(
        conn,
        LocalBoxes(),
        UnreadStore(LocalBoxes()),
        pendingSendTimeout: short,
      );
      final epk = 'epk_offline_${++_counter}';
      await sync.activate(epk, 'main');
      await _settle();

      await sync.sendMessage('typed while offline');
      await _settle();
      final row = messages(epk);
      expect(row, hasLength(1), reason: 'the typed text is kept');
      expect(row.first.text, 'typed while offline');
      expect(row.first.pending, isFalse, reason: 'nothing is in flight');
      expect(
        row.first.sendOutcome,
        UserMsgStatus.notSent,
        reason: 'the transport was never called',
      );
      expect(row.first.localOrigin, isTrue);
      expect(
        sync.debugPendingSendTimerCount,
        0,
        reason: 'nothing to wait for, so no timer',
      );
      expect(sync.isWorking, isFalse, reason: 'no turn was started');
      expect(conn.channel, isNull);

      await Future<void>.delayed(const Duration(milliseconds: 140));
      await _settle();
      expect(
        messages(epk).single.sendOutcome,
        UserMsgStatus.notSent,
        reason: 'stays not sent; never reaped',
      );
      conn.dispose();
      sync.dispose();
    });

    test(
      '(e) returning to a session settles a bubble already past the window',
      () async {
        // Quick exit then return: the live timer is cancelled on switch-away,
        // but _loadIndex re-arms on return using the saved ts → an already-stale
        // row fires immediately. Covers app-restart + quick-switch orphans.
        final s = await setup(pendingSendTimeout: short);
        await s.sync.sendMessage('hi');
        await _settle();
        expect(messages(s.epk), hasLength(1));

        // Leave quickly → live timer cancelled; row stays pending in the box.
        await s.sync.activate('epk_away_${++_counter}', 'main');
        await _settle();
        expect(
          s.sync.debugPendingSendTimerCount,
          0,
          reason: 'timers cleared on switch',
        );
        expect(
          messages(s.epk),
          hasLength(1),
          reason: 'orphaned row still in box',
        );

        // Time passes beyond the window while away from the session.
        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(
          messages(s.epk),
          hasLength(1),
          reason: 'no live timer reaps it while away',
        );

        // Return → load re-arms by ts → already stale → settled on arrival.
        await s.sync.activate(s.epk, 'main');
        await _settle();
        final row = messages(s.epk);
        expect(
          row,
          hasLength(1),
          reason: 'stale pending row is kept, not reaped',
        );
        expect(row.first.pending, isFalse);
        expect(row.first.sendOutcome, UserMsgStatus.unconfirmed);
        expect(row.first.text, 'hi');
        expect(s.sync.debugPendingSendTimerCount, 0);
        expect(s.ch.sent.whereType<UserMessage>(), hasLength(1));
        s.conn.dispose();
        s.sync.dispose();
      },
    );
  });

  group('room scoping (LOCAL patch)', () {
    test(
      'chunk from another room is dropped; same-room and legacy flow',
      () async {
        final s = await setup();
        // Crosstalk from a sibling session on the same host: foreign room tag.
        s.ch.push(
          AgentChunk(inReplyTo: 'u1', delta: 'foreign', room: 'other-room'),
        );
        await _settle();
        expect(
          s.sync.streaming,
          isNull,
          reason: 'foreign-room chunk must not open a streaming bubble',
        );
        // Same-room tagged chunk flows.
        s.ch.push(AgentChunk(inReplyTo: 'u1', delta: 'own', room: 'main'));
        await _settle();
        expect(s.sync.streaming!.buffer, 'own');
        // Untagged (old extension) still flows — back-compat.
        s.ch.push(AgentChunk(inReplyTo: 'u1', delta: ' legacy'));
        await _settle();
        expect(s.sync.streaming!.buffer, 'own legacy');
        s.conn.dispose();
        s.sync.dispose();
      },
    );

    test(
      'agent_done from another room does not clear streaming state',
      () async {
        final s = await setup();
        s.ch.push(
          AgentChunk(inReplyTo: 'u1', delta: 'streaming...', room: 'main'),
        );
        await _settle();
        s.ch.push(AgentDone(inReplyTo: 'u1', room: 'other-room'));
        await _settle();
        expect(
          s.sync.streaming,
          isNotNull,
          reason: 'foreign done must not finalize this room\'s segment',
        );
        s.ch.push(AgentDone(inReplyTo: 'u1', room: 'main'));
        await _settle();
        expect(s.sync.streaming, isNull);
        s.conn.dispose();
        s.sync.dispose();
      },
    );
  });
}
