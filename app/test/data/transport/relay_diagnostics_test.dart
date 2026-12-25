import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/data/transport/relay_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

Future<HttpServer> _serve(
  Future<void> Function(HttpRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    try {
      await handler(req);
    } catch (_) {
      // The timeout test intentionally leaves a request unanswered.
    }
  });
  return server;
}

void main() {
  test('relayHealthUri always points at /health on the relay origin', () {
    expect(
      relayHealthUri('https://relay.clawedu.xin:8443').toString(),
      'https://relay.clawedu.xin:8443/health',
    );
    expect(
      relayHealthUri('http://192.168.31.11:3000/').toString(),
      'http://192.168.31.11:3000/health',
    );
    expect(
      relayHealthUri('https://example.com/foo/bar?x=1#frag').toString(),
      'https://example.com/health',
    );
  });

  test('probeRelay succeeds on 200 with status ok', () async {
    final server = await _serve((req) async {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'status': 'ok'}));
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final result = await probeRelay('http://127.0.0.1:${server.port}');
    expect(result.ok, isTrue);
    expect(result.statusCode, 200);
    expect(result.latencyMs, isNotNull);
    expect(result.error, isNull);
  });

  test('probeRelay reports HTTP failures', () async {
    final server = await _serve((req) async {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final result = await probeRelay('http://127.0.0.1:${server.port}');
    expect(result.ok, isFalse);
    expect(result.statusCode, 503);
    expect(result.error, 'HTTP 503');
  });

  test('probeRelay rejects 200 without status ok', () async {
    final server = await _serve((req) async {
      req.response
        ..statusCode = HttpStatus.ok
        ..write('not json');
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final result = await probeRelay('http://127.0.0.1:${server.port}');
    expect(result.ok, isFalse);
    expect(result.statusCode, 200);
    expect(result.error, 'invalid health response');
  });

  test('probeRelay times out when the relay does not answer', () async {
    final server = await _serve((req) async {
      // Intentionally never respond.
      await Completer<void>().future;
    });
    addTearDown(() => server.close(force: true));

    final result = await probeRelay(
      'http://127.0.0.1:${server.port}',
      timeout: const Duration(milliseconds: 150),
    );
    expect(result.ok, isFalse);
    expect(result.error, 'timeout');
  });

  test('probeRelays deduplicates URLs and probes in parallel', () async {
    var hits = 0;
    final server = await _serve((req) async {
      hits++;
      req.response
        ..statusCode = HttpStatus.ok
        ..write(jsonEncode({'status': 'ok'}));
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final base = 'http://127.0.0.1:${server.port}';
    final results = await probeRelays([base, base, '  ']);
    expect(results, hasLength(1));
    expect(results.single.ok, isTrue);
    expect(hits, 1);
  });
}
