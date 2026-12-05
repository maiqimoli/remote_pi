import 'dart:io';

import 'package:cockpit/app/cockpit/domain/entities/remote_host.dart';
import 'package:cockpit/app/cockpit/ui/remote/add_remote_host_dialog.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// O cadastro de host passou a ter dois grupos de endereço (LAN e remoto) em
/// vez de um par host/porta. Estes testes travam o contrato do formulário:
/// o que o usuário digita tem que sair como `endpoints`, na ordem certa.
///
/// Os rótulos vêm em inglês (base locale do slang).
void main() {
  // Auth por chave exige um arquivo escolhido no desktop; o teste só precisa
  // que o caminho exista.
  late String keyFile;
  setUpAll(() {
    final dir = Directory.systemTemp.createTempSync('host-dialog-test');
    keyFile = '${dir.path}/id_ed25519';
    File(keyFile).writeAsStringSync('PRIVATE');
  });

  testWidgets('host novo: LAN e remoto saem como endpoints na ordem', (
    tester,
  ) async {
    final draft = await _open(tester, initialIdentityFile: keyFile);

    // Campos: usuário, nome. Endereços nascem vazios (botão "Add address").
    await tester.enterText(_fieldAt(0), 'moli');
    await tester.enterText(_fieldAt(1), 'KaLi');
    await tester.pump();

    await tester.tap(find.text('Add address').first); // LAN
    await tester.pumpAndSettle();
    await tester.enterText(_fieldAt(2), '192.168.31.40');
    await tester.enterText(_fieldAt(3), '3022');
    await tester.pump();

    await tester.tap(find.text('Add address').last); // remoto
    await tester.pumpAndSettle();
    await tester.enterText(_fieldAt(4), 'kali.clawedu.xin');
    await tester.pump();

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    final d = draft();
    expect(d, isNotNull);
    expect(d!.name, 'KaLi');
    expect(d.sshTarget, 'moli@192.168.31.40');
    expect(d.port, 3022);
    expect(d.endpoints.map((e) => '${e.link.name}:${e.host}:${e.port}'), [
      'lan:192.168.31.40:3022',
      'wan:kali.clawedu.xin:3022',
    ]);
    // Sem grupo ativo escolhido no formulário, LAN tem preferência.
    expect(d.activeLink, RemoteLink.lan);
  });

  testWidgets('editar: grupos salvos voltam preenchidos e dá para remover', (
    tester,
  ) async {
    final draft = await _open(
      tester,
      initialName: 'KaLi',
      initialSshTarget: 'moli@192.168.31.40',
      initialPort: 3022,
      initialEndpoints: const [
        RemoteAddress(link: RemoteLink.lan, host: '192.168.31.40', port: 3022),
        RemoteAddress(link: RemoteLink.wan, host: 'kali.clawedu.xin', port: 3022),
        RemoteAddress(link: RemoteLink.wan, host: '2408:8215::23f', port: 3022),
      ],
      initialActiveLink: RemoteLink.wan,
      initialIdentityFile: keyFile,
      edit: true,
    );

    // user, nome, LAN host/porta, remoto host/porta, remoto host/porta.
    String textAt(int i) => tester.widget<TextField>(_fieldAt(i)).controller!.text;
    expect(textAt(2), '192.168.31.40');
    expect(textAt(4), 'kali.clawedu.xin');
    expect(textAt(6), '2408:8215::23f');

    // O segundo endereço remoto sai pelo ×.
    await tester.tap(find.text('×').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final d = draft();
    expect(d, isNotNull);
    expect(d!.endpoints.map((e) => e.host), [
      '192.168.31.40',
      'kali.clawedu.xin',
    ]);
    // Grupo ativo continua o que estava salvo.
    expect(d.activeLink, RemoteLink.wan);
    expect(d.sshTarget, 'moli@kali.clawedu.xin');
  });

  testWidgets('sem endereço nenhum não dá para salvar', (tester) async {
    await _open(tester, initialIdentityFile: keyFile);
    await tester.enterText(_fieldAt(0), 'moli');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Fill in at least one address.'), findsOneWidget);
  });
}

/// Abre o diálogo e devolve o rascunho que ele entregou (null = cancelado).
Future<RemoteHostDraft? Function()> _open(
  WidgetTester tester, {
  String? initialName,
  String? initialSshTarget,
  int initialPort = 22,
  List<RemoteAddress> initialEndpoints = const [],
  RemoteLink initialActiveLink = RemoteLink.lan,
  String? initialIdentityFile,
  bool edit = false,
}) async {
  RemoteHostDraft? result;
  await tester.pumpWidget(
    TranslationProvider(
      child: ShadcnApp(
        theme: buildTheme(brightness: Brightness.dark),
        home: Scaffold(
          child: Builder(
            builder: (context) => OutlineButton(
              onPressed: () async {
                result = await showAddRemoteHostDialog(
                  context,
                  initialName: initialName,
                  initialSshTarget: initialSshTarget,
                  initialPort: initialPort,
                  initialEndpoints: initialEndpoints,
                  initialActiveLink: initialActiveLink,
                  initialIdentityFile: initialIdentityFile,
                  edit: edit,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return () => result;
}

/// n-ésimo TextField visível, na ordem da árvore (usuário, nome, endereços…).
Finder _fieldAt(int index) => find.byType(TextField).at(index);
