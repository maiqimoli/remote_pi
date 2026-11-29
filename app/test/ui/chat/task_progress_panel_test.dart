import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/widgets/task_progress_panel.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

TaskProgressRun _run(
  TaskProgressStatus status, {
  List<TaskProgressStage> stages = const [],
}) => (id: status.name, status: status, stages: stages);

Widget _host(
  List<TaskProgressRun> runs, {
  bool disconnected = false,
  bool reduced = false,
  bool ticker = true,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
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
            child: TaskProgressPanel(
              runs: runs,
              disconnected: disconnected,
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
    expect(find.text('⠦'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('⠦'), findsNothing);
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
      for (final status in rows) {
        await tester.pumpWidget(_host([_run(status)], disconnected: true));
        await tester.pumpAndSettle();
        expect(
          find.byIcon(Icons.check_circle),
          status == TaskProgressStatus.complete ? findsOneWidget : findsNothing,
        );
        if (status == TaskProgressStatus.unknown) {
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
}
