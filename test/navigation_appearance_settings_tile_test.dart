import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/navigation_appearance_settings_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_test_support.dart';

void main() {
  testWidgets('导航外观开关使用 Riverpod 状态，并局部刷新', (tester) async {
    for (final setting in NavigationAppearanceSetting.values) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final state = NavigationAppearanceSettingsState(SettingsStore());
      final container = ProviderContainer(
        overrides: [
          navigationAppearanceSettingsStateProvider.overrideWithValue(state),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: NavigationAppearanceSettingsTile(setting: setting),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final switchTile = find.byType(SwitchListTile);
      final before = tester.widget<SwitchListTile>(switchTile).value;
      await tester.tap(switchTile);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pumpAndSettle();

      expect(state.revision.value, 1);
      expect(tester.widget<SwitchListTile>(switchTile).value, isNot(before));

      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('底栏显示项取消不写入，确认后一次提交', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = NavigationAppearanceSettingsState(store);
    final container = ProviderContainer(
      overrides: [
        navigationAppearanceSettingsStateProvider.overrideWithValue(state),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(body: NavBarItemsSettingsTile()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ListTile, testL10n.navBarItems));
    await tester.pumpAndSettle();
    final supportingText = find.byKey(
      const ValueKey('nav-bar-items-supporting-text'),
    );
    expect(supportingText, findsOneWidget);
    expect(tester.widget<Text>(supportingText).data, testL10n.navBarItemsHint);
    expect(
      find.ancestor(
        of: supportingText,
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(testL10n.tabTransfers),
      ),
    );
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();

    expect(store.navShowTransfers, isFalse);
    expect(store.navShowFavorites, isFalse);
    expect(state.revision.value, 0);

    await tester.tap(find.widgetWithText(ListTile, testL10n.navBarItems));
    await tester.pumpAndSettle();
    for (final label in [testL10n.tabTransfers, testL10n.favorite]) {
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(label),
        ),
      );
    }
    await tester.tap(find.text(testL10n.confirm));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.navShowTransfers, isTrue);
    expect(store.navShowFavorites, isTrue);
    expect(state.revision.value, 1);
    expect(
      find.text(navItemsLabel(testL10n, transfers: true, favorites: true)),
      findsOneWidget,
    );
  });
}
