import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/backup/backup_crypto.dart';
import 'package:lancloud/core/backup/backup_sections.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/backup_options_page.dart';
import 'package:lancloud/ui/backup_unlock_dialog.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:material_ui/material_ui.dart';

import 'support/l10n_test_support.dart';

Widget _host(Widget child) {
  final navigation = NavigationState();
  final appearance = NavigationAppearanceSettingsState(
    SettingsStore(),
    navigation: navigation,
  );
  addTearDown(navigation.dispose);
  addTearDown(appearance.revision.dispose);
  return ProviderScope(
    overrides: [
      navigationAppearanceSettingsStateProvider.overrideWithValue(appearance),
      navigationStateProvider.overrideWithValue(navigation),
    ],
    child: MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  testWidgets('备份选项使用独立页面，复用应用顶栏；无内容时动作置灰', (tester) async {
    BackupOptionsResult? result;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showBackupOptionsPage(
                context,
                initialSections: const {},
                confirmLabel: testL10n.continueLabel,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(BackupOptionsPage), findsOneWidget);
    expect(find.byType(TopBarOverlayScaffold), findsOneWidget);
    expect(find.widgetWithText(AppBar, testL10n.backupOptions), findsOneWidget);
    expect(find.byType(AppBarBackButton), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, testL10n.continueLabel),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester.getTopLeft(find.text(testL10n.backupSectionRecents)).dy,
      lessThan(
        tester.getTopLeft(find.text(testL10n.backupSectionFolderColors)).dy,
      ),
    );
    expect(
      tester.getTopLeft(find.text(testL10n.backupSectionFolderColors)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.backupSectionCookies)).dy),
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('backup-options-passphrase')),
          )
          .enabled,
      isFalse,
    );
    expect(result, isNull);
  });

  testWidgets('页面内备份内容选项：选中只更新复选框，不展开圆角也不填主容器色', (tester) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showBackupOptionsPage(
              context,
              initialSections: const {},
              confirmLabel: testL10n.continueLabel,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final target = find.descendant(
      of: find.byType(BackupOptionsPage),
      matching: find.text(testL10n.backupSectionFavorites),
    );
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();

    final tileFinder = find.widgetWithText(
      M3ePickTile,
      testL10n.backupSectionFavorites,
    );
    expect(tester.widget<M3ePickTile>(tileFinder).selected, isTrue);
    expect(
      tester
          .widget<Checkbox>(
            find.descendant(of: tileFinder, matching: find.byType(Checkbox)),
          )
          .value,
      isTrue,
    );
    final scheme = Theme.of(tester.element(tileFinder)).colorScheme;
    final row = find
        .ancestor(of: tileFinder, matching: find.byType(AnimatedContainer))
        .first;
    final decoration =
        tester.widget<AnimatedContainer>(row).decoration! as BoxDecoration;
    expect(decoration.color, scheme.surfaceContainerLow);
    expect(decoration.borderRadius, BorderRadius.circular(4));
    final listTile = tester.widget<ListTile>(
      find.descendant(of: tileFinder, matching: find.byType(ListTile)),
    );
    expect(listTile.selected, isFalse);
    expect(listTile.textColor, scheme.onSurface);
  });

  testWidgets('首次设置备份密码可以显示；敏感内容强制加密', (tester) async {
    BackupOptionsResult? result;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showBackupOptionsPage(
                context,
                initialSections: const {},
                confirmLabel: testL10n.continueLabel,
                verifySensitive: () async => true,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('常规'), findsNothing);
    expect(find.text('账号信息'), findsNothing);
    expect(find.text('敏感信息'), findsNothing);
    expect(find.text(testL10n.backupSectionQuickHint), findsOneWidget);
    expect(find.text(testL10n.backupSectionRecentsHint), findsOneWidget);
    expect(find.text(testL10n.backupSectionCookiesHint), findsOneWidget);
    expect(find.text(testL10n.backupSectionWebdavHint), findsOneWidget);

    final sensitiveTile = find.text(testL10n.backupSectionCookies);
    await tester.ensureVisible(sensitiveTile);
    await tester.pumpAndSettle();
    await tester.tap(sensitiveTile);
    await tester.pumpAndSettle();

    final protectionSwitch = tester.widget<M3eSwitchTile>(
      find.widgetWithText(M3eSwitchTile, testL10n.backupUseEncryption),
    );
    expect(protectionSwitch.value, isTrue);
    expect(protectionSwitch.enabled, isFalse);
    expect(protectionSwitch.subtitle, testL10n.backupPassphraseReminder);
    expect(find.text(testL10n.backupPassphraseReminder), findsOneWidget);
    expect(find.text(testL10n.backupEncryptionRequired), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const ValueKey('backup-options-passphrase')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip(testL10n.showPassword), findsOneWidget);
    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, app_icons.Icons.visibility),
        )
        .onPressed!();
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('backup-options-passphrase')),
          )
          .obscureText,
      isFalse,
    );
    expect(find.byTooltip(testL10n.hidePassword), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, testL10n.continueLabel));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.backupPassphraseRequired), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('backup-options-passphrase')),
      'backup-secret',
    );
    await tester.tap(find.widgetWithText(TextButton, testL10n.continueLabel));
    await tester.pumpAndSettle();

    expect(result?.sections, {BackupSection.cookies});
    expect(result?.passphrase, 'backup-secret');
  });

  testWidgets('普通内容可以关闭加密并明确返回不加密', (tester) async {
    BackupOptionsResult? result;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showBackupOptionsPage(
                context,
                initialSections: const {BackupSection.settings},
                initialPassphrase: 'old-passphrase',
                confirmLabel: testL10n.save,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 来自已保存配置的密码不在界面上提供明文查看入口。
    expect(find.byTooltip(testL10n.showPassword), findsNothing);
    await tester.tap(find.text(testL10n.backupUseEncryption));
    await tester.pumpAndSettle();
    final passphraseField = tester.widget<TextField>(
      find.byKey(const ValueKey('backup-options-passphrase')),
    );
    expect(passphraseField.enabled, isFalse);
    expect(
      find.byKey(const ValueKey('backup-options-passphrase')),
      findsOneWidget,
    );
    expect(find.text(testL10n.backupEncryptionOff), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, testL10n.save));
    await tester.pumpAndSettle();

    expect(result?.sections, {BackupSection.settings});
    expect(result?.passphrase, isEmpty);
  });

  testWidgets('解锁弹窗校验短密码、错误密码，正确密码返回明文', (tester) async {
    final encryption = await BackupCrypto.encrypt(
      '{"app":"lancloud","format":3,"tables":{}}',
      passphrase: 'backup-secret',
      iterations: 1000,
    );
    final content = jsonEncode({
      'app': 'lancloud',
      'format': 3,
      'encryption': encryption,
    });
    UnlockedBackup? unlocked;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              unlocked = await showBackupUnlockDialog(
                context,
                content: content,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byTooltip(testL10n.showPassword), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('backup-unlock-passphrase')),
          )
          .obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip(testL10n.showPassword));
    await tester.pump();
    expect(find.byTooltip(testL10n.hidePassword), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('backup-unlock-passphrase')),
          )
          .obscureText,
      isFalse,
    );
    await tester.enterText(
      find.byKey(const ValueKey('backup-unlock-passphrase')),
      'short',
    );
    await tester.tap(find.text(testL10n.backupUnlockAction));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.backupPassphraseTooShort), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('backup-unlock-passphrase')),
      'wrong-secret',
    );
    await tester.tap(find.text(testL10n.backupUnlockAction));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.backupPassphraseWrong), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('backup-unlock-passphrase')),
      'backup-secret',
    );
    await tester.tap(find.text(testL10n.backupUnlockAction));
    await tester.pump();
    expect(find.byType(M3eCircularProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(unlocked?.content, contains('"app":"lancloud"'));
    expect(unlocked?.passphrase, 'backup-secret');
  });
}
