import 'dart:async';

import 'package:app/data/transport/connection_manager.dart';
import 'package:app/protocol/protocol.dart';

/// Item 6 — small client for the Pi's per-device policy (policy.json
/// "devices"). Exposes the default tier — the `"*"` wildcard entry, which
/// the Pi applies to every device without its own rule — for the quick
/// actions "approval policy" row.
class DevicePolicyClient {
  DevicePolicyClient(this._conn);

  final ConnectionManager _conn;
  StreamSubscription<ServerMessage>? _sub;
  int _reqSeq = 0;

  /// The wildcard tier; null when unknown (not fetched / old Pi / offline).
  DeviceRole? defaultRole;

  /// Called after every confirmed fetch or optimistic change.
  void Function()? onChanged;

  /// (Re)arm the reply listener and ask the Pi for the current tiers.
  void refresh() {
    final ch = _conn.channel;
    if (ch == null) return;
    _sub?.cancel();
    _sub = ch.serverMessages.listen(
      (msg) {
        if (msg is PolicyCurrent) {
          for (final d in msg.devices) {
            if (d.id == '*') defaultRole = d.role;
          }
          onChanged?.call();
        }
      },
      onError: (_) {},
    );
    unawaited(
      ch.send(DevicePolicyGet(id: 'policy-${_reqSeq++}')).catchError((_) {}),
    );
  }

  /// Optimistically set the wildcard tier and confirm via the Pi's reply.
  Future<void> setDefault(DeviceRole role) async {
    final ch = _conn.channel;
    if (ch == null) return;
    defaultRole = role;
    onChanged?.call();
    refresh();
    await ch
        .send(
          DevicePolicySet(id: 'policy-${_reqSeq++}', deviceId: '*', role: role),
        )
        .catchError((_) {});
  }

  void dispose() {
    _sub?.cancel();
  }
}
