import 'dart:async';

import 'package:app/data/platform/device_display_name.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/chat/widgets/agent_markdown.dart';
import 'package:app/ui/chat/widgets/image_bubble.dart';
import 'package:app/ui/chat/widgets/thinking_card.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

// ---------------------------------------------------------------------------
// UserBubble — right-aligned dark card
// ---------------------------------------------------------------------------

class UserBubble extends StatelessWidget {
  final UserMsg message;
  final VoidCallback? onDelete;

  /// Plan/126 — long-press context menu (copy / quote / retry / delete).
  final VoidCallback? onLongPress;
  const UserBubble(this.message, {super.key, this.onDelete, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    // Plan/24-fix-app-source-of-truth: render the lifecycle stage of
    // the bubble. `pending` (sent over WS, Pi hasn't echoed yet) gets
    // reduced opacity + a small spinner; `failed` (no echo in 15s) gets
    // a red exclamation badge so the user knows to retry.
    // Plan/93: a send the Pi never confirmed keeps its text instead of
    // vanishing — `notSent` (no channel at send time, nothing left the
    // device) and `unconfirmed` (transport was called, no echo in time)
    // get a labelled row whose only action is copying the text back.
    final isPending = message.status == UserMsgStatus.pending;
    final isFailed = message.status == UserMsgStatus.failed;
    final isSteering = message.steering;
    final isUnconfirmed = message.status == UserMsgStatus.unconfirmed;
    final needsCopy = message.status == UserMsgStatus.notSent || isUnconfirmed;
    // An attached image uses a preview link and its own caption.
    final image = message.image;
    final colors = context.colors;
    final typo = context.typo;
    return GestureDetector(
      onLongPress: onLongPress,
      behavior: HitTestBehavior.translucent,
      child: Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Opacity(
              opacity: isPending ? 0.6 : 1.0,
              child: image != null
                  ? ImageBubble(
                      image: image,
                      caption: message.text,
                      isFailed: isFailed,
                    )
                  : Container(
                      decoration: BoxDecoration(
                        color: colors.userBubble,
                        borderRadius: BorderRadius.circular(12),
                        border: isFailed
                            ? Border.all(color: colors.error, width: 1)
                            : null,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 10,
                      ),
                      // LOCAL(20261215): restore native text selection —
                      // the platform toolbar (copy/cut/select-all/paste) is
                      // the copy affordance; the custom 复制/引用 menu was
                      // removed per device feedback.
                      child: SelectableText(
                        message.text,
                        showCursor: false,
                        style: typo.sansBody.copyWith(color: colors.text),
                      ),
                    ),
            ),
            if (isPending ||
                isSteering ||
                isFailed ||
                needsCopy ||
                message.ts != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Plan/93 — messages sent from this App say which
                        // device sent them. The name is Flexible and the time
                        // is not, so a long name can never push the time out.
                        if (message.localOrigin && message.ts != null) ...[
                          const Flexible(child: _DeviceName()),
                          Text(
                            ' · ',
                            style: TextStyle(fontSize: 11, color: colors.muted),
                          ),
                        ],
                        if (message.ts != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              '${message.ts!.hour.toString().padLeft(2, '0')}:${message.ts!.minute.toString().padLeft(2, '0')}',
                              style: TextStyle(
                                fontSize: 11,
                                color: colors.muted,
                              ),
                            ),
                          ),
                        if (isPending || isSteering) ...[
                          SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                              color: colors.muted,
                              strokeWidth: 1.2,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            isSteering ? 'steering…' : 'sending…',
                            style: typo.sansBody.copyWith(
                              color: colors.muted,
                              fontSize: 11,
                            ),
                          ),
                        ] else if (isFailed) ...[
                          //LOCAL(fix): confirmed messages carry `ts` now, which
                          //falls into this else when only the timestamp is
                          //requested — render the red badge for genuine failures
                          //only, never for delivered messages.
                          Icon(
                            LucideIcons.circleAlert,
                            size: 12,
                            color: colors.error,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'not delivered',
                            style: typo.sansBody.copyWith(
                              color: colors.error,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (needsCopy)
                      _SendOutcomeRow(
                        unconfirmed: isUnconfirmed,
                        text: message.text,
                        onDelete: onDelete,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// The local preference overrides the platform name only in this label.
/// Single line: the surrounding Row ellipsizes it before it could push the
/// time out.
class _DeviceName extends StatefulWidget {
  const _DeviceName();

  @override
  State<_DeviceName> createState() => _DeviceNameState();
}

class _DeviceNameState extends State<_DeviceName> {
  @override
  void initState() {
    super.initState();
    // Idempotent: every bubble shares the first read.
    unawaited(DeviceDisplayName.resolve());
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final label = context.select<Preferences, String?>(
      (prefs) => prefs.chatDeviceLabel,
    );
    return ValueListenableBuilder<String?>(
      valueListenable: DeviceDisplayName.name,
      builder: (context, name, _) => Text(
        label ?? name ?? _platformLabel(l),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: context.colors.muted),
      ),
    );
  }
}

String _platformLabel(AppLocalizations l) {
  if (kIsWeb) return l.msgDeviceGeneric;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => l.msgDeviceAndroid,
    TargetPlatform.iOS => l.msgDeviceIos,
    _ => l.msgDeviceGeneric,
  };
}

/// Plan/93 — labelled outcome of a send the Pi never confirmed, plus its only
/// recovery: copying the exact text back. Nothing here sends anything or
/// touches the draft — whether to try again stays with the user.
class _SendOutcomeRow extends StatelessWidget {
  const _SendOutcomeRow({
    required this.unconfirmed,
    required this.text,
    this.onDelete,
  });

  /// True when the transport was called (the Pi may have received the
  /// message); false when the message is known not to have left the device.
  final bool unconfirmed;
  final String text;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final colors = context.colors;
    final tint = unconfirmed ? colors.warning : colors.error;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        border: Border.all(color: tint),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Icon(LucideIcons.circleAlert, size: 12, color: tint),
          Text(
            unconfirmed ? l.msgDeliveryUnconfirmed : l.msgNotSent,
            style: context.typo.sansBody.copyWith(
              color: colors.text,
              fontSize: 11,
            ),
          ),
          // Image-only send: nothing to copy, the bubble keeps the attachment.
          if (text.trim().isNotEmpty) _CopyTextButton(text),
          if (onDelete != null) _DeleteMsgButton(onTap: onDelete!),
        ],
      ),
    );
  }
}

class _CopyTextButton extends StatefulWidget {
  const _CopyTextButton(this.text);

  final String text;

  @override
  State<_CopyTextButton> createState() => _CopyTextButtonState();
}

class _CopyTextButtonState extends State<_CopyTextButton> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final tint = context.colors.accent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _copy,
      child: Semantics(
        button: true,
        excludeSemantics: true,
        label: _copied ? l.msgCopied : l.msgCopyText,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _copied ? LucideIcons.check : LucideIcons.copy,
                size: 12,
                color: tint,
              ),
              const SizedBox(width: 3),
              Text(
                _copied ? l.msgCopied : l.msgCopyText,
                style: TextStyle(fontSize: 11, color: tint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeleteMsgButton extends StatelessWidget {
  const _DeleteMsgButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final tint = context.colors.error;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Semantics(
        button: true,
        excludeSemantics: true,
        label: l.msgDelete,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.trash2, size: 12, color: tint),
              const SizedBox(width: 3),
              Text(l.msgDelete, style: TextStyle(fontSize: 11, color: tint)),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// CompactionBubble — centered system card (plan/32)
// ---------------------------------------------------------------------------

/// A system message distinct from user/assistant: shows that the Pi compacted
/// the context, with the recap summary and the reclaimed token count. Mirrors
/// the TUI's CompactionSummaryMessageComponent.
class CompactionBubble extends StatelessWidget {
  final CompactionMsg message;
  const CompactionBubble(this.message, {super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = message.tokensBefore;
    final summary = message.summary;
    final colors = context.colors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              colors.success.withValues(alpha: 0.08),
              colors.surface,
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.success),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.check, size: 13, color: colors.success),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Context compacted',
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 12,
                        color: colors.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (tokens != null)
                    Text(
                      '~$tokens tokens',
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 11,
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
              if (summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  summary,
                  style: TextStyle(
                    fontFamily: kMonoFamily,
                    fontSize: 12,
                    color: colors.muted2,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AssistantBubble — left-aligned monospace text
// ---------------------------------------------------------------------------

/// Item 5 — collapses very long assistant bodies (prose walls) behind a
/// fade + 展开全文 button, like WeChat/Telegram long messages. Below the
/// threshold the child renders untouched.
class _LongBodyCollapser extends StatefulWidget {
  const _LongBodyCollapser({required this.child, required this.text});

  final Widget child;
  final String text;

  /// ~1500 chars ≈ a 25-line paragraph wall; anything shorter reads fine
  /// inline and must not gain a button.
  static const _collapseChars = 1500;
  static const _collapsedHeight = 280.0;

  @override
  State<_LongBodyCollapser> createState() => _LongBodyCollapserState();
}

class _LongBodyCollapserState extends State<_LongBodyCollapser> {
  bool _expanded = false;

  bool get _needsCollapse => widget.text.length > _LongBodyCollapser._collapseChars;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (!_needsCollapse || _expanded) return widget.child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRect(
          child: SizedBox(
            height: _LongBodyCollapser._collapsedHeight,
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              child: SizedBox(width: double.infinity, child: widget.child),
            ),
          ),
        ),
        IgnorePointer(
          child: Container(
            height: 48,
            transform: Matrix4.translationValues(0, -48, 0),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [colors.bg.withValues(alpha: 0), colors.bg],
              ),
            ),
          ),
        ),
        TextButton.icon(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 4),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(0, 0),
          ),
          onPressed: () => setState(() => _expanded = true),
          icon: Icon(
            Icons.expand_more,
            size: 16,
            color: colors.accent,
          ),
          label: Text(
            AppLocalizations.of(context)!.expandLongMessage,
            style: TextStyle(color: colors.accent, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}

class AssistantBubble extends StatelessWidget {
  final AssistantMsg message;

  /// Show the "Pi · HH:mm" source row (first assistant row of a turn).
  final bool showMeta;

  /// Number of consecutive identical failure notices represented by this row.
  final int failureCount;
  final bool historicalFailure;

  /// Plan/126 — long-press context menu (copy / quote).
  final VoidCallback? onLongPress;
  const AssistantBubble(
    this.message, {
    super.key,
    this.showMeta = false,
    this.failureCount = 1,
    this.historicalFailure = false,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    // Plan/32b — agent output is rendered as Markdown (GFM + code blocks),
    // spanning the FULL content width (the message list already pads 16px on
    // each side) — unlike the user's right-aligned chat bubble, which stays
    // capped. Selectable so prose/code can be copied.
    //LOCAL(patch): finalized reasoning rows ("💭 …" prefix written by the
    // sync layer) render as the dark ThinkingCard so history matches the
    // live streaming presentation instead of blending into the body.
    final text = message.text;
    final colors = context.colors;
    Widget content;
    if (message.failure case final failure?) {
      content = _FailureNotice(
        key: ValueKey((message.id, historicalFailure)),
        historical: historicalFailure,
        failure: failure,
        code: message.failureCode,
        detail:
            message.failureCode == MessageFailureCode.providerError &&
                failure == MessageFailure.providerError
            ? message.failureDetail
            : null,
        count: failureCount,
      );
    } else if (text.startsWith('💭')) {
      content = ThinkingCard(text.replaceFirst(RegExp('^💭\\s*'), ''));
    } else {
      // Plan/126 #4 device finding: AgentMarkdown's SelectionArea registered
      // its long-press recognizer deeper in the hit-test path, so the platform
      // text toolbar won the gesture arena and replaced the context menu — the
      // same conflict that hit UserBubble. The menu's 复制全文 replaces partial
      // selection, matching WeChat/Telegram: one long-press, one menu.
      content = AgentMarkdown(text, selectable: true);
    }
    // Item 5 — prose walls collapse behind 展开全文 (the user's ask: long
    // messages shouldn't force a 30-screen scroll in the middle of chat).
    if (message.failure == null && !text.startsWith('💭')) {
      content = _LongBodyCollapser(child: content, text: text);
    }
    if (!showMeta) {
      return GestureDetector(
        onLongPress: onLongPress,
        behavior: HitTestBehavior.translucent,
        child: SizedBox(width: double.infinity, child: content),
      );
    }
    // Source identity row — labels who produced this turn so foreign
    // content (e.g. cross-session bleed) is easier to tell apart.
    final ts = message.ts;
    return GestureDetector(
      onLongPress: onLongPress,
      behavior: HitTestBehavior.translucent,
      child: SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.modelBadgeBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.modelBadgeBorder),
                ),
                child: Text(
                  'Pi',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: colors.muted2,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
              if (ts != null) ...[
                const SizedBox(width: 6),
                Text(
                  '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}',
                  style: TextStyle(fontSize: 11, color: colors.muted),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          content,
        ],
      ),
      ),
    );
  }
}

class _FailureNotice extends StatefulWidget {
  const _FailureNotice({
    super.key,
    required this.failure,
    required this.code,
    required this.detail,
    required this.count,
    required this.historical,
  });

  final bool historical;
  final MessageFailure failure;
  final MessageFailureCode? code;
  final String? detail;
  final int count;

  @override
  State<_FailureNotice> createState() => _FailureNoticeState();
}

class _FailureNoticeState extends State<_FailureNotice> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l = AppLocalizations.of(context)!;
    final genericProvider = widget.failure == MessageFailure.providerError;
    final provider = widget.failure != MessageFailure.chatError;
    final alertLabel = provider
        ? l.providerGenericFailure
        : l.chatOperationFailure;
    final code = widget.code?.code;
    final reason = switch (widget.failure) {
      MessageFailure.providerRestriction => l.providerRestrictionFailure,
      MessageFailure.providerError =>
        widget.detail ?? l.providerFailureNoReason,
      MessageFailure.chatError => null,
    };
    // Archived details stay expandable but are not an active failure alert.
    final label = widget.historical ? reason ?? alertLabel : alertLabel;
    final summary = switch (widget.failure) {
      MessageFailure.providerRestriction when widget.historical => label,
      MessageFailure.providerRestriction => '$label — $reason',
      MessageFailure.providerError => widget.detail ?? label,
      MessageFailure.chatError when code != null => '$label — $code',
      _ => label,
    };
    final prefix = genericProvider && !widget.historical ? '❗ ' : '';
    final count = widget.count > 1 ? '×${widget.count}' : null;
    final header = Semantics(
      container: true,
      button: true,
      expanded: _expanded,
      label: count == null ? label : '$label $count',
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        child: ExcludeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$prefix${_expanded ? label : summary}',
                  maxLines: _expanded ? null : 1,
                  overflow: _expanded ? null : TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.historical
                        ? colors.muted
                        : genericProvider
                        ? colors.error
                        : colors.text,
                  ),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 8),
                Text(count, style: context.typo.monoSmall),
              ],
              const SizedBox(width: 4),
              Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: colors.muted,
              ),
            ],
          ),
        ),
      ),
    );
    if (!_expanded) return header;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        for (final line in [?code, ?reason])
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(line, style: context.typo.monoSmall),
            ),
          ),
      ],
    );
  }
}
