import 'dart:convert';
import '../mui_finders.dart';

import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/chat/widgets/image_bubble.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// 2×1 PNG, so we can exercise the codec and the contain preview.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAEUlEQVQI12P8z8Dwn4GBgQEADQUCAPAWeDYAAAAASUVORK5CYII=';

void main() {
  Future<void> pump(
    WidgetTester tester,
    MessageImage image, {
    String caption = '',
    Locale locale = const Locale('en'),
    ScrollController? scroll,
    bool isFailed = false,
  }) {
    final bubble = Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: ImageBubble(image: image, caption: caption, isFailed: isFailed),
      ),
    );
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        home: Scaffold(
          body: scroll == null
              ? Center(child: bubble)
              : ListView(
                  controller: scroll,
                  children: [
                    const SizedBox(height: 600),
                    bubble,
                    const SizedBox(height: 900),
                  ],
                ),
        ),
      ),
    );
  }

  testWidgets('named image is a compact link with an independent caption', (
    tester,
  ) async {
    final scroll = ScrollController(initialScrollOffset: 525);
    addTearDown(scroll.dispose);
    const name = 'chosen photo.png';
    await pump(
      tester,
      const MessageImage(data: _png, mime: 'image/png', filename: name),
      caption: 'a kitten',
      scroll: scroll,
    );
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(find.text(name), findsOneWidget);
    expect(find.text('a kitten'), findsOneWidget);
    expect(tester.getSize(find.byType(ImageBubble)).height, lessThan(100));
    await tester.tap(find.text('a kitten'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    final viewer = find.byType(InteractiveViewer);
    final previewImage = find.descendant(
      of: viewer,
      matching: find.byType(Image),
    );
    expect(tester.widget<Image>(previewImage).fit, BoxFit.contain);
    expect(tester.getSize(previewImage), tester.getSize(viewer));
    final center = tester.getCenter(viewer);
    final before = tester.getTopLeft(previewImage);
    final one = await tester.startGesture(center - const Offset(40, 0));
    final two = await tester.startGesture(center + const Offset(40, 0));
    await one.moveTo(center - const Offset(140, 0));
    await two.moveTo(center + const Offset(140, 0));
    await tester.pump();
    expect(tester.getTopLeft(previewImage).dx, lessThan(before.dx));
    await two.up();
    await one.up();

    await tester.tap(muiTooltip('Close'));
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
    expect(scroll.offset, 525);
    expect(find.text('a kitten'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (locale, label) in [
    (const Locale('en'), 'Image'),
    (const Locale('zh'), '图片'),
  ]) {
    testWidgets('unnamed $locale image opens and system Back closes', (
      tester,
    ) async {
      await pump(
        tester,
        const MessageImage(data: _png, mime: 'image/png'),
        locale: locale,
      );
      expect(find.byType(Text), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text(label), findsOneWidget);
    });
  }

  testWidgets(
    'long filename ellipsizes but retains its semantic label and failure border',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final name = '${'非常长的原图文件名' * 12}.png';
      await pump(
        tester,
        MessageImage(data: _png, mime: 'image/png', filename: name),
        isFailed: true,
      );
      final filename = tester.widget<Text>(find.text(name));
      expect(filename.maxLines, 1);
      expect(filename.overflow, TextOverflow.ellipsis);
      expect(find.bySemanticsLabel(name), findsOneWidget);
      final card = tester.widget<Material>(
        find.descendant(
          of: find.byType(ImageBubble),
          matching: find.byType(Material),
        ),
      );
      expect(
        (card.shape! as RoundedRectangleBorder).side.style,
        BorderStyle.solid,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  for (final (description, data) in [
    ('bad base64', 'not valid base64 !!'),
    ('bad image bytes', 'AAAA'),
  ]) {
    testWidgets('$description shows a placeholder only after tapping', (
      tester,
    ) async {
      await pump(tester, MessageImage(data: data, mime: 'image/png'));
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      await tester.tap(find.text('Image'));
      await tester.pumpAndSettle();
      final broken = find.byIcon(Icons.broken_image_outlined);
      if (description == 'bad image bytes' && broken.evaluate().isEmpty) {
        await tester.runAsync(() async {
          await precacheImage(
            MemoryImage(base64Decode(data)),
            tester.element(find.byType(InteractiveViewer)),
            onError: (_, _) {},
          );
        });
        await tester.pumpAndSettle();
      }
      expect(broken, findsOneWidget);
      expect(find.text('Image failed to load'), findsOneWidget);
      await tester.tap(muiTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Image'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
