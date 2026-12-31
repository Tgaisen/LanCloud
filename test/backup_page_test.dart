import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/backup/backup_sections.dart';
import 'package:lancloud/l10n/app_localizations_zh.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/backup_options_page.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';

import 'support/backup_page_test_support.dart';

import 'support/l10n_test_support.dart';

void main() {
  late BackupPageHarness harness;
  setUp(() {
    harness = BackupPageHarness();
    harness.setUp();
  });
  tearDown(() => harness.tearDown());

  testWidgets('备份页显示本地与 WebDAV 分组', (tester) async {
    await harness.pumpPage(tester);

    expect(find.text(testL10n.localBackup), findsOneWidget);
    expect(find.text(testL10n.backupNow), findsOneWidget);
    expect(find.text(testL10n.restoreFromFile), findsOneWidget);
    expect(find.text(testL10n.webdavAccount), findsOneWidget);
    expect(find.text(testL10n.backupOptions), findsOneWidget);
    expect(find.text(testL10n.webdavAutoBackup), findsOneWidget);
    expect(find.text(testL10n.webdavNotConfigured), findsOneWidget);
    expect(find.textContaining(testL10n.lastBackupAt('')), findsNothing);
    final webdavHeader = find.ancestor(
      of: find.text(testL10n.webdavSection),
      matching: find.byType(M3eSectionHeader),
    );
    final webdavHint = find.ancestor(
      of: find.text(testL10n.webdavNotConfigured),
      matching: find.byType(InfoHintCard),
    );
    expect(webdavHeader, findsOneWidget);
    expect(webdavHint, findsOneWidget);
    expect(
      tester.getRect(webdavHint).top,
      greaterThan(tester.getRect(webdavHeader).bottom),
    );
    expect(
      tester.getRect(webdavHint).bottom,
      lessThan(
        tester
            .getRect(find.widgetWithText(ListTile, testL10n.webdavAccount))
            .top,
      ),
    );
    final webdavList = find.ancestor(
      of: find.widgetWithText(ListTile, testL10n.webdavAccount),
      matching: find.byType(SegmentedList),
    );
    expect(
      tester.getRect(webdavList).top - tester.getRect(webdavHint).bottom,
      closeTo(16, 0.01),
    );
    final backupNowTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, testL10n.backupNow),
    );
    expect(
      (backupNowTile.trailing! as Icon).icon,
      app_icons.Icons.chevron_right,
    );
    final backupOptionsTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, testL10n.backupOptions),
    );
    expect(
      (backupOptionsTile.trailing! as Icon).icon,
      app_icons.Icons.chevron_right,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, testL10n.backupOptions),
        matching: find.byIcon(app_icons.Icons.tune),
      ),
      findsOneWidget,
    );
    // 旧的两个开关搬进「备份内容」弹窗
    expect(find.text('备份包含 Cookie'), findsNothing);
    expect(find.text('备份包含 WebDAV 账号'), findsNothing);
    // “备份选项”行只保留标题，不再显示挤占空间的内容摘要小标题
    expect(find.text(testL10n.backupSectionEmpty), findsNothing);
    // 云端备份已并入 WebDAV 分组，不再单独显示小标题
    expect(find.text(testL10n.webdavBackup), findsNothing);
  });

  testWidgets('立即备份：先勾选备份内容，再交给系统保存对话框', (tester) async {
    await harness.pumpPage(tester);

    await tester.tap(find.text(testL10n.backupNow));
    await tester.pumpAndSettle();

    // 独立页面默认一项都不勾，“继续”不可用
    final optionsPage = find.byType(BackupOptionsPage);
    expect(optionsPage, findsOneWidget);
    expect(
      find.descendant(
        of: optionsPage,
        matching: find.text(testL10n.backupPageTitle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: optionsPage, matching: find.byType(AppBarBackButton)),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, testL10n.continueLabel),
          )
          .onPressed,
      isNull,
    );
    // 常规 2 + 账号信息 3 + 敏感信息 2；账号条目只在勾 Cookie 时随备份写入，
    // 所以没有单独的「账号列表」分项
    final l10n = AppLocalizationsZh();
    expect(
      find.descendant(of: optionsPage, matching: find.byType(M3ePickTile)),
      findsNWidgets(7),
    );
    // 保护备份与备份内容各一组
    expect(
      find.descendant(of: optionsPage, matching: find.byType(SegmentedList)),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
        of: optionsPage,
        matching: find.text(l10n.backupSectionQuick),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: optionsPage,
        matching: find.text(l10n.backupSectionCookies),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: optionsPage,
        matching: find.text(testL10n.backupSectionSettings),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, testL10n.continueLabel));
    await tester.pumpAndSettle();

    expect(harness.fake.saveCount, 1);
    expect(harness.fake.lastSections, {BackupSection.settings});
    expect(harness.fake.lastPassphrase, isNull);
    expect(harness.savedCalls, hasLength(1));
    expect(
      '${harness.savedCalls.single.arguments['mime']}',
      'application/json',
    );
    expect(
      '${harness.savedCalls.single.arguments['fileName']}',
      endsWith('.json'),
    );
    expect(find.textContaining('lancloud-backup-test.json'), findsOneWidget);
  });

  testWidgets('系统保存对话框取消时不提示', (tester) async {
    harness.saveResult = null;
    await harness.pumpPage(tester);

    await tester.tap(find.text(testL10n.backupNow));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BackupOptionsPage),
        matching: find.text(testL10n.backupSectionFavorites),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, testL10n.continueLabel));
    await tester.pumpAndSettle();

    expect(harness.savedCalls, hasLength(1));
    expect(find.textContaining(testL10n.backupSaved('')), findsNothing);
  });

  testWidgets('生成备份期间显示加载弹窗，完成后再打开系统保存页', (tester) async {
    harness.fake.exportGate = Completer<void>();
    await harness.pumpPage(tester);

    await tester.tap(find.text(testL10n.backupNow));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BackupOptionsPage),
        matching: find.text(testL10n.backupSectionSettings),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, testL10n.continueLabel));
    await tester.pump();
    await tester.pump();

    expect(find.text(testL10n.generatingBackup), findsOneWidget);
    expect(harness.savedCalls, isEmpty);

    harness.fake.exportGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text(testL10n.generatingBackup), findsNothing);
    expect(harness.savedCalls, hasLength(1));
  });
}
