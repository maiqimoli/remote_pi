// Chat header, session details, and finalized/live message layout regressions.
import '../mui_finders.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/data/images/image_picker_service.dart';
import 'package:app/data/local/boxes.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/preferences/task_dismissal_store.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/voice/speech_service.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/chat/attachment/viewmodels/attachment_viewmodel.dart';
import 'package:app/ui/chat/chat_page.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:app/ui/chat/voice/viewmodels/voice_input_viewmodel.dart';
import 'package:app/ui/chat/widgets/agent_markdown.dart';
import 'package:app/ui/chat/widgets/input_bar.dart';
import 'package:app/ui/chat/widgets/message_bubble.dart';
import 'package:app/ui/chat/widgets/streaming_bubble.dart';
import 'package:app/ui/chat/widgets/task_progress_panel.dart';
import 'package:app/ui/chat/widgets/thinking_card.dart';
import 'package:app/ui/chat/widgets/tool_request_card.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/home/home_page.dart';
import 'package:app/ui/home/viewmodels/home_viewmodel.dart';
import 'package:app/ui/update/states/update_banner_state.dart';
import 'package:app/ui/update/viewmodels/update_banner_viewmodel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

class _FakeChannel implements IChannel {
  @override
  Stream<BackgroundMessage> get backgroundMessages => const Stream.empty();

  final _ctrl = StreamController<ServerMessage>.broadcast();
  final sends = <UserMessage>[];
  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;
  @override
  Future<void> send(ClientMessage msg) async {
    if (msg is UserMessage) sends.add(msg);
  }

  @override
  Future<void> close() => _ctrl.close();
}

class _DraftChannel extends _FakeChannel implements IControlLink {
  final _control = StreamController<ControlInbound>.broadcast();

  @override
  Stream<ControlInbound> get controlFrames => _control.stream;

  @override
  void sendControl(Map<String, dynamic> json) {}

  void publishRooms(String peer, List<RoomInfo> rooms) =>
      _control.add(RoomsSnapshot(peer: peer, rooms: rooms));

  @override
  Future<void> close() async {
    await super.close();
    await _control.close();
  }
}

/// No peer paired unless a focused layout fixture supplies one.
class _FakeStorage extends PairingStorage {
  _FakeStorage([this.peer]);
  final PeerRecord? peer;
  @override
  Future<List<PeerRecord>> listPeers() async => const [];
  @override
  Future<PeerRecord?> loadPeer(String epk) async =>
      epk == peer?.remoteEpk ? peer : null;
}

class _DraftWriteGate extends LocalBoxes {
  Completer<void>? nextWrite;
  bool entered = false;

  @override
  Future<Box<dynamic>> msgsBox(String epk, String roomId) async {
    final gate = nextWrite;
    if (gate != null) {
      nextWrite = null;
      entered = true;
      await gate.future;
    }
    return super.msgsBox(epk, roomId);
  }
}

class _FakeSecureStorage implements FlutterSecureStorage {
  _FakeSecureStorage({this.taskDismissals});

  final Future<String?>? taskDismissals;
  final taskDismissalWrites = <String?>[];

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
    if (key == 'prefs.task_dismissals') taskDismissalWrites.add(value);
  }

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => await taskDismissals;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeSpeech implements SpeechService {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakePicker implements IImagePickerService {
  PickedImage? next;
  @override
  Future<PickedImage?> pickFromCamera() async => next;
  @override
  Future<PickedImage?> pickFromGallery() async => next;
}

class _HiddenUpdateBanner extends ChangeNotifier
    implements UpdateBannerViewModel {
  @override
  UpdateBannerState get state => const UpdateBannerHidden();

  @override
  Future<void> check() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StatusChatViewModel extends ChatViewModel {
  _StatusChatViewModel(
    super.read,
    super.sync,
    super.conn,
    super.prefs,
    super.storage, {
    this.room,
    this.peer,
  });

  final RoomInfo? room;
  PeerRecord? peer;
  Zone? draftWriterZone;

  @override
  Future<void> sendMessage(String text, {MessageImage? image}) {
    final zone = draftWriterZone;
    return zone == null
        ? super.sendMessage(text, image: image)
        : zone.run(() => super.sendMessage(text, image: image));
  }

  @override
  RoomInfo? get activeRoom => room;

  @override
  PeerRecord? get activePeer => peer;

  @override
  bool get isWorking => switch (state) {
    ChatReady(:final isWorking) => isWorking,
    _ => false,
  };

  @override
  bool get connectionResolved => true;

  final testProgress = ValueNotifier<TaskProgressView?>(null);
  String taskRoom = 'main';

  @override
  ValueNotifier<TaskProgressView?> get taskProgress => testProgress;

  @override
  bool ownsTaskProgress(TaskProgressView progress) =>
      progress.peer == 'test-peer' && progress.room == taskRoom;

  @override
  void dispose() {
    testProgress.dispose();
    super.dispose();
  }

  void present(ChatReady state) => emit(state);
}

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('rp_v2_chatpage_');
    await LocalBoxes.initForTest(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  testWidgets(
    'density step 1: navigation hints and status are available before PeerRecord',
    (tester) async {
      final conn = ConnectionManager(
        factory: (_, _) async => _FakeChannel(),
        storage: _FakeStorage(),
      );
      final boxes = LocalBoxes();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final read = SessionReadRepository(boxes);
      final prefs = Preferences(_FakeSecureStorage()); // no selected peer
      final actions = ActionsRepository(conn);
      final vm = ChatViewModel(read, sync, conn, prefs, _FakeStorage());
      final voice = VoiceInputViewModel(_FakeSpeech());
      final attach = AttachmentViewModel(_FakePicker(), actions);
      final sel = SessionSelection();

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
            child: const ChatPage(
              initialTitle: 'My Project',
              initialDevice: 'MacBook de Jacob',
              initialOnline: true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Device remains discoverable without taking a second visual line.
      expect(find.text('MacBook de Jacob'), findsNothing);
      expect(muiTooltip('My Project · MacBook de Jacob'), findsOneWidget);
      expect(find.text('My Project'), findsOneWidget);

      // The info button renders immediately — even with no PeerRecord loaded
      // (activePeer == null here) — so it never pops in and shifts the AppBar.
      expect(find.byIcon(LucideIcons.info), findsOneWidget);

      // Status dot uses initialOnline before the runtime resolves → shows
      // "online" immediately instead of flashing offline/reconnecting.
      expect(find.text('online'), findsOneWidget);

      // Unmount + dispose in-body (the framework's pending-timer check runs
      // before addTearDown; conn's watchdog must be cancelled here).
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      attach.dispose();
      voice.dispose();
      actions.dispose();
      sync.dispose();
      sel.dispose();
      conn.dispose();
    },
  );

  Future<void> waitForDraftProjection(
    WidgetTester tester,
    bool Function() projected,
  ) async {
    // The draft services use real timers and Hive I/O inside runAsync.
    // Wait for the projection without advancing the composer's fake clock.
    for (var i = 0; i < 40 && !projected(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
  }

  Future<void> withReadyChat(
    WidgetTester tester,
    Future<void> Function(_StatusChatViewModel vm, Preferences prefs)
    testBody, {
    bool dark = false,
    Locale locale = const Locale('en'),
    RoomInfo? room,
    PeerRecord? peer,
    TaskDismissalStore? taskDismissals,
    TransitionBuilder? builder,
    ({_DraftWriteGate boxes, _DraftChannel channel, _FakePicker picker})? draft,
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    final storage = _FakeStorage(draft == null ? null : peer);
    Future<
      ({
        SyncService sync,
        ConnectionManager conn,
        Preferences prefs,
        ActionsRepository actions,
        _StatusChatViewModel vm,
      })
    >
    services() async {
      final conn = ConnectionManager(
        factory: (_, _) async => _FakeChannel(),
        storage: storage,
      );
      final boxes = draft?.boxes ?? LocalBoxes();
      final sync = SyncService(conn, boxes, UnreadStore(boxes));
      final prefs = Preferences();
      final actions = ActionsRepository(conn);
      if (draft != null) {
        await prefs.setSelectedRoom(epk: peer!.remoteEpk, roomId: 'main');
        conn.adopt(draft.channel, peer);
        draft.channel.publishRooms(peer.remoteEpk, [
          const RoomInfo(roomId: 'main', startedAt: 1),
        ]);
        await sync.activate(peer.remoteEpk, 'main');
      }
      final vm = _StatusChatViewModel(
        SessionReadRepository(boxes),
        sync,
        conn,
        prefs,
        storage,
        room: room,
        peer: peer,
      )..draftWriterZone = draft == null ? null : Zone.current;
      return (sync: sync, conn: conn, prefs: prefs, actions: actions, vm: vm);
    }

    final (:sync, :conn, :prefs, :actions, :vm) = draft == null
        ? await services()
        : (await tester.runAsync(services))!;
    final voice = VoiceInputViewModel(_FakeSpeech());
    final attach = AttachmentViewModel(draft?.picker ?? _FakePicker(), actions);
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? buildDarkTheme() : buildLightTheme(),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: builder,
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider<ChatViewModel>.value(value: vm),
              ChangeNotifierProvider.value(value: voice),
              ChangeNotifierProvider.value(value: attach),
              ChangeNotifierProvider.value(value: prefs),
              if (taskDismissals != null)
                Provider<TaskDismissalStore>.value(value: taskDismissals),
            ],
            child: const ChatPage(),
          ),
        ),
      );
      if (draft != null) {
        bool roomIsOnline() => switch (vm.state) {
          ChatReady(peerPresence: PresenceOnline()) => true,
          _ => false,
        };
        await waitForDraftProjection(
          tester,
          () => vm.composerSelected && roomIsOnline(),
        );
        expect(vm.composerSelected, isTrue);
        expect(roomIsOnline(), isTrue, reason: 'fixture room must be live');
      }
      await testBody(vm, prefs);
    } finally {
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      attach.dispose();
      voice.dispose();
      actions.dispose();
      sync.dispose();
      prefs.dispose();
      conn.dispose();
      storage.dispose();
    }
  }

  for (final count in [100, 1000]) {
    testWidgets('W4 counts: pure chunks with $count visible rows', (
      tester,
    ) async {
      await withReadyChat(tester, (vm, _) async {
        final history = List<ChatMessage>.unmodifiable([
          for (var i = 0; i < count; i++)
            UserMsg(
              id: 'history-$i',
              text: 'prompt $i',
              ts: DateTime.utc(2026),
            ),
        ]);
        void show(int fragments) => vm.present(
          ChatReady(
            messages: history,
            streaming: StreamingMessage(
              inReplyTo: 'live',
              buffer: 'a' * fragments,
            ),
            isWorking: true,
          ),
        );
        show(1);
        await tester.pumpAndSettle();
        debugPrint('W4 chunks begin $count');
        for (var i = 2; i <= 6; i++) {
          show(i);
          await tester.pump();
        }
        debugPrint('W4 chunks end $count');
        final bubble = tester.widget<StreamingBubble>(
          find.byType(StreamingBubble),
        );
        expect(bubble.streaming?.buffer, 'aaaaaa');
      });
    });
  }

  testWidgets('W4 keeps completed children until data or visibility changes', (
    tester,
  ) async {
    await withReadyChat(tester, (vm, prefs) async {
      const user = UserMsg(id: 'parent', text: 'Completed prompt');
      const pendingTool = ToolEvent(
        id: 'tool',
        toolCallId: 'call',
        tool: 'Read',
        args: {},
      );
      const failed = AssistantMsg(
        id: 'failure',
        text: '',
        failure: MessageFailure.providerError,
        failureCode: MessageFailureCode.providerError,
        failureDetail: '422 invalid_request_error',
        retryUserId: 'parent',
      );
      final history = [user, pendingTool, failed];
      Future<void> show(
        List<ChatMessage> rows,
        String delta, {
        String? current,
      }) async {
        vm.present(
          ChatReady(
            messages: rows,
            currentProviderFailureId: current,
            streaming: StreamingMessage(inReplyTo: 'live', buffer: delta),
            isWorking: true,
          ),
        );
        await tester.pump();
      }

      await show(history, 'one');
      final firstUser = tester.widget<UserBubble>(find.byType(UserBubble));
      await show(history, 'one two');
      expect(
        tester.widget<UserBubble>(find.byType(UserBubble)),
        same(firstUser),
      );
      final tool = find.byType(ToolRequestCard);
      expect(
        tester.widget<ToolRequestCard>(tool).tool.status,
        pendingTool.status,
      );

      const finished = ToolEvent(
        id: 'tool',
        toolCallId: 'call',
        tool: 'Read',
        args: {},
        status: ToolEventStatus.completed,
        result: 'late result',
      );
      final updated = [user, finished, failed];
      await show(updated, 'one two');
      expect(
        tester.widget<ToolRequestCard>(tool).tool.status,
        ToolEventStatus.completed,
      );
      await prefs.setHideToolCalls(true);
      await tester.pump();
      expect(tool, findsNothing);
      await prefs.setHideToolCalls(false);
      await tester.pump();
      expect(tester.widget<ToolRequestCard>(tool).tool.result, 'late result');

      final failure = find.byType(AssistantBubble);
      expect(tester.widget<AssistantBubble>(failure).historicalFailure, isTrue);
      await show(updated, 'one two', current: 'failure');
      expect(
        tester.widget<AssistantBubble>(failure).historicalFailure,
        isFalse,
      );
      await show(updated, 'one two');
      expect(tester.widget<AssistantBubble>(failure).historicalFailure, isTrue);
    });
  });

  for (final scenario in [
    'text',
    'caption',
    'image',
    'new-draft',
    'new-room',
    'success',
    'success-edited',
    'success-undo-image',
    'readiness-lost',
  ]) {
    testWidgets('Plan 113 composer local submission: $scenario', (
      tester,
    ) async {
      final boxes = _DraftWriteGate();
      final channel = _DraftChannel();
      addTearDown(channel.close);
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
      );
      final picker = _FakePicker()
        ..next = PickedImage(
          bytes: png,
          mime: 'image/png',
          filename: 'draft.png',
        );
      final peer = PeerRecord(
        remoteEpk: base64Url.encode(utf8.encode('plan113-$scenario')),
        sessionName: 'Draft fixture',
        roomId: 'main',
        relayUrl: 'ws://fixture.invalid',
        pairedAt: '2026-01-01',
      );
      Future<int?> localMessageCount() => tester.runAsync(
        () async => (await LocalBoxes().msgsBox(peer.remoteEpk, 'main')).length,
      );

      await withReadyChat(
        tester,
        (vm, prefs) async {
          final field = find.byType(TextField);
          final action = find.byKey(const Key('input-bar-action'));
          final undo = find.byKey(const Key('input-bar-undo-send'));
          InputBar input() => tester.widget<InputBar>(find.byType(InputBar));
          final attach = input().attachment!;
          final text = scenario == 'image' ? '' : 'original draft';
          final hasImage = scenario != 'text';
          if (hasImage) await attach.pickFromGallery();
          if (text.isNotEmpty) await tester.enterText(field, text);
          await tester.pump();
          expect(input().disabled, isFalse);
          final gate = (await tester.runAsync(() async => Completer<void>()))!;
          boxes.nextWrite = gate;
          if (scenario == 'success-undo-image') {
            await tester.tap(action);
            await tester.pump(const Duration(seconds: 2));
            expect(boxes.entered, isFalse);
            expect(channel.sends, isEmpty);
            expect(find.byKey(const Key('attach-remove')), findsNothing);
            await tester.tap(undo);
            await tester.pump(const Duration(seconds: 4));
            expect(boxes.entered, isFalse);
            expect(await localMessageCount(), 0);
            expect(channel.sends, isEmpty);
            expect(attach.imageForSend?.mime, 'image/png');
            expect(attach.imageForSend?.data, base64Encode(png));
            expect(attach.imageForSend?.filename, 'draft.png');
            expect(tester.widget<TextField>(field).controller!.text, text);
            expect(input().disabled, isFalse);
          }
          await tester.tap(action);
          await tester.pump();
          expect(undo, findsOneWidget);
          if (scenario == 'readiness-lost') {
            await tester.pump(const Duration(seconds: 1));
            await tester.runAsync(
              () async => channel.publishRooms(peer.remoteEpk, const []),
            );
            await waitForDraftProjection(tester, () => input().disabled);
            expect(input().disabled, isTrue, reason: 'relay withdrew the room');
            await tester.pump(const Duration(seconds: 2));
            expect(undo, findsNothing);
            expect(boxes.entered, isFalse);
            expect(await localMessageCount(), 0);
            expect(channel.sends, isEmpty);
            expect(tester.widget<TextField>(field).controller!.text, text);
            expect(attach.imageForSend?.mime, 'image/png');
            return;
          }
          await tester.pump(const Duration(seconds: 3));
          for (var i = 0; i < 30 && !boxes.entered; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(
            boxes.entered,
            isTrue,
            reason: 'tap must reach the local writer',
          );
          expect(tester.widget<TextField>(field).controller!.text, text);
          expect(attach.hasImage, hasImage);
          await tester.tap(
            action,
          ); // duplicate while saving cannot submit again
          await tester.pump();
          expect(channel.sends, isEmpty);

          final success = scenario.startsWith('success');
          final newDraft = [
            'new-draft',
            'new-room',
            'success-edited',
          ].contains(scenario);
          if (newDraft) {
            if (scenario == 'new-room') {
              await prefs.setSelectedRoom(epk: peer.remoteEpk, roomId: 'later');
              expect(vm.composerSelected, isFalse);
            }
            await tester.pump();
            await tester.enterText(field, 'new draft');
            expect(
              tester.widget<TextField>(field).controller!.text,
              'new draft',
            );
            picker.next = PickedImage(bytes: png, mime: 'image/jpeg');
            await attach.pickFromGallery();
          }
          if (success) {
            gate.complete();
          } else {
            gate.completeError(
              const FileSystemException('fixture: write rejected'),
            );
          }
          for (var i = 0; i < 20; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(tester.takeException(), isNull);
          expect(
            tester.widget<TextField>(field).controller!.text,
            newDraft ? 'new draft' : (success ? '' : text),
          );
          expect(attach.hasImage, newDraft || (!success && hasImage));
          if (newDraft) expect(attach.imageForSend?.mime, 'image/jpeg');
          expect(channel.sends, hasLength(success ? 1 : 0));
          if (success) {
            expect(channel.sends.single.text, text);
            expect(channel.sends.single.images?.single.mime, 'image/png');
          }
          expect(await localMessageCount(), success ? 1 : 0);
          final localError = lookupAppLocalizations(
            scenario == 'image' ? const Locale('zh') : const Locale('en'),
          ).draftLocalWriteFailed;
          expect(
            find.text(localError),
            success || scenario == 'new-room' ? findsNothing : findsOneWidget,
          );
        },
        peer: peer,
        locale: scenario == 'image' ? const Locale('zh') : const Locale('en'),
        draft: (boxes: boxes, channel: channel, picker: picker),
      );
    });
  }

  testWidgets(
    'density step 1: one-row header fits long names at 375 and 280 dp',
    (tester) async {
      const name =
          'A very long session name that must not wrap or hide the info button';
      const model =
          'a-provider-with-a-very-long-prefix/very-long-model-identifier';
      const owner = 'Development desktop';
      const room = RoomInfo(
        roomId: 'main',
        name: name,
        model: model,
        startedAt: 0,
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await withReadyChat(
        tester,
        (vm, _) async {
          vm.present(const ChatReady(messages: [], isWorking: true));
          for (final width in [375.0, 280.0]) {
            await tester.binding.setSurfaceSize(Size(width, 720));
            await tester.pumpAndSettle();
            final title = find.text(name);
            final modelText = find.text(model);
            final working = find.text('working…');
            final info = muiTooltip('Session info');
            final bar = find.ancestor(
              of: title,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Container &&
                    w.foregroundDecoration is BoxDecoration &&
                    (w.foregroundDecoration as BoxDecoration).border != null,
              ),
            );
            expect(tester.getSize(bar).height, 48, reason: '$width dp');
            for (final text in [title, modelText, working]) {
              expect(tester.widget<Text>(text).maxLines, 1);
              expect(tester.widget<Text>(text).overflow, TextOverflow.ellipsis);
              expect(tester.getCenter(text).dy, tester.getCenter(info).dy);
              expect(tester.getSize(text).width, greaterThan(0));
            }
            expect(
              tester.getBottomRight(modelText).dx,
              lessThanOrEqualTo(tester.getTopLeft(info).dx),
            );
            expect(
              tester.getSize(find.widgetWithIcon(IconButton, LucideIcons.info)),
              const Size.square(48),
            );
            expect(tester.takeException(), isNull);
            await tester.tap(info);
            await tester.pumpAndSettle();
            final dialog = find.byType(AlertDialog);
            expect(dialog, findsOneWidget);
            for (final value in [name, model, owner]) {
              expect(
                find.descendant(of: dialog, matching: find.text(value)),
                findsOneWidget,
              );
            }
            expect(tester.takeException(), isNull);
            await tester.tap(find.text('Close'));
            await tester.pumpAndSettle();
          }
        },
        room: room,
        peer: PeerRecord(
          remoteEpk: 'fixture-epk',
          sessionName: owner,
          relayUrl: 'ws://localhost',
          pairedAt: '2026-01-01',
        ),
      );
    },
  );

  for (final locale in [const Locale('en'), const Locale('zh')]) {
    testWidgets('Plan 103: compact history button (${locale.languageCode})', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(220, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await withReadyChat(
        tester,
        (vm, _) async {
          const history = ChatReady(
            messages: [UserMsg(id: 'u', text: 'Hello')],
          );
          vm.present(history);
          await tester.pumpAndSettle();
          final context = tester.element(find.byType(ChatPage));
          final l10n = AppLocalizations.of(context)!;
          final tooltip = muiTooltip(l10n.historyTruncatedTitle);
          final button = find.widgetWithIcon(IconButton, Icons.history);
          final glyph = find.descendant(
            of: button,
            matching: find.byIcon(Icons.history),
          );
          final fullCopy = find.text(l10n.historyTruncatedBody);
          final list = find.byType(ListView);
          final viewport = tester.getRect(list);
          final listElement = tester.element(list);
          expect(button, findsNothing);
          expect(tooltip, findsNothing);
          expect(fullCopy, findsNothing);

          // The very same rows can arrive with a different truncation flag.
          vm.present(history.copyWith(historyTruncated: true));
          await tester.pump();
          expect(tooltip.hitTestable(), findsOneWidget);
          expect(
            find.bySemanticsLabel(l10n.historyTruncatedTitle),
            findsOneWidget,
          );
          expect(tester.getSize(button), const Size.square(48));
          expect(tester.getSize(glyph), const Size.square(14));
          expect(
            tester
                .widget<IconButton>(button)
                .style
                ?.foregroundColor
                ?.resolve({}),
            context.colors.warning,
          );
          final material = tester.widget<Material>(
            find.descendant(of: button, matching: find.byType(Material)),
          );
          expect(material.color, anyOf(isNull, Colors.transparent));
          expect(material.elevation, 0);
          final shape = material.shape;
          if (shape is OutlinedBorder) {
            expect(shape.side.style, BorderStyle.none);
          }
          expect(fullCopy, findsNothing);
          expect(tester.getRect(list), viewport);
          expect(tester.element(list), same(listElement));
          expect(
            tester.getBottomRight(button).dy,
            lessThanOrEqualTo(viewport.top),
          );
          expect(tester.takeException(), isNull);

          await tester.tapAt(
            tester.getBottomRight(button) - const Offset(2, 2),
          );
          await tester.pumpAndSettle();
          final dialog = find.byType(AlertDialog);
          expect(dialog, findsOneWidget);
          expect(
            find.descendant(of: dialog, matching: fullCopy),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.tap(
            find.text(MaterialLocalizations.of(context).closeButtonLabel),
          );
          await tester.pumpAndSettle();
          expect(fullCopy, findsNothing);
          expect(tester.getRect(list), viewport);

          vm.present(history);
          await tester.pump();
          expect(button, findsNothing);
          expect(tooltip, findsNothing);
          expect(tester.element(list), same(listElement));
          expect(tester.getRect(list), viewport);
        },
        locale: locale,
        room: const RoomInfo(
          roomId: 'main',
          name: 'A long room name that should still fit the header',
          model: 'a-provider/long-model-name',
          startedAt: 0,
        ),
      );
    });
  }

  testWidgets('density step 3: rendered gaps follow turn boundaries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withReadyChat(tester, (vm, _) async {
      vm.present(
        const ChatReady(
          messages: [
            AssistantMsg(id: 'old', text: 'Previous reply'),
            UserMsg(id: 'prompt', text: 'New prompt'),
            ToolEvent(
              id: 'tool',
              toolCallId: 'call',
              tool: 'bash',
              args: {'command': 'pwd'},
              status: ToolEventStatus.completed,
            ),
            AssistantMsg(id: 'reply', text: 'Tool result'),
            CompactionMsg(id: 'compaction', summary: 'Context summary'),
            UserMsg(id: 'latest', text: 'Next turn'),
          ],
          streaming: StreamingMessage(inReplyTo: 'latest', buffer: 'Replying'),
        ),
      );
      await tester.pumpAndSettle();
      double gap(String older, String newer) =>
          tester.getTopLeft(find.byKey(ValueKey(newer))).dy -
          tester.getBottomLeft(find.byKey(ValueKey(older))).dy;

      expect(gap('old', 'prompt'), 12);
      expect(gap('prompt', 'tool'), inInclusiveRange(4, 6));
      expect(gap('tool', 'reply'), inInclusiveRange(4, 6));
      expect(gap('reply', 'compaction'), 12);
      expect(gap('compaction', 'latest'), 12);
      expect(gap('latest', 'streaming'), inInclusiveRange(4, 6));
    });
  });

  for (final (locale, direction, width, textScale) in [
    (const Locale('en'), TextDirection.ltr, 360.0, 1.0),
    (const Locale('zh'), TextDirection.ltr, 320.0, 1.0),
    (const Locale('en'), TextDirection.rtl, 300.0, 2.0),
  ]) {
    testWidgets(
      'hidden task eye is a compact ChatPage action '
      '(${locale.languageCode}, ${direction.name}, $width dp, ${textScale}x)',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final semantics = tester.ensureSemantics();
        try {
          final store = TaskDismissalStore(store: _FakeSecureStorage());
          await withReadyChat(
            tester,
            locale: locale,
            dark: locale.languageCode == 'zh',
            taskDismissals: store,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: Directionality(textDirection: direction, child: child!),
            ),
            room: const RoomInfo(
              roomId: 'main',
              name: 'A long room title that has to fit the chat top bar',
              model: 'provider/long-model-name',
              startedAt: 0,
            ),
            (vm, _) async {
              const history = ChatReady(
                messages: [UserMsg(id: 'u', text: 'Hello')],
              );
              vm.present(history);
              vm.testProgress.value = (
                peer: 'test-peer',
                room: 'main',
                runs: [
                  (id: 'first', status: TaskProgressStatus.failed, stages: []),
                  (
                    id: 'second',
                    status: TaskProgressStatus.stopped,
                    stages: [],
                  ),
                ],
                disconnected: false,
              );
              await tester.pumpAndSettle();
              final first = find.byKey(const ValueKey('first'));
              final second = find.byKey(const ValueKey('second'));
              final list = find.byWidgetPredicate(
                (w) => w is ListView && w.reverse,
              );
              final l10n = AppLocalizations.of(
                tester.element(find.byType(ChatPage)),
              )!;
              final eye = find.byIcon(Icons.visibility_outlined);
              final show = muiTooltip(l10n.taskProgressShowHidden(2));
              final hide = muiTooltip(l10n.taskProgressHideHidden(2));
              final truncation = muiTooltip(l10n.historyTruncatedTitle);
              final info = muiTooltip(l10n.sessionInfoTitle);

              void expectAdjacent(Finder first, Finder second) {
                final a = tester.getRect(first);
                final b = tester.getRect(second);
                if (direction == TextDirection.rtl) {
                  expect(a.left, b.right);
                } else {
                  expect(a.right, b.left);
                }
              }

              void expectCount(int count, {bool expanded = false}) {
                final label = expanded
                    ? l10n.taskProgressHideHidden(count)
                    : l10n.taskProgressShowHidden(count);
                final action = muiTooltip(label);
                expect(action, findsOneWidget);
                expect(find.text(label), findsNothing);
                expect(
                  find.bySemanticsLabel('$count', skipOffstage: false),
                  findsNothing,
                );
                final data = tester.getSemantics(action).getSemanticsData();
                expect(data.tooltip, label);
                expect(data.flagsCollection.isButton, isTrue);
                expect(data.hasAction(SemanticsAction.tap), isTrue);
                expect(
                  find.descendant(of: action, matching: find.byType(Badge)),
                  findsNothing,
                );
                final number = find.descendant(
                  of: action,
                  matching: find.text('$count'),
                );
                expect(number, findsOneWidget);
                final style = tester.widget<Text>(number).style!;
                expect(style.color, tester.element(action).colors.accent);
                expect(style.color, isNot(tester.widget<Icon>(eye).color));
                expect(style.backgroundColor, isNull);
                expect(style.shadows, isNull);
                final countRect = tester.getRect(number);
                final actionRect = tester.getRect(action);
                final eyeRect = tester.getRect(eye);
                final gap = countRect.left - eyeRect.right;
                final topOffset = countRect.top - eyeRect.top;
                expect(
                  gap,
                  inInclusiveRange(0, 2),
                  reason:
                      'The count should sit immediately to the physical right',
                );
                expect(
                  topOffset.abs(),
                  lessThanOrEqualTo(4),
                  reason: 'The count should start at the eye’s upper edge',
                );
                expect(countRect.overlaps(eyeRect), isFalse);
                final group = eyeRect.expandToInclude(countRect);
                expect(actionRect.contains(group.topLeft), isTrue);
                expect(actionRect.contains(group.bottomRight), isTrue);
                expect(group.center.dx, closeTo(actionRect.center.dx, 0.01));
                expect(group.center.dy, closeTo(actionRect.center.dy, 0.01));
                expect(tester.getSize(action), const Size.square(48));
                expect(countRect.width, lessThanOrEqualTo(24.01));
                expect(countRect.height, lessThanOrEqualTo(12.01));
                if (textScale > 1) {
                  expect(
                    countRect.height,
                    lessThan(tester.getSize(number).height),
                  );
                }
              }

              expect(eye, findsNothing);
              final initialInfoSlot = tester.getRect(info);
              await tester.drag(first, const Offset(-245, 0));
              await tester.pumpAndSettle();
              expectCount(1);
              final single = muiTooltip(l10n.taskProgressShowHidden(1));
              expectAdjacent(single, info);
              final singleSlot = tester.getRect(single);
              await tester.drag(second, const Offset(-245, 0));
              await tester.pumpAndSettle();
              expect(first, findsNothing);
              expect(second, findsNothing);
              expect(eye, findsOneWidget);
              expectCount(2);
              expect(tester.getRect(show), singleSlot);
              expect(tester.getRect(info), initialInfoSlot);
              expectAdjacent(show, info);
              expect(tester.getRect(list).top, tester.getRect(show).bottom);
              expect(truncation, findsNothing);

              vm.present(history.copyWith(historyTruncated: true));
              await tester.pump();
              expectAdjacent(show, truncation);
              expectAdjacent(truncation, info);
              expect(tester.takeException(), isNull);

              final eyeSlot = tester.getRect(show);
              final truncationSlot = tester.getRect(truncation);
              final infoSlot = tester.getRect(info);
              await tester.tap(show);
              await tester.pump();
              expect(eye, findsOneWidget);
              expect(show, findsNothing);
              expectCount(2, expanded: true);
              expect(tester.getRect(hide), eyeSlot);
              expect(first, findsOneWidget);
              expect(second, findsOneWidget);
              await tester.tap(hide);
              await tester.pump();
              expect(first, findsNothing);
              expect(second, findsNothing);

              final initialRuns = vm.testProgress.value!.runs;
              final extra = <TaskProgressRun>[];
              for (final count in [12, 123]) {
                for (
                  var i = extra.length;
                  i < count - initialRuns.length;
                  i++
                ) {
                  final id = 'extra-$i';
                  store.dismiss('test-peer', 'main', id);
                  extra.add((
                    id: id,
                    status: TaskProgressStatus.complete,
                    stages: [],
                  ));
                }
                vm.testProgress.value = (
                  peer: 'test-peer',
                  room: 'main',
                  runs: [...initialRuns, ...extra],
                  disconnected: false,
                );
                await tester.pump();
                expectCount(count);
                expect(
                  tester.getRect(
                    muiTooltip(l10n.taskProgressShowHidden(count)),
                  ),
                  eyeSlot,
                );
                expect(tester.getRect(truncation), truncationSlot);
                expect(tester.getRect(info), infoSlot);
                expect(tester.takeException(), isNull);
              }
            },
          );
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  testWidgets(
    'the ChatPage eye allows right-clear and restores the hidden marker on Undo',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final storage = _FakeSecureStorage();
      var now = DateTime(2026, 1, 1);
      final store = TaskDismissalStore(store: storage, now: () => now);
      await store.load();
      store.dismiss('test-peer', 'main', 'hidden');
      store.clear('test-peer', 'main', 'cleared');
      store.dismiss('test-peer', 'other', 'foreign');

      await withReadyChat(tester, taskDismissals: store, (vm, _) async {
        const runs = <TaskProgressRun>[
          (
            id: 'hidden',
            status: TaskProgressStatus.complete,
            stages: [
              (id: 'stage', status: TaskProgressStatus.complete, number: 7),
            ],
          ),
          (id: 'cleared', status: TaskProgressStatus.complete, stages: []),
          (id: 'visible', status: TaskProgressStatus.stopped, stages: []),
          (id: 'active', status: TaskProgressStatus.queued, stages: []),
        ];
        vm.present(
          const ChatReady(
            messages: [UserMsg(id: 'u', text: 'Hello')],
          ),
        );
        vm.testProgress.value = (
          peer: 'test-peer',
          room: 'main',
          runs: runs,
          disconnected: false,
        );
        await tester.pumpAndSettle();
        final writes = List<String?>.of(storage.taskDismissalWrites);
        expect(writes, isNotEmpty);

        final eye = find.byIcon(Icons.visibility_outlined);
        final toggle = find.ancestor(
          of: eye,
          matching: find.byType(IconButton),
        );
        final hidden = find.byKey(const ValueKey('hidden'));
        final cleared = find.byKey(const ValueKey('cleared'));
        final visible = find.byKey(const ValueKey('visible'));
        final active = find.byKey(const ValueKey('active'));
        final handle = find.text('Background tasks · 1 in progress');

        expect(toggle, findsOneWidget);
        expect(hidden, findsNothing);
        expect(visible, findsOneWidget);
        expect(active, findsNothing);
        expect(handle, findsOneWidget);

        for (final expanded in [true, false, true]) {
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(toggle, findsOneWidget);
          expect(hidden, expanded ? findsOneWidget : findsNothing);
          expect(cleared, findsNothing);
          expect(visible, findsOneWidget);
          expect(active, findsNothing);
          expect(handle, findsOneWidget);
          expect(store.hiddenCount('test-peer', 'main', runs), 1);
          expect(store.isDismissed('test-peer', 'main', 'cleared'), isTrue);
          expect(store.isDismissed('test-peer', 'other', 'foreign'), isTrue);
          expect(storage.taskDismissalWrites, writes);
        }

        await tester.tap(hidden);
        await tester.pumpAndSettle();
        expect(find.text('Stage 7: Complete'), findsOneWidget);
        await tester.drag(hidden, const Offset(-245, 0));
        await tester.pumpAndSettle();
        expect(hidden, findsOneWidget);
        expect(find.text('Undo clear'), findsNothing);
        expect(storage.taskDismissalWrites, writes);

        Map<String, dynamic> hiddenMarker(String? payload) {
          final decoded = jsonDecode(payload!) as Map<String, dynamic>;
          return (decoded['entries'] as List<dynamic>)
              .cast<Map<String, dynamic>>()
              .singleWhere((entry) => entry['i'] == 'hidden');
        }

        final original = hiddenMarker(writes.last);
        now = now.add(const Duration(hours: 2));
        await tester.drag(hidden, const Offset(245, 0));
        await tester.pumpAndSettle();
        expect(hidden, findsNothing);
        expect(eye, findsNothing);
        expect(store.hiddenCount('test-peer', 'main', runs), 0);
        expect(store.isDismissed('test-peer', 'main', 'hidden'), isTrue);
        final tombstone = hiddenMarker(storage.taskDismissalWrites.last);
        expect(tombstone['c'], isTrue);
        expect(tombstone['l'], now.millisecondsSinceEpoch);
        final restarted = TaskDismissalStore(
          store: _FakeSecureStorage(
            taskDismissals: Future.value(storage.taskDismissalWrites.last),
          ),
          now: () => now,
        );
        await restarted.load();
        expect(restarted.isDismissed('test-peer', 'main', 'hidden'), isTrue);
        expect(restarted.isHidden('test-peer', 'main', 'hidden'), isFalse);
        expect(restarted.isHidden('test-peer', 'other', 'foreign'), isTrue);

        final undo = find.text('Undo clear');
        expect(undo, findsOneWidget);
        await tester.tap(undo);
        await tester.pumpAndSettle();
        expect(eye, findsOneWidget);
        expect(
          find.descendant(of: toggle, matching: find.text('1')),
          findsOneWidget,
        );
        expect(hidden, findsOneWidget);
        expect(store.hiddenCount('test-peer', 'main', runs), 1);
        expect(hiddenMarker(storage.taskDismissalWrites.last), original);
        writes.addAll(storage.taskDismissalWrites.skip(writes.length));

        await tester.tap(handle);
        await tester.pumpAndSettle();
        expect(active, findsOneWidget);
        expect(hidden, findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(active, findsOneWidget);
        expect(hidden, findsNothing);
        expect(visible, findsOneWidget);
        expect(storage.taskDismissalWrites, writes);

        // A normal terminal row still hides immediately during a preview; it
        // doesn't join the preview until the next time the eye is opened.
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await tester.drag(visible, const Offset(-245, 0));
        await tester.pumpAndSettle();
        expect(visible, findsNothing);
        expect(hidden, findsOneWidget);
        expect(store.hiddenCount('test-peer', 'main', runs), 2);
        expect(store.isHidden('test-peer', 'main', 'visible'), isTrue);
        expect(storage.taskDismissalWrites.length, greaterThan(writes.length));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(hidden, findsNothing);
        expect(active, findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(visible, findsOneWidget);
        expect(hidden, findsOneWidget);
      });
    },
  );

  testWidgets(
    'hidden task preview waits for hydration and resets across owned rooms',
    (tester) async {
      final gate = Completer<String?>();
      final now = DateTime(2026, 1, 1);
      final store = TaskDismissalStore(
        store: _FakeSecureStorage(taskDismissals: gate.future),
        now: () => now,
      );
      final timestamp = now.millisecondsSinceEpoch;
      await withReadyChat(tester, taskDismissals: store, (vm, _) async {
        const hiddenRun = (
          id: 'hidden',
          status: TaskProgressStatus.complete,
          stages: <TaskProgressStage>[],
        );
        const clearedRun = (
          id: 'cleared',
          status: TaskProgressStatus.complete,
          stages: <TaskProgressStage>[],
        );
        const foreignRun = (
          id: 'foreign',
          status: TaskProgressStatus.complete,
          stages: <TaskProgressStage>[],
        );
        final main = (
          peer: 'test-peer',
          room: 'main',
          runs: [hiddenRun, clearedRun],
          disconnected: false,
        );
        final other = (
          peer: 'test-peer',
          room: 'other',
          runs: [foreignRun],
          disconnected: false,
        );
        final hidden = find.byKey(const ValueKey('hidden'));
        final cleared = find.byKey(const ValueKey('cleared'));
        final foreign = find.byKey(const ValueKey('foreign'));
        final eye = find.byIcon(Icons.visibility_outlined);
        const history = ChatReady(
          messages: [UserMsg(id: 'u', text: 'Hello')],
        );
        vm.present(history);
        vm.testProgress.value = main;
        await tester.pump();
        expect(store.hydrated, isFalse);
        expect(eye, findsNothing);
        expect(hidden, findsNothing);
        expect(cleared, findsNothing);
        gate.complete(
          jsonEncode({
            'v': 1,
            'entries': [
              for (final (room, id) in [
                ('main', 'hidden'),
                ('main', 'stale'),
                ('other', 'foreign'),
              ])
                {
                  'p': 'test-peer',
                  'r': room,
                  'i': id,
                  'f': timestamp,
                  'l': timestamp,
                  'd': true,
                },
              {
                'p': 'test-peer',
                'r': 'main',
                'i': 'cleared',
                'f': timestamp,
                'l': timestamp,
                'd': true,
                'c': true,
              },
            ],
          }),
        );
        await tester.pumpAndSettle();
        final show = muiTooltip('Show 1 hidden background task');
        final hide = muiTooltip('Hide 1 hidden background task');
        expect(show, findsOneWidget);
        expect(hidden, findsNothing);
        expect(cleared, findsNothing);
        await tester.tap(show);
        await tester.pump();
        expect(hide, findsOneWidget);
        expect(hidden, findsOneWidget);

        // An old-frame tap while the view-model snapshot changes is ignored.
        vm.testProgress.value = other;
        await tester.tap(hide);
        await tester.pump();
        expect(eye, findsNothing);
        expect(foreign, findsNothing);
        expect(store.isDismissed('test-peer', 'main', 'hidden'), isTrue);
        expect(store.isDismissed('test-peer', 'other', 'foreign'), isTrue);

        vm.taskRoom = 'other';
        vm.present(history.copyWith(historyTruncated: true));
        await tester.pump();
        expect(show, findsOneWidget);
        expect(foreign, findsNothing);
        await tester.tap(show);
        await tester.pump();
        expect(hide, findsOneWidget);
        expect(foreign, findsOneWidget);
        expect(hidden, findsNothing);

        vm.taskRoom = 'main';
        vm.testProgress.value = main;
        await tester.pump();
        expect(show, findsOneWidget);
        expect(hidden, findsNothing);
        expect(foreign, findsNothing);
        await tester.tap(show);
        await tester.pump();
        expect(hide, findsOneWidget);
        expect(hidden, findsOneWidget);
        expect(cleared, findsNothing);
        expect(store.isDismissed('test-peer', 'main', 'hidden'), isTrue);
        expect(store.isDismissed('test-peer', 'main', 'cleared'), isTrue);
        expect(store.isDismissed('test-peer', 'other', 'foreign'), isTrue);
      });
    },
  );

  testWidgets('task minimization does not intercept chat timeline scrolling', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withReadyChat(tester, (vm, _) async {
      vm.present(
        ChatReady(
          messages: [
            for (var i = 0; i < 40; i++) UserMsg(id: 'u$i', text: 'Message $i'),
          ],
        ),
      );
      vm.testProgress.value = (
        peer: 'test-peer',
        room: 'main',
        runs: [(id: 'task', status: TaskProgressStatus.queued, stages: [])],
        disconnected: false,
      );
      await tester.pumpAndSettle();
      final panel = find.byType(TaskProgressPanel);
      final timeline = find.byWidgetPredicate(
        (widget) => widget is ListView && widget.reverse,
      );
      final scrollable = find
          .descendant(of: timeline, matching: find.byType(Scrollable))
          .first;
      final summary = find.text('Background tasks · 1 in progress');
      expect(panel, findsOneWidget);
      expect(summary, findsOneWidget);
      expect(find.text('Background task'), findsNothing);
      await tester.tap(summary);
      await tester.pumpAndSettle();
      expect(find.text('Background task'), findsOneWidget);
      await tester.drag(timeline, const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );
      expect(summary, findsOneWidget);

      await tester.drag(summary, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(summary, findsOneWidget);
      expect(find.text('Background task'), findsNothing);
      vm.testProgress.value = null;
      await tester.pumpAndSettle();
      vm.testProgress.value = (
        peer: 'test-peer',
        room: 'main',
        runs: [(id: 'task', status: TaskProgressStatus.failed, stages: [])],
        disconnected: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('Background task'), findsOneWidget);
      await tester.drag(find.text('Background task'), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(find.text('Background task'), findsNothing);
      final completed = vm.testProgress.value;
      vm.testProgress.value = null;
      await tester.pumpAndSettle();
      vm.testProgress.value = completed;
      await tester.pumpAndSettle();
      expect(find.text('Background task'), findsNothing);
    });
  });

  testWidgets('density step 3: rendered padding and reverse scroll anchors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await withReadyChat(tester, (vm, _) async {
      final history = ChatReady(
        messages: [
          for (var i = 0; i < 40; i++) UserMsg(id: 'u$i', text: 'Message $i'),
        ],
      );
      vm.present(history);
      await tester.pumpAndSettle();
      final list = find.byType(ListView);
      final scrollable = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      ScrollPosition position() =>
          tester.state<ScrollableState>(scrollable).position;
      final initialPosition = position();
      final viewport = tester.getRect(list);
      final newest = tester.getRect(find.byKey(const ValueKey('u39')));
      expect(newest.left - viewport.left, 12);
      expect(viewport.right - newest.right, 12);
      expect(viewport.bottom - newest.bottom, 12);
      expect(initialPosition.pixels, 0);

      final live = history.copyWith(
        streaming: const StreamingMessage(inReplyTo: 'u39', buffer: 'Live'),
      );
      vm.present(live);
      await tester.pumpAndSettle();
      expect(position(), same(initialPosition));
      expect(position().pixels, 0);
      expect(
        viewport.bottom - tester.getRect(find.byType(StreamingBubble)).bottom,
        12,
      );

      await tester.dragFrom(
        viewport.topLeft + const Offset(4, 100),
        const Offset(0, 250),
      );
      await tester.pumpAndSettle();
      final readingOffset = position().pixels;
      expect(readingOffset, greaterThan(0));
      vm.present(
        live.copyWith(
          streaming: const StreamingMessage(
            inReplyTo: 'u39',
            buffer: 'Live update',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(position(), same(initialPosition));
      expect(position().pixels, readingOffset);

      vm.present(history);
      await tester.pumpAndSettle();
      expect(position().pixels, readingOffset);
      // The lazy list's first extent is an estimate; once the oldest row
      // has been laid out, use the now-measured extent for the top edge.
      position().jumpTo(position().maxScrollExtent);
      await tester.pumpAndSettle();
      final oldest = find.byKey(const ValueKey('u0'));
      expect(oldest, findsOneWidget);
      position().jumpTo(position().maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getRect(oldest).top - viewport.top, 12);
      position().jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const ValueKey('u39'))), newest);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('chat composer uses send rather than an empty-field microphone', (
    tester,
  ) async {
    await withReadyChat(tester, (vm, _) async {
      vm.present(const ChatReady(messages: []));
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('input-bar-action'));
      final send = find.descendant(
        of: action,
        matching: find.byIcon(LucideIcons.send600),
      );
      expect(find.byIcon(LucideIcons.mic600), findsNothing);
      expect(send, findsOneWidget);
      expect(tester.widget<GestureDetector>(action).onTap, isNull);

      await tester.enterText(find.byType(TextField), '键盘听写文字');
      await tester.pumpAndSettle();
      expect(send, findsOneWidget);
      expect(tester.widget<GestureDetector>(action).onTap, isNotNull);
    });
  });

  testWidgets('Plan 109: compact composer preserves safe area and IME space', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(220, 720)
      ..viewPadding = const FakeViewPadding(bottom: 24)
      ..padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);

    await withReadyChat(tester, (vm, _) async {
      final bar = find.byType(InputBar);
      final field = find.byType(TextField);
      final row = find.ancestor(of: field, matching: find.byType(Row));
      final action = find.byKey(const Key('input-bar-action'));
      final measured = <(double, double)>[];
      for (final working in [false, true]) {
        vm.present(ChatReady(messages: const [], isWorking: working));
        await tester.pumpAndSettle();
        final barRect = tester.getRect(bar);
        final rowRect = tester.getRect(row);
        final top = rowRect.top - barRect.top;
        final bottom = barRect.bottom - rowRect.bottom;
        debugPrint(
          'Plan 109 working=$working: bar=${barRect.height}dp, '
          'row=${rowRect.height}dp, top=$top, bottom=$bottom',
        );
        measured.add((top, bottom));
        expect(barRect.height, 145);
        expect(barRect.bottom, 720 - 24);
        expect(rowRect.left - barRect.left, 14);
        expect(barRect.right - rowRect.right, 14);
        expect(tester.takeException(), isNull);
        if (working) {
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.getSize(action), const Size.square(48));
          expect(muiTooltip('Stop'), findsOneWidget);
        }
      }
      // At 220dp the test font wraps the hint and sets a taller minimum.
      // Use a phone-width viewport to isolate growth from typed newlines.
      tester.view.physicalSize = const Size(375, 720);
      vm.present(const ChatReady(messages: []));
      await tester.pumpAndSettle();
      await tester.showKeyboard(field);
      tester.view
        ..padding = const FakeViewPadding()
        ..viewInsets = const FakeViewPadding(bottom: 270);
      await tester.enterText(field, 'A');
      await tester.pumpAndSettle();
      final singleLineHeight = tester.getSize(bar).height;
      await tester.enterText(field, 'A\nB\nC\nD');
      await tester.pumpAndSettle();
      final liftedBar = tester.getRect(bar);
      debugPrint(
        'Plan 109 keyboard: one-line=$singleLineHeight dp, '
        'four-line=${liftedBar.height} dp, bottom=${liftedBar.bottom} dp',
      );
      expect(singleLineHeight, 53);
      expect(liftedBar.height, 105);
      expect(liftedBar.bottom, 720 - 270);
      expect(tester.takeException(), isNull);
      // The additional 1dp on top is the existing divider, not padding.
      expect(measured, [(3.0, 2.0), (3.0, 2.0)]);
      expect(liftedBar.bottom - tester.getBottomLeft(row).dy, 2);
    });
  });

  Finder chatList() => find.byType(ListView);
  ScrollPosition chatPosition(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(of: chatList(), matching: find.byType(Scrollable))
            .first,
      )
      .position;
  final jumpToLatest = find.byKey(const ValueKey('chat-jump-to-latest'));
  List<ChatMessage> longHistory(String prefix) => [
    for (var i = 0; i < 40; i++) UserMsg(id: '$prefix$i', text: 'Message $i'),
  ];

  for (final (width, locale, label) in [
    (220.0, const Locale('zh'), '回到最新'),
    (375.0, const Locale('en'), 'Jump to latest'),
  ]) {
    testWidgets('Plan 108: manual jump during streaming at $width dp', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await withReadyChat(tester, locale: locale, dark: width == 220, (
        vm,
        _,
      ) async {
        final history = ChatReady(messages: longHistory('history'));
        vm.present(history);
        await tester.pumpAndSettle();
        final position = chatPosition(tester);
        final viewport = tester.getRect(chatList());
        expect(tester.widget<ListView>(chatList()).reverse, isTrue);
        expect(jumpToLatest, findsNothing);
        position.jumpTo(position.minScrollExtent + 280);
        await tester.pumpAndSettle();
        expect(jumpToLatest, findsNothing, reason: 'threshold is exclusive');

        await tester.dragFrom(
          viewport.topLeft + const Offset(5, 85),
          const Offset(0, 355),
        );
        await tester.pumpAndSettle();
        final readingAt = position.pixels;
        expect(readingAt - position.minScrollExtent, greaterThan(280));
        expect(jumpToLatest.hitTestable(), findsOneWidget);
        expect(muiTooltip(label), findsOneWidget);
        expect(find.bySemanticsLabel(label), findsOneWidget);
        expect(tester.getSize(jumpToLatest), const Size.square(48));
        expect(tester.getRect(chatList()), viewport, reason: 'overlay only');
        expect(
          tester.getBottomRight(jumpToLatest).dy,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(InputBar)).dy),
        );

        final newer = history.copyWith(
          messages: [
            ...history.messages,
            const UserMsg(id: 'new', text: 'New turn'),
            const ToolEvent(
              id: 'new-tool',
              toolCallId: 'call',
              tool: 'bash',
              args: {'command': 'pwd'},
              status: ToolEventStatus.completed,
            ),
          ],
        );
        for (final update in [
          newer,
          for (final text in ['Live', 'Live update'])
            newer.copyWith(
              isWorking: true,
              streaming: StreamingMessage(inReplyTo: 'new', buffer: text),
            ),
        ]) {
          vm.present(update);
          await tester.pumpAndSettle();
          expect(chatPosition(tester), same(position));
          expect(position.pixels, readingAt, reason: 'updates must not scroll');
          expect(jumpToLatest.hitTestable(), findsOneWidget);
        }

        await tester.tap(jumpToLatest);
        await tester.pumpAndSettle();
        expect(position.pixels, position.minScrollExtent);
        expect(jumpToLatest, findsNothing);
        expect(find.text('Live update').hitTestable(), findsOneWidget);
        vm.present(
          newer.copyWith(
            streaming: const StreamingMessage(
              inReplyTo: 'new',
              buffer: 'More live',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(position.pixels, position.minScrollExtent);
        expect(find.text('More live').hitTestable(), findsOneWidget);
        expect(jumpToLatest, findsNothing);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('Plan 108: resize, shorten, and switch reset visibility', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const first = PeerRecord(
      remoteEpk: 'fixture',
      roomId: 'main',
      sessionName: 'Terminal',
      relayUrl: 'http://192.168.31.11:3000',
      pairedAt: '2026-01-01',
    );
    await withReadyChat(tester, peer: first, (vm, _) async {
      vm.present(const ChatReady(messages: []));
      await tester.pumpAndSettle();
      expect(jumpToLatest, findsNothing);
      final history = ChatReady(messages: longHistory('main'));
      vm.present(history);
      await tester.pumpAndSettle();
      final position = chatPosition(tester);
      position.jumpTo(450);
      await tester.pumpAndSettle();
      expect(jumpToLatest, findsOneWidget);

      await tester.binding.setSurfaceSize(const Size(220, 530));
      await tester.pumpAndSettle();
      expect(chatPosition(tester), same(position));
      expect(position.pixels, 450);
      expect(jumpToLatest.hitTestable(), findsOneWidget);

      vm.present(
        const ChatReady(
          messages: [UserMsg(id: 'short', text: 'Hi')],
        ),
      );
      await tester.pumpAndSettle();
      expect(chatPosition(tester), same(position));
      expect(position.maxScrollExtent, position.minScrollExtent);
      expect(jumpToLatest, findsNothing);

      vm.present(history);
      await tester.pumpAndSettle();
      position.jumpTo(450);
      await tester.pumpAndSettle();
      expect(jumpToLatest, findsOneWidget);
      await tester.tap(jumpToLatest);
      await tester.pump();
      vm.peer = first.copyWith(roomId: 'sibling');
      vm.present(ChatReady(messages: longHistory('sibling')));
      await tester.pumpAndSettle();
      final siblingPosition = chatPosition(tester);
      expect(siblingPosition, isNot(same(position)));
      expect(siblingPosition.pixels, siblingPosition.minScrollExtent);
      expect(
        find.byKey(const ValueKey('sibling39')).hitTestable(),
        findsOneWidget,
      );
      expect(jumpToLatest, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  for (final locale in [const Locale('en'), const Locale('zh')]) {
    final code = locale.languageCode;
    testWidgets('Plan 102: chat relay opens picker ($code)', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final l10n = lookupAppLocalizations(locale);
      const lan = 'http://192.168.31.11:3000';
      const tunnel = kTunnelRelayUrl;
      const netV6 = kNetV6RelayUrl;
      const nets = 'https://relay.clawedu.xin:8443';
      const custom = 'https://fixture.invalid';
      const customLabel = 'Backup fixture with a long label';
      const peer = PeerRecord(
        remoteEpk: 'fixture-peer',
        sessionName: 'Development desktop',
        relayUrl: lan,
        pairedAt: '2026-01-01',
      );
      const model = 'provider/a-long-model-identifier';
      const room = RoomInfo(
        roomId: 'main',
        name: 'A long name for the development session',
        model: model,
        startedAt: 0,
      );
      await withReadyChat(
        tester,
        (vm, prefs) async {
          await prefs.setAutoRelayFallback(false);
          await prefs.setRelayUrl(lan);
          await prefs.addRelayHistory(custom, label: customLabel);
          await prefs.addRelayHistory(nets, label: 'NET-HTTPS');
          final control = find.byKey(const Key('chat-current-relay'));
          Finder relayText(String label) =>
              find.descendant(of: control, matching: find.text(label));
          bool relayTextIsTruncated(String label) => tester
              .renderObject<RenderParagraph>(
                find.descendant(
                  of: relayText(label),
                  matching: find.byType(RichText),
                ),
              )
              .didExceedMaxLines;
          final info = muiTooltip(l10n.sessionInfoTitle);
          final history = muiTooltip(l10n.historyTruncatedTitle);
          for (final (width, current, short, full, next, nextLabel, nextShort)
              in [
                (220.0, lan, 'LAN', 'LAN', nets, 'NET', 'NET'),
                (280.0, nets, 'NET', 'NET', netV6, 'NETV6', 'N6'),
                (375.0, netV6, 'N6', 'NETV6', tunnel, 'TUNNEL', 'T'),
                (375.0, tunnel, 'T', 'TUNNEL', custom, customLabel, customLabel),
              ]) {
            // Tall surface so the whole shrinkWrap picker (incl. the last
            // row) is inside the viewport and built by the lazy ListView.
            await tester.binding.setSurfaceSize(Size(width, 1400));
            vm.present(
              ChatReady(
                messages: const [],
                isWorking: width == 220,
                isOffline: width == 280,
                historyTruncated: true,
              ),
            );
            await tester.pumpAndSettle();
            final status = find.text(
              width == 220
                  ? l10n.statusWorking
                  : width == 280
                  ? l10n.statusReconnecting
                  : l10n.statusOfflinePill,
            );
            final display = relayText(short);
            final announcement = '${l10n.sectionRelay}: $full · $current';
            expect(display.hitTestable(), findsOneWidget);
            expect(muiTooltip(announcement), findsOneWidget);
            expect(find.bySemanticsLabel(announcement), findsOneWidget);
            expect(find.bySemanticsLabel(short), findsNothing);
            expect(status, findsOneWidget);
            expect(find.ancestor(of: status, matching: control), findsNothing);
            expect(tester.getCenter(status).dy, tester.getCenter(display).dy);
            expect(find.text('L/N'), findsNothing);
            expect(find.byKey(const Key('composer-shortcuts')), findsNothing);
            expect(find.byKey(const Key('composer-relay')), findsNothing);
            expect(find.text(l10n.chooseModel), findsNothing);
            expect(find.text(model), findsOneWidget);
            expect(tester.getSize(find.text(model)).width, greaterThan(0));
            expect(info.hitTestable(), findsOneWidget);
            expect(history.hitTestable(), findsOneWidget);
            if (width == 220) {
              for (final (button, title) in [
                (info, l10n.sessionInfoTitle),
                (history, l10n.historyTruncatedTitle),
              ]) {
                await tester.tap(button);
                await tester.pumpAndSettle();
                expect(find.widgetWithText(AlertDialog, title), findsOneWidget);
                tester.state<NavigatorState>(find.byType(Navigator)).pop();
                await tester.pumpAndSettle();
              }
            }
            await tester.tap(display);
            await tester.pumpAndSettle();
            expect(prefs.relayUrl, current);
            expect(find.text(l10n.relaySwitchTitle), findsOneWidget);
            for (final label in ['LAN', 'NET', 'NETV6', 'TUNNEL', customLabel]) {
              expect(find.widgetWithText(ListTile, label), findsOneWidget);
            }
            expect(
              find.descendant(
                of: find.widgetWithText(
                  ListTile,
                  full,
                ),
                matching: find.byIcon(Icons.check_circle),
              ),
              findsOneWidget,
            );
            final entry = find.widgetWithText(ListTile, nextLabel);
            await tester.ensureVisible(entry);
            await tester.pumpAndSettle();
            expect(entry.hitTestable(), findsOneWidget);
            await tester.tap(entry);
            await tester.pumpAndSettle();
            expect(prefs.relayUrl, next);
            expect(find.text(l10n.relaySwitchTitle), findsNothing);
            expect(display, findsNothing);
            expect(relayText(nextShort), findsOneWidget);
            if (nextShort == 'N6') {
              await tester.binding.setSurfaceSize(const Size(220, 720));
              await tester.pumpAndSettle();
              expect(relayTextIsTruncated('N6'), isFalse);
            }
            expect(tester.takeException(), isNull);
          }
          await tester.binding.setSurfaceSize(const Size(220, 720));
          await tester.pumpAndSettle();
          final customText = relayText(customLabel);
          expect(customText.hitTestable(), findsOneWidget);
          expect(relayTextIsTruncated(customLabel), isTrue);
          expect(
            find.bySemanticsLabel(
              '${l10n.sectionRelay}: $customLabel · $custom',
            ),
            findsOneWidget,
          );
          // A Preferences-only change (also used by fallback) updates the label
          // even though ChatReady has not emitted a new value.
          final chatState = vm.state;
          await prefs.setRelayUrl(lan);
          await tester.pumpAndSettle();
          expect(vm.state, same(chatState));
          expect(customText, findsNothing);
          expect(relayText('LAN'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        locale: locale,
        room: room,
        peer: peer,
      );
    });
  }

  testWidgets('Plan 102: Home keeps its original relay picker and switch', (
    tester,
  ) async {
    // Ahem measures each Home subtitle glyph as a full em; use the SDK font.
    await tester.runAsync(() async {
      final root = Platform.environment['FLUTTER_ROOT']!;
      final font = File(
        '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      ).readAsBytesSync();
      final loader = FontLoader(kMonoFamily);
      loader.addFont(Future.value(font.buffer.asByteData()));
      await loader.load();
    });
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    FlutterSecureStorage.setMockInitialValues({});
    const lan = 'http://192.168.31.11:3000';
    const net = kDefaultRelayUrl;
    final prefs = Preferences();
    final storage = _FakeStorage();
    final conn = ConnectionManager(
      factory: (_, _) async => _FakeChannel(),
      storage: storage,
    );
    final unread = UnreadStore(LocalBoxes());
    final layout = ShellLayout();
    final updates = _HiddenUpdateBanner();
    final home = HomeViewModel(storage, prefs, conn, unread);
    try {
      await prefs.setAutoRelayFallback(false);
      await prefs.setRelayUrl(lan);
      await prefs.addRelayHistory(
        'https://fixture.invalid',
        label: 'Backup fixture',
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: home),
              ChangeNotifierProvider<Preferences>.value(value: prefs),
              ChangeNotifierProvider.value(value: layout),
              ChangeNotifierProvider<UpdateBannerViewModel>.value(
                value: updates,
              ),
            ],
            child: const HomePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Relay'));
      await tester.pumpAndSettle();
      expect(prefs.relayUrl, lan);
      // One shorthand per line — the preset label, never a live-path W.
      expect(find.text('LAN ▾'), findsOneWidget);
      expect(find.text('W'), findsNothing);
      final title = find.text('Switch relay');
      expect(title, findsOneWidget);
      for (final label in ['LAN', 'NET', 'NETV6', 'TUNNEL', 'Backup fixture']) {
        expect(find.widgetWithText(ListTile, label), findsOneWidget);
      }
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'LAN'),
          matching: find.byIcon(Icons.check_circle),
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(ListTile, 'NET'));
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(prefs.relayUrl, net);
      expect(find.text('NET ▾'), findsOneWidget);
      expect(find.text('Relay updated'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      home.dispose();
      updates.dispose();
      layout.dispose();
      unread.dispose();
      conn.dispose();
      storage.dispose();
      prefs.dispose();
    }
  });

  testWidgets('Plan 112: old x7 never becomes an alert', (tester) async {
    await withReadyChat(tester, (vm, _) async {
      const old = UserMsg(id: 'old', text: 'Earlier question');
      const next = UserMsg(id: 'new', text: 'New question');
      final oldFailures = List.generate(
        7,
        (i) => AssistantMsg(
          id: 'error-legacy-$i',
          text: '',
          failure: MessageFailure.providerError,
          failureCode: MessageFailureCode.providerError,
        ),
      );
      final history = <ChatMessage>[old, ...oldFailures];
      final batch = find.text('×7');
      final failures = find.byWidgetPredicate(
        (widget) => widget is AssistantBubble && widget.message.failure != null,
      );
      vm.present(ChatReady(messages: history, isWorking: true));
      await tester.pump();
      expect(batch, findsNothing, reason: 'working alone proves no ownership');

      for (final unproven in [
        next.copyWith(status: UserMsgStatus.pending),
        next.copyWith(status: UserMsgStatus.unconfirmed),
        next.copyWith(status: UserMsgStatus.notSent),
        next.copyWith(steering: true),
      ]) {
        vm.present(
          ChatReady(
            messages: [...history, unproven],
            streaming: const StreamingMessage(inReplyTo: 'new'),
            isWorking: true,
          ),
        );
        await tester.pump();
        expect(
          batch,
          findsNothing,
          reason: 'optimistic or steering events do not prove ownership',
        );
      }

      final newer = [...history, next];
      vm.present(
        ChatReady(
          messages: newer,
          streaming: const StreamingMessage(inReplyTo: 'new'),
          isWorking: true,
        ),
      );
      await tester.pump(const Duration(seconds: 45));
      expect(find.text('working…'), findsOneWidget);
      expect(find.byType(StreamingBubble), findsNothing);
      expect(failures, findsNothing);
      expect(batch, findsNothing);

      // Output for the same prompt proves the turn even before its echo.
      vm.present(
        ChatReady(
          messages: [
            ...history,
            next.copyWith(status: UserMsgStatus.pending),
          ],
          streaming: const StreamingMessage(
            inReplyTo: 'new',
            buffer: 'Live text',
          ),
          isWorking: true,
        ),
      );
      await tester.pump();
      expect(find.byType(StreamingBubble), findsOneWidget);
      expect(failures, findsNothing);

      const reply = AssistantMsg(id: 'saved-reply', text: 'Finished reply');
      final completed = [...newer, reply];
      vm.present(ChatReady(messages: completed));
      await tester.pump();
      expect(find.byKey(const ValueKey('saved-reply')), findsOneWidget);
      expect(failures, findsNothing);
      expect(batch, findsNothing);
      expect((vm.state as ChatReady).messages, same(completed));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Plan 112: old x7 replay is not a current alert', (tester) async {
    await withReadyChat(tester, (vm, _) async {
      final sentAt = DateTime.utc(2026, 1, 2);
      final prior = List.generate(
        7,
        (i) => AssistantMsg(
          id: 'replayed-$i',
          text: '',
          failure: MessageFailure.providerError,
          ts: sentAt.subtract(Duration(minutes: i + 1)),
        ),
      );
      for (final local in [false, true]) {
        final prompt = UserMsg(
          id: 'replayed-prompt',
          text: 'Replayed prompt',
          ts: sentAt,
          localOrigin: local,
        );
        // Vary the row sequence across scenarios so the fake VM emits;
        // UserMsg equality intentionally excludes the origin and timestamp.
        final history = <ChatMessage>[
          prompt,
          if (local) const AssistantMsg(id: 'finished', text: 'Saved reply'),
          ...prior,
        ];
        vm.present(ChatReady(messages: history));
        await tester.pump();
        expect(find.text('×7'), findsNothing);
        expect((vm.state as ChatReady).messages, same(history));
      }
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Plan 104: late older notices do not attach to the new turn', (
    tester,
  ) async {
    await withReadyChat(tester, (vm, _) async {
      const old = UserMsg(id: 'old', text: 'Earlier question');
      const next = UserMsg(id: 'new', text: 'New question');
      const fragment = AssistantMsg(id: 'partial_error_new', text: 'Partial');
      const olderGeneric = AssistantMsg(
        id: 'old-late',
        text: '',
        failure: MessageFailure.providerError,
        failureCode: MessageFailureCode.providerError,
        retryUserId: 'old',
      );
      const olderDetailed = AssistantMsg(
        id: 'old-detail-late',
        text: '',
        failure: MessageFailure.providerError,
        failureCode: MessageFailureCode.providerError,
        failureDetail: '422 invalid_request_error',
        retryUserId: 'old',
      );
      const current = AssistantMsg(
        id: 'current-failure',
        text: '',
        failure: MessageFailure.providerError,
        failureCode: MessageFailureCode.providerError,
        retryUserId: 'new',
      );
      const messages = [
        old,
        next,
        fragment,
        olderDetailed,
        olderGeneric,
        current,
      ];
      vm.present(
        const ChatReady(
          messages: messages,
          currentProviderFailureId: 'current-failure',
          isWorking: true,
        ),
      );
      await tester.pump();
      Finder row(String id) => find.byWidgetPredicate(
        (widget) => widget is KeyedSubtree && widget.key == ValueKey(id),
      );
      expect(find.text('working…'), findsOneWidget);
      expect(row(fragment.id), findsOneWidget);
      expect(row(current.id), findsOneWidget);
      expect(find.text('×2'), findsNothing);
      expect(row(olderGeneric.id), findsNothing);
      expect(
        tester.getBottomLeft(row(olderDetailed.id)).dy,
        lessThan(tester.getTopLeft(row(next.id)).dy),
      );
      expect(
        tester.getTopLeft(row(current.id)).dy,
        greaterThan(tester.getBottomLeft(row(fragment.id)).dy),
      );
      await tester.tap(find.text(olderDetailed.failureDetail!));
      await tester.pumpAndSettle();
      expect(find.text('provider_error'), findsOneWidget);
      expect((vm.state as ChatReady).messages, same(messages));

      const detail = '429 rate_limit_error';
      const currentDetailed = AssistantMsg(
        id: 'current-detailed',
        text: '',
        failure: MessageFailure.providerError,
        failureCode: MessageFailureCode.providerError,
        failureDetail: detail,
        retryUserId: 'new',
      );
      vm.present(
        const ChatReady(
          messages: [old, next, fragment, currentDetailed],
          currentProviderFailureId: 'current-detailed',
          isWorking: true,
        ),
      );
      await tester.pump();
      expect(find.text('working…'), findsOneWidget);
      expect(row(fragment.id), findsOneWidget);
      final summary = find.text('❗ $detail');
      expect(summary, findsOneWidget);
      await tester.tap(summary);
      await tester.pumpAndSettle();
      expect(find.text(detail), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Plan 112: replay and unknown owners never create an alert', (
    tester,
  ) async {
    await withReadyChat(tester, (vm, _) async {
      const prompt = UserMsg(id: 'active', text: 'Active question');
      const following = UserMsg(id: 'following', text: 'Other question');
      const current = AssistantMsg(
        id: 'current',
        text: '',
        failure: MessageFailure.providerError,
        retryUserId: 'active',
      );
      const missing = AssistantMsg(
        id: 'missing-owner',
        text: '',
        failure: MessageFailure.providerError,
        retryUserId: 'not-in-loaded-window',
      );
      const lateUnlinked = AssistantMsg(
        id: 'late-unlinked',
        text: '',
        failure: MessageFailure.providerError,
      );
      vm.present(
        const ChatReady(
          messages: [prompt, current, missing, following, lateUnlinked],
          streaming: StreamingMessage(inReplyTo: 'active'),
          isWorking: true,
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('missing-owner')), findsNothing);
      expect(find.byKey(const ValueKey('late-unlinked')), findsNothing);
      expect(find.byType(AssistantBubble), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  for (final dark in [false, true]) {
    final locale = Locale(dark ? 'zh' : 'en');
    testWidgets(
      'Plan 112: one live provider failure retains its safety details (${locale.languageCode})',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(375, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await withReadyChat(
          tester,
          (vm, _) async {
            const detail =
                '422 invalid_request_error — session-id has been removed; use x-session-id';
            final failures = [
              for (var i = 1; i <= 5; i++)
                AssistantMsg(
                  id: 'failure-$i',
                  text: 'Hidden diagnostic $i',
                  ts: DateTime(2026, 1, 1, 9, i),
                  failure: MessageFailure.providerError,
                  failureCode: MessageFailureCode.providerError,
                  failureDetail: detail,
                ),
            ];
            final bubble = find.byType(AssistantBubble);
            vm.present(ChatReady(messages: failures));
            await tester.pump();
            expect(bubble, findsNothing);

            vm.present(
              ChatReady(
                messages: [...failures, failures.last],
                currentProviderFailureId: failures.last.id,
              ),
            );
            await tester.pump();
            final summary = find.text('❗ $detail');
            final colors = dark ? AppColors.dark : AppColors.light;
            expect(bubble, findsOneWidget);
            expect(summary, findsOneWidget);
            expect(tester.widget<Text>(summary).style?.color, colors.error);
            expect(tester.widget<Text>(summary).maxLines, 1);
            expect(
              tester.widget<Text>(summary).overflow,
              TextOverflow.ellipsis,
            );
            expect(find.text('provider_error'), findsNothing);
            expect(find.text(detail), findsNothing);
            expect(find.byIcon(Icons.expand_more), findsOneWidget);
            final l10n = AppLocalizations.of(tester.element(bubble))!;
            expect(find.text('❗ ${l10n.providerGenericFailure}'), findsNothing);
            expect(
              find.bySemanticsLabel(
                RegExp(RegExp.escape(l10n.providerGenericFailure)),
              ),
              findsOneWidget,
            );
            expect(find.bySemanticsLabel(RegExp('×5')), findsNothing);
            expect(
              find.bySemanticsLabel(
                RegExp('provider_error|invalid_request_error'),
              ),
              findsNothing,
            );
            expect(find.text('×5'), findsNothing);
            await tester.tap(summary);
            await tester.pumpAndSettle();
            expect(
              find.text('❗ ${l10n.providerGenericFailure}'),
              findsOneWidget,
            );
            expect(find.text('provider_error'), findsOneWidget);
            expect(find.text(detail), findsOneWidget);
            await tester.tap(find.byIcon(Icons.expand_less));
            await tester.pumpAndSettle();
            expect(summary, findsOneWidget);
            expect(find.text(detail), findsNothing);
            expect(find.textContaining('Hidden diagnostic'), findsNothing);
            expect(
              tester.widget<AssistantBubble>(bubble).message,
              same(failures.last),
            );
            expect(find.text('09:05'), findsOneWidget);
            expect(find.text('09:01'), findsNothing);
            expect(tester.takeException(), isNull);

            vm.present(
              ChatReady(
                messages: failures,
                streaming: const StreamingMessage(
                  inReplyTo: 'next',
                  buffer: 'Live reply',
                ),
                isWorking: true,
              ),
            );
            await tester.pump();
            expect(find.byType(StreamingBubble), findsOneWidget);
            expect(bubble, findsNothing);
            expect((vm.state as ChatReady).messages, orderedEquals(failures));
            expect(tester.takeException(), isNull);
          },
          dark: dark,
          locale: locale,
        );
      },
    );
  }

  testWidgets('compact non-provider failure notices group only equal codes', (
    tester,
  ) async {
    await withReadyChat(tester, (vm, _) async {
      Future<void> check(MessageFailureCode? code) async {
        vm.present(
          ChatReady(
            messages: [
              for (var i = 0; i < 4; i++)
                AssistantMsg(
                  id: 'error-$i',
                  text: '',
                  failure: MessageFailure.chatError,
                  failureCode: i < 2 ? MessageFailureCode.internalError : code,
                ),
            ],
          ),
        );
        await tester.pump();
        final bubbles = tester.widgetList<AssistantBubble>(
          find.byType(AssistantBubble),
        );
        expect(
          bubbles.map((b) => b.message.id),
          unorderedEquals(['error-1', 'error-3']),
        );
        expect(find.text('×2'), findsNWidgets(2));
        expect(find.text('×4'), findsNothing);
        expect(find.text('Pi'), findsOneWidget);
      }

      await check(MessageFailureCode.timeout);
      await check(null);
    });
  });

  testWidgets(
    'compact failure notices: intervening rows break runs and keep turn metadata',
    (tester) async {
      await withReadyChat(tester, (vm, prefs) async {
        const user = UserMsg(id: 'user', text: 'User separator');
        const tool = ToolEvent(
          id: 'tool',
          toolCallId: 'call',
          tool: 'bash',
          args: {'command': 'pwd'},
        );
        const compaction = CompactionMsg(id: 'compaction', summary: 'Summary');
        const reply = AssistantMsg(id: 'reply', text: 'Ordinary reply');
        Finder bubble(String id) => find.byWidgetPredicate(
          (w) => w is AssistantBubble && w.message.id == id,
        );
        Future<void> check(
          ChatMessage separator, {
          required bool newTurn,
        }) async {
          vm.present(
            ChatReady(
              messages: [
                for (var i = 0; i < 5; i++)
                  if (i == 2)
                    separator
                  else
                    AssistantMsg(
                      id: 'error-$i',
                      text: '',
                      failure: MessageFailure.chatError,
                      failureCode: MessageFailureCode.internalError,
                    ),
              ],
            ),
          );
          await tester.pump();
          expect(find.text('×2'), findsNWidgets(2));
          expect(find.textContaining('internal_error'), findsNWidgets(2));
          expect(find.text('×4'), findsNothing);
          expect(
            tester.widget<AssistantBubble>(bubble('error-1')).showMeta,
            isTrue,
          );
          expect(
            tester.widget<AssistantBubble>(bubble('error-4')).showMeta,
            newTurn,
          );
          expect(tester.takeException(), isNull);
        }

        await check(user, newTurn: true);
        final userRow = find.byType(UserBubble);
        expect(userRow, findsOneWidget);
        expect(
          tester.getTopLeft(userRow).dy -
              tester.getBottomLeft(bubble('error-1')).dy,
          12,
        );
        expect(
          tester.getTopLeft(bubble('error-4')).dy -
              tester.getBottomLeft(userRow).dy,
          inInclusiveRange(4, 6),
        );
        await check(tool, newTurn: true);
        expect(find.byType(ToolRequestCard), findsOneWidget);
        await prefs.setHideToolCalls(true);
        await check(tool, newTurn: false);
        expect(find.byType(ToolRequestCard), findsNothing);
        await check(compaction, newTurn: true);
        expect(find.byType(CompactionBubble), findsOneWidget);
        await check(reply, newTurn: false);
        expect(
          tester.widget<AssistantBubble>(bubble('reply')).showMeta,
          isFalse,
        );
      });
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'whole-turn working UI and neutral fragments (${dark ? 'dark' : 'light'})',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(375, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final colors = dark ? AppColors.dark : AppColors.light;
        await withReadyChat(tester, (vm, _) async {
          final stream = find.byType(StreamingBubble);
          final workingLabel = find.text('working…');
          final markdown = find.byType(AgentMarkdown);
          Finder statusFrame(Color color) => find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                ((widget.decoration as BoxDecoration).border ==
                        Border.all(color: color) ||
                    (widget.decoration as BoxDecoration).color ==
                        color.withValues(alpha: 0.08)),
          );
          final workingFrame = find.descendant(
            of: stream,
            matching: statusFrame(colors.working),
          );
          final progressMark = find.descendant(
            of: stream,
            matching: find.byIcon(LucideIcons.ellipsis),
          );
          final offlineLabel = find.text('reconnecting…');
          void expectNoCompletion() {
            expect(find.byIcon(LucideIcons.check), findsNothing);
            expect(find.text('DONE'), findsNothing);
            expect(statusFrame(colors.success), findsNothing);
            expect(tester.takeException(), isNull);
          }

          void expectNoWorkingFrame() {
            expect(workingFrame, findsNothing);
            expect(progressMark, findsNothing);
          }

          vm.present(const ChatReady(messages: []));
          await tester.pump();
          expect(find.text('Nothing here'), findsOneWidget);
          const history = UserMsg(id: 'u1', text: 'original prompt');
          vm.present(const ChatReady(messages: [history]));
          await tester.pump();
          double historyBottomInset() =>
              tester.getRect(find.byType(ListView)).bottom -
              tester.getRect(find.byKey(const ValueKey('u1'))).bottom;
          final idleInset = historyBottomInset();

          vm.present(const ChatReady(messages: [], isWorking: true));
          await tester.pump();
          expect(workingLabel, findsOneWidget);
          expect(find.bySemanticsLabel('working…'), findsOneWidget);
          expect(
            tester.widget<Text>(workingLabel).style?.color,
            colors.working,
          );
          expect(stream, findsNothing);
          expect(markdown, findsNothing);
          expect(find.text('Nothing here'), findsNothing);
          expectNoCompletion();

          vm.present(
            const ChatReady(
              messages: [history],
              streaming: StreamingMessage(inReplyTo: 'u1'),
              isWorking: true,
            ),
          );
          await tester.pump();
          expect(stream, findsNothing);
          expect(historyBottomInset(), idleInset);

          const thought = 'original thinking\nwith a second line';
          vm.present(
            const ChatReady(
              messages: [history],
              streaming: StreamingMessage(inReplyTo: 'u1', thinking: thought),
              isWorking: true,
            ),
          );
          await tester.pump();
          final card = find.byType(ThinkingCard);
          expect(tester.widget<ThinkingCard>(card).text, thought);
          expect(tester.widget<ThinkingCard>(card).live, isTrue);
          expect(markdown, findsNothing);
          expectNoWorkingFrame();

          const live = StreamingMessage(
            inReplyTo: 'u1',
            buffer: '**first tokens**',
            thinking: thought,
          );
          vm.present(
            const ChatReady(messages: [], streaming: live, isWorking: true),
          );
          await tester.pump();
          expectNoWorkingFrame();
          expect(workingLabel, findsOneWidget);
          expect(tester.widget<ThinkingCard>(card).text, thought);
          expect(tester.widget<AgentMarkdown>(markdown).data, live.buffer);
          expectNoCompletion();

          // Stopping the turn, even with a nonempty saved fragment, is not success.
          const saved = AssistantMsg(id: 'a1', text: 'finalized before tool');
          vm.present(const ChatReady(messages: [saved]));
          await tester.pump();
          expect(workingLabel, findsNothing);
          expect(stream, findsNothing);
          // LOCAL(20261215): copy/cut/select-all/paste now come from the
          // native text-selection toolbar, so finalized replies are wrapped
          // in a SelectionArea again.
          expect(tester.widget<AgentMarkdown>(markdown).selectable, isTrue);
          expectNoCompletion();

          vm.present(
            const ChatReady(
              messages: [saved],
              streaming: live,
              isWorking: true,
            ),
          );
          await tester.pump();
          expectNoWorkingFrame();
          // A retained fragment without a working signal is neutral, not blue or green.
          vm.present(
            const ChatReady(
              messages: [saved],
              streaming: live,
              isOffline: true,
            ),
          );
          await tester.pump();
          expect(workingFrame, findsNothing);
          expect(progressMark, findsNothing);
          expect(workingLabel, findsNothing);
          expect(markdown, findsNWidgets(2));
          expect(
            tester.widget<Text>(offlineLabel).style?.color,
            colors.warning,
          );
          expectNoCompletion();
        }, dark: dark);
      },
    );
  }
}
