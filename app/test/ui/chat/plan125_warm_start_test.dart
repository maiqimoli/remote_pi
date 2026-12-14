// Plan/125 — switch-back first-frame window cache, durable drafts,
// fast Pi-liveness probe, and the InputBar draft seeding.

import 'dart:async';
import 'dart:io';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/draft_store.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/repositories/chat_window_cache.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:app/ui/chat/widgets/input_bar.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const _epk = 'epk_warm';

final _peer = PeerRecord(
  remoteEpk: _epk,
  sessionName: 'Pi',
  relayUrl: 'ws://localhost',
  pairedAt: '2026-01-01T00:00:00Z',
);

class _FakeChannel implements IChannel, IControlLink {
  final _ctrl = StreamController<ServerMessage>.broadcast();
  final _background = StreamController<BackgroundMessage>.broadcast();
  final _control = StreamController<ControlInbound>.broadcast();
  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;
  @override
  Stream<BackgroundMessage> get backgroundMessages => _background.stream;
  @override
  Stream<ControlInbound> get controlFrames => _control.stream;
  @override
  void sendControl(Map<String, dynamic> json) {}
  @override
  Future<void> send(ClientMessage msg) async {}
  @override
  Future<void> close() async {
    await _ctrl.close();
    await _background.close();
    await _control.close();
  }
}

class _FakeStorage extends PairingStorage {
  @override
  Future<List<PeerRecord>> listPeers() async => [_peer];
  @override
  Future<PeerRecord?> loadPeer(String epk) async =>
      epk == _peer.remoteEpk ? _peer : null;
  @override
  Future<void> savePeer(PeerRecord r) async {}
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

Preferences _prefs() {
  FlutterSecureStorage.setMockInitialValues({});
  return Preferences();
}

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('rp_plan125_');
    await LocalBoxes.initForTest(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ConnectionManager makeConn(_FakeChannel ch) =>
      ConnectionManager(factory: (_, _) async => ch, storage: _FakeStorage());

  Future<ChatViewModel> makeVm({
    required ConnectionManager conn,
    required LocalBoxes boxes,
    ChatWindowCache? windowCache,
    DraftStore? drafts,
  }) async {
    final prefs = _prefs();
    await prefs.setSelectedPeerEpk(_epk);
    await prefs.setSelectedRoom(epk: _epk, roomId: 'main');
    final vm = ChatViewModel(
      SessionReadRepository(boxes),
      SyncService(conn, boxes, UnreadStore(boxes)),
      conn,
      prefs,
      _FakeStorage(),
      windowCache: windowCache,
      drafts: drafts,
    );
    return vm;
  }

  test('setFastProbe toggles the probe period without a live socket', () {
    final ch = _FakeChannel();
    final conn = makeConn(ch);
    expect(conn.fastProbeActive, isFalse);
    conn.setFastProbe(fast: true);
    expect(conn.fastProbeActive, isTrue);
    conn.setFastProbe(fast: true); // same period → no restart
    expect(conn.fastProbeActive, isTrue);
    conn.setFastProbe(fast: false);
    expect(conn.fastProbeActive, isFalse);
    conn.dispose();
  });

  test('constructor paints the cached window on the first frame', () async {
    final ch = _FakeChannel();
    final conn = makeConn(ch);
    final boxes = LocalBoxes();
    await (await boxes.msgsBox(_epk, 'main')).clear();
    final cache = ChatWindowCache();
    cache.put('$_epk:main', [
      UserMsg(id: 'u-warm', text: 'warm row', ts: DateTime(2026, 1, 1)),
    ]);
    final vm = await makeVm(conn: conn, boxes: boxes, windowCache: cache);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
    });

    // Synchronous: before Hive / the first snapshot.
    final s = vm.state as ChatReady;
    expect(s.historyReady, isTrue);
    expect((s.messages.single as UserMsg).text, 'warm row');
  });

  test('empty SSOT still overwrites a stale warm window after bootstrap', () async {
    final ch = _FakeChannel();
    final conn = makeConn(ch);
    final boxes = LocalBoxes();
    await (await boxes.msgsBox(_epk, 'main')).clear();
    final cache = ChatWindowCache();
    cache.put('$_epk:main', [UserMsg(id: 'u-stale', text: 'stale')]);
    final vm = await makeVm(conn: conn, boxes: boxes, windowCache: cache);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
    });
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect((vm.state as ChatReady).messages, isEmpty, reason: 'SSOT wins');
    expect(cache.peek('$_epk:main'), isNull, reason: 'empty put drops the key');
  });

  test('re-entering a room with rows seeds warm and keeps them', () async {
    final ch = _FakeChannel();
    final conn = makeConn(ch);
    final boxes = LocalBoxes();
    final box = await boxes.msgsBox(_epk, 'main');
    await box.clear();
    await box.put(
      1,
      MessageRecord(
        id: 'u-1',
        seq: 1,
        role: MsgRole.user,
        text: 'persisted row',
        ts: DateTime(2026, 1, 1),
      ).toJson(),
    );
    final cache = ChatWindowCache();
    cache.put('$_epk:main', [UserMsg(id: 'u-1', text: 'persisted row')]);
    final vm = await makeVm(conn: conn, boxes: boxes, windowCache: cache);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
    });
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final s = vm.state as ChatReady;
    expect(s.historyReady, isTrue);
    expect((s.messages.single as UserMsg).text, 'persisted row');
  });

  test('composer draft survives the VM and is scoped per room', () async {
    final ch = _FakeChannel();
    final conn = makeConn(ch);
    final boxes = LocalBoxes();
    final drafts = DraftStore(boxes);
    drafts.save(_epk, 'main', 'restored text');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    final vm = await makeVm(conn: conn, boxes: boxes, drafts: drafts);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
    });
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(vm.composerDraft, 'restored text');
    vm.saveDraft('edited text');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(vm.composerDraft, 'edited text');
    vm.saveDraft('');
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(vm.composerDraft, isEmpty);
  });

  testWidgets('InputBar seeds initialDraft and reports edits', (tester) async {
    final edits = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            initialDraft: 'seeded draft',
            onDraftChange: edits.add,
            onSend: (_) {},
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, 'seeded draft');

    await tester.enterText(field, 'seeded draft!');
    await tester.pump();
    expect(edits, ['seeded draft!']);
  });
}
