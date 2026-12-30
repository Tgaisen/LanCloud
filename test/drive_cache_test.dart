import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

CachedFolder _sample(String folderName) => CachedFolder(
  folders: [LzFolder(id: '1', name: folderName, desc: '')],
  files: const [],
  path: const [],
  page: 1,
  hasMore: false,
);

CachedFolder _sampleWithPath(
  String folderName, {
  List<LzFolder> folders = const [],
  List<PathNode> path = const [],
}) => CachedFolder(
  folders: folders.isEmpty
      ? [LzFolder(id: '1', name: folderName, desc: '')]
      : folders,
  files: const [],
  path: path,
  page: 1,
  hasMore: false,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('绑定账号会清空上一个账号的内存缓存', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('-1', _sample('账号1的目录'));
    expect(cache.get('-1'), isNotNull);

    await cache.bindAccount('2');
    expect(cache.get('-1'), isNull, reason: '换账号后不应看到上一个账号的目录');
  });

  test('根目录快照按账号分开持久化', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('-1', _sample('账号1的目录'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await cache.bindAccount('2');
    cache.put('-1', _sample('账号2的目录'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // 换回账号 1：读到的应该是账号 1 自己的快照
    final again = DriveCache();
    await again.bindAccount('1');
    expect(again.get('-1')?.folders.first.name, '账号1的目录');

    final other = DriveCache();
    await other.bindAccount('2');
    expect(other.get('-1')?.folders.first.name, '账号2的目录');
  });

  test('文件夹改名后同步缓存里的条目与路径节点', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put(
      '9',
      CachedFolder(
        folders: [LzFolder(id: '9', name: '旧名字', desc: '说明')],
        files: const [],
        // 子目录快照里带着自己那一级路径（改名前的旧名称）
        path: [PathNode(id: '9', name: '旧名字')],
        page: 1,
        hasMore: false,
      ),
    );

    cache.renameFolder('9', '新名字');

    final cached = cache.get('9')!;
    expect(cached.folders.single.name, '新名字');
    expect(cached.folders.single.desc, '说明', reason: '其它字段不应被改掉');
    expect(cached.path.single.name, '新名字');
  });

  test('解析缓存时忽略不是映射的坏条目', () {
    final cached = CachedFolder.fromJson({
      'folders': [
        {'id': '1', 'name': '保留', 'desc': ''},
        'broken',
      ],
      'files': const <Object?>[],
      'path': const <Object?>[],
      'page': 1,
      'hasMore': false,
    });

    expect(cached.folders.single.id, '1');
    expect(cached.folders.single.name, '保留');
  });

  test('目录失效后旧读取凭证不能把旧快照写回缓存', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('9', _sample('旧内容'));
    final token = cache.tokenFor('9');

    await cache.invalidateForMutation(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.renameFile,
        parentId: '9',
        itemId: 'f1',
      ),
    );

    expect(cache.get('9'), isNull);
    expect(
      cache.putIfFresh('9', _sample('旧请求结果'), token),
      isFalse,
      reason: '失效之后返回的旧列表结果不得覆盖缓存',
    );
    expect(cache.get('9'), isNull);

    final freshToken = cache.tokenFor('9');
    expect(cache.putIfFresh('9', _sample('新内容'), freshToken), isTrue);
    expect(cache.get('9')?.folders.single.name, '新内容');
  });

  test('移动文件同时作废源目录与目标目录', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('source', _sample('源目录'));
    cache.put('target', _sample('目标目录'));
    cache.put('other', _sample('其它目录'));
    final received = <DriveCacheInvalidation>[];
    cache.addChangeListener(received.add);

    await cache.invalidateForMutation(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.moveFile,
        parentId: 'source',
        targetFolderId: 'target',
        itemId: 'f1',
      ),
    );

    expect(cache.get('source'), isNull);
    expect(cache.get('target'), isNull);
    expect(cache.get('other'), isNotNull);
    expect(received, hasLength(1));
    expect(received.single.folderIds, {'source', 'target'});
    expect(received.single.kind, DriveMutationKind.moveFile);
  });

  test('文件夹改名与删除会作废自身、后代及父目录快照', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put(
      'parent',
      _sampleWithPath(
        '父目录',
        folders: [LzFolder(id: 'folder', name: '旧名字', desc: '')],
      ),
    );
    cache.put(
      'folder',
      _sampleWithPath(
        '旧名字',
        path: [PathNode(id: 'folder', name: '旧名字')],
      ),
    );
    cache.put(
      'child',
      _sampleWithPath(
        '子目录',
        path: [
          PathNode(id: 'folder', name: '旧名字'),
          PathNode(id: 'child', name: '子目录'),
        ],
      ),
    );
    cache.put('unrelated', _sample('无关目录'));
    final received = <DriveCacheInvalidation>[];
    cache.addChangeListener(received.add);

    await cache.invalidateForMutation(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.renameFolder,
        parentId: 'parent',
        itemId: 'folder',
      ),
    );

    expect(cache.get('parent'), isNull);
    expect(cache.get('folder'), isNull);
    expect(cache.get('child'), isNull);
    expect(cache.get('unrelated'), isNotNull);
    expect(received.single.folderIds, {'parent', 'folder', 'child'});
    expect(received.single.kind, DriveMutationKind.renameFolder);
    expect(received.single.itemId, 'folder');
  });

  test('根目录失效会删除该账号持久化快照，旧异步写盘不会将其恢复', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('-1', _sample('旧根目录'));

    await cache.invalidateForMutation(
      const DriveMutation(
        accountUid: '1',
        kind: DriveMutationKind.uploadFile,
        parentId: '-1',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final reloaded = DriveCache();
    await reloaded.bindAccount('1');
    expect(reloaded.get('-1'), isNull);
  });

  test('非当前账号的根目录写入也会清理其持久化快照', () async {
    final writer = DriveCache();
    await writer.bindAccount('2');
    writer.put('-1', _sample('账号2旧根目录'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final active = DriveCache();
    await active.bindAccount('1');
    await active.invalidateForMutation(
      const DriveMutation(
        accountUid: '2',
        kind: DriveMutationKind.createFolder,
        parentId: '-1',
      ),
    );

    final reloaded = DriveCache();
    await reloaded.bindAccount('2');
    expect(reloaded.get('-1'), isNull);
  });

  test('clear 同时清理当前账号的持久化根快照', () async {
    final cache = DriveCache();
    await cache.bindAccount('1');
    cache.put('-1', _sample('待清理根目录'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    cache.clear();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(cache.get('-1'), isNull);
    final reloaded = DriveCache();
    await reloaded.bindAccount('1');
    expect(reloaded.get('-1'), isNull);
  });
}
