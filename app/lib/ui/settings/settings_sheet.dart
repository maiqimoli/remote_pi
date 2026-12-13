import 'package:app/config/dependencies.dart';
import 'package:app/data/preferences/preferences.dart' show RelayEntry;
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/settings/settings_page.dart';
import 'package:app/ui/settings/viewmodels/settings_viewmodel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

/// Plan/tablet — open Settings adaptively:
///   • tablet (wide) → modal bottom sheet over the master-detail layout,
///     so the user keeps the chat in context instead of losing the whole
///     screen to a pushed route.
///   • phone        → the existing full-screen `/settings` push.
void openSettings(BuildContext context) {
  if (isWideLayout(context)) {
    showSettingsSheet(context);
  } else {
    context.push('/settings');
  }
}

/// Presents [SettingsPage] (embedded variant) in a tall modal bottom sheet.
/// The page reaches the same `SettingsViewModel` as the route via a fresh
/// [ViewmodelProvider] (injector-backed), so behaviour is identical to the
/// pushed screen.
Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.colors.bg,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    isScrollControlled: true,
    // Clip the embedded Scaffold/AppBar to the rounded top corners.
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) {
      return FractionallySizedBox(
        heightFactor: 0.92,
        child: ViewmodelProvider<SettingsViewModel>(
          child: const SettingsPage(embedded: true),
        ),
      );
    },
  );
}

/// Project menu rows without changing the stored order used for fallback.
Iterable<({RelayEntry entry, bool urlOnly})> _relayPickerRows(
  List<RelayEntry> history,
) sync* {
  // Match Settings: one row per preset label, canonical URL wins; legacy
  // duplicates (NETS, the old :3000 NET) stay in history for fallback but
  // collapse into the single NET row. Custom LANs still show by URL.
  RelayEntry? lan;
  RelayEntry? net;
  RelayEntry? netV6;
  final extras = <String, RelayEntry>{};
  const collapsed = {'NET', 'NETv6', 'NETV6', 'NETS'};
  for (final entry in history) {
    if (extras.containsKey(entry.url)) continue;
    extras[entry.url] = entry;
    switch (entry.label) {
      case 'LAN':
        if (lan == null || entry.url == kLanRelayUrl) lan = entry;
      case 'NET' || 'NETS':
        if (net == null || relayPresetUrl(entry.url) == kDefaultRelayUrl) {
          net = entry;
        }
      case 'NETv6' || 'NETV6':
        if (netV6 == null || relayPresetUrl(entry.url) == kNetV6RelayUrl) {
          netV6 = entry;
        }
    }
  }
  for (final entry in [lan, net, netV6].nonNulls) {
    extras.remove(entry.url);
    yield (entry: entry, urlOnly: false);
  }
  for (final entry in extras.values) {
    if (collapsed.contains(entry.label)) continue;
    yield (entry: entry, urlOnly: entry.label == 'LAN');
  }
}

/// Existing manual relay picker, shared by Home and Chat.
Future<void> showRelaySwitchSheet(
  BuildContext context,
  RelaySwitcher switcher,
) async {
  await switcher.ensureSeeds();
  if (!context.mounted) return;
  final colors = context.colors;
  final l10n = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  final current = switcher.currentUrl;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: colors.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              l10n.relaySwitchTitle,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          for (final (:entry, :urlOnly) in _relayPickerRows(switcher.entries))
            ListTile(
              dense: true,
              leading: Icon(
                entry.url == current
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked,
                size: 20,
                color: entry.url == current ? colors.accent : colors.muted,
              ),
              title: Text(
                urlOnly
                    ? entry.url
                    : (entry.label == 'NETv6' ? 'NETV6' : entry.label),
                style: const TextStyle(fontSize: 14),
              ),
              subtitle: urlOnly
                  ? null
                  : Text(
                      entry.url,
                      style: TextStyle(fontSize: 11, color: colors.muted),
                    ),
              onTap: () {
                Navigator.of(ctx).pop();
                if (entry.url == current) return;
                switcher.switchTo(entry.url);
                messenger.showSnackBar(
                  SnackBar(content: Text(l10n.relayUpdated)),
                );
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
