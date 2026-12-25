import 'dart:async';

import 'package:app/config/dependencies.dart' show injector;
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';

// ── Item 6 — @ file picker ────────────────────────────────────────────────

Future<FsListResult?> _requestFsList(ConnectionManager conn, String? path) async {
  final ch = conn.channel;
  if (ch == null) return null;
  final id = 'fs-${DateTime.now().microsecondsSinceEpoch}';
  final completer = Completer<FsListResult?>();
  late final StreamSubscription<ServerMessage> sub;
  sub = ch.serverMessages.listen((m) {
    if (m is FsListResult && m.inReplyTo == id) {
      if (!completer.isCompleted) completer.complete(m);
      sub.cancel();
    } else if (m is ErrorMessage && m.inReplyTo == id) {
      if (!completer.isCompleted) completer.completeError(m);
      sub.cancel();
    }
  });
  try {
    await ch.send(FsList(id: id, path: path));
  } catch (_) {
    sub.cancel();
    return null;
  }
  return completer.future.timeout(
    const Duration(seconds: 8),
    onTimeout: () {
      sub.cancel();
      return null;
    },
  );
}

/// Item 6 — browse the session workspace (Pi cwd) and return a relative
/// file path for the composer. Directory taps descend; '..' goes up.
Future<String?> showFilePickerSheet(
  BuildContext context,
  ConnectionManager conn,
) async {
  String path = '';
  String? error;
  FsListResult? result = await _requestFsList(conn, null);
  if (result == null && context.mounted) return null;

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.bg,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setState) {
        final colors = sheetCtx.colors;
        final l10n = AppLocalizations.of(sheetCtx)!;
        Future<void> load(String p) async {
          setState(() => error = null);
          final r = await _requestFsList(conn, p.isEmpty ? null : p);
          if (!sheetCtx.mounted) return;
          if (r == null) {
            setState(() => error = l10n.filePickerFailed);
          } else {
            setState(() {
              path = p;
              result = r;
            });
          }
        }

        return SafeArea(
          child: SizedBox(
            height: MediaQuery.heightOf(sheetCtx) * 0.7,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_open_outlined,
                        size: 16,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${l10n.filePickerTitle} ${result?.cwd ?? path}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (path.isNotEmpty)
                        IconButton(
                          icon: Icon(Icons.arrow_upward, size: 16, color: colors.muted2),
                          tooltip: l10n.filePickerUp,
                          onPressed: () => load(
                            path.contains('/')
                                ? path.split('/').sublist(0, path.split('/').length - 1).join('/')
                                : '',
                          ),
                        ),
                    ],
                  ),
                ),
                Divider(color: colors.border, height: 1),
                Expanded(
                  child: error != null
                      ? Center(
                          child: Text(
                            error!,
                            style: TextStyle(color: colors.muted, fontSize: 12),
                          ),
                        )
                      : (result?.entries.isEmpty ?? true)
                      ? Center(
                          child: Text(
                            l10n.filePickerEmpty,
                            style: TextStyle(color: colors.muted, fontSize: 12),
                          ),
                        )
                      : ListView.builder(
                          itemCount: result!.entries.length,
                          itemBuilder: (_, i) {
                            final e = result!.entries[i];
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                e.dir
                                    ? Icons.folder_outlined
                                    : Icons.insert_drive_file_outlined,
                                size: 18,
                                color: e.dir ? colors.accent : colors.muted2,
                              ),
                              title: Text(
                                e.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: colors.text, fontSize: 13),
                              ),
                              onTap: () {
                                if (e.dir) {
                                  load(path.isEmpty ? e.name : '$path/${e.name}');
                                } else {
                                  Navigator.of(sheetCtx).pop(
                                    path.isEmpty ? e.name : '$path/${e.name}',
                                  );
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Item 6 — '@' trigger: choose what to @-mention. Picking a file inserts
/// `@<relative path>` into the composer (via [onInsertFile]).
Future<void> showAtPickerSheet(
  BuildContext context,
  ConnectionManager conn, {
  required Future<void> Function() onPickSession,
  required Future<void> Function(String relPath) onPickFile,
}) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: context.colors.bg,
    builder: (sheetCtx) {
      final colors = sheetCtx.colors;
      final l10n = AppLocalizations.of(sheetCtx)!;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.chat_bubble_outline, color: colors.accent),
              title: Text(
                l10n.atPickSession,
                style: TextStyle(color: colors.text),
              ),
              onTap: () => Navigator.of(sheetCtx).pop('session'),
            ),
            ListTile(
              leading: Icon(
                Icons.insert_drive_file_outlined,
                color: colors.accent,
              ),
              title: Text(l10n.atPickFile, style: TextStyle(color: colors.text)),
              onTap: () => Navigator.of(sheetCtx).pop('file'),
            ),
          ],
        ),
      );
    },
  );
  if (source == 'session') {
    await onPickSession();
  } else if (source == 'file' && context.mounted) {
    final rel = await showFilePickerSheet(context, conn);
    if (rel == null || rel.isEmpty || !context.mounted) return;
    await onPickFile(rel);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.atFileInserted(rel)),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

/// Item 5 — forward target: a (peer, room) session to hand a message to.
class ForwardTarget {
  const ForwardTarget({
    required this.epk,
    required this.roomId,
    required this.title,
    required this.device,
  });

  final String epk;
  final String roomId;
  final String title;
  final String device;
}

/// Item 5 — multi-select forward: tick messages (newest first, capped at
/// 100), confirm, and receive their bodies joined chronologically with a
/// blank line. Null = cancelled.
Future<String?> showMultiForwardSheet(
  BuildContext context,
  List<ChatMessage> messages,
) async {
  // Chronological after reversal; only forwardable prose rows.
  final items = <String>[];
  for (final m in messages.toList().reversed) {
    final t = switch (m) {
      UserMsg(:final text) => text.trim(),
      AssistantMsg(:final text) => text.trim(),
      _ => '',
    };
    if (t.isNotEmpty) items.add(t);
    if (items.length >= 100) break;
  }
  if (items.isEmpty) return null;
  final selected = <int>{};
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.bg,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setState) {
        final colors = sheetCtx.colors;
        final l10n = AppLocalizations.of(sheetCtx)!;
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.heightOf(sheetCtx) * 0.7,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.checklist_outlined,
                        size: 16,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.multiForwardSelected(selected.length),
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () => Navigator.of(sheetCtx).pop(
                                [
                                  for (var i = 0; i < items.length; i++)
                                    if (selected.contains(i)) items[i],
                                ].join('\n\n'),
                              ),
                        child: Text(l10n.forwardAction),
                      ),
                    ],
                  ),
                ),
                Divider(color: colors.border, height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) => CheckboxListTile(
                      dense: true,
                      value: selected.contains(i),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        items[i],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.text, fontSize: 13),
                      ),
                      onChanged: (on) => setState(() {
                        if (on ?? false) {
                          selected.add(i);
                        } else {
                          selected.remove(i);
                        }
                      }),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Session picker for 转发. Lists every persisted (peer, room) except the
/// one the message currently lives in. Picking one returns the target; the
/// caller switches the chat to it with the text pre-filled in the composer.
Future<ForwardTarget?> showForwardSheet(
  BuildContext context, {
  required String? currentEpk,
  required String? currentRoomId,
}) async {
  final storage = injector.get<PairingStorage>();
  final peers = await storage.listPeers();
  final rows = <ForwardTarget>[];
  for (final peer in peers) {
    List<PersistedRoom> rooms;
    try {
      rooms = await storage.loadRooms(peer.remoteEpk);
    } catch (_) {
      continue;
    }
    final device = (peer.nickname?.isNotEmpty ?? false)
        ? peer.nickname!
        : peer.sessionName;
    for (final room in rooms) {
      if (peer.remoteEpk == currentEpk && room.roomId == currentRoomId) {
        continue; // forwarding to itself makes no sense
      }
      final label = (room.localName?.isNotEmpty ?? false)
          ? room.localName!
          : (room.name?.isNotEmpty ?? false)
          ? room.name!
          : (room.cwd != null && room.cwd!.isNotEmpty)
          ? room.cwd!.split('/').where((s) => s.isNotEmpty).last
          : room.roomId;
      rows.add(
        ForwardTarget(
          epk: peer.remoteEpk,
          roomId: room.roomId,
          title: label,
          device: device,
        ),
      );
    }
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<ForwardTarget>(
    context: context,
    backgroundColor: context.colors.bg,
    builder: (sheetCtx) {
      final colors = sheetCtx.colors;
      final l10n = AppLocalizations.of(sheetCtx)!;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  Icon(
                    Icons.forward_to_inbox_outlined,
                    size: 16,
                    color: colors.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    l10n.forwardPickSession,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: rows.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        l10n.forwardNoTargets,
                        style: TextStyle(color: colors.muted, fontSize: 13),
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final row in rows)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.terminal_outlined,
                              size: 18,
                              color: colors.muted2,
                            ),
                            title: Text(
                              row.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.text,
                                fontSize: 13.5,
                              ),
                            ),
                            subtitle: Text(
                              row.device,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.muted2,
                                fontSize: 11,
                              ),
                            ),
                            onTap: () => Navigator.of(sheetCtx).pop(row),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );
}
