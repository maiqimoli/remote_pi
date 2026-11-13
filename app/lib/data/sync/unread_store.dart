// UnreadStore — LOCAL(20261113-4) background-room activity feed.
//
// Frames for rooms other than the active one used to be dropped at the
// transport demux. They now surface via IChannel.backgroundMessages and
// SyncService feeds completed agent messages into this store: a per-room
// unread counter + last-message preview, persisted in the durable
// `unread` Hive box. The home page badges tiles from here and clears a
// room's record when the user opens it. Full content always comes from
// the session_sync replay on open — this store never stores messages.

import 'dart:async';

import 'package:app/data/local/boxes.dart';
import 'package:app/domain/contracts/service.dart';

/// Per-room unread state. [preview] is the truncated last agent message.
class UnreadRecord {
  final int count;
  final String preview;
  final int updatedAtMs;

  const UnreadRecord({
    required this.count,
    required this.preview,
    required this.updatedAtMs,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'count': count,
        'preview': preview,
        'ts': updatedAtMs,
      };

  factory UnreadRecord.fromJson(Map<dynamic, dynamic> j) => UnreadRecord(
        count: (j['count'] as num?)?.toInt() ?? 0,
        preview: (j['preview'] as String?) ?? '',
        updatedAtMs: (j['ts'] as num?)?.toInt() ?? 0,
      );
}

class UnreadStore extends Service {
  UnreadStore(this._boxes);

  static const int _previewMax = 80;
  static const int _countCap = 999;

  final LocalBoxes _boxes;
  final _changes = StreamController<void>.broadcast();
  bool _closed = false;

  /// Fires after any record mutation (record/clear).
  Stream<void> get changes => _changes.stream;

  String _key(String epk, String roomId) => '$epk:$roomId';

  UnreadRecord? get(String epk, String roomId) {
    try {
      final v = _boxes.unreadBox().get(_key(epk, roomId));
      if (v is Map) return UnreadRecord.fromJson(v);
    } catch (_) {
      // Box not open (pre-init) — treat as empty.
    }
    return null;
  }

  /// Record one completed agent message for (epk, roomId).
  Future<void> record(String epk, String roomId, String preview) async {
    if (_closed) return;
    try {
      final box = _boxes.unreadBox();
      final key = _key(epk, roomId);
      final existing = box.get(key);
      final prev = existing is Map ? UnreadRecord.fromJson(existing) : null;
      final text = preview.length <= _previewMax
          ? preview
          : preview.substring(0, _previewMax);
      final nextCount = (prev?.count ?? 0) + 1;
      final rec = UnreadRecord(
        count: nextCount > _countCap ? _countCap : nextCount,
        preview: text,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await box.put(key, rec.toJson());
      _changes.add(null);
    } catch (_) {
      // Persistence hiccup — the badge is best-effort.
    }
  }

  /// Clear (user opened the room).
  Future<void> clear(String epk, String roomId) async {
    if (_closed) return;
    try {
      final box = _boxes.unreadBox();
      if (box.get(_key(epk, roomId)) == null) return;
      await box.delete(_key(epk, roomId));
      _changes.add(null);
    } catch (_) {
      // best-effort
    }
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    await _changes.close();
  }
}
