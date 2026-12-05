import 'package:cockpit/app/cockpit/domain/entities/remote_host.dart';
import 'package:cockpit/app/cockpit/ui/remote/ssh_key_picker.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/app/core/utils/platform_kind.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Resultado do dialog "Add remote host": nome + endpoint SSH separado em
/// usuário/host/porta + modo de auth. [password] é `null` quando não muda
/// (auth por chave, ou edição que manteve a senha atual).
class RemoteHostDraft {
  const RemoteHostDraft({
    required this.name,
    required this.sshTarget,
    required this.port,
    required this.auth,
    this.password,
    this.identityFile,
    this.endpoints = const [],
    this.activeLink = RemoteLink.wan,
  });

  final String name;

  /// `user@host` (recombinado dos campos separados).
  final String sshTarget;
  final int port;
  final RemoteHostAuth auth;

  /// Senha nova (auth por senha). `null` = não alterar a senha guardada.
  final String? password;

  /// Chave privada escolhida (auth por chave, desktop). `null` no mobile e na
  /// auth por senha.
  final String? identityFile;

  /// Endereços cadastrados, agrupados por L (LAN) / N (remoto). Vazio só em
  /// registro antigo, que continua usando `sshTarget`+`port` para os dois.
  final List<RemoteAddress> endpoints;

  /// Grupo marcado no formulário — vira o `activeLink` do host.
  final RemoteLink activeLink;
}

/// Dialog "Add remote host" (plano 60, Wave C): coleta usuário, host, porta,
/// nome e modo de auth (chave/senha). Sem validação de conectividade aqui — o
/// teste é a conexão real ao abrir o pin (que já mostra loading/erro tipado).
Future<RemoteHostDraft?> showAddRemoteHostDialog(
  BuildContext context, {
  String? initialName,
  String? initialSshTarget,
  int initialPort = 22,
  RemoteHostAuth initialAuth = RemoteHostAuth.key,
  String? initialIdentityFile,
  List<RemoteAddress> initialEndpoints = const [],
  // Host novo nasce apontando para a LAN: é onde a pessoa está quando
  // cadastra, e o rail mostra o N ao lado para quem está fora.
  RemoteLink initialActiveLink = RemoteLink.lan,
  bool hasStoredPassword = false,
  bool edit = false,
}) {
  return showDialog<RemoteHostDraft>(
    context: context,
    barrierColor: context.colors.scrim,
    // No mobile ancora no TOPO: o teclado abre embaixo e não cobre o formulário
    // (o diálogo do shadcn não desloca com o teclado).
    alignment: isMobilePlatform ? Alignment.topCenter : Alignment.center,
    builder: (context) => _AddRemoteHostDialog(
      initialName: initialName,
      initialSshTarget: initialSshTarget,
      initialPort: initialPort,
      initialAuth: initialAuth,
      initialIdentityFile: initialIdentityFile,
      initialEndpoints: initialEndpoints,
      initialActiveLink: initialActiveLink,
      hasStoredPassword: hasStoredPassword,
      edit: edit,
    ),
  );
}

/// Uma linha de endereço do formulário (host + porta).
class _AddressRow {
  _AddressRow(String host, int port)
    : host = TextEditingController(text: host),
      port = TextEditingController(text: port.toString());

  final TextEditingController host;
  final TextEditingController port;

  String get hostTrimmed => host.text.trim();
  int get portValue => int.tryParse(port.text.trim()) ?? 22;
  bool get isEmpty => hostTrimmed.isEmpty;

  void dispose() {
    host.dispose();
    port.dispose();
  }
}

class _AddRemoteHostDialog extends StatefulWidget {
  const _AddRemoteHostDialog({
    this.initialName,
    this.initialSshTarget,
    this.initialPort = 22,
    this.initialAuth = RemoteHostAuth.key,
    this.initialIdentityFile,
    this.initialEndpoints = const [],
    this.initialActiveLink = RemoteLink.lan,
    this.hasStoredPassword = false,
    this.edit = false,
  });

  final String? initialName;
  final String? initialSshTarget;
  final int initialPort;
  final RemoteHostAuth initialAuth;
  final String? initialIdentityFile;
  final List<RemoteAddress> initialEndpoints;
  final RemoteLink initialActiveLink;
  final bool hasStoredPassword;
  final bool edit;

  @override
  State<_AddRemoteHostDialog> createState() => _AddRemoteHostDialogState();
}

class _AddRemoteHostDialogState extends State<_AddRemoteHostDialog> {
  late final _user = TextEditingController(text: _splitUser());
  late final _name = TextEditingController(text: widget.initialName ?? '');
  late final List<_AddressRow> _lan = _seedRows(RemoteLink.lan);
  late final List<_AddressRow> _wan = _seedRows(RemoteLink.wan);
  late final RemoteLink _activeLink = widget.initialActiveLink;
  late final _password = TextEditingController();
  late RemoteHostAuth _auth = widget.initialAuth;
  late String? _identityFile = widget.initialIdentityFile;

  /// Problema da chave escolhida, se houver (pública, ilegível, não é chave).
  SshKeyProblem? _identityProblem;

  /// `true` depois de uma tentativa de submit inválida — aí as mensagens de erro
  /// aparecem (não poluem o formulário recém-aberto, ainda vazio).
  bool _attempted = false;

  String _splitUser() {
    final t = widget.initialSshTarget ?? '';
    final at = t.indexOf('@');
    return at <= 0 ? '' : t.substring(0, at);
  }

  String _splitHost() {
    final t = widget.initialSshTarget ?? '';
    final at = t.indexOf('@');
    return at < 0 ? t : t.substring(at + 1);
  }

  @override
  void dispose() {
    _user.dispose();
    for (final row in [..._lan, ..._wan]) {
      row.dispose();
    }
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  String get _userTrimmed => _user.text.trim();
  String get _nameTrimmed => _name.text.trim();

  /// Linhas do formulário de um grupo (LAN tem no máximo uma; remoto, duas).
  List<_AddressRow> _rowsFor(RemoteLink link) =>
      link == RemoteLink.lan ? _lan : _wan;

  /// Semeia as linhas a partir dos endereços salvos.
  ///
  /// Registro antigo (sem grupos) entra no grupo que estava ativo — o outro
  /// nasce vazio, para o usuário cadastrar o endereço de fora de casa.
  List<_AddressRow> _seedRows(RemoteLink link) {
    final existing = [
      for (final e in widget.initialEndpoints)
        if (e.link == link) e,
    ];
    if (existing.isNotEmpty) {
      return [for (final e in existing) _AddressRow(e.host, e.port)];
    }
    if (widget.initialEndpoints.isEmpty && link == widget.initialActiveLink) {
      final host = _splitHost();
      if (host.isNotEmpty) return [_AddressRow(host, widget.initialPort)];
    }
    return [];
  }

  /// Endereços preenchidos, na ordem em que o connector vai tentar.
  List<RemoteAddress> get _addresses => [
    for (final link in RemoteLink.values)
      for (final row in _rowsFor(link))
        if (!row.isEmpty)
          RemoteAddress(link: link, host: row.hostTrimmed, port: row.portValue),
  ];

  void _addRow(RemoteLink link) => setState(() {
    // Porta nova herda a do último endereço já digitado: quase sempre é o
    // mesmo sshd nas duas redes, e evita redigitar 3022 em cada linha.
    final existing = _addresses;
    _rowsFor(link).add(
      _AddressRow('', existing.isEmpty ? widget.initialPort : existing.last.port),
    );
  });

  void _removeRow(RemoteLink link, int index) => setState(() {
    _rowsFor(link).removeAt(index).dispose();
  });

  // Usuário e host obrigatórios; porta cai em 22 se inválida. Com auth por
  // senha, exige senha — exceto ao editar mantendo a já guardada.
  bool get _valid {
    if (_userTrimmed.isEmpty || _addresses.isEmpty) return false;
    if (_passwordMissing) return false;
    if (_identityMissing) return false;
    return true;
  }

  /// Auth por chave no desktop **exige** a chave escolhida: deixar o ssh
  /// adivinhar é o que faz uma máquina com muitas chaves estourar o
  /// `MaxAuthTries` do servidor antes de chegar na certa. No mobile não se
  /// pergunta — lá a identidade é a do device, guardada no Keychain.
  bool get _identityRequired =>
      !isMobilePlatform && _auth == RemoteHostAuth.key;

  bool get _identityMissing =>
      _identityRequired && (_identityFile == null || _identityFile!.isEmpty);

  /// Mensagem do problema da chave, ou `null` quando ela serve.
  String? _identityProblemText(BuildContext context) {
    final tr = context.t.cockpit.remoteHost;
    return switch (_identityProblem) {
      null => null,
      SshKeyProblem.missing => tr.errIdentityMissingFile,
      SshKeyProblem.unreadable => tr.errIdentityUnreadable,
      SshKeyProblem.isPublicKey => tr.errIdentityPublic,
      SshKeyProblem.notAPrivateKey => tr.errIdentityNotKey,
    };
  }

  /// Bloqueia espaços em branco (usuário/host SSH não os têm).
  static final _denySpaces = FilteringTextInputFormatter.deny(RegExp(r'\s'));

  /// Mensagem de erro compacta abaixo de um campo.
  Widget _errorText(BuildContext context, String message) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      message,
      style: context.typo.label.copyWith(
        fontSize: 11,
        color: context.colors.error,
      ),
    ),
  );

  /// Seção de endereços de um grupo (L ou N), com adicionar/remover.
  Widget _addressSection(BuildContext context, RemoteLink link) {
    final colors = context.colors;
    final tr = context.t.cockpit.remoteHost;
    final rows = _rowsFor(link);
    // LAN: um endereço. Remoto: até dois (domínio DDNS + IPv6 literal, por
    // exemplo) — o connector tenta na ordem em que aparecem aqui.
    final canAdd = link == RemoteLink.wan ? rows.length < 2 : rows.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          link == RemoteLink.lan ? tr.addressesLan : tr.addressesWan,
          style: context.typo.label.copyWith(color: colors.text2),
        ),
        for (var i = 0; i < rows.length; i++) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: rows[i].host,
                  inputFormatters: [_denySpaces],
                  placeholder: Text(tr.hostLabel),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 72,
                child: TextField(
                  controller: rows[i].port,
                  placeholder: Text(tr.portLabel),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 4),
              OutlineButton(
                size: ButtonSize.small,
                onPressed: () => _removeRow(link, i),
                child: const Text('×'),
              ),
            ],
          ),
        ],
        if (canAdd) ...[
          const SizedBox(height: 4),
          OutlineButton(
            size: ButtonSize.small,
            onPressed: () => _addRow(link),
            child: Text(tr.addAddress),
          ),
        ],
      ],
    );
  }

  /// Senha obrigatória e ainda não informada (auth por senha sem senha guardada).
  bool get _passwordMissing =>
      _auth == RemoteHostAuth.password &&
      _password.text.isEmpty &&
      !widget.hasStoredPassword;

  Future<void> _pickIdentity() async {
    final picked = await pickSshPrivateKey(
      dialogTitle: context.t.cockpit.remoteHost.identityDialogTitle,
    );
    if (picked == null || !mounted) return;
    // Valida AQUI, não na conexão: escolher o `.pub` ao lado da privada é o
    // engano fácil, e o ssh o reporta como problema de PERMISSÃO ("0644 are
    // too open"), mandando investigar a coisa errada.
    setState(() {
      _identityFile = picked;
      _identityProblem = inspectSshPrivateKey(picked);
    });
  }

  void _submit() {
    if (!_valid) {
      setState(() => _attempted = true); // revela as mensagens de erro
      return;
    }
    final addresses = _addresses;
    // O `sshTarget`/`port` legados apontam para o endereço do grupo ativo —
    // quem ainda lê esses campos (known_hosts, mensagens) continua coerente.
    final primary = addresses.firstWhere(
      (a) => a.link == _activeLink,
      // Nenhum endereço do grupo ativo? LAN tem preferência: quem está
      // cadastrando um host novo normalmente está na rede local.
      orElse: () => addresses.firstWhere(
        (a) => a.link == RemoteLink.lan,
        orElse: () => addresses.first,
      ),
    );
    final target = '$_userTrimmed@${primary.host}';
    Navigator.of(context).pop(
      RemoteHostDraft(
        name: _nameTrimmed.isEmpty ? target : _nameTrimmed,
        sshTarget: target,
        port: primary.port,
        endpoints: addresses,
        activeLink: primary.link,
        auth: _auth,
        // Só faz sentido guardar a chave na auth por chave; trocar pra senha
        // limpa a escolha em vez de deixá-la pendurada no registro.
        identityFile: _auth == RemoteHostAuth.key ? _identityFile : null,
        // Senha vazia num edit que já tinha senha = manter a guardada (null).
        password: _auth == RemoteHostAuth.password && _password.text.isNotEmpty
            ? _password.text
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tr = context.t.cockpit.remoteHost;
    return AlertDialog(
      title: Text(
        widget.edit ? tr.editHost : tr.addHost,
        style: context.typo.title.copyWith(fontSize: 15, color: colors.text),
      ),
      // Altura limitada + scroll: com o teclado aberto no mobile, o campo
      // focado rola pra dentro da vista (o Scrollable auto-revela), em vez de
      // ficar escondido atrás do teclado.
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 400,
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Usuário + nome lado a lado (o endereço SSH virou lista).
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _user,
                      autofocus: true,
                      // Sem espaços: usuário SSH não os tem.
                      inputFormatters: [_denySpaces],
                      placeholder: Text(tr.userLabel),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _name,
                      placeholder: Text(tr.hostName),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                ],
              ),
              if (_attempted && _userTrimmed.isEmpty)
                _errorText(context, tr.errUser),
              const SizedBox(height: 12),
              _addressSection(context, RemoteLink.lan),
              const SizedBox(height: 10),
              _addressSection(context, RemoteLink.wan),
              if (_attempted && _addresses.isEmpty)
                _errorText(context, tr.errAddress),
              const SizedBox(height: 12),
              // Modo de autenticação.
              Text(
                tr.authLabel,
                style: context.typo.label.copyWith(color: colors.text2),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  _AuthChip(
                    label: tr.authKey,
                    selected: _auth == RemoteHostAuth.key,
                    onTap: () => setState(() => _auth = RemoteHostAuth.key),
                  ),
                  const SizedBox(width: 8),
                  _AuthChip(
                    label: tr.authPassword,
                    selected: _auth == RemoteHostAuth.password,
                    onTap: () =>
                        setState(() => _auth = RemoteHostAuth.password),
                  ),
                ],
              ),
              // Chave privada: obrigatória na auth por chave (desktop). O
              // picker abre direto em ~/.ssh — pasta oculta nas três
              // plataformas, então navegar até ela na mão é ruim.
              if (_identityRequired) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _identityFile ?? tr.identityEmpty,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.typo.mono.copyWith(
                          fontSize: 11,
                          color: _identityFile == null
                              ? colors.text3
                              : colors.text2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlineButton(
                      size: ButtonSize.small,
                      onPressed: _pickIdentity,
                      child: Text(tr.identityChoose),
                    ),
                  ],
                ),
                if (_attempted && _identityMissing)
                  _errorText(context, tr.errIdentity),
                if (_identityProblemText(context) case final problema?)
                  _errorText(context, problema),
              ],
              if (_auth == RemoteHostAuth.password) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _password,
                  obscureText: true,
                  placeholder: Text(
                    widget.hasStoredPassword
                        ? tr.passwordKeep
                        : tr.passwordLabel,
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                ),
                if (_attempted && _passwordMissing)
                  _errorText(context, tr.errPassword),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlineButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t.common.cancel),
        ),
        PrimaryButton(
          // Sempre habilitado: valida no clique e revela as mensagens de erro.
          onPressed: _submit,
          child: Text(
            widget.edit ? context.t.common.save : context.t.common.add,
          ),
        ),
      ],
    );
  }
}

/// Botão-toggle do modo de auth (chave/senha).
class _AuthChip extends StatelessWidget {
  const _AuthChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (selected) {
      return PrimaryButton(
        size: ButtonSize.small,
        onPressed: onTap,
        child: Text(label),
      );
    }
    return OutlineButton(
      size: ButtonSize.small,
      onPressed: onTap,
      child: Text(label),
    );
  }
}
