// Relay auto-fallback: boot, then walk the relay history until one
// endpoint comes online.
//
// Home/cellular seamlessness without OS-level network detection: the
// LAN entry (192.168.31.x) is only reachable from home WiFi, so
// "which entry connects" implicitly identifies the network. On boot
// (or manual switch) the current entry gets a probe window; if it
// doesn't come Online in time, the remaining history entries are
// tried in saved order. The working URL is persisted via
// prefs.setRelayUrl so the watchdog keeps using it. Every entry into
// this helper bumps a generation counter — a newer boot/switch
// supersedes an in-flight chain so a stale loop can never fight a
// live user action.
//
// When every candidate fails, the original entry is restored AND
// dialed again — the app must never sit at NoPeer with nobody
// dialing. A rewalk supervisor then keeps watching the connection
// status: after kRelayRewalkAfter of not being Online (and not
// already walking) the walk re-runs, with doubling backoff up to two
// minutes, so leaving/returning to a network heals without an app
// restart. App resume shortcuts that wait: requestRelayRewalkNow()
// redoes the walk immediately (the network often changed while away).
// The TEST preset stays out of the automatic walk on
// purpose: it is a plaintext ws:// hop over the public internet, so
// only a manual switch can land the app on it.

import 'dart:async';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/netv6_tracker.dart';
import 'package:app/data/transport/relay_config.dart';

/// Shared manual relay switch used by Home and the chat composer.
class RelaySwitcher {
  const RelaySwitcher(this._conn, this._prefs);

  final ConnectionManager _conn;
  final Preferences _prefs;

  String get currentUrl => resolveRelayUrl(_prefs);
  List<RelayEntry> get entries => _prefs.relayHistory;

  Future<void> ensureSeeds() async {
    final current = _prefs.relayUrl;
    if (current != null) {
      await _prefs.addRelayHistory(current, keepExisting: true);
    }
    // Only a tracker-adopted rotation retires the frozen literal. A
    // user-saved NETV6-labelled custom endpoint does not (Plan 105).
    final savedPresets = _prefs.relayHistory.map((e) => relayPresetUrl(e.url)).toSet();
    // Once the tracker has rotated the NETV6 entry onto the live AAAA,
    // the frozen literal must not be re-seeded (it would dead-end the
    // fallback walk). Seed order otherwise stays NET, TUNNEL, NETV6, LAN.
    final live = _prefs.netv6LiveUrl;
    final rotated = live != null && live != kNetV6RelayUrl;
    for (final url in kRelayPresets.keys) {
      if (url == kNetV6RelayUrl && rotated) continue;
      if (!savedPresets.contains(url)) await _prefs.addRelayHistory(url);
    }
  }

  Future<void> switchTo(String url) async {
    if (isRetiredRelayUrl(url)) return;
    await _prefs.setRelayUrl(url);
    await _prefs.addRelayHistory(url);
    await _conn.disconnect();
    unawaited(
      bootWithRelayFallback(_conn, _prefs, preferredEpk: _prefs.selectedPeerEpk),
    );
  }
}

/// How long one relay entry gets to prove itself before moving on.
// plan/127: 6s misjudged the CF tunnel fallback as dead during its 3-8s
// slow-but-alive responses; 10s gives the tunnel room without hanging the
// walk for too long.
const Duration kRelayProbeWindow = Duration(seconds: 10);

/// How long the rewalk supervisor waits after a non-Online status
/// before re-running the walk. Doubles per consecutive failed rewalk.
const Duration kRelayRewalkAfter = Duration(seconds: 20);

const Duration _kRewalkMaxBackoff = Duration(minutes: 2);

int _fallbackGeneration = 0;
Timer? _rewalkTimer;
int _rewalkBackoffIndex = 0;
bool _walking = false;
StreamSubscription<ConnectionStatus>? _rewalkSub;
StreamSubscription<void>? _relayShutdownSub;

/// Test hook: clears module-level walk/rewalk state so tests start
/// clean and no stale timer fires into a later test.
void resetRelayFallbackForTest() {
  _fallbackGeneration++;
  _rewalkTimer?.cancel();
  _rewalkTimer = null;
  _rewalkBackoffIndex = 0;
  _walking = false;
  unawaited(_rewalkSub?.cancel());
  _rewalkSub = null;
  unawaited(_relayShutdownSub?.cancel());
  _relayShutdownSub = null;
}

Duration _nextRewalkDelay() {
  var delay = kRelayRewalkAfter;
  for (var i = 0; i < _rewalkBackoffIndex; i++) {
    delay *= 2;
    if (delay >= _kRewalkMaxBackoff) return _kRewalkMaxBackoff;
  }
  return delay;
}

/// Watches [conn.statusStream]: Online resets the backoff and cancels
/// any pending rewalk; a persistent non-Online state (e.g. the home
/// WiFi dropped after leaving the house) schedules the next rewalk.
void _armRewalkSupervisor(
  ConnectionManager conn,
  Preferences prefs,
  String? preferredEpk,
) {
  unawaited(_rewalkSub?.cancel());
  unawaited(_relayShutdownSub?.cancel());
  _relayShutdownSub = conn.relayShutdownStream.listen((_) {
    // plan/127 R4 — the relay told us it is going away. Rotate to the next
    // candidate now instead of waiting for the close event and the rewalk
    // backoff. A walk already in flight will move on by itself.
    if (!prefs.autoRelayFallback || _walking) return;
    if (conn.status is StatusNoPeer) return;
    _rewalkTimer?.cancel();
    _rewalkTimer = null;
    unawaited(
      _rewalk(conn, prefs, preferredEpk, _fallbackGeneration, force: true),
    );
  });
  _rewalkSub = conn.statusStream.listen((status) {
    if (status is StatusOnline) {
      _rewalkBackoffIndex = 0;
      _rewalkTimer?.cancel();
      _rewalkTimer = null;
      return;
    }
    if (status is StatusNoPeer || _walking || _rewalkTimer != null) return;
    if (!prefs.autoRelayFallback) return;
    _scheduleRewalk(conn, prefs, preferredEpk);
  });
}

void _scheduleRewalk(
  ConnectionManager conn,
  Preferences prefs,
  String? preferredEpk,
) {
  if (_rewalkTimer != null) return;
  final gen = _fallbackGeneration;
  _rewalkTimer = Timer(_nextRewalkDelay(), () {
    _rewalkTimer = null;
    if (gen != _fallbackGeneration || !prefs.autoRelayFallback) return;
    unawaited(_rewalk(conn, prefs, preferredEpk, gen));
  });
}

/// Boots [conn] and, when the auto-fallback preference is enabled,
/// automatically retries the other remembered relay endpoints until
/// one connects. Safe to call unawaited; never throws.
Future<void> bootWithRelayFallback(
  ConnectionManager conn,
  Preferences prefs, {
  String? preferredEpk,
}) async {
  final gen = ++_fallbackGeneration;
  _rewalkBackoffIndex = 0;
  _armRewalkSupervisor(conn, prefs, preferredEpk);
  _walking = true;
  try {
    // Fire-and-forget: boot() returns after the first dial completes or
    // schedules a retry, but a hung dial can outlive the probe window —
    // disconnect() below cancels the in-flight token, so probing in
    // parallel is safe.
    // ignore: unawaited_futures
    conn.boot(preferredEpk: preferredEpk);
    if (!prefs.autoRelayFallback) {
      unawaited(_safeNetV6Refresh(prefs));
      return;
    }
    if (await _waitOnline(conn, kRelayProbeWindow, gen)) {
      unawaited(_safeNetV6Refresh(prefs));
      return;
    }

    // NoPeer means nothing is paired — walking entries would be pointless.
    if (conn.status is StatusNoPeer) return;

    final current = resolveRelayUrl(prefs);
    if (await _walkCandidates(conn, prefs, preferredEpk, gen, current)) {
      unawaited(_safeNetV6Refresh(prefs));
      return;
    }
    if (gen != _fallbackGeneration) return; // superseded
    if (conn.status is StatusNoPeer) return;

    // Nothing connected — restore the user's original entry and dial
    // it again so the app never idles at NoPeer; the rewalk supervisor
    // re-runs the walk after kRelayRewalkAfter in case the network
    // situation changed (e.g. cellular came up).
    await prefs.setRelayUrl(current);
    await conn.disconnect();
    // ignore: unawaited_futures
    conn.boot(preferredEpk: preferredEpk);
    _scheduleRewalk(conn, prefs, preferredEpk);
    // Offline too — still try to re-point NETV6 at the live AAAA so the
    // next retry (factory re-reads prefs) can use it.
    unawaited(_safeNetV6Refresh(prefs));
  } finally {
    _walking = false;
  }
}

/// App-resume shortcut (plan 123): the network often changed while
/// the app was away (home WiFi ↔ cellular), so instead of waiting out
/// the manager's retry backoff or the supervisor's rewalk backoff,
/// redo the walk right now — current entry first, then the others.
/// No-op while Online or NoPeer, and while a dial or a walk is already
/// in flight (those run on the live network already). Safe to call
/// unawaited.
Future<void> requestRelayRewalkNow(
  ConnectionManager conn,
  Preferences prefs,
) async {
  final status = conn.status;
  if (status is StatusOnline || status is StatusNoPeer) return;
  if (status is StatusConnecting || _walking) return;
  _rewalkTimer?.cancel();
  _rewalkTimer = null;
  await conn.disconnect();
  unawaited(
    bootWithRelayFallback(conn, prefs, preferredEpk: prefs.selectedPeerEpk),
  );
}

/// Tries every remembered entry except [current]. Retired endpoints
/// (see [isRetiredRelayUrl]) never reach the history, so they are never
/// walked. Returns true when one came Online.
Future<bool> _walkCandidates(
  ConnectionManager conn,
  Preferences prefs,
  String? preferredEpk,
  int gen,
  String current,
) async {
  final candidates = prefs.relayHistory
      .map((e) => e.url)
      .where((u) => u != current)
      .toSet() // dedup, preserves history order (LAN, NET, NETv6, ...)
      .toList();
  for (final url in candidates) {
    if (gen != _fallbackGeneration) return false; // superseded
    await prefs.setRelayUrl(url);
    await conn.disconnect();
    // ignore: unawaited_futures
    conn.boot(preferredEpk: preferredEpk);
    if (await _waitOnline(conn, kRelayProbeWindow, gen)) return true;
    if (conn.status is StatusNoPeer) return false;
  }
  return false;
}

/// The supervisor's timer fired: if the current relay is still not
/// Online, walk the other entries again. On exhaustion the original
/// entry is restored and the next rewalk backs off further.
Future<void> _rewalk(
  ConnectionManager conn,
  Preferences prefs,
  String? preferredEpk,
  int gen, {
  bool force = false,
}) async {
  if (gen != _fallbackGeneration || !prefs.autoRelayFallback) return;
  if (!force && conn.status is StatusOnline) {
    _rewalkBackoffIndex = 0;
    return;
  }
  if (conn.status is StatusNoPeer) return;
  _walking = true;
  try {
    final current = resolveRelayUrl(prefs);
    final connected = await _walkCandidates(conn, prefs, preferredEpk, gen, current);
    if (gen != _fallbackGeneration) return; // superseded
    if (connected) {
      _rewalkBackoffIndex = 0;
      unawaited(_safeNetV6Refresh(prefs));
      return;
    }
    _rewalkBackoffIndex++;
    if (conn.status is StatusNoPeer) return;
    await prefs.setRelayUrl(current);
    await conn.disconnect();
    // ignore: unawaited_futures
    conn.boot(preferredEpk: preferredEpk);
    _scheduleRewalk(conn, prefs, preferredEpk);
  } finally {
    _walking = false;
  }
}

/// Polls [conn.status] until Online or [window] expires. Counts
/// 250 ms rounds instead of using a wall-clock deadline so fakeAsync
/// tests can drive the wait deterministically. A superseding
/// generation returns immediately (the caller chain aborts anyway).
Future<bool> _waitOnline(
  ConnectionManager conn,
  Duration window,
  int gen,
) async {
  final rounds = (window.inMilliseconds / 250).round().clamp(1, 4096);
  for (var i = 0; i < rounds; i++) {
    if (gen != _fallbackGeneration) return true;
    if (conn.status is StatusOnline) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return conn.status is StatusOnline;
}

/// Best-effort NETV6 AAAA follow — never break boot/fallback.
Future<void> _safeNetV6Refresh(Preferences prefs) async {
  try {
    await NetV6Tracker.instance.refresh(prefs);
  } catch (_) {
    // Tracking is optional; the frozen literal / TUNNEL still work.
  }
}
