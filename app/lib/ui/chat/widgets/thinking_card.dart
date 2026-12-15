import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';

///LOCAL(patch): shared "💭 思考流" presentation — dark tinted card with muted
/// (non-italic) text so reasoning is visually distinct from the markdown
/// body. Used by StreamingBubble (live, capped + tail-following) and
/// AssistantBubble (finalized/history rows).
class ThinkingCard extends StatefulWidget {
  final String text;

  /// Live streaming mode: caps height and follows the tail as deltas land.
  final bool live;

  const ThinkingCard(this.text, {super.key, this.live = false});

  @override
  State<ThinkingCard> createState() => _ThinkingCardState();
}

class _ThinkingCardState extends State<ThinkingCard> {
  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant ThinkingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.live && widget.text.length != oldWidget.text.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final body = TextStyle(
      fontSize: 13,
      height: 1.45,
      color: colors.muted2,
      // Explicitly NOT italic (user preference) — the card chrome alone
      // separates reasoning from the body.
      fontStyle: FontStyle.normal,
    );
    // LOCAL(20261215): native text selection for the reasoning body
    // (copy/cut/select-all/paste); the 💭 prefix is a separate widget
    // outside the selection area.
    final content = SelectableText(
      widget.text,
      showCursor: false,
      style: body,
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: dark
            ? Colors.white.withValues(alpha: 0.09)
            : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: dark ? Colors.white.withValues(alpha: 0.14) : Colors.black12,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('💭', style: TextStyle(fontSize: 12)),
              const SizedBox(width: 5),
              Text(
                AppLocalizations.of(context)!.thinkingLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  // muted2 — one step brighter than body-muted: the label
                  // must stay legible on the tinted card at 11-12px.
                  color: colors.muted2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (widget.live)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                controller: _scroll,
                child: content,
              ),
            )
          else
            content,
        ],
      ),
    );
  }
}
