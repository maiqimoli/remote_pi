// Plan/125 — per-(epk, room) composer draft, durable across room switches
// and process death. Small strings in a dedicated Hive box; empty text
// deletes the key. No debounce: a kill within a second must not lose the
// last line the user typed.

import 'dart:async';

import 'package:app/data/local/boxes.dart';
import 'package:app/domain/contracts/service.dart';
import 'package:hive/hive.dart';

class DraftStore extends Service {
  DraftStore(this._boxes);

  final LocalBoxes _boxes;

  Box<dynamic> get _box => _boxes.draftBox();

  String _key(String epk, String room) => '$epk:$room';

  /// Synchronous read of an already-open box. Null when the box is not open
  /// yet (bootstrap order) or the room has no saved draft.
  String? peek(String epk, String room) {
    try {
      final v = _box.get(_key(epk, room));
      if (v is String && v.isNotEmpty) return v;
    } catch (_) {
      // Box not open / read failure — treat as no draft; the composer starts
      // empty and the next save re-creates the key.
    }
    return null;
  }

  void save(String epk, String room, String text) {
    final key = _key(epk, room);
    if (text.isEmpty) {
      unawaited(_delete(key));
      return;
    }
    unawaited(_put(key, text));
  }

  Future<void> _put(String key, String text) async {
    try {
      await _box.put(key, text);
    } catch (_) {
      // Best-effort. The in-memory composer still holds the text for this
      // process; a failed write must not crash the input path.
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _box.delete(key);
    } catch (_) {}
  }
}
