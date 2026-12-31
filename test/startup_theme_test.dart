import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/ui/first_run_terms.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_test_scope.dart';
import 'support/transfer_test_support.dart';

void main() {
  testWidgets('首帧直接使用启动阶段解析的系统主题色，不回退到上次手动色', (tester) async {
    const dynamicColorChannel = MethodChannel(
      'io.material.plugins/dynamic_color',
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(dynamicColorChannel, (call) async {
          if (call.method == 'getAccentColor') return 0xFF006A60;
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dynamicColorChannel, null);
      debugDefaultTargetPlatformOverride = null;
    });
    SharedPreferences.setMockInitialValues({
      'dynamic_color': true,
      'dynamic_color_chosen': true,
      'theme_seed': 0xFF7B4DFF,
    });
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await environment.settingsState.store.load();
    await environment.themeSettings.prepareDynamicColorForStartup();
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    final manual = buildLanCloudTheme(
      brightness: Brightness.light,
      seed: const Color(0xFF7B4DFF),
      oledDark: false,
    );
    final expected = buildLanCloudTheme(
      brightness: Brightness.light,
      seed: const Color(0xFF7B4DFF),
      oledDark: false,
      dynamicScheme: environment.themeSettings.dynamicColorSchemeFor(
        Brightness.light,
      ),
    );
    expect(expected.colorScheme.primary, isNot(manual.colorScheme.primary));

    await tester.pumpWidget(
      appEnvironmentTestTree(
        environment: environment,
        transferManager: transfers,
        child: const LanCloudApp(initialAgreementsAccepted: false),
      ),
    );

    final context = tester.element(find.byType(FirstRunTerms));
    expect(Theme.of(context).colorScheme.primary, expected.colorScheme.primary);
  });
}
