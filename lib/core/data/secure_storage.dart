import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全应用共用的安全存储配置。
///
/// - Windows v10 默认不再读取 v9 的 Credential Manager 数据，必须开启
///   `useBackwardCompatibility`；首次读取时旧值会写入新的加密文件并清理旧项。
/// - Android 从 v9 首次启动 v10 时会迁移加密算法，开启备份可在迁移中断时
///   避免不可恢复的数据丢失。
final lanCloudSecureStorage = LanCloudSecureStorage(
  androidOptions: const AndroidOptions(migrateWithBackup: true),
  windowsOptions: const WindowsOptions(useBackwardCompatibility: true),
);

typedef LinuxSecretServiceProbe = Future<bool> Function();

/// Linux 缺少 Secret Service 时，flutter_secure_storage_linux 可能直接在
/// 原生层终止进程；所有调用必须先探测 D-Bus owner，缺失时受控失败。
class LanCloudSecureStorage extends FlutterSecureStorage {
  LanCloudSecureStorage({
    AndroidOptions androidOptions = AndroidOptions.defaultOptions,
    WindowsOptions windowsOptions = WindowsOptions.defaultOptions,
    TargetPlatform? platform,
    LinuxSecretServiceProbe? linuxSecretServiceProbe,
  }) : _platform = platform ?? defaultTargetPlatform,
       _linuxSecretServiceProbe =
           linuxSecretServiceProbe ?? _probeLinuxSecretService,
       super(aOptions: androidOptions, wOptions: windowsOptions);

  final TargetPlatform _platform;
  final LinuxSecretServiceProbe _linuxSecretServiceProbe;

  static bool _linuxSecretServiceVerified = false;

  Future<void> _ensureLinuxSecretService() async {
    if (_platform != TargetPlatform.linux || _linuxSecretServiceVerified) {
      return;
    }
    final available = await _linuxSecretServiceProbe();
    if (!available) {
      throw PlatformException(
        code: 'SecretServiceUnavailable',
        message: 'org.freedesktop.secrets is not available',
      );
    }
    _linuxSecretServiceVerified = true;
  }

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
    await _ensureLinuxSecretService();
    return super.write(
      key: key,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _ensureLinuxSecretService();
    return super.read(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _ensureLinuxSecretService();
    return super.containsKey(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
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
    await _ensureLinuxSecretService();
    return super.delete(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _ensureLinuxSecretService();
    return super.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _ensureLinuxSecretService();
    return super.deleteAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<SecureStorageUpgradeStatus> checkUpgradeStatus({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _ensureLinuxSecretService();
    return super.checkUpgradeStatus(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  static Future<bool> _probeLinuxSecretService() async {
    try {
      final result = await Process.run('gdbus', const [
        'call',
        '--session',
        '--dest',
        'org.freedesktop.DBus',
        '--object-path',
        '/org/freedesktop/DBus',
        '--method',
        'org.freedesktop.DBus.NameHasOwner',
        'org.freedesktop.secrets',
      ]).timeout(const Duration(seconds: 2));
      return result.exitCode == 0 &&
          '${result.stdout}'.trim().contains('(true,)');
    } catch (_) {
      return false;
    }
  }
}

/// v11 首次升级检查只执行一次。
///
/// v9 的旧密文可能作为不可读残留继续存在；v11 的查询会一直报告
/// `legacyDataUnreadable`，即使新版本写入的账号数据已经正常工作。记录检查
/// 完成后不再重复提示，避免每次启动都误报“需要重新登录”。
const secureStorageUpgradeCheckKey = 'secure_storage_v11_upgrade_checked';

Future<SecureStorageUpgradeStatus?> checkSecureStorageUpgradeOnce({
  Future<SecureStorageUpgradeStatus> Function()? check,
  Future<SharedPreferences> Function()? preferencesLoader,
}) async {
  final prefs = await (preferencesLoader ?? SharedPreferences.getInstance)();
  if (prefs.getBool(secureStorageUpgradeCheckKey) ?? false) return null;

  final status =
      await (check ?? () => lanCloudSecureStorage.checkUpgradeStatus())();
  await prefs.setBool(secureStorageUpgradeCheckKey, true);
  return status;
}
