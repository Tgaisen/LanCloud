import 'dart:convert';

import 'package:animations/animations.dart' show SharedAxisTransition;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/backup/backup_dependencies.dart';
import 'package:lancloud/core/backup/backup_service.dart';
import 'package:lancloud/core/backup/backup_service_provider.dart';
import 'package:lancloud/core/backup/webdav_client.dart';
import 'package:lancloud/core/backup/webdav_store.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/login_page.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/restore_page.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

Future<void> _noopReload() async {}

BackupDependencies backupDependenciesFor(AppEnvironment environment) =>
    BackupStoreDependencies(
      accounts: environment.accountState.store,
      settings: environment.settingsState.store,
      db: environment.db,
      reloadCallback: _noopReload,
    );

class _NoopWebdavStore extends WebdavStore {
  @override
  Future<void> saveServer({
    required String url,
    required String username,
    required String password,
    required String path,
    String backupPassphrase = '',
  }) async {}
}

class _FakeOnboardingBackupService extends BackupService {
  _FakeOnboardingBackupService(AppEnvironment environment)
    : super(backupDependenciesFor(environment), webdav: _NoopWebdavStore());

  bool restored = false;

  @override
  Future<void> restoreFromString(
    String content, {
    String? passphrase,
    bool mergeFavorites = false,
    bool restoreAccounts = true,
  }) async {
    restored = true;
  }

  @override
  Future<List<WebdavEntry>> remoteBackupsWithConnection({
    required String url,
    required String username,
    required String password,
    required String path,
    CancelToken? cancelToken,
  }) async => const [
    WebdavEntry(name: 'lancloud-latest.json', href: '', size: 64),
  ];

  @override
  Future<String> webdavDownloadWithConnection(
    String name, {
    required String url,
    required String username,
    required String password,
    required String path,
    CancelToken? cancelToken,
  }) async => jsonEncode({
    'app': 'lancloud',
    'format': 3,
    'sections': <String>[],
    'tables': <String, Object?>{},
  });
}

Widget host(
  Widget home, {
  AppEnvironment? environment,
  BackupService? backupService,
  ThemeData? theme,
}) {
  final current = environment ?? AppEnvironment();
  addTearDown(current.dispose);
  return ProviderScope(
    overrides: [
      accountStateProvider.overrideWithValue(current.accountState),
      lanzouClientRegistryProvider.overrideWithValue(current.clientRegistry),
      driveStateProvider.overrideWithValue(current.drive),
      backupServiceProvider.overrideWithValue(
        backupService ?? BackupService(backupDependenciesFor(current)),
      ),
      navigationAppearanceSettingsStateProvider.overrideWithValue(
        current.navigationAppearanceSettings,
      ),
      navigationStateProvider.overrideWithValue(current.navigation),
    ],
    child: MaterialApp(
      theme: theme,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      home: home,
    ),
  );
}

void main() {
  testWidgets('登录弹窗：标题「登录」+ 两个入口，Cookie 输入在弹窗内', (tester) async {
    await tester.pumpWidget(
      host(
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showLoginSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.login), findsOneWidget);
    expect(find.text(testL10n.webLogin), findsOneWidget);
    expect(find.text(testL10n.cookieLogin), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text(testL10n.cookieLogin));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.howToGetCookie), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('兜底登录页内容与弹窗一致（页面内没有 Cookie 输入框）', (tester) async {
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.login), findsOneWidget);
    expect(find.text(testL10n.webLogin), findsOneWidget);
    expect(find.text(testL10n.cookieLogin), findsOneWidget);
    expect(find.text(testL10n.restoreExistingBackup), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('安全存储重置后明确提示需要重新登录且保留其他数据', (tester) async {
    await tester.pumpWidget(
      host(const LoginPage(firstRun: true, credentialsResetNotice: true)),
    );
    await tester.pumpAndSettle();

    expect(find.text(testL10n.secureStorageResetTitle), findsOneWidget);
    expect(
      find.textContaining(testL10n.secureStorageResetMessage),
      findsOneWidget,
    );
  });

  testWidgets('开始使用页使用 MD3E 图标框而不是重复展示应用 Logo', (tester) async {
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    final iconBox = tester.widget<M3eShapedIcon>(find.byType(M3eShapedIcon));
    expect(iconBox.size, 88);
    expect(iconBox.iconSize, 44);
    expect(iconBox.icon, app_icons.Icons.person);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('宽屏添加账号：左品牌列保持原几何，右窗格按 16 / 1000dp 规则留白', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(const LoginPage()));
    await tester.pumpAndSettle();

    final brandIcon = find.byType(M3eShapedIcon);
    final loginHeader = find.widgetWithText(M3eSectionHeader, testL10n.login);
    final webLogin = find.widgetWithText(ListTile, testL10n.webLogin);
    // 1600dp：原左栏从 240dp 起、宽 592dp；扣掉正文卡片右侧 8dp 后，
    // 右窗格从 880dp 延伸到 1592dp，可用 712dp，不足 1032dp，
    // 因此左右各留普通页的 16dp，内容宽 680dp。
    expect(tester.getTopLeft(brandIcon).dx, closeTo(240, 0.01));
    expect(tester.getTopLeft(loginHeader).dx, closeTo(896, 0.01));
    expect(tester.getSize(loginHeader).width, closeTo(680, 0.01));
    expect(tester.getSize(webLogin).width, closeTo(680, 0.01));

    tester.view.physicalSize = const Size(2400, 800);
    await tester.pumpAndSettle();

    // 2400dp：左栏仍从原居中行位置 640dp 起；右窗格可用 1112dp，
    // 内容保持 1000dp，左右各扩张到 56dp。
    expect(tester.getTopLeft(brandIcon).dx, closeTo(640, 0.01));
    expect(tester.getTopLeft(loginHeader).dx, closeTo(1336, 0.01));
    expect(tester.getSize(loginHeader).width, closeTo(1000, 0.01));
    expect(tester.getSize(webLogin).width, closeTo(1000, 0.01));
  });

  testWidgets('大屏登录页使用登录 / 恢复两个列表组，并可进入备份来源选择', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(
        const LoginPage(firstRun: true),
        theme: ThemeData(platform: TargetPlatform.android),
      ),
    );
    await tester.pumpAndSettle();

    final scheme = Theme.of(tester.element(find.byType(LoginPage))).colorScheme;
    final cardFinder = find.byKey(const ValueKey('onboarding-main-card'));
    expect(cardFinder, findsOneWidget);
    final cardRect = tester.getRect(cardFinder);
    expect(cardRect.left, moreOrLessEquals(336, epsilon: 0.01));
    expect(cardRect.top, 8);
    expect(cardRect.right, 1192);
    expect(cardRect.bottom, 792);
    expect(
      tester.widget<Material>(cardFinder).color,
      Theme.of(tester.element(cardFinder)).scaffoldBackgroundColor,
    );
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      scheme.surfaceContainer,
    );
    expect(
      tester.getRect(find.byType(M3eShapedIcon)).right,
      lessThan(cardRect.left),
    );
    expect(find.text(testL10n.login), findsOneWidget);
    expect(find.text(testL10n.restoreGroupTitle), findsOneWidget);
    final loginHeader = find.widgetWithText(M3eSectionHeader, testL10n.login);
    expect(loginHeader, findsOneWidget);
    expect(tester.getSize(loginHeader).width, 824);
    final restore = find.widgetWithText(
      ListTile,
      testL10n.restoreExistingBackup,
    );
    expect(restore, findsOneWidget);
    expect(tester.widget<ListTile>(restore).subtitle, isNull);
    expect(
      find.widgetWithText(OutlinedButton, testL10n.restoreExistingBackup),
      findsNothing,
    );
    expect(tester.getSize(restore).width, moreOrLessEquals(824, epsilon: 0.01));

    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(find.byType(RestorePage), findsOneWidget);
    expect(find.text(testL10n.startUsingTitle), findsOneWidget);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isFalse,
    );
    final restoreCardRect = tester.getRect(cardFinder);
    final appBarRect = tester.getRect(find.byType(AppBar));
    expect(restoreCardRect.left, cardRect.left);
    expect(restoreCardRect.top, kToolbarHeight);
    expect(restoreCardRect.right, cardRect.right);
    expect(restoreCardRect.bottom, cardRect.bottom);
    expect(restoreCardRect.top, closeTo(appBarRect.bottom, 0.01));
    expect(find.byType(Md3eBodyCard), findsNothing);
    expect(find.text(testL10n.restoreIntro), findsOneWidget);
    final restoreHeader = find.widgetWithText(
      M3eSectionHeader,
      testL10n.restoreIntro,
    );
    expect(restoreHeader, findsOneWidget);
    expect(tester.getSize(restoreHeader).width, 824);
    expect(find.text(testL10n.restoreLocalSource), findsOneWidget);
    expect(find.text(testL10n.restoreCloudSource), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, testL10n.restoreLocalSource),
        matching: find.byIcon(app_icons.Icons.chevron_right),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, testL10n.restoreCloudSource),
        matching: find.byIcon(app_icons.Icons.chevron_right),
      ),
      findsNothing,
    );

    await tester.tap(find.text(testL10n.restoreCloudSource));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    // 阶段切换时，右卡片、AppBar 与正文属于同一整页视觉，一起位移。
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(find.byType(CupertinoPageTransition), findsNothing);
    expect(cardFinder, findsNWidgets(2));
    final stageAppBars = find.byType(AppBar);
    expect(stageAppBars, findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: stageAppBars,
      ),
      findsNWidgets(2),
    );
    // 逐个读取两个卡片矩形，再与 AppBar 左缘配对比较。
    final cardLefts = <double>[];
    for (var i = 0; i < 2; i++) {
      cardLefts.add(tester.getRect(cardFinder.at(i)).left);
    }
    final appBarLefts = <double>[];
    for (var i = 0; i < 2; i++) {
      appBarLefts.add(tester.getRect(stageAppBars.at(i)).left);
    }
    cardLefts.sort();
    appBarLefts.sort();
    for (var i = 0; i < 2; i++) {
      expect(cardLefts[i], closeTo(appBarLefts[i], 0.01));
    }

    await tester.pumpAndSettle();
    expect(tester.getRect(cardFinder), restoreCardRect);
    expect(tester.getRect(find.byType(AppBar)).bottom, restoreCardRect.top);
    expect(find.byType(TextField), findsNWidgets(4));
    expect(find.text(testL10n.webdavBackupPassphrase), findsNothing);
    expect(find.text(testL10n.restoreConnect), findsOneWidget);
    expect(
      find.widgetWithText(M3eSectionHeader, testL10n.webdavRestoreIntro),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.widgetWithText(M3eButton, testL10n.restoreConnect)),
      const Size(360, 48),
    );
    // 后续引导页的主要操作也使用统一的 MD3E 按钮组件。
    expect(
      tester
          .widget<M3eButton>(
            find.widgetWithText(M3eButton, testL10n.restoreConnect),
          )
          .style,
      M3EButtonStyle.filled,
    );
    expect(find.text('建议使用 HTTPS，避免 WebDAV 密码在不安全连接中传输。'), findsNothing);
  });

  testWidgets('宽屏进入和退出恢复时卡片按前进后退方向交接', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    const cardKey = ValueKey('onboarding-main-card');
    final landingBefore = tester.getRect(find.byKey(cardKey));
    expect(landingBefore.top, 8);

    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(find.byType(CupertinoPageTransition), findsNothing);
    final openingCards = find.byKey(cardKey);
    expect(openingCards, findsNWidgets(2));
    final openingRects = [
      tester.getRect(openingCards.at(0)),
      tester.getRect(openingCards.at(1)),
    ];
    final landingOut = openingRects.singleWhere((rect) => rect.top < 10);
    final restoreIn = openingRects.singleWhere((rect) => rect.top > 50);
    expect(landingOut.left, lessThan(landingBefore.left));
    expect(restoreIn.left, greaterThan(landingBefore.left));
    expect(restoreIn.top, kToolbarHeight);

    await tester.pumpAndSettle();
    final restoreSettled = tester.getRect(find.byKey(cardKey));
    expect(restoreSettled.left, landingBefore.left);
    expect(restoreSettled.top, kToolbarHeight);
    expect(
      restoreSettled.top,
      closeTo(tester.getRect(find.byType(AppBar)).bottom, 0.01),
    );

    await tester.tap(find.byIcon(app_icons.Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(find.byType(CupertinoPageTransition), findsNothing);
    final closingCards = find.byKey(cardKey);
    expect(closingCards, findsNWidgets(2));
    final closingRects = [
      tester.getRect(closingCards.at(0)),
      tester.getRect(closingCards.at(1)),
    ];
    final restoreOut = closingRects.singleWhere((rect) => rect.top > 50);
    final landingIn = closingRects.singleWhere((rect) => rect.top < 10);
    expect(restoreOut.left, greaterThan(restoreSettled.left));
    expect(landingIn.left, lessThan(restoreSettled.left));
    expect(landingIn.top, 8);

    await tester.pumpAndSettle();
    expect(find.byType(RestorePage), findsNothing);
    expect(tester.getRect(find.byKey(cardKey)), landingBefore);
  });

  testWidgets('低于 840dp 时仍推入独立的恢复页', (tester) async {
    tester.view.physicalSize = const Size(839, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('onboarding-main-card')), findsNothing);
    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RestorePage), findsOneWidget);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isTrue,
    );
    expect(find.byType(Md3eBodyCard), findsOneWidget);
  });

  testWidgets('宽屏内嵌恢复在缩窄后保留填写状态并可返回入口', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();
    final restoreState = tester.state(find.byType(RestorePage));
    await tester.tap(find.text(testL10n.restoreCloudSource));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).at(0),
      'https://dav.example.com/dav/',
    );
    await tester.enterText(find.byType(TextField).at(1), 'user');
    await tester.enterText(find.byType(TextField).at(2), 'password');

    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(RestorePage)), same(restoreState));
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isFalse,
    );
    expect(find.byType(Md3eBodyCard), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
      'https://dav.example.com/dav/',
    );

    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(RestorePage)), same(restoreState));
    expect(find.byKey(const ValueKey('onboarding-main-card')), findsOneWidget);
    expect(find.byType(Md3eBodyCard), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      'user',
    );

    await tester.tap(find.byIcon(app_icons.Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.restoreIntro), findsOneWidget);
    await tester.tap(find.byIcon(app_icons.Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.byType(RestorePage), findsNothing);
    expect(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
      findsOneWidget,
    );
    expect(find.text(testL10n.restoreDataDone), findsNothing);
  });

  testWidgets('宽屏内嵌恢复缩窄后返回入口仍按整页转场', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(
        const LoginPage(firstRun: true),
        theme: ThemeData(platform: TargetPlatform.windows),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RestorePage), findsOneWidget);

    // 宽屏内嵌向导缩窄后继续由同一宿主保留恢复页，但改为整页承载。
    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpAndSettle();
    expect(find.byType(RestorePage), findsOneWidget);
    expect(find.byType(Md3eBodyCard), findsOneWidget);

    await tester.tap(find.byIcon(app_icons.Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    // 退场恢复页与进场的开始使用入口同时存在，且由 SharedAxis 驱动。
    expect(find.byType(RestorePage), findsOneWidget);
    expect(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
      findsOneWidget,
    );
    expect(find.byType(SharedAxisTransition), findsWidgets);

    await tester.pumpAndSettle();
    expect(find.byType(RestorePage), findsNothing);
    expect(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
      findsOneWidget,
    );
  });

  testWidgets('宽屏内嵌仅恢复数据后回到入口并提示继续登录', (tester) async {
    final environment = AppEnvironment();
    final service = _FakeOnboardingBackupService(environment);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(
        const LoginPage(firstRun: true),
        environment: environment,
        backupService: service,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.restoreCloudSource));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).at(0),
      'https://dav.example.com/dav/',
    );
    await tester.enterText(find.byType(TextField).at(1), 'user');
    await tester.enterText(find.byType(TextField).at(2), 'password');
    await tester.tap(find.text(testL10n.restoreConnect));
    await tester.pumpAndSettle();
    expect(find.text('lancloud-latest.json'), findsOneWidget);
    await tester.tap(find.text('lancloud-latest.json'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(M3eButton, testL10n.restoreData));
    await tester.pumpAndSettle();
    expect(service.restored, isTrue);
    expect(find.byType(RestorePage), findsNothing);
    expect(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
      findsOneWidget,
    );
    expect(find.text(testL10n.restoreDataDone), findsOneWidget);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isFalse,
    );
  });

  testWidgets('HTTP WebDAV 继续连接前弹出不安全连接提醒', (tester) async {
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.restoreCloudSource));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).at(0),
      'http://dav.example.com/',
    );
    await tester.enterText(find.byType(TextField).at(1), 'user');
    await tester.enterText(find.byType(TextField).at(2), 'password');
    await tester.tap(find.text(testL10n.restoreConnect));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.restoreInsecureTitle), findsOneWidget);
    expect(find.text(testL10n.restoreInsecureMessage), findsOneWidget);
    expect(find.text(testL10n.continueLabel), findsOneWidget);
    expect(find.text(testL10n.cancel), findsOneWidget);

    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.restoreInsecureTitle), findsNothing);
  });

  testWidgets('恢复页顶栏随滚动渐变并收纳', (tester) async {
    final environment = AppEnvironment();
    environment.settingsState.store.hideTopBar = true;
    tester.view.physicalSize = const Size(400, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(const LoginPage(firstRun: true), environment: environment),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.restoreCloudSource));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(400, 320);
    await tester.pumpAndSettle();

    final initialBar = tester.widget<TopBarOverlay>(find.byType(TopBarOverlay));
    final initialTop = tester.getTopLeft(find.byType(AppBar)).dy;
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();

    final scrolledBar = tester.widget<TopBarOverlay>(
      find.byType(TopBarOverlay),
    );
    expect(scrolledBar.background, isNot(initialBar.background));
    expect(tester.getTopLeft(find.byType(AppBar)).dy, lessThan(initialTop));

    // 回到顶部后切到大屏宽度并略微上滑：已推入的恢复页切换为左品牌、右卡片，
    // 正文必须随顶栏收起被裁剪，不能画进顶栏区域。
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1200, 360);
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -24),
    );
    await tester.pumpAndSettle();

    final cardFinder = find.byKey(const ValueKey('onboarding-main-card'));
    expect(cardFinder, findsOneWidget);
    expect(find.byType(Md3eBodyCard), findsNothing);
    final cardRect = tester.getRect(cardFinder);
    final clipFinder = find.byKey(const ValueKey('restore-pane-content-clip'));
    expect(clipFinder, findsOneWidget);
    final clip = tester.widget<ClipPath>(clipFinder);
    final clipBounds = clip.clipper!
        .getClip(tester.getSize(clipFinder))
        .getBounds();
    final clipTop = tester.getTopLeft(clipFinder).dy + clipBounds.top;
    final appBarBottom = tester.getBottomLeft(find.byType(AppBar).last).dy;
    expect(clipTop, closeTo(appBarBottom, 0.01));
    expect(clipTop, greaterThan(cardRect.top - 0.01));
    expect(clipTop, lessThan(cardRect.top + kToolbarHeight));
  });

  testWidgets('从恢复页直接返回时不会误报数据已恢复', (tester) async {
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(ListTile, testL10n.restoreExistingBackup),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(app_icons.Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.restoreDataDone), findsNothing);
    expect(find.text(testL10n.restoreExistingBackup), findsOneWidget);
  });

  testWidgets('开始使用页使用透明的沉浸式系统栏', (tester) async {
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find
          .descendant(
            of: find.byType(LoginPage),
            matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          )
          .first,
    );
    expect(region.value.statusBarColor, Colors.transparent);
    expect(region.value.systemNavigationBarColor, Colors.transparent);
    expect(region.value.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('兜底登录页铺满屏幕高度（回弹不截断）', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    // 滚动视图占满整屏：iOS 回弹时内容不会被缩水的高度截断
    expect(tester.getSize(find.byType(SingleChildScrollView)).height, 800);
  });

  testWidgets('Cookie 登录入口使用 badge 图标且不显示右箭头', (tester) async {
    await tester.pumpWidget(host(const LoginPage(firstRun: true)));
    await tester.pumpAndSettle();

    final cookieTile = find.widgetWithText(ListTile, testL10n.cookieLogin);
    expect(
      find.descendant(
        of: cookieTile,
        matching: find.byIcon(app_icons.Icons.badge_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cookieTile,
        matching: find.byIcon(Icons.chevron_right),
      ),
      findsNothing,
    );
  });

  testWidgets('Cookie 登录输入框使用统一的 MD3E error state', (tester) async {
    await tester.pumpWidget(
      host(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showCookieLoginDialog(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(testL10n.saveAndLogin));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.errorText, testL10n.pleasePasteCookie);
    expect(find.text(testL10n.pleasePasteCookie), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.error), findsOneWidget);
  });
}
