import 'dart:async';
import 'dart:convert';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/pairing/storage.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _official = 'https://RELAY-RP1.JACOBMOURA.WORK.:8443';
const _savedNets = 'https://RELAY.CLAWEDU.XIN.:8443/';
// resolveRelayUrl normalizes case/trailing slash — the walk and attempts
// comparisons see the resolved form, so new tests seed this one.
const _savedNetsResolved = 'https://relay.clawedu.xin:8443';
// The plaintext v4 front door on the Tencent VPS — retired with the VPS on
// 2026-12-13 (plan/124). Old installs still have it in their history.
const _retiredTest = 'http://49.235.25.198:3000';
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
  /// When false, boot() stays non-Online even for [onlineUrl] —
  /// simulates the network being down.
  bool networkUp = true;
  final attempts = <(String, String?)>[];
  final _emitted = StreamController<ConnectionStatus>.broadcast();
  ConnectionStatus _testStatus = const StatusOffline(reason: 'fixture');

  @override
  ConnectionStatus get status => _testStatus;

  @override
  Stream<ConnectionStatus> get statusStream => _emitted.stream;

  set testStatus(ConnectionStatus s) => _testStatus = s;

  void emitStatus(ConnectionStatus s) => _emitted.add(s);

  @override
  Future<void> boot({String? preferredEpk}) async {
    final url = resolveRelayUrl(prefs);
    attempts.add((url, preferredEpk));
    if (networkUp && url == onlineUrl) {
      _testStatus = StatusOnline(_OnlineChannel());
    }
    // The real manager announces every transition on the stream.
    _emitted.add(_testStatus);
  }

  @override
  void dispose() {
    unawaited(_emitted.close());
    super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const store = FlutterSecureStorage();

  tearDown(resetRelayFallbackForTest);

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
      expect(urls, isNot(contains(_retiredTest)),
          reason: 'the retired plaintext VPS lane is never re-seeded');
      expect(urls, contains(kLanRelayUrl));
    },
  );

  test(
    'exhausted walk restores the original entry and dials it again',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNetsResolved,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNetsResolved, 'l': 'NET'},
          {'u': 'https://backup.test', 'l': 'Backup'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, '');
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      fakeAsync((async) {
        unawaited(bootWithRelayFallback(conn, prefs));
        async.elapse(const Duration(seconds: 15)); // two probe windows + restore
        async.flushMicrotasks();

        expect(conn.attempts.map((a) => a.$1), [
          _savedNetsResolved, // original entry probed first
          'https://backup.test', // the only candidate
          _savedNetsResolved, // restored AND dialed again — never idle at NoPeer
        ]);
        expect(prefs.relayUrl, _savedNetsResolved);
      });
    },
  );

  test(
    'the retired plaintext VPS lane is dropped from history and never walked',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNetsResolved,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNetsResolved, 'l': 'NET'},
          {'u': _retiredTest, 'l': 'TEST'},
          {'u': 'https://backup.test', 'l': 'Backup'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, '');
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      fakeAsync((async) {
        unawaited(bootWithRelayFallback(conn, prefs));
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();

        expect(
          prefs.relayHistory.map((e) => e.url),
          isNot(contains(_retiredTest)),
        );
        final urls = conn.attempts.map((a) => a.$1).toList();
        expect(urls, isNot(contains(_retiredTest)));
        expect(urls, [
          _savedNetsResolved,
          'https://backup.test',
          _savedNetsResolved,
        ]);
      });
    },
  );

  test(
    'the rewalk supervisor re-walks with doubling backoff until Online',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNetsResolved,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNetsResolved, 'l': 'NET'},
          {'u': 'https://backup.test', 'l': 'Backup'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, '');
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      fakeAsync((async) {
        unawaited(bootWithRelayFallback(conn, prefs));
        async.elapse(const Duration(seconds: 15)); // initial walk + restore
        async.flushMicrotasks();
        expect(conn.attempts.length, 3);

        async.elapse(const Duration(seconds: 30)); // 20s rewalk + 6s probe + restore
        async.flushMicrotasks();
        expect(conn.attempts.map((a) => a.$1), [
          _savedNetsResolved,
          'https://backup.test',
          _savedNetsResolved,
          'https://backup.test', // rewalk retried the candidate
          _savedNetsResolved,
        ]);

        final before = conn.attempts.length;
        async.elapse(const Duration(seconds: 20)); // < the doubled 40s backoff
        async.flushMicrotasks();
        expect(conn.attempts.length, before);

        conn.testStatus = StatusOnline(_OnlineChannel()); // network healed
        conn.emitStatus(conn.status);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 60)); // would cross the 40s timer
        async.flushMicrotasks();
        expect(conn.attempts.length, before); // Online cancelled the rewalk
      });
    },
  );

  test(
    'the supervisor rewalks when a working relay later goes offline',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNetsResolved,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNetsResolved, 'l': 'NET'},
          {'u': 'https://backup.test', 'l': 'Backup'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, _savedNetsResolved);
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      fakeAsync((async) {
        unawaited(bootWithRelayFallback(conn, prefs));
        async.flushMicrotasks();
        expect(conn.attempts.map((a) => a.$1), [_savedNetsResolved]); // Online at boot

        // Home WiFi dropped while the app sat connected.
        conn.networkUp = false;
        conn.testStatus =
            StatusRetrying(nextRetry: const Duration(seconds: 5), attempt: 1);
        conn.emitStatus(conn.status);
        async.flushMicrotasks(); // listener arms the rewalk timer
        async.elapse(const Duration(seconds: 28)); // 20s rewalk + 6s probe + restore
        async.flushMicrotasks();
        expect(conn.attempts.map((a) => a.$1), [
          _savedNetsResolved,
          'https://backup.test', // tried the other entry
          _savedNetsResolved, // restored and dialed again
        ]);

        final before = conn.attempts.length;
        async.elapse(const Duration(seconds: 20)); // < the doubled 40s backoff
        async.flushMicrotasks();
        expect(conn.attempts.length, before);

        // The manager's own retry loop got through and reported Online.
        conn.testStatus = StatusOnline(_OnlineChannel());
        conn.emitStatus(conn.status);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 60));
        async.flushMicrotasks();
        expect(conn.attempts.length, before); // Online cancelled the rewalk
      });
    },
  );

  test(
    'app resume redoes the walk now instead of waiting out the backoff',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'prefs.relay_url': _savedNetsResolved,
        'prefs.relay_history': jsonEncode([
          {'u': _savedNetsResolved, 'l': 'NET'},
          {'u': 'https://backup.test', 'l': 'Backup'},
        ]),
      });
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage, prefs, _savedNetsResolved);
      conn.networkUp = false;
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.load();
      fakeAsync((async) {
        unawaited(bootWithRelayFallback(conn, prefs));
        async.elapse(
          const Duration(seconds: 15),
        ); // walk exhausted, 20s rewalk pending
        async.flushMicrotasks();
        expect(conn.attempts.length, 3);

        // The network is back, but the manager has not reported Online.
        conn.networkUp = true;
        conn.testStatus = const StatusRetrying(
          nextRetry: Duration(seconds: 30),
          attempt: 4,
        );
        unawaited(requestRelayRewalkNow(conn, prefs));
        async.flushMicrotasks();

        expect(conn.attempts.map((a) => a.$1).toList(), [
          _savedNetsResolved,
          'https://backup.test',
          _savedNetsResolved,
          _savedNetsResolved, // dialed again right away — no 20s wait
        ]);
        expect(conn.status, isA<StatusOnline>());

        async.elapse(const Duration(seconds: 100));
        async.flushMicrotasks();
        expect(conn.attempts.length, 4); // the cancelled rewalk never fired
      });
    },
  );

  test('app resume walks to the entry that works on the new network', () async {
    const backup = 'https://backup.test';
    FlutterSecureStorage.setMockInitialValues({
      'prefs.relay_url': _savedNetsResolved,
      'prefs.relay_history': jsonEncode([
        {'u': _savedNetsResolved, 'l': 'NET'},
        {'u': backup, 'l': 'Backup'},
      ]),
    });
    final prefs = Preferences(store);
    final storage = PairingStorage(store);
    final conn = _RecordingConnection(storage, prefs, backup);
    conn.networkUp = false;
    addTearDown(prefs.dispose);
    addTearDown(storage.dispose);
    addTearDown(conn.dispose);
    await prefs.load();
    fakeAsync((async) {
      unawaited(bootWithRelayFallback(conn, prefs));
      async.elapse(const Duration(seconds: 15));
      async.flushMicrotasks();
      expect(conn.attempts.length, 3);

      conn.networkUp = true; // only the backup entry is reachable now
      unawaited(requestRelayRewalkNow(conn, prefs));
      async.elapse(const Duration(seconds: 7)); // NET probe window
      async.flushMicrotasks();

      expect(conn.attempts.map((a) => a.$1).toList(), [
        _savedNetsResolved,
        backup,
        _savedNetsResolved,
        _savedNetsResolved, // current entry still goes first
        backup, // then the one that works
      ]);
      expect(prefs.relayUrl, backup);
      expect(conn.status, isA<StatusOnline>());
    });
  });

  test('app resume is a no-op while Online, NoPeer, or mid-dial', () async {
    FlutterSecureStorage.setMockInitialValues({
      'prefs.relay_url': _savedNetsResolved,
      'prefs.relay_history': jsonEncode([
        {'u': _savedNetsResolved, 'l': 'NET'},
      ]),
    });
    final prefs = Preferences(store);
    final storage = PairingStorage(store);
    final conn = _RecordingConnection(storage, prefs, _savedNetsResolved);
    addTearDown(prefs.dispose);
    addTearDown(storage.dispose);
    addTearDown(conn.dispose);
    await prefs.load();
    fakeAsync((async) {
      unawaited(bootWithRelayFallback(conn, prefs));
      async.flushMicrotasks();
      expect(conn.attempts.length, 1); // Online at boot

      unawaited(requestRelayRewalkNow(conn, prefs));
      async.flushMicrotasks();
      expect(conn.attempts.length, 1); // Online: nothing torn down

      conn.testStatus = const StatusNoPeer();
      unawaited(requestRelayRewalkNow(conn, prefs));
      async.flushMicrotasks();
      expect(conn.attempts.length, 1); // nothing paired — walking is pointless

      conn.testStatus = const StatusConnecting();
      unawaited(requestRelayRewalkNow(conn, prefs));
      async.flushMicrotasks();
      expect(conn.attempts.length, 1); // a dial is already in flight
    });
  });

  test('the rewalk backoff caps at two minutes', () async {
    FlutterSecureStorage.setMockInitialValues({
      'prefs.relay_url': _savedNetsResolved,
      'prefs.relay_history': jsonEncode([
        {'u': _savedNetsResolved, 'l': 'NET'},
        {'u': 'https://backup.test', 'l': 'Backup'},
      ]),
    });
    final prefs = Preferences(store);
    final storage = PairingStorage(store);
    final conn = _RecordingConnection(storage, prefs, '');
    addTearDown(prefs.dispose);
    addTearDown(storage.dispose);
    addTearDown(conn.dispose);
    await prefs.load();
    fakeAsync((async) {
      unawaited(bootWithRelayFallback(conn, prefs));
      // Boot walk ends at 12s; rewalks run at 32s, 78s and 164s (20/40/80s
      // backoff), each taking a 6s probe window.
      async.elapse(const Duration(seconds: 289));
      async.flushMicrotasks();
      expect(conn.attempts.length, 9); // the 160s step is capped to 120s…

      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();
      expect(conn.attempts.length, 11); // …so the 4th rewalk ran at 290s

      async.elapse(const Duration(seconds: 116));
      async.flushMicrotasks();
      expect(conn.attempts.length, 11);

      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();
      expect(conn.attempts.length, 13); // and the 5th at 416s, not later
    });
  });
}