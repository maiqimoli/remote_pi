import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:flutter/services.dart';

// youjia hub:LAN IPv4(WiFi 下走这个)+ 公网 v6 域名(蜂窝下走这个)
const kCandidates = <String>[
  'http://192.168.31.201:18789/',
  'http://youjia.clawedu.xin:18789/',
  'http://[2408:8215:5014:de70::c8]:18789/',  // v6 literal fallback
];

String hubLabel(String u) {
  if (u == kCandidates[0]) return 'LAN';
  if (u == kCandidates[1]) return 'NET';
  return 'NETv6';
}
const kAuthUser = 'moli';
// 编译期注入: flutter build apk --release --dart-define=HUB_TOKEN=xxxx
const kAuthPass = String.fromEnvironment('HUB_TOKEN');

Future<String?> pickHub() async {
  for (final u in kCandidates) {
    try {
      final r = await http
          .get(Uri.parse(u).replace(queryParameters: {'t': kAuthPass}))
          .timeout(const Duration(seconds: 5));
      if (r.statusCode == 200) return u;
    } catch (_) {}
  }
  return null;
}

String _auth() =>
    'Basic ${base64Encode(utf8.encode('$kAuthUser:$kAuthPass'))}';

void main() => runApp(const UsageApp());

class UsageApp extends StatelessWidget {
  const UsageApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Token看板',
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          colorSchemeSeed: const Color(0xFF7aa2f7),
        ),
        home: const HubPage(),
      );
}

class HubPage extends StatefulWidget {
  const HubPage({super.key});
  @override
  State<HubPage> createState() => _HubPageState();
}

class _HubPageState extends State<HubPage> with WidgetsBindingObserver {
  WebViewController? _c;

  Future<void> _launchRemotePi(String cwd) async {
    try {
      const ch = MethodChannel('usageview/native');
      final ok = await ch.invokeMethod('launchApp', cwd);
      debugPrint('LAUNCH_RESULT ' + ok.toString());
      if (ok != true) {
        try {
          await _c?.runJavaScript("if(window.__piToast)__piToast('手机未安装 remote-pi App')");
        } catch (_) {}
      }
    } catch (_) {}
  }

  bool _booting = true;
  String? _error;
  String? _activeUrl;

  @override
  Timer? _tick;
  String _clock = '';

  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clock = _nowStr();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _clock = _nowStr());
    });
    _boot();
  }

  @override
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Dashboard freshness: a resumed WebView may hold a page loaded days
    // ago; reload so the HTML (not just the 60s data poll) reflects the
    // current server UI.
    if (state == AppLifecycleState.resumed) {
      try { _c?.reload(); } catch (_) {}
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  String _nowStr() {
    final n = DateTime.now();
    return n.hour.toString().padLeft(2, '0') + ':' + n.minute.toString().padLeft(2, '0') + ':' + n.second.toString().padLeft(2, '0');
  }

  Future<void> _boot() async {
    setState(() {
      _booting = true;
      _error = null;
    });
    final url = await pickHub();
    if (url == null) {
      setState(() {
        _booting = false;
        _error = '面板不可达\n\nWiFi 请确认 youjia 在线\n蜂窝需要开启数据并确认 v6 可用';
      });
      return;
    }
    _activeUrl = url;
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF12141a))
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _booting = false);
        },
        onWebResourceError: (e) {
          if (mounted && _booting && (e.isForMainFrame ?? true)) {
            setState(() {
              _booting = false;
              _error = '加载失败: ${e.description ?? e.errorType}';
            });
          }
        },
      ))
      ..addJavaScriptChannel('AppLaunch', onMessageReceived: (JavaScriptMessage m) { debugPrint('APPLAUNCH_MSG ' + m.message); _launchRemotePi(m.message); })
      ..setOnJavaScriptAlertDialog((JavaScriptAlertDialogRequest request) async {})
      ..loadRequest(Uri.parse(url).replace(queryParameters: {'t': kAuthPass}), headers: {'Authorization': _auth()});
    setState(() => _c = c);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Row(children: [
            Expanded(child: Text('Token看板 · ' + hubLabel(_activeUrl ?? kCandidates[0]), overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            Text(_clock, style: const TextStyle(fontSize: 13, color: Colors.white54)),
          ]),
          actions: [
            IconButton(
              tooltip: '设置',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () async {
                try {
                  await _c?.runJavaScript('openSheet()');
                } catch (_) {}
              },
            ),
            IconButton(
              tooltip: '刷新页面',
              icon: const Icon(Icons.refresh),
              onPressed: () async {
                if (_c != null) {
                  await _c!.reload();
                } else {
                  _boot();
                }
              },
            ),
            IconButton(
              tooltip: '切换 LAN/NET/NETv6 地址',
              icon: const Icon(Icons.swap_horiz),
              onPressed: () async {
                final i = kCandidates.indexOf(_activeUrl ?? kCandidates[0]);
                final other = kCandidates[(i < 0 ? 0 : i + 1) % kCandidates.length];
                if (_c != null) {
                  setState(() {
                    _activeUrl = other;
                    _booting = true;
                    _error = null;
                  });
                  try {
                    await _c!.loadRequest(Uri.parse(other).replace(queryParameters: {'t': kAuthPass}),
                        headers: {'Authorization': _auth()});
                  } catch (_) {
                    if (mounted) setState(() => _booting = false);
                  }
                }
              },
            ),
          ],
        ),
        body:             _c == null
            ? Center(
                child: _error != null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 16),
                          FilledButton(onPressed: _boot, child: const Text('重试')),
                        ],
                      )
                    : const CircularProgressIndicator(),
              )
            : Stack(
                children: [
                  WebViewWidget(controller: _c!),
                  if (_booting)
                    const Center(child: CircularProgressIndicator()),
                ],
              ),
                  );
}
