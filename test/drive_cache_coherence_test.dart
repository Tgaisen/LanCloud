import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/drive_property_test_support.dart';

final class _MutableRootClient extends FakeDriveClient {
  String fileName = 'old.zip';

  @override
  Future<({List<LzFolder> folders, List<PathNode> path})> listFolders(
    String folderId, {
    CancelToken? cancelToken,
  }) async => (
    folders: folderId == '-1'
        ? [LzFolder(id: 'fd1', name: '子文件夹', desc: '')]
        : const <LzFolder>[],
    path: const <PathNode>[],
  );

  @override
  Future<({List<LzFile> files, bool hasMore})> listFilesPage(
    String folderId,
    int page, {
    CancelToken? cancelToken,
  }) async => (
    files: folderId == '-1' && page == 1
        // l10n-ignore: 接口返回的固定文件时间样例
        ? [LzFile(id: 'f1', name: fileName, size: '1 M', time: '刚刚', downs: 0)]
        : const <LzFile>[],
    hasMore: false,
  );
}

final class _GatedRootClient extends _MutableRootClient {
  int rootListCalls = 0;
  final Completer<void> secondStarted = Completer<void>();
  final Completer<void> releaseSecond = Completer<void>();

  @override
  Future<({List<LzFile> files, bool hasMore})> listFilesPage(
    String folderId,
    int page, {
    CancelToken? cancelToken,
  }) async {
    if (folderId != '-1' || page != 1) {
      return (files: const <LzFile>[], hasMore: false);
    }
    rootListCalls += 1;
    final capturedName = fileName;
    if (rootListCalls == 2) {
      secondStarted.complete();
      await releaseSecond.future;
    }
    return (
      files: [
        // l10n-ignore: 接口返回的固定文件时间样例
        LzFile(id: 'f1', name: capturedName, size: '1 M', time: '刚刚', downs: 0),
      ],
      hasMore: false,
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('其它入口写入后当前网盘页刷新并回写新快照', (tester) async {
    final client = _MutableRootClient();
    final app = FakeDriveApp(client);
    await app.environment.drive.cache.bindAccount('1');
    await pumpDrive(tester, app, freeTier: true);
    expect(find.text('old.zip'), findsOneWidget);

    client.fileName = 'new.zip';
    await app.environment.drive.mutations.record(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.renameFile,
        parentId: '-1',
        itemId: 'f1',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('new.zip'), findsOneWidget);
    expect(find.text('old.zip'), findsNothing);
    expect(app.environment.drive.cache.get('-1')?.files.single.name, 'new.zip');
  });

  testWidgets('失效前开始的旧刷新迟到返回时不会覆盖新结果', (tester) async {
    final client = _GatedRootClient();
    final app = FakeDriveApp(client);
    await app.environment.drive.cache.bindAccount('1');
    await pumpDrive(tester, app, freeTier: true);
    expect(find.text('old.zip'), findsOneWidget);

    await app.environment.drive.mutations.record(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.updateFileDescription,
        parentId: '-1',
        itemId: 'f1',
      ),
    );
    await tester.pump();
    expect(client.secondStarted.isCompleted, isTrue);

    client.fileName = 'new.zip';
    await app.environment.drive.mutations.record(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.renameFile,
        parentId: '-1',
        itemId: 'f1',
      ),
    );
    client.releaseSecond.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(client.rootListCalls, 3);
    expect(find.text('new.zip'), findsOneWidget);
    expect(find.text('old.zip'), findsNothing);
    expect(app.environment.drive.cache.get('-1')?.files.single.name, 'new.zip');
  });

  testWidgets('关闭目录缓存后其它入口写入仍会刷新当前画面', (tester) async {
    final client = _MutableRootClient();
    final app = FakeDriveApp(client);
    await app.environment.drive.cache.bindAccount('1');
    app.environment.settingsState.store.cacheFolders = false;
    await pumpDrive(tester, app, freeTier: true);
    expect(find.text('old.zip'), findsOneWidget);

    client.fileName = 'new.zip';
    await app.environment.drive.mutations.record(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.renameFile,
        parentId: '-1',
        itemId: 'f1',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('new.zip'), findsOneWidget);
    expect(app.environment.drive.cache.get('-1'), isNull);
  });
}
