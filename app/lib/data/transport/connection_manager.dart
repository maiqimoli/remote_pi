// ConnectionManager — lifecycle of the relay connection.
//
// State machine:
//
//   [noPeer] → connect() → [connecting] → success → [online]
//                              ↓                         ↓
//                           failure               (WS close or 2 ping misses)
//                              ↓                         ↓
//                          [offline] ←── canRetry=false
//                          [retrying] ←── backoff 1→2→5→10→30s
//                              ↓
//                          connect() → [connecting] → …
//
// Ping: idle every 25 s; while a chat turn is working/streaming the caller
// switches the probe to 8 s via [setFastProbe] (Plan/125) so a dead peer is
// marked offline in ~24s instead of ~75s. `_missedPings` increments per tick
// BEFORE sending the next ping; inbound traffic (handled by the channel
// listener) resets the counter back to 0. Three consecutive misses →
// `_markActiveRoomOffline` (the WS itself stays up; see Plan-18).
//
// Post plan offline-loop (4 patches):
//
//  A) `_channelSub` is stored and cancelled on every transition. The old
//     channel's `onDone` (triggered by the relay killing it on duplicate
//     auth) can no longer leak into a retry storm.
//  B) `_retryAttempt` is no longer reset on factory success — only when
//     the channel listener receives real inbound traffic. With the Pi down
//     the WS keeps re-authenticating against the relay; without this fix
//     the backoff stayed pinned at 1s.
//  C) `_startPing` increments `_missedPings` per tick before sending the
//     ping. Inbound (`_watchChannel` listener) is the only path that
//     zeroes it; with the Pi offline three ticks mark the room offline
//     (Plan-18: the WS stays up) without a leaky-bucket race.

import 'dart:async';

import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/epk_encoding.dart';
import 'package:app/domain/contracts/service.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter/foundation.dart';

// ---------------------------------------------------------------------------
// Status model
// ---------------------------------------------------------------------------

sealed class ConnectionStatus {
  const ConnectionStatus();
}

class StatusNoPeer extends ConnectionStatus {
  const StatusNoPeer();
}

class StatusConnecting extends ConnectionStatus {
  const StatusConnecting();
}

class StatusOnline extends ConnectionStatus {
  final IChannel channel;
  const StatusOnline(this.channel);
}

class StatusRetrying extends ConnectionStatus {
  final Duration nextRetry;
  final int attempt; // 0-based
  const StatusRetrying({required this.nextRetry, required this.attempt});
}

class StatusOffline extends ConnectionStatus {
  final String reason;
  final bool canRetry;
  const StatusOffline({required this.reason, this.canRetry = true});
}

// ---------------------------------------------------------------------------
// Backoff sequence (seconds)
// ---------------------------------------------------------------------------

const _kBackoff = [1, 2, 5, 10, 30];

Duration _backoffFor(int attempt) =>
    Duration(seconds: _kBackoff[attempt.clamp(0, _kBackoff.length - 1)]);

// ---------------------------------------------------------------------------
// Factory typedef — injectable for tests
// ---------------------------------------------------------------------------

/// Called to establish a new connection for a given peer.
/// Returns an [IChannel] on success, throws on failure.
typedef ConnectionFactory =
    Future<IChannel> Function(PeerRecord peer, CancelToken cancel);

/// plan/72 — factory for a DIRECT (same-LAN) connection. [wsUrl] is the
/// full `ws://<lan_addr>:<port>` the peer advertised via presence.lan_addr
/// (pi-extension LanServer). Implementations must throw on failure — the
/// caller falls back to the relay [ConnectionFactory].
typedef DirectConnectionFactory =
    Future<IChannel> Function(PeerRecord peer, CancelToken cancel, String wsUrl);

class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

// ---------------------------------------------------------------------------
// ConnectionManager
// ---------------------------------------------------------------------------

class ConnectionManager extends Service {
  final ConnectionFactory _factory;
  final DirectConnectionFactory? _lanFactory;
  final PairingStorage _storage;

  final _statusController = StreamController<ConnectionStatus>.broadcast();
  // plan/127 R4 — fires when the active relay announces graceful shutdown.
  final _relayShutdownController = StreamController<void>.broadcast();
  // Presence (plano 12): map per remote_epk + a broadcast stream the UI
  // listens to. The map is emitted whole on every change for simple
  // diffing on the consumer side.
  final Map<String, PresenceState> _presence = <String, PresenceState>{};
  final _presenceController =
      StreamController<Map<String, PresenceState>>.broadcast();
  // Plan 17 — rooms tracking. Keys are STANDARD base64 epks (matches
  // presence map). Each value is the canonical room list for that peer.
  // Plan-17 follow-up — `_roomsByPeer` is the CANONICAL set (cached +
  // currently announced). `_liveRoomIds` tracks which roomIds are
  // alive RIGHT NOW (in the relay snapshot). Rooms in `_roomsByPeer`
  // but not in `_liveRoomIds` are "offline" (last-seen state).
  final Map<String, List<RoomInfo>> _roomsByPeer = <String, List<RoomInfo>>{};
  final Map<String, Set<String>> _liveRoomIds = <String, Set<String>>{};
  final _roomsController =
      StreamController<Map<String, List<RoomInfo>>>.broadcast();
  final _roomWorkingUpdates =
      StreamController<({String peer, String roomId, bool working})>.broadcast(
        sync: true,
      );
  final _roomModelChanges =
      StreamController<({String peer, String roomId, int before})>.broadcast(
        sync: true,
      );
  final _liveModels = <(String, String), String>{};
  final _localModelHints =
      <(String, String), ({int order, Set<String> labels})>{};
  int _chatEventOrder = 0;
  bool _roomsRestored = false;
  ConnectionStatus _status = const StatusNoPeer();
  PeerRecord? _activePeer;
  // Plan 17 — active room on the destination Pi. 'main' is the implicit
  // default and matches the per-cwd room a Pi opens.
  String _activeRoomId = 'main';
  int _chatTargetRevision = 0;
  bool _chatTransportClosing = false;

  Timer? _retryTimer;
  Timer? _pingTimer;

  /// Plan/125 — Pi-liveness probe period. Idle 25s keeps battery/traffic
  /// flat; the open chat boosts it while a turn is in flight.
  static const Duration _pingIntervalIdle = Duration(seconds: 25);
  static const Duration _pingIntervalActive = Duration(seconds: 8);
  Duration _pingInterval = _pingIntervalIdle;
  PeerRecord? _pingPeer;
  IChannel? _pingChannel;
  // Plan-18 follow-up — watchdog timer that periodically checks for
  // "stuck offline" state (active peer set but status not online and
  // no retry / connect in flight). When detected, forces a fresh
  // _scheduleRetry. Belt-and-suspenders against any code path that
  // accidentally drops the retry chain.
  Timer? _watchdogTimer;

  /// Desync guard - periodic authoritative snapshot re-check (45s while
  /// online). Heals missed room_ended/room_announced pushes.
  Timer? _reconcileTimer;
  CancelToken? _connectCancel;
  StreamSubscription<ServerMessage>? _channelSub;
  StreamSubscription<ControlInbound>? _controlSub;
  // List currently subscribed for presence (so reconnect can replay it).
  List<String> _subscribedEpks = const [];
  int _missedPings = 0;
  int _retryAttempt = 0;
  // Tracks the last-running connect token so the watchdog can tell
  // whether a connect is in flight (without poking at the live token).
  bool _connectInFlight = false;

  // Debounce timers — relay's control-frame firehose (peer_online +
  // presence + rooms snapshots, often dozens per second when multiple
  // devices reconnect) is filtered upstream by the dedup in
  // [_onControl], but legitimate changes still arrive in tight bursts
  // (e.g. cwd switch publishes a new RoomAnnounced + RoomsSnapshot
  // back-to-back). Coalesce those into a single emit per window so
  // downstream listeners (HomeViewModel → Flutter widget rebuilds)
  // see one update instead of three.
  Timer? _presenceEmitTimer;
  Timer? _roomsEmitTimer;
  final Duration _emitDebounce;

  ConnectionManager({
    required ConnectionFactory factory,
    required PairingStorage storage,
    DirectConnectionFactory? lanFactory,
    Duration emitDebounce = const Duration(milliseconds: 50),
  }) : _factory = factory,
       _lanFactory = lanFactory,
       _storage = storage,
       _emitDebounce = emitDebounce {
    _startWatchdog();
  }

  /// Plan-18 follow-up — periodically checks for stuck offline state
  /// and forces a reconnect attempt. Runs every 15s. Cheap; only
  /// fires the actual `_scheduleRetry` when the conditions match.
  void _startWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      final peer = _activePeer;
      if (peer == null) return;
      if (_status is StatusOnline) return;
      if (_connectInFlight) return;
      if (_retryTimer != null) return;
      // We SHOULD be reconnecting but nothing's scheduled and no
      // attempt is in flight. Kick the retry chain.
      _scheduleRetry(peer);
    });
  }

  ConnectionStatus get status => _status;
  Stream<ConnectionStatus> get statusStream => _statusController.stream;

  /// Fires when the active relay sends `server_shutdown` before exiting.
  Stream<void> get relayShutdownStream => _relayShutdownController.stream;

  IChannel? get channel =>
      _status is StatusOnline ? (_status as StatusOnline).channel : null;

  /// The peer this manager is currently driving (online, connecting, or
  /// retrying). Null when there is no active peer (NoPeer / Offline-noRetry
  /// / fresh after disconnect()).
  PeerRecord? get activePeer => _activePeer;

  // ---- Presence (plano 12) -------------------------------------------------

  /// Stream of full presence-map snapshots. Subscribers should treat each
  /// event as the canonical state for all keys present in the map.
  Stream<Map<String, PresenceState>> get presenceStream =>
      _presenceController.stream;

  /// Current presence for an epk (or [PresenceUnknown] if never observed).
  /// Accepts either url-safe (PairingStorage) or standard base64; the map
  /// itself is keyed in standard form (see [_onControl]).
  PresenceState presenceFor(String epk) =>
      _presence[toStandardB64(epk)] ?? const PresenceUnknown();

  /// Full snapshot copy of the current presence map. Keys are standard
  /// base64 — UI code that compares against `PeerRecord.remoteEpk`
  /// (url-safe) should also call [toStandardB64] before lookup. The Home
  /// tile / chat resolver do this via [presenceFor].
  Map<String, PresenceState> get presenceSnapshot =>
      Map.unmodifiable(_presence);

  // ---- Rooms (plan 17) -----------------------------------------------------

  /// Stream of full room-map snapshots. Each event is the canonical
  /// list of rooms per peer (standard-base64 keys).
  Stream<Map<String, List<RoomInfo>>> get roomsStream =>
      _roomsController.stream;

  Map<String, List<RoomInfo>> get roomsSnapshot => _roomsSnapshot();

  /// Explicit working updates for live rooms. Unlike the debounced room
  /// view, these exclude snapshots and local corrections and keep both edges
  /// of a short turn, even when the cached display value did not change.
  Stream<({String peer, String roomId, bool working})> get roomWorkingUpdates =>
      _roomWorkingUpdates.stream;

  /// Order live chat evidence and model confirmations on this device only.
  int nextChatEventOrder() => ++_chatEventOrder;

  Stream<({String peer, String roomId, int before})> get roomModelChanges =>
      _roomModelChanges.stream;

  /// The same local switch may produce both an ACK and a metadata update.
  /// Only the ACK confirms it for chat; a matching display label lets us
  /// avoid treating the second signal as an independent external switch.
  void trackModelSet(
    String peer,
    String roomId,
    int order,
    Iterable<String> labels,
  ) {
    _localModelHints[(toStandardB64(peer), roomId)] = (
      order: order,
      labels: labels.map(_cleanModel).nonNulls.toSet(),
    );
  }

  void forgetModelSet(String peer, String roomId, int order) {
    final key = (toStandardB64(peer), roomId);
    if (_localModelHints[key]?.order == order) _localModelHints.remove(key);
  }

  void confirmModelSet(String peer, String roomId, int requestedAt) {
    if (!_roomModelChanges.isClosed) {
      _roomModelChanges.add((
        peer: toStandardB64(peer),
        roomId: roomId,
        before: requestedAt,
      ));
    }
  }

  /// Rooms for a single peer (or empty list if none known yet). Accepts
  /// url-safe or standard base64.
  List<RoomInfo> roomsFor(String epk) =>
      List.unmodifiable(_roomsByPeer[toStandardB64(epk)] ?? const []);

  /// Active destination room (the Pi-side room id). 'main' = default.
  String get activeRoomId => _activeRoomId;

  /// Changes synchronously with the destination, including A → B → A on
  /// the same socket. Status/room streams alone cannot fence a pending send.
  int get chatTargetRevision => _chatTargetRevision;
  IChannel? get chatChannel => _chatTransportClosing ? null : channel;

  void _setRoomTarget(String room) {
    if (_activeRoomId == room) return;
    _activeRoomId = room;
    _chatTargetRevision++;
  }

  /// App-level ping — an inner `ping` frame the Pi extension answers `pong`.
  ///
  /// WHY this exists: a transient relay-side blip can detach this peer from
  /// the extension's active-owner set while our WS stays "online" (no retry
  /// fires, no offline→online edge → no re-sync). The extension then drops
  /// ALL broadcasts to us, freezing the chat until the user re-enters the
  /// room. The extension's auto-listener re-attaches on ANY inner message
  /// from a known peer, so the heartbeat bounds that self-heal to one
  /// interval instead of "whenever the user next acts".
  void ping({String? room}) {
    final s = _status;
    if (s is StatusOnline) {
      //LOCAL(patch room scoping): room travels with the heartbeat so the
      //extension can scope attachment to the room being viewed.
      unawaited(s.channel.send(Ping(id: _newId(), room: room)));
    }
  }

  /// Plan/125 — boost the Pi-liveness probe while the open chat has an
  /// in-flight turn. 3 misses at 8s marks the room offline in ~24s instead
  /// of ~75s, so a dead peer during streaming is visible this side of
  /// "the spinner has been spinning for a minute". Idle callers (Home,
  /// disposed chat) go back to 25s.
  void setFastProbe({required bool fast}) {
    final next = fast ? _pingIntervalActive : _pingIntervalIdle;
    if (next == _pingInterval) return;
    _pingInterval = next;
    final peer = _pingPeer;
    final ch = _pingChannel;
    if (peer == null || ch == null) return;
    if (_status is! StatusOnline) return;
    // Timer.periodic cannot change its period in place — restart. Keep
    // _missedPings so a boost mid-silence does not forgive a miss.
    _pingTimer?.cancel();
    _startPing(peer, ch);
  }

  /// Test/telemetry hook: true while the 8s active probe is selected.
  bool get fastProbeActive => _pingInterval == _pingIntervalActive;

  /// Switch the destination room WITHOUT closing the current WS. The
  /// outer envelope's `room` field on subsequent sends will carry this
  /// value. Use when the user taps a different Pi cwd on Home.
  void switchRoom(String roomId) {
    if (roomId == _activeRoomId) {
      return;
    }
    _setRoomTarget(roomId);
    final active = _activePeer;
    if (active != null) {
      _activePeer = active.copyWith(roomId: roomId);
    }
    // Push down to the underlying WS transport so outbound envelopes
    // get the right `room` value.
    final cur = _status;
    if (cur is StatusOnline) {
      _propagateActiveRoom(roomId, cur.channel);
    }
    // Re-emit the rooms snapshot so derived per-active-room state
    // (ActionsRepository.activeRoomMeta → the Quick Actions sheet's current
    // model/thinking) recomputes for the NEW room. Switching cwd-rooms on the
    // same Mac doesn't change status/rooms otherwise, so without this the
    // sheet kept showing the previous chat's model.
    if (!_roomsController.isClosed) {
      _roomsController.add(_roomsSnapshot());
    }
  }

  void _propagateActiveRoom(String roomId, IChannel link) {
    // Sends a synthetic control frame ourselves NOT to the relay — we
    // just need a hook into the transport. PlainPeerChannel exposes
    // `setActiveRoom` via a hidden interface; for typing simplicity we
    // try the dynamic call. If the transport doesn't support it, we
    // silently skip and the default 'main' room is used.
    try {
      (link as dynamic).setActiveRoom(roomId);
    } catch (_) {
      // Tests / non-WS transports — fine to ignore.
    }
  }

  /// Subscribe (or re-subscribe) the relay to push presence AND room
  /// updates for [epks] (`peer_online` / `peer_offline` and
  /// `room_announced` / `room_ended` / `rooms` snapshot). Idempotent.
  /// Stored so the subscription is replayed automatically on
  /// reconnect via [_replaySubscriptions].
  ///
  /// Both subscriptions are sent together — historically this method
  /// only emitted `subscribe_presence`, which left a hole after the
  /// first pairing: `adopt()` runs before [_BootState] has had a
  /// chance to call this with the new peer, so `_subscribedEpks` is
  /// empty and `_replaySubscriptions` short-circuits. Home then
  /// subscribed (here) for presence only — never asking the relay to
  /// push rooms — and the first session tile only appeared after the
  /// next cold start (when boot() runs the full subscribe + connect
  /// path). Keeping presence/rooms in lockstep here closes that hole.
  ///
  /// IMPORTANT: every epk on the wire is base64 STANDARD — the relay's
  /// registry is keyed by what comes in `hello.pubkey` (always standard).
  /// Callers may pass url-safe (PairingStorage default) and we normalise
  /// once here. The internal cache (`_subscribedEpks`, `_presence` keys)
  /// is also kept in standard form so lookups don't have to coerce again.
  /// See `epk_encoding.dart` for the recurring-bug history.
  void subscribeToPeers(List<String> epks) {
    final standard = epks.map(toStandardB64).toList();
    _subscribedEpks = standard;
    final link = _controlLink;
    if (link == null) {
      return;
    }
    link.sendControl(subscribePresenceFrame(standard));
    link.sendControl(subscribeRoomsFrame(standard));
    if (standard.isNotEmpty) {
      link.sendControl(presenceCheckFrame(standard));
      link.sendControl(roomsCheckFrame(standard));
    }
  }

  /// One-shot snapshot request without changing the subscription.
  void refreshPresence([List<String>? epks]) {
    final link = _controlLink;
    if (link == null) return;
    final list = (epks ?? _subscribedEpks).map(toStandardB64).toList();
    if (list.isEmpty) return;
    link.sendControl(presenceCheckFrame(list));
  }

  /// Desync guard - every 45s while online, re-ask the relay for the
  /// authoritative rooms+presence snapshots. Pushes flow through the
  /// normal RoomsSnapshot / presence handlers, so a missed
  /// `room_ended` / `room_announced` (socket blip, relay restart)
  /// heals within one cycle instead of showing ghost online tiles.
  void _startRoomsReconcile() {
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      final link = _controlLink;
      if (link == null) return;
      if (_subscribedEpks.isEmpty) return;
      link.sendControl(presenceCheckFrame(_subscribedEpks));
      link.sendControl(roomsCheckFrame(_subscribedEpks));
    });
  }

  /// Current online channel cast to its control side, when supported.
  IControlLink? get _controlLink {
    final s = _status;
    if (s is! StatusOnline) return null;
    final ch = s.channel;
    return ch is IControlLink ? ch as IControlLink : null;
  }

  /// Open the WS and start driving a peer. Accepts an optional
  /// [preferredEpk] (plano 13) so the caller can express the user's
  /// authoritative choice — typically `Preferences.selectedPeerEpk`.
  /// When the preferred epk is not in storage (or omitted), falls back
  /// to `peers.first`.
  ///
  /// No-op when there is already an active peer (online, connecting, or
  /// retrying). In that case we still re-subscribe presence with the
  /// full peer list, since the storage may have changed.
  Future<void> boot({String? preferredEpk}) async {
    // Plan-17 follow-up — restore cached rooms from disk FIRST so
    // Home tiles render with last-known state even before the relay
    // pushes a fresh snapshot. Idempotent so reentrant boots are
    // harmless.
    await _restoreCachedRooms();
    if (_activePeer != null) {
      final peers = await _storage.listPeers();
      subscribeToPeers(peers.map((p) => p.remoteEpk).toList());
      return;
    }
    if (_status is StatusOnline) return;
    final peers = await _storage.listPeers();
    if (peers.isEmpty) {
      _emit(const StatusNoPeer());
      return;
    }
    // IMPORTANT: route through `subscribeToPeers` so the epks land in
    // `_subscribedEpks` already normalised to standard base64. Direct
    // assignment used to leave url-safe values here, and the
    // `_replaySubscriptions` call inside `_connect` would then send
    // `subscribe_presence` with the wrong encoding — relay indexes its
    // PresenceManager by standard (from `hello.pubkey`), would not
    // match, and Home dots stayed cinza intermittently (race with
    // `HomeViewModel._load` which DOES normalise). The WS isn't online
    // yet here, so subscribeToPeers will just store + defer; the actual
    // frames go out via `_replaySubscriptions` once `_connect` succeeds.
    subscribeToPeers(peers.map((p) => p.remoteEpk).toList());
    PeerRecord target;
    if (preferredEpk != null) {
      target = peers.firstWhere(
        (p) => p.remoteEpk == preferredEpk,
        orElse: () => peers.first,
      );
    } else {
      target = peers.first;
    }
    await _connect(target);
  }

  // Connect to a specific peer (used after fresh pairing).
  Future<void> connectTo(PeerRecord peer) => _connect(peer);

  /// Idempotent switch to another paired peer. If `peer` already matches
  /// [activePeer] AND we are Online, no-op. Otherwise tears down the
  /// current channel WITHOUT emitting a transient `StatusNoPeer` (plano
  /// 13) and starts a fresh connection — the visible transition becomes
  /// `Online → Connecting → Online`, never landing on NoPeer.
  Future<void> switchTo(PeerRecord peer) async {
    final fromEpk = _activePeer?.remoteEpk;
    if (fromEpk == peer.remoteEpk && _status is StatusOnline) {
      return;
    }
    await _teardownActive(emitNoPeer: false);
    await _connect(peer);
  }

  // Adopt a channel that was established by an external flow (e.g. the
  // pairing handshake). Skips the factory entirely — the channel is already
  // connected and ready for use.
  void adopt(IChannel channel, PeerRecord peer) {
    _cancelRetry();
    _cancelPing();
    _connectCancel?.cancel();
    _channelSub?.cancel();
    _channelSub = null;
    _controlSub?.cancel();
    _controlSub = null;
    if (_status is StatusOnline) {
      final old = (_status as StatusOnline).channel;
      if (!identical(old, channel)) {
        // Only close the PREVIOUS channel when it's actually a different
        // one — re-adopting the same channel (reconnect replay, tests) must
        // not close it out from under the new subscription.
        // ignore: unawaited_futures
        Future(() async {
          try {
            await old.close();
          } catch (_) {}
        });
      }
    }
    _retryAttempt = 0;
    _missedPings = 0;
    if (_activePeer?.remoteEpk != peer.remoteEpk) _chatTargetRevision++;
    _activePeer = peer;
    _propagateActiveRoom(_activeRoomId, channel);
    _emit(StatusOnline(channel));
    _startPing(peer, channel);
    _watchChannel(peer, channel);
    _watchControl(channel);
    _replaySubscriptions();
  }

  // Permanently disconnect and go to NoPeer.
  Future<void> disconnect() => _teardownActive(emitNoPeer: true);

  /// Shared implementation between [disconnect] and [switchTo]. When
  /// [emitNoPeer] is false (switch path), the `_status` is left as-is so
  /// a subsequent `_connect` can emit `StatusConnecting` directly,
  /// avoiding the visible Online → NoPeer → Connecting flicker that used
  /// to trip up `ChatViewModel._bootstrap`.
  Future<void> _teardownActive({required bool emitNoPeer}) async {
    _chatTransportClosing = true;
    _chatTargetRevision++;
    _cancelRetry();
    _cancelPing();
    _connectCancel?.cancel();
    _channelSub?.cancel();
    _channelSub = null;
    _controlSub?.cancel();
    _controlSub = null;
    if (_status is StatusOnline) {
      // LOCAL(20261113-8): a dead relay WS can hang close() forever
      // (no close frame ever arrives), which froze PairingViewModel.
      // onQrScanned -> _conn.disconnect() -> new transport never ran
      // and every scan attempt timed out with no pair_request sent.
      try {
        await (_status as StatusOnline).channel.close().timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
      } catch (_) {
        // Close errors are non-fatal — the socket is going away anyway.
      }
    }
    if (emitNoPeer) {
      _activePeer = null;
      _emit(const StatusNoPeer());
    }
    // When emitNoPeer is false, `_connect` will immediately overwrite
    // `_activePeer` and emit `StatusConnecting`, so we deliberately leave
    // the state alone here.
  }

  @override
  void dispose() {
    _cancelRetry();
    _cancelPing();
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _presenceEmitTimer?.cancel();
    _presenceEmitTimer = null;
    _roomsEmitTimer?.cancel();
    _roomsEmitTimer = null;
    _reconcileTimer?.cancel();
    _reconcileTimer = null;
    _channelSub?.cancel();
    _channelSub = null;
    _controlSub?.cancel();
    _controlSub = null;
    _statusController.close();
    _relayShutdownController.close();
    _presenceController.close();
    _roomWorkingUpdates.close();
    _roomModelChanges.close();
  }

  // ---------------------------------------------------------------------------

  Future<void> _connect(PeerRecord peer) async {
    _cancelRetry();
    _cancelPing();
    _connectCancel?.cancel();
    _channelSub?.cancel();
    _channelSub = null;
    _controlSub?.cancel();
    _controlSub = null;

    final token = CancelToken();
    _connectCancel = token;
    _connectInFlight = true;
    // Plan 17 fix — set the destination room from the persisted
    // PeerRecord BEFORE emitting StatusOnline so the very first send
    // after connect goes to the right (peer, room) on the relay. If
    // the PeerRecord predates this fix (`roomId == null`), we keep
    // `_activeRoomId = 'main'` and rely on the discovery flow in
    // `_onControl` to learn the real room from a subsequent
    // `room_announced` push and then update _activeRoomId + persist.
    //
    // Same-peer reconnect (WS retry after backgrounding): the `peer`
    // argument is often a stale capture from `_watchChannel` while
    // `switchRoom` already moved `_activeRoomId` for the cwd the user
    // is viewing. Trust the live selection — never clobber it from a
    // lagging peer.roomId (fixes header=cwd-A, messages/sync=cwd-B).
    final samePeer = _activePeer?.remoteEpk == peer.remoteEpk;
    if (samePeer && _activePeer?.roomId != null) {
      _activePeer = peer.copyWith(roomId: _activeRoomId);
    } else {
      // Keep a legacy peer unbound until room discovery can persist its
      // canonical room. Assigning the implicit `main` here would make
      // `_maybeAdoptLegacyRoom` treat it as already bound.
      _activePeer = peer;
      final boundRoom = peer.roomId ?? 'main';
      _setRoomTarget(boundRoom);
    }
    _emit(const StatusConnecting());

    try {
      final ch = await _connectWithLan(peer, token);
      if (token.isCancelled) {
        await ch.close();
        return;
      }
      _missedPings = 0;
      // Push down the active room to the WS so the outer envelope
      // carries it from frame 1 (factory creates a fresh WsTransport
      // every reconnect — default _activeRoom='main' unless we set).
      _propagateActiveRoom(_activeRoomId, ch);
      _emit(StatusOnline(ch));
      _startPing(peer, ch);
      _watchChannel(peer, ch);
      _watchControl(ch);
      _replaySubscriptions();
    } catch (e) {
      if (!token.isCancelled) _scheduleRetry(peer);
    } finally {
      // Only clear the flight flag if THIS call is still the active
      // attempt — a newer _connect may have superseded us.
      if (identical(_connectCancel, token)) _connectInFlight = false;
    }
  }

  void _watchControl(IChannel ch) {
    _controlSub?.cancel();
    if (ch is! IControlLink) {
      _controlSub = null;
      return;
    }
    _controlSub = (ch as IControlLink).controlFrames.listen(_onControl);
  }

  void _onControl(ControlInbound c) {
    // Relay-reported epks are base64 STANDARD (they came in from the
    // remote peer's `hello.pubkey`). Normalise once on insert so the map
    // is always keyed in the same canonical form regardless of what we
    // received on the wire — and so consumer-side lookups via
    // `presenceFor` (which coerces) round-trip.
    //
    // Dedup contract: relay re-pushes `peer_online`, `presence`, and
    // `rooms` aggressively (every reconnect of every device, every
    // pi-extension restart, periodically as keep-alive). Without
    // de-duplication every push fires `_presenceController` /
    // `_roomsController`, which propagates to `HomeViewModel`, which
    // rebuilds the whole list, which keeps the CPU busy and the
    // device hot. Each case below only flips its `*Dirty` flag if
    // the incoming payload actually changes our cached view.
    var presenceDirty = false;
    var roomsDirty = false;
    switch (c) {
      case ServerShutdown(:final relay):
        debugPrint('[control] server_shutdown relay=$relay');
        if (!_relayShutdownController.isClosed) {
          _relayShutdownController.add(null);
        }
      case PeerOnline(:final peer, :final lanAddr):
        final key = toStandardB64(peer);
        final prev = _presence[key];
        final next = PresenceOnline(lanAddr: lanAddr);
        if (!_presenceEquals(prev, next)) {
          _presence[key] = next;
          presenceDirty = true;
        }
      case PeerOffline(:final peer, :final sinceTs):
        final key = toStandardB64(peer);
        final prev = _presence[key];
        final next = PresenceOffline(sinceTs: sinceTs);
        if (!_presenceEquals(prev, next)) {
          _presence[key] = next;
          presenceDirty = true;
        }
      case PresenceSnapshot(:final states):
        for (final s in states) {
          final key = toStandardB64(s.peer);
          final prev = _presence[key];
          final next = s.online
              ? PresenceOnline(sinceTs: s.sinceTs, lanAddr: s.lanAddr)
              : PresenceOffline(sinceTs: s.sinceTs);
          if (!_presenceEquals(prev, next)) {
            _presence[key] = next;
            presenceDirty = true;
          }
        }
      case RoomAnnounced(
        :final peer,
        :final roomId,
        :final name,
        :final cwd,
        :final startedAt,
        :final model,
        :final thinking,
        :final working,
        :final instance,
        :final quota,
        :final runMode,
        :final supervised,
      ):
        // Fleet machine rooms are not chat sessions or legacy room targets.
        if (RoomInfo.isFleetRoomId(roomId)) break;
        final key = toStandardB64(peer);
        final list = _roomsByPeer[key] ?? <RoomInfo>[];
        // Preserve any localName the user already set for this room
        // (long-press rename) — only the live metadata comes from the
        // wire, the rename is local-only.
        String? preservedName;
        // Plan/28 Wave D — also preserve a previously-learned thinking
        // level when the announce frame omits it. Relays that don't
        // flatten `meta.thinking` will keep `thinking == null` here;
        // the previously cached value (if any) survives until the
        // next genuine `room_meta_updated`.
        ThinkingLevel? preservedThinking;
        // Plan/32 — same preserve convention for `working`: a legacy
        // relay that omits it (null) keeps the cached value instead of
        // forcing the room back to idle.
        var preservedWorking = false;
        QuotaSnapshot? preservedQuota;
        final existingIdx = list.indexWhere((r) => r.roomId == roomId);
        if (existingIdx >= 0) {
          preservedName = list[existingIdx].name;
          preservedThinking = list[existingIdx].thinking;
          preservedWorking = list[existingIdx].working;
          preservedQuota = list[existingIdx].quota;
        }
        final next = RoomInfo(
          roomId: roomId,
          name: preservedName ?? name,
          cwd: cwd,
          startedAt: startedAt,
          model: _cleanModel(model),
          thinking: thinking ?? preservedThinking,
          working: working ?? preservedWorking,
          instance: instance,
          quota: quota ?? preservedQuota,
          runMode: runMode,
          supervised: supervised,
        );
        final announcedModel = next.model;
        if (announcedModel != null) _liveModels[(key, roomId)] = announcedModel;
        final liveAlready = _liveRoomIds[key]?.contains(roomId) ?? false;
        final identicalEntry = existingIdx >= 0 && list[existingIdx] == next;
        if (identicalEntry && liveAlready) {
          // No-op announce — relay re-broadcast. Skip to keep the UI
          // quiet.
          break;
        }
        list.removeWhere((r) => r.roomId == roomId);
        list.add(next);
        final reconciledAnn = _reconcileRooms(list, _liveRoomIds[key] ?? const <String>{});
        _roomsByPeer[key] = reconciledAnn;
        (_liveRoomIds[key] ??= <String>{}).add(roomId);
        roomsDirty = true;
        // Persist the new view so cold restart shows the same tiles.
        // ignore: unawaited_futures
        _persistRoomsForPeer(key);
        // Plan 17 fix — legacy discovery: if the active peer has no
        // persisted roomId yet (PeerRecord saved before this fix or
        // QR without `rm`), adopt the first room we learn about as
        // the canonical one. Persists the choice on the PeerRecord
        // so future reconnects address it directly.
        _maybeAdoptLegacyRoom(key, roomId);
      case RoomEnded(:final peer, :final roomId):
        final key = toStandardB64(peer);
        // Mark the room offline but KEEP it in the cached set so the
        // tile stays in Home (now grey). Removing from _liveRoomIds
        // is enough.
        _liveModels.remove((key, roomId));
        _localModelHints.remove((key, roomId));
        final removed = _liveRoomIds[key]?.remove(roomId) ?? false;
        if (_liveRoomIds[key]?.isEmpty ?? false) {
          _liveRoomIds.remove(key);
        }
        if (removed) roomsDirty = true;
      case RoomMetaUpdated(
        :final peer,
        :final roomId,
        :final model,
        :final thinking,
        :final working,
        :final hasModel,
        :final hasThinking,
        :final quota,
        :final hasQuota,
        :final runMode,
        :final supervised,
        :final hasRunMode,
        :final hasSupervised,
      ):
        final key = toStandardB64(peer);
        final list = _roomsByPeer[key];
        if (list == null) break;
        final idx = list.indexWhere((r) => r.roomId == roomId);
        if (idx < 0) break;
        final current = list[idx];
        // Plan/28 Wave D — meta is open-ended; only update the fields
        // the broadcast actually carried. `hasModel` / `hasThinking`
        // distinguishes "field was absent from the meta envelope"
        // (preserve previous value) from "field was explicitly null"
        // (overwrite with null). Without this, a thinking-only update
        // would clobber the previously cached model with null.
        final nextModel = hasModel ? model : current.model;
        final nextThinking = hasThinking ? thinking : current.thinking;
        // Plan/32 — `working` is nullable-as-absent: null preserves the
        // cached value (e.g. a model-only update must not flip the dot),
        // non-null sets it. This is what carries the relay's
        // turn_start/turn_end broadcast to the Home dot for EVERY room.
        final nextWorking = working ?? current.working;
        final nextQuota = hasQuota ? quota : current.quota;
        // plan/122 — run-mode/supervised follow the has-flags convention:
        // absent preserves the cached value (legacy Pis never send them).
        final nextRunMode = hasRunMode ? runMode : current.runMode;
        final nextSupervised = hasSupervised ? supervised : current.supervised;
        if (current.model != nextModel ||
            current.thinking != nextThinking ||
            current.working != nextWorking ||
            current.quota != nextQuota ||
            current.runMode != nextRunMode ||
            current.supervised != nextSupervised) {
          list[idx] = current.copyWith(
            model: nextModel,
            thinking: nextThinking,
            working: nextWorking,
            runMode: nextRunMode,
            supervised: nextSupervised,
            quota: nextQuota,
          );
          roomsDirty = true;
          // ignore: unawaited_futures
          _persistRoomsForPeer(key);
        }
        if (hasModel && isRoomLive(key, roomId)) {
          final room = (key, roomId);
          final previous = _liveModels[room];
          final next = _cleanModel(model);
          if (next == null) {
            _liveModels.remove(room);
          } else {
            _liveModels[room] = next;
            if (previous != next) {
              final local = _localModelHints.remove(room);
              if (previous != null && local?.labels.contains(next) != true) {
                confirmModelSet(key, roomId, nextChatEventOrder());
              }
            }
          }
        }
        if (working != null && isRoomLive(key, roomId)) {
          _roomWorkingUpdates.add((peer: key, roomId: roomId, working: working));
        }
      case RoomsSnapshot(:final peer, :final rooms):
        final key = toStandardB64(peer);
        final chatRooms = rooms.where((room) => !room.isFleet);
        // Merge snapshot into cache: add unknown rooms, refresh
        // metadata (preserving local rename + previous model when
        // the snapshot omits it), update live set.
        final existing = _roomsByPeer[key] ?? <RoomInfo>[];
        final byId = {for (final r in existing) r.roomId: r};
        final newLive = chatRooms.map((r) => r.roomId).toSet();
        _liveModels.removeWhere(
          (k, _) => k.$1 == key && !newLive.contains(k.$2),
        );
        for (final r in chatRooms) {
          final reportedModel = _cleanModel(r.model);
          if (reportedModel != null) {
            _liveModels[(key, r.roomId)] = reportedModel;
          }
          final preservedName = byId[r.roomId]?.name ?? r.name;
          final preservedModel = r.model ?? byId[r.roomId]?.model;
          // Plan/28 Wave D — same convention as model: keep the
          // previously-known thinking when the snapshot omits it.
          final preservedThinking = r.thinking ?? byId[r.roomId]?.thinking;
          // plan/73 fix — the relay only inserts `quota` into the
          // broadcast when the Pi actually reported one; a legacy Pi
          // (or a snapshot taken before the first poll) omits it, and
          // rebuilding the RoomInfo without carrying the previous
          // value would wipe a quota we already learned a few ms
          // earlier via `room_meta_updated`. Same convention as
          // model/thinking: snapshot value wins when present,
          // otherwise keep what we had.
          final preservedQuota = r.quota ?? byId[r.roomId]?.quota;
          byId[r.roomId] = RoomInfo(
            roomId: r.roomId,
            name: preservedName,
            cwd: r.cwd,
            startedAt: r.startedAt,
            model: _cleanModel(preservedModel),
            thinking: preservedThinking,
            quota: preservedQuota,
            // Plan/32 — the snapshot is authoritative for live state:
            // `rooms_of` reads the current registry meta, so its
            // `working` reflects the latest turn_start/turn_end.
            working: r.working,
            instance: r.instance,
            runMode: r.runMode,
            supervised: r.supervised,
          );
        }
        final newList = byId.values.toList();
        final liveChanged = !_setEquals(
          newLive,
          _liveRoomIds[key] ?? const <String>{},
        );
        final reconciled = _reconcileRooms(newList, newLive);
        final listChanged = !_roomListEquals(reconciled, existing);
        if (!liveChanged && !listChanged) {
          // Relay re-emitted a snapshot identical to what we already
          // have. Skip — no listeners need to know.
          break;
        }
        _roomsByPeer[key] = reconciled;
        _liveRoomIds[key] = newLive;
        roomsDirty = true;
        // ignore: unawaited_futures
        _persistRoomsForPeer(key);
        // Same legacy-discovery hook as RoomAnnounced.
        if (chatRooms.isNotEmpty) {
          _maybeAdoptLegacyRoom(key, chatRooms.first.roomId);
        }
    }
    if (presenceDirty) _schedulePresenceEmit();
    if (roomsDirty) _scheduleRoomsEmit();
  }

  /// Coalesce presence emits within `_emitDebounce`. Each call resets
  /// the timer; the snapshot sent at fire time is whatever `_presence`
  /// looks like then (always the latest view).
  void _schedulePresenceEmit() {
    _presenceEmitTimer?.cancel();
    _presenceEmitTimer = Timer(_emitDebounce, () {
      _presenceEmitTimer = null;
      if (_presenceController.isClosed) return;
      _presenceController.add(Map.unmodifiable(_presence));
    });
  }

  /// Same shape as [_schedulePresenceEmit] but for the rooms stream.
  void _scheduleRoomsEmit() {
    _roomsEmitTimer?.cancel();
    _roomsEmitTimer = Timer(_emitDebounce, () {
      _roomsEmitTimer = null;
      if (_roomsController.isClosed) return;
      _roomsController.add(_roomsSnapshot());
    });
  }

  /// Value-equality helper for [PresenceState] — the sealed classes
  /// don't define their own `==`, and identity equality misfires
  /// because we construct fresh `PresenceOnline(...)` / `PresenceOffline(...)`
  /// objects on each control frame.
  /// plan/72 — LAN address advertised by [epk]'s peer, or null.
  String? _directAddrFor(String epk) {
    final p = _presence[toStandardB64(epk)];
    return p is PresenceOnline ? p.lanAddr : null;
  }

  /// plan/72 — try the LAN-direct socket first when the target peer
  /// advertised a lan_addr (pi-extension LanServer); on ANY failure
  /// (unreachable, stale IP, listener off, timeout) fall back to the
  /// relay factory. The relay path stays the correctness baseline —
  /// direct is purely a latency/traffic optimization.
  Future<IChannel> _connectWithLan(PeerRecord peer, CancelToken token) async {
    final lanFactory = _lanFactory;
    if (lanFactory != null && !token.isCancelled) {
      final lanAddr = _directAddrFor(peer.remoteEpk);
      if (lanAddr != null) {
        try {
          return await lanFactory(peer, token, 'ws://$lanAddr').timeout(
            const Duration(seconds: 4),
            onTimeout: () => throw TimeoutException(
              'direct connect to ws://$lanAddr timed out',
            ),
          );
        } catch (_) {
          // Stale address / host unreachable / listener disabled —
          // fall through to the relay factory below.
        }
      }
    }
    return _factory(peer, token);
  }

  bool _presenceEquals(PresenceState? a, PresenceState? b) {
    if (a == null) return b == null;
    if (b == null) return false;
    if (a.runtimeType != b.runtimeType) return false;
    if (a is PresenceOnline && b is PresenceOnline) {
      return a.sinceTs == b.sinceTs && a.lanAddr == b.lanAddr;
    }
    if (a is PresenceOffline && b is PresenceOffline) {
      return a.sinceTs == b.sinceTs;
    }
    // PresenceUnknown has no fields — same type ⇒ equal.
    return true;
  }

  /// `Set<String>` deep-equality (Dart sets don't have value-equality
  /// by default).
  bool _setEquals(Set<String> a, Set<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final x in a) {
      if (!b.contains(x)) return false;
    }
    return true;
  }

  static final RegExp _ansiModelRe = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');

  /// Strip ANSI SGR sequences that leaked into wire model names (legacy
  /// gateways colored the name field; the extension cleans it since
  /// 95d367ad, but persisted caches may still hold colored strings).
  String? _cleanModel(String? m) {
    if (m == null) return null;
    final cleaned = m.replaceAll(_ansiModelRe, '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// Collapse stale room debris. Tiles are keyed by (cwd, name)-hash room
  /// ids, so when an agent's name or casing changed between eras the old
  /// room ids linger forever next to the live room of the same project.
  ///
  /// Tier 1 - same cwd (casefold): keep every live room, else keep only
  ///   the newest offline tile.
  /// Tier 2 - same casefolded name (across cwds): keep live rooms; if
  ///   none is live keep the newest. A real project re-announces its
  ///   tile the next time its pi starts, so collapsing stale debris is
  ///   safe.
  /// Rooms with null/empty name or cwd are never collapsed via that key.
  List<RoomInfo> _reconcileRooms(List<RoomInfo> list, Set<String> live) {
    if (list.length < 2) return list;
    String keyOf(String? s) => (s ?? '').trim().toLowerCase();
    final dropped = <String>{};
    final cwdGroups = <String, List<RoomInfo>>{};
    for (final r in list) {
      final k = keyOf(r.cwd);
      if (k.isEmpty) continue;
      (cwdGroups[k] ??= []).add(r);
    }
    for (final group in cwdGroups.values) {
      if (group.length < 2) continue;
      final hasLive = group.any((r) => live.contains(r.roomId));
      if (hasLive) {
        for (final r in group) {
          if (!live.contains(r.roomId)) dropped.add(r.roomId);
        }
      } else {
        final sorted = [...group]..sort(
          (a, b) => b.startedAt.compareTo(a.startedAt),
        );
        for (final r in sorted.skip(1)) {
          dropped.add(r.roomId);
        }
      }
    }
    final nameGroups = <String, List<RoomInfo>>{};
    for (final r in list) {
      if (dropped.contains(r.roomId)) continue;
      final k = keyOf(r.name);
      if (k.isEmpty) continue;
      (nameGroups[k] ??= []).add(r);
    }
    for (final group in nameGroups.values) {
      if (group.length < 2) continue;
      final hasLive = group.any((r) => live.contains(r.roomId));
      if (hasLive) {
        for (final r in group) {
          if (!live.contains(r.roomId)) dropped.add(r.roomId);
        }
      } else {
        final sorted = [...group]..sort(
          (a, b) => b.startedAt.compareTo(a.startedAt),
        );
        for (final r in sorted.skip(1)) {
          dropped.add(r.roomId);
        }
      }
    }
    if (dropped.isEmpty) return list;
    return list.where((r) => !dropped.contains(r.roomId)).toList();
  }

  /// `List<RoomInfo>` order-insensitive equality keyed by `roomId`.
  /// `RoomInfo` already defines value `==`.
  bool _roomListEquals(List<RoomInfo> a, List<RoomInfo> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    final byIdB = {for (final r in b) r.roomId: r};
    for (final r in a) {
      if (byIdB[r.roomId] != r) return false;
    }
    return true;
  }

  Map<String, List<RoomInfo>> _roomsSnapshot() => Map.unmodifiable(
    _roomsByPeer.map((k, v) => MapEntry(k, List<RoomInfo>.unmodifiable(v))),
  );

  /// Returns `true` if `roomId` is currently announced live for the
  /// peer (the relay's last `room_announced` / `rooms` push included
  /// it). Cached rooms not in the live set return `false`. Used by
  /// the chat AppBar to render the online dot.
  ///
  /// Plan-18 follow-up: gated by `_status is StatusOnline`. When the
  /// WS to the relay drops (retrying / offline), we have no fresh
  /// signal that any room is reachable, so EVERY room is reported
  /// offline regardless of the cached `_liveRoomIds`. Home tiles +
  /// chat AppBar flip to grey immediately. On reconnect, the relay
  /// re-pushes the rooms snapshot which repopulates the live set
  /// and tiles go green again.
  bool isRoomLive(String epk, String roomId) {
    if (_status is! StatusOnline) return false;
    final live = _liveRoomIds[toStandardB64(epk)];
    return live != null && live.contains(roomId);
  }

  /// Plan/32 — `true` when the relay's last room-meta broadcast for
  /// `(epk, roomId)` carried `working: true` (an in-flight agent turn).
  /// Unlike the DB session-index signal (which only covers the single
  /// connected room), this reflects EVERY subscribed room because the
  /// relay broadcasts `meta.working` to all room subscribers — the same
  /// fan-out as presence. Drives the blue Home dot on non-active
  /// sessions.
  ///
  /// Gated on `StatusOnline` (same as [isRoomLive]): a dropped WS means
  /// we have no fresh signal, so we report not-working and let the tile
  /// fall back to the amber "reconnecting" / grey state.
  bool isRoomWorking(String epk, String roomId) {
    if (_status is! StatusOnline) return false;
    final list = _roomsByPeer[toStandardB64(epk)];
    if (list == null) return false;
    for (final r in list) {
      if (r.roomId == roomId) return r.working;
    }
    return false;
  }

  /// App-side correction for the connected room's working flag.
  ///
  /// The relay remains the source for non-active rooms, but the active channel
  /// also sees the actual `user_input` / `agent_done` frames. Use that local
  /// observation as a backstop so a missed or delayed `meta.working=false`
  /// broadcast cannot leave the active chat/Home tile stuck as working.
  void markRoomWorking(String epk, String roomId, bool working) {
    final key = toStandardB64(epk);
    final list = _roomsByPeer[key];
    if (list == null) return;
    final idx = list.indexWhere((r) => r.roomId == roomId);
    if (idx < 0 || list[idx].working == working) return;
    list[idx] = list[idx].copyWith(working: working);
    _scheduleRoomsEmit();
    // ignore: unawaited_futures
    _persistRoomsForPeer(key);
  }

  /// Plan-17 follow-up — hydrate `_roomsByPeer` from disk on boot so
  /// Home tiles persist across cold starts even before the relay
  /// pushes a fresh snapshot. Idempotent.
  Future<void> _restoreCachedRooms() async {
    if (_roomsRestored) return;
    _roomsRestored = true;
    final peers = await _storage.listPeers();
    for (final p in peers) {
      final cached = (await _storage.loadRooms(p.remoteEpk)).where(
        (room) => !RoomInfo.isFleetRoomId(room.roomId),
      );
      if (cached.isEmpty) continue;
      final key = toStandardB64(p.remoteEpk);
      _roomsByPeer[key] = cached
          .map(
            (c) => RoomInfo(
              roomId: c.roomId,
              name: c.localName ?? c.name,
              cwd: c.cwd,
              startedAt: c.startedAt,
              model: c.model,
              quota: c.quota,
            ),
          )
          .toList();
      // Note: nothing in _liveRoomIds yet — those rooms are "offline"
      // until the relay announces them again.
    }
    if (!_roomsController.isClosed) {
      _roomsController.add(_roomsSnapshot());
    }
  }

  Future<void> _persistRoomsForPeer(String peerKey) async {
    final peers = await _storage.listPeers();
    PeerRecord? match;
    for (final p in peers) {
      if (toStandardB64(p.remoteEpk) == peerKey) {
        match = p;
        break;
      }
    }
    if (match == null) return;
    final list = _roomsByPeer[peerKey] ?? const <RoomInfo>[];
    // Read the current on-disk localNames so we don't drop the user's
    // long-press rename when we re-persist in response to a wire
    // metadata refresh.
    final existing = await _storage.loadRooms(match.remoteEpk);
    final localById = {
      for (final p in existing)
        if (p.localName != null && p.localName!.isNotEmpty)
          p.roomId: p.localName!,
    };
    final persisted = list
        .map(
          (r) => PersistedRoom(
            roomId: r.roomId,
            name: r.name,
            cwd: r.cwd,
            startedAt: r.startedAt,
            localName: localById[r.roomId],
            model: r.model,
            quota: r.quota,
          ),
        )
        .toList();
    await _storage.saveRooms(match.remoteEpk, persisted);
  }

  /// Plan-17 follow-up — long-press menu support. Override the
  /// display name of a single room locally (Pi never sees this).
  /// Reflects immediately in the rooms snapshot.
  Future<void> setRoomLocalName(String epk, String roomId, String? name) async {
    final key = toStandardB64(epk);
    final list = _roomsByPeer[key];
    if (list == null) return;
    final idx = list.indexWhere((r) => r.roomId == roomId);
    if (idx < 0) return;
    final old = list[idx];
    // Use copyWith so EVERY field (model, cwd, startedAt, …) is
    // preserved. The previous explicit constructor call dropped
    // `model`, which made the tile subtitle fall back to
    // "Last Paired: …" right after a rename — bug.
    list[idx] = old.copyWith(
      name: (name != null && name.isNotEmpty) ? name : old.name,
    );
    // Persist with localName so it survives cold start.
    final cached = await _storage.loadRooms(epk);
    final updated = cached
        .map((c) => c.roomId == roomId ? c.copyWith(localName: name) : c)
        .toList();
    await _storage.saveRooms(epk, updated);
    if (!_roomsController.isClosed) {
      _roomsController.add(_roomsSnapshot());
    }
  }

  /// Plan-17 follow-up — delete a cached room locally. Only safe when
  /// the room is offline (not live); UI gates this.
  Future<void> deleteCachedRoom(String epk, String roomId) async {
    final key = toStandardB64(epk);
    final list = _roomsByPeer[key];
    if (list != null) {
      list.removeWhere((r) => r.roomId == roomId);
      if (list.isEmpty) _roomsByPeer.remove(key);
    }
    final cached = await _storage.loadRooms(epk);
    final pruned = cached.where((c) => c.roomId != roomId).toList();
    await _storage.saveRooms(epk, pruned);
    if (!_roomsController.isClosed) {
      _roomsController.add(_roomsSnapshot());
    }
  }

  /// Plan 17 fix — legacy migration hook for peers paired before
  /// `PeerRecord.roomId` existed. When the relay tells us about rooms
  /// for the active peer, and that peer has no persisted roomId yet,
  /// we adopt the announced room as canonical:
  ///   1. Update `_activeRoomId` so outbound envelopes are routed.
  ///   2. Push the change down to the WS transport.
  ///   3. Persist the choice on the PeerRecord via storage so
  ///      subsequent app launches address (peer, room) from the start
  ///      and don't re-trigger discovery.
  void _maybeAdoptLegacyRoom(String peerKey, String discoveredRoom) {
    final active = _activePeer;
    if (active == null) return;
    if (toStandardB64(active.remoteEpk) != peerKey) return;
    if (active.roomId != null) {
      return; // explicit room selection — discovery must not override it
    }
    _setRoomTarget(discoveredRoom);
    final cur = _status;
    if (cur is StatusOnline) {
      _propagateActiveRoom(discoveredRoom, cur.channel);
    }
    // Persist asynchronously — failure here is non-fatal (next discovery
    // round will re-adopt).
    final updated = active.copyWith(roomId: discoveredRoom);
    _activePeer = updated;
    // ignore: unawaited_futures
    _storage
        .savePeer(updated)
        .then((_) {})
        .catchError((Object e, StackTrace _) {});
  }

  /// On (re)connect, re-send the last subscribe_presence so the relay
  /// pushes updates again for our current peer list. Plan 17: also
  /// subscribe to rooms for the same peer set — the relay pushes
  /// `room_announced` / `room_ended` / `rooms` (snapshot) the same way
  /// presence does. Single subscription covers all per-cwd sessions on
  /// every paired Mac.
  void _replaySubscriptions() {
    if (_subscribedEpks.isEmpty) return;
    final link = _controlLink;
    if (link == null) return;
    link.sendControl(subscribePresenceFrame(_subscribedEpks));
    link.sendControl(presenceCheckFrame(_subscribedEpks));
    link.sendControl(subscribeRoomsFrame(_subscribedEpks));
    link.sendControl(roomsCheckFrame(_subscribedEpks));
  }

  void _watchChannel(PeerRecord peer, IChannel ch) {
    _channelSub?.cancel();
    _channelSub = ch.serverMessages.listen(
      (msg) {
        // Real inbound — the Pi is alive and reachable. Safe to reset
        // both the ping miss counter and the retry backoff.
        final wasMissed = _missedPings;
        if (wasMissed > 0) {}
        if (_retryAttempt != 0) {}
        _missedPings = 0;
        _retryAttempt = 0;
      },
      onError: (_) => _onChannelLost(peer, ch),
      onDone: () => _onChannelLost(peer, ch),
    );
  }

  void _onChannelLost(PeerRecord peer, IChannel ch) {
    if (_status is! StatusOnline) return;
    final cur = (_status as StatusOnline).channel;
    if (!identical(cur, ch)) {
      // Stale: this onDone came from a channel we already replaced. The
      // relay typically kicks the previous WS when our retry authenticates
      // again — that close would otherwise trigger an immediate
      // self-sustaining retry loop.
      return;
    }
    _cancelPing();
    _scheduleRetry(peer);
  }

  void _scheduleRetry(PeerRecord peer) {
    final delay = _backoffFor(_retryAttempt);
    _emit(StatusRetrying(nextRetry: delay, attempt: _retryAttempt));
    // Cancel any previous timer before scheduling — prevents the
    // "two timers firing back-to-back" footgun.
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      _retryAttempt++;
      _connect(peer);
    });
  }

  void _startPing(PeerRecord peer, IChannel ch) {
    _pingPeer = peer;
    _pingChannel = ch;
    _pingTimer = Timer.periodic(_pingInterval, (_) async {
      if (_status is! StatusOnline) return;
      // Plan-18 follow-up — DECOUPLED Pi-liveness from WS-liveness.
      //
      // Before: 3 missed Pongs from the Pi triggered `_onChannelLost`,
      // which tore down the WS to the relay. The relay only frees
      // the slot when its own `sink.send` returns an error (which
      // can take MINUTES on certain network failures — half-open
      // TCP), so every reconnect attempt during that window hit
      // `room_already_open` and the app sat permanently offline.
      // [ORCH:19-heartbeat-investigate] reported this.
      //
      // After: the WS↔relay keep-alive is now exclusively handled
      // by RFC 6455 Ping/Pong (IOWebSocketChannel.pingInterval).
      // Protocol Ping/Pong here is a Pi-LIVENESS probe — when it
      // fails, we mark the active room as offline locally so Home /
      // chat reflect it; the WS stays online for presence updates
      // and other rooms. A real WS failure surfaces via the catch
      // below (ping SEND fails) or via the channel listener's
      // onError / onDone, both of which still trigger
      // `_onChannelLost`.
      _missedPings++;
      if (_missedPings == 3) {
        _markActiveRoomOffline();
        // No `return` — keep firing pings. When Pi comes back, the
        // inbound Pong (or any other frame) resets _missedPings via
        // _watchChannel, and `room_announced` repopulates
        // _liveRoomIds → tile + AppBar flip back to green
        // automatically.
      }
      try {
        final id = _newId();
        await ch.send(Ping(id: id));
      } catch (e) {
        _cancelPing();
        _onChannelLost(peer, ch);
      }
    });
  }

  /// Plan-18 follow-up — when the Pi stops responding to protocol
  /// Pings, mark its current cwd-room as offline locally so the UI
  /// reflects the degraded state. The WS↔relay stays up.
  void _markActiveRoomOffline() {
    final activeEpk = _activePeer?.remoteEpk;
    if (activeEpk == null) return;
    final key = toStandardB64(activeEpk);
    final live = _liveRoomIds[key];
    if (live == null || !live.contains(_activeRoomId)) return;
    live.remove(_activeRoomId);
    if (live.isEmpty) _liveRoomIds.remove(key);
    if (!_roomsController.isClosed) {
      _roomsController.add(_roomsSnapshot());
    }
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _cancelPing() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _missedPings = 0;
    _pingPeer = null;
    _pingChannel = null;
  }

  void _emit(ConnectionStatus s) {
    // Plan-18 follow-up — when the connection-status flips ON or OFF
    // StatusOnline, every room's "live" answer changes too (see
    // `isRoomLive` gate). Re-emit the rooms snapshot so subscribers
    // (Home, Chat AppBar) re-evaluate dot color immediately, without
    // waiting for the relay's next push.
    final wasOnline = _status is StatusOnline;
    final nowOnline = s is StatusOnline;
    final nextChannel = s is StatusOnline ? s.channel : null;
    if (!identical(channel, nextChannel)) _chatTargetRevision++;
    if (nowOnline) _chatTransportClosing = false;
    if (s is! StatusOnline || !wasOnline || !identical(channel, s.channel)) {
      _liveModels.clear();
      _localModelHints.clear();
    }
    _status = s;
    if (!_statusController.isClosed) _statusController.add(s);
    if (wasOnline != nowOnline && !_roomsController.isClosed) {
      _roomsController.add(_roomsSnapshot());
    }
    if (nowOnline && !wasOnline) {
      _startRoomsReconcile();
    } else if (!nowOnline && wasOnline) {
      _reconcileTimer?.cancel();
      _reconcileTimer = null;
    }
  }

  static int _idCounter = 0;
  static String _newId() => 'ping_${++_idCounter}';
}
