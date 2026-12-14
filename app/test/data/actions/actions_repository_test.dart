// Plan/28 Wave C — ActionsRepository unit tests.
//
// Covers id correlation between ClientMessage sends and the matching
// `action_ok` / `action_error` / `models_list` replies, plus the
// disconnect / timeout / caching paths.

import 'dart:async';

import 'package:fake_async/fake_async.dart';

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeChannel implements IChannel, IControlLink {
  @override
  Stream<BackgroundMessage> get backgroundMessages => const Stream.empty();

  final _ctrl = StreamController<ServerMessage>.broadcast();
  final _controlCtrl = StreamController<ControlInbound>.broadcast();
  final List<ClientMessage> sent = [];

  @override
  Stream<ServerMessage> get serverMessages => _ctrl.stream;

  @override
  Stream<ControlInbound> get controlFrames => _controlCtrl.stream;

  @override
  Future<void> send(ClientMessage msg) async {
    sent.add(msg);
  }

  @override
  void sendControl(Map<String, dynamic> json) {}

  @override
  Future<void> close() async {
    await _ctrl.close();
    await _controlCtrl.close();
  }

  void push(ServerMessage m) => _ctrl.add(m);
  void pushControl(ControlInbound m) => _controlCtrl.add(m);
}

class _FakeStorage extends PairingStorage {
  @override
  Future<List<PeerRecord>> listPeers() async => const [];
}

Future<({ActionsRepository repo, ConnectionManager cm, _FakeChannel ch})>
_setup({Duration timeout = const Duration(seconds: 5)}) async {
  final ch = _FakeChannel();
  // emitDebounce: zero so rooms/presence updates flow synchronously
  // through the rooms stream and the ActionsRepository's reactive
  // hooks (cache invalidation, activeRoomMeta) see them without
  // having to wait for the 50ms debounce window.
  final cm = ConnectionManager(
    factory: (_, _) async => ch,
    storage: _FakeStorage(),
    emitDebounce: Duration.zero,
  );
  final repo = ActionsRepository(cm, timeout: timeout);
  cm.adopt(
    ch,
    const PeerRecord(
      remoteEpk: 'epk_actions',
      sessionName: 'pi',
      relayUrl: 'ws://localhost',
      pairedAt: '2026-01-01T00:00:00Z',
    ),
  );
  // Let the StatusOnline emit propagate into the repo.
  await Future<void>.delayed(const Duration(milliseconds: 5));
  return (repo: repo, cm: cm, ch: ch);
}

/// Room snapshots go through a `Timer(Duration.zero)` debounce plus a
/// broadcast microtask even when `emitDebounce` is zero, so a fixed
/// sleep loses that race on a cold isolate. Poll the observable state
/// instead (mirrors `waitForCond` in home_viewmodel_test.dart).
Future<void> waitForCond(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!cond() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  group('catalogue freshness controlled clock', () {
    test(
      '30s expiry and failures do not renew freshness; timeout releases flight',
      () {
        fakeAsync((time) {
          final ch = _FakeChannel();
          final cm = ConnectionManager(
            factory: (_, _) async => ch,
            storage: _FakeStorage(),
            emitDebounce: Duration.zero,
          );
          cm.adopt(
            ch,
            const PeerRecord(
              remoteEpk: 'A',
              sessionName: 'pi',
              relayUrl: 'ws://localhost',
              pairedAt: '2026-01-01',
            ),
          );
          time.flushMicrotasks();
          final repo = ActionsRepository(
            cm,
            now: time.getClock(DateTime(2026)).now,
          );
          const a = WireModel(
            id: 'a',
            provider: 'p',
            name: 'Alpha',
            reasoning: false,
            contextWindow: 100,
          );
          ModelsCatalogue? result;
          repo.listModels().then((cat) {
            result = cat;
          });
          time.flushMicrotasks();
          ch.push(
            ModelsList(
              inReplyTo: ch.sent.whereType<ListModels>().last.id,
              models: const [a],
              current: a,
            ),
          );
          time.flushMicrotasks();
          time.elapse(const Duration(seconds: 29));
          repo.listModels().then((cat) => expect(cat, same(result)));
          time.flushMicrotasks();
          expect(ch.sent.whereType<ListModels>(), hasLength(1));
          time.elapse(const Duration(seconds: 1));
          Object? failure;
          repo.listModels().then(
            (_) {},
            onError: (Object e) {
              failure = e;
            },
          );
          time.flushMicrotasks();
          time.elapse(const Duration(seconds: 15));
          time.flushMicrotasks();
          expect(failure, isA<ActionFailure>());
          expect(repo.cachedModels, same(result));
          repo.listModels().then(
            (_) {},
            onError: (Object e) {
              failure = e;
            },
          );
          time.flushMicrotasks();
          expect(ch.sent.whereType<ListModels>(), hasLength(3));
          time.elapse(const Duration(seconds: 15));
          expect((failure as ActionFailure).message, 'timeout');
          repo.listModels().then((_) {});
          time.flushMicrotasks();
          final retry = ch.sent.whereType<ListModels>().last;
          ch.push(ModelsList(inReplyTo: retry.id, models: const []));
          time.flushMicrotasks();
          expect(repo.cachedModels!.models, isEmpty);
          repo.dispose();
          cm.dispose();
          time.flushMicrotasks();
          expect(time.pendingTimers, isEmpty);
        });
      },
    );

    test(
      'peer and same-peer connection epochs reject old replies; offline cannot use cache as fresh',
      () {
        fakeAsync((time) {
          final ch = _FakeChannel();
          final cm = ConnectionManager(
            factory: (_, _) async => ch,
            storage: _FakeStorage(),
            emitDebounce: Duration.zero,
          );
          const peer = PeerRecord(
            remoteEpk: 'A',
            sessionName: 'pi',
            relayUrl: 'ws://localhost',
            pairedAt: '2026-01-01',
          );
          cm.adopt(ch, peer);
          time.flushMicrotasks();
          final repo = ActionsRepository(cm);
          Object? failure;
          repo.listModels().then(
            (_) {},
            onError: (Object e) {
              failure = e;
            },
          );
          time.flushMicrotasks();
          final old = ch.sent.whereType<ListModels>().last;
          final nextChannel = _FakeChannel();
          cm.adopt(nextChannel, peer);
          time.flushMicrotasks();
          expect(failure, isA<ActionFailure>());
          expect(repo.cachedModels, isNull);
          // The old channel has been closed by the real adopt ordering, so no
          // impossible old-channel push. Correlation rejects the stale id even
          // if replayed on the newly subscribed channel.
          nextChannel.push(ModelsList(inReplyTo: old.id, models: const []));
          time.flushMicrotasks();
          expect(repo.cachedModels, isNull);
          repo.listModels().then((_) {});
          time.flushMicrotasks();
          nextChannel.push(
            ModelsList(
              inReplyTo: nextChannel.sent.whereType<ListModels>().last.id,
              models: const [],
            ),
          );
          time.flushMicrotasks();
          expect(repo.cachedModels, isNotNull);
          final third = _FakeChannel();
          cm.adopt(
            third,
            const PeerRecord(
              remoteEpk: 'B',
              sessionName: 'pi',
              relayUrl: 'ws://localhost',
              pairedAt: '2026-01-01',
            ),
          );
          time.flushMicrotasks();
          expect(repo.cachedModels, isNull);
          repo.listModels().then(
            (_) {},
            onError: (Object e) {
              failure = e;
            },
          );
          time.flushMicrotasks();
          unawaited(cm.disconnect());
          time.flushMicrotasks();
          repo.listModels().then(
            (_) {},
            onError: (Object e) {
              failure = e;
            },
          );
          time.flushMicrotasks();
          expect((failure as ActionFailure).message, 'offline');
          repo.dispose();
          cm.dispose();
          time.elapse(Duration.zero);
          time.flushMicrotasks();
          expect(time.pendingTimers, isEmpty);
        });
      },
    );
  });
  group('catalogue ownership regressions', () {
    test('forced requests share one flight', () {
      fakeAsync((time) {
        final ch = _FakeChannel();
        final cm = ConnectionManager(
          factory: (_, _) async => ch,
          storage: _FakeStorage(),
          emitDebounce: Duration.zero,
        );
        cm.adopt(
          ch,
          const PeerRecord(
            remoteEpk: 'A',
            sessionName: 'pi',
            relayUrl: 'ws://localhost',
            pairedAt: '2026-01-01',
          ),
        );
        time.flushMicrotasks();
        final repo = ActionsRepository(cm);
        final first = repo.listModels(forceRefresh: true);
        final second = repo.listModels(forceRefresh: true);
        time.flushMicrotasks();
        final requests = ch.sent.whereType<ListModels>().toList();
        expect(requests, hasLength(1));
        ch.push(ModelsList(inReplyTo: requests.first.id, models: const []));
        first.then((cat) => expect(cat.models, isEmpty));
        second.then((cat) => expect(cat.models, isEmpty));
        time.flushMicrotasks();
        repo.dispose();
        cm.dispose();
        time.flushMicrotasks();
        expect(time.pendingTimers, isEmpty);
      });
    });
    test('same-channel room switch rejects late catalogue', () {
      fakeAsync((time) {
        final ch = _FakeChannel();
        final cm = ConnectionManager(
          factory: (_, _) async => ch,
          storage: _FakeStorage(),
          emitDebounce: Duration.zero,
        );
        cm.adopt(
          ch,
          const PeerRecord(
            remoteEpk: 'A',
            sessionName: 'pi',
            relayUrl: 'ws://localhost',
            pairedAt: '2026-01-01',
          ),
        );
        time.flushMicrotasks();
        final repo = ActionsRepository(cm);
        Object? failure;
        repo.listModels().then(
          (_) {},
          onError: (Object e) {
            failure = e;
          },
        );
        time.flushMicrotasks();
        final old = ch.sent.whereType<ListModels>().single;
        cm.switchRoom('other');
        time.flushMicrotasks();
        ch.push(ModelsList(inReplyTo: old.id, models: const []));
        time.flushMicrotasks();
        expect(failure, isA<ActionFailure>());
        final next = repo.listModels();
        time.flushMicrotasks();
        final requests = ch.sent.whereType<ListModels>().toList();
        expect(requests, hasLength(2));
        ch.push(ModelsList(inReplyTo: requests.last.id, models: const []));
        next.then((_) {});
        time.flushMicrotasks();
        repo.dispose();
        cm.dispose();
        time.flushMicrotasks();
        expect(time.pendingTimers, isEmpty);
      });
    });
  });
  group('ActionsRepository — typed action dispatch', () {
    test('compact() resolves on action_ok with matching id', () async {
      final s = await _setup();
      final future = s.repo.compact();
      // Let the send complete so we can fish the id out.
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.single as SessionCompact;
      s.ch.push(
        ActionOk(
          inReplyTo: sent.id,
          action: ActionName.sessionCompact,
          rawAction: 'session_compact',
        ),
      );
      await future; // completes without throwing
      s.cm.dispose();
    });

    test('compact() throws ActionFailure on action_error', () async {
      final s = await _setup();
      final future = s.repo.compact();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.single as SessionCompact;
      s.ch.push(
        ActionError(
          inReplyTo: sent.id,
          action: ActionName.sessionCompact,
          rawAction: 'session_compact',
          error: 'compact unavailable',
        ),
      );
      expect(
        () => future,
        throwsA(
          isA<ActionFailure>().having(
            (e) => e.message,
            'message',
            contains('compact unavailable'),
          ),
        ),
      );
      s.cm.dispose();
    });

    test('newSession() sends session_new', () async {
      final s = await _setup();
      final future = s.repo.newSession();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.single as SessionNew;
      expect(sent.toJson()['type'], 'session_new');
      s.ch.push(
        ActionOk(
          inReplyTo: sent.id,
          action: ActionName.sessionNew,
          rawAction: 'session_new',
        ),
      );
      await future;
      s.cm.dispose();
    });

    test('setModel(provider, modelId) sends model_set', () async {
      final s = await _setup();
      final future = s.repo.setModel('anthropic', 'claude-opus-4-7');
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.single as ModelSet;
      expect(sent.provider, 'anthropic');
      expect(sent.modelId, 'claude-opus-4-7');
      s.ch.push(
        ActionOk(
          inReplyTo: sent.id,
          action: ActionName.modelSet,
          rawAction: 'model_set',
        ),
      );
      await future;
      s.cm.dispose();
    });

    test('setThinking(level) sends thinking_set with wire string', () async {
      final s = await _setup();
      final future = s.repo.setThinking(ThinkingLevel.high);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.single as ThinkingSet;
      expect(sent.level, ThinkingLevel.high);
      expect(sent.toJson()['level'], 'high');
      s.ch.push(
        ActionOk(
          inReplyTo: sent.id,
          action: ActionName.thinkingSet,
          rawAction: 'thinking_set',
        ),
      );
      await future;
      s.cm.dispose();
    });
  });

  group('ActionsRepository — models catalogue', () {
    test('listModels() returns parsed wire models + current', () async {
      final s = await _setup();
      final future = s.repo.listModels();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.single as ListModels;
      const opus = WireModel(
        id: 'claude-opus-4-7',
        name: 'Claude Opus 4.7',
        provider: 'anthropic',
        reasoning: true,
        contextWindow: 200000,
      );
      const sonnet = WireModel(
        id: 'claude-sonnet-4-6',
        name: 'Claude Sonnet 4.6',
        provider: 'anthropic',
        reasoning: false,
        contextWindow: 200000,
      );
      s.ch.push(
        ModelsList(
          inReplyTo: sent.id,
          models: const [opus, sonnet],
          current: opus,
        ),
      );
      final result = await future;
      expect(result.models, [opus, sonnet]);
      expect(result.current, opus);
      s.cm.dispose();
    });

    test(
      'listModels() caches by session and short-circuits second call',
      () async {
        final s = await _setup();
        final firstFuture = s.repo.listModels();
        await Future<void>.delayed(const Duration(milliseconds: 1));
        final sent = s.ch.sent.single as ListModels;
        const m = WireModel(
          id: 'gpt-4o',
          name: 'GPT-4o',
          provider: 'openai',
          reasoning: false,
          contextWindow: 128000,
        );
        s.ch.push(
          ModelsList(inReplyTo: sent.id, models: const [m], current: m),
        );
        await firstFuture;
        // Second call should NOT send another list_models.
        final second = await s.repo.listModels();
        expect(s.ch.sent.whereType<ListModels>().length, 1);
        expect(second.models.single, m);
        s.cm.dispose();
      },
    );

    test('listModels(forceRefresh: true) bypasses cache', () async {
      final s = await _setup();
      final firstFuture = s.repo.listModels();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final firstSent = s.ch.sent.single as ListModels;
      s.ch.push(ModelsList(inReplyTo: firstSent.id, models: const []));
      await firstFuture;

      final secondFuture = s.repo.listModels(forceRefresh: true);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final secondSent = s.ch.sent.whereType<ListModels>().last;
      expect(secondSent.id, isNot(firstSent.id));
      s.ch.push(ModelsList(inReplyTo: secondSent.id, models: const []));
      await secondFuture;
      s.cm.dispose();
    });

    test('setModel invalidates the models cache', () async {
      final s = await _setup();
      // Prime the cache.
      final firstList = s.repo.listModels();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final firstSent = s.ch.sent.single as ListModels;
      s.ch.push(ModelsList(inReplyTo: firstSent.id, models: const []));
      await firstList;

      // Switch model — should drop the cache entry.
      final setModelFuture = s.repo.setModel('openai', 'gpt-4o');
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final modelSet = s.ch.sent.whereType<ModelSet>().single;
      s.ch.push(
        ActionOk(
          inReplyTo: modelSet.id,
          action: ActionName.modelSet,
          rawAction: 'model_set',
        ),
      );
      await setModelFuture;

      // Next listModels triggers a fresh round-trip.
      final secondList = s.repo.listModels();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(s.ch.sent.whereType<ListModels>().length, 2);
      final secondSent = s.ch.sent.whereType<ListModels>().last;
      s.ch.push(ModelsList(inReplyTo: secondSent.id, models: const []));
      await secondList;
      s.cm.dispose();
    });
  });

  group('ActionsRepository — failure modes', () {
    test('compact() throws "offline" when no channel adopted yet', () async {
      final ch = _FakeChannel();
      final cm = ConnectionManager(
        factory: (_, _) async => ch,
        storage: _FakeStorage(),
      );
      final repo = ActionsRepository(cm);
      // No adopt — status is StatusNoPeer.
      expect(
        () => repo.compact(),
        throwsA(
          isA<ActionFailure>().having((e) => e.message, 'message', 'offline'),
        ),
      );
      repo.dispose();
      cm.dispose();
    });

    test('pending action fails with "disconnected" on channel drop', () async {
      final s = await _setup();
      final future = s.repo.compact();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await s.cm.disconnect();
      expect(
        () => future,
        throwsA(
          isA<ActionFailure>().having(
            (e) => e.message,
            'message',
            'disconnected',
          ),
        ),
      );
      s.cm.dispose();
    });

    test('pending action times out when no reply arrives', () async {
      final s = await _setup(timeout: const Duration(milliseconds: 30));
      final future = s.repo.compact();
      expect(
        () => future,
        throwsA(
          isA<ActionFailure>().having((e) => e.message, 'message', 'timeout'),
        ),
      );
      s.cm.dispose();
    });

    test(
      'external room_meta_updated with new model invalidates listModels cache',
      () async {
        final s = await _setup();
        // Prime the cache.
        final firstFuture = s.repo.listModels();
        await waitForCond(
          () => s.ch.sent.whereType<ListModels>().isNotEmpty,
        );
        final firstSent = s.ch.sent.whereType<ListModels>().single;
        const opus = WireModel(
          id: 'claude-opus-4-7',
          name: 'Claude Opus 4.7',
          provider: 'anthropic',
          reasoning: true,
          contextWindow: 200000,
        );
        s.ch.push(
          ModelsList(
            inReplyTo: firstSent.id,
            models: const [opus],
            current: opus,
          ),
        );
        await firstFuture;

        // Cached: second listModels returns cached, no network call.
        await s.repo.listModels();
        expect(s.ch.sent.whereType<ListModels>().length, 1);

        // Seed a RoomAnnounced + RoomMetaUpdated to simulate external
        // model switch. The ConnectionManager broadcasts roomsStream
        // and the ActionsRepository should drop the cache.
        s.ch.pushControl(
          const RoomAnnounced(
            peer: 'epk_actions',
            roomId: 'main',
            startedAt: 1,
            model: 'claude-opus-4-7',
          ),
        );
        // Wait for the announced model to land before switching it, so the
        // repository really sees `opus -> gpt-4o` instead of one merged
        // emission with no previous knowledge to compare against.
        await waitForCond(
          () => s.repo.activeRoomMeta.model == 'claude-opus-4-7',
        );
        s.ch.pushControl(
          const RoomMetaUpdated(
            peer: 'epk_actions',
            roomId: 'main',
            model: 'gpt-4o',
            hasModel: true,
            hasThinking: false,
          ),
        );
        await waitForCond(() => s.repo.activeRoomMeta.model == 'gpt-4o');

        // Cache should be busted: third listModels triggers a fresh
        // network call.
        final third = s.repo.listModels();
        await waitForCond(
          () => s.ch.sent.whereType<ListModels>().length >= 2,
        );
        final newSends = s.ch.sent.whereType<ListModels>().toList();
        expect(
          newSends.length,
          2,
          reason: 'external model change must invalidate cache',
        );
        s.ch.push(ModelsList(inReplyTo: newSends.last.id, models: const []));
        await third;

        s.cm.dispose();
      },
    );

    test('activeRoomMeta stream forwards model and thinking', () async {
      final s = await _setup();
      final received = <ActiveRoomMeta>[];
      final sub = s.repo.activeRoomMetaStream.listen(received.add);

      s.ch.pushControl(
        const RoomAnnounced(
          peer: 'epk_actions',
          roomId: 'main',
          startedAt: 1,
          model: 'claude-opus-4-7',
          thinking: ThinkingLevel.high,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(received, isNotEmpty);
      final last = received.last;
      expect(last.model, 'claude-opus-4-7');
      expect(last.thinking, ThinkingLevel.high);
      expect(last.peerEpk, 'epk_actions');
      expect(s.repo.activeRoomMeta.thinking, ThinkingLevel.high);

      await sub.cancel();
      s.cm.dispose();
    });

    test(
      'switchRoom (same peer, different cwd) refreshes activeRoomMeta — '
      'fixes the Quick Actions sheet showing the previous chat model',
      () async {
        final s = await _setup();
        // Two cwd-rooms on the same Mac, different models.
        s.ch.pushControl(
          const RoomAnnounced(
            peer: 'epk_actions',
            roomId: 'main',
            startedAt: 1,
            model: 'model-A',
          ),
        );
        s.ch.pushControl(
          const RoomAnnounced(
            peer: 'epk_actions',
            roomId: 'work',
            startedAt: 2,
            model: 'model-B',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        // Active room is 'main' (the bound default) → model-A.
        expect(s.repo.activeRoomMeta.model, 'model-A');

        // User opens the 'work' cwd chat → ChatViewModel calls switchRoom.
        s.cm.switchRoom('work');
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(
          s.repo.activeRoomMeta.model,
          'model-B',
          reason: 'meta must follow the active room, not stay on chat 1',
        );
        expect(s.repo.activeRoomMeta.roomId, 'work');
        s.cm.dispose();
      },
    );

    test('replies with unknown id are ignored', () async {
      final s = await _setup();
      s.ch.push(
        ActionOk(
          inReplyTo: 'never-sent',
          action: ActionName.sessionCompact,
          rawAction: 'session_compact',
        ),
      );
      // Real compact still works afterwards.
      final future = s.repo.compact();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final sent = s.ch.sent.whereType<SessionCompact>().single;
      s.ch.push(
        ActionOk(
          inReplyTo: sent.id,
          action: ActionName.sessionCompact,
          rawAction: 'session_compact',
        ),
      );
      await future;
      s.cm.dispose();
    });
  });
}
