import 'dart:async';

import 'package:app/config/dependencies.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/pairing/owner_identity_bridge.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_diagnostics.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/relay_error_l10n.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/settings/states/settings_state.dart';
import 'package:app/ui/settings/viewmodels/settings_viewmodel.dart';
import 'package:app/ui/settings/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

class SettingsPage extends StatelessWidget {
  /// Plan/tablet — `true` when presented as a modal bottom sheet (tablet)
  /// rather than a pushed full-screen route (phone). Swaps the back arrow
  /// for a close (X), since the sheet is dismissed, not popped to a parent.
  final bool embedded;

  const SettingsPage({super.key, this.embedded = false});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SettingsViewModel>();
    final state = vm.state;
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: colors.bg,
      appBar: AppBar(
        backgroundColor: colors.bg,
        title: Text(l10n.settingsTitle),
        automaticallyImplyLeading: false,
        leading: IconButton(
          icon: Icon(
            embedded ? LucideIcons.x : LucideIcons.chevronLeft,
            size: embedded ? 22 : 18,
            color: colors.text,
          ),
          tooltip: embedded ? l10n.closeLabel : l10n.backLabel,
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/home'),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(color: colors.border, height: 1),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 0),
        children: [
          _CollapsibleSection(
            sectionId: 'relay',
            label: l10n.sectionRelay,
            child: const _RelaySection(),
          ),
          Divider(color: colors.border, height: 1),
          _CollapsibleSection(
            sectionId: 'display',
            label: l10n.sectionDisplay,
            child: const _DisplaySection(),
          ),
          Divider(color: colors.border, height: 1),
          _CollapsibleSection(
            sectionId: 'conversation',
            label: l10n.sectionConversation,
            child: const _ConversationSection(),
          ),
          Divider(color: colors.border, height: 1),
          _CollapsibleSection(
            sectionId: 'security',
            label: l10n.sectionSecurity,
            child: const _SecuritySection(),
          ),
          Divider(color: colors.border, height: 1),
          _CollapsibleSection(
            sectionId: 'pairings',
            label: l10n.sectionPairings,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                switch (state) {
                  SettingsLoading() => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: CircularProgressIndicator(color: colors.accent),
                    ),
                  ),
                  SettingsNoPeer() => const _EmptyState(),
                  SettingsList(:final peers) => _PeerList(
                    peers: peers,
                    onRevoke: vm.revoke,
                    onSetNickname: vm.setNickname,
                    onlineFor: vm.isPeerOnline,
                    roleFor: (epk) => vm.deviceRoles[epk],
                    onSetRole: vm.setDeviceRole,
                    toolConfirmFor: vm.toolConfirmFor,
                    onSetToolConfirm: vm.setDeviceToolConfirm,
                  ),
                },
              ],
            ),
          ),
          // Plan-17 follow-up — entry point to pair an additional Pi.
          // The flow itself lives at /pair and survives whatever
          // peers/rooms already exist (PairingViewModel handles the
          // add path the same way as the first pair).
          const _AddPairingButton(),
        ],
      ),
    );
  }
}

/// Item 10 — owner-key rotation entry. Rotating generates a fresh Ed25519
/// identity over the platform sync surface and invalidates every pairing
/// (old pairings are bound to the previous owner-pk); the user re-pairs
/// each device from scratch. Guarded by a typed confirmation.
class _SecuritySection extends StatelessWidget {
  const _SecuritySection();

  Future<void> _confirmRotate(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final colors = context.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: dCtx.colors.bg,
        title: Text(l10n.rotateKeyTitle, style: TextStyle(color: dCtx.colors.text)),
        content: Text(
          l10n.rotateKeyBody,
          style: TextStyle(color: dCtx.colors.muted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: Text(l10n.cancelLabel, style: TextStyle(color: colors.muted2)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: Text(l10n.rotateKeyConfirm, style: TextStyle(color: dCtx.colors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final bridge = injector.get<OwnerIdentityBridge>();
    final conn = injector.get<ConnectionManager>();
    await conn.disconnect();
    await bridge.rotate();
    await injector.get<PairingStorage>().wipeAll();
    if (!context.mounted) return;
    context.go('/boot');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return ListTile(
      leading: Icon(LucideIcons.keyRound, color: colors.error),
      title: Text(
        l10n.rotateKeyTitle,
        style: TextStyle(color: colors.text, fontSize: 14),
      ),
      subtitle: Text(
        l10n.rotateKeySubtitle,
        style: TextStyle(color: colors.muted, fontSize: 11.5),
      ),
      onTap: () => unawaited(_confirmRotate(context)),
    );
  }
}

class _AddPairingButton extends StatelessWidget {
  const _AddPairingButton();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
      child: OutlinedButton.icon(
        onPressed: () => context.push('/pair'),
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.accent,
          side: BorderSide(color: colors.border),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6)),
          ),
          minimumSize: const Size.fromHeight(0),
        ),
        icon: const Icon(LucideIcons.scanQrCode, size: 18),
        label: Text(
          l10n.addNewPairing,
          style: const TextStyle(fontFamily: kMonoFamily, fontSize: 13),
        ),
      ),
    );
  }
}

class _RelaySection extends StatefulWidget {
  const _RelaySection();
  @override
  State<_RelaySection> createState() => _RelaySectionState();
}

class _RelaySectionState extends State<_RelaySection> {

  late final TextEditingController _ctrl;
  late final TextEditingController _labelCtrl;
  String? _error;
  bool _probing = false;
  List<RelayProbeResult>? _probeResults;

  @override
  void initState() {
    super.initState();
    final vm = context.read<SettingsViewModel>();
    _ctrl = TextEditingController(text: vm.relayUrlOverride);
    _labelCtrl = TextEditingController(text: _labelOf(vm, vm.relayUrlOverride));
    _ensureHistory(vm);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final vm = context.read<SettingsViewModel>();
    final messenger = ScaffoldMessenger.of(context);
    // Resolve the localized message before the await — the context is
    // not safe to use across the async gap.
    final updated = AppLocalizations.of(context)!.relayUpdated;
    final err = await vm.saveRelayUrl(_ctrl.text);
    if (!mounted) return;
    setState(() => _error = err);
    if (err == null) {
      await vm.addRelayHistory(_ctrl.text, label: _labelCtrl.text.trim());
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            updated,
            style: const TextStyle(fontFamily: kMonoFamily),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _diagnose() async {
    final vm = context.read<SettingsViewModel>();
    final urls = <String>[
      if (_ctrl.text.trim().isNotEmpty) _ctrl.text.trim(),
      vm.effectiveRelayUrl,
      ...vm.relayHistory.map((e) => e.url),
    ];
    setState(() {
      _probing = true;
      _probeResults = null;
    });
    final results = await probeRelays(urls);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _probeResults = results;
    });
  }

  Future<void> _ensureHistory(SettingsViewModel vm) async {
    await vm.ensureRelayHistory();
    if (mounted) setState(() {});
    final cur = _labelOf(vm, vm.relayUrlOverride);
    if (_labelCtrl.text.trim().isEmpty && cur.isNotEmpty) {
      _labelCtrl.text = cur;
    }
    if (mounted) setState(() {});
  }

  String _labelOf(SettingsViewModel vm, String url) {
    for (final e in vm.relayHistory) {
      if (e.url == url) return e.label;
    }
    return defaultRelayLabel(url);
  }

  List<Widget> _chipEntries(SettingsViewModel vm, AppColors colors) {
    final history = vm.relayHistory;
    const followingLabels = ['NET', 'NETV6'];
    String displayLabel(RelayEntry entry) =>
        entry.label == 'NETv6' ? 'NETV6' : entry.label;
    // Group for display only; history order also drives connection fallback.
    RelayEntry? lan;
    for (final entry in history) {
      if (entry.label != 'LAN') continue;
      lan ??= entry;
      if (entry.url == kLanRelayUrl) {
        lan = entry;
        break;
      }
    }
    // One chip per following label: the canonical preset URL wins over
    // legacy duplicates (NETS / NET-HTTPS / the old :3000 NET collapse
    // into NET); collapsed entries stay in history for fallback.
    RelayEntry? pickFollowing(String label) {
      final canonical = kRelayPresets.entries
          .where((e) => e.value == label)
          .map((e) => e.key)
          .firstOrNull;
      RelayEntry? pick;
      for (final entry in history.where((e) => displayLabel(e) == label)) {
        pick ??= entry;
        if (relayPresetUrl(entry.url) == canonical) return entry;
      }
      return pick;
    }

    // Plan/126 — the trailing group is one chip per label as well: two
    // entries both labelled TUNNEL used to paint twice. The canonical
    // preset URL wins, the duplicate stays in history for fallback.
    final tail = <RelayEntry>[];
    final tailIndex = <String, int>{};
    for (final entry in history) {
      if (entry.label == 'LAN') continue;
      final label = displayLabel(entry);
      if (followingLabels.contains(label)) continue;
      final seen = tailIndex[label];
      if (seen == null) {
        tailIndex[label] = tail.length;
        tail.add(entry);
        continue;
      }
      final canonical = kRelayPresets.entries
          .where((e) => e.value == label)
          .map((e) => e.key)
          .firstOrNull;
      if (canonical != null && relayPresetUrl(entry.url) == canonical) {
        tail[seen] = entry;
      }
    }
    final entries = <RelayEntry>[
      ?lan,
      for (final label in followingLabels)
        if (pickFollowing(label) case final RelayEntry picked) picked,
      ...tail,
    ];
    return [
      for (final e in entries)
        GestureDetector(
          onTap: () {
            _ctrl.text = e.url;
            _labelCtrl.text = e.label;
            _save();
          },
          onLongPress: () async {
            await vm.removeRelayHistory(e.url);
            if (mounted) setState(() {});
          },
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal:
                  e.label == 'LAN' || followingLabels.contains(displayLabel(e))
                  ? 8
                  : 10,
              vertical: 6,
            ),
            decoration: BoxDecoration(
              color: e.url == _ctrl.text
                  ? colors.accent.withValues(alpha: 0.14)
                  : Colors.transparent,
              border: Border.all(
                color: e.url == _ctrl.text ? colors.accent : colors.border,
              ),
              borderRadius: const BorderRadius.all(Radius.circular(6)),
            ),
            child: Text(
              displayLabel(e),
              style: TextStyle(
                fontFamily: kMonoFamily,
                fontSize: 12,
                color: e.url == _ctrl.text ? colors.accent : colors.text,
              ),
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SettingsViewModel>();
    final prefs = context.watch<Preferences>();
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [

        Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 8,
                    child: TextField(
                      controller: _ctrl,
                      style: context.typo.mono.copyWith(
                        fontSize: 13,
                        color: colors.text,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'https://my-relay.example.com',
                        hintStyle: context.typo.mono.copyWith(
                          color: colors.muted,
                          fontSize: 12,
                        ),
                        helperText: l10n.relayCurrentHelper(
                          vm.effectiveRelayUrl,
                        ),
                        helperStyle: context.typo.mono.copyWith(
                          fontSize: 10,
                          color: colors.muted,
                        ),
                        errorText: localizedRelayError(l10n, _error),
                        errorStyle: context.typo.mono.copyWith(
                          fontSize: 10,
                          color: colors.error,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: colors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: colors.accent),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _labelCtrl,
                      style: context.typo.mono.copyWith(
                        fontSize: 12,
                        color: colors.text,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '备注',
                        hintStyle: context.typo.mono.copyWith(
                          color: colors.muted,
                          fontSize: 11,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: colors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: colors.accent),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 4,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton(
                      onPressed: _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.accent,
                        foregroundColor: colors.onAccent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(6)),
                        ),
                      ),
                      child: Text(
                        l10n.saveLabel,
                        style: const TextStyle(
                          fontFamily: kMonoFamily,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 40),
                      ),
                      onPressed: () {
                        _ctrl.text = kDefaultRelayUrl;
                        _save();
                      },
                      child: Text(
                        l10n.useDefaultRelay,
                        style: const TextStyle(
                          fontFamily: kMonoFamily,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    ..._chipEntries(vm, colors),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: _probing ? null : _diagnose,
                    child: Text(
                      _probing
                          ? l10n.relayDiagnosticsRunning
                          : l10n.relayDiagnosticsButton,
                      style: const TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (_probing) ...[
                    const SizedBox(width: 8),
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ],
                ],
              ),
              if (_probeResults != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l10n.relayDiagnosticsHint,
                        style: context.typo.mono.copyWith(
                          fontSize: 10,
                          color: colors.muted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ..._probeResults!.map((r) {
                        final status = r.ok
                            ? l10n.relayDiagnosticsOk
                            : r.error == 'timeout'
                                ? l10n.relayDiagnosticsTimeout
                                : l10n.relayDiagnosticsFail;
                        final detail = r.ok
                            ? '$status · ${r.latencyMs ?? 0} ms'
                            : r.error == null
                                ? status
                                : '$status · ${r.error}';
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${_labelOf(vm, r.url)} · ${r.url}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.typo.mono.copyWith(
                                    fontSize: 10,
                                    color: colors.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                detail,
                                style: context.typo.mono.copyWith(
                                  fontSize: 10,
                                  color: r.ok ? colors.accent : colors.error,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 18),
                visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                minVerticalPadding: 4,
                activeThumbColor: colors.accent,
                title: Text(
                  l10n.autoRelayFallbackLabel,
                  style: context.typo.sansBody.copyWith(color: colors.text),
                ),
                subtitle: Text(
                  l10n.autoRelayFallbackSubtitle,
                  style: context.typo.sansBody.copyWith(
                    color: colors.muted,
                    fontSize: 12,
                  ),
                ),
                value: prefs.autoRelayFallback,
                onChanged: (v) => prefs.setAutoRelayFallback(v),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DisplaySection extends StatelessWidget {
  const _DisplaySection();

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Preferences>();
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [

        // Theme mode — System follows the OS; Light / Dark pin it.
        _optionRow<ThemeMode>(
          context: context,
          title: l10n.themeLabel,
          hint: l10n.themeHint,
          value: switch (prefs.themeMode) {
            ThemeMode.system => l10n.themeSystem,
            ThemeMode.light => l10n.themeLight,
            ThemeMode.dark => l10n.themeDark,
          },
          current: prefs.themeMode,
          options: [
            SettingOption(ThemeMode.system, l10n.themeSystem),
            SettingOption(ThemeMode.light, l10n.themeLight),
            SettingOption(ThemeMode.dark, l10n.themeDark),
          ],
          onPicked: prefs.setThemeMode,
        ),
        // Text size — the app hardcodes its font sizes and Flutter can't read
        // iOS's per-app Text Size, so without this the only way to enlarge chat
        // text is the OS-wide accessibility setting (issue #114).
        _optionRow<AppFontScale>(
          context: context,
          title: l10n.textSizeLabel,
          hint: l10n.textSizeHint,
          // Localized here rather than on the enum — enum stays widget-free
          // and the labels follow l10n.
          value: switch (prefs.fontScale) {
            AppFontScale.small => l10n.fontSmall,
            AppFontScale.standard => l10n.fontDefault,
            AppFontScale.large => l10n.fontLarge,
            AppFontScale.extraLarge => l10n.fontXL,
          },
          current: prefs.fontScale,
          options: [
            for (final scale in AppFontScale.values)
              SettingOption(
                scale,
                switch (scale) {
                  AppFontScale.small => l10n.fontSmall,
                  AppFontScale.standard => l10n.fontDefault,
                  AppFontScale.large => l10n.fontLarge,
                  AppFontScale.extraLarge => l10n.fontXL,
                },
              ),
          ],
          onPicked: prefs.setFontScale,
        ),
        // Language — System follows the OS locale; English / 中文 pin it.
        _optionRow<String>(
          context: context,
          title: l10n.languageLabel,
          hint: l10n.languageHint,
          value: switch (prefs.localeOverride) {
            null => l10n.localeSystem,
            'en' => 'English',
            _ => '中文',
          },
          current: prefs.localeOverride ?? 'system',
          // English / 中文 are proper names — intentionally not localized so
          // the options stay identifiable in any UI language.
          options: [
            SettingOption('system', l10n.localeSystem),
            const SettingOption('en', 'English'),
            const SettingOption('zh', '中文'),
          ],
          onPicked: (v) => prefs.setLocaleOverride(
            v == 'system' ? null : v,
          ),
        ),
      ],
    );
  }

  /// Plan/119 — shared row + bottom-sheet pattern for appearance options.
  ListTile _optionRow<T>({
    required BuildContext context,
    required String title,
    required String hint,
    required String value,
    required List<SettingOption<T>> options,
    required T current,
    required ValueChanged<T> onPicked,
  }) {
    final colors = context.colors;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
      minVerticalPadding: 4,
      title: Text(
        title,
        style: context.typo.sansBody.copyWith(color: colors.text),
      ),
      subtitle: Text(
        hint,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.typo.sansBody.copyWith(
          color: colors.muted,
          fontSize: 12,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.typo.sansBody.copyWith(
                color: colors.muted,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Icon(LucideIcons.chevronRight, size: 18, color: colors.muted),
        ],
      ),
      onTap: () async {
        final picked = await showSettingOptionSheet<T>(
          context: context,
          title: title,
          hint: hint,
          current: current,
          options: options,
        );
        if (picked != null) onPicked(picked);
      },
    );
  }
}

/// Plan/119 — conversation behavior grouped separately from appearance:
/// tool-call visibility, message display name, send-undo window.
class _ConversationSection extends StatelessWidget {
  const _ConversationSection();

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Preferences>();
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [

        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 18),
          visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
          minVerticalPadding: 4,
          activeThumbColor: colors.accent,
          title: Text(
            l10n.hideToolCallsLabel,
            style: context.typo.sansBody.copyWith(color: colors.text),
          ),
          subtitle: Text(
            l10n.hideToolCallsSubtitle,
            style: context.typo.sansBody.copyWith(
              color: colors.muted,
              fontSize: 12,
            ),
          ),
          value: prefs.hideToolCalls,
          onChanged: (v) => prefs.setHideToolCalls(v),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 18),
          visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
          minVerticalPadding: 4,
          title: Text(
            l10n.chatDeviceLabel,
            style: context.typo.sansBody.copyWith(color: colors.text),
          ),
          subtitle: Text(
            l10n.chatDeviceLabelHint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.typo.sansBody.copyWith(
              color: colors.muted,
              fontSize: 12,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  prefs.chatDeviceLabel ?? l10n.chatDeviceLabelDefault,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typo.sansBody.copyWith(
                    color: colors.muted,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(LucideIcons.chevronRight, size: 18, color: colors.muted),
            ],
          ),
          onTap: () => _editChatDeviceLabel(context, prefs),
        ),
        _undoDurationTile(
          context,
          title: l10n.sendUndoLabel,
          hint: l10n.sendUndoHint,
          current: prefs.sendUndoSeconds,
          onChanged: prefs.setSendUndoSeconds,
        ),
        _undoDurationTile(
          context,
          title: l10n.taskClearUndoLabel,
          hint: l10n.taskClearUndoHint,
          current: prefs.taskClearUndoSeconds,
          onChanged: prefs.setTaskClearUndoSeconds,
        ),
      ],
    );
  }

  Widget _undoDurationTile(
    BuildContext context, {
    required String title,
    required String hint,
    required int current,
    required Future<void> Function(int) onChanged,
  }) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
      minVerticalPadding: 4,
      title: Text(
        title,
        style: context.typo.sansBody.copyWith(color: colors.text),
      ),
      subtitle: Text(
        hint,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.typo.sansBody.copyWith(
          color: colors.muted,
          fontSize: 12,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              current == 0
                  ? l10n.sendUndoNone
                  : l10n.sendUndoSecondsValue(current),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.typo.sansBody.copyWith(
                color: colors.muted,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Icon(LucideIcons.chevronRight, size: 18, color: colors.muted),
        ],
      ),
      onTap: () async {
        final seconds = await showUndoDurationSheet(
          context,
          current: current,
          title: title,
          hint: hint,
        );
        if (seconds != null) await onChanged(seconds);
      },
    );
  }

  Future<void> _editChatDeviceLabel(
    BuildContext context,
    Preferences prefs,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final initialLabel = prefs.chatDeviceLabel ?? '';
    var draft = initialLabel;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final navigator = Navigator.of(dialogContext);
        return AlertDialog(
          scrollable: true,
          title: Text(l10n.chatDeviceLabel),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.chatDeviceLabelHint),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: initialLabel,
                autofocus: true,
                decoration: InputDecoration(labelText: l10n.chatDeviceLabel),
                onChanged: (value) => draft = value,
                onFieldSubmitted: (value) => navigator.pop(value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => navigator.pop(''),
              child: Text(l10n.chatDeviceLabelReset),
            ),
            TextButton(
              onPressed: () => navigator.pop(),
              child: Text(l10n.cancelLabel),
            ),
            FilledButton(
              onPressed: () => navigator.pop(draft),
              child: Text(l10n.saveLabel),
            ),
          ],
        );
      },
    );
    if (result != null) await prefs.setChatDeviceLabel(result);
  }
}

/// Plan/120 — tappable section header; body collapses into prefs.
class _CollapsibleSection extends StatelessWidget {
  const _CollapsibleSection({
    required this.sectionId,
    required this.label,
    required this.child,
  });

  final String sectionId;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Preferences>();
    final colors = context.colors;
    final collapsed = prefs.isSectionCollapsed(sectionId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => prefs.setSectionCollapsed(sectionId, !collapsed),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.muted,
                      letterSpacing: 1.4,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  collapsed ? LucideIcons.chevronDown : LucideIcons.chevronUp,
                  size: 16,
                  color: colors.muted,
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: collapsed ? const SizedBox(width: double.infinity) : child,
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.monitorSmartphone, color: colors.muted, size: 40),
          const SizedBox(height: 12),
          Text(
            AppLocalizations.of(context)!.noPairingsYet,
            style: TextStyle(color: colors.muted2, fontSize: 14),
          ),
          const SizedBox(height: 6),
          Text(
            AppLocalizations.of(context)!.tapPlusToPair,
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () => context.push('/pair'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.accent,
              foregroundColor: colors.onAccent,
            ),
            icon: const Icon(LucideIcons.scanQrCode, size: 18),
            label: Text(AppLocalizations.of(context)!.scanQr),
          ),
        ],
      ),
    );
  }
}

class _PeerList extends StatelessWidget {
  final List<PeerRecord> peers;
  final Future<void> Function(String epk) onRevoke;
  final Future<void> Function(String epk, String? nickname) onSetNickname;

  /// Item 8: per-epk online lookup (null = presence not known yet).
  final bool? Function(String epk) onlineFor;

  /// Item 9: per-epk permission tier (null = not fetched) + setter.
  final DeviceRole? Function(String epk) roleFor;
  final void Function(String epk, DeviceRole role) onSetRole;

  /// Item 7: per-epk tool-approval gate + setter.
  final bool? Function(String epk) toolConfirmFor;
  final void Function(String epk, bool flag) onSetToolConfirm;

  const _PeerList({
    required this.peers,
    required this.onRevoke,
    required this.onSetNickname,
    required this.onlineFor,
    required this.roleFor,
    required this.onSetRole,
    required this.toolConfirmFor,
    required this.onSetToolConfirm,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final peer in peers)
          PeerListItem(
            peer: peer,
            online: onlineFor(peer.remoteEpk),
            role: roleFor(peer.remoteEpk),
            onSetRole: (r) => onSetRole(peer.remoteEpk, r),
            toolConfirm: toolConfirmFor(peer.remoteEpk),
            onSetToolConfirm: (v) => onSetToolConfirm(peer.remoteEpk, v),
            onEditNickname: () => _editNickname(context, peer),
            onRevokeRequested: () async {
              final confirmed = await showRevokeConfirmDialog(
                context,
                peer: peer,
              );
              if (!confirmed) return false;
              await onRevoke(peer.remoteEpk);
              return true;
            },
          ),
      ],
    );
  }

  Future<void> _editNickname(BuildContext context, PeerRecord peer) async {
    final result = await showNicknameEditor(
      context,
      defaultName: peer.sessionName,
      currentNickname: peer.nickname ?? '',
    );
    if (result == null) return; // canceled
    await onSetNickname(peer.remoteEpk, result.isEmpty ? null : result);
  }
}
