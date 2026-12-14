// LOCAL(20261213-1): ChatPage-level regression for the historyReady gate.
//
// A settled local row left by a previous session must not flash on open: the
// message list holds it behind a spinner until the room's first snapshot lands
// (or the VM's 1500ms fallback fires). The VM flag itself is covered in
// chat_viewmodel_test.dart / sync_service_test.dart; this file pins what the
// user actually sees.
import 'dart:async';
import 'dart:io';

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/data/images/image_picker_service.dart';
import 'package:app/data/local/boxes.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/voice/speech_service.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/chat/attachment/viewmodels/attachment_viewmodel.dart';
import 'package:app/ui/chat/chat_page.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:app/ui/chat/widgets/message_bubble.dart';
import 'package:app/ui/chat/voice/viewmodels/voice_input_viewmodel.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _peer = PeerRecord(
  remoteEpk: 'epk_gate',
  sessionName: 'Pi',
  relayUrl: 'ws://localhost',
  pairedAt: '2026-01-01T00:00:00Z',
);

class _FakeChannel implements IChannel {
  final _ctrl = StreamController<ServerMessage>.broadcast();
  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;
  @override
  Stream<BackgroundMessage> get backgroundMessages => const Stream.empty();
  @override
  Future<void> send(ClientMessage msg) async {}
  @override
  Future<void> close() => _ctrl.close();
}

class _FakeStorage extends PairingStorage {
  @override
  Future<List<PeerRecord>> listPeers() async => const [_peer];
  @override
  Future<PeerRecord?> loadPeer(String epk) async =>
      epk == _peer.remoteEpk ? _peer : null;
  @override
  Future<void> savePeer(PeerRecord r) async {}
}

class _FakeSpeech implements SpeechService {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakePicker implements IImagePickerService {
  @override
  Future<PickedImage?> pickFromCamera() async => null;
  @override
  Future<PickedImage?> pickFromGallery() async => null;
}

/// Drives ChatPage from an explicit ChatReady instead of a live sync, so the
/// gate can be flipped at a known instant (the real VM is covered elsewhere).
class _GateChatViewModel extends ChatViewModel {
  _GateChatViewModel(super.read, super.sync, super.conn, super.prefs, super.storage);

  @override
  PeerRecord? get activePeer => _peer;

  @override
  bool get connectionResolved => true;

  void present(ChatReady state) => emit(state);
}

/// One mounted ChatPage plus the objects it borrows.
class _Harness {
  _Harness(this.conn, this.sync, this.prefs, this.vm, this.voice, this.attach,
      this.sel, this.actions);

  final ConnectionManager conn;
  final SyncService sync;
  final Preferences prefs;
  final _GateChatViewModel vm;
  final VoiceInputViewModel voice;
  final AttachmentViewModel attach;
  final SessionSelection sel;
  final ActionsRepository actions;

  static Future<_Harness> create() async {
    final conn = ConnectionManager(
      factory: (_, _) async => _FakeChannel(),
      storage: _FakeStorage(),
    );
    final boxes = LocalBoxes();
    final sync = SyncService(conn, boxes, UnreadStore(boxes));
    final prefs = Preferences();
    final actions = ActionsRepository(conn);
    final vm = _GateChatViewModel(
      SessionReadRepository(boxes),
      sync,
      conn,
      prefs,
      _FakeStorage(),
    );
    return _Harness(
      conn,
      sync,
      prefs,
      vm,
      VoiceInputViewModel(_FakeSpeech()),
      AttachmentViewModel(_FakePicker(), actions),
      SessionSelection(),
      actions,
    );
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<ChatViewModel>.value(value: vm),
            ChangeNotifierProvider<VoiceInputViewModel>.value(value: voice),
            ChangeNotifierProvider<AttachmentViewModel>.value(value: attach),
            ChangeNotifierProvider<Preferences>.value(value: prefs),
            ChangeNotifierProvider<SessionSelection>.value(value: sel),
          ],
          child: const ChatPage(),
        ),
      ),
    );
    await tester.pump();
  }

  /// Unmount first: the framework's pending-timer check runs before
  /// addTearDown, and the connection watchdog must be cancelled in-body.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    vm.dispose();
    voice.dispose();
    attach.dispose();
    actions.dispose();
    sync.dispose();
    conn.dispose();
    prefs.dispose();
    sel.dispose();
  }
}

/// The stale row a previous session left behind (settled, local-origin).
final _staleRow = UserMsg(
  id: 'stale-1',
  text: 'stale attempt',
  status: UserMsgStatus.unconfirmed,
  localOrigin: true,
  ts: DateTime.now().subtract(const Duration(hours: 1)),
);

void main() {
  late Directory dir;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('rp_history_gate_');
    await LocalBoxes.initForTest(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'holds cached rows behind a spinner until the first snapshot lands',
    (tester) async {
      final h = await _Harness.create();
      h.vm.present(ChatReady(messages: [_staleRow], historyReady: false));
      await h.mount(tester);

      // Nothing from last session's window may paint while the sync is in
      // flight — the list is replaced by the gate spinner.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      // The room label in the appbar legitimately echoes the first user
      // message (plan/85), so scope the assertion to the message list.
      expect(find.byType(UserBubble), findsNothing);

      // First snapshot applied → gate releases, rows paint.
      h.vm.present(ChatReady(messages: [_staleRow], historyReady: true));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(UserBubble), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(UserBubble),
          matching: find.text('stale attempt'),
        ),
        findsOneWidget,
      );

      await h.close(tester);
    },
  );

  testWidgets(
    'a room whose history is already applied paints on the first frame',
    (tester) async {
      final h = await _Harness.create();
      h.vm.present(ChatReady(messages: [_staleRow], historyReady: true));
      await h.mount(tester);

      // No spinner flash for a warm room (flag starts true in the VM).
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(UserBubble), findsOneWidget);

      await h.close(tester);
    },
  );

  testWidgets(
    'an empty gated room shows the spinner, not the empty state',
    (tester) async {
      final h = await _Harness.create();
      h.vm.present(const ChatReady(messages: [], historyReady: false));
      await h.mount(tester);

      // "Nothing here" would claim the room is empty before the sync spoke.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Nothing here'), findsNothing);

      await h.close(tester);
    },
  );

  test(
    'the VM fallback releases the gate when no snapshot ever arrives',
    () async {
      final conn = ConnectionManager(
        factory: (_, _) async => _FakeChannel(),
        storage: _FakeStorage(),
      );
      final boxes = LocalBoxes();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final prefs = Preferences();
      await prefs.setSelectedPeerEpk(_peer.remoteEpk);
      await prefs.setSelectedRoom(epk: _peer.remoteEpk, roomId: 'main');
      final vm = ChatViewModel(
        SessionReadRepository(boxes),
        sync,
        conn,
        prefs,
        _FakeStorage(),
      );
      addTearDown(() {
        vm.dispose();
        sync.dispose();
        conn.dispose();
        prefs.dispose();
      });

      // An unreachable peer never sends session_history: the chat must not
      // sit on a spinner forever. The gate is a real 1500 ms timer, so
      // asserting after fixed wall-clock sleeps raced it under load (a 120 ms
      // sleep could overshoot 1500 ms and flip the first expect). Sample the
      // state instead: the gate must be OBSERVED closed at some point, and
      // must then open on its own.
      var sawClosedGate = false;
      final started = DateTime.now();
      const budget = Duration(seconds: 20);
      while (DateTime.now().difference(started) < budget) {
        final state = vm.state;
        if (state is ChatReady) {
          if (!state.historyReady) {
            sawClosedGate = true;
          } else if (sawClosedGate) {
            break;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        sawClosedGate,
        isTrue,
        reason: 'the gate must hold while no snapshot has arrived',
      );
      expect(
        (vm.state as ChatReady).historyReady,
        isTrue,
        reason: 'the fallback timer must open the gate without a snapshot',
      );
    },
  );
}
