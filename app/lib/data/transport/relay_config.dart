// Relay endpoint resolution.
//
// The app always connects to a SINGLE relay at a time, regardless of
// how many peers it's paired with. The URL is resolved from:
//
//   1. `prefs.relayUrl` (user override, set via Settings or onboarding)
//   2. `kDefaultRelayUrl` (the proven NET relay)
//
// Canonical scheme on storage is `http://` or `https://` — this is
// the form the user types and what we keep in Preferences. The WebSocket
// transport calls [toWsRelayUrl] right before opening the socket; the
// mesh HTTP client uses the URL as-is. The legacy `ws://` / `wss://`
// schemes are NOT accepted on input — the app is pre-release and
// historical persisted values get re-set by the user during the
// onboarding gate.
//
// `peer.relayUrl` is kept on PeerRecord for legacy QR code payloads but
// is no longer consulted when opening a connection — the resolution is
// global, not per-peer.

import 'package:app/data/preferences/preferences.dart';

const String kLanRelayUrl = 'http://192.168.31.11:3000';

/// Canonical relay: TLS on :8443 (same LE certificate). Works everywhere —
/// at home the router dnsmasq resolves it onto the LAN, away it resolves
/// (public DNS) to the relay box's current WAN AAAA kept fresh by DDNS.
const String kDefaultRelayUrl = 'https://relay.clawedu.xin:8443';
/// DNS-less v6 literal for the same relay. The ISP prefix rotates, so this
/// MUST track the AAAA of relay.clawedu.xin (kept current by the iStoreOS box's
/// cron `/root/clawedu-cloudflare-ddns.sh`). 2026-12-02: the old literal
/// (`2408:8215:5014:de70::11`) was dead — fixed to the live prefix.
const String kNetV6RelayUrl = 'http://[2408:8215:501b:1510::11]:3000';
/// 2026-12-13: the plaintext IPv4 front door (the Tencent VPS
/// 49.235.25.198, not renewed) is retired — see [_retiredRelayHosts]. NET's
/// A record is gone too, so NET is AAAA-only again and v4-only networks are
/// served by TUNNEL.
/// Last-resort entry through the VPS TLS front door — the only path that
/// works from v4-only networks (hotel wifi, carrier CGNAT) where the
/// direct WAN AAAA is unreachable. Slower (extra TLS + proxy hop), always up.
///
/// 2026-12-12: tunnel.clawedu.xin resolves to the Rainyun box
/// (38.244.44.29), whose nginx terminates a Let's Encrypt cert and then
/// re-encrypts to the home relay's own TLS on :8443. Plaintext HTTP to the
/// VPS with a domain Host header is killed by the unlicensed-domain
/// webblock, hence the double TLS. Replaces the retired Cloudflare Tunnel
/// endpoint (relay-tunnel.clawedu.xin); TLS terminates at 38.244.44.29,
/// unlike the end-to-end NET lane.
///
/// 2026-12-13: the backend hop is now 127.0.0.1:8443 on the Rainyun box —
/// the home router's second reverse-SSH bridge (relay-bridge38) lands the
/// relay there directly. It no longer depends on the retired Tencent VPS
/// (plan/124); a handshake costs ~2.5s (overseas RTT inside an ssh tunnel),
/// which is why this stays the last-resort lane.
const String kTunnelRelayUrl = 'https://tunnel.clawedu.xin';

// Quick-picker seed order == fallback walk order after the current
// endpoint fails its probe window: direct first, tunnel last resort,
// LAN only meaningful at home.
// The lanes are NET / NETV6 / TUNNEL / LAN. The plaintext v4 front door
// (TEST) was retired on 2026-12-13 with its VPS: its history entries are
// dropped on load by [isRetiredRelayUrl].
const kRelayPresets = {
  kDefaultRelayUrl: 'NET',
  kTunnelRelayUrl: 'TUNNEL',
  kNetV6RelayUrl: 'NETV6',
  kLanRelayUrl: 'LAN',
};

const _retiredRelayHosts = [
  'relay-rp1.jacobmoura.work',
  // 2026-12-13: the Tencent VPS was not renewed; the IP will be reassigned,
  // so a stale plaintext entry must never be dialled again.
  '49.235.25.198',
];

/// Stale v6 literals from earlier ISP prefixes. The whole /64s are gone
/// (the PD prefix rotated), so anything under them is dead — drop the
/// entry instead of leaving a relay that can never connect in the list.
const _retiredV6Prefixes = [
  '2408:8215:5019:1430:',
  '2408:8215:5014:de70:',
];

String _relayHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host.endsWith('.') ? host.substring(0, host.length - 1) : host;
}

/// Match the retired host regardless of scheme, port, or DNS spelling, and
/// the retired v6 literals regardless of port.
bool isRetiredRelayUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  final host = _relayHost(uri);
  return _retiredRelayHosts.contains(host) ||
      _retiredV6Prefixes.any(host.startsWith);
}

/// User-facing message returned when [isValidRelayUrl] rejects a value.
/// Surfaced verbatim by Settings and Onboarding — keep stable for
/// localization later. Empty input gets a more generic message; the
/// ws/wss case is called out explicitly so the user understands the
/// app does the conversion internally.
const String kRelayUrlInvalidScheme = 'relay_invalid_scheme';

const String kRelayUrlInvalidGeneric = 'relay_invalid_generic';

/// Returns the effective relay URL the app should connect to.
/// Falls back to [kDefaultRelayUrl] when no user override is set.
/// Always returns an `http(s)://` URL — caller is responsible for
/// applying [toWsRelayUrl] when opening a WebSocket.
String resolveRelayUrl(Preferences prefs) => prefs.relayUrl ?? kDefaultRelayUrl;

/// Translates the canonical HTTP-form relay URL into the WebSocket
/// form expected by the underlying transport. `https://` → `wss://`,
/// `http://` → `ws://`. Pre-existing `ws(s)://` URLs (legacy QR
/// payloads, old peer records) pass through unchanged so the relay
/// mismatch check in `pair_request_flow` can still compare them.
String toWsRelayUrl(String url) {
  if (url.startsWith('https://')) return 'wss://${url.substring(8)}';
  if (url.startsWith('http://')) return 'ws://${url.substring(7)}';
  return url;
}

/// Validates a candidate relay URL the user typed into Settings or
/// the onboarding form.
///
/// Rules:
/// - Non-empty.
/// - Scheme must be `http://` or `https://`. Returns `false` (with the
///   ws/wss-specific reason via [relayUrlValidationMessage]) for the
///   legacy `ws://` / `wss://` schemes — the app converts internally.
/// - Must be parseable by `Uri.parse` AND yield a non-empty `host`.
bool isValidRelayUrl(String url) {
  if (url.isEmpty) return false;
  if (url.startsWith('ws://') || url.startsWith('wss://')) {
    return false;
  }
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    return false;
  }
  final Uri uri;
  try {
    uri = Uri.parse(url);
  } catch (_) {
    return false;
  }
  return uri.host.isNotEmpty && !isRetiredRelayUrl(url);
}

/// Returns the machine-readable rejection code for [url]. Returns `null`
/// when the URL is valid. The UI layer (relay_step / settings_page via
/// `localizedRelayError`) maps codes to localized copy. Distinguishes
/// the ws/wss case (specific hint about internal conversion) from
/// generic invalid scheme / malformed input.
String? relayUrlValidationMessage(String url) {
  if (url.isEmpty) return kRelayUrlInvalidGeneric;
  if (url.startsWith('ws://') || url.startsWith('wss://')) {
    return kRelayUrlInvalidScheme;
  }
  if (isValidRelayUrl(url)) return null;
  return kRelayUrlInvalidGeneric;
}

/// The corresponding preset, without changing the user's saved URL.
String? relayPresetUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri == null ? null : _presetUrl(uri);
}

String? _presetUrl(Uri uri) {
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    return null;
  }
  for (final url in kRelayPresets.keys) {
    final preset = Uri.parse(url);
    if (uri.scheme == preset.scheme && _relayHost(uri) == preset.host &&
        uri.port == preset.port) {
      return url;
    }
  }
  return null;
}

/// Friendly default alias for known relay endpoints (Settings chips).
String defaultRelayLabel(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return url;
  return kRelayPresets[_presetUrl(uri)] ?? uri.host;
}

/// Line shorthand for the tight header spots, identical on every relay
/// surface: LAN → LAN, NET → NET, NETV6 → N6, TUNNEL → T. It follows the
/// selected preset, never the socket's live path, so a line has one name.
/// Custom relays keep their own label — there is no line to shorten.
String relayShortLabel(String url, String label) {
  final preset = relayPresetUrl(url);
  // The live AAAA literal is no longer the frozen const, so the N6
  // shorthand also follows the NETV6 line label (plan/123).
  if (preset == kNetV6RelayUrl || label == 'NETV6' || label == 'NETv6') {
    return 'N6';
  }
  return switch (preset) {
    kLanRelayUrl => 'LAN',
    kDefaultRelayUrl => 'NET',
    kTunnelRelayUrl => 'T',
    _ => label,
  };
}

/// Upgrade built-in aliases only on their corresponding endpoints.
String normalizeRelayLabel(String url, String label) {
  final preset = kRelayPresets[relayPresetUrl(url)];
  return switch ((preset, label)) {
    ('NET', 'NETS' || 'NET-HTTPS') => 'NET',
    ('NETV6', 'NETv6') => 'NETV6',
    _ => label,
  };
}
