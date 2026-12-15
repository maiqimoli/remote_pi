// Plan/31 — local SSOT box layer (Hive v2).
//
// Three families of box in a NEW namespace (`rp_v2`); v1 (`session_history`,
// the blob snapshot) is abandoned without migration (#6 — re-sync from the Pi
// on first boot). The `runtime` box is VOLATILE: wiped on every boot (#3) so
// connection/presence never report stale online across restarts.
//
//   DURABLE  msgs_<epk>__<roomId>   key = seq (int)        → MessageRecord
//   DURABLE  sessions_index         key = <epk>:<roomId>   → SessionIndexRecord
//   VOLATILE runtime  (wiped@boot)  key = <epk>:<roomId>   → RuntimeRecord

import 'dart:async';

import 'package:app/data/transport/epk_encoding.dart';
import 'package:hive_flutter/hive_flutter.dart';

const String _kNamespace = 'rp_v2';
const String _kSessionsIndex = 'sessions_index';
const String _kRuntime = 'runtime';

/// LOCAL(20261113-4) — durable unread/activity records, key `<epk>:<roomId>`
/// → UnreadRecord JSON. NOT wiped on boot (unlike runtime).
const String _kUnread = 'unread';

/// Plan/125 — durable composer drafts, key `<epk>:<roomId>` → String.
const String _kDrafts = 'drafts';

/// Plan/36 — durable per-install push device id, key `device_id` → String.
const String _kDevice = 'device';

/// Facade over the v2 Hive boxes. A single instance is shared by the
/// [SyncService] (writer) and the read repositories (readers) so they observe
/// the same open box objects (`Hive.openBox` is idempotent).
class LocalBoxes {
  static bool _initialized = false;

  /// Open the v2 namespace and the always-on boxes; **wipe `runtime`** before
  /// anything subscribes (#3 / Risk 2). Call once during bootstrap, before
  /// `runApp` and before any read-repo is constructed.
  static Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter(_kNamespace);
    await _openCommon();
    _initialized = true;
  }

  /// For tests: open against a custom directory. Unlike [init] this always
  /// re-opens + wipes the volatile box, so a second call simulates a restart
  /// (and lets tests assert the wipe).
  static Future<void> initForTest(String path) async {
    if (!_initialized) Hive.init(path);
    await _openCommon();
    _initialized = true;
  }

  static Future<void> _openCommon() async {
    await Hive.openBox<dynamic>(_kSessionsIndex);
    final runtime = await Hive.openBox<dynamic>(_kRuntime);
    await runtime.clear(); // VOLATILE — zero on boot (#3)
    await Hive.openBox<dynamic>(_kUnread); // LOCAL(20261113-4) — durable
    await Hive.openBox<dynamic>(_kDrafts); // Plan/125 — composer drafts
    await Hive.openBox<dynamic>(_kDevice); // Plan/36 — durable device id
  }

  Box<dynamic> sessionsIndexBox() => Hive.box<dynamic>(_kSessionsIndex);

  Box<dynamic> runtimeBox() => Hive.box<dynamic>(_kRuntime);

  /// LOCAL(20261113-4): unread/activity feed box (durable).
  Box<dynamic> unreadBox() => Hive.box<dynamic>(_kUnread);

  /// Plan/125: composer drafts box (durable), key `<epk>:<roomId>`.
  Box<dynamic> draftBox() => Hive.box<dynamic>(_kDrafts);

  /// Plan/36 — durable push device identity.
  Box<dynamic> deviceBox() => Hive.box<dynamic>(_kDevice);

  /// Per-session message box. Lazily opened; idempotent (returns the already
  /// open box on subsequent calls).
  Future<Box<dynamic>> msgsBox(String epk, String roomId) =>
      Hive.openBox<dynamic>(msgsBoxName(epk, roomId));

  /// Synchronous accessor for a msgs box known to be open already.
  Box<dynamic> openMsgsBox(String epk, String roomId) =>
      Hive.box<dynamic>(msgsBoxName(epk, roomId));

  bool isMsgsBoxOpen(String epk, String roomId) =>
      Hive.isBoxOpen(msgsBoxName(epk, roomId));

  /// `:` and the epk's `/`+`=` would break the on-disk filename — sanitise to
  /// the url-safe, unpadded epk form (same approach as the v1 store).
  static String msgsBoxName(String epk, String roomId) =>
      'msgs_${toAppEpk(epk)}__$roomId';

  static String sessionKey(String epk, String roomId) => '$epk:$roomId';
}

/// In-memory publication boundary for one SessionHistory reconciliation. Hive
/// still gets each original put/delete, and its raw watch stream is unchanged.
class MessageBoxReplay {
  MessageBoxReplay(String epk, String roomId) : _box = _scope(epk, roomId);

  final String _box;
  final _keys = <int>{};
  Iterable<int> get keys => _keys;

  static final _completed = StreamController<MessageBoxReplay>.broadcast(
    sync: true,
  );
  static final _owned =
      Expando<MessageBoxReplay>(); // actual Hive event identity
  static final _pending = <(String, Object?), Set<_ReplayWrite>>{};

  static String _scope(String epk, String roomId) =>
      LocalBoxes.msgsBoxName(epk, roomId).toLowerCase(); // Hive canonical name

  static Stream<MessageBoxReplay> completions(String epk, String roomId) {
    final name = _scope(epk, roomId);
    return _completed.stream.where((replay) => replay._box == name);
  }

  /// A fresh watch sees only events emitted after the write was registered.
  /// In Hive the mutation emits synchronously at invocation, before disk I/O
  /// yields. The actual event (not the key alone) identifies the replay write,
  /// including deletes, which otherwise have no payload to identify them.
  Future<void> write(
    Box<dynamic> box,
    int key, {
    Map<String, dynamic>? value,
  }) async {
    final scope = (_box, key);
    final write = _ReplayWrite(value);
    final watch = box.watch(key: key).listen((event) {
      if (!write.observed.isCompleted && write.matches(event)) {
        _owned[event] = this;
        write.observed.complete();
      }
    });
    (_pending[scope] ??= {}).add(write);
    _keys.add(key);
    try {
      if (value == null) {
        await box.delete(key);
      } else {
        await box.put(key, value);
      }
    } finally {
      // Even a write which failed without producing a watch event releases
      // classification before the next writer operation.
      try {
        await watch.cancel();
      } finally {
        if (!write.observed.isCompleted) write.observed.complete();
        final pending = _pending[scope]!;
        pending.remove(write);
        if (pending.isEmpty) _pending.remove(scope);
      }
    }
  }

  static FutureOr<BoxEvent?> ordinaryEvent(
    String canonicalBoxName,
    BoxEvent event,
  ) {
    if (_owned[event]?._box == canonicalBoxName) return null;
    final pending = _pending[(canonicalBoxName, event.key)];
    if (pending == null) return event;
    final observing = [
      for (final write in pending)
        if (write.matches(event) && !write.observed.isCompleted)
          write.observed.future,
    ];
    if (observing.isEmpty) return event;
    // The repository and the fresh write observer can receive the same
    // broadcast event in either order. Wait only for matching observations.
    return Future.wait(
      observing,
    ).then((_) => _owned[event]?._box == canonicalBoxName ? null : event);
  }

  void finish() {
    if (_keys.isNotEmpty) _completed.add(this);
  }
}

class _ReplayWrite {
  _ReplayWrite(this.value);

  final Object? value;
  final observed = Completer<void>();

  bool matches(BoxEvent event) => value == null
      ? event.deleted
      : !event.deleted && identical(value, event.value);
}
