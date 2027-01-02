import 'package:animations/animations.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/backup_options_page.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/licenses_page.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/profile_page.dart';
import 'package:lancloud/ui/top_level_transition.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/profile_page_test_support.dart';

import 'support/l10n_test_support.dart';

double centeredContentWidth(Rect pane) {
  final available = pane.width - kM3eSectionPagePadding.horizontal;
  return available < kProfileDetailPaneContentMaxWidth
      ? available
      : kProfileDetailPaneContentMaxWidth;
}

double centeredContentLeft(Rect pane) {
  return pane.left + (pane.width - centeredContentWidth(pane)) / 2;
}

void main() {
  testWidgets('大屏「我的」：两栏列表-详情，切换类别换详情', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    final backupService = NoopBackupService(app);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        backupService: backupService,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 左窗格：账号 / 设置 5 大类 / 关于；默认选中账号，右窗格是账号面板
    // 三个分组都有小标题（账号 / 设置 / 应用），账号条目改名「账号管理」
    expect(find.text(testL10n.accountTitle), findsOneWidget);
    // 「账号管理」既是左窗格条目，也是右窗格顶栏标题
    expect(find.text(testL10n.accountManagement), findsNWidgets(2));
    expect(find.text(testL10n.settings), findsOneWidget);
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);
    expect(find.text(testL10n.about), findsOneWidget);
    expect(find.text(testL10n.appSection), findsOneWidget);
    expect(find.text(testL10n.switchAccountShort), findsOneWidget);
    expect(find.text(testL10n.webManagement), findsOneWidget);
    // 顶栏标题跟随右窗格；账号 / 关于没有搜索入口，设置类别才有
    Finder appBarTitle(String text) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(text));
    expect(appBarTitle(testL10n.accountManagement), findsOneWidget);
    expect(find.byTooltip(testL10n.searchSettings), findsNothing);

    // 左右窗格之间没有额外间距：两张窗格（各自的滚动视图）直接相接，
    // 左窗格条目自带的 16dp 内边距就是全部（不再是 16 + 16 的双重边距）；
    // 顶栏只盖右窗格，起点与左窗格右缘一致（宽度按最长条目实测）。
    final panes = find.byType(CustomScrollView);
    expect(panes, findsNWidgets(2));
    final paneRight = tester.getRect(panes.at(0)).right;
    final detailPaneRect = tester.getRect(panes.at(1));
    expect(detailPaneRect.left, moreOrLessEquals(paneRight));
    expect(detailPaneRect.right, 1280);
    expect(tester.getTopLeft(find.byType(TopBarOverlay)).dx, paneRight);
    expect(
      tester.getSize(find.byType(TopBarOverlay)).width,
      detailPaneRect.width,
    );
    // 右窗格本身铺满剩余空间，正文列最多 1000dp 并在窗格内居中；
    // 列表组不再额外叠加外边距，隐式列表项即铺满正文列。
    final accountTile = find.widgetWithText(ListTile, testL10n.notLoggedIn);
    final accountRect = tester.getRect(accountTile);
    expect(
      accountRect.width,
      moreOrLessEquals(centeredContentWidth(detailPaneRect), epsilon: 0.01),
    );
    expect(
      accountRect.center.dx,
      moreOrLessEquals(detailPaneRect.center.dx, epsilon: 0.01),
    );
    // 左窗格（导航区）通到窗口底边，不再跟着右卡片让开底部那 8dp；
    // 右卡片照旧留 8dp
    final screenBottom =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getRect(panes.at(0)).bottom, screenBottom);
    expect(tester.getRect(panes.at(1)).bottom, screenBottom - 8);

    // 选中「传输与连接」：右窗格换成该类别的设置页
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.downloadDir), findsOneWidget);
    expect(find.text(testL10n.switchAccountShort), findsNothing);
    final categoryTile = find.widgetWithText(ListTile, testL10n.downloadDir);
    final categoryRect = tester.getRect(categoryTile);
    expect(
      categoryRect.width,
      moreOrLessEquals(centeredContentWidth(detailPaneRect), epsilon: 0.01),
    );
    expect(
      categoryRect.center.dx,
      moreOrLessEquals(detailPaneRect.center.dx, epsilon: 0.01),
    );
    // 两栏标题用类别名（与单栏态 push 出来的类别页一致）
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.byTooltip(testL10n.searchSettings), findsOneWidget);

    // 选中「关于」：右窗格换成关于内容
    await tester.tap(find.text(testL10n.about));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.aboutLicenses), findsOneWidget);
    expect(find.text(testL10n.downloadDir), findsNothing);
    expect(appBarTitle(testL10n.about), findsOneWidget);
    expect(find.byTooltip(testL10n.searchSettings), findsNothing);

    // 选中「更新」：右窗格换成更新页内容（更新在「关于」前面，同一分组）
    await tester.tap(find.text(testL10n.update));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.updateChannel), findsOneWidget);
    expect(find.text(testL10n.aboutLicenses), findsNothing);
    expect(appBarTitle(testL10n.update), findsOneWidget);
  });

  testWidgets('默认窗口尺寸下左窗格可滚动：最后一条「关于」能滚到可见', (tester) async {
    // Windows 默认窗口 856×620 逻辑像素 → 客户区约 841.6×582.4dp，
    // 外壳底部再让开 8dp，左窗格可视高度约 574dp。
    // 「应用」分组加了「更新」后整列超过这个高度：接受滚动（不压缩窗口与
    // 间距），保证最后一条能整条滚进视口即可。
    tester.view.physicalSize = const Size(841, 574);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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

    // 左窗格（两张窗格里的第一个滚动视图）现在有滚动余量；
    // 滚到底后最后一条「关于」整条落在视口里
    final paneScroll = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(CustomScrollView).first,
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(paneScroll.maxScrollExtent, greaterThan(0));
    paneScroll.jumpTo(paneScroll.maxScrollExtent);
    await tester.pumpAndSettle();
    final aboutRect = tester.getRect(find.text(testL10n.about));
    expect(aboutRect.top, greaterThanOrEqualTo(0));
    expect(aboutRect.bottom, lessThanOrEqualTo(574));
  });

  testWidgets('大屏「我的」：左窗格宽度按最长条目自适应（中文比英文窄）', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Future<double> paneWidth(Locale locale) async {
      final app = AppEnvironment();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ProfileTestProviders.value(
          value: app,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: locale,
            home: const ProfilePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 左窗格的滚动视图从 0 开始，右缘就是窗格宽度
      return tester.getRect(find.byType(CustomScrollView).first).right;
    }

    final zh = await paneWidth(const Locale('zh'));
    final en = await paneWidth(const Locale('en'));

    // 中文最长条目只有 5 个字：窗格明显窄于原来写死的 280dp
    expect(zh, lessThan(280));
    // 英文条目更长：窗格更宽，但仍受上限约束
    expect(en, greaterThan(zh));
    expect(en, lessThanOrEqualTo(320));
  });

  testWidgets('大屏二级设置页：高级覆盖项 / 备份与恢复进右窗格，可返回', (tester) async {
    LicenseRegistry.addLicense(() async* {
      yield const LicenseEntryWithLineBreaks(<String>[
        'profile_pane_package',
      ], 'Profile pane license');
    });
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    final backupService = NoopBackupService(app);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        backupService: backupService,
        child: MaterialApp(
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
    double listLeftInset(Finder tile) {
      final pane = tester.getRect(find.byType(CustomScrollView).last);
      return tester.getRect(tile).left - centeredContentLeft(pane);
    }

    double listTopInset(Finder tile) {
      final appBarBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
      return tester.getRect(tile).top - appBarBottom;
    }

    final accountTile = find.widgetWithText(ListTile, testL10n.notLoggedIn);
    // 正文列按 1000dp 上限居中；列表组与外层容器共用 16dp 可见标尺。
    expect(listLeftInset(accountTile), 0);
    expect(listTopInset(accountTile), 16);

    // 传输与连接 → 高级覆盖项：在右窗格内打开（左窗格还在 == 不是整页 push）
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await tester.pumpAndSettle();
    await tester.tap(advancedTile);
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.advanced), findsOneWidget);
    expect(find.text(testL10n.advancedHint), findsOneWidget);
    expect(find.text(testL10n.apiHost), findsOneWidget);
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);

    // 返回：回到类别层
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.categoryTransferConnection), findsOneWidget);
    expect(find.text(testL10n.requestInterval), findsOneWidget);
    expect(find.text(testL10n.advancedHint), findsNothing);

    // 隐私与数据 → 备份与恢复：同样进右窗格
    await tester.tap(find.text(testL10n.categoryPrivacyData));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, testL10n.backupAndRestore));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.backupAndRestore), findsOneWidget);
    expect(find.text(testL10n.localBackup), findsOneWidget);
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);

    // 从备份与恢复继续进入“备份选项”：仍在右窗格，顶栏和确认动作归外层。
    await tester.tap(find.widgetWithText(ListTile, testL10n.backupOptions));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.backupOptions), findsOneWidget);
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    final optionsRect = tester.getRect(find.byType(BackupOptionsPage));
    final paneRect = tester.getRect(find.byType(CustomScrollView).last);
    final contentLeft = centeredContentLeft(paneRect);
    expect(optionsRect.left, closeTo(contentLeft, 0.01));
    expect(
      optionsRect.right,
      closeTo(contentLeft + centeredContentWidth(paneRect), 0.01),
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, testL10n.save))
          .onPressed,
      isNull,
    );
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(BackupOptionsPage),
        matching: find.text(testL10n.backupSectionSettings),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, testL10n.save))
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.backupAndRestore), findsOneWidget);

    // 本地立即备份的选项页使用“备份”标题，也回到同一右窗格。
    await tester.tap(find.widgetWithText(ListTile, testL10n.backupNow));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.backupPageTitle), findsOneWidget);
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.backupAndRestore), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.categoryPrivacyData), findsOneWidget);
    expect(find.text(testL10n.localBackup), findsNothing);

    // 关于 → 开源许可：同样进右窗格
    await tester.tap(find.text(testL10n.about));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, testL10n.aboutLicenses));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.aboutLicenses), findsOneWidget);
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);

    final packageTile = find
        .descendant(
          of: find.byType(LicensesContent),
          matching: find.byType(ListTile),
        )
        .first;
    final packageName =
        (tester.widget<ListTile>(packageTile).title! as Text).data!;
    final packageLeft = tester.getRect(packageTile).left;
    final packageTop = tester.getRect(packageTile).top;
    expect(listLeftInset(packageTile), 0);
    expect(listTopInset(packageTile), 16);
    await tester.tap(packageTile);
    await tester.pumpAndSettle();
    expect(appBarTitle(packageName), findsOneWidget);
    expect(find.byType(LicenseDetailContent), findsOneWidget);
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);
    final detailCard = find.byKey(const ValueKey('license-detail-card-0'));
    expect(tester.getTopLeft(detailCard).dx, closeTo(packageLeft, 0.01));
    expect(tester.getTopLeft(detailCard).dy, closeTo(packageTop, 0.01));

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.aboutLicenses), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(appBarTitle(testL10n.about), findsOneWidget);
  });

  testWidgets('切换窗格内容时把收起的顶栏调出来', (tester) async {
    tester.view.physicalSize = const Size(1200, 500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    app.settingsState.store.hideTopBar = true;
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

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();

    // 上滑把顶栏收起
    await tester.drag(find.text(testL10n.downloadDir), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(app.navigation.topBarHide.value, greaterThan(0));

    // 切换类别：新视图要带着顶栏出现（不再保持收起）
    await tester.tap(find.text(testL10n.categoryAppearanceLayout));
    await tester.pumpAndSettle();
    expect(app.navigation.topBarHide.value, 0);
  });

  testWidgets('大屏右窗格：卡片与 AppBar 作为整页一起参与转场', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TopLevelTransition), findsOneWidget);
    final switcher = tester.widget<PageTransitionSwitcher>(
      find.byType(PageTransitionSwitcher),
    );
    expect(switcher.duration, kTopLevelTransitionDuration);
    final cardFinder = find.byKey(const ValueKey('profile-detail-card'));
    expect(cardFinder, findsOneWidget);
    final contentClipFinder = find.byKey(
      const ValueKey('profile-detail-content-clip'),
    );
    expect(contentClipFinder, findsOneWidget);
    final contentClip = tester.widget<ClipPath>(contentClipFinder);
    final clipBounds = contentClip.clipper!
        .getClip(tester.getSize(contentClipFinder))
        .getBounds();
    final cardTop = tester
        .widget<Positioned>(find.byKey(const ValueKey('profile-detail-card')))
        .top!;
    expect(clipBounds.top, closeTo(cardTop, 0.01));
    expect(
      find.descendant(
        of: contentClipFinder,
        matching: find.byType(CustomScrollView),
      ),
      findsOneWidget,
    );

    // 同级类别切换使用 Top level 视觉。
    await tester.tap(find.text(testL10n.categoryBehaviorPermissions));
    await tester.pump();
    expect(find.byType(TopLevelTransition), findsNWidgets(2));
    // 旧、新右窗格各自作为一个完整页面：卡片与 AppBar 一起淡入淡出。
    expect(cardFinder, findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(TopLevelTransition),
        matching: cardFinder,
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(TopLevelTransition),
        matching: find.byType(AppBar),
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(TopLevelTransition),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();

    // 类别 → 二级页是层级前进，使用水平 Shared Axis。
    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await tester.pumpAndSettle();
    await tester.tap(advancedTile);
    await tester.pump();
    final forwardTransition = tester.widget<SharedAxisTransition>(
      find.byType(SharedAxisTransition).first,
    );
    expect(
      forwardTransition.transitionType,
      SharedAxisTransitionType.horizontal,
    );
    for (final transition in tester.widgetList<SharedAxisTransition>(
      find.byType(SharedAxisTransition),
    )) {
      expect(transition.fillColor, Colors.transparent);
    }
    expect(cardFinder, findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: cardFinder,
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: find.byType(AppBar),
      ),
      findsNWidgets(2),
    );
    expect(
      tester
          .widget<PageTransitionSwitcher>(find.byType(PageTransitionSwitcher))
          .reverse,
      isFalse,
    );
    await tester.pumpAndSettle();

    // 返回上一级是反向 Shared Axis。
    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    expect(find.byType(SharedAxisTransition), findsNWidgets(2));
    expect(cardFinder, findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: find.byType(AppBar),
      ),
      findsNWidgets(2),
    );
    expect(
      tester
          .widget<PageTransitionSwitcher>(find.byType(PageTransitionSwitcher))
          .reverse,
      isTrue,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('大屏备份与恢复：进入立即备份 / 备份选项走水平 SharedAxis', (tester) async {
    await pumpTwoPane(tester);
    await tester.tap(find.text(testL10n.categoryPrivacyData));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, testL10n.backupAndRestore));
    await tester.pumpAndSettle();

    List<SharedAxisTransition> horizontalTransitions() => tester
        .widgetList<SharedAxisTransition>(find.byType(SharedAxisTransition))
        .where(
          (transition) =>
              transition.transitionType == SharedAxisTransitionType.horizontal,
        )
        .toList();

    // 立即备份：进入时旧内容仍在参与退场，转场结束后才让位。
    await tester.tap(find.widgetWithText(ListTile, testL10n.backupNow));
    await tester.pump();
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(find.text(testL10n.localBackup), findsOneWidget);
    final cardFinder = find.byKey(const ValueKey('profile-detail-card'));
    expect(cardFinder, findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: cardFinder,
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: find.byType(AppBar),
      ),
      findsNWidgets(2),
    );
    final entering = horizontalTransitions();
    expect(entering.length, greaterThanOrEqualTo(2));
    // 最外层路由也使用全局 SharedAxis（默认 fillColor），这里只约束
    // 「我的」窗格内部的整页交接必须保持透明，让外层卡片背景连续可见。
    expect(
      entering
          .where((transition) => transition.fillColor == Colors.transparent)
          .length,
      greaterThanOrEqualTo(2),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(find.text(testL10n.localBackup), findsNothing);

    // 返回：退出动画期间仍保留选项页，结束后卸载并回到备份与恢复。
    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(find.text(testL10n.localBackup), findsOneWidget);
    expect(cardFinder, findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: cardFinder,
      ),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: find.byType(SharedAxisTransition),
        matching: find.byType(AppBar),
      ),
      findsNWidgets(2),
    );
    expect(horizontalTransitions().length, greaterThanOrEqualTo(2));
    await tester.pumpAndSettle();
    expect(find.byType(BackupOptionsPage), findsNothing);
    expect(find.text(testL10n.localBackup), findsOneWidget);

    // WebDAV 的备份选项入口同样使用层级 Shared Axis。
    await tester.tap(find.widgetWithText(ListTile, testL10n.backupOptions));
    await tester.pump();
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(find.text(testL10n.localBackup), findsOneWidget);
    expect(horizontalTransitions().length, greaterThanOrEqualTo(2));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(BackupOptionsPage), findsNothing);
  });

  testWidgets('大屏移动端：右栏下级页面使用横向 Shared Axis，类别切换仍用 Top level', (tester) async {
    await pumpTwoPane(tester, platform: TargetPlatform.android);

    Finder inPane(Finder matching) => find.descendant(
      of: find.byType(PageTransitionSwitcher),
      matching: matching,
    );
    List<SharedAxisTransition> paneTransitions() => tester
        .widgetList<SharedAxisTransition>(
          inPane(find.byType(SharedAxisTransition)),
        )
        .toList();

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pump();
    expect(find.byType(TopLevelTransition), findsNWidgets(2));
    await tester.pumpAndSettle();

    final advancedTile = find.widgetWithText(ListTile, testL10n.advanced);
    await tester.ensureVisible(advancedTile);
    await tester.pumpAndSettle();
    await tester.tap(advancedTile);
    await tester.pump();
    expect(inPane(find.byType(CupertinoPageTransition)), findsNothing);
    expect(inPane(find.byType(SharedAxisTransition)), findsNWidgets(2));
    for (final transition in paneTransitions()) {
      expect(transition.transitionType, SharedAxisTransitionType.horizontal);
      expect(transition.fillColor, Colors.transparent);
    }
    expect(
      find.descendant(
        of: inPane(find.byType(SharedAxisTransition)),
        matching: find.byType(AppBar),
      ),
      findsNWidgets(2),
    );
    expect(
      tester
          .widget<PageTransitionSwitcher>(find.byType(PageTransitionSwitcher))
          .reverse,
      isFalse,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    expect(inPane(find.byType(CupertinoPageTransition)), findsNothing);
    expect(inPane(find.byType(SharedAxisTransition)), findsNWidgets(2));
    for (final transition in paneTransitions()) {
      expect(transition.transitionType, SharedAxisTransitionType.horizontal);
      expect(transition.fillColor, Colors.transparent);
    }
    expect(
      tester
          .widget<PageTransitionSwitcher>(find.byType(PageTransitionSwitcher))
          .reverse,
      isTrue,
    );
    await tester.pumpAndSettle();

    // 备份选项由右窗格内的 [_ProfilePaneReveal] 接管，也必须同样使用 Shared Axis。
    await tester.tap(find.text(testL10n.categoryPrivacyData));
    await tester.pumpAndSettle();
    final backupTile = find.widgetWithText(ListTile, testL10n.backupAndRestore);
    await tester.ensureVisible(backupTile);
    await tester.pumpAndSettle();
    await tester.tap(backupTile);
    await tester.pumpAndSettle();

    final immediateBackupTile = find.widgetWithText(
      ListTile,
      testL10n.backupNow,
    );
    await tester.ensureVisible(immediateBackupTile);
    await tester.pumpAndSettle();
    await tester.tap(immediateBackupTile);
    await tester.pump();
    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(inPane(find.byType(CupertinoPageTransition)), findsNothing);
    // 外层窗格稳定后仍保留 1 个 SharedAxis，内部备份选项显隐再叠 2 个。
    expect(inPane(find.byType(SharedAxisTransition)), findsAtLeastNWidgets(2));
    for (final transition in paneTransitions()) {
      expect(transition.transitionType, SharedAxisTransitionType.horizontal);
      expect(transition.fillColor, Colors.transparent);
    }
    await tester.pumpAndSettle();
    expect(find.byType(BackupOptionsPage), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(BackupOptionsPage), findsNothing);
  });
}
