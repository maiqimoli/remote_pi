// Plan/28 Wave C — Quick Actions bottom sheet widget tests.
//
// These drive the REAL `QuickActionsSheetBody` (not a replica harness) so
// the close-on-success, success/error toast, and `session_new` reset wiring
// are actually exercised. The ViewModel is built with a fake
// `IActionsRepository` so we don't spin up the DI graph or a live channel.

import 'dart:async';

import 'package:app/config/dependencies.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/chat/widgets/input_bar.dart';
import 'package:app/ui/chat/quick_actions/widgets/model_picker_sheet.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/data/actions/actions_repository.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/quick_actions/states/quick_actions_state.dart';
import 'package:app/ui/chat/quick_actions/viewmodels/quick_actions_viewmodel.dart';
import 'package:app/ui/chat/quick_actions/widgets/quick_actions_sheet.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _QuickActionsChat extends ChangeNotifier implements ChatViewModel {
  @override
  Future<void> clearActiveSession() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRepo implements IActionsRepository {
  int compactCalls = 0;
  int newSessionCalls = 0;
  ThinkingLevel? thinking;
  WireModel? modelArg;

  /// When set, the matching action throws [ActionFailure] to exercise the
  /// failure path (error toast + sheet stays open).
  bool failCompact = false;
  bool failModelSet = false;
  bool failNewSession = false;

  @override
  ModelsCatalogue? get cachedModels => preview;

  ModelsCatalogue? preview;
  ModelsCatalogue catalogue = const ModelsCatalogue(models: []);
  Completer<ModelsCatalogue>? pendingModels;
  int modelCalls = 0;
  final forces = <bool>[];
  bool failModels = false;
  ActiveRoomMeta meta = const ActiveRoomMeta(peerEpk: 'A', online: true);
  final metaEvents = StreamController<ActiveRoomMeta>.broadcast();
  void pushMeta(ActiveRoomMeta next) {
    meta = next;
    metaEvents.add(next);
  }

  @override
  ActiveRoomMeta get activeRoomMeta => meta;

  @override
  Stream<ActiveRoomMeta> get activeRoomMetaStream => metaEvents.stream;

  @override
  Future<void> compact() async {
    compactCalls++;
    if (failCompact) throw const ActionFailure('compact boom');
  }

  @override
  Future<void> restartDaemon() async {}

  @override
  Future<void> newSession() async {
    newSessionCalls++;
    if (failNewSession) throw const ActionFailure('new boom');
  }

  @override
  Future<void> setModel(String provider, String modelId) async {
    if (failModelSet) throw const ActionFailure('model set rejected');
    modelArg = WireModel(
      id: modelId,
      provider: provider,
      name: modelId,
      reasoning: false,
      contextWindow: 0,
    );
  }

  @override
  Future<void> setThinking(ThinkingLevel level) async {
    thinking = level;
  }

  @override
  Future<ModelsCatalogue> listModels({bool forceRefresh = false}) async {
    modelCalls++;
    forces.add(forceRefresh);
    if (failModels) throw const ActionFailure('registry unavailable');
    return pendingModels?.future ?? catalogue;
  }

  @override
  void dispose() {
    unawaited(metaEvents.close());
  }
}

/// Opens the real sheet body over a host Scaffold. Returns the fake repo and
/// a list appended to by the `onSessionReset` callback.
Future<({_FakeRepo repo, List<int> resetCalls})> _openSheet(
  WidgetTester tester, {
  bool failCompact = false,
  bool failNewSession = false,
}) async {
  final repo = _FakeRepo()
    ..failCompact = failCompact
    ..failNewSession = failNewSession;
  final vm = QuickActionsViewModel(repo);
  final resetCalls = <int>[];

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () {
              final messenger = ScaffoldMessenger.of(ctx);
              showModalBottomSheet<void>(
                context: ctx,
                // Mirror the production entry point so the full body has room
                // (otherwise the Column overflows the half-height default).
                isScrollControlled: true,
                builder: (_) =>
                    ChangeNotifierProvider<QuickActionsViewModel>.value(
                      value: vm,
                      child: QuickActionsSheetBody(
                        messenger: messenger,
                        onSessionReset: () async => resetCalls.add(1),
                      ),
                    ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (repo: repo, resetCalls: resetCalls);
}

const _modelA = WireModel(
  id: 'a',
  provider: 'one',
  name: 'Alpha',
  reasoning: false,
  contextWindow: 100,
);
const _modelB = WireModel(
  id: 'b',
  provider: 'two',
  name: 'Beta',
  reasoning: true,
  contextWindow: 200,
);

Future<QuickActionsViewModel> _openPicker(
  WidgetTester tester,
  _FakeRepo repo,
) async {
  final vm = QuickActionsViewModel(repo);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModelPickerSheet(context, vm: vm),
            child: const Text('open picker'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open picker'));
  await tester.pumpAndSettle();
  return vm;
}

void main() {
  final variants = <String, ModelsCatalogue>{
    'addition': const ModelsCatalogue(
      models: [
        _modelA,
        _modelB,
        WireModel(
          id: 'c',
          provider: 'one',
          name: 'Gamma',
          reasoning: false,
          contextWindow: 10,
        ),
      ],
      current: _modelA,
    ),
    'removal': const ModelsCatalogue(models: [_modelA], current: _modelA),
    'rename': const ModelsCatalogue(
      models: [
        _modelA,
        WireModel(
          id: 'b',
          provider: 'two',
          name: 'Renamed',
          reasoning: true,
          contextWindow: 200,
        ),
      ],
      current: _modelA,
    ),
    'auth availability removal': const ModelsCatalogue(
      models: [_modelA],
      current: _modelA,
    ),
  };
  for (final variant in variants.entries) {
    testWidgets(
      'available-only ${variant.key} refreshes without manual action',
      (tester) async {
        final repo = _FakeRepo()
          ..catalogue = const ModelsCatalogue(
            models: [_modelA, _modelB],
            current: _modelA,
          );
        final vm = await _openPicker(tester, repo);
        repo.catalogue = variant.value;
        await tester.pump(const Duration(seconds: 4));
        expect(repo.modelCalls, 1);
        final controlled = Completer<ModelsCatalogue>();
        repo.pendingModels = controlled;
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        controlled.complete(variant.value);
        repo.pendingModels = null;
        await tester.pump();
        await tester.pump();
        if (variant.key == 'addition') {
          expect(find.text('Gamma'), findsOneWidget);
        } else if (variant.key == 'rename') {
          expect(find.text('Renamed'), findsOneWidget);
        } else {
          expect(find.text('Beta'), findsNothing);
        }
        expect(vm.currentModel, _modelA);
        expect(repo.modelArg, isNull);
        expect(repo.modelCalls, 2);
        expect(repo.forces, everyElement(isTrue));
        await tester.pumpWidget(const SizedBox());
        vm.dispose();
        repo.dispose();
      },
    );
  }
  testWidgets(
    'catalogue availability changes with current unchanged appear within visible cadence',
    (tester) async {
      final repo = _FakeRepo()
        ..preview = const ModelsCatalogue(models: [_modelA], current: _modelA)
        ..catalogue = const ModelsCatalogue(
          models: [_modelA],
          current: _modelA,
        );
      final vm = await _openPicker(tester, repo);
      expect(repo.modelCalls, 1);
      expect(find.text('Alpha'), findsOneWidget);
      // Addition/auth becoming available; current stays A.
      repo.catalogue = const ModelsCatalogue(
        models: [_modelA, _modelB],
        current: _modelA,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Beta'), findsOneWidget);
      // Rename and capability change with the same stable id/provider.
      repo.catalogue = const ModelsCatalogue(
        models: [
          _modelA,
          WireModel(
            id: 'b',
            provider: 'two',
            name: 'Renamed',
            reasoning: false,
            contextWindow: 300,
            vision: true,
          ),
        ],
        current: _modelA,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Beta'), findsNothing);
      expect(find.text('Renamed'), findsOneWidget);
      // Removal/auth becoming unavailable: don't auto-change current A.
      repo.catalogue = const ModelsCatalogue(
        models: [_modelB],
        current: _modelA,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Alpha'), findsNothing);
      expect(vm.currentModel, _modelA);
      expect(repo.modelArg, isNull);
      expect(repo.forces, everyElement(isTrue));
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      repo.dispose();
      await tester.pump(const Duration(seconds: 20));
      expect(repo.modelCalls, 4);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'picker resume reconnect offline context and close bound polling without backlog',
    (tester) async {
      final repo = _FakeRepo()
        ..catalogue = const ModelsCatalogue(
          models: [_modelA],
          current: _modelA,
        );
      final vm = await _openPicker(tester, repo);
      final pending = Completer<ModelsCatalogue>();
      repo.pendingModels = pending;
      await tester.pump(const Duration(seconds: 5));
      expect(repo.modelCalls, 2);
      await tester.pump(const Duration(seconds: 15));
      expect(repo.modelCalls, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 20));
      expect(repo.modelCalls, 2);
      pending.complete(repo.catalogue);
      repo.pendingModels = null;
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(repo.modelCalls, 3);
      repo.pushMeta(
        const ActiveRoomMeta(peerEpk: 'A', online: false, connectionEpoch: 1),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(repo.modelCalls, 3);
      expect(find.textContaining('Offline'), findsOneWidget);
      await tester.tap(find.text('Alpha'));
      await tester.pump();
      expect(repo.modelArg, isNull);
      repo.pushMeta(
        const ActiveRoomMeta(peerEpk: 'A', online: true, connectionEpoch: 2),
      );
      await tester.pump();
      await tester.pump();
      expect(repo.modelCalls, 4);
      repo.preview = null;
      repo.catalogue = const ModelsCatalogue(models: [_modelB]);
      repo.pushMeta(
        const ActiveRoomMeta(
          peerEpk: 'B',
          roomId: 'other',
          online: true,
          connectionEpoch: 3,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(repo.modelCalls, 5);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Beta'), findsOneWidget);
      expect(repo.metaEvents.hasListener, isTrue);
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      expect(repo.metaEvents.hasListener, isFalse);
      repo.dispose();
      await tester.pump(const Duration(seconds: 30));
      expect(repo.modelCalls, 5);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'picker failure keeps labelled preview and equal refresh preserves filter scroll',
    (tester) async {
      final many = List.generate(
        25,
        (i) => WireModel(
          id: '$i',
          provider: i < 20 ? 'one' : 'two',
          name: 'Model $i',
          reasoning: false,
          contextWindow: 10,
        ),
      );
      final repo = _FakeRepo()..catalogue = ModelsCatalogue(models: many);
      final vm = await _openPicker(tester, repo);
      await tester.tap(find.text('one'));
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, -250));
      await tester.pumpAndSettle();
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final offset = scroll.pixels;
      expect(offset, greaterThan(0));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(scroll.pixels, offset);
      expect(find.text('Model 20'), findsNothing);
      repo.failModels = true;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.textContaining('Last known catalogue'), findsOneWidget);
      expect(find.textContaining('registry unavailable'), findsOneWidget);
      expect(find.byType(ListView), findsOneWidget);
      repo.failModels = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.textContaining('Last known catalogue'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      repo.dispose();
    },
  );
  testWidgets(
    'Plan 102: existing Quick Actions model picker sets models and surfaces errors',
    (tester) async {
      final repo = _FakeRepo()
        ..catalogue = const ModelsCatalogue(models: [_modelA, _modelB]);
      final selection = SessionSelection();
      final chat = _QuickActionsChat();
      injector.addViewModel<QuickActionsViewModel>(
        () => QuickActionsViewModel(repo),
      );
      injector.commit();
      addTearDown(() {
        injector.dispose();
        selection.dispose();
        chat.dispose();
        repo.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: selection),
              ChangeNotifierProvider<ChatViewModel>.value(value: chat),
            ],
            child: Scaffold(
              body: Builder(
                builder: (context) => InputBar(
                  onSend: (_) {},
                  onOpenQuickActions: () => showQuickActionsSheet(context),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('composer-model')), findsNothing);
      await tester.tap(find.byKey(const Key('input-bar-quick-actions')));
      await tester.pumpAndSettle();
      final modelEntry = find.byKey(const Key('qa-model-row'));
      expect(modelEntry, findsOneWidget);
      await tester.tap(modelEntry);
      await tester.pumpAndSettle();
      final modelPicker = find.byKey(const Key('model-picker-refresh'));
      final row = find.text(_modelB.name);
      expect(modelPicker, findsOneWidget);
      expect(row, findsOneWidget);
      expect(repo.forces, contains(true));
      repo.failModelSet = true;
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(find.text('model set rejected'), findsOneWidget);
      repo.failModelSet = false;
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(modelPicker, findsNothing);
      expect(repo.modelArg?.id, _modelB.id);
      expect(repo.modelArg?.provider, _modelB.provider);
      expect(modelEntry, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Compact: tap sends and closes the sheet — no success toast', (
    tester,
  ) async {
    final s = await _openSheet(tester);
    await tester.tap(find.byKey(const Key('qa-compact')));
    await tester.pumpAndSettle();

    expect(s.repo.compactCalls, 1);
    // Sheet dismissed on success.
    expect(find.byKey(const Key('qa-compact')), findsNothing);
    // No success toast — compacting is a quiet action (toast removed).
    expect(find.text('Context compacted'), findsNothing);
  });

  testWidgets('Compact: failure keeps the sheet open and toasts the error', (
    tester,
  ) async {
    final s = await _openSheet(tester, failCompact: true);
    await tester.tap(find.byKey(const Key('qa-compact')));
    await tester.pumpAndSettle();

    expect(s.repo.compactCalls, 1);
    // Sheet stays open so the user can retry.
    expect(find.byKey(const Key('qa-compact')), findsOneWidget);
    expect(find.text('compact boom'), findsOneWidget);
    expect(find.text('Context compacted'), findsNothing);
  });

  testWidgets('New session: confirm fires, resets chat, closes (no toast)', (
    tester,
  ) async {
    final s = await _openSheet(tester);
    await tester.tap(find.byKey(const Key('qa-new-session')));
    await tester.pumpAndSettle();
    // Confirmation dialog up.
    expect(find.text('Start a new session?'), findsOneWidget);
    await tester.tap(find.text('Start new'));
    await tester.pumpAndSettle();

    expect(s.repo.newSessionCalls, 1);
    // Local chat mirror reset requested exactly once.
    expect(s.resetCalls.length, 1);
    // Sheet dismissed; no success toast (removed — the cleared chat is enough).
    expect(find.byKey(const Key('qa-new-session')), findsNothing);
    expect(find.text('New session started'), findsNothing);
  });

  testWidgets(
    'New session: opening the dialog already closes the sheet; Cancel then '
    'closes the dialog and fires nothing',
    (tester) async {
      final s = await _openSheet(tester);
      await tester.tap(find.byKey(const Key('qa-new-session')));
      await tester.pumpAndSettle();
      // The sheet closes the moment the confirm dialog opens.
      expect(find.byKey(const Key('qa-new-session')), findsNothing);
      expect(find.text('Start a new session?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(s.repo.newSessionCalls, 0);
      expect(s.resetCalls, isEmpty);
      // Both the dialog and the (already-closed) sheet are gone.
      expect(find.text('Start a new session?'), findsNothing);
      expect(find.byKey(const Key('qa-new-session')), findsNothing);
    },
  );

  testWidgets(
    'New session: Cancel closes the dialog even when the sheet is on a nested '
    'navigator (tablet detail pane) — showDialog pushes on root, so the '
    'buttons must pop via the dialog context, not the sheet context',
    (tester) async {
      final repo = _FakeRepo();
      final vm = QuickActionsViewModel(repo);
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            // A nested Navigator mirrors the tablet detail pane. The sheet
            // opens on THIS navigator (showModalBottomSheet defaults to
            // useRootNavigator:false) while showDialog pushes on the root —
            // the exact split that broke Cancel before the fix.
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () {
                      final messenger = ScaffoldMessenger.of(ctx);
                      showModalBottomSheet<void>(
                        context: ctx,
                        isScrollControlled: true,
                        builder: (_) =>
                            ChangeNotifierProvider<QuickActionsViewModel>.value(
                              value: vm,
                              child: QuickActionsSheetBody(
                                messenger: messenger,
                                onSessionReset: () async {},
                              ),
                            ),
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('qa-new-session')));
      await tester.pumpAndSettle();
      // Sheet already closed when the dialog opened.
      expect(find.byKey(const Key('qa-new-session')), findsNothing);
      expect(find.text('Start a new session?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // The dialog must be gone (it wasn't, with the old sheet-context pop).
      expect(find.text('Start a new session?'), findsNothing);
      expect(repo.newSessionCalls, 0);
    },
  );

  testWidgets('New session: failure toasts the error and does not reset chat', (
    tester,
  ) async {
    final s = await _openSheet(tester, failNewSession: true);
    await tester.tap(find.byKey(const Key('qa-new-session')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start new'));
    await tester.pumpAndSettle();

    expect(s.repo.newSessionCalls, 1);
    // Reset must NOT run when the Pi rejects the new session.
    expect(s.resetCalls, isEmpty);
    // The sheet was already closed when the dialog opened; the failure is
    // surfaced as a toast (the user re-opens Quick Actions to retry).
    expect(find.byKey(const Key('qa-new-session')), findsNothing);
    expect(find.text('new boom'), findsOneWidget);
  });

  testWidgets('thinking segment forwards level to repo', (tester) async {
    final s = await _openSheet(tester);
    await tester.tap(find.byKey(const Key('qa-thinking-medium')));
    await tester.pumpAndSettle();
    expect(s.repo.thinking, ThinkingLevel.medium);
  });

  test('QuickActionsState equality covers idle + busy', () {
    expect(const QuickActionsIdle(), const QuickActionsIdle());
    expect(
      const QuickActionsIdle(currentThinking: ThinkingLevel.low),
      const QuickActionsIdle(currentThinking: ThinkingLevel.low),
    );
    expect(
      const QuickActionsBusy(action: ActionName.modelSet),
      const QuickActionsBusy(action: ActionName.modelSet),
    );
  });
}
