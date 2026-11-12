import 'package:app/l10n/app_localizations.dart';

/// Maps machine relay-error codes (emitted by `relay_config.dart` and
/// `SettingsViewModel.saveRelayUrl`) to localized copy. Unknown codes —
/// e.g. legacy persisted strings or server-sent text — are returned
/// verbatim so nothing is silently dropped.
String? localizedRelayError(AppLocalizations l10n, String? code) {
  if (code == null) return null;
  return switch (code) {
    'relay_missing' => l10n.relayMissing,
    'relay_invalid_scheme' => l10n.relayInvalidScheme,
    'relay_invalid_generic' => l10n.relayInvalidGeneric,
    _ => code,
  };
}
