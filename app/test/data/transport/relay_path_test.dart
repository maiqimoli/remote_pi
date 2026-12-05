import 'package:app/data/transport/relay_path.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('classifyRelayPath', () {
    test('tunnel host is T regardless of socket intel', () {
      expect(
        classifyRelayPath(
          'https://relay-tunnel.clawedu.xin:8443',
          remoteAddress: '104.21.5.10',
        ),
        'T',
      );
    });

    test('private v4 socket peer is L', () {
      expect(
        classifyRelayPath(
          'http://192.168.31.11:3000',
          remoteAddress: '192.168.31.11',
        ),
        'L',
      );
    });

    test('global v6 inside own /64 is L (on-LAN AAAA)', () {
      expect(
        classifyRelayPath(
          'https://relay.clawedu.xin:8443',
          remoteAddress: '2408:8215:501b:1510::11',
          ownGlobalV6Prefixes: {'2408:8215:501b:1510'},
        ),
        'L',
      );
    });

    test('global v6 outside own /64 is W', () {
      expect(
        classifyRelayPath(
          'https://relay.clawedu.xin:8443',
          remoteAddress: '2408:8215:501b:9999::11',
          ownGlobalV6Prefixes: {'2408:8215:501b:1510'},
        ),
        'W',
      );
    });

    test('ULA socket peer is L', () {
      expect(
        classifyRelayPath(
          'https://relay.clawedu.xin:8443',
          remoteAddress: 'fd00::11',
        ),
        'L',
      );
    });

    test('link-local socket peer is L', () {
      expect(
        classifyRelayPath(
          'https://relay.clawedu.xin:8443',
          remoteAddress: 'fe80::1%wlan0',
        ),
        'L',
      );
    });

    test('bracketed v6 socket peer parses', () {
      expect(
        classifyRelayPath(
          'https://relay.clawedu.xin:8443',
          remoteAddress: '[2408:8215:501b:1510::11]',
          ownGlobalV6Prefixes: {'2408:8215:501b:1510'},
        ),
        'L',
      );
    });

    test('no socket intel: private literal URL is L', () {
      expect(classifyRelayPath('http://192.168.31.11:3000'), 'L');
    });

    test('no socket intel: domain URL is W', () {
      expect(classifyRelayPath('https://relay.clawedu.xin:8443'), 'W');
    });
  });

  group('v6Prefix64', () {
    test('expands compressed forms', () {
      expect(v6Prefix64('2408:8215:501b:1510::11'), '2408:8215:501b:1510');
      expect(v6Prefix64('2001:db8:1:2:3:4:5:6'), '2001:db8:1:2');
    });

    test('rejects non-global scopes', () {
      expect(v6Prefix64('fd00::1'), isNull);
      expect(v6Prefix64('fe80::1'), isNull);
      expect(v6Prefix64('192.168.31.11'), isNull);
      expect(v6Prefix64('not-an-address'), isNull);
    });
  });
}
