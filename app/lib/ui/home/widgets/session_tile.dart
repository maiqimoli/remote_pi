import 'package:app/data/sync/unread_store.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';

  /// Subagent marker: rooms registered by fabric-derived agents (fabricagent-*)
  /// get a visible robot badge so transient workers are identifiable at a glance.
  String _badge(String name) =>
      name.startsWith('fabricagent') ? '\u{1F916} $name' : name;


/// A row in the Home list.
///
/// Renders an inline presence dot (plano 12) driven by
/// [ConnectionManager.presenceStream]: green = online, grey = offline,
/// no dot = relay hasn't reported yet.
class SessionTile extends StatelessWidget {
  final PeerRecord peer;
  /// `true` when the room is announced live on the relay AND the
  /// relay itself is reachable. Drives the green dot.
  final bool isLive;
  /// `true` when the WS to the relay is currently retrying / down.
  /// Overrides `isLive` and renders an amber "reconnecting" dot —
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
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.bg,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onLongPress,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isSelected ? colors.accent.withValues(alpha: 0.06) : colors.bg,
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
            padding: EdgeInsets.fromLTRB(isSelected ? 15 : 18, 14, 18, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // LOCAL(20261113-10): unread badge pinned to the avatar's
                // top-right corner (WeChat-style) instead of a trailing pill.
                _AvatarWithBadge(
                  name: _avatarName(),
                  unread: (unread != null && unread!.count > 0) ? unread : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _TitleBlock(peer: peer, room: room),
                ),
                _PresenceDot(
                  isLive: isLive,
                  isReconnecting: isReconnecting,
                  isWorking: isWorking,
                ),
              ],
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

class _PresenceDot extends StatelessWidget {
  final bool isLive;
  final bool isReconnecting;
  final bool isWorking;
  const _PresenceDot({
    required this.isLive,
    required this.isReconnecting,
    this.isWorking = false,
  });

  @override
  Widget build(BuildContext context) {
    // Plan-18 follow-up — 4-state dot. Priority high → low:
    //   working (agent streaming)   → blue
    //   reconnecting (relay down)   → amber
    //   live (relay up + announced) → green
    //   else (cached / offline)     → grey
    final colors = context.colors;
    final Color color = isWorking
        ? colors.working
        : isReconnecting
            ? colors.warning
            : isLive
                ? colors.success
                : colors.muted;
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}

class _TitleBlock extends StatelessWidget {
  final PeerRecord peer;
  final RoomInfo? room;
  const _TitleBlock({required this.peer, required this.room});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final r = room;
    // Title preference: explicit room.name → cwd basename → peer
    // nickname → session name. The cwd path line was dropped on purpose
    // — the tile now shows just title + subtitle (model / paired date).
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
      title =
          peer.nickname?.isNotEmpty == true ? peer.nickname! : peer.sessionName;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.text,
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 3),
        // Subtitle = the Pi-extension's model (when surfaced via
        // `room_announced` / `room_meta_updated`), else the legacy
        // "Last paired" timestamp so the row keeps a stable height.
        Builder(builder: (_) {
          final model = room?.model;
          final hasModel = model != null && model.isNotEmpty;
          final inst = room?.instance;
          final qSuffix = _quotaSuffix(
            AppLocalizations.of(context)!,
            room?.quota,
          );
          final label = hasModel
              ? _truncateModel(model!) +
                  ((inst != null && inst.isNotEmpty)
                      ? ' · P$inst'
                      : '') +
                  (qSuffix != null ? ' · $qSuffix' : '')
              : qSuffix;
          return Text(
            label != null
                ? label
                : AppLocalizations.of(context)!.lastPaired(
                    _relativeTime(AppLocalizations.of(context)!, peer.pairedAt),
                  ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: label != null ? colors.accent : colors.muted,
              fontSize: 12,
              fontFamily: kMonoFamily,
            ),
          );
        }),
      ],
    );
  }
}

/// plan/73 — compact remaining-quota label, or null when unknown.
/// `剩3.6亿/月` (zh) / `360M left/mo` (en). No new arb keys (flutter gen
/// unavailable in this environment); locale switch via localeName.
String? _quotaSuffix(AppLocalizations l10n, QuotaSnapshot? q) {
  final r = q?.remaining;
  if (r == null) return null;
  final zh = l10n.localeName.startsWith('zh');
  String n;
  if (zh) {
    if (r >= 100000000) {
      n = (r / 100000000).toStringAsFixed(1) + '亿';
    } else if (r >= 10000) {
      n = (r / 10000).toStringAsFixed(1) + '万';
    } else {
      n = r.toStringAsFixed(0);
    }
  } else {
    if (r >= 1000000000) {
      n = (r / 1000000000).toStringAsFixed(1) + 'B';
    } else if (r >= 1000000) {
      n = (r / 1000000).toStringAsFixed(1) + 'M';
    } else if (r >= 1000) {
      n = (r / 1000).toStringAsFixed(1) + 'K';
    } else {
      n = r.toStringAsFixed(0);
    }
  }
  final unit = q!.unit == 'prompts' ? (zh ? '次' : ' prompts') : '';
  final win = switch (q.window) {
    'month' => zh ? '/月' : '/mo',
    'day' => zh ? '/日' : '/d',
    '5h' => '/5h',
    'plan' => zh ? ' 套餐' : ' plan',
    _ => '',
  };
  return zh ? '剩$n$unit$win' : '$n$unit$win left';
}

String _truncateModel(String name) =>
    name.length <= 24 ? name : '${name.substring(0, 21)}…';

class _Avatar extends StatelessWidget {
  final String name;
  const _Avatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final initial = _initial(name);
    return Container(
      width: 40,
      height: 40,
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
