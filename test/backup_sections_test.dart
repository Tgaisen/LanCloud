import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_startup.dart';
import 'package:lancloud/core/backup/backup_crypto.dart';
import 'package:lancloud/core/backup/backup_dependencies.dart';
import 'package:lancloud/core/backup/backup_sections.dart';
import 'package:lancloud/core/backup/backup_service.dart';
import 'package:lancloud/core/backup/webdav_client.dart';
import 'package:lancloud/core/backup/webdav_store.dart';
import 'package:lancloud/core/folder_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _reloadFromStorage(AppEnvironment environment) =>
    AppStartup(environment: environment, onChanged: () {}).reloadFromStorage();

BackupDependencies backupDependenciesFor(AppEnvironment environment) =>
    BackupStoreDependencies(
      accounts: environment.accountState.store,
      settings: environment.settingsState.store,
      db: environment.db,
      reloadCallback: () => _reloadFromStorage(environment),
    );

AppEnvironment _environment() {
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  return environment;
}

/// 测试环境没有安全存储插件，密码改放内存。
class _MemoryWebdavStore extends WebdavStore {
  Map<String, String>? _secureAccount;
  String _legacyPassword = '';

  @override
  Future<Map<String, String>?> readSecureAccount() async =>
      _secureAccount == null ? null : Map.of(_secureAccount!);

  @override
  Future<void> writeSecureAccount(Map<String, String> value) async {
    _secureAccount = Map.of(value);
  }

  @override
  Future<void> deleteSecureAccount() async => _secureAccount = null;

  @override
  Future<String> readLegacyPassword() async => _legacyPassword;

  @override
  Future<void> deleteLegacyPassword() async => _legacyPassword = '';
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('备份分项标识可以往返解析，敏感项标记正确', () {
    expect(BackupSection.fromIds(['settings', 'cookies', 'unknown']), {
      BackupSection.settings,
      BackupSection.cookies,
    });
    expect(BackupSection.cookies.sensitive, isTrue);
    expect(BackupSection.webdavAccount.sensitive, isTrue);
    expect(BackupSection.settings.sensitive, isFalse);
    expect(BackupSection.favorites.sensitive, isFalse);
    expect(BackupSection.quick.sensitive, isFalse);
  });

  test('containsFavorites：只看备份里的收藏夹表', () {
    expect(
      BackupService.containsFavorites(
        '{"app":"lancloud","tables":{"favorites":[{"ref":"a"}]}}',
      ),
      isTrue,
    );
    expect(
      BackupService.containsFavorites('{"app":"lancloud","tables":{}}'),
      isFalse,
    );
    expect(
      BackupService.containsFavorites(
        '{"app":"lancloud","tables":{"favorites":[]}}',
      ),
      isFalse,
    );
    expect(BackupService.containsFavorites('不是 JSON'), isFalse);
  });

  test('备份预检：返回内容摘要、创建时间与首选 Cookie 账号', () {
    const content =
        '{"app":"lancloud","format":2,"createdAt":1700000000000,'
        '"sections":["settings","cookies"],"activeUid":"b",'
        '"accounts":['
        '{"uid":"a","nickname":"账号 A","username":"a-user","cookie":"ylogin=a; phpdisk_info=x"},'
        '{"uid":"b","nickname":"","username":"b-user","cookie":"ylogin=b; phpdisk_info=y"}'
        '],"tables":{}}';

    final preview = BackupService.inspect(content);
    expect(preview.format, 2);
    expect(preview.sections, {BackupSection.settings, BackupSection.cookies});
    expect(preview.accounts, hasLength(2));
    expect(preview.hasCookies, isTrue);
    expect(preview.suggestedAccount?.uid, 'b');
    expect(preview.accounts.first.displayName, '账号 A');
    expect(preview.suggestedAccount?.displayName, 'b-user');
    expect(preview.createdAt?.millisecondsSinceEpoch, 1700000000000);
  });

  test('敏感分项没有口令时拒绝导出明文', () async {
    final service = BackupService(
      backupDependenciesFor(_environment()),
      webdav: _MemoryWebdavStore(),
    );
    await expectLater(
      service.encode(sections: {BackupSection.cookies}),
      throwsA(
        isA<BackupException>().having(
          (error) => error.message,
          'message',
          contains('必须设置备份密码'),
        ),
      ),
    );
  });

  test('口令加密覆盖完整 JSON，错误口令无法解出备份', () async {
    final store = _MemoryWebdavStore()
      ..url = 'https://dav.example.com/blue/'
      ..username = 'user'
      ..password = 'webdav-secret'
      ..backupPassphrase = 'backup-secret';
    final service = BackupService(
      backupDependenciesFor(_environment()),
      webdav: store,
    );
    final encrypted = await service.encode(
      sections: {BackupSection.settings, BackupSection.webdavAccount},
      passphrase: 'backup-secret',
    );

    expect(BackupService.isEncrypted(encrypted), isTrue);
    expect(encrypted, isNot(contains('webdav-secret')));
    expect(encrypted, isNot(contains('dav.example.com')));
    await expectLater(
      BackupService.decryptIfNeeded(encrypted, passphrase: 'wrong-secret'),
      throwsA(isA<BackupException>()),
    );
  });

  test('加密备份可以通过 restoreFromString 验证口令并恢复', () async {
    SharedPreferences.setMockInitialValues({});
    final environment = _environment();
    await environment.settingsState.store.load();
    final service = BackupService(
      backupDependenciesFor(environment),
      webdav: _MemoryWebdavStore(),
    );
    final plaintext = jsonEncode({
      'app': 'lancloud',
      'format': 3,
      'sections': ['settings'],
      'settings': {
        ...environment.settingsState.store.toJson(),
        'theme_mode': 'dark',
      },
      'tables': <String, Object?>{},
    });
    final encryption = await BackupCrypto.encrypt(
      plaintext,
      passphrase: 'backup-secret',
      iterations: 1000,
    );
    final content = jsonEncode({
      'app': 'lancloud',
      'format': 3,
      'encryption': encryption,
    });

    await expectLater(
      service.restoreFromString(content, passphrase: 'wrong-secret'),
      throwsA(isA<BackupException>()),
    );
    await service.restoreFromString(content, passphrase: 'backup-secret');
    expect(environment.settingsState.store.themeMode, 'dark');
  });

  test('WebDAV 上传：没选备份内容时提示先选', () async {
    SharedPreferences.setMockInitialValues({});
    final webdav = _MemoryWebdavStore();
    await webdav.saveServer(
      url: 'https://dav.example.com/blue/',
      username: 'u',
      password: 'p',
      path: '/',
    );
    final service = BackupService(
      backupDependenciesFor(_environment()),
      webdav: webdav,
    );
    await expectLater(
      service.uploadNow(),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('备份选项'),
        ),
      ),
    );
  });

  test('WebDAV 备份内容会持久化', () async {
    SharedPreferences.setMockInitialValues({});
    final store = _MemoryWebdavStore();
    await store.load();
    expect(store.backupSections, isEmpty);

    await store.setBackupSections({
      BackupSection.favorites,
      BackupSection.cookies,
    });
    final reloaded = _MemoryWebdavStore();
    await reloaded.load();
    expect(reloaded.backupSections, {
      BackupSection.favorites,
      BackupSection.cookies,
    });

    await reloaded.addBackupSection(BackupSection.webdavAccount);
    expect(reloaded.backupSections, contains(BackupSection.webdavAccount));
  });

  test('备份 WebDAV 账号时一并带上「备份内容」勾选项与「自动备份」开关', () async {
    SharedPreferences.setMockInitialValues({});
    final store = _MemoryWebdavStore()
      ..url = 'https://dav.example.com/blue/'
      ..username = 'u'
      ..password = 'p'
      ..backupPassphrase = 'backup-secret'
      ..path = '/LanCloud'
      ..autoBackup = true
      ..backupSections = {BackupSection.favorites, BackupSection.webdavAccount};
    final service = BackupService(
      backupDependenciesFor(_environment()),
      webdav: store,
    );

    final encrypted = await service.encode(
      sections: {BackupSection.webdavAccount},
      passphrase: 'backup-secret',
    );
    expect(BackupService.isEncrypted(encrypted), isTrue);
    final payload = jsonDecode(
      await BackupService.decryptIfNeeded(
        encrypted,
        passphrase: 'backup-secret',
      ),
    ) as Map;
    final webdav = payload['webdav'] as Map;
    expect(webdav['path'], '/LanCloud');
    expect(webdav['autoBackup'], isTrue);
    expect(
      webdav['backupSections'],
      containsAll(['favorites', 'webdavAccount']),
    );
  });

  test('恢复 WebDAV 账号时一并恢复「备份内容」与「自动备份」开关', () async {
    SharedPreferences.setMockInitialValues({});
    final environment = _environment();
    await environment.settingsState.store.load();
    final store = _MemoryWebdavStore();
    await store.load();
    final service = BackupService(
      backupDependenciesFor(environment),
      webdav: store,
    );

    const content =
        '{"app":"lancloud","format":2,"sections":["webdavAccount"],'
        '"tables":{},'
        '"webdav":{"url":"https://dav.example.com/blue/","username":"u",'
        '"password":"p","backupPassphrase":"backup-secret",'
        '"path":"/LanCloud","autoBackup":true,'
        '"backupSections":["favorites","cookies"]}}';
    await service.restoreFromString(content);

    expect(store.url, 'https://dav.example.com/blue/');
    expect(store.path, '/LanCloud');
    expect(store.backupPassphrase, 'backup-secret');
    expect(store.autoBackup, isTrue);
    expect(
      store.backupSections,
      containsAll([
        BackupSection.favorites,
        BackupSection.cookies,
        BackupSection.webdavAccount,
      ]),
    );
  });

  test('不勾 Cookie 不写 activeUid / accounts，勾 Cookie 才带上账号条目', () async {
    SharedPreferences.setMockInitialValues({});
    final service = BackupService(
      backupDependenciesFor(_environment()),
      webdav: _MemoryWebdavStore(),
    );

    final plain = jsonDecode(
      await service.encode(sections: {BackupSection.settings}),
    ) as Map;
    expect(plain.containsKey('accounts'), isFalse);
    expect(plain.containsKey('activeUid'), isFalse);

    // 不勾 Cookie 时，即使备份了快速访问 / 最近使用也不写账号条目
    final withoutCookies = jsonDecode(
      await service.encode(
        sections: {BackupSection.quick, BackupSection.recents},
      ),
    ) as Map;
    expect(withoutCookies.containsKey('accounts'), isFalse);
    expect(withoutCookies.containsKey('activeUid'), isFalse);

    // Cookie 存在账号条目里：勾 Cookie 时才写账号条目（activeUid + accounts）
    final encrypted = await service.encode(
      sections: {BackupSection.cookies},
      passphrase: 'backup-secret',
    );
    expect(BackupService.isEncrypted(encrypted), isTrue);
    final cookies = jsonDecode(
      await BackupService.decryptIfNeeded(
        encrypted,
        passphrase: 'backup-secret',
      ),
    ) as Map;
    expect(cookies['accounts'], isA<List<dynamic>>());
    expect(cookies['includeCookies'], isTrue);
    expect(cookies.containsKey('activeUid'), isTrue);
  });

  test('恢复：设置项与收藏夹真的写回本机（回归：嵌套忙碌保护曾把恢复吞掉）', () async {
    SharedPreferences.setMockInitialValues({});
    final environment = _environment();
    await environment.settingsState.store.load();
    final service = BackupService(
      backupDependenciesFor(environment),
      webdav: _MemoryWebdavStore(),
    );

    // 用当前配置做底，改一个开关当作"备份里的旧设置"
    final settings = Map<String, Object?>.from(
      environment.settingsState.store.toJson(),
    );
    final restoredTransitions =
        !environment.settingsState.store.transitionAnimations;
    settings['transition_animations'] = restoredTransitions;
    final content = jsonEncode({
      'app': 'lancloud',
      'format': 2,
      'sections': ['settings', 'favorites'],
      'settings': settings,
      'tables': {
        'favorites': [
          {
            'kind': 'shareFile',
            'name': '恢复进来的收藏',
            'ref': 'restored-ref',
            'created_at': 1,
          },
        ],
      },
    });

    await service.restoreFromString(content);

    expect(
      environment.settingsState.store.transitionAnimations,
      restoredTransitions,
    );
    final favorites = await environment.db.favorites();
    expect(favorites.map((f) => f.ref), contains('restored-ref'));
  });

  test('仅恢复数据时不会导入 Cookie 或 WebDAV 密码', () async {
    SharedPreferences.setMockInitialValues({});
    final environment = _environment();
    await environment.settingsState.store.load();
    final store = _MemoryWebdavStore();
    await store.load();
    final service = BackupService(
      backupDependenciesFor(environment),
      webdav: store,
    );
    const content =
        '{"app":"lancloud","format":3,"sections":["cookies","webdavAccount"],'
        '"activeUid":"1","accounts":[{"uid":"1","cookie":"secret-cookie"}],'
        '"tables":{},'
        '"webdav":{"url":"https://dav.example.com/blue/","username":"u",'
        '"password":"webdav-secret","backupPassphrase":"backup-secret",'
        '"path":"/LanCloud"}}';

    await service.restoreFromString(content, restoreAccounts: false);

    expect(environment.accountState.store.accounts, isEmpty);
    expect(store.url, isEmpty);
    expect(store.password, isEmpty);
    expect(store.backupPassphrase, isEmpty);
  });

  test('文件夹颜色独立备份，并在勾选该分项时恢复', () async {
    SharedPreferences.setMockInitialValues({});
    final environment = _environment();
    final service = BackupService(
      backupDependenciesFor(environment),
      webdav: _MemoryWebdavStore(),
    );
    await environment.db.setFolderColor(
      account: 'backup-account',
      folderId: 'folder-1',
      color: FolderColorPreset.red,
    );

    final withoutColors = jsonDecode(
      await service.encode(sections: {BackupSection.quick}),
    ) as Map;
    expect(
      (withoutColors['tables'] as Map).containsKey('folder_colors'),
      isFalse,
    );

    final content = await service.encode(
      sections: {BackupSection.folderColors},
    );
    final encoded = jsonDecode(content) as Map;
    expect(encoded['sections'], contains('folderColors'));
    expect((encoded['tables'] as Map).containsKey('folder_colors'), isTrue);

    await environment.db.setFolderColor(
      account: 'backup-account',
      folderId: 'folder-1',
      color: FolderColorPreset.blue,
    );
    await service.restoreFromString(content);
    expect(
      (await environment.db.folderColors('backup-account'))['folder-1'],
      FolderColorPreset.red,
    );

    // 旧版备份没有该分项：备份里的其它表可以恢复，本机颜色保持不变。
    await service.restoreFromString(
      '{"app":"lancloud","format":3,"sections":["favorites"],'
      '"tables":{"favorites":[]}}',
    );
    expect(
      (await environment.db.folderColors('backup-account'))['folder-1'],
      FolderColorPreset.red,
    );
  });
}
