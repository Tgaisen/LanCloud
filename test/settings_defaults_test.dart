import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/app_info.dart';
import 'package:lancloud/core/update/release_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('首次启动：识别剪贴板链接默认关闭（避免系统弹剪贴板读取提醒）', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    expect(store.clipboardLinkPrompt, isFalse);
    expect(store.sortMode, 'default');
    expect(store.sortAscending, isTrue);
    expect(store.favoritesSortMode, 'time');
    expect(store.favoritesSortAscending, isFalse);
    expect(store.folderPickerSortMode, 'time');
    expect(store.folderPickerSortAscending, isTrue);
    expect(store.searchMatchCase, isFalse);
    expect(store.searchWholeWord, isFalse);
    expect(store.searchRegex, isFalse);
  });

  test('网盘默认使用列表视图，手动切换为网格后可持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    expect(store.gridView, isFalse);

    await store.setGridView(true);
    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.gridView, isTrue);
  });

  test('收藏页与选择文件夹排序可独立持久化并进入设置备份', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    await store.setFavoritesSortMode('name');
    await store.setFavoritesSortAscending(true);
    await store.setFolderPickerSortMode('name');
    await store.setFolderPickerSortAscending(false);

    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.sortMode, 'default');
    expect(reloaded.sortAscending, isTrue);
    expect(reloaded.favoritesSortMode, 'name');
    expect(reloaded.favoritesSortAscending, isTrue);
    expect(reloaded.folderPickerSortMode, 'name');
    expect(reloaded.folderPickerSortAscending, isFalse);

    final backup = reloaded.toJson();
    expect(backup['favorites_sort_mode'], 'name');
    expect(backup['favorites_sort_ascending'], isTrue);
    expect(backup['folder_picker_sort_mode'], 'name');
    expect(backup['folder_picker_sort_ascending'], isFalse);

    final restored = SettingsStore();
    await restored.applyJson(backup);
    expect(restored.favoritesSortMode, 'name');
    expect(restored.favoritesSortAscending, isTrue);
    expect(restored.folderPickerSortMode, 'name');
    expect(restored.folderPickerSortAscending, isFalse);
  });

  test('用户手动打开后，重启仍然保持开启', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'clipboard_link_prompt': true,
    });
    final store = SettingsStore();
    await store.load();
    expect(store.clipboardLinkPrompt, isTrue);
  });

  test('名称搜索增强选项可持久化并进入设置备份', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    await store.setSearchMatchCase(true);
    await store.setSearchWholeWord(true);
    await store.setSearchRegex(true);

    final backup = store.toJson();
    expect(backup['search_match_case'], isTrue);
    expect(backup['search_whole_word'], isTrue);
    expect(backup['search_regex'], isTrue);

    final restored = SettingsStore();
    await restored.applyJson(backup);
    expect(restored.searchMatchCase, isTrue);
    expect(restored.searchWholeWord, isTrue);
    expect(restored.searchRegex, isTrue);
  });

  test('SAF 下载目录（tree URI + 展示名）可持久化与清除', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.setDownloadDirTree(
      'content://tree/primary%3ABaiduNetdisk',
      '/storage/emulated/0/BaiduNetdisk',
    );

    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.downloadDirTree, 'content://tree/primary%3ABaiduNetdisk');
    expect(reloaded.downloadDirLabel, '/storage/emulated/0/BaiduNetdisk');

    await reloaded.setDownloadDirTree(null, null);
    final cleared = SettingsStore();
    await cleared.load();
    expect(cleared.downloadDirTree, isNull);
    expect(cleared.downloadDirLabel, isNull);
  });

  test('更新通道默认跟随安装版本类型，自动检查默认开启', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    expect(
      store.updateChannel,
      isPrereleaseVersion(appVersion) ? 'beta' : 'stable',
    );
    expect(store.updateAutoCheck, isTrue);
  });

  test('更新通道与自动检查开关可持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    await store.setUpdateChannel('stable');
    await store.setUpdateAutoCheck(false);

    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.updateChannel, 'stable');
    expect(reloaded.updateAutoCheck, isFalse);
  });

  test('上传筛选默认开启且开关可持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    expect(store.skipOversizeUploads, isTrue);
    expect(store.skipUnsupportedUploads, isTrue);

    await store.setSkipOversizeUploads(false);
    await store.setSkipUnsupportedUploads(false);
    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.skipOversizeUploads, isFalse);
    expect(reloaded.skipUnsupportedUploads, isFalse);
  });

  test('自动开始上传默认开启且关闭后可持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();
    expect(store.autoStartUploads, isTrue);

    await store.setAutoStartUploads(false);
    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.autoStartUploads, isFalse);
  });
}
