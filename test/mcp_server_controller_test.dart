import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_local_host.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';

import 'support/mcp_test_support.dart';

void main() {
  late McpDriveService drive;
  late McpDriveWriteService writes;
  late McpSensitiveAccessService sensitive;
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
      sensitive: sensitive,
      preferences: preferences,
      tokens: tokens,
      tokenGenerator: () => 'token-${++tokenSequence}'.padRight(40, 'x'),
      lanAddressResolver: () async => const ['192.168.1.20'],
      hostFactory:
          ({
            required port,
            required token,
            required drive,
            required writes,
            required sensitive,
            required access,
            required language,
            required onCall,
          }) {
            final host = FakeMcpHost(
              requestedPort: port,
              token: token,
              onCall: onCall,
              allowLanAccess: access.allowLanAccess,
              lanAddresses: access.lanAddresses,
              readOnly: access.readOnly,
              requireWriteConfirmation: access.requireWriteConfirmation,
              allowShareLinkAccess: access.allowShareLinkAccess,
              allowDownloadLinkAccess: access.allowDownloadLinkAccess,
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
    sensitive = McpSensitiveAccessService(gateway: gateway, reads: drive);
    preferences = MemoryMcpPreferencesStore(port: 19001);
    tokens = MemoryMcpTokenStore();
    hosts = [];
    tokenSequence = 0;
    failNextStart = false;
    controller = create();
    addTearDown(() => controller.dispose());
    addTearDown(sensitive.dispose);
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
    expect(hosts.single.allowLanAccess, isFalse);
    expect(hosts.single.lanAddresses, isEmpty);
    expect(hosts.single.readOnly, isFalse);
    expect(hosts.single.requireWriteConfirmation, isTrue);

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

  test('访问权限默认保守，运行中不可修改，关闭后保存并在下次启动生效', () async {
    await controller.restore();
    expect(controller.allowLanAccess, isFalse);
    expect(controller.readOnly, isFalse);
    expect(controller.requireWriteConfirmation, isTrue);
    expect(controller.allowShareLinkAccess, isFalse);
    expect(controller.allowDownloadLinkAccess, isFalse);

    await controller.setEnabled(true);
    expect(await controller.setAllowLanAccess(true), isFalse);
    expect(await controller.setReadOnly(true), isFalse);
    expect(await controller.setRequireWriteConfirmation(false), isFalse);
    expect(await controller.setAllowShareLinkAccess(true), isFalse);
    expect(await controller.setAllowDownloadLinkAccess(true), isFalse);
    expect(controller.allowLanAccess, isFalse);
    expect(controller.readOnly, isFalse);
    expect(controller.requireWriteConfirmation, isTrue);
    expect(controller.allowShareLinkAccess, isFalse);
    expect(controller.allowDownloadLinkAccess, isFalse);
    expect(controller.canEditStoppedSettings, isFalse);

    await controller.setEnabled(false);
    expect(controller.canEditStoppedSettings, isTrue);
    expect(await controller.setAllowLanAccess(true), isTrue);
    expect(await controller.setReadOnly(true), isTrue);
    expect(await controller.setRequireWriteConfirmation(false), isTrue);
    expect(await controller.setAllowShareLinkAccess(true), isTrue);
    expect(await controller.setAllowDownloadLinkAccess(true), isTrue);
    expect(preferences.allowLanAccess, isTrue);
    expect(preferences.readOnly, isTrue);
    expect(preferences.requireWriteConfirmation, isFalse);
    expect(preferences.allowShareLinkAccess, isTrue);
    expect(preferences.allowDownloadLinkAccess, isTrue);

    await controller.setEnabled(true);
    expect(controller.endpoint, 'http://192.168.1.20:19001/mcp');
    expect(controller.endpoints, [
      'http://192.168.1.20:19001/mcp',
      'http://127.0.0.1:19001/mcp',
    ]);
    expect(controller.toolCount, 8);
    expect(hosts.last.allowLanAccess, isTrue);
    expect(hosts.last.lanAddresses, ['192.168.1.20']);
    expect(hosts.last.readOnly, isTrue);
    expect(hosts.last.requireWriteConfirmation, isFalse);
    expect(hosts.last.allowShareLinkAccess, isTrue);
    expect(hosts.last.allowDownloadLinkAccess, isTrue);
  });

  test('开启只读模式会使待确认计划失效', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    final localReads = McpDriveService(gateway);
    final localWrites = McpDriveWriteService(
      gateway: gateway,
      reads: localReads,
    );
    final localSensitive = McpSensitiveAccessService(
      gateway: gateway,
      reads: localReads,
    );
    addTearDown(localWrites.dispose);
    addTearDown(localSensitive.dispose);
    final localController = McpServerController(
      drive: localReads,
      writes: localWrites,
      sensitive: localSensitive,
      preferences: MemoryMcpPreferencesStore(port: 19003),
      tokens: MemoryMcpTokenStore(),
    );
    addTearDown(localController.dispose);
    await localController.restore();
    final plan = await localWrites.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '待确认文件夹',
        ),
      ],
    );
    expect(localWrites.pendingConfirmation, isNotNull);

    expect(await localController.setReadOnly(true), isTrue);

    expect(localWrites.pendingConfirmation, isNull);
    expect(localWrites.getPlan(plan.id).status, McpDrivePlanStatus.rejected);
  });

  test('关闭分享链或直链权限会使待确认的敏感请求失效', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.files = [
      LzFile(id: 'file-1', name: '说明.txt', time: '', size: '1 KB'),
    ];
    final localReads = McpDriveService(gateway);
    final localWrites = McpDriveWriteService(
      gateway: gateway,
      reads: localReads,
    );
    final localSensitive = McpSensitiveAccessService(
      gateway: gateway,
      reads: localReads,
    );
    addTearDown(localWrites.dispose);
    addTearDown(localSensitive.dispose);
    final localController = McpServerController(
      drive: localReads,
      writes: localWrites,
      sensitive: localSensitive,
      preferences: MemoryMcpPreferencesStore(port: 19004),
      tokens: MemoryMcpTokenStore(),
    );
    addTearDown(localController.dispose);
    await localController.restore();
    expect(await localController.setAllowShareLinkAccess(true), isTrue);

    final request = await localSensitive.prepare(
      kind: McpSensitiveRequestKind.shareLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );
    expect(localSensitive.pendingConfirmation, isNotNull);

    expect(await localController.setAllowShareLinkAccess(false), isTrue);

    expect(localSensitive.pendingConfirmation, isNull);
    expect(
      localSensitive.getRequest(request.id).status,
      McpSensitiveRequestStatus.rejected,
    );
  });
}
