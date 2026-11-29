// Plan/31 — read-only projection of the active session's rows + runtime.
// NO channel dependency: it only reads the DB and watches it. Projection is
// INCREMENTAL — it reads only affected keys rather than re-reading the
// whole box (Risk 1 / #defaults). Snapshot replay publishes once at the end.

import 'dart:async';

import 'package:app/data/local/boxes.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/local/records/runtime_record.dart';
import 'package:app/domain/contracts/repository.dart';
import 'package:hive/hive.dart' show Box, BoxEvent;

class SessionReadRepository extends Repository {
  SessionReadRepository(this._boxes);

  final LocalBoxes _boxes;

  /// Reactive ordered message list for `(epk, roomId)`. Emits the current
  /// snapshot on listen, then updates for live changes and completed snapshot
  /// replays. Opening errors end the stream; cancel does not wait for I/O.
  Stream<List<MessageRecord>> watchMessages(String epk, String roomId) {
    final byKey = <int, (Object, MessageRecord)>{};
    StreamSubscription<BoxEvent>? sub;
    StreamSubscription<MessageBoxReplay>? replays;
    StreamController<Object>? input;
    StreamSubscription<Object?>? projection;
    var cancelled = false;
    late final StreamController<List<MessageRecord>> controller;
    controller = StreamController<List<MessageRecord>>(
      onListen: () async {
        final box = await Future<Box<dynamic>?>.sync(
          () => _boxes.msgsBox(epk, roomId),
        ).onError((Object error, StackTrace stack) {
          if (!cancelled) {
            controller.addError(error, stack);
            unawaited(controller.close());
          }
          return null;
        });
        // The open may finish after this chat was disposed. Do not even read
        // a snapshot or create a Hive subscription for a canceled consumer.
        if (cancelled || box == null) return;
        bool refresh(int key, {bool deleted = false, bool force = false}) {
          final Object? raw = deleted ? null : box.get(key);
          if (raw == null) return byKey.remove(key) != null;
          if (!force && identical(byKey[key]?.$1, raw)) return false;
          byKey[key] = (raw, MessageRecord.fromJson(_coerce(raw)));
          return true;
        }

        void publish() => controller.add(_sorted(byKey));
        for (final k in box.keys) {
          refresh((k as num).toInt());
        }
        publish();
        final boxName = LocalBoxes.msgsBoxName(epk, roomId).toLowerCase();
        final changes = input = StreamController<Object>(sync: true);
        projection = changes.stream
            .asyncMap<Object?>((event) {
              return event is BoxEvent
                  ? MessageBoxReplay.ordinaryEvent(boxName, event)
                  : event;
            })
            .listen((event) {
              if (cancelled) return;
              switch (event) {
                case BoxEvent(:final key, :final deleted):
                  // Ordinary writes (even in this room during replay) keep their
                  // incremental read and publication. No replay key scan here.
                  refresh((key as num).toInt(), deleted: deleted, force: true);
                  publish();
                case MessageBoxReplay(:final keys):
                  // Read each touched key from committed storage once; a failed
                  // write may have rolled back and not changed the projection.
                  var changed = false;
                  for (final key in keys) {
                    if (refresh(key)) changed = true;
                  }
                  if (changed) publish();
              }
            });
        sub = box.watch().listen(changes.add);
        replays = MessageBoxReplay.completions(epk, roomId).listen(changes.add);
      },
      onCancel: () async {
        cancelled = true;
        final attached = sub;
        sub = null;
        try {
          await Future.wait<void>([
            if (attached != null) attached.cancel(),
            if (replays != null) replays!.cancel(),
            if (projection != null) projection!.cancel(),
          ]);
        } finally {
          if (input case final changes?) unawaited(changes.close());
        }
      },
    );
    return controller.stream;
  }

  /// Reactive volatile runtime (connection/presence) for `(epk, roomId)`.
  Stream<RuntimeRecord> watchRuntime(String epk, String roomId) {
    final box = _boxes.runtimeBox();
    final key = LocalBoxes.sessionKey(epk, roomId);
    RuntimeRecord read() {
      final raw = box.get(key);
      return raw is Map
          ? RuntimeRecord.fromJson(raw.cast<String, dynamic>())
          : const RuntimeRecord();
    }

    StreamSubscription? sub;
    late final StreamController<RuntimeRecord> controller;
    controller = StreamController<RuntimeRecord>(
      onListen: () {
        if (!controller.isClosed) controller.add(read());
        sub = box.watch(key: key).listen((_) {
          if (!controller.isClosed) controller.add(read());
        });
      },
      onCancel: () async {
        await sub?.cancel();
      },
    );
    return controller.stream;
  }

  static List<MessageRecord> _sorted(Map<int, (Object, MessageRecord)> byKey) {
    final keys = byKey.keys.toList()..sort();
    return [for (final k in keys) byKey[k]!.$2];
  }

  static Map<String, dynamic> _coerce(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return raw.cast<String, dynamic>();
    return <String, dynamic>{};
  }
}
