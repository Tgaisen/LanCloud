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
import 'mcp_local_host.dart';
import 'mcp_network.dart';
import 'mcp_sensitive_access_service.dart';

const int defaultMcpServerPort = 17888;
const String mcpTokenStorageKey = 'lancloud_mcp_access_token';

enum McpServerStatus { stopped, starting, running, stopping, error }

enum McpServerError { storage, startFailed }

final class McpServerPreferences {
  const McpServerPreferences({
    required this.enabled,
    required this.port,
    this.allowLanAccess = false,
    this.writeMode = McpAccessMode.forbidden,
    this.shareLinkMode = McpAccessMode.forbidden,
    this.downloadLinkMode = McpAccessMode.forbidden,
  });

  final bool enabled;
  final int port;
  final bool allowLanAccess;
  final McpAccessMode writeMode;
  final McpAccessMode shareLinkMode;
  final McpAccessMode downloadLinkMode;
}

abstract interface class McpServerPreferencesStore {
  Future<McpServerPreferences> load();

  Future<void> setEnabled(bool value);

  Future<void> setPort(int value);

  Future<void> setAllowLanAccess(bool value);

  Future<void> setWriteMode(McpAccessMode value);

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
  int _port = defaultMcpServerPort;
  bool _allowLanAccess = false;
  McpAccessMode _writeMode = McpAccessMode.forbidden;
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

  bool get allowLanAccess => _allowLanAccess;

  McpAccessMode get writeMode => _writeMode;

  McpAccessMode get shareLinkMode => _shareLinkMode;

  McpAccessMode get downloadLinkMode => _downloadLinkMode;

  int get readToolCount => 6;

  int get toolCount =>
      readToolCount +
      (_shareLinkMode == McpAccessMode.forbidden ? 0 : 1) +
      (_downloadLinkMode == McpAccessMode.forbidden ? 0 : 1) +
      (_writeMode == McpAccessMode.forbidden ? 0 : 3);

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
      _allowLanAccess = preferences.allowLanAccess;
      _writeMode = preferences.writeMode;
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
    if (_enabled) await _startHost();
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
      await _startHost();
    } else {
      _notify();
    }
  }

  Future<void> retry() async {
    await restore();
    if (!_supported || !_enabled || _busy) return;
    await _startHost();
  }

  Future<void> _stopAndPersist() async {
    _busy = true;
    _enabled = false;
    if (_host != null) {
      _status = McpServerStatus.stopping;
      _notify();
      await _stopHost();
    }
    _status = McpServerStatus.stopped;
    _error = null;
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

  Future<void> _startHost() async {
    if (!_enabled || _disposed) return;
    _busy = true;
    _status = McpServerStatus.starting;
    _error = null;
    _notify();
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
      final lanAddresses = _allowLanAccess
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
          allowLanAccess: _allowLanAccess,
          lanAddresses: List.unmodifiable(lanAddresses),
          writeMode: _writeMode,
          shareLinkMode: _shareLinkMode,
          downloadLinkMode: _downloadLinkMode,
        ),
        language: _language,
        onCall: _recordCall,
      );
      _host = host;
      await host.start();
      if (_disposed) {
        await host.stop();
        return;
      }
      _lanAddresses = List.unmodifiable(lanAddresses);
      _status = McpServerStatus.running;
      _error = null;
    } catch (error, stack) {
      AppLog.instance.error('mcp', error, stack);
      await _stopHost();
      _status = McpServerStatus.error;
      _error = McpServerError.startFailed;
    }
    _busy = false;
    _notify();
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

  Future<bool> setAllowLanAccess(bool value) => _setStoppedAccessPreference(
    persist: () => _preferences.setAllowLanAccess(value),
    apply: () => _allowLanAccess = value,
  );

  Future<bool> setWriteMode(McpAccessMode value) => _setStoppedAccessPreference(
    persist: () => _preferences.setWriteMode(value),
    apply: () => _writeMode = value,
    rejectPending: true,
  );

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
      await _stopHost();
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
      await _startHost();
      return;
    }
    if (_status == McpServerStatus.stopping) {
      _status = McpServerStatus.stopped;
    }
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
    if (host != null) unawaited(_silentlyStop(host));
    super.dispose();
  }

  Future<void> _silentlyStop(McpLocalHost host) async {
    try {
      await host.stop();
    } catch (_) {
      // 进程退出期间没有可用的界面来报告关闭失败。
    }
  }
}

final mcpServerControllerProvider = Provider<McpServerController>((ref) {
  throw StateError('mcpServerControllerProvider 必须由应用入口覆盖');
});
