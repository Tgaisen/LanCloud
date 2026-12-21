import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android MCP 与通用前台服务都随任务停止且保留原 dataSync 类型', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();

    expect(
      manifest,
      contains(
        '<uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>',
      ),
    );
    expect(
      manifest,
      contains(
        '<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>',
      ),
    );
    expect(
      manifest,
      contains(
        '<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>',
      ),
    );
    final mcpService = RegExp(
      r'<service\s+android:name="\.mcp\.McpForegroundService"[\s\S]*?</service>',
    ).firstMatch(manifest)?.group(0);
    expect(mcpService, isNotNull);
    expect(mcpService, contains('android:foregroundServiceType="specialUse"'));
    expect(mcpService, contains('android:stopWithTask="true"'));
    expect(mcpService, contains('android:exported="false"'));
    expect(
      mcpService,
      contains('android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE'),
    );

    final existingService = RegExp(
      r'<service\s+android:name="com\.pravera\.flutter_foreground_task\.service\.ForegroundService"[\s\S]*?/>',
    ).firstMatch(manifest)?.group(0);
    expect(
      existingService,
      contains('android:foregroundServiceType="dataSync"'),
    );
    expect(existingService, contains('android:stopWithTask="true"'));
  });

  test('Android MCP 服务不绑定空 Flutter 引擎且禁止系统粘性重启', () {
    final source = File(
      'android/app/src/main/kotlin/com/lancloud/lancloud/mcp/McpForegroundService.kt',
    ).readAsStringSync();

    expect(source, contains('START_NOT_STICKY'));
    expect(source, contains('onEngineWillDestroy'));
    expect(source, contains('removeEngineLifecycleListener'));
    expect(source, isNot(contains('FlutterEngine(')));
    expect(source, isNot(contains('NotificationButton')));
  });

  test('Android MCP 网络回调注册和注销完整，并复用本地网络权限通道', () {
    final activity = File(
      'android/app/src/main/kotlin/com/lancloud/lancloud/MainActivity.kt',
    ).readAsStringSync();

    expect(activity, contains('registerDefaultNetworkCallback'));
    expect(activity, contains('registerNetworkCallback'));
    expect(activity, contains('unregisterNetworkCallback'));
    expect(activity, contains('checkLocalNetworkPermission'));
    expect(activity, contains('ACCESS_LOCAL_NETWORK'));
  });
}
