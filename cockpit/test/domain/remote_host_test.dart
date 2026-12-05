import 'package:cockpit/app/cockpit/domain/entities/remote_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteHost.fromJson', () {
    test('legado (só ssh) → porta 22, auth chave', () {
      final h = RemoteHost.fromJson({
        'id': '1',
        'name': 'box',
        'ssh': 'jacob@host',
      });
      expect(h.sshTarget, 'jacob@host');
      expect(h.port, 22);
      expect(h.auth, RemoteHostAuth.key);
      expect(h.user, 'jacob');
      expect(h.host, 'host');
    });

    test('legado com porta embutida (user@host:2222) é extraída', () {
      final h = RemoteHost.fromJson({
        'id': '1',
        'name': 'box',
        'ssh': 'jacob@host:2222',
      });
      expect(h.sshTarget, 'jacob@host');
      expect(h.port, 2222);
    });

    test('novo formato lê port + auth password', () {
      final h = RemoteHost.fromJson({
        'id': '1',
        'name': 'box',
        'ssh': 'jacob@host',
        'port': 2200,
        'auth': 'password',
      });
      expect(h.port, 2200);
      expect(h.auth, RemoteHostAuth.password);
    });

    test('round-trip toJson→fromJson preserva tudo', () {
      const h = RemoteHost(
        id: '9',
        name: 'prod',
        sshTarget: 'deploy@1.2.3.4',
        port: 2022,
        auth: RemoteHostAuth.password,
      );
      final back = RemoteHost.fromJson(h.toJson());
      expect(back.sshTarget, h.sshTarget);
      expect(back.port, h.port);
      expect(back.auth, h.auth);
      expect(back.name, h.name);
      expect(back.id, h.id);
    });

    test('user/host derivam sem @', () {
      const h = RemoteHost(id: '1', name: 'x', sshTarget: 'onlyhost');
      expect(h.user, '');
      expect(h.host, 'onlyhost');
    });
  });

  group('endereços L/N', () {
    const host = RemoteHost(
      id: 'k',
      name: 'KaLi',
      sshTarget: 'moli@192.168.31.40',
      port: 3022,
      endpoints: [
        RemoteAddress(link: RemoteLink.lan, host: '192.168.31.40', port: 3022),
        RemoteAddress(link: RemoteLink.wan, host: 'kali.clawedu.xin', port: 3022),
        RemoteAddress(link: RemoteLink.wan, host: '2408:8215::23f', port: 3022),
      ],
      activeLink: RemoteLink.lan,
    );

    test('endpointsFor devolve só o grupo pedido, na ordem cadastrada', () {
      expect(host.endpointsFor(RemoteLink.lan).map((e) => e.host), [
        '192.168.31.40',
      ]);
      expect(host.endpointsFor(RemoteLink.wan).map((e) => e.host), [
        'kali.clawedu.xin',
        '2408:8215::23f',
      ]);
    });

    test('host legado sem grupos cai no sshTarget/porta na hora de discar', () {
      const legacy = RemoteHost(
        id: '1',
        name: 'box',
        sshTarget: 'jacob@host',
        port: 2200,
      );
      expect(legacy.endpointsFor(RemoteLink.wan).single.host, 'host');
      expect(legacy.endpointsFor(RemoteLink.wan).single.port, 2200);
      // O grupo NÃO ativo não herda o alvo legado: senão o fallback rediscaria
      // o mesmo endereço e trocaria o L/N sozinho numa falha passageira.
      expect(legacy.endpointsFor(RemoteLink.lan), isEmpty);
      // E a linha L/N só aparece depois que o usuário cadastra os endereços.
      expect(legacy.availableLinks, isEmpty);
    });

    test('availableLinks só lista grupos com endereço', () {
      expect(host.availableLinks, [RemoteLink.lan, RemoteLink.wan]);
    });

    test('forAddress troca user@host/porta e preserva o resto', () {
      final dial = host.forAddress(host.endpointsFor(RemoteLink.wan).last);
      expect(dial.sshTarget, 'moli@2408:8215::23f');
      expect(dial.port, 3022);
      expect(dial.id, host.id);
      expect(dial.name, host.name);
      expect(dial.endpoints, host.endpoints);
      // O alvo de discagem carrega o grupo que está sendo tentado.
      expect(dial.activeLink, RemoteLink.wan);
    });

    test('JSON preserva grupos e grupo ativo', () {
      final back = RemoteHost.fromJson(host.toJson());
      expect(back.endpoints.length, 3);
      expect(back.endpoints[1].link, RemoteLink.wan);
      expect(back.endpoints[1].host, 'kali.clawedu.xin');
      expect(back.endpoints[1].port, 3022);
      expect(back.activeLink, RemoteLink.lan);
    });

    test('JSON legado: grupo ativo é inferido pelo endereço', () {
      RemoteHost parse(String ssh) => RemoteHost.fromJson({
        'id': '1',
        'name': 'x',
        'ssh': ssh,
        'port': 3022,
      });
      expect(parse('moli@192.168.31.40').activeLink, RemoteLink.lan);
      expect(parse('moli@kali.clawedu.xin').activeLink, RemoteLink.wan);
      // IPv6 literal global é endereço de fora, não de LAN.
      expect(parse('moli@2408:8215::23f').activeLink, RemoteLink.wan);
      // Sem grupos, nada de 'endpoints' no JSON (não inflar o arquivo).
      expect(parse('moli@192.168.31.40').toJson().containsKey('endpoints'), isFalse);
    });

    test('RemoteAddress.key distingue grupo, host e porta', () {
      const a = RemoteAddress(
        link: RemoteLink.wan,
        host: 'kali.clawedu.xin',
        port: 3022,
      );
      const b = RemoteAddress(
        link: RemoteLink.lan,
        host: 'kali.clawedu.xin',
        port: 3022,
      );
      expect(a.key, isNot(b.key));
      expect(a, isNot(b));
      expect(
        a,
        const RemoteAddress(
          link: RemoteLink.wan,
          host: 'kali.clawedu.xin',
          port: 3022,
        ),
      );
    });
  });
}
