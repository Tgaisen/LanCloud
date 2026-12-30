import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:lancloud/core/drive_mutation_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/drive_property_test_support.dart';

CachedFolder _folder(String name) => CachedFolder(
  folders: [LzFolder(id: 'child', name: name, desc: '')],
  files: const [],
  path: const [],
  page: 1,
  hasMore: false,
);

final class _FailingRenameClient extends FakeDriveClient {
  @override
  Future<void> setFileName(
    String fileId,
    String name, {
    CancelToken? cancelToken,
  }) async {
    throw const LanzouException(
      '重命名失败',
      code: LanzouErrorCode.renameRequiresMembership,
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('统一写入服务在移动成功后作废源目录和目标目录', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('source', _folder('源目录'));
    cache.put('target', _folder('目标目录'));
    cache.put('other', _folder('其它目录'));
    final client = FakeDriveClient();
    final service = DriveMutationService(cache);
    final changes = <DriveCacheInvalidation>[];
    cache.addChangeListener(changes.add);
    addTearDown(cache.dispose);

    await service.moveFile(
      client,
      sourceFolderId: 'source',
      targetFolderId: 'target',
      fileId: 'f1',
    );

    expect(client.movedFiles, [(id: 'f1', folderId: 'target')]);
    expect(cache.get('source'), isNull);
    expect(cache.get('target'), isNull);
    expect(cache.get('other'), isNotNull);
    expect(changes.single.kind, DriveMutationKind.moveFile);
    expect(changes.single.folderIds, {'source', 'target'});
  });

  test('写入失败时不作废仍然有效的缓存', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('-1', _folder('原快照'));
    final client = _FailingRenameClient();
    final service = DriveMutationService(cache);
    final changes = <DriveCacheInvalidation>[];
    cache.addChangeListener(changes.add);
    addTearDown(cache.dispose);

    await expectLater(
      service.renameFile(client, parentId: '-1', fileId: 'f1', name: 'b.zip'),
      throwsA(isA<LanzouException>()),
    );

    expect(cache.get('-1'), isNotNull);
    expect(changes, isEmpty);
  });
}
