import 'dart:async';

import 'package:cockpit/app/cockpit/data/remote/pi_daemon_client.dart';
import 'package:cockpit/app/cockpit/ui/remote/pi_daemons_dialog.dart';
import 'package:cockpit/app/cockpit/ui/remote/pi_daemon_scope.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

const _running =
    '{"ok":true,"data":{"daemons":[{"id":"abcde123","name":"Demo","cwd":"/repo","state":"running","pid":42}]}}';
const _stopped =
    '{"ok":true,"data":{"daemons":[{"id":"abcde123","name":"Demo","cwd":"/repo","state":"stopped"}]}}';
const _empty = '{"ok":true,"data":{"daemons":[]}}';

Future<void> _open(
  WidgetTester tester,
  PiDaemonClient client, {
  double textScale = 1,
  PiDaemonScope scope = const PiDaemonScope.host(),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 500);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final tokens = buildTokens(brightness: Brightness.dark);
  await tester.pumpWidget(
    TranslationProvider(
      child: CockpitTheme(
        colors: tokens.colors,
        typo: tokens.typo,
        syntax: tokens.syntax,
        terminal: tokens.terminal,
        child: ShadcnApp(
          theme: buildTheme(brightness: Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Center(
              child: PrimaryButton(
                onPressed: () => showPiDaemonsDialog(
                  context,
                  hostName: 'KaLi',
                  sshTarget: 'moli@kali.clawedu.xin:3022',
                  client: client,
                  scope: scope,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('loads, confirms stop, disables repeat requests and refreshes', (
    tester,
  ) async {
    final initial = Completer<(int, String, String)>();
    final mutation = Completer<(int, String, String)>();
    final calls = <String>[];
    final client = PiDaemonClient((command) async {
      calls.add(command.split('; exec ').last.split(' ').skip(1).join(' '));
      return switch (calls.length) {
        1 => initial.future,
        2 => mutation.future,
        _ => (0, _stopped, ''),
      };
    });
    await _open(tester, client);
    expect(find.text('Pi sessions on KaLi'), findsOneWidget);
    expect(find.text('SSH target: moli@kali.clawedu.xin:3022'), findsOneWidget);
    expect(find.text('Loading Pi sessions…'), findsOneWidget);
    initial.complete((0, _running, ''));
    await tester.pumpAndSettle();
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('Running · PID 42'), findsOneWidget);

    await tester.tap(find.widgetWithText(GhostButton, 'Stop'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Active Pi work may be interrupted'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, ['list']);

    await tester.tap(find.widgetWithText(GhostButton, 'Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DestructiveButton, 'Stop'));
    await tester.pumpAndSettle();
    expect(
      find.text('Applying action and refreshing…'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<GhostButton>(find.widgetWithText(GhostButton, 'Stop'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlineButton>(
            find.widgetWithText(OutlineButton, 'Refresh status'),
          )
          .onPressed,
      isNull,
    );
    expect(calls, ['list', 'stop abcde123']);

    mutation.complete((0, '{"ok":true}', ''));
    await tester.pumpAndSettle();
    expect(calls, ['list', 'stop abcde123', 'list']);
    expect(find.text('Stopped'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing CLI is not shown as empty; manual refresh recovers', (
    tester,
  ) async {
    var calls = 0;
    await _open(
      tester,
      PiDaemonClient((_) async {
        return ++calls == 1 ? (88, '', '') : (0, _empty, '');
      }),
    );
    expect(find.textContaining('missing or not executable'), findsOneWidget);
    expect(find.textContaining('No Pi sessions'), findsNothing);
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No Pi sessions'), findsOneWidget);
    expect(find.textContaining('missing or not executable'), findsNothing);
  });

  testWidgets('large text and a small screen keep state actions accessible', (
    tester,
  ) async {
    var reads = 0;
    final calls = <String>[];
    await _open(
      tester,
      PiDaemonClient((command) async {
        final verb = command.split('; exec ').last.split(' ').skip(1).join(' ');
        calls.add(verb);
        if (verb != 'list') return (0, '{"ok":true}', '');
        return (
          0,
          switch (++reads) {
            1 =>
              _stopped
                  .replaceFirst('stopped', 'crashed')
                  .replaceFirst(
                    '/repo',
                    '/repo/with/a/very/long/path/that/must/not/displace/the/start/button/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
                  ),
            2 => _stopped.replaceFirst('stopped', 'starting'),
            3 => _running,
            _ => _stopped,
          },
          '',
        );
      }),
      textScale: 2,
    );

    final start = find.widgetWithText(PrimaryButton, 'Start');
    final refresh = find.widgetWithText(OutlineButton, 'Refresh status');
    final restart = find.widgetWithText(GhostButton, 'Restart');
    expect(find.text('Crashed'), findsOneWidget);
    expect(start, findsOneWidget);
    expect(find.text('Stop'), findsNothing);
    expect(restart, findsNothing);
    expect(find.textContaining('open Remote Pi'), findsNothing);
    await tester.scrollUntilVisible(start.hitTestable(), 80);
    await tester.tap(start);
    await tester.pumpAndSettle();

    expect(find.text('Starting'), findsOneWidget);
    expect(start, findsNothing);
    expect(find.text('Stop'), findsNothing);
    expect(restart, findsNothing);
    expect(find.textContaining('open Remote Pi'), findsNothing);
    expect(refresh.hitTestable(), findsOneWidget);
    await tester.tap(refresh);
    await tester.pumpAndSettle();

    expect(find.textContaining('open Remote Pi'), findsOneWidget);
    expect(start, findsNothing);
    await tester.scrollUntilVisible(restart.hitTestable(), 80);
    await tester.tap(restart);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Active Pi work may be interrupted'),
      findsOneWidget,
    );
    expect(calls, ['list', 'start abcde123', 'list', 'list']);
    await tester.tap(find.widgetWithText(DestructiveButton, 'Restart'));
    await tester.pumpAndSettle();
    expect(calls, [
      'list',
      'start abcde123',
      'list',
      'list',
      'restart abcde123',
      'list',
    ]);
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.textContaining('open Remote Pi'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SSH failure gives key guidance and hides stale running hint', (
    tester,
  ) async {
    var reads = 0;
    await _open(
      tester,
      PiDaemonClient((_) async {
        if (++reads == 2) throw PiDaemonFailure.connection;
        return (0, _running, '');
      }),
    );
    expect(find.textContaining('open Remote Pi'), findsOneWidget);
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('accepts this device’s SSH key'),
      findsOneWidget,
    );
    expect(find.textContaining('open Remote Pi'), findsNothing);
    expect(find.text('Stop'), findsNothing);
    expect(find.textContaining('No Pi sessions'), findsNothing);
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(find.textContaining('open Remote Pi'), findsOneWidget);
    expect(reads, 3);
  });

  testWidgets('lost mutation reply triggers only a read-only refresh', (
    tester,
  ) async {
    var lists = 0;
    var actions = 0;
    await _open(
      tester,
      PiDaemonClient((command) async {
        if (command.endsWith(' list')) {
          return (0, ++lists == 1 ? _stopped : _running, '');
        }
        actions++;
        throw PiDaemonFailure.connection;
      }),
    );
    await tester.tap(find.widgetWithText(PrimaryButton, 'Start'));
    await tester.pumpAndSettle();
    expect(lists, 2);
    expect(actions, 1);
    expect(find.textContaining('It was not retried'), findsOneWidget);
    expect(find.text('Running · PID 42'), findsOneWidget);
  });

  group('workspace scope (plan 123 W9)', () {
    const daemons =
        '{"ok":true,"data":{"daemons":['
        '{"id":"0000a001","name":"Root","cwd":"/srv/QingTeng","state":"running","pid":42},'
        '{"id":"0000a002","name":"Sub","cwd":"/srv/QingTeng/packages/app","state":"stopped"},'
        '{"id":"0000b001","name":"Sibling","cwd":"/srv/QingTeng-old","state":"running","pid":43},'
        '{"id":"0000c001","name":"Elsewhere","cwd":"/home/moli/other","state":"crashed"}'
        ']}}';

    testWidgets('lists only sessions in the project root or below it', (
      tester,
    ) async {
      final calls = <String>[];
      await _open(
        tester,
        PiDaemonClient((command) async {
          calls.add(command.split('; exec ').last.split(' ').skip(1).join(' '));
          return (0, daemons, '');
        }),
        scope: PiDaemonScope.forWorkspace('/srv/QingTeng/')!,
      );
      expect(calls, ['list']);
      expect(find.text('Pi sessions on KaLi'), findsOneWidget);
      expect(find.text('Directory'), findsNWidgets(3));
      expect(find.text('/srv/QingTeng'), findsOneWidget);
      expect(find.text('Root'), findsOneWidget);
      expect(find.text('Sub'), findsOneWidget);
      expect(find.text('Sibling'), findsNothing);
      expect(find.text('Elsewhere'), findsNothing);
      expect(find.text('/srv/QingTeng-old'), findsNothing);
      // Running sessions inside the scope keep the Remote Pi guidance.
      expect(find.textContaining('open Remote Pi'), findsOneWidget);
      expect(find.textContaining('No Pi sessions'), findsNothing);
    });

    testWidgets('stop targets the selected session id only', (tester) async {
      final calls = <String>[];
      await _open(
        tester,
        PiDaemonClient((command) async {
          calls.add(command.split('; exec ').last.split(' ').skip(1).join(' '));
          return (0, daemons, '');
        }),
        scope: PiDaemonScope.forWorkspace('/srv/QingTeng')!,
      );
      await tester.tap(find.widgetWithText(GhostButton, 'Stop'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DestructiveButton, 'Stop'));
      await tester.pumpAndSettle();
      expect(calls, ['list', 'stop 0000a001', 'list']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no matching session shows the workspace empty text', (
      tester,
    ) async {
      final calls = <String>[];
      await _open(
        tester,
        PiDaemonClient((command) async {
          calls.add(command);
          return (0, daemons, '');
        }),
        scope: PiDaemonScope.forWorkspace('/srv/other')!,
      );
      expect(calls, hasLength(1));
      expect(
        find.textContaining('No Pi sessions are registered in this workspace'),
        findsOneWidget,
      );
      expect(
        find.textContaining('No Pi sessions are registered on this host'),
        findsNothing,
      );
      expect(find.text('Root'), findsNothing);
      expect(find.textContaining('open Remote Pi'), findsNothing);
      expect(find.text('Start'), findsNothing);
    });

    testWidgets('SSH failure in a workspace scope shows the error, not rows', (
      tester,
    ) async {
      await _open(
        tester,
        PiDaemonClient((_) async => throw PiDaemonFailure.connection),
        scope: PiDaemonScope.forWorkspace('/srv/QingTeng')!,
      );
      expect(
        find.textContaining('accepts this device’s SSH key'),
        findsOneWidget,
      );
      expect(find.textContaining('No Pi sessions'), findsNothing);
      expect(find.text('Root'), findsNothing);
      expect(find.text('/srv/QingTeng'), findsOneWidget);
    });

    testWidgets('host-level scope still lists every session of the host', (
      tester,
    ) async {
      await _open(tester, PiDaemonClient((_) async => (0, daemons, '')));
      expect(find.text('Root'), findsOneWidget);
      expect(find.text('Sub'), findsOneWidget);
      expect(find.text('Sibling'), findsOneWidget);
      expect(find.text('Elsewhere'), findsOneWidget);
      // Host scope has no header, so the absolute path appears once — on the
      // row that actually lives there.
      expect(find.text('/srv/QingTeng'), findsOneWidget);
      expect(find.text('Directory'), findsNWidgets(4));
    });
  });
}

