import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/chat/widgets/agent_markdown.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

void main() {
  testWidgets(
    'GFM table header band renders dark (no light surfaceContainerHighest)',
    (tester) async {
      const md =
          '''
| 日期 | 广告收入 | 其中激励 | UV | 当晚新文 |
|---|---|---|---|---|
| 11/08 | 59.60 | 0.00 | 381 | （断更日） |
| 11/11 | 119.94 新高 | 0.00 | 904 新高 | 2813 |
''';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            backgroundColor: Colors.black,
            body: AgentMarkdown(md),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The package paints the header row with
      // Theme.of(context).colorScheme.surfaceContainerHighest
      // (markdown_component.dart:1153) and borders with onSurface. Assert the
      // scheme the markdown subtree resolves to is fully dark — no Material
      // light default (#E6E0E9) leaking into unset slots.
      final ctx = tester.element(find.byType(AgentMarkdown).first);
      final cs = Theme.of(ctx).colorScheme;
      for (final c in [
        cs.surfaceContainerHighest,
        cs.surfaceContainerHigh,
        cs.surfaceContainer,
        cs.surfaceContainerLow,
        cs.surfaceContainerLowest,
      ]) {
        expect(
          c.computeLuminance() < 0.2,
          isTrue,
          reason: 'found light surface $c — unset ColorScheme slot leak',
        );
      }
      expect(cs.onSurface.computeLuminance(), greaterThan(0.5),
          reason: 'table borders paint with onSurface — must stay light-on-dark');
      // LOCAL: tables are rendered by our custom tableBuilder now (no
      // colorScheme dependency). Verify the rendered Table uses app-palette
      // colors: header band = surface (#121216), borders = border (#2A2A30).
      final table = tester.widget<Table>(find.byType(Table).first);
      expect(table.border?.top.color, const Color(0xFF2A2A30));
      final headerRow = table.children.first;
      expect(
        (headerRow.decoration! as BoxDecoration).color,
        const Color(0xFF121216),
        reason: 'header band must be the dark surface, not light default',
      );
      // Heading clamp: resolve from INSIDE the GptMarkdownTheme wrapper (the
      // package components are below it — resolving from AgentMarkdown's own
      // element would hit the fallback _fromTheme and see Material headline).
      final inner = tester.element(
        find
            .descendant(of: find.byType(AgentMarkdown), matching: find.byType(GptMarkdown))
            .first,
      );
      final theme = GptMarkdownTheme.of(inner);
      expect(theme.h1?.fontSize, lessThanOrEqualTo(18));
      expect(theme.h2?.fontSize, lessThanOrEqualTo(17));
    },
  );
}
