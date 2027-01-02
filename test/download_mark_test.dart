import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/download_mark.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/transfer_test_support.dart'
    show buildTransferManagerForEnvironment;

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

Future<void> _pumpDownloadMenu(
  WidgetTester tester, {
  required PlatformCapabilities capabilities,
}) async {
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  final manager = buildTransferManagerForEnvironment(environment);
  final task =
      TransferTask(
          id: 'download-menu',
          kind: TransferKind.download,
          name: 'a.zip',
          accountUid: '',
        )
        ..status = TransferStatus.done
        ..savedPath = '/tmp/a.zip';
  manager.tasks.add(task);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transferManagerProvider.overrideWithValue(manager),
        platformCapabilitiesProvider.overrideWithValue(capabilities),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDownloadTaskMenu(
                context,
                anchor: const Rect.fromLTWH(100, 100, 48, 48),
                task: task,
                onRedownload: () async {},
              ),
              child: const Text('menu'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('menu'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('downloadMarkOf：网盘按 refId、分享按 referer 匹配，取最近一条', () {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);
    final older = TransferTask(
      id: 'd1',
      kind: TransferKind.download,
      name: 'a.zip',
      accountUid: '',
      refId: '1:f1',
      referer: 'https://share.example/x',
    )..status = TransferStatus.done;
    final newer = TransferTask(
      id: 'd2',
      kind: TransferKind.download,
      name: 'a.zip',
      accountUid: '',
      refId: '1:f1',
    )..status = TransferStatus.running;
    // 上传任务哪怕 referer 相同也不算
    final upload = TransferTask(
      id: 'u1',
      kind: TransferKind.upload,
      name: 'a.zip',
      accountUid: '',
      referer: 'https://share.example/x',
    );
    manager.tasks.addAll([older, newer, upload]);

    expect(manager.downloadMarkOf('1:f1')?.id, 'd2');
    expect(manager.downloadMarkOf('https://share.example/x')?.id, 'd1');
    expect(manager.downloadMarkOf(''), isNull);
    expect(manager.downloadMarkOf('1:f9'), isNull);
  });

  test('downloadMarkOf：忽略已取消的任务', () {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);
    final task = TransferTask(
      id: 'd1',
      kind: TransferKind.download,
      name: 'a.zip',
      accountUid: '',
      refId: '1:f1',
    )..status = TransferStatus.running;
    manager.tasks.add(task);

    expect(manager.downloadMarkOf('1:f1'), isNotNull);
    manager.cancel('d1');
    expect(manager.downloadMarkOf('1:f1'), isNull);
    expect(manager.tasks, isEmpty);
    expect(
      shouldSkipDriveBatchDownload(ref: '1:f1', transfers: manager),
      isFalse,
    );
  });

  test('shouldSkipDriveBatchDownload：只按传输列表判断，失败任务也跳过', () {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);

    final task = TransferTask(
      id: 'd1',
      kind: TransferKind.download,
      name: 'a.zip',
      accountUid: '1',
      refId: '1:f1',
    )..status = TransferStatus.failed;
    manager.tasks.add(task);
    for (final status in [
      TransferStatus.queued,
      TransferStatus.running,
      TransferStatus.paused,
      TransferStatus.saving,
      TransferStatus.done,
      TransferStatus.failed,
    ]) {
      task.status = status;
      expect(
        shouldSkipDriveBatchDownload(ref: '1:f1', transfers: manager),
        isTrue,
        reason: status.name,
      );
    }

    task.status = TransferStatus.canceled;
    expect(
      shouldSkipDriveBatchDownload(ref: '1:f1', transfers: manager),
      isFalse,
    );
  });

  test('marksRevision：入队 / 取消 / 删除任务会自增（供列表低频重建）', () {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);
    final before = manager.marksRevision.value;

    manager.addDownload(
      url: 'https://cdn.example/a.zip',
      name: 'a.zip',
      refId: '1:f1',
    );
    // 入队 + 开始跑各一次；下载中的进度更新不会自增（列表不跟着抖）
    expect(manager.marksRevision.value, before + 2);

    final task = manager.tasks.last;
    manager.cancel(task.id);
    expect(manager.marksRevision.value, before + 3);
    manager.removeTask(task.id);
    expect(manager.marksRevision.value, before + 3);
  });

  testWidgets('DownloadMarkIcon：按状态显示四类图标与对应读屏文案，取消后消失', (tester) async {
    final handle = tester.ensureSemantics();
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);
    final task = TransferTask(
      id: 'd1',
      kind: TransferKind.download,
      name: 'a.zip',
      accountUid: '',
      refId: '1:f1',
    )..status = TransferStatus.running;
    manager.tasks.add(task);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [transferManagerProvider.overrideWithValue(manager)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: Center(child: DownloadMarkIcon(markKey: '1:f1')),
          ),
        ),
      ),
    );
    await tester.pump();

    final cases = <(TransferStatus, IconData, String)>[
      (TransferStatus.queued, Icons.downloading, testL10n.waitingToDownload),
      (TransferStatus.resolving, Icons.downloading, testL10n.resolving),
      (TransferStatus.running, Icons.downloading, testL10n.downloading),
      (TransferStatus.resuming, Icons.downloading, testL10n.resumingDownload),
      (TransferStatus.paused, Icons.pause_circle_outline, testL10n.paused),
      (TransferStatus.saving, Icons.downloading, testL10n.saving),
      (TransferStatus.done, Icons.download_done, testL10n.downloaded),
      (TransferStatus.failed, Icons.file_download_off, testL10n.downloadFailed),
    ];
    for (final (status, icon, label) in cases) {
      task.status = status;
      manager.marksRevision.value += 1;
      await tester.pump();
      expect(find.byIcon(icon), findsOneWidget, reason: status.name);
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: status.name);
    }

    manager.cancel('d1');
    await tester.pump();
    expect(find.byIcon(Icons.file_download_off), findsNothing);
    expect(find.bySemanticsLabel(testL10n.downloadFailed), findsNothing);
    handle.dispose();
  });

  testWidgets('Md3ListItem：下载标记只在真实任务存在时并入名称末尾', (tester) async {
    final handle = tester.ensureSemantics();
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final manager = buildTransferManagerForEnvironment(environment);
    final task = TransferTask(
      id: 'd1',
      kind: TransferKind.download,
      name: '示例文件.pdf',
      accountUid: '',
      refId: '1:f1',
    )..status = TransferStatus.running;
    manager.tasks.add(task);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [transferManagerProvider.overrideWithValue(manager)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Md3ListItem(
              icon: Icons.folder,
              title: '示例文件.pdf',
              subtitle: '副标题内容',
              semanticsType: testL10n.fileKindPdf,
              badge: const DownloadMarkIcon(markKey: '1:f1'),
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        '示例文件.pdf. ${testL10n.fileKindPdf}\n副标题内容\n'
        '${testL10n.downloading}',
      ),
      findsOneWidget,
    );

    manager.cancel('d1');
    await tester.pump();
    expect(
      find.bySemanticsLabel('示例文件.pdf. ${testL10n.fileKindPdf}\n副标题内容'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.downloading), findsNothing);
    handle.dispose();
  });

  testWidgets('DownloadMarkIcon：没有 Provider 时静默不显示', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: DownloadMarkIcon(markKey: '1:f1')),
        ),
      ),
    );
    expect(find.byIcon(Icons.downloading), findsNothing);
  });

  testWidgets('下载菜单 Android 显示系统分享入口', (tester) async {
    await _pumpDownloadMenu(tester, capabilities: PlatformCapabilities.android);

    expect(find.text(testL10n.share), findsOneWidget);
  });

  testWidgets('下载菜单 Windows 显示资源管理器定位入口', (tester) async {
    await _pumpDownloadMenu(tester, capabilities: PlatformCapabilities.windows);

    expect(find.text(testL10n.openContainingFolder), findsOneWidget);
    expect(find.text(testL10n.share), findsNothing);
  });

  testWidgets('下载菜单 iOS 隐藏不可用的分享入口', (tester) async {
    await _pumpDownloadMenu(tester, capabilities: PlatformCapabilities.ios);

    expect(find.text(testL10n.share), findsNothing);
    expect(find.text(testL10n.openContainingFolder), findsNothing);
  });
}
