import 'dart:async';
import 'dart:convert';

import 'package:cockpit/app/cockpit/data/remote/pi_daemon_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _prefix =
    r'if [ ! -x "$HOME/.pi/remote/bin/remote-pi-daemon" ]; then exit 88; fi; exec "$HOME/.pi/remote/bin/remote-pi-daemon"';
const _row = {
  'id': 'abcde123',
  'name': r'Demo $(not-a-command)',
  'cwd': '/home/user/path with spaces',
  'state': 'running',
  'pid': 42,
};

String _listReply(List<Object?> rows) => jsonEncode({
  'ok': true,
  'data': {'daemons': rows},
});

void main() {
  test('list decodes daemon fields and accepts an empty inventory', () async {
    final results = [
      _listReply([_row]),
      _listReply([]),
    ];
    final client = PiDaemonClient((command) async {
      expect(command, '$_prefix list');
      return (0, results.removeAt(0), '');
    });
    final row = (await client.list()).single;
    expect(row.id, _row['id']);
    expect(row.name, _row['name']);
    expect(row.cwd, _row['cwd']);
    expect(row.state, PiDaemonState.running);
    expect(row.pid, 42);
    expect(await client.list(), isEmpty);
  });

  test(
    'each mutation emits the fixed executable, operation and ID once',
    () async {
      final commands = <String>[];
      final client = PiDaemonClient((command) async {
        commands.add(command);
        return (0, '{"ok": true}', '');
      });
      for (final action in PiDaemonAction.values) {
        await client.apply(action, 'abcde123');
      }
      expect(commands, [
        '$_prefix start abcde123',
        '$_prefix stop abcde123',
        '$_prefix restart abcde123',
      ]);
    },
  );

  test('unsafe or noncanonical IDs cannot reach SSH', () async {
    final client = PiDaemonClient((_) async => fail('SSH must not be called'));
    for (final id in [
      'abcde123\n',
      'a;reboot',
      'ab\u0000ef12',
      'ABCDEF12',
      '--hacked',
      'ab',
    ]) {
      await expectLater(
        client.apply(PiDaemonAction.restart, id),
        throwsArgumentError,
      );
    }
  });

  test(
    'malformed envelope, list rows, duplicate ID and state are rejected',
    () async {
      for (final body in [
        'not JSON',
        'banner\n{"ok":true}',
        '{"ok":1}',
        '{"ok":true,"data":{"daemons":{}}}',
        _listReply([null]),
        _listReply([_row, _row]),
        _listReply([
          {..._row, 'id': 'abcde123;'},
        ]),
        _listReply([
          {..._row, 'state': 'ready'},
        ]),
        _listReply([
          {..._row, 'pid': '42'},
        ]),
      ]) {
        final client = PiDaemonClient((_) async => (0, body, ''));
        await expectLater(client.list(), throwsA(PiDaemonFailure.invalidReply));
      }
    },
  );

  test(
    'CLI absence, unavailable supervisor and rejection remain distinct',
    () async {
      final scenarios = [
        ((88, '', ''), PiDaemonFailure.missingCli),
        (
          (1, '', 'error: cannot reach supervisor at /path: ENOENT'),
          PiDaemonFailure.supervisorUnavailable,
        ),
        (
          (1, '', 'error: timeout waiting for supervisor reply (/path)'),
          PiDaemonFailure.supervisorUnavailable,
        ),
        (
          (1, '{"ok":false,"error":"unknown daemon"}', ''),
          PiDaemonFailure.rejected,
        ),
        ((1, '{"ok":true}', ''), PiDaemonFailure.rejected),
      ];
      for (final (reply, failure) in scenarios) {
        final client = PiDaemonClient((_) async => reply);
        await expectLater(
          client.apply(PiDaemonAction.stop, 'abcde123'),
          throwsA(failure),
        );
      }
    },
  );

  test(
    'overlapping requests are rejected and an uncertain action is not replayed',
    () async {
      final pending = Completer<(int, String, String)>();
      var calls = 0;
      final client = PiDaemonClient((_) {
        calls++;
        return pending.future;
      });
      final first = client.apply(PiDaemonAction.restart, 'abcde123');
      await expectLater(
        client.apply(PiDaemonAction.restart, 'abcde123'),
        throwsA(PiDaemonFailure.busy),
      );
      final firstCheck = expectLater(
        first,
        throwsA(PiDaemonFailure.connection),
      );
      pending.completeError(PiDaemonFailure.connection);
      await firstCheck;
      expect(calls, 1);
    },
  );
}
