// Plan/123 — NETV6 auto-tracking, real-device verification harness.
//
// Standalone Flutter entrypoint (its own `main()`), built with:
//
//   GETNET=1 W4_APP_ID=work.jacobmoura.remotepi.plan123netv6 \
//     BUILD_TARGET=lib/perf/netv6_probe.dart \
//     BUILD_DART_DEFINE=NETV6_TRACE=true \
//     scripts/docker-build-apk-patched.sh profile
//
// It prints JSON lines to logcat under `[netv6probe]`; the tracker itself
// narrates its branches under `[netv6]` (only when NETV6_TRACE is defined).
//
// Scenario A — healthy literal: the frozen preset AAAA still answers :3000,
//   so `refresh` must be a no-op (returns false, URL untouched).
// Scenario B — prefix rotation: seed a dead literal in the NETV6 slot, then
//   force a refresh; the tracker must resolve the live AAAA, adopt it, and
//   follow it into the active relay URL.
// Scenario C — throttle: an immediate second (non-forced) refresh must bail
//   out without touching the network.

import 'dart:async';
import 'dart:convert';

import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/netv6_tracker.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:flutter/widgets.dart';

/// AAAA inside the retired /64 — routable-looking, never answers.
const String _kDeadNetV6 = 'http://[2408:8215:501b:1510::99]:3000';

/// AAAA inside the /64 the relay actually lives in today (answers :3000 from
/// the test device when its VPN is off). Scenario A seeds this one so the
/// `noop healthy` branch can be observed.
const String _kLiveNetV6 = 'http://[2408:8214:501c:6c40::11]:3000';

void _emit(String event, Map<String, Object?> data) {
  final payload = <String, Object?>{'event': event, ...data};
  // ignore: avoid_print
  print('[netv6probe] ${jsonEncode(payload)}');
}

List<Map<String, Object?>> _history(Preferences prefs) => prefs.relayHistory
    .map((e) => <String, Object?>{'url': e.url, 'label': e.label})
    .toList();

Map<String, Object?> _snapshot(Preferences prefs) => <String, Object?>{
  'relayUrl': resolveRelayUrl(prefs),
  'liveUrl': prefs.netv6LiveUrl,
  'history': _history(prefs),
};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  await Future<void>.delayed(const Duration(milliseconds: 400));

  final prefs = Preferences();
  await prefs.load();
  NetV6Tracker.resetThrottleForTest();

  _emit('boot', <String, Object?>{'preset': kNetV6RelayUrl, ..._snapshot(prefs)});

  await _scenarioHealthyNoop(prefs);
  await _scenarioRotation(prefs);

  _emit('done', <String, Object?>{..._snapshot(prefs)});
}

Future<void> _scenarioHealthyNoop(Preferences prefs) async {
  // Point the active endpoint at the prefix the relay actually answers on so
  // the health probe succeeds and `refresh` takes the `noop healthy` early
  // return. A NETV6 history entry is required as well, otherwise `refresh`
  // bails out on `no-entry` before it ever probes.
  await prefs.addRelayHistory(_kLiveNetV6, label: 'NETV6');
  await prefs.setNetV6LiveUrl(_kLiveNetV6);
  await prefs.setRelayUrl(_kLiveNetV6);
  _emit('A-seed', <String, Object?>{'live': _kLiveNetV6, ..._snapshot(prefs)});

  final sw = Stopwatch()..start();
  final changed = await NetV6Tracker.instance.refresh(prefs, force: true);
  _emit('A-healthy-noop', <String, Object?>{
    'changed': changed,
    'elapsedMs': sw.elapsedMilliseconds,
    ..._snapshot(prefs),
  });
}

Future<void> _scenarioRotation(Preferences prefs) async {
  await prefs.removeRelayHistory(_kLiveNetV6);
  await prefs.addRelayHistory(_kDeadNetV6, label: 'NETV6');
  await prefs.setNetV6LiveUrl(_kDeadNetV6);
  await prefs.setRelayUrl(_kDeadNetV6);
  _emit('B-seed', <String, Object?>{'dead': _kDeadNetV6, ..._snapshot(prefs)});

  final sw = Stopwatch()..start();
  final changed = await NetV6Tracker.instance.refresh(prefs, force: true);
  _emit('B-rotation', <String, Object?>{
    'changed': changed,
    'elapsedMs': sw.elapsedMilliseconds,
    ..._snapshot(prefs),
  });

  final sw2 = Stopwatch()..start();
  final again = await NetV6Tracker.instance.refresh(prefs);
  _emit('C-throttle', <String, Object?>{
    'changed': again,
    'elapsedMs': sw2.elapsedMilliseconds,
  });
}
