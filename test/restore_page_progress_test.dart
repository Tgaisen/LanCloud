import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_startup.dart';
import 'package:lancloud/core/backup/backup_crypto.dart';
import 'package:lancloud/core/backup/backup_dependencies.dart';
import 'package:lancloud/core/backup/backup_service.dart';
import 'package:lancloud/core/backup/backup_service_provider.dart';
import 'package:lancloud/core/backup/webdav_client.dart';
import 'package:lancloud/core/cookie_auth.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/restore_page.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _reloadFromStorage(AppEnvironment environment) =>
    AppStartup(environment: environment, onChanged: () {}).reloadFromStorage();

BackupDependencies backupDependenciesFor(AppEnvironment environment) =>
    BackupStoreDependencies(
      accounts: environment.accountState.store,
      settings: environment.settingsState.store,
      db: environment.db,
      reloadCallback: () => _reloadFromStorage(environment),
    );

class _RestoreBackupService extends BackupService {
  _RestoreBackupService(AppEnvironment environment, this.content)
    : super(backupDependenciesFor(environment));

  final String content;
  bool restored = false;

  @override
  Future<void> restoreFromString(
    String content, {
    String? passphrase,
    bool mergeFavorites = false,
    bool restoreAccounts = true,
  }) async {
    restored = true;
  }

  @override
  Future<List<WebdavEntry>> remoteBackupsWithConnection({
    required String url,
    required String username,
    required String password,
    required String path,
    CancelToken? cancelToken,
  }) async => const [
    WebdavEntry(name: 'lancloud-latest.json', href: '', size: 100),
  ];

  @override
  Future<String> webdavDownloadWithConnection(
    String name, {
    required String url,
    required String username,
    required String password,
    required String path,
    CancelToken? cancelToken,
  }) async => content;
}

class _GatedCookieAuth extends CookieAuth {
  final Completer<CookieAuthResult> result = Completer<CookieAuthResult>();
  int calls = 0;

  @override
  Future<CookieAuthResult> verifyFor(
    SensitiveAuthAction action,
    String reason, {
    Iterable<AuthMessages> messages = const <AuthMessages>[],
  }) {
    calls += 1;
    return result.future;
  }
}

void main() {
  testWidgets('解密后先显示预览，恢复凭据时才发起系统认证', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final plaintext = jsonEncode({
      'app': 'lancloud',
      'format': 3,
      'sections': ['webdavAccount'],
      'tables': <String, Object?>{},
      'webdav': {
        'url': 'https://dav.example.com/dav/',
        'username': 'user',
        'password': 'pwd',
        'backupPassphrase': 'backup-secret',
        'path': '/LanCloud',
      },
    });
    final encryption = await BackupCrypto.encrypt(
      plaintext,
      passphrase: 'backup-secret',
      iterations: 1000,
    );
    final encrypted = jsonEncode({
      'app': 'lancloud',
      'format': 3,
      'encryption': encryption,
    });
    final service = _RestoreBackupService(environment, encrypted);
    final auth = _GatedCookieAuth();
    CookieAuth.instance = auth;
    addTearDown(() {
      CookieAuth.instance = CookieAuth();
    });

    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backupServiceProvider.overrideWithValue(service),
          navigationAppearanceSettingsStateProvider.overrideWithValue(
            environment.navigationAppearanceSettings,
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const RestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(M3eSectionHeader, '请选择备份来源'), findsOneWidget);
    await tester.tap(find.text('WebDAV 云端'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(M3eSectionHeader, '请填写存放备份的 WebDAV 服务器信息'),
      findsOneWidget,
    );
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    expect(
      tester.getSize(find.widgetWithText(M3eButton, '连接并查找备份')),
      const Size(360, 48),
    );
    await tester.enterText(fields.at(0), 'https://dav.example.com/dav/');
    await tester.enterText(fields.at(1), 'user');
    await tester.enterText(fields.at(2), 'pwd');
    await tester.tap(find.text('连接并查找备份'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('lancloud-latest.json'));
    await tester.pumpAndSettle();
    expect(find.text('解锁加密备份'), findsOneWidget);
    expect(find.byType(M3eLinearProgressIndicator), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('backup-unlock-passphrase')),
      'backup-secret',
    );
    await tester.tap(find.text('解锁'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('解锁加密备份').evaluate().isEmpty) break;
    }

    expect(find.text('解锁加密备份'), findsNothing);
    expect(find.byType(M3eLinearProgressIndicator), findsNothing);
    expect(find.text('恢复凭据与数据'), findsOneWidget);
    // 预览阶段的主次操作同样走 MD3E 按钮组件，仅配色 / 强调层级不同。
    expect(
      tester.widget<M3eButton>(find.widgetWithText(M3eButton, '恢复凭据与数据')).style,
      M3EButtonStyle.filled,
    );
    expect(
      tester.widget<M3eButton>(find.widgetWithText(M3eButton, '仅恢复数据')).style,
      M3EButtonStyle.tonal,
    );
    final restoreAll = find.widgetWithText(M3eButton, '恢复凭据与数据');
    final restoreDataOnly = find.widgetWithText(M3eButton, '仅恢复数据');
    expect(tester.getSize(restoreAll), const Size(360, 48));
    expect(tester.getSize(restoreDataOnly), const Size(360, 48));
    expect(
      tester.getCenter(restoreAll).dx,
      moreOrLessEquals(tester.getCenter(restoreDataOnly).dx, epsilon: 0.01),
    );
    expect(auth.calls, 0);

    await tester.tap(find.text('恢复凭据与数据'));
    await tester.pump();
    expect(auth.calls, 1);
    auth.result.complete(CookieAuthResult.ok);
    await tester.pumpAndSettle();
    expect(service.restored, isTrue);
  });
}
