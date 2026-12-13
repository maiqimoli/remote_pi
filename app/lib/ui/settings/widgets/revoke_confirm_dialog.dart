import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';

/// Confirmation dialog shown before a peer is revoked. Returns true if the
/// user confirmed, false (or null) otherwise.
Future<bool> showRevokeConfirmDialog(
  BuildContext context, {
  required PeerRecord peer,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ctx.colors.surface,
      title: Text(
        AppLocalizations.of(ctx)!.revokeTitle(peer.sessionName),
        style: TextStyle(color: ctx.colors.text),
      ),
      content: Text(
        AppLocalizations.of(ctx)!.revokeSubtitle,
        style: TextStyle(color: ctx.colors.muted2),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(
            AppLocalizations.of(ctx)!.cancelLabel,
            style: TextStyle(color: ctx.colors.muted2),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            AppLocalizations.of(ctx)!.revokeLabel,
            style: TextStyle(color: ctx.colors.error),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}
