import 'dart:async';

import 'package:cockpit/app/cockpit/data/remote/pi_daemon_client.dart';
import 'package:cockpit/app/cockpit/ui/remote/pi_daemon_scope.dart';
import 'package:cockpit/app/cockpit/ui/widgets/confirm_dialog.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

Future<void> showPiDaemonsDialog(
  BuildContext context, {
  required String hostName,
  required String sshTarget,
  required PiDaemonClient client,
  // Plan 123 W9: host-level entries keep the default (whole host); the
  // workspace π entry passes a directory scope.
  PiDaemonScope scope = const PiDaemonScope.host(),
}) => showDialog<void>(
  context: context,
  barrierColor: context.colors.scrim,
  barrierDismissible: false,
  builder: (_) => PiDaemonsDialog(
    hostName: hostName,
    sshTarget: sshTarget,
    client: client,
    scope: scope,
  ),
);

class PiDaemonsDialog extends StatefulWidget {
  const PiDaemonsDialog({
    super.key,
    required this.hostName,
    required this.sshTarget,
    required this.client,
    this.scope = const PiDaemonScope.host(),
  });

  final String hostName;
  final String sshTarget;
  final PiDaemonClient client;
  final PiDaemonScope scope;

  @override
  State<PiDaemonsDialog> createState() => _PiDaemonsDialogState();
}

class _PiDaemonsDialogState extends State<PiDaemonsDialog> {
  List<PiDaemon>? _daemons;
  PiDaemonFailure? _listError;
  PiDaemonFailure? _actionError;
  bool _loading = true;
  bool _confirming = false;
  bool _applying = false;

  bool get _busy => _loading || _confirming || _applying;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final daemons = widget.scope.filter(await widget.client.list());
      if (!mounted) return;
      setState(() {
        _daemons = daemons;
        _listError = null;
      });
    } on PiDaemonFailure catch (failure) {
      if (mounted) setState(() => _listError = failure);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _applying = false;
        });
      }
    }
  }

  void _refresh() {
    if (_busy) return;
    setState(() {
      _loading = true;
      _actionError = null;
    });
    unawaited(_read());
  }

  Future<void> _apply(PiDaemonAction action, PiDaemon daemon) async {
    if (_busy || _listError != null) return;
    final tr = context.t.settings.remoteHosts.piDaemons;
    final label = _actionLabel(action);
    if (action != PiDaemonAction.start) {
      setState(() => _confirming = true);
      final confirmed = await showConfirmDialog(
        context,
        title: label,
        message: action == PiDaemonAction.stop
            ? tr.confirmStop(name: daemon.name)
            : tr.confirmRestart(name: daemon.name),
        confirmLabel: label,
        danger: true,
      );
      if (!mounted) return;
      if (!confirmed) {
        setState(() => _confirming = false);
        return;
      }
    }
    setState(() {
      _confirming = false;
      _applying = true;
      _actionError = null;
    });
    try {
      await widget.client.apply(action, daemon.id);
    } on PiDaemonFailure catch (failure) {
      if (mounted) setState(() => _actionError = failure);
    }
    // A failed/aborted reply does not mean the mutation did not happen.
    // Refresh read-only; never repeat the action automatically.
    if (mounted) await _read();
  }

  String _actionLabel(PiDaemonAction action) {
    final tr = context.t.settings.remoteHosts.piDaemons;
    return switch (action) {
      PiDaemonAction.start => tr.start,
      PiDaemonAction.stop => tr.stop,
      PiDaemonAction.restart => tr.restart,
    };
  }

  String _failureLabel(PiDaemonFailure failure) {
    final tr = context.t.settings.remoteHosts.piDaemons;
    return switch (failure) {
      PiDaemonFailure.unsupportedHost => tr.unsupportedHost,
      PiDaemonFailure.missingCli => tr.missingCli,
      PiDaemonFailure.supervisorUnavailable => tr.supervisorUnavailable,
      PiDaemonFailure.invalidReply => tr.invalidReply,
      PiDaemonFailure.rejected => tr.rejected,
      PiDaemonFailure.connection => tr.connectionError,
      PiDaemonFailure.busy => tr.busy,
    };
  }

  Widget _daemonRow(PiDaemon daemon) {
    final tr = context.t.settings.remoteHosts.piDaemons;
    final state = switch (daemon.state) {
      PiDaemonState.running => tr.running,
      PiDaemonState.stopped => tr.stopped,
      PiDaemonState.starting => tr.starting,
      PiDaemonState.crashed => tr.crashed,
    };
    final canAct = !_busy && _listError == null;
    final running = daemon.state == PiDaemonState.running;
    final canStart = switch (daemon.state) {
      PiDaemonState.stopped || PiDaemonState.crashed => true,
      _ => false,
    };
    final colors = context.colors;
    final (dotColor, stateColor) = switch (daemon.state) {
      PiDaemonState.running => (colors.online, colors.online),
      PiDaemonState.stopped => (colors.text3, colors.text2),
      PiDaemonState.starting => (colors.warn, colors.warn),
      PiDaemonState.crashed => (colors.error, colors.error),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  daemon.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typo.body.copyWith(
                    color: colors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                liveRegion: daemon.state == PiDaemonState.starting,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: state,
                        style: context.typo.label.copyWith(
                          color: stateColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (daemon.pid case final int pid)
                        TextSpan(
                          text: ' · ${tr.pid(value: pid)}',
                          style: context.typo.label.copyWith(
                            color: colors.text2,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Row(
              children: [
                Text(
                  tr.cwdLabel,
                  style: context.typo.label.copyWith(color: colors.text3),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.scope.displayPath(daemon.cwd),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typo.label.copyWith(color: colors.text2),
                  ),
                ),
              ],
            ),
          ),
          if (canStart)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: PrimaryButton(
                size: ButtonSize.small,
                onPressed: canAct
                    ? () => _apply(PiDaemonAction.start, daemon)
                    : null,
                child: Text(tr.start),
              ),
            ),
          if (running)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final action in [
                    PiDaemonAction.stop,
                    PiDaemonAction.restart,
                  ])
                    GhostButton(
                      density: ButtonDensity.compact,
                      size: ButtonSize.small,
                      onPressed: canAct ? () => _apply(action, daemon) : null,
                      child: Text(_actionLabel(action)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.settings.remoteHosts.piDaemons;
    final colors = context.colors;
    final theme = Theme.of(context);
    final daemons = _daemons;
    return PopScope(
      canPop: !_applying,
      // shadcn 0.0.52 AlertDialog lays [content] out with unbounded height, so
      // a scroll view there never scrolls and long lists run underneath the
      // action row. Mirror AlertDialog's own structure (ModalBackdrop +
      // ModalContainer) so the list receives the real remaining height while
      // the actions stay pinned and reachable on small screens / large text.
      child: ModalBackdrop(
        borderRadius: theme.borderRadiusXxl,
        barrierColor: Colors.black.withValues(alpha: 0.8),
        surfaceClip: ModalBackdrop.shouldClipSurface(theme.surfaceOpacity),
        child: ModalContainer(
          fillColor: theme.colorScheme.popover,
          filled: true,
          borderRadius: theme.borderRadiusXxl,
          borderWidth: 1 * theme.scaling,
          borderColor: theme.colorScheme.muted,
          padding: EdgeInsets.all(
            theme.density.baseContainerPadding * theme.scaling * 1.5,
          ),
          surfaceBlur: theme.surfaceBlur,
          surfaceOpacity: theme.surfaceOpacity,
          child: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            tr.title(host: widget.hostName),
                            style: context.typo.title.copyWith(
                              color: colors.text,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr.subtitle,
                          style: context.typo.body.copyWith(
                            color: colors.text2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr.sshTarget(target: widget.sshTarget),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.typo.label.copyWith(
                            color: colors.text2,
                          ),
                        ),
                        if (!widget.scope.isHost) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Text(
                                tr.cwdLabel,
                                style: context.typo.label.copyWith(
                                  color: colors.text3,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  widget.scope.root!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.typo.label.copyWith(
                                    color: colors.text2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        if (_loading || _applying)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _applying ? tr.applying : tr.loading,
                              style: context.typo.body.copyWith(
                                color: colors.text2,
                              ),
                            ),
                          ),
                        if (_actionError case final failure?)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              tr.actionFailed(detail: _failureLabel(failure)),
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        if (_listError case final failure?)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _failureLabel(failure),
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        if (!_busy &&
                            _listError == null &&
                            daemons?.isEmpty == true)
                          Text(
                            widget.scope.isHost ? tr.empty : tr.workspaceEmpty,
                            style: context.typo.body.copyWith(
                              color: colors.text2,
                            ),
                          ),
                        if (_listError == null && daemons != null) ...[
                          for (final daemon in daemons) _daemonRow(daemon),
                          if (daemons.any(
                            (daemon) => daemon.state == PiDaemonState.running,
                          )) ...[
                            const SizedBox(height: 12),
                            Text(
                              tr.remotePiHint,
                              style: context.typo.body.copyWith(
                                color: colors.text2,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
                SizedBox(height: theme.density.baseGap * theme.scaling * 2),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlineButton(
                      density: ButtonDensity.compact,
                      size: ButtonSize.small,
                      onPressed: _busy ? null : _refresh,
                      child: Text(tr.refresh),
                    ),
                    GhostButton(
                      density: ButtonDensity.compact,
                      size: ButtonSize.small,
                      onPressed: _applying
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: Text(tr.close),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
