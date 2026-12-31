import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_data_reset.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/dynamic_color_support.dart';
import 'package:lancloud/core/shared_downloads_storage.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/clear_data_dialog.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/app_test_scope.dart';
import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart'
    show buildTransferManagerForEnvironment;

/// 动态取色插件的通道：返回非空即表示设备支持动态取色。
const _dynamicColorChannel = MethodChannel('io.material.plugins/dynamic_color');
const _sharedDownloadsChannel = MethodChannel('lancloud/shared_downloads');

void mockDynamicColorSupport({required bool supported}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_dynamicColorChannel, (call) async {
        if (call.method == 'getCorePalette') {
          return supported
              ? Int32List.fromList(List<int>.filled(65, 0x2E6BE6))
              : null;
        }
        if (call.method == 'getAccentColor') {
          return supported ? 0xFF0078D4 : null;
        }
        return null;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_dynamicColorChannel, null),
  );
}

/// 打开某个设置大类页（设置拆成 5 页后，各用例只关心自己那一页）。
Future<AppEnvironment> pumpSettings(
  WidgetTester tester,
  SettingsCategory category, {
  AppDataResetService? appDataReset,
}) async {
  SharedPreferences.setMockInitialValues({});
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  final transfers = appDataReset == null
      ? null
      : buildTransferManagerForEnvironment(environment);
  if (transfers != null) addTearDown(transfers.dispose);
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(420, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    appEnvironmentTestTree(
      environment: environment,
      appDataReset: appDataReset,
      transferManager: transfers,
      // 主题跟随设置（同真实外壳）：切深色模式要真的变主题，
      // 「纯黑深色主题」这类跟随亮度的设置项才测得到
      child: ValueListenableBuilder<int>(
        valueListenable: environment.themeSettings.revision,
        builder: (context, _, _) => MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          darkTheme: ThemeData(brightness: Brightness.dark),
          themeMode: switch (environment.settingsState.store.themeMode) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: SettingsCategoryPage(category: category),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return environment;
}

/// 某个设置项前面的图标。
IconData iconOf(WidgetTester tester, String title) {
  return tester
      .widget<Icon>(
        find.descendant(
          of: find.widgetWithText(ListTile, title),
          matching: find.byType(Icon),
        ),
      )
      .icon!;
}

/// 滚动到某个设置项，再往回拖一点，让它避开浮层顶栏（可点）。
Future<void> scrollTo(WidgetTester tester, String text) async {
  final scrollable = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(find.text(text), 400, scrollable: scrollable);
  await tester.drag(scrollable, const Offset(0, 120));
  await tester.pumpAndSettle();
}

class _RecordingAppDataReset implements AppDataResetService {
  int appDataDirectoryOpens = 0;
  int logsDirectoryOpens = 0;
  int resetCalls = 0;
  int cancelCalls = 0;
  int deleteCalls = 0;

  @override
  Future<bool> openAppDataDirectory() async {
    appDataDirectoryOpens += 1;
    return true;
  }

  @override
  Future<bool> openLogsDirectory() async {
    logsDirectoryOpens += 1;
    return true;
  }

  @override
  Future<bool> completePendingReset() async => true;

  @override
  Future<void> resetAndExit({
    required Future<void> Function() cancelTransfers,
    required Future<void> Function() deleteDatabase,
  }) async {
    resetCalls += 1;
    cancelCalls += 1;
    await cancelTransfers();
    deleteCalls += 1;
    await deleteDatabase();
  }
}

void main() {
  testWidgets('设置页分组标题与列表项共用同一内容标尺', (tester) async {
    await pumpSettings(tester, SettingsCategory.behaviorPermissions);

    final header = find
        .descendant(
          of: find.byType(M3eSectionHeader).first,
          matching: find.byType(Text),
        )
        .first;
    final tile = find
        .descendant(
          of: find.byType(SegmentedList).first,
          matching: find.byType(ListTile),
        )
        .first;
    expect(tester.getTopLeft(header).dx, 16);
    expect(
      tester.getTopLeft(header).dx,
      closeTo(tester.getTopLeft(tile).dx, 0.01),
    );
  });

  // 分组小节顺序：每个大类页里的小标题按设计顺序排列
  testWidgets('分组小节顺序：行为 → 无障碍 → 权限 / 备份 → 隐私 → 数据', (tester) async {
    await pumpSettings(tester, SettingsCategory.behaviorPermissions);
    expect(
      tester.getTopLeft(find.text(testL10n.categoryBehavior)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.categoryAccessibility)).dy),
    );
    expect(
      tester.getTopLeft(find.text(testL10n.categoryAccessibility)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.categoryPermissions)).dy),
    );

    await pumpSettings(tester, SettingsCategory.privacyData);
    expect(
      // 「备份与恢复」既是小标题也是条目名：取标题（树里在前）
      tester.getTopLeft(find.text(testL10n.backupAndRestore).first).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.categoryPrivacy)).dy),
    );
    expect(
      tester.getTopLeft(find.text(testL10n.categoryPrivacy)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.categoryData)).dy),
    );
  });

  testWidgets('设置项图标：管理权限=shield，清除数据=ink eraser', (tester) async {
    await pumpSettings(tester, SettingsCategory.behaviorPermissions);
    expect(iconOf(tester, testL10n.managePermissions), Icons.shield);

    await pumpSettings(tester, SettingsCategory.privacyData);
    expect(iconOf(tester, testL10n.clearData), Icons.ink_eraser);
  });

  // 高级覆盖项不再单占一组：入口行并进「连接」组最后一行
  testWidgets('高级覆盖项并入「连接」组最后一行，点开进二级页', (tester) async {
    await pumpSettings(tester, SettingsCategory.transferConnection);

    // 只剩入口行本身；原来的独立分组小标题（同名文案）没有了
    expect(find.text(testL10n.advanced), findsOneWidget);

    // 和「网络请求间隔」在同一个列表组里，且排在它下面（连接组最后一项）
    final group = find.ancestor(
      of: find.text(testL10n.advanced),
      matching: find.byType(SegmentedList),
    );
    expect(
      find.descendant(of: group, matching: find.text(testL10n.requestInterval)),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text(testL10n.advanced)).dy,
      greaterThan(tester.getTopLeft(find.text(testL10n.requestInterval)).dy),
    );

    await scrollTo(tester, testL10n.advanced);
    final advanced = find.text(testL10n.advanced);
    await tester.ensureVisible(advanced);
    await tester.pumpAndSettle();
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    // 二级页（提示文案 + 三条覆盖项）
    expect(find.text(testL10n.advancedHint), findsOneWidget);
    expect(find.text(testL10n.apiHost), findsOneWidget);
  });

  // 纯黑只对深色界面有意义：深色模式、或「跟随系统」且系统是深色时才出现
  testWidgets('纯黑深色主题：仅深色界面时显示', (tester) async {
    await pumpSettings(tester, SettingsCategory.appearanceLayout);
    // 默认跟随系统且系统浅色：隐藏
    expect(find.text(testL10n.oled), findsNothing);

    final themeGroup = find.byType(M3eConnectedButtonGroup<String>);
    // 切到深色：出现
    await tester.tap(
      find.descendant(of: themeGroup, matching: find.text(testL10n.dark)).first,
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.oled), findsOneWidget);

    // 切回浅色：隐藏（即使系统是深色也不显示）
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.tap(
      find
          .descendant(of: themeGroup, matching: find.text(testL10n.light))
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.oled), findsNothing);

    // 跟随系统 + 系统深色：出现
    await tester.tap(
      find
          .descendant(of: themeGroup, matching: find.text(testL10n.system))
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.oled), findsOneWidget);
  });

  // 主题色弹窗：第一项是动态取色（替代原来的独立开关），与颜色互斥
  testWidgets('主题色弹窗：第一项动态取色，选中/切色互相联动', (tester) async {
    mockDynamicColorSupport(supported: true);
    await DynamicColorSupport.isSupported(refresh: true);
    final environment = await pumpSettings(
      tester,
      SettingsCategory.appearanceLayout,
    );

    await scrollTo(tester, testL10n.themeColor);
    await tester.tap(find.text(testL10n.themeColor));
    await tester.pumpAndSettle();

    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    // 第一项：动态取色 + 副标题
    expect(inDialog(testL10n.dynamicColor), findsOneWidget);
    expect(inDialog(testL10n.dynamicColorSubtitle), findsOneWidget);
    expect(inDialog(testL10n.classicBlue), findsOneWidget);

    // 选中动态取色：落盘，行副标题变成「动态取色」，尾部不再画色块
    await tester.tap(inDialog(testL10n.dynamicColor));
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.dynamicColor, isTrue);
    expect(find.text(testL10n.dynamicColor), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, testL10n.themeColor),
        matching: find.byType(CircleAvatar),
      ),
      findsNothing,
    );

    // 改选具体颜色：关闭动态取色、seed 更新，色块回来
    await tester.tap(find.text(testL10n.themeColor));
    await tester.pumpAndSettle();
    await tester.tap(inDialog(testL10n.classicBlue));
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.dynamicColor, isFalse);
    expect(environment.settingsState.store.themeSeed, 0xFF2E6BE6);
    expect(find.text(testL10n.classicBlue), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, testL10n.themeColor),
        matching: find.byType(CircleAvatar),
      ),
      findsOneWidget,
    );
  });

  testWidgets('系统不支持动态取色：弹窗第一项置灰不可点', (tester) async {
    mockDynamicColorSupport(supported: false);
    await DynamicColorSupport.isSupported(refresh: true);
    final environment = await pumpSettings(
      tester,
      SettingsCategory.appearanceLayout,
    );

    await scrollTo(tester, testL10n.themeColor);
    await tester.tap(find.text(testL10n.themeColor));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.dynamicColorUnsupported), findsOneWidget);
    // 置灰：点它没反应，弹窗还在、设置不变
    await tester.tap(find.text(testL10n.dynamicColor));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(environment.settingsState.store.dynamicColor, isFalse);
  });

  testWidgets('Windows 主题色弹窗：强调色选项显示为跟随系统', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      mockDynamicColorSupport(supported: true);
      expect(await DynamicColorSupport.isSupported(refresh: true), isTrue);
      final environment = await pumpSettings(
        tester,
        SettingsCategory.appearanceLayout,
      );

      await scrollTo(tester, testL10n.themeColor);
      await tester.tap(find.text(testL10n.themeColor));
      await tester.pumpAndSettle();

      Finder inDialog(String text) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(text),
      );

      expect(inDialog(testL10n.followSystem), findsOneWidget);
      expect(inDialog(testL10n.followSystemColorRestartHint), findsOneWidget);
      expect(inDialog(testL10n.dynamicColor), findsNothing);
      final followSystemTile = find.widgetWithText(
        M3ePickTile,
        testL10n.followSystem,
      );
      final leadingIcon = tester.widget<Icon>(
        find.descendant(of: followSystemTile, matching: find.byType(Icon)),
      );
      expect(leadingIcon.icon, Icons.colors);

      await tester.tap(inDialog(testL10n.followSystem));
      await tester.pumpAndSettle();
      expect(environment.settingsState.store.dynamicColor, isTrue);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, testL10n.themeColor),
          matching: find.text(testL10n.followSystem),
        ),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
      await DynamicColorSupport.isSupported(refresh: true);
    }
  });

  testWidgets('数据组顺序为「清理缓存」→「清除数据」，清理缓存弹出确认弹窗（取消不清理）', (tester) async {
    await pumpSettings(tester, SettingsCategory.privacyData);

    final entry = find.text(testL10n.clearCache);
    final clearData = find.text(testL10n.clearData);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    // 数据组顺序：最近使用条数 → 清理缓存 → 清除数据
    expect(
      tester.getTopLeft(entry).dy,
      greaterThan(tester.getTopLeft(find.text(testL10n.recentLimit)).dy),
    );
    expect(
      tester.getTopLeft(clearData).dy,
      greaterThan(tester.getTopLeft(entry).dy),
    );

    await tester.tap(entry);
    await tester.pump();
    // 先弹「加载中…」统计缓存大小（Windows 上这一步要几秒），统计完才弹确认框
    expect(find.text(testL10n.loading), findsOneWidget);
    // 统计缓存大小要走真实文件系统：给它一点时间再等弹窗
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.loading), findsNothing);
    // 弹窗：标题 + 取消 / 清理 两个按钮
    expect(find.text(testL10n.clearCache), findsNWidgets(2));
    expect(find.text(testL10n.cancel), findsOneWidget);
    expect(find.text(testL10n.clean), findsOneWidget);

    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.clean), findsNothing);
  });

  // MD3 基准色等新增预设：主题色弹窗里能选到，并能写入设置
  testWidgets('主题色新增预设可选（经典紫 / 宝蓝 / 玫红 / 琥珀）', (tester) async {
    final environment = await pumpSettings(
      tester,
      SettingsCategory.appearanceLayout,
    );

    // 主题色在第一组（外观）里，初始就在屏幕内；不要再 ensureVisible，
    // 否则会被滚到顶部、缩到浮层顶栏下面点不到
    final entry = find.text(testL10n.themeColor);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text(testL10n.colorMd3Purple), findsOneWidget);
    expect(find.text(testL10n.colorRoyalBlue), findsOneWidget);
    expect(find.text(testL10n.colorRose), findsOneWidget);
    expect(find.text(testL10n.colorAmber), findsOneWidget);

    // 列表第一项是动态取色，预设颜色往下排：先滚到目标项再点
    // （弹窗内容会滚动，直接点会被挤到可视区外）
    await tester.ensureVisible(find.text(testL10n.colorMd3Purple));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.colorMd3Purple));
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.themeSeed, 0xFF6750A4);
  });

  // 下载目录弹窗：分类提示 + 使用说明只在 Android 显示
  testWidgets('下载目录弹窗：Android 显示提示文案', (tester) async {
    SharedDownloadsStorage.resetCacheForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_sharedDownloadsChannel, (call) async {
          return switch (call.method) {
            'isSupported' => true,
            'defaultDirectory' => '/storage/emulated/0/Download/LanCloud',
            _ => null,
          };
        });
    addTearDown(() {
      SharedDownloadsStorage.resetCacheForTesting();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_sharedDownloadsChannel, null);
    });
    await pumpSettings(tester, SettingsCategory.transferConnection);
    final entry = find.text(testL10n.downloadDir);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    // ensureVisible 会把条目贴到浮层顶栏下面（点不到）：往回滚一点再点
    await tester.drag(find.byType(SettingsCategoryPage), const Offset(0, 240));
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    final l10n = AppLocalizations.of(
      tester.element(find.byType(SettingsCategoryPage)),
    );
    expect(find.text(l10n.downloadDirHint), findsOneWidget);
    // 未自定义目录时，公共 Download/LanCloud 仍显示为「默认（路径）」
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(
          l10n.defaultDownloadDir('/storage/emulated/0/Download/LanCloud'),
        ),
      ),
      findsOneWidget,
    );

    // 点弹窗外关闭
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text(l10n.downloadDirHint), findsNothing);
  });

  testWidgets('下载目录弹窗：Windows 不显示提示文案', (tester) async {
    // 这个 debug 变量必须在用例体内复位（tearDown 里复位会被框架判定为
    // 「测试改了 foundation debug 变量」）
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpSettings(tester, SettingsCategory.transferConnection);
      final entry = find.text(testL10n.downloadDir);
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, 240),
      );
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
        tester.element(find.byType(SettingsCategoryPage)),
      );
      final defaultDirPrefix = l10n
          .defaultDownloadDir('__path__')
          .split('__path__')
          .first;
      expect(find.text(l10n.downloadDirHint), findsNothing);
      // 桌面端仍是「默认（路径）」的写法（只看弹窗里的那行）
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(defaultDirPrefix),
        ),
        findsOneWidget,
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // 一项都没勾选时「清除」置灰；勾选后恢复可点
  testWidgets('「清除数据」未勾选时清除按钮置灰，勾选后可用', (tester) async {
    await pumpSettings(tester, SettingsCategory.privacyData);
    final entry = find.text(testL10n.clearData);
    // 直接滚到底：清除数据是数据组的最后一项
    await tester.drag(
      find.byType(SettingsCategoryPage),
      const Offset(0, -1200),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(SettingsCategoryPage),
      const Offset(0, -1200),
    );
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    final clearButton = find.widgetWithText(FilledButton, testL10n.clear);
    expect(tester.widget<FilledButton>(clearButton).onPressed, isNull);

    // 勾一项后按钮恢复可点
    await tester.tap(find.text(testL10n.clearDataLogs));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(clearButton).onPressed, isNotNull);

    // 取消：不执行清除
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('「清除数据」弹窗：两组分组小标题 + 复选列表，取消不清', (tester) async {
    final environment = await pumpSettings(
      tester,
      SettingsCategory.privacyData,
    );
    // 有登录账号才会显示「此账号」组
    environment.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c'),
    );
    environment.accountState.store.activeUid = '100002';
    environment.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();

    final entry = find.text(testL10n.clearData);
    // 直接滚到底：清除数据是数据组的最后一项
    await tester.drag(
      find.byType(SettingsCategoryPage),
      const Offset(0, -1200),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(SettingsCategoryPage),
      const Offset(0, -1200),
    );
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    // 弹窗标题 + 两组分组小标题
    expect(find.text(testL10n.clearData), findsNWidgets(2));
    expect(find.text(testL10n.clearDataGroupAccount), findsOneWidget);
    expect(find.text(testL10n.clearDataGroupOthers), findsOneWidget);
    // 选项与说明
    expect(find.text(testL10n.quickAccess), findsOneWidget);
    expect(find.text(testL10n.recent), findsOneWidget);
    expect(find.text(testL10n.clearDataFolderColors), findsOneWidget);
    expect(find.text(testL10n.clearDataOtherAccounts), findsOneWidget);
    expect(find.text(testL10n.clearDataOtherAccountsSubtitle), findsOneWidget);
    expect(find.text('其他账号的文件夹颜色'), findsNothing);
    expect(find.text(testL10n.clearDataLogs), findsOneWidget);
    // 注册表项目只有 Windows 端才有
    expect(find.text(testL10n.clearDataRegistry), findsNothing);
    expect(find.text(testL10n.cancel), findsOneWidget);
    expect(find.text(testL10n.clear), findsOneWidget);

    Checkbox checkboxOf(String label) => tester.widget<Checkbox>(
      find.descendant(
        of: find.widgetWithText(ListTile, label),
        matching: find.byType(Checkbox),
      ),
    );

    // 默认全不勾；点一行只勾它自己
    expect(checkboxOf(testL10n.clearDataLogs).value, isFalse);
    await tester.tap(find.text(testL10n.clearDataLogs));
    await tester.pumpAndSettle();
    expect(checkboxOf(testL10n.clearDataLogs).value, isTrue);
    expect(checkboxOf(testL10n.quickAccess).value, isFalse);

    // 取消：弹窗关掉，什么都不清
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.clearDataLogs), findsNothing);
  });

  testWidgets('「清除数据」弹窗：Windows 端多出注册表项目（含说明）', (tester) async {
    // 这个 debug 变量必须在用例体内复位（tearDown 里复位会被框架判定为
    // 「测试改了 foundation debug 变量」）
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpSettings(tester, SettingsCategory.privacyData);
      final entry = find.text(testL10n.clearData);
      // 直接滚到底：清除数据是数据组的最后一项
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(find.text(testL10n.clearDataRegistry), findsOneWidget);
      expect(find.text(testL10n.clearDataRegistrySubtitle), findsOneWidget);
      expect(find.text(testL10n.clearDataGroupDataDirectory), findsOneWidget);
      expect(find.text(testL10n.clearDataAppDataDirectory), findsOneWidget);
      expect(find.text(testL10n.clearDataLogsDirectory), findsOneWidget);
      expect(find.byIcon(Icons.open_in_new), findsNWidgets(2));
      expect(find.text(testL10n.clearDataGroupDanger), findsOneWidget);
      expect(find.text(testL10n.clearDataDeleteAll), findsOneWidget);
      final deleteRow = find
          .byKey(const ValueKey('clear-data-delete-all'))
          .first;
      final deleteTitle = tester.widget<Text>(
        find.descendant(
          of: deleteRow,
          matching: find.text(testL10n.clearDataDeleteAll),
        ),
      );
      expect(
        deleteTitle.style?.color,
        Theme.of(tester.element(deleteRow)).colorScheme.error,
      );
      final deleteSubtitle = tester.widget<Text>(
        find.descendant(
          of: deleteRow,
          matching: find.text(testL10n.clearDataDeleteAllSubtitle),
        ),
      );
      expect(
        deleteSubtitle.style?.color,
        Theme.of(tester.element(deleteRow)).colorScheme.error,
      );
      expect(
        find.descendant(
          of: deleteRow,
          matching: find.byIcon(Icons.delete_outline),
        ),
        findsNothing,
      );

      await tester.tap(find.text(testL10n.cancel));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Windows 删除所有数据：二次确认后取消传输并删除数据库', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final reset = _RecordingAppDataReset();
      await pumpSettings(
        tester,
        SettingsCategory.privacyData,
        appDataReset: reset,
      );
      final entry = find.text(testL10n.clearData);
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();

      final deleteRow = find
          .byKey(const ValueKey('clear-data-delete-all'))
          .first;
      await tester.ensureVisible(deleteRow);
      await tester.tap(deleteRow);
      await tester.pumpAndSettle();

      expect(find.text(testL10n.clearDataDeleteAllTitle), findsOneWidget);
      expect(
        find.textContaining(testL10n.clearDataDeleteAllBody),
        findsOneWidget,
      );
      expect(
        find.textContaining(testL10n.clearDataDeleteAllTransferWarning),
        findsNothing,
      );
      await tester.tap(find.text(testL10n.cancel));
      await tester.pumpAndSettle();
      expect(reset.resetCalls, 0);

      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.ensureVisible(deleteRow);
      await tester.tap(deleteRow);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('clear-data-delete-all-confirm')),
      );
      await tester.pumpAndSettle();

      expect(reset.resetCalls, 1);
      expect(reset.cancelCalls, 1);
      expect(reset.deleteCalls, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Windows 数据目录入口会分别打开应用数据与日志目录', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final reset = _RecordingAppDataReset();
      await pumpSettings(
        tester,
        SettingsCategory.privacyData,
        appDataReset: reset,
      );
      final entry = find.text(testL10n.clearData);
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();

      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(testL10n.clearDataAppDataDirectory));
      await tester.tap(find.text(testL10n.clearDataAppDataDirectory));
      await tester.pumpAndSettle();
      expect(reset.appDataDirectoryOpens, 1);

      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(testL10n.clearDataLogsDirectory));
      await tester.tap(find.text(testL10n.clearDataLogsDirectory));
      await tester.pumpAndSettle();
      expect(reset.logsDirectoryOpens, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Linux 显示数据目录与删除入口，但不显示注册表项目', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final reset = _RecordingAppDataReset();
      await pumpSettings(
        tester,
        SettingsCategory.privacyData,
        appDataReset: reset,
      );
      final entry = find.text(testL10n.clearData);
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SettingsCategoryPage),
        const Offset(0, -1200),
      );
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(find.text(testL10n.clearDataRegistry), findsNothing);
      expect(find.text(testL10n.clearDataGroupDataDirectory), findsOneWidget);
      expect(find.text(testL10n.clearDataAppDataDirectory), findsOneWidget);
      expect(find.text(testL10n.clearDataLogsDirectory), findsOneWidget);
      expect(find.text(testL10n.clearDataGroupDanger), findsOneWidget);
      expect(find.text(testL10n.clearDataDeleteAll), findsOneWidget);

      await tester.tap(find.text(testL10n.cancel));
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('删除所有数据确认弹窗：有传输时额外提示全部取消', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDeleteAllDataConfirmation(
                context,
                hasActiveTransfers: true,
              ),
              child: const Text('打开确认'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开确认'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining(testL10n.clearDataDeleteAllTransferWarning),
      findsOneWidget,
    );
    expect(
      find.textContaining(testL10n.clearDataDeleteAllBody),
      findsOneWidget,
    );
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialog.icon, isNull);
    final confirm = tester.widget<FilledButton>(
      find.byKey(const ValueKey('clear-data-delete-all-confirm')),
    );
    final colorScheme = Theme.of(
      tester.element(
        find.byKey(const ValueKey('clear-data-delete-all-confirm')),
      ),
    ).colorScheme;
    expect(
      confirm.style?.backgroundColor?.resolve(<WidgetState>{}),
      colorScheme.error,
    );
    expect(
      confirm.style?.foregroundColor?.resolve(<WidgetState>{}),
      colorScheme.onError,
    );
  });
}
