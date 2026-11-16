import 'package:flutter_test/flutter_test.dart';
import 'package:app/pairing/deeplink.dart';
import 'package:app/pairing/storage.dart';

PeerRecord _peer(String epk) => PeerRecord(
  remoteEpk: epk,
  sessionName: 'moli-home',
  relayUrl: 'ws://relay:3000',
  pairedAt: '2026-01-01T00:00:00Z',
);

void main() {
  test('exact cwd match wins', () {
    final rooms = [
      PersistedRoom(roomId: 'roomA', startedAt: 1, cwd: '/home/moli/sbox/CLiLde', name: 'CLiLde'),
      PersistedRoom(roomId: 'roomB', startedAt: 2, cwd: '/home/maiqi/Delivery/YUNXI', name: 'YUNXI'),
    ];
    final m = matchRoomByCwd([(_peer('EPK1'), rooms)], '/home/moli/sbox/CLiLde');
    expect(m, isNotNull);
    expect(m!.roomId, 'roomA');
    expect(m.epk, 'EPK1');
    expect(m.title, 'CLiLde');
    expect(m.device, 'moli-home');
  });

  test('basename fallback when exact cwd missing', () {
    final rooms = [PersistedRoom(roomId: 'roomA', startedAt: 1, cwd: '/home/moli/sbox/CLiLde')];
    final m = matchRoomByCwd([(_peer('EPK1'), rooms)], '/elsewhere/CLiLde');
    expect(m, isNotNull);
    expect(m!.roomId, 'roomA');
  });

  test('no match returns null', () {
    final rooms = [PersistedRoom(roomId: 'roomA', startedAt: 1, cwd: '/home/moli/sbox/CLiLde')];
    expect(matchRoomByCwd([(_peer('EPK1'), rooms)], '/home/x/Other'), isNull);
  });

  test('rooms without cwd are skipped', () {
    final rooms = [PersistedRoom(roomId: 'roomA', startedAt: 1)];
    expect(matchRoomByCwd([(_peer('EPK1'), rooms)], '/home/x/Other'), isNull);
  });
}
