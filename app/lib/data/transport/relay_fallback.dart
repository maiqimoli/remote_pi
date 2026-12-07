// Relay auto-fallback: boot, then walk the relay history until one
// endpoint comes online.
//
// Home/cellular seamlessness without OS-level network detection: the
// LAN entry (192.168.31.x) is only reachable from home WiFi, so
// "which entry connects" implicitly identifies the network. On boot
// (or manual switch) the current entry gets a probe window; if it
// doesn't come Online in time, the remaining history entries are
// tried in saved order. The working
// URL is persisted via prefs.setRelayUrl so the watchdog keeps using
// it. Every entry into this helper bumps a generation counter — a
// newer boot/switch supersedes an in-flight chain so a stale loop can
// never fight a live user action.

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
const Duration kRelayProbeWindow = Duration(seconds: 6);

int _fallbackGeneration = 0;

/// Boots [conn] and, when the auto-fallback preference is enabled,
/// automatically retries the other remembered relay endpoints until
/// one connects. Safe to call unawaited; never throws.
Future<void> bootWithRelayFallback(
  ConnectionManager conn,
  Preferences prefs, {
  String? preferredEpk,
}) async {
  final gen = ++_fallbackGeneration;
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
  final candidates = prefs.relayHistory
      .map((e) => e.url)
      .where((u) => u != current)
      .toSet() // dedup, preserves history order (LAN, NET, NETv6, ...)
      .toList();
  for (final url in candidates) {
    if (gen != _fallbackGeneration) return; // superseded
    await prefs.setRelayUrl(url);
    await conn.disconnect();
    // ignore: unawaited_futures
    conn.boot(preferredEpk: preferredEpk);
    if (await _waitOnline(conn, kRelayProbeWindow, gen)) return;
    if (conn.status is StatusNoPeer) return;
  }
  // Nothing connected — restore the user's original entry and let the
  // watchdog retry it; the offline state stays visible in the UI.
  if (gen != _fallbackGeneration) return;
  await prefs.setRelayUrl(current);
  await conn.disconnect();
  // Offline too — still try to re-point NETV6 at the live AAAA so the
  // next watchdog retry (factory re-reads prefs) can use it.
  unawaited(_safeNetV6Refresh(prefs));
}

/// Polls [conn.status] until Online or [window] expires. A superseding
/// generation returns immediately (the caller chain will abort anyway).
Future<bool> _waitOnline(
  ConnectionManager conn,
  Duration window,
  int gen,
) async {
  final deadline = DateTime.now().add(window);
  while (DateTime.now().isBefore(deadline)) {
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
