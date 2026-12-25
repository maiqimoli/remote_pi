import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:app/ui/core/themes/app_font_scale.dart';

/// App-wide UI preferences (persisted across launches).
///
/// Extends [ChangeNotifier] so widgets can `context.watch<Preferences>()`
/// and rebuild on toggle. Backed by [FlutterSecureStorage] (same store
/// already used by pairing). Call [load] once during bootstrap before
/// the first frame to hydrate the in-memory cache.
class Preferences extends ChangeNotifier {
  final FlutterSecureStorage _store;
  bool _hideToolCalls = false;
  String? _selectedPeerEpk;
  String? _relayUrl;
  List<RelayEntry> _relayHistory = <RelayEntry>[];

  /// Auto relay fallback (walk history entries on connect failure).
  /// Default ON — see relay_fallback.dart.
  bool _autoRelayFallback = true;
  String? _netV6LiveUrl;
  bool _onboardingCompleted = false;
  ThemeMode _themeMode = ThemeMode.system;
  AppFontScale _fontScale = AppFontScale.standard;
  /// Language override. `null` = follow the system locale; `en` / `zh`
  /// pin the UI language regardless of the OS setting.
  String? _localeOverride;
  String? _chatDeviceLabel;
  int _sendUndoSeconds = _defaultSendUndoSeconds;
  int _taskClearUndoSeconds = defaultTaskClearUndoSeconds;
  Set<String> _collapsedSections = {};
  Set<String> _pinnedSessions = {};
  Set<String> _archivedSessions = {};

  Preferences([FlutterSecureStorage? store])
      : _store = store ?? const FlutterSecureStorage();

  static const _kHideToolCallsKey = 'prefs.hide_tool_calls';
  static const _kSelectedPeerEpkKey = 'prefs.selected_peer_epk';
  static const _kRelayUrlKey = 'prefs.relay_url';
  static const _kRelayHistoryKey = 'prefs.relay_history';
  static const _kNetV6LiveKey = 'prefs.netv6_live_url';
  static const _kAutoRelayFallbackKey = 'prefs.auto_relay_fallback';
  static const _kOnboardingCompletedKey = 'prefs.onboarding_completed';
  static const _kThemeModeKey = 'prefs.theme_mode';
  static const _kFontScaleKey = 'prefs.font_scale';
  static const _kLocaleOverrideKey = 'prefs.locale_override';
  static const _kChatDeviceLabelKey = 'prefs.chat_device_label';
  static const _kSendUndoSecondsKey = 'prefs.send_undo_seconds';
  static const _kTaskClearUndoSecondsKey = 'prefs.task_clear_undo_seconds';
  static const _kCollapsedSectionsKey = 'prefs.collapsed_sections';
  static const _kPinnedSessionsKey = 'prefs.pinned_sessions';
  static const _kArchivedSessionsKey = 'prefs.archived_sessions';

  /// Plan/117 — send-undo window (seconds). `0` = no undo.
  static const int _defaultSendUndoSeconds = 3;
  static const defaultTaskClearUndoSeconds = 5;
  static const undoSecondsValues = [0, 1, 3, 5, 10];

  /// True → chat hides `ToolEvent` rows (only user/assistant text remain).
  bool get hideToolCalls => _hideToolCalls;

  /// Epoch of the peer the user last picked from Home — the one
  /// `/chat` will connect to when it mounts. Null = no peer selected yet
  /// (user is still browsing or hasn't paired). Persisted so reopening
  /// the app right into `/chat` (e.g. via deep-link) knows which peer.
  ///
  /// Plan 17: under the new rooms model the persisted value carries an
  /// optional `:roomId` suffix (e.g. `Bz02uLi…:main` or
  /// `Bz02uLi…:room-uuid-xyz`). The getter returns only the EPK; use
  /// [selectedRoomId] for the room half. Legacy values without the
  /// `:room` suffix transparently fall through (the value is the epk
  /// and `selectedRoomId` returns null → falls back to 'main' at the
  /// caller).
  String? get selectedPeerEpk {
    final raw = _selectedPeerEpk;
    if (raw == null) return null;
    final ix = raw.indexOf(':');
    return ix < 0 ? raw : raw.substring(0, ix);
  }

  /// Plan 17 — the room half of the persisted selected target. Returns
  /// null for legacy values (caller defaults to 'main').
  String? get selectedRoomId {
    final raw = _selectedPeerEpk;
    if (raw == null) return null;
    final ix = raw.indexOf(':');
    if (ix < 0) return null;
    final r = raw.substring(ix + 1);
    return r.isEmpty ? null : r;
  }

  /// Composite raw value (epk[:room]). Tests can inspect.
  String? get selectedRoomRaw => _selectedPeerEpk;

  /// User-configured relay URL override. `null` = use the NET default
  /// (`kDefaultRelayUrl` in `relay_config.dart`). Set via Settings or
  /// during onboarding step 2 (custom relay).
  String? get relayUrl => _relayUrl;

  /// Remembered relay endpoints shown as selection chips in Settings.
  List<RelayEntry> get relayHistory => List.unmodifiable(_relayHistory);

  /// When the current relay fails to connect, automatically try the
  /// other remembered entries (relay_fallback.dart). Default true.
  bool get autoRelayFallback => _autoRelayFallback;

  /// Live NETV6 literal after the tracker adopted a rotated AAAA. Null
  /// while the frozen preset literal is still the identity.
  String? get netv6LiveUrl => _netV6LiveUrl;

  /// Decode persisted history: JSON entries or legacy newline URLs.
  List<RelayEntry> _decodeRelayHistory(String? raw) {
    if (raw == null || raw.isEmpty) return <RelayEntry>[];
    final t = raw.trim();
    if (t.startsWith('[')) {
      try {
        final arr = jsonDecode(t) as List<dynamic>;
        return arr
            .map((e) => RelayEntry.fromJson(e as Map<String, dynamic>))
            .where((e) => e.url.isNotEmpty && !isRetiredRelayUrl(e.url))
            .map((e) => RelayEntry(
                  url: e.url,
                  label: normalizeRelayLabel(e.url, e.label),
                ))
            .toList();
      } catch (_) {
        return <RelayEntry>[];
      }
    }
    return t
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && !isRetiredRelayUrl(e))
        .map((u) => RelayEntry(url: u, label: defaultRelayLabel(u)))
        .toList();
  }

  /// `true` after the user completed the 3-step onboarding flow at least
  /// once. Drives `/boot` redirect: false → `/onboarding`, true → `/home`.
  bool get onboardingCompleted => _onboardingCompleted;

  /// Preferred app theme. `ThemeMode.system` (default) follows the OS
  /// light/dark setting; `light` / `dark` pin it. Consumed by `MaterialApp`
  /// in `main.dart` and set from the Settings "Display" section.
  ThemeMode get themeMode => _themeMode;

  /// Preferred text size (issue #114). Applied as a `TextScaler` above the
  /// router in `main.dart`, so it scales the whole UI — including the per-widget
  /// `copyWith(fontSize: …)` overrides that a typography-only change would miss.
  AppFontScale get fontScale => _fontScale;

  /// Preferred UI language. `null` (default) follows the system locale;
  /// `'en'` / `'zh'` pin the language. Consumed by `MaterialApp` in
  /// `main.dart` (`locale:`) and set from the Settings "Display" section.
  String? get localeOverride => _localeOverride;

  /// Local label for messages sent from this App. Null uses the device name.
  String? get chatDeviceLabel => _chatDeviceLabel;

  /// Plan/117 — send-undo window in seconds. `0` sends immediately with
  /// no pending state / undo button; otherwise the draft stays local for
  /// this long.
  int get sendUndoSeconds => _sendUndoSeconds;
  int get taskClearUndoSeconds => _taskClearUndoSeconds;

  /// Plan/120 — true when the settings section is folded away.
  bool isSectionCollapsed(String sectionId) =>
      _collapsedSections.contains(sectionId);

  /// Hydrate from secure storage. Safe to call multiple times.
  Future<void> load() async {
    var changed = false;

    final raw = await _store.read(key: _kHideToolCallsKey);
    final next = raw == 'true';
    if (next != _hideToolCalls) {
      _hideToolCalls = next;
      changed = true;
    }

    final selected = await _store.read(key: _kSelectedPeerEpkKey);
    final cleaned = (selected != null && selected.isNotEmpty) ? selected : null;
    if (cleaned != _selectedPeerEpk) {
      _selectedPeerEpk = cleaned;
      changed = true;
    }

    final relay = await _store.read(key: _kRelayUrlKey);
    // Treat a legacy official override like an unset preference without
    // rewriting storage or touching pairing records during load.
    final relayCleaned = (relay != null && relay.isNotEmpty &&
            !isRetiredRelayUrl(relay))
        ? relay
        : null;
    if (relayCleaned != _relayUrl) {
      _relayUrl = relayCleaned;
      changed = true;
    }

    final historyRaw = await _store.read(key: _kRelayHistoryKey);
    final historyList = _decodeRelayHistory(historyRaw);
    if (jsonEncode(historyList) != jsonEncode(_relayHistory)) {
      _relayHistory = historyList;
      changed = true;
    }
    final afRaw = await _store.read(key: _kAutoRelayFallbackKey);
    final afBool = afRaw != 'false'; // absent = enabled
    if (afBool != _autoRelayFallback) {
      _autoRelayFallback = afBool;
      changed = true;
    }

    final n6 = await _store.read(key: _kNetV6LiveKey);
    final n6Cleaned = (n6 != null && n6.isNotEmpty) ? n6 : null;
    if (n6Cleaned != _netV6LiveUrl) {
      _netV6LiveUrl = n6Cleaned;
      changed = true;
    }

    final onboarded = await _store.read(key: _kOnboardingCompletedKey);
    final onboardedBool = onboarded == 'true';
    if (onboardedBool != _onboardingCompleted) {
      _onboardingCompleted = onboardedBool;
      changed = true;
    }

    final theme = await _store.read(key: _kThemeModeKey);
    final themeMode = _themeModeFromString(theme);
    if (themeMode != _themeMode) {
      _themeMode = themeMode;
      changed = true;
    }

    final scale = AppFontScale.fromName(await _store.read(key: _kFontScaleKey));
    if (scale != _fontScale) {
      _fontScale = scale;
      changed = true;
    }

    final locale = _localeOverrideFromString(await _store.read(key: _kLocaleOverrideKey));
    if (locale != _localeOverride) {
      _localeOverride = locale;
      changed = true;
    }

    final label = _cleanChatDeviceLabel(
      await _store.read(key: _kChatDeviceLabelKey),
    );
    if (label != _chatDeviceLabel) {
      _chatDeviceLabel = label;
      changed = true;
    }

    final clearUndoSeconds = _normalizeUndoSeconds(
      int.tryParse(await _store.read(key: _kTaskClearUndoSecondsKey) ?? ''),
      defaultTaskClearUndoSeconds,
    );
    if (clearUndoSeconds != _taskClearUndoSeconds) {
      _taskClearUndoSeconds = clearUndoSeconds;
      changed = true;
    }

    final undoSeconds = _normalizeUndoSeconds(
      int.tryParse(await _store.read(key: _kSendUndoSecondsKey) ?? ''),
      _defaultSendUndoSeconds,
    );
    if (undoSeconds != _sendUndoSeconds) {
      _sendUndoSeconds = undoSeconds;
      changed = true;
    }

    final collapsedRaw = await _store.read(key: _kCollapsedSectionsKey);
    final collapsedNext = (collapsedRaw ?? '')
        .split(',')
        .where((id) => id.isNotEmpty)
        .toSet();
    final sameSet = collapsedNext.length == _collapsedSections.length &&
        collapsedNext.containsAll(_collapsedSections);
    if (!sameSet) {
      _collapsedSections = collapsedNext;
      changed = true;
    }

    final archivedRaw = await _store.read(key: _kArchivedSessionsKey);
    if (archivedRaw != null && archivedRaw.isNotEmpty) {
      try {
        final arr = jsonDecode(archivedRaw);
        if (arr is List<dynamic>) {
          final next = arr.whereType<String>().toSet();
          if (!next.containsAll(_archivedSessions) ||
              !_archivedSessions.containsAll(next)) {
            _archivedSessions = next;
            changed = true;
          }
        }
      } catch (_) {
        // ignore malformed archive payload
      }
    }

    final pinnedRaw = await _store.read(key: _kPinnedSessionsKey);
    if (pinnedRaw != null && pinnedRaw.isNotEmpty) {
      try {
        final arr = jsonDecode(pinnedRaw);
        if (arr is List<dynamic>) {
          final next = arr.whereType<String>().toSet();
          if (!next.containsAll(_pinnedSessions) ||
              !_pinnedSessions.containsAll(next)) {
            _pinnedSessions = next;
            changed = true;
          }
        }
      } catch (_) {
        // ignore malformed pin payload
      }
    }

    if (changed) notifyListeners();
  }

  bool isSessionPinned(String epk, String roomId) =>
      _pinnedSessions.contains(_pinnedKey(epk, roomId));

  Set<String> get pinnedSessions => Set.unmodifiable(_pinnedSessions);

  Future<void> togglePinnedSession(String epk, String roomId) async {
    final key = _pinnedKey(epk, roomId);
    if (!_pinnedSessions.remove(key)) {
      _pinnedSessions.add(key);
    }
    await _store.write(
      key: _kPinnedSessionsKey,
      value: jsonEncode(_pinnedSessions.toList()),
    );
    notifyListeners();
  }

  bool isSessionArchived(String epk, String roomId) =>
      _archivedSessions.contains(archivedKey(epk, roomId));

  Set<String> get archivedSessions => Set.unmodifiable(_archivedSessions);

  Future<void> toggleArchivedSession(String epk, String roomId) async {
    final key = archivedKey(epk, roomId);
    if (!_archivedSessions.remove(key)) {
      _archivedSessions.add(key);
    }
    await _store.write(
      key: _kArchivedSessionsKey,
      value: jsonEncode(_archivedSessions.toList()),
    );
    notifyListeners();
  }

  /// Public so the home tile menu can build its own keys for lookups.
  static String archivedKey(String epk, String roomId) => '$epk:$roomId';

  static String _pinnedKey(String epk, String roomId) => '$epk:$roomId';

  Future<void> setHideToolCalls(bool value) async {
    if (_hideToolCalls == value) return;
    _hideToolCalls = value;
    await _store.write(
      key: _kHideToolCallsKey,
      value: value.toString(),
    );
    notifyListeners();
  }

  Future<void> setSelectedPeerEpk(String? value) async {
    final cleaned = (value != null && value.isNotEmpty) ? value : null;
    if (cleaned == _selectedPeerEpk) return;
    _selectedPeerEpk = cleaned;
    if (cleaned == null) {
      await _store.delete(key: _kSelectedPeerEpkKey);
    } else {
      await _store.write(key: _kSelectedPeerEpkKey, value: cleaned);
    }
    notifyListeners();
  }

  /// Plan 17 — persist the composite `epk:roomId` selection. Passing
  /// [roomId] = null falls back to 'main' implicitly via the getter
  /// contract. Null [epk] clears the entire selection.
  Future<void> setSelectedRoom({String? epk, String? roomId}) async {
    if (epk == null || epk.isEmpty) {
      return setSelectedPeerEpk(null);
    }
    final composite = (roomId == null || roomId.isEmpty)
        ? epk
        : '$epk:$roomId';
    return setSelectedPeerEpk(composite);
  }

  /// Set the user-configured relay URL. `null` or empty clears the
  /// override so the app falls back to `kDefaultRelayUrl`. Caller should
  /// validate via `isValidRelayUrl` first when [value] is non-null.
  Future<void> setRelayUrl(String? value) async {
    if (value != null && isRetiredRelayUrl(value)) return;
    final cleaned = (value != null && value.isNotEmpty) ? value : null;
    if (cleaned == _relayUrl) return;
    _relayUrl = cleaned;
    if (cleaned == null) {
      await _store.delete(key: _kRelayUrlKey);
    } else {
      await _store.write(key: _kRelayUrlKey, value: cleaned);
    }
    notifyListeners();
  }

  Future<void> setNetV6LiveUrl(String? url) async {
    final cleaned = (url == null || url.isEmpty) ? null : url;
    if (cleaned == _netV6LiveUrl) return;
    _netV6LiveUrl = cleaned;
    if (cleaned == null) {
      await _store.delete(key: _kNetV6LiveKey);
    } else {
      await _store.write(key: _kNetV6LiveKey, value: cleaned);
    }
    notifyListeners();
  }

  /// Toggle the auto relay fallback behaviour (relay_fallback.dart).
  Future<void> setAutoRelayFallback(bool value) async {
    if (_autoRelayFallback == value) return;
    _autoRelayFallback = value;
    await _store.write(key: _kAutoRelayFallbackKey, value: value ? 'true' : 'false');
    notifyListeners();
  }

  /// Append/update [url] in the relay history (dedup, 8 custom entries).
  /// [keepExisting] includes the active endpoint without evicting history.
  /// A non-empty [label] sets/updates the entry alias; a new entry
  /// without a label falls back to [defaultRelayLabel].
  Future<void> addRelayHistory(
    String url, {
    String? label,
    bool keepExisting = false,
  }) async {
    final u = url.trim();
    if (u.isEmpty || isRetiredRelayUrl(u)) return;
    final trimmedLabel = label?.trim();
    final l = trimmedLabel == null || trimmedLabel.isEmpty
        ? null
        : normalizeRelayLabel(u, trimmedLabel);
    final i = _relayHistory.indexWhere((e) => e.url == u);
    if (i >= 0) {
      if (l == null || l == _relayHistory[i].label) return;
      _relayHistory[i] = RelayEntry(url: u, label: l);
    } else {
      _relayHistory.add(
        RelayEntry(url: u, label: l ?? defaultRelayLabel(u)),
      );
      // Presets are offered in addition to remembered custom endpoints.
      // Opening a picker must not evict the user's existing routes.
      if (!keepExisting && relayPresetUrl(u) == null) {
        final custom = _relayHistory.where((e) => relayPresetUrl(e.url) == null);
        final excess = custom.length - 8;
        if (excess > 0) {
          final oldest = custom.take(excess).toSet();
          _relayHistory.removeWhere(oldest.contains);
        }
      }
    }
    await _store.write(
      key: _kRelayHistoryKey,
      value: jsonEncode(_relayHistory.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  /// Remove [url] from the relay history (chip entry only; the active
  /// connection is unaffected).
  Future<void> removeRelayHistory(String url) async {
    if (!_relayHistory.any((e) => e.url == url)) return;
    _relayHistory.removeWhere((e) => e.url == url);
    await _store.write(
      key: _kRelayHistoryKey,
      value: jsonEncode(_relayHistory.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<void> setOnboardingCompleted(bool value) async {
    if (_onboardingCompleted == value) return;
    _onboardingCompleted = value;
    await _store.write(
      key: _kOnboardingCompletedKey,
      value: value.toString(),
    );
    notifyListeners();
  }

  /// Persist the preferred [ThemeMode]. Stored as a stable string key so the
  /// value survives enum reordering.
  Future<void> setThemeMode(ThemeMode value) async {
    if (_themeMode == value) return;
    _themeMode = value;
    await _store.write(key: _kThemeModeKey, value: value.name);
    notifyListeners();
  }

  /// Persist the preferred UI language. `null` clears the override
  /// (follow system). Stored as a stable string so the value survives
  /// enum/locale reordering.
  Future<void> setLocaleOverride(String? value) async {
    if (_localeOverride == value) return;
    _localeOverride = value;
    if (value == null) {
      await _store.delete(key: _kLocaleOverrideKey);
    } else {
      await _store.write(key: _kLocaleOverrideKey, value: value);
    }
    notifyListeners();
  }

  /// Persist a trimmed label, or restore the default with null or blank input.
  Future<void> setChatDeviceLabel(String? value) async {
    final label = _cleanChatDeviceLabel(value);
    if (label == _chatDeviceLabel) return;
    if (label == null) {
      await _store.delete(key: _kChatDeviceLabelKey);
    } else {
      await _store.write(key: _kChatDeviceLabelKey, value: label);
    }
    _chatDeviceLabel = label;
    notifyListeners();
  }

  static String? _cleanChatDeviceLabel(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Plan/117 — persist the send-undo window in seconds. Values outside
  /// {0, 1, 3, 5, 10} fall back to the 3s default. The normalized value is
  /// always rewritten so a stale/corrupt stored entry gets healed even
  /// when the in-memory value already matches.
  Future<void> setSendUndoSeconds(int value) async {
    final seconds = _normalizeUndoSeconds(value, _defaultSendUndoSeconds);
    final changed = seconds != _sendUndoSeconds;
    _sendUndoSeconds = seconds;
    await _store.write(key: _kSendUndoSecondsKey, value: seconds.toString());
    if (changed) notifyListeners();
  }

  /// This window applies only to future local task clears, not send undo.
  Future<void> setTaskClearUndoSeconds(int value) async {
    final seconds = _normalizeUndoSeconds(value, defaultTaskClearUndoSeconds);
    final changed = seconds != _taskClearUndoSeconds;
    _taskClearUndoSeconds = seconds;
    await _store.write(
      key: _kTaskClearUndoSecondsKey,
      value: seconds.toString(),
    );
    if (changed) notifyListeners();
  }

  static int _normalizeUndoSeconds(int? value, int fallback) =>
      value != null && undoSecondsValues.contains(value) ? value : fallback;

  /// Plan/120 — collapsed settings sections persist as a comma-joined id set.
  Future<void> setSectionCollapsed(String sectionId, bool collapsed) async {
    final next = <String>{..._collapsedSections};
    if (collapsed) {
      next.add(sectionId);
    } else {
      next.remove(sectionId);
    }
    if (next.length == _collapsedSections.length) return;
    _collapsedSections = next;
    await _store.write(key: _kCollapsedSectionsKey, value: next.join(','));
    notifyListeners();
  }

  static String? _localeOverrideFromString(String? raw) {
    switch (raw) {
      case 'en':
      case 'zh':
        return raw;
      default:
        return null;
    }
  }

  /// Persist the preferred [AppFontScale]. Stored by `name` so the value
  /// survives enum reordering.
  Future<void> setFontScale(AppFontScale value) async {
    if (_fontScale == value) return;
    _fontScale = value;
    await _store.write(key: _kFontScaleKey, value: value.name);
    notifyListeners();
  }

  static ThemeMode _themeModeFromString(String? raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }
}

/// One remembered relay endpoint with its user-facing alias.
class RelayEntry {
  final String url;
  final String label;
  const RelayEntry({required this.url, required this.label});

  Map<String, dynamic> toJson() => <String, dynamic>{'u': url, 'l': label};

  factory RelayEntry.fromJson(Map<String, dynamic> j) => RelayEntry(
        url: (j['u'] as String?) ?? '',
        label: (j['l'] as String?) ?? '',
      );
}
