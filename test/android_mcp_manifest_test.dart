import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android MCP 服务声明 specialUse、随任务停止且保留原前台任务声明', () {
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
    expect(existingService, isNot(contains('stopWithTask')));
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
}
