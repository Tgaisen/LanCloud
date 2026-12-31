import 'package:animations/animations.dart' show SharedAxisTransition;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/predictive_back_transitions.dart';
import 'package:lancloud/ui/profile_page.dart';
import 'package:lancloud/ui/scroll_tint.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/profile_page_test_support.dart';

import 'support/l10n_test_support.dart';

void main() {
  testWidgets('「我的」视图：显示账号、网页版、设置与关于', (tester) async {
    final app = AppEnvironment();
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(testL10n.notLoggedIn), findsOneWidget);
    expect(find.text(testL10n.switchAccountShort), findsOneWidget);
    expect(find.text(testL10n.showCookie), findsNothing);
    // 单栏态三组也都有分组小标题（账号 / 设置 / 应用）
    expect(find.text(testL10n.accountTitle), findsOneWidget);
    expect(find.text(testL10n.appSection), findsOneWidget);
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(find.text(testL10n.recycleBin), findsOneWidget);
    expect(find.text(testL10n.settings), findsOneWidget);
    expect(find.text(testL10n.update), findsOneWidget);
    expect(find.text(testL10n.about), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.router), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.view_cozy), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.text_snippet), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.cloud_done), findsOneWidget);
    for (final title in [
      testL10n.webManagement,
      testL10n.userCenter,
      testL10n.recycleBin,
    ]) {
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, title),
      );
      expect(
        (tile.trailing as Icon).icon,
        app_icons.Icons.chevron_right,
        reason: '$title 应使用进入页面右箭头',
      );
    }
    final accountHeader = find.descendant(
      of: find.widgetWithText(M3eSectionHeader, testL10n.accountTitle),
      matching: find.text(testL10n.accountTitle),
    );
    final accountTile = find
        .descendant(
          of: find.byType(SegmentedList).first,
          matching: find.byType(ListTile),
        )
        .first;
    expect(tester.getTopLeft(accountHeader).dx, 16);
    expect(
      tester.getTopLeft(accountHeader).dx,
      closeTo(tester.getTopLeft(accountTile).dx, 0.01),
    );
    app.dispose();
  });

  testWidgets('个人中心入口打开网页端与移动端选择弹窗', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final entry = tester.widget<ListTile>(
      find.widgetWithText(ListTile, testL10n.userCenter),
    );
    expect((entry.trailing as Icon).icon, app_icons.Icons.chevron_right);

    await tester.tap(find.text(testL10n.userCenter));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.choosePersonalCenter), findsOneWidget);
    expect(find.text(testL10n.personalCenterWeb), findsOneWidget);
    expect(find.text(testL10n.personalCenterWebSubtitle), findsOneWidget);
    expect(find.text(testL10n.personalCenterMobile), findsOneWidget);
    expect(find.text(testL10n.personalCenterMobileSubtitle), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byIcon(app_icons.Icons.chevron_right),
      ),
      findsNWidgets(2),
    );
    expect(
      tester.getTopLeft(find.text(testL10n.personalCenterWeb)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.personalCenterMobile)).dy),
    );
  });

  testWidgets('「我的」末尾留白：不再自己叠加固定 96（由 shellBottomBarInset 统一补）', (
    tester,
  ) async {
    Future<int> tailSpacerCount({required bool floating}) async {
      final app = AppEnvironment();
      app.settingsState.store.floatingNavBar = floating;
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProfileTestProviders.value(
          value: app,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: const ProfilePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final count = tester
          .widgetList<SizedBox>(find.byType(SizedBox))
          .where((box) => box.height == 96)
          .length;
      app.dispose();
      return count;
    }

    // 两种底栏样式都不该再自己塞一段 96：底栏让位统一由
    // shellBottomBarInset（= 外壳 extendBody 补进来的 padding.bottom）承担
    expect(await tailSpacerCount(floating: true), 0);
    expect(await tailSpacerCount(floating: false), 0);
  });

  testWidgets('窄屏「我的」：整页连同 AppBar 使用 iOS 视差进出', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.iOS,
            pageTransitionsTheme: kLanCloudPageTransitionsTheme,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder appBarTitle(String text) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(text));
    const expectedBarrierColor = Color(0x18000000);
    Color? activeBarrierColor() {
      final barriers = tester.widgetList<AnimatedModalBarrier>(
        find.byType(AnimatedModalBarrier),
      );
      expect(barriers, hasLength(1));
      return barriers.single.color.value;
    }

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(CupertinoPageTransition), findsWidgets);
    expect(
      ModalRoute.of(tester.element(find.text(testL10n.downloadDir)))
          ?.barrierColor,
      expectedBarrierColor,
    );
    final forwardBarrier = activeBarrierColor()!;
    expect(forwardBarrier.a, greaterThan(0));
    expect(forwardBarrier.a, lessThan(expectedBarrierColor.a));
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    // 新页面的 AppBar 随整页从右侧进入。
    expect(
      tester.getTopLeft(appBarTitle(testL10n.categoryTransferConnection)).dx,
      greaterThan(0),
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.webManagement), findsNothing);
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(activeBarrierColor()!.a, closeTo(expectedBarrierColor.a, 1e-6));

    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(CupertinoPageTransition), findsWidgets);
    final backwardBarrier = activeBarrierColor()!;
    expect(backwardBarrier.a, greaterThan(0));
    expect(backwardBarrier.a, lessThan(expectedBarrierColor.a));
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    expect(
      tester.getTopLeft(appBarTitle(testL10n.categoryTransferConnection)).dx,
      greaterThan(0),
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsNothing);
    expect(find.byType(AnimatedModalBarrier), findsNothing);
  });

  testWidgets('窄屏桌面窗口：「我的」详情沿用水平 Shared Axis 整页转场', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.windows,
            pageTransitionsTheme: kLanCloudPageTransitionsTheme,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(
      ModalRoute.of(tester.element(find.text(testL10n.downloadDir)))
          ?.barrierColor,
      isNull,
    );
    expect(find.byType(AnimatedModalBarrier), findsNothing);
    expect(
      find.ancestor(
        of: find.text(testL10n.webManagement),
        matching: find.byType(SharedAxisTransition),
      ),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.text(testL10n.downloadDir),
        matching: find.byType(SharedAxisTransition),
      ),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.text(testL10n.downloadDir),
        matching: find.byType(CupertinoPageTransition),
      ),
      findsNothing,
    );
    final scaffoldColor = Theme.of(
      tester.element(find.byType(SharedAxisTransition).first),
    ).scaffoldBackgroundColor;
    expect(
      find.ancestor(
        of: find.text(testL10n.webManagement),
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == scaffoldColor,
        ),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: find.byType(AppBar),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.downloadDir), findsOneWidget);

    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await tester.pumpAndSettle();
    await tester.tap(advancedTile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(find.byType(CupertinoPageTransition), findsNothing);
    expect(
      find.ancestor(
        of: find.text(testL10n.downloadDir),
        matching: find.byType(SharedAxisTransition),
      ),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.text(testL10n.advanced),
        matching: find.byType(SharedAxisTransition),
      ),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.text(testL10n.downloadDir),
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == scaffoldColor,
        ),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('窄屏 macOS：按 PC 端使用 Shared Axis 而非 Cupertino', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.macOS,
            pageTransitionsTheme: kLanCloudPageTransitionsTheme,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(
      find.ancestor(
        of: find.text(testL10n.webManagement),
        matching: find.byType(SharedAxisTransition),
      ),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.text(testL10n.downloadDir),
        matching: find.byType(SharedAxisTransition),
      ),
      findsWidgets,
    );
    // 旧页原有的 Cupertino 包装仍可在被代理停用的子层中，不能作为驱动层。
    expect(
      find.ancestor(
        of: find.text(testL10n.downloadDir),
        matching: find.byType(CupertinoPageTransition),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('窄屏逐级进出时，新页面不继承上一页的顶栏收起位置', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    app.settingsState.store.hideTopBar = true;
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.windows,
            pageTransitionsTheme: kLanCloudPageTransitionsTheme,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder appBarWithTitle(String title) => find.ancestor(
      of: find.descendant(of: find.byType(AppBar), matching: find.text(title)),
      matching: find.byType(AppBar),
    );
    // 仅驱动页面自己的收起进度回调，避免把用例绑定到滚动惯性细节。
    final rootProgress = tester.widget<ScrollTint>(
      find.byType(ScrollTint).hitTestable(),
    );
    expect(rootProgress.onBarsHidden, isNotNull);
    rootProgress.onBarsHidden!(1);
    await tester.pumpAndSettle();
    expect(app.navigation.topBarHide.value, closeTo(1, 0.01));
    expect(
      tester.getTopLeft(appBarWithTitle(testL10n.tabProfile)).dy,
      lessThan(0),
    );
    await tester.ensureVisible(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    expect(app.navigation.topBarHide.value, greaterThan(0));

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    expect(
      appBarWithTitle(testL10n.categoryTransferConnection),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(appBarWithTitle(testL10n.categoryTransferConnection))
          .dy,
      closeTo(0, 0.5),
    );

    // 收起二级页顶栏，再从搜索结果之外进入第三级页面。
    final detailProgress = tester.widget<ScrollTint>(
      find.byType(ScrollTint).hitTestable(),
    );
    expect(detailProgress.onBarsHidden, isNotNull);
    detailProgress.onBarsHidden!(1);
    await tester.pumpAndSettle();
    expect(
      tester
          .getTopLeft(appBarWithTitle(testL10n.categoryTransferConnection))
          .dy,
      lessThan(0),
    );
    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await tester.pumpAndSettle();
    expect(
      tester
          .getTopLeft(appBarWithTitle(testL10n.categoryTransferConnection))
          .dy,
      lessThan(0),
    );
    await tester.tap(advancedTile);
    await tester.pumpAndSettle();
    expect(appBarWithTitle(testL10n.advanced), findsOneWidget);
    expect(
      tester.getTopLeft(appBarWithTitle(testL10n.advanced)).dy,
      closeTo(0, 0.5),
    );

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(
      appBarWithTitle(testL10n.categoryTransferConnection),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(appBarWithTitle(testL10n.categoryTransferConnection))
          .dy,
      closeTo(0, 0.5),
    );

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarWithTitle(testL10n.tabProfile), findsOneWidget);
    expect(
      tester.getTopLeft(appBarWithTitle(testL10n.tabProfile)).dy,
      closeTo(0, 0.5),
    );
  });

  testWidgets('独立打开的「我的」页：返回键先退详情层，再关闭页面', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          navigatorKey: navigatorKey,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const ProfilePage()),
                ),
                child: const Text('打开我的'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage, skipOffstage: false), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.text(testL10n.webManagement), findsOneWidget);
    expect(app.navigation.profileDetailActive, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsNothing);
    expect(find.text('打开我的'), findsOneWidget);
  });

  testWidgets('「我的」切到别的标签页再切回来，滚动位置保留', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    // 视口做小一点，让「我的」内容可滚动
    tester.view.physicalSize = const Size(400, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final pager = PageController(initialPage: 2);
    addTearDown(pager.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: PageView(
              controller: pager,
              children: const [
                Center(child: Text('home')),
                Center(child: Text('drive')),
                ProfilePage(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    ScrollPosition pageScroll() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ProfilePage),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    expect(pageScroll().maxScrollExtent, greaterThan(0));
    pageScroll().jumpTo(pageScroll().maxScrollExtent);
    await tester.pumpAndSettle();
    final offset = pageScroll().pixels;
    expect(offset, greaterThan(0));

    // 切到最左边再切回来（相隔两页，PageView 不会保活相邻页之外的状态）
    pager.jumpToPage(0);
    await tester.pumpAndSettle();
    pager.jumpToPage(2);
    await tester.pumpAndSettle();
    expect(pageScroll().pixels, offset);
  });
}
