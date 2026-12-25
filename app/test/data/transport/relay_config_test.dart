import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStore implements FlutterSecureStorage {
  final Map<String, String> _m = {};
  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _m[key];
  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _m.remove(key);
    } else {
      _m[key] = value;
    }
  }
  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _m.remove(key);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  group('relay_config — isValidRelayUrl', () {
    test('accepts http:// and https:// with non-empty host', () {
      expect(isValidRelayUrl('http://localhost'), isTrue);
      expect(isValidRelayUrl('http://127.0.0.1:8080'), isTrue);
      expect(isValidRelayUrl('https://relay.example.com'), isTrue);
      expect(isValidRelayUrl('https://relay-rp1.jacobmoura.work.example'), isTrue);
    });

    test('rejects the exact retired hostname regardless of spelling or port', () {
      const url = 'https://RELAY-RP1.JACOBMOURA.WORK.:8443/';
      expect(isValidRelayUrl(url), isFalse);
      expect(relayUrlValidationMessage(url), kRelayUrlInvalidGeneric);
    });

    test('rejects the retired Tencent VPS front door, any port', () {
      for (final url in const [
        'http://49.235.25.198:3000',
        'http://49.235.25.198:8443/',
      ]) {
        expect(isValidRelayUrl(url), isFalse, reason: url);
        expect(relayUrlValidationMessage(url), kRelayUrlInvalidGeneric);
      }
      // A lookalike host is not the retired IP.
      expect(isValidRelayUrl('http://49.235.25.198.example:3000'), isTrue);
    });

    test('rejects stale v6 literals from retired ISP prefixes, any port', () {
      for (final url in const [
        'http://[2408:8215:5019:1430::11]:3000',
        'https://[2408:8215:5019:1430::963]:8443/',
        'http://[2408:8215:5014:de70::c8]:18789',
      ]) {
        expect(isValidRelayUrl(url), isFalse, reason: url);
        expect(relayUrlValidationMessage(url), kRelayUrlInvalidGeneric);
      }
      // The live preset and unrelated v6 hosts stay valid.
      expect(isValidRelayUrl(kNetV6RelayUrl), isTrue);
      expect(isValidRelayUrl('http://[2001:db8::11]:3000'), isTrue);
    });

    test('rejects ws:// and wss:// — those are conversions only', () {
      expect(isValidRelayUrl('ws://localhost'), isFalse);
      expect(isValidRelayUrl('wss://relay.example.com'), isFalse);
    });

    test('rejects empty, unsupported schemes, missing host', () {
      expect(isValidRelayUrl(''), isFalse);
      expect(isValidRelayUrl('ftp://example.com'), isFalse);
      expect(isValidRelayUrl('foo'), isFalse);
      expect(isValidRelayUrl('https://'), isFalse,
          reason: 'no host segment');
      expect(isValidRelayUrl('http://'), isFalse,
          reason: 'no host segment');
    });
  });

  group('relay_config — relayUrlValidationMessage', () {
    test('returns null for valid http(s) URLs', () {
      expect(relayUrlValidationMessage('https://relay.example.com'), isNull);
      expect(relayUrlValidationMessage('http://localhost:3000'), isNull);
    });

    test('returns ws-specific hint for ws:// and wss://', () {
      final ws = relayUrlValidationMessage('ws://localhost');
      expect(ws, kRelayUrlInvalidScheme);
      // Machine codes — the UI layer maps them to localized copy.
      expect(ws, 'relay_invalid_scheme');

      final wss = relayUrlValidationMessage('wss://relay.example.com');
      expect(wss, kRelayUrlInvalidScheme);
    });

    test('returns generic message for empty / malformed input', () {
      expect(relayUrlValidationMessage(''), kRelayUrlInvalidGeneric);
      expect(relayUrlValidationMessage('foo'), kRelayUrlInvalidGeneric);
      expect(relayUrlValidationMessage('ftp://x.com'), kRelayUrlInvalidGeneric);
      expect(relayUrlValidationMessage('https://'), kRelayUrlInvalidGeneric);
    });
  });

  test('preset names use exact endpoints and do not overwrite custom aliases', () {
    expect(defaultRelayLabel(kLanRelayUrl), 'LAN');
    expect(defaultRelayLabel(kDefaultRelayUrl), 'NET');
    expect(defaultRelayLabel(kNetV6RelayUrl), 'NETV6');
    expect(defaultRelayLabel('https://RELAY.CLAWEDU.XIN.:8443/'), 'NET');
    expect(defaultRelayLabel(kTunnelRelayUrl), 'TUNNEL');
    expect(defaultRelayLabel('https://relay.clawedu.xin.evil.test'),
        'relay.clawedu.xin.evil.test');
    expect(defaultRelayLabel('https://other.test/relay.clawedu.xin'),
        'other.test');
    expect(defaultRelayLabel('https://relay.clawedu.xin:3000'), 'relay.clawedu.xin');
    expect(normalizeRelayLabel(kDefaultRelayUrl, 'NETS'), 'NET');
    expect(normalizeRelayLabel(kDefaultRelayUrl, 'NET-HTTPS'), 'NET');
    expect(
      normalizeRelayLabel(kTunnelRelayUrl, 'My TLS relay'),
      'My TLS relay',
    );
    expect(normalizeRelayLabel('https://custom.test', 'NET-HTTPS'), 'NET-HTTPS');
    expect(normalizeRelayLabel('https://relay.clawedu.xin/custom', 'NET-HTTPS'),
        'NET-HTTPS');
  });

  group('relay_config — relayShortLabel', () {
    test('N6 shorthand follows the NETV6 label on a rotated AAAA literal', () {
      expect(relayShortLabel(kNetV6RelayUrl, 'NETV6'), 'N6');
      expect(relayShortLabel('http://[2001:db8::5]:3000', 'NETV6'), 'N6');
      expect(relayShortLabel('http://[2001:db8::5]:3000', 'NETv6'), 'N6');
      // A custom v6 endpoint that is not the NETV6 line keeps its label.
      expect(relayShortLabel('http://[2001:db8::5]:3000', 'My rack'), 'My rack');
      expect(relayShortLabel(kDefaultRelayUrl, 'NET'), 'NET');
    });

    test('maps each preset line to its line name, whatever it was renamed to',
        () {
      expect(relayShortLabel(kLanRelayUrl, 'LAN'), 'LAN');
      expect(relayShortLabel(kDefaultRelayUrl, 'NET'), 'NET');
      expect(relayShortLabel(kNetV6RelayUrl, 'NETv6'), 'N6');
      expect(relayShortLabel(kTunnelRelayUrl, 'TUNNEL'), 'T');
      expect(relayShortLabel('https://RELAY.CLAWEDU.XIN.:8443/', 'Zed'), 'NET');
    });

    test('custom relays keep their own label', () {
      expect(relayShortLabel('https://custom.test', 'Backup'), 'Backup');
      expect(
        relayShortLabel('https://relay.clawedu.xin/custom', 'NET'),
        'NET',
      );
    });
  });

  group('relay_config — toWsRelayUrl', () {
    test('translates http(s) to ws(s)', () {
      expect(toWsRelayUrl('https://relay.example.com'),
          'wss://relay.example.com');
      expect(toWsRelayUrl('http://localhost:8080'),
          'ws://localhost:8080');
    });

    test('passes ws(s) through unchanged (legacy QR / PeerRecord)', () {
      expect(toWsRelayUrl('wss://relay.example.com'),
          'wss://relay.example.com');
      expect(toWsRelayUrl('ws://localhost'), 'ws://localhost');
    });
  });

  group('relay_config — resolveRelayUrl', () {
    test('returns prefs.relayUrl when set', () async {
      final p = Preferences(_FakeStore());
      await p.setRelayUrl('https://custom.example.com');
      expect(resolveRelayUrl(p), 'https://custom.example.com');
    });

    test('falls back to kDefaultRelayUrl when override is null', () async {
      final p = Preferences(_FakeStore());
      expect(p.relayUrl, isNull);
      expect(resolveRelayUrl(p), kDefaultRelayUrl);
    });

    test('fresh installs default to the canonical TLS endpoint', () {
      expect(kDefaultRelayUrl, 'https://relay.clawedu.xin:8443');
      expect(
        toWsRelayUrl(kTunnelRelayUrl),
        'wss://relay-tunnel.clawedu.xin',
      );
    });

    test('legacy official overrides and newline history are ignored', () async {
      for (final retired in [
        'https://relay-rp1.jacobmoura.work',
        'http://RELAY-RP1.JACOBMOURA.WORK.:3000/',
        'wss://relay-rp1.jacobmoura.work:9443',
        'http://49.235.25.198:3000',
      ]) {
        const custom = 'https://relay-rp1.jacobmoura.work.example';
        final store = _FakeStore();
        await store.write(key: 'prefs.relay_url', value: retired);
        await store.write(key: 'prefs.relay_history', value: '$retired\n$custom');
        final prefs = Preferences(store);
        addTearDown(prefs.dispose);
        await prefs.load();
        expect(prefs.relayUrl, isNull);
        expect(resolveRelayUrl(prefs), kDefaultRelayUrl);
        expect(prefs.relayHistory.map((entry) => entry.url), [custom]);
        await prefs.setRelayUrl(custom);
        await prefs.setRelayUrl(retired);
        await prefs.addRelayHistory(retired, label: 'Official');
        expect(resolveRelayUrl(prefs), custom);
        expect(prefs.relayHistory.map((entry) => entry.url), [custom]);
      }
    });

    test('stale v6 literals from retired ISP prefixes are dropped on load',
        () async {
      const stale = 'http://[2408:8215:5019:1430::11]:3000';
      final store = _FakeStore();
      await store.write(key: 'prefs.relay_url', value: stale);
      await store.write(
          key: 'prefs.relay_history', value: '$stale\n$kLanRelayUrl');
      final prefs = Preferences(store);
      addTearDown(prefs.dispose);
      await prefs.load();
      expect(prefs.relayUrl, isNull);
      expect(resolveRelayUrl(prefs), kDefaultRelayUrl);
      expect(prefs.relayHistory.map((entry) => entry.url), [kLanRelayUrl]);
      // Nor can it be re-added as an override or a history entry.
      await prefs.setRelayUrl(stale);
      await prefs.addRelayHistory(stale, label: 'NETV6');
      expect(resolveRelayUrl(prefs), kDefaultRelayUrl);
      expect(prefs.relayHistory.map((entry) => entry.url), [kLanRelayUrl]);
    });
  });
}
