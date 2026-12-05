import 'package:cockpit/app/cockpit/ui/actions/remote_workspace_actions.dart';
import 'package:cockpit/app/core/routes.dart';
import 'package:cockpit/app/core/ui/themes/themes.dart';
import 'package:cockpit/i18n/strings.g.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

class _TestApp extends StatelessWidget {
  const _TestApp();

  @override
  Widget build(BuildContext context) => ShadcnApp.router(
    theme: buildTheme(brightness: Brightness.dark),
    routerConfig: ModularApp.routerConfigOf(context),
  );
}

void main() {
  testWidgets(
    'mobile + opens remote-host settings without a workspace',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 500);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Object? settingsArguments;
      final module = createModule(
        register: (c) {
          c.route(
            '/',
            child: (context, _) => Scaffold(
              child: Center(
                child: Builder(
                  builder: (anchor) => PrimaryButton(
                    onPressed: () => newWorkspaceMenu(context, anchor),
                    child: const Text('+'),
                  ),
                ),
              ),
            ),
          );
          c.route(
            RoutePaths.settings,
            child: (_, state) {
              settingsArguments = state.arguments;
              return const Scaffold(child: Text('Settings destination'));
            },
          );
        },
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: ModularApp(module: module, child: const _TestApp()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('+'));
      await tester.pumpAndSettle();
      expect(find.text('Open Workspace'), findsOneWidget);
      expect(find.text('Manage Pi sessions'), findsOneWidget);
      await tester.tap(find.text('Manage Pi sessions'));
      await tester.pumpAndSettle();
      expect(find.text('Settings destination'), findsOneWidget);
      expect(settingsArguments, SettingsTab.remoteHosts);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
