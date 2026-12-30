import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/favorite_monitor_models.dart';
import 'package:lancloud/core/folder_colors.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// v4（快速访问还混在 favorites 里）的表结构。
const _v4Schema = [
  'CREATE TABLE favorites(id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'kind TEXT NOT NULL, name TEXT NOT NULL, ref TEXT NOT NULL, '
      'pwd TEXT DEFAULT "", size TEXT DEFAULT "", title TEXT DEFAULT "", '
      'sharer TEXT DEFAULT "", created_at INTEGER NOT NULL)',
  'CREATE TABLE recents(id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'account TEXT NOT NULL, kind TEXT NOT NULL, name TEXT NOT NULL, '
      'ref TEXT NOT NULL, pwd TEXT DEFAULT "", opened_at INTEGER NOT NULL)',
  'CREATE TABLE downloads(ref TEXT PRIMARY KEY, name TEXT DEFAULT "", '
      'path TEXT DEFAULT "", created_at INTEGER NOT NULL)',
  'CREATE TABLE transfers(id TEXT PRIMARY KEY, kind TEXT NOT NULL, '
      'name TEXT DEFAULT "", status TEXT NOT NULL, total INTEGER DEFAULT 0, '
      'received INTEGER DEFAULT 0, error TEXT DEFAULT "", '
      'saved_path TEXT DEFAULT "", ref TEXT DEFAULT "", '
      'folder_id TEXT DEFAULT "", created_at INTEGER NOT NULL)',
];

void main() {
  test('收藏条目的显示名称：自定义标题优先，没设过就用名称', () {
    FavoriteItem item({String name = 'a.zip', String title = ''}) =>
        FavoriteItem(id: 1, kind: 'file', name: name, ref: 'r', title: title);
    expect(item().displayName, 'a.zip');
    expect(item(title: '自定义标题').displayName, '自定义标题');
  });

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // 迁移用例要预置旧版本库并让 AppDb 打开同一个文件：
    // 显式指定目录（默认测试环境会给每个测试文件一个独立临时目录）
    AppDb.debugDatabaseDirectory = await getDatabasesPath();
  });

  test('v4 → v5：快速访问独立成表并按账号区分，收藏不受影响', () async {
    final path = p.join(await getDatabasesPath(), 'lancloud.db');
    await databaseFactory.deleteDatabase(path);

    final legacy = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onCreate: (db, version) async {
          for (final sql in _v4Schema) {
            await db.execute(sql);
          }
        },
      ),
    );
    await legacy.insert('favorites', {
      'kind': 'pinFolder',
      'name': '蓝云图标包',
      'ref': '9000001',
      'created_at': 1,
    });
    await legacy.insert('favorites', {
      'kind': 'shareFolder',
      'name': '别人分享的文件夹',
      'ref': 'https://example.com/share',
      'created_at': 2,
    });
    await legacy.insert('recents', {
      'account': '100001',
      'kind': 'folder',
      'name': '另一个账号的目录',
      'ref': '9',
      'opened_at': 3,
    });
    await legacy.insert('recents', {
      'account': '100002',
      'kind': 'folder',
      'name': '我的目录',
      'ref': '71',
      'opened_at': 4,
    });
    await legacy.close();

    final db = AppDb.instance;

    // 旧的 pinFolder 迁移到 pins 表，且对所有账号可见
    final pins = await db.pins('100002');
    expect(pins.length, 1);
    expect(pins.first.name, '蓝云图标包');
    expect(pins.first.ref, '9000001');
    expect((await db.pins('100001')).length, 1);
    expect(await db.isPinned('100002', '9000001'), isTrue);

    // favorites 里只剩真正的收藏
    final favorites = await db.favorites();
    expect(favorites.length, 1);
    expect(favorites.first.kind, 'shareFolder');

    // 最近使用按账号隔离
    expect((await db.recents('100002')).single.name, '我的目录');
    expect((await db.recents('100001')).single.name, '另一个账号的目录');

    // 新增的快速访问只属于当前账号
    await db.addPin(account: '100001', name: 'B 目录', ref: '88');
    expect((await db.pins('100001')).length, 2);
    expect(await db.isPinned('100001', '88'), isTrue);
    expect(await db.isPinned('100002', '88'), isFalse);
    expect((await db.pins('100002')).length, 1);

    await db.removePin('88');
    expect((await db.pins('100001')).length, 1);
  });

  test('最近使用按上限裁剪：0 表示不记录', () async {
    final db = AppDb.instance;
    const account = 'limit-test';

    for (var i = 0; i < 5; i++) {
      await db.addRecent(
        account: account,
        kind: 'folder',
        name: '目录 $i',
        ref: '$i',
        limit: 3,
      );
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
    final kept = await db.recents(account);
    expect(kept.length, 3);
    expect(kept.first.name, '目录 4');

    // limit = 0：不再记录新条目
    await db.addRecent(
      account: account,
      kind: 'folder',
      name: '不记录',
      ref: 'x',
      limit: 0,
    );
    expect((await db.recents(account)).length, 3);

    // 调小上限立即裁剪
    await db.trimRecents(account, 1);
    expect((await db.recents(account)).single.name, '目录 4');

    // 设为 0 清空
    await db.trimRecents(account, 0);
    expect(await db.recents(account), isEmpty);
  });

  test('删除某条最近使用记录：只删该账号的该条', () async {
    final db = AppDb.instance;
    const account = 'remove-recent-test';
    for (final name in ['A', 'B', 'C']) {
      await db.addRecent(
        account: account,
        kind: 'folder',
        name: name,
        ref: name,
      );
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
    // 另一个账号下的同 ref 记录不应受影响
    await db.addRecent(
      account: 'remove-recent-other',
      kind: 'folder',
      name: 'B',
      ref: 'B',
    );

    await db.removeRecent(account: account, ref: 'B');

    expect((await db.recents(account)).map((r) => r.ref), ['C', 'A']);
    expect((await db.recents('remove-recent-other')).map((r) => r.ref), ['B']);
  });

  test('批量移除快速访问条目（删除文件夹时同步清理）', () async {
    final db = AppDb.instance;
    const account = 'remove-pins-test';
    List<PinItem> mine(List<PinItem> all) =>
        all.where((p) => p.account == account).toList();
    for (final ref in ['p-a', 'p-b', 'p-c']) {
      await db.addPin(account: account, name: ref, ref: ref);
    }

    await db.removePins(['p-a', 'p-c']);
    expect(mine(await db.pins(account)).map((p) => p.ref).toList(), ['p-b']);

    // 空列表直接返回，不影响其它条目
    await db.removePins(const <String>[]);
    expect(mine(await db.pins(account)).length, 1);
  });

  test('快速访问记录目录路径，并支持移到顶部', () async {
    final db = AppDb.instance;
    const account = 'pin-path-test';
    List<PinItem> mine(List<PinItem> all) =>
        all.where((p) => p.account == account).toList();

    await db.addPin(account: account, name: 'A', ref: 'pin-a', path: '根目录/A');
    await Future<void>.delayed(const Duration(milliseconds: 3));
    await db.addPin(
      account: account,
      name: 'B',
      ref: 'pin-b',
      path: '根目录/示例目录/B',
    );

    var list = mine(await db.pins(account));
    expect(list.map((p) => p.name), ['B', 'A']);
    expect(list.first.path, '根目录/示例目录/B');

    await Future<void>.delayed(const Duration(milliseconds: 3));
    await db.movePinToTop('pin-a');
    list = mine(await db.pins(account));
    expect(list.map((p) => p.name), ['A', 'B']);
    expect(list.first.path, '根目录/A');
  });

  test('恢复收藏夹：mergeFavorites 增量合并并按 ref 去重', () async {
    final db = AppDb.instance;
    // 先铺一个已知状态：只有 old
    await db.importTables({
      'favorites': [
        {'kind': 'shareFile', 'name': '旧的', 'ref': 'old', 'created_at': 1},
      ],
    });
    expect((await db.favorites()).map((f) => f.ref).toList(), ['old']);

    // 增量合并：old 重复（跳过）+ new 新增
    await db.importTables({
      'favorites': [
        {'kind': 'shareFile', 'name': '旧的', 'ref': 'old', 'created_at': 1},
        {'kind': 'shareFile', 'name': '新的', 'ref': 'new', 'created_at': 2},
      ],
    }, mergeFavorites: true);
    final merged = (await db.favorites()).map((f) => f.ref).toList();
    expect(merged, containsAll(<String>['old', 'new']));
    expect(merged.length, 2);

    // 不勾选保留时整表覆盖
    await db.importTables({
      'favorites': [
        {'kind': 'shareFile', 'name': '覆盖', 'ref': 'only', 'created_at': 3},
      ],
    });
    expect((await db.favorites()).map((f) => f.ref).toList(), ['only']);
  });

  test('收藏文件元数据可导出恢复，旧备份缺少新列时保持未知', () async {
    final db = AppDb.instance;
    const ref = 'https://share.example/metadata';
    await db.addFavorite(
      kind: 'shareFile',
      name: 'metadata.zip',
      ref: ref,
      pwd: 'abcd',
      size: '3 M',
      fileTime: '2026-11-12',
      sharer: '分享者',
      requiresPassword: true,
    );

    var favorite = (await db.favorites()).singleWhere(
      (item) => item.ref == ref,
    );
    expect(favorite.fileTime, '2026-11-12');
    expect(favorite.size, '3 M');
    expect(favorite.sharer, '分享者');
    expect(favorite.pwd, 'abcd');
    expect(favorite.requiresPassword, isTrue);

    final exported = await db.exportTables(
      favorites: true,
      pins: false,
      recents: false,
    );
    final row = (exported['favorites']! as List)
        .cast<Map<String, Object?>>()
        .singleWhere((item) => item['ref'] == ref);
    expect(row['file_time'], '2026-11-12');
    expect(row['requires_password'], 1);

    await db.importTables({
      'favorites': [row],
    });
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.fileTime, '2026-11-12');
    expect(favorite.requiresPassword, isTrue);

    await db.updateFavorite(favorite.id, pwd: 'newpass');
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.requiresPassword, isTrue);
    await db.updateFavorite(favorite.id, pwd: '');
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.requiresPassword, isFalse);

    // 旧版备份没有新增列：恢复后仍可读取，联网刷新前保持未知。
    await db.importTables({
      'favorites': [
        {
          'kind': 'shareFile',
          'name': 'legacy.zip',
          'ref': 'legacy-ref',
          'created_at': 1,
        },
      ],
    });
    favorite = (await db.favorites()).singleWhere(
      (item) => item.ref == 'legacy-ref',
    );
    expect(favorite.fileTime, isEmpty);
    expect(favorite.requiresPassword, isNull);
  });

  test('收藏文件夹快照、更新标记和访问状态可持久化并随备份恢复', () async {
    final db = AppDb.instance;
    const ref = 'https://share.example/folder-monitor';
    await db.addFavorite(kind: 'shareFolder', name: '待检测文件夹', ref: ref);
    var favorite = (await db.favorites()).singleWhere(
      (item) => item.ref == ref,
    );
    expect(favorite.folderSnapshot, isNull);
    expect(favorite.folderHasUpdate, isFalse);
    expect(favorite.shareStatus, FavoriteShareStatus.unchecked);

    const snapshot = HeadFavoriteFolderSnapshot(
      head: FavoriteFolderHead(
        remoteId: 'ihead1',
        name: '最新.zip',
        time: '2026-11-15',
        size: '5 M',
      ),
      checkedAt: 123,
    );
    await db.saveFavoriteFolderSnapshot(
      id: favorite.id,
      snapshot: snapshot,
      hasUpdate: true,
      updateAt: 456,
    );
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.folderHasUpdate, isTrue);
    expect(favorite.folderUpdateAt, 456);
    expect(favorite.shareStatus, FavoriteShareStatus.valid);
    expect(favorite.lastCheckedAt, 123);
    expect(favorite.folderSnapshot, isA<HeadFavoriteFolderSnapshot>());

    final exported = await db.exportTables(
      favorites: true,
      pins: false,
      recents: false,
    );
    final row = (exported['favorites']! as List)
        .cast<Map<String, Object?>>()
        .singleWhere((item) => item['ref'] == ref);
    expect(row['folder_snapshot'], snapshot.encode());
    expect(row['folder_has_update'], 1);

    await db.importTables({
      'favorites': [row],
    });
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.folderHasUpdate, isTrue);
    expect(favorite.folderSnapshot, isA<HeadFavoriteFolderSnapshot>());

    await db.saveFavoriteShareStatus(
      id: favorite.id,
      status: FavoriteShareStatus.passwordChanged,
      checkedAt: 789,
    );
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.shareStatus, FavoriteShareStatus.passwordChanged);
    expect(favorite.lastCheckedAt, 789);

    await db.clearFavoriteFolderUpdate(
      id: favorite.id,
      snapshot: const EmptyFavoriteFolderSnapshot(checkedAt: 900),
    );
    favorite = (await db.favorites()).singleWhere((item) => item.ref == ref);
    expect(favorite.folderHasUpdate, isFalse);
    expect(favorite.folderUpdateAt, isNull);
    expect(favorite.folderSnapshot, isA<EmptyFavoriteFolderSnapshot>());
    expect(favorite.shareStatus, FavoriteShareStatus.valid);
  });

  test('批量消除文件夹更新标志时保留快照并只通知一次刷新', () async {
    final db = AppDb.instance;
    const firstRef = 'https://share.example/read-all-first';
    const secondRef = 'https://share.example/read-all-second';
    await db.addFavorite(kind: 'shareFolder', name: '更新文件夹 1', ref: firstRef);
    await db.addFavorite(kind: 'shareFolder', name: '更新文件夹 2', ref: secondRef);
    final favorites = await db.favorites();
    final first = favorites.singleWhere((item) => item.ref == firstRef);
    final second = favorites.singleWhere((item) => item.ref == secondRef);
    const firstSnapshot = HeadFavoriteFolderSnapshot(
      head: FavoriteFolderHead(
        remoteId: 'first',
        name: 'first.zip',
        time: '2026-11-16',
        size: '1 M',
      ),
      checkedAt: 101,
    );
    const secondSnapshot = EmptyFavoriteFolderSnapshot(checkedAt: 202);
    await db.saveFavoriteFolderSnapshot(
      id: first.id,
      snapshot: firstSnapshot,
      hasUpdate: true,
      updateAt: 301,
    );
    await db.saveFavoriteFolderSnapshot(
      id: second.id,
      snapshot: secondSnapshot,
      hasUpdate: true,
      updateAt: 302,
    );

    final revision = db.revision.value;
    expect(await db.clearFavoriteFolderUpdates(), 2);
    expect(db.revision.value, revision + 1);

    final cleared = await db.favorites();
    final clearedFirst = cleared.singleWhere((item) => item.ref == firstRef);
    final clearedSecond = cleared.singleWhere((item) => item.ref == secondRef);
    expect(clearedFirst.folderHasUpdate, isFalse);
    expect(clearedFirst.folderUpdateAt, isNull);
    expect(clearedFirst.folderSnapshot?.sameAs(firstSnapshot), isTrue);
    expect(clearedSecond.folderHasUpdate, isFalse);
    expect(clearedSecond.folderUpdateAt, isNull);
    expect(clearedSecond.folderSnapshot?.sameAs(secondSnapshot), isTrue);

    expect(await db.clearFavoriteFolderUpdates(), 0);
    expect(db.revision.value, revision + 1);
  });

  test('单项消除文件夹更新标志只影响目标并保留快照', () async {
    final db = AppDb.instance;
    const targetRef = 'https://share.example/read-one-target';
    const otherRef = 'https://share.example/read-one-other';
    await db.addFavorite(kind: 'shareFolder', name: '目标文件夹', ref: targetRef);
    await db.addFavorite(kind: 'shareFolder', name: '其他文件夹', ref: otherRef);
    final favorites = await db.favorites();
    final target = favorites.singleWhere((item) => item.ref == targetRef);
    final other = favorites.singleWhere((item) => item.ref == otherRef);
    const targetSnapshot = HeadFavoriteFolderSnapshot(
      head: FavoriteFolderHead(
        remoteId: 'target',
        name: 'target.zip',
        time: '2026-11-16',
        size: '2 M',
      ),
      checkedAt: 101,
    );
    const otherSnapshot = EmptyFavoriteFolderSnapshot(checkedAt: 202);
    await db.saveFavoriteFolderSnapshot(
      id: target.id,
      snapshot: targetSnapshot,
      hasUpdate: true,
      updateAt: 301,
    );
    await db.saveFavoriteFolderSnapshot(
      id: other.id,
      snapshot: otherSnapshot,
      hasUpdate: true,
      updateAt: 302,
    );

    final revision = db.revision.value;
    expect(await db.clearFavoriteFolderUpdateFlag(target.id), isTrue);
    expect(db.revision.value, revision + 1);

    final clearedTarget = await db.favoriteByRef(targetRef);
    final keptOther = await db.favoriteByRef(otherRef);
    expect(clearedTarget?.folderHasUpdate, isFalse);
    expect(clearedTarget?.folderUpdateAt, isNull);
    expect(clearedTarget?.folderSnapshot?.sameAs(targetSnapshot), isTrue);
    expect(keptOther?.folderHasUpdate, isTrue);
    expect(keptOther?.folderUpdateAt, 302);
    expect(keptOther?.folderSnapshot?.sameAs(otherSnapshot), isTrue);

    expect(await db.clearFavoriteFolderUpdateFlag(target.id), isFalse);
    expect(db.revision.value, revision + 1);
  });

  test('修改收藏链接会清空旧分享的检测快照和状态', () async {
    final db = AppDb.instance;
    const ref = 'https://share.example/old-folder';
    await db.addFavorite(kind: 'shareFolder', name: '旧文件夹', ref: ref);
    var favorite = (await db.favorites()).singleWhere(
      (item) => item.ref == ref,
    );
    await db.saveFavoriteFolderSnapshot(
      id: favorite.id,
      snapshot: const EmptyFavoriteFolderSnapshot(checkedAt: 10),
      hasUpdate: true,
      updateAt: 20,
    );

    await db.updateFavorite(
      favorite.id,
      ref: 'https://share.example/new-folder',
    );
    favorite = (await db.favorites()).singleWhere(
      (item) => item.ref == 'https://share.example/new-folder',
    );
    expect(favorite.ref, 'https://share.example/new-folder');
    expect(favorite.folderSnapshot, isNull);
    expect(favorite.folderHasUpdate, isFalse);
    expect(favorite.folderUpdateAt, isNull);
    expect(favorite.shareStatus, FavoriteShareStatus.unchecked);
    expect(favorite.lastCheckedAt, isNull);
  });

  test('导出表：按备份内容裁剪', () async {
    final db = AppDb.instance;
    expect(
      await db.exportTables(favorites: false, pins: false, recents: false),
      isEmpty,
    );
    expect(
      (await db.exportTables()).keys,
      containsAll(<String>['favorites', 'pins', 'recents']),
    );
    expect((await db.exportTables()).keys, isNot(contains('downloads')));
    // 单独备份收藏时不导出其它使用数据
    expect(
      (await db.exportTables(
        favorites: true,
        pins: false,
        recents: false,
      )).keys,
      ['favorites'],
    );
  });

  test('清除使用数据：只清该账号的快速访问与最近使用，其它账号不受影响', () async {
    final db = AppDb.instance;

    await db.addPin(account: 'clear-a', name: 'A 目录', ref: 'clear-a-pin');
    await db.addPin(account: 'clear-b', name: 'B 目录', ref: 'clear-b-pin');
    await db.addRecent(
      account: 'clear-a',
      kind: 'folder',
      name: 'A 最近',
      ref: 'clear-a-recent',
    );
    await db.addRecent(
      account: 'clear-b',
      kind: 'folder',
      name: 'B 最近',
      ref: 'clear-b-recent',
    );

    await db.clearUsageData('clear-a');

    expect(await db.isPinned('clear-a', 'clear-a-pin'), isFalse);
    expect(await db.recents('clear-a'), isEmpty);
    // 另一个账号的快速访问 / 最近使用原样保留
    expect(await db.isPinned('clear-b', 'clear-b-pin'), isTrue);
    expect(
      (await db.recents('clear-b')).map((r) => r.ref),
      contains('clear-b-recent'),
    );
  });

  test('清除数据的分类清法：此账号只清自己，「其他账号数据」清掉其余账号全部数据', () async {
    final db = AppDb.instance;

    await db.addPin(account: 'data-a', name: 'A', ref: 'data-a-pin');
    await db.addPin(account: 'data-b', name: 'B', ref: 'data-b-pin');
    await db.setFolderColor(
      account: 'data-a',
      folderId: 'data-a-folder',
      color: FolderColorPreset.red,
    );
    await db.setFolderColor(
      account: 'data-b',
      folderId: 'data-b-folder',
      color: FolderColorPreset.blue,
    );
    await db.addRecent(
      account: 'data-a',
      kind: 'folder',
      name: 'A',
      ref: 'data-a-recent',
    );
    await db.addRecent(
      account: 'data-b',
      kind: 'folder',
      name: 'B',
      ref: 'data-b-recent',
    );

    // 此账号-快速访问：只清这个账号的行，别的账号不受影响
    await db.clearPins('data-a');
    expect(await db.isPinned('data-a', 'data-a-pin'), isFalse);
    expect(await db.isPinned('data-b', 'data-b-pin'), isTrue);

    // 其他账号数据：清掉除当前账号外的快速访问、最近使用与文件夹颜色
    await db.clearOtherUsageData('data-a');
    expect(await db.isPinned('data-b', 'data-b-pin'), isFalse);
    expect(await db.recents('data-b'), isEmpty);
    expect(await db.folderColors('data-b'), isEmpty);
    // 当前账号自己的最近使用还在（要清得单独勾「最近使用」）
    expect(
      (await db.recents('data-a')).map((r) => r.ref),
      contains('data-a-recent'),
    );
    expect(await db.folderColors('data-a'), {
      'data-a-folder': FolderColorPreset.red,
    });
  });
}
