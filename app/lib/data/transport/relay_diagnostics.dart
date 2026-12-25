import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Result of probing a relay's `/health` endpoint.
class RelayProbeResult {
  final String url;
  final bool ok;
  final int? latencyMs;
  final int? statusCode;
  final String? error;

  const RelayProbeResult({
    required this.url,
    required this.ok,
    this.latencyMs,
    this.statusCode,
    this.error,
  });
}

/// Resolve the health URL for a relay base URL.
Uri relayHealthUri(String relayUrl) {
  final uri = Uri.parse(relayUrl.trim());
  return Uri(
    scheme: uri.scheme,
    userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: '/health',
  );
}

String _shortError(Object e) {
  if (e is TimeoutException) return 'timeout';
  if (e is SocketException) return e.message;
  if (e is HandshakeException) return 'TLS handshake failed';
  final text = e.toString();
  return text.length > 120 ? text.substring(0, 120) : text;
}

/// Probe one relay by requesting `GET /health` and checking for JSON status ok.
Future<RelayProbeResult> probeRelay(
  String relayUrl, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final url = relayUrl.trim();
  final sw = Stopwatch()..start();
  HttpClient? client;
  try {
    final healthUri = relayHealthUri(url);
    client = HttpClient()..connectionTimeout = timeout;
    final request = await client.getUrl(healthUri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    sw.stop();

    var ok = response.statusCode == 200;
    if (ok) {
      try {
        final decoded = jsonDecode(body);
        ok = decoded is Map && decoded['status'] == 'ok';
      } catch (_) {
        ok = false;
      }
    }
    return RelayProbeResult(
      url: url,
      ok: ok,
      latencyMs: sw.elapsedMilliseconds,
      statusCode: response.statusCode,
      error: ok
          ? null
          : response.statusCode == 200
              ? 'invalid health response'
              : 'HTTP ${response.statusCode}',
    );
  } on TimeoutException {
    sw.stop();
    return RelayProbeResult(
      url: url,
      ok: false,
      latencyMs: sw.elapsedMilliseconds,
      error: 'timeout',
    );
  } catch (e) {
    sw.stop();
    return RelayProbeResult(
      url: url,
      ok: false,
      latencyMs: sw.elapsedMilliseconds,
      error: _shortError(e),
    );
  } finally {
    client?.close(force: true);
  }
}

/// Probe a list of relay URLs in parallel, deduplicating identical URLs.
Future<List<RelayProbeResult>> probeRelays(
  Iterable<String> urls, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final seen = <String>{};
  final unique = <String>[];
  for (final raw in urls) {
    final url = raw.trim();
    if (url.isEmpty) continue;
    if (seen.add(url)) unique.add(url);
  }
  return Future.wait(unique.map((u) => probeRelay(u, timeout: timeout)));
}
