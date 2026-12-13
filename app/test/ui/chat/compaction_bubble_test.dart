// Plan/32 — the compaction system bubble renders the label, the recap summary
// and the reclaimed token count (distinct from user/assistant bubbles).

import 'package:app/domain/session_state.dart';
import 'package:app/ui/chat/widgets/message_bubble.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    CompactionMsg msg, {
    bool dark = false,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: dark ? buildDarkTheme() : buildLightTheme(),
        home: Scaffold(body: CompactionBubble(msg)),
      ),
    );
  }

  testWidgets('confirmed compaction retains its own label and green check', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final dark in [false, true]) {
      final colors = dark ? AppColors.dark : AppColors.light;
      await pump(
        tester,
        const CompactionMsg(
          id: 'c1',
          summary: 'Recapped the long thread',
          tokensBefore: 12000,
        ),
        dark: dark,
      );
      await tester.pumpAndSettle();

      expect(find.text('Context compacted'), findsOneWidget);
      expect(find.text('Recapped the long thread'), findsOneWidget);
      expect(find.text('~12000 tokens'), findsOneWidget);
      final check = find.byIcon(LucideIcons.check);
      expect(tester.widget<Icon>(check).color, colors.success);
      expect(
        find.ancestor(
          of: check,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border ==
                    Border.all(color: colors.success),
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('omits the token line when tokensBefore is null', (tester) async {
    await pump(tester, const CompactionMsg(id: 'c2', summary: 'done'));

    expect(find.text('Context compacted'), findsOneWidget);
    expect(find.text('done'), findsOneWidget);
    expect(find.textContaining('tokens'), findsNothing);
  });
}
