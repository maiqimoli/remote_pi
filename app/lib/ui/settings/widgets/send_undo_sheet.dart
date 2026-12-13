import 'package:app/data/preferences/preferences.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';

/// Pick an undo window (0 = no undo).
///
/// Pops with the chosen number of seconds the moment an option is tapped;
/// `null` when the sheet is dismissed without choosing.
Future<int?> showUndoDurationSheet(
  BuildContext context, {
  required int current,
  required String title,
  required String hint,
}) {
  return showModalBottomSheet<int>(
    context: context,
    backgroundColor: context.colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
      final l10n = AppLocalizations.of(sheetContext)!;
      final colors = sheetContext.colors;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hint,
                    style: TextStyle(color: colors.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            RadioGroup<int>(
              groupValue: current,
              onChanged: (value) => Navigator.of(sheetContext).pop(value),
              child: Column(
                children: [
                  for (final seconds in Preferences.undoSecondsValues)
                    RadioListTile<int>(
                      value: seconds,
                      dense: true,
                      visualDensity: const VisualDensity(
                        horizontal: 0,
                        vertical: -4,
                      ),
                      title: Text(
                        seconds == 0
                            ? l10n.sendUndoNone
                            : l10n.sendUndoSecondsValue(seconds),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      );
    },
  );
}
