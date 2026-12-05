import 'dart:async';

import 'package:cockpit/app/cockpit/data/remote/remote_host_password_store.dart';
import 'package:cockpit/app/cockpit/domain/contracts/remote_hosts_store.dart';
import 'package:cockpit/app/cockpit/domain/entities/remote_host.dart';
import 'package:cockpit/app/cockpit/domain/entities/remote_workspace_pin.dart';
import 'package:cockpit/app/cockpit/ui/remote/remote_hosts_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Guardar senha é ACESSÓRIO — a fonte da verdade dos hosts é o JSON. Quando o
/// Keychain vinha antes do save e não respondia, editar e remover host
/// simplesmente não aconteciam, sem erro na tela (o future do onPressed é
/// descartado). Adicionar funcionava porque, na auth por chave, ele nem toca no
/// Keychain — foi essa assimetria que denunciou o bug.
void main() {
  late _FakeStore store;
  late RemoteHostsController controller;

  setUp(() {
    store = _FakeStore();
    controller = RemoteHostsController(store)
      ..passwordStoreForTest = RemoteHostPasswordStore(
        storage: const _HangingStorage(),
      );
  });

  test('editar a chave salva mesmo com o Keychain pendurado', () async {
    await store.save(
      const RemoteHost(
        id: '1',
        name: 'Rog',
        sshTarget: 'jacob@host',
        identityFile: '/Users/jacob/.ssh/id_ed25519.pub',
      ),
    );

    await controller
        .editHost('1', identityFile: '/Users/jacob/.ssh/id_ed25519')
        .timeout(const Duration(seconds: 2));

    expect(store.hosts().single.identityFile, '/Users/jacob/.ssh/id_ed25519');
  });

  test('remover host acontece mesmo com o Keychain pendurado', () async {
    await store.save(
      const RemoteHost(id: '1', name: 'Rog', sshTarget: 'jacob@host'),
    );

    await controller.removeHost('1').timeout(const Duration(seconds: 2));

    expect(store.hosts(), isEmpty);
  });

  test('switchLink troca o grupo ativo e persiste', () async {
    await store.save(
      const RemoteHost(
        id: '1',
        name: 'KaLi',
        sshTarget: 'moli@192.168.31.40',
        port: 3022,
        endpoints: [
          RemoteAddress(
            link: RemoteLink.lan,
            host: '192.168.31.40',
            port: 3022,
          ),
          RemoteAddress(
            link: RemoteLink.wan,
            host: 'kali.clawedu.xin',
            port: 3022,
          ),
        ],
        activeLink: RemoteLink.lan,
      ),
    );

    await controller
        .switchLink('1', RemoteLink.wan)
        .timeout(const Duration(seconds: 2));

    expect(store.hosts().single.activeLink, RemoteLink.wan);
    // Nada conectado ainda: sem endpoint usado para mostrar.
    expect(controller.usedEndpointOf('1'), isNull);
  });

  test('editHost grava os endereços e o grupo ativo', () async {
    await store.save(
      const RemoteHost(id: '1', name: 'KaLi', sshTarget: 'moli@192.168.31.40'),
    );

    await controller
        .editHost(
          '1',
          sshTarget: 'moli@192.168.31.40',
          port: 3022,
          endpoints: const [
            RemoteAddress(
              link: RemoteLink.lan,
              host: '192.168.31.40',
              port: 3022,
            ),
            RemoteAddress(
              link: RemoteLink.wan,
              host: 'kali.clawedu.xin',
              port: 3022,
            ),
          ],
          activeLink: RemoteLink.wan,
        )
        .timeout(const Duration(seconds: 2));

    final host = store.hosts().single;
    expect(host.endpoints.map((e) => e.host), [
      '192.168.31.40',
      'kali.clawedu.xin',
    ]);
    expect(host.activeLink, RemoteLink.wan);
  });
}

/// Keychain que NUNCA responde — o pior caso, e o que não deixava rastro.
class _HangingStorage implements FlutterSecureStorage {
  const _HangingStorage();

  @override
  dynamic noSuchMethod(Invocation invocation) => Completer<void>().future;
}

class _FakeStore implements RemoteHostsStore {
  final List<RemoteHost> _hosts = [];

  @override
  List<RemoteHost> hosts() => List.unmodifiable(_hosts);

  @override
  Future<void> save(RemoteHost host) async {
    _hosts
      ..removeWhere((h) => h.id == host.id)
      ..add(host);
  }

  @override
  Future<void> remove(String id) async => _hosts.removeWhere((h) => h.id == id);

  @override
  List<RemoteWorkspacePin> pins() => const [];

  @override
  List<String> linkedPiCwds() => const [];

  @override
  Future<void> markPiLinked(String cwd) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
