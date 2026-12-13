// Plan/30 — InputBar image wiring: attach button gating by vision, preview +
import '../../mui_finders.dart';
// remove, send-with-image. Drives a real AttachmentViewModel + fakes.

import 'dart:async';
import 'dart:convert';

import 'package:app/data/actions/actions_repository.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/data/images/image_picker_service.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/attachment/viewmodels/attachment_viewmodel.dart';
import 'package:app/ui/chat/widgets/input_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

// 1×1 transparent PNG so Image.memory decodes cleanly in the test env.
final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakePicker implements IImagePickerService {
  PickedImage next = PickedImage(bytes: _pngBytes, mime: 'image/jpeg');
  @override
  Future<PickedImage?> pickFromCamera() async => next;
  @override
  Future<PickedImage?> pickFromGallery() async => next;
}

class _FakeActions implements IActionsRepository {
  ModelsCatalogue catalogue = const ModelsCatalogue(models: [], current: null);
  final _ctrl = StreamController<ActiveRoomMeta>.broadcast();
  @override
  Future<ModelsCatalogue> listModels({bool forceRefresh = false}) async =>
      catalogue;
  @override
  ModelsCatalogue? get cachedModels => null;

  @override
  ActiveRoomMeta get activeRoomMeta => const ActiveRoomMeta();
  @override
  Stream<ActiveRoomMeta> get activeRoomMetaStream => _ctrl.stream;
  @override
  void dispose() => _ctrl.close();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

WireModel _m(bool vision) => WireModel(
  id: 'id',
  name: 'M',
  provider: 'p',
  reasoning: false,
  contextWindow: 1,
  vision: vision,
);

void main() {
  late _FakePicker picker;
  late _FakeActions actions;
  late AttachmentViewModel vm;

  setUp(() {
    picker = _FakePicker();
    actions = _FakeActions();
    vm = AttachmentViewModel(picker, actions);
  });

  tearDown(() => vm.dispose());

  Future<void> pumpBar(
    WidgetTester tester, {
    bool channelOpen = true,
    Future<void> Function()? onRetry,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: InputBar(
              onSend: (text) {},
              onRetryLastFailure: onRetry,
              attachment: vm,
              onOpenAttach: channelOpen ? () {} : null,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'Plan 102: a staged image hides retry without losing the draft',
    (tester) async {
      var retries = 0;
      await pumpBar(
        tester,
        onRetry: () async {
          retries++;
        },
      );
      final retry = find.byKey(const Key('composer-resend'));
      expect(retry.hitTestable(), findsOneWidget);
      await vm.pickFromGallery();
      await tester.pumpAndSettle();
      expect(retry, findsNothing);
      expect(find.byKey(const Key('attach-preview')), findsOneWidget);
      expect(retries, 0);
      await tester.tap(find.byKey(const Key('attach-remove')));
      await tester.pumpAndSettle();
      await tester.tap(retry);
      expect(retries, 1);
    },
  );

  testWidgets('attach button is present and enabled by default', (
    tester,
  ) async {
    await pumpBar(tester);
    await tester.pump();
    final btn = tester.widget<IconButton>(
      find.byKey(const Key('input-bar-attach')),
    );
    expect(btn.onPressed, isNotNull);
  });

  testWidgets('vision=false disables the attach button (#9)', (tester) async {
    actions.catalogue = ModelsCatalogue(
      models: [_m(false)],
      current: _m(false),
    );
    // Recreate after the catalogue is set so the VM resolves vision=false.
    vm = AttachmentViewModel(picker, actions);
    await pumpBar(tester);
    await tester.pump(); // resolve vision
    final btn = tester.widget<IconButton>(
      find.byKey(const Key('input-bar-attach')),
    );
    expect(btn.onPressed, isNull);
  });

  testWidgets('offline (null onOpenAttach) disables the attach button', (
    tester,
  ) async {
    await pumpBar(tester, channelOpen: false);
    await tester.pump();
    final btn = tester.widget<IconButton>(
      find.byKey(const Key('input-bar-attach')),
    );
    expect(btn.onPressed, isNull);
  });

  testWidgets('picking shows the preview + send icon; X removes it', (
    tester,
  ) async {
    await pumpBar(tester);
    await tester.pump();

    await vm.pickFromGallery();
    await tester.pump();

    expect(find.byKey(const Key('attach-preview')), findsOneWidget);
    expect(find.byIcon(LucideIcons.send600), findsOneWidget); // send-mode (#6)
    // Attach button greys out while an image is attached (one max, #4).
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('input-bar-attach')))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('attach-remove')));
    await tester.pump();
    expect(find.byKey(const Key('attach-preview')), findsNothing);
  });

  testWidgets('Plan 101: busy image-only draft retains Send and inline Stop', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(220, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var cancels = 0;
    String? sentText;
    MessageImage? sentImage;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: InputBar(
            streaming: true,
            attachment: vm,
            onCancel: () => cancels++,
            onSend: (text) {
              sentText = text;
              sentImage = vm.takeImageForSend();
            },
          ),
        ),
      ),
    );
    await vm.pickFromGallery();
    await tester.pumpAndSettle();
    final send = find.byIcon(LucideIcons.send600);
    final stop = find.byKey(const Key('input-bar-inline-stop'));
    expect(find.text('Stop'), findsNothing);
    final bounds = tester.getRect(stop);
    debugPrint(
      'Plan 111 image-only: stop=${bounds.size}, '
      'bar=${tester.getSize(find.byType(InputBar)).height}dp',
    );
    expect(bounds.size, const Size.square(48));
    expect(bounds.left, greaterThan(tester.getRect(send).right));
    expect(muiTooltip('Stop'), findsOneWidget);
    expect(find.bySemanticsLabel('Stop'), findsOneWidget);
    await tester.tapAt(bounds.bottomRight - const Offset(2, 2));
    await tester.pump();
    expect(cancels, 1);
    expect(sentText, isNull);
    expect(find.byKey(const Key('attach-preview')), findsOneWidget);
    await tester.tap(send);
    await tester.pump(const Duration(seconds: 3));
    expect(sentText, '');
    expect(sentImage?.mime, 'image/jpeg');
    expect(cancels, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'send with an attached image + empty caption dispatches the image',
    (tester) async {
      MessageImage? sent;
      String? sentText;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: InputBar(
                attachment: vm,
                onOpenAttach: () {},
                onSend: (text) {
                  sentText = text;
                  sent = vm.takeImageForSend(); // mirrors chat_page wiring
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await vm.pickFromGallery();
      await tester.pumpAndSettle(); // let the send icon's switcher settle

      await tester.tap(find.byIcon(LucideIcons.send600));
      await tester.pump(const Duration(seconds: 3));

      expect(sentText, '');
      expect(sent, isNotNull);
      expect(sent!.mime, 'image/jpeg');
    },
  );
}
