import 'dart:convert';
import 'dart:io';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/settings/settings_page.dart';
import 'package:app/ui/settings/viewmodels/settings_viewmodel.dart';
// Use the same framework Material widgets as SettingsPage (no new dependency).
// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

int finderCount(WidgetTester tester, Finder f) => f.evaluate().length;

void main() {
  testWidgets('Display name can be saved, canceled, and reset', (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const store = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = Preferences(store);
    final pairings = PairingStorage(store);
    final conn = ConnectionManager(
      factory: (_, _) async => throw StateError('Should not connect'),
      storage: pairings,
    );
    const peer = PeerRecord(
      remoteEpk: 'paired-pi',
      sessionName: 'Terminal',
      relayUrl: 'ws://localhost',
      pairedAt: '2026-01-01T00:00:00Z',
      nickname: 'Unrelated pairing alias',
    );
    await pairings.savePeer(peer);
    var pairingMutations = 0;
    pairings.attachPeerMutationHook(() => pairingMutations++);
    final vm = SettingsViewModel(pairings, prefs, conn);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
      pairings.dispose();
      prefs.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: vm),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final setting = find.widgetWithText(ListTile, 'Name on messages');
    final dialog = find.byType(AlertDialog);
    final input = find.descendant(
      of: dialog,
      matching: find.byType(TextFormField),
    );
    Future<void> openEditor() async {
      await tester.ensureVisible(setting);
      await tester.pumpAndSettle();
      await tester.tap(setting);
      await tester.pumpAndSettle();
    }

    Future<void> press(String action) async {
      await tester.tap(
        find.descendant(of: dialog, matching: find.text(action)),
      );
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    }

    final relayHeading = tester.getRect(find.text('RELAY'));
    final firstRelayField = tester.getRect(find.byType(TextField).first);
    expect(relayHeading.top - tester.getRect(find.byType(AppBar)).bottom, 6.5);
    expect(firstRelayField.top - relayHeading.bottom, 2.5);

    expect(setting, findsOneWidget);
    await openEditor();
    expect(
      find.text('Only changes the name on messages sent from this app.'),
      findsWidgets,
    );
    await tester.enterText(input, '  荣耀手机  ');
    await press('Save');
    expect(
      find.descendant(of: setting, matching: find.text('荣耀手机')),
      findsOneWidget,
    );

    await openEditor();
    expect(
      find.descendant(of: input, matching: find.text('荣耀手机')),
      findsOneWidget,
    );
    await tester.enterText(input, 'should not be saved');
    await press('Cancel');
    final reloaded = Preferences(store);
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.chatDeviceLabel, '荣耀手机');
    expect(prefs.chatDeviceLabel, '荣耀手机');

    await openEditor();
    await tester.enterText(input, 'also not saved on reset');
    await press('Use device name');
    await reloaded.load();
    expect(reloaded.chatDeviceLabel, isNull);
    expect(prefs.chatDeviceLabel, isNull);
    expect(find.text('Device name (default)'), findsOneWidget);
    expect(pairingMutations, 0);
    expect((await pairings.loadPeer(peer.remoteEpk))?.nickname, peer.nickname);
  });

  testWidgets('Relay actions fit compact widths and wrap when needed', (
    tester,
  ) async {
    // The test runner's Ahem font makes every Latin glyph a full em, unlike
    // Android's fallback for Courier. Use the SDK's Roboto for relay labels.
    await tester.runAsync(() async {
      final root = Platform.environment['FLUTTER_ROOT']!;
      final font = File(
        '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      ).readAsBytesSync();
      final loader = FontLoader(kMonoFamily);
      loader.addFont(Future.value(font.buffer.asByteData()));
      await loader.load();
    });
    await tester.binding.setSurfaceSize(const Size(800, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const store = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = Preferences(store);
    final pairings = PairingStorage(store);
    final conn = ConnectionManager(
      factory: (_, _) async => throw StateError('Should not connect'),
      storage: pairings,
    );
    const customLan = 'http://192.168.31.11:3001';
    const presetLan = 'http://192.168.31.11:3000';
    const entries = {
      customLan: 'LAN',
      'https://backup-z.example.test': 'Backup Z',
      'http://[2001:db8::11]:3000': 'NETV6',
      'http://relay.clawedu.xin:3000': 'NET',
      'https://relay.clawedu.xin:8443': 'NETS',
      'https://backup-a.example.test': 'Backup A',
      presetLan: 'LAN',
    };
    const retired = 'https://RELAY-RP1.JACOBMOURA.WORK.:8443';
    await store.write(key: 'prefs.relay_url', value: retired);
    await store.write(
      key: 'prefs.relay_history',
      value: jsonEncode([
        for (final entry in entries.entries)
          {'u': entry.key, 'l': entry.value == 'NETS' ? 'NET-HTTPS' : entry.value},
        {'u': retired, 'l': '官方'},
      ]),
    );
    await prefs.load();
    final storedBefore = await store.readAll();
    final vm = SettingsViewModel(pairings, prefs, conn);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
      pairings.dispose();
      prefs.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: vm),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder relayAction(String label) =>
        find.descendant(of: find.byType(Wrap), matching: find.text(label));

    void expectRelayLayout(List<String> chips, {required bool wraps}) {
      final first = tester.getCenter(relayAction('保存'));
      var previous = first;
      for (final label in ['默认', ...chips]) {
        final current = tester.getCenter(relayAction(label));
        if (!wraps) {
          expect(
            current.dy,
            closeTo(first.dy, 1),
            reason: '$label on first row',
          );
        }
        if ((current.dy - previous.dy).abs() < 1) {
          expect(current.dx, greaterThan(previous.dx), reason: '$label order');
        } else {
          expect(current.dy, greaterThan(previous.dy), reason: '$label order');
        }
        previous = current;
      }
      if (wraps) expect(previous.dy, greaterThan(first.dy + 1));
    }

    const primaryChips = ['LAN', 'NET', 'NETV6'];
    const extraChips = ['Backup Z', 'Backup A'];
    expect(vm.relayUrlOverride, kDefaultRelayUrl);
    expect(vm.effectiveRelayUrl, vm.relayUrlOverride);
    expect(find.text(retired), findsNothing);
    expect(find.text('官方'), findsNothing);
    expect(find.text('NET-HTTPS'), findsNothing);
    const chips = [...primaryChips, ...extraChips];
    expect(relayAction('LAN'), findsOneWidget);
    expectRelayLayout(chips, wraps: false);

    for (final width in [375.0, 360.0]) {
      await tester.binding.setSurfaceSize(Size(width, 720));
      await tester.pumpAndSettle();
      expectRelayLayout(primaryChips, wraps: false);
      expectRelayLayout(chips, wraps: true);
    }

    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.binding.setSurfaceSize(const Size(375, 720));
    await tester.pumpAndSettle();
    expect(
      MediaQuery.textScalerOf(tester.element(relayAction('NET'))).scale(12),
      24,
    );
    expectRelayLayout(primaryChips, wraps: true);
    expectRelayLayout(chips, wraps: true);
    expect(tester.takeException(), isNull);

    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.binding.setSurfaceSize(const Size(280, 720));
    await tester.pumpAndSettle();
    expectRelayLayout(primaryChips, wraps: true);
    expectRelayLayout(chips, wraps: true);
    expect(tester.takeException(), isNull);
    // Opening the page seeds the missing presets after the saved history.
    expect(prefs.relayHistory.map((entry) => entry.url), [
      ...entries.keys,
      kTunnelRelayUrl,
      kNetV6RelayUrl,
    ]);
    expect(prefs.relayHistory.map((entry) => entry.label), [
      ...entries.values.map((l) => l == 'NETS' ? 'NET' : l),
      'TUNNEL',
      'NETV6',
    ]);
    Map<dynamic, dynamic> stripHistory(Map<dynamic, dynamic> m) => Map.of(m)
      ..remove('prefs.relay_history');
    expect(stripHistory(await store.readAll()), stripHistory(storedBefore));

    // Removing the visible chip must remove the preset URL, not the earlier
    // custom URL. The custom LAN then becomes the visible shortcut.
    await tester.longPress(relayAction('LAN'));
    await tester.pumpAndSettle();
    expect(
      prefs.relayHistory.map((entry) => entry.url),
      [
        ...entries.keys.where((url) => url != presetLan),
        kTunnelRelayUrl,
        kNetV6RelayUrl,
      ],
    );
    expect(relayAction('LAN'), findsOneWidget);
    expectRelayLayout(chips, wraps: true);

    // A differently labeled preset must stay in its own group, not take over
    // the custom LAN shortcut or be synthesized as LAN once that is removed.
    await prefs.addRelayHistory(presetLan, label: 'Renamed preset');
    await tester.pumpAndSettle();
    expect(relayAction('LAN'), findsOneWidget);
    await tester.longPress(relayAction('LAN'));
    await tester.pumpAndSettle();
    expect(relayAction('LAN'), findsNothing);
    expect(prefs.relayHistory.map((entry) => entry.url), [
      ...entries.keys.where((url) => url != customLan && url != presetLan),
      kTunnelRelayUrl,
      kNetV6RelayUrl,
      presetLan,
    ]);
    expectRelayLayout([
      'NET',
      'NETV6',
      ...extraChips,
      'TUNNEL',
      'Renamed preset',
    ], wraps: true);
  });

  testWidgets('Plan/119 — display rows open sheets; conversation section splits display', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const store = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = Preferences(store);
    final pairings = PairingStorage(store);
    final conn = ConnectionManager(
      factory: (_, _) async => throw StateError('Should not connect'),
      storage: pairings,
    );
    final vm = SettingsViewModel(pairings, prefs, conn);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
      pairings.dispose();
      prefs.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: vm),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // B — relay above display at rest; conversation section exists further
    // down and pairings stays last.
    expect(
      tester.getRect(find.text('RELAY')).top,
      lessThan(tester.getRect(find.text('DISPLAY')).top),
    );
    final themeRow = find.widgetWithText(ListTile, 'Theme');
    expect(themeRow, findsOneWidget);
    expect(
      find.descendant(of: themeRow, matching: find.text('System')),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('CONVERSATION'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final clearRow = find.widgetWithText(
      ListTile,
      'Task clear undo duration',
    );
    await tester.ensureVisible(clearRow);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: clearRow, matching: find.text('5s')),
      findsOneWidget,
    );
    await tester.tap(clearRow);
    await tester.pumpAndSettle();
    final options = find.byType(RadioListTile<int>);
    expect(
      tester
          .widgetList<RadioListTile<int>>(options)
          .map((tile) => tile.value),
      [0, 1, 3, 5, 10],
    );
    await tester.tap(find.widgetWithText(RadioListTile<int>, '10s'));
    await tester.pumpAndSettle();
    expect(prefs.taskClearUndoSeconds, 10);
    expect(prefs.sendUndoSeconds, 3);
    expect(
      find.descendant(of: clearRow, matching: find.text('10s')),
      findsOneWidget,
    );

    final conversationTop = tester.getRect(find.text('CONVERSATION')).top;
    expect(
      conversationTop,
      lessThan(tester.getRect(find.text('Hide tool calls in chat')).top),
    );
    await tester.scrollUntilVisible(
      find.text('PAIRINGS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('PAIRINGS'), findsOneWidget);

    // C — theme row opens the option sheet; picking Dark applies at once.
    // The security section (item 10) lengthened the page, so the lazy list
    // recycled the Theme row after the PAIRINGS scroll — scroll back up
    // until it is built again.
    var themeRowRefound = find.widgetWithText(ListTile, 'Theme');
    for (var i = 0; i < 6 && finderCount(tester, themeRowRefound) == 0; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 900));
      await tester.pumpAndSettle();
    }
    themeRowRefound = find.widgetWithText(ListTile, 'Theme');
    expect(themeRowRefound, findsOneWidget);
    await tester.ensureVisible(themeRowRefound);
    await tester.pumpAndSettle();
    await tester.tap(themeRowRefound);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();
    expect(prefs.themeMode, ThemeMode.dark);
    expect(
      find.descendant(of: themeRowRefound, matching: find.text('Dark')),
      findsOneWidget,
    );

    final sizeRow = find.widgetWithText(ListTile, 'Text size');
    expect(sizeRow, findsOneWidget);
    await tester.ensureVisible(sizeRow);
    await tester.pumpAndSettle();
    await tester.tap(sizeRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Large').last);
    await tester.pumpAndSettle();
    expect(prefs.fontScale, AppFontScale.large);

    final languageRow = find.widgetWithText(ListTile, 'Language');
    expect(languageRow, findsOneWidget);
    await tester.ensureVisible(languageRow);
    await tester.pumpAndSettle();
    await tester.tap(languageRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(prefs.localeOverride, 'en');
  });

  testWidgets('Plan/120 — section headers collapse and persist', (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const store = FlutterSecureStorage();
    const otherRelay = kTunnelRelayUrl;
    const defaultRelay = kDefaultRelayUrl;
    FlutterSecureStorage.setMockInitialValues({
      'prefs.relay_url': otherRelay,
      'prefs.auto_relay_fallback': 'false',
    });
    final prefs = Preferences(store);
    await prefs.load();
    final pairings = PairingStorage(store);
    final conn = ConnectionManager(
      factory: (_, _) async => throw StateError('Should not connect'),
      storage: pairings,
    );
    final vm = SettingsViewModel(pairings, prefs, conn);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
      pairings.dispose();
      prefs.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: vm),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final relayBody = find.widgetWithText(TextButton, 'Default');
    expect(relayBody, findsOneWidget);

    await tester.tap(find.text('RELAY'));
    await tester.pumpAndSettle();
    expect(relayBody, findsNothing);
    expect(find.text('RELAY'), findsOneWidget);
    expect(prefs.isSectionCollapsed('relay'), isTrue);

    final reloaded = Preferences(store);
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.isSectionCollapsed('relay'), isTrue);

    await tester.tap(find.text('RELAY'));
    await tester.pumpAndSettle();
    expect(relayBody, findsOneWidget);
    await reloaded.load();
    expect(reloaded.isSectionCollapsed('relay'), isFalse);

    expect(vm.effectiveRelayUrl, otherRelay);
    await tester.tap(relayBody);
    await tester.pumpAndSettle();
    expect(vm.effectiveRelayUrl, defaultRelay);
    expect(await store.read(key: 'prefs.relay_url'), defaultRelay);
  });

  testWidgets('Plan/126 — duplicate TUNNEL labels paint a single chip', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const store = FlutterSecureStorage();
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = Preferences(store);
    final pairings = PairingStorage(store);
    final conn = ConnectionManager(
      factory: (_, _) async => throw StateError('Should not connect'),
      storage: pairings,
    );
    final vm = SettingsViewModel(pairings, prefs, conn);
    addTearDown(() {
      vm.dispose();
      conn.dispose();
      prefs.dispose();
    });

    const staleTunnel = 'https://tunnel-old.example.test';
    const legacyTunnel = 'https://tunnel-legacy.example.test';
    await prefs.load();
    await vm.addRelayHistory(staleTunnel, label: 'TUNNEL');
    await vm.addRelayHistory(kTunnelRelayUrl, label: 'TUNNEL');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider.value(value: vm),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder relayAction(String label) => find.descendant(
      of: find.byType(Wrap),
      matching: find.text(label),
    );

    expect(relayAction('TUNNEL'), findsOneWidget);

    // A duplicate that lands while the page is live must not paint again.
    await vm.addRelayHistory(legacyTunnel, label: 'TUNNEL');
    await tester.pumpAndSettle();
    expect(relayAction('TUNNEL'), findsOneWidget);

    // The chip stands for the canonical preset URL: long pressing it drops
    // that URL, and the stale duplicates stay in history as fallback.
    await tester.longPress(relayAction('TUNNEL'));
    await tester.pumpAndSettle();
    final urls = prefs.relayHistory.map((entry) => entry.url).toList();
    expect(urls, isNot(contains(kTunnelRelayUrl)));
    expect(urls, contains(staleTunnel));
    expect(urls, contains(legacyTunnel));
    expect(relayAction('TUNNEL'), findsOneWidget);
  });
}
