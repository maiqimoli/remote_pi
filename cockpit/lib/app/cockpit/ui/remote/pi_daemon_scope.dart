import 'package:cockpit/app/cockpit/data/remote/pi_daemon_client.dart';

/// Optional directory scope of the Pi sessions panel (plan 123, W9).
///
/// Host-level entries (host card, long-press menu) keep [PiDaemonScope.host]
/// and list every registered session of the host. The workspace `π` entry
/// passes [PiDaemonScope.workspace] so the panel only lists sessions whose
/// `cwd` is the project root itself or lies below it. A scope that cannot be
/// confirmed is never widened to the whole host.
class PiDaemonScope {
  /// Whole host — existing behaviour of the host-level entries.
  const PiDaemonScope.host() : root = null;

  /// Only sessions inside the canonical remote directory [root].
  const PiDaemonScope.workspace(this.root);

  /// Canonical remote absolute directory, or `null` for the whole host.
  final String? root;

  bool get isHost => root == null;

  /// Lexically normalized remote POSIX absolute directory: no trailing slash
  /// (except `/`), no empty, `.` or `..` segments. Returns `null` when
  /// [path] is not an absolute path, i.e. the scope cannot be confirmed.
  static String? canonical(String? path) {
    if (path == null || !path.startsWith('/')) return null;
    final segments = <String>[];
    for (final segment in path.split('/')) {
      switch (segment) {
        case '' || '.':
          break;
        case '..':
          if (segments.isNotEmpty) segments.removeLast();
        default:
          segments.add(segment);
      }
    }
    return '/${segments.join('/')}';
  }

  /// Workspace scope for the remote directory [remotePath], or `null` when
  /// it cannot be confirmed (missing or not an absolute path).
  static PiDaemonScope? forWorkspace(String? remotePath) {
    final root = canonical(remotePath);
    return root == null ? null : PiDaemonScope.workspace(root);
  }

  /// [cwd] shown relative to the scope root (the panel header already prints
  /// the root, so repeating it on every row would only eat width). Host scope
  /// keeps the absolute path — there is no header to anchor it.
  String displayPath(String cwd) {
    final base = root;
    if (base == null) return cwd;
    final dir = canonical(cwd);
    if (dir == null) return cwd;
    if (dir == base) return '.';
    if (base == '/') return dir.substring(1);
    return dir.startsWith('$base/') ? dir.substring(base.length + 1) : dir;
  }

  /// Whether [daemon] belongs to this scope.
  bool includes(PiDaemon daemon) {
    final root = this.root;
    return root == null || withinRoot(daemon.cwd, root);
  }

  /// [daemons] restricted to this scope (unchanged order, growable: false).
  List<PiDaemon> filter(Iterable<PiDaemon> daemons) =>
      daemons.where(includes).toList(growable: false);

  /// Directory-boundary check on canonical paths: [cwd] is [root] itself or a
  /// subdirectory of it. A bare string prefix is not enough — `/srv/P-old`
  /// is not inside `/srv/P`. A [cwd] that is not an absolute path never
  /// matches; an unconfirmable [root] matches nothing.
  static bool withinRoot(String cwd, String root) {
    final base = canonical(root);
    final dir = canonical(cwd);
    if (base == null || dir == null) return false;
    return dir == base || base == '/' || dir.startsWith('$base/');
  }
}

