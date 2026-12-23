import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import '../data/secure_storage.dart';
import 'mcp_access_mode.dart';
import 'mcp_dart_host.dart';
import 'mcp_drive_service.dart';
import 'mcp_drive_write_service.dart';
import 'mcp_foreground_service.dart';
import 'mcp_lan_permission.dart';
import 'mcp_local_host.dart';
import 'mcp_network.dart';
import 'mcp_sensitive_access_service.dart';

const int defaultMcpServerPort = 17888;
const String mcpTokenStorageKey = 'lancloud_mcp_access_token';

enum McpServerStatus { stopped, starting, running, stopping, error }

enum McpServerError {
  storage,
  startFailed,
  notificationPermission,
  foregroundService,
  localNetworkPermission,
}

final class McpServerPreferences {
  const McpServerPreferences({
    required this.enabled,
    required this.port,
    this.allowLanAccess = false,
    this.writeMode = McpAccessMode.forbidden,
    this.allowedWriteOperations = allMcpDriveChangeKinds,
    this.shareLinkMode = McpAccessMode.forbidden,
    this.downloadLinkMode = McpAccessMode.forbidden,
  });

  final bool enabled;
  final int port;
  final bool allowLanAccess;
  final McpAccessMode writeMode;
  final Set<McpDriveChangeKind> allowedWriteOperations;
  final McpAccessMode shareLinkMode;
  final McpAccessMode downloadLinkMode;
}

abstract interface class McpServerPreferencesStore {
  Future<McpServerPreferences> load();

  Future<void> setEnabled(bool value);

  Future<void> setPort(int value);

  Future<void> setAllowLanAccess(bool value);

  Future<void> setWriteMode(McpAccessMode value);

  Future<void> setAllowedWriteOperations(Set<McpDriveChangeKind> value);

  Future<void> setShareLinkMode(McpAccessMode value);

  Future<void> setDownloadLinkMode(McpAccessMode value);
}

/// 开关、端口与访问权限都是本地运行偏好，不随设置备份恢复。
final class SharedPreferencesMcpServerStore
    implements McpServerPreferencesStore {
  static const _enabledKey = 'mcp_server_enabled';
  static const _portKey = 'mcp_server_port';
  static const _allowLanAccessKey = 'mcp_server_allow_lan_access';
  static const _writeModeKey = 'mcp_server_write_mode';
  static const _allowedWriteOperationsKey =
      'mcp_server_allowed_write_operations';
  static const _shareLinkModeKey = 'mcp_server_share_link_mode';
  static const _downloadLinkModeKey = 'mcp_server_download_link_mode';

  @override
  Future<McpServerPreferences> load() async {
    final prefs = await SharedPreferences.getInstance();
    final storedPort = prefs.getInt(_portKey) ?? defaultMcpServerPort;
    return McpServerPreferences(
      enabled: prefs.getBool(_enabledKey) ?? false,
      port: isValidMcpServerPort(storedPort)
          ? storedPort
          : defaultMcpServerPort,
      allowLanAccess: prefs.getBool(_allowLanAccessKey) ?? false,
      writeMode: _readAccessMode(prefs, _writeModeKey),
      allowedWriteOperations: _readAllowedWriteOperations(
        prefs,
        _allowedWriteOperationsKey,
      ),
      shareLinkMode: _readAccessMode(prefs, _shareLinkModeKey),
      downloadLinkMode: _readAccessMode(prefs, _downloadLinkModeKey),
    );
  }

  @override
  Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
  }

  @override
  Future<void> setPort(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_portKey, value);
  }

  @override
  Future<void> setAllowLanAccess(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_allowLanAccessKey, value);
  }

  @override
  Future<void> setWriteMode(McpAccessMode value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_writeModeKey, value.name);
  }

  @override
  Future<void> setAllowedWriteOperations(Set<McpDriveChangeKind> value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_allowedWriteOperationsKey, [
      for (final kind in McpDriveChangeKind.values)
        if (value.contains(kind)) kind.name,
    ]);
  }

  @override
  Future<void> setShareLinkMode(McpAccessMode value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_shareLinkModeKey, value.name);
  }

  @override
  Future<void> setDownloadLinkMode(McpAccessMode value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_downloadLinkModeKey, value.name);
  }
}

McpAccessMode _readAccessMode(SharedPreferences prefs, String key) =>
    switch (prefs.getString(key)) {
      'askEveryTime' => McpAccessMode.askEveryTime,
      'allowed' => McpAccessMode.allowed,
      _ => McpAccessMode.forbidden,
    };

Set<McpDriveChangeKind> _readAllowedWriteOperations(
  SharedPreferences prefs,
  String key,
) {
  final stored = prefs.getStringList(key);
  if (stored == null) return allMcpDriveChangeKinds;
  final allowed = <McpDriveChangeKind>{};
  for (final name in stored) {
    // 旧版本把文件与文件夹提取码合并为一个操作；迁移时保持原权限范围。
    if (name == 'updateItemPassword') {
      allowed
        ..add(McpDriveChangeKind.updateFilePassword)
        ..add(McpDriveChangeKind.updateFolderPassword);
      continue;
    }
    for (final kind in McpDriveChangeKind.values) {
      if (kind.name == name) allowed.add(kind);
    }
  }
  return allowed.isEmpty ? allMcpDriveChangeKinds : Set.unmodifiable(allowed);
}

Set<McpDriveChangeKind> _normalizeAllowedWriteOperations(
  Iterable<McpDriveChangeKind> value,
) {
  final allowed = {
    for (final kind in McpDriveChangeKind.values)
      if (value.contains(kind)) kind,
  };
  return allowed.isEmpty
      ? allMcpDriveChangeKinds
      : Set<McpDriveChangeKind>.unmodifiable(allowed);
}

abstract interface class McpTokenStore {
  Future<String?> read();

  Future<void> write(String value);
}

final class SecureMcpTokenStore implements McpTokenStore {
  const SecureMcpTokenStore();

  @override
  Future<String?> read() => lanCloudSecureStorage.read(key: mcpTokenStorageKey);

  @override
  Future<void> write(String value) =>
      lanCloudSecureStorage.write(key: mcpTokenStorageKey, value: value);
}

bool isValidMcpServerPort(int port) => port >= 1024 && port <= 65535;

String generateMcpAccessToken() {
  final random = Random.secure();
  return base64Url
      .encode(List<int>.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

McpLocalHost _createMcpHost({
  required int port,
  required String token,
  required McpDriveService drive,
  required McpDriveWriteService writes,
  required McpSensitiveAccessService sensitive,
  required McpAccessPolicy access,
  required String Function() language,
  required void Function(McpToolInvocation invocation) onCall,
}) => McpDartHost(
  port: port,
  token: token,
  drive: drive,
  writes: writes,
  sensitive: sensitive,
  allowLanAccess: access.allowLanAccess,
  lanAddresses: access.lanAddresses,
  writeMode: access.writeMode,
  allowedWriteOperations: access.allowedWriteOperations,
  shareLinkMode: access.shareLinkMode,
  downloadLinkMode: access.downloadLinkMode,
  language: language,
  onCall: onCall,
);

/// 本地 MCP 服务的唯一生命周期所有者。
final class McpServerController extends ChangeNotifier {
  factory McpServerController({
    required McpDriveService drive,
    required McpDriveWriteService writes,
    required McpSensitiveAccessService sensitive,
    required McpServerPreferencesStore preferences,
    required McpTokenStore tokens,
    bool supported = true,
    bool supportsLanAccess = true,
    McpForegroundService? foregroundService,
    McpLanPermission? lanPermission,
    String Function()? language,
    String Function()? tokenGenerator,
    McpHostFactory? hostFactory,
    Future<List<String>> Function()? lanAddressResolver,
  }) => McpServerController._(
    drive,
    writes,
    sensitive,
    preferences,
    tokens,
    supported,
    supportsLanAccess,
    foregroundService,
    lanPermission,
    language ?? () => 'zh',
    tokenGenerator ?? generateMcpAccessToken,
    hostFactory ?? _createMcpHost,
    lanAddressResolver ?? resolveMcpLanIpv4Addresses,
  );

  McpServerController._(
    this._drive,
    this._writes,
    this._sensitive,
    this._preferences,
    this._tokens,
    this._supported,
    this._supportsLanAccess,
    this._foregroundService,
    this._lanPermission,
    this._language,
    this._tokenGenerator,
    this._hostFactory,
    this._lanAddressResolver,
  );

  final McpDriveService _drive;
  final McpDriveWriteService _writes;
  final McpSensitiveAccessService _sensitive;
  final McpServerPreferencesStore _preferences;
  final McpTokenStore _tokens;
  final bool _supported;
  final bool _supportsLanAccess;
  final McpForegroundService? _foregroundService;
  final McpLanPermission? _lanPermission;
  final String Function() _language;
  final String Function() _tokenGenerator;
  final McpHostFactory _hostFactory;
  final Future<List<String>> Function() _lanAddressResolver;

  Future<void>? _restoreFuture;
  McpLocalHost? _host;
  String? _token;
  bool _initialized = false;
  bool _enabled = false;
  bool _busy = false;
  bool _disposed = false;
  bool _networkListenerActive = false;
  bool _networkRefreshPending = false;
  int _port = defaultMcpServerPort;
  bool _allowLanAccess = false;
  McpAccessMode _writeMode = McpAccessMode.forbidden;
  Set<McpDriveChangeKind> _allowedWriteOperations = allMcpDriveChangeKinds;
  McpAccessMode _shareLinkMode = McpAccessMode.forbidden;
  McpAccessMode _downloadLinkMode = McpAccessMode.forbidden;
  List<String> _lanAddresses = const [];
  McpServerStatus _status = McpServerStatus.stopped;
  McpServerError? _error;
  final List<({DateTime time, McpToolInvocation call})> _history = [];

  bool get initialized => _initialized;

  bool get enabled => _enabled;

  bool get busy => _busy;

  bool get supported => _supported;

  bool get supportsLanAccess => _supportsLanAccess;

  bool get usesForegroundService => _foregroundService != null;

  bool get allowLanAccess => _allowLanAccess;

  McpAccessMode get writeMode => _writeMode;

  Set<McpDriveChangeKind> get allowedWriteOperations => _allowedWriteOperations;

  McpAccessMode get shareLinkMode => _shareLinkMode;

  McpAccessMode get downloadLinkMode => _downloadLinkMode;

  int get readToolCount => 5;

  int get toolCount =>
      readToolCount +
      (_shareLinkMode == McpAccessMode.forbidden ? 0 : 1) +
      (_downloadLinkMode == McpAccessMode.forbidden ? 0 : 1) +
      (_writeMode == McpAccessMode.forbidden || _allowedWriteOperations.isEmpty
          ? 0
          : 3);

  bool get canEditStoppedSettings =>
      _initialized &&
      !_enabled &&
      !_busy &&
      _host == null &&
      _status != McpServerStatus.running &&
      _status != McpServerStatus.starting &&
      _status != McpServerStatus.stopping;

  int get port => _host?.port ?? _port;

  int get configuredPort => _port;

  McpServerStatus get status => _status;

  McpServerError? get error => _error;

  String get token => _token ?? '';

  List<String> get endpoints {
    if (_status != McpServerStatus.running) return const [];
    final port = _host?.port ?? _port;
    final local = 'http://$mcpLoopbackBindAddress:$port/mcp';
    if (!_allowLanAccess || _lanAddresses.isEmpty) return [local];
    return [
      for (final address in _lanAddresses) 'http://$address:$port/mcp',
      local,
    ];
  }

  String? get endpoint {
    final values = endpoints;
    return values.isEmpty ? null : values.first;
  }

  List<({DateTime time, McpToolInvocation call})> get history =>
      List.unmodifiable(_history);

  Future<void> restore() => _restoreFuture ??= _restore();

  Future<void> _restore() async {
    if (!_supported) {
      _initialized = true;
      _notify();
      return;
    }
    try {
      final preferences = await _preferences.load();
      _enabled = preferences.enabled;
      _port = preferences.port;
      _allowLanAccess = _supportsLanAccess && preferences.allowLanAccess;
      _writeMode = preferences.writeMode;
      _allowedWriteOperations = _normalizeAllowedWriteOperations(
        preferences.allowedWriteOperations,
      );
      _shareLinkMode = preferences.shareLinkMode;
      _downloadLinkMode = preferences.downloadLinkMode;
      final storedToken = await _tokens.read();
      _token = storedToken != null && storedToken.length >= 32
          ? storedToken
          : null;
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _enabled = false;
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
      _initialized = true;
      _notify();
      return;
    }
    _initialized = true;
    _notify();
    if (_enabled) await _startHost(requestPermissions: false);
  }

  Future<void> setEnabled(bool value) async {
    if (!_supported) return;
    await restore();
    if (_busy || _disposed) return;
    if (!value) {
      await _stopAndPersist();
      return;
    }
    _busy = true;
    _enabled = true;
    _error = null;
    _notify();
    try {
      await _preferences.setEnabled(true);
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _enabled = false;
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
      _busy = false;
      _notify();
      return;
    }
    _busy = false;
    if (_status != McpServerStatus.running) {
      await _startHost(requestPermissions: true);
    } else {
      _notify();
    }
  }

  Future<void> retry() async {
    await restore();
    if (!_supported || !_enabled || _busy) return;
    await _startHost(requestPermissions: true);
  }

  Future<void> _stopAndPersist() async {
    _busy = true;
    _enabled = false;
    _status = McpServerStatus.stopping;
    _notify();
    final runtimeError = await _stopRuntime();
    _status = runtimeError == null
        ? McpServerStatus.stopped
        : McpServerStatus.error;
    _error = runtimeError;
    try {
      await _preferences.setEnabled(false);
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
    }
    _busy = false;
    _notify();
  }

  Future<void> _startHost({required bool requestPermissions}) async {
    if (!_enabled || _disposed) return;
    _busy = true;
    _status = McpServerStatus.starting;
    _error = null;
    _notify();
    try {
      if (!await _ensureForegroundPermission(
        requestPermission: requestPermissions,
      )) {
        _status = McpServerStatus.error;
        _error = McpServerError.notificationPermission;
        _busy = false;
        _notify();
        return;
      }
    } on McpForegroundServiceException catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _status = McpServerStatus.error;
      _error = McpServerError.foregroundService;
      _busy = false;
      _notify();
      return;
    }
    final useLan = _supportsLanAccess && _allowLanAccess;
    if (useLan &&
        !await _ensureLanPermission(requestPermission: requestPermissions)) {
      _status = McpServerStatus.error;
      _error = McpServerError.localNetworkPermission;
      _busy = false;
      _notify();
      return;
    }
    try {
      await _ensureToken();
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
      _busy = false;
      _notify();
      return;
    }
    try {
      final lanAddresses = useLan
          ? normalizeMcpLanIpv4Addresses(await _lanAddressResolver())
          : const <String>[];
      if (_disposed) return;
      final host = _hostFactory(
        port: _port,
        token: _token!,
        drive: _drive,
        writes: _writes,
        sensitive: _sensitive,
        access: McpAccessPolicy(
          allowLanAccess: useLan,
          lanAddresses: List.unmodifiable(lanAddresses),
          writeMode: _writeMode,
          allowedWriteOperations: _allowedWriteOperations,
          shareLinkMode: _shareLinkMode,
          downloadLinkMode: _downloadLinkMode,
        ),
        language: _language,
        onCall: _recordCall,
      );
      _host = host;
      await host.start();
      if (_disposed) {
        await _stopHost();
        return;
      }
      final foregroundService = _foregroundService;
      if (foregroundService != null) {
        await foregroundService.start(allowLanAccess: useLan);
        if (_disposed) {
          await _stopRuntime();
          return;
        }
        if (useLan) await _setNetworkListener(true);
      }
      _lanAddresses = List.unmodifiable(lanAddresses);
      _status = McpServerStatus.running;
      _error = null;
    } on McpForegroundServiceException catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      await _stopRuntime();
      _status = McpServerStatus.error;
      _error =
          error.failure == McpForegroundServiceFailure.notificationPermission
          ? McpServerError.notificationPermission
          : McpServerError.foregroundService;
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      await _stopHost();
      _status = McpServerStatus.error;
      _error = McpServerError.startFailed;
    }
    _busy = false;
    _notify();
    _drainNetworkRefresh();
  }

  Future<bool> _ensureForegroundPermission({
    required bool requestPermission,
  }) async {
    final service = _foregroundService;
    if (service == null) return true;
    if (await service.hasPermission()) return true;
    if (!requestPermission) return false;
    return service.requestPermission();
  }

  Future<bool> _ensureLanPermission({required bool requestPermission}) async {
    final permission = _lanPermission;
    if (permission == null) return true;
    if (await permission.hasPermission()) return true;
    if (!requestPermission) return false;
    return permission.requestPermission();
  }

  Future<void> _setNetworkListener(bool enabled) async {
    final service = _foregroundService;
    if (service == null || _networkListenerActive == enabled) return;
    await service.setNetworkChangeListener(enabled ? _onNetworkChanged : null);
    _networkListenerActive = enabled;
  }

  Future<void> _ensureToken() async {
    final current = _token;
    if (current != null && current.length >= 32) return;
    final next = _tokenGenerator();
    await _tokens.write(next);
    _token = next;
  }

  Future<void> _stopHost() async {
    final host = _host;
    _host = null;
    _lanAddresses = const [];
    if (host == null) return;
    try {
      await host.stop();
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
    }
  }

  Future<McpServerError?> _stopRuntime() async {
    await _stopHost();
    final service = _foregroundService;
    if (service == null) return null;
    if (_networkListenerActive) {
      try {
        await service.setNetworkChangeListener(null);
      } catch (error, stack) {
        AppLog.instance.error('mcp', error, stack);
      }
      _networkListenerActive = false;
    }
    try {
      await service.stop();
      return null;
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      return McpServerError.foregroundService;
    }
  }

  /// 端口只能在监听器关闭时修改；返回 false 表示校验失败或当前正在运行。
  Future<bool> setPort(int value) async {
    await restore();
    if (!isValidMcpServerPort(value) || !canEditStoppedSettings) {
      return false;
    }
    try {
      await _preferences.setPort(value);
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
      _notify();
      return false;
    }
    _port = value;
    if (_status == McpServerStatus.error) {
      _status = McpServerStatus.stopped;
      _error = null;
    }
    _notify();
    return true;
  }

  Future<bool> setAllowLanAccess(bool value) async {
    await restore();
    if (!_supportsLanAccess) return false;
    if (!canEditStoppedSettings) return false;
    if (value) {
      final permission = _lanPermission;
      if (permission != null && !await permission.requestPermission()) {
        _status = McpServerStatus.error;
        _error = McpServerError.localNetworkPermission;
        _notify();
        return false;
      }
    }
    return _setStoppedAccessPreference(
      persist: () => _preferences.setAllowLanAccess(value),
      apply: () => _allowLanAccess = value,
    );
  }

  Future<bool> setWriteMode(McpAccessMode value) => _setStoppedAccessPreference(
    persist: () => _preferences.setWriteMode(value),
    apply: () => _writeMode = value,
    rejectPending: true,
  );

  Future<bool> setAllowedWriteOperations(Set<McpDriveChangeKind> value) async {
    await restore();
    if (!_supported ||
        !canEditStoppedSettings ||
        _writeMode == McpAccessMode.forbidden ||
        value.isEmpty) {
      return false;
    }
    final next = _normalizeAllowedWriteOperations(value);
    if (setEquals(_allowedWriteOperations, next)) return true;
    return _setStoppedAccessPreference(
      persist: () => _preferences.setAllowedWriteOperations(next),
      apply: () => _allowedWriteOperations = next,
      rejectPending: true,
    );
  }

  Future<bool> setShareLinkMode(McpAccessMode value) =>
      _setStoppedAccessPreference(
        persist: () => _preferences.setShareLinkMode(value),
        apply: () => _shareLinkMode = value,
        rejectSensitive: true,
      );

  Future<bool> setDownloadLinkMode(McpAccessMode value) =>
      _setStoppedAccessPreference(
        persist: () => _preferences.setDownloadLinkMode(value),
        apply: () => _downloadLinkMode = value,
        rejectSensitive: true,
      );

  Future<bool> _setStoppedAccessPreference({
    required Future<void> Function() persist,
    required void Function() apply,
    bool rejectPending = false,
    bool rejectSensitive = false,
  }) async {
    await restore();
    if (!_supported || !canEditStoppedSettings) return false;
    try {
      await persist();
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
      _notify();
      return false;
    }
    apply();
    if (rejectPending) _writes.rejectPending();
    if (rejectSensitive) _sensitive.invalidateActive();
    if (_status == McpServerStatus.error) {
      _status = McpServerStatus.stopped;
      _error = null;
    }
    _notify();
    return true;
  }

  /// 生成并保存新令牌；若服务正在运行则立即用新令牌重启。
  Future<void> rotateToken() async {
    await restore();
    if (!_supported || _busy || _disposed) return;
    final wasRunning = _status == McpServerStatus.running && _host != null;
    _busy = true;
    _error = null;
    if (wasRunning) {
      _status = McpServerStatus.stopping;
      _notify();
      await _stopRuntime();
    }
    final next = _tokenGenerator();
    try {
      await _tokens.write(next);
      _token = next;
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      _status = McpServerStatus.error;
      _error = McpServerError.storage;
      _busy = false;
      _notify();
      return;
    }
    if (wasRunning) {
      _busy = false;
      await _startHost(requestPermissions: true);
      return;
    }
    if (_status == McpServerStatus.stopping) {
      _status = McpServerStatus.stopped;
    }
    _busy = false;
    _notify();
  }

  /// 应用回到前台时核对 Android 前台服务、通知和本地网络权限。
  ///
  /// 桌面端没有前台服务，这里是空操作。若通知权限被撤销或服务意外消失，
  /// 立即关闭仍然存活的监听器，避免出现“服务已死但通知仍显示”或相反状态。
  Future<void> refreshForegroundState() async {
    final service = _foregroundService;
    if (service == null ||
        _busy ||
        _disposed ||
        !_enabled ||
        _status != McpServerStatus.running) {
      return;
    }
    var permissionGranted = false;
    var serviceRunning = false;
    var lanPermissionGranted = true;
    McpServerError? failure;
    try {
      permissionGranted = await service.hasPermission();
      if (permissionGranted) serviceRunning = await service.isRunning();
      if (permissionGranted && serviceRunning && _allowLanAccess) {
        lanPermissionGranted = await _lanPermission?.hasPermission() ?? true;
      }
    } on McpForegroundServiceException catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      failure = McpServerError.foregroundService;
    }
    if (failure == null &&
        permissionGranted &&
        serviceRunning &&
        lanPermissionGranted) {
      if (_allowLanAccess) await refreshLanAddresses();
      return;
    }
    final nextError =
        failure ??
        (!permissionGranted
            ? McpServerError.notificationPermission
            : !serviceRunning
            ? McpServerError.foregroundService
            : McpServerError.localNetworkPermission);
    await _deactivateForError(nextError);
  }

  void _onNetworkChanged() {
    if (_disposed) return;
    if (_busy) {
      _networkRefreshPending = true;
      return;
    }
    unawaited(refreshLanAddresses());
  }

  void _drainNetworkRefresh() {
    if (!_networkRefreshPending || _busy || _disposed) return;
    if (_status != McpServerStatus.running) {
      _networkRefreshPending = false;
      return;
    }
    _networkRefreshPending = false;
    unawaited(refreshLanAddresses());
  }

  /// 网络切换后重新解析局域网地址；地址变化时重建监听器刷新 Host 白名单。
  Future<void> refreshLanAddresses() async {
    final service = _foregroundService;
    if (service == null ||
        !_enabled ||
        !_allowLanAccess ||
        _disposed ||
        _status != McpServerStatus.running) {
      return;
    }
    if (_busy) {
      _networkRefreshPending = true;
      return;
    }
    final permission = _lanPermission;
    if (permission != null && !await permission.hasPermission()) {
      await _deactivateForError(McpServerError.localNetworkPermission);
      return;
    }
    final List<String> next;
    try {
      next = normalizeMcpLanIpv4Addresses(await _lanAddressResolver());
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      return;
    }
    if (_busy || _status != McpServerStatus.running) {
      if (_busy) _networkRefreshPending = true;
      return;
    }
    if (listEquals(next, _lanAddresses)) return;
    if (next.isEmpty) {
      _lanAddresses = const [];
      _notify();
      return;
    }
    _busy = true;
    _status = McpServerStatus.stopping;
    _notify();
    await _stopRuntime();
    _busy = false;
    if (!_enabled || _disposed) {
      _notify();
      return;
    }
    await _startHost(requestPermissions: false);
  }

  Future<void> _deactivateForError(McpServerError error) async {
    if (_busy || _disposed) return;
    _busy = true;
    _networkRefreshPending = false;
    _status = McpServerStatus.stopping;
    _notify();
    await _stopRuntime();
    _status = McpServerStatus.error;
    _error = error;
    _busy = false;
    _notify();
  }

  void _recordCall(McpToolInvocation invocation) {
    if (_disposed) return;
    _history.insert(0, (time: DateTime.now(), call: invocation));
    if (_history.length > 30) _history.removeRange(30, _history.length);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final host = _host;
    _host = null;
    if (host != null) {
      unawaited(_silentlyStop(host));
    } else if (_foregroundService != null) {
      unawaited(_silentlyStopForeground());
    }
    super.dispose();
  }

  Future<void> _silentlyStop(McpLocalHost host) async {
    try {
      await host.stop();
    } catch (_) {
      // 进程退出期间没有可用的界面来报告关闭失败。
    }
    await _silentlyStopForeground();
  }

  Future<void> _silentlyStopForeground() async {
    final service = _foregroundService;
    if (service == null) return;
    try {
      await service.stop();
    } catch (_) {
      // Flutter 引擎销毁时，原生生命周期回调还会兜底停止前台服务。
    }
  }
}

final mcpServerControllerProvider = Provider<McpServerController>((ref) {
  throw StateError('mcpServerControllerProvider 必须由应用入口覆盖');
});
