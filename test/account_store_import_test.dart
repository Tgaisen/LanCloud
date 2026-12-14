import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/data/secure_storage.dart';

/// 内存版安全存储，避免测试环境去调插件。
class _MemoryStorage extends FlutterSecureStorage {
  const _MemoryStorage(this.data);

  final Map<String, String> data;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }
}

class _FailingStorage extends FlutterSecureStorage {
  const _FailingStorage(this.error);

  final Object error;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw error;
}

Future<AccountStore> storeWith(List<Account> accounts, {String? active}) async {
  final store = AccountStore(
    _MemoryStorage({
      'lancloud_accounts':
          '[${accounts.map((a) => '{"uid":"${a.uid}","cookie":"${a.cookie}","nickname":"${a.nickname}","username":"${a.username}"}').join(',')}]',
      'lancloud_active_uid': ?active,
    }),
  );
  await store.load();
  return store;
}

void main() {
  test('安全存储被锁时保留错误状态，不伪装成空账号', () async {
    final error = PlatformException(
      code: 'KeyringLocked',
      message: 'keyring locked',
    );
    final store = AccountStore(_FailingStorage(error));

    await store.load();

    expect(store.accounts, isEmpty);
    expect(store.activeUid, isNull);
    expect(store.secureStorageUnavailable, isTrue);
    expect(store.secureStorageLoadError, same(error));
  });

  test('安全存储保留 v9 → v10 迁移路径', () {
    expect(
      lanCloudSecureStorage.wOptions.toMap()['useBackwardCompatibility'],
      'true',
    );
    expect(lanCloudSecureStorage.aOptions.toMap()['migrateWithBackup'], 'true');
  });

  test('旧账号 JSON：历史 nickname 迁入账号名，昵称等待重新抓取', () async {
    final store = AccountStore(
      _MemoryStorage({
        'lancloud_accounts': '[{"uid":"100002","cookie":"c1","nickname":"legacy-user","level":"普"}]',
      }),
    );
    await store.load();

    final account = store.byUid('100002')!;
    expect(account.username, 'legacy-user');
    expect(account.nickname, isEmpty);
    expect(account.level, '普');
  });

  test('恢复账号：本机已有 Cookie 不被旧备份覆盖', () async {
    final store = await storeWith([
      Account(
        uid: '100002',
        cookie: '新会话',
        nickname: '昵称',
        username: 'sample-user',
      ),
    ], active: '100002');

    await store.importAccounts([
      {'uid': '100002', 'nickname': 'sample-user', 'cookie': '旧备份的会话'},
    ]);

    expect(store.byUid('100002')!.cookie, '新会话');
    expect(store.byUid('100002')!.nickname, '昵称');
    expect(store.byUid('100002')!.username, 'sample-user');
  });

  test('恢复账号：本机没有 Cookie 时补上，本地没有的账号才会新增', () async {
    final store = await storeWith([Account(uid: '100002', cookie: '')]);

    await store.importAccounts([
      {'uid': '100002', 'nickname': '账号一', 'cookie': 'c1'},
      {'uid': '100001', 'nickname': '账号二', 'cookie': 'c2'},
      {'uid': '999999', 'nickname': '没有凭据'},
    ]);

    expect(store.byUid('100002')!.cookie, 'c1');
    expect(store.byUid('100001')!.cookie, 'c2');
    expect(store.byUid('100002')!.username, '账号一');
    expect(store.byUid('100002')!.nickname, isEmpty);
    expect(store.byUid('100001')!.username, '账号二');
    // 备份里没带 Cookie 的账号恢复不进来（没有凭据没法登录）
    expect(store.byUid('999999'), isNull);
  });

  test('恢复账号：activeUid 只在本机存在该账号时才切换', () async {
    final store = await storeWith([
      Account(uid: '100002', cookie: 'c1'),
      Account(uid: '100001', cookie: 'c2'),
    ], active: '100002');

    await store.importAccounts([
      {'uid': '100001', 'nickname': ''},
    ], activeSnapshot: '100001');
    expect(store.activeUid, '100001');

    // 备份里的 activeUid 本机没有 → 保持当前账号
    await store.importAccounts([
      {'uid': '100001', 'nickname': ''},
    ], activeSnapshot: '999999');
    expect(store.activeUid, '100001');
  });

  test('用户等级：落盘、备份往返，空值不覆盖已有等级', () async {
    final store = await storeWith([
      Account(
        uid: '100002',
        cookie: 'c1',
        nickname: '旧昵称',
        username: 'old-user',
      ),
    ], active: '100002');

    // 一次资料更新同时落盘昵称、账号名与等级
    expect(
      await store.updateProfile(
        '100002',
        nickname: '新昵称',
        username: 'new-user',
        level: '白',
      ),
      isTrue,
    );
    expect(store.byUid('100002')!.nickname, '新昵称');
    expect(store.byUid('100002')!.username, 'new-user');
    expect(store.byUid('100002')!.level, '白');
    // 没取到（空串）不覆盖
    await store.setLevel('100002', '');
    expect(store.byUid('100002')!.level, '白');

    // 备份导出带昵称 / 账号名 / 等级，恢复时合并进本机账号
    expect(store.exportAccounts().first['nickname'], '新昵称');
    expect(store.exportAccounts().first['username'], 'new-user');
    expect(store.exportAccounts().first['level'], '白');
    await store.importAccounts([
      {
        'uid': '100002',
        'nickname': '示例',
        'username': 'sample-user',
        'level': '普',
      },
      {'uid': '999999', 'cookie': 'c9', 'level': '白'},
    ]);
    expect(store.byUid('100002')!.nickname, '示例');
    expect(store.byUid('100002')!.username, 'sample-user');
    expect(store.byUid('100002')!.level, '普');
    expect(store.byUid('999999')!.level, '白');
  });
}
