import 'package:app/data/sync/unread_store.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Subagent marker: rooms registered by fabric-derived agents (fabricagent-*)
/// get a visible robot badge so transient workers are identifiable at a glance.
String _badge(String name) =>
    name.startsWith('fabricagent') ? '\u{1F916} $name' : name;

/// A row in the Home list.
///
/// Keeps the avatar/unread badge and a one-line name, presence and model.
class SessionTile extends StatelessWidget {
  final PeerRecord peer;

  /// `true` when the room is announced live on the relay AND the
  /// relay itself is reachable. Drives the green status indicator.
  final bool isLive;

  /// `true` when the WS to the relay is currently retrying / down.
  /// Overrides `isLive` and renders an amber "reconnecting" indicator —
  /// the app has no fresh signal on any room right now.
  final bool isReconnecting;

  /// Plan-18 follow-up — `true` when the agent in this room is
  /// currently producing a response. Highest-priority colour (blue).
  final bool isWorking;
  final RoomInfo? room;
  final UnreadRecord? unread;
  final VoidCallback onOpen;

  /// Plan/tablet — `true` when this is the session shown in the tablet's
  /// detail pane. Paints the accent left-bar + faint fill from the mock.
  /// Always `false` on phone (no persistent selection there).
  final bool isSelected;

  /// Plan-17 follow-up — long-press context menu. Caller wires the
  /// dialog (rename + delete-offline). Optional; when null the tile
  /// only responds to tap.
  final VoidCallback? onLongPress;

  /// Plan/126 — paints a small pin next to the title.
  final bool isPinned;

  const SessionTile({
    super.key,
    required this.peer,
    required this.isLive,
    required this.onOpen,
    this.unread,
    this.room,
    this.isReconnecting = false,
    this.isWorking = false,
    this.isSelected = false,
    this.onLongPress,
    this.isPinned = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      selected: isSelected,
      child: Material(
        color: colors.bg,
        child: InkWell(
          onTap: onOpen,
          onLongPress: onLongPress,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isSelected
                  ? colors.accent.withValues(alpha: 0.06)
                  : colors.bg,
              border: Border(
                left: BorderSide(
                  color: isSelected ? colors.accent : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            child: Padding(
              // Trim the left inset by the 3px accent bar so content stays
              // aligned whether selected or not.
              padding: EdgeInsets.fromLTRB(isSelected ? 15 : 18, 8, 18, 8),
              child: Row(
                children: [
                  // Keep the unread badge pinned to the avatar.
                  _AvatarWithBadge(
                    name: _avatarName(),
                    unread: (unread != null && unread!.count > 0)
                        ? unread
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SessionLine(
                      peer: peer,
                      room: room,
                      isPinned: isPinned,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _PresenceIndicator(
                    room: room,
                    isLive: isLive,
                    isReconnecting: isReconnecting,
                    isWorking: isWorking,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _avatarName() {
    final r = room;
    if (r != null) {
      if (r.name != null && r.name!.isNotEmpty) return _badge(r.name!);
      final cwd = r.cwd;
      if (cwd != null && cwd.isNotEmpty) {
        final segs = cwd.split('/').where((s) => s.isNotEmpty).toList();
        if (segs.isNotEmpty) return segs.last;
      }
    }
    if (peer.nickname?.isNotEmpty == true) return peer.nickname!;
    return peer.sessionName;
  }
}

/// LOCAL(20261113-10) — avatar with the unread count pinned to its
/// top-right corner. Stack must not clip the badge's outward offset.
class _AvatarWithBadge extends StatelessWidget {
  const _AvatarWithBadge({required this.name, required this.unread});

  final String name;
  final UnreadRecord? unread;

  @override
  Widget build(BuildContext context) {
    final record = unread;
    final show = record != null && record.count > 0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _Avatar(name: name),
        if (show)
          Positioned(top: -5, right: -7, child: _UnreadBadge(record: record)),
      ],
    );
  }
}

/// LOCAL(20261113-4/10) — unread count bubble for background-room activity.
/// Round for 1–2 digits, widens to a pill for "99+"; a bg-colored ring +
/// soft shadow keeps it readable where it overlaps the avatar edge.
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.record});

  final UnreadRecord record;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shown = record.count > 99 ? '99+' : '${record.count}';
    return Container(
      height: 18,
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.accent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.bg, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        shown,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.0,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _PresenceIndicator extends StatelessWidget {
  final RoomInfo? room;
  final bool isLive;
  final bool isReconnecting;
  final bool isWorking;
  const _PresenceIndicator({
    required this.room,
    required this.isLive,
    required this.isReconnecting,
    required this.isWorking,
  });

  @override
  Widget build(BuildContext context) {
    // Plan-18 follow-up — 4-state presence. Priority high → low:
    //   working (agent streaming)   → blue
    //   reconnecting (relay down)   → amber
    //   live (relay up + announced) → green
    //   else (cached / offline)     → grey
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    final (color, status) = isWorking
        ? (colors.working, l10n.statusWorking)
        : isReconnecting
        ? (colors.warning, l10n.statusReconnecting)
        : isLive
        ? (colors.success, l10n.statusOnline)
        : (colors.muted, l10n.statusOfflinePill);
    // Plan 122 — hosting mode supplies the shape, presence supplies the color.
    final (icon, mode) = switch ((room?.supervised, room?.runMode)) {
      (true, _) => (LucideIcons.serverCog, l10n.tileRunModeSupervised),
      (_, 'headless') => (LucideIcons.server, l10n.tileRunModeHeadless),
      (_, 'tui') => (LucideIcons.squareTerminal, l10n.tileRunModeTui),
      // Use the generic glyph without describing the mode as TUI.
      _ => (LucideIcons.squareTerminal, null),
    };
    final label = mode == null ? status : '$mode\n$status';
    return Semantics(
      label: label,
      child: Tooltip(
        message: label,
        triggerMode: TooltipTriggerMode.manual,
        excludeFromSemantics: true,
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}

class _SessionLine extends StatelessWidget {
  final PeerRecord peer;
  final RoomInfo? room;
  final bool isPinned;
  const _SessionLine({
    required this.peer,
    required this.room,
    this.isPinned = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final r = room;
    // Title preference: explicit room.name → cwd basename → peer
    // nickname → session name.
    final String title;
    if (r != null) {
      if (r.name != null && r.name!.isNotEmpty) {
        title = _badge(r.name!);
      } else if (r.cwd != null && r.cwd!.isNotEmpty) {
        final segs = r.cwd!.split('/').where((s) => s.isNotEmpty).toList();
        title = segs.isNotEmpty ? segs.last : r.cwd!;
      } else if (peer.nickname?.isNotEmpty == true) {
        title = peer.nickname!;
      } else {
        title = peer.sessionName;
      }
    } else {
      title = peer.nickname?.isNotEmpty == true
          ? peer.nickname!
          : peer.sessionName;
    }

    final l10n = AppLocalizations.of(context)!;
    final model = r?.model;
    final instance = r?.instance;
    final quota = quotaSuffix(l10n, r?.quota);
    final details = [
      if (model != null && model.isNotEmpty) ...[
        model,
        if (instance != null && instance.isNotEmpty) 'P$instance',
      ],
      ?quota,
    ];
    final label = details.join(' · ');

    return Row(
      children: [
        if (isPinned) ...[
          Icon(LucideIcons.pin, size: 12, color: colors.accent),
          const SizedBox(width: 4),
        ],
        Flexible(
          flex: 3,
          child: Tooltip(
            message: label.isEmpty
                ? '$title\n${l10n.lastPaired(_relativeTime(l10n, peer.pairedAt))}'
                : title,
            // Hover exposes the full value without intercepting the row menu.
            triggerMode: TooltipTriggerMode.manual,
            excludeFromSemantics: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.typo.sansBody.copyWith(
                color: colors.text,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        if (label.isNotEmpty) ...[
          const SizedBox(width: 8),
          Flexible(
            flex: 2,
            child: Tooltip(
              message: label,
              triggerMode: TooltipTriggerMode.manual,
              excludeFromSemantics: true,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.typo.monoSmall.copyWith(color: colors.accent),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// plan/73 — compact remaining-quota label, or null when unknown.
/// `剩3.6亿/月` (zh) / `360M left/mo` (en).
///
/// Magnitude folding is delegated to [NumberFormat.compact] so each locale
/// gets its own units (万/亿, K/M/B, …) for free; the arb entries only carry
/// the wording and word order (`quotaLabel`, `quotaValuePrompts`,
/// `quotaWindow*`). That keeps this function free of `localeName` branches.
String? quotaSuffix(AppLocalizations l10n, QuotaSnapshot? q) {
  final r = q?.remaining;
  if (r == null) return null;
  final amount = NumberFormat.compact(locale: l10n.localeName).format(r);
  final value = q!.unit == 'prompts' ? l10n.quotaValuePrompts(amount) : amount;
  final window = switch (q.window) {
    'month' => l10n.quotaWindowMonth,
    'day' => l10n.quotaWindowDay,
    '5h' => l10n.quotaWindow5h,
    'plan' => l10n.quotaWindowPlan,
    _ => '',
  };
  return l10n.quotaLabel(value, window);
}

class _Avatar extends StatelessWidget {
  final String name;
  const _Avatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final initial = _initial(name);
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surface,
        border: Border.all(color: colors.border),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: colors.accent,
          fontFamily: kMonoFamily,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

String _initial(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '?';
  return trimmed.characters.first.toUpperCase();
}

String _relativeTime(AppLocalizations l10n, String isoUtc) {
  final parsed = DateTime.tryParse(isoUtc);
  if (parsed == null) return isoUtc;
  final now = DateTime.now().toUtc();
  final diff = now.difference(parsed);
  if (diff.inSeconds < 60) return l10n.justNow;
  if (diff.inMinutes < 60) return l10n.minutesAgo(diff.inMinutes);
  if (diff.inHours < 24) return l10n.hoursAgo(diff.inHours);
  if (diff.inDays < 30) return l10n.daysAgo(diff.inDays);
  return isoUtc.substring(0, 10);
}
