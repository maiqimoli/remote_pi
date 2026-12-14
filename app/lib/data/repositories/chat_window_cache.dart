// Plan/125 — in-process LRU of the last painted chat window per (epk, room).
//
// Switching back to a recently viewed chat used to wait on Hive box open +
// the first SessionReadRepository publish before anything could paint (and
// the historyReady gate held rows back until the first sync snapshot).
// The cache stores the last list ChatViewModel actually painted so the
// constructor can seed it on the same frame the page is pushed.
//
// Memory-only by design: a cold app start still goes through the gate
// (the last window may be stale relative to the Pi). Invalidate on
// clearActiveSession so a wiped room does not flash old rows.

import 'package:app/domain/contracts/service.dart';
import 'package:app/domain/session_state.dart';

class ChatWindowCache extends Service {
  ChatWindowCache({int capacity = 6}) : _capacity = capacity < 1 ? 1 : capacity;

  final int _capacity;
  final Map<String, List<ChatMessage>> _windows = {};

  /// Last painted window for [key], or null. Refreshes LRU order.
  List<ChatMessage>? peek(String key) {
    final hit = _windows.remove(key);
    if (hit == null) return null;
    _windows[key] = hit;
    return hit;
  }

  void put(String key, List<ChatMessage> messages) {
    if (messages.isEmpty) {
      _windows.remove(key);
      return;
    }
    _windows.remove(key);
    _windows[key] = List<ChatMessage>.unmodifiable(messages);
    while (_windows.length > _capacity) {
      _windows.remove(_windows.keys.first);
    }
  }

  void invalidate(String key) => _windows.remove(key);

  @override
  void dispose() {
    _windows.clear();
    super.dispose();
  }
}
