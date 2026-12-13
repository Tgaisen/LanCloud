import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/cookie_auth.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/app_localizations_zh.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/show_cookie_settings_tile.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _UnsupportedAuthenticator implements SensitiveActionAuthenticator {
  const _UnsupportedAuthenticator();

  @override
  bool get isSupported => false;

  @override
  Future<CookieAuthResult> verify(
    SensitiveAuthAction action,
    String reason, {
    required Iterable<AuthMessages> messages,
  }) async => CookieAuthResult.unavailable;
}

void main() {
  testWidgets('显示 Cookie 行只随当前账号变化局部刷新', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountStateProvider.overrideWithValue(environment.accountState),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(body: ShowCookieSettingsTile()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byType(ListTile);
    expect(tester.widget<ListTile>(tile).enabled, isFalse);

    environment.accountState.store.accounts.add(
      Account(uid: '556911', cookie: 'c', nickname: '土豆'),
    );
    environment.accountState.store.activeUid = '556911';
    await environment.listHomeSettings.setSortMode('name');
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(tile).enabled, isFalse);

    environment.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(tile).enabled, isTrue);
  });

  testWidgets('系统认证组件不可用时仍禁用显示 Cookie', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    CookieAuth.instance = CookieAuth(
      platform: TargetPlatform.linux,
      authenticator: const _UnsupportedAuthenticator(),
    );
    addTearDown(() => CookieAuth.instance = CookieAuth());
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.accountState.store.accounts.add(
      Account(uid: '556911', cookie: 'c', nickname: '土豆'),
    );
    environment.accountState.store.activeUid = '556911';
    environment.accountState.notifyAccountChanged();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountStateProvider.overrideWithValue(environment.accountState),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(body: ShowCookieSettingsTile()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect(tile.enabled, isFalse);
    expect(
      find.text(AppLocalizationsZh().cookieAuthUnavailable),
      findsOneWidget,
    );
  });
}
