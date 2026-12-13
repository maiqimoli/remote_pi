import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/home/widgets/quota_sparkline.dart';
import 'package:app/ui/home/widgets/session_tile.dart' show quotaSuffix;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// plan/77 — the tile quota suffix and the sheet trend summary are localized
/// through arb keys (no more `localeName.startsWith('zh')` branching), with
/// magnitude folding delegated to `NumberFormat.compact`.

AppLocalizations _l10n(String locale) => lookupAppLocalizations(Locale(locale));

String? _suffixFor(AppLocalizations l10n, QuotaSnapshot? q) => quotaSuffix(l10n, q);

QuotaSnapshot _quota({
  num? remaining = 360000000,
  num? total = 500000000,
  String? unit = 'tokens',
  String? window = 'month',
  QuotaTrend? trend,
}) =>
    QuotaSnapshot(
      remaining: remaining,
      total: total,
      unit: unit,
      window: window,
      trend: trend,
    );

Widget _host(AppLocalizations l10n, Widget child) => MaterialApp(
      locale: Locale(l10n.localeName),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (ctx) => child),
    );

/// Renders the tile subtitle for [q] by driving the same entry point the
/// session tile uses (`SessionTile` is private-ish; we assert on the rendered
/// text instead so the test survives widget refactors).
Future<String?> _renderTileLabel(WidgetTester tester, String locale, QuotaSnapshot? q) async {
  String? text;
  await tester.pumpWidget(_host(lookupAppLocalizations(Locale(locale)), Text(
    _suffixFor(lookupAppLocalizations(Locale(locale)), q) ?? '<null>',
    key: const Key('probe'),
  )));
  text = (tester.widget<Text>(find.byKey(const Key('probe')))).data;
  return text == '<null>' ? null : text;
}

void main() {
  group('tile quota suffix (plan/77)', () {
    test('folds tokens per locale with NumberFormat.compact', () {
      expect(_suffixFor(_l10n('en'), _quota()), '360M left/mo');
      expect(_suffixFor(_l10n('zh'), _quota()), '剩3.6亿/月');
    });

    test('keeps the prompt unit inside the localized value', () {
      expect(
        _suffixFor(_l10n('en'), _quota(remaining: 120, total: 500, unit: 'prompts', window: 'day')),
        '120 prompts left/d',
      );
      expect(
        _suffixFor(_l10n('zh'), _quota(remaining: 120, total: 500, unit: 'prompts', window: 'day')),
        '剩120次/日',
      );
    });

    test('covers every window value and the unknown-window fallback', () {
      expect(_suffixFor(_l10n('en'), _quota(window: '5h')), '360M left/5h');
      expect(_suffixFor(_l10n('en'), _quota(window: 'plan')), '360M left plan');
      expect(_suffixFor(_l10n('zh'), _quota(window: 'plan')), '剩3.6亿 套餐');
      expect(_suffixFor(_l10n('en'), _quota(window: 'quarter')), '360M left');
    });

    test('renders nothing when the remaining amount is unknown', () {
      expect(_suffixFor(_l10n('en'), null), isNull);
      expect(_suffixFor(_l10n('en'), _quota(remaining: null)), isNull);
    });

    testWidgets('tile label text is locale-driven end to end', (tester) async {
      expect(await _renderTileLabel(tester, 'en', _quota()), '360M left/mo');
      expect(await _renderTileLabel(tester, 'zh', _quota()), '剩3.6亿/月');
    });
  });

  group('trend summary (plan/77)', () {
    QuotaSnapshot withTrend(List<double> pct, {double? span}) => _quota(
          trend: QuotaTrend(span: span, pct: pct),
        );

    test('localizes the span unit only', () {
      final hourly = withTrend([100, 85, 70.3], span: 3600);
      expect(trendSummary(_l10n('en'), hourly), '3h · 100% → 70% · −29.7%');
      expect(trendSummary(_l10n('zh'), hourly), '3小时 · 100% → 70% · −29.7%');

      final daily = withTrend([100, 70], span: 12 * 3600);
      expect(trendSummary(_l10n('en'), daily), '1d · 100% → 70% · −30.0%');
      expect(trendSummary(_l10n('zh'), daily), '1天 · 100% → 70% · −30.0%');

      final seconds = withTrend([100, 90], span: 15);
      expect(trendSummary(_l10n('zh'), seconds), '30秒 · 100% → 90% · −10.0%');
    });

    test('omits the span when it is unknown or non-positive', () {
      expect(trendSummary(_l10n('en'), withTrend([100, 80])), '100% → 80% · −20.0%');
      expect(trendSummary(_l10n('en'), withTrend([100, 80], span: 0)), '100% → 80% · −20.0%');
    });

    test('drops the delta marker when the trend is flat', () {
      expect(trendSummary(_l10n('en'), withTrend([70, 70], span: 3600)), '2h · 70% → 70%');
      expect(
        trendSummary(_l10n('en'), withTrend([70, 70.02], span: 3600)),
        '2h · 70% → 70%',
      );
    });

    test('returns null without a usable trend', () {
      expect(trendSummary(_l10n('en'), null), isNull);
      expect(trendSummary(_l10n('en'), _quota()), isNull);
      expect(trendSummary(_l10n('en'), withTrend([42])), isNull);
    });
  });
}