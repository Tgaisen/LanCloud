import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

import '../platform_support.dart';
import '../favorite_monitor_models.dart';
import '../folder_colors.dart';
import 'account_data.dart';

/// 快速访问里固定的一个网盘目录（按账号区分）。
class PinItem {
  PinItem({
    required this.id,
    required this.account,
    required this.name,
    required this.ref,
    this.path = '',
    this.createdAt = 0,
  });

  final int id;
  final String account;
  final String name;

  /// 网盘目录 id。
  final String ref;

  /// 固定时的目录路径，例如 根目录/示例目录。
  final String path;
  final int createdAt;
}

class FavoriteItem {
  FavoriteItem({
    required this.id,
    required this.kind,
    required this.name,
    required this.ref,
    this.pwd = '',
    this.size = '',
    this.fileTime = '',
    this.requiresPassword,
    this.title = '',
    this.sharer = '',
    this.createdAt = 0,
    this.folderSnapshot,
    this.folderHasUpdate = false,
    this.folderUpdateAt,
    this.shareStatus = FavoriteShareStatus.unchecked,
    this.lastCheckedAt,
  });

  final int id;
  final String kind; // file | folder | shareFile | shareFolder
  final String name;
  final String ref; // file id / folder id / share url
  final String pwd;
  final String size;

  /// 分享文件自身的时间；与 [createdAt]（加入收藏的时间）分开保存。
  final String fileTime;

  /// 是否启用提取码；null 表示旧收藏尚未缓存该信息。
  final bool? requiresPassword;
  final String title;
  final String sharer;
  final int createdAt;

  /// 文件夹首项快照；null 表示尚未完成首次基线检测。
  final FavoriteFolderSnapshot? folderSnapshot;

  /// 用户尚未打开收藏前持续保留的更新标记。
  final bool folderHasUpdate;

  /// 最近一次从无更新变成有更新的时间。
  final int? folderUpdateAt;

  /// 最近一次能够明确确认的分享访问状态。
  final FavoriteShareStatus shareStatus;

  /// 最近一次明确完成访问检测的时间。
  final int? lastCheckedAt;

  /// 显示名称：用户改过「标题」就用它，否则用文件 / 文件夹名。
  String get displayName => title.isEmpty ? name : title;
}

class RecentItem {
  RecentItem({
    required this.id,
    required this.account,
    required this.kind,
    required this.name,
    required this.ref,
    this.pwd = '',
    this.shareUrl = '',
    this.openedAt = 0,
  });

  final int id;
  final String account;
  final String kind;
  final String name;
  final String ref;
  final String pwd;

  /// 网盘文件 / 文件夹对应的分享链接缓存；分享条目本身可退回 [ref]。
  final String shareUrl;
  final int openedAt;
}

class AppDb {
  AppDb._();

  static final AppDb instance = AppDb._();

  Database? _db;
  bool _deletedForReset = false;

  /// 收藏/最近使用发生变化时自增，供首页即时刷新。
  final ValueNotifier<int> revision = ValueNotifier(0);

  /// 文件夹颜色发生变化时自增，避免网盘与首页为无关的收藏/最近记录重载。
  final ValueNotifier<int> folderColorRevision = ValueNotifier(0);

  void _touch() => revision.value += 1;

  void _touchFolderColors() => folderColorRevision.value += 1;

  Future<Database> get db async {
    final existing = _db;
    if (existing != null) return existing;
    if (_deletedForReset) {
      throw StateError('数据库已在删除所有数据时关闭');
    }
    final opened = await _open();
    if (_deletedForReset) {
      await opened.close();
      throw StateError('数据库已在删除所有数据时关闭');
    }
    return _db = opened;
  }

  /// 关闭并删除整个本地数据库，供 Windows「删除所有数据」使用。
  ///
  /// 调用前必须先停止所有传输等数据库写入者；删除后若进程未退出，
  /// 下一次 [db] 访问会重新创建空库。
  Future<void> closeAndDelete() async {
    _deletedForReset = true;
    final database = _db;
    _db = null;
    if (database != null) await database.close();
    final path = p.join(await _databaseDirectory(), 'lancloud.db');
    await databaseFactory.deleteDatabase(path);
  }

  Future<Database> _open() async {
    final path = p.join(await _databaseDirectory(), 'lancloud.db');
    return openDatabase(
      path,
      version: 16,
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE favorites('
          'id INTEGER PRIMARY KEY AUTOINCREMENT,'
          'kind TEXT NOT NULL,'
          'name TEXT NOT NULL,'
          'ref TEXT NOT NULL,'
          'pwd TEXT DEFAULT "",'
          'size TEXT DEFAULT "",'
          'file_time TEXT DEFAULT "",'
          'requires_password INTEGER,'
          'title TEXT DEFAULT "",'
          'sharer TEXT DEFAULT "",'
          'folder_snapshot TEXT,'
          'folder_has_update INTEGER DEFAULT 0,'
          'folder_update_at INTEGER,'
          'share_status TEXT DEFAULT "unchecked",'
          'last_checked_at INTEGER,'
          'created_at INTEGER NOT NULL)',
        );
        // 收藏判定按 ref（分享链接）查，加索引省得整表扫
        await db.execute('CREATE INDEX idx_favorites_ref ON favorites(ref)');
        await db.execute(
          'CREATE TABLE recents('
          'id INTEGER PRIMARY KEY AUTOINCREMENT,'
          'account TEXT NOT NULL,'
          'kind TEXT NOT NULL,'
          'name TEXT NOT NULL,'
          'ref TEXT NOT NULL,'
          'pwd TEXT DEFAULT "",'
          'share_url TEXT DEFAULT "",'
          'opened_at INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE pins('
          'id INTEGER PRIMARY KEY AUTOINCREMENT,'
          'account TEXT NOT NULL,'
          'name TEXT NOT NULL,'
          'ref TEXT NOT NULL,'
          'path TEXT DEFAULT "",'
          'created_at INTEGER NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE folder_colors('
          'account TEXT NOT NULL,'
          'folder_id TEXT NOT NULL,'
          'color_id TEXT NOT NULL,'
          'updated_at INTEGER NOT NULL,'
          'PRIMARY KEY(account, folder_id))',
        );
        await db.execute(
          'CREATE TABLE transfers('
          'id TEXT PRIMARY KEY,'
          'kind TEXT NOT NULL,'
          'name TEXT DEFAULT "",'
          'status TEXT NOT NULL,'
          'total INTEGER DEFAULT 0,'
          'received INTEGER DEFAULT 0,'
          'error TEXT DEFAULT "",'
          'saved_path TEXT DEFAULT "",'
          'ref TEXT DEFAULT "",'
          'folder_id TEXT DEFAULT "",'
          'folder_name TEXT DEFAULT "",'
          'referer TEXT DEFAULT "",'
          'pwd TEXT DEFAULT "",'
          'local_path TEXT DEFAULT "",'
          'account TEXT DEFAULT "",'
          'created_at INTEGER NOT NULL)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'CREATE TABLE IF NOT EXISTS downloads('
            'ref TEXT PRIMARY KEY,'
            'name TEXT DEFAULT "",'
            'path TEXT DEFAULT "",'
            'created_at INTEGER NOT NULL)',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            'CREATE TABLE IF NOT EXISTS transfers('
            'id TEXT PRIMARY KEY,'
            'kind TEXT NOT NULL,'
            'name TEXT DEFAULT "",'
            'status TEXT NOT NULL,'
            'total INTEGER DEFAULT 0,'
            'received INTEGER DEFAULT 0,'
            'error TEXT DEFAULT "",'
            'saved_path TEXT DEFAULT "",'
            'ref TEXT DEFAULT "",'
            'folder_id TEXT DEFAULT "",'
            'created_at INTEGER NOT NULL)',
          );
        }
        if (oldVersion < 4) {
          await db.execute(
            'ALTER TABLE favorites ADD COLUMN title TEXT DEFAULT ""',
          );
          await db.execute(
            'ALTER TABLE favorites ADD COLUMN sharer TEXT DEFAULT ""',
          );
        }
        if (oldVersion < 5) {
          // 快速访问从收藏表独立出来，并按账号区分；
          // 旧数据没有账号信息，account 留空表示所有账号可见。
          await db.execute(
            'CREATE TABLE IF NOT EXISTS pins('
            'id INTEGER PRIMARY KEY AUTOINCREMENT,'
            'account TEXT NOT NULL,'
            'name TEXT NOT NULL,'
            'ref TEXT NOT NULL,'
            'created_at INTEGER NOT NULL)',
          );
          final legacy = await db.query(
            'favorites',
            where: 'kind = ?',
            whereArgs: ['pinFolder'],
          );
          for (final row in legacy) {
            await db.insert('pins', {
              'account': '',
              'name': '${row['name']}',
              'ref': '${row['ref']}',
              'created_at':
                  row['created_at'] ?? DateTime.now().millisecondsSinceEpoch,
            });
          }
          await db.delete(
            'favorites',
            where: 'kind = ?',
            whereArgs: ['pinFolder'],
          );
        }
        if (oldVersion < 6) {
          // 快速访问记录所在路径，用于首页副标题
          await db.execute('ALTER TABLE pins ADD COLUMN path TEXT DEFAULT ""');
        }
        if (oldVersion < 7) {
          // 收藏判定（属性弹窗的收藏选中态）按 ref 查：加索引，别整表扫
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_favorites_ref ON favorites(ref)',
          );
        }
        if (oldVersion < 8) {
          // 下载任务重启后重试：留一份分享链接（+密码），用来重新解析直链
          await db.execute(
            'ALTER TABLE transfers ADD COLUMN referer TEXT DEFAULT ""',
          );
          await db.execute(
            'ALTER TABLE transfers ADD COLUMN pwd TEXT DEFAULT ""',
          );
        }
        if (oldVersion < 9) {
          // 上传任务重启后重试：留一份源文件路径（选文件 / 拖拽会先落到
          // 应用缓存目录，重启后路径仍然可用；缓存被清掉时重试会提示重新选择）
          await db.execute(
            'ALTER TABLE transfers ADD COLUMN local_path TEXT DEFAULT ""',
          );
        }
        if (oldVersion < 10) {
          // 上传要带账号 Cookie：把任务所属账号也持久化，重启后重试才不会
          // 拿着空账号去上传（服务端会回 "login not"）
          await db.execute(
            'ALTER TABLE transfers ADD COLUMN account TEXT DEFAULT ""',
          );
        }
        if (oldVersion < 11) {
          // “已加入下载”以 transfers 为唯一状态源，不再保留独立下载历史。
          await db.execute('DROP TABLE IF EXISTS downloads');
          await db.execute("DELETE FROM transfers WHERE status = 'canceled'");
        }
        if (oldVersion < 12) {
          // 待开始上传的副标题需要目录名称；旧记录无法可靠回填，保留空串。
          //
          // 曾运行过高版本、随后被 v11 构建把 user_version 写回的数据库，
          // 可能已经带有 folder_name 列；再次升级时只补缺失列。
          final columns = await db.rawQuery('PRAGMA table_info(transfers)');
          if (columns.every((row) => row['name'] != 'folder_name')) {
            await db.execute(
              'ALTER TABLE transfers ADD COLUMN folder_name TEXT DEFAULT ""',
            );
          }
        }
        if (oldVersion < 13) {
          // 首页最近使用菜单优先用本地缓存的分享链接判断收藏，避免每次
          // 打开菜单都请求网盘接口。旧记录无法离线回填，先保留空串。
          //
          // 曾运行过 v13、随后降到 v12 的数据库只会把 user_version 写回，
          // 不会删除 v13 新增的列；再次升级时必须能识别这种状态。
          final columns = await db.rawQuery('PRAGMA table_info(recents)');
          if (columns.every((row) => row['name'] != 'share_url')) {
            await db.execute(
              'ALTER TABLE recents ADD COLUMN share_url TEXT DEFAULT ""',
            );
          }
        }
        if (oldVersion < 14) {
          // 收藏属性弹窗先展示本地元信息，再异步刷新。旧收藏没有这些列
          // 时保持空时间 / null 密码状态，首次联网后由属性弹窗回填。
          final columns = await db.rawQuery('PRAGMA table_info(favorites)');
          final names = columns.map((row) => row['name']).toSet();
          if (names.isNotEmpty && !names.contains('file_time')) {
            await db.execute(
              'ALTER TABLE favorites ADD COLUMN file_time TEXT DEFAULT ""',
            );
          }
          if (names.isNotEmpty && !names.contains('requires_password')) {
            await db.execute(
              'ALTER TABLE favorites ADD COLUMN requires_password INTEGER',
            );
          }
        }
        if (oldVersion < 15) {
          // 收藏文件夹首发基线 / 更新标记 / 最近一次明确访问状态。
          // 旧收藏保持未检测状态；升级本身不触发联网。
          final columns = await db.rawQuery('PRAGMA table_info(favorites)');
          final names = columns.map((row) => row['name']).toSet();
          if (names.isNotEmpty) {
            if (!names.contains('folder_snapshot')) {
              await db.execute(
                'ALTER TABLE favorites ADD COLUMN folder_snapshot TEXT',
              );
            }
            if (!names.contains('folder_has_update')) {
              await db.execute(
                'ALTER TABLE favorites ADD COLUMN folder_has_update INTEGER DEFAULT 0',
              );
            }
            if (!names.contains('folder_update_at')) {
              await db.execute(
                'ALTER TABLE favorites ADD COLUMN folder_update_at INTEGER',
              );
            }
            if (!names.contains('share_status')) {
              await db.execute(
                'ALTER TABLE favorites ADD COLUMN share_status TEXT DEFAULT "unchecked"',
              );
            }
            if (!names.contains('last_checked_at')) {
              await db.execute(
                'ALTER TABLE favorites ADD COLUMN last_checked_at INTEGER',
              );
            }
          }
        }
        if (oldVersion < 16) {
          // 文件夹颜色是本机整理信息，按账号与网盘目录 id 关联；
          // 独立成表，避免取消快速访问或清理最近记录时连带丢失。
          await db.execute(
            'CREATE TABLE IF NOT EXISTS folder_colors('
            'account TEXT NOT NULL,'
            'folder_id TEXT NOT NULL,'
            'color_id TEXT NOT NULL,'
            'updated_at INTEGER NOT NULL,'
            'PRIMARY KEY(account, folder_id))',
          );
        }
      },
    );
  }

  /// 数据库目录。
  ///
  /// Android / iOS 沿用 sqflite 的原生实现（系统提供的 databases 目录）；
  /// 桌面端（Windows）没有 sqflite 原生插件，切到 sqflite_common_ffi
  /// 并把库文件放在应用支持目录（`%APPDATA%\<包名>\lancloud`），
  /// 而不是跟着 exe 走，避免安装在 Program Files 时没有写权限。
  Future<String> _databaseDirectory() async {
    // 测试可以显式指定目录（例如要预置一个旧版本库来验迁移）；
    // 没有指定时，测试环境给每个测试文件一个自己的临时目录。
    final override = debugDatabaseDirectory;
    if (override != null) {
      final dir = Directory(override);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return override;
    }
    // 测试环境（flutter test）给每个测试文件（独立 isolate）一个自己的数据库目录：
    // 并行跑的测试文件共用同一个 lancloud.db 时会互相污染、偶发 database is locked
    // （表现为随机某个用例失败、重跑就过）。生产运行不会带上这个环境变量。
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return _testDatabaseDir ??= Directory.systemTemp
          .createTempSync('lancloud_test_db_')
          .path;
    }
    if (!PlatformSupport.isDesktop) return getDatabasesPath();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    try {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      return dir.path;
    } catch (_) {
      // 兜底：单元测试等没有 path_provider 实现的环境
      return databaseFactory.getDatabasesPath();
    }
  }

  /// 测试环境下的数据库目录（每个测试文件只建一次）。
  static String? _testDatabaseDir;

  /// 测试用：显式指定数据库目录（例如迁移测试要预置旧版本库）。
  @visibleForTesting
  static String? debugDatabaseDirectory;

  // ---------------------------------------------------------------- transfers

  Future<void> saveTransfer({
    required String id,
    required String kind,
    required String name,
    required String status,
    int total = 0,
    int received = 0,
    String error = '',
    String savedPath = '',
    String ref = '',
    String folderId = '',
    String folderName = '',
    String referer = '',
    String pwd = '',
    String localPath = '',
    String account = '',
  }) async {
    final database = await db;
    final values = <String, Object?>{
      'kind': kind,
      'name': name,
      'status': status,
      'total': total,
      'received': received,
      'error': error,
      'saved_path': savedPath,
      'ref': ref,
      'folder_id': folderId,
      'folder_name': folderName,
      'referer': referer,
      'pwd': pwd,
      'local_path': localPath,
      'account': account,
    };
    final updated = await database.update(
      'transfers',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) {
      await database.insert('transfers', {
        'id': id,
        ...values,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
    }
  }

  Future<List<Map<String, Object?>>> loadTransfers() async {
    final database = await db;
    return database.query('transfers', orderBy: 'created_at ASC');
  }

  Future<void> deleteTransfer(String id) async {
    final database = await db;
    await database.delete('transfers', where: 'id = ?', whereArgs: [id]);
  }

  /// 批量删除传输记录：一条 SQL 落库，避免逐条删除带来的多次写盘。
  Future<void> deleteTransfers(List<String> ids) async {
    if (ids.isEmpty) return;
    final database = await db;
    final placeholders = List.filled(ids.length, '?').join(',');
    await database.delete(
      'transfers',
      where: 'id IN ($placeholders)',
      whereArgs: ids,
    );
  }

  // ---------------------------------------------------------------- favorites

  Future<void> addFavorite({
    required String kind,
    required String name,
    required String ref,
    String pwd = '',
    String size = '',
    String fileTime = '',
    bool? requiresPassword,
    String title = '',
    String sharer = '',
  }) async {
    final database = await db;
    await database.delete('favorites', where: 'ref = ?', whereArgs: [ref]);
    await database.insert('favorites', {
      'kind': kind,
      'name': name,
      'ref': ref,
      'pwd': pwd,
      'size': size,
      'file_time': fileTime,
      'requires_password': requiresPassword == null
          ? (pwd.isNotEmpty ? 1 : null)
          : (requiresPassword ? 1 : 0),
      'title': title,
      'sharer': sharer,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    _touch();
  }

  Future<void> updateFavorite(
    int id, {
    String? title,
    String? ref,
    String? pwd,
    String? name,
    String? sharer,
    String? size,
    String? fileTime,
    bool? requiresPassword,
  }) async {
    final database = await db;
    final current = await database.query(
      'favorites',
      columns: ['ref'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final refChanged =
        ref != null && current.isNotEmpty && '${current.single['ref']}' != ref;
    final passwordChanged = pwd != null;
    final passwordFlag = requiresPassword ?? pwd?.isNotEmpty;
    await database.update(
      'favorites',
      {
        'title': ?title,
        'ref': ?ref,
        'pwd': ?pwd,
        'name': ?name,
        'sharer': ?sharer,
        'size': ?size,
        'file_time': ?fileTime,
        if (passwordFlag != null) 'requires_password': passwordFlag ? 1 : 0,
        if (refChanged) 'folder_snapshot': null,
        if (refChanged) 'folder_has_update': 0,
        if (refChanged) 'folder_update_at': null,
        if (refChanged || passwordChanged) 'share_status': 'unchecked',
        if (refChanged) 'last_checked_at': null,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _touch();
  }

  Future<void> removeFavorite(String ref) async {
    final database = await db;
    await database.delete('favorites', where: 'ref = ?', whereArgs: [ref]);
    _touch();
  }

  Future<void> removeFavoriteById(int id) async {
    final database = await db;
    await database.delete('favorites', where: 'id = ?', whereArgs: [id]);
    _touch();
  }

  /// 批量删除收藏：一次落库、一次通知，列表整体刷新一遍
  /// （逐条删会触发多次 revision，界面看起来是条目一个个消失）。
  Future<void> removeFavoritesByIds(List<int> ids) async {
    if (ids.isEmpty) return;
    final database = await db;
    final placeholders = List.filled(ids.length, '?').join(',');
    await database.delete(
      'favorites',
      where: 'id IN ($placeholders)',
      whereArgs: ids,
    );
    _touch();
  }

  Future<bool> isFavorite(String ref) async {
    final database = await db;
    final rows = await database.query(
      'favorites',
      where: 'ref = ?',
      whereArgs: [ref],
    );
    return rows.isNotEmpty;
  }

  Future<FavoriteItem?> favoriteByRef(String ref) async {
    final database = await db;
    final rows = await database.query(
      'favorites',
      where: 'ref = ?',
      whereArgs: [ref],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _favoriteItemFromRow(rows.single);
  }

  Future<List<FavoriteItem>> favorites() async {
    final database = await db;
    final rows = await database.query(
      'favorites',
      where: 'kind != ?',
      whereArgs: ['pinFolder'],
      orderBy: 'created_at DESC',
    );
    return rows.map(_favoriteItemFromRow).toList();
  }

  FavoriteItem _favoriteItemFromRow(Map<String, Object?> row) {
    final updateAt = row['folder_update_at'];
    final checkedAt = row['last_checked_at'];
    return FavoriteItem(
      id: row['id'] as int,
      kind: '${row['kind']}',
      name: '${row['name']}',
      ref: '${row['ref']}',
      pwd: '${row['pwd']}',
      size: '${row['size']}',
      fileTime: '${row['file_time'] ?? ''}',
      requiresPassword: row['requires_password'] == null
          ? null
          : row['requires_password'] == true ||
                '${row['requires_password']}' == '1',
      title: '${row['title'] ?? ''}',
      sharer: '${row['sharer'] ?? ''}',
      createdAt: row['created_at'] as int,
      folderSnapshot: FavoriteFolderSnapshot.tryDecode(row['folder_snapshot']),
      folderHasUpdate:
          row['folder_has_update'] == true ||
          '${row['folder_has_update']}' == '1',
      folderUpdateAt: updateAt is int ? updateAt : null,
      shareStatus: favoriteShareStatusFromName(row['share_status']),
      lastCheckedAt: checkedAt is int ? checkedAt : null,
    );
  }

  /// 文件夹成功取得首项后保存基线，并一次性写入更新状态。
  Future<void> saveFavoriteFolderSnapshot({
    required int id,
    required FavoriteFolderSnapshot snapshot,
    required bool hasUpdate,
    int? updateAt,
  }) async {
    final database = await db;
    await database.update(
      'favorites',
      {
        'folder_snapshot': snapshot.encode(),
        'folder_has_update': hasUpdate ? 1 : 0,
        'folder_update_at': updateAt,
        'share_status': FavoriteShareStatus.valid.name,
        'last_checked_at': snapshot.checkedAt,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _touch();
  }

  /// 文件或文件夹明确失效 / 提取码变更时保存访问状态。
  Future<void> saveFavoriteShareStatus({
    required int id,
    required FavoriteShareStatus status,
    required int checkedAt,
  }) async {
    final database = await db;
    await database.update(
      'favorites',
      {'share_status': status.name, 'last_checked_at': checkedAt},
      where: 'id = ?',
      whereArgs: [id],
    );
    _touch();
  }

  /// 用户成功进入收藏文件夹：用刚解析出的首项刷新基线并消除更新。
  Future<void> clearFavoriteFolderUpdate({
    required int id,
    required FavoriteFolderSnapshot snapshot,
  }) =>
      saveFavoriteFolderSnapshot(id: id, snapshot: snapshot, hasUpdate: false);

  /// 用户从收藏菜单把全部文件夹的更新标记一次性视为已读。
  ///
  /// 检测命中时首项快照已经更新为当前内容，因此保留快照即可把它作为已确认
  /// 基线：内容不变时再次检测不会命中，只有首项再次变化才重新标记。
  Future<int> clearFavoriteFolderUpdates() async {
    final database = await db;
    final changed = await database.update(
      'favorites',
      {'folder_has_update': 0, 'folder_update_at': null},
      where: 'kind = ? AND folder_has_update = 1',
      whereArgs: ['shareFolder'],
    );
    if (changed > 0) _touch();
    return changed;
  }

  /// 用户从收藏项菜单消除单个文件夹的更新标记。
  ///
  /// 与批量消除保持同一口径：只清未读状态，保留已更新为首项的快照，供下次
  /// 检测继续比较；返回是否确实清掉了一条更新记录。
  Future<bool> clearFavoriteFolderUpdateFlag(int id) async {
    final database = await db;
    final changed = await database.update(
      'favorites',
      {'folder_has_update': 0, 'folder_update_at': null},
      where: 'id = ? AND kind = ? AND folder_has_update = 1',
      whereArgs: [id, 'shareFolder'],
    );
    if (changed > 0) _touch();
    return changed > 0;
  }

  /// 修改分享链接后，旧快照与访问结果都不再属于同一分享。
  Future<void> resetFavoriteMonitor(int id) async {
    final database = await db;
    await database.update(
      'favorites',
      {
        'folder_snapshot': null,
        'folder_has_update': 0,
        'folder_update_at': null,
        'share_status': FavoriteShareStatus.unchecked.name,
        'last_checked_at': null,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _touch();
  }

  // --------------------------------------------------------------------- pins

  /// 某个账号的快速访问（旧数据 account 为空，所有账号都可见）。
  Future<List<PinItem>> pins(String account) async {
    final database = await db;
    final rows = await database.query(
      'pins',
      where: "account = ? OR account = ''",
      whereArgs: [account],
      orderBy: 'created_at DESC',
    );
    return rows
        .map(
          (r) => PinItem(
            id: r['id'] as int,
            account: '${r['account']}',
            name: '${r['name']}',
            ref: '${r['ref']}',
            path: '${r['path'] ?? ''}',
            createdAt: r['created_at'] as int,
          ),
        )
        .toList();
  }

  Future<bool> isPinned(String account, String ref) async {
    final database = await db;
    final rows = await database.query(
      'pins',
      where: "ref = ? AND (account = ? OR account = '')",
      whereArgs: [ref, account],
    );
    return rows.isNotEmpty;
  }

  Future<void> addPin({
    required String account,
    required String name,
    required String ref,
    String path = '',
  }) async {
    final database = await db;
    await database.delete('pins', where: 'ref = ?', whereArgs: [ref]);
    await database.insert('pins', {
      'account': account,
      'name': name,
      'ref': ref,
      'path': path,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    _touch();
  }

  Future<void> removePin(String ref) async {
    final database = await db;
    await database.delete('pins', where: 'ref = ?', whereArgs: [ref]);
    _touch();
  }

  /// 批量移除快速访问条目（删除文件夹时同步清理，一次通知）。
  Future<void> removePins(Iterable<String> refs) async {
    final list = refs.toList();
    if (list.isEmpty) return;
    final database = await db;
    final placeholders = List.filled(list.length, '?').join(', ');
    await database.delete(
      'pins',
      where: 'ref IN ($placeholders)',
      whereArgs: list,
    );
    _touch();
  }

  /// 把某个固定目录移到最前（刷新创建时间即可，列表按创建时间倒序）。
  Future<void> movePinToTop(String ref) async {
    final database = await db;
    await database.update(
      'pins',
      {'created_at': DateTime.now().millisecondsSinceEpoch},
      where: 'ref = ?',
      whereArgs: [ref],
    );
    _touch();
  }

  // ----------------------------------------------------------- folder colors

  /// 当前账号保存的文件夹颜色。未知标识（例如来自更高版本的备份）忽略并
  /// 回退到跟随主题，但导入时仍保留原值，避免降级再升级后丢失。
  Future<Map<String, FolderColorPreset>> folderColors(String account) async {
    if (account.isEmpty) return const {};
    final database = await db;
    final rows = await database.query(
      'folder_colors',
      columns: ['folder_id', 'color_id'],
      where: 'account = ?',
      whereArgs: [account],
    );
    final result = <String, FolderColorPreset>{};
    for (final row in rows) {
      final preset = FolderColorPreset.fromId(row['color_id']);
      if (preset != null) result['${row['folder_id']}'] = preset;
    }
    return result;
  }

  /// 设置或重置单个文件夹颜色；[color] 为 null 表示恢复跟随主题。
  Future<void> setFolderColor({
    required String account,
    required String folderId,
    required FolderColorPreset? color,
  }) async {
    if (account.isEmpty) {
      throw ArgumentError.value(account, 'account', '账号不能为空');
    }
    if (folderId.isEmpty) {
      throw ArgumentError.value(folderId, 'folderId', '文件夹 id 不能为空');
    }
    final database = await db;
    final rows = await database.query(
      'folder_colors',
      columns: ['color_id'],
      where: 'account = ? AND folder_id = ?',
      whereArgs: [account, folderId],
      limit: 1,
    );
    final current = rows.isEmpty ? null : '${rows.first['color_id']}';
    final next = color?.id;
    if (current == next) return;
    if (color == null) {
      await database.delete(
        'folder_colors',
        where: 'account = ? AND folder_id = ?',
        whereArgs: [account, folderId],
      );
    } else {
      await database.insert('folder_colors', {
        'account': account,
        'folder_id': folderId,
        'color_id': color.id,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    _touchFolderColors();
  }

  /// 网盘服务确认删除文件夹后清理对应颜色。
  Future<void> removeFolderColors(
    String account,
    Iterable<String> folderIds,
  ) async {
    final ids = folderIds.where((id) => id.isNotEmpty).toList();
    if (account.isEmpty || ids.isEmpty) return;
    final database = await db;
    final placeholders = List.filled(ids.length, '?').join(', ');
    final changed = await database.delete(
      'folder_colors',
      where: 'account = ? AND folder_id IN ($placeholders)',
      whereArgs: [account, ...ids],
    );
    if (changed > 0) _touchFolderColors();
  }

  Future<void> clearFolderColors(String account) async {
    if (account.isEmpty) return;
    final database = await db;
    final changed = await database.delete(
      'folder_colors',
      where: 'account = ?',
      whereArgs: [account],
    );
    if (changed > 0) _touchFolderColors();
  }

  Future<void> clearOtherFolderColors(String account) async {
    final database = await db;
    final changed = await database.delete(
      'folder_colors',
      where: 'account != ?',
      whereArgs: [account],
    );
    if (changed > 0) _touchFolderColors();
  }

  // ------------------------------------------------------------------ recents

  Future<void> addRecent({
    required String account,
    required String kind,
    required String name,
    required String ref,
    String pwd = '',
    String shareUrl = '',
    int limit = 50,
  }) async {
    if (limit <= 0) return;
    final database = await db;
    await database.delete(
      'recents',
      where: 'account = ? AND ref = ?',
      whereArgs: [account, ref],
    );
    await database.insert('recents', {
      'account': account,
      'kind': kind,
      'name': name,
      'ref': ref,
      'pwd': pwd,
      'share_url': shareUrl,
      'opened_at': DateTime.now().millisecondsSinceEpoch,
    });
    await _trimRecents(database, account, limit);
    _touch();
  }

  /// 补写一条最近记录的分享链接；链接为空或没有变化时不写库。
  Future<bool> updateRecentShareUrl({
    required String account,
    required String ref,
    required String shareUrl,
  }) async {
    if (shareUrl.isEmpty) return false;
    final database = await db;
    final changed = await database.update(
      'recents',
      {'share_url': shareUrl},
      where: 'account = ? AND ref = ? AND share_url != ?',
      whereArgs: [account, ref, shareUrl],
    );
    if (changed > 0) _touch();
    return changed > 0;
  }

  /// 批量补写同一账号的最近记录分享链接，只触发一次首页刷新。
  Future<int> updateRecentShareUrls({
    required String account,
    required Map<String, String> shareUrlsByRef,
  }) async {
    final values = {
      for (final entry in shareUrlsByRef.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };
    if (values.isEmpty) return 0;
    final database = await db;
    var changed = 0;
    await database.transaction((txn) async {
      for (final entry in values.entries) {
        changed += await txn.update(
          'recents',
          {'share_url': entry.value},
          where: 'account = ? AND ref = ? AND share_url != ?',
          whereArgs: [account, entry.key, entry.value],
        );
      }
    });
    if (changed > 0) _touch();
    return changed;
  }

  /// 按上限裁剪某个账号的最近使用（0 表示清空该账号的记录）。
  Future<void> trimRecents(String account, int limit) async {
    final database = await db;
    await _trimRecents(database, account, limit);
    _touch();
  }

  Future<void> _trimRecents(
    Database database,
    String account,
    int limit,
  ) async {
    if (limit <= 0) {
      await database.delete(
        'recents',
        where: 'account = ?',
        whereArgs: [account],
      );
      return;
    }
    await database.rawDelete(
      'DELETE FROM recents WHERE id NOT IN '
      '(SELECT id FROM recents WHERE account = ? ORDER BY opened_at DESC LIMIT ?) '
      'AND account = ?',
      [account, limit, account],
    );
  }

  Future<List<RecentItem>> recents(String account, {int limit = 20}) async {
    final database = await db;
    final rows = await database.query(
      'recents',
      where: 'account = ?',
      whereArgs: [account],
      orderBy: 'opened_at DESC',
      limit: limit,
    );
    return rows
        .map(
          (r) => RecentItem(
            id: r['id'] as int,
            account: '${r['account']}',
            kind: '${r['kind']}',
            name: '${r['name']}',
            ref: '${r['ref']}',
            pwd: '${r['pwd']}',
            shareUrl: '${r['share_url'] ?? ''}',
            openedAt: r['opened_at'] as int,
          ),
        )
        .toList();
  }

  Future<void> clearRecents(String account) async {
    final database = await db;
    await database.delete(
      'recents',
      where: 'account = ?',
      whereArgs: [account],
    );
    _touch();
  }

  /// 清掉某个账号的快速访问（「清除数据」的「此账号-快速访问」）。
  ///
  /// account 为空的旧数据（所有账号可见）不算这个账号的，跟随
  /// [clearOtherUsageData] 清理。
  Future<void> clearPins(String account) async {
    final database = await db;
    await database.delete('pins', where: 'account = ?', whereArgs: [account]);
    _touch();
  }

  /// 清掉除 [account] 以外其它账号的快速访问、最近使用与文件夹颜色
  /// （「清除数据」的「其他账号数据」；account 为空的旧数据同样算「其它」）。
  Future<void> clearOtherUsageData(String account) async {
    final database = await db;
    final removedFolderColors = await database.transaction<int>((txn) async {
      await txn.delete('pins', where: 'account != ?', whereArgs: [account]);
      await txn.delete('recents', where: 'account != ?', whereArgs: [account]);
      return txn.delete(
        'folder_colors',
        where: 'account != ?',
        whereArgs: [account],
      );
    });
    _touch();
    if (removedFolderColors > 0) _touchFolderColors();
  }

  /// 移除某个账号在本机留下的使用数据：快速访问与最近使用。
  ///
  /// 供「移除账号」时勾选「清除使用数据」使用；收藏按分享链接记（不分账号）、
  /// 下载记录与磁盘上的文件都不动。
  Future<void> clearUsageData(String account) async {
    final database = await db;
    await database.delete('pins', where: 'account = ?', whereArgs: [account]);
    await database.delete(
      'recents',
      where: 'account = ?',
      whereArgs: [account],
    );
    await database.delete(
      'folder_colors',
      where: 'account = ?',
      whereArgs: [account],
    );
    _touch();
    _touchFolderColors();
  }

  /// 删除某条最近使用记录（首页条目菜单的「删除此条记录」）。
  Future<void> removeRecent({
    required String account,
    required String ref,
  }) async {
    final database = await db;
    await database.delete(
      'recents',
      where: 'account = ? AND ref = ?',
      whereArgs: [account, ref],
    );
    _touch();
  }

  // ------------------------------------------------------------------- backup

  /// 备份：导出会随备份迁移的本地表。
  /// 快速访问（pins）与最近使用（recents）按账号分组，其余表平铺。
  /// 传输列表不参与备份（迁移意义不大）。
  /// 导出本地表；按备份内容裁剪。
  Future<Map<String, Object?>> exportTables({
    bool favorites = true,
    bool pins = true,
    bool recents = true,
    bool? folderColors,
  }) async {
    final database = await db;
    // 旧的单项导出调用没有第四个参数：只要显式关掉过原有任一项，就按旧的
    // 裁剪语义不附带颜色；无参导出仍包含全部本地表。备份服务显式传第四个
    // 开关，因此“文件夹颜色”始终由备份分项单独控制。
    final includeFolderColors = folderColors ?? (favorites && pins && recents);
    return {
      if (favorites) 'favorites': await database.query('favorites'),
      if (pins) 'pins': groupByAccount(await database.query('pins')),
      if (recents) 'recents': groupByAccount(await database.query('recents')),
      if (includeFolderColors)
        'folder_colors': groupByAccount(await database.query('folder_colors')),
    };
  }

  static const _tableColumns = <String, List<String>>{
    'favorites': [
      'id',
      'kind',
      'name',
      'ref',
      'pwd',
      'size',
      'file_time',
      'requires_password',
      'title',
      'sharer',
      'folder_snapshot',
      'folder_has_update',
      'folder_update_at',
      'share_status',
      'last_checked_at',
      'created_at',
    ],
    'pins': ['id', 'account', 'name', 'ref', 'path', 'created_at'],
    'recents': [
      'id',
      'account',
      'kind',
      'name',
      'ref',
      'pwd',
      'share_url',
      'opened_at',
    ],
    'folder_colors': ['account', 'folder_id', 'color_id', 'updated_at'],
  };

  /// 恢复：整表替换备份里的数据，忽略未知列与非 Map 行。
  /// 兼容两种格式：按账号分组的 `{data_version, data}`，以及早期的平铺数组；
  /// 早期把快速访问混在 favorites 里的备份会自动恢复到 pins 表。
  ///
  /// [mergeFavorites] 为真时收藏夹做增量合并（按 ref 去重，保留原收藏），
  /// 不再整表覆盖。
  Future<void> importTables(
    Map<String, dynamic> data, {
    bool mergeFavorites = false,
  }) async {
    final database = await db;
    final touchesFolderColors = data.containsKey('folder_colors');
    await database.transaction((txn) async {
      for (final table in _tableColumns.keys) {
        final raw = data[table];
        if (raw == null) continue;
        var rows = rowsOfAccountData(raw);
        if (table == 'favorites') {
          final legacyPins = rows
              .where((row) => '${row['kind']}' == 'pinFolder')
              .toList();
          rows = rows.where((row) => '${row['kind']}' != 'pinFolder').toList();
          for (final pin in legacyPins) {
            await txn.insert('pins', {
              'account': '${pin['account'] ?? ''}',
              'name': '${pin['name'] ?? ''}',
              'ref': '${pin['ref'] ?? ''}',
              'created_at':
                  pin['created_at'] ?? DateTime.now().millisecondsSinceEpoch,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
        final columns = _tableColumns[table]!;
        // 收藏夹增量合并：按 ref 去重后追加，原收藏保持不动
        if (table == 'favorites' && mergeFavorites) {
          final existing = await txn.query('favorites', columns: ['ref']);
          final refs = existing.map((row) => '${row['ref']}').toSet();
          for (final row in rows) {
            final ref = '${row['ref']}';
            if (ref.isEmpty || !refs.add(ref)) continue;
            final values = <String, Object?>{
              for (final key in columns)
                // id 交给数据库重新分配，避免和原收藏的主键撞车
                if (key != 'id' && row.containsKey(key)) key: row[key],
            };
            if (values.isEmpty) continue;
            await txn.insert(
              'favorites',
              values,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          continue;
        }
        await txn.delete(table);
        for (final row in rows) {
          final values = <String, Object?>{
            for (final key in columns)
              if (row.containsKey(key)) key: row[key],
          };
          if (values.isEmpty) continue;
          await txn.insert(
            table,
            values,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
    _touch();
    if (touchesFolderColors) _touchFolderColors();
  }
}
