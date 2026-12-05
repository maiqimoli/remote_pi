import 'package:cockpit/app/cockpit/data/remote/pi_daemon_client.dart';
import 'package:cockpit/app/cockpit/ui/remote/pi_daemon_scope.dart';
import 'package:flutter_test/flutter_test.dart';

PiDaemon _daemon(String id, String cwd) =>
    PiDaemon(id: id, name: id, cwd: cwd, state: PiDaemonState.running, pid: 1);

void main() {
  group('PiDaemonScope.canonical', () {
    test('normalizes absolute POSIX directories lexically', () {
      expect(PiDaemonScope.canonical('/srv/QingTeng'), '/srv/QingTeng');
      expect(PiDaemonScope.canonical('/srv/QingTeng/'), '/srv/QingTeng');
      expect(PiDaemonScope.canonical('//srv//QingTeng//'), '/srv/QingTeng');
      expect(PiDaemonScope.canonical('/srv/./a/../QingTeng'), '/srv/QingTeng');
      expect(PiDaemonScope.canonical('/srv/..'), '/');
      expect(PiDaemonScope.canonical('/'), '/');
    });

    test('keeps case and distinct sibling names (no case folding)', () {
      expect(PiDaemonScope.canonical('/srv/qingteng'), '/srv/qingteng');
      expect(PiDaemonScope.canonical('/srv/QingTeng-old'), '/srv/QingTeng-old');
    });

    test('relative or missing paths cannot be confirmed', () {
      expect(PiDaemonScope.canonical('srv/QingTeng'), isNull);
      expect(PiDaemonScope.canonical(''), isNull);
      expect(PiDaemonScope.canonical(null), isNull);
      expect(PiDaemonScope.forWorkspace(''), isNull);
      expect(PiDaemonScope.forWorkspace(null), isNull);
      expect(PiDaemonScope.forWorkspace('srv/QingTeng'), isNull);
    });
  });

  group('PiDaemonScope.withinRoot', () {
    const root = '/srv/QingTeng';

    test('project root and subdirectories are inside', () {
      expect(PiDaemonScope.withinRoot('/srv/QingTeng', root), isTrue);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng/', root), isTrue);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng/sub/dir', root), isTrue);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng/./sub/../x', root), isTrue);
    });

    test('same-prefix sibling directories are outside (directory boundary)', () {
      expect(PiDaemonScope.withinRoot('/srv/QingTeng-old', root), isFalse);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng-old/x', root), isFalse);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng.bak', root), isFalse);
      expect(PiDaemonScope.withinRoot('/srv/qingteng', root), isFalse);
      expect(PiDaemonScope.withinRoot('/srv', root), isFalse);
      expect(PiDaemonScope.withinRoot('/other/QingTeng', root), isFalse);
    });

    test('unconfirmable cwd or root never matches', () {
      expect(PiDaemonScope.withinRoot('srv/QingTeng', root), isFalse);
      expect(PiDaemonScope.withinRoot('', root), isFalse);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng', ''), isFalse);
      expect(PiDaemonScope.withinRoot('/srv/QingTeng', 'srv/QingTeng'), isFalse);
    });

    test('host root / contains every absolute directory', () {
      expect(PiDaemonScope.withinRoot('/srv/QingTeng', '/'), isTrue);
      expect(PiDaemonScope.withinRoot('/', '/'), isTrue);
      expect(PiDaemonScope.withinRoot('srv', '/'), isFalse);
    });
  });

  group('PiDaemonScope.displayPath', () {
    test('workspace scope shows rows relative to the header root', () {
      final scope = PiDaemonScope.forWorkspace('/srv/QingTeng')!;
      expect(scope.displayPath('/srv/QingTeng'), '.');
      expect(scope.displayPath('/srv/QingTeng/'), '.');
      expect(scope.displayPath('/srv/QingTeng/packages/app'), 'packages/app');
      // Outside the scope the absolute path is the honest answer.
      expect(scope.displayPath('/srv/QingTeng-old'), '/srv/QingTeng-old');
      expect(scope.displayPath('relative/dir'), 'relative/dir');
    });

    test('host scope keeps the absolute path, and root / trims its slash', () {
      expect(const PiDaemonScope.host().displayPath('/srv/QingTeng'), '/srv/QingTeng');
      expect(PiDaemonScope.workspace('/').displayPath('/srv/QingTeng'), 'srv/QingTeng');
      expect(PiDaemonScope.workspace('/').displayPath('/'), '.');
    });
  });

  group('PiDaemonScope.filter', () {
    final daemons = [
      _daemon('root', '/srv/QingTeng'),
      _daemon('sub', '/srv/QingTeng/packages/app'),
      _daemon('sibling', '/srv/QingTeng-old'),
      _daemon('elsewhere', '/home/moli/other'),
    ];

    test('host scope keeps every registered session in order', () {
      final scope = PiDaemonScope.forWorkspace('/srv/QingTeng')!;
      final host = const PiDaemonScope.host();
      expect(host.isHost, isTrue);
      expect(host.filter(daemons).map((d) => d.id), [
        'root',
        'sub',
        'sibling',
        'elsewhere',
      ]);
      expect(scope.isHost, isFalse);
      expect(scope.root, '/srv/QingTeng');
    });

    test('workspace scope keeps only the root and its subdirectories', () {
      final scope = PiDaemonScope.forWorkspace('/srv/QingTeng/')!;
      expect(scope.filter(daemons).map((d) => d.id), ['root', 'sub']);
      expect(scope.filter(daemons).toList(), hasLength(2));
      expect(scope.filter(const <PiDaemon>[]), isEmpty);
    });
  });
}

