import 'dart:async';

import 'package:app/config/dependencies.dart';
import 'package:app/data/policy/device_policy_client.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/actions/actions_repository.dart' show ActionFailure;
import 'package:app/l10n/app_localizations.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/chat/quick_actions/states/quick_actions_state.dart';
import 'package:app/ui/chat/quick_actions/viewmodels/quick_actions_viewmodel.dart';
import 'package:app/ui/chat/quick_actions/widgets/dismiss_on_session_change.dart';
import 'package:app/ui/chat/quick_actions/widgets/model_picker_sheet.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

/// Plan/28 Wave C — entry point for the Quick Actions sheet from the
/// chat input bar. Provides a fresh [QuickActionsViewModel] scoped to
/// this sheet (and any sub-sheets it pushes) and wires the SnackBar
/// error stream from the chat scaffold's messenger so failures stay
/// visible after the sheet is dismissed.
///
/// Both the messenger and the `session_new` reset callback are captured
/// from the *page* context here, before the sheet pushes its own route —
/// the modal's builder context lives above the chat page's providers, so
/// `context.read<ChatViewModel>()` inside the sheet would not resolve.
Future<void> showQuickActionsSheet(BuildContext context) {
  final messenger = ScaffoldMessenger.of(context);
  final chat = context.read<ChatViewModel>();
  // Captured to auto-close the sheet if the tablet's selected session changes
  // out from under it (the sheet lives on the detail-pane navigator).
  final selection = context.read<SessionSelection>();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.colors.bg,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    isScrollControlled: true,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) {
      return DismissOnSessionChange(
        selection: selection,
        child: ChangeNotifierProvider<QuickActionsViewModel>(
          create: (_) => injector.get<QuickActionsViewModel>(),
          child: QuickActionsSheetBody(
            messenger: messenger,
            onSessionReset: chat.clearActiveSession,
          ),
        ),
      );
    },
  );
}

/// Body of the Quick Actions sheet. Public so widget tests can drive the
/// real action handlers (close-on-success, toasts, session reset) with a
/// fake ViewModel instead of the replica harness they used before.
class QuickActionsSheetBody extends StatefulWidget {
  final ScaffoldMessengerState messenger;

  /// Invoked after the Pi acks a `session_new`, to wipe the local chat
  /// mirror. Optional so tests can omit it; in the app it is wired to
  /// [ChatViewModel.clearActiveSession].
  final Future<void> Function()? onSessionReset;

  const QuickActionsSheetBody({
    super.key,
    required this.messenger,
    this.onSessionReset,
  });

  @override
  State<QuickActionsSheetBody> createState() => _QuickActionsSheetBodyState();
}

class _QuickActionsSheetBodyState extends State<QuickActionsSheetBody> {
  StreamSubscription<String>? _errorSub;

  @override
  void initState() {
    super.initState();
    // Listener is attached in didChangeDependencies so we have a vm.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final vm = context.read<QuickActionsViewModel>();
      _errorSub = vm.errors.listen(_showError);
    });
  }

  void _showError(String message) =>
      _toast(message, widget.messenger.context.colors.error);

  /// Toasts go through the chat scaffold's messenger (captured before the
  /// sheet opened) so success/failure feedback survives the sheet being
  /// popped on success.
  void _toast(String message, Color color) {
    final colors = widget.messenger.context.colors;
    widget.messenger.showSnackBar(
      SnackBar(
        backgroundColor: colors.surface,
        behavior: SnackBarBehavior.floating,
        content: Text(
          message,
          style: TextStyle(fontFamily: kMonoFamily, fontSize: 12, color: color),
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  void dispose() {
    _errorSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<QuickActionsViewModel>();
    final state = vm.state;
    final busyAction = state is QuickActionsBusy ? state.action : null;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            _DragHandle(),
            const SizedBox(height: 6),
            _SheetTitle(text: AppLocalizations.of(context)!.quickActionsTitle),
            const _Divider(),
            _ActionTile(
              key: const Key('qa-compact'),
              icon: LucideIcons.shrink,
              label: AppLocalizations.of(context)!.qaCompactContext,
              subtitle: AppLocalizations.of(context)!.qaCompactSubtitle,
              busy: busyAction == ActionName.sessionCompact,
              onTap: () => _onCompact(vm),
            ),
            const _Divider(),
            _ActionTile(
              key: const Key('qa-new-session'),
              icon: LucideIcons.sparkles,
              label: AppLocalizations.of(context)!.qaNewSession,
              subtitle: AppLocalizations.of(context)!.qaNewSessionSubtitle,
              busy: busyAction == ActionName.sessionNew,
              onTap: () => _onNewSession(vm),
            ),
            const _Divider(),
            _ActionTile(
              key: const Key('qa-restart-daemon'),
              icon: LucideIcons.refreshCw,
              label: AppLocalizations.of(context)!.qaRestartDaemon,
              subtitle: AppLocalizations.of(context)!.qaRestartDaemonSubtitle,
              busy: busyAction == ActionName.daemonRestart,
              onTap: () => _onRestartDaemon(vm),
            ),
            const _Divider(),
            _ModelRow(
              currentLabel: vm.currentModel?.name ?? vm.currentModelName,
              busy: busyAction == ActionName.modelSet,
              onTap: () => _openModelPicker(vm),
            ),
            const _Divider(),
            _ThinkingRow(
              current: vm.currentThinking,
              busy: busyAction == ActionName.thinkingSet,
              onPick: (level) => _onThinking(vm, level),
            ),
            const _Divider(),
            _PolicyRow(),
            const SizedBox(height: 18),
          ],
        ),
      ),
    );
  }

  Future<void> _onCompact(QuickActionsViewModel vm) async {
    try {
      await vm.compact();
    } catch (_) {
      // Failure already surfaced as an error toast via `vm.errors`; leave
      // the sheet open so the user can retry.
      return;
    }
    // action_ok — just close the sheet (no success toast: compacting is a
    // quiet, frequent action and the toast was noise).
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _onNewSession(QuickActionsViewModel vm) async {
    // Close the sheet up front — the confirm dialog stands on its own. We
    // capture the root navigator BEFORE popping (our own context dies with
    // the sheet) so the dialog is shown on the root, same as before. Toasts
    // use `widget.messenger`, which outlives the sheet.
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    Navigator.of(context).pop();
    final confirm = await showDialog<bool>(
      context: rootNavigator.context,
      // Pop via the dialog's OWN context (dCtx) — Cancel/Start close the
      // dialog regardless of which navigator it sits on.
      builder: (dCtx) {
        final colors = dCtx.colors;
        return AlertDialog(
          backgroundColor: colors.bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.border),
          ),
          title: Text(
            AppLocalizations.of(dCtx)!.qaConfirmTitle,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 14,
              color: colors.text,
            ),
          ),
          content: Text(
            AppLocalizations.of(dCtx)!.qaConfirmBody,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 12,
              color: colors.muted,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: Text(
                AppLocalizations.of(dCtx)!.cancelLabel,
                style: TextStyle(fontFamily: kMonoFamily, color: colors.muted),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.accent,
                foregroundColor: colors.onAccent,
              ),
              onPressed: () => Navigator.of(dCtx).pop(true),
              child: Text(
                AppLocalizations.of(dCtx)!.qaStartNew,
                style: const TextStyle(fontFamily: kMonoFamily),
              ),
            ),
          ],
        );
      },
    );
    if (confirm != true) return;
    try {
      await vm.newSession();
    } on ActionFailure catch (e) {
      // The sheet is already closed, so its `vm.errors` listener is gone —
      // surface the failure toast directly through the captured messenger.
      _showError(e.message);
      return;
    } catch (_) {
      return;
    }
    // action_ok — wipe the local chat mirror so the UI reflects the fresh
    // session. The sheet is already closed; no success toast (quiet action,
    // the cleared chat is feedback enough).
    await widget.onSessionReset?.call();
  }

  Future<void> _onThinking(
    QuickActionsViewModel vm,
    ThinkingLevel level,
  ) async {
    try {
      await vm.setThinking(level);
    } catch (_) {
      /* surfaced via vm.errors */
    }
  }

  /// Plan/28-era actions stay quiet on success; a daemon restart is loud —
  /// the connection is about to drop, so tell the user what is happening.
  Future<void> _onRestartDaemon(QuickActionsViewModel vm) async {
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    // Read the label before the await: after the restart the sheet may be
    // gone, and reading l10n off a BuildContext across an async gap is
    // exactly what the lint flags.
    final restartingLabel =
        AppLocalizations.of(rootNavigator.context)!.qaRestarting;
    Navigator.of(context).pop();
    final confirm = await showDialog<bool>(
      context: rootNavigator.context,
      builder: (dCtx) {
        final colors = dCtx.colors;
        return AlertDialog(
          backgroundColor: colors.bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.border),
          ),
          title: Text(
            AppLocalizations.of(dCtx)!.qaRestartConfirmTitle,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 14,
              color: colors.text,
            ),
          ),
          content: Text(
            AppLocalizations.of(dCtx)!.qaRestartConfirmBody,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 12,
              color: colors.muted,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: Text(
                AppLocalizations.of(dCtx)!.cancelLabel,
                style: TextStyle(fontFamily: kMonoFamily, color: colors.muted),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.accent,
                foregroundColor: colors.bg,
              ),
              onPressed: () => Navigator.of(dCtx).pop(true),
              child: Text(
                AppLocalizations.of(dCtx)!.qaRestartConfirmAction,
                style: TextStyle(fontFamily: kMonoFamily),
              ),
            ),
          ],
        );
      },
    );
    if (confirm != true) return;
    try {
      await vm.restartDaemon();
    } catch (_) {
      // surfaced via vm.errors toast
      return;
    }
    if (!rootNavigator.context.mounted) return;
    widget.messenger.showSnackBar(
      SnackBar(
        content: Text(
          restartingLabel,
          style: TextStyle(fontFamily: kMonoFamily),
        ),
      ),
    );
  }

  Future<void> _openModelPicker(QuickActionsViewModel vm) async {
    await showModelPickerSheet(context, vm: vm);
  }
}

// ---------------------------------------------------------------------------
// UI pieces
// ---------------------------------------------------------------------------

class _DragHandle extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: context.colors.border,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  final String text;
  const _SheetTitle({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: TextStyle(
            fontFamily: kMonoFamily,
            fontSize: 12,
            color: context.colors.muted,
            letterSpacing: 0.4,
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) =>
      Divider(color: context.colors.border, height: 1, thickness: 1);
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final bool busy;
  final VoidCallback onTap;
  const _ActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: colors.accent, size: 18),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 13,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 11,
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (busy)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: colors.accent,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  /// Display label — `WireModel.name` when the catalogue is loaded,
  /// otherwise the `room_meta.model` string. `null` falls back to the
  /// generic placeholder. Reads cheap so the picker can lazy-load.
  final String? currentLabel;
  final bool busy;
  final VoidCallback onTap;
  const _ModelRow({
    required this.currentLabel,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = currentLabel ?? (busy ? 'Switching…' : 'Choose a model');
    return InkWell(
      key: const Key('qa-model-row'),
      onTap: busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(LucideIcons.memoryStick, color: colors.accent, size: 18),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Model',
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 11,
                      color: colors.muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 13,
                      color: colors.text,
                    ),
                  ),
                ],
              ),
            ),
            if (busy)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: colors.accent,
                ),
              )
            else
              Icon(LucideIcons.chevronRight, color: colors.muted, size: 18),
          ],
        ),
      ),
    );
  }
}

/// Item 6 — approval-policy quick switch. Edits the Pi policy's wildcard
/// `"*"` device tier — the default applied to every paired device without
/// its own rule: readonly / chat / tools / full.
class _PolicyRow extends StatefulWidget {
  const _PolicyRow();

  @override
  State<_PolicyRow> createState() => _PolicyRowState();
}

class _PolicyRowState extends State<_PolicyRow> {
  DevicePolicyClient? _client;

  /// Null when the harness doesn't register a ConnectionManager — the row
  /// degrades to "unknown" instead of breaking the whole sheet.
  DevicePolicyClient? _clientOf() {
    if (_client != null) return _client;
    final ConnectionManager conn;
    try {
      conn = injector.get<ConnectionManager>();
    } catch (_) {
      return null;
    }
    _client = DevicePolicyClient(conn)
      ..onChanged = () {
        if (mounted) setState(() {});
      }
      ..refresh();
    return _client;
  }

  @override
  void dispose() {
    _client?.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final client = _clientOf();
    if (client == null) return;
    final chosen = await showModalBottomSheet<DeviceRole>(
      context: context,
      backgroundColor: context.colors.bg,
      builder: (sheetCtx) {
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
                    r == client.defaultRole
                        ? Icons.check_circle
                        : Icons.circle_outlined,
                    size: 18,
                    color: r == client.defaultRole
                        ? colors.accent
                        : colors.muted2,
                  ),
                  title: Text(
                    switch (r) {
                      DeviceRole.readonly => l10n.roleReadonly,
                      DeviceRole.chat => l10n.roleChat,
                      DeviceRole.tools => l10n.roleTools,
                      DeviceRole.full => l10n.roleFull,
                    },
                    style: TextStyle(color: colors.text, fontSize: 13.5),
                  ),
                  onTap: () => Navigator.of(sheetCtx).pop(r),
                ),
            ],
          ),
        );
      },
    );
    if (chosen != null) await client.setDefault(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    final client = _clientOf();
    final role = client?.defaultRole;
    final label = role == null
        ? l10n.policyUnknown
        : switch (role!) {
            DeviceRole.readonly => l10n.roleReadonly,
            DeviceRole.chat => l10n.roleChat,
            DeviceRole.tools => l10n.roleTools,
            DeviceRole.full => l10n.roleFull,
          };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Icon(LucideIcons.shield, color: colors.accent, size: 18),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.policyQuickTitle,
                  style: TextStyle(color: colors.text, fontSize: 13.5),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(color: colors.muted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(LucideIcons.chevronRight, size: 16, color: colors.muted2),
            onPressed: _pick,
          ),
        ],
      ),
    );
  }
}

class _ThinkingRow extends StatelessWidget {
  final ThinkingLevel? current;
  final bool busy;
  final ValueChanged<ThinkingLevel> onPick;
  const _ThinkingRow({
    required this.current,
    required this.busy,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.brain, color: colors.accent, size: 18),
              const SizedBox(width: 14),
              Text(
                'Thinking',
                style: TextStyle(
                  fontFamily: kMonoFamily,
                  fontSize: 11,
                  color: colors.muted,
                ),
              ),
              const Spacer(),
              if (busy)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: colors.accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _ThinkingSegmented(current: current, disabled: busy, onPick: onPick),
        ],
      ),
    );
  }
}

class _ThinkingSegmented extends StatelessWidget {
  final ThinkingLevel? current;
  final bool disabled;
  final ValueChanged<ThinkingLevel> onPick;
  const _ThinkingSegmented({
    required this.current,
    required this.disabled,
    required this.onPick,
  });

  // Short label shown in the segmented buttons. Matches the SDK's
  // ThinkingLevel order (off → xhigh).
  static const _labels = <ThinkingLevel, String>{
    ThinkingLevel.off: 'off',
    ThinkingLevel.minimal: 'min',
    ThinkingLevel.low: 'low',
    ThinkingLevel.medium: 'med',
    ThinkingLevel.high: 'high',
    ThinkingLevel.xhigh: 'x',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: context.colors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          for (final level in ThinkingLevel.values)
            Expanded(
              child: _SegButton(
                key: Key('qa-thinking-${level.wire}'),
                label: _labels[level]!,
                selected: current == level,
                disabled: disabled,
                onTap: () => onPick(level),
              ),
            ),
        ],
      ),
    );
  }
}

class _SegButton extends StatelessWidget {
  final String label;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;
  const _SegButton({
    super.key,
    required this.label,
    required this.selected,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      onTap: disabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.15)
              : Colors.transparent,
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 11,
              color: disabled
                  ? colors.muted.withValues(alpha: 0.5)
                  : selected
                  ? colors.accent
                  : colors.text,
            ),
          ),
        ),
      ),
    );
  }
}
