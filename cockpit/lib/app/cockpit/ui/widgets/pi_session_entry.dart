import 'package:cockpit/app/cockpit/ui/remote/pi_daemon_scope.dart';
import 'package:cockpit/app/cockpit/ui/remote/pi_daemons_dialog.dart';
import 'package:cockpit/app/cockpit/ui/viewmodels/cockpit_viewmodel.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/app/core/ui/widgets/app_tooltip.dart';
import 'package:cockpit/app/core/ui/widgets/hover_tap.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// `π` entry on the current project title row (plan 123, W9).
///
/// Follows the *selected* remote workspace and nothing else: the entry is
/// hidden for local workspaces and the system terminal, and its target is
/// resolved again on every tap from the selected project, so switching
/// projects never reuses the previous host or directory. No other host is
/// used as a fallback. The panel is only opened when both the SSH host and
/// the remote directory are confirmed; otherwise the entry explains the
/// missing condition and sends no request. Nothing connects or starts Pi
/// just by showing the entry.
class PiSessionEntry extends StatelessWidget {
  const PiSessionEntry({super.key});

  @override
  Widget build(BuildContext context) {
    final tr = context.t.cockpit.topbar;
    // Rebuild only when the selected workspace, its host or its directory
    // changes — not on every VM notify (terminal output, git status, …).
    final (id, hostId, root) = context.select<CockpitViewModel, (String?, String?, String?)>((
      vm,
    ) {
      final project = vm.selectedProject;
      if (project == null || !project.isRemoteTerminal) {
        return (null, null, null);
      }
      return (project.id, vm.remoteHostForWorkspace(project.id)?.id, vm.remoteRootOf(project.id));
    });
    if (id == null) return const SizedBox.shrink();
    final String? hint;
    if (hostId == null) {
      hint = tr.piSessionsNoHost;
    } else if (PiDaemonScope.forWorkspace(root) == null) {
      hint = tr.piSessionsNoRoot;
    } else {
      hint = null;
    }
    return PiSessionEntryButton(onTap: () => _open(context), hint: hint);
  }

  Future<void> _open(BuildContext context) async {
    // Resolved at tap time from the selected workspace: a project switch
    // between build and tap must not open the previous target.
    final vm = context.read<CockpitViewModel>();
    final project = vm.selectedProject;
    if (project == null || !project.isRemoteTerminal) return;
    final tr = context.t.cockpit.topbar;
    final host = vm.remoteHostForWorkspace(project.id);
    final scope = PiDaemonScope.forWorkspace(vm.remoteRootOf(project.id));
    if (host == null || scope == null) {
      if (!context.mounted) return;
      final message = host == null ? tr.piSessionsNoHost : tr.piSessionsNoRoot;
      showToast(
        context: context,
        location: ToastLocation.bottomRight,
        builder: (context, overlay) => SurfaceCard(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(message, style: context.typo.label),
          ),
        ),
      );
      return;
    }
    if (!context.mounted) return;
    await showPiDaemonsDialog(
      context,
      hostName: host.name,
      sshTarget: '${host.sshTarget}:${host.port}',
      client: vm.remoteHosts.piDaemonsFor(host),
      scope: scope,
    );
  }
}

/// The visible `π` + "Pi sessions" control. The glyph is the plain Greek
/// small letter π drawn with the existing typography (no icon font, no image
/// asset, single colour). Touch area is at least 48 dp wide and as tall as the
/// title bar allows. Below [narrowBreakpoint] only the glyph is shown; the
/// tooltip and the semantic label still say "Pi sessions" (plus [hint]).
class PiSessionEntryButton extends StatelessWidget {
  const PiSessionEntryButton({
    super.key,
    required this.onTap,
    this.hint,
  });

  final VoidCallback onTap;

  /// Missing condition (unbound host / no remote directory). Appended to the
  /// tooltip and to the semantic label so the entry explains itself.
  final String? hint;

  /// Same threshold as the shell's drawer breakpoint (portrait phones).
  static const double narrowBreakpoint = 600;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.cockpit.topbar;
    final colors = context.colors;
    final narrow = MediaQuery.sizeOf(context).width < narrowBreakpoint;
    final label = hint == null ? tr.piSessions : '${tr.piSessions}. $hint';
    return Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      child: AppTooltip(
        message: label,
        child: HoverTap(
          onTap: onTap,
          hoverColor: colors.panel3,
          borderRadius: BorderRadius.circular(5),
          child: ConstrainedBox(
            // 48 dp wide minimum; the 46 dp title bar bounds the height.
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'π',
                    style: context.typo.title.copyWith(
                      fontSize: 16,
                      color: colors.text,
                    ),
                  ),
                  if (!narrow) ...[
                    const SizedBox(width: 4),
                    Text(
                      tr.piSessions,
                      style: context.typo.label.copyWith(color: colors.text2),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


