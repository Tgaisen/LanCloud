import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_access_mode.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_local_host.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  McpServerController create({
    FakeMcpForegroundService? foregroundService,
    FakeMcpLanPermission? lanPermission,
    bool supportsLanAccess = true,
    Future<List<String>> Function()? lanAddressResolver,
  }) {
    return McpServerController(
      drive: drive,
      writes: writes,
      sensitive: sensitive,
      preferences: preferences,
      tokens: tokens,
      supportsLanAccess: supportsLanAccess,
      foregroundService: foregroundService,
      lanPermission: lanPermission,
      tokenGenerator: () => 'token-${++tokenSequence}'.padRight(40, 'x'),
      lanAddressResolver:
          lanAddressResolver ?? () async => const ['192.168.1.20'],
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
              writeMode: access.writeMode,
              allowedWriteOperations: access.allowedWriteOperations,
              shareLinkMode: access.shareLinkMode,
              downloadLinkMode: access.downloadLinkMode,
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
    expect(hosts.single.writeMode, McpAccessMode.forbidden);
    expect(hosts.single.allowedWriteOperations, allMcpDriveChangeKinds);
    expect(hosts.single.shareLinkMode, McpAccessMode.forbidden);
    expect(hosts.single.downloadLinkMode, McpAccessMode.forbidden);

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

  test('Android 前台服务与监听器同开后同关', () async {
    final foreground = FakeMcpForegroundService();
    controller.dispose();
    controller = create(foregroundService: foreground);

    await controller.setEnabled(true);

    expect(controller.status, McpServerStatus.running);
    expect(hosts.single.started, isTrue);
    expect(foreground.running, isTrue);
    expect(foreground.startCalls, 1);

    await controller.setEnabled(false);

    expect(controller.status, McpServerStatus.stopped);
    expect(hosts.single.started, isFalse);
    expect(hosts.single.stopCalls, 1);
    expect(foreground.running, isFalse);
    expect(foreground.stopCalls, 1);
    expect(preferences.enabled, isFalse);
  });

  test('Android 默认关闭，恢复时不请求权限也不启动监听器与前台服务', () async {
    final foreground = FakeMcpForegroundService();
    final lanPermission = FakeMcpLanPermission();
    controller.dispose();
    controller = create(
      foregroundService: foreground,
      lanPermission: lanPermission,
    );

    await controller.restore();

    expect(controller.enabled, isFalse);
    expect(controller.status, McpServerStatus.stopped);
    expect(foreground.permissionChecks, 0);
    expect(foreground.permissionRequests, 0);
    expect(foreground.startCalls, 0);
    expect(lanPermission.checks, 0);
    expect(lanPermission.requests, 0);
    expect(hosts, isEmpty);
  });

  test('Android 通知权限拒绝时不启动监听器，授权后重试恢复', () async {
    final foreground = FakeMcpForegroundService(permissionGranted: false);
    controller.dispose();
    controller = create(foregroundService: foreground);

    await controller.setEnabled(true);

    expect(foreground.permissionRequests, 1);
    expect(foreground.startCalls, 0);
    expect(hosts, isEmpty);
    expect(controller.enabled, isTrue);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.notificationPermission);
    expect(preferences.enabled, isTrue);

    foreground.grantOnRequest = true;
    await controller.retry();

    expect(foreground.permissionRequests, 2);
    expect(foreground.running, isTrue);
    expect(hosts.single.started, isTrue);
    expect(controller.status, McpServerStatus.running);
    expect(controller.error, isNull);
  });

  test('启动恢复不会主动弹通知权限，缺少权限时保持可见错误状态', () async {
    controller.dispose();
    preferences.enabled = true;
    tokens.value = 'persisted-token-012345678901234567890123456789';
    final foreground = FakeMcpForegroundService(permissionGranted: false);
    controller = create(foregroundService: foreground);

    await controller.restore();

    expect(foreground.permissionChecks, 1);
    expect(foreground.permissionRequests, 0);
    expect(hosts, isEmpty);
    expect(foreground.startCalls, 0);
    expect(controller.enabled, isTrue);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.notificationPermission);
  });

  test('前台服务启动失败会关闭已启动监听器并可重试', () async {
    final foreground = FakeMcpForegroundService()..failStart = true;
    controller.dispose();
    controller = create(foregroundService: foreground);

    await controller.setEnabled(true);

    expect(hosts.single.startCalls, 1);
    expect(hosts.single.stopCalls, 1);
    expect(hosts.single.started, isFalse);
    expect(foreground.running, isFalse);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.foregroundService);

    foreground.failStart = false;
    await controller.retry();

    expect(hosts, hasLength(2));
    expect(hosts.last.started, isTrue);
    expect(foreground.running, isTrue);
    expect(controller.status, McpServerStatus.running);
  });

  test('运行中轮换令牌会一起重建监听器与前台服务', () async {
    final foreground = FakeMcpForegroundService();
    controller.dispose();
    controller = create(foregroundService: foreground);
    await controller.setEnabled(true);
    final oldToken = controller.token;

    await controller.rotateToken();

    expect(oldToken, isNot(controller.token));
    expect(hosts, hasLength(2));
    expect(hosts.first.started, isFalse);
    expect(hosts.first.stopCalls, 1);
    expect(hosts.last.started, isTrue);
    expect(hosts.last.token, controller.token);
    expect(foreground.stopCalls, 1);
    expect(foreground.startCalls, 2);
    expect(foreground.running, isTrue);
    expect(tokens.value, controller.token);
    expect(controller.status, McpServerStatus.running);
  });

  test('回到前台发现通知权限撤销或服务消失时关闭监听器', () async {
    final foreground = FakeMcpForegroundService();
    controller.dispose();
    controller = create(foregroundService: foreground);
    await controller.setEnabled(true);

    foreground.permissionGranted = false;
    await controller.refreshForegroundState();

    expect(hosts.single.started, isFalse);
    expect(foreground.running, isFalse);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.notificationPermission);
    expect(controller.enabled, isTrue);

    foreground.grantOnRequest = true;
    await controller.retry();
    expect(controller.status, McpServerStatus.running);
    expect(hosts, hasLength(2));

    foreground.running = false;
    await controller.refreshForegroundState();
    expect(hosts.last.started, isFalse);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.foregroundService);
  });

  test('Android 复用局域网偏好，拒绝本地网络权限时不保存', () async {
    final foreground = FakeMcpForegroundService();
    final lanPermission = FakeMcpLanPermission(permissionGranted: false);
    controller.dispose();
    controller = create(
      foregroundService: foreground,
      lanPermission: lanPermission,
    );

    await controller.restore();
    expect(controller.supportsLanAccess, isTrue);
    expect(controller.allowLanAccess, isFalse);

    expect(await controller.setAllowLanAccess(true), isFalse);
    expect(lanPermission.requests, 1);
    expect(preferences.allowLanAccess, isFalse);
    expect(controller.allowLanAccess, isFalse);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.localNetworkPermission);

    lanPermission.grantOnRequest = true;
    expect(await controller.setAllowLanAccess(true), isTrue);
    expect(lanPermission.requests, 2);
    expect(preferences.allowLanAccess, isTrue);
    expect(controller.allowLanAccess, isTrue);
    expect(controller.status, McpServerStatus.stopped);

    await controller.setEnabled(true);

    expect(hosts.single.allowLanAccess, isTrue);
    expect(hosts.single.lanAddresses, ['192.168.1.20']);
    expect(foreground.allowLanAccess, isTrue);
    expect(controller.endpoints, [
      'http://192.168.1.20:19001/mcp',
      'http://127.0.0.1:19001/mcp',
    ]);
    expect(foreground.running, isTrue);
  });

  test('Android 启动恢复不会主动弹本地网络权限，授权重试后恢复局域网', () async {
    controller.dispose();
    preferences
      ..enabled = true
      ..allowLanAccess = true;
    tokens.value = 'persisted-token-012345678901234567890123456789';
    final foreground = FakeMcpForegroundService();
    final lanPermission = FakeMcpLanPermission(permissionGranted: false);
    controller = create(
      foregroundService: foreground,
      lanPermission: lanPermission,
    );

    await controller.restore();

    expect(lanPermission.checks, 1);
    expect(lanPermission.requests, 0);
    expect(hosts, isEmpty);
    expect(foreground.startCalls, 0);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.localNetworkPermission);

    lanPermission.grantOnRequest = true;
    await controller.retry();

    expect(lanPermission.requests, 1);
    expect(hosts.single.allowLanAccess, isTrue);
    expect(foreground.running, isTrue);
    expect(controller.status, McpServerStatus.running);
  });

  test('局域网运行时撤销本地网络权限会关闭监听器与前台服务', () async {
    final foreground = FakeMcpForegroundService();
    final lanPermission = FakeMcpLanPermission();
    controller.dispose();
    controller = create(
      foregroundService: foreground,
      lanPermission: lanPermission,
    );
    await controller.restore();
    expect(await controller.setAllowLanAccess(true), isTrue);
    await controller.setEnabled(true);

    lanPermission.permissionGranted = false;
    await controller.refreshForegroundState();

    expect(hosts.single.started, isFalse);
    expect(foreground.running, isFalse);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.localNetworkPermission);
    expect(controller.enabled, isTrue);
    expect(controller.allowLanAccess, isTrue);
  });

  test('局域网地址变化会重建监听器并刷新 Host 白名单', () async {
    var addresses = const ['192.168.1.20'];
    final foreground = FakeMcpForegroundService();
    final lanPermission = FakeMcpLanPermission();
    controller.dispose();
    controller = create(
      foregroundService: foreground,
      lanPermission: lanPermission,
      lanAddressResolver: () async => addresses,
    );
    await controller.restore();
    expect(await controller.setAllowLanAccess(true), isTrue);
    await controller.setEnabled(true);
    final token = controller.token;

    foreground.emitNetworkChanged();
    await pumpEventQueue();
    expect(hosts, hasLength(1));
    expect(foreground.startCalls, 1);

    addresses = const ['10.0.0.8'];
    foreground.emitNetworkChanged();
    await pumpEventQueue();

    expect(hosts, hasLength(2));
    expect(hosts.first.started, isFalse);
    expect(hosts.first.stopCalls, 1);
    expect(hosts.last.started, isTrue);
    expect(hosts.last.allowLanAccess, isTrue);
    expect(hosts.last.lanAddresses, ['10.0.0.8']);
    expect(hosts.last.token, token);
    expect(foreground.stopCalls, 1);
    expect(foreground.startCalls, 2);
    expect(foreground.running, isTrue);
    expect(controller.endpoints, [
      'http://10.0.0.8:19001/mcp',
      'http://127.0.0.1:19001/mcp',
    ]);
  });

  test('访问权限默认保守，运行中不可修改，关闭后保存并在下次启动生效', () async {
    await controller.restore();
    expect(controller.allowLanAccess, isFalse);
    expect(controller.writeMode, McpAccessMode.forbidden);
    expect(controller.shareLinkMode, McpAccessMode.forbidden);
    expect(controller.downloadLinkMode, McpAccessMode.forbidden);

    await controller.setEnabled(true);
    expect(await controller.setAllowLanAccess(true), isFalse);
    expect(await controller.setWriteMode(McpAccessMode.askEveryTime), isFalse);
    expect(
      await controller.setShareLinkMode(McpAccessMode.askEveryTime),
      isFalse,
    );
    expect(
      await controller.setDownloadLinkMode(McpAccessMode.allowed),
      isFalse,
    );
    expect(controller.allowLanAccess, isFalse);
    expect(controller.writeMode, McpAccessMode.forbidden);
    expect(controller.shareLinkMode, McpAccessMode.forbidden);
    expect(controller.downloadLinkMode, McpAccessMode.forbidden);
    expect(controller.canEditStoppedSettings, isFalse);

    await controller.setEnabled(false);
    expect(controller.canEditStoppedSettings, isTrue);
    expect(await controller.setAllowLanAccess(true), isTrue);
    expect(await controller.setWriteMode(McpAccessMode.allowed), isTrue);
    expect(
      await controller.setShareLinkMode(McpAccessMode.askEveryTime),
      isTrue,
    );
    expect(await controller.setDownloadLinkMode(McpAccessMode.allowed), isTrue);
    expect(preferences.allowLanAccess, isTrue);
    expect(preferences.writeMode, McpAccessMode.allowed);
    expect(preferences.shareLinkMode, McpAccessMode.askEveryTime);
    expect(preferences.downloadLinkMode, McpAccessMode.allowed);

    await controller.setEnabled(true);
    expect(controller.endpoint, 'http://192.168.1.20:19001/mcp');
    expect(controller.endpoints, [
      'http://192.168.1.20:19001/mcp',
      'http://127.0.0.1:19001/mcp',
    ]);
    expect(controller.toolCount, 10);
    expect(hosts.last.allowLanAccess, isTrue);
    expect(hosts.last.lanAddresses, ['192.168.1.20']);
    expect(hosts.last.writeMode, McpAccessMode.allowed);
    expect(hosts.last.shareLinkMode, McpAccessMode.askEveryTime);
    expect(hosts.last.downloadLinkMode, McpAccessMode.allowed);
  });

  test('禁止写入会使待确认写入请求失效', () async {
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
    expect(
      await localController.setWriteMode(McpAccessMode.askEveryTime),
      isTrue,
    );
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

    expect(await localController.setWriteMode(McpAccessMode.forbidden), isTrue);

    expect(localWrites.pendingConfirmation, isNull);
    expect(localWrites.getPlan(plan.id).status, McpDrivePlanStatus.rejected);
  });

  test('允许的写入操作默认全部，只在停止且写入非禁止时可修改', () async {
    await controller.restore();
    expect(controller.allowedWriteOperations, allMcpDriveChangeKinds);
    expect(
      await controller.setAllowedWriteOperations({
        McpDriveChangeKind.createFolder,
      }),
      isFalse,
    );
    expect(await controller.setWriteMode(McpAccessMode.askEveryTime), isTrue);
    expect(
      await controller.setAllowedWriteOperations(<McpDriveChangeKind>{}),
      isFalse,
    );

    await controller.setEnabled(true);
    expect(
      await controller.setAllowedWriteOperations({
        McpDriveChangeKind.createFolder,
      }),
      isFalse,
    );
    await controller.setEnabled(false);

    final subset = {
      McpDriveChangeKind.createFolder,
      McpDriveChangeKind.updateFolderPassword,
    };
    expect(await controller.setAllowedWriteOperations(subset), isTrue);
    expect(preferences.allowedWriteOperations, subset);
    expect(controller.allowedWriteOperations, subset);
    expect(controller.toolCount, 8);

    await controller.setEnabled(true);
    expect(hosts.last.writeMode, McpAccessMode.askEveryTime);
    expect(hosts.last.allowedWriteOperations, subset);
  });

  test('收窄允许的写入操作会使包含被禁用操作的待确认请求失效', () async {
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
      preferences: MemoryMcpPreferencesStore(port: 19005),
      tokens: MemoryMcpTokenStore(),
    );
    addTearDown(localController.dispose);
    await localController.restore();
    await localController.setWriteMode(McpAccessMode.askEveryTime);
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

    expect(
      await localController.setAllowedWriteOperations({
        McpDriveChangeKind.updateFolderPassword,
      }),
      isTrue,
    );

    expect(localWrites.pendingConfirmation, isNull);
    expect(localWrites.getPlan(plan.id).status, McpDrivePlanStatus.rejected);
  });

  test('允许的写入操作本地偏好缺省全选、保存子集、回退空值并迁移旧提取码权限', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPreferencesMcpServerStore();
    expect((await store.load()).allowedWriteOperations, allMcpDriveChangeKinds);

    final subset = {
      McpDriveChangeKind.createFolder,
      McpDriveChangeKind.updateFilePassword,
    };
    await store.setAllowedWriteOperations(subset);
    expect(
      (await SharedPreferencesMcpServerStore().load()).allowedWriteOperations,
      subset,
    );

    SharedPreferences.setMockInitialValues({
      'mcp_server_allowed_write_operations': <String>[],
    });
    expect((await store.load()).allowedWriteOperations, allMcpDriveChangeKinds);

    SharedPreferences.setMockInitialValues({
      'mcp_server_allowed_write_operations': <String>[
        'createFolder',
        'updateItemPassword',
      ],
    });
    expect((await store.load()).allowedWriteOperations, {
      McpDriveChangeKind.createFolder,
      McpDriveChangeKind.updateFilePassword,
      McpDriveChangeKind.updateFolderPassword,
    });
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
    expect(
      await localController.setShareLinkMode(McpAccessMode.askEveryTime),
      isTrue,
    );

    final request = await localSensitive.prepare(
      kind: McpSensitiveRequestKind.shareLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );
    expect(localSensitive.pendingConfirmation, isNotNull);

    expect(
      await localController.setShareLinkMode(McpAccessMode.forbidden),
      isTrue,
    );

    expect(localSensitive.pendingConfirmation, isNull);
    expect(
      localSensitive.getRequest(request.id).status,
      McpSensitiveRequestStatus.rejected,
    );
  });
}
