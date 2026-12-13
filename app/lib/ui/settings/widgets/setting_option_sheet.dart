import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';

/// One selectable option inside [showSettingOptionSheet].
class SettingOption<T> {
  const SettingOption(this.value, this.label);

  final T value;
  final String label;
}

/// Plan/119 — single-choice bottom sheet behind the theme / text size /
/// language rows. Pops with the chosen value the moment an option is tapped;
/// `null` when the sheet is dismissed without choosing.
Future<T?> showSettingOptionSheet<T>({
  required BuildContext context,
  required String title,
  required String hint,
  required List<SettingOption<T>> options,
  required T current,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: context.colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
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
            RadioGroup<T>(
              groupValue: current,
              onChanged: (value) => Navigator.of(sheetContext).pop(value),
              child: Column(
                children: [
                  for (final option in options)
                    RadioListTile<T>(
                      value: option.value,
                      title: Text(option.label),
                      dense: true,
                      visualDensity: const VisualDensity(
                        horizontal: 0,
                        vertical: -4,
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
