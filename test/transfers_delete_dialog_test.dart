import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/transfers_page.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart'
    show buildTransferManagerForEnvironment;

Future<(AppEnvironment, TransferManager)> _pumpTransfers(
  WidgetTester tester, {
  required TransferKind kind,
  String? savedPath,
}) async {
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  final manager = buildTransferManagerForEnvironment(environment);
  manager.tasks.add(
    TransferTask(
        id: 't1',
        kind: kind,
        name: 'a.zip',
        accountUid: '',
        localFilePath: kind == TransferKind.upload ? '/tmp/a.zip' : '',
      )
      ..status = TransferStatus.done
      ..savedPath = savedPath,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transferManagerProvider.overrideWithValue(manager),
        accountStateProvider.overrideWithValue(environment.accountState),
        navigationAppearanceSettingsStateProvider.overrideWithValue(
          environment.navigationAppearanceSettings,
        ),
        navigationStateProvider.overrideWithValue(environment.navigation),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: const TransfersPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .text(
          kind == TransferKind.download ? testL10n.download : testL10n.upload,
        )
        .hitTestable(),
  );
  await tester.pumpAndSettle();
  return (environment, manager);
}

void main() {
  testWidgets('传输页删除弹窗：上传相关不显示删除文件选项', (tester) async {
    await _pumpTransfers(tester, kind: TransferKind.upload);

    // 长按进多选 → 底部多选条的「删除」（图标按钮，按 tooltip 定位）打开确认弹窗
    await tester.longPress(find.text('a.zip'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.delete));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.transferDeleteConfirmTitle), findsOneWidget);
    expect(find.text(testL10n.deleteFilesToo), findsNothing);
    expect(find.byType(DialogListGroup), findsNothing);

    // 关掉弹窗并退出多选再收尾：页面 dispose 时还会去改导航状态
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.exitSelection));
    await tester.pumpAndSettle();
  });

  testWidgets('传输页删除弹窗：下载复选行在列表组里，组沿距内容边距 24dp', (tester) async {
    await _pumpTransfers(
      tester,
      kind: TransferKind.download,
      savedPath: '/tmp/a.zip',
    );
    await tester.longPress(find.text('a.zip'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.delete));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.deleteFilesToo), findsOneWidget);

    // 弹窗真正的内容面板（AlertDialog 自身是铺满屏幕的布局盒子）
    final surface = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Material),
        )
        .first;

    // 与「恢复确认」弹窗一致：选项行放进列表组，行铺满组宽，组沿距内容 24dp
    final group = find.byType(DialogListGroup);
    expect(group, findsOneWidget);
    final row = find.descendant(of: group, matching: find.byType(M3ePickTile));
    expect(
      tester.getSize(row).width,
      moreOrLessEquals(tester.getSize(group).width, epsilon: 0.5),
    );
    expect(
      tester.getTopLeft(group).dx - tester.getTopLeft(surface).dx,
      moreOrLessEquals(24, epsilon: 0.5),
    );

    // 关掉弹窗并退出多选再收尾：页面 dispose 时还会去改导航状态
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(testL10n.exitSelection));
    await tester.pumpAndSettle();
  });
}
