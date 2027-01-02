import 'package:animations/animations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/system_motion.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/top_level_transition.dart';
import 'package:lancloud/ui/transfers_page.dart';
import 'package:material_ui/material_ui.dart';

import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart'
    show buildTransferManagerForEnvironment;

void main() {
  setUp(() {
    SystemMotion.motionMode.value = 'auto';
    SystemMotion.reduceMotion.value = false;
    SystemMotion.touchExploration.value = false;
  });

  Future<(AppEnvironment, TransferManager)> pumpPage(
    WidgetTester tester,
    List<TransferTask> tasks,
  ) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);
    manager.tasks.addAll(tasks);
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
    return (environment, manager);
  }

  testWidgets('本地传输列表首次显示时不播放入场动画', (tester) async {
    await pumpPage(tester, [
      TransferTask(
        id: 'download',
        kind: TransferKind.download,
        name: 'download.zip',
        accountUid: '',
      )..status = TransferStatus.done,
    ]);

    expect(find.byType(ListEnterAnimation), findsNothing);
    final opacities = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.text('download.zip'),
            matching: find.byType(Opacity),
          ),
        )
        .map((widget) => widget.opacity);
    expect(opacities, everyElement(1.0));
  });

  testWidgets('上传下载切换使用 TopLevelTransition', (tester) async {
    await pumpPage(tester, [
      TransferTask(
        id: 'download',
        kind: TransferKind.download,
        name: 'download.zip',
        accountUid: '',
      )..status = TransferStatus.done,
      TransferTask(
        id: 'upload',
        kind: TransferKind.upload,
        name: 'upload.zip',
        accountUid: '',
      )..status = TransferStatus.done,
    ]);

    final switcher = tester.widget<PageTransitionSwitcher>(
      find.byType(PageTransitionSwitcher),
    );
    expect(switcher.duration, kTopLevelTransitionDuration);
    expect(find.byType(TopLevelTransition), findsOneWidget);

    await tester.tap(find.text(testL10n.upload).hitTestable());
    await tester.pump();

    expect(find.byType(TopLevelTransition), findsNWidgets(2));
    expect(find.text('download.zip'), findsOneWidget);
    expect(find.text('upload.zip'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byType(TopLevelTransition), findsOneWidget);
    expect(find.text('download.zip'), findsNothing);
    expect(find.text('upload.zip'), findsOneWidget);
  });

  testWidgets('转场中快速往返切换不会复用同一个滚动控制器', (tester) async {
    final (environment, _) = await pumpPage(tester, [
      TransferTask(
        id: 'download',
        kind: TransferKind.download,
        name: 'download.zip',
        accountUid: '',
      )..status = TransferStatus.done,
      TransferTask(
        id: 'upload',
        kind: TransferKind.upload,
        name: 'upload.zip',
        accountUid: '',
      )..status = TransferStatus.done,
    ]);

    await tester.tap(find.text(testL10n.upload).hitTestable());
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.text(testL10n.download).hitTestable());
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('download.zip'), findsOneWidget);
    expect(environment.navigation.selectionMode, isFalse);
  });
}
