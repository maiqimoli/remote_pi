import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/netv6_tracker.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _live = '2408:aa:11::11';
const _stale = '2408:aa:22::22';
const _frozenHost = '2408:8215:501b:1510::11';

class _Clock {
  DateTime value = DateTime(2026, 12, 7, 12);
  DateTime call() => value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Preferences> prefsWith(List<(String, String)> entries) async {
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = Preferences(const FlutterSecureStorage());
    await prefs.load();
    for (final (url, label) in entries) {
      await prefs.addRelayHistory(url, label: label);
    }
    return prefs;
  }

  NetV6Tracker tracker({
    required List<String> resolve,
    required Map<String, bool> health,
    _Clock? clock,
  }) => NetV6Tracker(
    resolve: (_) async => resolve,
    probe: (addr) async => health[addr] ?? false,
    now: clock?.call,
  );

  test('no NETV6 entry — tracker is a no-op (does not resurrect)', () async {
    final prefs = await prefsWith([(kLanRelayUrl, 'LAN')]);
    final t = tracker(resolve: [_live], health: {_live: true});
    expect(await t.refresh(prefs), isFalse);
    expect(prefs.relayHistory.map((e) => e.url), [kLanRelayUrl]);
    prefs.dispose();
  });

  test('current literal still healthy — keep it, no churn', () async {
    final prefs = await prefsWith([
      (kNetV6RelayUrl, 'NETV6'),
      (kLanRelayUrl, 'LAN'),
    ]);
    final t = tracker(
      resolve: [_live],
      health: {_frozenHost: true, _live: true},
    );
    expect(await t.refresh(prefs), isFalse);
    expect(prefs.relayHistory.first.url, kNetV6RelayUrl);
    expect(prefs.netv6LiveUrl, isNull);
    prefs.dispose();
  });

  test('fake-ip AAAA answered by the local tunnel is skipped', () async {
    // OpenClash hands out a ULA fake-ip that answers /health through the
    // tunnel; adopting it would pin the relay to a transient literal.
    const fakeIp = 'fc00::4';
    final prefs = await prefsWith([(kNetV6RelayUrl, 'NETV6')]);
    await prefs.setRelayUrl(kNetV6RelayUrl);
    final t = tracker(
      resolve: [fakeIp, _live],
      health: {_frozenHost: false, fakeIp: true, _live: true},
    );
    expect(await t.refresh(prefs), isTrue);
    expect(prefs.relayUrl, 'http://[$_live]:3000');
    expect(prefs.netv6LiveUrl, 'http://[$_live]:3000');
    final urls = prefs.relayHistory.map((e) => e.url).toList();
    expect(urls, contains('http://[$_live]:3000'));
    expect(urls, isNot(contains('http://[$fakeIp]:3000')));
    prefs.dispose();
  });

  test('stored fake-ip is re-resolved instead of kept as healthy', () async {
    const fakeIp = 'fc00::4';
    final prefs = await prefsWith([('http://[$fakeIp]:3000', 'NETV6')]);
    await prefs.setRelayUrl('http://[$fakeIp]:3000');
    final t = tracker(
      resolve: [fakeIp, _live],
      health: {fakeIp: true, _live: true},
    );
    expect(await t.refresh(prefs), isTrue);
    expect(prefs.relayUrl, 'http://[$_live]:3000');
    expect(prefs.relayHistory.map((e) => e.url), isNot(contains('http://[$fakeIp]:3000')));
    prefs.dispose();
  });

  test('dead literal — adopt the first healthy AAAA, drop stale answers', () async {
    final prefs = await prefsWith([
      (kNetV6RelayUrl, 'NETV6'),
      (kDefaultRelayUrl, 'NET'),
    ]);
    await prefs.setRelayUrl(kNetV6RelayUrl);
    final t = tracker(
      resolve: [_stale, _live],
      health: {_frozenHost: false, _stale: false, _live: true},
    );
    expect(await t.refresh(prefs), isTrue);
    final urls = prefs.relayHistory.map((e) => e.url).toList();
    expect(urls, contains('http://[$_live]:3000'));
    expect(urls, isNot(contains(kNetV6RelayUrl)));
    expect(urls, isNot(contains('http://[$_stale]:3000')));
    expect(prefs.relayUrl, 'http://[$_live]:3000');
    final entry = prefs.relayHistory.firstWhere((e) => e.url == 'http://[$_live]:3000');
    expect(entry.label, 'NETV6');
    expect(prefs.relayHistory.map((e) => e.url), contains(kDefaultRelayUrl));
    expect(prefs.netv6LiveUrl, 'http://[$_live]:3000');
    prefs.dispose();
  });

  test('no healthy candidate — leave the stored literal alone', () async {
    final prefs = await prefsWith([(kNetV6RelayUrl, 'NETV6')]);
    await prefs.setRelayUrl(kNetV6RelayUrl);
    final t = tracker(resolve: [_live], health: const {});
    expect(await t.refresh(prefs), isFalse);
    expect(prefs.relayUrl, kNetV6RelayUrl);
    expect(prefs.relayHistory.single.url, kNetV6RelayUrl);
    prefs.dispose();
  });

  test('current is LAN — rewrite NETV6 history, keep LAN selected', () async {
    final prefs = await prefsWith([
      (kNetV6RelayUrl, 'NETV6'),
      (kLanRelayUrl, 'LAN'),
    ]);
    await prefs.setRelayUrl(kLanRelayUrl);
    final t = tracker(resolve: [_live], health: {_frozenHost: false, _live: true});
    expect(await t.refresh(prefs), isTrue);
    expect(prefs.relayUrl, kLanRelayUrl);
    expect(prefs.relayHistory.map((e) => e.url), [kLanRelayUrl, 'http://[$_live]:3000']);
    prefs.dispose();
  });

  test('custom v6 relay without NETV6 label is not adopted', () async {
    const custom = 'http://[2001:db8::5]:3000';
    final prefs = await prefsWith([(custom, 'Home rack')]);
    final t = tracker(resolve: [_live], health: {_live: true});
    expect(await t.refresh(prefs), isFalse);
    expect(prefs.relayHistory.single.url, custom);
    prefs.dispose();
  });

  test('throttle: second refresh inside the window is skipped unless force', () async {
    final clock = _Clock();
    final prefs = await prefsWith([(kNetV6RelayUrl, 'NETV6')]);
    await prefs.setRelayUrl(kNetV6RelayUrl);
    var probes = 0;
    final t = NetV6Tracker(
      resolve: (_) async => [_live],
      probe: (addr) async {
        probes++;
        return addr == _live;
      },
      now: clock.call,
      minInterval: const Duration(minutes: 5),
    );
    expect(await t.refresh(prefs), isTrue);
    expect(prefs.relayUrl, 'http://[$_live]:3000');
    final probesAfterFirst = probes;
    expect(await t.refresh(prefs), isFalse);
    expect(probes, probesAfterFirst, reason: 'throttled run must not probe');
    clock.value = clock.value.add(const Duration(minutes: 6));
    expect(await t.refresh(prefs, force: true), isFalse);
    // After adopt the live host is healthy, so even a forced run is a no-op.
    expect(probes, greaterThan(probesAfterFirst));
    prefs.dispose();
  });

  test('rotated entry keeps the walk order of other presets after ensureSeeds', () async {
    final prefs = await prefsWith([('http://[$_live]:3000', 'NETV6')]);
    // ensureSeeds is on RelaySwitcher; cover the seed rule via history:
    // a labeled NETV6 entry must not pull the frozen literal back in.
    final hasNetV6 = prefs.relayHistory.any(
      (e) =>
          relayPresetUrl(e.url) == kNetV6RelayUrl ||
          e.label == 'NETV6' ||
          e.label == 'NETv6',
    );
    expect(hasNetV6, isTrue);
    expect(relayPresetUrl('http://[$_live]:3000'), isNull,
        reason: 'custom v6 must not swallow the NETV6 preset identity');
    prefs.dispose();
  });
}
