import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cockpit/app/cockpit/ui/remote/remote_folder_picker.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:cockpit_core/cockpit_core.dart';
// The in-memory peer uses cockpit_remote's wire types; not an app dependency.
// ignore: depend_on_referenced_packages
import 'package:cockpit_protocol/cockpit_protocol.dart';
import 'package:cockpit_remote/cockpit_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

void main() {
  testWidgets('a HOME RPC error stops loading and Retry requests HOME again', (
    tester,
  ) async {
    final remote = _Remote();
    await _showPicker(tester, remote);
    final home = remote.requests.single;
    expect(home.method, 'fs.home');
    remote.send(
      RpcResponse(
        rid: home.rid,
        ok: false,
        code: 'permission',
        detail: 'HOME permission denied',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('HOME permission denied'), findsOneWidget);
    expect(remote.requests, [home]);
    _expectOpenEnabled(tester, false);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    final retry = remote.requests.last;
    expect(retry.method, 'fs.home');
    expect(retry.rid, isNot(home.rid));
    remote.reply(retry, {'home': '/home/test'});
    await tester.pump();
    expect(remote.requests.last.method, 'fs.list');
    expect(remote.requests.last.params, {'path': '/home/test'});
    remote.listReply(remote.requests.last, 'project');
    await tester.pumpAndSettle();
    expect(find.text('project'), findsOneWidget);
    _expectOpenEnabled(tester, true);
  });

  testWidgets('list timeout retries the same path and ignores a late reply', (
    tester,
  ) async {
    final remote = _Remote();
    await _showPicker(tester, remote);
    remote.reply(remote.requests.single, {'home': '/home/test'});
    await tester.pump();
    final firstList = remote.requests.last;
    expect(firstList.method, 'fs.list');
    // 1a volta automática (conexão descartada) também estoura: só então o
    // erro aparece e o Retry manual assume.
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('The request timed out after 15s.'), findsOneWidget);
    _expectOpenEnabled(tester, false);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    final nextList = remote.requests.last;
    expect(nextList.method, 'fs.list');
    expect(nextList.params, firstList.params);
    expect(nextList.rid, isNot(firstList.rid));
    remote.listReply(firstList, 'old-project');
    await tester.pump();
    expect(find.text('old-project'), findsNothing);
    _expectOpenEnabled(tester, false);
    remote.listReply(nextList, 'new-project');
    await tester.pumpAndSettle();
    expect(find.text('new-project'), findsOneWidget);
    expect(find.text('old-project'), findsNothing);
    _expectOpenEnabled(tester, true);
  });

  testWidgets('a timed-out load reconnects once and recovers by itself', (
    tester,
  ) async {
    final remote = _Remote();
    await _showPicker(tester, remote);
    remote.reply(remote.requests.single, {'home': '/home/test'});
    await tester.pump();
    final deadList = remote.requests.last;
    expect(deadList.method, 'fs.list');
    expect(remote.connects, 1);

    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    await tester.pump();

    // Sem tocar em Retry: a conexão foi descartada e uma nova foi aberta.
    expect(remote.connects, 2);
    final retried = remote.requests.last;
    expect(retried.method, 'fs.list');
    expect(retried.params, deadList.params);
    expect(find.text('The request timed out after 15s.'), findsNothing);

    remote.listReply(retried, 'recovered');
    await tester.pumpAndSettle();
    expect(find.text('recovered'), findsOneWidget);
    _expectOpenEnabled(tester, true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second timeout shows the error instead of looping', (
    tester,
  ) async {
    final remote = _Remote();
    await _showPicker(tester, remote);
    remote.reply(remote.requests.single, {'home': '/home/test'});
    await tester.pump();

    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    await tester.pump();
    expect(remote.connects, 2);

    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(remote.connects, 2);
    expect(find.text('The request timed out after 15s.'), findsOneWidget);
    _expectOpenEnabled(tester, false);
  });

  testWidgets('closing and opening a different host ignores previous HOME', (
    tester,
  ) async {
    final old = _Remote();
    final next = _Remote();
    await _showPicker(tester, old, next);
    final oldHome = old.requests.single;
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second host'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    next.reply(next.requests.single, {'home': '/home/second'});
    await tester.pump();
    next.listReply(next.requests.last, 'second-project');
    await tester.pumpAndSettle();
    old.reply(oldHome, {'home': '/home/old'});
    await tester.pumpAndSettle();
    expect(old.requests, [oldHome]);
    expect(find.text('second-project'), findsOneWidget);
    expect(find.text('/home/old'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _showPicker(
  WidgetTester tester,
  _Remote first, [
  _Remote? second,
]) async {
  addTearDown(first.destroy);
  if (second != null) addTearDown(second.destroy);
  await tester.pumpWidget(
    TranslationProvider(
      child: ShadcnApp(
        theme: buildTheme(brightness: Brightness.dark),
        home: Scaffold(
          child: Builder(
            builder: (context) {
              Widget button(String name, _Remote remote) => OutlineButton(
                onPressed: () => showRemoteFolderPicker(
                  context,
                  hostName: name,
                  connect: remote.connect,
                ),
                child: Text(name),
              );
              return Column(
                children: [
                  button('First host', first),
                  if (second != null) button('Second host', second),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('First host'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void _expectOpenEnabled(WidgetTester tester, bool enabled) {
  final button = tester.widget<PrimaryButton>(
    find.ancestor(
      of: find.text('Open here'),
      matching: find.byType(PrimaryButton),
    ),
  );
  expect(button.onPressed != null, enabled);
}

class _Remote implements RemoteDuplex {
  // broadcast: o retry abre uma SEGUNDA conexão sobre o mesmo transporte.
  final _input = StreamController<Uint8List>.broadcast();
  final requests = <RpcRequest>[];
  static const _codec = RemoteMessageCodec();
  Future<FileService>? _service;
  int connects = 0;

  /// Espelha o connector de produção: guarda a conexão e a descarta quando o
  /// serviço avisa que ela está meio-morta (`onStale`).
  Future<FileService> connect() {
    connects++;
    return _service ??= RemoteConnection.connectOn(this).then(
      (connection) => RemoteFileService(connection, onStale: _invalidate),
    );
  }

  void _invalidate() => _service = null;

  @override
  Future<void> get done => _input.done;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  void add(List<int> bytes) {
    final message = _codec.decodeLine(utf8.decode(bytes));
    if (message is Hello) {
      send(const HelloAck(version: protocolVersion, server: 'test'));
    } else {
      requests.add(message as RpcRequest);
    }
  }

  void reply(RpcRequest request, Map<String, Object?> data) =>
      send(RpcResponse(rid: request.rid, ok: true, data: data));

  void listReply(RpcRequest request, String name) => reply(request, {
    'entries': [FileEntry(name: name, isDirectory: true).toJson()],
  });

  void send(RemoteMessage message) =>
      _input.add(Uint8List.fromList(utf8.encode(_codec.encode(message))));

  @override
  void destroy() => unawaited(_input.close());
}
