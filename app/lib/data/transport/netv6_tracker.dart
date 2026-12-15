// NetV6Tracker — keep the NETV6 relay literal on the live AAAA.
//
// plan/123-relay-routing-cleanup: `kNetV6RelayUrl` is a frozen IPv6
// literal. The ISP PD prefix rotates (DDNS updates relay.clawedu.xin
// every minute), so the frozen host dies until the next app release.
// The tracker re-resolves the AAAA, health-checks each candidate on
// the plaintext :3000 path, and only then rewrites the NETV6 history
// entry. A custom v6 relay the user typed themselves is never adopted.
//
// Why health-check instead of trusting DNS: resolvers disagree. On
// 2026-12-07 AliDNS DoH still answered an older prefix while 1.1.1.1
// had the live one. A dead literal must never replace a working one.

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/relay_config.dart';

/// plan/123 verification hook: build with
/// `--dart-define=NETV6_TRACE=true` to make the tracker narrate every branch
/// to logcat under the `[netv6]` tag. Const-folded to `false` otherwise, so
/// release builds pay nothing and never print.
const bool _netV6Trace = bool.fromEnvironment('NETV6_TRACE');

void _trace(String message) {
  if (!_netV6Trace) return;
  // ignore: avoid_print
  print('[netv6] $message');
}

/// Resolves [host] to candidate AAAA addresses, best-first.
typedef AaaaResolver = Future<List<String>> Function(String host);

/// True when `http://[address]:3000/health` is reachable.
typedef V6HealthProbe = Future<bool> Function(String address);

/// Rewrites the NETV6 preset entry onto the live AAAA when the current
/// literal stops answering. Fire-and-forget from relay fallback; never
/// throws.
class NetV6Tracker {
  NetV6Tracker({
    AaaaResolver? resolve,
    V6HealthProbe? probe,
    DateTime Function()? now,
    this.minInterval = const Duration(minutes: 5),
  }) : _resolve = resolve ?? _defaultResolve,
       _probe = probe ?? _defaultProbe,
       _now = now ?? DateTime.now;

  final AaaaResolver _resolve;
  final V6HealthProbe _probe;
  final DateTime Function() _now;
  final Duration minInterval;

  DateTime? _lastRun;

  /// Process-wide instance used by relay fallback. Throttled.
  static final NetV6Tracker instance = NetV6Tracker();

  /// Tests reset the shared throttle.
  static void resetThrottleForTest() {
    instance._lastRun = null;
  }

  /// Re-resolve AAAA and adopt the first healthy :3000 candidate.
  /// Returns true when the stored NETV6 URL changed.
  Future<bool> refresh(Preferences prefs, {bool force = false}) async {
    if (!force) {
      final last = _lastRun;
      if (last != null && _now().difference(last) < minInterval) {
        _trace('throttled remainingMs=${minInterval.inMilliseconds - _now().difference(last).inMilliseconds}');
        return false;
      }
    }
    _lastRun = _now();
    final entry = _netV6Entry(prefs);
    if (entry == null) {
      _trace('no-entry');
      return false; // user removed the line — don't resurrect
    }
    final currentHost = _v6Host(entry.url);
    _trace('start url=${entry.url} host=$currentHost force=$force');
    // A literal inside ULA / link-local space only answers while the local
    // resolver or tunnel is up, so it never counts as "still working".
    if (currentHost != null && !_isGlobalV6(currentHost)) {
      _trace('skip non-global current=$currentHost');
    }
    // Still answering on :3000 — keep the working literal, no churn.
    if (currentHost != null &&
        _isGlobalV6(currentHost) &&
        await _probe(currentHost)) {
      _trace('noop healthy=$currentHost');
      return false;
    }

    final host = Uri.parse(kDefaultRelayUrl).host;
    final candidates = await _resolve(host);
    _trace('resolve $host candidates=${candidates.length}');
    for (final addr in candidates) {
      final normalized = addr.trim().toLowerCase();
      if (normalized.isEmpty || normalized == currentHost) continue;
      if (!normalized.contains(':')) continue; // AAAA only
      if (!_isGlobalV6(normalized)) {
        // fake-ip / link-local answers come from the local tunnel, not the
        // relay host — adopting one pins the config to a transient literal.
        _trace('reject non-global=$normalized');
        continue;
      }
      if (await _probe(normalized)) {
        _trace('adopt $normalized old=${entry.url}');
        final changed = await _adopt(prefs, normalized, oldUrl: entry.url);
        _trace('adopted=$changed newUrl=${resolveRelayUrl(prefs)} live=${prefs.netv6LiveUrl}');
        return changed;
      }
      _trace('reject dead=$normalized');
    }
    _trace('exhausted no-change url=${entry.url}');
    return false;
  }

  RelayEntry? _netV6Entry(Preferences prefs) {
    for (final e in prefs.relayHistory) {
      if (relayPresetUrl(e.url) == kNetV6RelayUrl) return e;
      if ((e.label == 'NETV6' || e.label == 'NETv6') &&
          _v6Host(e.url) != null) {
        return e;
      }
    }
    return null;
  }

  Future<bool> _adopt(
    Preferences prefs,
    String addr, {
    required String oldUrl,
  }) async {
    final newUrl = 'http://[$addr]:3000';
    if (newUrl == oldUrl) return false;
    final current = resolveRelayUrl(prefs);
    // Follow the live literal only when the active endpoint was the old
    // NETV6 line. LAN / NET / TUNNEL / custom endpoints stay put.
    final follow = current == oldUrl;
    await prefs.addRelayHistory(newUrl, label: 'NETV6');
    await prefs.removeRelayHistory(oldUrl);
    // Collapse any other NETV6-labeled literals onto the live one.
    for (final e in prefs.relayHistory.toList()) {
      if (e.url == newUrl) continue;
      final isNetV6Line =
          relayPresetUrl(e.url) == kNetV6RelayUrl ||
          e.label == 'NETV6' ||
          e.label == 'NETv6';
      if (isNetV6Line) await prefs.removeRelayHistory(e.url);
    }
    // Remember the live literal so ensureSeeds does not re-seed the
    // frozen (now stale) preset on the next boot.
    await prefs.setNetV6LiveUrl(newUrl);
    if (follow) {
      await prefs.setRelayUrl(newUrl);
    }
    return true;
  }

  /// True for IPv6 literals that reach the relay from an arbitrary network.
  ///
  /// ULA (`fc00::/7`), link-local (`fe80::/10`), loopback and unspecified
  /// addresses only answer behind the device's own resolver or tunnel — a
  /// fake-ip such as `fc00::4` would be adopted and then die with the proxy.
  static bool _isGlobalV6(String address) {
    if (address == '::1' || address == '::') return false;
    final first = int.tryParse(address.split(':').first, radix: 16);
    if (first == null || first == 0) return false;
    if (first & 0xfe00 == 0xfc00) return false; // unique-local fc00::/7
    if (first & 0xffc0 == 0xfe80) return false; // link-local fe80::/10
    return true;
  }

  /// IPv6 host of an `http://[...]:3000` URL, else null.
  static String? _v6Host(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    if (uri.scheme != 'http' || uri.port != 3000) return null;
    final host = uri.host;
    if (!host.contains(':')) return null;
    return host.toLowerCase();
  }
}

Future<bool> _defaultProbe(String address) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
      // /health returns 200 while the process is up.
      validateStatus: (code) => code != null && code < 500,
    ),
  );
  try {
    final r = await dio.get<Object?>('http://[$address]:3000/health');
    return r.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    dio.close(force: true);
  }
}

Future<List<String>> _defaultResolve(String host) async {
  final addrs = <String>[];
  // LAN resolver first: at home the router / Cloudflare answer the live
  // AAAA without depending on DoH reachability.
  try {
    final list = await InternetAddress.lookup(
      host,
      type: InternetAddressType.IPv6,
    );
    for (final a in list) {
      if (a.address.contains(':')) addrs.add(a.address);
    }
  } catch (_) {
    // Cellular often cannot resolve an AAAA-only name — DoH below.
  }
  addrs.addAll(await _dohAaaa(host, 'https://1.1.1.1/dns-query'));
  addrs.addAll(await _dohAaaa(host, 'https://223.5.5.5/resolve'));
  return addrs.toList();
}

Future<List<String>> _dohAaaa(String host, String endpoint) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
    ),
  );
  try {
    final r = await dio.get<dynamic>(
      endpoint,
      queryParameters: {'name': host, 'type': 'AAAA'},
      options: Options(headers: {'accept': 'application/dns-json'}),
    );
    final data = r.data;
    final answers = data is Map ? data['Answer'] : null;
    final out = <String>[];
    if (answers is List) {
      for (final a in answers) {
        if (a is Map && (a['type']?.toString() == '28')) {
          final d = a['data'];
          if (d is String && d.contains(':')) out.add(d.trim().toLowerCase());
        }
      }
    }
    return out;
  } catch (_) {
    return const [];
  } finally {
    dio.close(force: true);
  }
}
