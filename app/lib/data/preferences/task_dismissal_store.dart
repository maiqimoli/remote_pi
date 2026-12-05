import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:app/protocol/protocol.dart';

/// Durable dismissal bookkeeping for terminal task-progress rows (+4027).
///
/// Backend snapshots are full replacements, so a row a user swiped away comes
/// back on every reconnect unless the choice survives app restarts. This store
/// persists one record per (peer, room, run id) holding only opaque ids plus
/// local observation timestamps — never task content.
///
/// All times are *local observation* times: "age" means how long this device
/// has known a run to be terminal, not any server-side completion time. Clock
/// changes or device-off periods therefore shift the 24h boundaries; that
/// approximation is accepted because the feature is purely cosmetic cleanup.
class TaskDismissalStore {
  TaskDismissalStore({FlutterSecureStorage? store, DateTime Function()? now})
    : _store = store ?? const FlutterSecureStorage(),
      _now = now ?? DateTime.now;

  /// Storage cell holding every record as one JSON document.
  static const _storageKey = 'prefs.task_dismissals';

  static const _schemaVersion = 1;

  /// Bounded retention: oldest records (by last observation) are evicted
  /// first, across all peer/room/run keys. Missing runs age out separately.
  static const maxEntries = 256;

  /// A terminal row observed locally for longer than this is dismissed
  /// as a recoverable hide, never a clear.
  static const terminalAutoCleanAfter = Duration(hours: 24);

  /// Records whose run has been absent from snapshots for longer than this
  /// are forgotten to free storage.
  static const absentExpireAfter = Duration(hours: 24);

  /// Last-seen bumps are persisted at most this often; suppression refreshes
  /// stay cheap in memory while snapshots keep replaying.
  static final _refreshWriteGranularity = Duration(hours: 1);

  final FlutterSecureStorage _store;
  final DateTime Function() _now;

  final _entries = <(String, String, String), _DismissalRecord>{};
  Future<void>? _hydrating;
  Future<void> _writes = Future<void>.value();

  bool _hydrated = false;

  /// True once [load] has finished (successfully or not). Callers must not
  /// gate active-task rendering on this; only known-terminal rows wait.
  bool get hydrated => _hydrated;

  /// Loads persisted records. Corrupt or unknown-version payloads are dropped
  /// (the store then behaves like empty storage); storage failures are
  /// swallowed for the same reason. Entries dismissed before hydration are
  /// merged with priority, so a pre-load dismissal cannot be lost.
  Future<void> load() {
    return _hydrating ??= () async {
      try {
        final raw = await _store.read(key: _storageKey);
        _decode(raw);
        _enforceBound();
      } catch (_) {
        // Invalid storage reads as empty; dismissals become session-local.
      }
      _hydrated = true;
    }();
  }

  /// Whether this run's row should stay out of the panel (hidden or cleared).
  bool isDismissed(String peer, String room, String id) {
    final visibility = _entries[(peer, room, id)]?.visibility;
    return visibility != null && visibility != _TaskVisibility.visible;
  }

  /// Whether this run has a hidden marker rather than a clear tombstone.
  bool isHidden(String peer, String room, String id) =>
      _entries[(peer, room, id)]?.visibility == _TaskVisibility.hidden;

  /// Hidden rows for this room that still exist in the current snapshot.
  /// Stale ids absent from the snapshot never inflate the count.
  int hiddenCount(String peer, String room, List<TaskProgressRun> runs) {
    var count = 0;
    for (final run in runs) {
      if (run.status.isTerminal && isHidden(peer, room, run.id)) {
        count++;
      }
    }
    return count;
  }

  /// Hides a visible terminal row durably. Ignored when already suppressed.
  void dismiss(String peer, String room, String id) {
    _suppress(peer, room, id, _TaskVisibility.hidden);
  }

  /// Clears a visible terminal row without adding it to room recovery.
  bool clear(String peer, String room, String id) =>
      _suppress(peer, room, id, _TaskVisibility.cleared);

  /// Clears a row and returns its transient, room-scoped undo. Only the
  /// preview may opt into replacing a hidden marker with a clear tombstone.
  bool Function()? clearWithUndo(
    String peer,
    String room,
    String id, {
    required bool fromPreview,
  }) {
    final key = (peer, room, id);
    final previous = _entries[key];
    final hidden = previous?.visibility == _TaskVisibility.hidden;
    if (fromPreview != hidden ||
        !_suppress(
          peer,
          room,
          id,
          _TaskVisibility.cleared,
          allowHidden: hidden,
        )) {
      return null;
    }
    return () => _restoreClear(key, hidden ? previous : null);
  }

  bool _suppress(
    String peer,
    String room,
    String id,
    _TaskVisibility visibility, {
    bool allowHidden = false,
  }) {
    final key = (peer, room, id);
    final existing = _entries[key];
    if (existing?.visibility == _TaskVisibility.cleared ||
        (!allowHidden && existing?.visibility == _TaskVisibility.hidden)) {
      return false;
    }
    final nowMs = _now().millisecondsSinceEpoch;
    _entries[key] = (
      peer: peer,
      room: room,
      id: id,
      firstSeenMs: existing?.firstSeenMs ?? nowMs,
      lastSeenMs: nowMs,
      visibility: visibility,
    );
    _afterMutation();
    return true;
  }

  /// Restores a row known to have been cleared while visible. Like room
  /// recovery, this restarts local observation on the next snapshot.
  bool undoClear(String peer, String room, String id) =>
      _restoreClear((peer, room, id), null);

  bool _restoreClear((String, String, String) key, _DismissalRecord? hidden) {
    if (_entries[key]?.visibility != _TaskVisibility.cleared) return false;
    if (hidden == null) {
      _entries.remove(key);
    } else {
      _entries[key] = hidden;
    }
    _afterMutation();
    return true;
  }

  /// Restores every hidden entry of one room; other rooms are untouched.
  void restoreRoom(String peer, String room) {
    final before = _entries.length;
    _entries.removeWhere(
      (key, entry) =>
          key.$1 == peer &&
          key.$2 == room &&
          entry.visibility == _TaskVisibility.hidden,
    );
    if (_entries.length != before) _afterMutation();
  }

  /// Time until the next age-based change for the current room snapshot.
  Duration? nextSnapshotExpiry(
    String peer,
    String room,
    List<TaskProgressRun> runs,
  ) {
    final present = {
      for (final run in runs)
        if (run.status.isTerminal) run.id,
    };
    int? nextMs;
    for (final entry in _entries.values) {
      if (entry.peer != peer || entry.room != room) continue;
      final stillPresent = present.contains(entry.id);
      if (stillPresent && entry.visibility != _TaskVisibility.visible) continue;
      final expiryMs = stillPresent
          ? entry.firstSeenMs + terminalAutoCleanAfter.inMilliseconds
          : entry.lastSeenMs + absentExpireAfter.inMilliseconds;
      if (nextMs == null || expiryMs < nextMs) nextMs = expiryMs;
    }
    if (nextMs == null) return null;
    // Both thresholds are strictly greater than 24h at millisecond precision.
    final delayMs = nextMs + 1 - _now().millisecondsSinceEpoch;
    return delayMs > 0 ? Duration(milliseconds: delayMs) : Duration.zero;
  }

  /// Reconciles the store with the current snapshot for this room.
  ///
  /// - Successful runs are hidden on observation, including legacy records
  ///   that were previously visible. Existing hidden and cleared records keep
  ///   their visibility.
  /// - Other terminal runs start their local 24h age on first observation and
  ///   are hidden after [terminalAutoCleanAfter].
  /// - Records still in the snapshot refresh their last-seen time so a
  ///   continuously-present row can never resurrect.
  /// - Records of this room whose run has been absent from snapshots for
  ///   longer than [absentExpireAfter] are forgotten.
  ///
  /// Returns true when in-memory state changed (a repaint may be needed).
  /// Never runs before hydration; empty snapshots only evict expired records.
  bool observeSnapshot(String peer, String room, List<TaskProgressRun> runs) {
    if (!_hydrated) return false;
    final nowMs = _now().millisecondsSinceEpoch;
    final present = {
      for (final run in runs)
        if (run.status.isTerminal) run.id: run.status,
    };
    var changed = false;

    for (final MapEntry(key: id, value: status) in present.entries) {
      final key = (peer, room, id);
      final existing = _entries[key];
      final firstSeenMs = existing?.firstSeenMs ?? nowMs;
      final lastSeenMs = existing?.lastSeenMs ?? nowMs;
      final refresh =
          nowMs - lastSeenMs >= _refreshWriteGranularity.inMilliseconds;
      final previous = existing?.visibility ?? _TaskVisibility.visible;
      final hide =
          previous == _TaskVisibility.visible &&
          (status == TaskProgressStatus.complete ||
              nowMs - firstSeenMs > terminalAutoCleanAfter.inMilliseconds);
      if (existing == null || hide || refresh) {
        _entries[key] = (
          peer: peer,
          room: room,
          id: id,
          firstSeenMs: firstSeenMs,
          lastSeenMs: refresh ? nowMs : lastSeenMs,
          visibility: hide ? _TaskVisibility.hidden : previous,
        );
        changed = true;
      }
    }

    for (final entry in _entries.values.toList()) {
      if (entry.peer != peer || entry.room != room) continue;
      if (!present.containsKey(entry.id) &&
          nowMs - entry.lastSeenMs > absentExpireAfter.inMilliseconds) {
        _entries.remove((peer, room, entry.id));
        changed = true;
      }
    }

    if (changed) _afterMutation();
    return changed;
  }

  void _afterMutation() {
    _enforceBound();
    // Serialize writes; every flush persists the *current* in-memory state,
    // so delayed writes can never clobber a newer merge. Failures are
    // swallowed — the next mutation retries with a fresh payload.
    // Detach any prior failure first so this flush always runs, then keep
    // the tail handled so a failing write never surfaces asynchronously.
    _writes = _writes
        .catchError((Object _) {})
        .then((_) => _store.write(key: _storageKey, value: _encode()));
    _writes = _writes.catchError((Object _) {});
  }

  void _enforceBound() {
    while (_entries.length > maxEntries) {
      (String, String, String)? oldest;
      var oldestLastSeen = 0;
      var oldestFirstSeen = 0;
      for (final entry in _entries.entries) {
        final lastSeen = entry.value.lastSeenMs;
        if (oldest == null ||
            lastSeen < oldestLastSeen ||
            (lastSeen == oldestLastSeen &&
                entry.value.firstSeenMs < oldestFirstSeen)) {
          oldest = entry.key;
          oldestLastSeen = lastSeen;
          oldestFirstSeen = entry.value.firstSeenMs;
        }
      }
      if (oldest == null) break;
      _entries.remove(oldest);
    }
  }

  String _encode() {
    final entries = [
      for (final e in _entries.values)
        {
          'p': e.peer,
          'r': e.room,
          'i': e.id,
          'f': e.firstSeenMs,
          'l': e.lastSeenMs,
          // Additive v1 field: +4027 hidden records have only 'd'.
          'd': e.visibility != _TaskVisibility.visible,
          if (e.visibility == _TaskVisibility.cleared) 'c': true,
        },
    ];
    return jsonEncode({'v': _schemaVersion, 'entries': entries});
  }

  void _decode(String? raw) {
    if (raw == null || raw.isEmpty) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map || decoded['v'] != _schemaVersion) return;
    final entries = decoded['entries'];
    if (entries is! List) return;
    for (final entry in entries) {
      if (entry is! Map) continue;
      final peer = entry['p'];
      final room = entry['r'];
      final id = entry['i'];
      final firstSeen = entry['f'];
      final lastSeen = entry['l'];
      final dismissed = entry['d'];
      if (peer is! String ||
          room is! String ||
          id is! String ||
          firstSeen is! int ||
          lastSeen is! int ||
          dismissed is! bool) {
        continue;
      }
      final key = (peer, room, id);
      // putIfAbsent keeps any dismissal recorded before hydration.
      _entries.putIfAbsent(
        key,
        () => (
          peer: peer,
          room: room,
          id: id,
          firstSeenMs: firstSeen,
          lastSeenMs: lastSeen,
          visibility: !dismissed
              ? _TaskVisibility.visible
              : entry['c'] == true
              ? _TaskVisibility.cleared
              : _TaskVisibility.hidden,
        ),
      );
    }
  }
}

enum _TaskVisibility { visible, hidden, cleared }

typedef _DismissalRecord = ({
  String peer,
  String room,
  String id,
  int firstSeenMs,
  int lastSeenMs,
  _TaskVisibility visibility,
});
