// Plan/113 W4 — on-device chat benchmark harness (profile mode only).
//
// This is a standalone Flutter entrypoint (its own `main()`), built with:
//
//   W4_APP_ID=work.jacobmoura.remotepi.plan113profile \
//     flutter build apk --profile --target=lib/perf/w4_bench.dart
//
// It drives a real ChatPage against a fake local channel and prints one JSON
// line per run to logcat with the `[w4]` tag. Numbers are ABSOLUTE — there is
// no pre-W4 comparison build, per plan/113 acceptance.
//
// Metric 1 (history regroup count) has no hook in the current codebase, so it
// is not measured here and the plan records it as "não medido".

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/data/images/image_picker_service.dart';
import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/voice/speech_service.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/attachment/viewmodels/attachment_viewmodel.dart';
import 'package:app/ui/chat/chat_page.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:app/ui/chat/voice/viewmodels/voice_input_viewmodel.dart';
import 'package:app/routing/adaptive.dart';
import 'package:flutter/scheduler.dart';
import 'package:hive/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// Bench matrix: history depth x streaming shape, 5 rounds each.
const List<int> _kDepths = <int>[100, 1000];
const List<String> _kShapes = <String>['stream', 'snapshot', 'churn'];
const int _kRounds = 5;
const int _kReadyTimeoutMs = 25000;

final String _kEpk = base64Encode(List<int>.generate(32, (i) => (i * 7 + 11) & 0xff));
final PeerRecord _kPeer = PeerRecord(
  remoteEpk: _kEpk,
  sessionName: 'W4 bench peer',
  relayUrl: 'wss://bench.invalid/ws',
  pairedAt: DateTime.now().toUtc().toIso8601String(),
  roomId: 'main',
);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _BenchApp());
}

void _log(Map<String, Object?> payload) {
  // logcat: adb logcat -s flutter:* | grep '\[w4\]'
  // ignore: avoid_print
  print('[w4] ${jsonEncode(payload)}');
}

class _BenchApp extends StatefulWidget {
  const _BenchApp();

  @override
  State<_BenchApp> createState() => _BenchAppState();
}

class _BenchAppState extends State<_BenchApp> {
  final ValueNotifier<Widget?> _host = ValueNotifier<Widget?>(null);
  final _Hub hub = _Hub();
  final List<FrameTiming> _frames = <FrameTiming>[];
  bool _collectFrames = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    WidgetsBinding.instance.addPostFrameCallback((_) => _runAll());
  }

  void _onTimings(List<FrameTiming> timings) {
    if (_collectFrames) _frames.addAll(timings);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _host.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ValueListenableBuilder<Widget?>(
        valueListenable: _host,
        builder: (_, Widget? child, _) => child ?? const SizedBox.shrink(),
      ),
    );
  }

  Future<void> _runAll() async {
    if (_started) return;
    _started = true;
    _log(<String, Object?>{
      'event': 'environment',
      'refreshHz': _refreshHz(),
      'tempC': _tempC(),
      'depths': _kDepths,
      'shapes': _kShapes,
      'rounds': _kRounds,
    });
    try {
      await LocalBoxes.init();
    } catch (e) {
      _log(<String, Object?>{'event': 'fatal', 'where': 'LocalBoxes.init', 'error': '$e'});
      return;
    }
    final Preferences prefs = Preferences();
    await prefs.setSelectedPeerEpk(_kEpk);

    int idx = 0;
    for (final int depth in _kDepths) {
      for (final String shape in _kShapes) {
        for (int round = 1; round <= _kRounds; round++) {
          idx++;
          final String roomId = 'bench$idx${DateTime.now().microsecondsSinceEpoch % 100000}';
          try {
            await _runOne(
              depth: depth,
              shape: shape,
              round: round,
              roomId: roomId,
              prefs: prefs,
            );
          } catch (e, st) {
            _log(<String, Object?>{
              'event': 'run-error',
              'history': depth,
              'shape': shape,
              'round': round,
              'error': '$e',
              'stack': st.toString().split('\n').take(3).join(' | '),
            });
          }
        }
      }
    }
    _log(<String, Object?>{'event': 'done'});
  }

  Future<void> _runOne({
    required int depth,
    required String shape,
    required int round,
    required String roomId,
    required Preferences prefs,
  }) async {
    final LocalBoxes boxes = LocalBoxes();
    final Box<dynamic> box = await boxes.msgsBox(_kEpk, roomId);

    // Seed history (key = int seq, value = MessageRecord JSON).
    final Stopwatch seed = Stopwatch()..start();
    final Map<int, dynamic> seedBatch = <int, dynamic>{};
    for (int i = 0; i < depth; i++) {
      final bool user = i.isEven;
      seedBatch[i] = MessageRecord(
        id: 'seed-$roomId-$i',
        seq: i,
        role: user ? MsgRole.user : MsgRole.assistant,
        text: 'seed message $i for bench history depth $depth',
        ts: DateTime.fromMillisecondsSinceEpoch(1700000000000 + i * 1000),
      ).toJson();
    }
    await box.putAll(seedBatch);
    seed.stop();

    await prefs.setSelectedRoom(epk: _kEpk, roomId: roomId);

    final _FakeChannel channel = hub.create();
    final ConnectionManager conn = ConnectionManager(
      // Must mint a FRESH channel per connect attempt: returning the same
      // (already closed) instance keeps hub.live empty forever, so the retry
      // rearm can never be observed.
      factory: (_, _) async => hub.create(),
      storage: _FakeStorage(_kPeer),
    );
    conn.adopt(channel, _kPeer);
    final SyncService sync = SyncService(conn, boxes, UnreadStore(boxes));
    final SessionReadRepository read = SessionReadRepository(boxes);
    final ActionsRepository actions = ActionsRepository(conn);

    int readEmissions = 0;
    final StreamSubscription<List<MessageRecord>> readSub = read
        .watchMessages(_kEpk, roomId)
        .listen((_) => readEmissions++);

    final ChatViewModel vm = ChatViewModel(read, sync, conn, prefs, _FakeStorage(_kPeer));
    final VoiceInputViewModel voice = VoiceInputViewModel(_FakeSpeech());
    final AttachmentViewModel attach = AttachmentViewModel(_FakePicker(), actions);
    final SessionSelection sel = SessionSelection();

    _frames.clear();
    _collectFrames = true;
    final Stopwatch mount = Stopwatch()..start();
    _host.value = MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatViewModel>.value(value: vm),
        ChangeNotifierProvider<VoiceInputViewModel>.value(value: voice),
        ChangeNotifierProvider<AttachmentViewModel>.value(value: attach),
        ChangeNotifierProvider<Preferences>.value(value: prefs),
        ChangeNotifierProvider<SessionSelection>.value(value: sel),
      ],
      child: const ChatPage(
        initialTitle: 'W4 bench',
        initialDevice: 'Bench device',
        initialOnline: true,
      ),
    );

    final int readyMs = await _waitCond(
      () {
        final ChatState s = vm.state;
        // ChatReady is emitted with historyReady:true by default (and the ctor
        // seed is `ChatReady(messages: [])`), so historyReady alone is true at
        // 0ms. Require actual history rows to be rendered.
        return s is ChatReady && s.messages.isNotEmpty;
      },
      timeoutMs: _kReadyTimeoutMs,
    );
    final int messagesAtReady =
        vm.state is ChatReady ? (vm.state as ChatReady).messages.length : -1;
    final int emissionsAtReady = readEmissions;
    mount.stop();

    Map<String, int> shapeOut = <String, int>{};
    if (readyMs >= 0) {
      switch (shape) {
        case 'stream':
          shapeOut = await _measureStream(vm, box, roomId);
        case 'snapshot':
          shapeOut = await _measureSnapshot(box, roomId);
        case 'churn':
          shapeOut = await _measureChurn(box, roomId);
      }
    }

    final Map<String, int> send = readyMs >= 0
        ? await _measureSend(vm)
        : const <String, int>{'acceptMs': -1, 'transportMs': -1};
    final Map<String, int> reconnect = readyMs >= 0
        ? await _measureReconnect(vm, box, roomId, channel)
        : const <String, int>{'reconnectHistoryMs': -1};

    _collectFrames = false;
    final List<int> buildUs = _frames.map((f) => f.buildDuration.inMicroseconds).toList();
    final List<int> rasterUs = _frames
        .where((f) => f.rasterDuration != Duration.zero)
        .map((f) => f.rasterDuration.inMicroseconds)
        .toList();

    _host.value = null;
    await _nextFrame();
    await readSub.cancel();
    vm.dispose();
    attach.dispose();
    voice.dispose();
    actions.dispose();
    sync.dispose();
    sel.dispose();
    conn.dispose();
    hub.dropAll();

    _log(<String, Object?>{
      'event': 'run',
      'history': depth,
      'shape': shape,
      'round': round,
      'seedMs': seed.elapsedMilliseconds,
      'readyMs': readyMs,
      'messagesAtReady': messagesAtReady,
      'readEmissions': emissionsAtReady,
      'frameCount': _frames.length,
      'buildP95Ms': _p95Us(buildUs),
      'rasterP95Ms': _p95Us(rasterUs),
      ...shapeOut,
      ...send,
      ...reconnect,
      'tempC': _tempC(),
    });

    await box.clear();
    try {
      await box.close();
    } catch (_) {}
  }

  /// Shape `stream`: push 60 AgentChunk deltas and time push -> first frame
  /// whose ChatReady.streaming.buffer already carries the final marker.
  Future<Map<String, int>> _measureStream(
    ChatViewModel vm,
    Box<dynamic> box,
    String roomId,
  ) async {
    const String replyTo = 'bench-reply';
    final String marker = 'W4STREAM${DateTime.now().microsecondsSinceEpoch}';
    final String before = _streamingBuffer(vm) ?? '';
    for (int i = 0; i < 60; i++) {
      hub.push(AgentChunk(
        inReplyTo: replyTo,
        delta: i == 59 ? marker : 'chunk-$i ',
        room: roomId,
      ));
    }
    final int chunkMs = await _waitCond(
      () {
        final String? buffer = _streamingBuffer(vm);
        return buffer != null && buffer.length > before.length && buffer.contains(marker);
      },
      timeoutMs: 8000,
    );
    final int frameUs = chunkMs < 0
        ? -1
        : await _firstFrameWith(() =>
            (_streamingBuffer(vm) ?? '').contains(marker));
    return <String, int>{'chunkMs': chunkMs, 'firstFrameUs': frameUs};
  }

  /// Shape `snapshot`: apply 5 identical SessionHistory snapshots and time the
  /// first one until its marker lands in the message box.
  Future<Map<String, int>> _measureSnapshot(Box<dynamic> box, String roomId) async {
    final String marker = 'W4SNAP${DateTime.now().microsecondsSinceEpoch}';
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<SessionHistoryEvent> events = <SessionHistoryEvent>[
      UserInputEvt(ts: now, id: 'snap-user', text: 'snapshot probe'),
      AgentMessageEvt(ts: now + 1, inReplyTo: 'snap-user', text: marker),
    ];
    final Stopwatch sw = Stopwatch()..start();
    int firstMs = -1;
    for (int i = 0; i < 5; i++) {
      hub.push(SessionHistory(
        inReplyTo: 'stat$i',
        sessionStartedAt: now,
        events: events,
        eos: true,
      ));
      if (i == 0) {
        firstMs = await _waitCond(() => _boxHas(box, marker), timeoutMs: 8000);
      }
    }
    final int frameUs = firstMs < 0 ? -1 : await _firstFrameWith(() => _boxHas(box, marker));
    return <String, int>{
      'snapshotMs': firstMs,
      'snapshotTotalMs': sw.elapsedMilliseconds,
      'firstFrameUs': frameUs,
    };
  }

  /// Shape `churn`: 20 distinct SessionHistory snapshots (content changes each
  /// time) and total time until the last marker is persisted.
  Future<Map<String, int>> _measureChurn(Box<dynamic> box, String roomId) async {
    final String marker = 'W4CHURN${DateTime.now().microsecondsSinceEpoch}';
    final int now = DateTime.now().millisecondsSinceEpoch;
    final Stopwatch sw = Stopwatch()..start();
    for (int i = 0; i < 20; i++) {
      final String last = i == 19 ? marker : 'churn-$i';
      hub.push(SessionHistory(
        inReplyTo: 'churn$i',
        sessionStartedAt: now,
        events: <SessionHistoryEvent>[
          UserInputEvt(ts: now, id: 'churn-user', text: 'churn probe $i'),
          AgentMessageEvt(ts: now + i + 1, inReplyTo: 'churn-user', text: last),
        ],
        eos: true,
      ));
    }
    final int lastMs = await _waitCond(() => _boxHas(box, marker), timeoutMs: 10000);
    final int frameUs = lastMs < 0 ? -1 : await _firstFrameWith(() => _boxHas(box, marker));
    return <String, int>{
      'churnTotalMs': sw.elapsedMilliseconds,
      'churnLastMs': lastMs,
      'firstFrameUs': frameUs,
    };
  }

  /// Metric 5: sendMessage() -> local accept (message list grows) -> transport
  /// (fake channel receives the UserMessage).
  Future<Map<String, int>> _measureSend(ChatViewModel vm) async {
    final ChatState before = vm.state;
    final int beforeLen = before is ChatReady ? before.messages.length : -1;
    final int sentBefore = hub.sent.length;
    // Both timers start at the tap so each metric is an offset from the same
    // origin; starting the transport timer after accept returns would always
    // read 0 because the fake channel send completes before the UI rebuild.
    final Stopwatch clock = Stopwatch()..start();
    unawaited(vm.sendMessage('w4 send probe'));
    final int acceptMs = await _waitCond(() {
      final ChatState s = vm.state;
      return s is ChatReady && s.messages.length > beforeLen;
    }, timeoutMs: 10000);
    final int acceptAt = clock.elapsedMilliseconds;
    final int transportPoll = await _waitCond(
      () => hub.sent.length > sentBefore,
      timeoutMs: 10000,
    );
    final int transportAt = clock.elapsedMilliseconds;
    return <String, int>{
      'acceptMs': acceptMs < 0 ? -1 : acceptAt,
      'transportMs': transportPoll < 0 ? -1 : transportAt,
    };
  }

  /// Metric 6: drop the channel, force a rearm, push a fresh SessionHistory and
  /// time reconnect -> history visible again. NOTE: the fake channel never acks
  /// a room attach, so this does NOT cover "room live" recovery.
  Future<Map<String, int>> _measureReconnect(
    ChatViewModel vm,
    Box<dynamic> box,
    String roomId,
    _FakeChannel dropped,
  ) async {
    final String marker = 'W4RECON${DateTime.now().microsecondsSinceEpoch}';
    hub.dropAll();
    await _waitCond(() => hub.live.isEmpty, timeoutMs: 5000);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final Stopwatch sw = Stopwatch()..start();
    unawaited(vm.reconnect());
    final int rearmedMs = await _waitCond(() => hub.live.isNotEmpty, timeoutMs: 30000);
    if (rearmedMs < 0) return <String, int>{'reconnectHistoryMs': -1};
    final int now = DateTime.now().millisecondsSinceEpoch;
    hub.push(SessionHistory(
      inReplyTo: 'recon',
      sessionStartedAt: now,
      events: <SessionHistoryEvent>[
        AgentMessageEvt(ts: now, inReplyTo: 'recon', text: marker),
      ],
      eos: true,
    ));
    final int historyMs = await _waitCond(() => _boxHas(box, marker), timeoutMs: 15000);
    return <String, int>{
      'reconnectRearmMs': rearmedMs,
      'reconnectHistoryMs': historyMs < 0 ? -1 : sw.elapsedMilliseconds,
    };
  }

  String? _streamingBuffer(ChatViewModel vm) {
    final ChatState s = vm.state;
    return s is ChatReady ? s.streaming?.buffer : null;
  }

  bool _boxHas(Box<dynamic> box, String marker) {
    for (final dynamic value in box.values) {
      if (value is Map && '${value['text']}'.contains(marker)) return true;
    }
    return false;
  }

  /// Timeout-guarded polling on observable state. Returns ms elapsed or -1.
  Future<int> _waitCond(bool Function() cond, {required int timeoutMs}) async {
    final Stopwatch sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < timeoutMs) {
      if (cond()) return sw.elapsedMilliseconds;
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
    return -1;
  }

  /// Await the next real frame, then re-check [predicate] (one-frame slack).
  Future<int> _firstFrameWith(bool Function() predicate) async {
    final Stopwatch sw = Stopwatch()..start();
    for (int i = 0; i < 400; i++) {
      await _nextFrame();
      if (predicate()) return sw.elapsedMicroseconds;
      if (sw.elapsedMilliseconds > 8000) break;
    }
    return -1;
  }

  Future<void> _nextFrame() {
    final Completer<void> done = Completer<void>();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!done.isCompleted) done.complete();
    });
    SchedulerBinding.instance.scheduleFrame();
    return done.future.timeout(const Duration(seconds: 1), onTimeout: () {});
  }

  int _p95Us(List<int> valuesUs) {
    if (valuesUs.isEmpty) return -1;
    final List<int> sorted = List<int>.of(valuesUs)..sort();
    final int idx = math.min(sorted.length - 1, ((sorted.length - 1) * 0.95).round());
    return (sorted[idx] / 1000).round();
  }

  double _refreshHz() {
    try {
      return WidgetsBinding.instance.platformDispatcher.views.first.display.refreshRate;
    } catch (_) {
      return -1;
    }
  }

  double _tempC() {
    for (int i = 0; i < 10; i++) {
      for (final String name in <String>['thermal_zone$i', 'thermal_zone${i}_temp']) {
        final File f = File('/sys/class/thermal/$name/temp');
        if (!f.existsSync()) continue;
        final int? raw = int.tryParse(f.readAsStringSync().trim());
        if (raw == null || raw <= 0) continue;
        return raw > 1000 ? raw / 1000 : raw.toDouble();
      }
    }
    return -1;
  }
}

/// Holds the fake channels currently "connected" for this run.
class _Hub {
  final List<_FakeChannel> live = <_FakeChannel>[];
  final List<UserMessage> sent = <UserMessage>[];

  _FakeChannel create() {
    final _FakeChannel ch = _FakeChannel(this);
    live.add(ch);
    return ch;
  }

  void push(ServerMessage msg) {
    for (final _FakeChannel ch in List<_FakeChannel>.of(live)) {
      ch.emit(msg);
    }
  }

  void dropAll() {
    for (final _FakeChannel ch in List<_FakeChannel>.of(live)) {
      ch.closeNow();
    }
    live.clear();
  }

  void forget(_FakeChannel ch) => live.remove(ch);
}

class _FakeChannel implements IChannel {
  _FakeChannel(this._hub);

  final _Hub _hub;
  final StreamController<ServerMessage> _ctrl = StreamController<ServerMessage>.broadcast();
  bool _closed = false;

  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;

  @override
  Stream<BackgroundMessage> get backgroundMessages => const Stream<BackgroundMessage>.empty();

  @override
  Future<void> send(ClientMessage msg) async {
    if (msg is UserMessage) _hub.sent.add(msg);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _ctrl.close();
    _hub.forget(this);
  }

  void emit(ServerMessage msg) {
    if (!_ctrl.isClosed) _ctrl.add(msg);
  }

  void closeNow() {
    if (_closed) return;
    _closed = true;
    _ctrl.close();
  }
}

class _FakeStorage extends PairingStorage {
  _FakeStorage(this.peer);

  final PeerRecord? peer;

  @override
  Future<List<PeerRecord>> listPeers() async => const <PeerRecord>[];

  @override
  Future<PeerRecord?> loadPeer(String epk) async => epk == peer?.remoteEpk ? peer : null;
}

class _FakeSpeech implements SpeechService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePicker implements IImagePickerService {
  PickedImage? next;

  @override
  Future<PickedImage?> pickFromCamera() async => next;

  @override
  Future<PickedImage?> pickFromGallery() async => next;
}
