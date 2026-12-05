import 'dart:io';

/// Modo de autenticação SSH escolhido para o host (plano 60, Wave C).
enum RemoteHostAuth {
  /// Chave do dispositivo (default): desktop usa `~/.ssh`/agent; mobile usa a
  /// chave ed25519 do Keychain.
  key,

  /// Senha, guardada no Keychain (nunca no JSON). Mobile passa direto ao
  /// dartssh2; desktop injeta via `SSH_ASKPASS`.
  password,
}

/// Grupo de endereços do host: rede local (casa/escritório) ou externa.
///
/// Quem escolhe é o humano, no rail (botão L/N) — o app não adivinha "onde
/// estou". Cada grupo aceita mais de um endereço e o connector tenta na ordem
/// cadastrada (ex.: domínio DDNS e, quando ele não resolve naquela rede, o
/// IPv6 literal).
enum RemoteLink { lan, wan }

/// Um endereço SSH concreto do host, com o grupo a que pertence.
class RemoteAddress {
  const RemoteAddress({
    required this.link,
    required this.host,
    this.port = 22,
  });

  final RemoteLink link;

  /// Host puro (`192.168.31.40`, `kali.clawedu.xin`, `2408:...::23f`), sem
  /// `user@` — o usuário vive no [RemoteHost.sshTarget].
  final String host;

  final int port;

  /// Identidade estável do endereço (dedupe na UI, mensagens de erro, testes).
  String get key => '${link.name}:$host:$port';

  RemoteAddress copyWith({RemoteLink? link, String? host, int? port}) =>
      RemoteAddress(
        link: link ?? this.link,
        host: host ?? this.host,
        port: port ?? this.port,
      );

  factory RemoteAddress.fromJson(Map<String, Object?> json) => RemoteAddress(
    link: (json['link'] as String?) == 'lan' ? RemoteLink.lan : RemoteLink.wan,
    host: (json['host'] as String? ?? '').trim(),
    port: (json['port'] as num?)?.toInt() ?? 22,
  );

  Map<String, Object?> toJson() => {
    'link': link.name,
    'host': host,
    'port': port,
  };

  @override
  bool operator ==(Object other) =>
      other is RemoteAddress &&
      other.link == link &&
      other.host == host &&
      other.port == port;

  @override
  int get hashCode => Object.hash(link, host, port);

  @override
  String toString() => 'RemoteAddress($key)';
}

/// Host remoto registrado no cliente (plano 58, decisão C): o cliente
/// persiste APENAS isto — id, nome de exibição e endpoint SSH. Realms,
/// workspaces e estado de sessão vivem no host dono. A senha (quando
/// [auth] == password) mora no Keychain, não aqui.
class RemoteHost {
  const RemoteHost({
    required this.id,
    required this.name,
    required this.sshTarget,
    this.port = 22,
    this.auth = RemoteHostAuth.key,
    this.identityFile,
    this.endpoints = const [],
    this.activeLink = RemoteLink.wan,
  });

  /// UUID estável do registro (não muda se o endpoint mudar).
  final String id;

  /// Nome de exibição (badge no rail; a cor do host deriva dele por enquanto).
  final String name;

  /// Destino SSH como `user@host` (sem porta — a porta vive em [port]). O
  /// cadastro coleta usuário e host separados e combina aqui.
  final String sshTarget;

  /// Porta SSH (default 22). Desktop passa `-p`; mobile usa no endpoint.
  final int port;

  /// Modo de autenticação. Ver [RemoteHostAuth].
  final RemoteHostAuth auth;

  /// Chave PRIVADA a usar na autenticação (auth por chave, desktop): vira
  /// `-i <caminho> -o IdentitiesOnly=yes` no ssh.
  ///
  /// Não é a mesma coisa que a host key do `known_hosts`: esta é a identidade
  /// do CLIENTE. Escolher explicitamente evita o ssh desfilar uma chave por vez
  /// numa máquina com muitas e estourar o `MaxAuthTries` do servidor antes de
  /// chegar na certa ("too many authentication failures").
  ///
  /// `null` em registros antigos e no mobile (lá as identidades vêm do
  /// Keychain, não de `~/.ssh`) — nesse caso o ssh decide como sempre decidiu,
  /// respeitando o `~/.ssh/config`.
  final String? identityFile;

  /// Endereços cadastrados, agrupados por [RemoteLink]. Vazio em registros
  /// antigos — aí `sshTarget`/`port` valem para os dois grupos.
  final List<RemoteAddress> endpoints;

  /// Grupo escolhido por último (botão L/N do rail).
  final RemoteLink activeLink;

  /// `user` do `user@host` (vazio se não houver `@`).
  String get user {
    final at = sshTarget.indexOf('@');
    return at <= 0 ? '' : sshTarget.substring(0, at);
  }

  /// `host` do `user@host` (o todo se não houver `@`).
  String get host {
    final at = sshTarget.indexOf('@');
    return at < 0 ? sshTarget : sshTarget.substring(at + 1);
  }

  /// A chave a passar pro `ssh -i`, corrigindo o engano mais comum do
  /// cadastro: escolher o `.pub` em vez da privada.
  ///
  /// As duas moram lado a lado em `~/.ssh` com nomes quase idênticos, e o
  /// `ssh` recusa a pública com uma mensagem sobre PERMISSÕES ("0644 are too
  /// open"), que manda o usuário investigar a coisa errada. Quando existe a
  /// privada correspondente, a intenção é inequívoca — usamos ela.
  ///
  /// Corrige também registros já salvos, sem exigir reedição.
  String? get effectiveIdentityFile {
    final path = identityFile;
    if (path == null || !path.endsWith('.pub')) return path;
    final private = path.substring(0, path.length - 4);
    return File(private).existsSync() ? private : path;
  }

  /// O host tem endereço cadastrado para [link]?
  bool hasLink(RemoteLink link) => endpoints.any((e) => e.link == link);

  /// Endereços a tentar para [link], na ordem cadastrada.
  ///
  /// Registro antigo (sem [endpoints]) só usa o alvo legado no grupo ativo:
  /// devolvê-lo nos dois grupos faria o fallback rediscar o MESMO endereço e
  /// trocar o L/N sozinho por causa de uma falha passageira.
  List<RemoteAddress> endpointsFor(RemoteLink link) {
    final list = [for (final e in endpoints) if (e.link == link) e];
    if (list.isNotEmpty) return list;
    if (endpoints.isEmpty && link == activeLink && host.isNotEmpty) {
      return [RemoteAddress(link: link, host: host, port: port)];
    }
    return const [];
  }

  /// Grupos que têm endereço (a UI mostra L e/ou N conforme isto).
  ///
  /// Host antigo sem [endpoints] não mostra L/N: os dois botões apontariam para
  /// o mesmo endereço. Eles aparecem quando o usuário cadastra os endereços em
  /// «editar host».
  List<RemoteLink> get availableLinks => [
    for (final link in RemoteLink.values)
      if (hasLink(link)) link,
  ];

  /// O mesmo host apontando para [endpoint].
  ///
  /// O connector abre o túnel por este `sshTarget`/`port` e o resto do código
  /// (known_hosts, host key, forward) não precisa saber que existem grupos.
  RemoteHost forAddress(RemoteAddress endpoint) => RemoteHost(
    id: id,
    name: name,
    sshTarget: user.isEmpty ? endpoint.host : '$user@${endpoint.host}',
    port: endpoint.port,
    auth: auth,
    identityFile: identityFile,
    endpoints: endpoints,
    activeLink: endpoint.link,
  );

  RemoteHost copyWith({
    String? name,
    String? sshTarget,
    int? port,
    RemoteHostAuth? auth,
    String? identityFile,
    List<RemoteAddress>? endpoints,
    RemoteLink? activeLink,
  }) => RemoteHost(
    id: id,
    name: name ?? this.name,
    sshTarget: sshTarget ?? this.sshTarget,
    port: port ?? this.port,
    auth: auth ?? this.auth,
    identityFile: identityFile ?? this.identityFile,
    endpoints: endpoints ?? this.endpoints,
    activeLink: activeLink ?? this.activeLink,
  );

  factory RemoteHost.fromJson(Map<String, Object?> json) {
    // Retrocompatível: registros antigos só têm `ssh` (user@host[:porta]).
    // Extrai a porta embutida no legado, se houver.
    final raw = json['ssh'] as String? ?? '';
    var target = raw;
    var port = (json['port'] as num?)?.toInt() ?? 22;
    final at = raw.lastIndexOf('@');
    final colon = raw.lastIndexOf(':');
    if (json['port'] == null && colon > at) {
      final parsed = int.tryParse(raw.substring(colon + 1));
      if (parsed != null) {
        port = parsed;
        target = raw.substring(0, colon);
      }
    }
    return RemoteHost(
      id: json['id'] as String,
      name: json['name'] as String,
      sshTarget: target,
      port: port,
      auth: (json['auth'] as String?) == 'password'
          ? RemoteHostAuth.password
          : RemoteHostAuth.key,
      identityFile: (json['identity'] as String?)?.trim().isEmpty ?? true
          ? null
          : (json['identity'] as String).trim(),
      endpoints: [
        for (final item in (json['endpoints'] as List?) ?? const [])
          if (item is Map)
            RemoteAddress.fromJson(item.cast<String, Object?>()),
      ],
      // Registro antigo sem `active`: endereço de rede privada é LAN — é o
      // caso do KaLi em casa, e evita o rail abrir dizendo "NET" para ele.
      activeLink: switch (json['active'] as String?) {
        'lan' => RemoteLink.lan,
        'wan' => RemoteLink.wan,
        // `target` ainda tem o `user@` — a heurística olha só o host.
        _ => _looksPrivate(
          target.substring(target.lastIndexOf('@') + 1),
        )
            ? RemoteLink.lan
            : RemoteLink.wan,
      },
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'ssh': sshTarget,
    'port': port,
    'auth': auth == RemoteHostAuth.password ? 'password' : 'key',
    if (identityFile != null) 'identity': identityFile,
    if (endpoints.isNotEmpty) 'endpoints': [for (final e in endpoints) e.toJson()],
    'active': activeLink.name,
  };

  /// Heurística só para MIGRAR registro antigo (sem `active`): RFC1918,
  /// loopback, link-local e ULA são LAN. Não é usada em mais lugar nenhum.
  static bool _looksPrivate(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost' || h == '::1') return true;
    if (h.startsWith('fe80:') || h.startsWith('fc') || h.startsWith('fd')) {
      return true;
    }
    if (h.startsWith('10.') || h.startsWith('127.') || h.startsWith('192.168.')) {
      return true;
    }
    if (h.startsWith('172.')) {
      final second = int.tryParse(h.split('.').elementAtOrNull(1) ?? '');
      return second != null && second >= 16 && second <= 31;
    }
    return false;
  }
}
