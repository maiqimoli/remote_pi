// Plan/36 — register_push_token control frame shape.
import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('registerPushTokenFrame builds the relay control frame', () {
    final f = registerPushTokenFrame(deviceId: 'dev-1', fcmToken: 'tok-1');
    expect(f, {
      'type': 'register_push_token',
      'device_id': 'dev-1',
      'fcm_token': 'tok-1',
      'platform': 'android',
    });
  });

  test('platform can be overridden', () {
    final f = registerPushTokenFrame(
      deviceId: 'dev-1',
      fcmToken: 'tok-1',
      platform: 'ios',
    );
    expect(f['platform'], 'ios');
  });
}
