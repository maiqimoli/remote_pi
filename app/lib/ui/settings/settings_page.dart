import 'package:app/data/preferences/preferences.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/relay_error_l10n.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/settings/states/settings_state.dart';
import 'package:app/ui/settings/viewmodels/settings_viewmodel.dart';
import 'package:app/ui/settings/widgets/widgets.dart';
import 'package:flutter/material.dart';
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
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const _RelaySection(),
          Divider(color: colors.border, height: 1),
          const _DisplaySection(),
          Divider(color: colors.border, height: 1),
          _SectionHeader(l10n.sectionPairings),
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
            ),
          },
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

class _AddPairingButton extends StatelessWidget {
  const _AddPairingButton();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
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

  Future<void> _ensureHistory(SettingsViewModel vm) async {
    const seeds = <String>[
      'http://192.168.31.11:3000',
      'http://relay.clawedu.xin:3000',
      'https://relay-rp1.jacobmoura.work',
    ];
    await vm.ensureRelayHistory(seeds, _ctrl.text);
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
    final list = vm.relayHistory;
    if (list.isEmpty) return const <Widget>[];
    return [
      for (final e in list)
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
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
              e.label,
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

  Widget _buildRelayChips(SettingsViewModel vm, AppColors colors) {
    return Wrap(spacing: 8, runSpacing: 8, children: _chipEntries(vm, colors));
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
        _SectionHeader(l10n.sectionRelay),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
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
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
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
                    const SizedBox(width: 12),
                    TextButton(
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
                    if (vm.relayHistory.length <= 3)
                      ..._chipEntries(vm, colors),
                  ],
                ),
              ),
              if (vm.relayHistory.length > 3) ...[
                const SizedBox(height: 12),
                _buildRelayChips(vm, colors),
              ],
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 18),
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
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(l10n.sectionDisplay),
        // Theme mode — System follows the OS; Light / Dark pin it.
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.themeLabel,
                style: context.typo.sansBody.copyWith(color: colors.text),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text(l10n.themeSystem),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text(l10n.themeLight),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text(l10n.themeDark),
                    ),
                  ],
                  selected: {prefs.themeMode},
                  onSelectionChanged: (s) => prefs.setThemeMode(s.first),
                ),
              ),
            ],
          ),
        ),
        // Text size — the app hardcodes its font sizes and Flutter can't read
        // iOS's per-app Text Size, so without this the only way to enlarge chat
        // text is the OS-wide accessibility setting (issue #114).
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.textSizeLabel,
                style: context.typo.sansBody.copyWith(color: colors.text),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<AppFontScale>(
                  showSelectedIcon: false,
                  segments: [
                    for (final scale in AppFontScale.values)
                      ButtonSegment(
                        value: scale,
                        // Localized here rather than on the enum — enum
                        // stays widget-free and the labels follow l10n.
                        label: Text(switch (scale) {
                          AppFontScale.small => l10n.fontSmall,
                          AppFontScale.standard => l10n.fontDefault,
                          AppFontScale.large => l10n.fontLarge,
                          AppFontScale.extraLarge => l10n.fontXL,
                        }),
                      ),
                  ],
                  selected: {prefs.fontScale},
                  onSelectionChanged: (s) => prefs.setFontScale(s.first),
                ),
              ),
            ],
          ),
        ),
        // Language — System follows the OS locale; English / 中文 pin it.
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppLocalizations.of(context)!.languageLabel,
                style: context.typo.sansBody.copyWith(color: colors.text),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 'system',
                      label: Text(l10n.localeSystem),
                    ),
                    // English / 中文 are proper names — intentionally not
                    // localized so the options stay identifiable in any UI
                    // language.
                    const ButtonSegment(value: 'en', label: Text('English')),
                    const ButtonSegment(value: 'zh', label: Text('中文')),
                  ],
                  selected: {prefs.localeOverride ?? 'system'},
                  onSelectionChanged: (s) => prefs.setLocaleOverride(
                    s.first == 'system' ? null : s.first,
                  ),
                ),
              ),
            ],
          ),
        ),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 18),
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
        const SizedBox(height: 8),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader(this.label);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: context.colors.muted,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.all(32),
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

  const _PeerList({
    required this.peers,
    required this.onRevoke,
    required this.onSetNickname,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final peer in peers)
          PeerListItem(
            peer: peer,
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
