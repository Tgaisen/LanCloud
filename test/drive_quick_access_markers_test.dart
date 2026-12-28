import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/cache_page_settings_state.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/search_settings_state.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/drive_page.dart';
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/transfer_test_support.dart'
    show EmptyTransferStore, buildTransferManagerForEnvironment;

late Directory _databaseDirectory;

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  bool present = true,
  int attempts = 80,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (finder.evaluate().isNotEmpty == present) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(finder, present ? findsOneWidget : findsNothing);
}

Future<AppEnvironment> _pumpDrive(
  WidgetTester tester, {
  required bool grid,
  required String accountUid,
  required String folderId,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  environment.accountState.store.accounts = [
    Account(uid: accountUid, cookie: 'cookie'),
  ];
  environment.accountState.store.activeUid = accountUid;
  environment.settingsState.store.gridView = grid;
  environment.drive.cache.put(
    '-1',
    CachedFolder(
      folders: [LzFolder(id: folderId, name: '快速目录', desc: '', hasPwd: true)],
      files: const <LzFile>[],
      path: const <PathNode>[],
      page: 1,
      hasMore: false,
    ),
  );
  final transfers = buildTransferManagerForEnvironment(
    environment,
    store: const EmptyTransferStore(),
  );
  addTearDown(transfers.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transferManagerProvider.overrideWithValue(transfers),
        accountStateProvider.overrideWithValue(environment.accountState),
        lanzouClientRegistryProvider.overrideWithValue(
          environment.clientRegistry,
        ),
        appDbProvider.overrideWithValue(environment.db),
        driveStateProvider.overrideWithValue(environment.drive),
        cachePageSettingsStateProvider.overrideWithValue(
          environment.cachePageSettings,
        ),
        listHomeSettingsStateProvider.overrideWithValue(
          environment.listHomeSettings,
        ),
        navigationAppearanceSettingsStateProvider.overrideWithValue(
          environment.navigationAppearanceSettings,
        ),
        navigationStateProvider.overrideWithValue(environment.navigation),
        searchSettingsStateProvider.overrideWithValue(
          environment.searchSettings,
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: const DrivePage(tabIndex: 0),
      ),
    ),
  );
  await tester.pump();
  return environment;
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    _databaseDirectory = await Directory.systemTemp.createTemp(
      'lancloud-quick-access-',
    );
    AppDb.debugDatabaseDirectory = _databaseDirectory.path;
  });

  tearDownAll(() async {
    await AppDb.instance.closeAndDelete();
    AppDb.debugDatabaseDirectory = null;
    await _databaseDirectory.delete(recursive: true);
  });

  for (final grid in [false, true]) {
    testWidgets('网盘${grid ? '网格' : '列表'}：文件夹加入或移出快速访问时显示 Keep 标记', (
      tester,
    ) async {
      final accountUid = grid ? 'grid-account' : 'list-account';
      final folderId = grid ? 'grid-folder' : 'list-folder';
      await tester.runAsync(() async {
        await AppDb.instance.addPin(
          account: accountUid,
          name: '快速目录',
          ref: folderId,
        );
      });
      await _pumpDrive(
        tester,
        grid: grid,
        accountUid: accountUid,
        folderId: folderId,
      );

      final keep = find.byIcon(Icons.keep);
      final lock = find.byIcon(Icons.lock_outline);
      await _pumpUntilFound(tester, keep);
      expect(keep, findsOneWidget);
      expect(lock, findsOneWidget);
      expect(tester.getCenter(keep).dx, lessThan(tester.getCenter(lock).dx));

      await tester.runAsync(() => AppDb.instance.removePin(folderId));
      await _pumpUntilFound(tester, keep, present: false);
      expect(keep, findsNothing);
      expect(lock, findsOneWidget);

      await tester.runAsync(() async {
        await AppDb.instance.addPin(
          account: accountUid,
          name: '快速目录',
          ref: folderId,
        );
      });
      await _pumpUntilFound(tester, keep);
      expect(keep, findsOneWidget);
    });
  }
}
