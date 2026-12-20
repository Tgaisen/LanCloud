import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_local_host.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';

import 'support/mcp_test_support.dart';

void main() {
  late McpDriveService drive;
  late McpDriveWriteService writes;
  late MemoryMcpPreferencesStore preferences;
  late MemoryMcpTokenStore tokens;
  late List<FakeMcpHost> hosts;
  late McpServerController controller;
  var tokenSequence = 0;
  var failNextStart = false;

  McpServerController create() {
    return McpServerController(
      drive: drive,
      writes: writes,
      preferences: preferences,
      tokens: tokens,
      tokenGenerator: () => 'token-${++tokenSequence}'.padRight(40, 'x'),
      hostFactory:
          ({
            required port,
            required token,
            required drive,
            required writes,
            required language,
            required onCall,
          }) {
            final host = FakeMcpHost(
              requestedPort: port,
              token: token,
              onCall: onCall,
              failStart: failNextStart,
            );
            hosts.add(host);
            return host;
          },
    );
  }

  setUp(() {
    final gateway = FakeMcpDriveGateway();
    drive = McpDriveService(gateway);
    writes = McpDriveWriteService(gateway: gateway, reads: drive);
    preferences = MemoryMcpPreferencesStore(port: 19001);
    tokens = MemoryMcpTokenStore();
    hosts = [];
    tokenSequence = 0;
    failNextStart = false;
    controller = create();
    addTearDown(() => controller.dispose());
  });

  test('启用时生成安全令牌、启动回环服务并记录工具调用', () async {
    await controller.restore();
    expect(controller.initialized, isTrue);
    expect(controller.status, McpServerStatus.stopped);

    await controller.setEnabled(true);

    expect(controller.enabled, isTrue);
    expect(controller.status, McpServerStatus.running);
    expect(controller.endpoint, 'http://127.0.0.1:19001/mcp');
    expect(preferences.enabled, isTrue);
    expect(controller.token.length, greaterThanOrEqualTo(32));
    expect(tokens.value, controller.token);
    expect(hosts, hasLength(1));
    expect(hosts.single.token, controller.token);
    expect(hosts.single.startCalls, 1);

    hosts.single.onCall(
      const McpToolInvocation(toolName: 'list_accounts', succeeded: true),
    );
    expect(controller.history.single.call.toolName, 'list_accounts');
    expect(controller.history.single.call.succeeded, isTrue);

    await controller.setEnabled(false);

    expect(controller.enabled, isFalse);
    expect(controller.status, McpServerStatus.stopped);
    expect(controller.endpoint, isNull);
    expect(hosts.single.stopCalls, 1);
    expect(preferences.enabled, isFalse);
  });

  test('启动失败保留启用偏好并可在条件恢复后重试', () async {
    failNextStart = true;
    await controller.setEnabled(true);

    expect(controller.enabled, isTrue);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.startFailed);
    expect(hosts.single.stopCalls, 1);

    failNextStart = false;
    await controller.retry();

    expect(controller.status, McpServerStatus.running);
    expect(controller.error, isNull);
    expect(hosts, hasLength(2));
    expect(hosts.last.started, isTrue);
  });

  test('运行中轮换令牌会拒绝旧令牌对应实例并重新启动', () async {
    await controller.setEnabled(true);
    final oldToken = controller.token;
    await controller.rotateToken();

    expect(hosts, hasLength(2));
    expect(hosts.first.token, oldToken);
    expect(hosts.first.stopCalls, 1);
    expect(hosts.last.token, isNot(oldToken));
    expect(hosts.last.started, isTrue);
    expect(tokens.value, controller.token);
    expect(tokens.writes, 2);
  });

  test('运行中不能改端口，关闭后修改会在下次启用时生效', () async {
    await controller.setEnabled(true);
    expect(await controller.setPort(19002), isFalse);
    expect(controller.configuredPort, 19001);

    await controller.setEnabled(false);
    expect(await controller.setPort(19002), isTrue);
    await controller.setEnabled(true);

    expect(controller.configuredPort, 19002);
    expect(controller.endpoint, 'http://127.0.0.1:19002/mcp');
  });

  test('默认关闭，记住启用选择并在下次启动恢复时自动开启', () async {
    controller.dispose();
    preferences = MemoryMcpPreferencesStore(enabled: true, port: 19001);
    tokens = MemoryMcpTokenStore(
      'persisted-token-012345678901234567890123456789',
    );
    hosts = [];
    controller = create();

    await controller.restore();

    expect(controller.enabled, isTrue);
    expect(controller.status, McpServerStatus.running);
    expect(controller.token, tokens.value);
    expect(hosts.single.started, isTrue);
  });
}
