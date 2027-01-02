import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api/lanzou_client.dart';
import 'app_environment.dart';
import 'app_log.dart';
import 'data/secure_storage.dart';
import 'system_motion.dart';
import 'transfer_connection_settings_state.dart';

/// 应用启动与恢复后的状态同步流程。
///
/// 本类只编排环境中的既有实例，不创建状态，也不接管平台服务初始化。
final class AppStartup {
  AppStartup({
    required this.environment,
    required this.onChanged,
    Future<SecureStorageUpgradeStatus?> Function()? secureStorageUpgradeCheck,
    Future<void> Function()? loadAccounts,
    Future<void> Function()? loadSettings,
    this.applyRuntimeSettings,
    Future<void> Function(String? uid)? bindDriveCache,
    Object? Function()? secureStorageLoadError,
    this.refreshActiveAccountInfo,
    this.warmUpDynamicColor,
    this.prepareDynamicColor,
    this.normalizeDynamicColorAfterRestore,
    Future<void> Function()? restoreMcpServer,
  }) : _secureStorageUpgradeCheck =
           secureStorageUpgradeCheck ?? checkSecureStorageUpgradeOnce,
       _loadAccounts = loadAccounts ?? environment.accountState.store.load,
       _loadSettings = loadSettings ?? environment.settingsState.store.load,
       _secureStorageLoadError =
           secureStorageLoadError ??
           (() => environment.accountState.store.secureStorageLoadError),
       _bindDriveCache = bindDriveCache ?? environment.drive.cache.bindAccount,
       _restoreMcpServer = restoreMcpServer ?? environment.mcpServer.restore;

  final AppEnvironment environment;
  final void Function() onChanged;
  final void Function()? applyRuntimeSettings;
  final Future<void> Function()? refreshActiveAccountInfo;
  final Future<void> Function()? warmUpDynamicColor;
  final Future<void> Function()? prepareDynamicColor;
  final Future<void> Function()? normalizeDynamicColorAfterRestore;
  final Future<SecureStorageUpgradeStatus?> Function()
  _secureStorageUpgradeCheck;
  final Future<void> Function() _loadAccounts;
  final Future<void> Function() _loadSettings;
  final Object? Function() _secureStorageLoadError;
  final Future<void> Function(String? uid) _bindDriveCache;
  final Future<void> Function() _restoreMcpServer;

  Future<void> initialize() async {
    // 动态取色与安全存储、设置读取并行预热；当前若选择跟随系统，在首帧前
    // 等待解析结果，避免启动时先显示上次手动色再整套重绘。
    _warmUpDynamicColor();
    await _inspectSecureStorageUpgrade();
    final accountStore = environment.accountState.store;
    await _loadAccounts();
    _syncSecureStorageLoadError();
    await _loadSettings();
    environment.searchSettings.refresh();
    _syncRuntimeSettings();
    await _bindDriveCache(accountStore.activeUid);
    await _restoreMcpServer();
    await _prepareDynamicColor();
    environment.runtimeState.ready.value = true;
    onChanged();
    unawaited(_refreshActiveAccount());
  }

  /// 备份恢复后重新读取账号与设置，并重建网盘客户端。
  Future<void> reloadFromStorage() async {
    final accountStore = environment.accountState.store;
    final settingsStore = environment.settingsState.store;
    await _loadAccounts();
    final loadError = _secureStorageLoadError();
    if (loadError == null && accountStore.accounts.isNotEmpty) {
      environment.runtimeState.secureStorageNeedsReauthentication.value = false;
    }
    _syncSecureStorageLoadError();
    await _loadSettings();
    environment.searchSettings.refresh();
    await _normalizeDynamicColorAfterRestore();
    _syncRuntimeSettings();
    environment.themeSettings.refresh();
    environment.languageClipboardSettings.refresh();
    environment.clientRegistry.clearAccounts();
    await _bindDriveCache(accountStore.activeUid);
    if (!settingsStore.cacheFolders) environment.drive.cache.clear();
    onChanged();
    // RootShell 单独监听 AccountState 决定显示登录页还是主界面。恢复备份后
    // 上面重新读取的是存储里的 activeUid，必须在这里通知，否则设置虽然已恢复，
    // 外壳仍停留在恢复前的登录页。
    environment.accountState.notifyAccountChanged();
    unawaited(_refreshActiveAccount());
  }

  /// v11 会移除旧密文和旧加密后端的读取能力。必须在账号存储第一次读取前
  /// 检查；不可迁移时账号存储会回到空状态，外壳随后稳定落到登录页。
  Future<void> _inspectSecureStorageUpgrade() async {
    try {
      final status = await _secureStorageUpgradeCheck();
      if (status == null) return;
      environment.runtimeState.secureStorageNeedsReauthentication.value =
          status.hasDataLoss || status.willDiscardOnNextAccess;
      if (environment.runtimeState.secureStorageNeedsReauthentication.value) {
        AppLog.instance.log('secure_storage', '需要重新登录：$status');
      }
    } catch (error, stack) {
      // 状态检查失败不阻断启动；真正的读取仍有插件自身兜底。
      AppLog.instance.error('secure_storage', error, stack);
    }
  }

  void _syncSecureStorageLoadError() {
    final error = _secureStorageLoadError();
    if (error == null) return;
    environment.runtimeState.secureStorageNeedsReauthentication.value = true;
    AppLog.instance.error('secure_storage', error, StackTrace.current);
  }

  void _syncRuntimeSettings() {
    final apply = applyRuntimeSettings;
    if (apply != null) {
      apply();
      return;
    }
    final settingsStore = environment.settingsState.store;
    LanzouClient.requestInterval = Duration(
      milliseconds: settingsStore.requestInterval,
    );
    LanzouClient.apiBase = lanzouApiBaseForHost(settingsStore.apiHost);
    LanzouClient.configureUserAgents(
      desktop: settingsStore.desktopUserAgent,
      mobile: settingsStore.mobileUserAgent,
    );
    LanzouClient.uploadPath = settingsStore.uploadPath;
    // 设置页「全局动画」：同步给 SystemMotion，根 widget 监听它整树重建，
    // 各处 reduceMotionOf() 立刻按新值生效（备份恢复走同一入口）。
    SystemMotion.motionMode.value = settingsStore.motionMode;
  }

  void _warmUpDynamicColor() {
    final warmUp = warmUpDynamicColor;
    if (warmUp != null) {
      unawaited(warmUp());
      return;
    }
    unawaited(_warmUpThemeDynamicColor());
  }

  Future<void> _warmUpThemeDynamicColor() async {
    await environment.themeSettings.warmUpDynamicColor();
  }

  Future<void> _prepareDynamicColor() {
    return prepareDynamicColor?.call() ??
        environment.themeSettings.prepareDynamicColorForStartup();
  }

  Future<void> _normalizeDynamicColorAfterRestore() {
    return normalizeDynamicColorAfterRestore?.call() ??
        environment.themeSettings.normalizeDynamicColorAfterRestore();
  }

  Future<void> _refreshActiveAccount() {
    return refreshActiveAccountInfo?.call() ??
        _refreshActiveAccountInfoFromNetwork();
  }

  /// 每次启动后台刷新一次当前账号，更新昵称 / 等级并预热上传限制。
  ///
  /// 刷新失败不会覆盖已有的有效资料。等级没取到（页面结构变了等）不写
  /// 空值，下次启动或手动更新时再试；界面同时会按普通用户「普」处理。
  Future<void> _refreshActiveAccountInfoFromNetwork() async {
    final accountStore = environment.accountState.store;
    final uid = accountStore.activeUid;
    if (uid == null) return;
    await environment.accountSession.refreshAccountInfo(uid);
  }
}
