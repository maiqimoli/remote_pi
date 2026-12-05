// Plan/32 — ConnectionManager propagates `meta.working` from
// `room_announced` / `room_meta_updated` / `rooms` into RoomInfo.working and
// exposes it via `isRoomWorking`, so Home can show the blue "working" dot for
// EVERY subscribed room (not just the single connected one).

import 'dart:async';
import 'dart:typed_data';

import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

PeerRecord _fakePeer() => const PeerRecord(
      remoteEpk: 'epk_test',
      sessionName: 'pi',
      relayUrl: 'ws://localhost',
      pairedAt: '2026-01-01T00:00:00Z',
    );

class _FakeStorage extends PairingStorage {
  final List<PeerRecord> peers;
  _FakeStorage(this.peers);

  @override
  Future<List<PeerRecord>> listPeers() async => peers;

  @override
  Future<void> savePeer(PeerRecord r) async {}

  @override
  Future<void> saveRooms(String epk, List<PersistedRoom> rooms) async {}

  @override
  Future<List<PersistedRoom>> loadRooms(String epk) async => const [];

  @override
  Future<void> deleteRooms(String epk) async {}
}

class _ControllableChannel implements IChannel, IControlLink {
  @override
  Stream<BackgroundMessage> get backgroundMessages => const Stream.empty();

  final _serverCtrl = StreamController<ServerMessage>.broadcast();
  final _controlCtrl = StreamController<ControlInbound>.broadcast();

  @override
  Stream<ServerMessage> get serverMessages => _serverCtrl.stream;

  @override
  Stream<ControlInbound> get controlFrames => _controlCtrl.stream;

  @override
  Future<void> send(ClientMessage msg) async {}

  @override
  void sendControl(Map<String, dynamic> json) {}

  @override
  Future<void> close() async {
    await _serverCtrl.close();
    await _controlCtrl.close();
  }

  void pushControl(ControlInbound m) => _controlCtrl.add(m);

  // Avoid analyzer "unused" on the import.
  // ignore: unused_element
  Uint8List _placeholder() => Uint8List(0);
}

Future<ConnectionManager> _connected(_ControllableChannel ch) async {
  final cm = ConnectionManager(
    factory: (_, _) async => ch,
    storage: _FakeStorage([_fakePeer()]),
    emitDebounce: Duration.zero,
  );
  await cm.connectTo(_fakePeer());
  await Future<void>.delayed(const Duration(milliseconds: 10));
  return cm;
}

void main() {
  test('fleet rooms are neither cached nor adopted as legacy chat targets',
      () async {
    final ch = _ControllableChannel();
    final cm = await _connected(ch);
    addTearDown(cm.dispose);

    const peer = 'epk_test';
    const fleet = RoomInfo(roomId: 'fleet-machine', startedAt: 1);
    const chat = RoomInfo(roomId: 'chat-session', startedAt: 2);

    Future<void> receive(ControlInbound frame) async {
      ch.pushControl(frame);
      await Future<void>.delayed(Duration.zero);
    }

    await receive(const RoomAnnounced(
      peer: peer,
      roomId: 'fleet-machine',
      startedAt: 1,
    ));
    expect(cm.roomsFor(peer), isEmpty);
    expect(cm.activePeer?.roomId, isNull);

    await receive(const RoomsSnapshot(peer: peer, rooms: [fleet]));
    expect(cm.roomsFor(peer), isEmpty);
    expect(cm.isRoomLive(peer, fleet.roomId), isFalse);
    expect(cm.activePeer?.roomId, isNull);

    await receive(const RoomsSnapshot(peer: peer, rooms: [fleet, chat]));
    expect(cm.roomsFor(peer).map((room) => room.roomId), [chat.roomId]);
    expect(cm.isRoomLive(peer, chat.roomId), isTrue);
    expect(cm.activePeer?.roomId, chat.roomId);
    expect(cm.activeRoomId, chat.roomId);
  });

  group('ConnectionManager — room hosting metadata', () {
    test('flat announcement and snapshot seed hosting metadata', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);
      addTearDown(cm.dispose);

      Future<void> receive(Map<String, dynamic> frame) async {
        ch.pushControl(
          ControlInbound.tryFromJson({'peer': 'epk_test', ...frame})!,
        );
        await Future<void>.delayed(Duration.zero);
      }

      await receive({
        'type': 'room_announced',
        'room_id': 'r1',
        'started_at': 1,
        'run_mode': 'tui',
        'supervised': true,
      });
      final announced = cm.roomsFor('epk_test').single;
      expect((announced.runMode, announced.supervised), ('tui', true));

      await receive({
        'type': 'rooms',
        'rooms': [
          {
            'room_id': 'r1',
            'started_at': 1,
            'run_mode': 'headless',
            'supervised': false,
          },
          {'room_id': 'r2', 'started_at': 2},
        ],
      });
      final rooms = {
        for (final room in cm.roomsFor('epk_test')) room.roomId: room,
      };
      final backend = rooms['r1']!;
      final legacy = rooms['r2']!;
      expect((backend.runMode, backend.supervised), ('headless', false));
      expect((legacy.runMode, legacy.supervised), (null, null));
    });

    test('room patches distinguish omission, false and null', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);
      addTearDown(cm.dispose);

      ch.pushControl(
        const RoomsSnapshot(
          peer: 'epk_test',
          rooms: [
            RoomInfo(
              roomId: 'r1',
              startedAt: 1,
              runMode: 'headless',
              supervised: true,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      RoomInfo room() => cm.roomsFor('epk_test').single;

      Future<void> patch(Map<String, dynamic> meta) async {
        ch.pushControl(
          ControlInbound.tryFromJson({
            'type': 'room_meta_updated',
            'peer': 'epk_test',
            'room_id': 'r1',
            'meta': meta,
          })!,
        );
        await Future<void>.delayed(Duration.zero);
      }

      await patch({'working': true});
      expect(room().working, isTrue);
      expect((room().runMode, room().supervised), ('headless', true));

      await patch({'supervised': false});
      expect((room().runMode, room().supervised), ('headless', false));

      await patch({'run_mode': null});
      expect((room().runMode, room().supervised), (null, false));

      await patch({'supervised': null});
      expect((room().runMode, room().supervised), (null, null));
    });
  });

  group('ConnectionManager — Plan/32 working propagation', () {
    test('RoomAnnounced with working seeds RoomInfo.working + isRoomWorking',
        () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomAnnounced(
        peer: 'epk_test',
        roomId: 'r1',
        startedAt: 1,
        working: true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(cm.roomsFor('epk_test').single.working, isTrue);
      expect(cm.isRoomWorking('epk_test', 'r1'), isTrue);

      cm.dispose();
    });

    test('room_meta_updated flips working on then off', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomAnnounced(
        peer: 'epk_test',
        roomId: 'r1',
        startedAt: 1,
        model: 'claude-opus-4-8',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(cm.isRoomWorking('epk_test', 'r1'), isFalse);

      // turn_start → working=true
      ch.pushControl(const RoomMetaUpdated(
        peer: 'epk_test',
        roomId: 'r1',
        working: true,
        hasModel: false,
        hasThinking: false,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(cm.isRoomWorking('epk_test', 'r1'), isTrue);
      expect(cm.roomsFor('epk_test').single.model, 'claude-opus-4-8',
          reason: 'working-only update must NOT clobber model');

      // turn_end → working=false
      ch.pushControl(const RoomMetaUpdated(
        peer: 'epk_test',
        roomId: 'r1',
        working: false,
        hasModel: false,
        hasThinking: false,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(cm.isRoomWorking('epk_test', 'r1'), isFalse);

      cm.dispose();
    });

    test('model-only update preserves a previously-set working=true',
        () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomAnnounced(
        peer: 'epk_test',
        roomId: 'r1',
        startedAt: 1,
        working: true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      // A model swap mid-turn: meta carries model only, working absent.
      ch.pushControl(const RoomMetaUpdated(
        peer: 'epk_test',
        roomId: 'r1',
        model: 'gpt-4o',
        hasModel: true,
        hasThinking: false,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(cm.isRoomWorking('epk_test', 'r1'), isTrue,
          reason: 'absent working in a meta update must not clear it');
      expect(cm.roomsFor('epk_test').single.model, 'gpt-4o');

      cm.dispose();
    });

    test('rooms snapshot carries working per room', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomsSnapshot(
        peer: 'epk_test',
        rooms: [
          RoomInfo(roomId: 'r1', startedAt: 1, working: true),
          RoomInfo(roomId: 'r2', startedAt: 1, working: false),
        ],
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(cm.isRoomWorking('epk_test', 'r1'), isTrue);
      expect(cm.isRoomWorking('epk_test', 'r2'), isFalse);

      cm.dispose();
    });

    test('isRoomWorking is false when the WS is offline', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomAnnounced(
        peer: 'epk_test',
        roomId: 'r1',
        startedAt: 1,
        working: true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(cm.isRoomWorking('epk_test', 'r1'), isTrue);

      // Dropping the connection → no fresh signal → report not-working.
      await cm.disconnect();
      expect(cm.isRoomWorking('epk_test', 'r1'), isFalse);

      cm.dispose();
    });
  });
}
