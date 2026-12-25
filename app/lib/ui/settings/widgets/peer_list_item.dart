import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// One row in the paired-peers list (Settings).
///
/// - Swipe end-to-start → [onRevokeRequested]. Caller confirms + deletes.
/// - Pencil icon → [onEditNickname].
/// - Title is `peer.nickname` when set, otherwise `peer.sessionName`. When
///   a nickname is present, the original session name appears beneath it
///   in muted style.
///
/// Settings does NOT switch the active peer anymore — Home does that via
/// [Preferences.selectedPeerEpk]. This widget is pure config.
class PeerListItem extends StatelessWidget {
  final PeerRecord peer;
  final Future<bool> Function() onRevokeRequested;
  final VoidCallback onEditNickname;

  /// Item 8: live presence from ConnectionManager (null = unknown).
  final bool? online;

  /// Item 9: the device's current permission tier (null = not fetched yet
  /// or the Pi predates the feature). Tap the chip to change it.
  final DeviceRole? role;
  final ValueChanged<DeviceRole>? onSetRole;

  /// Item 7: per-device tool-approval gate + setter (shown in the role
  /// sheet; null = Pi hasn't reported, row hidden).
  final bool? toolConfirm;
  final ValueChanged<bool>? onSetToolConfirm;

  const PeerListItem({
    super.key,
    required this.peer,
    required this.onRevokeRequested,
    required this.onEditNickname,
    this.online,
    this.role,
    this.onSetRole,
    this.toolConfirm,
    this.onSetToolConfirm,
  });

  String _roleLabel(BuildContext context, DeviceRole r) {
    final l10n = AppLocalizations.of(context)!;
    return switch (r) {
      DeviceRole.readonly => l10n.roleReadonly,
      DeviceRole.chat => l10n.roleChat,
      DeviceRole.tools => l10n.roleTools,
      DeviceRole.full => l10n.roleFull,
    };
  }

  Future<void> _pickRole(BuildContext context) async {
    // Item 7 — the sheet holds the role list AND the tool-confirm toggle
    // (local state; the toggle pushes immediately without closing).
    bool tc = toolConfirm ?? false;
    final chosen = await showModalBottomSheet<DeviceRole>(
      context: context,
      backgroundColor: context.colors.bg,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final colors = sheetCtx.colors;
          final l10n = AppLocalizations.of(sheetCtx)!;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final r in DeviceRole.values)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      r == role ? Icons.check_circle : Icons.circle_outlined,
                      size: 18,
                      color: r == role ? colors.accent : colors.muted2,
                    ),
                    title: Text(
                      _roleLabel(sheetCtx, r),
                      style: TextStyle(color: colors.text, fontSize: 13.5),
                    ),
                    onTap: () => Navigator.of(sheetCtx).pop(r),
                  ),
                if (onSetToolConfirm != null) ...[
                  Divider(color: colors.border, height: 1),
                  SwitchListTile(
                    dense: true,
                    value: tc,
                    activeColor: colors.accent,
                    title: Text(
                      l10n.toolConfirmToggle,
                      style: TextStyle(color: colors.text, fontSize: 13.5),
                    ),
                    subtitle: Text(
                      l10n.toolConfirmSubtitle,
                      style: TextStyle(color: colors.muted, fontSize: 11),
                    ),
                    onChanged: (v) {
                      setSheetState(() => tc = v);
                      onSetToolConfirm?.call(v);
                    },
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
    if (chosen != null && chosen != role) onSetRole?.call(chosen);
  }

  /// Platform hint for the secondary line (Mac / Linux / Windows / Pi
  /// OS). Pi-extension hasn't surfaced this yet; once it does
  /// (PairOk extension or a new field on PeerRecord), wire here and
  /// the slot lights up. Until then returns null and the row stays
  /// title-only.
  static String? _platformLabel(PeerRecord peer) {
    // ignore: dead_code
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final nickname = peer.nickname;
    final hasNickname = nickname != null && nickname.isNotEmpty;

    return Dismissible(
      key: ValueKey('peer-${peer.remoteEpk}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        color: Colors.red.shade900,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.trash2, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(
              AppLocalizations.of(context)!.revokeLabel,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      confirmDismiss: (_) => onRevokeRequested(),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 10, 6, 10),
        decoration: BoxDecoration(
          color: colors.bg,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          hasNickname ? nickname : peer.sessionName,
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (online != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: online!
                                ? const Color(0xFF34C759)
                                : colors.muted2,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          online!
                              ? AppLocalizations.of(context)!.onlineLabel
                              : AppLocalizations.of(context)!.offlineLabel,
                          style: TextStyle(
                            color: online! ? const Color(0xFF34C759) : colors.muted2,
                            fontSize: 11,
                          ),
                        ),
                      ],
                      // Item 9 — permission tier chip; tap to change.
                      if (role != null && onSetRole != null) ...[
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => _pickRole(context),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: colors.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.shield_outlined,
                                  size: 12,
                                  color: colors.muted,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _roleLabel(context, role!),
                                  style: TextStyle(
                                    color: colors.muted,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (hasNickname) ...[
                    const SizedBox(height: 2),
                    Text(
                      peer.sessionName,
                      style: TextStyle(
                        color: colors.muted2,
                        fontSize: 12,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  // Plan-17 follow-up — relay URL removed from the
                  // tile (it's the same for every peer post-plan-14
                  // global-relay refactor, so it added no signal).
                  // If/when the protocol surfaces platform (Mac /
                  // Linux / Windows / Pi OS), render it here; until
                  // then this slot stays empty.
                  if (_platformLabel(peer) != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _platformLabel(peer)!,
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 11,
                        color: colors.muted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: AppLocalizations.of(context)!.editNickname,
              icon: const Icon(LucideIcons.pencil, size: 18),
              color: colors.muted2,
              onPressed: onEditNickname,
            ),
          ],
        ),
      ),
    );
  }
}
