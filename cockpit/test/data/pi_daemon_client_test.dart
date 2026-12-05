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
  test('list decodes relay_online and tolerates a host without it', () async {
    var call = 0;
    final client = PiDaemonClient((command) async {
      call += 1;
      final rows = call == 1
          ? [
              {..._row, 'relay_online': false},
              {..._row, 'id': 'ffff0000', 'relay_online': true},
            ]
          : [_row];
      return (0, _listReply(rows), '');
    });
    final rows = await client.list();
    expect(rows.map((r) => r.relayOnline), [false, true]);
    // Older supervisor: field absent → null, row still accepted.
    final legacy = (await client.list()).single;
    expect(legacy.relayOnline, isNull);
    expect(legacy.id, _row['id']);
  });

  test('list rejects a non-boolean relay_online', () async {
    final client = PiDaemonClient(
      (_) async => (0, _listReply([{..._row, 'relay_online': 'yes'}]), ''),
    );
    expect(
      client.list,
      throwsA(PiDaemonFailure.invalidReply),
    );
  });

  test('list decodes working and viewers, null when absent', () async {
    var call = 0;
    final client = PiDaemonClient((command) async {
      call += 1;
      final rows = call == 1
          ? [
              {..._row, 'working': true, 'viewers': 2},
              {..._row, 'id': 'ffff0000', 'working': false, 'viewers': 0},
            ]
          : [_row];
      return (0, _listReply(rows), '');
    });
    final rows = await client.list();
    expect(rows.map((r) => r.working), [true, false]);
    expect(rows.map((r) => r.viewers), [2, 0]);
    final legacy = (await client.list()).single;
    expect(legacy.working, isNull);
    expect(legacy.viewers, isNull);
  });

  test('list rejects malformed working or viewers', () async {
    final badWorking = PiDaemonClient(
      (_) async => (0, _listReply([{..._row, 'working': 1}]), ''),
    );
    expect(badWorking.list, throwsA(PiDaemonFailure.invalidReply));
    final badViewers = PiDaemonClient(
      (_) async => (0, _listReply([{..._row, 'viewers': -1}]), ''),
    );
    expect(badViewers.list, throwsA(PiDaemonFailure.invalidReply));
  });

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
    'an overlapping mutation is rejected, an overlapping list waits its turn',
    () async {
      final pending = Completer<(int, String, String)>();
      var calls = 0;
      final client = PiDaemonClient((command) {
        calls++;
        if (calls == 1) return pending.future;
        return Future.value((0, '{"ok":true,"data":{"daemons":[]}}', ''));
      });
      final first = client.apply(PiDaemonAction.restart, 'abcde123');
      // Mutations never queue: replaying a stop/restart whose reply was lost
      // could reach the supervisor twice.
      await expectLater(
        client.apply(PiDaemonAction.restart, 'abcde123'),
        throwsA(PiDaemonFailure.busy),
      );
      // A read-only `list` from a second consumer (rail row + workspace row)
      // waits for the in-flight request instead of failing every tick.
      final listCheck = expectLater(client.list(), completion(isEmpty));
      final firstCheck = expectLater(
        first,
        throwsA(PiDaemonFailure.connection),
      );
      pending.completeError(PiDaemonFailure.connection);
      await firstCheck;
      await listCheck;
      expect(calls, 2);
    },
  );
}
