import 'package:app/data/preferences/preferences.dart';
import 'package:app/ui/core/themes/app_font_scale.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSecureStorage implements FlutterSecureStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _store.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  group('Preferences', () {
    test('defaults to hideToolCalls=false before load()', () {
      final p = Preferences(_FakeSecureStorage());
      expect(p.hideToolCalls, isFalse);
    });

    test('load() hydrates from storage', () async {
      final store = _FakeSecureStorage();
      await store.write(key: 'prefs.hide_tool_calls', value: 'true');
      final p = Preferences(store);
      await p.load();
      expect(p.hideToolCalls, isTrue);
    });

    test('setHideToolCalls writes to storage and notifies', () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      var notifs = 0;
      p.addListener(() => notifs++);

      await p.setHideToolCalls(true);
      expect(p.hideToolCalls, isTrue);
      expect(await store.read(key: 'prefs.hide_tool_calls'), 'true');
      expect(notifs, 1);

      // No-op if value unchanged.
      await p.setHideToolCalls(true);
      expect(notifs, 1);

      await p.setHideToolCalls(false);
      expect(p.hideToolCalls, isFalse);
      expect(notifs, 2);
    });

    test('relayUrl defaults to null and round-trips via setRelayUrl',
        () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      expect(p.relayUrl, isNull);

      await p.setRelayUrl('wss://custom.example.com');
      expect(p.relayUrl, 'wss://custom.example.com');
      expect(await store.read(key: 'prefs.relay_url'),
          'wss://custom.example.com');

      // Reload from cold start → value survives.
      final p2 = Preferences(store);
      await p2.load();
      expect(p2.relayUrl, 'wss://custom.example.com');

      // Clearing sends null and removes the key.
      await p.setRelayUrl(null);
      expect(p.relayUrl, isNull);
      expect(await store.read(key: 'prefs.relay_url'), isNull);

      // Empty string also clears.
      await p.setRelayUrl('wss://x');
      await p.setRelayUrl('');
      expect(p.relayUrl, isNull);
    });

    test(
      'onboardingCompleted defaults to false and round-trips via '
      'setOnboardingCompleted',
      () async {
        final store = _FakeSecureStorage();
        final p = Preferences(store);
        expect(p.onboardingCompleted, isFalse);

        await p.setOnboardingCompleted(true);
        expect(p.onboardingCompleted, isTrue);
        expect(
          await store.read(key: 'prefs.onboarding_completed'),
          'true',
        );

        final p2 = Preferences(store);
        await p2.load();
        expect(p2.onboardingCompleted, isTrue);
      },
    );

    test('selectedRoom round-trips epk + roomId composite (plan 17)',
        () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      await p.setSelectedRoom(epk: 'abc123', roomId: 'room-xyz');
      expect(p.selectedPeerEpk, 'abc123');
      expect(p.selectedRoomId, 'room-xyz');
      expect(p.selectedRoomRaw, 'abc123:room-xyz');

      // Reload from cold → preserved
      final p2 = Preferences(store);
      await p2.load();
      expect(p2.selectedPeerEpk, 'abc123');
      expect(p2.selectedRoomId, 'room-xyz');
    });

    test(
      'backward-compat: legacy value (no `:room` suffix) returns epk '
      'and null roomId so caller defaults to "main"',
      () async {
        final store = _FakeSecureStorage();
        // Pre-populate with legacy format (just the epk, no suffix).
        await store.write(
          key: 'prefs.selected_peer_epk',
          value: 'legacy_epk',
        );
        final p = Preferences(store);
        await p.load();
        expect(p.selectedPeerEpk, 'legacy_epk');
        expect(p.selectedRoomId, isNull);
      },
    );

    // Issue #114 — in-app text size.
    test('fontScale defaults to standard and round-trips through storage', () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      await p.load();
      expect(p.fontScale, AppFontScale.standard);

      await p.setFontScale(AppFontScale.large);
      expect(p.fontScale, AppFontScale.large);

      final reloaded = Preferences(store);
      await reloaded.load();
      expect(reloaded.fontScale, AppFontScale.large);
    });

    test('an unknown persisted font scale falls back to standard', () async {
      final store = _FakeSecureStorage();
      // A stale/corrupt value must never leave the app at an unreadable size.
      await store.write(key: 'prefs.font_scale', value: 'gigantic');
      final p = Preferences(store);
      await p.load();
      expect(p.fontScale, AppFontScale.standard);
    });

    test('setFontScale notifies listeners only on a real change', () async {
      final p = Preferences(_FakeSecureStorage());
      var calls = 0;
      p.addListener(() => calls++);

      await p.setFontScale(AppFontScale.small);
      expect(calls, 1);
      await p.setFontScale(AppFontScale.small);
      expect(calls, 1);
    });

    test(
      'task clear undo has a separate 5s default and persists all options',
      () async {
        final store = _FakeSecureStorage();
        final p = Preferences(store);
        expect(p.taskClearUndoSeconds, 5);
        await p.load();
        expect(p.taskClearUndoSeconds, 5);
        await p.setSendUndoSeconds(10);
        for (final seconds in const [0, 1, 3, 5, 10]) {
          await p.setTaskClearUndoSeconds(seconds);
          final reloaded = Preferences(store);
          await reloaded.load();
          expect(reloaded.taskClearUndoSeconds, seconds);
          expect(reloaded.sendUndoSeconds, 10);
        }
        await p.setTaskClearUndoSeconds(2);
        expect(p.taskClearUndoSeconds, 5);
        await store.write(
          key: 'prefs.task_clear_undo_seconds',
          value: 'invalid',
        );
        await p.load();
        expect(p.taskClearUndoSeconds, 5);
      },
    );

    test('sendUndoSeconds defaults to 3', () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      expect(p.sendUndoSeconds, 3);
      await p.load();
      expect(p.sendUndoSeconds, 3);
    });

    test('sendUndoSeconds round-trips 0/5/10 through storage', () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      await p.load();
      for (final seconds in const [0, 5, 10]) {
        await p.setSendUndoSeconds(seconds);
        expect(p.sendUndoSeconds, seconds);
        expect(
          await store.read(key: 'prefs.send_undo_seconds'),
          seconds.toString(),
        );
        final reloaded = Preferences(store);
        await reloaded.load();
        expect(reloaded.sendUndoSeconds, seconds);
      }
    });

    test('invalid sendUndoSeconds falls back to the 3s default', () async {
      final store = _FakeSecureStorage();
      // A stale/corrupt persisted value must never break the composer.
      await store.write(key: 'prefs.send_undo_seconds', value: '7');
      final p = Preferences(store);
      await p.load();
      expect(p.sendUndoSeconds, 3);

      await p.setSendUndoSeconds(2);
      expect(p.sendUndoSeconds, 3);
      expect(await store.read(key: 'prefs.send_undo_seconds'), '3');
    });

    test('chat device label trims, persists, and clears', () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      var notifications = 0;
      p.addListener(() => notifications++);
      await p.load();
      expect(p.chatDeviceLabel, isNull);

      await p.setChatDeviceLabel('  荣耀手机  ');
      expect(p.chatDeviceLabel, '荣耀手机');
      expect(notifications, 1);
      await p.setChatDeviceLabel('荣耀手机');
      expect(notifications, 1);

      final reloaded = Preferences(store);
      await reloaded.load();
      expect(reloaded.chatDeviceLabel, '荣耀手机');

      for (final clearValue in [null, '', '   ']) {
        await p.setChatDeviceLabel('My phone');
        await p.setChatDeviceLabel(clearValue);
        expect(p.chatDeviceLabel, isNull);
        expect(await store.read(key: 'prefs.chat_device_label'), isNull);
        await reloaded.load();
        expect(reloaded.chatDeviceLabel, isNull);
      }
      expect(notifications, 7);
    });

    test('setSelectedRoom with null epk clears the selection', () async {
      final store = _FakeSecureStorage();
      final p = Preferences(store);
      await p.setSelectedRoom(epk: 'abc', roomId: 'r');
      expect(p.selectedPeerEpk, 'abc');
      await p.setSelectedRoom(epk: null);
      expect(p.selectedPeerEpk, isNull);
      expect(p.selectedRoomRaw, isNull);
    });
  });
}
