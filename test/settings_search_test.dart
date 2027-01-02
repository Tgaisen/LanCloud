import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/account_session.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/data/settings_store_provider.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/profile_page.dart';
import 'package:lancloud/ui/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(420, 900),
}) async {
  SharedPreferences.setMockInitialValues({});
  final settings = SettingsStore();
  final accounts = AccountState();
  final db = AppDb.instance;
  final drive = DriveState();
  final navigation = NavigationState();
  final navigationAppearance = NavigationAppearanceSettingsState(
    settings,
    navigation: navigation,
  );
  final environment = AppEnvironment();
  final session = AccountSession(
    accountState: accounts,
    clients: LanzouClientRegistry(),
    driveCache: drive.cache,
    db: db,
  );
  addTearDown(accounts.dispose);
  addTearDown(drive.dispose);
  addTearDown(navigation.dispose);
  addTearDown(environment.dispose);
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsStoreProvider.overrideWithValue(settings),
        accountStateProvider.overrideWithValue(accounts),
        accountSessionProvider.overrideWithValue(session),
        appDbProvider.overrideWithValue(db),
        driveStateProvider.overrideWithValue(drive),
        navigationAppearanceSettingsStateProvider.overrideWithValue(
          navigationAppearance,
        ),
        navigationStateProvider.overrideWithValue(navigation),
        mcpServerControllerProvider.overrideWithValue(environment.mcpServer),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('设置搜索：本页命中在前；其他设置项点击后替换当前页', (tester) async {
    await _pump(
      tester,
      const SettingsCategoryPage(category: SettingsCategory.appearanceLayout),
    );

    await tester.tap(find.byTooltip(testL10n.searchSettings));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '主题');
    await tester.pumpAndSettle();

    // 本页命中：主题模式 / 主题色都是本页条目，不出现「其他设置项」
    expect(find.text(testL10n.searchOtherSettings), findsNothing);
    expect(find.text(testL10n.themeMode), findsOneWidget);
    expect(find.text(testL10n.themeColor), findsOneWidget);

    // 换成别的类别才有的关键词：进入「其他设置项」
    await tester.enterText(find.byType(TextField), testL10n.downloadDir);
    await tester.pumpAndSettle();
    expect(find.text(testL10n.searchOtherSettings), findsOneWidget);
    final other = find.widgetWithText(ListTile, testL10n.downloadDir);
    expect(other, findsOneWidget);
    // 行上标出目标页，点击直达
    expect(
      find.descendant(
        of: other,
        matching: find.textContaining(testL10n.categoryTransferConnection),
      ),
      findsOneWidget,
    );
    // 只显示所在大类，不再带原条目的副标题（当前值等）
    expect(
      (tester.widget<ListTile>(other).subtitle! as Text).data,
      testL10n.categoryTransferConnection,
    );

    await tester.tap(other);
    await tester.pumpAndSettle();
    // pushReplacement：当前页换成「传输与连接」，不会堆出一串设置页
    expect(find.byType(SettingsCategoryPage), findsOneWidget);
    expect(
      find.text(testL10n.categoryTransferConnection),
      findsOneWidget,
    ); // 顶栏标题
    expect(find.text(testL10n.advanced), findsOneWidget);
    expect(find.text(testL10n.categoryAppearance), findsNothing); // 上一页内容已经不在
  });

  testWidgets('设置搜索：高级覆盖项下的条目直达二级页', (tester) async {
    await _pump(
      tester,
      const SettingsCategoryPage(category: SettingsCategory.appearanceLayout),
    );

    await tester.tap(find.byTooltip(testL10n.searchSettings));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '接口域名');
    await tester.pumpAndSettle();

    final other = find.widgetWithText(ListTile, testL10n.apiHost);
    expect(other, findsOneWidget);
    expect(
      find.descendant(
        of: other,
        matching: find.textContaining(testL10n.categoryAdvanced),
      ),
      findsOneWidget,
    );

    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(find.text(testL10n.advancedHint), findsOneWidget);
    expect(find.text(testL10n.apiHost), findsOneWidget);
  });

  testWidgets('两栏「我的」：搜索跳转高级覆盖项条目直接在右窗格打开', (tester) async {
    await _pump(tester, const ProfilePage(), size: const Size(1200, 800));

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.searchSettings));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '接口域名');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ListTile, testL10n.apiHost));
    await tester.pumpAndSettle();
    // 在右窗格内打开（左窗格还在、顶栏标题换成二级页），不是整页 push
    expect(find.text(testL10n.categoryAppearanceLayout), findsOneWidget);
    expect(find.text(testL10n.advancedHint), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text(testL10n.advanced),
      ),
      findsOneWidget,
    );
  });

  testWidgets('两栏「我的」：详情窗格里搜索其他类别 → 切换选中项', (tester) async {
    await _pump(tester, const ProfilePage(), size: const Size(1200, 800));

    await tester.tap(find.text(testL10n.categoryTransferConnection));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.downloadDir), findsOneWidget);

    // 详情窗格标题行里的搜索按钮
    await tester.tap(find.byTooltip(testL10n.searchSettings));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), testL10n.language);
    await tester.pumpAndSettle();
    expect(find.text(testL10n.searchOtherSettings), findsOneWidget);

    await tester.tap(find.widgetWithText(ListTile, testL10n.language));
    await tester.pumpAndSettle();
    // 左窗格选中项切到「外观与布局」，详情换成该页，搜索态退出
    expect(find.text(testL10n.categoryAppearance), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.widgetWithText(ListTile, testL10n.language), findsOneWidget);
  });
}
