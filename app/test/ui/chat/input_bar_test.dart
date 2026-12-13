// Plan/28 Wave C — settings/quick-actions icon visibility in the
// chat input bar.

import '../mui_finders.dart';
import 'dart:async';

import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/chat/widgets/input_bar.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  Future<void> pumpBar(
    WidgetTester tester, {
    required bool disabled,
    required bool streaming,
    VoidCallback? onOpenQuickActions,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            disabled: disabled,
            streaming: streaming,
            onSend: (_) {},
            onCancel: () {},
            onOpenQuickActions: onOpenQuickActions,
          ),
        ),
      ),
    );
  }

  testWidgets('undo keeps the draft local; timeout sends it once', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: InputBar(onSend: sent.add)),
      ),
    );
    final field = find.byType(TextField);
    final send = find.byKey(const Key('input-bar-action'));
    final undo = find.widgetWithText(TextButton, 'Undo');
    await tester.enterText(field, 'keep this draft');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    expect(find.text('Sending…'), findsOneWidget);
    expect(undo, findsOneWidget);
    expect(tester.widget<TextField>(field).readOnly, isTrue);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(sent, isEmpty);
    await tester.tap(undo);
    await tester.pump(const Duration(seconds: 4));
    expect(sent, isEmpty);
    expect(undo, findsNothing);
    final restored = tester.widget<TextField>(field);
    expect(restored.readOnly, isFalse);
    expect(restored.controller!.text, 'keep this draft');
    await tester.tap(send);
    await tester.pump();
    await tester.tap(send);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, ['keep this draft']);
    expect(undo, findsNothing);
    expect(restored.controller!.text, isEmpty);
  });

  testWidgets('sendUndoSeconds = 0 sends immediately with no undo UI', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(onSend: sent.add, sendUndoSeconds: 0),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, 'now or never');
    await tester.pump();
    await tester.tap(find.byKey(const Key('input-bar-action')));
    await tester.pump();
    expect(sent, ['now or never']);
    expect(find.text('Sending…'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Undo'), findsNothing);
    final restored = tester.widget<TextField>(field);
    expect(restored.readOnly, isFalse);
    expect(restored.controller!.text, isEmpty);
  });

  testWidgets('sendUndoSeconds = 5 keeps the undo button for the window', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(onSend: sent.add, sendUndoSeconds: 5),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, 'five second window');
    await tester.pump();
    await tester.tap(find.byKey(const Key('input-bar-action')));
    await tester.pump();
    expect(find.text('Sending…'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Undo'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 4999));
    expect(sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, ['five second window']);
    expect(find.widgetWithText(TextButton, 'Undo'), findsNothing);
  });

  testWidgets('undo window defaults to 3 seconds', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: InputBar(onSend: sent.add)),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, 'three by default');
    await tester.pump();
    await tester.tap(find.byKey(const Key('input-bar-action')));
    await tester.pump();
    expect(find.widgetWithText(TextButton, 'Undo'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, ['three by default']);
  });

  testWidgets('leaving the composer drops its pending send', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: InputBar(onSend: sent.add)),
      ),
    );
    await tester.enterText(find.byType(TextField), 'old session');
    await tester.pump();
    await tester.tap(find.byKey(const Key('input-bar-action')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(sent, isEmpty);
  });

  testWidgets('going offline during the undo window retains the draft', (
    tester,
  ) async {
    final sent = <String>[];
    final offline = ValueNotifier(false);
    addTearDown(offline.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: offline,
            builder: (_, disabled, _) =>
                InputBar(disabled: disabled, onSend: sent.add),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, 'do not auto-send after reconnect');
    await tester.pump();
    await tester.tap(find.byKey(const Key('input-bar-action')));
    await tester.pump();
    expect(find.text('Undo'), findsOneWidget);
    offline.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    offline.value = false;
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.text('Undo'), findsNothing);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'do not auto-send after reconnect',
    );
  });

  testWidgets('Plan 113 draft is not cleared before local acceptance', (
    tester,
  ) async {
    final localWrite = Completer<void>();
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            onSend: (_) async {
              attempts++;
              await localWrite.future;
            },
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    final send = find.byKey(const Key('input-bar-action'));
    await tester.enterText(field, 'draft');
    await tester.pump();
    await tester.tap(send);
    await tester.pump(const Duration(seconds: 3));
    final waitingText = tester.widget<TextField>(field).controller!.text;
    localWrite.complete();
    await tester.pump();
    expect(waitingText, 'draft');
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(attempts, 1);
  });

  testWidgets('Plan 102: retry sits left of the send button only when safe', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var retries = 0;
    var quickActions = 0;
    var busy = false;
    var offline = false;
    var queued = false;
    var hasCandidate = true;
    late StateSetter update;
    final retry = find.byKey(const Key('composer-resend'));
    final send = find.byIcon(LucideIcons.send600);
    final field = find.byType(TextField);
    final quick = find.byKey(const Key('input-bar-quick-actions'));
    for (final locale in [const Locale('en'), const Locale('zh')]) {
      final label = lookupAppLocalizations(locale).qaResendFailed;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return InputBar(
                  disabled: offline,
                  streaming: busy,
                  queuedMessages: queued
                      ? [
                          QueuedMsg(
                            id: 'q',
                            text: 'queued',
                            editable: true,
                            createdAt: DateTime.utc(2026),
                          ),
                        ]
                      : const [],
                  onSend: (_) => fail('retry must not submit the composer'),
                  onRetryLastFailure: hasCandidate
                      ? () async {
                          retries++;
                        }
                      : null,
                  onOpenQuickActions: () => quickActions++,
                );
              },
            ),
          ),
        ),
      );
      for (final width in [220.0, 280.0, 375.0]) {
        await tester.binding.setSurfaceSize(Size(width, 700));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('composer-shortcuts')), findsNothing);
        expect(find.byKey(const Key('composer-model')), findsNothing);
        expect(find.byKey(const Key('composer-relay')), findsNothing);
        expect(retry.hitTestable(), findsOneWidget);
        expect(muiTooltip(label), findsOneWidget);
        expect(find.bySemanticsLabel(label), findsOneWidget);
        final retryRect = tester.getRect(retry);
        expect(retryRect.size, const Size.square(48));
        expect(retryRect.center.dy, tester.getCenter(send).dy);
        expect(retryRect.right, lessThanOrEqualTo(tester.getRect(send).left));
        expect(
          retryRect.left,
          greaterThanOrEqualTo(tester.getRect(field).right),
        );
        expect(tester.getSize(field).width, greaterThan(28));
        expect(quick.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
    expect(retries, 0);
    await tester.tap(quick);
    expect(quickActions, 1);
    await tester.enterText(field, 'unsent draft');
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'unsent draft');
    await tester.enterText(field, '');
    for (final blocked in <void Function()>[
      () => busy = true,
      () {
        busy = false;
        queued = true;
      },
      () {
        queued = false;
        offline = true;
      },
      () {
        offline = false;
        hasCandidate = false;
      },
    ]) {
      update(blocked);
      await tester.pumpAndSettle();
      expect(retry, findsNothing);
    }
    update(() => hasCandidate = true);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });

  // Plan/28 — the quick-actions button is wrapped in a SizeTransition that
  // animates it in/out. When "hidden" the widget STAYS MOUNTED and only
  // collapses to zero width (it never leaves the tree), so `findsNothing` is
  // the wrong assertion. Instead: still present, but collapsed to width 0
  // (and therefore not tappable).
  final quickActionsKey = find.byKey(const Key('input-bar-quick-actions'));

  void expectCollapsed(WidgetTester tester) {
    expect(
      quickActionsKey,
      findsOneWidget,
      reason: 'stays mounted — SizeTransition collapses size, not the tree',
    );
    final sizeTransition = find.ancestor(
      of: quickActionsKey,
      matching: find.byType(SizeTransition),
    );
    expect(
      tester.getSize(sizeTransition).width,
      0,
      reason: 'collapsed to zero width when hidden',
    );
  }

  void expectExpanded(WidgetTester tester) {
    expect(quickActionsKey, findsOneWidget);
    final sizeTransition = find.ancestor(
      of: quickActionsKey,
      matching: find.byType(SizeTransition),
    );
    expect(
      tester.getSize(sizeTransition).width,
      greaterThan(0),
      reason: 'fully expanded when visible',
    );
  }

  testWidgets('quick actions button is visible when input is empty', (
    tester,
  ) async {
    await pumpBar(
      tester,
      disabled: false,
      streaming: false,
      onOpenQuickActions: () {},
    );
    await tester.pumpAndSettle();
    expectExpanded(tester);
  });

  testWidgets('quick actions button hides (collapses) while typing', (
    tester,
  ) async {
    await pumpBar(
      tester,
      disabled: false,
      streaming: false,
      onOpenQuickActions: () {},
    );
    await tester.enterText(find.byType(TextField), 'hello');
    // Let the SizeTransition finish collapsing (it animates out over 320ms).
    await tester.pumpAndSettle();
    expectCollapsed(tester);
  });

  testWidgets('quick actions button hides (collapses) when disabled', (
    tester,
  ) async {
    await pumpBar(
      tester,
      disabled: true,
      streaming: false,
      onOpenQuickActions: () {},
    );
    await tester.pumpAndSettle();
    expectCollapsed(tester);
  });

  testWidgets('quick actions button hides (collapses) while streaming', (
    tester,
  ) async {
    await pumpBar(
      tester,
      disabled: false,
      streaming: true,
      onOpenQuickActions: () {},
    );
    await tester.pumpAndSettle();
    expectCollapsed(tester);
  });

  // Plan/43 — `streaming` (the whole working turn, fed by vm.isWorking) keeps
  // the composer editable for steering while empty input still exposes Stop.
  testWidgets('empty busy composer uses the main action face for Stop', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final action = find.byKey(const Key('input-bar-action'));
    final glyph = find.descendant(
      of: action,
      matching: find.byIcon(LucideIcons.square600),
    );
    final face = find.descendant(
      of: action,
      matching: find.byType(AnimatedContainer),
    );
    final field = find.byType(TextField);
    var cancels = 0;
    for (final width in [220.0, 280.0, 375.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      for (final (locale, label) in [('en', 'Stop'), ('zh', '停止')]) {
        Future<void> pump({
          bool disabled = false,
          bool hasTarget = true,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              locale: Locale(locale),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: InputBar(
                  disabled: disabled,
                  streaming: true,
                  onSend: (_) => fail('Stop must not send'),
                  onCancel: hasTarget ? () => cancels++ : null,
                  onOpenQuickActions: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await pump();
        expect(tester.widget<TextField>(field).enabled, isTrue);
        expect(glyph, findsOneWidget);
        expect(tester.getSize(glyph), const Size.square(18));
        expect(find.text(label), findsNothing);
        expect(muiTooltip(label), findsOneWidget);
        expect(find.bySemanticsLabel(label), findsOneWidget);
        final colors = tester.element(action).colors;
        expect(face, findsOneWidget);
        final decoration =
            tester.widget<AnimatedContainer>(face).decoration! as BoxDecoration;
        expect(decoration.color, colors.accent);
        expect(decoration.borderRadius, BorderRadius.circular(19));
        expect(decoration.boxShadow, isNotEmpty);
        expect(IconTheme.of(tester.element(glyph)).color, colors.onAccent);
        final bounds = tester.getRect(action);
        final faceBounds = tester.getRect(face);
        expect(faceBounds.size, const Size.square(38));
        expect(faceBounds.right, bounds.right);
        expect(faceBounds.center.dy, bounds.center.dy);
        expect(bounds.width, greaterThanOrEqualTo(48));
        expect(bounds.height, greaterThanOrEqualTo(48));
        expect(bounds.left, greaterThanOrEqualTo(tester.getRect(field).right));
        expect(bounds.right, lessThanOrEqualTo(width));

        final before = cancels;
        await tester.tapAt(bounds.bottomRight - const Offset(2, 2));
        expect(cancels, before + 1);
        await pump(disabled: true);
        expect(tester.widget<TextField>(field).enabled, isFalse);
        expect(tester.widget<IconButton>(action).onPressed, isNull);
        final disabledFace =
            tester.widget<AnimatedContainer>(face).decoration! as BoxDecoration;
        expect(disabledFace.color, colors.muted.withValues(alpha: 0.3));
        expect(disabledFace.boxShadow, isNull);
        expect(muiTooltip(label), findsOneWidget);
        await tester.tap(action);
        await pump(hasTarget: false);
        expect(tester.widget<IconButton>(action).onPressed, isNull);
        await tester.tap(action);
        expect(cancels, before + 1);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('streaming + text uses existing send button for steer', (
    tester,
  ) async {
    String? queued;
    String? sent;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            disabled: false,
            streaming: true,
            onSend: (text) => sent = text,
            onCancel: () {},
            onSetQueued: (text) => queued = text,
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'steer me');
    await tester.pump();
    expect(find.byKey(const Key('input-bar-queue')), findsNothing);
    await tester.tap(find.byKey(const Key('input-bar-action')));
    await tester.pump();
    expect(find.text('Undo'), findsOneWidget);
    expect(find.byKey(const Key('input-bar-inline-stop')), findsOneWidget);
    expect(sent, isNull);
    await tester.pump(const Duration(seconds: 3));

    expect(sent, 'steer me');
    expect(queued, isNull);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '',
    );
  });

  testWidgets('queued preview edits and clears by id', (tester) async {
    String? cleared;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            disabled: false,
            streaming: true,
            queuedMessages: [
              QueuedMsg(
                id: 'q1',
                text: 'queued text',
                editable: true,
                createdAt: DateTime.fromMillisecondsSinceEpoch(1),
              ),
            ],
            onSend: (_) {},
            onCancel: () {},
            onClearQueued: (id) => cleared = id,
          ),
        ),
      ),
    );

    expect(find.text('queued text'), findsOneWidget);
    await tester.tap(find.byKey(const Key('input-bar-queued-preview')));
    await tester.pump();

    expect(cleared, 'q1');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'queued text',
    );
  });

  testWidgets('read-only queued preview has no clear affordance', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            disabled: false,
            streaming: true,
            queuedMessages: [
              QueuedMsg(
                id: 'q1',
                text: 'queued text',
                editable: false,
                createdAt: DateTime.fromMillisecondsSinceEpoch(1),
              ),
            ],
            onSend: (_) {},
            onCancel: () {},
            onClearQueued: (_) {},
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('input-bar-clear-queued')), findsNothing);
    await tester.tap(find.byKey(const Key('input-bar-queued-preview')));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '',
    );
  });

  for (final (width, locale, label) in [
    (220.0, const Locale('en'), 'Stop'),
    (375.0, const Locale('zh'), '停止'),
  ]) {
    testWidgets('Plan 111: streaming draft uses neutral Stop at $width dp', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? sent;
      var cancels = 0;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: InputBar(
              disabled: false,
              streaming: true,
              onSend: (text) => sent = text,
              onCancel: () => cancels++,
            ),
          ),
        ),
      );

      final field = find.byType(TextField);
      final stop = find.byKey(const Key('input-bar-inline-stop'));
      await tester.enterText(field, 'quick follow-up');
      await tester.pumpAndSettle();
      final send = find.byKey(const Key('input-bar-action'));
      expect(
        find.descendant(of: send, matching: find.byIcon(LucideIcons.send600)),
        findsOneWidget,
      );
      final bounds = tester.getRect(stop);
      final fieldRect = tester.getRect(field);
      final decorations = tester
          .widgetList<Container>(
            find.descendant(of: stop, matching: find.byType(Container)),
          )
          .map((widget) => widget.decoration)
          .whereType<BoxDecoration>()
          .toList();
      debugPrint(
        'Plan 111 draft width=$width: stop=${bounds.size}, '
        'field=${fieldRect.width}dp, bar=${tester.getSize(find.byType(InputBar)).height}dp, '
        'backgrounds=${decorations.map((decoration) => decoration.color).toList()}, '
        'borders=${decorations.map((decoration) => decoration.border).toList()}',
      );
      expect(decorations, isEmpty);
      expect(bounds.size, const Size.square(48));
      expect(bounds.left, greaterThan(tester.getRect(send).right));
      expect(bounds.right, lessThanOrEqualTo(width));
      expect(fieldRect.width, greaterThan(28)); // More than the text padding.
      expect(muiTooltip(label), findsOneWidget);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      final glyph = find.descendant(
        of: stop,
        matching: find.byIcon(LucideIcons.square600),
      );
      expect(tester.getSize(glyph), const Size.square(18));
      final button = tester.widget<IconButton>(stop);
      expect(
        button.style?.foregroundColor?.resolve({}),
        tester.element(stop).colors.text,
      );
      final surface = tester.widget<Material>(
        find.descendant(of: stop, matching: find.byType(Material)),
      );
      expect(surface.color, anyOf(isNull, Colors.transparent));
      expect(surface.elevation, 0);
      expect((surface.shape as OutlinedBorder).side, BorderSide.none);

      await tester.tapAt(bounds.bottomRight - const Offset(2, 2));
      expect(cancels, 1);
      expect(sent, isNull);
      expect(
        tester.widget<TextField>(field).controller?.text,
        'quick follow-up',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 3));
      expect(sent, 'quick follow-up');
      expect(cancels, 1);
      await pumpBar(tester, disabled: false, streaming: false);
      await tester.pumpAndSettle();
      expect(stop, findsNothing);
      expect(find.byIcon(LucideIcons.square600), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tap fires onOpenQuickActions', (tester) async {
    var tapped = 0;
    await pumpBar(
      tester,
      disabled: false,
      streaming: false,
      onOpenQuickActions: () => tapped++,
    );
    await tester.tap(find.byKey(const Key('input-bar-quick-actions')));
    await tester.pump();
    expect(tapped, 1);
  });

  testWidgets('quick actions button stays collapsed when callback is null', (
    tester,
  ) async {
    // The button is always mounted now (so it can animate in/out); with no
    // handler `show` is false, so it collapses to zero width — hidden, but in
    // the tree. Same "hidden" contract as the typing/disabled/streaming cases.
    await pumpBar(tester, disabled: false, streaming: false);
    await tester.pumpAndSettle();
    expectCollapsed(tester);
  });

  // Hardware keyboard (iPad keyboard case): plain Enter SENDS, Shift+Enter
  // inserts a newline. Touch behaviour is unaffected (soft Enter = newline via
  // performAction, send via the button).
  testWidgets('hardware Enter sends; Shift+Enter inserts a newline', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            disabled: false,
            streaming: false,
            onSend: sent.add,
            onCancel: () {},
          ),
        ),
      ),
    );

    final field = find.byType(TextField);
    await tester.enterText(field, 'hello');
    await tester.pump();

    // Plain Enter starts the same undo window as the paper plane.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Undo'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    expect(sent, ['hello']);
    expect(
      tester.widget<TextField>(field).controller!.text,
      isEmpty,
      reason: 'submit clears the field',
    );

    // Shift+Enter → newline, NOT a send.
    await tester.enterText(field, 'line1');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(sent, ['hello'], reason: 'shift+enter must not send');
    expect(
      tester.widget<TextField>(field).controller!.text,
      'line1\n',
      reason: 'shift+enter inserts a newline at the caret',
    );
  });

  // While there is no content, hardware Enter does nothing while streaming.
  testWidgets('hardware Enter does nothing while streaming with empty text', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            disabled: false,
            streaming: true,
            onSend: sent.add,
            onCancel: () {},
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent, isEmpty);
  });
}
