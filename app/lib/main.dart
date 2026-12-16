import 'dart:async';

import 'package:app/config/dependencies.dart';
import 'package:app/data/local/boxes.dart';
import 'package:app/data/mesh/mesh_sync_service.dart';
import 'package:app/data/platform/android_bridge.dart';
import 'package:app/data/push/fcm_service.dart';
import 'package:app/data/push/push_routing.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/preferences/task_dismissal_store.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_fallback.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/owner_identity_bridge.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/pairing/deeplink.dart';
import 'package:flutter/services.dart';
import 'package:app/ui/home/viewmodels/home_viewmodel.dart';
import 'package:app/routing/app_router.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:provider/provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Plan 31 — open the v2 SSOT boxes + WIPE the volatile runtime box BEFORE
  // anything subscribes (#3 / Risk 2).
  await LocalBoxes.init();
  await setupDependencies();
  // Eagerly construct the SSOT writer so it's consuming the channel from boot
  // (messages can arrive before the chat screen mounts).
  injector.get<SyncService>();
  // Plan 72-C — start consuming confirm requests + wire the native
  // decision callback before the first frame can draw.
  injector.get<BackgroundConfirmBridge>().listen();
  // Plan/36 — FCM client. Android-only; failure is non-fatal (app runs
  // without push). Must run after LocalBoxes.init (device box) and after
  // ConnectionManager is registered.
  try {
    await injector.get<FcmService>().init();
  } catch (e) {
    debugPrint('[fcm] init skipped: $e');
  }
  runApp(const RemotePiApp());
}

class RemotePiApp extends StatefulWidget {
  const RemotePiApp({super.key});

  @override
  State<RemotePiApp> createState() => _RemotePiAppState();
}

class _RemotePiAppState extends State<RemotePiApp> with WidgetsBindingObserver {
  late final _router = buildRouter(
    injector.get<PairingStorage>(),
    injector.get<ConnectionManager>(),
    injector.get<Preferences>(),
    injector.get<OwnerIdentityBridge>(),
    injector.get<MeshSyncService>(),
  );

  static const _intentCh = MethodChannel('remotepi/intent');
  bool _deeplinkBusy = false;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _connDebounce;
  StreamSubscription<PushSessionTarget>? _fcmSub;
  bool _pushBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _intentCh.setMethodCallHandler((call) async {
      if (call.method == 'onNewTarget') {
        // ignore: unawaited_futures
        _runDeeplink();
      }
      return null;
    });
    // ignore: unawaited_futures
    _runDeeplink();
    // Plan/36 — FCM tap to session (background/terminated).
    final fcm = injector.get<FcmService>();
    _fcmSub = fcm.openTargets.listen((target) {
      // ignore: unawaited_futures
      _openPushTarget(target);
    });
    // Cold-start tap: consume after the first frame so HomeViewModel exists.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final initial = fcm.takeInitialTarget();
      if (initial != null) {
        // ignore: unawaited_futures
        _openPushTarget(initial);
      }
    });
    // Plan 123 — network change (WiFi ↔ cellular / LAN enter): redo the
    // relay walk instead of waiting out the supervisor backoff. The walk
    // itself no-ops while Online / NoPeer / mid-dial. Debounce 800 ms:
    // Android often emits two events for one switch.
    _connSub = Connectivity().onConnectivityChanged.listen((_) {
      _connDebounce?.cancel();
      _connDebounce = Timer(const Duration(milliseconds: 800), () {
        // ignore: unawaited_futures
        requestRelayRewalkNow(
          injector.get<ConnectionManager>(),
          injector.get<Preferences>(),
        );
      });
    });
  }

  /// Plan/36 — open the session a push notification pointed at.
  /// Mirrors `_runDeeplink` select/nav (pref + SessionSelection + /chat)
  /// without the URL-deeplink bootstrap loop. Unresolvable room already
  /// filtered by FcmService; empty target never reaches here.
  Future<void> _openPushTarget(PushSessionTarget target) async {
    if (_pushBusy) return;
    _pushBusy = true;
    try {
      debugPrint(
        'PUSH open epk=${target.epk} room=${target.roomId} title=${target.displayName}',
      );
      await injector.get<HomeViewModel>().openSession(
        target.epk,
        roomId: target.roomId,
      );
      injector.get<SessionSelection>().select(
        target.epk,
        target.roomId,
        target.displayName,
        target.displayName,
        false,
      );
      // Wait for the router to leave boot/onboarding (paired cold-start).
      for (var i = 0; i < 60; i++) {
        await Future.delayed(const Duration(milliseconds: 500));
        var p = '';
        try {
          p = _router.routerDelegate.currentConfiguration.uri.path;
        } catch (_) {
          continue;
        }
        if (p == '/boot' || p == '/sync-required' || p == '/onboarding') {
          continue;
        }
        if (p == '/chat') {
          // Same stale-room trap as the deeplink: drop to /home first.
          _router.go('/home');
          await Future.delayed(const Duration(milliseconds: 120));
        }
        _router.go(
          '/chat',
          extra: {
            'title': target.displayName,
            'device': target.displayName,
            'online': false,
          },
        );
        debugPrint('PUSH nav ok from $p');
        return;
      }
      debugPrint('PUSH nav timeout; staying put');
    } catch (e) {
      debugPrint('PUSH open err $e');
    } finally {
      _pushBusy = false;
    }
  }

  Future<void> _runDeeplink() async {
    if (_deeplinkBusy) return;
    _deeplinkBusy = true;
    try {
      await handleDeeplinkTarget(
        takeTarget: () => _intentCh.invokeMethod<String>('takeTarget'),
        listPeers: () => injector.get<PairingStorage>().listPeers(),
        loadRooms: (epk) => injector.get<PairingStorage>().loadRooms(epk),
        onSelect: (m) async {
          debugPrint('DEEPLINK select epk=${m.epk} room=${m.roomId}');
          // ChatViewModel._bootstrap binds to Preferences.selectedPeerEpk,
          // NOT SessionSelection — Home._open goes through openSession()
          // which writes the pref + switches the conn room. The deeplink
          // must do the same or the fresh ChatPage rebinds to the stale
          // peer and the UI keeps showing the old chat.
          await injector.get<HomeViewModel>().openSession(
            m.epk,
            roomId: m.roomId,
          );
          injector.get<SessionSelection>().select(
            m.epk,
            m.roomId,
            m.title,
            m.device,
            false,
          );
          var chatOk = false;
          var lastBootFix = 0;
          for (var i = 0; i < 240; i++) {
            await Future.delayed(const Duration(milliseconds: 500));
            var p = '';
            try {
              p = _router.routerDelegate.currentConfiguration.uri.path;
            } catch (_) {
              continue;
            }
            if (p == '/boot' || p == '/sync-required' || p == '/onboarding') {
              final now = DateTime.now().millisecondsSinceEpoch;
              if (now - lastBootFix > 4000) {
                lastBootFix = now;
                debugPrint('DEEPLINK bootfix at $p');
                try {
                  final r = await injector.get<OwnerIdentityBridge>().boot();
                  debugPrint('DEEPLINK bootfix r=${r.runtimeType}');
                  if (r is! SyncUnavailableResult) {
                    final b = PairingBootRef.boot;
                    if (b != null) {
                      await (b as dynamic).load(
                        injector.get<PairingStorage>(),
                        injector.get<ConnectionManager>(),
                        injector.get<Preferences>(),
                        injector.get<OwnerIdentityBridge>(),
                        injector.get<MeshSyncService>(),
                      );
                    }
                    _router.go('/boot');
                  }
                } catch (e) {
                  debugPrint('DEEPLINK bootfix err $e');
                }
              }
              continue;
            }
            debugPrint('DEEPLINK nav from $p try$i');
            if (p == '/chat') {
              // Already inside a chat — go() to the same path is a no-op
              // (and replace() does not rebuild either), leaving the stale
              // room on screen. Drop to /home first so the next go() builds
              // a fresh ChatPage bound to the newly selected room.
              _router.go('/home');
              await Future.delayed(const Duration(milliseconds: 120));
            }
            _router.go(
              '/chat',
              extra: {'title': m.title, 'device': m.device, 'online': false},
            );
            for (var k = 1; k <= 6; k++) {
              await Future.delayed(const Duration(milliseconds: 60));
              var q = '';
              try {
                q = _router.routerDelegate.currentConfiguration.uri.path;
              } catch (_) {}
              if (k == 1 || k == 6 || q == '/chat') {
                debugPrint('DEEPLINK g$k q=$q');
              }
              if (q == '/chat') {
                chatOk = true;
                break;
              }
            }
            if (chatOk) break;
            _router.push(
              '/chat',
              extra: {'title': m.title, 'device': m.device, 'online': false},
            );
            for (var k = 1; k <= 6; k++) {
              await Future.delayed(const Duration(milliseconds: 60));
              var q = '';
              try {
                q = _router.routerDelegate.currentConfiguration.uri.path;
              } catch (_) {}
              if (k == 1 || k == 6 || q == '/chat') {
                debugPrint('DEEPLINK k$k q=$q');
              }
              if (q == '/chat') {
                chatOk = true;
                break;
              }
            }
            if (chatOk) break;
          }
          debugPrint('DEEPLINK done ok=$chatOk');
        },
      );
    } catch (_) {
    } finally {
      _deeplinkBusy = false;
    }
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _connDebounce?.cancel();
    _fcmSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    disposeDependencies();
    super.dispose();
  }

  /// Plan 24 — keep the mesh poll timer aligned with the app's
  /// foreground lifecycle. Polling runs ONLY while resumed; in
  /// inactive/paused/hidden/detached we cancel so we don't drain the
  /// battery (and we'll resync via `pullOnDemand` on the next resume +
  /// boot path).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final meshSync = injector.get<MeshSyncService>();
    // Plan 72 — background bridges: the keep-alive service holds the
    // process (and Dart timers) while away; shade notifications take over
    // from the in-app confirm sheet off-foreground. `inactive` is a
    // transient state (shade/app-switcher) — timers pause but nothing new
    // starts.
    final bgConfirm = injector.get<BackgroundConfirmBridge>();
    final bgMessage = injector.get<BackgroundMessageBridge>();
    // LOCAL(20261214-126): SyncService keeps its own foreground flag so the
    // background-message guard can tell "open room" from "user is looking".
    final sync = injector.get<SyncService>();
    switch (state) {
      case AppLifecycleState.resumed:
        meshSync.startPolling();
        // ignore: unawaited_futures
        meshSync.pullOnDemand();
        bgConfirm.setForeground(true);
        bgMessage.setForeground(true);
        sync.setUiForeground(true);
        // ignore: unawaited_futures
        KeepAliveService.stop();
        // Plan 123 — the network may have changed while away (home WiFi
        // ↔ cellular): redo the relay walk now instead of waiting out
        // the rewalk backoff.
        // ignore: unawaited_futures
        requestRelayRewalkNow(
          injector.get<ConnectionManager>(),
          injector.get<Preferences>(),
        );
      case AppLifecycleState.inactive:
        meshSync.stopPolling();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        meshSync.stopPolling();
        bgConfirm.setForeground(false);
        bgMessage.setForeground(false);
        sync.setUiForeground(false);
        // ignore: unawaited_futures
        KeepAliveService.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<Preferences>.value(
          value: injector.get<Preferences>(),
        ),
        Provider<TaskDismissalStore>.value(
          value: injector.get<TaskDismissalStore>(),
        ),
        ChangeNotifierProvider<SessionSelection>.value(
          value: injector.get<SessionSelection>(),
        ),
        // Shell layout state — lets the adaptive shell collapse the split
        // into a single centered pane on zero-state Home (no Pi / empty).
        ChangeNotifierProvider<ShellLayout>.value(
          value: injector.get<ShellLayout>(),
        ),
      ],
      // Theme is reactive: toggling the mode in Settings notifies
      // [Preferences] → this Consumer rebuilds → MaterialApp swaps theme.
      child: Consumer<Preferences>(
        builder: (context, prefs, _) => MaterialApp.router(
          title: 'Remote Pi',
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: prefs.themeMode,
          // Language override — null follows the system locale;
          // 'en' / 'zh' pin the UI language from Settings > Display.
          locale: prefs.localeOverride == null
              ? null
              : Locale(prefs.localeOverride!),
          routerConfig: _router,
          debugShowCheckedModeBanner: false,
          // i18n — en is the template locale; zh (简体中文) rides along.
          // Resolution follows the SYSTEM locale (basicLocaleListResolution);
          // a manual language picker can slot in as a `locale:` override later.
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en'), Locale('zh')],
          // Issue #114 — user-chosen text size. Applied here rather than by
          // scaling `AppTypography`'s base sizes so the many per-widget
          // `copyWith(fontSize: …)` overrides scale too. `TextScaler.linear`
          // REPLACES the platform scaler, which is deliberate: Flutter can't
          // read iOS's per-app Text Size anyway (it only reads the global
          // accessibility setting), so honoring both would compound them.
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: prefs.fontScale.factor,
            maxScaleFactor: prefs.fontScale.factor,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}
