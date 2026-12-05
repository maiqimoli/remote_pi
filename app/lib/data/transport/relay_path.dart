// Relay line classification, mirroring pi-extension src/relay_path.ts.
//
// The app dials ONE relay endpoint; which endpoint answers (and where the
// socket lands) identifies the network context:
//
//   L — home/LAN: the socket peer is a private v4 address, a ULA or
//       link-local v6, or a global v6 inside one of the device's own ISP
//       /64 prefixes (the router advertises the relay's global AAAA on the
//       same prefix, so an on-LAN v6 dial is still "home").
//   W — direct WAN: the domain, or a global v6 outside the own prefix.
//   T — Cloudflare Tunnel: the always-reachable v4-only fallback.
//
// Labels match the Pi-extension convention surfaced by `/remote-pi status`
// (L/W/T).

import 'dart:io';

/// Label for the home/LAN line.
const String kRelayPathLan = 'L';

/// Label for the direct WAN line.
const String kRelayPathWan = 'W';

/// Label for the Cloudflare Tunnel line.
const String kRelayPathTunnel = 'T';

/// Classify the relay line for [url], using the established socket's peer
/// [remoteAddress] when available (WebSocket.connectionInfo).
///
/// Without socket intel the URL form alone decides: a tunnel host → T, a
/// private/ULA literal → L, everything else → W.
String classifyRelayPath(
  String url, {
  String? remoteAddress,
  Set<String> ownGlobalV6Prefixes = const {},
}) {
  final uri = Uri.tryParse(url.trim());
  final host = (uri?.host ?? '').toLowerCase();
  if (host.contains('tunnel')) return kRelayPathTunnel;

  final addr = remoteAddress;
  if (addr != null && addr.isNotEmpty) {
    final full = _expandV6(addr);
    if (full == null) {
      if (_isPrivateV4(addr)) return kRelayPathLan;
    } else {
      final g0 = int.parse(full.split(':')[0], radix: 16);
      final ula = g0 & 0xFE00 == 0xFC00;
      final linkLocal = g0 & 0xFFC0 == 0xFE80;
      if (ula || linkLocal || full == '0:0:0:0:0:0:0:1') {
        return kRelayPathLan;
      }
      final prefix = v6Prefix64(addr);
      if (prefix != null && ownGlobalV6Prefixes.contains(prefix)) {
        return kRelayPathLan;
      }
      return kRelayPathWan;
    }
  }

  // No socket intel — classify from the URL form alone.
  if (_isPrivateV4(host)) return kRelayPathLan;
  final hostFull = _expandV6(host);
  if (hostFull != null) {
    final g0 = int.parse(hostFull.split(':')[0], radix: 16);
    final ula = g0 & 0xFE00 == 0xFC00;
    final linkLocal = g0 & 0xFFC0 == 0xFE80;
    if (ula || linkLocal) return kRelayPathLan;
  }
  return kRelayPathWan;
}

/// The device's own global (2000::/3) IPv6 /64 prefixes. Memoized on first
/// success; failures are retried on the next call.
Set<String>? _ownV6Cache;

Future<Set<String>> ownGlobalV6Prefixes() async {
  final cached = _ownV6Cache;
  if (cached != null) return cached;
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv6,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final prefixes = <String>{};
    for (final itf in interfaces) {
      for (final a in itf.addresses) {
        final p = v6Prefix64(a.address);
        if (p != null) prefixes.add(p);
      }
    }
    return _ownV6Cache = prefixes;
  } catch (_) {
    return const {};
  }
}

/// First four hextets of a GLOBAL (2000::/3) IPv6 address as its /64
/// prefix (e.g. `2408:8215:501b:1510`), null for non-global or invalid.
String? v6Prefix64(String addr) {
  final full = _expandV6(addr);
  if (full == null) return null;
  final g0 = int.parse(full.split(':')[0], radix: 16);
  if (g0 & 0xE000 != 0x2000) return null;
  return full.split(':').take(4).join(':');
}

bool _isPrivateV4(String addr) {
  final parts = addr.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final p in parts) {
    final v = int.tryParse(p);
    if (v == null || v < 0 || v > 255) return false;
    octets.add(v);
  }
  return octets[0] == 10 ||
      (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
      (octets[0] == 192 && octets[1] == 168) ||
      octets[0] == 127;
}

/// Expand a textual IPv6 address (brackets/zone tolerated) to its full
/// 8-hextet lowercase form; null when [addr] is not a v6 literal.
String? _expandV6(String addr) {
  var s = addr.trim();
  if (s.startsWith('[')) {
    final close = s.indexOf(']');
    if (close == -1) return null;
    s = s.substring(1, close);
  }
  final zone = s.indexOf('%');
  if (zone != -1) s = s.substring(0, zone);
  final halves = s.split('::');
  if (halves.length > 2) return null;
  List<String> side(String part) => part.isEmpty ? [] : part.split(':');
  final head = side(halves[0]);
  final tail = halves.length == 2 ? side(halves[1]) : <String>[];
  final fill = 8 - head.length - tail.length;
  if (halves.length == 1 && fill != 0) return null;
  if (fill < 0) return null;
  final groups = [...head, ...List.filled(fill, '0'), ...tail];
  if (groups.length != 8) return null;
  for (final g in groups) {
    final v = int.tryParse(g, radix: 16);
    if (v == null || v < 0 || v > 0xFFFF) return null;
  }
  return groups.join(':');
}
