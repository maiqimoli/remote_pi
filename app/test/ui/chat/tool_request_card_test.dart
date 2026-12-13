import 'package:app/l10n/app_localizations.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/ui/chat/widgets/tool_request_card.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(
  Widget child, {
  bool dark = true,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  theme: dark ? buildDarkTheme() : buildLightTheme(),
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

const _bashTool = ToolEvent(
  id: 'tc1',
  toolCallId: 'tc1',
  tool: 'Bash',
  args: {'command': 'ls -la'},
);

const _editToolWithHunk = ToolEvent(
  id: 'tc2',
  toolCallId: 'tc4',
  tool: 'edit',
  args: {
    'path': 'app/test/ui/chat/tool_request_card_test.dart',
    'hunks': [
      {
        'lines': [
          {'kind': 'context', 'oldLine': 16, 'newLine': 16, 'text': 'args: {'},
          {'kind': 'remove', 'oldLine': 17, 'text': "  tool: 'Edit',"},
          {'kind': 'add', 'newLine': 17, 'text': "  tool: 'edit',"},
          {'kind': 'context', 'oldLine': 18, 'newLine': 18, 'text': '},'},
        ],
      },
    ],
  },
);

void main() {
  group('ToolRequestCard (informational)', () {
    testWidgets('shows tool name and command', (tester) async {
      await tester.pumpWidget(_wrap(const ToolRequestCard(tool: _bashTool)));
      expect(find.text('BASH'), findsOneWidget);
      expect(find.text('ls -la'), findsOneWidget);
    });

    testWidgets('edit renders rich hunks with context lines', (tester) async {
      await tester.pumpWidget(
        _wrap(const ToolRequestCard(tool: _editToolWithHunk)),
      );

      expect(
        find.textContaining('   16 args: {', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining("-  17   tool: 'Edit',", findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining("+  17   tool: 'edit',", findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('   18 },', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('pending state shows RUNNING and no Allow/Deny buttons', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const ToolRequestCard(tool: _bashTool)));
      expect(find.text('RUNNING'), findsOneWidget);
      expect(find.text('Allow'), findsNothing);
      expect(find.text('Deny'), findsNothing);
      expect(find.textContaining('s'), findsAny); // no '60s' countdown
      expect(find.textContaining('60s'), findsNothing);
    });

    for (final (locale, label) in [
      (const Locale('en'), 'DONE'),
      (const Locale('zh'), '完成'),
    ]) {
      testWidgets('completed has only the header (${locale.languageCode})', (
        tester,
      ) async {
        await tester.pumpWidget(
          _wrap(
            ToolRequestCard(
              tool: _bashTool.copyWith(status: ToolEventStatus.completed),
            ),
            locale: locale,
          ),
        );
        expect(find.text(label), findsOneWidget);
        expect(find.text('✓ $label'), findsNothing);
        expect(find.text('ls -la'), findsOneWidget);

        final card = tester.getRect(find.byType(ToolRequestCard));
        final code = tester.getRect(
          find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color ==
                    AppColors.dark.codeBg,
          ),
        );
        // Only the frame's uniform padding should remain below the code.
        expect(card.bottom - code.bottom, closeTo(code.left - card.left, 0.01));
      });
    }

    testWidgets('denied state shows DENIED label', (tester) async {
      const denied = ToolEvent(
        id: 'tc1',
        toolCallId: 'tc1',
        tool: 'Bash',
        args: {'command': 'ls'},
        status: ToolEventStatus.denied,
        error: 'user denied',
      );
      await tester.pumpWidget(_wrap(const ToolRequestCard(tool: denied)));
      expect(find.text('DENIED'), findsOneWidget);
    });

    testWidgets('allowed state shows RUNNING (still in flight)', (
      tester,
    ) async {
      const allowed = ToolEvent(
        id: 'tc1',
        toolCallId: 'tc1',
        tool: 'Bash',
        args: {'command': 'ls'},
        status: ToolEventStatus.allowed,
      );
      await tester.pumpWidget(_wrap(const ToolRequestCard(tool: allowed)));
      expect(find.text('RUNNING'), findsOneWidget);
      expect(find.text('Allow'), findsNothing);
    });

    // Plan/32 — the status color drives the header, frame and any outcome.
    Color? labelColor(WidgetTester tester, String text) =>
        tester.widget<Text>(find.text(text)).style?.color;

    for (final dark in [false, true]) {
      testWidgets(
        'tool results keep explicit outcomes and themed frames (${dark ? 'dark' : 'light'})',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(375, 720));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final colors = dark ? AppColors.dark : AppColors.light;
          for (final (status, color, label, outcome) in [
            (ToolEventStatus.completed, colors.success, 'DONE', null),
            (
              ToolEventStatus.failed,
              colors.error,
              'FAILED',
              '✗ command failed: exit 1',
            ),
            (ToolEventStatus.denied, colors.muted, 'DENIED', '✗ user denied'),
          ]) {
            await tester.pumpWidget(
              _wrap(
                ToolRequestCard(
                  tool: _bashTool.copyWith(
                    status: status,
                    error: switch (status) {
                      ToolEventStatus.failed => 'command failed: exit 1',
                      ToolEventStatus.denied => 'user denied',
                      _ => null,
                    },
                  ),
                ),
                dark: dark,
              ),
            );
            expect(find.text(label), findsOneWidget);
            expect(labelColor(tester, label), color);
            if (outcome != null) expect(labelColor(tester, outcome), color);
            final framed = find.descendant(
              of: find.byType(ToolRequestCard),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is DecoratedBox &&
                    widget.decoration is BoxDecoration &&
                    (widget.decoration as BoxDecoration).border ==
                        Border.all(color: color),
              ),
            );
            expect(framed, findsOneWidget);
            final fill =
                (tester.widget<DecoratedBox>(framed).decoration
                        as BoxDecoration)
                    .color;
            expect(
              fill,
              status == ToolEventStatus.denied
                  ? colors.surface
                  : Color.alphaBlend(
                      color.withValues(alpha: 0.08),
                      colors.surface,
                    ),
            );
            expect(find.text('✓ DONE'), findsNothing);
            expect(tester.takeException(), isNull);
          }
        },
      );
    }

    testWidgets('pending still has the distinct running marker', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const ToolRequestCard(tool: _bashTool)));
      expect(labelColor(tester, '⏳ RUNNING'), AppColors.dark.accent);
    });
  });
}
