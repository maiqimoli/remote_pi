// Plan/31 — ChatViewModel is a thin composer over the SSOT. A message written
// to the DB (via the channel → SyncService) must surface in ChatState.

import 'dart:async';
import 'dart:io';

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/data/local/boxes.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class _FakeChannel implements IChannel, IControlLink {
  @override
  Stream<BackgroundMessage> get backgroundMessages => _background.stream;

  final _background = StreamController<BackgroundMessage>.broadcast();
  final _ctrl = StreamController<ServerMessage>.broadcast();
  final _control = StreamController<ControlInbound>.broadcast();
  final List<ClientMessage> sent = [];
  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;
  @override
  Stream<ControlInbound> get controlFrames => _control.stream;
  @override
  void sendControl(Map<String, dynamic> json) {}
  @override
  Future<void> send(ClientMessage msg) async => sent.add(msg);
  @override
  Future<void> close() async {
    await _ctrl.close();
    await _background.close();
    await _control.close();
  }

  void push(ServerMessage m) => _ctrl.add(m);
  void pushBackground(BackgroundMessage m) => _background.add(m);
  void pushControl(ControlInbound m) => _control.add(m);
}

class _FakeSecureStorage implements FlutterSecureStorage {
  final Map<String, String> _s = {};
  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _s[key];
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
    if (value == null) {
      _s.remove(key);
    } else {
      _s[key] = value;
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const _peer = PeerRecord(
  remoteEpk: 'epk_chat',
  sessionName: 'Pi',
  relayUrl: 'ws://localhost',
  pairedAt: '2026-01-01T00:00:00Z',
);

class _FakeStorage extends PairingStorage {
  @override
  Future<List<PeerRecord>> listPeers() async => const [_peer];
  @override
  Future<PeerRecord?> loadPeer(String epk) async =>
      epk == _peer.remoteEpk ? _peer : null;
  @override
  Future<void> savePeer(PeerRecord r) async {}

  // In-memory rooms so a RoomAnnounced landing on the real ConnectionManager
  // (_persistRoomsForPeer) never touches flutter_secure_storage.
  final Map<String, List<PersistedRoom>> _rooms = {};
  @override
  Future<void> saveRooms(String epk, List<PersistedRoom> rooms) async =>
      _rooms[epk] = rooms;
  @override
  Future<List<PersistedRoom>> loadRooms(String epk) async =>
      _rooms[epk] ?? const [];
  @override
  Future<void> deleteRooms(String epk) async => _rooms.remove(epk);
}

late Directory _dir;

void main() {
  setUpAll(() async {
    _dir = Directory.systemTemp.createTempSync('rp_v2_chatvm_');
    await LocalBoxes.initForTest(_dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await _dir.delete(recursive: true);
  });

  test('density step 2: a flag-only history update notifies ChatReady', () async {
    final ch = _FakeChannel();
    final storage = _FakeStorage();
    final conn = ConnectionManager(factory: (_, _) async => ch, storage: storage);
    final boxes = LocalBoxes();
    await (await boxes.msgsBox(_peer.remoteEpk, 'main')).clear();
    final sync = SyncService(conn, boxes, UnreadStore(boxes));
    final prefs = Preferences(_FakeSecureStorage());
    await prefs.setSelectedPeerEpk(_peer.remoteEpk);
    await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');
    conn.adopt(ch, _peer);
    final vm = ChatViewModel(
      SessionReadRepository(boxes),
      sync,
      conn,
      prefs,
      storage,
    );
    addTearDown(() {
      vm.dispose();
      sync.dispose();
      conn.dispose();
      prefs.dispose();
      storage.dispose();
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final messages = (vm.state as ChatReady).messages;
    expect(messages, isEmpty);
    expect((vm.state as ChatReady).historyTruncated, isFalse);

    final flags = <bool>[];
    vm.addListener(() => flags.add((vm.state as ChatReady).historyTruncated));
    for (final truncated in [true, false]) {
      final changed = sync.truncatedChanges.first;
      ch.push(
        SessionHistory(
          inReplyTo: 'density-$truncated',
          sessionStartedAt: 0,
          events: const [],
          eos: true,
          truncated: truncated,
        ),
      );
      await changed.timeout(const Duration(seconds: 2));
      final state = vm.state as ChatReady;
      expect(state.messages, same(messages));
      expect(state.historyTruncated, truncated);
    }
    // LOCAL(20261213-1): the first snapshot also flips historyReady, which
    // emits its own notify — compare the flag transitions, not the raw
    // notification count.
    final transitions = <bool>[];
    for (final f in flags) {
      if (transitions.isEmpty || transitions.last != f) transitions.add(f);
    }
    expect(transitions, [true, false]);
  });

  test('density step 4: resends a wire-correlated prompt once, only in its room', () async {
    final ch = _FakeChannel();
    final storage = _FakeStorage();
    final conn = ConnectionManager(factory: (_, _) async => ch, storage: storage);
    final boxes = LocalBoxes();
    await (await boxes.msgsBox(_peer.remoteEpk, 'main')).clear();
    final sync = SyncService(conn, boxes, UnreadStore(boxes));
    final prefs = Preferences(_FakeSecureStorage());
    await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');
    conn.adopt(ch, _peer);
    final vm = ChatViewModel(SessionReadRepository(boxes), sync, conn, prefs, storage);
    addTearDown(() {
      vm.dispose();
      sync.dispose();
      conn.dispose();
      prefs.dispose();
      storage.dispose();
    });
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 65));
    ch.pushControl(const RoomAnnounced(peer: 'epk_chat', roomId: 'main', startedAt: 1));
    await settle();

    const image = WireImage(data: 'AA==', mime: 'image/jpeg');
    ch.push(UserInput(id: 'u-retry', text: 'exact original', image: image));
    await settle();
    expect(vm.isWorking, isTrue);
    expect(vm.retryCandidate, isNull);
    ch.push(ErrorMessage(code: 'provider_error', message: 'Provider error'));
    await settle();
    final unlinked = (vm.state as ChatReady).messages.whereType<AssistantMsg>().last;
    expect(unlinked.retryUserId, isNull);
    expect(vm.retryCandidate, isNull);

    ch.push(UserInput(id: 'real', text: 'exact second original', image: image));
    await settle();
    ch.push(ErrorMessage(inReplyTo: 'real', code: 'provider_error', message: 'Provider error'));
    await settle();
    final candidate = vm.retryCandidate;
    expect(candidate?.id, 'real');
    expect(ch.sent.whereType<UserMessage>(), isEmpty, reason: 'never automatically sends');

    conn.switchRoom('different');
    await vm.retryLastFailure(candidate!);
    expect(ch.sent.whereType<UserMessage>(), isEmpty);
    conn.switchRoom('main');
    final racing = sync.retryMessage(candidate, _peer.remoteEpk, 'main', () => true);
    conn.switchRoom('different');
    await racing;
    expect(ch.sent.whereType<UserMessage>(), isEmpty, reason: 'room changed while persisting');
    conn.switchRoom('main');
    await Future.wait([vm.retryLastFailure(candidate), vm.retryLastFailure(candidate)]);
    final sent = ch.sent.whereType<UserMessage>().single;
    expect(sent.id, isNot(candidate.id));
    expect(sent.text, candidate.text);
    expect(sent.images?.single.data, image.data);
    expect(sent.images?.single.mime, image.mime);
    expect(sent.streamingBehavior, isNull);
    expect(vm.retryCandidate, isNull);
  });

  test(
    'Plan 112: only the live room attempt owns the provider notice',
    () async {
      final ch = _FakeChannel();
      final storage = _FakeStorage();
      final conn = ConnectionManager(
        factory: (_, _) async => ch,
        storage: storage,
      );
      final boxes = LocalBoxes();
      final box = await boxes.msgsBox(_peer.remoteEpk, 'main');
      await box.clear();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final actions = ActionsRepository(
        conn,
        timeout: const Duration(seconds: 2),
      );
      final prefs = Preferences(_FakeSecureStorage());
      await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');
      conn.adopt(ch, _peer);
      final vm = ChatViewModel(
        SessionReadRepository(boxes),
        sync,
        conn,
        prefs,
        storage,
      );
      addTearDown(() {
        vm.dispose();
        actions.dispose();
        sync.dispose();
        conn.dispose();
        prefs.dispose();
        storage.dispose();
      });
      ChatReady ready() => vm.state as ChatReady;
      Future<void> until(bool Function() ok) async {
        final timer = Stopwatch()..start();
        while (!ok() && timer.elapsed < const Duration(seconds: 3)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(
          ok(),
          isTrue,
          reason:
              'Expected fixture state; got ${ready().currentProviderFailureId}',
        );
      }

      bool hasRow(String id) => ready().messages.any((m) => m.id == id);
      void roomMeta(String model, {String room = 'main'}) => ch.pushControl(
        RoomMetaUpdated(peer: _peer.remoteEpk, roomId: room, model: model),
      );
      Future<void> fail(String id) async {
        ch.push(UserInput(id: id, text: 'question $id'));
        ch.push(
          ErrorMessage(
            inReplyTo: id,
            code: 'provider_error',
            message: 'Provider error',
          ),
        );
        // The Pi normally sends done AFTER a terminal provider error.
        ch.push(AgentDone(inReplyTo: id));
        await until(() => hasRow('error_$id'));
        expect(ready().currentProviderFailureId, 'error_$id');
      }

      ch.pushControl(
        const RoomAnnounced(peer: 'epk_chat', roomId: 'main', startedAt: 1),
      );
      ch.pushControl(
        const RoomAnnounced(
          peer: 'epk_chat',
          roomId: 'sibling',
          startedAt: 2,
          model: 'S1',
        ),
      );
      await until(
        () => conn.isRoomLive(_peer.remoteEpk, 'main') && !ready().isOffline,
      );
      await fail('first');
      ch.pushBackground(
        BackgroundMessage(
          room: 'sibling',
          sender: _peer.remoteEpk,
          msg: ErrorMessage(
            inReplyTo: 'sibling',
            code: 'provider_error',
            message: 'sibling',
          ),
        ),
      );
      roomMeta('initial'); // First known model is not a confirmed change.
      await until(() => vm.activeRoom?.model == 'initial');
      expect(ready().currentProviderFailureId, 'error_first');
      expect(hasRow('error_sibling'), isFalse);

      ch.pushControl(
        const RoomsSnapshot(
          peer: 'epk_chat',
          rooms: [
            RoomInfo(roomId: 'main', startedAt: 1, model: 'snapshot'),
            RoomInfo(roomId: 'sibling', startedAt: 2, model: 'S1'),
          ],
        ),
      );
      await until(() => vm.activeRoom?.model == 'snapshot');
      roomMeta('snapshot');
      roomMeta('S2', room: 'sibling');
      await until(
        () => conn.roomsFor(_peer.remoteEpk).any((r) => r.model == 'S2'),
      );
      expect(ready().currentProviderFailureId, 'error_first');

      final rejected = actions.setModel('p', 'bad');
      final rejectedId = ch.sent.whereType<ModelSet>().last.id;
      final failed = expectLater(rejected, throwsA(isA<ActionFailure>()));
      ActionOk modelAck(String id) => ActionOk(
        inReplyTo: id,
        action: ActionName.modelSet,
        rawAction: 'model_set',
      );
      ch.push(
        ActionError(
          inReplyTo: rejectedId,
          action: ActionName.modelSet,
          rawAction: 'model_set',
          error: 'denied',
        ),
      );
      await failed;
      expect(ready().currentProviderFailureId, 'error_first');
      final change = actions.setModel('p', 'good');
      final modelId = ch.sent.whereType<ModelSet>().last.id;
      ch.push(modelAck('unmatched'));
      ch.push(
        ActionOk(
          inReplyTo: modelId,
          action: ActionName.thinkingSet,
          rawAction: 'thinking_set',
        ),
      );
      ch.push(
        ErrorMessage(
          inReplyTo: 'ack-barrier',
          code: 'other',
          message: 'barrier',
        ),
      );
      await until(() => hasRow('error_ack-barrier'));
      expect(ready().currentProviderFailureId, 'error_first');
      ch.push(modelAck(modelId));
      await change;
      await until(() => ready().currentProviderFailureId == null);
      expect(hasRow('error_first'), isTrue);
      expect(ch.sent.whereType<UserMessage>(), isEmpty);

      await fail('second');
      final earlierChange = actions.setModel('p', 'another');
      final earlierId = ch.sent.whereType<ModelSet>().last.id;
      final retry = vm.retryCandidate!;
      await Future.wait([
        vm.retryLastFailure(retry),
        vm.retryLastFailure(retry),
      ]);
      final sent = ch.sent.whereType<UserMessage>().single;
      expect(sent.id, isNot('second'));
      expect(ready().currentProviderFailureId, 'error_second');
      ch.push(UserInput(id: sent.id, text: sent.text));
      await until(() => ready().currentProviderFailureId == null);
      await fail(sent.id);
      ch.push(modelAck(earlierId));
      await earlierChange;
      // The relay metadata confirmation can arrive after the correlated ACK.
      roomMeta('another');
      await until(() => vm.activeRoom?.model == 'another');
      // The following write is an observable barrier for old confirmations.
      ch.push(
        ErrorMessage(
          inReplyTo: 'late',
          code: 'provider_error',
          message: 'late',
        ),
      );
      await until(() => hasRow('error_late'));
      expect(ready().currentProviderFailureId, 'error_${sent.id}');

      roomMeta('external');
      await until(() => ready().currentProviderFailureId == null);
      ch.push(UserInput(id: 'success', text: 'new success'));
      ch.push(AgentDone(inReplyTo: 'success'));
      ch.push(
        ErrorMessage(
          inReplyTo: 'success',
          code: 'provider_error',
          message: 'late',
        ),
      );
      await until(() => hasRow('error_success'));
      expect(ready().currentProviderFailureId, isNull);

      await vm.sendMessage('Sent without a separate echo');
      final direct = ch.sent.whereType<UserMessage>().last;
      ch.push(
        ErrorMessage(
          inReplyTo: direct.id,
          code: 'provider_error',
          message: 'failure',
        ),
      );
      await until(() => hasRow('error_${direct.id}'));
      expect(ready().currentProviderFailureId, 'error_${direct.id}');

      await fail('before-reconnect');
      final replacement = _FakeChannel();
      conn.adopt(replacement, _peer);
      await until(() => ready().currentProviderFailureId == null);
      replacement.push(
        SessionHistory(
          inReplyTo: 'sync',
          sessionStartedAt: 1,
          eos: true,
          events: const [
            UserInputEvt(ts: 1, id: 'before-reconnect', text: 'old question'),
          ],
        ),
      );
      replacement.push(
        UserInput(id: 'before-reconnect', text: 'duplicate echo'),
      );
      replacement.push(
        ErrorMessage(
          inReplyTo: 'before-reconnect',
          code: 'provider_error',
          message: 'duplicate',
        ),
      );
      replacement.push(
        ErrorMessage(
          inReplyTo: 'later-barrier',
          code: 'other',
          message: 'barrier',
        ),
      );
      await until(() => hasRow('error_later-barrier'));
      expect(hasRow('error_before-reconnect'), isTrue);
      expect(ready().currentProviderFailureId, isNull);
    },
  );

  test('a message written to the DB surfaces in ChatState', () async {
    final ch = _FakeChannel();
    final storage = _FakeStorage();
    final conn = ConnectionManager(
      factory: (_, _) async => ch,
      storage: storage,
    );
    final boxes = LocalBoxes();
    final sync = SyncService(conn, boxes, UnreadStore(boxes));
    final read = SessionReadRepository(boxes);
    final prefs = Preferences(_FakeSecureStorage());
    await prefs.setSelectedPeerEpk(_peer.remoteEpk);
    await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');

    conn.adopt(ch, _peer);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final vm = ChatViewModel(read, sync, conn, prefs, storage);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // The Pi rebroadcasts a user message → SyncService writes a row →
    // SessionReadRepository emits → ChatViewModel recomposes.
    ch.push(UserInput(id: 'u1', text: 'hello from db'));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final state = vm.state;
    expect(state, isA<ChatReady>());
    final messages = (state as ChatReady).messages;
    expect(
      messages.whereType<UserMsg>().map((m) => m.text),
      contains('hello from db'),
    );

    // BUG fix (smoke): the chat "working" pill must be on for the whole turn,
    // not just the token-streaming window — and the composer locks + the send
    // button becomes "stop" (cancelTargetId points at the in-flight turn).
    expect(vm.isWorking, isTrue, reason: 'turn started → working');
    expect(vm.cancelTargetId, 'u1', reason: 'stop button cancels this turn');
    ch.push(AgentDone(inReplyTo: 'u1'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(vm.isWorking, isFalse, reason: 'agent_done → idle');
    expect(vm.cancelTargetId, isNull, reason: 'no turn to cancel when idle');

    vm.dispose();
    sync.dispose();
    conn.dispose();
  });

  test(
    'cancelled clears the stop state without deleting the user row',
    () async {
      final ch = _FakeChannel();
      final storage = _FakeStorage();
      final conn = ConnectionManager(
        factory: (_, _) async => ch,
        storage: storage,
      );
      final boxes = LocalBoxes();
      final msgBox = await boxes.msgsBox(_peer.remoteEpk, 'main');
      await msgBox.clear();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final read = SessionReadRepository(boxes);
      final prefs = Preferences(_FakeSecureStorage());
      await prefs.setSelectedPeerEpk(_peer.remoteEpk);
      await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');

      conn.adopt(ch, _peer);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final vm = ChatViewModel(read, sync, conn, prefs, storage);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      ch.push(UserInput(id: 'cancel-u1', text: 'please stop'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      ch.push(AgentChunk(inReplyTo: 'cancel-u1', delta: 'partial'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(vm.isWorking, isTrue);
      expect(vm.cancelTargetId, 'cancel-u1');
      expect((vm.state as ChatReady).streaming, isNotNull);

      ch.push(Cancelled(inReplyTo: 'cancel-1', targetId: 'cancel-u1'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final state = vm.state as ChatReady;
      expect(vm.isWorking, isFalse);
      expect(vm.cancelTargetId, isNull);
      expect(state.streaming, isNull);
      expect(
        state.messages.whereType<UserMsg>().map((m) => m.text),
        contains('please stop'),
      );
      expect(
        state.messages.whereType<UserMsg>().single.status,
        UserMsgStatus.confirmed,
      );

      vm.dispose();
      sync.dispose();
      conn.dispose();
    },
  );

  test(
    'working send uses steer behavior and preserves current target',
    () async {
      final ch = _FakeChannel();
      final storage = _FakeStorage();
      final conn = ConnectionManager(
        factory: (_, _) async => ch,
        storage: storage,
      );
      final boxes = LocalBoxes();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final read = SessionReadRepository(boxes);
      final prefs = Preferences(_FakeSecureStorage());
      await prefs.setSelectedPeerEpk(_peer.remoteEpk);
      await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');

      conn.adopt(ch, _peer);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final vm = ChatViewModel(read, sync, conn, prefs, storage);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      ch.push(UserInput(id: 'u1', text: 'primary'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(vm.isWorking, isTrue, reason: 'set up an active turn');
      final originalTarget = vm.cancelTargetId;
      expect(originalTarget, 'u1');

      await vm.sendMessage('steer follow-up');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final sent = ch.sent.whereType<UserMessage>().lastWhere(
        (m) => m.text == 'steer follow-up',
      );
      expect(sent.streamingBehavior, UserMessageStreamingBehavior.steer);
      expect(vm.cancelTargetId, equals(originalTarget));

      vm.dispose();
      sync.dispose();
      conn.dispose();
    },
  );

  test('queued state and commands roundtrip through ChatViewModel', () async {
    final ch = _FakeChannel();
    final storage = _FakeStorage();
    final conn = ConnectionManager(
      factory: (_, _) async => ch,
      storage: storage,
    );
    final boxes = LocalBoxes();
    final sync = SyncService(conn, boxes, UnreadStore(boxes));
    final read = SessionReadRepository(boxes);
    final prefs = Preferences(_FakeSecureStorage());
    await prefs.setSelectedPeerEpk(_peer.remoteEpk);
    await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');

    conn.adopt(ch, _peer);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final vm = ChatViewModel(read, sync, conn, prefs, storage);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    ch.push(
      QueuedMessageState(
        items: [
          QueuedMessageItem(
            id: 'q1',
            text: 'queued from pi',
            editable: true,
            createdAt: DateTime.fromMillisecondsSinceEpoch(123),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final state = vm.state as ChatReady;
    expect(state.queuedMessages, hasLength(1));
    expect(state.queuedMessages.single.id, 'q1');
    expect(state.queuedMessages.single.text, 'queued from pi');
    expect(state.queuedText, 'queued from pi');

    vm.queueMessage(' next queued ');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final set = ch.sent.whereType<QueuedMessageSet>().last;
    expect(set.text, 'next queued');
    expect((vm.state as ChatReady).queuedMessages.map((q) => q.text), contains('next queued'));

    vm.clearQueuedMessage('q1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final clear = ch.sent.whereType<QueuedMessageClear>().last;
    expect(clear.targetId, 'q1');
    expect(
      (vm.state as ChatReady).queuedMessages.map((q) => q.id),
      isNot(contains('q1')),
    );

    ch.push(QueuedMessageState());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((vm.state as ChatReady).queuedMessages, isEmpty);

    vm.dispose();
    sync.dispose();
    conn.dispose();
  });

  test(
    'an empty session reaches ChatReady with no messages → the chat shows the '
    'default "Nothing here" placeholder (plan/32)',
    () async {
      final ch = _FakeChannel();
      final storage = _FakeStorage();
      final conn = ConnectionManager(
        factory: (_, _) async => ch,
        storage: storage,
      );
      final boxes = LocalBoxes();
      // The msgs box is shared across tests in this file (setUpAll) — start
      // this one from a clean slate so "empty session" really is empty.
      (await boxes.msgsBox(_peer.remoteEpk, 'main')).clear();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final read = SessionReadRepository(boxes);
      final prefs = Preferences(_FakeSecureStorage());
      await prefs.setSelectedPeerEpk(_peer.remoteEpk);
      await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');

      conn.adopt(ch, _peer);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final vm = ChatViewModel(read, sync, conn, prefs, storage);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final state = vm.state;
      expect(state, isA<ChatReady>());
      state as ChatReady;
      // Empty + nothing streaming → _buildBody renders the default Pi-icon +
      // "Nothing here" placeholder (shown whenever the body is empty).
      expect(state.messages, isEmpty);
      expect(state.streaming, isNull);

      vm.dispose();
      sync.dispose();
      conn.dispose();
    },
  );

  test('working pill follows the relay per-room broadcast (same mechanism as '
      'Home) and the flip rebuilds the state (plan/32)', () async {
    final ch = _FakeChannel();
    final storage = _FakeStorage();
    final conn = ConnectionManager(
      factory: (_, _) async => ch,
      storage: storage,
      emitDebounce: Duration.zero,
    );
    final boxes = LocalBoxes();
    final sync = SyncService(conn, boxes, UnreadStore(boxes));
    final read = SessionReadRepository(boxes);
    final prefs = Preferences(_FakeSecureStorage());
    await prefs.setSelectedPeerEpk(_peer.remoteEpk);
    await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');

    conn.adopt(ch, _peer);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final vm = ChatViewModel(read, sync, conn, prefs, storage);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Room comes online idle (no local turn started in THIS chat).
    ch.pushControl(
      const RoomAnnounced(peer: 'epk_chat', roomId: 'main', startedAt: 1),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(vm.isWorking, isFalse);

    // The relay broadcasts meta.working=true for this room (turn_start) —
    // no local send/echo, purely the per-room signal that also drives Home.
    ch.pushControl(
      const RoomMetaUpdated(
        peer: 'epk_chat',
        roomId: 'main',
        working: true,
        hasModel: false,
        hasThinking: false,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      vm.isWorking,
      isTrue,
      reason: 'relay per-room working drives the pill',
    );
    expect(
      (vm.state as ChatReady).isWorking,
      isTrue,
      reason: 'state carries isWorking so the flip rebuilds the UI',
    );
    expect(
      vm.cancelTargetId,
      'working',
      reason: 'compaction/room-meta working has no turn id but still cancels',
    );

    await vm.sendMessage('meta-only steer');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sentSteer = ch.sent.whereType<UserMessage>().lastWhere(
      (m) => m.text == 'meta-only steer',
    );
    expect(sentSteer.streamingBehavior, UserMessageStreamingBehavior.steer);

    await vm.cancel(vm.cancelTargetId!);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sentCancel = ch.sent.whereType<Cancel>().last;
    expect(sentCancel.targetId, 'working');

    // If the app sees agent_done but the relay's meta.working=false
    // broadcast is delayed/missed, the active chat must not stay stuck on
    // the stop button. The local channel observation clears the room flag.
    ch.push(AgentDone(inReplyTo: 'u1'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(vm.isWorking, isFalse);
    expect((vm.state as ChatReady).isWorking, isFalse);

    // A later turn_end broadcast remains idempotent.
    ch.pushControl(
      const RoomMetaUpdated(
        peer: 'epk_chat',
        roomId: 'main',
        working: false,
        hasModel: false,
        hasThinking: false,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(vm.isWorking, isFalse);
    expect((vm.state as ChatReady).isWorking, isFalse);

    // A confirmed local reply can miss agent_done. A working pair that
    // lands in one UI debounce window still clears the pill and Stop target.
    final started = sync.workingStream.firstWhere((on) => on);
    ch.push(UserInput(id: 'meta-reply', text: 'local turn'));
    await started.timeout(const Duration(seconds: 2));
    expect((vm.state as ChatReady).isWorking, isTrue);
    expect(vm.cancelTargetId, 'meta-reply');
    final idle = conn.roomsStream.firstWhere(
      (_) => !conn.isRoomWorking(_peer.remoteEpk, 'main'),
    );
    for (final working in [true, false]) {
      ch.pushControl(RoomMetaUpdated(
        peer: _peer.remoteEpk,
        roomId: 'main',
        working: working,
        hasModel: false,
        hasThinking: false,
      ));
    }
    await idle.timeout(const Duration(seconds: 2));
    expect((vm.state as ChatReady).isWorking, isFalse);
    expect((vm.state as ChatReady).streaming, isNull);
    expect(vm.cancelTargetId, isNull);

    vm.dispose();
    sync.dispose();
    conn.dispose();
  });
}
