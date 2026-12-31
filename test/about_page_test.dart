import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_info.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/update/release_info.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/about_page.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

Widget host(AppEnvironment environment, Widget home) => ProviderScope(
  overrides: [
    navigationAppearanceSettingsStateProvider.overrideWithValue(
      environment.navigationAppearanceSettings,
    ),
    navigationStateProvider.overrideWithValue(environment.navigation),
  ],
  child: MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: home,
  ),
);

void main() {
  testWidgets('关于页显示版本、协议入口与免责声明', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(host(environment, const AboutPage()));
    await tester.pumpAndSettle();

    final displayName = '${testL10n.appName} ${testL10n.appBuildDebug}';
    expect(find.text(displayName), findsOneWidget);
    // 中文文案已精简为「0.8.9 (56)」形式（与开源许可页里的版本号一致）
    expect(find.text('$appVersion ($appBuild)'), findsOneWidget);
    expect(find.text(testL10n.aboutTerms), findsOneWidget);
    expect(find.text(testL10n.aboutPrivacy), findsOneWidget);
    expect(find.text(testL10n.aboutLicenses), findsOneWidget);
    expect(find.text(testL10n.aboutProjectHome), findsOneWidget);
    expect(find.text(testL10n.aboutSubmitIssue), findsOneWidget);

    // 顶部主视觉与「开始使用」页共用同一套 MD3E 图标框和间距。
    final heroIcon = tester.widget<M3eShapedIcon>(find.byType(M3eShapedIcon));
    expect(heroIcon.icon, app_icons.Icons.info_outline);
    expect(heroIcon.size, 88);
    expect(heroIcon.iconSize, 44);
    expect(heroIcon.shape, Shapes.c4SidedCookie);
    expect(find.byType(Image), findsNothing);

    final iconRect = tester.getRect(find.byType(M3eShapedIcon));
    final titleRect = tester.getRect(find.text(displayName));
    final versionRect = tester.getRect(find.text('$appVersion ($appBuild)'));
    expect(titleRect.top - iconRect.bottom, 20);
    expect(versionRect.top - titleRect.bottom, 12);
    expect(titleRect.center.dx, moreOrLessEquals(versionRect.center.dx));

    // 「相关信息」用 Mobile Info，避免与顶部 Info 主视觉重复。
    final relatedTile = tester.widget<ListTile>(
      find
          .ancestor(
            of: find.text(testL10n.relatedInfo),
            matching: find.byType(ListTile),
          )
          .first,
    );
    expect((relatedTile.leading! as Icon).icon, app_icons.Icons.mobile_info);

    // 弹窗类条目（不跳新页面）右侧不带箭头
    for (final label in [
      testL10n.aboutTerms,
      testL10n.aboutPrivacy,
      testL10n.relatedInfo,
    ]) {
      final tile = tester.widget<ListTile>(
        find
            .ancestor(of: find.text(label), matching: find.byType(ListTile))
            .first,
      );
      expect(tile.trailing, isNull, reason: label);
    }
    // 用 TopBarOverlayScaffold 的页面都带快速滑动条
    expect(find.byType(FastScrollbar), findsOneWidget);
  });

  testWidgets('关于页可以打开隐私政策弹窗', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(host(environment, const AboutPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text(testL10n.aboutPrivacy));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining(testL10n.webdavSection), findsWidgets);
  });

  testWidgets('关于页：提交 Issue 与相关信息同组；相关信息弹窗展示构建与设备信息', (tester) async {
    const channel = MethodChannel('lancloud/system');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'deviceInfo') return null;
          return {
            'manufacturer': 'HUAWEI',
            'model': 'NOH-AN00',
            'release': '12',
            'sdkInt': 31,
            'display': 'NOH-AN00 4.2.0.196(C00E182R8P6)',
            'abis': ['arm64-v8a', 'armeabi-v7a', 'armeabi'],
            'versionCode': 260107210,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(host(environment, const AboutPage()));
    await tester.pumpAndSettle();

    // 构建信息已搬到更新页：关于页不再有入口
    expect(find.text(testL10n.aboutBuildInfo), findsNothing);
    // 提交 Issue 单独一组，和相关信息同一列表组
    final group = find.ancestor(
      of: find.text(testL10n.aboutSubmitIssue),
      matching: find.byType(SegmentedList),
    );
    expect(
      find.descendant(
        of: group.first,
        matching: find.text(testL10n.relatedInfo),
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text(testL10n.relatedInfo));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.relatedInfo));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(testL10n.copy), findsOneWidget);
    expect(find.text(testL10n.confirm), findsOneWidget);
    final text = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(text, contains('App version: $appVersion'));
    final releaseStage = isPrereleaseVersion(appVersion)
        ? 'pre-release'
        : 'release';
    expect(text, contains('Build: $appBuild ($releaseStage)'));
    expect(text, contains('Version code: 260107210'));
    expect(text, contains('Package: '));
    expect(text, contains('(Debug)'));
    // 测试进程本身没有注入构建时间 / 提交号：显示占位符
    expect(text, contains('Build time: —'));
    expect(text, contains('Commit: —'));
    expect(text, contains('Device: HUAWEI NOH-AN00'));
    expect(text, contains('System: Android 12 (31)'));
    expect(text, contains('System build: NOH-AN00 4.2.0.196(C00E182R8P6)'));
    expect(text, contains('Architecture: arm64-v8a, armeabi-v7a, armeabi'));
  });
}
