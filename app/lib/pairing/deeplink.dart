import 'package:app/pairing/storage.dart';
import 'package:flutter/foundation.dart';

/// Resolved deep-link target: peer + room matched by cwd.
class DeeplinkMatch {
  final String epk;
  final String roomId;
  final String title;
  final String device;
  const DeeplinkMatch({
    required this.epk,
    required this.roomId,
    required this.title,
    required this.device,
  });
}

String _base(String p) => p.split('/').where((s) => s.isNotEmpty).last;

/// Pure matcher: find the room whose cwd equals [cwd] (exact first,
/// then basename fallback). Returns null when nothing matches.
DeeplinkMatch? matchRoomByCwd(
  List<(PeerRecord, List<PersistedRoom>)> peersRooms,
  String cwd,
) {
  DeeplinkMatch? best;
  for (final (peer, rooms) in peersRooms) {
    for (final r in rooms) {
      final c = r.cwd;
      if (c == null || c.isEmpty) continue;
      final exact = c == cwd;
      final baseEq = !exact && _base(c) == _base(cwd);
      if (!exact && !baseEq) continue;
      final m = DeeplinkMatch(
        epk: peer.remoteEpk,
        roomId: r.roomId,
        title: r.localName ?? r.name ?? _base(c),
        device: peer.nickname ?? peer.sessionName,
      );
      if (exact) return m;
      best ??= m;
    }
  }
  return best;
}

/// Pull the pending deep-link target and poll until the matching room
/// shows up (mesh room sync may lag boot). No-op when no target pending.
Future<void> handleDeeplinkTarget({
  required Future<String?> Function() takeTarget,
  required Future<List<PeerRecord>> Function() listPeers,
  required Future<List<PersistedRoom>> Function(String epk) loadRooms,
  required void Function(DeeplinkMatch m) onSelect,
  int maxSeconds = 25,
}) async {
  final target = await takeTarget();
  debugPrint('DEEPLINK target=$target');
  if (target == null || target.isEmpty) return;
  for (var i = 0; i < maxSeconds; i++) {
    try {
      final peers = await listPeers();
      final pairs = <(PeerRecord, List<PersistedRoom>)>[];
      for (final p in peers) {
        pairs.add((p, await loadRooms(p.remoteEpk)));
      }
      debugPrint(
        'DEEPLINK poll peers=${peers.length} '
        'rooms=${pairs.map((p) => p.$2.length).join(',')} '
        'cwds=${pairs.expand((p) => p.$2.take(3).map((r) => (r.cwd ?? '-'))).join('|')}',
      );
      final m = matchRoomByCwd(pairs, target);
      if (m != null) {
        debugPrint('DEEPLINK match room=${m.roomId}');
        onSelect(m);
        return;
      }
    } catch (_) {}
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}
