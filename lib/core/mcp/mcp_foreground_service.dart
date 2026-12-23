import 'dart:ui';

import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';

/// Android 前台服务生命周期操作的失败类型。
enum McpForegroundServiceFailure { notificationPermission, unavailable }

/// 前台服务不可用或缺少必要权限；控制器据此展示稳定错误码。
final class McpForegroundServiceException implements Exception {
  const McpForegroundServiceException(this.failure, [this.cause]);

  final McpForegroundServiceFailure failure;
  final Object? cause;

  @override
  String toString() => 'McpForegroundServiceException($failure, $cause)';
}

/// MCP 监听器的平台保活边界。
///
/// 桌面端不注入实现；Android 实现只负责常驻通知和进程优先级，Dart HTTP
/// 监听器仍由控制器持有，不能由这个接口反向创建或批准任何业务请求。
abstract interface class McpForegroundService {
  Future<bool> hasPermission();

  Future<bool> requestPermission();

  Future<void> start({required bool allowLanAccess});

  Future<void> stop();

  Future<bool> isRunning();

  /// 监听默认网络变化；传 null 时取消监听。
  Future<void> setNetworkChangeListener(void Function()? listener);
}

/// `lancloud/mcp_service` 的窄传输接口，便于测试平台适配器。
abstract interface class McpForegroundServiceTransport {
  Future<bool?> checkNotificationPermission();

  Future<bool?> requestNotificationPermission();

  Future<void> start(Map<String, Object?> arguments);

  Future<void> stop();

  Future<bool?> isRunning();

  void setNetworkChangeCallback(void Function()? callback);

  Future<void> setNetworkMonitoring(bool enabled);
}

final class _MethodChannelMcpForegroundServiceTransport
    implements McpForegroundServiceTransport {
  const _MethodChannelMcpForegroundServiceTransport();

  static const _channel = MethodChannel('lancloud/mcp_service');

  @override
  Future<bool?> checkNotificationPermission() =>
      _channel.invokeMethod<bool>('checkNotificationPermission');

  @override
  Future<bool?> requestNotificationPermission() =>
      _channel.invokeMethod<bool>('requestNotificationPermission');

  @override
  Future<void> start(Map<String, Object?> arguments) =>
      _channel.invokeMethod<void>('start', arguments);

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  Future<bool?> isRunning() => _channel.invokeMethod<bool>('isRunning');

  @override
  void setNetworkChangeCallback(void Function()? callback) {
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'networkChanged') callback();
            },
    );
  }

  @override
  Future<void> setNetworkMonitoring(bool enabled) =>
      _channel.invokeMethod<void>(
        enabled ? 'watchNetworkChanges' : 'unwatchNetworkChanges',
      );
}

/// Android 端 MCP 前台服务适配器。
///
/// 通知文案在每次启动时按蓝云界面语言读取生成，原生服务只接收已经本地化
/// 的文本，避免在 core 协议层或原生资源中维护第二套对外文案。
final class AndroidMcpForegroundService implements McpForegroundService {
  AndroidMcpForegroundService({
    required this.language,
    McpForegroundServiceTransport? transport,
  }) : _transport =
           transport ?? const _MethodChannelMcpForegroundServiceTransport();

  final String Function() language;
  final McpForegroundServiceTransport _transport;
  void Function()? _networkListener;

  @override
  Future<bool> hasPermission() async {
    try {
      return await _transport.checkNotificationPermission() ?? false;
    } on PlatformException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    } on MissingPluginException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return await _transport.requestNotificationPermission() ?? false;
    } on PlatformException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    } on MissingPluginException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    }
  }

  @override
  Future<void> start({required bool allowLanAccess}) async {
    final l10n = _localizations();
    try {
      await _transport.start(<String, Object?>{
        'title': l10n.mcpForegroundServiceTitle,
        'body': allowLanAccess
            ? l10n.mcpForegroundServiceLanBody
            : l10n.mcpForegroundServiceBody,
        'channelName': l10n.mcpForegroundServiceChannelName,
        'channelDescription': l10n.mcpForegroundServiceChannelDescription,
      });
    } on PlatformException catch (error) {
      throw McpForegroundServiceException(
        error.code == 'notification_permission_denied'
            ? McpForegroundServiceFailure.notificationPermission
            : McpForegroundServiceFailure.unavailable,
        error,
      );
    } on MissingPluginException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _transport.stop();
    } on PlatformException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    } on MissingPluginException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    }
  }

  @override
  Future<bool> isRunning() async {
    try {
      return await _transport.isRunning() ?? false;
    } on PlatformException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    } on MissingPluginException catch (error) {
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    }
  }

  @override
  Future<void> setNetworkChangeListener(void Function()? listener) async {
    _networkListener = listener;
    _transport.setNetworkChangeCallback(
      listener == null ? null : () => _networkListener?.call(),
    );
    try {
      await _transport.setNetworkMonitoring(listener != null);
    } on PlatformException catch (error) {
      _networkListener = null;
      _transport.setNetworkChangeCallback(null);
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    } on MissingPluginException catch (error) {
      _networkListener = null;
      _transport.setNetworkChangeCallback(null);
      throw McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
        error,
      );
    }
  }

  AppLocalizations _localizations() {
    final value = language();
    final Locale locale;
    if (value == 'zh') {
      locale = const Locale('zh');
    } else if (value == 'en') {
      locale = const Locale('en');
    } else {
      locale =
          PlatformDispatcher.instance.locale.languageCode.toLowerCase() == 'en'
          ? const Locale('en')
          : const Locale('zh');
    }
    return lookupAppLocalizations(locale);
  }
}
