import 'dart:async';

import 'package:app/data/platform/android_bridge.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plan 126 #6 — background message notifications. The bridge owns the
/// policy (background + other room); the platform side only paints, so the
/// whole contract is "which messages reach the channel, and with what id".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('remotepi/message');
  late List<MethodCall> calls;
  late StreamController<BackgroundAgentMessage> messages;
  late BackgroundMessageBridge bridge;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
    messages = StreamController<BackgroundAgentMessage>.broadcast();
    bridge = BackgroundMessageBridge(messages.stream);
  });

  tearDown(() async {
    bridge.dispose();
    await messages.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  BackgroundAgentMessage msg(String room, String preview) =>
      BackgroundAgentMessage(epk: 'epk1', room: room, preview: preview);

  test('foreground messages stay in the app', () async {
    bridge.setForeground(true);
    messages.add(msg('main', 'hello'));
    await pumpEventQueue();
    expect(calls, isEmpty);
  });

  test('background message posts one notification per room', () async {
    bridge.setForeground(false);
    messages.add(msg('main', 'hello'));
    await pumpEventQueue();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'show');
    expect(calls.single.arguments, {
      'id': 'epk1:main',
      'title': null,
      'message': 'hello',
      'cwd': null,
    });

    // A second message replaces the same room sheet instead of stacking.
    messages.add(msg('main', 'hello again'));
    await pumpEventQueue();
    expect(calls, hasLength(2));
    expect((calls.last.arguments as Map)['id'], 'epk1:main');
    expect((calls.last.arguments as Map)['message'], 'hello again');

    // Different room → different id.
    messages.add(msg('side', 'other room'));
    await pumpEventQueue();
    expect((calls.last.arguments as Map)['id'], 'epk1:side');
  });

  test('the tap carries the room cwd when one is known', () async {
    bridge.dispose();
    bridge = BackgroundMessageBridge(
      messages.stream,
      resolveCwd: (epk, room) async => '/work/$room',
    );
    bridge.setForeground(false);
    messages.add(msg('main', 'hello'));
    await pumpEventQueue();

    expect(calls, hasLength(1));
    expect((calls.single.arguments as Map)['cwd'], '/work/main');
  });

  test('an unreadable cwd still posts, the tap just opens the app', () async {
    bridge.dispose();
    bridge = BackgroundMessageBridge(
      messages.stream,
      resolveCwd: (epk, room) async {
        throw StateError('boom');
      },
    );
    bridge.setForeground(false);
    messages.add(msg('main', 'hello'));
    await pumpEventQueue();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'show');
    expect((calls.single.arguments as Map)['cwd'], isNull);
  });

  test('foregrounding the app stops the shade', () async {
    bridge.setForeground(false);
    messages.add(msg('main', 'hi'));
    await pumpEventQueue();
    expect(calls, hasLength(1));

    bridge.setForeground(true);
    messages.add(msg('main', 'hi again'));
    await pumpEventQueue();
    expect(calls, hasLength(1));
  });
}
