import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/file_open_result.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:lancloud/core/transfer/transfer_issue.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/upload_policy.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/transfers_page.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/transfer_page_test_support.dart';

import 'support/l10n_test_support.dart';

class _UploadSourcePickerClient extends FolderPickerClient {
  int fetchCount = 0;

  @override
  Future<
    ({
      String? nickname,
      String? username,
      String level,
      LanzouUploadPolicy uploadPolicy,
    })
  >
  fetchAccountInfo({bool refresh = false, CancelToken? cancelToken}) async {
    fetchCount += 1;
    return (
      nickname: null,
      username: null,
      level: '',
      uploadPolicy: LanzouUploadPolicy.fallback,
    );
  }
}

void main() {
  testWidgets('Android 外接鼠标：右键菜单仅对带 ⋯ 的已结束任务开放', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    final (app, _) = await hostWithTasks(tester, [
      task('running', 'running.zip', status: TransferStatus.running)
        ..received = 40
        ..total = 100,
      task('done', 'done.zip', status: TransferStatus.done),
    ]);
    final runningRow = find.ancestor(
      of: find.text('running.zip'),
      matching: find.byType(Md3ListItem),
    );
    final doneRow = find.ancestor(
      of: find.text('done.zip'),
      matching: find.byType(Md3ListItem),
    );

    try {
      expect(
        find.descendant(
          of: runningRow,
          matching: find.byTooltip(testL10n.moreActions),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: doneRow,
          matching: find.byTooltip(testL10n.moreActions),
        ),
        findsOneWidget,
      );

      await tester.tap(
        runningRow,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await pumpTransferUi(tester);
      expect(find.byType(M3eMenuRow), findsNothing);

      final doneCenter = tester.getCenter(doneRow);
      await tester.tap(
        doneRow,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await pumpTransferUi(tester);
      expect(transferMenuLabels(tester), [testL10n.deleteRecord]);
      final menuCard = tester.getRect(
        find.byKey(const ValueKey('m3e-menu-card')),
      );
      expect(menuCard.topLeft, doneCenter);
    } finally {
      app.dispose();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('下载完成的项目：点击条目打开文件，⋯ 菜单给打开 / 分享 / 删除', (tester) async {
    final app = AppEnvironment();
    final manager = buildTransferManagerForEnvironment(app);
    manager.tasks.add(
      TransferTask(
          id: 'd1',
          kind: TransferKind.download,
          name: 'tool.apk',
          accountUid: '',
        )
        ..status = TransferStatus.done
        ..savedPath = '/tmp/tool.apk',
    );
    final opened = <String>[];
    final openedNames = <String?>[];
    final shared = <MethodCall>[];
    const shareChannel = MethodChannel('lancloud/share');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
          shared.add(call);
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, null),
    );
    await tester.pumpWidget(
      transferTestHost(
        app: app,
        manager: manager,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: TransfersPage(
            openFile: (path, {String? name}) async {
              opened.add(path);
              openedNames.add(name);
              return const FileOpenResult.success();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // MD3E 按钮组会额外渲染一份「离屏测量」副本（IgnorePointer 包着），
    // 所以按文字找按钮时要排掉不可点击的那份。
    await tester.tap(find.text(testL10n.download).hitTestable());
    await tester.pumpAndSettle();

    expect(find.text('tool.apk'), findsOneWidget);
    expect(find.byTooltip(testL10n.install), findsNothing);
    // 打开 / 分享都收进 ⋯ 菜单，行内不再单独给按钮
    expect(find.byTooltip(testL10n.open), findsNothing);
    expect(find.byTooltip(testL10n.share).hitTestable(), findsNothing);

    await openTransferRowMenu(tester, 'tool.apk');
    // 完成项：打开 / 分享 / 上传至网盘 / 删除此条记录 / 删除记录与文件，且不给「重试」
    expect(transferMenuLabels(tester), [
      testL10n.open,
      testL10n.share,
      testL10n.uploadToDrive,
      testL10n.deleteRecord,
      testL10n.deleteRecordAndFile,
    ]);

    await tester.tap(transferMenuItem(testL10n.open));
    await tester.pumpAndSettle();
    expect(opened, ['/tmp/tool.apk']);
    expect(openedNames, ['tool.apk']);

    await openTransferRowMenu(tester, 'tool.apk');
    await tester.tap(transferMenuItem(testL10n.share));
    await tester.pumpAndSettle();
    expect(shared, hasLength(1));
    expect(shared.single.method, 'shareFile');
    expect(shared.single.arguments['path'], '/tmp/tool.apk');
    // APK 用包安装类型，分享到系统面板后才能被识别
    expect(
      shared.single.arguments['mime'],
      'application/vnd.android.package-archive',
    );

    await tester.tap(find.text('tool.apk'));
    await tester.pumpAndSettle();
    expect(opened, ['/tmp/tool.apk', '/tmp/tool.apk']);
    expect(openedNames, ['tool.apk', 'tool.apk']);
    // 点击条目只打开文件，不会进入多选
    expect(selectionBarOpacity(tester), 0);
    app.dispose();
  });

  testWidgets('Windows 下载完成菜单使用资源管理器定位文案', (tester) async {
    final (app, _) = await hostWithTasks(tester, [
      TransferTask(
          id: 'd-win',
          kind: TransferKind.download,
          name: 'windows.zip',
          accountUid: '',
        )
        ..status = TransferStatus.done
        ..savedPath = '/tmp/windows.zip',
    ], capabilities: PlatformCapabilities.windows);
    await tester.tap(find.text(testL10n.download).hitTestable());
    await pumpTransferUi(tester);

    await openTransferRowMenu(tester, 'windows.zip');
    expect(transferMenuLabels(tester), [
      testL10n.open,
      testL10n.openContainingFolder,
      testL10n.uploadToDrive,
      testL10n.deleteRecord,
      testL10n.deleteRecordAndFile,
    ]);
    app.dispose();
  });

  testWidgets('iOS 下载完成菜单隐藏不可用的分享入口', (tester) async {
    final (app, _) = await hostWithTasks(tester, [
      TransferTask(
          id: 'd-ios',
          kind: TransferKind.download,
          name: 'ios.zip',
          accountUid: '',
        )
        ..status = TransferStatus.done
        ..savedPath = '/tmp/ios.zip',
    ], capabilities: PlatformCapabilities.ios);
    await tester.tap(find.text(testL10n.download).hitTestable());
    await pumpTransferUi(tester);

    await openTransferRowMenu(tester, 'ios.zip');
    expect(transferMenuLabels(tester), [
      testL10n.open,
      testL10n.uploadToDrive,
      testL10n.deleteRecord,
      testL10n.deleteRecordAndFile,
    ]);
    app.dispose();
  });

  testWidgets('下载多选分享一次提交全部已完成文件，忽略不可分享任务', (tester) async {
    final (app, manager) = await hostWithTasks(tester, [
      task(
        'd1',
        'one.zip',
        status: TransferStatus.done,
        kind: TransferKind.download,
      )..savedPath = '/tmp/one.zip',
      task(
        'd2',
        'two.apk',
        status: TransferStatus.done,
        kind: TransferKind.download,
      )..savedPath = '/tmp/two.apk',
      task(
        'd3',
        'failed.zip',
        status: TransferStatus.failed,
        kind: TransferKind.download,
      )..savedPath = '/tmp/failed.zip',
    ]);
    final shared = <MethodCall>[];
    const shareChannel = MethodChannel('lancloud/share');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
          shared.add(call);
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(shareChannel, null),
    );

    await tester.tap(find.text(testL10n.download).hitTestable());
    await tester.pumpAndSettle();
    await tester.longPress(find.text('one.zip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('two.apk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('failed.zip'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.ancestor(
        of: find.byTooltip(testL10n.share),
        matching: find.byType(BatchAction),
      ),
    );
    await tester.pumpAndSettle();

    expect(shared, hasLength(1));
    expect(shared.single.method, 'shareFiles');
    expect(
      shared.single.arguments['paths'],
      unorderedEquals(['/tmp/one.zip', '/tmp/two.apk']),
    );
    expect(shared.single.arguments['subject'], testL10n.share);
    expect(selectionBarOpacity(tester), 0);
    expect(manager.tasks, hasLength(3));
    app.dispose();
  });

  for (final (failure, message) in <(FileOpenFailure, String)>[
    (FileOpenFailure.fileNotFound, testL10n.openFileMissing),
    (FileOpenFailure.permissionDenied, testL10n.openFilePermissionDenied),
    (FileOpenFailure.noAssociatedApp, testL10n.openFileFailed),
    (FileOpenFailure.systemError, testL10n.openFileSystemError),
  ]) {
    testWidgets('下载打开失败时显示 $failure 对应提示', (tester) async {
      final app = AppEnvironment();
      final manager = buildTransferManagerForEnvironment(app);
      manager.tasks.add(
        TransferTask(
            id: 'd1',
            kind: TransferKind.download,
            name: 'broken.zip',
            accountUid: '',
          )
          ..status = TransferStatus.done
          ..savedPath = '/tmp/broken.zip',
      );
      await tester.pumpWidget(
        transferTestHost(
          app: app,
          manager: manager,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: TransfersPage(
              openFile: (path, {String? name}) async =>
                  FileOpenResult.failed(failure),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final downloadTab = find.descendant(
        of: find.byType(M3eConnectedButtonGroup<int>),
        matching: find.byIcon(app_icons.Icons.download),
      );
      await tester.tap(downloadTab.first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('broken.zip'));
      await tester.pump();
      expect(find.text(message), findsOneWidget);
      app.dispose();
    });
  }

  testWidgets('失败下载的 ⋯ 菜单：重试可用，删除记录与文件连带删掉本地文件', (tester) async {
    final app = AppEnvironment();
    final manager = buildTransferManagerForEnvironment(app);
    // widget 测试跑在 FakeAsync 里：测试体内的文件 I/O 必须走同步接口，
    // 否则 await 永远等不到真实事件循环上的回调
    final dir = Directory.systemTemp.createTempSync('lancloud-transfers');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${dir.path}/bad.zip');
    file.writeAsStringSync('partial');
    final failed =
        TransferTask(
            id: 'f1',
            kind: TransferKind.download,
            name: 'bad.zip',
            accountUid: '',
          )
          ..status = TransferStatus.failed
          // l10n-ignore: 服务端错误原文样例
          ..error = '网络错误'
          ..savedPath = file.path;
    manager.tasks.add(failed);
    await tester.pumpWidget(
      transferTestHost(
        app: app,
        manager: manager,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const TransfersPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.download).hitTestable());
    await tester.pumpAndSettle();

    await openTransferRowMenu(tester, 'bad.zip');
    // 失败项：不给打开 / 分享，给重试
    expect(transferMenuLabels(tester), [
      testL10n.retry,
      testL10n.deleteRecord,
      testL10n.deleteRecordAndFile,
    ]);

    // 这个任务没有可用的直链（等价于重启后重启下载）：retry 会改成提示重新发起，
    // 正好用来确认菜单确实调到了 TransferManager.retry
    await tester.tap(transferMenuItem(testL10n.retry));
    await tester.pumpAndSettle();
    expect(failed.error, testL10n.retryUnavailable);

    await openTransferRowMenu(tester, 'bad.zip');
    await tester.tap(transferMenuItem(testL10n.deleteRecordAndFile));
    // 先播删除动画（220ms）再真正移除
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(manager.tasks, isEmpty);
    expect(find.text('bad.zip'), findsNothing);
    // 文件是后台真实 I/O 删的：让真实事件循环跑两轮再回假时钟刷新续体
    for (var i = 0; i < 3 && file.existsSync(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(file.existsSync(), isFalse);
    app.dispose();
  });

  testWidgets('上传条目的 ⋯ 菜单只有重试（失败时）与删除此条记录', (tester) async {
    final app = AppEnvironment();
    final manager = buildTransferManagerForEnvironment(app);
    manager.tasks.addAll([
      task('u1', 'fail.zip', status: TransferStatus.failed),
      task('u2', 'ok.zip', status: TransferStatus.done),
    ]);
    await tester.pumpWidget(
      transferTestHost(
        app: app,
        manager: manager,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const TransfersPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.upload).hitTestable());
    await tester.pumpAndSettle();

    // 失败的上传项：重试 + 删除此条记录，没有打开 / 分享 / 删除记录与文件
    await openTransferRowMenu(tester, 'fail.zip');
    expect(transferMenuLabels(tester), [testL10n.retry, testL10n.deleteRecord]);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // 已完成的上传项：只剩删除此条记录（重试只给失败项）
    await openTransferRowMenu(tester, 'ok.zip');
    expect(transferMenuLabels(tester), [testL10n.deleteRecord]);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    app.dispose();
  });

  testWidgets('被跳过的上传单独分栏，菜单可仍然上传或删除记录', (tester) async {
    final (app, manager) = await hostWithTasks(tester, [
      task('u1', 'large.zip', status: TransferStatus.skipped)
        ..error = testL10n.uploadSkippedReasonUnsupported
        ..total = 10 * 1024 * 1024,
    ]);

    expect(find.text(testL10n.skippedUploads), findsWidgets);
    expect(find.text(testL10n.uploadSkippedReasonUnsupported), findsOneWidget);
    expect(find.textContaining('10.0 MB'), findsNothing);
    expect(
      find.byKey(const ValueKey('transfers-clear-skipped')),
      findsOneWidget,
    );

    await openTransferRowMenu(tester, 'large.zip');
    expect(transferMenuLabels(tester), [
      testL10n.rename,
      testL10n.uploadAnyway,
      testL10n.deleteRecord,
    ]);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('transfers-clear-skipped')));
    await tester.pumpAndSettle();
    expect(
      find.text(testL10n.clearSkippedUploadsConfirmMessage(1)),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('transfer-delete-confirm')));
    await tester.pumpAndSettle();
    expect(manager.tasks, isEmpty);
    expect(find.text('large.zip'), findsNothing);
    app.dispose();
  });

  testWidgets('被跳过副标题跟随界面语言切换', (tester) async {
    final app = AppEnvironment();
    final manager = buildTransferManagerForEnvironment(app);
    manager.tasks.add(
      task('u1', 'unsupported.bin', status: TransferStatus.skipped)
        ..error = const TransferIssue(TransferIssueCode.skippedUnsupported)
            .encode(),
    );

    Future<void> pumpLocale(Locale locale) async {
      await tester.pumpWidget(
        transferTestHost(
          app: app,
          manager: manager,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: locale,
            home: const TransfersPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(lookupAppLocalizations(locale).upload).hitTestable(),
      );
      await tester.pumpAndSettle();
    }

    await pumpLocale(const Locale('zh'));
    expect(find.text(testL10n.uploadSkippedReasonUnsupported), findsOneWidget);

    await pumpLocale(const Locale('en'));
    expect(
      find.text(
        lookupAppLocalizations(const Locale('en'))
            .uploadSkippedReasonUnsupported,
      ),
      findsOneWidget,
    );
    app.dispose();
  });

  testWidgets('已完成下载可从菜单上传至网盘，content URI 会先复制到缓存', (tester) async {
    final dir = Directory.systemTemp.createTempSync('lancloud-reupload-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final staged = File('${dir.path}${Platform.pathSeparator}saf.zip')
      ..writeAsStringSync('archive');
    final client = _UploadSourcePickerClient();
    final (app, manager) = await hostWithTasks(tester, [
      task(
        'd1',
        'saf.zip',
        status: TransferStatus.done,
        kind: TransferKind.download,
      )..savedPath = 'content://downloads/saf.zip',
    ], uploadClient: client);
    app.settingsState.store.autoStartUploads = false;
    app.accountState.store.accounts.add(
      Account(uid: 'u1', cookie: 'phpdisk_info=x'),
    );
    app.accountState.store.activeUid = 'u1';

    final channelCalls = <MethodCall>[];
    const channel = MethodChannel('lancloud/drag_drop');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          channelCalls.add(call);
          return call.method == 'copyToCache' ? staged.path : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await tester.tap(find.text(testL10n.download).hitTestable());
    await pumpTransferUi(tester);
    await openTransferRowMenu(tester, 'saf.zip');
    await tester.tap(transferMenuItem(testL10n.uploadToDrive));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.chooseTargetFolder), findsOneWidget);
    expect(find.text('saf.zip'), findsWidgets);

    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pumpAndSettle();

    final uploads = manager.tasks
        .where((task) => task.kind == TransferKind.upload)
        .toList(growable: false);
    expect(uploads, hasLength(1));
    expect(uploads.single.name, 'saf.zip');
    expect(uploads.single.folderId, '-1');
    expect(uploads.single.localFilePath, staged.path);
    expect(client.fetchCount, 1);
    expect(channelCalls, hasLength(1));
    expect(channelCalls.single.method, 'copyToCache');
    expect(channelCalls.single.arguments['uri'], 'content://downloads/saf.zip');
    expect(find.text(testL10n.dropUploaded(1)), findsOneWidget);
    app.dispose();
  });

  testWidgets('下载多选上传只处理已完成项，并忽略未完成或失败项', (tester) async {
    final dir = Directory.systemTemp.createTempSync('lancloud-reupload-many-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final first = File('${dir.path}${Platform.pathSeparator}one.txt')
      ..writeAsStringSync('one');
    final second = File('${dir.path}${Platform.pathSeparator}two.txt')
      ..writeAsStringSync('two');
    final ignored = File('${dir.path}${Platform.pathSeparator}bad.txt')
      ..writeAsStringSync('bad');
    final client = _UploadSourcePickerClient();
    final (app, manager) = await hostWithTasks(tester, [
      task(
        'd1',
        'one.txt',
        status: TransferStatus.done,
        kind: TransferKind.download,
      )..savedPath = first.path,
      task(
        'd2',
        'two.txt',
        status: TransferStatus.done,
        kind: TransferKind.download,
      )..savedPath = second.path,
      task(
        'd3',
        'bad.txt',
        status: TransferStatus.failed,
        kind: TransferKind.download,
      )..savedPath = ignored.path,
    ], uploadClient: client);
    app.settingsState.store.autoStartUploads = false;
    app.accountState.store.accounts.add(
      Account(uid: 'u1', cookie: 'phpdisk_info=x'),
    );
    app.accountState.store.activeUid = 'u1';

    await tester.tap(find.text(testL10n.download).hitTestable());
    await pumpTransferUi(tester);
    await tester.longPress(find.text('one.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('two.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bad.txt'));
    await tester.pumpAndSettle();

    final uploadAction = find.ancestor(
      of: find.byTooltip(testL10n.uploadToDrive),
      matching: find.byType(BatchAction),
    );
    expect(uploadAction, findsOneWidget);
    await tester.tap(uploadAction);
    await tester.pumpAndSettle();
    expect(find.text(testL10n.chooseTargetFolder), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pumpAndSettle();

    final uploads = manager.tasks
        .where((task) => task.kind == TransferKind.upload)
        .toList(growable: false);
    expect(
      uploads.map((task) => task.name),
      unorderedEquals(['one.txt', 'two.txt']),
    );
    expect(
      uploads.map((task) => task.localFilePath),
      unorderedEquals([first.path, second.path]),
    );
    expect(uploads.every((task) => task.folderId == '-1'), isTrue);
    expect(selectionBarOpacity(tester), 0);
    expect(find.text(testL10n.dropUploaded(2)), findsOneWidget);
    app.dispose();
  });
}
