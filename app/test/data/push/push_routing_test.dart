// Plan/36 — push notification room_id resolution.
import 'package:app/data/local/records/session_index_record.dart';
import 'package:app/data/push/push_routing.dart';
import 'package:app/pairing/storage.dart';
import 'package:flutter_test/flutter_test.dart';

PeerRecord _peer(
  String epk, {
  String? roomId,
  String? nickname,
  String sessionName = 'Pi',
}) =>
    PeerRecord(
      remoteEpk: epk,
      sessionName: sessionName,
      relayUrl: 'https://relay.example',
      pairedAt: '2026-12-15T00:00:00Z',
      roomId: roomId,
      nickname: nickname,
    );

void main() {
  test('matches session index entries with their display name', () {
    final out = resolvePushTargets(
      'r1',
      sessions: const [
        SessionIndexRecord(epk: 'e1', roomId: 'r1', displayName: 'CLiLde'),
        SessionIndexRecord(epk: 'e2', roomId: 'r2', displayName: 'Other'),
      ],
      peers: const [],
    );
    expect(out.map((t) => t.key).toList(), ['e1:r1']);
    expect(out.single.displayName, 'CLiLde');
  });

  test('falls back to peers bound to the room, nickname over sessionName', () {
    final out = resolvePushTargets(
      'r1',
      sessions: const [],
      peers: [
        _peer('e1', roomId: 'r1', nickname: 'Work'),
        _peer('e2', roomId: 'r2', sessionName: 'Other'),
      ],
    );
    expect(out.single.displayName, 'Work');
    expect(out.single.key, 'e1:r1');
  });

  test('dedupes index + peer entries for the same session', () {
    final out = resolvePushTargets(
      'r1',
      sessions: const [
        SessionIndexRecord(epk: 'e1', roomId: 'r1', displayName: 'CLiLde'),
      ],
      peers: [_peer('e1', roomId: 'r1')],
    );
    expect(out.length, 1);
  });

  test('ambiguous room id across two Pis returns both candidates', () {
    final out = resolvePushTargets(
      'main',
      sessions: const [],
      peers: [
        _peer('e1', roomId: 'main', sessionName: 'A'),
        _peer('e2', roomId: 'main', sessionName: 'B'),
      ],
    );
    expect(out.map((t) => t.epk).toList(), ['e1', 'e2']);
  });

  test('unknown or empty room id yields no targets', () {
    expect(
      resolvePushTargets('nope', sessions: const [], peers: [_peer('e1', roomId: 'r1')]),
      isEmpty,
    );
    expect(
      resolvePushTargets('', sessions: const [], peers: [_peer('e1', roomId: '')]),
      isEmpty,
    );
  });
}
