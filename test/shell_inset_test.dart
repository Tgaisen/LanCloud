import 'package:animations/animations.dart' show SharedAxisTransition;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/account_session.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_runtime_state.dart';
import 'package:lancloud/core/cache_page_settings_state.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/data/settings_store_provider.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/language_clipboard_settings_state.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/search_settings_state.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/favorites_page.dart';
import 'package:lancloud/ui/profile_page.dart';
import 'package:lancloud/ui/predictive_back_transitions.dart';
import 'package:lancloud/ui/scroll_tint.dart';
import 'package:lancloud/ui/top_level_transition.dart';
import 'package:lancloud/ui/transfers_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart'
    show EmptyTransferStore, buildTransferManagerForEnvironment;
import 'support/profile_page_test_support.dart' show ProfileTestProviders;

/// 固定推进若干帧，避免首页的加载指示器让无关用例在 `pumpAndSettle` 上超时。
Future<void> _pumpProfileMotion(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // PageTransitionSwitcher 在动画完成后下一帧才卸载退场内容。
  await tester.pump();
}

Widget _rootShellHost(
  AppEnvironment environment,
  TransferManager transfers, {
  ThemeData? theme,
}) => ProviderScope(
  overrides: [
    settingsStoreProvider.overrideWithValue(environment.settingsState.store),
    accountStateProvider.overrideWithValue(environment.accountState),
    accountSessionProvider.overrideWithValue(environment.accountSession),
    appDbProvider.overrideWithValue(environment.db),
    driveStateProvider.overrideWithValue(environment.drive),
    appRuntimeStateProvider.overrideWithValue(environment.runtimeState),
    cachePageSettingsStateProvider.overrideWithValue(
      environment.cachePageSettings,
    ),
    languageClipboardSettingsStateProvider.overrideWithValue(
      environment.languageClipboardSettings,
    ),
    lanzouClientRegistryProvider.overrideWithValue(environment.clientRegistry),
    listHomeSettingsStateProvider.overrideWithValue(
      environment.listHomeSettings,
    ),
    transferManagerProvider.overrideWithValue(transfers),
    navigationAppearanceSettingsStateProvider.overrideWithValue(
      environment.navigationAppearanceSettings,
    ),
    navigationStateProvider.overrideWithValue(environment.navigation),
    searchSettingsStateProvider.overrideWithValue(environment.searchSettings),
    mcpServerControllerProvider.overrideWithValue(environment.mcpServer),
  ],
  child: MaterialApp(
    theme: theme,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: const RootShell(),
  ),
);

Future<void> _profileBackGesture(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? args,
]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    SystemChannels.backGesture.codec.encodeMethodCall(MethodCall(method, args)),
    (ByteData? _) {},
  );
  await tester.pump();
}

Map<String, Object?> _profileBackEvent(double progress) => <String, Object?>{
  'progress': progress,
  'swipeEdge': 0,
  'touchOffset': <double>[10 + progress * 400, 300],
};

/// 「我的」专项用例的轻量外壳：保留底栏参与路由视差，但不构建首页和真实数据库。
class _ProfileShellHarness extends StatelessWidget {
  const _ProfileShellHarness();

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.sizeOf(context).width >= kProfileTwoPaneBreakpoint;
    return Scaffold(
      extendBody: !large,
      body: const ProfilePage(tabIndex: 4),
      bottomNavigationBar: large
          ? null
          : SizedBox(
              height: 80,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [Text(testL10n.tabHome), Text(testL10n.tabProfile)],
              ),
            ),
    );
  }
}

Widget _profileShellHost(
  AppEnvironment environment,
  TransferManager transfers, {
  ThemeData? theme,
}) {
  // 该轻量外壳只显示「我的」，同步激活视图编号以匹配真实 RootShell。
  environment.navigation.activeTab.value = 4;
  return ProfileTestProviders.value(
    value: environment,
    transferManager: transfers,
    child: MaterialApp(
      theme: theme,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      home: const _ProfileShellHarness(),
    ),
  );
}

Widget _favoritesHost(
  AppEnvironment environment,
  TransferManager transfers,
) => ProviderScope(
  overrides: [
    accountStateProvider.overrideWithValue(environment.accountState),
    lanzouClientRegistryProvider.overrideWithValue(environment.clientRegistry),
    appDbProvider.overrideWithValue(environment.db),
    driveStateProvider.overrideWithValue(environment.drive),
    listHomeSettingsStateProvider.overrideWithValue(
      environment.listHomeSettings,
    ),
    navigationAppearanceSettingsStateProvider.overrideWithValue(
      environment.navigationAppearanceSettings,
    ),
    navigationStateProvider.overrideWithValue(environment.navigation),
    searchSettingsStateProvider.overrideWithValue(environment.searchSettings),
    transferManagerProvider.overrideWithValue(transfers),
  ],
  child: MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: const ScrollTint(child: FavoritesPage(tabIndex: 3)),
  ),
);

/// 外壳页面末尾要补的底栏留白 = 底栏总高度（含系统导航栏）。
/// CustomScrollView 不会自动消费 MediaQuery 的 padding，各页都得显式补这一段，
/// 所以这里把四种情形固定成测试，避免以后再各写一套。
void main() {
  double? insetIn(BuildContext context) => shellBottomBarInset(context);

  double? cardGapIn(BuildContext context) => shellBodyCardGap(context);

  testWidgets('正文卡片底部留白：根壳 + 大屏 8dp（别的组合为 0）', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    double? value;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              value = cardGapIn(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(value, 8);
  });

  testWidgets('正文卡片底部留白：小屏为 0（让位由底栏负责）', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    double? value;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              value = cardGapIn(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(value, 0);
  });

  testWidgets('正文卡片底部留白：push 出来的独立页面为 0（外面已套卡片）', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    double? value;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: Builder(
                        builder: (context) {
                          value = cardGapIn(context);
                          return const SizedBox();
                        },
                      ),
                    ),
                  ),
                ),
                child: Text(testL10n.open),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text(testL10n.open));
    await tester.pumpAndSettle();
    expect(value, 0);
  });

  testWidgets('大屏外壳：一般页面让开卡片底部 8dp，「我的」页左窗格通到窗口底边', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);
    await tester.pumpWidget(_rootShellHost(environment, transfers));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TopBarOverlay>(find.byType(TopBarOverlay)).background,
      Colors.transparent,
    );
    expect(find.byIcon(app_icons.Icons.browse_outlined), findsWidgets);

    // 首页（外壳里的页面）：正文让开卡片底部的 8dp
    final homeScroll = find.byType(CustomScrollView).first;
    expect(tester.getRect(homeScroll).bottom, 792);

    // 切到「我的」：左窗格（导航区）通到窗口底边，右卡片仍留 8dp
    await tester.tap(find.text(testL10n.tabProfile));
    await tester.pumpAndSettle();
    final panes = find.descendant(
      of: find.byType(ProfilePage),
      matching: find.byType(CustomScrollView),
    );
    expect(panes, findsNWidgets(2));
    expect(tester.getRect(panes.at(0)).bottom, 800);
    expect(tester.getRect(panes.at(1)).bottom, 792);
  });

  testWidgets('大屏顶栏按钮距窗口 8dp，正文与两栏详情卡片仍让开 8dp', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.settingsState.store.navShowTransfers = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _rootShellHost(
        environment,
        transfers,
        theme: buildLanCloudTheme(
          brightness: Brightness.light,
          seed: const Color(0xFF6750A4),
          oledDark: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Rect actionSurfaceRect(Finder action) => tester.getRect(
      find.descendant(of: action, matching: find.byType(Material)).first,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(testL10n.tabTransfers),
      ),
    );
    await tester.pumpAndSettle();

    final transfersAppBar = find
        .descendant(
          of: find.byType(TransfersPage),
          matching: find.byType(AppBar),
        )
        .first;
    final transfersAction = find.descendant(
      of: transfersAppBar,
      matching: find.byType(AppBarIconAction),
    );
    expect(transfersAction, findsOneWidget);
    final transfersButton = actionSurfaceRect(transfersAction);
    expect(transfersButton.size, const Size(40, 40));
    expect(1200 - transfersButton.right, closeTo(8, 0.01));

    final transferClipFinder = find.descendant(
      of: find.byType(TransfersPage),
      matching: find.byKey(const ValueKey('shell-body-content-clip')),
    );
    final transferClip = tester.widget<ClipPath>(transferClipFinder);
    final transferClipRect = tester.getRect(transferClipFinder);
    final transferBodyBounds = transferClip.clipper!
        .getClip(tester.getSize(transferClipFinder))
        .getBounds();
    expect(transferClipRect.width - transferBodyBounds.right, closeTo(8, 0.01));

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(testL10n.tabProfile),
      ),
    );
    await _pumpProfileMotion(tester);
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);

    final profileAppBar = find
        .descendant(of: find.byType(ProfilePage), matching: find.byType(AppBar))
        .first;
    final profileAction = find.descendant(
      of: profileAppBar,
      matching: find.byType(AppBarIconAction),
    );
    expect(profileAction, findsOneWidget);
    final profileButton = actionSurfaceRect(profileAction);
    expect(profileButton.size, const Size(40, 40));
    expect(1200 - profileButton.right, closeTo(8, 0.01));
    expect(
      tester
          .widget<Positioned>(find.byKey(const ValueKey('profile-detail-card')))
          .right,
      8,
    );

    // 外壳首页初始化会挂 10 秒数据库锁计时器，结束时推进假时钟清理。
    await tester.pump(const Duration(seconds: 11));
    await _pumpProfileMotion(tester);
  });

  testWidgets('关闭横滑时直接跳到目标页，卡片高度在透明接缝处切换', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.settingsState.store
      ..swipeTabs = false
      ..navShowTransfers = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(_rootShellHost(environment, transfers));
    await tester.pumpAndSettle();

    final pager = tester.widget<PageView>(find.byType(PageView)).controller!;
    expect(find.byType(TopLevelTransition), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TopLevelTransition),
        matching: find.byType(PageView),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TopLevelTransition),
        matching: find.byKey(const ValueKey('shell-body-card')),
      ),
      findsOneWidget,
    );
    double cardTop() => tester
        .widget<Positioned>(find.byKey(const ValueKey('shell-body-card')))
        .top!;
    final bodyClipFinder = find.byKey(
      const ValueKey('shell-body-content-clip'),
    );
    double bodyClipTop() {
      final clip = tester.widget<ClipPath>(bodyClipFinder);
      return clip.clipper!
          .getClip(tester.getSize(bodyClipFinder))
          .getBounds()
          .top;
    }

    final homeTop = cardTop();
    expect(bodyClipFinder, findsOneWidget);
    expect(bodyClipTop(), closeTo(homeTop, 0.01));
    final transfersDestination = find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text(testL10n.tabTransfers),
    );

    await tester.tap(transfersDestination);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 69));
    expect(pager.page, 0);
    expect(cardTop(), homeTop);

    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(pager.page, 2);
    expect(cardTop(), closeTo(homeTop + kTransfersTabBarHeight, 0.01));
    expect(bodyClipTop(), closeTo(cardTop(), 0.01));

    await tester.pumpAndSettle();
  });

  testWidgets('开启横滑时保留水平翻页与卡片高度过渡', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.settingsState.store
      ..swipeTabs = true
      ..navShowTransfers = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(_rootShellHost(environment, transfers));
    await tester.pumpAndSettle();

    final pager = tester.widget<PageView>(find.byType(PageView)).controller!;
    double cardTop() => tester
        .widget<Positioned>(find.byKey(const ValueKey('shell-body-card')))
        .top!;
    final homeTop = cardTop();
    final transfersTop = homeTop + kTransfersTabBarHeight;

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(testL10n.tabTransfers),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(pager.page, inExclusiveRange(0, 2));
    expect(cardTop(), inExclusiveRange(homeTop, transfersTop));

    await tester.pumpAndSettle();
    expect(pager.page, 2);
    expect(cardTop(), closeTo(transfersTop, 0.01));
  });

  testWidgets('外壳任务角标随运行中任务数更新', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);
    transfers.tasks.add(
      TransferTask(
        id: 't1',
        kind: TransferKind.upload,
        name: 'a.zip',
        accountUid: '100002',
      )..status = TransferStatus.running,
    );

    await tester.pumpWidget(_rootShellHost(environment, transfers));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('1')),
      findsOneWidget,
    );

    transfers.cancel('t1');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('1')),
      findsNothing,
    );
  });

  testWidgets('隐藏底栏的传输 / 收藏页在大屏独立打开时裁剪正文并展开顶栏', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.settingsState.store.navShowTransfers = false;
    environment.settingsState.store.navShowFavorites = false;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _rootShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.android,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await tester.pumpAndSettle();
    environment.navigation
      ..topBarHide.value = 0.6
      ..barsHide.value = 0.6
      ..switchTab(2);

    await tester.pumpAndSettle();

    expect(find.byType(TransfersPage), findsOneWidget);
    final transfersRoute = ModalRoute.of(
      tester.element(find.byType(TransfersPage)),
    );
    expect(transfersRoute, isA<LanCloudPageRoute<void>>());
    expect(
      transfersRoute?.barrierColor,
      kLanCloudCupertinoPageTransitionBarrierColor,
    );
    expect(environment.navigation.topBarHide.value, 0);
    expect(environment.navigation.barsHide.value, 0);
    final transfersAppBar = find
        .descendant(
          of: find.byType(TransfersPage),
          matching: find.byType(AppBar),
        )
        .first;
    expect(tester.getTopLeft(transfersAppBar).dy, closeTo(0, 0.5));

    double clipTop() {
      final clipFinder = find.byKey(const ValueKey('shell-body-content-clip'));
      expect(clipFinder, findsOneWidget);
      final clip = tester.widget<ClipPath>(clipFinder);
      return clip.clipper!.getClip(tester.getSize(clipFinder)).getBounds().top;
    }

    double frameCardTop() => tester
        .widget<Positioned>(find.byKey(const ValueKey('md3e-card-background')))
        .top!;
    expect(clipTop(), closeTo(frameCardTop(), 0.01));

    Navigator.of(tester.element(find.byType(TransfersPage))).pop();
    await tester.pumpAndSettle();
    environment.navigation.switchTab(3);
    await tester.pumpAndSettle();

    expect(find.byType(FavoritesPage), findsOneWidget);
    final favoritesRoute = ModalRoute.of(
      tester.element(find.byType(FavoritesPage)),
    );
    expect(favoritesRoute, isA<LanCloudPageRoute<void>>());
    expect(
      favoritesRoute?.barrierColor,
      kLanCloudCupertinoPageTransitionBarrierColor,
    );
    expect(clipTop(), closeTo(frameCardTop(), 0.01));
  });

  testWidgets('跨越宽窄布局阈值时，标签页、滚动与多选状态保持', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.settingsState.store.navShowTransfers = true;
    environment.settingsState.store.navShowFavorites = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(_rootShellHost(environment, transfers));
    await tester.pumpAndSettle();
    transfers.tasks.addAll([
      for (var i = 0; i < 20; i++)
        TransferTask(
          id: 't$i',
          kind: TransferKind.download,
          name: 'file-$i.zip',
          accountUid: '100002',
        )..status = TransferStatus.done,
    ]);
    await tester.pump();
    await tester.tap(find.text(testL10n.tabTransfers).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.download).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.multiSelect));
    await tester.pumpAndSettle();

    final shellBeforeResize = tester.state(find.byType(RootShell));
    final pagerBeforeResize = tester.state(find.byType(PageView));
    final stateBeforeResize = tester.state(find.byType(TransfersPage));
    final scheme = Theme.of(tester.element(find.byType(TransfersPage)))
        .colorScheme;
    Color selectionColor() => tester
        .widget<Material>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('transfers-selection-appbar')),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!;
    double selectionOpacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(const ValueKey('transfers-selection-appbar')),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(selectionOpacity(), 1);
    expect(selectionColor(), scheme.surface);

    final transferList = find.descendant(
      of: find.byType(TransfersPage),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(transferList, const Offset(0, -240));
    await tester.pumpAndSettle();
    final scrollOffset = tester
        .state<ScrollableState>(
          find.descendant(of: transferList, matching: find.byType(Scrollable)),
        )
        .position
        .pixels;
    expect(scrollOffset, greaterThan(0));
    expect(selectionColor(), scheme.surfaceContainer);

    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();

    expect(tester.state(find.byType(RootShell)), same(shellBeforeResize));
    expect(tester.state(find.byType(PageView)), same(pagerBeforeResize));
    expect(
      tester.state(find.byType(TransfersPage)),
      same(stateBeforeResize),
      reason: '宽窄布局切换只应重排外壳，不应重建标签页',
    );
    expect(selectionOpacity(), 1);
    expect(selectionColor(), scheme.surfaceContainer);
    expect(find.text(testL10n.download).hitTestable(), findsOneWidget);

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(TransfersPage)), same(stateBeforeResize));
    expect(selectionOpacity(), 1);
    expect(selectionColor(), scheme.surfaceContainer);
    // 宽布局列数更多，可用滚动范围可能变短，位置会被合法地夹到新上限；
    // 关键是仍离开顶部且页面 State 没有重建。
    expect(
      tester
          .state<ScrollableState>(
            find.descendant(
              of: transferList,
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels,
      greaterThan(0),
    );

    await tester.tapAt(
      tester
          .getRect(find.byKey(const ValueKey('transfers-selection-appbar')))
          .center,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .state<ScrollableState>(
            find.descendant(
              of: transferList,
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels,
      closeTo(0, 0.5),
    );
  });

  testWidgets('收藏页跨越宽窄布局保留搜索，多选顶栏随滚动变色', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.settingsState.store.navShowFavorites = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await environment.db.addFavorite(
          kind: 'shareFile',
          name: 'favorite-$i.txt',
          ref: 'https://example.com/$i',
        );
      }
    });
    await tester.pumpWidget(_favoritesHost(environment, transfers));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'favorite');
    await tester.pumpAndSettle();

    final favoritesBeforeResize = tester.state(find.byType(FavoritesPage));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'favorite',
    );

    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();
    expect(
      tester.state(find.byType(FavoritesPage)),
      same(favoritesBeforeResize),
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'favorite',
    );

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(
      tester.state(find.byType(FavoritesPage)),
      same(favoritesBeforeResize),
    );
    await tester.tap(find.byTooltip(testL10n.closeSearch));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.multiSelect));
    await tester.pumpAndSettle();

    Material selectionMaterial() => tester.widget<Material>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('favorites-selection-appbar')),
            matching: find.byType(Material),
          )
          .first,
    );
    final scheme = Theme.of(tester.element(find.byType(FavoritesPage)))
        .colorScheme;
    expect(selectionMaterial().color, scheme.surface);

    await tester.drag(
      find.descendant(
        of: find.byType(FavoritesPage),
        matching: find.byType(CustomScrollView),
      ),
      const Offset(0, -240),
    );
    await tester.pumpAndSettle();
    expect(selectionMaterial().color, scheme.surfaceContainer);
    final favoritesScroll = find.descendant(
      of: find.byType(FavoritesPage),
      matching: find.byType(CustomScrollView),
    );
    expect(
      tester
          .state<ScrollableState>(
            find.descendant(
              of: favoritesScroll,
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels,
      greaterThan(0),
    );
    await tester.tapAt(
      tester
          .getRect(find.byKey(const ValueKey('favorites-selection-appbar')))
          .center,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .state<ScrollableState>(
            find.descendant(
              of: favoritesScroll,
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels,
      closeTo(0, 0.5),
    );
    expect(
      tester.state(find.byType(FavoritesPage)),
      same(favoritesBeforeResize),
    );
    await tester.tap(find.byTooltip(testL10n.exitSelection));
    await tester.pumpAndSettle();
  });

  testWidgets('「我的」窄屏进入类别后变宽进入双栏，再缩窄仍停留在原类别', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(_profileShellHost(environment, transfers));
    await _pumpProfileMotion(tester);
    expect(find.text(testL10n.tabHome).hitTestable(), findsOneWidget);

    Finder appBarTitle(String text) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(text));
    Finder profileScrolls() => find.byType(CustomScrollView);

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    expect(find.text(testL10n.webManagement), findsNothing);
    expect(find.text(testL10n.tabHome).hitTestable(), findsNothing);
    expect(profileScrolls(), findsOneWidget);
    expect(environment.navigation.profileDetailActive, isTrue);

    // 搜索词属于当前类别路由：跨断点不丢失，也不因单栏分支而被清空。
    await tester.tap(find.byTooltip(testL10n.searchSettings));
    await _pumpProfileMotion(tester);
    await tester.enterText(find.byType(TextField), testL10n.download);
    await _pumpProfileMotion(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      testL10n.download,
    );

    // 839dp 已进入侧栏内单栏：路由撤下、由 ProfilePage 页内承载详情；
    // 到 840dp 才进一步投影成左右双栏。
    tester.view.physicalSize = const Size(839, 800);
    await _pumpProfileMotion(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      testL10n.download,
    );
    expect(find.text(testL10n.downloadDir), findsWidgets);
    expect(find.text(testL10n.webManagement), findsNothing);
    expect(profileScrolls(), findsOneWidget);

    tester.view.physicalSize = const Size(840, 800);
    await _pumpProfileMotion(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      testL10n.download,
    );
    expect(find.text(testL10n.downloadDir), findsWidgets);
    expect(find.text(testL10n.webManagement), findsNothing);
    expect(profileScrolls(), findsNWidgets(2));

    // 再缩回窄屏仍停在同一类别，不回到「我的」列表；系统返回才回到列表。
    tester.view.physicalSize = const Size(400, 800);
    await _pumpProfileMotion(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      testL10n.download,
    );
    expect(find.text(testL10n.downloadDir), findsWidgets);
    expect(find.text(testL10n.webManagement), findsNothing);
    expect(profileScrolls(), findsOneWidget);

    // 第一次返回退出搜索，第二次才离开类别回到「我的」列表。
    await tester.binding.handlePopRoute();
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    expect(find.text(testL10n.tabHome).hitTestable(), findsNothing);

    await tester.binding.handlePopRoute();
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.tabProfile), findsOneWidget);
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(find.text(testL10n.tabHome).hitTestable(), findsOneWidget);
    expect(environment.navigation.profileDetailActive, isFalse);
  });

  testWidgets('PC 中宽屏：侧栏内单栏详情保留卡片、裁剪和透明顶栏', (tester) async {
    tester.view.physicalSize = const Size(760, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _rootShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.windows,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await _pumpProfileMotion(tester);
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(testL10n.tabProfile),
      ),
    );
    await _pumpProfileMotion(tester);

    final profileFinder = find.byType(ProfilePage);
    expect(profileFinder, findsOneWidget);
    final profileState = tester.state<State<ProfilePage>>(profileFinder);
    expect(find.byKey(const ValueKey('shell-body-card')), findsOneWidget);
    expect(
      find.descendant(
        of: profileFinder,
        matching: find.byType(CustomScrollView),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TopBarOverlay>(
            find.descendant(
              of: profileFinder,
              matching: find.byType(TopBarOverlay),
            ),
          )
          .background,
      Colors.transparent,
    );

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(find.byType(CupertinoPageTransition), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: find.byType(AppBar),
      ),
      findsWidgets,
    );
    await _pumpProfileMotion(tester);

    // 详情仍在同一个外壳正文卡片和同一个 ProfilePage State 中。
    expect(tester.state<State<ProfilePage>>(profileFinder), same(profileState));
    expect(find.byKey(const ValueKey('shell-body-card')), findsOneWidget);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(
      find.descendant(
        of: profileFinder,
        matching: find.byType(CustomScrollView),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: profileFinder, matching: find.byType(AppBar)),
      findsOneWidget,
    );

    final clipFinder = find.descendant(
      of: profileFinder,
      matching: find.byKey(const ValueKey('shell-body-content-clip')),
    );
    expect(clipFinder, findsOneWidget);
    final clip = tester.widget<ClipPath>(clipFinder);
    expect(
      clip.clipper!.getClip(tester.getSize(clipFinder)).getBounds().top,
      closeTo(tester.getBottomLeft(find.byType(AppBar)).dy, 0.01),
    );

    Color barBackground() => tester
        .widget<TopBarOverlay>(
          find.descendant(
            of: profileFinder,
            matching: find.byType(TopBarOverlay),
          ),
        )
        .background;
    expect(barBackground(), Colors.transparent);
    final scroll = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find
                    .descendant(
                      of: profileFinder,
                      matching: find.byType(CustomScrollView),
                    )
                    .hitTestable()
                    .first,
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    scroll.jumpTo(120);
    await _pumpProfileMotion(tester);
    expect(scroll.pixels, greaterThan(0));
    expect(barBackground(), Colors.transparent);

    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    await _pumpProfileMotion(tester);
    expect(find.text(testL10n.webManagement), findsOneWidget);
    // 让外壳首页初始化的数据库锁计时器结束，避免测试尾部遗留 FakeTimer。
    await tester.pump(const Duration(seconds: 11));
    await _pumpProfileMotion(tester);
  });

  testWidgets('移动端中宽屏：单栏详情使用 Cupertino，并保留外壳卡片', (tester) async {
    tester.view.physicalSize = const Size(760, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _rootShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.android,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await _pumpProfileMotion(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(testL10n.tabProfile),
      ),
    );
    await _pumpProfileMotion(tester);

    await tester.ensureVisible(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(CupertinoPageTransition), findsWidgets);
    expect(find.byType(SharedAxisTransition), findsNothing);
    expect(
      find.descendant(
        of: find.byType(CupertinoPageTransition),
        matching: find.byType(AppBar),
      ),
      findsWidgets,
    );
    await _pumpProfileMotion(tester);
    expect(find.byKey(const ValueKey('shell-body-card')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ProfilePage),
        matching: find.byType(CustomScrollView),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 11));
    await _pumpProfileMotion(tester);
  });

  testWidgets('「我的」宽屏进入二级页后缩窄保留层级，返回逐级生效', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _profileShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.windows,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await _pumpProfileMotion(tester);
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);

    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await _pumpProfileMotion(tester);
    await tester.tap(advancedTile);
    await _pumpProfileMotion(tester);
    Finder appBarTitle(String text) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(text));
    expect(appBarTitle(testL10n.advanced), findsOneWidget);

    // 宽屏二级页缩成窄屏后，直接显示同一二级页而不是类别页或列表页。
    tester.view.physicalSize = const Size(400, 800);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(appBarTitle(testL10n.advanced), findsOneWidget);
    expect(find.text(testL10n.apiHost), findsOneWidget);
    expect(
      find.text(testL10n.categoryTransferConnection).hitTestable(),
      findsNothing,
    );
    final restoredRoute = ModalRoute.of(
      tester.element(appBarTitle(testL10n.advanced)),
    )!;
    expect(
      restoredRoute.animation!.value,
      closeTo(1, 0.001),
      reason: '宽度变化恢复路由时应直接到位，不重播纵向/横向转场',
    );

    // 第一次返回只退到类别层；此时再展宽就恢复双栏并选中该类别。
    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(restoredRoute.animation!.value, inExclusiveRange(0, 1));
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    expect(find.text(testL10n.advancedHint), findsNothing);

    tester.view.physicalSize = const Size(1200, 800);
    await _pumpProfileMotion(tester);
    final profileScrolls = find.descendant(
      of: find.byType(ProfilePage),
      matching: find.byType(CustomScrollView),
    );
    expect(profileScrolls, findsNWidgets(2));
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    // 大宽屏顶层类别没有返回按钮；它的返回语义由外壳统一处理。
    expect(find.byTooltip('返回'), findsNothing);
    expect(environment.navigation.profileDetailActive, isTrue);
  });

  testWidgets('「我的」在别视图时缩窄不弹出详情，切回后再恢复当前层级', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _rootShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.windows,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await _pumpProfileMotion(tester);

    Finder railItem(String label) => find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text(label),
    );

    await tester.tap(railItem(testL10n.tabProfile));
    await _pumpProfileMotion(tester);
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);
    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await _pumpProfileMotion(tester);
    await tester.tap(advancedTile);
    await _pumpProfileMotion(tester);
    expect(find.text(testL10n.apiHost), findsOneWidget);

    // 切到首页后再缩窄：不能把离屏「我的」的详情路由推到根导航器上。
    await tester.tap(railItem(testL10n.tabHome));
    await _pumpProfileMotion(tester);
    expect(environment.navigation.activeTab.value, 0);
    tester.view.physicalSize = const Size(400, 800);
    await _pumpProfileMotion(tester);
    expect(environment.navigation.activeTab.value, 0);
    expect(find.text(testL10n.apiHost), findsNothing);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
      isFalse,
    );

    // 真正切回「我的」时，再瞬时恢复并显示之前停留的二级页。
    await tester.tap(find.text(testL10n.tabProfile).hitTestable());
    await _pumpProfileMotion(tester);
    expect(environment.navigation.activeTab.value, 4);
    expect(find.text(testL10n.apiHost), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text(testL10n.advanced),
      ),
      findsOneWidget,
    );
    expect(
      tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
      isTrue,
    );

    // 推进假时钟清理首页初始化的数据库锁计时器。
    await tester.pump(const Duration(seconds: 11));
    await _pumpProfileMotion(tester);
  });

  testWidgets('大宽屏顶层类别无返回按钮，返回键回启动页，缩成中宽屏恢复层级返回', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _rootShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.windows,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await _pumpProfileMotion(tester);

    Finder railProfile() => find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text(testL10n.tabProfile),
    );
    Finder appBarTitle(String text) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(text));

    await tester.tap(railProfile());
    await _pumpProfileMotion(tester);
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);

    // 右栏二级页仍可返回类别；退到类别后不再出现返回按钮。
    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await _pumpProfileMotion(tester);
    await tester.tap(advancedTile);
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.advanced), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);

    // 顶层类别按系统返回直接交给外壳回启动页，不经过“账号管理”。
    await tester.binding.handlePopRoute();
    await _pumpProfileMotion(tester);
    expect(environment.navigation.activeTab.value, 0);

    // 再进“我的”保留所选类别；缩为中宽屏后恢复返回按钮。
    await tester.tap(railProfile());
    await _pumpProfileMotion(tester);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);

    tester.view.physicalSize = const Size(760, 800);
    await _pumpProfileMotion(tester);
    expect(find.byTooltip('返回'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await _pumpProfileMotion(tester);
    expect(environment.navigation.activeTab.value, 4);
    expect(appBarTitle(testL10n.tabProfile), findsOneWidget);
    expect(find.text(testL10n.webManagement), findsOneWidget);

    // 中宽屏先退到“我的”首页，再按返回才离开到启动页。
    await tester.binding.handlePopRoute();
    await _pumpProfileMotion(tester);
    expect(environment.navigation.activeTab.value, 0);

    // 外壳首页初始化会挂 10 秒数据库锁计时器，结束时推进假时钟清理。
    await tester.pump(const Duration(seconds: 11));
    await _pumpProfileMotion(tester);
  });

  testWidgets('「我的」小屏换页后顶栏底色按当前页面滚动位置重新对齐', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(_profileShellHost(environment, transfers));
    await _pumpProfileMotion(tester);

    final profile = find.byType(ProfilePage);
    final scheme = Theme.of(tester.element(profile)).colorScheme;
    Color barBackgroundFor(String title) => tester
        .widget<TopBarOverlay>(
          find.ancestor(
            of: find.descendant(
              of: find.byType(AppBar),
              matching: find.text(title),
            ),
            matching: find.byType(TopBarOverlay),
          ),
        )
        .background;
    ScrollPosition scrollPosition() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView).hitTestable().first,
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    Future<void> pumpTint() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // 列表离开顶部：顶栏变为容器色，随后进入位于顶部的新页面应立即恢复。
    expect(scrollPosition().maxScrollExtent, greaterThan(0));
    await tester.drag(
      find.byType(CustomScrollView).hitTestable().first,
      const Offset(0, -160),
    );
    await pumpTint();
    expect(scrollPosition().pixels, greaterThan(0));
    expect(barBackgroundFor(testL10n.tabProfile), isNot(scheme.surface));
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);
    expect(scrollPosition().pixels, 0);
    expect(
      barBackgroundFor(testL10n.categoryTransferConnection),
      scheme.surface,
    );

    // 返回时原列表仍保留滚动位置，底色也应继续正确；滚回顶部后恢复。
    await tester.tap(find.byTooltip('返回'));
    await _pumpProfileMotion(tester);
    expect(scrollPosition().pixels, greaterThan(0));
    expect(barBackgroundFor(testL10n.tabProfile), isNot(scheme.surface));
    scrollPosition().jumpTo(0);
    await pumpTint();
    expect(barBackgroundFor(testL10n.tabProfile), scheme.surface);

    // 从顶部列表进入另一个详情页并滚离顶部，返回时列表仍在顶部。
    await tester.tap(find.text(testL10n.categoryBehaviorPermissions));
    await _pumpProfileMotion(tester);
    expect(scrollPosition().pixels, 0);
    expect(scrollPosition().maxScrollExtent, greaterThan(0));
    await tester.drag(
      find.byType(CustomScrollView).hitTestable().first,
      const Offset(0, -160),
    );
    await pumpTint();
    expect(scrollPosition().pixels, greaterThan(0));
    expect(
      barBackgroundFor(testL10n.categoryBehaviorPermissions),
      isNot(scheme.surface),
    );

    // 返回仍位于顶部的列表页时，顶栏必须按新页面位置恢复为 surface。
    await tester.tap(find.byTooltip('返回'));
    await _pumpProfileMotion(tester);
    expect(scrollPosition().pixels, 0);
    expect(barBackgroundFor(testL10n.tabProfile), scheme.surface);
  });

  testWidgets('Android 预测性返回：我的详情整页跟手，底栏随上一页让位', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例'),
    );
    environment.accountState.store.activeUid = '100002';
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      _profileShellHost(
        environment,
        transfers,
        theme: ThemeData(
          platform: TargetPlatform.android,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
      ),
    );
    await _pumpProfileMotion(tester);
    final homeLabel = find.text(testL10n.tabHome, skipOffstage: false);
    final initialHomeLeft = tester.getTopLeft(homeLabel.last).dx;

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await _pumpProfileMotion(tester);
    final detailTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text(testL10n.categoryTransferConnection),
    );
    final initialDetailLeft = tester.getTopLeft(detailTitle).dx;
    const expectedBarrierColor = Color(0x18000000);
    double barrierAlpha() {
      final barriers = tester.widgetList<AnimatedModalBarrier>(
        find.byType(AnimatedModalBarrier),
      );
      expect(barriers, hasLength(1));
      return barriers.single.color.value!.a;
    }

    expect(
      ModalRoute.of(tester.element(detailTitle))?.barrierColor,
      expectedBarrierColor,
    );
    expect(barrierAlpha(), closeTo(expectedBarrierColor.a, 1e-6));

    await _profileBackGesture(tester, 'startBackGesture', _profileBackEvent(0));
    await _profileBackGesture(
      tester,
      'updateBackGestureProgress',
      _profileBackEvent(0.4),
    );
    expect(
      tester.getTopLeft(detailTitle).dx,
      greaterThan(initialDetailLeft + 100),
    );
    expect(
      tester.getTopLeft(homeLabel.last).dx,
      lessThan(initialHomeLeft - 40),
    );
    final draggingBarrierAlpha = barrierAlpha();
    expect(draggingBarrierAlpha, greaterThan(0));
    expect(draggingBarrierAlpha, lessThan(expectedBarrierColor.a));

    await _profileBackGesture(tester, 'cancelBackGesture');
    await _pumpProfileMotion(tester);
    expect(detailTitle, findsOneWidget);
    expect(tester.getTopLeft(detailTitle).dx, closeTo(initialDetailLeft, 0.5));
    expect(barrierAlpha(), closeTo(expectedBarrierColor.a, 1e-6));

    await _profileBackGesture(tester, 'startBackGesture', _profileBackEvent(0));
    await _profileBackGesture(
      tester,
      'updateBackGestureProgress',
      _profileBackEvent(0.4),
    );
    await _profileBackGesture(tester, 'commitBackGesture');
    await _pumpProfileMotion(tester);
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(find.text(testL10n.tabHome).hitTestable(), findsOneWidget);
    expect(environment.navigation.profileDetailActive, isFalse);
    expect(find.byType(AnimatedModalBarrier), findsNothing);
  });

  testWidgets('外壳 + 小屏底栏：留白 = 底栏总高度（含系统导航栏）', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    const barHeight = 80.0 + 24.0;
    double? value;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: const SizedBox(height: barHeight),
          body: Builder(
            builder: (context) {
              value = insetIn(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(value, barHeight);
  });

  testWidgets('外壳 + 悬浮底栏：同样按底栏总高度（92 + 系统导航栏）', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    const barHeight = 92.0 + 24.0;
    double? value;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: const SizedBox(height: barHeight),
          body: Builder(
            builder: (context) {
              value = insetIn(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(value, barHeight);
  });

  testWidgets('大屏（底栏在侧边）：不再补留白', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    double? value;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            value = insetIn(context);
            return const Scaffold();
          },
        ),
      ),
    );
    expect(value, 0);
  });

  testWidgets('独立页面（非首个路由）：只补系统导航栏', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    double? value;
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) => Builder(
          builder: (inner) {
            value = insetIn(inner);
            return const Scaffold();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(value, 24);
  });
}
