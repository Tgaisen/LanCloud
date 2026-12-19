import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/folder_colors.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('lancloud-colors');
    AppDb.debugDatabaseDirectory = directory.path;

    // 预置 v15 库：升级后应直接获得可用的 folder_colors 表。
    final database = await databaseFactory.openDatabase(
      p.join(directory.path, 'lancloud.db'),
      options: OpenDatabaseOptions(
        version: 15,
        onCreate: (db, version) async {
          await db.execute('CREATE TABLE marker(id INTEGER PRIMARY KEY)');
          // 恢复“没有文件夹颜色表的旧备份”时会遍历其它已知表；空表足以
          // 验证缺失的颜色分项不会触发清空。
          await db.execute('CREATE TABLE favorites(id INTEGER PRIMARY KEY)');
        },
      ),
    );
    await database.close();
  });

  tearDownAll(() async {
    await AppDb.instance.closeAndDelete();
    await directory.delete(recursive: true);
  });

  test('v15 → v16：文件夹颜色按账号保存，重置和账号清理互不牵连', () async {
    final db = AppDb.instance;
    var revisions = 0;
    void onRevision() => revisions += 1;
    db.folderColorRevision.addListener(onRevision);
    addTearDown(() => db.folderColorRevision.removeListener(onRevision));

    await db.setFolderColor(
      account: 'account-a',
      folderId: 'same-folder',
      color: FolderColorPreset.red,
    );
    await db.setFolderColor(
      account: 'account-a',
      folderId: 'folder-two',
      color: FolderColorPreset.amber,
    );
    await db.setFolderColor(
      account: 'account-b',
      folderId: 'same-folder',
      color: FolderColorPreset.blue,
    );

    expect(await db.folderColors('account-a'), {
      'same-folder': FolderColorPreset.red,
      'folder-two': FolderColorPreset.amber,
    });
    expect(await db.folderColors('account-b'), {
      'same-folder': FolderColorPreset.blue,
    });
    expect(await db.folderColors('missing-account'), isEmpty);
    expect(revisions, 3);

    // 重复写同一个值不应触发无关页面刷新。
    await db.setFolderColor(
      account: 'account-a',
      folderId: 'same-folder',
      color: FolderColorPreset.red,
    );
    expect(revisions, 3);

    await db.setFolderColor(
      account: 'account-a',
      folderId: 'same-folder',
      color: null,
    );
    expect(await db.folderColors('account-a'), {
      'folder-two': FolderColorPreset.amber,
    });
    expect(
      (await db.folderColors('account-b'))['same-folder'],
      FolderColorPreset.blue,
    );

    await db.removeFolderColors('account-a', ['folder-two']);
    expect(await db.folderColors('account-a'), isEmpty);

    await db.setFolderColor(
      account: 'account-a',
      folderId: 'again',
      color: FolderColorPreset.green,
    );
    await db.clearOtherFolderColors('account-b');
    expect(await db.folderColors('account-a'), isEmpty);
    expect(
      (await db.folderColors('account-b'))['same-folder'],
      FolderColorPreset.blue,
    );

    await db.setFolderColor(
      account: 'account-b',
      folderId: 'to-clear',
      color: FolderColorPreset.pink,
    );
    await db.clearFolderColors('account-b');
    expect(await db.folderColors('account-b'), isEmpty);
  });

  test('备份导出按账号分组，恢复只替换包含颜色表的备份', () async {
    final db = AppDb.instance;
    await db.setFolderColor(
      account: 'backup-a',
      folderId: 'folder-1',
      color: FolderColorPreset.emerald,
    );

    final exported = await db.exportTables(
      favorites: false,
      pins: false,
      recents: false,
      folderColors: true,
    );
    expect(exported.keys, ['folder_colors']);
    final grouped = exported['folder_colors']! as Map<String, Object?>;
    expect(grouped['data_version'], '1');
    final groups = grouped['data']! as List<Object?>;
    final group = groups.single as Map<String, Object?>;
    expect(group['account'], 'backup-a');
    final rows = group['data']! as List<Object?>;
    final row = rows.single as Map<String, Object?>;
    expect(row['folder_id'], 'folder-1');
    expect(row['color_id'], 'emerald');

    await db.setFolderColor(
      account: 'backup-a',
      folderId: 'folder-1',
      color: FolderColorPreset.blue,
    );

    // 没有该表的旧备份不能清掉当前颜色。
    await db.importTables({'favorites': <Object?>[]});
    expect(
      (await db.folderColors('backup-a'))['folder-1'],
      FolderColorPreset.blue,
    );

    await db.importTables({'folder_colors': grouped});
    expect(
      (await db.folderColors('backup-a'))['folder-1'],
      FolderColorPreset.emerald,
    );

    // 更高版本写入的未知标识保留在库中，但当前界面回退到跟随主题。
    await db.importTables({
      'folder_colors': {
        'data_version': '1',
        'data': [
          {
            'account': 'future-account',
            'data': [
              {
                'folder_id': 'future-folder',
                'color_id': 'future_color',
                'updated_at': 1,
              },
            ],
          },
        ],
      },
    });
    expect(await db.folderColors('future-account'), isEmpty);
    final database = await db.db;
    final raw = await database.query(
      'folder_colors',
      where: 'account = ?',
      whereArgs: ['future-account'],
    );
    expect(raw.single['color_id'], 'future_color');
  });
}
