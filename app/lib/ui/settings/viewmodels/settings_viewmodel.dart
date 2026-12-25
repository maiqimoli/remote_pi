import 'dart:async';

import 'package:app/data/mesh/mesh_sync_service.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/viewmodel/viewmodel.dart';
import 'package:app/ui/settings/states/settings_state.dart';

/// Settings is config-only (nickname + revoke). The peer switcher moved
/// to Home; the connection itself is shared and owned by
/// [ConnectionManager] from app boot (plano 12). Revoke side-effect:
/// re-subscribe the relay's presence push so the removed epk is dropped.
class SettingsViewModel extends ViewModel<SettingsState> {
  final PairingStorage _storage;
  final Preferences _prefs;
  final ConnectionManager _conn;

  /// Optional in tests; required in production. The revoke flow drives
  /// it explicitly with `allowEmpty:true` so a revoke of the last
  /// remaining peer still propagates to the relay — without it, the
  /// safety net in [MeshSyncService] refuses to publish members=[] and
  /// the next `pullOnDemand` resurrects the peer from the stale blob.
  final MeshSyncService? _meshSync;
  bool _disposed = false;

  /// Item 8: live per-peer online state for the pairings rows. Presence
  /// pushes arrive on [ConnectionManager.presenceStream] as long as the
  /// shared connection is up; rows re-render via notify().
  StreamSubscription<Map<String, PresenceState>>? _presenceSub;
  final Map<String, bool> _onlineByEpk = {};

  /// null = unknown (no presence data yet); otherwise live/offline.
  bool? isPeerOnline(String epk) => _onlineByEpk[epk];

  SettingsViewModel(this._storage, this._prefs, this._conn, [this._meshSync])
    : super(const SettingsLoading()) {
    _load();
    _presenceSub = _conn.presenceStream.listen(_onPresence);
    _onPresence(_conn.presenceSnapshot);
    refreshDeviceRoles();
  }

  void _onPresence(Map<String, PresenceState> snapshot) {
    if (_disposed) return;
    _onlineByEpk
      ..clear()
      ..addEntries(
        snapshot.entries.map(
          (e) => MapEntry(e.key, e.value is PresenceOnline),
        ),
      );
    notify();
  }

  // ── Item 9 — per-device permission tiers ─────────────────────────────

  StreamSubscription<ServerMessage>? _policySub;
  final Map<String, DeviceRole> _rolesByEpk = {};
  final Map<String, bool> _toolConfirmByEpk = {};

  /// Current tier per device epk as the Pi reports it. Empty when the
  /// policy hasn't been fetched (or the Pi predates the feature).
  Map<String, DeviceRole> get deviceRoles => Map.unmodifiable(_rolesByEpk);

  /// Item 7 — per-device tool-approval gate (null = not reported).
  bool? toolConfirmFor(String epk) => _toolConfirmByEpk[epk];

  String _newPolicyReqId() =>
      'policy-${DateTime.now().microsecondsSinceEpoch}';

  /// (Re)arm the policy_current listener and ask the Pi for the current
  /// tiers. Safe to call repeatedly; the Pi replies on the same channel.
  void refreshDeviceRoles() {
    final ch = _conn.channel;
    if (ch == null) return;
    _policySub?.cancel();
    _policySub = ch.serverMessages.listen(
      (msg) {
        if (msg is PolicyCurrent) {
          _rolesByEpk
            ..clear()
            ..addEntries(msg.devices.map((d) => MapEntry(d.id, d.role)));
          _toolConfirmByEpk
            ..clear()
            ..addEntries(
              msg.devices.map((d) => MapEntry(d.id, d.toolConfirm ?? false)),
            );
          notify();
        }
      },
      onError: (_) {},
    );
    unawaited(
      ch.send(DevicePolicyGet(id: _newPolicyReqId())).catchError((_) {}),
    );
  }

  /// Push a new tier for [epk]. Optimistic: the UI shows the chosen value
  /// immediately and the Pi's policy_current reply confirms/overrides.
  /// [toolConfirm] (item 7) flips the per-device tool-approval gate; null
  /// leaves it unchanged.
  Future<void> setDeviceRole(
    String epk,
    DeviceRole role, {
    bool? toolConfirm,
  }) async {
    final ch = _conn.channel;
    if (ch == null) return;
    _rolesByEpk[epk] = role;
    if (toolConfirm != null) _toolConfirmByEpk[epk] = toolConfirm;
    notify();
    refreshDeviceRoles();
    await ch
        .send(
          DevicePolicySet(
            id: _newPolicyReqId(),
            deviceId: epk,
            role: role,
            toolConfirm: toolConfirm,
          ),
        )
        .catchError((_) {});
  }

  /// Item 7 — toggle only the tool-approval gate (keeps the current role).
  Future<void> setDeviceToolConfirm(String epk, bool flag) async {
    await setDeviceRole(
      epk,
      _rolesByEpk[epk] ?? DeviceRole.full,
      toolConfirm: flag,
    );
  }

  Future<void> _load() async {
    final peers = await _storage.listPeers();
    if (_disposed) return;
    if (peers.isEmpty) {
      emit(const SettingsNoPeer());
      return;
    }
    emit(SettingsList(peers: peers));
  }

  /// Set or clear the local nickname for the peer at [epk].
  Future<void> setNickname(String epk, String? nickname) async {
    final s = state;
    if (s is! SettingsList) return;
    PeerRecord? target;
    for (final p in s.peers) {
      if (p.remoteEpk == epk) {
        target = p;
        break;
      }
    }
    if (target == null) return;
    final trimmed = nickname?.trim();
    final normalized = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final updated = target.copyWith(nickname: normalized);
    await _storage.savePeer(updated);
    await _load();
  }

  /// Effective relay URL the app is connecting to right now.
  String get effectiveRelayUrl => resolveRelayUrl(_prefs);

  /// Initial value for the relay form, including the effective default.
  String get relayUrlOverride => effectiveRelayUrl;

  /// Remembered relay endpoints (chips in the relay section).
  List<RelayEntry> get relayHistory => _prefs.relayHistory;

  /// Offer the same relay presets as the Home and Chat picker.
  Future<void> ensureRelayHistory() => RelaySwitcher(_conn, _prefs).ensureSeeds();

  Future<void> removeRelayHistory(String url) => _prefs.removeRelayHistory(url);

  /// Record/refresh a relay entry (chips source) with optional label.
  Future<void> addRelayHistory(String url, {String? label}) =>
      _prefs.addRelayHistory(url, label: label);

  Future<String?> saveRelayUrl(String? value) async {
    // Returns machine codes consumed by `localizedRelayError` in the UI.
    if (value == null || value.trim().isEmpty) {
      return 'relay_missing';
    }
    final trimmed = value.trim();

    final reason = relayUrlValidationMessage(trimmed);
    if (reason != null) return reason;
    await _prefs.setRelayUrl(trimmed);

    await _conn.disconnect();
    bootWithRelayFallback(_conn, _prefs, preferredEpk: _prefs.selectedPeerEpk);
    return null;
  }

  /// Revoke pairing locally. Drops the peer from the relay's presence
  /// subscription too so we stop receiving updates about a peer that no
  /// longer exists on this device. Clears the selected pointer when it
  /// matches. If this was the LAST peer, also resets
  /// `onboardingCompleted=false` so the next boot lands on /onboarding
  /// (matches user expectation of "revoke = start fresh").
  Future<void> revoke(String epk) async {
    final wasActive = _conn.activePeer?.remoteEpk == epk;
    if (_prefs.selectedPeerEpk == epk) {
      await _prefs.setSelectedPeerEpk(null);
    }
    // Use the SILENT delete so the storage mutation hook does not
    // auto-publish a members=[] blob through the safety-net guard
    // (which would refuse it for the last-peer case and leave the
    // relay holding stale state). We publish ourselves below with
    // `allowEmpty:true` — the only place in the app that opts out of
    // the empty-on-existing safety net.
    await _storage.deletePeerSilent(epk);
    final remaining = await _storage.listPeers();
    if (_meshSync != null) {
      // ignore: unawaited_futures
      _meshSync.publish(allowEmpty: remaining.isEmpty);
    }
    _conn.subscribeToPeers(remaining.map((p) => p.remoteEpk).toList());
    // If the revoked peer was the one currently driving the connection,
    // tear it down so we don't keep talking to a peer the user just
    // removed. If others remain, fall back to one of them; otherwise
    // disconnect cleanly.
    if (wasActive) {
      await _conn.disconnect();
      if (remaining.isNotEmpty) {
        final fallback = remaining.first;
        await _prefs.setSelectedPeerEpk(fallback.remoteEpk);
        // ignore: unawaited_futures
        _conn.boot(preferredEpk: fallback.remoteEpk);
      }
    }
    if (remaining.isEmpty) {
      await _prefs.setOnboardingCompleted(false);
    }
    await _load();
  }

  @override
  void dispose() {
    _disposed = true;
    _presenceSub?.cancel();
    _policySub?.cancel();
    super.dispose();
  }
}
