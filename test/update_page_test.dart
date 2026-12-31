import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_info.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/system_motion.dart';
import 'package:lancloud/core/update/release_info.dart';
import 'package:lancloud/core/update/update_service.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/update_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_test_scope.dart';

import 'support/l10n_test_support.dart';

ReleaseInfo rel(String version, {String body = ''}) => ReleaseInfo(
  tag: 'v$version',
  version: version,
  body: body,
  htmlUrl: 'https://github.com/Tgaisen/LanCloud/releases/tag/v$version',
  prerelease: isPrereleaseVersion(version),
  draft: false,
  publishedAt: DateTime(2026, 1, 1),
  assets: const [],
);

DioException httpError(int status) => DioException(
  requestOptions: RequestOptions(path: '/releases'),
  type: DioExceptionType.badResponse,
  response: Response<dynamic>(
    requestOptions: RequestOptions(path: '/releases'),
    statusCode: status,
  ),
);

late UpdateFetcher _fetchReleases;
late UpdateClock _now;

/// 打开独立的更新页（与「关于」页同样的独立页形态）。
Future<({AppEnvironment environment, UpdateService updates})> pumpUpdatePage(
  WidgetTester tester, {
  bool autoCheck = true,
  Locale locale = const Locale('zh'),
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final environment = AppEnvironment();
  environment.settingsState.store.updateAutoCheck = autoCheck;
  final container = createUpdateContainer(
    settings: environment.settingsState.store,
    fetch: () => _fetchReleases(),
    clock: () => _now(),
  );
  final updates = container.read(updateServiceProvider.notifier);
  await updates.initialize();
  addTearDown(environment.dispose);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    updateEnvironmentTestTree(
      environment: environment,
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        home: const UpdatePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (environment: environment, updates: updates);
}

Finder dialogButton(String label) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, label),
);

Finder statusButton(String label) => find.widgetWithText(M3eButton, label);

void main() {
  setUp(() {
    _fetchReleases = () async => const [];
    _now = DateTime.now;
  });

  testWidgets('更新页：未检测状态与列表组', (tester) async {
    await pumpUpdatePage(tester);

    expect(find.text(testL10n.updateNotChecked), findsOneWidget);
    expect(statusButton(testL10n.updateCheck), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    // 列表组 1：版本信息（副标题是当前版本，点开构建信息弹窗）+ 更新日志
    expect(find.text(testL10n.updateVersionInfo), findsOneWidget);
    expect(find.text('$appVersion ($appBuild)'), findsOneWidget);
    expect(find.text(testL10n.updateChangelog), findsOneWidget);
    // 列表组 2：通道默认跟随安装版本类型
    final defaultChannel = isPrereleaseVersion(appVersion)
        ? testL10n.updateChannelBeta
        : testL10n.updateChannelStable;
    expect(find.text(testL10n.updateChannel), findsOneWidget);
    expect(find.text(defaultChannel), findsOneWidget);
    expect(find.text(testL10n.updateAutoCheck), findsOneWidget);

    // 版本信息点开的是关于页那个构建信息弹窗
    await tester.tap(find.text(testL10n.updateVersionInfo));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(testL10n.aboutBuildInfo), findsOneWidget);
  });

  testWidgets('更新页只依赖 Riverpod 作用域', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = SettingsStore()..updateAutoCheck = true;
    final container = createUpdateContainer(
      settings: settings,
      fetch: () => _fetchReleases(),
      clock: () => _now(),
    );
    addTearDown(container.dispose);
    await container.read(updateServiceProvider.notifier).initialize();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: SingleChildScrollView(child: UpdateContent()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(testL10n.updateNotChecked), findsOneWidget);
    expect(find.text(testL10n.updateAutoCheck), findsOneWidget);
  });

  testWidgets('检测到新版本：卡片、更新弹窗与两个动作', (tester) async {
    _fetchReleases = () async => [
      rel(
        '99.0.0',
        body:
            '## 更新日志\n\n'
            '- 新功能\n'
            '- 修复问题\n\n'
            '> Full Changelog: [x](https://example.com)\n\n'
            '## 下载选择\n\n'
            '- Android：优先 arm64-v8a',
      ),
    ];
    final harness = await pumpUpdatePage(tester);

    await tester.tap(statusButton(testL10n.updateCheck));
    await tester.pumpAndSettle();

    expect(harness.updates.status, UpdateStatus.available);
    expect(find.text(testL10n.updateFoundTitle), findsOneWidget);
    expect(find.text('99.0.0'), findsOneWidget);
    expect(statusButton(testL10n.updateAction), findsOneWidget);
    // 「更新」只有两个汉字，宽度由 88dp 最小宽度兜底；打开弹窗后动作按钮才用 FilledButton。
    expect(
      tester.getSize(statusButton(testL10n.updateAction)),
      const Size(88, 48),
    );

    await tester.tap(statusButton(testL10n.updateAction));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(testL10n.updateDialogTitle('99.0.0')), findsOneWidget);
    // 只显示「更新日志」一节：项目符号行 + 末行的详情链接；
    // 引用行与「下载选择」不进弹窗
    expect(find.text('• 新功能'), findsOneWidget);
    expect(find.text('• 修复问题'), findsOneWidget);
    expect(find.text(testL10n.updateViewDetails), findsOneWidget);
    expect(find.textContaining('Full Changelog'), findsNothing);
    expect(find.textContaining('下载选择'), findsNothing);
    // 两个动作：取消 + 更新（「详情」是正文里的链接，不占动作位）
    expect(find.widgetWithText(TextButton, testL10n.cancel), findsOneWidget);
    expect(dialogButton(testL10n.updateAction), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, testL10n.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('更新状态区：图标框 / 文本 / 按钮垂直居中排列', (tester) async {
    await pumpUpdatePage(tester);

    final iconFrame = find.byWidgetPredicate(
      (widget) => widget is ClipPath && widget.clipper is M3EClipper,
    );
    expect(iconFrame, findsOneWidget);
    expect(tester.getSize(iconFrame), const Size(88, 88));
    expect(tester.widget<Icon>(find.byIcon(app_icons.Icons.update)).size, 44);

    final frameRect = tester.getRect(iconFrame);
    final iconRect = tester.getRect(find.byIcon(app_icons.Icons.update));
    final titleRect = tester.getRect(find.text(testL10n.updateNotChecked));
    final buttonRect = tester.getRect(statusButton(testL10n.updateCheck));
    final actionButton = tester.widget<M3eButton>(
      statusButton(testL10n.updateCheck),
    );
    expect(actionButton.style, M3EButtonStyle.filled);
    expect(actionButton.onPressed, isNotNull);
    // 四个汉字的宽度与旧 FilledButton 一致：文本宽度 + 两侧 24dp 留白。
    expect(buttonRect.width, closeTo(104.4, 0.8));
    expect(buttonRect.height, 48);
    // 与「开始使用」页顶部主视觉相同：图标框 → 20dp → 标题 → 12dp → 副标题。
    // 当前「未检测更新」没有副标题，因此这里先校验图标与标题间距。
    expect(titleRect.top - frameRect.bottom, 20);
    final title = tester.widget<Text>(find.text(testL10n.updateNotChecked));
    expect(
      title.style,
      tester
          .element(find.text(testL10n.updateNotChecked))
          .m3eEmphasizedTheme
          .headlineMedium,
    );
    // 三者水平居中对齐（文本独占整行，不再和按钮抢宽度）
    expect(
      iconRect.center.dx,
      moreOrLessEquals(titleRect.center.dx, epsilon: 0.5),
    );
    expect(
      buttonRect.center.dx,
      moreOrLessEquals(titleRect.center.dx, epsilon: 0.5),
    );
    // 垂直顺序：图标框 → 状态文本 → 按钮
    expect(titleRect.top, greaterThan(iconRect.bottom));
    expect(buttonRect.top, greaterThan(titleRect.bottom));
  });

  testWidgets('英文长文案在窄屏下不溢出（失败状态最长）', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    _fetchReleases = () async => throw httpError(403);
    await pumpUpdatePage(tester, locale: const Locale('en'));
    final en = lookupAppLocalizations(const Locale('en'));

    await tester.tap(statusButton(en.updateCheck));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 布局在渲染溢出时会直接让用例失败；这里再确认文案确实是最长的那种
    expect(find.text(en.updateFailed), findsNWidgets(2));
    expect(find.text(en.updateReachFailed('HTTP 403')), findsOneWidget);
    expect(statusButton(en.updateRecheck), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('检测开始时状态区高度平滑收起：副标题区域做布局动画', (tester) async {
    // 第一次检测成功 → 「已是最新版本」带副标题
    _fetchReleases = () async => [rel('1.0.0')];
    await pumpUpdatePage(tester);
    await tester.tap(statusButton(testL10n.updateCheck));
    await tester.pumpAndSettle();
    expect(find.textContaining(testL10n.updateLastCheckAt('')), findsOneWidget);
    final titleRect = tester.getRect(find.text(testL10n.updateUpToDateTitle));
    final subtitleFinder = find.textContaining(testL10n.updateLastCheckAt(''));
    final subtitleRect = tester.getRect(subtitleFinder);
    expect(subtitleRect.top - titleRect.bottom, 12);
    final subtitle = tester.widget<Text>(subtitleFinder);
    final subtitleContext = tester.element(subtitleFinder);
    expect(
      subtitle.style,
      Theme.of(subtitleContext).textTheme.bodyLarge?.copyWith(
        color: Theme.of(subtitleContext).colorScheme.onSurfaceVariant,
        height: 1.55,
      ),
    );

    // 第二次检测挂起，停在「检测中」观察布局动画（副标题收起、按钮上移）
    final completer = Completer<List<ReleaseInfo>>();
    _fetchReleases = () => completer.future;
    final before = tester.getRect(statusButton(testL10n.updateRecheck)).top;

    await tester.tap(statusButton(testL10n.updateRecheck));
    await tester.pump();
    final started = tester
        .getRect(statusButton(testL10n.updateCheckingShort))
        .top;
    await tester.pump(const Duration(milliseconds: 110));
    final mid = tester.getRect(statusButton(testL10n.updateCheckingShort)).top;
    await tester.pump(const Duration(milliseconds: 400));
    final settled = tester
        .getRect(statusButton(testL10n.updateCheckingShort))
        .top;

    // 动画从原位开始、平滑上移，而不是瞬间跳到位
    expect(started, moreOrLessEquals(before, epsilon: 0.5));
    expect(mid, lessThan(started));
    expect(settled, lessThan(mid));
    // 副标题淡出后不再占位
    expect(find.textContaining(testL10n.updateLastCheckAt('')), findsNothing);

    completer.complete([rel('1.0.0')]);
    await tester.pumpAndSettle();
    expect(find.textContaining(testL10n.updateLastCheckAt('')), findsOneWidget);
  });

  testWidgets('少动效：状态区布局直接到位，不做尺寸动画', (tester) async {
    SystemMotion.motionMode.value = 'off';
    addTearDown(() => SystemMotion.motionMode.value = 'auto');

    _fetchReleases = () async => [rel('1.0.0')];
    await pumpUpdatePage(tester);
    await tester.tap(statusButton(testL10n.updateCheck));
    await tester.pumpAndSettle();

    final completer = Completer<List<ReleaseInfo>>();
    _fetchReleases = () => completer.future;
    await tester.tap(statusButton(testL10n.updateRecheck));
    await tester.pump();
    final instant = tester
        .getRect(statusButton(testL10n.updateCheckingShort))
        .top;
    await tester.pump(const Duration(milliseconds: 400));
    final settled = tester
        .getRect(statusButton(testL10n.updateCheckingShort))
        .top;

    expect(instant, moreOrLessEquals(settled, epsilon: 0.5));

    completer.complete([rel('1.0.0')]);
    await tester.pumpAndSettle();
  });

  testWidgets('检测中：按钮置灰，圆环立即替换图标', (tester) async {
    final completer = Completer<List<ReleaseInfo>>();
    _fetchReleases = () => completer.future;
    await pumpUpdatePage(tester);

    await tester.tap(statusButton(testL10n.updateCheck));
    await tester.pump();

    expect(find.text(testL10n.updateCheckingTitle), findsOneWidget);
    expect(find.textContaining(testL10n.updateLastCheckAt('')), findsNothing);
    final button = tester.widget<M3eButton>(
      statusButton(testL10n.updateCheckingShort),
    );
    expect(button.onPressed, isNull);
    expect(button.style, M3EButtonStyle.filled);
    final checkingSize = tester.getSize(
      statusButton(testL10n.updateCheckingShort),
    );
    expect(checkingSize.width, closeTo(90.3, 0.8));
    expect(checkingSize.height, 48);
    final material = tester.widget<Material>(
      find
          .descendant(
            of: statusButton(testL10n.updateCheckingShort),
            matching: find.byType(Material),
          )
          .first,
    );
    final scheme = Theme.of(
      tester.element(statusButton(testL10n.updateCheckingShort)),
    ).colorScheme;
    expect(material.color, scheme.onSurface.withValues(alpha: 0.12));
    // 圆环不再延迟：进入检测中就直接显示（不先闪一下 update 图标）
    expect(find.byType(M3eLoadingIndicator), findsOneWidget);
    expect(
      tester.widget<M3eLoadingIndicator>(find.byType(M3eLoadingIndicator)).size,
      44,
    );
    expect(find.byIcon(app_icons.Icons.update), findsNothing);

    completer.complete([rel('99.0.0')]);
    await tester.pumpAndSettle();
    expect(find.text(testL10n.updateFoundTitle), findsOneWidget);
  });

  testWidgets('检测失败：错误码、重新检测，手动检测失败给提示条', (tester) async {
    _fetchReleases = () async => throw httpError(403);
    final harness = await pumpUpdatePage(tester);

    await tester.tap(statusButton(testL10n.updateCheck));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.updates.status, UpdateStatus.failed);
    // 卡片标题 + 提示条各一处
    expect(find.text(testL10n.updateFailed), findsNWidgets(2));
    expect(find.text(testL10n.updateReachFailed('HTTP 403')), findsOneWidget);
    expect(statusButton(testL10n.updateRecheck), findsOneWidget);

    // 提示条约 2 秒后退场，卡片上的失败状态保留
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.updateFailed), findsOneWidget);
  });

  testWidgets('更新通道：单选弹窗；切换后清掉旧结果', (tester) async {
    var calls = 0;
    _fetchReleases = () async {
      calls++;
      return [rel('99.0.0')];
    };
    final harness = await pumpUpdatePage(tester, autoCheck: false);
    await tester.tap(statusButton(testL10n.updateCheck));
    await tester.pumpAndSettle();
    expect(harness.updates.status, UpdateStatus.available);
    expect(calls, 1);

    final initialChannel =
        harness.environment.settingsState.store.updateChannel;
    final nextChannel = initialChannel == 'stable' ? 'beta' : 'stable';
    final nextChannelLabel = nextChannel == 'stable'
        ? testL10n.updateChannelStable
        : testL10n.updateChannelBeta;

    await tester.tap(find.text(testL10n.updateChannel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(nextChannelLabel),
      ),
    );
    await tester.pumpAndSettle();

    expect(harness.environment.settingsState.store.updateChannel, nextChannel);
    expect(find.text(nextChannelLabel), findsOneWidget);
    // 旧通道的结果被清掉：回到未检测更新，且没有偷偷再请求
    expect(harness.updates.status, UpdateStatus.idle);
    expect(find.text(testL10n.updateNotChecked), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('自动检查更新：开关可切换并落到设置', (tester) async {
    final harness = await pumpUpdatePage(tester);
    expect(harness.environment.settingsState.store.updateAutoCheck, isTrue);

    await tester.tap(find.text(testL10n.updateAutoCheck));
    await tester.pumpAndSettle();
    expect(harness.environment.settingsState.store.updateAutoCheck, isFalse);
  });

  testWidgets('iOS：卡片显示不支持，隐藏通道与自动检查（列表组 1 保留）', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final harness = await pumpUpdatePage(tester);

      expect(harness.updates.supported, isFalse);
      expect(find.text(testL10n.updateUnsupported), findsOneWidget);
      // 卡片没有按钮
      expect(find.byType(M3eButton), findsNothing);
      // 列表组 1 正常显示，列表组 2 隐藏
      expect(find.text(testL10n.updateVersionInfo), findsOneWidget);
      expect(find.text(testL10n.updateChangelog), findsOneWidget);
      expect(find.text(testL10n.updateChannel), findsNothing);
      expect(find.text(testL10n.updateAutoCheck), findsNothing);
    } finally {
      // 必须在本测试体内恢复：框架会在测试体结束后、tearDown 之前断言调试变量
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
