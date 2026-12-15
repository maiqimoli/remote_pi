// Agent output (AssistantBubble) must use the FULL content width, not the old
// 340px cap (user-reported: markdown reply not filling the horizontal space).

import 'package:app/data/local/records/message_record.dart';
import 'package:app/data/platform/device_display_name.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/ui/chat/widgets/agent_markdown.dart';
import 'package:app/ui/chat/widgets/message_bubble.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

Finder _statusFrame(Color color) => find.byWidgetPredicate(
  (widget) =>
      widget is DecoratedBox &&
      widget.decoration is BoxDecoration &&
      (widget.decoration as BoxDecoration).border == Border.all(color: color),
);

void main() {
  const deviceChannel = MethodChannel('remotepi/device');
  final sendTime = DateTime(2026, 1, 1, 9, 7);
  late Preferences prefs;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    prefs = Preferences();
    addTearDown(prefs.dispose);
  });

  Future<void> pumpUser(
    WidgetTester tester,
    UserMsg message, {
    ThemeData? theme,
    VoidCallback? onDelete,
  }) {
    return tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: prefs,
        child: MaterialApp(
          theme: theme,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: UserBubble(message, onDelete: onDelete),
            ),
          ),
        ),
      ),
    );
  }

  void mockAndroidName(WidgetTester tester, String? name) {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceDisplayName.debugReset();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(deviceChannel, (call) async {
      expect(call.method, 'displayName');
      return name;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(deviceChannel, null);
      DeviceDisplayName.debugReset();
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a local Android device name truncates without hiding the time', (
    tester,
  ) async {
    final name = List.filled(24, 'My phone').join(' ');
    mockAndroidName(tester, ' $name ');
    await pumpUser(
      tester,
      UserMsg(id: 'local', text: 'hello', localOrigin: true, ts: sendTime),
    );
    await tester.pumpAndSettle();
    final nameWidget = find.text(name);
    final timeWidget = find.text('09:07');
    expect(tester.widget<Text>(nameWidget).overflow, TextOverflow.ellipsis);
    expect(tester.getRect(timeWidget).right, lessThanOrEqualTo(260));
    expect(tester.takeException(), isNull);

    await pumpUser(tester, UserMsg(id: 'foreign', text: 'hello', ts: sendTime));
    await tester.pumpAndSettle();
    expect(nameWidget, findsNothing);
    expect(timeWidget, findsOneWidget);
  });

  testWidgets('the same chat shows distinct Android and Pi senders', (
    tester,
  ) async {
    mockAndroidName(tester, 'My phone');
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ChangeNotifierProvider.value(
            value: prefs,
            child: Column(
              children: [
                UserBubble(
                  UserMsg(
                    id: 'local',
                    text: 'hello',
                    localOrigin: true,
                    ts: sendTime,
                  ),
                ),
                AssistantBubble(
                  AssistantMsg(
                    id: 'pi',
                    text: 'reply',
                    ts: sendTime.add(const Duration(minutes: 1)),
                  ),
                  showMeta: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final user = find.byType(UserBubble);
    final assistant = find.byType(AssistantBubble);
    expect(
      find.descendant(of: user, matching: find.text('My phone')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: user, matching: find.text('09:07')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: assistant, matching: find.text('Pi')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: assistant, matching: find.text('09:08')),
      findsOneWidget,
    );
  });

  testWidgets('a blank Android name falls back to Android', (tester) async {
    mockAndroidName(tester, '  ');
    await pumpUser(
      tester,
      UserMsg(id: 'local', text: 'hello', localOrigin: true, ts: sendTime),
    );
    await tester.pumpAndSettle();
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('09:07'), findsOneWidget);
  });

  testWidgets('existing local bubbles react to the name override and reset', (
    tester,
  ) async {
    mockAndroidName(tester, 'ONLINE');
    final time = DateTime(2026, 1, 1, 7, 43);
    final original = UserMsg(
      id: 'local',
      text: 'local text',
      localOrigin: true,
      ts: time,
      status: UserMsgStatus.unconfirmed,
    );
    const localKey = Key('local');
    const terminalKey = Key('terminal');
    const piKey = Key('pi');
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: prefs,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 220,
              child: Column(
                children: [
                  UserBubble(original, key: localKey),
                  UserBubble(
                    UserMsg(id: 'terminal', text: 'terminal text', ts: time),
                    key: terminalKey,
                  ),
                  AssistantBubble(
                    AssistantMsg(id: 'pi', text: 'Pi reply', ts: time),
                    key: piKey,
                    showMeta: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final localBubble = find.byKey(localKey);
    final localTime = find.descendant(
      of: localBubble,
      matching: find.text('07:43'),
    );
    final initialTimeRect = tester.getRect(localTime);
    final initialStatus = find.text(
      'Delivery unconfirmed. Pi may have received it.',
    );
    expect(find.text('ONLINE'), findsOneWidget);
    expect(initialStatus, findsOneWidget);

    await prefs.setChatDeviceLabel('  荣耀手机  ');
    await tester.pumpAndSettle();
    expect(find.text('ONLINE'), findsNothing);
    expect(
      find.descendant(of: localBubble, matching: find.text('荣耀手机')),
      findsOneWidget,
    );
    expect(find.text('荣耀手机'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(terminalKey), matching: find.text(' · ')),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byKey(piKey), matching: find.text('Pi')),
      findsOneWidget,
    );
    expect(find.text('07:43'), findsNWidgets(3));
    expect(initialStatus, findsOneWidget);
    expect(tester.widget<UserBubble>(localBubble).message, same(original));

    final longName = List.filled(48, 'My phone').join(' ');
    await prefs.setChatDeviceLabel(longName);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text(longName)).overflow,
      TextOverflow.ellipsis,
    );
    expect(tester.getRect(localTime), initialTimeRect);
    expect(tester.takeException(), isNull);

    await prefs.setChatDeviceLabel(null);
    await tester.pumpAndSettle();
    expect(find.text(longName), findsNothing);
    expect(find.text('ONLINE'), findsOneWidget);
    expect(tester.getRect(localTime), initialTimeRect);
  });

  testWidgets('a new bubble uses the saved name, then Android on reset', (
    tester,
  ) async {
    mockAndroidName(tester, '  ');
    await prefs.setChatDeviceLabel('My phone');
    await pumpUser(
      tester,
      UserMsg(id: 'local', text: 'hello', localOrigin: true, ts: sendTime),
    );
    await tester.pumpAndSettle();
    expect(find.text('My phone'), findsOneWidget);
    expect(find.text('Android'), findsNothing);

    await prefs.setChatDeviceLabel(null);
    await tester.pumpAndSettle();
    expect(find.text('My phone'), findsNothing);
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('09:07'), findsOneWidget);
  });

  testWidgets('uncertain delivery copies exactly the original text', (
    tester,
  ) async {
    const original = '  hello\nworld  ';
    final copies = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copies.add(call.arguments);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await pumpUser(
      tester,
      const UserMsg(
        id: 'local',
        text: original,
        status: UserMsgStatus.unconfirmed,
      ),
    );
    expect(
      find.text('Delivery unconfirmed. Pi may have received it.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Copy text'));
    await tester.pump();
    expect(copies, [
      {'text': original},
    ]);
    expect(find.text('Copied'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
  });

  testWidgets('unconfirmed row offers delete and taps the callback', (
    tester,
  ) async {
    var deleted = 0;
    await pumpUser(
      tester,
      const UserMsg(
        id: 'local',
        text: 'old hello',
        status: UserMsgStatus.unconfirmed,
      ),
      onDelete: () => deleted++,
    );
    expect(
      find.text('Delivery unconfirmed. Pi may have received it.'),
      findsOneWidget,
    );
    expect(find.text('Delete'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    expect(deleted, 1);
  });

  testWidgets('confirmed bubble never shows delete', (tester) async {
    await pumpUser(
      tester,
      const UserMsg(id: 'ok', text: 'hi', status: UserMsgStatus.confirmed),
      onDelete: () {},
    );
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('not-sent row also offers delete', (tester) async {
    var deleted = 0;
    await pumpUser(
      tester,
      const UserMsg(id: 'n', text: 'queued', status: UserMsgStatus.notSent),
      onDelete: () => deleted++,
    );
    expect(find.text('Not sent'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    expect(deleted, 1);
  });

  testWidgets('not-sent image-only bubble retains the image without copy', (
    tester,
  ) async {
    await pumpUser(
      tester,
      const UserMsg(
        id: 'local',
        text: '',
        status: UserMsgStatus.notSent,
        image: MessageImage(
          data:
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          mime: 'image/png',
        ),
      ),
    );
    expect(find.text('Not sent'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.widgetWithText(InkWell, 'Image'), findsOneWidget);
    expect(find.text('Copy text'), findsNothing);
  });
  testWidgets(
    'not sent is red, uncertain delivery is amber, and both keep copy',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final dark in [false, true]) {
        final colors = dark ? AppColors.dark : AppColors.light;
        for (final (status, tint, label) in [
          (UserMsgStatus.notSent, colors.error, 'Not sent'),
          (
            UserMsgStatus.unconfirmed,
            colors.warning,
            'Delivery unconfirmed. Pi may have received it.',
          ),
        ]) {
          await pumpUser(
            tester,
            UserMsg(id: 'u1', text: 'original draft', status: status),
            theme: dark ? buildDarkTheme() : buildLightTheme(),
          );
          await tester.pumpAndSettle();
          final icon = find.byIcon(LucideIcons.circleAlert);
          expect(tester.widget<Icon>(icon).color, tint);
          expect(
            tester.widget<Text>(find.text(label)).style?.color,
            colors.text,
          );
          expect(
            find.ancestor(of: icon, matching: _statusFrame(tint)),
            findsOneWidget,
          );
          expect(find.text('Copy text'), findsOneWidget);
          // LOCAL(20261215): the bubble text is selectable again — copying
          // is the native toolbar; the copy row stays for send outcomes.
          expect(find.byType(SelectableText), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets('Plan 104: provider copy and safe inline details are localized', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const fullDetail =
        '422 invalid_request_error — session-id has been removed; use x-session-id';
    const metadataOnly = '422 invalid_request_error';
    const upstream = 'upstream_error — 上游流传输中断';
    for (final dark in [false, true]) {
      final colors = dark ? AppColors.dark : AppColors.light;
      for (final locale in [const Locale('en'), const Locale('zh')]) {
        for (final (failure, code, stored, detail) in const [
          (MessageFailure.providerRestriction, null, null, null), // legacy
          (MessageFailure.providerError, null, null, null), // legacy
          (
            MessageFailure.providerError,
            MessageFailureCode.providerError,
            null,
            null,
          ),
          (
            MessageFailure.providerError,
            MessageFailureCode.providerError,
            fullDetail,
            fullDetail,
          ),
          (
            MessageFailure.providerError,
            MessageFailureCode.providerError,
            '$metadataOnly — {"param":"private-request-id","message":"Bearer sk-private"}',
            metadataOnly,
          ),
          (
            MessageFailure.providerError,
            MessageFailureCode.providerError,
            upstream,
            upstream,
          ),
          (
            MessageFailure.chatError,
            MessageFailureCode.internalError,
            fullDetail,
            null,
          ),
          (MessageFailure.chatError, null, null, null), // unknown
        ]) {
          final message =
              MessageRecord.fromJson({
                    'id': 'error_u1',
                    'seq': 1,
                    'role': 'assistant',
                    'ts': 1,
                    'text': 'private-request-id {raw JSON}',
                    'failure': failure.name,
                    'failure_code': ?code?.code,
                    'failure_detail': ?stored,
                  }).toChatMessage()
                  as AssistantMsg;
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? buildDarkTheme() : buildLightTheme(),
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: AssistantBubble(message)),
            ),
          );
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
            tester.element(find.byType(AssistantBubble)),
          )!;
          final isProvider = failure != MessageFailure.chatError;
          final english = locale.languageCode == 'en';
          final label = isProvider
              ? (english ? 'Reply failed' : '回复失败')
              : l10n.chatOperationFailure;
          final restriction = english ? 'Content restricted' : '内容受限';
          final unknownReason = english
              ? 'No specific reason was recorded.'
              : '未记录具体原因。';
          final summary = switch (failure) {
            MessageFailure.providerRestriction => '$label — $restriction',
            MessageFailure.providerError => '❗ ${detail ?? label}',
            MessageFailure.chatError when code != null =>
              '$label — ${code.code}',
            _ => label,
          };
          final collapsed = find.text(summary);
          final collapsedText = tester.widget<Text>(collapsed);
          expect(collapsedText.maxLines, 1);
          expect(collapsedText.overflow, TextOverflow.ellipsis);
          expect(
            collapsedText.style?.color,
            failure == MessageFailure.providerError
                ? colors.error
                : colors.text,
          );
          final semantics = find.bySemanticsLabel(label);
          expect(semantics, findsOneWidget);
          expect(
            tester.getSemantics(semantics),
            isSemantics(
              isButton: true,
              hasTapAction: true,
              hasExpandedState: true,
              isExpanded: false,
            ),
          );
          expect(find.byIcon(Icons.expand_more), findsOneWidget);
          if (code != null) expect(find.text(code.code), findsNothing);
          if (detail != null) expect(find.text(detail), findsNothing);
          expect(_statusFrame(colors.error), findsNothing);

          await tester.tap(collapsed);
          await tester.pumpAndSettle();
          final title = failure == MessageFailure.providerError
              ? '❗ $label'
              : label;
          expect(find.text(title), findsOneWidget);
          expect(
            find.text(unknownReason),
            failure == MessageFailure.providerError && detail == null
                ? findsOneWidget
                : findsNothing,
          );
          expect(
            find.text(restriction),
            failure == MessageFailure.providerRestriction
                ? findsOneWidget
                : findsNothing,
          );
          expect(find.textContaining(RegExp('send.+again|重新发送')), findsNothing);
          expect(find.byIcon(Icons.expand_less), findsOneWidget);
          expect(tester.getSemantics(semantics), isSemantics(isExpanded: true));
          for (final diagnostic in MessageFailureCode.values) {
            expect(
              find.text(diagnostic.code),
              diagnostic == code ? findsOneWidget : findsNothing,
            );
            expect(find.bySemanticsLabel(diagnostic.code), findsNothing);
          }
          for (final line in [fullDetail, metadataOnly, upstream]) {
            final text = find.text(line);
            expect(text, line == detail ? findsOneWidget : findsNothing);
            expect(find.bySemanticsLabel(line), findsNothing);
            if (line == detail) {
              expect(tester.getTopRight(text).dx, lessThanOrEqualTo(375));
            }
          }
          expect(find.textContaining('private-request-id'), findsNothing);
          expect(find.textContaining('raw JSON'), findsNothing);
          expect(find.textContaining('param'), findsNothing);
          expect(find.textContaining('sk-private'), findsNothing);
          expect(find.byType(AgentMarkdown), findsNothing);
          expect(_statusFrame(colors.error), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byIcon(Icons.expand_less));
          await tester.pumpAndSettle();
          expect(collapsed, findsOneWidget);
          if (detail != null) expect(find.text(detail), findsNothing);
          if (code != null) expect(find.text(code.code), findsNothing);
        }
      }
    }
  });

  testWidgets('AssistantBubble wraps at the full available width (>340)', (
    tester,
  ) async {
    const longText =
        'This is a sufficiently long agent reply that would have wrapped at '
        'the old 340px cap but should now span the full content width of the '
        'message list so it reads naturally on wide screens.';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            child: AssistantBubble(AssistantMsg(id: 'a1', text: longText)),
          ),
        ),
      ),
    );
    await tester.pump();

    // Markdown rendered + spanning beyond the old 340px cap.
    expect(find.byType(AgentMarkdown), findsOneWidget);
    final width = tester.getSize(find.byType(AgentMarkdown)).width;
    expect(
      width,
      greaterThan(340),
      reason: 'agent markdown should fill beyond the old 340px cap',
    );
  });

  testWidgets('AssistantBubble long-press opens the platform selection '
      'toolbar, not the menu', (tester) async {
    // LOCAL(20261215): copy/cut/select-all/paste come from the native
    // text-selection toolbar; the custom 复制/引用 menu is gone.
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AssistantBubble(
            const AssistantMsg(id: 'a1', text: 'reply'),
            onLongPress: () => longPresses++,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SelectionArea), findsOneWidget);
    await tester.longPress(find.text('reply'));
    expect(longPresses, 0);
  });

  testWidgets('UserBubble uses SelectableText for native text selection', (
    tester,
  ) async {
    // LOCAL(20261215): long-press shows the platform copy/cut/select-all/
    // paste toolbar again.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UserBubble(UserMsg(id: 'u1', text: 'my message')),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.text('my message'), findsOneWidget);
  });

  testWidgets('UserBubble long-press on selectable text does not fire the '
      'menu (platform toolbar wins the arena)', (tester) async {
    // LOCAL(20261215): the platform selection toolbar takes the long-press;
    // the retry/delete menu is reached from non-text areas.
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UserBubble(
            UserMsg(id: 'u1', text: 'my message'),
            onLongPress: () => longPresses++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.longPress(find.text('my message'));
    expect(longPresses, 0);
  });

  testWidgets('pending steer bubble shows steering label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UserBubble(
            UserMsg(
              id: 'u1',
              text: 'busy follow-up',
              status: UserMsgStatus.pending,
              steering: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('steering…'), findsOneWidget);
    expect(find.text('sending…'), findsNothing);
  });

  testWidgets('confirmed steer bubble keeps steering label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UserBubble(
            UserMsg(id: 'u1', text: 'accepted follow-up', steering: true),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('steering…'), findsOneWidget);
  });

  testWidgets('pending normal bubble keeps sending label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UserBubble(
            UserMsg(
              id: 'u1',
              text: 'normal send',
              status: UserMsgStatus.pending,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('sending…'), findsOneWidget);
  });
}
