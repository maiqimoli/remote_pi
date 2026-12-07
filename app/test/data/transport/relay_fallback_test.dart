import 'dart:convert';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/pairing/storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _official = 'https://RELAY-RP1.JACOBMOURA.WORK.:8443';
const _savedNets = 'https://RELAY.CLAWEDU.XIN.:8443/';
const _peer = PeerRecord(
  remoteEpk: 'fixture-peer',
  sessionName: 'Paired fixture',
  relayUrl: _official,
  pairedAt: '2026-01-01',
);

class _OnlineChannel extends Fake implements IChannel {}

class _RecordingConnection extends ConnectionManager {
  _RecordingConnection(PairingStorage storage, this.prefs, this.onlineUrl)
    : super(
        factory: (_, _) async => throw StateError('No network in tests'),
        storage: storage,
      );

  final Preferences prefs;
  final String onlineUrl;
  final attempts = <(String, String?)>[];
  ConnectionStatus _testStatus = const StatusOffline(reason: 'fixture');

  @override
  ConnectionStatus get status => _testStatus;

  @override
  Future<void> boot({String? preferredEpk}) async {
    final url = resolveRelayUrl(prefs);
    attempts.add((url, preferredEpk));
    if (url == onlineUrl) _testStatus = StatusOnline(_OnlineChannel());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const store = FlutterSecureStorage();

  test(
    'boot replaces the official preference, then skips official history',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _official,
        'prefs.relay_history': 'https://relay-rp1.jacobmoura.work\n$_savedNets',
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, _savedNets);
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await storage.savePeerSilent(_peer);
      await prefs.load();
      await prefs.setSelectedPeerEpk(_peer.remoteEpk);

      await bootWithRelayFallback(
        conn,
        prefs,
        preferredEpk: prefs.selectedPeerEpk,
      );

      expect(conn.attempts, [
        (kDefaultRelayUrl, _peer.remoteEpk),
        (_savedNets, _peer.remoteEpk),
      ]);
      expect(prefs.relayUrl, _savedNets);
      expect(prefs.relayHistory.single.label, 'NET');
      expect(await storage.listPeers(), [_peer]);
    },
  );

  test(
    'seeding a full history preserves custom routes and saved HTTPS spelling',
    () async {
      final customs = [for (var i = 1; i <= 8; i++) 'https://custom$i.test'];
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNets,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNets, 'l': 'NET-HTTPS'},
          for (final url in customs) {'u': url, 'l': 'Backup $url'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, _savedNets);
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      final switcher = RelaySwitcher(conn, prefs);

      await switcher.ensureSeeds();
      await switcher.switchTo(_official);

      expect(switcher.currentUrl, _savedNets);
      expect(switcher.entries.map((entry) => entry.url), [
        _savedNets,
        ...customs,
        kTunnelRelayUrl,
        kNetV6RelayUrl,
        kLanRelayUrl,
      ]);
      expect(switcher.entries.first.label, 'NET');
      expect(switcher.entries.skip(1).take(8).map((entry) => entry.label), [
        for (final url in customs) 'Backup $url',
      ]);
      expect(conn.attempts, isEmpty);
    },
  );

  test(
    'ensureSeeds does not re-seed the frozen NETV6 literal after rotation',
    () async {
      const rotated = 'http://[2408:aaaa::11]:3000';
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNets,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNets, 'l': 'NET'},
          {'u': rotated, 'l': 'NETV6'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, _savedNets);
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      await prefs.setNetV6LiveUrl(rotated);
      final switcher = RelaySwitcher(conn, prefs);

      await switcher.ensureSeeds();

      final urls = switcher.entries.map((entry) => entry.url).toList();
      expect(urls, contains(rotated));
      expect(urls, isNot(contains(kNetV6RelayUrl)),
          reason: 'the dead frozen literal must not rejoin the walk');
      expect(urls, contains(_savedNets));
      expect(urls, contains(kTunnelRelayUrl));
      expect(urls, contains(kLanRelayUrl));
    },
  );
}
