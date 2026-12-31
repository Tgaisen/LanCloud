import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/favorite_monitor_models.dart';
import 'package:lancloud/core/favorite_monitor_settings_state.dart';
import 'package:lancloud/core/favorites/favorite_check_gateway.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/search_options.dart';
import 'package:lancloud/core/search_settings_state.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/favorites_page.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart'
    show EmptyTransferStore, buildTransferManagerForEnvironment;

Widget _host(
  AppEnvironment environment,
  Widget home, {
  TransferManager? transfers,
  FavoriteCheckGateway? favoriteCheckGateway,
}) => ProviderScope(
  overrides: [
    accountStateProvider.overrideWithValue(environment.accountState),
    lanzouClientRegistryProvider.overrideWithValue(environment.clientRegistry),
    appDbProvider.overrideWithValue(environment.db),
    favoriteMonitorSettingsStateProvider.overrideWithValue(
      environment.favoriteMonitorSettings,
    ),
    driveStateProvider.overrideWithValue(environment.drive),
    listHomeSettingsStateProvider.overrideWithValue(
      environment.listHomeSettings,
    ),
    navigationAppearanceSettingsStateProvider.overrideWithValue(
      environment.navigationAppearanceSettings,
    ),
    navigationStateProvider.overrideWithValue(environment.navigation),
    searchSettingsStateProvider.overrideWithValue(environment.searchSettings),
    if (favoriteCheckGateway != null)
      favoriteCheckGatewayProvider.overrideWithValue(favoriteCheckGateway),
    if (transfers != null) transferManagerProvider.overrideWithValue(transfers),
  ],
  child: MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: home,
  ),
);

class _GateFavoriteGateway implements FavoriteCheckGateway {
  _GateFavoriteGateway({this.folderGate, this.fileGate});

  final Completer<void>? folderGate;
  final Completer<void>? fileGate;

  Future<void> _wait(Completer<void>? gate, CancelToken? cancelToken) async {
    if (gate == null) return;
    if (cancelToken == null) {
      await gate.future;
    } else {
      await Future.any([gate.future, cancelToken.whenCancel]);
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
    }
  }

  @override
  Future<FolderShareDetail> resolveFolder({
    required String url,
    required String pwd,
    CancelToken? cancelToken,
  }) async {
    await _wait(folderGate, cancelToken);
    return FolderShareDetail(name: '收藏目录');
  }

  @override
  Future<bool> validateFile({
    required String url,
    required String pwd,
    CancelToken? cancelToken,
  }) async {
    await _wait(fileGate, cancelToken);
    return true;
  }
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int attempts = 50,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  int attempts = 50,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (finder.evaluate().isEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _pumpUntilFavoriteUpdateCleared(
  WidgetTester tester,
  AppEnvironment environment,
  String ref, {
  int attempts = 50,
}) async {
  for (var i = 0; i < attempts; i++) {
    final favorite = await tester.runAsync(
      () => environment.db.favoriteByRef(ref),
    );
    if (favorite?.folderHasUpdate == false) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _expectFavoriteHeaderSpacing(
  WidgetTester tester,
  double width,
) async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  final transfers = buildTransferManagerForEnvironment(environment);
  addTearDown(transfers.dispose);
  await tester.runAsync(() async {
    await environment.db.addFavorite(
      kind: 'shareFolder',
      name: '收藏目录',
      ref: 'https://example.com/header-spacing-folder',
    );
    await environment.db.addFavorite(
      kind: 'shareFile',
      name: '收藏文件.txt',
      ref: 'https://example.com/header-spacing-file',
    );
  });
  addTearDown(() async {
    await environment.db.removeFavorite(
      'https://example.com/header-spacing-folder',
    );
    await environment.db.removeFavorite(
      'https://example.com/header-spacing-file',
    );
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1200);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    _host(environment, const FavoritesPage(), transfers: transfers),
  );
  await _pumpUntilFound(tester, find.text('收藏文件.txt'));
  await tester.pumpAndSettle();

  double headerTitleTop(String key, String title) => tester
      .getTopLeft(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.text(title),
        ),
      )
      .dy;

  final topBar = tester.widget<TopBarOverlay>(find.byType(TopBarOverlay));
  expect(
    headerTitleTop('favorites-folders-header', testL10n.favoriteFolders) -
        topBar.height,
    closeTo(16, 0.01),
  );

  final folderTile = find.ancestor(
    of: find.text('收藏目录'),
    matching: find.byType(Md3ListItem),
  );
  expect(
    headerTitleTop('favorites-files-header', testL10n.favoriteFiles) -
        tester.getRect(folderTile).bottom,
    closeTo(16, 0.01),
  );
}

void main() {
  testWidgets('收藏视图可独立打开，空收藏时显示提示', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(_host(environment, const FavoritesPage()));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.myFavorites), findsOneWidget);
    expect(find.text(testL10n.favoritesHint), findsOneWidget);
  });

  testWidgets('独立页面：多选时返回只退出多选，不退出页面', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    // 独立打开时外壳传的就是同一个 tabIndex（见 app.dart
                    // 的 _openView），这里保持一致，避免判断错页面形态
                    builder: (_) => const FavoritesPage(tabIndex: 3),
                  ),
                ),
                child: const Text('打开收藏'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开收藏'));
    await tester.pumpAndSettle();

    // 排序是独立 AppBar 按钮，在搜索右侧。
    expect(find.byTooltip(testL10n.sort), findsOneWidget);
    await tester.tap(find.byTooltip(testL10n.sort));
    await tester.pumpAndSettle();
    List<String> menuLabels() => tester
        .widgetList<M3eMenuRow>(find.byType(M3eMenuRow))
        .map((row) => row.label)
        .toList();
    expect(menuLabels(), [
      testL10n.sortTime,
      testL10n.sortName,
      testL10n.sortSize,
      testL10n.ascending,
    ]);
    final ascendingCheck = find.byKey(
      const ValueKey('m3e-menu-selected-check-升序'),
    );
    expect(ascendingCheck, findsNothing);
    await tester.tap(find.text(testL10n.ascending));
    await tester.pumpAndSettle();
    expect(ascendingCheck, findsOneWidget);
    await tester.tap(find.text(testL10n.sortName));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.sortTime), findsNothing);
    expect(ascendingCheck, findsNothing);
    expect(environment.listHomeSettings.favoritesSortMode, 'name');
    expect(environment.listHomeSettings.favoritesSortAscending, isTrue);

    // 空收藏也能进多选；批量检测项仍保留但会提示没有可检测项目。
    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    expect(menuLabels(), hasLength(5));
    expect(menuLabels().first, testL10n.multiSelect);
    expect(menuLabels()[2], testL10n.clearFavoriteUpdateFlags);
    expect(menuLabels(), contains(testL10n.checkFavoriteFolderUpdates));
    expect(menuLabels(), contains(testL10n.checkFavoriteAccess));
    final clearUpdatesRow = tester.widget<M3eMenuRow>(
      find.widgetWithText(M3eMenuRow, testL10n.clearFavoriteUpdateFlags),
    );
    expect(clearUpdatesRow.enabled, isFalse);
    expect(clearUpdatesRow.icon, Icons.check_circle_unread);
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: find.widgetWithText(
                M3eMenuRow,
                testL10n.checkFavoriteFolderUpdates,
              ),
              matching: find.byType(Icon),
            ),
          )
          .icon,
      Icons.folder_check,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: find.widgetWithText(M3eMenuRow, testL10n.checkFavoriteAccess),
              matching: find.byType(Icon),
            ),
          )
          .icon,
      Icons.document_search,
    );
    expect(find.text(testL10n.sortTime), findsNothing);
    expect(find.text(testL10n.sortName), findsNothing);
    expect(find.text(testL10n.sortSize), findsNothing);
    // 图标与传输页顶栏的多选入口一致（Checklist）
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: find.widgetWithText(M3eMenuRow, testL10n.multiSelect),
              matching: find.byType(Icon),
            ),
          )
          .icon,
      Icons.checklist,
    );
    await tester.tap(find.text(testL10n.multiSelect));
    await tester.pumpAndSettle();
    expect(environment.navigation.selectionMode, isTrue);

    // 第一次返回：退出多选，页面还在
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(environment.navigation.selectionMode, isFalse);
    expect(find.byType(FavoritesPage), findsOneWidget);

    // 再返回一次才退出页面
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesPage), findsNothing);
  });

  // 搜索框打开时返回键先退出搜索（与分享浏览页一致），再退出页面
  testWidgets('独立页面：搜索时返回只退出搜索，不退出页面', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const FavoritesPage(tabIndex: 3),
                  ),
                ),
                child: const Text('打开收藏'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开收藏'));
    await tester.pumpAndSettle();

    // 打开搜索：搜索框是带过渡淡入的
    await tester.tap(find.byTooltip(testL10n.search));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpAndSettle();

    // 第一次返回：只退出搜索，页面还在
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(FavoritesPage), findsOneWidget);

    // 再返回一次才退出页面
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesPage), findsNothing);
  });

  testWidgets('收藏搜索选项会立即应用大小写条件', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await environment.settingsState.store.load();
    environment.searchSettings.refresh();
    final transfers = buildTransferManagerForEnvironment(environment);
    addTearDown(transfers.dispose);
    await tester.runAsync(() async {
      await environment.db.addFavorite(
        kind: 'shareFile',
        name: 'REPORT.TXT',
        ref: 'https://example.com/report-upper',
      );
      await environment.db.addFavorite(
        kind: 'shareFile',
        name: 'report.txt',
        ref: 'https://example.com/report-lower',
      );
    });
    addTearDown(() async {
      await environment.db.removeFavorite('https://example.com/report-upper');
      await environment.db.removeFavorite('https://example.com/report-lower');
    });

    await tester.pumpWidget(
      _host(
        environment,
        const FavoritesPage(tabIndex: 3),
        transfers: transfers,
      ),
    );
    await _pumpUntilFound(tester, find.text('REPORT.TXT'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byTooltip(testL10n.search));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(find.byType(TextField), 'REPORT');
    await tester.pump();

    expect(find.text('REPORT.TXT'), findsOneWidget);
    expect(find.text('report.txt'), findsOneWidget);
    expect(find.byType(ListEnterAnimation), findsNothing);

    await environment.searchSettings.setOptions(
      const SearchOptions(matchCase: true),
    );
    await tester.pump();

    expect(find.text('REPORT.TXT'), findsOneWidget);
    expect(find.text('report.txt'), findsNothing);
  });

  testWidgets('收藏多选：分区可选择全部或仅选择已失效项', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final transfers = buildTransferManagerForEnvironment(environment);
    addTearDown(transfers.dispose);
    await tester.runAsync(() async {
      await environment.db.addFavorite(
        kind: 'shareFolder',
        name: '普通文件夹',
        ref: 'https://example.com/folder-ok',
      );
      await environment.db.addFavorite(
        kind: 'shareFolder',
        name: '失效文件夹',
        ref: 'https://example.com/folder-invalid',
      );
      await environment.db.addFavorite(
        kind: 'shareFile',
        name: '普通文件.txt',
        ref: 'https://example.com/file-ok',
      );
      await environment.db.addFavorite(
        kind: 'shareFile',
        name: '失效文件.txt',
        ref: 'https://example.com/file-invalid',
      );
      final favorites = await environment.db.favorites();
      for (final favorite in favorites.where(
        (item) => item.ref.contains('invalid'),
      )) {
        await environment.db.saveFavoriteShareStatus(
          id: favorite.id,
          status: FavoriteShareStatus.unavailable,
          checkedAt: 1,
        );
      }
    });

    await tester.pumpWidget(
      _host(environment, const FavoritesPage(), transfers: transfers),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('favorites-folders-select-all')),
      findsNothing,
    );
    expect(find.text(testL10n.select), findsNothing);
    expect(find.text(testL10n.selectUnavailable), findsNothing);
    final foldersHeader = find.byKey(
      const ValueKey('favorites-folders-header'),
    );
    final filesHeader = find.byKey(const ValueKey('favorites-files-header'));
    final foldersHeaderHeight = tester.getSize(foldersHeader).height;
    final filesHeaderHeight = tester.getSize(filesHeader).height;
    final foldersTitle = find.descendant(
      of: foldersHeader,
      matching: find.text(testL10n.favoriteFolders),
    );
    final filesTitle = find.descendant(
      of: filesHeader,
      matching: find.text(testL10n.favoriteFiles),
    );
    final foldersTitleTop = tester.getTopLeft(foldersTitle).dy;
    final filesTitleTop = tester.getTopLeft(filesTitle).dy;

    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.multiSelect));
    await tester.pumpAndSettle();

    expect(tester.getSize(foldersHeader).height, foldersHeaderHeight);
    expect(tester.getSize(filesHeader).height, filesHeaderHeight);
    expect(tester.getTopLeft(foldersTitle).dy, closeTo(foldersTitleTop, 0.01));
    expect(tester.getTopLeft(filesTitle).dy, closeTo(filesTitleTop, 0.01));
    expect(
      find.byKey(const ValueKey('favorites-folders-select-unavailable')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('favorites-files-select-unavailable')),
      findsOneWidget,
    );
    expect(find.text(testL10n.select), findsNWidgets(2));
    expect(find.text(testL10n.selectUnavailable), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('favorites-files-select-all')));
    await tester.pump();
    expect(find.text(testL10n.selectedCount(2)), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('favorites-folders-select-unavailable')),
    );
    await tester.pump();
    expect(find.text(testL10n.selectedCount(3)), findsOneWidget);
  });

  testWidgets('菜单可批量消除文件夹更新标志并随之置灰', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final transfers = buildTransferManagerForEnvironment(environment);
    addTearDown(transfers.dispose);
    const ref = 'https://share.example/read-all-ui';
    addTearDown(() async {
      final favorite = await environment.db.favoriteByRef(ref);
      if (favorite != null) {
        await environment.db.removeFavoriteById(favorite.id);
      }
    });
    await tester.runAsync(() async {
      await environment.db.addFavorite(
        kind: 'shareFolder',
        name: '待清理更新标记的目录',
        ref: ref,
      );
      final favorite = await environment.db.favoriteByRef(ref);
      await environment.db.saveFavoriteFolderSnapshot(
        id: favorite!.id,
        snapshot: const HeadFavoriteFolderSnapshot(
          head: FavoriteFolderHead(
            remoteId: 'latest',
            name: 'latest.zip',
            time: '2026-11-16',
            size: '2 M',
          ),
          checkedAt: 101,
        ),
        hasUpdate: true,
        updateAt: 201,
      );
    });

    await tester.pumpWidget(
      _host(environment, const FavoritesPage(), transfers: transfers),
    );
    await tester.pump();
    await _pumpUntilFound(tester, find.text('待清理更新标记的目录'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    final clearUpdatesRow = find.widgetWithText(
      M3eMenuRow,
      testL10n.clearFavoriteUpdateFlags,
    );
    expect(tester.widget<M3eMenuRow>(clearUpdatesRow).enabled, isTrue);
    await tester.tap(find.text(testL10n.clearFavoriteUpdateFlags));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.clearFavoriteUpdateFlags), findsNothing);
    await _pumpUntilFavoriteUpdateCleared(tester, environment, ref);
    await _pumpUntilGone(
      tester,
      find.text(testL10n.favoriteFolderUpdated('2026-11-16')),
    );
    await tester.pumpAndSettle();

    final saved = await tester.runAsync(
      () => environment.db.favoriteByRef(ref),
    );
    expect(saved?.folderHasUpdate, isFalse);
    expect(
      find.text(testL10n.favoriteFolderUpdated('2026-11-16')),
      findsNothing,
    );

    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<M3eMenuRow>(
            find.widgetWithText(M3eMenuRow, testL10n.clearFavoriteUpdateFlags),
          )
          .enabled,
      isFalse,
    );
  });

  testWidgets('收藏项菜单可单独消除已更新文件夹的更新标志', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);
    const targetRef = 'https://share.example/read-one-ui-target';
    const otherRef = 'https://share.example/read-one-ui-other';
    addTearDown(() async {
      for (final ref in [targetRef, otherRef]) {
        final favorite = await environment.db.favoriteByRef(ref);
        if (favorite != null) {
          await environment.db.removeFavoriteById(favorite.id);
        }
      }
    });
    late FavoriteItem target;
    late FavoriteItem other;
    await tester.runAsync(() async {
      await environment.db.addFavorite(
        kind: 'shareFolder',
        name: '待单独清理的目录',
        ref: targetRef,
      );
      await environment.db.addFavorite(
        kind: 'shareFolder',
        name: '保持更新的目录',
        ref: otherRef,
      );
      target = (await environment.db.favoriteByRef(targetRef))!;
      other = (await environment.db.favoriteByRef(otherRef))!;
      await environment.db.saveFavoriteFolderSnapshot(
        id: target.id,
        snapshot: const HeadFavoriteFolderSnapshot(
          head: FavoriteFolderHead(
            remoteId: 'target',
            name: 'target.zip',
            time: '2026-11-16',
            size: '2 M',
          ),
          checkedAt: 101,
        ),
        hasUpdate: true,
        updateAt: 201,
      );
      await environment.db.saveFavoriteFolderSnapshot(
        id: other.id,
        snapshot: const EmptyFavoriteFolderSnapshot(checkedAt: 202),
        hasUpdate: true,
        updateAt: 202,
      );
    });

    await tester.pumpWidget(
      _host(environment, const FavoritesPage(), transfers: transfers),
    );
    await tester.pump();
    await _pumpUntilFound(tester, find.text('待单独清理的目录'));
    await tester.pumpAndSettle();

    Finder itemMoreButton(int id) => find.descendant(
      of: find.byKey(ValueKey('favorite-$id')),
      matching: find.byTooltip(testL10n.moreActions),
    );
    List<String> itemMenuLabels() => tester
        .widgetList<M3eMenuRow>(find.byType(M3eMenuRow))
        .map((row) => row.label)
        .toList();

    await tester.tap(itemMoreButton(target.id));
    await tester.pumpAndSettle();
    expect(itemMenuLabels(), [
      testL10n.open,
      testL10n.copyLink,
      testL10n.checkFavoriteFolderUpdateShort,
      testL10n.clearFavoriteUpdateFlag,
      testL10n.editInfo,
      testL10n.unfavorite,
    ]);
    final clearOne = find.widgetWithText(
      M3eMenuRow,
      testL10n.clearFavoriteUpdateFlag,
    );
    expect(tester.widget<M3eMenuRow>(clearOne).enabled, isTrue);
    expect(tester.widget<M3eMenuRow>(clearOne).icon, Icons.check_circle_unread);

    await tester.tap(find.text(testL10n.clearFavoriteUpdateFlag));
    await tester.pumpAndSettle();
    await _pumpUntilFavoriteUpdateCleared(tester, environment, targetRef);
    await _pumpUntilGone(
      tester,
      find.byKey(ValueKey('favorite-update-dot-${target.id}')),
    );
    await tester.pumpAndSettle();

    final savedTarget = await tester.runAsync(
      () => environment.db.favoriteByRef(targetRef),
    );
    final savedOther = await tester.runAsync(
      () => environment.db.favoriteByRef(otherRef),
    );
    expect(savedTarget?.folderHasUpdate, isFalse);
    expect(savedTarget?.folderUpdateAt, isNull);
    expect(savedOther?.folderHasUpdate, isTrue);
    expect(savedOther?.folderUpdateAt, 202);
    expect(
      find.byKey(ValueKey('favorite-update-dot-${other.id}')),
      findsOneWidget,
    );

    await tester.tap(itemMoreButton(target.id));
    await tester.pumpAndSettle();
    expect(itemMenuLabels(), [
      testL10n.open,
      testL10n.copyLink,
      testL10n.checkFavoriteFolderUpdateShort,
      testL10n.editInfo,
      testL10n.unfavorite,
    ]);
  });

  testWidgets('收藏文件菜单在打开下方提供下载并复用网盘入队去重逻辑', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.settingsState.store.maxDownloads = 0;
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);
    const ref = 'https://share.example/favorite-download';
    addTearDown(() async {
      final favorite = await environment.db.favoriteByRef(ref);
      if (favorite != null) {
        await environment.db.removeFavoriteById(favorite.id);
      }
    });
    late FavoriteItem favorite;
    await tester.runAsync(() async {
      await environment.db.addFavorite(
        kind: 'shareFile',
        name: '收藏资料.zip',
        ref: ref,
        pwd: '9x2k',
      );
      favorite = (await environment.db.favoriteByRef(ref))!;
    });

    await tester.pumpWidget(
      _host(environment, const FavoritesPage(), transfers: transfers),
    );
    await tester.pump();
    await _pumpUntilFound(tester, find.text('收藏资料.zip'));
    await tester.pumpAndSettle();

    final moreButton = find.descendant(
      of: find.byKey(ValueKey('favorite-${favorite.id}')),
      matching: find.byTooltip(testL10n.moreActions),
    );
    List<String> itemMenuLabels() => tester
        .widgetList<M3eMenuRow>(find.byType(M3eMenuRow))
        .map((row) => row.label)
        .toList();

    await tester.tap(moreButton);
    await tester.pumpAndSettle();
    expect(itemMenuLabels(), [
      testL10n.open,
      testL10n.download,
      testL10n.copyLink,
      testL10n.editInfo,
      testL10n.unfavorite,
    ]);
    final downloadRow = find.widgetWithText(M3eMenuRow, testL10n.download);
    expect(
      tester.widget<M3eMenuRow>(downloadRow).icon,
      Icons.download_outlined,
    );

    await tester.tap(find.text(testL10n.download));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.downloadStarted), findsOneWidget);
    expect(transfers.tasks, hasLength(1));
    final task = transfers.tasks.single;
    expect(task.kind, TransferKind.download);
    expect(task.name, '收藏资料.zip');
    expect(task.referer, ref);
    expect(task.pwd, '9x2k');
    expect(task.refId, isNull);
    expect(task.status, TransferStatus.queued);

    await tester.tap(moreButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.download));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.downloadSkippedInTransfers), findsOneWidget);
    expect(transfers.tasks, hasLength(1));
  });

  testWidgets('菜单检测更新显示批量进度弹窗并可取消', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final transfers = buildTransferManagerForEnvironment(environment);
    addTearDown(transfers.dispose);
    addTearDown(() async {
      for (final favorite in await environment.db.favorites()) {
        await environment.db.removeFavoriteById(favorite.id);
      }
    });
    final gate = Completer<void>();
    await tester.runAsync(
      () => environment.db.addFavorite(
        kind: 'shareFolder',
        name: '收藏目录',
        ref: 'https://share.example/folder',
      ),
    );

    await tester.pumpWidget(
      _host(
        environment,
        const FavoritesPage(),
        favoriteCheckGateway: _GateFavoriteGateway(folderGate: gate),
        transfers: transfers,
      ),
    );
    await tester.pump();
    await _pumpUntilFound(tester, find.text('收藏目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.checkFavoriteFolderUpdates));
    await tester.pump();
    await _pumpUntilFound(tester, find.byType(AlertDialog));

    expect(
      find.widgetWithText(AlertDialog, testL10n.checkFavoriteFolderUpdates),
      findsOneWidget,
    );
    expect(find.text('收藏目录'), findsWidgets);
    expect(find.byKey(const ValueKey('batch-progress-cancel')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('batch-progress-cancel')));
    await tester.pump();
    await _pumpUntilGone(tester, find.byType(AlertDialog));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(testL10n.canceled), findsOneWidget);
  });

  testWidgets('菜单检测失效显示批量进度弹窗并可取消', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final transfers = buildTransferManagerForEnvironment(environment);
    addTearDown(transfers.dispose);
    addTearDown(() async {
      for (final favorite in await environment.db.favorites()) {
        await environment.db.removeFavoriteById(favorite.id);
      }
    });
    final gate = Completer<void>();
    await tester.runAsync(
      () => environment.db.addFavorite(
        kind: 'shareFile',
        name: '收藏文件.txt',
        ref: 'https://share.example/file',
      ),
    );

    await tester.pumpWidget(
      _host(
        environment,
        const FavoritesPage(),
        favoriteCheckGateway: _GateFavoriteGateway(fileGate: gate),
        transfers: transfers,
      ),
    );
    await tester.pump();
    await _pumpUntilFound(tester, find.text('收藏文件.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.checkFavoriteAccess));
    await tester.pump();
    await _pumpUntilFound(tester, find.byType(AlertDialog));

    expect(
      find.widgetWithText(AlertDialog, testL10n.checkFavoriteAccess),
      findsOneWidget,
    );
    expect(find.text('收藏文件.txt'), findsWidgets);
    expect(find.byKey(const ValueKey('batch-progress-cancel')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('batch-progress-cancel')));
    await tester.pump();
    await _pumpUntilGone(tester, find.byType(AlertDialog));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(testL10n.canceled), findsOneWidget);
  });

  testWidgets(
    '收藏分栏标题（窄屏）与视图顶部及上方列表组均保持16dp',
    (tester) => _expectFavoriteHeaderSpacing(tester, 420),
  );

  testWidgets(
    '收藏分栏标题（宽屏）与视图顶部及上方列表组均保持16dp',
    (tester) => _expectFavoriteHeaderSpacing(tester, 1000),
  );
}
