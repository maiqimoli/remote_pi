import 'dart:async';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/sync/unread_store.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/data/transport/epk_encoding.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/viewmodel/viewmodel.dart';
import 'package:app/ui/home/states/home_state.dart';

/// HomeViewModel — passive list of paired peers + live presence dots
/// + rooms discovered on each peer (plan 17). A single tile per
/// (peer, room).
///
/// The WS connection is owned by [ConnectionManager] from app boot (plano
/// 12). Home only:
///   - reads the peer list from storage
///   - watches `presenceStream` + `roomsStream` to render dots / rooms
///     in real time
///   - writes [Preferences.selectedRoom] when the user taps a tile so
///     `/chat` knows which (peer, room) to address
class HomeViewModel extends ViewModel<HomeState> {
  final PairingStorage _storage;
  final Preferences _prefs;
  final ConnectionManager _conn;
  final UnreadStore _unread;
  StreamSubscription<Map<String, PresenceState>>? _presenceSub;
  StreamSubscription<Map<String, List<RoomInfo>>>? _roomsSub;
  StreamSubscription<ConnectionStatus>? _statusSub;
  StreamSubscription<void>? _unreadSub;
  bool _relayConnected = false;
  bool _disposed = false;

  HomeViewModel(this._storage, this._prefs, this._conn, this._unread)
    : super(const HomeLoading()) {
    _relayConnected = _conn.status is StatusOnline;
    // LOCAL(20261113-4): badge refresh on background-room activity.
    _unreadSub = _unread.changes.listen((_) => _onUnreadChanged());
    _load();
    _presenceSub = _conn.presenceStream.listen(_onPresence);
    _roomsSub = _conn.roomsStream.listen(_onRooms);
    _statusSub = _conn.statusStream.listen(_onStatus);
    // Settings (rename / revoke) and pairing flow both write through
    // PairingStorage; listening here keeps Home in sync without manual
    // notifications between screens.
    _storage.addListener(_onStorageChanged);
  }

  void _onStorageChanged() {
    if (_disposed) return;
    _load();
  }

  /// `true` when the app's WS to the relay is alive (StatusOnline).
  /// When `false`, every room dot should render in the "reconnecting"
  /// colour (amber) regardless of `isRoomLive`, because the app has
  /// no fresh signal on any room.
  bool get isRelayConnected => _relayConnected;

  /// Effective relay endpoint URL (never null: falls back to the default).
  String get currentRelayUrl => resolveRelayUrl(_prefs);

  /// Display label for the current relay (custom remark > default name).
  String get relayLabel {
    final url = currentRelayUrl;
    for (final e in _prefs.relayHistory) {
      if (e.url == url) return e.label;
    }
    return defaultRelayLabel(url);
  }

  RelaySwitcher get relaySwitcher => RelaySwitcher(_conn, _prefs);

  /// `true` when `(epk, roomId)`'s agent is currently mid-turn. Drives
  /// the blue "working" dot on the Home tile.
  ///
  /// Plan/32 — single source of truth: the relay broadcasts `meta.working`
  /// (turn_start/turn_end from the Pi-extension) to ALL subscribed rooms,
  /// exactly like presence, so this reflects EVERY session — connected or
  /// not. We deliberately do NOT OR the DB session index here: that row is
  /// only kept fresh for the currently-connected room (the SyncService
  /// writer follows the active connection), so a session that finishes
  /// while the app is on a DIFFERENT chat would never get its index idled
  /// and the dot would stay blue forever. The relay flag has no such blind
  /// spot.
  bool isRoomWorking(String epk, String roomId) =>
      _conn.isRoomWorking(epk, roomId);

  Future<void> _load() async {
    final peers = await _storage.listPeers();
    if (_disposed) return;
    if (peers.isEmpty) {
      emit(const HomeNoPeer());
      return;
    }
    // Make sure the relay is pushing updates for everyone we know about;
    // the call is idempotent so this is safe even mid-session. The same
    // subscribe also covers rooms (plan 17 — replay block in
    // ConnectionManager sends both presence and rooms subscribes).
    _conn.subscribeToPeers(peers.map((p) => p.remoteEpk).toList());
    // Plan/126 — carry the view filters over: a storage-triggered reload
    // (pairing, rename, revoke) or a slow first _load() landing after the
    // user already typed would otherwise wipe the search query / tab
    // while the text field keeps its text.
    final cur = state;
    final next = HomeList(
      peers: peers,
      statusByEpk: _conn.presenceSnapshot,
      roomsByPeer: _conn.roomsSnapshot,
      filter: cur is HomeList ? cur.filter : HomeFilter.online,
      query: cur is HomeList ? cur.query : '',
      pinned: _prefs.pinnedSessions,
      archived: _prefs.archivedSessions,
    );
    emit(next);
  }

  void _onPresence(Map<String, PresenceState> snapshot) {
    final s = state;
    if (s is! HomeList) return;
    emit(s.copyWith(statusByEpk: snapshot));
  }

  void _onRooms(Map<String, List<RoomInfo>> snapshot) {
    final s = state;
    if (s is! HomeList) return;
    final next = s.copyWith(roomsByPeer: snapshot);
    emit(next);
  }

  /// LOCAL(20261113-4): unread record for a session tile (null = clean).
  UnreadRecord? unreadFor(String epk, String roomId) =>
      _unread.get(epk, roomId);

  /// LOCAL(20261113-4): called when the user opens a session.
  Future<void> clearUnread(String epk, String roomId) =>
      _unread.clear(epk, roomId);

  void _onUnreadChanged() {
    if (_disposed) return;
    final s = state;
    if (s is HomeList) {
      // The badge count lives in UnreadStore, not in HomeState, so the state
      // value is unchanged — emit() would drop it. Rebuild directly.
      notify();
    }
  }

  void _onStatus(ConnectionStatus status) {
    final next = status is StatusOnline;
    if (next == _relayConnected) return;
    _relayConnected = next;
    // Trigger a re-render of any HomeList so tiles re-evaluate dot
    // colour (room-live vs reconnecting).
    // The relay flip doesn't change HomeState's value (presence snapshot is
    // owned by ConnectionManager) — an equal-value emit would be dropped, so
    // rebuild directly and let tiles re-evaluate the dot colour.
    if (state is HomeList) notify();
  }

  /// Plan-38 Fase 3 — switch the presence tab. No reload: it only swaps the
  /// `filter` in state so [visibleItems] re-derives. No-op when the state
  /// isn't a list or the filter is unchanged.
  void setFilter(HomeFilter filter) {
    final s = state;
    if (s is! HomeList) return;
    if (s.filter == filter) return;
    emit(s.copyWith(filter: filter));
  }

  /// Plan/126 — live search over the visible session list. Pure view
  /// filter, same contract as [setFilter].
  void setSearch(String q) {
    final s = state;
    if (s is! HomeList) return;
    if (s.query == q) return;
    emit(s.copyWith(query: q));
  }

  /// Plan/126 — pin/unpin a (peer, room) tile. Persists in Preferences
  /// and re-sorts [visibleItems] (pinned first, stable within groups).
  Future<void> togglePin(HomeItem it) async {
    await _prefs.togglePinnedSession(it.peer.remoteEpk, it.room.roomId);
    final s = state;
    if (s is! HomeList) return;
    // Mirror the persisted set into the state: HomeList's == includes it, so
    // this emit actually lands and the list re-partitions pinned-first.
    emit(s.copyWith(pinned: _prefs.pinnedSessions));
  }

  bool isPinned(HomeItem it) =>
      _prefs.isSessionPinned(it.peer.remoteEpk, it.room.roomId);

  /// Item 4 — archive/unarchive a (peer, room) tile. Mirrors [togglePin]:
  /// persists in Preferences and mirrors the set into the state so the
  /// list re-derives (archived tiles leave the normal tabs, appear in the
  /// 归档 tab).
  Future<void> toggleArchive(HomeItem it) async {
    await _prefs.toggleArchivedSession(it.peer.remoteEpk, it.room.roomId);
    final s = state;
    if (s is! HomeList) return;
    emit(s.copyWith(archived: _prefs.archivedSessions));
  }

  bool isArchived(HomeItem it) => _prefs.isSessionArchived(
    it.peer.remoteEpk,
    it.room.roomId,
  );

  /// Item 4 — key helper for tile menus (unread/long-press actions).
  static String archiveKeyOf(HomeItem it) =>
      Preferences.archivedKey(it.peer.remoteEpk, it.room.roomId);

  /// `true` when `(epk, roomId)` is live on the relay AND the relay itself
  /// is reachable. The single source of truth for the Online/Offline split.
  /// [ConnectionManager.isRoomLive] is already gated on `StatusOnline`, so
  /// the `_relayConnected &&` is belt-and-suspenders that also documents
  /// intent: "online" requires a live relay.
  bool _online(HomeItem it) =>
      _relayConnected && _conn.isRoomLive(it.peer.remoteEpk, it.room.roomId);

  /// Plan-38 Fase 3 — the items the current [HomeList.filter] keeps. A pure
  /// view over `state.items()`; returns `const []` outside a list state.
  List<HomeItem> get visibleItems {
    final s = state;
    if (s is! HomeList) return const [];
    final all = s.items(normalizeEpk: normalizeEpkForLookup);
    // Item 4 — the archived tab shows only archived sessions; every other
    // tab hides them (an archived session must not disappear entirely, but
    // it must not pollute the working tabs either).
    bool archived(HomeItem it) => s.archived.contains(
      Preferences.archivedKey(it.peer.remoteEpk, it.room.roomId),
    );
    Iterable<HomeItem> rows = switch (s.filter) {
      HomeFilter.archived => all.where(archived),
      HomeFilter.all => all.where((i) => !archived(i)),
      HomeFilter.online => all.where((i) => !archived(i)).where(_online),
      HomeFilter.offline => all.where((i) => !archived(i)).where((i) => !_online(i)),
    };
    final q = s.query.trim().toLowerCase();
    if (q.isNotEmpty) {
      bool hit(HomeItem it) {
        final peer = it.peer;
        final room = it.room;
        return [
          it.displayName,
          peer.nickname ?? '',
          peer.sessionName,
          room.cwd ?? '',
          room.model ?? '',
          room.roomId,
        ].any((f) => f.toLowerCase().contains(q));
      }
      rows = rows.where(hit);
    }
    // Plan/126 — pinned tiles first; partition is stable.
    final list = rows.toList();
    final pinned = <HomeItem>[];
    final rest = <HomeItem>[];
    for (final it in list) {
      (isPinned(it) ? pinned : rest).add(it);
    }
    return [...pinned, ...rest];
  }

  /// Plan-38 Fase 3 — per-tab counts for the filter badges. Independent of
  /// the active tab (each badge always shows its own slice's size).
  /// Item 4 adds the archived slice (its own tab, excluded from the others).
  ({int all, int online, int offline, int archived}) get counts {
    final s = state;
    if (s is! HomeList) {
      return (all: 0, online: 0, offline: 0, archived: 0);
    }
    final all = s.items(normalizeEpk: normalizeEpkForLookup);
    bool archived(HomeItem it) => s.archived.contains(
      Preferences.archivedKey(it.peer.remoteEpk, it.room.roomId),
    );
    final live = all.where((i) => !archived(i));
    final online = live.where(_online).length;
    return (
      all: live.length,
      online: online,
      offline: live.length - online,
      archived: all.where(archived).length,
    );
  }

  /// Remember which (peer, room) the user picked. Falls back to
  /// `roomId='main'` when the caller doesn't supply one (legacy /
  /// pre-room-announce). Also flips the ConnectionManager's active
  /// room so subsequent sends carry the right outer envelope.
  ///
  /// Plan-24 follow-up: when the peer record in storage has no
  /// `roomId` yet (post-mesh-restore: the mesh blob doesn't carry
  /// per-device room data, so `PeerRecord.roomId` is null until the
  /// relay announces the room and `ConnectionManager._maybeAdoptLegacyRoom`
  /// catches up), persist the tapped roomId on the PeerRecord too.
  /// Without this, the next cold-start reads `peer.roomId=null` →
  /// `ConnectionManager._connect` falls back to room `'main'` → Pi
  /// never sees the frame → ChatViewModel sits on Connecting/offline
  /// even though the WS is alive.
  Future<void> openSession(String epk, {String? roomId}) async {
    final peers = await _storage.listPeers();
    if (_disposed) return;
    final match = peers.where((p) => p.remoteEpk == epk).cast<PeerRecord?>();
    if (match.isEmpty) return;
    final peer = match.first!;
    final effectiveRoom = (roomId == null || roomId.isEmpty) ? 'main' : roomId;
    await _prefs.setSelectedRoom(epk: epk, roomId: effectiveRoom);
    if (peer.roomId != effectiveRoom) {
      // ignore: unawaited_futures
      _storage.savePeer(peer.copyWith(roomId: effectiveRoom));
    }
    // Tell the manager which Pi-side room to address. Safe to call
    // even if the manager is mid-connect (room is applied on the next
    // send and any active StatusOnline channel).
    _conn.switchRoom(effectiveRoom);
  }

  /// Helper for widgets: pass a peer's url-safe epk → returns standard
  /// for indexing into [HomeList.roomsByPeer] / [HomeList.statusByEpk].
  static String normalizeEpkForLookup(String epk) => toStandardB64(epk);

  /// Plan-17 follow-up — `true` if `(epk, roomId)` is currently live on
  /// the relay. Drives the presence dot on each tile (per-room, not
  /// per-peer anymore).
  bool isRoomLive(String epk, String roomId) => _conn.isRoomLive(epk, roomId);

  /// Long-press menu — rename a single room locally (Pi never sees it).
  Future<void> renameRoom(String epk, String roomId, String? name) =>
      _conn.setRoomLocalName(epk, roomId, name);

  /// Long-press menu — delete a cached room locally. Caller should
  /// gate on `!isRoomLive` (only offline rooms can be removed).
  Future<void> deleteRoom(String epk, String roomId) =>
      _conn.deleteCachedRoom(epk, roomId);

  @override
  void dispose() {
    _disposed = true;
    _presenceSub?.cancel();
    _roomsSub?.cancel();
    _statusSub?.cancel();
    _unreadSub?.cancel();
    _storage.removeListener(_onStorageChanged);
    super.dispose();
  }
}
