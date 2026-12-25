// Plan/31 — SyncService: the SINGLE writer of the local SSOT.
//
// Consumes the channel (ConnectionManager status + PeerChannel
// serverMessages) and writes row-granular records to Hive (v2 boxes). The UI
// never touches this stream — it reads the DB via the read repositories.
//
// Streaming is the ONE exception to SSOT (#7): AgentChunk deltas are coalesced
// into an in-memory Stream<StreamingMessage?> and NEVER written to the DB; only
// the finalized message lands in the box on `agent_done`.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:app/data/local/boxes.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/local/records/runtime_record.dart';
import 'package:app/data/local/records/session_index_record.dart';
import 'package:app/data/provider_failure_detail.dart';
import 'package:app/data/sync/sync_events.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/epk_encoding.dart';
import 'package:app/domain/contracts/service.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/protocol/uuid7.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart' show HiveError;

enum _WorkingEvidence { none, echoed, started, progressing }

typedef _ProviderAttempt = ({String id, int order});

typedef TaskProgressView = ({
  String peer,
  String room,
  List<TaskProgressRun> runs,
  bool disconnected,
});

class SyncService extends Service {
  final ConnectionManager _conn;
  final LocalBoxes _boxes;

  /// LOCAL(20261113-4): durable unread badge store (per epk+room).
  final UnreadStore _unread;

  /// Item 4 enhancement — archived-session mute. Nullable: tests construct
  /// SyncService without prefs and keep the old behavior (always badge).
  final Preferences? _prefs;

  // LOCAL(20261113-5): history-truncation flags, keyed '<epk>:<room>'.
  final Set<String> _truncatedRooms = {};
  final StreamController<String?> _truncatedController =
      StreamController<String?>.broadcast();

  // LOCAL(20261213-1): rooms whose snapshot has been applied at least once
  // in this process. ChatPage holds the cached rows back until then, so a
  // stale local window never flashes on open.
  final Set<String> _historyAppliedRooms = {};
  final StreamController<String?> _historyAppliedController =
      StreamController<String?>.broadcast();

  StreamSubscription<ConnectionStatus>? _connSub;
  StreamSubscription<ServerMessage>? _msgSub;
  StreamSubscription<BackgroundMessage>? _bgSub;
  // LOCAL(20261113-11): channel the current subs are bound to — identity
  // gate so status flaps don't tear down (and don't stack) subscriptions.
  IChannel? _subscribedChannel;

  /// LOCAL(20261113-9): live-turn body buffers for the background badge —
  /// key `<epk>:<room>` → (in_reply_to → body text). Filled by agent_chunk,
  /// consumed (and removed) by the closing agent_done.
  final Map<String, Map<String, StringBuffer>> _bgTurnBuffers = {};
  StreamSubscription<Map<String, List<RoomInfo>>>? _roomsSub;
  StreamSubscription<({String peer, String roomId, bool working})>?
  _roomWorkingSub;
  StreamSubscription<Map<String, PresenceState>>? _presenceSub;
  StreamSubscription<({String peer, String roomId, int before})>? _modelSub;

  // Only live evidence can grant the bottom failure notice. This state is
  // independent of Plan 107's working flag and is never seeded from history.
  final _providerFailureChanges = StreamController<void>.broadcast();
  int _providerEpoch = 0;
  int _providerModelCutoff = 0;
  final _seenProviderPrompts = <String>{};
  final _providerDispatchOrders = <String, int>{};
  String? _lastDispatchedPrompt;
  _ProviderAttempt? _unconfirmedProviderSend;
  _ProviderAttempt? _openProviderAttempt;
  ({String id, int attemptOrder})? _currentProviderNotice;

  Stream<void> get providerFailureChanges => _providerFailureChanges.stream;
  String? get currentProviderFailureId => _currentProviderNotice?.id;

  int? get _liveProviderEpoch =>
      _activeEpk != null &&
          _activeEpk == _conn.activePeer?.remoteEpk &&
          _activeRoomId == _conn.activeRoomId &&
          _conn.channel != null &&
          identical(_conn.channel, _subscribedChannel)
      ? _providerEpoch
      : null;

  void _setProviderFailure(({String id, int attemptOrder})? failure) {
    if (_currentProviderNotice == failure || _providerFailureChanges.isClosed) {
      return;
    }
    _currentProviderNotice = failure;
    _providerFailureChanges.add(null);
  }

  void _resetProviderAttempt() {
    _providerEpoch++;
    _providerModelCutoff = 0;
    _providerDispatchOrders.clear();
    _lastDispatchedPrompt = null;
    _unconfirmedProviderSend = null;
    _openProviderAttempt = null;
    _setProviderFailure(null);
  }

  void _finishProviderAttempt(String id) {
    final epoch = _liveProviderEpoch;
    if (epoch == null) return;
    // Queue with the echo and error writes so frames in one burst retain order.
    unawaited(
      _enqueue(() async {
        if (_liveProviderEpoch != epoch) return;
        if (_unconfirmedProviderSend?.id == id &&
            _seenProviderPrompts.add(id)) {
          // A correlated terminal event also proves our own send reached Pi.
          _unconfirmedProviderSend = null;
          _openProviderAttempt = null;
          _setProviderFailure(null);
        } else if (_openProviderAttempt?.id == id) {
          _openProviderAttempt = null;
        }
      }),
    );
  }

  void _onRoomModelChange(({String peer, String roomId, int before}) change) {
    final epoch = _liveProviderEpoch;
    final peer = _activeEpk;
    if (epoch == null ||
        peer == null ||
        change.peer != toStandardB64(peer) ||
        change.roomId != _activeRoomId) {
      return;
    }
    unawaited(
      _enqueue(() async {
        final cutoff = change.before;
        if (_liveProviderEpoch != epoch || cutoff <= _providerModelCutoff) {
          return;
        }
        // The cutoff is the switch request/observed change, not its ACK or
        // the error's arrival. Keep dispatch orders for later local echoes.
        _providerModelCutoff = cutoff;
        final pending = _unconfirmedProviderSend;
        if (pending != null && pending.order < cutoff) {
          _unconfirmedProviderSend = null;
        }
        final open = _openProviderAttempt;
        if (open != null && open.order < cutoff) {
          _openProviderAttempt = null;
        }
        final failure = _currentProviderNotice;
        if (failure != null && failure.attemptOrder < cutoff) {
          _setProviderFailure(null);
        }
      }),
    );
  }

  // Active session being written (follows ConnectionManager).
  String? _activeEpk;
  String _activeRoomId = 'main';
  int _writerRevision = 0;

  // LOCAL(20261214-126): whether the app UI is actually in front of the user.
  // [_activeRoomId] only ever changes inside [activate], and pressing home
  // leaves the chat route mounted — so while away it still names the room on
  // screen. The [\_onBackgroundMessage] guard below used to read that as
  // "the open path owns these" and returned early for the open room's replies:
  // no unread badge, no broadcast, no notification (and zero '[msg-notif]'
  // logs, since the bridge was never called).
  bool _uiForeground = true;

  /// Driven by the app lifecycle (see AppRoot.didChangeAppLifecycleState).
  /// Coming back to the front also drops the badge raised for the room that
  /// stayed mounted while we were away — its replies are on screen on resume,
  /// and [activate] won't run again to clear it.
  void setUiForeground(bool value) {
    _uiForeground = value;
    // LOCAL(20261214-126): the WS demux classifies inbound frames by room
    // ("on-screen room" vs "background lane"), not by lifecycle. Without
    // telling the transport we are hidden, the room on screen keeps its
    // replies on the foreground queue — the background lane never fires, so
    // no unread badge and no notification. Forward the lifecycle state.
    try {
      (_conn.channel as dynamic).setUiForeground(value);
    } catch (_) {
      // Non-WS transports / test fakes don't demux — fine to ignore.
    }
    final epk = _activeEpk;
    if (value && epk != null) {
      // ignore: discarded_futures
      _unread.clear(epk, _activeRoomId);
    }
  }

  // In-memory dedupe + ordering for the active session's msgs box. Rebuilt on
  // [activate]. Key = `<role>:<id>` so a user msg and the assistant reply that
  // shares its id don't collide.
  final Map<String, int> _idToSeq = {};
  int _nextSeq = 0;
  bool _indexLoaded = false;

  // Serialise box mutations so concurrent async writes stay ordered.
  Future<void> _writeChain = Future<void>.value();

  /// LOCAL(20261113-5): true when the server told us this room's history
  /// was cut short (sync limit). ChatPage shows a banner.
  bool isTruncated(String epk, String room) =>
      _truncatedRooms.contains('$epk:$room');
  Stream<String?> get truncatedChanges => _truncatedController.stream;

  /// LOCAL(20261213-1): true once a server snapshot has landed for this room
  /// in this process — the cached Hive rows can be trusted after that.
  bool hasAppliedHistory(String epk, String room) =>
      _historyAppliedRooms.contains('$epk:$room');
  Stream<String?> get historyAppliedChanges =>
      _historyAppliedController.stream;

  // Streaming — in-memory only (#7).
  final StringBuffer _chunkBuffer = StringBuffer();

  ///LOCAL(patch): reasoning deltas (kind:'thinking') buffered separately so
  /// the streaming bubble can render them as a distinct dark section.
  final StringBuffer _thinkingBuffer = StringBuffer();
  String _chunkReplyTo = '';
  Timer? _flushTimer;
  StreamingMessage? _streaming;
  final StreamController<StreamingMessage?> _streamingController =
      StreamController<StreamingMessage?>.broadcast();

  final StreamController<SessionEvent> _eventController =
      StreamController<SessionEvent>.broadcast();

  // Plan/57 — transient interactive extension prompts (ask_user via pi-ask).
  // Never persisted (live UI requests, not chat history); surfaced to the
  // ChatViewModel, which opens a full-screen modal.
  final StreamController<ExtensionUiRequest> _extensionUiController =
      StreamController<ExtensionUiRequest>.broadcast();

  // Plan/126 — background agent messages, for OS-level notifications when the
  // app is in the background and the room is not the active one. Never
  // persisted; unread accounting stays in [UnreadStore].
  final StreamController<BackgroundAgentMessage> _bgMsgController =
      StreamController<BackgroundAgentMessage>.broadcast();

  List<QueuedMsg> _queuedMessages = const [];
  final StreamController<List<QueuedMsg>> _queuedController =
      StreamController<List<QueuedMsg>>.broadcast();

  bool _pendingSyncRequest = false;
  Timer? _syncDebounce;

  // Whether the active session's agent is currently producing a reply. Spans
  // the WHOLE turn (send/echo → agent_done), not just the token-streaming
  // window — restoring the old broad "working" signal. Mirrored into the
  // session index (durable, for Home) and exposed in-memory (for the chat
  // pill, no box-key matching needed).
  bool _working = false;
  bool _roomMetaWorking = false;
  _WorkingEvidence _workingEvidence = _WorkingEvidence.none;
  // Id of the user message the in-flight reply is answering — the `cancel`
  // target while working. Null when idle.
  String? _workingReplyTo;
  String? _deliveryReplyTo;
  String? _unseededFailureTurnId;
  final StreamController<bool> _workingController =
      StreamController<bool>.broadcast();

  // Plan/32 safety net — if the relay never echoes a sent message back, the
  // optimistic `pending:true` bubble would spin forever. After this window we
  // remove the bubble SILENTLY (no "failed" state, no spinner). The real fix
  // lives in the relay; this is the app-side backstop. Per-message (`id`)
  // timers are armed only when a send is actually attempted online, and
  // cancelled on echo, user-cancel, session switch, and dispose.
  final Duration pendingSendTimeout;
  final Map<String, Timer> _pendingSendTimers = {};

  SyncService(
    this._conn,
    this._boxes,
    this._unread, {
    this.pendingSendTimeout = const Duration(seconds: 20),
    Preferences? prefs,
  }) : _prefs = prefs {
    _connSub = _conn.statusStream.listen(_onStatus);
    _roomsSub = _conn.roomsStream.listen((_) => _writeRuntime());
    _roomWorkingSub = _conn.roomWorkingUpdates.listen(_onRoomWorkingUpdate);
    _modelSub = _conn.roomModelChanges.listen(_onRoomModelChange);
    _presenceSub = _conn.presenceStream.listen((_) => _writeRuntime());
    _onStatus(_conn.status); // replay current
  }

  // ---------------------------------------------------------------------------
  // Public surface (commands + in-memory streams)
  // ---------------------------------------------------------------------------

  StreamingMessage? get streaming => _streaming;
  Stream<StreamingMessage?> get streamingStream => _streamingController.stream;
  Stream<SessionEvent> get events => _eventController.stream;

  /// Plan/57 — stream of interactive extension_ui_request prompts (ask_user
  /// via pi-ask). Transient: not written to the DB; the ChatViewModel renders
  /// a full-screen modal and replies via [respondExtensionUi].
  Stream<ExtensionUiRequest> get extensionUiRequestStream =>
      _extensionUiController.stream;

  /// Plan/126 — fires for agent messages arriving while the user is looking at
  /// another room (see [_onBackgroundMessage]). Consumed by the Android
  /// notification bridge; carries just enough to render a heads-up.
  Stream<BackgroundAgentMessage> get backgroundMessages =>
      _bgMsgController.stream;
  List<QueuedMsg> get queuedMessages => _queuedMessages;
  String? get queuedText =>
      _queuedMessages.isEmpty ? null : _queuedMessages.first.text;
  Stream<List<QueuedMsg>> get queuedStream => _queuedController.stream;

  /// True while the active session's agent is producing a reply (whole turn).
  bool get isWorking => _working;
  Stream<bool> get workingStream => _workingController.stream;

  /// `cancel` target for the in-flight reply (null when idle).
  String? get workingReplyTo => _workingReplyTo;

  String? get activeEpk => _activeEpk;
  String get activeRoomId => _activeRoomId;

  final _taskProgress = ValueNotifier<TaskProgressView?>(null);
  ValueListenable<TaskProgressView?> get taskProgress => _taskProgress;
  ({IChannel channel, int target, String id})? _taskProgressRequest;
  String? _taskProgressSession;
  int? _taskProgressHistoryStart;

  void _resetTaskProgress({bool disconnected = false}) {
    _taskProgressRequest = null;
    _taskProgressSession = null;
    final view = _taskProgress.value;
    if (disconnected &&
        view != null &&
        view.peer == _conn.activePeer?.remoteEpk &&
        view.room == _conn.activeRoomId) {
      if (!view.disconnected) {
        _taskProgress.value = (
          peer: view.peer,
          room: view.room,
          runs: view.runs,
          disconnected: true,
        );
      }
    } else {
      _taskProgress.value = null;
    }
  }

  bool _isTaskProgressTarget(IChannel channel) =>
      identical(channel, _conn.chatChannel) &&
      _activeEpk != null &&
      _activeEpk == _conn.activePeer?.remoteEpk &&
      _activeRoomId == _conn.activeRoomId;

  bool _isTaskProgressAttachment(IChannel channel) =>
      identical(channel, _taskProgressRequest?.channel) &&
      _taskProgressRequest?.target == _conn.chatTargetRevision &&
      _isTaskProgressTarget(channel);

  void _applyTaskProgress(TaskProgressSnapshot msg, IChannel channel) {
    if (!_isTaskProgressAttachment(channel) || msg.room != _activeRoomId) {
      return;
    }
    if (msg.inReplyTo != null) {
      // A correlated reply is consumed once. Replaying it must not overwrite
      // a newer live snapshot for this subscription.
      if (_taskProgressSession != null ||
          msg.inReplyTo != _taskProgressRequest?.id) {
        return;
      }
      _taskProgressSession = msg.sessionId;
    } else if (msg.sessionId != _taskProgressSession) {
      return;
    }

    // A confirmed empty room still supplies absence evidence for local task
    // dismissal expiry; null means there is no room snapshot to reconcile.
    final peer = _activeEpk!;
    final view = _taskProgress.value;
    if (view != null &&
        !view.disconnected &&
        view.peer == peer &&
        view.room == msg.room &&
        _sameTaskRuns(view.runs, msg.runs)) {
      return;
    }
    _taskProgress.value = (
      peer: peer,
      room: msg.room,
      runs: msg.runs,
      disconnected: false,
    );
  }

  static bool _sameTaskRuns(List<TaskProgressRun> a, List<TaskProgressRun> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].status != b[i].status ||
          !listEquals(a[i].stages, b[i].stages)) {
        return false;
      }
    }
    return true;
  }

  // session_new can be initiated by another owner. Existing history on the
  // active room announces the reset; it never supplies a task verdict or ID.
  void _observeTaskProgressSession(SessionHistory history, IChannel channel) {
    if (!_isTaskProgressAttachment(channel) || history.sessionStartedAt <= 0) {
      return;
    }
    final matched = history.inReplyTo == _taskProgressRequest?.id;
    final previous = _taskProgressHistoryStart;
    final started = history.sessionStartedAt;
    if (matched) {
      _taskProgressHistoryStart = started;
      if (previous != null && previous != started) {
        _taskProgress.value = null;
        // Normally this history arrives before the initial task reply.
        if (_taskProgressSession != null) requestSync();
      }
    } else if (previous != null &&
        started > previous &&
        history.eos &&
        history.events.isEmpty &&
        !history.truncated) {
      _taskProgressHistoryStart = started;
      _resetTaskProgress();
      requestSync();
    }
  }

  /// Bind the writer to a (peer, room). Opens the box and rebuilds the
  /// dedupe/seq index from it. Called by the chat when it mounts / switches
  /// rooms; also adopted automatically on the first StatusOnline.
  Future<void> activate(String epk, String roomId) async {
    final room = roomId.isEmpty ? 'main' : roomId;
    // LOCAL(20261113-9): opening a room consumes its badge — even on a
    // same-room re-activate (early return below) the unread store must be
    // cleared, otherwise the badge survives “open → back → open” loops.
    // A plain same-room reconnect (_onlineActivated) does NOT come through
    // here — only a real user open (ChatViewModel) or a peer switch does.
    // ignore: discarded_futures
    _unread.clear(epk, room);
    if (_activeEpk == epk && _activeRoomId == room && _indexLoaded) return;
    // Genuine session switch: drop the in-memory turn state so the
    // PREVIOUS session's streaming buffer + whole-turn working flag can't
    // bleed into the next chat (the bug where chat 2 looked "working"
    // because chat 1 was mid-turn). We deliberately do NOT clear the
    // durable session index — the previous room may still be running on
    // the Pi, and Home keeps showing it via the relay's per-room
    // `meta.working` broadcast.
    _resetTurnState();
    final revision = ++_writerRevision;
    _indexLoaded = false;
    if (_activeEpk != epk || _activeRoomId != room) {
      _resetTaskProgress();
      _taskProgressHistoryStart = null;
    }
    _activeEpk = epk;
    _activeRoomId = room;
    await _loadIndex();
    if (_writerRevision == revision) _writeRuntime();
  }

  /// Clears the in-memory streaming buffer + whole-turn working flag
  /// (emitting the cleared state so listeners update) WITHOUT touching the
  /// durable session index. Used on a session switch — see [activate].
  void _resetTurnState() {
    _resetProviderAttempt();
    _seenProviderPrompts.clear();
    _flushTimer?.cancel();
    _flushTimer = null;
    _chunkBuffer.clear();
    _chunkReplyTo = '';
    _workingReplyTo = null;
    _deliveryReplyTo = null;
    _unseededFailureTurnId = null;
    _roomMetaWorking = false;
    _workingEvidence = _WorkingEvidence.none;
    _setQueuedMessages(const []);
    // Session switch: the previous chat's in-flight sends are no longer ours
    // to confirm — drop their backstops so a stale timer can't fire later.
    _cancelAllSendTimers();
    if (_streaming != null) _emitStreaming(null);
    if (_working) {
      _working = false;
      if (!_workingController.isClosed) _workingController.add(false);
    }
  }

  bool canRetryIn(String epk, String roomId) =>
      _activeEpk == epk &&
      _activeRoomId == roomId &&
      _indexLoaded &&
      _conn.activePeer?.remoteEpk == epk &&
      _conn.activeRoomId == roomId &&
      _conn.channel != null &&
      _conn.isRoomLive(epk, roomId) &&
      !_conn.isRoomWorking(epk, roomId) &&
      !_working &&
      _streaming == null &&
      _queuedMessages.isEmpty;

  Future<void> retryMessage(
    UserMsg prompt,
    String epk,
    String roomId,
    bool Function() stillSelected,
  ) => _sendMessage(
    prompt.text,
    image: prompt.image,
    retry: (
      epk: epk,
      room: roomId,
      prompt: prompt,
      stillSelected: stillSelected,
    ),
  );

  Future<void> sendMessage(
    String text, {
    MessageImage? image,
    UserMessageStreamingBehavior? streamingBehavior,
  }) => _sendMessage(text, image: image, streamingBehavior: streamingBehavior);

  Future<void> _sendMessage(
    String text, {
    MessageImage? image,
    UserMessageStreamingBehavior? streamingBehavior,
    ({String epk, String room, UserMsg prompt, bool Function() stillSelected})?
    retry,
  }) async {
    final epk = _activeEpk;
    if (epk == null) throw const DraftSendRejected.sessionChanged();
    final room = _activeRoomId;
    final writer = _writerRevision;
    final target = _conn.chatTargetRevision;
    final ch = _conn.chatChannel;
    final id = _newId();
    final now = DateTime.now();
    final isSteer = streamingBehavior == UserMessageStreamingBehavior.steer;
    bool sameWriter() => writer == _writerRevision;
    bool sameTarget() =>
        sameWriter() &&
        target == _conn.chatTargetRevision &&
        identical(ch, _conn.chatChannel) &&
        _conn.activePeer?.remoteEpk == epk &&
        _conn.activeRoomId == room;
    bool retryStillValid() =>
        retry == null ||
        (sameTarget() &&
            retry.stillSelected() &&
            canRetryIn(retry.epk, retry.room));

    final message = UserMessage(
      id: id,
      text: text,
      streamingBehavior: streamingBehavior,
      images: image == null
          ? null
          : [WireImage(data: image.data, mime: image.mime)],
    );
    Future<void>? delivery;
    var saved = false;
    void rejectUnlessSaved() {
      if (!saved) throw const DraftSendRejected.localWrite();
      // Never tell the composer to re-submit a row already in history.
      debugPrint('[draft] could not update the saved delivery status');
    }

    try {
      await _enqueue(() async {
        if (!retryStillValid()) return;
        // The click owns this box even if activation changes while it opens.
        final box = await _boxes.msgsBox(epk, room);
        if (!retryStillValid()) return;
        if (retry != null) {
          final history = [
            for (final raw in box.values) MessageRecord.fromJson(_coerce(raw)),
          ]..sort((a, b) => a.seq.compareTo(b.seq));
          if (retryableLastUserMessage([
                for (final row in history) row.toChatMessage(),
              ]) !=
              retry.prompt) {
            return;
          }
        }
        // Do not consume or update another room's in-memory sequence index.
        final seq = sameWriter() && _indexLoaded
            ? _nextSeq
            : box.keys.fold<int>(
                0,
                (next, key) => math.max(next, (key as num).toInt() + 1),
              );
        final pending = ch != null && sameTarget();
        final row = MessageRecord(
          id: id,
          seq: seq,
          role: MsgRole.user,
          text: text,
          image: image,
          ts: now,
          pending: pending,
          steering: isSteer && pending,
          localOrigin: true,
          sendOutcome: pending ? null : UserMsgStatus.notSent,
        );
        await box.put(seq, row.toJson());
        saved = true;
        if (sameWriter() && _indexLoaded) {
          _idToSeq[_key(MsgRole.user, id)] = seq;
          _nextSeq = math.max(_nextSeq, seq + 1);
        }
        if (!pending) return;

        Future<void> settleOrigin(UserMsgStatus status) async {
          final raw = box.get(seq);
          if (raw == null) return;
          final current = MessageRecord.fromJson(_coerce(raw));
          if (current.id != id || !current.pending) return;
          await box.put(
            seq,
            current
                .copyWith(
                  pending: false,
                  sendOutcome: status,
                  steering: status == UserMsgStatus.notSent
                      ? false
                      : current.steering,
                )
                .toJson(),
          );
        }

        if (!sameTarget() || !retryStillValid()) {
          await settleOrigin(UserMsgStatus.notSent);
          return;
        }
        // No yield between this final scope check and the call that writes
        // the WS envelope. Neither steer nor SEND can retarget here.
        if (!isSteer) {
          _setWorking(true, preview: _preview(text, image), replyTo: id);
          _emitStreaming(StreamingMessage(inReplyTo: id));
          if (_liveProviderEpoch != null) {
            final order = _conn.nextChatEventOrder();
            _providerDispatchOrders[id] = order;
            _lastDispatchedPrompt = id;
            _unconfirmedProviderSend = (id: id, order: order);
          }
        }
        _armSendTimeout(id, now);
        Future<void> onAttemptError() async {
          if (sameTarget()) {
            await _markSendUnconfirmed(id);
          } else {
            await _enqueue(() => settleOrigin(UserMsgStatus.unconfirmed));
          }
        }

        Future<void> attempt() async {
          try {
            await ch.send(message);
          } on StateError {
            await onAttemptError();
          } on Exception {
            await onAttemptError();
          }
        }

        // Do not hold the writer queue until transport completion/echo.
        delivery = attempt();
      });
      await delivery;
    } on Exception {
      rejectUnlessSaved();
    } on HiveError {
      rejectUnlessSaved();
    } on StateError {
      rejectUnlessSaved();
    }
  }

  /// Arm (or re-arm) the no-echo backstop for a pending row, keyed by `id`.
  /// The window is the time REMAINING relative to the row's [ts], so a row
  /// loaded from disk already past [pendingSendTimeout] fires immediately
  /// (floored at zero). Idempotent — cancels any existing timer for `id`.
  void _armSendTimeout(String id, DateTime ts) {
    _pendingSendTimers.remove(id)?.cancel();
    final remaining = pendingSendTimeout - DateTime.now().difference(ts);
    _pendingSendTimers[id] = Timer(
      remaining > Duration.zero ? remaining : Duration.zero,
      () => _onSendTimeout(id),
    );
  }

  /// No echo arrived within [pendingSendTimeout]. Only rows sent WITH a channel
  /// are armed, so the transport was called and the Pi may have received the
  /// message. Keep the text and settle the row as "delivery unconfirmed" in
  /// place, then unwind only the turn state that belongs to THIS `id`.
  void _onSendTimeout(String id) {
    // ignore: discarded_futures
    _markSendUnconfirmed(id);
  }

  Future<void> _markSendUnconfirmed(String id) async {
    // Echo/history, cancellation and session changes disarm the attempt.
    final timer = _pendingSendTimers.remove(id);
    if (timer == null) return;
    timer.cancel();
    final write = _updateUserRow(
      id,
      (r) => r.copyWith(pending: false, sendOutcome: UserMsgStatus.unconfirmed),
    );
    // Clear the thinking cursor only if it's seeded for this message.
    if (_streaming?.inReplyTo == id) _emitStreaming(null);
    // Clear working ONLY if this id owns it — never knock down a turn that a
    // different (echoed) message is already driving.
    if (_workingReplyTo == id) _setWorking(false);
    await write;
    debugPrint('[msg-send] id=$id delivery unconfirmed');
  }

  void _cancelAllSendTimers() {
    for (final t in _pendingSendTimers.values) {
      t.cancel();
    }
    _pendingSendTimers.clear();
  }

  /// Test seam — number of armed no-echo timers (asserts no leak on reset).
  @visibleForTesting
  int get debugPendingSendTimerCount => _pendingSendTimers.length;

  Future<void> queueMessage(String text) async {
    final ch = _conn.channel;
    if (ch == null) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final id = _newId();
    _setQueuedMessages([
      ..._queuedMessages,
      QueuedMsg(
        id: id,
        text: trimmed,
        editable: true,
        createdAt: DateTime.now(),
      ),
    ]);
    await ch.send(QueuedMessageSet(id: id, text: trimmed));
  }

  Future<void> setQueuedMessage(String text) => queueMessage(text);

  Future<void> clearQueuedMessage([String? targetId]) async {
    if (targetId == null) {
      _setQueuedMessages(const []);
    } else {
      _setQueuedMessages([
        for (final item in _queuedMessages)
          if (item.id != targetId) item,
      ]);
    }
    final ch = _conn.channel;
    if (ch == null) return;
    await ch.send(QueuedMessageClear(id: _newId(), targetId: targetId));
  }

  Future<void> clearQueuedMessages() => clearQueuedMessage();

  Future<void> cancel(String targetId) async {
    // User-driven cancel of this message → disarm its no-echo backstop too.
    _pendingSendTimers.remove(targetId)?.cancel();
    final ch = _conn.channel;
    if (ch == null) return;
    await ch.send(Cancel(id: _newId(), targetId: targetId));
  }

  /// Plan/57 — respond to an interactive extension_ui_request (ask_user).
  /// The ChatViewModel builds the [ExtensionUiResponse] (value/confirmed/
  /// cancelled + optional `ask` envelope); the SyncService just ships it.
  /// Returns false when there is no live channel or the send fails so the
  /// caller can surface a retryable failure immediately instead of waiting on
  /// the sheet's 25s backstop.
  Future<bool> respondExtensionUi(ExtensionUiResponse resp) async {
    final ch = _conn.channel;
    if (ch == null) return false;
    try {
      await ch.send(resp);
      return true;
    } catch (error) {
      debugPrint('[extension-ui] failed to send response: $error');
      return false;
    }
  }

  Future<void> approveTool(String toolCallId, ApproveDecision decision) async {
    final ch = _conn.channel;
    if (ch == null) return;
    await ch.send(
      ApproveTool(id: _newId(), toolCallId: toolCallId, decision: decision),
    );
    await _upsert(MsgRole.tool, toolCallId, (seq, existing) {
      final base =
          existing?.tool ??
          ToolEventData(toolCallId: toolCallId, tool: 'unknown');
      return (existing ??
              MessageRecord(
                id: toolCallId,
                seq: seq,
                role: MsgRole.tool,
                ts: DateTime.now(),
              ))
          .copyWith(
            tool: base.copyWith(
              status: decision == ApproveDecision.allow
                  ? ToolEventStatus.allowed
                  : ToolEventStatus.denied,
            ),
          );
    });
  }

  void requestSync() {
    final ch = _conn.channel;
    if (ch == null || _activeEpk == null) {
      _pendingSyncRequest = true;
      return;
    }
    _pendingSyncRequest = false;
    final id = _newId();
    final optIn =
        identical(ch, _subscribedChannel) && _isTaskProgressTarget(ch);
    if (optIn) {
      _taskProgressRequest = (
        channel: ch,
        target: _conn.chatTargetRevision,
        id: id,
      );
      _taskProgressSession = null;
    }
    ch.send(
      SessionSync(id: id, taskProgressRoom: optIn ? _activeRoomId : null),
    );
  }

  /// Plan/28 — `session_new` acked: wipe the active session's rows + index.
  Future<void> clearActiveSession() async {
    final epk = _activeEpk;
    if (epk == null) return;
    final room = _activeRoomId;
    // Session wiped → any optimistic sends/streaming/working state are moot.
    _resetTaskProgress();
    _taskProgressHistoryStart = null;
    final revision = _writerRevision;
    _resetProviderAttempt();
    _cancelAllSendTimers();
    _discardStreamingState();
    _setQueuedMessages(const []);
    _setWorking(false);
    await _enqueue(() async {
      if (_activeEpk != epk || _activeRoomId != room) return;
      final box = await _boxes.msgsBox(epk, room);
      await box.clear();
      _idToSeq.clear();
      _nextSeq = 0;
      _indexLoaded = true;
      final idx = _boxes.sessionsIndexBox();
      await idx.delete(LocalBoxes.sessionKey(epk, room));
    });
    if (_writerRevision == revision &&
        _activeEpk == epk &&
        _activeRoomId == room) {
      requestSync();
    }
  }

  // ---------------------------------------------------------------------------
  // Channel → DB
  // ---------------------------------------------------------------------------

  void _onStatus(ConnectionStatus s) {
    if (s is! StatusOnline) {
      _resetTaskProgress(disconnected: true);
    } else if (!identical(s.channel, _subscribedChannel)) {
      // A lost connection may leave a frozen, non-authoritative view until
      // the new attachment replies. A direct replacement does not freeze it.
      _resetTaskProgress(
        disconnected: _taskProgress.value?.disconnected == true,
      );
    }
    if (s is! StatusOnline || !identical(s.channel, _subscribedChannel)) {
      _resetProviderAttempt();
      // An idle frame on a new connection cannot close an old observation.
      _roomMetaWorking = false;
      if (_workingEvidence == _WorkingEvidence.started) {
        _workingEvidence = _WorkingEvidence.echoed;
      }
    }
    if (s is StatusOnline) {
      // LOCAL(20261113-11): rebind ONLY when the channel object changed.
      // Cancelling on every status event left both broadcast streams
      // listener-less during StatusConnecting/StatusRetrying windows, and
      // broadcast events with no listener vanish — a turn streamed across
      // such a window lost its agent_chunk frames while the single closing
      // agent_done (sent after reconnect) survived, so the unread preview
      // degraded to '(new message)'. Keeping the subs across non-online
      // statuses also preserves Plan/32f semantics: `originEpk` stays bound
      // to the channel that was current at bind time.
      if (!identical(s.channel, _subscribedChannel)) {
        // Plan/32f — bind this stream's writes to the PEER that owns the
        // channel RIGHT NOW. After a `switchTo`, a late frame from the OLD
        // peer's channel must not land in the NEW session's box: `_activeEpk`
        // has already moved (the chat calls `activate()` before `switchTo`), so
        // a straggler chat-1 frame would otherwise be written to chat-2's box
        // and bleed across until chat-2's history re-applied. We capture the
        // origin epk here and drop frames whose origin is no longer active.
        //
        // We gate on epk only — NOT room: rooms of the same peer share one
        // channel and `_onStatus` doesn't re-fire on a same-peer room switch
        // (the transport already demuxes by room), so a room gate would wrongly
        // drop everything after switching cwds on the same Mac.
        final originEpk = _conn.activePeer?.remoteEpk;
        _msgSub?.cancel();
        _msgSub = null;
        _bgSub?.cancel();
        _bgSub = null;
        _subscribedChannel = s.channel;
        _msgSub = s.channel.serverMessages.listen(
          (msg) => _onServerMessage(msg, s.channel, originEpk),
          onError: (Object _, StackTrace _) {},
        );
        // LOCAL(20261113-4): background ingest — frames for rooms OTHER than
        // the active one feed the unread store (see _onBackgroundMessage).
        _bgSub = s.channel.backgroundMessages.listen(
          (bg) => _onBackgroundMessage(bg, originEpk),
          onError: (Object _) {},
        );
      }
      // ignore: discarded_futures
      _onlineActivated();
    }
    _writeRuntime();
  }

  Future<void> _onlineActivated() async {
    final peer = _conn.activePeer;
    if (peer != null && _activeEpk == null) {
      await activate(peer.remoteEpk, _conn.activeRoomId);
    } else if (peer != null &&
        _activeEpk == peer.remoteEpk &&
        _conn.activeRoomId == _activeRoomId) {
      // LOCAL(20261113-9): same-room reconnect — do NOT re-activate (that
      // would wrongly consume the badge the user hasn't read yet); only
      // the subscription replacement in _onStatus happened here.
    }
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 200), requestSync);
    if (_pendingSyncRequest) requestSync();
  }

  // LOCAL(20261113-4): background-room ingest. Only COMPLETED agent
  // messages are recorded (unread badge + preview); streaming deltas are
  // ignored — opening the room replays full history via session_sync.
  // LOCAL(20261113-9): attribution now comes from the frame itself
  // (relay-rewritten sender id). The old "origin must equal the active
  // peer" gate dropped every other machine's rooms — with KALI + MI-BOOK
  // both paired, only the active one ever counted unread. The record key
  // is (epk, room), so cross-peer counting is already safe.
  void _onBackgroundMessage(BackgroundMessage bg, [String? originEpk]) {
    final sender = bg.sender;
    if (_uiForeground &&
        (sender == null || sender == _activeEpk) &&
        bg.room == _activeRoomId) {
      return; // active path owns these
    }
    final msg = bg.msg;
    // LOCAL(20261113-9): the live wire streams a turn as agent_chunk frames
    // closed by agent_done — an `agent_message` ServerMessage only exists on
    // the history/backfill path. Counting only AgentMessage here was why a
    // background turn never badged (.237: unread.hive stayed 0 bytes). We
    // now buffer body deltas per (sender,room,turn) and record ONE unread
    // on the closing agent_done — preview is the turn's body text, not the
    // thinking stream (💭/kind:'thinking' deltas are skipped).
    switch (msg) {
      case AgentChunk(:final inReplyTo, :final delta, :final kind):
        if (kind == 'thinking') return; // preview shows body text only
        if (delta.trim().isEmpty && delta != '\n') return;
        final epk = sender ?? originEpk ?? _activeEpk;
        if (epk == null) return;
        final key = '$epk:${bg.room}';
        _bgTurnBuffers.putIfAbsent(key, () => <String, StringBuffer>{});
        final buf = _bgTurnBuffers[key]!.putIfAbsent(
          inReplyTo,
          () => StringBuffer(),
        );
        buf.write(delta);
        break;
      case AgentDone():
        final epk = sender ?? originEpk ?? _activeEpk;
        if (epk == null) return;
        final key = '$epk:${bg.room}';
        final turns = _bgTurnBuffers.remove(key);
        final text = turns?[msg.inReplyTo]?.toString().trim();
        // No buffered body (e.g. done-only turn, or chunks all thinking):
        // still counts as one unread message with an empty-ish preview.
        final preview = (text == null || text.isEmpty)
            ? (turns == null ? '(new message)' : '')
            : text;
        if (preview.isEmpty) return;
        // Item 4 enhancement — archived sessions are muted: no unread badge,
        // no background notification event. The history still records the
        // turn; unarchive to catch up.
        if (_prefs?.isSessionArchived(epk, bg.room) ?? false) return;
        // ignore: discarded_futures
        _unread.record(epk, bg.room, preview);
        _bgMsgController.add(
          BackgroundAgentMessage(epk: epk, room: bg.room, preview: preview),
        );
        break;
      case AgentMessage(:final text):
        final epk = sender ?? originEpk ?? _activeEpk;
        if (epk == null) return;
        // ignore: discarded_futures
        final body = text.isEmpty ? '(empty)' : text;
        _unread.record(epk, bg.room, body);
        _bgMsgController.add(
          BackgroundAgentMessage(epk: epk, room: bg.room, preview: body),
        );
        break;
      default:
        break; // tool_request/tool_result etc. are not badge material
    }
  }

  void _onServerMessage(
    ServerMessage msg,
    IChannel originChannel,
    String? originEpk,
  ) {
    // Plan/32f — drop frames from a peer whose channel is no longer the active
    // session (a stale connection still draining after `switchTo`). Without
    // this, a straggler write targets `_activeEpk` — which already points at
    // the NEW chat — and bleeds the old session's messages into the new box.
    // Only gate when BOTH origin and active are set and differ: pre-bind
    // (`_activeEpk == null`, cold boot before `activate`) must still flow.
    if (originEpk != null && _activeEpk != null && originEpk != _activeEpk) {
      return;
    }
    switch (msg) {
      case AgentChunk(:final inReplyTo, :final delta, :final kind, :final room):
        //LOCAL(patch room scoping): frames tagged with another room belong
        //to a different session on the same host — drop them instead of
        //rendering crosstalk. Null room = old extension → keep flowing
        //(back-compat until every session restarts).
        if (room != null && room != _activeRoomId) return;
        //LOCAL(patch): thinking deltas go to their own buffer; the first
        // body-text delta after reasoning strips the bridge's "\n" closer so
        // the body row doesn't start with a blank line.
        if (kind == 'thinking') {
          _thinkingBuffer.write(delta);
        } else {
          var body = delta;
          if (_thinkingBuffer.isNotEmpty && _chunkBuffer.isEmpty) {
            body = body.replaceFirst(RegExp('^\n+'), '');
          }
          if (body.isNotEmpty) _chunkBuffer.write(body);
        }
        _chunkReplyTo = inReplyTo;
        _flushTimer?.cancel();
        _flushTimer = Timer(const Duration(milliseconds: 16), _flushChunks);
        _setWorking(true, replyTo: inReplyTo);
        if (delta.isNotEmpty) _workingEvidence = _WorkingEvidence.progressing;

      case AgentDone(:final inReplyTo, :final room):
        //LOCAL(patch room scoping): another session's turn end must not
        //clear THIS room's streaming state (see AgentChunk guard above).
        if (room != null && room != _activeRoomId) return;
        _finishProviderAttempt(inReplyTo);
        // Finalize whatever text accumulated since the last tool boundary.
        final text = _finalizeSegment();
        _clearSteeringLabel(inReplyTo);
        _setWorking(false, preview: text.isEmpty ? null : text);

      case AgentMessage(:final inReplyTo, :final text):
        // ignore: discarded_futures
        _upsert(
          MsgRole.assistant,
          inReplyTo,
          (seq, existing) =>
              existing ??
              MessageRecord(
                id: inReplyTo,
                seq: seq,
                role: MsgRole.assistant,
                text: text,
                ts: DateTime.now(),
              ),
        );

      case QueuedMessageState(:final items):
        _setQueuedMessages([
          for (final item in items)
            QueuedMsg(
              id: item.id,
              text: item.text,
              editable: item.editable,
              createdAt: item.createdAt,
            ),
        ]);

      case SteerConsumed(:final id):
        _clearSteeringLabel(id);

      case UserInput(
        :final id,
        :final text,
        :final image,
        :final streamingBehavior,
      ):
        // Echo dedupes against the optimistic row (same id): confirm it
        // (pending=false) or insert as confirmed (foreign device).
        debugPrint('[msg-echo] id=$id');
        // Echo arrived → the send landed; disarm the no-echo backstop.
        _pendingSendTimers.remove(id)?.cancel();
        if (_queuedMessages.any((item) => item.id == id)) {
          _setQueuedMessages([
            for (final item in _queuedMessages)
              if (item.id != id) item,
          ]);
        }
        // ignore: discarded_futures
        final epoch = _liveProviderEpoch;
        final echoOrder = _conn.nextChatEventOrder();
        _upsert(MsgRole.user, id, (seq, existing) {
          final order = _providerDispatchOrders[id] ?? echoOrder;
          // No persisted echo or replay may reopen a settled prompt. A local
          // pending row is allowed only for this connection's actual send.
          if (epoch != null &&
              _liveProviderEpoch == epoch &&
              id.isNotEmpty &&
              streamingBehavior != UserMessageStreamingBehavior.steer &&
              existing?.steering != true &&
              (existing == null || id == _lastDispatchedPrompt) &&
              order >= _providerModelCutoff &&
              _seenProviderPrompts.add(id)) {
            final pending = _unconfirmedProviderSend;
            if (pending != null && pending.order <= order) {
              _unconfirmedProviderSend = null;
            }
            _openProviderAttempt = (id: id, order: order);
            _setProviderFailure(null);
          }
          return existing != null
              ? existing.copyWith(pending: false, clearSendOutcome: true)
              : MessageRecord(
                  id: id,
                  seq: seq,
                  role: MsgRole.user,
                  text: text,
                  image: image == null
                      ? null
                      : MessageImage(data: image.data, mime: image.mime),
                  ts: DateTime.now(),
                );
        });
        // Steering input should not start/replace the working turn bubble.
        if (streamingBehavior == UserMessageStreamingBehavior.steer) {
          _setActivity(SessionActivity.working, preview: text);
        } else {
          _setWorking(true, preview: text, replyTo: id);
          if (_workingEvidence == _WorkingEvidence.none) {
            _workingEvidence = _WorkingEvidence.echoed;
          }
          // Show the thinking cursor for this turn (foreign-device echo, or the
          // local echo when the send-seed was already cleared). Guarded so it
          // never wipes a buffer that's already accumulating for this id.
          if (_streaming?.inReplyTo != id) {
            _emitStreaming(StreamingMessage(inReplyTo: id));
          }
        }

      case ToolRequest(:final toolCallId, :final tool, :final args):
        if (_workingReplyTo != null) {
          _workingEvidence = _WorkingEvidence.progressing;
        }
        // Sequential ordering: close the current text segment as its own row
        // BEFORE the tool, so "narration → command → narration" renders in
        // order instead of all text landing after the commands.
        _finalizeSegment();
        // ignore: discarded_futures
        _upsert(
          MsgRole.tool,
          toolCallId,
          (seq, existing) =>
              existing ??
              MessageRecord(
                id: toolCallId,
                seq: seq,
                role: MsgRole.tool,
                ts: DateTime.now(),
                tool: ToolEventData(
                  toolCallId: toolCallId,
                  tool: tool,
                  args: args,
                ),
              ),
        );

      case ToolResult(:final toolCallId, :final result, :final error):
        // ignore: discarded_futures
        _upsert(MsgRole.tool, toolCallId, (seq, existing) {
          final base =
              existing?.tool ??
              ToolEventData(toolCallId: toolCallId, tool: 'unknown');
          return (existing ??
                  MessageRecord(
                    id: toolCallId,
                    seq: seq,
                    role: MsgRole.tool,
                    ts: DateTime.now(),
                  ))
              .copyWith(
                tool: base.copyWith(
                  status: error != null
                      ? ToolEventStatus.failed
                      : ToolEventStatus.completed,
                  result: result,
                  error: error,
                ),
              );
        });

      case Cancelled(:final targetId):
        _finishProviderAttempt(targetId);
        _pendingSendTimers.remove(targetId)?.cancel();
        _discardStreamingState();
        // Cancel is stop-generation, not delete-history. Only drop a local
        // optimistic row that never got confirmed by the Pi echo; preserve
        // confirmed user/tool rows as the audit trail of what happened.
        // ignore: discarded_futures
        _removePendingById(targetId);
        _clearSteeringLabels();
        _setWorking(false);

      case Bye(:final rawReason):
        if (!_eventController.isClosed) {
          _eventController.add(PeerWentOffline(rawReason));
        }
        _clearSteeringLabels();
        _setWorking(false);
        final peer = _conn.activePeer;
        if (peer != null) {
          // ignore: discarded_futures
          _conn.switchTo(peer);
        }

      case TaskProgressSnapshot():
        _applyTaskProgress(msg, originChannel);

      case SessionHistory():
        _observeTaskProgressSession(msg, originChannel);
        // ignore: discarded_futures
        _applyHistory(msg);

      case ErrorMessage(:final code, :final message, :final inReplyTo):
        if (code == 'unknown_peer') {
          if (!_eventController.isClosed) {
            _eventController.add(const PairingRevoked());
          }
          break;
        }
        final turnId = inReplyTo?.isNotEmpty == true
            ? inReplyTo!
            : (_deliveryReplyTo ?? (_unseededFailureTurnId ??= _newId()));
        // A late correlated error can be recorded without stopping a newer turn.
        if (_workingReplyTo == null || _workingReplyTo == turnId) {
          _finalizeSegment(failureTurnId: turnId);
          _clearSteeringLabel(turnId);
          _setWorking(false);
        }
        final id = 'error_$turnId';
        final failureCode = MessageFailureCode.fromCode(
          code.toLowerCase().replaceAll('-', '_'),
        );
        final failure = switch (failureCode) {
          MessageFailureCode.contentBlocked ||
          MessageFailureCode.contentRestricted ||
          MessageFailureCode.contentFilter =>
            MessageFailure.providerRestriction,
          MessageFailureCode.providerError => _providerFailure(message),
          // An internal/control error does not prove the send failed.
          _ => MessageFailure.chatError,
        };
        final epoch = _liveProviderEpoch;
        // Persist only the typed notice and validated diagnostics, never the
        // original error message. A database row alone cannot grant live status.
        unawaited(
          _upsert(MsgRole.assistant, id, (seq, existing) {
            if (epoch != null &&
                _liveProviderEpoch == epoch &&
                inReplyTo != null) {
              final pending = _unconfirmedProviderSend;
              final confirmsLocalSend =
                  pending?.id == inReplyTo &&
                  _seenProviderPrompts.add(inReplyTo);
              final attempt = confirmsLocalSend
                  ? pending
                  : _openProviderAttempt;
              if (attempt != null && attempt.id == inReplyTo) {
                if (confirmsLocalSend) {
                  _unconfirmedProviderSend = null;
                  _setProviderFailure(null);
                }
                _openProviderAttempt = null;
                if (failure != MessageFailure.chatError &&
                    existing?.failure == null) {
                  _setProviderFailure((id: id, attemptOrder: attempt.order));
                }
              }
            }
            return existing?.failure != null
                ? existing!
                : MessageRecord(
                    id: id,
                    seq: seq,
                    role: MsgRole.assistant,
                    failure: failure,
                    failureCode: failureCode,
                    failureDetail:
                        failureCode == MessageFailureCode.providerError &&
                            failure == MessageFailure.providerError
                        ? _providerFailureDetail(message)
                        : null,
                    failureTurnId: turnId,
                    retryUserId:
                        failure != MessageFailure.chatError &&
                            inReplyTo?.isNotEmpty == true
                        ? inReplyTo
                        : null,
                    ts: existing?.ts ?? DateTime.now(),
                  );
          }),
        );

      case Compaction(:final summary, :final tokensBefore, :final ts):
        _writeCompaction(summary, tokensBefore, ts);

      case ExtensionUiRequest():
        // Plan/57 — transient interactive prompt (ask_user via pi-ask).
        // Surface to the UI; never persist (it's a live request, not history).
        _extensionUiController.add(msg);
        break;
      case Pong():
      case PairOk():
      case PairError():
      case ActionOk():
      case ActionError():
      case ModelsList():
        break;
      case PolicyCurrent():
        // Item 9 — consumed by whoever armed a policy listener
        // (Settings / quick actions). Nothing to persist here.
        break;
      case FsListResult():
        // Item 6 — consumed by the @ file picker awaiting the reply.
        break;
    }
  }

  static final _providerJsonStart = RegExp(r'[\[{]');
  static final _providerHttpStatus = RegExp(
    r'\b(?:API error \(([45][0-9]{2})\)|status:?[ \t]+([45][0-9]{2})\b)',
    caseSensitive: false,
  );

  String? _providerFailureDetail(String message) {
    if (message.length > ProviderFailureDetail.maxInputLength) return null;
    final start = message.indexOf(_providerJsonStart);
    if (start != -1 && message[start] == '{') {
      Object? body;
      try {
        // Decode the entire suffix, not a JSON-looking substring of free text.
        body = jsonDecode(message.substring(start));
      } on FormatException {
        body = null;
      }
      if (body is Map<String, dynamic>) {
        final nested = body['error'];
        final fields = nested is Map<String, dynamic> ? nested : body;
        final status = _providerHttpStatus.firstMatch(message.substring(0, start));
        return ProviderFailureDetail.format(
          status: int.tryParse(status?[1] ?? status?[2] ?? ''),
          type: fields['type'],
          code: fields['code'],
          reason: fields['message'],
        );
      }
    }
    // Plain-text fallback: structured status/type only (no free text).
    final statusMatch =
        _providerHttpStatus.firstMatch(message) ?? _bareStatus.firstMatch(message);
    return ProviderFailureDetail.format(
      status: int.tryParse(statusMatch?[1] ?? statusMatch?[2] ?? ''),
      type: _plainType(message),
      reason: message,
    );
  }

  /// Bare 4xx/5xx in a free-text diagnostic, e.g. '431 status code (no body)'.
  static final _bareStatus = RegExp(r'\b([45][0-9]{2})\b');

  static const _plainTypes = [
    'insufficient_user_quota',
    'insufficient_quota',
    'rate_limit_error',
    'rate_limit_exceeded',
    'timeout_error',
    'service_unavailable',
    'overloaded_error',
    'authentication_error',
    'permission_denied_error',
    'model_not_found',
  ];

  static String? _plainType(String message) {
    final lower = message.toLowerCase();
    for (final t in _plainTypes) {
      if (lower.contains(t)) return t;
    }
    return null;
  }

  // Older providers report content restrictions in the diagnostic text. Use
  // this compatibility fallback only after the structured provider error code.
  MessageFailure _providerFailure(String message) {
    final raw = message.toLowerCase();
    return raw.contains('content blocked') ||
            raw.contains('content_blocked') ||
            raw.contains('content-blocked') ||
            raw.contains('content restriction')
        ? MessageFailure.providerRestriction
        : MessageFailure.providerError;
  }

  /// Plan/32 — persist a compaction as a system row so it renders a system
  /// bubble in the chat and survives a re-sync. Keyed by `ts` when present so
  /// the live message and its history replay collapse to one row.
  void _writeCompaction(String summary, int? tokensBefore, int? ts) {
    final id = 'compaction_${ts ?? uuid7()}';
    final when = ts != null
        ? DateTime.fromMillisecondsSinceEpoch(ts)
        : DateTime.now();
    // ignore: discarded_futures
    _upsert(
      MsgRole.compaction,
      id,
      (seq, existing) =>
          existing ??
          MessageRecord(
            id: id,
            seq: seq,
            role: MsgRole.compaction,
            text: summary,
            tokensBefore: tokensBefore,
            ts: when,
          ),
    );
  }

  Future<void> _applyHistory(SessionHistory h) async {
    final epk = _activeEpk;
    if (epk == null) return;
    final room = _activeRoomId;
    final rows = _convertHistory(h.events);
    final historyIds = {for (final r in rows) _key(r.role, r.id)};
    // A matching snapshot confirms delivery just like a live echo.
    for (final row in rows) {
      if (row.role == MsgRole.user) {
        _pendingSendTimers.remove(row.id)?.cancel();
      }
    }
    await _enqueue(() async {
      final box = await _boxes.msgsBox(epk, room);
      final knownFailures = <String, MessageRecord>{};
      // Plan/93 — rows this App sent. A snapshot that carries the same id
      // confirms the attempt: carry the local origin, send time and picker
      // filename onto the confirmed row. The replay has no filename.
      final localAttempts = <String, MessageRecord>{};
      for (final v in box.values) {
        final r = MessageRecord.fromJson(_coerce(v));
        if (r.failure != null) knownFailures[_key(r.role, r.id)] = r;
        if (r.role == MsgRole.user && r.localOrigin) {
          localAttempts[_key(r.role, r.id)] = r;
        }
      }
      // Exact opaque IDs only: a compatible replay annotation cannot erase
      // a known typed local failure or create a second copy of it.
      for (var i = 0; i < rows.length; i++) {
        final known = knownFailures[_key(rows[i].role, rows[i].id)];
        if (known != null) rows[i] = known;
        final local = localAttempts[_key(rows[i].role, rows[i].id)];
        if (local != null) {
          final remoteImage = rows[i].image;
          final filename = local.image?.filename;
          rows[i] = rows[i].copyWith(
            ts: local.ts,
            localOrigin: true,
            image: filename == null
                ? null // keep the replay image unchanged
                : remoteImage == null
                ? local.image
                : MessageImage(
                    data: remoteImage.data,
                    mime: remoteImage.mime,
                    filename: filename,
                  ),
          );
        }
      }
      // Preserve failed-turn useful partials and notices omitted by snapshots.
      // Preserve local user rows the Pi hasn't confirmed — still pending, or
      // already settled as not sent / unconfirmed (Plan/93): a snapshot
      // without their id says nothing about them.
      // Plan/1xx — a truncated snapshot means the server window starts at
      // rows.first; anything older is gone from the Pi branch (a compacted
      // session keeps only its post-compaction tail). A settled local row
      // (notSent / unconfirmed / typed failure) that predates that window is
      // dead weight: preserving it pins it to the newest end of the chat
      // forever, so it reappears on every open. Drop those, but never a row
      // that is still in flight and never when the window is not truncated.
      final windowStart = h.truncated && rows.isNotEmpty ? rows.first.ts : null;
      final preserved = <MessageRecord>[];
      for (final v in box.values) {
        final r = MessageRecord.fromJson(_coerce(v));
        if (((r.role == MsgRole.user && (r.pending || r.sendOutcome != null)) ||
                r.failureTurnId != null) &&
            !historyIds.contains(_key(r.role, r.id))) {
          if (windowStart != null && !r.pending && r.ts.isBefore(windowStart)) {
            continue;
          }
          preserved.add(r);
        }
      }
      // Desired ordered state: history (seq = index) then preserved pending.
      final desired = <MessageRecord>[
        for (var i = 0; i < rows.length; i++) rows[i].copyWith(seq: i),
        for (var j = 0; j < preserved.length; j++)
          preserved[j].copyWith(seq: rows.length + j),
      ];
      // Diffing preserves the minimum writes. Batch only publications of
      // those writes, not the writes themselves or other watchers of Hive.
      final replay = MessageBoxReplay(epk, room);
      try {
        for (final k in box.keys.toList()) {
          final key = (k as num).toInt();
          if (key >= desired.length) await replay.write(box, key);
        }
        for (var i = 0; i < desired.length; i++) {
          final newJson = desired[i].toJson();
          final curRaw = box.get(i);
          // Normalise through fromJson→toJson independent of map ordering.
          final curNorm = curRaw == null
              ? null
              : jsonEncode(MessageRecord.fromJson(_coerce(curRaw)).toJson());
          if (curNorm != jsonEncode(newJson)) {
            await replay.write(box, i, value: newJson);
          }
        }
      } on Object {
        // The writer queue continues after failure. Re-index the accepted
        // prefix so a queued live write cannot overwrite one of those rows.
        if (_activeEpk == epk && _activeRoomId == room) {
          _idToSeq.clear();
          _nextSeq = 0;
          for (final k in box.keys) {
            final seq = (k as num).toInt();
            final row = MessageRecord.fromJson(_coerce(box.get(k)));
            _idToSeq[_key(row.role, row.id)] = seq;
            _nextSeq = math.max(_nextSeq, seq + 1);
          }
          _indexLoaded = true;
        }
        rethrow;
      } finally {
        replay.finish();
      }
      if (_activeEpk == epk && _activeRoomId == room) {
        _idToSeq
          ..clear()
          ..addEntries([
            for (var i = 0; i < desired.length; i++)
              MapEntry(_key(desired[i].role, desired[i].id), i),
          ]);
        _nextSeq = desired.length;
        _indexLoaded = true;
      }
    });
    if (_activeEpk == epk && _activeRoomId == room) {
      final started = h.sessionStartedAt;
      _updateIndex(
        (cur) => cur.copyWith(
          sessionStartedAt: DateTime.fromMillisecondsSinceEpoch(started),
        ),
      );
    }
    // LOCAL(20261113-5): mirror the history's truncation flag into the
    // banner state — AFTER the box reconciliation above so a flapping flag
    // can't be observed before the rows it describes are consistent.
    // Only emit when the flag actually flips (a re-sent identical history
    // must not re-fire the banner).
    final tKey = '$epk:$room';
    final wasTruncated = _truncatedRooms.contains(tKey);
    final nowTruncated = h.truncated;
    if (nowTruncated && !wasTruncated) {
      _truncatedRooms.add(tKey);
      if (!_truncatedController.isClosed) _truncatedController.add(tKey);
    } else if (!nowTruncated && wasTruncated) {
      _truncatedRooms.remove(tKey);
      if (!_truncatedController.isClosed) _truncatedController.add(tKey);
    }
    // LOCAL(20261213-1): emit only on the first apply per room in this
    // process — ChatPage gates its first paint on it.
    if (_historyAppliedRooms.add(tKey) &&
        !_historyAppliedController.isClosed) {
      _historyAppliedController.add(tKey);
    }
  }

  List<MessageRecord> _convertHistory(List<SessionHistoryEvent> events) {
    final out = <MessageRecord>[];
    final segSeen = <String, int>{};
    var seq = 0;
    for (final e in events) {
      switch (e) {
        case UserInputEvt(:final id, :final text, :final image):
          out.add(
            MessageRecord(
              id: id,
              seq: seq++,
              role: MsgRole.user,
              text: text,
              image: image == null
                  ? null
                  : MessageImage(data: image.data, mime: image.mime),
              ts: DateTime.fromMillisecondsSinceEpoch(e.ts),
            ),
          );
        case AgentMessageEvt(:final inReplyTo, :final text, id: final eventId):
          // LOCAL(v1.2.1 fix, rebuilt 2026-11-13): history can carry the
          // SAME in_reply_to across consecutive agent blocks (multi-block
          // reply). Duplicate ids would collide in `_idToSeq` and the box
          // reconcile, merging three blocks into one row. Deterministic
          // #segN suffixes (per in_reply_to, in event order) keep ids unique
          // AND stable across re-deliveries, so an identical re-applied
          // history still produces zero box churn.
          final segIdx = segSeen[inReplyTo] = (segSeen[inReplyTo] ?? 0) + 1;
          final id =
              eventId ??
              (segIdx == 1 ? inReplyTo : '$inReplyTo#seg${segIdx - 1}');
          out.add(
            MessageRecord(
              id: id,
              seq: seq++,
              role: MsgRole.assistant,
              text: text,
              ts: DateTime.fromMillisecondsSinceEpoch(e.ts),
            ),
          );
        case ToolRequestEvt(:final toolCallId, :final tool, :final args):
          out.add(
            MessageRecord(
              id: toolCallId,
              seq: seq++,
              role: MsgRole.tool,
              ts: DateTime.fromMillisecondsSinceEpoch(e.ts),
              tool: ToolEventData(
                toolCallId: toolCallId,
                tool: tool,
                args: args,
              ),
            ),
          );
        case ToolResultEvt(:final toolCallId, :final result, :final error):
          final idx = out.lastIndexWhere(
            (m) => m.role == MsgRole.tool && m.tool?.toolCallId == toolCallId,
          );
          final status = error != null
              ? ToolEventStatus.failed
              : ToolEventStatus.completed;
          if (idx >= 0) {
            out[idx] = out[idx].copyWith(
              tool: out[idx].tool!.copyWith(
                status: status,
                result: result,
                error: error,
              ),
            );
          } else {
            out.add(
              MessageRecord(
                id: toolCallId,
                seq: seq++,
                role: MsgRole.tool,
                ts: DateTime.fromMillisecondsSinceEpoch(e.ts),
                tool: ToolEventData(
                  toolCallId: toolCallId,
                  tool: 'unknown',
                  status: status,
                  result: result,
                  error: error,
                ),
              ),
            );
          }
        case CompactionEvt(:final summary, :final tokensBefore):
          out.add(
            MessageRecord(
              id: 'compaction_${e.ts}',
              seq: seq++,
              role: MsgRole.compaction,
              text: summary,
              tokensBefore: tokensBefore,
              ts: DateTime.fromMillisecondsSinceEpoch(e.ts),
            ),
          );
      }
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Box write helpers (all serialised through _enqueue)
  // ---------------------------------------------------------------------------

  String _key(MsgRole role, String id) => '${role.name}:$id';

  Future<void> _loadIndex() {
    final epk = _activeEpk;
    if (epk == null) return Future<void>.value();
    final room = _activeRoomId;
    final revision = _writerRevision;
    return _enqueue(() async {
      if (revision != _writerRevision) return;
      final box = await _boxes.msgsBox(epk, room);
      if (revision != _writerRevision) return;
      _idToSeq.clear();
      _nextSeq = 0;
      for (final k in box.keys) {
        final seq = (k as num).toInt();
        final r = MessageRecord.fromJson(_coerce(box.get(k)));
        _idToSeq[_key(r.role, r.id)] = seq;
        _nextSeq = math.max(_nextSeq, seq + 1);
        // Re-arm the no-echo backstop for any pending row this session owns, so
        // a bubble persisted across an app restart / quick session-switch is
        // settled by its `ts` instead of spinning forever (already-stale →
        // fires immediately). Timers were cleared by _resetTurnState before
        // this load.
        if (r.role == MsgRole.user && r.pending) _armSendTimeout(r.id, r.ts);
      }
      _indexLoaded = true;
    });
  }

  Future<void> _upsert(
    MsgRole role,
    String id,
    MessageRecord Function(int seq, MessageRecord? existing) build,
  ) {
    final epk = _activeEpk;
    if (epk == null) return Future<void>.value();
    final room = _activeRoomId;
    return _enqueue(() async {
      final active = _activeEpk == epk && _activeRoomId == room;
      if (!active) return;
      final box = await _boxes.msgsBox(epk, room);
      final mapKey = _key(role, id);
      final existingSeq = _idToSeq[mapKey];
      if (existingSeq != null) {
        final existing = MessageRecord.fromJson(_coerce(box.get(existingSeq)));
        await box.put(existingSeq, build(existingSeq, existing).toJson());
      } else {
        final seq = _nextSeq++;
        await box.put(seq, build(seq, null).toJson());
        _idToSeq[mapKey] = seq;
      }
    });
  }

  /// Plan/93 — settle one user row in place. A no-op once the row, or the
  /// session that owns it, is gone.
  Future<void> _updateUserRow(
    String id,
    MessageRecord Function(MessageRecord row) settle,
  ) {
    final epk = _activeEpk;
    if (epk == null) return Future<void>.value();
    final room = _activeRoomId;
    return _enqueue(() async {
      if (_activeEpk != epk || _activeRoomId != room) return;
      final box = await _boxes.msgsBox(epk, room);
      final mapKey = _key(MsgRole.user, id);
      final seq = _idToSeq[mapKey];
      if (seq == null) return;
      final raw = box.get(seq);
      if (raw == null) {
        _idToSeq.remove(mapKey);
        return;
      }
      final row = MessageRecord.fromJson(_coerce(raw));
      // An echo or snapshot can have confirmed the row while this was queued.
      if (!row.pending) return;
      await box.put(seq, settle(row).toJson());
    });
  }

  void _clearSteeringLabel(String id) {
    final epk = _activeEpk;
    if (epk == null) return;
    final room = _activeRoomId;
    // ignore: discarded_futures
    _enqueue(() async {
      if (_activeEpk != epk || _activeRoomId != room) return;
      final box = await _boxes.msgsBox(epk, room);
      final seq = _idToSeq[_key(MsgRole.user, id)];
      if (seq == null) return;
      final raw = box.get(seq);
      if (raw == null) return;
      final existing = MessageRecord.fromJson(_coerce(raw));
      if (existing.role != MsgRole.user || !existing.steering) return;
      await box.put(seq, existing.copyWith(steering: false).toJson());
    });
  }

  void _clearSteeringLabels() {
    final epk = _activeEpk;
    if (epk == null) return;
    final room = _activeRoomId;
    // ignore: discarded_futures
    _enqueue(() async {
      if (_activeEpk != epk || _activeRoomId != room) return;
      final box = await _boxes.msgsBox(epk, room);
      for (final key in box.keys.toList()) {
        final raw = box.get(key);
        if (raw == null) continue;
        final existing = MessageRecord.fromJson(_coerce(raw));
        if (existing.role != MsgRole.user || !existing.steering) continue;
        await box.put(
          (key as num).toInt(),
          existing.copyWith(steering: false).toJson(),
        );
      }
    });
  }

  /// Plan/123 — delete a settled unconfirmed/notSent user row from the local
  /// chat box. Never touches a live pending send, a confirmed turn, or any
  /// non-user row; the Pi-side transcript is not contacted.
  Future<void> deleteUnconfirmedUserMessage(String id) {
    final epk = _activeEpk;
    if (epk == null) return Future<void>.value();
    final room = _activeRoomId;
    return _enqueue(() async {
      if (_activeEpk != epk || _activeRoomId != room) return;
      final box = await _boxes.msgsBox(epk, room);
      final key = _key(MsgRole.user, id);
      final seq = _idToSeq[key];
      if (seq == null) return;
      final raw = box.get(seq);
      if (raw == null) {
        _idToSeq.remove(key);
        return;
      }
      final existing = MessageRecord.fromJson(_coerce(raw));
      if (existing.role != MsgRole.user) return;
      if (existing.sendOutcome != UserMsgStatus.notSent &&
          existing.sendOutcome != UserMsgStatus.unconfirmed) {
        return;
      }
      _idToSeq.remove(key);
      await box.delete(seq);
    });
  }

  Future<void> _removePendingById(String id) {
    final epk = _activeEpk;
    if (epk == null) return Future<void>.value();
    final room = _activeRoomId;
    return _enqueue(() async {
      if (_activeEpk != epk || _activeRoomId != room) return;
      final box = await _boxes.msgsBox(epk, room);
      for (final role in MsgRole.values) {
        final key = _key(role, id);
        final seq = _idToSeq[key];
        if (seq == null) continue;
        final raw = box.get(seq);
        if (raw == null) {
          _idToSeq.remove(key);
          continue;
        }
        final existing = MessageRecord.fromJson(_coerce(raw));
        if (!existing.pending) continue;
        _idToSeq.remove(key);
        await box.delete(seq);
      }
    });
  }

  void _setActivity(SessionActivity status, {String? preview}) {
    _updateIndex(
      (cur) => cur.copyWith(
        status: status,
        lastMessageAt: preview != null ? DateTime.now() : null,
        lastMessagePreview: preview,
      ),
    );
  }

  void _setQueuedMessages(List<QueuedMsg> items) {
    final next = List<QueuedMsg>.unmodifiable(items);
    if (_queuedMessages == next) return;
    _queuedMessages = next;
    if (!_queuedController.isClosed) _queuedController.add(next);
  }

  void _onRoomWorkingUpdate(({String peer, String roomId, bool working}) meta) {
    final epk = _activeEpk;
    if (epk == null ||
        meta.peer != toStandardB64(epk) ||
        meta.roomId != _activeRoomId ||
        meta.roomId != _conn.activeRoomId ||
        _conn.activePeer?.remoteEpk != epk) {
      return;
    }
    // A repeated true belongs to the same remote interval. It must not arm
    // a new local reply while the old end is still outstanding.
    if (_roomMetaWorking == meta.working) return;
    _roomMetaWorking = meta.working;
    if (meta.working) {
      if (_workingEvidence == _WorkingEvidence.echoed) {
        _workingEvidence = _WorkingEvidence.started;
      }
      return;
    }
    // Room metadata doesn't carry a reply id and can bracket individual
    // tool steps, not just whole replies. Only reconcile an echoed reply
    // that still has no output and saw its own explicit start. Once it has
    // output or a tool request, let the chat's completion path keep the data.
    if (_workingEvidence == _WorkingEvidence.started) {
      _discardStreamingState();
      _setWorking(false);
    }
  }

  /// Single source of "the active session is working". Drives the in-memory
  /// flag/stream (chat pill) AND the durable session index (Home dot).
  void _setWorking(bool on, {String? preview, String? replyTo}) {
    _setActivity(
      on ? SessionActivity.working : SessionActivity.idle,
      preview: preview,
    );
    // Snapshot nullable field once; Dart won't promote mutable fields safely.
    final epk = _activeEpk;
    if (epk != null) {
      _conn.markRoomWorking(epk, _activeRoomId, on);
    }
    if (on) {
      if (replyTo != null) {
        if (_workingReplyTo != replyTo) {
          _workingEvidence = _WorkingEvidence.none;
        }
        _workingReplyTo = replyTo;
        _deliveryReplyTo = replyTo;
        _unseededFailureTurnId = null;
      }
    } else {
      _workingReplyTo = null;
      _workingEvidence = _WorkingEvidence.none;
    }
    if (_working == on) return;
    _working = on;
    if (!_workingController.isClosed) _workingController.add(on);
  }

  void _updateIndex(SessionIndexRecord Function(SessionIndexRecord cur) build) {
    final epk = _activeEpk;
    if (epk == null) return;
    final room = _activeRoomId;
    // ignore: discarded_futures
    _enqueue(() async {
      final idx = _boxes.sessionsIndexBox();
      final key = LocalBoxes.sessionKey(epk, room);
      final raw = idx.get(key);
      final cur = raw is Map
          ? SessionIndexRecord.fromJson(raw.cast<String, dynamic>())
          : SessionIndexRecord(epk: epk, roomId: room);
      await idx.put(key, build(cur).toJson());
    });
  }

  void _writeRuntime() {
    final epk = _activeEpk;
    if (epk == null) return;
    final room = _activeRoomId;
    final s = _conn.status;
    final conn = switch (s) {
      StatusOnline() => RuntimeConnection.online,
      StatusConnecting() => RuntimeConnection.connecting,
      StatusRetrying() => RuntimeConnection.retrying,
      StatusOffline() => RuntimeConnection.offline,
      StatusNoPeer() => RuntimeConnection.connecting,
    };
    final presence = (s is StatusOnline && _conn.isRoomLive(epk, room))
        ? RuntimePresence.alive
        : (s is StatusOnline ? RuntimePresence.stale : RuntimePresence.unknown);
    // ignore: discarded_futures
    _enqueue(() async {
      _boxes.runtimeBox().put(
        LocalBoxes.sessionKey(epk, room),
        RuntimeRecord(connection: conn, presence: presence).toJson(),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Streaming (in-memory only)
  // ---------------------------------------------------------------------------

  void _flushChunks() {
    final hasThinking = _thinkingBuffer.isNotEmpty;
    if (_chunkBuffer.isEmpty && !hasThinking) return;
    final delta = _chunkBuffer.toString();
    _chunkBuffer.clear();
    final thinking = _thinkingBuffer.toString();
    _thinkingBuffer.clear();
    final cur = _streaming;
    if (cur != null && cur.inReplyTo == _chunkReplyTo) {
      _emitStreaming(cur.appendDelta(delta).appendThinking(thinking));
    } else {
      _emitStreaming(
        StreamingMessage(
          inReplyTo: _chunkReplyTo,
          buffer: delta,
          thinking: thinking,
        ),
      );
    }
  }

  /// Persist the accumulated streaming text as a standalone assistant row
  /// (unique id, in chronological seq order) and clear the live cursor.
  /// Called at every tool boundary AND on agent_done so text/tool/text
  /// renders sequentially. No-op (just clears the cursor) when there's no
  /// text — so a tool-only or empty turn never leaves a blank bubble.
  /// Returns the finalized text (empty if none).
  String _finalizeSegment({String? failureTurnId}) {
    // Drain any coalesced delta still sitting in the 16ms buffer.
    _flushTimer?.cancel();
    _flushTimer = null;
    //LOCAL(patch): persist accumulated reasoning FIRST as its own
    // "💭 "-prefixed assistant row (history replay renders the same shape),
    // then the body text row. A thinking-only segment (reason → tool call)
    // leaves the 💭 row and no blank body bubble.
    final thinking = _thinkingBuffer.toString().trim();
    _thinkingBuffer.clear();
    if (thinking.isNotEmpty) {
      final tid = failureTurnId == null
          ? 'agent_${uuid7()}'
          : 'thinking_error_$failureTurnId';
      // ignore: discarded_futures
      _upsert(
        MsgRole.assistant,
        tid,
        (seq, _) => MessageRecord(
          id: tid,
          seq: seq,
          role: MsgRole.assistant,
          text: '💭 $thinking',
          failureTurnId: failureTurnId,
          ts: DateTime.now(),
        ),
      );
    }
    if (_chunkBuffer.isNotEmpty) {
      final delta = _chunkBuffer.toString();
      _chunkBuffer.clear();
      final cur = _streaming;
      _streaming = (cur != null && cur.inReplyTo == _chunkReplyTo)
          ? cur.appendDelta(delta)
          : StreamingMessage(inReplyTo: _chunkReplyTo, buffer: delta);
    }
    final text = _streaming?.buffer ?? '';
    if (text.isNotEmpty) {
      final id = failureTurnId == null
          ? 'agent_${uuid7()}'
          : 'partial_error_$failureTurnId';
      // ignore: discarded_futures
      _upsert(
        MsgRole.assistant,
        id,
        (seq, _) => MessageRecord(
          id: id,
          seq: seq,
          role: MsgRole.assistant,
          text: text,
          failureTurnId: failureTurnId,
          ts: DateTime.now(),
        ),
      );
    }
    _chunkReplyTo = '';
    _emitStreaming(null);
    return text;
  }

  void _discardStreamingState() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _chunkBuffer.clear();
    _thinkingBuffer.clear();
    _chunkReplyTo = '';
    _emitStreaming(null);
  }

  void _emitStreaming(StreamingMessage? s) {
    _streaming = s;
    if (!_streamingController.isClosed) _streamingController.add(s);
  }

  // ---------------------------------------------------------------------------

  Future<void> _enqueue(Future<void> Function() op) {
    final next = _writeChain.then((_) => op());
    _writeChain = next.catchError((Object _, StackTrace _) {});
    return next;
  }

  static Map<String, dynamic> _coerce(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return raw.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  static String _preview(String text, MessageImage? image) {
    if (text.isEmpty && image != null) return '📷 Image';
    return text.length <= 80 ? text : '${text.substring(0, 80)}…';
  }

  static String _newId() => 'cli_${uuid7()}';

  @override
  void dispose() {
    _writerRevision++;
    _flushTimer?.cancel();
    _syncDebounce?.cancel();
    _cancelAllSendTimers();
    _connSub?.cancel();
    _msgSub?.cancel();
    _bgSub?.cancel();
    _subscribedChannel = null;
    _roomsSub?.cancel();
    _roomWorkingSub?.cancel();
    _modelSub?.cancel();
    _providerFailureChanges.close();
    _taskProgress.dispose();
    _presenceSub?.cancel();
    _streamingController.close();
    _eventController.close();
    _extensionUiController.close();
    _bgMsgController.close();
    _workingController.close();
    _queuedController.close();
    _truncatedController.close();
    _historyAppliedController.close();
  }
}

/// Plan/126 — one background agent message worth a system notification.
class BackgroundAgentMessage {
  final String epk;
  final String room;
  final String preview;

  const BackgroundAgentMessage({
    required this.epk,
    required this.room,
    required this.preview,
  });
}
