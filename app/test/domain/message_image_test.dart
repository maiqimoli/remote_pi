import 'package:app/domain/session_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('safeFilename keeps the basename from either path separator', () {
    expect(
      MessageImage.safeFilename(r'C:\private/photos\Holiday.Pic.PNG'),
      'Holiday.Pic.PNG',
    );
  });

  test('safeFilename rejects missing or unsafe basenames', () {
    for (final name in <String?>[
      null,
      '  ',
      '/photos/',
      '/photos/.',
      '/photos/..',
      'line\nbreak.png',
      'hidden\u202Ename.png',
    ]) {
      expect(MessageImage.safeFilename(name), isNull, reason: '$name');
    }
  });

  test(
    'filename participates in image equality without changing the bytes',
    () {
      const named = MessageImage(
        data: 'QUJD',
        mime: 'image/png',
        filename: 'a',
      );
      const same = MessageImage(data: 'QUJD', mime: 'image/png', filename: 'a');
      const unnamed = MessageImage(data: 'QUJD', mime: 'image/png');

      expect(named, same);
      expect(named.hashCode, same.hashCode);
      expect(named, isNot(unnamed));
      expect(unnamed.filename, isNull);
    },
  );
}
