import 'dart:async';

import 'package:app/data/preferences/task_dismissal_store.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/widgets/task_progress_panel.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

TaskProgressRun _run(
  TaskProgressStatus status, {
  String? id,
  List<TaskProgressStage> stages = const [],
}) => (id: id ?? status.name, status: status, stages: stages);

Finder _row(String id) => find.byKey(ValueKey(id));
final _previewAction = find.byKey(const ValueKey('test-preview'));

Future<void> _expandActive(WidgetTester tester, [int count = 1]) async {
  await tester.tap(find.text('Background tasks · $count in progress'));
  await tester.pump();
}

/// Map-backed secure-storage fake matching the established
/// test/pairing/storage_test.dart shape, plus fault injection.
class _FakeSecureStorage implements FlutterSecureStorage {
  _FakeSecureStorage({this.readError = false, this.readGate});

  final Future<void>? readGate;
  final Map<String, String> values = {};
  final bool readError;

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
    final gate = readGate;
    if (gate != null) await gate;
    if (readError) throw StateError('read failure');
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

Future<TaskDismissalStore> _readyStore({_FakeSecureStorage? fake}) async {
  final store = TaskDismissalStore(store: fake ?? _FakeSecureStorage());
  await store.load();
  return store;
}

Widget _host(
  List<TaskProgressRun> runs, {
  (String, String)? roomKey = ('peer', 'room'),
  TaskDismissalStore? store,
  TextDirection direction = TextDirection.ltr,
  bool disconnected = false,
  bool reduced = false,
  bool ticker = true,
  int clearUndoSeconds = 5,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  bool exposePreview = false,
}) => MaterialApp(
  locale: locale,
  theme: brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduced,
          textScaler: TextScaler.linear(1.6),
        ),
        child: TickerMode(
          enabled: ticker,
          child: SizedBox(
            width: 280,
            child: Directionality(
              textDirection: direction,
              child: TaskProgressPanel(
                roomKey: roomKey,
                runs: runs,
                disconnected: disconnected,
                store: store,
                clearUndoSeconds: clearUndoSeconds,
                layoutBuilder: !exposePreview
                    ? null
                    : (context, panel, preview) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          panel,
                          if (preview != null)
                            TextButton(
                              key: const ValueKey('test-preview'),
                              onPressed: preview.onPressed,
                              child: Text('${preview.count}'),
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'collapsed running uses only one moving glyph and stable semantics',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _host([
          _run(
            TaskProgressStatus.running,
            stages: [
              (id: 's1', status: TaskProgressStatus.complete, number: 1),
              (id: 's2', status: TaskProgressStatus.running, number: 2),
            ],
          ),
        ]),
      );
      await _expandActive(tester);
      expect(find.text('Background task'), findsOneWidget);
      expect(find.text('⠦'), findsOneWidget);
      expect(find.text('Running'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Running')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('[⠦⠧]')), findsNothing);
      expect(find.text('●'), findsNothing);
      expect(find.text('◉'), findsNothing);
      await tester.pump(const Duration(milliseconds: 85));
      expect(find.text('⠧'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Running')), findsOneWidget);
      await tester.tap(find.text('Background task'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('●'), findsOneWidget);
      expect(find.text('◉'), findsOneWidget);
      expect(find.text('Stage 1: Complete'), findsOneWidget);
      expect(find.text('Stage 2: Running'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'reduced motion is distinct from paused and localized without ticking',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          [_run(TaskProgressStatus.running), _run(TaskProgressStatus.paused)],
          reduced: true,
          locale: const Locale('zh'),
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('后台任务 · 2 项进行中'));
      await tester.pumpAndSettle();
      expect(find.text('后台任务'), findsNWidgets(2));
      expect(find.text('⠿'), findsOneWidget);
      expect(find.text('⠸'), findsOneWidget);
      expect(find.text('运行中'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('运行中')), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.tap(find.text('后台任务').first);
      await tester.pumpAndSettle();
      expect(find.text('阶段 1'), findsNothing);
      expect(find.text('●'), findsNothing);
      expect(find.text('◉'), findsNothing);
      expect(find.text('○'), findsNothing);
      semantics.dispose();
    },
  );

  testWidgets('ticker stops in muted routes and in the background', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    final rows = [_run(TaskProgressStatus.running)];
    await tester.pumpWidget(_host(rows, ticker: false));
    await _expandActive(tester);
    await tester.pumpAndSettle();
    expect(find.text('⠦'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(_host(rows));
    await tester.pump(const Duration(milliseconds: 85));
    expect(find.text('⠧'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(tester.binding.transientCallbackCount, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(find.text('⠇'), findsOneWidget);
  });

  testWidgets('only terminal rows act on physical swipes even in RTL', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final failed = _run(
      TaskProgressStatus.failed,
      id: 'finished',
      stages: [(id: 'one', status: TaskProgressStatus.failed, number: 1)],
    );
    final canceled = _run(TaskProgressStatus.stopped, id: 'canceled');
    final active = _run(TaskProgressStatus.running, id: 'still-active');
    // Pre-hydrated like production bootstrap so terminal rows render on
    // the first frame (+4027).
    final store = await _readyStore();
    Widget host({(String, String)? roomKey = ('peer', 'room')}) => _host(
      [active, failed, canceled],
      roomKey: roomKey,
      disconnected: true,
      direction: TextDirection.rtl,
      store: store,
      exposePreview: true,
    );
    final failedRow = _row('finished');
    final canceledRow = _row('canceled');
    final activeRow = _row('still-active');

    await tester.pumpWidget(host());
    await tester.tap(find.text('Background tasks · 1 (disconnected)'));
    await tester.pump();
    await tester.tap(failedRow);
    await tester.pumpAndSettle();
    expect(find.text('Stage 1: Task failed'), findsOneWidget);
    await tester.tap(
      find.descendant(of: failedRow, matching: find.text('Background task')),
    );
    await tester.pumpAndSettle();

    await tester.fling(failedRow, const Offset(-65, 0), 1500);
    await tester.pumpAndSettle();
    expect(failedRow, findsOneWidget, reason: 'short fast fling');
    final bounds = tester.getRect(failedRow);
    await tester.dragFrom(
      bounds.centerLeft + const Offset(5, 0),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();
    expect(failedRow, findsOneWidget, reason: 'physical left edge');
    await tester.dragFrom(
      bounds.centerRight - const Offset(5, 0),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    expect(failedRow, findsOneWidget, reason: 'physical right edge');
    await tester.drag(activeRow, const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(activeRow, findsOneWidget);
    final hide = await tester.startGesture(tester.getCenter(failedRow));
    await hide.moveBy(const Offset(-125, 0));
    await tester.pump();
    expect(find.text('Hide'), findsOneWidget);
    expect(find.text('Clear'), findsNothing);
    await hide.up();
    await tester.pumpAndSettle();
    expect(failedRow, findsNothing);
    expect(canceledRow, findsOneWidget);
    expect(activeRow, findsOneWidget);

    await tester.pumpWidget(host(roomKey: null));
    await tester.pumpWidget(host());
    expect(failedRow, findsNothing);
    await tester.pumpWidget(host(roomKey: ('peer', 'other-room')));
    expect(failedRow, findsOneWidget);
    await tester.pumpWidget(host(roomKey: ('other-peer', 'room')));
    expect(failedRow, findsOneWidget);
    await tester.pumpWidget(host());
    expect(failedRow, findsNothing);

    await tester.ensureVisible(canceledRow);
    await tester.pumpAndSettle();
    expect(canceledRow.hitTestable(), findsOneWidget);
    final clear = await tester.startGesture(tester.getCenter(canceledRow));
    await clear.moveBy(const Offset(125, 0));
    await tester.pump();
    expect(find.text('Clear'), findsOneWidget);
    expect(find.text('Hide'), findsNothing);
    await clear.up();
    await tester.pumpAndSettle();
    expect(canceledRow, findsNothing);
    expect(store.hiddenCount('peer', 'room', [failed, canceled]), 1);
    expect(find.text('1 hidden background task'), findsNothing);
    expect(find.text('Undo clear'), findsOneWidget);
    await tester.tap(_previewAction);
    await tester.pumpAndSettle();
    expect(failedRow, findsOneWidget);
    expect(canceledRow, findsNothing);
    expect(find.text('Undo clear'), findsOneWidget);
    // A reused ID must not hide a nonterminal run in a later snapshot.
    await tester.pumpWidget(
      _host([_run(TaskProgressStatus.queued, id: 'finished')]),
    );
    expect(failedRow, findsOneWidget);
    expect(find.text('Undo clear'), findsNothing);
  });

  testWidgets('rejected runs do not accept either swipe', (tester) async {
    final store = await _readyStore();
    await tester.pumpWidget(
      _host([_run(TaskProgressStatus.rejected)], store: store),
    );
    final row = _row('rejected');
    await tester.drag(row, const Offset(-200, 0));
    await tester.drag(row, const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(find.text('Undo clear'), findsNothing);
    expect(find.text('1 hidden background task'), findsNothing);
  });
  testWidgets('terminal rows offer an accessible dismissal action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final store = await _readyStore();
      await tester.pumpWidget(
        _host([_run(TaskProgressStatus.failed)], store: store),
      );
      tester.semantics.customAction(
        find.semantics.byLabel(RegExp('Background task')),
        const CustomSemanticsAction(label: 'Hide background task'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Background task'), findsNothing);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('active disclosure is reversible and scoped to its room', (
    tester,
  ) async {
    final task = _run(TaskProgressStatus.queued, id: 'task');
    final second = _run(TaskProgressStatus.running, id: 'second');
    final terminal = _run(
      TaskProgressStatus.failed,
      id: 'task',
      stages: [(id: 'one', status: TaskProgressStatus.complete, number: 1)],
    );
    final store = await _readyStore();
    final summary = find.text('Background tasks · 2 in progress');
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(_host([task, second], reduced: true, store: store));
    expect(summary, findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    expect(
      find.bySemanticsLabel('Background tasks · 2 in progress'),
      findsOneWidget,
    );
    expect(find.text('Background task'), findsNothing);
    await tester.tap(summary);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(find.text('Background task'), findsNWidgets(2));
    // A connected running task cannot be dismissed either.
    await tester.drag(_row('second'), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(_row('second'), findsOneWidget);

    await tester.drag(summary, const Offset(0, -88));
    await tester.pumpAndSettle();
    expect(find.text('Background task'), findsNothing);
    await tester.drag(summary, const Offset(0, 88));
    await tester.pumpAndSettle();
    expect(find.text('Background task'), findsNWidgets(2));

    await tester.pumpWidget(
      _host(
        [task, second],
        roomKey: ('peer', 'other-room'),
        reduced: true,
        store: store,
      ),
    );
    expect(summary, findsOneWidget);
    expect(find.text('Background task'), findsNothing);
    await tester.pumpWidget(
      _host([terminal, second], reduced: true, store: store),
    );
    final one = find.text('Background tasks · 1 in progress');
    expect(summary, findsNothing);
    expect(one, findsOneWidget);
    expect(_row('second'), findsOneWidget);
    await tester.tap(one);
    await tester.pumpAndSettle();
    expect(_row('second'), findsNothing);
    expect(_row('task'), findsOneWidget);
    await tester.tap(_row('task'));
    await tester.pumpAndSettle();
    expect(find.text('Stage 1: Complete'), findsOneWidget);
    await tester.drag(find.text('Background task'), const Offset(-245, 0));
    await tester.pumpAndSettle();
    expect(_row('task'), findsNothing);
    expect(one, findsOneWidget);
    await tester.pumpWidget(_host([terminal], store: store));
    expect(one, findsNothing);
    expect(_row('task'), findsNothing);
    semantics.dispose();
  });
  testWidgets('scrolling the running row out of view disposes its ticker', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host([
        _run(TaskProgressStatus.running),
        for (var i = 0; i < 15; i++)
          (id: 'queued-$i', status: TaskProgressStatus.queued, stages: []),
      ]),
    );
    await _expandActive(tester, 16);
    expect(find.text('⠦'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('⠦'), findsNothing);
    expect(find.text('Background tasks · 16 in progress'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'disconnection freezes unresolved rows and keeps explicit terminal symbols',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final rows = [
        TaskProgressStatus.unknown,
        TaskProgressStatus.complete,
        TaskProgressStatus.stopped,
        TaskProgressStatus.rejected,
      ];
      // A vertically compact panel lazily builds rows; test each independent verdict.
      final store = await _readyStore();
      for (final status in rows) {
        await tester.pumpWidget(
          _host(
            [_run(status)],
            disconnected: true,
            store: store,
            exposePreview: true,
          ),
        );
        await tester.pumpAndSettle();
        if (status == TaskProgressStatus.complete) {
          await tester.tap(_previewAction);
          await tester.pumpAndSettle();
        }
        expect(
          find.byIcon(Icons.check_circle),
          status == TaskProgressStatus.complete ? findsOneWidget : findsNothing,
        );
        if (status == TaskProgressStatus.unknown) {
          final stale = find.text('Background tasks · 1 (disconnected)');
          expect(stale, findsOneWidget);
          expect(find.text('Background tasks · 1 in progress'), findsNothing);
          expect(find.byIcon(Icons.link_off), findsNothing);
          await tester.tap(stale);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.link_off), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('Disconnected')), findsOneWidget);
          await tester.tap(find.text('Background task'));
          await tester.pumpAndSettle();
          expect(
            find.text('Last known status: Unknown status'),
            findsOneWidget,
          );
        } else {
          expect(find.byIcon(Icons.link_off), findsNothing);
        }
        if (status == TaskProgressStatus.stopped) {
          expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('Stopped')), findsOneWidget);
        }
        if (status == TaskProgressStatus.rejected) {
          expect(find.byIcon(Icons.block), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('Rejected')), findsOneWidget);
        }
      }
      semantics.dispose();
    },
  );

  testWidgets('rapid clears have selectable undo and independent deadlines', (
    tester,
  ) async {
    final store = await _readyStore();
    final runs = [
      _run(TaskProgressStatus.failed, id: 'first'),
      _run(TaskProgressStatus.failed, id: 'second'),
      _run(TaskProgressStatus.stopped, id: 'third'),
    ];
    await tester.pumpWidget(_host(runs, store: store));
    Future<void> clear(String id) async {
      final row = _row(id);
      await tester.ensureVisible(row);
      await tester.drag(row, const Offset(200, 0));
      await tester.pump();
    }

    await clear('first'); // 5s, at t=0
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(_host(runs, store: store, clearUndoSeconds: 10));
    await clear('second'); // 10s, at t=2
    await clear('third');
    final secondUndo = find.text('Undo clear 2');
    await tester.ensureVisible(secondUndo);
    await tester.tap(secondUndo);
    await tester.pump();
    expect(_row('second'), findsOneWidget);
    expect(_row('first'), findsNothing);
    expect(_row('third'), findsNothing);
    await tester.pump(const Duration(seconds: 3)); // t=5
    expect(find.text('Undo clear 1'), findsNothing);
    expect(find.text('Undo clear'), findsOneWidget); // only third
    await tester.pumpWidget(_host(runs, store: store, clearUndoSeconds: 0));
    await clear('second'); // 0s, no undo for this one
    expect(find.text('Undo clear'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6)); // t=11
    expect(find.text('Undo clear'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // t=12
    expect(find.text('Undo clear'), findsNothing);
    expect(find.text('1 hidden background task'), findsNothing);
    for (final run in runs) {
      expect(_row(run.id), findsNothing);
    }
  });

  testWidgets(
    'clear survives a new store and a reconnect without room recovery',
    (tester) async {
      final fake = _FakeSecureStorage();
      final store = await _readyStore(fake: fake);
      final runs = [_run(TaskProgressStatus.stopped, id: 'cleared')];
      await tester.pumpWidget(_host(runs, store: store, clearUndoSeconds: 0));
      await tester.drag(_row('cleared'), const Offset(200, 0));
      await tester.pump();
      expect(_row('cleared'), findsNothing);
      expect(find.text('Undo clear'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      final restarted = await _readyStore(fake: fake);
      await tester.pumpWidget(_host(runs, roomKey: null, store: restarted));
      await tester.pumpWidget(_host(runs, store: restarted));
      expect(_row('cleared'), findsNothing);
      expect(find.text('1 hidden background task'), findsNothing);
      expect(find.text('Undo clear'), findsNothing);
    },
  );

  group('hidden preview clear', () {
    for (final switchRoom in [false, true]) {
      testWidgets(
        'Undo does not reopen a preview after ${switchRoom ? 'switching rooms' : 'explicit collapse'}',
        (tester) async {
          final store = await _readyStore();
          final runs = [
            _run(TaskProgressStatus.complete, id: 'first'),
            _run(TaskProgressStatus.stopped, id: 'second'),
          ];
          store.dismiss('peer', 'room', 'first');
          store.dismiss('peer', 'room', 'second');
          store.dismiss('peer', 'other', 'first');
          Widget host([String room = 'room']) => _host(
            runs,
            roomKey: ('peer', room),
            store: store,
            exposePreview: true,
            direction: TextDirection.rtl,
          );
          Finder count(int value) => find.descendant(
            of: _previewAction,
            matching: find.text('$value'),
          );

          await tester.pumpWidget(host());
          await tester.tap(_previewAction);
          await tester.pumpAndSettle();
          expect(count(2), findsOneWidget);
          await tester.drag(_row('first'), const Offset(-200, 0));
          await tester.pumpAndSettle();
          expect(_row('first'), findsOneWidget);
          expect(find.text('Undo clear'), findsNothing);
          await tester.drag(_row('first'), const Offset(200, 0));
          await tester.pumpAndSettle();
          expect(count(1), findsOneWidget);
          expect(_row('first'), findsNothing);
          expect(_row('second'), findsOneWidget);
          expect(store.isHidden('peer', 'other', 'first'), isTrue);

          if (switchRoom) {
            await tester.pumpWidget(host('other'));
            await tester.pumpAndSettle();
            expect(count(1), findsOneWidget);
            expect(find.text('Undo clear'), findsNothing);
            expect(_row('first'), findsNothing);
            await tester.pumpWidget(host());
          } else {
            await tester.tap(_previewAction);
          }
          await tester.pumpAndSettle();
          expect(_row('second'), findsNothing);
          await tester.tap(find.text('Undo clear'));
          await tester.pumpAndSettle();
          expect(count(2), findsOneWidget);
          expect(_row('first'), findsNothing);
          expect(_row('second'), findsNothing);
          expect(store.isHidden('peer', 'room', 'first'), isTrue);
          expect(store.isHidden('peer', 'other', 'first'), isTrue);
          await tester.tap(_previewAction);
          await tester.pumpAndSettle();
          expect(_row('first'), findsOneWidget);
          expect(_row('second'), findsOneWidget);
        },
      );
    }

    for (final seconds in [0, 1]) {
      testWidgets(
        'accessible preview clear stays cleared ${seconds == 0 ? 'with Undo disabled' : 'after Undo expires'}',
        (tester) async {
          final fake = _FakeSecureStorage();
          final store = await _readyStore(fake: fake);
          final runs = [_run(TaskProgressStatus.complete, id: 'hidden')];
          store.dismiss('peer', 'room', 'hidden');
          await tester.pumpWidget(
            _host(
              runs,
              store: store,
              clearUndoSeconds: seconds,
              exposePreview: true,
            ),
          );
          await tester.tap(_previewAction);
          await tester.pumpAndSettle();
          final semantics = tester.ensureSemantics();
          try {
            await tester.pump();
            tester.semantics.customAction(
              find.semantics.byLabel(RegExp('Background task')),
              const CustomSemanticsAction(
                label: 'Clear background task from this device',
              ),
            );
          } finally {
            semantics.dispose();
          }
          await tester.pumpAndSettle();
          expect(_previewAction, findsNothing);
          expect(_row('hidden'), findsNothing);
          final undo = find.text('Undo clear');
          expect(undo, seconds == 0 ? findsNothing : findsOneWidget);
          await tester.pump(const Duration(seconds: 1));
          expect(undo, findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
          final restarted = await _readyStore(fake: fake);
          expect(restarted.isDismissed('peer', 'room', 'hidden'), isTrue);
          expect(restarted.isHidden('peer', 'room', 'hidden'), isFalse);
          await tester.pumpWidget(
            _host(runs, store: restarted, exposePreview: true),
          );
          expect(_previewAction, findsNothing);
          expect(_row('hidden'), findsNothing);
          expect(undo, findsNothing);
        },
      );
    }
  });

  group('successful task default hiding', () {
    Finder count(int value) =>
        find.descendant(of: _previewAction, matching: find.text('$value'));

    testWidgets('fresh and legacy successes count from the first frame', (
      tester,
    ) async {
      final fake = _FakeSecureStorage();
      fake.values['prefs.task_dismissals'] =
          '{"v":1,"entries":['
          '{"p":"peer","r":"room","i":"legacy","f":1,"l":1,"d":false}]}';
      final store = TaskDismissalStore(
        store: fake,
        now: () => DateTime.fromMillisecondsSinceEpoch(2),
      );
      await store.load();
      final runs = [
        _run(TaskProgressStatus.complete, id: 'fresh'),
        _run(TaskProgressStatus.complete, id: 'legacy'),
      ];
      expect(store.isDismissed('peer', 'room', 'legacy'), isFalse);
      await tester.pumpWidget(_host(runs, store: store, exposePreview: true));
      expect(_row('fresh'), findsNothing);
      expect(_row('legacy'), findsNothing);
      expect(count(2), findsOneWidget);

      await tester.tap(_previewAction);
      await tester.pumpAndSettle();
      expect(_row('fresh'), findsOneWidget);
      expect(_row('legacy'), findsOneWidget);
      await tester.tap(_previewAction);
      await tester.pumpAndSettle();
      expect(_row('fresh'), findsNothing);
      expect(_row('legacy'), findsNothing);
      expect(count(2), findsOneWidget);
    });

    testWidgets('a completing run waits for the next preview snapshot', (
      tester,
    ) async {
      final store = await _readyStore();
      final first = _run(TaskProgressStatus.complete, id: 'first');
      store.dismiss('peer', 'room', 'first');
      Widget host(TaskProgressStatus status) => _host(
        [first, _run(status, id: 'live')],
        store: store,
        exposePreview: true,
      );
      await tester.pumpWidget(host(TaskProgressStatus.running));
      expect(find.text('Background tasks · 1 in progress'), findsOneWidget);
      await tester.tap(_previewAction);
      await tester.pumpAndSettle();
      expect(_row('first'), findsOneWidget);
      expect(count(1), findsOneWidget);

      await tester.pumpWidget(host(TaskProgressStatus.complete));
      expect(_row('live'), findsNothing);
      expect(_row('first'), findsOneWidget);
      expect(count(2), findsOneWidget);
      await tester.drag(_row('first'), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(_row('first'), findsNothing);
      expect(_row('live'), findsNothing);
      expect(count(1), findsOneWidget);

      // The pending clear can restore its former membership, but is not
      // itself a visible preview row and must not consume this first tap.
      await tester.tap(_previewAction);
      await tester.pumpAndSettle();
      expect(_row('live'), findsOneWidget);
      await tester.tap(find.text('Undo clear'));
      await tester.pumpAndSettle();
      expect(_row('first'), findsOneWidget);
      expect(count(2), findsOneWidget);
    });
  });

  group('+4027 durable dismissal', () {
    testWidgets('a page recreation starts the hidden task preview collapsed', (
      tester,
    ) async {
      final store = await _readyStore();
      final run = _run(
        TaskProgressStatus.stopped,
        id: 'task',
        stages: [(id: 'one', status: TaskProgressStatus.complete, number: 1)],
      );
      await tester.pumpWidget(_host([run], store: store, exposePreview: true));
      expect(_row('task'), findsOneWidget);

      await tester.drag(find.text('Background task'), const Offset(-245, 0));
      await tester.pumpAndSettle();
      expect(_row('task'), findsNothing);
      await tester.tap(_previewAction);
      await tester.pumpAndSettle();
      expect(_row('task'), findsOneWidget);
      expect(_previewAction, findsOneWidget);
      expect(store.isHidden('peer', 'room', 'task'), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_host([run], store: store, exposePreview: true));
      expect(_row('task'), findsNothing);
      expect(_previewAction, findsOneWidget);
    });

    testWidgets(
      'the preview action counts only rows present in the current snapshot',
      (tester) async {
        final fake = _FakeSecureStorage();
        fake.values['prefs.task_dismissals'] =
            '{"v":1,"entries":['
            '{"p":"peer","r":"room","i":"live","f":1,"l":1,"d":true},'
            '{"p":"peer","r":"room","i":"stale","f":1,"l":1,"d":true}]}';
        final store = await _readyStore(fake: fake);
        await tester.pumpWidget(
          _host(
            [_run(TaskProgressStatus.complete, id: 'live')],
            store: store,
            exposePreview: true,
          ),
        );
        expect(_row('live'), findsNothing);
        // The stale id is not in the snapshot and must not inflate the count.
        expect(
          find.descendant(of: _previewAction, matching: find.text('1')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'terminal rows auto-clean after 24h and preview leaves the marker intact',
      (tester) async {
        var now = DateTime(2026, 1, 1, 12);
        final store = TaskDismissalStore(
          store: _FakeSecureStorage(),
          now: () => now,
        );
        await store.load();
        final run = _run(TaskProgressStatus.stopped, id: 'task');
        await tester.pumpWidget(
          _host([run], store: store, exposePreview: true),
        );
        expect(_row('task'), findsOneWidget);

        Future<void> elapse(Duration duration) async {
          now = now.add(duration);
          await tester.pump(duration);
        }

        await elapse(const Duration(hours: 24));
        expect(_row('task'), findsOneWidget); // exactly 24h

        await elapse(const Duration(milliseconds: 1));
        expect(_row('task'), findsNothing); // auto-cleaned past 24h
        expect(_previewAction, findsOneWidget);

        await tester.tap(_previewAction);
        await tester.pumpAndSettle();
        expect(_row('task'), findsOneWidget);
        expect(store.isHidden('peer', 'room', 'task'), isTrue);
        await tester.tap(_previewAction);
        await tester.pumpAndSettle();
        expect(_row('task'), findsNothing);
        expect(_previewAction, findsOneWidget);
      },
    );

    testWidgets('an empty room snapshot expires absent records past 24h', (
      tester,
    ) async {
      var now = DateTime(2026, 1, 1, 12);
      final store = TaskDismissalStore(
        store: _FakeSecureStorage(),
        now: () => now,
      );
      await store.load();
      store.dismiss('peer', 'room', 'absent');
      await tester.pumpWidget(_host([], store: store));

      const day = Duration(hours: 24);
      now = now.add(day);
      await tester.pump(day);
      expect(store.isDismissed('peer', 'room', 'absent'), isTrue);

      const tick = Duration(milliseconds: 1);
      now = now.add(tick);
      await tester.pump(tick);
      expect(store.isDismissed('peer', 'room', 'absent'), isFalse);
    });

    testWidgets('hydration gates terminal rows but never delays active rows', (
      tester,
    ) async {
      // Not pre-hydrated: mirrors a panel mounted before the store load
      // resolves (the real plugin completes asynchronously).
      final gate = Completer<void>();
      final store = TaskDismissalStore(
        store: _FakeSecureStorage(readGate: gate.future),
      );
      final active = _run(TaskProgressStatus.running, id: 'live');
      final done = _run(TaskProgressStatus.stopped, id: 'done');
      await tester.pumpWidget(_host([active, done], store: store));
      expect(find.text('Background tasks · 1 in progress'), findsOneWidget);
      expect(_row('live'), findsNothing);
      await _expandActive(tester);
      expect(_row('live'), findsOneWidget);
      expect(_row('done'), findsNothing);

      gate.complete();
      await tester.pump();
      expect(_row('live'), findsOneWidget);
      expect(_row('done'), findsOneWidget);
    });

    testWidgets('a hydration failure falls back to an empty store', (
      tester,
    ) async {
      final store = TaskDismissalStore(
        store: _FakeSecureStorage(readError: true),
      );
      await tester.pumpWidget(
        _host([_run(TaskProgressStatus.failed, id: 'done')], store: store),
      );
      expect(_row('done'), findsNothing);

      await tester.pumpAndSettle();
      expect(_row('done'), findsOneWidget);
      expect(find.text('1 hidden background task'), findsNothing);
    });

    testWidgets(
      'snapshot replays never resurrect dismissed rows and other rooms are unaffected',
      (tester) async {
        final store = await _readyStore();
        final run = _run(TaskProgressStatus.failed, id: 'task');
        await tester.pumpWidget(_host([run], store: store));
        await tester.drag(find.text('Background task'), const Offset(-245, 0));
        await tester.pumpAndSettle();
        expect(_row('task'), findsNothing);

        // Full snapshot replay from the backend.
        await tester.pumpWidget(_host([run], store: store));
        expect(_row('task'), findsNothing);

        // Another room with the same run id shows its own row.
        await tester.pumpWidget(
          _host([run], roomKey: ('peer', 'other-room'), store: store),
        );
        expect(_row('task'), findsOneWidget);
      },
    );
  });
}
