import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_startup.dart';
import 'package:lancloud/core/data/account_store.dart';

void main() {
  test('安全存储加载失败时设置凭据不可用提示并继续启动', () async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final error = PlatformException(
      code: 'Libsecret error',
      message: 'Secret Service unavailable',
    );
    final startup = AppStartup(
      environment: environment,
      onChanged: () {},
      secureStorageUpgradeCheck: () async => null,
      loadAccounts: () async {},
      loadSettings: () async {},
      applyRuntimeSettings: () {},
      secureStorageLoadError: () => error,
      bindDriveCache: (_) async {},
      warmUpDynamicColor: () async {},
      prepareDynamicColor: () async {},
      restoreMcpServer: () async {},
    );

    await startup.initialize();

    expect(environment.runtimeState.ready.value, isTrue);
    expect(
      environment.runtimeState.secureStorageNeedsReauthentication.value,
      isTrue,
    );
  });

  test('初始化先完成安全存储与动态色准备，账号刷新不阻塞 ready', () async {
    final order = <String>[];
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final refresh = Completer<void>();
    final dynamicColor = Completer<void>();
    final startup = AppStartup(
      environment: environment,
      onChanged: () => order.add('changed'),
      secureStorageUpgradeCheck: () async {
        order.add('secure-storage');
        return null;
      },
      loadAccounts: () async => order.add('accounts'),
      loadSettings: () async => order.add('settings'),
      applyRuntimeSettings: () => order.add('runtime-settings'),
      bindDriveCache: (uid) async => order.add('bind-cache'),
      restoreMcpServer: () async => order.add('mcp'),
      warmUpDynamicColor: () async => order.add('dynamic-color-warmup'),
      prepareDynamicColor: () {
        order.add('prepare-dynamic-color');
        return dynamicColor.future;
      },
      refreshActiveAccountInfo: () {
        order.add('refresh-account');
        return refresh.future;
      },
    );

    final initializing = startup.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(environment.runtimeState.ready.value, isFalse);
    expect(order.last, 'prepare-dynamic-color');

    dynamicColor.complete();
    await initializing;

    expect(environment.runtimeState.ready.value, isTrue);
    expect(order, [
      'dynamic-color-warmup',
      'secure-storage',
      'accounts',
      'settings',
      'runtime-settings',
      'bind-cache',
      'mcp',
      'prepare-dynamic-color',
      'changed',
      'refresh-account',
    ]);
    expect(refresh.isCompleted, isFalse);

    refresh.complete();
    await refresh.future;
  });

  test('备份恢复先重载存储再同步运行时并刷新账号', () async {
    final order = <String>[];
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.secureStorageNeedsReauthentication.value = true;
    var accountChanges = 0;
    environment.accountState.addListener(() => accountChanges += 1);
    final startup = AppStartup(
      environment: environment,
      onChanged: () => order.add('changed'),
      loadAccounts: () async {
        order.add('accounts');
        environment.accountState.store.accounts = [
          Account(uid: '1', cookie: 'cookie'),
        ];
        environment.accountState.store.activeUid = '1';
      },
      loadSettings: () async => order.add('settings'),
      applyRuntimeSettings: () => order.add('runtime-settings'),
      bindDriveCache: (uid) async => order.add('bind-cache'),
      refreshActiveAccountInfo: () async => order.add('refresh-account'),
      normalizeDynamicColorAfterRestore: () async =>
          order.add('normalize-dynamic-color'),
    );

    await startup.reloadFromStorage();

    expect(
      environment.runtimeState.secureStorageNeedsReauthentication.value,
      isFalse,
    );
    expect(accountChanges, 1);
    expect(order, [
      'accounts',
      'settings',
      'normalize-dynamic-color',
      'runtime-settings',
      'bind-cache',
      'changed',
      'refresh-account',
    ]);
  });
}
