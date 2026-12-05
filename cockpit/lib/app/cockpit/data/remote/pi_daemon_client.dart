import 'dart:convert';

/// Only these mutations are exposed to the UI; `list` is a read-only call.
enum PiDaemonAction { start, stop, restart }

enum PiDaemonState { running, stopped, starting, crashed }

enum PiDaemonFailure implements Exception {
  unsupportedHost,
  missingCli,
  supervisorUnavailable,
  invalidReply,
  rejected,
  connection,
  busy,
}

class PiDaemon {
  const PiDaemon({
    required this.id,
    required this.name,
    required this.cwd,
    required this.state,
    required this.pid,
    this.relayOnline,
    this.working,
    this.viewers,
  });

  final String id;
  final String name;
  final String cwd;
  final PiDaemonState state;
  final int? pid;

  /// plan/123 L2 (narrow): the daemon's relay WebSocket is up, as reported
  /// by the supervisor (`relay_online` in `remote-pi-daemon list`). Null when
  /// the host runs an older supervisor that does not report it.
  final bool? relayOnline;

  /// plan/123 E4: the daemon has an in-flight agent turn right now. Null
  /// when the host does not report it.
  final bool? working;

  /// plan/123 E2: how many relay peers (paired apps) are subscribed to this
  /// daemon's room. Null when the host does not report it.
  final int? viewers;
}

class PiDaemonClient {
  PiDaemonClient(this._exec);

  final Future<(int, String, String)> Function(String) _exec;
  bool _busy = false;

  // pi-extension/src/daemon/id.ts: sha256(realpath(cwd)), first 8 hex chars.
  static final _id = RegExp(r'^[a-f0-9]{8}$');
  static bool _validId(String id) => id.length == 8 && _id.hasMatch(id);

  // Only the fixed command and validated hex ID can reach the POSIX shell.
  static const _cli = r'"$HOME/.pi/remote/bin/remote-pi-daemon"';
  static const _prefix = 'if [ ! -x $_cli ]; then exit 88; fi; exec $_cli';

  Future<List<PiDaemon>> list() async {
    final reply = await _request('$_prefix list', queue: true);
    final data = reply['data'];
    if (data is! Map<String, dynamic> || data['daemons'] is! List) {
      throw PiDaemonFailure.invalidReply;
    }
    final ids = <String>{};
    return List.unmodifiable(
      (data['daemons'] as List).map((row) {
        if (row case {
          'id': final String id,
          'name': final String name,
          'cwd': final String cwd,
          'state': final String stateName,
        } when _validId(id) && ids.add(id)) {
          final pid = row['pid'];
          final state = PiDaemonState.values.asNameMap()[stateName];
          final relayOnline = row['relay_online'];
          final working = row['working'];
          final viewers = row['viewers'];
          if (state != null &&
              (pid == null || (pid is int && pid > 0)) &&
              (relayOnline == null || relayOnline is bool) &&
              (working == null || working is bool) &&
              (viewers == null || (viewers is int && viewers >= 0))) {
            return PiDaemon(
              id: id,
              name: name,
              cwd: cwd,
              state: state,
              pid: pid as int?,
              relayOnline: relayOnline as bool?,
              working: working as bool?,
              viewers: viewers as int?,
            );
          }
        }
        throw PiDaemonFailure.invalidReply;
      }),
    );
  }

  Future<void> apply(PiDaemonAction action, String id) async {
    if (!_validId(id)) throw ArgumentError.value(id, 'id', 'Invalid daemon ID');
    await _request('$_prefix ${action.name} $id');
  }

  /// [queue] = pedido somente-leitura (`list`): duas linhas do rail (host e
  /// workspace) compartilham o cliente do connector e colhem a cada tique, então
  /// quem chega com outro pedido em andamento espera em vez de falhar. Ação de
  /// mutação nunca entra na fila — repetir um stop/restart cuja resposta se
  /// perdeu poderia chegar duas vezes ao supervisor.
  Future<Map<String, dynamic>> _request(
    String command, {
    bool queue = false,
  }) async {
    while (_busy) {
      if (!queue) throw PiDaemonFailure.busy;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    _busy = true;
    try {
      final (code, stdout, stderr) = await _exec(command);
      if (code == 88) throw PiDaemonFailure.missingCli;
      if (code != 0 && stdout.trim().isEmpty) {
        if (stderr.startsWith('error: cannot reach supervisor') ||
            stderr.startsWith('error: timeout waiting for supervisor reply')) {
          throw PiDaemonFailure.supervisorUnavailable;
        }
        throw PiDaemonFailure.rejected;
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(stdout);
      } on FormatException {
        throw PiDaemonFailure.invalidReply;
      }
      if (decoded is! Map<String, dynamic> || decoded['ok'] is! bool) {
        throw PiDaemonFailure.invalidReply;
      }
      if (code != 0 || decoded['ok'] != true) throw PiDaemonFailure.rejected;
      return decoded;
    } finally {
      _busy = false;
    }
  }
}
