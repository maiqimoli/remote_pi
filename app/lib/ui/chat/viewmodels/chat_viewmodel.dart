import 'dart:async';

import 'package:app/data/actions/actions_repository.dart' show ActionFailure, IActionsRepository;
import 'package:app/data/local/draft_store.dart';
import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/local/records/runtime_record.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/repositories/chat_window_cache.dart';
import 'package:app/data/repositories/session_read_repository.dart';
import 'package:app/data/sync/sync_events.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/core/viewmodel/viewmodel.dart';
import 'package:flutter/foundation.dart';

/// Plan/31 — ChatViewModel is now a thin composer over the local SSOT.
///
/// It reads messages + runtime from [SessionReadRepository] (the DB), composes
/// the in-memory streaming buffer from [SyncService] (#7), and issues commands
/// (send/cancel/approve) through [SyncService]. Connection lifecycle +
/// presence/rooms queries (AppBar) stay on [ConnectionManager]. It NEVER
/// subscribes to the channel directly — that's the SyncService's job.
class ChatViewModel extends ViewModel<ChatState> {
  final SessionReadRepository _read;
  final SyncService _sync;

  ValueListenable<TaskProgressView?> get taskProgress => _sync.taskProgress;

  bool ownsTaskProgress(TaskProgressView progress) =>
      progress.peer == _activePeer?.remoteEpk && progress.room == _activeRoomId;
  final ConnectionManager _conn;
  final Preferences _prefs;
  final PairingStorage _storage;

  StreamSubscription<List<MessageRecord>>? _msgsSub;
  StreamSubscription<RuntimeRecord>? _runtimeSub;
  StreamSubscription<StreamingMessage?>? _streamingSub;
  StreamSubscription<bool>? _workingSub;
  StreamSubscription<List<QueuedMsg>>? _queuedSub;
  StreamSubscription<SessionEvent>? _eventSub;
  StreamSubscription<void>? _providerFailureSub;
  StreamSubscription<ExtensionUiRequest>? _uiReqSub;
  StreamSubscription<Map<String, List<RoomInfo>>>? _roomsSub;
  StreamSubscription<ConnectionStatus>? _statusSub;

  /// Periodic app-level ping while this chat is on screen. See
  /// [ConnectionManager.ping] — re-attaches us to the Pi's active-owner set
  /// after a silent detach, and keeps the chat self-healing without user
  /// action. Canceled in [dispose].
  Timer? _attachHeartbeat;

  PeerRecord? _activePeer;
  String _activeRoomId = 'main';
  bool _bootstrapping = true;
  bool _disposed = false;

  List<ChatMessage> _messages = const [];
  StreamingMessage? _streaming;
  bool _working = false;
  List<QueuedMsg> _queuedMessages = const [];
  // Plan/57 — interactive extension_ui_request awaiting an answer (ask_user).
  ExtensionUiRequest? _pendingUiRequest;
  // Plan/57 — last submit-result error for the pending request (null when none
  // / resolved). Surfaced to the modal so the user can retry instead of staring
  // at a closed/dismissed flow that's still blocked on desktop.
  String? _pendingUiError;
  RuntimeRecord _runtime = const RuntimeRecord();
  bool _pairingRevoked = false;
  String? _peerOfflineReason;
  ConnectionStatus? _lastStatus;

  // Current room's history flag, refreshed by SyncService.truncatedChanges.
  bool _historyTruncated = false;
  StreamSubscription<void>? _truncSub;

  // LOCAL(20261213-1): gate the first paint on the first applied snapshot so
  // a stale local window never flashes while the sync is still in flight.
  // The timer is the offline fallback — an unreachable peer must not leave
  // the chat on a spinner forever.
  bool _historyReady = true;
  StreamSubscription<String?>? _historyAppliedSub;
  Timer? _historyReadyFallback;

  /// Plan/125 — optional collaborators. Null in older tests / plain
  /// constructions: the chat still works, it just loses first-frame window
  /// cache, durable drafts and the model-list warm-up.
  final ChatWindowCache? _windowCache;
  final DraftStore? _drafts;
  final IActionsRepository? _actions;
  bool _modelsPrefetched = false;

  /// Plan/125 — true when the constructor painted a cached window. Those
  /// rows WERE the applied history of that room (the cache is only fed from
  /// `_onMessages`), so bootstrap must not re-gate them behind a spinner
  /// while it waits for a snapshot this process has not seen yet.
  bool _warmSeeded = false;

  ChatViewModel(
    this._read,
    this._sync,
    this._conn,
    this._prefs,
    this._storage, {
    ChatWindowCache? windowCache,
    DraftStore? drafts,
    IActionsRepository? actions,
  }) : _windowCache = windowCache,
       _drafts = drafts,
       _actions = actions,
       super(const ChatReady(messages: [])) {
    // Plan/125 — paint the last window of the room the user is coming back
    // to on THIS frame, before Hive / the first snapshot. Only meaningful
    // when a peer/room is already selected (a cold Home → Chat with no
    // selection keeps the empty ChatReady). _bootstrap overwrites `_messages`
    // once the SSOT publishes; until then the warm rows are the SSOT we have.
    final seedEpk = _prefs.selectedPeerEpk;
    if (seedEpk != null) {
      final warm = _windowCache?.peek('$seedEpk:${_prefs.selectedRoomId ?? 'main'}');
      if (warm != null) {
        _messages = warm;
        _historyReady = true;
        _warmSeeded = true;
        emit(ChatReady(messages: warm, historyReady: true));
      }
    }
    // Plan/32f — do NOT seed _streaming/_working from the shared SyncService
    // here: it may still be bound to the PREVIOUS chat (this VM is recreated
    // on session switch, before _bootstrap rebinds via activate). Seeding now
    // would briefly paint the old chat's streaming bubble / working pill. We
    // seed AFTER activate() in _bootstrap, when the sync owns THIS session.
    _streamingSub = _sync.streamingStream.listen(_onStreaming);
    _workingSub = _sync.workingStream.listen(_onWorking);
    _queuedSub = _sync.queuedStream.listen(_onQueued);
    _eventSub = _sync.events.listen(_onEvent);
    _providerFailureSub = _sync.providerFailureChanges.listen(
      (_) => _recompute(),
    );
    _uiReqSub = _sync.extensionUiRequestStream.listen(_onExtensionUiRequest);
    _roomsSub = _conn.roomsStream.listen((_) {
      _recompute();
      // Plan/126 #1 — room.model lives outside ChatReady ==, so a
      // model_set echo (or external room_meta_updated) produces an equal
      // state that emit() drops; the AppBar model chip must still refresh.
      notify();
    });
    _statusSub = _conn.statusStream.listen(_onStatus);
    // ignore: discarded_futures
    _bootstrap();
  }

  // --- AppBar-facing getters (relay/connection queries, not message data) ---

  PeerRecord? get activePeer => _activePeer;

  RoomInfo? get activeRoom {
    final epk = _activePeer?.remoteEpk;
    if (epk == null) return null;
    for (final r in _conn.roomsFor(epk)) {
      if (r.roomId == _activeRoomId) return r;
    }
    return null;
  }

  bool get isRoomLive {
    final epk = _activePeer?.remoteEpk;
    if (epk == null) return false;
    return _conn.isRoomLive(epk, _activeRoomId);
  }

  /// Whole-turn working signal for the room THIS chat is viewing — the
  /// same mechanism as the Home dot. The relay broadcasts `meta.working`
  /// per-room (turn_start/turn_end), so switching to another chat never
  /// inherits the previous one's working state (previously `_working`
  /// was a single global flag that leaked across sessions).
  ///
  /// OR'd with the local SyncService signals for the CONNECTED session:
  /// `_working` is set optimistically on send (before the relay's
  /// turn_start round-trips) and `_streaming != null` keeps the pill blue
  /// during token flow — both are reset by [SyncService.activate] on a
  /// session switch, so they only ever refer to the current chat.
  bool get isWorking {
    final epk = _activePeer?.remoteEpk;
    final roomWorking = epk != null && _conn.isRoomWorking(epk, _activeRoomId);
    return roomWorking || _working || _streaming != null;
  }

  /// The id to `cancel` to stop the in-flight reply (the user message the
  /// agent is answering). Null when idle. Prefers the live streaming target,
  /// falls back to the SyncService's tracked turn id.
  String? get cancelTargetId =>
      _streaming?.inReplyTo ??
      _sync.workingReplyTo ??
      (isWorking ? 'working' : null);

  List<QueuedMsg> get queuedMessages => _queuedMessages;
  String? get queuedText =>
      _queuedMessages.isEmpty ? null : _queuedMessages.first.text;

  void queueMessage(String text) {
    unawaited(_sync.queueMessage(text));
  }

  void setQueuedMessage(String text) => queueMessage(text);

  void clearQueuedMessage([String? id]) {
    unawaited(_sync.clearQueuedMessage(id));
  }

  void clearQueuedMessages() {
    unawaited(_sync.clearQueuedMessages());
  }

  /// Plan/125 — durable composer text for the ACTIVE (epk, room). Empty
  /// until bootstrap has scoped the peer; InputBar then seeds its controller
  /// on the first build (the page keys the bar by (epk, room) so a room
  /// switch rebuilds with the other room's draft).
  String get composerDraft {
    final epk = _activePeer?.remoteEpk;
    if (epk == null) return '';
    return _drafts?.peek(epk, _activeRoomId) ?? '';
  }

  /// Called by InputBar on every text change. Empty text deletes the key.
  void saveDraft(String text) {
    final epk = _activePeer?.remoteEpk;
    if (epk == null) return;
    _drafts?.save(epk, _activeRoomId, text);
  }

  /// Plan/126 — live quote injection into the open composer. InputBar
  /// listens and appends a markdown blockquote; we also persist the
  /// merged draft so a room switch / process death keeps it.
  final ValueNotifier<String?> composerInsert = ValueNotifier<String?>(null);

  /// Item 6 — verbatim composer insertion (the @ file picker inserts
  /// `@<relative path>` here; InputBar appends it without quoting).
  final ValueNotifier<String?> composerPlainInsert = ValueNotifier<String?>(
    null,
  );
  /// Plan/125 — warm the actions model cache so the first open of the quick
  /// actions sheet (or attachment picker) does not wait a full list_models
  /// round-trip. Failure is swallowed: the sheet's own fetch path is the
  /// source of truth and already handles offline.
  Future<void> _prefetchModels() async {
    if (_modelsPrefetched) return;
    _modelsPrefetched = true;
    final actions = _actions;
    if (actions == null) return;
    try {
      await actions.listModels();
    } on ActionFailure {
      // Offline / no live Pi — allow a retry on the next online edge; the
      // sheet's own fetch path remains the source of truth.
      _modelsPrefetched = false;
    } catch (_) {
      _modelsPrefetched = false;
    }
  }

  // ---------------------------------------------------------------------------

  Future<void> _bootstrap() async {
    final epk = _prefs.selectedPeerEpk;
    final roomId = _prefs.selectedRoomId ?? 'main';
    if (epk == null) {
      _bootstrapping = false;
      emit(const ChatNoPeer());
      return;
    }
    final peer = await _storage.loadPeer(epk);
    if (_disposed) return;
    if (peer == null) {
      _bootstrapping = false;
      emit(const ChatNoPeer());
      return;
    }
    final sessionPeer = peer.copyWith(roomId: roomId);
    _activePeer = sessionPeer;
    _activeRoomId = roomId;

    // Bind transport before the singleton writer. Otherwise a same-peer room
    // switch can briefly accept old-room frames while SyncService already
    // writes to the new room.
    _conn.switchRoom(roomId);
    if (_conn.activePeer?.remoteEpk != sessionPeer.remoteEpk) {
      await _conn.switchTo(sessionPeer);
      if (_disposed) return;
      _conn.switchRoom(roomId);
    }

    // Bind the writer + watch the DB for this (peer, room).
    await _sync.activate(epk, roomId);
    if (_disposed) return;

    // Attach heartbeat: the room-open traffic (session_sync) already
    // re-attaches us once; the timer keeps re-asserting it so a silent
    // extension-side detach heals within one interval instead of stranding
    // the user on a frozen chat.
    _attachHeartbeat?.cancel();
    // Fire one ping immediately — a fresh app process re-asserts liveness
    // within the first second instead of waiting a full interval.
    // LOCAL(patch room scoping): pings carry the room being viewed so the
    // extension can attach the right session and detach the others.
    _conn.ping(room: roomId);
    _attachHeartbeat = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _conn.ping(room: _activeRoomId),
    );
    // Plan/32f — now that the writer owns THIS session (activate reset the
    // turn state on a switch, or kept it when re-entering the same session),
    // seed the in-memory streaming/working from it. Doing this here instead of
    // the constructor avoids inheriting the previous chat's bubble/pill.
    _streaming = _sync.streaming;
    _working = _sync.isWorking;
    _queuedMessages = _sync.queuedMessages;
    _msgsSub = _read.watchMessages(epk, roomId).listen(_onMessages);
    _runtimeSub = _read.watchRuntime(epk, roomId).listen(_onRuntime);

    // LOCAL(20261113-5): seed this room's truncation flag and keep following
    // it — the next session_history (re)deliveries flip it on/off.
    _truncSub?.cancel();
    _historyTruncated = _sync.isTruncated(epk, roomId);
    _truncSub = _sync.truncatedChanges.listen((_) {
      _historyTruncated = _sync.isTruncated(epk, roomId);
      _recompute();
    });

    // LOCAL(20261213-1): hold cached rows back until this room's first
    // snapshot lands (or the fallback fires).
    _historyAppliedSub?.cancel();
    _historyReadyFallback?.cancel();
    // A warm-seeded window is last-painted applied history: do not re-gate.
    _historyReady = _sync.hasAppliedHistory(epk, roomId) || _warmSeeded;
    _historyAppliedSub = _sync.historyAppliedChanges.listen((key) {
      if (key != null && key != '$epk:$roomId') return;
      if (_historyReady) return;
      _historyReady = true;
      _historyReadyFallback?.cancel();
      _recompute();
    });
    if (!_historyReady) {
      _historyReadyFallback = Timer(const Duration(milliseconds: 1500), () {
        if (_historyReady) return;
        _historyReady = true;
        _recompute();
      });
    }

    _bootstrapping = false;
    _sync.requestSync();
    unawaited(_prefetchModels());
    _recompute();
  }

  void _onMessages(List<MessageRecord> rows) {
    _messages = [for (final r in rows) r.toChatMessage()];
    final epk = _activePeer?.remoteEpk;
    if (epk != null) {
      _windowCache?.put('$epk:$_activeRoomId', _messages);
    }
    _recompute();
  }

  void _onStreaming(StreamingMessage? s) {
    _streaming = s;
    _recompute();
  }

  void _onWorking(bool working) {
    _working = working;
    _recompute();
  }

  void _onQueued(List<QueuedMsg> messages) {
    _queuedMessages = messages;
    _recompute();
  }

  /// Plan/32g — `true` once a real runtime (connection/presence) has been read
  /// from the box. Until then the AppBar trusts the `initialOnline` hint Home
  /// passed (the tile's live state) so the status dot doesn't flash
  /// "reconnecting" on the default runtime before the first read.
  bool get connectionResolved => _connectionResolved;
  bool _connectionResolved = false;

  void _onRuntime(RuntimeRecord r) {
    _runtime = r;
    _connectionResolved = true;
    _recompute();
  }

  void _onStatus(ConnectionStatus s) {
    final wasOnline = _lastStatus is StatusOnline;
    final nowOnline = s is StatusOnline;
    _lastStatus = s;
    // Auto re-sync on a fresh online edge so the chat catches up.
    if (nowOnline && !wasOnline) {
      // WS retry can snap ConnectionManager to a stale cwd — re-align
      // before SessionSync so history + sends target THIS chat.
      if (_conn.activeRoomId != _activeRoomId) {
        _conn.switchRoom(_activeRoomId);
      }
      _sync.requestSync();
      unawaited(_prefetchModels());
    }
    _recompute();
  }

  void _onEvent(SessionEvent e) {
    if (e is PairingRevoked) {
      _pairingRevoked = true;
    } else if (e is PeerWentOffline) {
      _peerOfflineReason = e.rawReason;
    }
    _recompute();
  }

  /// Plan/57 — interactive extension_ui_request arrived (ask_user via pi-ask).
  ///
  /// A `notify` whose id matches the open request is either:
  ///  - a `completed` dismiss (notify_type absent/info) → close the modal, OR
  ///  - a submit-result warning (notify_type warning/error) → keep the modal
  ///    open and surface the message so the user can retry.
  /// Any non-notify request opens/replaces the modal (and clears a prior error).
  void _onExtensionUiRequest(ExtensionUiRequest req) {
    if (req.method == ExtensionUiMethod.notify) {
      final matchesOpen =
          _pendingUiRequest != null && req.id == _pendingUiRequest!.id;
      if (matchesOpen) {
        final isWarning =
            req.notifyType == 'warning' || req.notifyType == 'error';
        if (isWarning) {
          _pendingUiError = (req.message?.isNotEmpty ?? false)
              ? req.message
              : 'Answer was not accepted.';
        } else {
          _pendingUiRequest = null;
          _pendingUiError = null;
        }
      }
      // Unmatched notifies (stand-alone notices) are ignored in v1.
    } else {
      _pendingUiRequest = req;
      _pendingUiError = null;
    }
    _recompute();
  }

  void _recompute() {
    if (_disposed) return;
    // Plan/125 — keep the Pi-liveness probe matched to this chat's turn.
    _conn.setFastProbe(fast: isWorking);
    emit(_compose());
  }

  ChatState _compose() {
    // No "loading"/connecting screen — once a peer is selected we always
    // render ChatReady (empty until the DB/stream delivers rows) and just
    // replace it as updates arrive. The connecting/offline status is shown
    // inline (banner + presence dot via isOffline/peerPresence), never as a
    // full-screen spinner, so entering the chat doesn't flicker.
    if (_activePeer == null) {
      return _bootstrapping
          ? const ChatReady(messages: [])
          : const ChatNoPeer();
    }
    final isOnline = _runtime.connection == RuntimeConnection.online;
    final isOffline = !isOnline;
    final peerPresence = _runtime.presence == RuntimePresence.alive
        ? const PresenceOnline() as PresenceState
        : const PresenceOffline(sinceTs: 0);

    return ChatReady(
      messages: _messages,
      streaming: _streaming,
      currentProviderFailureId:
          _sync.activeEpk == _activePeer?.remoteEpk &&
              _sync.activeRoomId == _activeRoomId
          ? _sync.currentProviderFailureId
          : null,
      historyTruncated: _historyTruncated,
      historyReady: _historyReady,
      isOffline: isOffline,
      pairingRevoked: _pairingRevoked,
      peerOfflineReason: _peerOfflineReason,
      peerPresence: peerPresence,
      isWorking: isWorking,
      queuedMessages: _queuedMessages,
      pendingUiRequest: _pendingUiRequest,
      pendingUiError: _pendingUiError,
    );
  }

  // --- Commands (writer = SyncService; lifecycle = ConnectionManager) ---

  RelaySwitcher get relaySwitcher => RelaySwitcher(_conn, _prefs);

  String? _lastRetriedId;
  bool _stillSelected(String epk) =>
      !_disposed &&
      !_bootstrapping &&
      _prefs.selectedPeerEpk == epk &&
      (_prefs.selectedRoomId ?? 'main') == _activeRoomId;

  UserMsg? get retryCandidate {
    final epk = _activePeer?.remoteEpk;
    final current = state;
    if (epk == null ||
        !_stillSelected(epk) ||
        current is! ChatReady ||
        current.isOffline ||
        current.pairingRevoked ||
        current.peerOfflineReason != null ||
        current.peerPresence is PresenceOffline ||
        current.pendingUiRequest != null ||
        isWorking ||
        !_sync.canRetryIn(epk, _activeRoomId)) {
      return null;
    }
    final candidate = retryableLastUserMessage(current.messages);
    return candidate?.id == _lastRetriedId ? null : candidate;
  }

  /// Plan/123 — remove a settled unconfirmed/notSent user bubble (local only).
  /// Item 5 — forward hand-off: activate another (peer, room) in place.
  /// Cancels the per-session subscriptions first (a re-run of [_bootstrap]
  /// re-assigns them without cancelling, which would leak the old room's
  /// stream), flips the persisted selection, then re-runs the bootstrap
  /// sequence — the same path Home's openSession uses, so transport,
  /// writer and history all bind to the new session. [draft] pre-fills the
  /// target composer (the forward flow writes the forwarded text there).
  Future<void> switchSession(
    String epk,
    String roomId, {
    String? draft,
  }) async {
    if (_disposed) return;
    _attachHeartbeat?.cancel();
    _attachHeartbeat = null;
    _msgsSub?.cancel();
    _msgsSub = null;
    _runtimeSub?.cancel();
    _runtimeSub = null;
    _truncSub?.cancel();
    _truncSub = null;
    _historyAppliedSub?.cancel();
    _historyAppliedSub = null;
    _historyReadyFallback?.cancel();
    _historyReadyFallback = null;
    _historyReady = false;
    await _prefs.setSelectedRoom(epk: epk, roomId: roomId);
    await _bootstrap();
    if (_disposed) return;
    if (draft != null && draft.isNotEmpty) {
      _drafts?.save(epk, roomId, draft);
    }
  }

  Future<void> deleteUserMessage(UserMsg message) =>
      _sync.deleteUnconfirmedUserMessage(message.id);

  Future<void> retryLastFailure(UserMsg expected) async {
    final candidate = retryCandidate;
    final epk = _activePeer?.remoteEpk;
    // Revalidate on tap: a rebuilt or switched chat must not send a stale row.
    if (candidate == null || !identical(candidate, expected) || epk == null) {
      return;
    }
    _lastRetriedId = candidate.id;
    await _sync.retryMessage(
      candidate,
      epk,
      _activeRoomId,
      () => _stillSelected(epk),
    );
  }

  bool get composerSelected {
    final epk = _activePeer?.remoteEpk;
    return epk != null &&
        _stillSelected(epk) &&
        _sync.activeEpk == epk &&
        _sync.activeRoomId == _activeRoomId;
  }

  Future<void> sendMessage(String text, {MessageImage? image}) async {
    if (!composerSelected) throw const DraftSendRejected.sessionChanged();
    await _sync.sendMessage(
      text,
      image: image,
      streamingBehavior: isWorking ? UserMessageStreamingBehavior.steer : null,
    );
  }

  Future<void> cancel(String targetId) => _sync.cancel(targetId);

  Future<void> approveTool(String toolCallId, ApproveDecision decision) =>
      _sync.approveTool(toolCallId, decision);

  /// Plan/57 — submit (or cancel) an interactive extension_ui_request.
  ///
  /// Does NOT clear the pending request optimistically: pi-ask may reject the
  /// answer (`invalid_answer`) without emitting `completed`, which would close
  /// the modal and leave the flow blocked on desktop (dead end). The modal stays
  /// open in a "submitting" state and closes only on the `completed` dismiss
  /// notify. A rejected answer surfaces as [_pendingUiError] for retry. We do
  /// clear any prior error here so a retry stops showing the old message.
  /// A send that never left the device (no live channel) errors immediately —
  /// no point spinning 25s toward the sheet's backstop.
  Future<void> respondExtensionUi(ExtensionUiResponse resp) async {
    _pendingUiError = null;
    _recompute();
    final sent = await _sync.respondExtensionUi(resp);
    if (!sent) {
      _pendingUiError = 'Not connected — check the link to Pi and retry.';
      _recompute();
    }
  }

  Future<void> clearActiveSession() async {
    // Plan/125 — a wiped room must not flash the old window on re-entry.
    final epk = _activePeer?.remoteEpk;
    if (epk != null) {
      _windowCache?.invalidate('$epk:$_activeRoomId');
    }
    _messages = const [];
    _streaming = null;
    _working = false;
    _queuedMessages = const [];
    _recompute();
    await _sync.clearActiveSession();
  }

  Future<void> reconnect() async {
    final peer = _activePeer;
    if (peer == null) return;
    _peerOfflineReason = null;
    // No connecting spinner — keep the current messages on screen and let the
    // status update inline as the connection comes back.
    _recompute();
    await _conn.switchTo(peer);
  }

  @override
  void dispose() {
    _disposed = true;
    composerInsert.dispose();
    // Plan/125 — the chat is gone; drop back to the idle 25s probe so a
    // background turn cannot keep the 8s radio awake forever.
    _conn.setFastProbe(fast: false);
    _attachHeartbeat?.cancel();
    _msgsSub?.cancel();
    _runtimeSub?.cancel();
    _historyAppliedSub?.cancel();
    _historyReadyFallback?.cancel();
    _streamingSub?.cancel();
    _workingSub?.cancel();
    _queuedSub?.cancel();
    _eventSub?.cancel();
    _providerFailureSub?.cancel();
    _uiReqSub?.cancel();
    _roomsSub?.cancel();
    _statusSub?.cancel();
    _truncSub?.cancel();
    super.dispose();
  }
}
