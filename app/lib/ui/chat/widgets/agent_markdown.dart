import 'dart:async';

import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

/// Plan/32b — renders the agent's Markdown reply (GFM + code) themed to the
/// app's dark/mono look. Links open in the system browser (url_launcher);
/// code blocks get a copy button. Tolerant of partial markdown so it can also
/// drive the live streaming bubble.
class AgentMarkdown extends StatelessWidget {
  const AgentMarkdown(this.data, {super.key, this.selectable = false});

  final String data;

  /// Wrap in a [SelectionArea] so prose/code can be selected + copied. Off for
  /// the streaming bubble (content changes every frame).
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    //LOCAL(fix): clamp heading styles — the package derives h1..h6 from
    //Material's headline typography (57px+), which dwarfed the chat body.
    //Chat-scale headings: body size + a step, bold, heading color (orange —
    //matches the pi CLI terminal theme), mono family to match the room.
    final base = typo.mono.fontSize ?? 13;
    TextStyle heading(double size, FontWeight w) => typo.mono.copyWith(
      fontSize: size,
      fontWeight: w,
      // LOCAL(20261113): dedicated orange token (was colors.text — all-white
      // headings looked flat vs the desktop terminal).
      color: colors.heading,
      height: 1.4,
    );
    final gptTheme = GptMarkdownThemeData(
      brightness: Theme.of(context).brightness,
      h1: heading(base + 4, FontWeight.w700),
      h2: heading(base + 3, FontWeight.w700),
      h3: heading(base + 2, FontWeight.w700),
      h4: heading(base + 1, FontWeight.w600),
      h5: heading(base, FontWeight.w600),
      h6: heading(base, FontWeight.w600),
      linkColor: colors.accent,
      hrLineColor: colors.border,
    );
    final markdown = GptMarkdown(
      data,
      style: typo.mono,
      onLinkTap: (url, _) => _openLink(context, url),
      // Inline `code` — subtle highlight, keeps the baseline. Span form:
      // selectable, wraps on the baseline (highlightBuilder was deprecated).
      inlineCodeBuilder: (context, code, style, codeStyle) => CodeTextSpan(
        text: code,
        style: typo.mono.copyWith(
          color: colors.highlight,
          backgroundColor: colors.codeBg,
        ),
        codeStyle: codeStyle.copyWith(
          color: colors.highlight,
          backgroundColor: colors.codeBg,
        ),
      ),
      // Fenced ``` blocks — dark card + copy button.
      codeBuilder: (context, name, code, closed) =>
          _CodeBlock(language: name, code: code),
      //LOCAL(fix): GFM tables — the package paints the header band with
      //colorScheme.surfaceContainerHighest and borders with onSurface; unset
      //slots leaked Material's LIGHT defaults (white band + invisible white
      //text on dark). Take over table rendering entirely so the look no
      //longer depends on ColorScheme completeness.
      tableBuilder: _buildTable,
    );
    return GptMarkdownTheme(
      gptThemeData: gptTheme,
      child: selectable ? SelectionArea(child: markdown) : markdown,
    );
  }

  /// LOCAL — dark GFM table: header band = surface, borders/text/band all
  /// from the app palette (no colorScheme lookups).
  static Widget _buildTable(
    BuildContext context,
    List<CustomTableRow> rows,
    TextStyle textStyle,
    GptMarkdownConfig config,
  ) {
    final colors = context.colors;
    final typo = context.typo;
    final base = typo.mono.fontSize ?? 13;
    final body = typo.mono.copyWith(fontSize: base, height: 1.35);
    final head = typo.mono.copyWith(
      fontSize: base,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: colors.muted2,
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        border: TableBorder.all(width: 1, color: colors.border),
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final row in rows)
            TableRow(
              decoration: BoxDecoration(
                color: row.isHeader ? colors.surface : null,
              ),
              children: [
                for (final field in row.fields)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    child: Text(
                      field.data,
                      textAlign: field.alignment,
                      textDirection: config.textDirection,
                      style: row.isHeader ? head : body,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  static Future<void> _openLink(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        messenger?.showSnackBar(SnackBar(content: Text("Couldn't open $url")));
      }
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text("Couldn't open $url")));
    }
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.language, required this.code});

  final String language;
  final String code;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: colors.codeBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language.isEmpty ? 'code' : language,
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 10,
                      color: colors.muted,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                _CopyButton(code: code),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Text(
              code,
              style: typo.mono.copyWith(color: colors.text, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.code});

  final String code;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return IconButton(
      key: const Key('code-copy'),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      iconSize: 15,
      splashRadius: 16,
      tooltip: 'Copy code',
      onPressed: _copy,
      icon: Icon(
        _copied ? LucideIcons.check : LucideIcons.copy,
        color: _copied ? colors.success : colors.muted,
      ),
    );
  }
}
