import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cockpit/app/cockpit/data/remote/dartssh_host_connection.dart';
import 'package:flutter_test/flutter_test.dart';

const _host = 'ipv6-only.example';
const _port = 3022;
const _lookupFailure = SocketException("Failed host lookup: '$_host'");
final _ipv6 = InternetAddress('2001:db8::23');

void main() {
  test(
    'DNS failure explicitly looks up IPv6 and dials the resolved address',
    () async {
      final socket = _SilentSocket();
      final calls = <Object>[];
      final budgets = <Duration>[];
      final connection = DartSshHostConnection(
        const SshEndpoint('test', _host, _port),
        verifyHostKey: (_) async => fail('no host key in a silent transport'),
        connectTimeout: const Duration(milliseconds: 150),
        lookup: (host, {type = InternetAddressType.any}) async {
          expect(host, _host);
          expect(type, InternetAddressType.IPv6);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return [_ipv6];
        },
      );
      final io = _Dial((host, port, timeout) async {
        expect(port, _port);
        calls.add(host);
        budgets.add(timeout);
        if (host == _host) throw _lookupFailure;
        expect(host, same(_ipv6));
        return socket;
      });
      await expectLater(
        IOOverrides.runWithIOOverrides(connection.connect, io),
        _failure('ssh_auth_timeout'),
      );
      expect(calls, [_host, _ipv6]);
      expect(budgets.last, lessThan(budgets.first));
      expect(
        budgets.first,
        lessThanOrEqualTo(const Duration(milliseconds: 150)),
      );
      expect(socket.destroyed, isTrue);
    },
  );

  for (final failure in ['empty', 'error', 'timeout']) {
    test('DNS failure followed by IPv6 $failure is reported as DNS', () async {
      var lookups = 0;
      final connection = DartSshHostConnection(
        const SshEndpoint('test', _host, _port),
        verifyHostKey: (_) async => false,
        connectTimeout: const Duration(milliseconds: 150),
        lookup: (_, {type = InternetAddressType.any}) async {
          lookups++;
          expect(type, InternetAddressType.IPv6);
          if (failure == 'error') throw const SocketException('resolver error');
          if (failure == 'timeout') {
            return Completer<List<InternetAddress>>().future;
          }
          return [];
        },
      );
      final io = _Dial((host, port, timeout) async {
        expect(host, _host);
        throw _lookupFailure;
      });
      await expectLater(
        IOOverrides.runWithIOOverrides(connection.connect, io),
        _failure('ssh_dns_failed'),
      );
      expect(lookups, 1);
    });
  }

  test(
    'normal hostname dial reaches SSH without explicit IPv6 resolution',
    () async {
      final socket = _SilentSocket();
      final connection = DartSshHostConnection(
        const SshEndpoint('test', 'dual-stack.example', _port),
        verifyHostKey: (_) async => false,
        connectTimeout: const Duration(milliseconds: 50),
        lookup: (_, {type = InternetAddressType.any}) async =>
            fail('unexpected lookup'),
      );
      final io = _Dial((host, port, timeout) async {
        expect(host, 'dual-stack.example');
        expect(port, _port);
        return socket;
      });
      await expectLater(
        IOOverrides.runWithIOOverrides(connection.connect, io),
        _failure('ssh_auth_timeout'),
      );
      expect(io.calls, 1);
      expect(socket.destroyed, isTrue);
    },
  );

  for (final host in [_host, '192.0.2.3', '2001:db8::23']) {
    test(
      'TCP failures or numeric hosts do not trigger another lookup ($host)',
      () async {
        final connection = DartSshHostConnection(
          SshEndpoint('test', host, _port),
          verifyHostKey: (_) async => false,
          lookup: (_, {type = InternetAddressType.any}) async =>
              fail('unexpected lookup'),
        );
        final io = _Dial((address, port, timeout) async {
          expect(address, host);
          throw SocketException(
            host == _host
                ? 'Connection refused'
                : "Failed host lookup: '$host'",
          );
        });
        await expectLater(
          IOOverrides.runWithIOOverrides(connection.connect, io),
          _failure('ssh_connect_failed'),
        );
        expect(io.calls, 1);
      },
    );
  }
}

Matcher _failure(String code) =>
    throwsA(isA<DartSshException>().having((e) => e.code, 'code', code));

final class _Dial extends IOOverrides {
  _Dial(this.dial);
  final Future<Socket> Function(Object, int, Duration) dial;
  int calls = 0;

  @override
  Future<Socket> socketConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) {
    calls++;
    return dial(host as Object, port, timeout!);
  }
}

// The TCP connection opens, but no SSH data arrives; no real socket is used.
class _SilentSocket extends Stream<Uint8List> implements Socket {
  final _inbound = StreamController<Uint8List>();
  bool destroyed = false;

  @override
  Future<void> get done => _inbound.done;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _inbound.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void add(List<int> data) {}

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  Future<void> close() async => destroy();

  @override
  void destroy() {
    if (destroyed) return;
    destroyed = true;
    unawaited(_inbound.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
