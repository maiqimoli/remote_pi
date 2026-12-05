import 'package:cockpit/app/cockpit/data/remote/pi_daemon_client.dart';
import 'package:cockpit/app/cockpit/domain/entities/project.dart';
import 'package:cockpit/app/cockpit/domain/entities/remote_host.dart';
import 'package:cockpit/app/cockpit/ui/remote/remote_hosts_controller.dart';
import 'package:cockpit/app/cockpit/ui/viewmodels/cockpit_viewmodel.dart';
import 'package:cockpit/app/cockpit/ui/widgets/pi_session_entry.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/app/core/ui/widgets/app_tooltip.dart';
import 'package:cockpit/app/core/ui/widgets/hover_tap.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

const _kali = RemoteHost(
  id: 'h1',
  name: 'KaLi',
  sshTarget: 'moli@kali.clawedu.xin',
  port: 3022,
);
const _other = RemoteHost(id: 'h2', name: 'Other', sshTarget: 'u@other');

Project _remote(String pin, String path) => Project.remoteHost(
  pinId: pin,
  hostId: 'h1',
  name: pin,
  remotePath: path,
  colorValue: 0,
);

const _daemons =
    '{"ok":true,"data":{"daemons":['
    '{"id":"00000a01","name":"A-root","cwd":"/srv/A","state":"running","pid":1},'
    '{"id":"00000b01","name":"B-root","cwd":"/srv/B","state":"stopped"},'
    '{"id":"00000a11","name":"A-sibling","cwd":"/srv/A-old","state":"running","pid":2}'
    ']}}';

class _Hosts extends Fake implements RemoteHostsController {
  _Hosts(this.client);
  final PiDaemonClient client;

  @override
  PiDaemonClient piDaemonsFor(RemoteHost host) => client;
}

class _Vm extends ChangeNotifier implements CockpitViewModel {
  _Vm();
  Project? project;
  RemoteHost? host;
  String root = '';
  final calls = <String>[];
  String reply = _daemons;

  @override
  Project? get selectedProject => project;

  @override
  RemoteHost? remoteHostForWorkspace(String? workspaceId) =>
      workspaceId != null && workspaceId == project?.id ? host : null;

  @override
  String remoteRootOf(String wsId) => root;

  @override
  RemoteHostsController get remoteHosts => _Hosts(
    PiDaemonClient((command) async {
      calls.add(command.split('; exec ').last.split(' ').skip(1).join(' '));
      return (0, reply, '');
    }),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  _Vm? vm,
  VoidCallback? onTap,
  String? hint,
  double? barHeight,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final tokens = buildTokens(brightness: Brightness.dark);
  final entry = vm == null
      ? PiSessionEntryButton(onTap: onTap ?? () {}, hint: hint)
      : const PiSessionEntry();
  await tester.pumpWidget(
    ModularApp(
      module: createModule(register: (_) {}),
      provide: (scope) =>
          scope..addChangeNotifier<CockpitViewModel>(() => vm ?? _Vm()),
      child: TranslationProvider(
        child: CockpitTheme(
          colors: tokens.colors,
          typo: tokens.typo,
          syntax: tokens.syntax,
          terminal: tokens.terminal,
          child: ShadcnApp(
            theme: buildTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  height: barHeight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [const Text('QingTeng'), entry],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _entry => find.byType(PiSessionEntryButton);

void main() {
  group('PiSessionEntryButton', () {
    testWidgets('wide screen: π glyph, label, button semantics, ≥48 dp', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await _pump(
        tester,
        size: const Size(800, 600),
        onTap: () => taps++,
      );
      expect(find.text('π'), findsOneWidget);
      expect(find.text('Pi sessions'), findsOneWidget);
      expect(find.bySemanticsLabel('Pi sessions'), findsOneWidget);
      final size = tester.getSize(find.byType(HoverTap));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(find.text('π'));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('narrow screen: glyph only, tooltip and semantics kept', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await _pump(
        tester,
        size: const Size(320, 500),
        onTap: () => taps++,
      );
      expect(find.text('π'), findsOneWidget);
      expect(find.text('Pi sessions'), findsNothing);
      expect(tester.widget<AppTooltip>(find.byType(AppTooltip)).message, 'Pi sessions');
      expect(find.bySemanticsLabel('Pi sessions'), findsOneWidget);
      await tester.tap(find.text('π'));
      await tester.pumpAndSettle();
      expect(taps, 1);
      semantics.dispose();
    });

    testWidgets('missing condition is appended to tooltip and semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        size: const Size(800, 600),
        onTap: () {},
        hint: 'No SSH host.',
      );
      expect(
        tester.widget<AppTooltip>(find.byType(AppTooltip)).message,
        'Pi sessions. No SSH host.',
      );
      expect(find.bySemanticsLabel('Pi sessions. No SSH host.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the title bar bounds the touch height to the bar', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(800, 600),
        onTap: () {},
        barHeight: 46,
      );
      final size = tester.getSize(find.byType(HoverTap));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, 46);
      expect(tester.takeException(), isNull);
    });
  });

  group('PiSessionEntry', () {
    testWidgets('hidden when the selected workspace is local', (tester) async {
      final vm = _Vm();
      await _pump(tester, size: const Size(800, 600), vm: vm);
      expect(_entry, findsNothing);
      vm.project = Project(
        id: 'local',
        name: 'local',
        path: '/tmp',
        colorValue: 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      );
      vm.notifyListeners();
      await tester.pumpAndSettle();
      expect(_entry, findsNothing);
    });

    testWidgets('unbound host: explains the condition, sends nothing', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final vm = _Vm()
        ..project = _remote('qingteng', '/srv/QingTeng')
        ..host = null;
      await _pump(tester, size: const Size(800, 600), vm: vm);
      expect(
        find.bySemanticsLabel(
          'Pi sessions. This workspace is not bound to an SSH host, so its Pi '
          'sessions cannot be listed.',
        ),
        findsOneWidget,
      );
      await tester.tap(_entry);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('not bound to an SSH host'),
        findsOneWidget,
      );
      expect(find.text('Pi sessions on KaLi'), findsNothing);
      expect(vm.calls, isEmpty);
      expect(tester.takeException(), isNull);
      // Flush the dialog's pending 5 s fake timer so the test ends clean.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      semantics.dispose();
    });

    testWidgets('missing remote directory: explains, sends nothing', (
      tester,
    ) async {
      final vm = _Vm()
        ..project = _remote('qingteng', '')
        ..host = _kali;
      await _pump(tester, size: const Size(800, 600), vm: vm);
      await tester.tap(_entry);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('has no remote directory'),
        findsOneWidget,
      );
      expect(find.text('Pi sessions on KaLi'), findsNothing);
      expect(vm.calls, isEmpty);
      // Flush the dialog's pending 5 s fake timer so the test ends clean.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('opens the panel scoped to the selected project and follows '
        'a project switch', (tester) async {
      final vm = _Vm()
        ..project = _remote('a', '/srv/A')
        ..host = _kali
        ..root = '/srv/A';
      await _pump(tester, size: const Size(800, 600), vm: vm);
      await tester.tap(_entry);
      await tester.pumpAndSettle();
      expect(vm.calls, ['list']);
      expect(find.text('Pi sessions on KaLi'), findsOneWidget);
      expect(find.text('Directory'), findsNWidgets(2));
      expect(find.text('/srv/A'), findsOneWidget);
      expect(find.text('A-root'), findsOneWidget);
      expect(find.text('B-root'), findsNothing);
      expect(find.text('A-sibling'), findsNothing);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Pi sessions on KaLi'), findsNothing);

      // Switch project: the next tap must resolve the new target only.
      vm
        ..project = _remote('b', '/srv/B')
        ..host = _other
        ..root = '/srv/B';
      vm.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(_entry);
      await tester.pumpAndSettle();
      expect(vm.calls, ['list', 'list']);
      expect(find.text('Pi sessions on Other'), findsOneWidget);
      expect(find.text('/srv/B'), findsOneWidget);
      expect(find.text('B-root'), findsOneWidget);
      expect(find.text('A-root'), findsNothing);
      expect(find.text('/srv/A'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no matching session: workspace empty text, no registration', (
      tester,
    ) async {
      final vm = _Vm()
        ..project = _remote('c', '/srv/C')
        ..host = _kali
        ..root = '/srv/C';
      await _pump(tester, size: const Size(800, 600), vm: vm);
      await tester.tap(_entry);
      await tester.pumpAndSettle();
      expect(vm.calls, ['list']);
      expect(
        find.textContaining('No Pi sessions are registered in this workspace'),
        findsOneWidget,
      );
      expect(find.text('Start'), findsNothing);
    });
  });
}

