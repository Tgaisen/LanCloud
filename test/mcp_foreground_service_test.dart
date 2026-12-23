import 'dart:ui' show Locale;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_foreground_service.dart';
import 'package:lancloud/l10n/app_localizations.dart';

final class _RecordingTransport implements McpForegroundServiceTransport {
  bool permission = true;
  bool requestResult = true;
  bool running = false;
  Object? startError;
  Object? monitoringError;
  final List<Map<String, Object?>> starts = [];
  int stopCalls = 0;
  bool monitoring = false;
  void Function()? networkCallback;

  @override
  Future<bool?> checkNotificationPermission() async => permission;

  @override
  Future<bool?> requestNotificationPermission() async => requestResult;

  @override
  Future<bool?> isRunning() async => running;

  @override
  void setNetworkChangeCallback(void Function()? callback) {
    networkCallback = callback;
  }

  @override
  Future<void> setNetworkMonitoring(bool enabled) async {
    final error = monitoringError;
    if (error != null) throw error;
    monitoring = enabled;
  }

  @override
  Future<void> start(Map<String, Object?> arguments) async {
    final error = startError;
    if (error != null) throw error;
    starts.add(Map<String, Object?>.of(arguments));
    running = true;
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
    running = false;
  }
}

void main() {
  test('Android 前台通知文案跟随蓝云界面语言', () async {
    final transport = _RecordingTransport();
    var language = 'zh';
    final service = AndroidMcpForegroundService(
      language: () => language,
      transport: transport,
    );
    final zh = lookupAppLocalizations(const Locale('zh'));
    final en = lookupAppLocalizations(const Locale('en'));

    await service.start(allowLanAccess: false);
    expect(transport.starts.last, {
      'title': zh.mcpForegroundServiceTitle,
      'body': zh.mcpForegroundServiceBody,
      'channelName': zh.mcpForegroundServiceChannelName,
      'channelDescription': zh.mcpForegroundServiceChannelDescription,
    });

    language = 'en';
    await service.start(allowLanAccess: true);
    expect(transport.starts.last, {
      'title': en.mcpForegroundServiceTitle,
      'body': en.mcpForegroundServiceLanBody,
      'channelName': en.mcpForegroundServiceChannelName,
      'channelDescription': en.mcpForegroundServiceChannelDescription,
    });
  });

  test('Android 前台服务转发权限与运行状态查询', () async {
    final transport = _RecordingTransport()
      ..permission = false
      ..requestResult = true
      ..running = true;
    final service = AndroidMcpForegroundService(
      language: () => 'zh',
      transport: transport,
    );

    expect(await service.hasPermission(), isFalse);
    expect(await service.requestPermission(), isTrue);
    expect(await service.isRunning(), isTrue);
    await service.stop();
    expect(transport.stopCalls, 1);
    expect(await service.isRunning(), isFalse);
  });

  test('Android 前台服务把权限拒绝和启动失败映射为稳定错误类型', () async {
    final transport = _RecordingTransport();
    final service = AndroidMcpForegroundService(
      language: () => 'zh',
      transport: transport,
    );

    transport.startError = PlatformException(
      code: 'notification_permission_denied',
    );
    await expectLater(
      service.start(allowLanAccess: false),
      throwsA(
        isA<McpForegroundServiceException>().having(
          (error) => error.failure,
          'failure',
          McpForegroundServiceFailure.notificationPermission,
        ),
      ),
    );

    transport.startError = PlatformException(
      code: 'foreground_service_start_failed',
    );
    await expectLater(
      service.start(allowLanAccess: false),
      throwsA(
        isA<McpForegroundServiceException>().having(
          (error) => error.failure,
          'failure',
          McpForegroundServiceFailure.unavailable,
        ),
      ),
    );
  });

  test('Android 网络变化回调经前台服务适配器转发并可取消监听', () async {
    final transport = _RecordingTransport();
    final service = AndroidMcpForegroundService(
      language: () => 'zh',
      transport: transport,
    );
    var changes = 0;

    await service.setNetworkChangeListener(() => changes += 1);
    expect(transport.monitoring, isTrue);
    transport.networkCallback?.call();
    expect(changes, 1);

    await service.setNetworkChangeListener(null);
    expect(transport.monitoring, isFalse);
    expect(transport.networkCallback, isNull);
  });
}
