import 'package:app/data/sync/unread_store.dart';
import '../mui_finders.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/home/widgets/session_tile.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _peer = PeerRecord(
  remoteEpk: 'peer',
  sessionName: 'Desktop',
  nickname: 'Nickname',
  relayUrl: 'ws://fixture',
  pairedAt: '2026-01-01T00:00:00Z',
);

Future<void> _pump(WidgetTester tester, SessionTile tile) => tester.pumpWidget(
  WidgetsApp(
    color: AppColors.dark.bg,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (context, _, _) => builder(context),
    ),
    home: Align(
      alignment: Alignment.topCenter,
      child: SizedBox(width: double.infinity, child: tile),
    ),
  ),
);

Finder _statusDot() => find.byWidgetPredicate(
  (w) =>
      w is DecoratedBox &&
      w.decoration is BoxDecoration &&
      (w.decoration as BoxDecoration).shape == BoxShape.circle &&
      (w.decoration as BoxDecoration).border == null,
);

void main() {
  testWidgets(
    'density step 5: name, state and full model share a compact line',
    (tester) async {
      const title =
          'A very long session name that is wider than the entire row';
      const model =
          'provider-with-a-long-prefix/extremely-long-model-identifier';
      final nameText = find.text(title);
      final modelText = find.text(model);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final width in [375.0, 280.0, 220.0]) {
        await tester.binding.setSurfaceSize(Size(width, 540));
        await _pump(
          tester,
          SessionTile(
            peer: _peer,
            room: const RoomInfo(
              roomId: 'r',
              startedAt: 0,
              name: title,
              model: model,
            ),
            isLive: true,
            onOpen: () {},
          ),
        );
        final tile = tester.getRect(find.byType(SessionTile));
        final status = muiTooltip('online');
        expect(tile.height, inInclusiveRange(48, 52));
        expect(tester.getCenter(nameText).dy, tester.getCenter(status).dy);
        expect(tester.getCenter(modelText).dy, tester.getCenter(status).dy);
        expect(
          tester.getRect(nameText).right,
          lessThan(tester.getRect(status).left),
        );
        expect(
          tester.getRect(modelText).right,
          lessThan(tester.getRect(status).left),
        );
        expect(tester.getRect(status).right, tile.right - 18);
        for (final finder in [nameText, modelText]) {
          final text = tester.widget<Text>(finder);
          final paragraph = tester.renderObject<RenderParagraph>(finder);
          expect(text.maxLines, 1);
          expect(text.overflow, TextOverflow.ellipsis);
          expect(paragraph.didExceedMaxLines, isTrue);
          expect(tester.getSize(finder).width, greaterThan(0));
          expect(tester.getRect(finder).right, lessThanOrEqualTo(tile.right));
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('density step 5: missing models do not render a subtitle', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(280, 540));
    for (final model in [null, '']) {
      await _pump(
        tester,
        SessionTile(
          peer: _peer,
          room: RoomInfo(
            roomId: 'r',
            startedAt: 0,
            cwd: '/code/project',
            model: model,
          ),
          isLive: false,
          onOpen: () {},
        ),
      );
      final name = find.text('project');
      final indicator = muiTooltip('offline');
      // Only the avatar letter + name are painted as text; no fake model/date.
      expect(find.byType(Text), findsNWidgets(2));
      expect(tester.getCenter(name).dy, tester.getCenter(indicator).dy);
      final tile = tester.getRect(find.byType(SessionTile));
      expect(tile.height, 48);
      expect(tester.getRect(indicator).right, tile.right - 18);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('hosting and fallback glyphs share all four status colors', (
    tester,
  ) async {
    final colors = AppColors.dark;
    for (final (working, reconnecting, live, status, color) in [
      (true, true, true, 'working…', colors.working),
      (false, true, true, 'reconnecting…', colors.warning),
      (false, false, true, 'online', colors.success),
      (false, false, false, 'offline', colors.muted),
    ]) {
      for (final (runMode, supervised, icon, typeLabel) in [
        (null, true, LucideIcons.serverCog, 'managed'),
        (null, null, LucideIcons.squareTerminal, null),
        ('future_mode', false, LucideIcons.squareTerminal, null),
      ]) {
        await _pump(
          tester,
          SessionTile(
            peer: _peer,
            room: RoomInfo(
              roomId: 'r',
              startedAt: 0,
              runMode: runMode,
              supervised: supervised,
            ),
            isLive: live,
            isWorking: working,
            isReconnecting: reconnecting,
            onOpen: () {},
          ),
        );
        final glyph = find.byIcon(icon);
        final label = typeLabel == null ? status : '$typeLabel\n$status';
        expect(
          glyph,
          findsOneWidget,
          reason: 'runMode=$runMode, status=$status',
        );
        expect(tester.widget<Icon>(glyph).color, color);
        expect(tester.getSize(glyph), const Size(16, 16));
        expect(_statusDot(), findsNothing);
        expect(muiTooltip(label), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(label))),
          findsOneWidget,
        );
      }
    }
  });

  testWidgets('uses only the matching trailing hosting or fallback glyph', (
    tester,
  ) async {
    const model = 'provider/model';
    for (final (mode, supervised, expectedIcon, typeLabel) in [
      ('tui', true, LucideIcons.serverCog, 'managed'),
      ('headless', false, LucideIcons.server, 'backend'),
      ('headless', null, LucideIcons.server, 'backend'),
      ('tui', false, LucideIcons.squareTerminal, 'terminal'),
      ('future_mode', false, LucideIcons.squareTerminal, null),
      (null, null, LucideIcons.squareTerminal, null),
    ]) {
      await _pump(
        tester,
        SessionTile(
          peer: _peer,
          room: RoomInfo(
            roomId: 'r',
            startedAt: 0,
            name: 'Worker',
            model: model,
            runMode: mode,
            supervised: supervised,
          ),
          isLive: true,
          onOpen: () {},
        ),
      );
      expect(find.byType(Icon), findsOneWidget);
      final indicator = find.byIcon(expectedIcon);
      expect(
        indicator,
        findsOneWidget,
        reason: 'runMode=$mode, supervised=$supervised',
      );
      expect(_statusDot(), findsNothing);
      expect(tester.widget<Icon>(indicator).color, AppColors.dark.success);
      final label = typeLabel == null ? 'online' : '$typeLabel\nonline';
      expect(muiTooltip(label), findsOneWidget);
      if (typeLabel == null) {
        expect(find.text('terminal'), findsNothing);
        expect(find.bySemanticsLabel(RegExp('terminal')), findsNothing);
      }
      expect(
        find.bySemanticsLabel(RegExp(RegExp.escape(label))),
        findsOneWidget,
      );
      final tile = tester.getRect(find.byType(SessionTile));
      final trailing = tester.getRect(indicator);
      expect(tile.height, 48);
      expect(trailing.right, tile.right - 18);
      expect(trailing.center.dy, tester.getCenter(find.text('Worker')).dy);
      expect(trailing.center.dy, tester.getCenter(find.text(model)).dy);
      expect(tester.getRect(find.text(model)).right, lessThan(trailing.left));
    }
  });

  testWidgets('no room keeps peer content and uses a status-only glyph', (
    tester,
  ) async {
    await _pump(tester, SessionTile(peer: _peer, isLive: false, onOpen: () {}));

    expect(find.text('Nickname'), findsOneWidget);
    // Only the avatar letter and the peer name are painted as text.
    expect(find.byType(Text), findsNWidgets(2));
    expect(find.byIcon(LucideIcons.squareTerminal), findsOneWidget);
    expect(_statusDot(), findsNothing);
    expect(muiTooltip('offline'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('offline')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('terminal')), findsNothing);
  });

  testWidgets('density step 5: keeps tap, long press, selection and metadata', (
    tester,
  ) async {
    var taps = 0;
    var longPresses = 0;
    await _pump(
      tester,
      SessionTile(
        peer: _peer,
        room: const RoomInfo(
          roomId: 'r',
          startedAt: 0,
          name: 'Worker',
          model: 'Pi model',
          instance: '123',
          quota: QuotaSnapshot(remaining: 360000000, window: 'month'),
        ),
        isLive: true,
        isSelected: true,
        unread: const UnreadRecord(count: 5, preview: '', updatedAtMs: 0),
        onOpen: () => taps++,
        onLongPress: () => longPresses++,
      ),
    );
    final row = find.byType(SessionTile);
    final name = find.text('Worker');
    final metadata = find.text('Pi model · P123 · 360M left/mo');
    expect(tester.getCenter(metadata).dy, tester.getCenter(name).dy);
    expect(find.text('5'), findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate((w) {
          if (w is! DecoratedBox || w.decoration is! BoxDecoration) {
            return false;
          }
          final border = (w.decoration as BoxDecoration).border;
          return border is Border &&
              border.left.color == AppColors.dark.accent &&
              border.left.width == 3;
        }),
      ),
      findsOneWidget,
    );
    await tester.tap(name);
    expect(taps, 1);
    await tester.longPress(metadata);
    expect(taps, 1);
    expect(longPresses, 1);
    expect(tester.takeException(), isNull);
  });
}
