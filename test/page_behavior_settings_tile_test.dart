import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/cache_page_settings_state.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/page_behavior_settings_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_test_support.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child,
  ProviderContainer container,
) async {
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认启动页使用 Riverpod 状态，并局部刷新', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = CachePageSettingsState(store, DriveCache());
    final container = ProviderContainer(
      overrides: [cachePageSettingsStateProvider.overrideWithValue(state)],
    );
    await _pump(tester, const LaunchPageSettingsTile(), container);

    expect(find.text(testL10n.tabHome), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, testL10n.launchPage));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.tabDrive));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.launchPage, 'drive');
    expect(state.revision.value, 1);
    expect(find.text(testL10n.tabDrive), findsOneWidget);
  });

  testWidgets('首页目录打开方式使用 Riverpod 状态，并局部刷新', (tester) async {
    final l10n = lookupAppLocalizations(const Locale('zh'));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = ListHomeSettingsState(store);
    final container = ProviderContainer(
      overrides: [listHomeSettingsStateProvider.overrideWithValue(state)],
    );
    await _pump(tester, const HomeFolderOpenSettingsTile(), container);

    expect(find.text(l10n.openInDriveTab), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, testL10n.homeFolderOpen));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.openInNewPage));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.homeFolderOpenMode, 'page');
    expect(state.revision.value, 1);
    expect(find.text(l10n.openInNewPage), findsOneWidget);
  });
}
