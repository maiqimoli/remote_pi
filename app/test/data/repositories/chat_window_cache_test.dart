// Plan/125 — ChatWindowCache LRU + invalidate.

import 'package:app/data/repositories/chat_window_cache.dart';
import 'package:app/domain/session_state.dart';
import 'package:flutter_test/flutter_test.dart';

UserMsg _row(String id, String text) =>
    UserMsg(id: id, text: text, ts: DateTime.fromMillisecondsSinceEpoch(1));

void main() {
  test('peek returns the last window and refreshes LRU order', () {
    final cache = ChatWindowCache(capacity: 2);
    expect(cache.peek('a:main'), isNull);

    cache.put('a:main', [_row('u1', 'first')]);
    cache.put('b:main', [_row('u2', 'second')]);
    // Touch a:main so b:main becomes the LRU victim.
    expect((cache.peek('a:main')!.single as UserMsg).text, 'first');

    cache.put('c:main', [_row('u3', 'third')]);
    expect(cache.peek('b:main'), isNull, reason: 'evicted');
    expect((cache.peek('a:main')!.single as UserMsg).text, 'first');
    expect((cache.peek('c:main')!.single as UserMsg).text, 'third');
  });

  test('putting an empty window drops the key (wiped room)', () {
    final cache = ChatWindowCache();
    cache.put('a:main', [_row('u1', 'first')]);
    cache.put('a:main', const []);
    expect(cache.peek('a:main'), isNull);
  });

  test('invalidate drops the key so a cleared session cannot flash', () {
    final cache = ChatWindowCache();
    cache.put('a:main', [_row('u1', 'stale')]);
    cache.invalidate('a:main');
    expect(cache.peek('a:main'), isNull);
  });

  test('capacity is clamped to at least 1', () {
    final cache = ChatWindowCache(capacity: 0);
    cache.put('a:main', [_row('u1', 'first')]);
    cache.put('b:main', [_row('u2', 'second')]);
    expect(cache.peek('a:main'), isNull);
    expect(cache.peek('b:main'), isNotNull);
  });
}
