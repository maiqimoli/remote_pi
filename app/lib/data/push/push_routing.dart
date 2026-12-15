// Plan/36 — resolve a push notification's `room_id` to local sessions.
//
// A notification only carries `room_id` (no epk). Match it against local
// state: the durable session index first (has displayName), then peer records
// bound to that room. 0 matches → caller falls back to the home list; >1 →
// ambiguous (same room id on two paired Pis), caller disambiguates by
// displayName.

import 'package:app/data/local/records/session_index_record.dart';
import 'package:app/pairing/storage.dart';

class PushSessionTarget {
  final String epk;
  final String roomId;
  final String displayName;

  const PushSessionTarget({
    required this.epk,
    required this.roomId,
    required this.displayName,
  });

  String get key => '$epk:$roomId';
}

List<PushSessionTarget> resolvePushTargets(
  String roomId, {
  required Iterable<SessionIndexRecord> sessions,
  required Iterable<PeerRecord> peers,
}) {
  if (roomId.isEmpty) return const <PushSessionTarget>[];
  final seen = <String>{};
  final out = <PushSessionTarget>[];
  void add(String epk, String rid, String name) {
    if (!seen.add('$epk:$rid')) return;
    out.add(PushSessionTarget(epk: epk, roomId: rid, displayName: name));
  }

  for (final s in sessions) {
    if (s.roomId == roomId) add(s.epk, s.roomId, s.displayName);
  }
  for (final p in peers) {
    if (p.roomId == roomId) add(p.remoteEpk, roomId, p.nickname ?? p.sessionName);
  }
  return out;
}
