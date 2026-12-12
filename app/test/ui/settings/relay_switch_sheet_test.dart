import 'dart:convert';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/settings/settings_sheet.dart';
// Use the same framework widgets as the picker, without a new dependency.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _lan = 'http://192.168.31.11:3000';
const _spare = 'http://192.168.31.11:3001';
const _otherLan = 'http://192.168.31.11:3002';
const _net = 'http://relay.clawedu.xin:3000';
// A user-typed v6 literal labeled NETV6 (not the canonical preset).
const _netV6 = 'http://[2001:db8::11]:3000';
const _nets = 'https://RELAY.CLAWEDU.XIN.:8443/';
const _official = 'https://relay-rp1.jacobmoura.work';
const _z = 'https://z.example.test';
const _a = 'https://a.example.test';

class _RecordingConnection extends ConnectionManager {
  _RecordingConnection(PairingStorage storage)
    : super(
        factory: (_, _) async =>
            throw StateError('No real connection in tests'),
        storage: storage,
      );

  int disconnects = 0;
  int boots = 0;

  @override
  Future<void> disconnect() async => disconnects++;

  @override
  Future<void> boot({String? preferredEpk}) async => boots++;
}

/// Supplies edge-case snapshots that normal seed initialization fills in.
class _SnapshotSwitcher implements RelaySwitcher {
  _SnapshotSwitcher(this.entries, this.currentUrl);

  @override
  final List<RelayEntry> entries;

  @override
  final String currentUrl;

  @override
  Future<void> ensureSeeds() async {}

  @override
  Future<void> switchTo(String url) async => fail('Must not switch to $url');
}

Finder _tile(String title) => find.widgetWithText(ListTile, title);
Finder _checkedIn(String title) => find.descendant(
  of: _tile(title),
  matching: find.byIcon(Icons.check_circle),
);

Iterable<String?> _titles(WidgetTester tester) => tester
    .widgetList<ListTile>(find.byType(ListTile))
    .map((tile) => (tile.title as Text).data);

Future<void> _mount(WidgetTester tester, RelaySwitcher switcher) async {
  await tester.binding.setSurfaceSize(const Size(375, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRelaySwitchSheet(context, switcher),
            child: const Text('Open picker'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('Open picker'));
  await tester.pumpAndSettle();
  expect(find.text('Switch relay'), findsOneWidget);
}

Future<void> _choose(WidgetTester tester, String title) async {
  await tester.ensureVisible(_tile(title));
  await tester.pumpAndSettle();
  expect(_tile(title).hitTestable(), findsOneWidget);
  await tester.tap(_tile(title));
  await tester.pumpAndSettle();
  expect(find.text('Switch relay'), findsNothing);
}

void main() {
  testWidgets('fresh picker checks NET, without connecting or saving a choice', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    const store = FlutterSecureStorage();
    final prefs = Preferences(store);
    final storage = PairingStorage(store);
    final conn = _RecordingConnection(storage);
    addTearDown(prefs.dispose);
    addTearDown(storage.dispose);
    addTearDown(conn.dispose);
    await _mount(tester, RelaySwitcher(conn, prefs));
    await _open(tester);
    expect(_titles(tester), ['LAN', 'NET', 'NETV6', 'TUNNEL', 'TEST']);
    expect(_checkedIn('NET'), findsOneWidget);
    expect(_checkedIn('NETS'), findsNothing);
    expect(find.text('https://relay.clawedu.xin:8443'), findsOneWidget);
    expect(prefs.relayUrl, isNull);
    expect(conn.boots, 0);
  });

  testWidgets(
    'Plan 105: preset LAN leads but a spare is checked and selectable',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      const store = FlutterSecureStorage();
      final prefs = Preferences(store);
      final storage = PairingStorage(store);
      final conn = _RecordingConnection(storage);
      addTearDown(prefs.dispose);
      addTearDown(storage.dispose);
      addTearDown(conn.dispose);
      await prefs.setAutoRelayFallback(false);
      await prefs.setRelayUrl(_spare);
      const history = {
        _z: 'Zed',
        _spare: 'LAN',
        _netV6: 'NETV6',
        _lan: 'LAN',
        _a: 'Alpha',
        _net: 'NET',
        _nets: 'NETS',
        _otherLan: 'LAN',
      };
      await store.write(
        key: 'prefs.relay_history',
        value: jsonEncode([
          for (final entry in history.entries)
            {'u': entry.key, 'l': entry.value == 'NETS' ? 'NET-HTTPS' : entry.value},
          {'u': _official, 'l': 'Official'},
        ]),
      );
      await prefs.load();
      final stored = await store.readAll();
      await _mount(tester, RelaySwitcher(conn, prefs));
      await _open(tester);
      // New preset set: NETS merged into NET, TUNNEL and TEST seeded after.
      expect(_titles(tester), [
        'LAN',
        'NET',
        'NETV6',
        'Zed',
        _spare,
        'Alpha',
        _otherLan,
        'TUNNEL',
        'TEST',
      ]);
      expect(find.text('NETv6'), findsNothing);
      expect(find.text('NET-HTTPS'), findsNothing);
      expect(find.text('Official'), findsNothing);
      expect(find.text(_official), findsNothing);
      expect(find.text(_nets), findsOneWidget);
      expect(find.text(_spare), findsOneWidget);
      expect(tester.widget<ListTile>(_tile(_spare)).subtitle, isNull);
      expect(tester.widget<ListTile>(_tile('LAN')).subtitle, isA<Text>());
      expect(find.text(_lan), findsOneWidget);
      expect(find.text(_z), findsOneWidget);
      expect(_checkedIn(_spare), findsOneWidget);
      expect(_checkedIn('LAN'), findsNothing);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(prefs.relayUrl, _spare);
      expect(conn.boots, 0);

      // Opening and dismissing leave the active URL and connection alone.
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Switch relay'), findsNothing);
      expect(find.text('Relay updated'), findsNothing);
      expect(await store.readAll(), stored);
      expect(conn.disconnects, 0);
      expect(conn.boots, 0);

      await _open(tester);
      await _choose(tester, _spare);
      expect(prefs.relayUrl, _spare);
      expect(find.text('Relay updated'), findsNothing);
      expect(conn.disconnects, 0);
      expect(conn.boots, 0);

      await _open(tester);
      await _choose(tester, 'LAN');
      expect(prefs.relayUrl, _lan);
      expect(conn.disconnects, 1);
      expect(conn.boots, 1);
      await _open(tester);
      expect(_checkedIn('LAN'), findsOneWidget);
      expect(_checkedIn(_spare), findsNothing);
      await _choose(tester, _spare);
      expect(prefs.relayUrl, _spare);
      expect(conn.disconnects, 2);
      expect(conn.boots, 2);
      expect(await store.readAll(), stored);
      // Missing presets seeded: TUNNEL first, then the refreshed NETV6 URL
      // (old-prefix entry stays as custom history).
      expect(prefs.relayHistory.map((entry) => entry.url), [
        ...history.keys,
        kTunnelRelayUrl,
        kTestRelayUrl,
        kNetV6RelayUrl,
      ]);
      // _nets ('NET-HTTPS' as stored) normalizes to 'NET' in place; seeded
      // presets append TUNNEL, TEST, then the refreshed NETV6.
      expect(prefs.relayHistory.map((entry) => entry.label), [
        ...history.values.map((l) => l == 'NETS' ? 'NET' : l),
        'TUNNEL',
        'TEST',
        'NETV6',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Plan 105: absent LAN is skipped', (tester) async {
    final switcher = _SnapshotSwitcher(const [
      RelayEntry(url: _z, label: 'Zed'),
      RelayEntry(url: _netV6, label: 'NETv6'),
      RelayEntry(url: _a, label: 'Alpha'),
      RelayEntry(url: _net, label: 'NET'),
    ], _netV6);
    await _mount(tester, switcher);
    await _open(tester);
    expect(_titles(tester), ['NET', 'NETV6', 'Zed', 'Alpha']);
    expect(_checkedIn('NETV6'), findsOneWidget);
  });

  testWidgets(
    'Plan 105: first named custom LAN wins and duplicate URL is omitted',
    (tester) async {
      final switcher = _SnapshotSwitcher(const [
        RelayEntry(url: _z, label: 'Zed'),
        RelayEntry(url: _spare, label: 'LAN'),
        RelayEntry(url: _net, label: 'NET'),
        RelayEntry(url: _lan, label: 'Lab alias'),
        RelayEntry(url: _otherLan, label: 'LAN'),
        RelayEntry(url: _otherLan, label: 'LAN'),
        RelayEntry(url: _a, label: 'Alpha'),
      ], _otherLan);
      await _mount(tester, switcher);
      await _open(tester);
      expect(_titles(tester), [
        'LAN',
        'NET',
        'Zed',
        'Lab alias',
        _otherLan,
        'Alpha',
      ]);
      expect(
        find.descendant(of: _tile('LAN'), matching: find.text(_spare)),
        findsOneWidget,
      );
      expect(find.text(_lan), findsOneWidget);
      expect(find.text(_otherLan), findsOneWidget);
      expect(_checkedIn('LAN'), findsNothing);
      expect(_checkedIn(_otherLan), findsOneWidget);
    },
  );
}
