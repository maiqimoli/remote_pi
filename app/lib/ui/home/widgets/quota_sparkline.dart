import 'dart:math' as math;

import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart' show QuotaSnapshot;
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';

/// plan/74 W1 — tiny quota sparkline drawn from the Pi's compact trend
/// buckets. Deliberately dependency-free (CustomPainter, no chart lib):
/// the trend is at most 24 points, so an area-fill line is all we need.
class QuotaSparkline extends StatelessWidget {
  /// Bucket percentages (0..100, oldest → newest). Needs >= 2 to be useful.
  final List<double> pct;
  final double height;
  final Color? color;

  const QuotaSparkline({
    super.key,
    required this.pct,
    this.height = 44,
    this.color,
  });

  /// Convenience: build from a snapshot, or null when there is nothing to
  /// draw (fewer than two buckets).
  static QuotaSparkline? maybe(
    QuotaSnapshot? quota, {
    double height = 44,
    Color? color,
  }) {
    final trend = quota?.trend;
    if (trend == null || trend.pct.length < 2) return null;
    return QuotaSparkline(pct: trend.pct, height: height, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final stroke = color ?? colors.accent;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparklinePainter(
          pct: pct,
          stroke: stroke,
          grid: colors.border,
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> pct;
  final Color stroke;
  final Color grid;

  _SparklinePainter({
    required this.pct,
    required this.stroke,
    required this.grid,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (pct.length < 2) return;
    final w = size.width;
    final h = size.height;
    final dx = w / (pct.length - 1);

    // Scale to the series' own range: a 72% → 70% burn-down in a 56px box
    // would otherwise be a 1px flat line. The absolute percentages live in
    // the summary text above the chart, so auto-scaling loses nothing.
    var lo = 100.0;
    var hi = 0.0;
    for (final v in pct) {
      final c = math.max(0.0, math.min(100.0, v));
      if (c < lo) lo = c;
      if (c > hi) hi = c;
    }
    final range = (hi - lo).clamp(2.0, 100.0);
    final mid = (hi + lo) / 2;
    lo = mid - range / 2;
    hi = mid + range / 2;

    final pts = <Offset>[];
    for (var i = 0; i < pct.length; i++) {
      final clamped = math.max(0.0, math.min(100.0, pct[i]));
      final norm = (clamped - lo) / (hi - lo);
      // hi → top, lo → bottom, with 3px padding so the stroke isn't clipped.
      final y = h - norm * (h - 6) - 3;
      pts.add(Offset(i * dx, y));
    }

    // Hairline at the series midpoint, as a visual anchor.
    final hair = Paint()
      ..color = grid.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, h - 0.5), Offset(w, h - 0.5), hair);

    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      line.lineTo(pts[i].dx, pts[i].dy);
    }

    // Soft area fill under the curve.
    final fill = Path.from(line)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [stroke.withValues(alpha: 0.22), stroke.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, 0, w, h)),
    );

    canvas.drawPath(
      line,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // Head marker on the newest bucket.
    canvas.drawCircle(pts.last, 2.6, Paint()..color = stroke);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) =>
      old.stroke != stroke ||
      old.grid != grid ||
      old.pct.length != pct.length ||
      Iterable<int>.generate(pct.length).any((i) => old.pct[i] != pct[i]);
}

/// plan/74 W1 — one-line summary of a trend ("24h · 100% → 70% · −29.5%").
///
/// Only the span unit is localized (`quotaTrendSpan*`); the percentages and
/// the −/+ delta keep the plain mathematical form in every locale, so the
/// line stays language-neutral apart from its unit suffix.
String? trendSummary(AppLocalizations l10n, QuotaSnapshot? quota) {
  final trend = quota?.trend;
  if (trend == null || trend.pct.length < 2) return null;
  final first = trend.pct.first;
  final last = trend.pct.last;
  final delta = last - first;
  final sign = delta > 0.05 ? '+' : (delta < -0.05 ? '−' : '');
  final head = StringBuffer();
  final span = trend.span;
  if (span != null && span > 0) {
    final totalSecs = span * trend.pct.length;
    if (totalSecs >= 86400) {
      head.write(l10n.quotaTrendSpanDays('${(totalSecs / 86400).round()}'));
    } else if (totalSecs >= 3600) {
      head.write(l10n.quotaTrendSpanHours('${(totalSecs / 3600).round()}'));
    } else {
      head.write(l10n.quotaTrendSpanSeconds('${totalSecs.round()}'));
    }
    head.write(' · ');
  }
  head.write('${first.toStringAsFixed(0)}% → ${last.toStringAsFixed(0)}%');
  if (sign.isNotEmpty) head.write(' · $sign${delta.abs().toStringAsFixed(1)}%');
  return head.toString();
}
