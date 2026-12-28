import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_access_mode.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_local_host.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/mcp_settings_page.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:material_ui/material_ui.dart';

import 'support/mcp_test_support.dart';

void main() {
  testWidgets('MCP 设置页可启停本地服务并展示工具和审计入口', (tester) async {
    final hosts = <FakeMcpHost>[];
    final gateway = FakeMcpDriveGateway();
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    final controller = McpServerController(
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      preferences: MemoryMcpPreferencesStore(port: 19001),
      tokens: MemoryMcpTokenStore(),
      tokenGenerator: () => 'ui-test-token-012345678901234567890123456789',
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
            );
            hosts.add(host);
            return host;
          },
    );
    addTearDown(controller.dispose);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add(
            (call.arguments as Map<Object?, Object?>)['text'] as String,
          );
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await controller.restore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mcpServerControllerProvider.overrideWithValue(controller)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: McpSettingsContent(),
            ),
          ),
        ),
      ),
    );

    expect(find.text('连接地址'), findsOneWidget);
    expect(find.text('启动服务后显示'), findsOneWidget);
    final stoppedEndpointTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '连接地址'),
    );
    expect((stoppedEndpointTile.subtitle! as Text).data, '启动服务后显示');
    expect(stoppedEndpointTile.enabled, isFalse);
    expect(stoppedEndpointTile.onTap, isNull);
    expect(stoppedEndpointTile.trailing, isNull);
    expect(find.text('访问权限'), findsOneWidget);
    expect(find.text('工具'), findsOneWidget);
    expect(find.text('工具列表'), findsOneWidget);
    expect(find.text('工具调用记录'), findsOneWidget);
    expect(find.text('暂无记录'), findsOneWidget);
    final serviceHint = find.byType(InfoHintCard);
    expect(serviceHint, findsOneWidget);
    final serviceHintRect = tester.getRect(serviceHint);
    // 页面容器直接提供 16dp 可见留白；上外边距同为 16dp。
    expect(serviceHintRect.left, closeTo(16, 0.01));
    expect(serviceHintRect.top, closeTo(serviceHintRect.left, 0.01));
    expect(
      tester.getRect(find.byType(SegmentedList).first).top -
          serviceHintRect.bottom,
      closeTo(16, 0.01),
    );
    expect(
      tester.getTopLeft(find.text('访问权限')).dy,
      lessThan(tester.getTopLeft(find.text('工具')).dy),
    );
    expect(find.byIcon(app_icons.Icons.electrical_services), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.lan), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, '工具列表'),
        matching: find.byIcon(app_icons.Icons.service_toolbox),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, '允许的写入操作'),
        matching: find.byIcon(app_icons.Icons.checklist),
      ),
      findsOneWidget,
    );
    expect(find.text('list_accounts'), findsNothing);
    final enableTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '启用 MCP 服务'),
    );
    expect(enableTile.subtitle, isNull);
    expect(enableTile.onChanged, isNotNull);
    final allowLanTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '允许局域网访问'),
    );
    expect(allowLanTile.value, isFalse);
    expect(allowLanTile.onChanged, isNotNull);
    expect((allowLanTile.subtitle! as Text).data, '允许局域网中的私有和链路本地地址');
    final stoppedTokenTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '访问令牌'),
    );
    expect((stoppedTokenTile.subtitle! as Text).data, '启用服务后生成');
    expect(stoppedTokenTile.trailing, isNull);
    expect(stoppedTokenTile.enabled, isFalse);
    expect(stoppedTokenTile.onTap, isNull);
    final stoppedRotateTileFinder = find.widgetWithText(ListTile, '更换访问令牌');
    final stoppedRotateTile = tester.widget<ListTile>(stoppedRotateTileFinder);
    expect(stoppedRotateTile.enabled, isFalse);
    expect(stoppedRotateTile.onTap, isNull);
    expect(
      find.descendant(
        of: stoppedRotateTileFinder,
        matching: find.byIcon(app_icons.Icons.lock_reset),
      ),
      findsOneWidget,
    );
    for (final title in ['网盘写入操作', '获取网盘分享链接', '获取文件下载直链']) {
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, title),
      );
      expect(tile.enabled, isTrue, reason: title);
      expect(tile.onTap, isNotNull, reason: title);
      expect((tile.subtitle! as Text).data, '禁止', reason: title);
    }
    final stoppedAllowedWritesTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '允许的写入操作'),
    );
    expect(find.text('允许的写入操作'), findsOneWidget);
    expect((stoppedAllowedWritesTile.subtitle! as Text).data, '8 个操作');
    expect(stoppedAllowedWritesTile.enabled, isFalse);
    expect(stoppedAllowedWritesTile.onTap, isNull);
    expect(find.text('5 个工具'), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, '工具调用记录')).trailing,
      isNull,
    );
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, '工具列表')).trailing,
      isNull,
    );

    await tester.ensureVisible(find.text('工具调用记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工具调用记录'));
    await tester.pumpAndSettle();
    expect(find.byType(EmptyHint), findsOneWidget);
    expect(find.text('本次运行还没有工具调用'), findsOneWidget);
    expect(find.text('仅显示本次运行中的调用记录'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(MeasuredSheet),
        matching: find.byType(InfoHintCard),
      ),
      findsNothing,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text('工具列表'));
    await tester.pumpAndSettle();
    expect(find.byType(SheetNestedScrollView), findsOneWidget);
    expect(find.text('当前显示 MCP 客户端允许进行的操作'), findsOneWidget);
    expect(
      tester.widget<SheetListGroup>(find.byType(SheetListGroup)).margin,
      SheetListGroup.endMargin,
    );
    final toolHintRect = tester.getRect(
      find.descendant(
        of: find.byType(MeasuredSheet),
        matching: find.byType(InfoHintCard),
      ),
    );
    final firstToolRect = tester.getRect(find.widgetWithText(ListTile, '列出账号'));
    expect(toolHintRect.left, closeTo(16, 0.01));
    expect(firstToolRect.left, closeTo(toolHintRect.left, 0.01));
    expect(firstToolRect.right, closeTo(toolHintRect.right, 0.01));
    expect(firstToolRect.top - toolHintRect.bottom, closeTo(16, 0.01));
    expect(find.text('列出账号'), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, '列出账号')).leading,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    Future<void> chooseAccessMode(String title, String option) async {
      await tester.ensureVisible(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(option),
        ),
      );
      await tester.pumpAndSettle();
    }

    await tester.ensureVisible(find.text('网盘写入操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网盘写入操作'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.text('允许创建网盘写入请求，包括新建/重命名文件夹、重命名/移动文件、修改简介及提取码'),
      findsOneWidget,
    );
    expect(find.text('允许'), findsOneWidget);
    expect(find.text('每次使用询问'), findsOneWidget);
    final allowedPick = tester.widget<M3ePickTile>(
      find.widgetWithText(M3ePickTile, '允许'),
    );
    final dialogScheme = Theme.of(tester.element(find.byType(AlertDialog)))
        .colorScheme;
    expect(allowedPick.titleColor, dialogScheme.error);
    expect(allowedPick.subtitle, 'MCP 客户端将能在已允许的写入操作范围内修改网盘内容，无需再次确认');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('每次使用询问'),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.writeMode, McpAccessMode.askEveryTime);
    expect(
      (tester
                  .widget<ListTile>(find.widgetWithText(ListTile, '网盘写入操作'))
                  .subtitle!
              as Text)
          .data,
      '每次使用询问',
    );
    expect(find.text('8 个工具'), findsOneWidget);

    final allowedWritesFinder = find.widgetWithText(ListTile, '允许的写入操作');
    var allowedWritesTile = tester.widget<ListTile>(allowedWritesFinder);
    expect((allowedWritesTile.subtitle! as Text).data, '8 个操作');
    expect(allowedWritesTile.enabled, isTrue);
    expect(allowedWritesTile.onTap, isNotNull);

    await tester.ensureVisible(allowedWritesFinder);
    await tester.pumpAndSettle();
    await tester.tap(allowedWritesFinder);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    const writeOperationLabels = [
      '新建文件夹',
      '重命名文件夹',
      '重命名文件',
      '移动文件',
      '修改文件简介',
      '修改文件夹简介',
      '修改文件提取码',
      '修改文件夹提取码',
    ];
    for (final label in writeOperationLabels) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    final confirmButton = find.widgetWithText(FilledButton, '确定');
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);
    for (final label in writeOperationLabels) {
      final option = find.widgetWithText(M3ePickTile, label);
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(
        tester.widget<M3ePickTile>(option).selected,
        isFalse,
        reason: label,
      );
    }
    expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(controller.allowedWriteOperations, hasLength(8));

    await tester.ensureVisible(allowedWritesFinder);
    await tester.pumpAndSettle();
    await tester.tap(allowedWritesFinder);
    await tester.pumpAndSettle();
    final renameFileOption = find.widgetWithText(M3ePickTile, '重命名文件');
    await tester.ensureVisible(renameFileOption);
    await tester.pumpAndSettle();
    await tester.tap(renameFileOption);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();
    expect(controller.allowedWriteOperations, hasLength(7));
    expect(
      controller.allowedWriteOperations,
      isNot(contains(McpDriveChangeKind.renameFile)),
    );
    allowedWritesTile = tester.widget<ListTile>(allowedWritesFinder);
    expect((allowedWritesTile.subtitle! as Text).data, '7 个操作');

    await chooseAccessMode('获取网盘分享链接', '每次使用询问');
    expect(controller.shareLinkMode, McpAccessMode.askEveryTime);
    await chooseAccessMode('获取文件下载直链', '允许');
    expect(controller.downloadLinkMode, McpAccessMode.allowed);
    expect(find.text('10 个工具'), findsOneWidget);

    await tester.ensureVisible(find.text('工具列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工具列表'));
    await tester.pumpAndSettle();
    expect(find.textContaining('prepare_drive_request'), findsOneWidget);
    expect(find.textContaining('get_share_link'), findsOneWidget);
    expect(find.textContaining('resolve_download_link'), findsOneWidget);
    expect(find.text('当前显示 MCP 客户端允许进行的操作'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.widgetWithText(SwitchListTile, '启用 MCP 服务'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用 MCP 服务'));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.running);
    expect(find.text('http://127.0.0.1:19001/mcp'), findsOneWidget);
    final runningEndpointTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '连接地址'),
    );
    expect(
      (runningEndpointTile.subtitle! as Text).data,
      'http://127.0.0.1:19001/mcp',
    );
    expect(runningEndpointTile.enabled, isTrue);
    expect(runningEndpointTile.onTap, isNotNull);
    expect(runningEndpointTile.trailing, isNull);
    expect(find.textContaining('list_accounts'), findsNothing);
    expect(hosts.single.started, isTrue);
    expect(hosts.single.allowLanAccess, isFalse);
    expect(hosts.single.writeMode, McpAccessMode.askEveryTime);
    expect(
      hosts.single.allowedWriteOperations,
      controller.allowedWriteOperations,
    );
    expect(hosts.single.shareLinkMode, McpAccessMode.askEveryTime);
    expect(hosts.single.downloadLinkMode, McpAccessMode.allowed);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '允许局域网访问'),
          )
          .onChanged,
      isNull,
    );
    for (final title in ['网盘写入操作', '获取网盘分享链接', '获取文件下载直链']) {
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, title),
      );
      expect(tile.enabled, isFalse, reason: title);
      expect(tile.onTap, isNull, reason: title);
    }
    final runningAllowedWritesTile = tester.widget<ListTile>(
      allowedWritesFinder,
    );
    expect(runningAllowedWritesTile.enabled, isFalse);
    expect(runningAllowedWritesTile.onTap, isNull);
    final tokenBefore = controller.token;
    expect(tokenBefore, isNotEmpty);
    final runningTokenTileFinder = find.widgetWithText(ListTile, '访问令牌');
    final runningTokenTile = tester.widget<ListTile>(runningTokenTileFinder);
    expect((runningTokenTile.subtitle! as Text).data, tokenBefore);
    expect(runningTokenTile.trailing, isNull);
    expect(
      find.descendant(
        of: runningTokenTileFinder,
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
    await tester.ensureVisible(runningTokenTileFinder);
    await tester.pumpAndSettle();
    await tester.tap(runningTokenTileFinder);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(clipboard.last, tokenBefore);

    final rotateTileFinder = find.widgetWithText(ListTile, '更换访问令牌');
    expect(tester.widget<ListTile>(rotateTileFinder).enabled, isTrue);
    expect(
      find.descendant(
        of: rotateTileFinder,
        matching: find.byIcon(app_icons.Icons.lock_reset),
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(rotateTileFinder);
    await tester.pumpAndSettle();
    await tester.tap(rotateTileFinder);
    await tester.pumpAndSettle();
    final rotateDialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: rotateDialog, matching: find.text('更换访问令牌')),
      findsOneWidget,
    );
    expect(find.text('更换后，使用旧令牌的客户端会立即断开；如果服务正在运行，会使用新令牌重新启动'), findsOneWidget);
    await tester.tap(
      find.descendant(of: rotateDialog, matching: find.text('取消')),
    );
    await tester.pumpAndSettle();
    expect(controller.token, tokenBefore);
    hosts.single.onCall(
      const McpToolInvocation(toolName: 'list_accounts', succeeded: true),
    );
    await tester.pump();
    expect(find.text('1 条记录'), findsOneWidget);

    final portTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '监听端口'),
    );
    expect(portTile.enabled, isFalse);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, '监听端口'),
        matching: find.byIcon(Icons.edit),
      ),
      findsNothing,
    );
    expect(find.textContaining('关闭服务后可修改'), findsNothing);
    final portY = tester.getTopLeft(find.text('监听端口')).dy;
    final tokenY = tester.getTopLeft(find.text('访问令牌')).dy;
    final rotateY = tester.getTopLeft(find.text('更换访问令牌')).dy;
    final copyY = tester.getTopLeft(find.text('复制连接配置')).dy;
    expect(tokenY, greaterThan(portY));
    expect(rotateY, greaterThan(tokenY));
    expect(copyY, greaterThan(rotateY));
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, '复制连接配置')).enabled,
      isTrue,
    );

    await tester.ensureVisible(find.text('连接地址'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '连接地址'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(clipboard.last, 'http://127.0.0.1:19001/mcp');

    await tester.ensureVisible(find.text('复制连接配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制连接配置'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(clipboard, hasLength(3));
    expect(clipboard[0], tokenBefore);
    expect(clipboard[1], 'http://127.0.0.1:19001/mcp');
    final singleConfig = jsonDecode(clipboard.last) as Map<String, Object?>;
    final singleServer =
        (singleConfig['mcpServers'] as Map<String, Object?>)['lancloud']
            as Map<String, Object?>;
    expect(singleServer['url'], 'http://127.0.0.1:19001/mcp');
    expect(
      (singleServer['headers'] as Map<String, Object?>)['Authorization'],
      'Bearer ${controller.token}',
    );

    await tester.ensureVisible(find.text('工具调用记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工具调用记录'));
    await tester.pumpAndSettle();
    expect(find.text('list_accounts'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.widgetWithText(SwitchListTile, '启用 MCP 服务'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用 MCP 服务'));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.stopped);
    expect(find.text('启动服务后显示'), findsOneWidget);
    final reStoppedEndpointTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '连接地址'),
    );
    expect((reStoppedEndpointTile.subtitle! as Text).data, '启动服务后显示');
    expect(reStoppedEndpointTile.enabled, isFalse);
    expect(reStoppedEndpointTile.onTap, isNull);
    expect(hosts.single.stopCalls, 1);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '允许局域网访问'),
          )
          .onChanged,
      isNotNull,
    );
    for (final title in ['网盘写入操作', '获取网盘分享链接', '获取文件下载直链']) {
      final tile = tester.widget<ListTile>(
        find.widgetWithText(ListTile, title),
      );
      expect(tile.enabled, isTrue, reason: title);
      expect(tile.onTap, isNotNull, reason: title);
    }
    final stoppedAllowedWritesAgain = tester.widget<ListTile>(
      allowedWritesFinder,
    );
    expect(stoppedAllowedWritesAgain.enabled, isTrue);
    expect(stoppedAllowedWritesAgain.onTap, isNotNull);
    expect((stoppedAllowedWritesAgain.subtitle! as Text).data, '7 个操作');

    final portTileFinder = find.widgetWithText(ListTile, '监听端口');
    await tester.ensureVisible(portTileFinder);
    await tester.pumpAndSettle();
    await tester.tap(portTileFinder);
    await tester.pumpAndSettle();
    expect(find.text('修改 MCP 监听端口'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).decoration!.border,
      isA<OutlineInputBorder>(),
    );
    expect(find.byIcon(app_icons.Icons.error), findsNothing);
    await tester.enterText(find.byType(TextField), '80');
    await tester.pump();
    expect(find.text('请输入 1024 到 65535 之间的端口'), findsOneWidget);
    final portErrorIcon = tester.widget<Icon>(
      find.byIcon(app_icons.Icons.error),
    );
    expect(
      portErrorIcon.color,
      Theme.of(tester.element(find.byType(AlertDialog))).colorScheme.error,
    );
    await tester.enterText(find.byType(TextField), '19001');
    await tester.pump();
    expect(find.byIcon(app_icons.Icons.error), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('MCP 工具列表与调用记录底部弹窗在顶部继续下滑可关闭', (tester) async {
    final gateway = FakeMcpDriveGateway();
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    late FakeMcpHost host;
    final controller = McpServerController(
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      preferences: MemoryMcpPreferencesStore(port: 19001),
      tokens: MemoryMcpTokenStore(),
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
            host = FakeMcpHost(
              requestedPort: port,
              token: token,
              onCall: onCall,
            );
            return host;
          },
    );
    addTearDown(controller.dispose);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await controller.restore();
    await controller.setEnabled(true);
    host.onCall(
      const McpToolInvocation(toolName: 'list_accounts', succeeded: true),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mcpServerControllerProvider.overrideWithValue(controller)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton(
                      onPressed: () => showMcpToolListSheet(context),
                      child: const Text('打开工具列表'),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () => showMcpCallHistorySheet(
                        context,
                        hasHistory: controller.history.isNotEmpty,
                      ),
                      child: const Text('打开调用记录'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开工具列表'));
    await tester.pumpAndSettle();
    expect(find.byType(SheetNestedScrollView), findsOneWidget);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MeasuredSheet)),
    );
    for (var i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.byType(MeasuredSheet), findsNothing);
    expect(find.text('打开工具列表'), findsOneWidget);

    await tester.tap(find.text('打开调用记录'));
    await tester.pumpAndSettle();
    expect(find.byType(SheetNestedScrollView), findsOneWidget);
    expect(find.text('仅显示本次运行中的调用记录'), findsOneWidget);
    expect(find.byType(InfoHintCard), findsOneWidget);
    expect(find.text('list_accounts'), findsOneWidget);
    final historyHintRect = tester.getRect(find.byType(InfoHintCard));
    final firstHistoryRect = tester.getRect(
      find.widgetWithText(ListTile, 'list_accounts'),
    );
    expect(historyHintRect.left, closeTo(16, 0.01));
    expect(firstHistoryRect.left, closeTo(historyHintRect.left, 0.01));
    expect(firstHistoryRect.right, closeTo(historyHintRect.right, 0.01));
    expect(firstHistoryRect.top - historyHintRect.bottom, closeTo(16, 0.01));
    expect(
      tester.getTopLeft(find.byType(InfoHintCard)).dy,
      lessThan(tester.getTopLeft(find.text('list_accounts')).dy),
    );
    expect(
      tester.widget<SheetListGroup>(find.byType(SheetListGroup)).margin,
      SheetListGroup.endMargin,
    );

    final historyGesture = await tester.startGesture(
      tester.getCenter(find.byType(MeasuredSheet)),
    );
    for (var i = 0; i < 20; i++) {
      await historyGesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await historyGesture.up();
    await tester.pumpAndSettle();

    expect(find.byType(MeasuredSheet), findsNothing);
    expect(find.text('打开调用记录'), findsOneWidget);
  });

  testWidgets('Android 设置页展示局域网开关、通知权限与前台服务错误', (tester) async {
    final gateway = FakeMcpDriveGateway();
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    final foreground = FakeMcpForegroundService(permissionGranted: false);
    final lanPermission = FakeMcpLanPermission();
    final hosts = <FakeMcpHost>[];
    final controller = McpServerController(
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      preferences: MemoryMcpPreferencesStore(port: 19002),
      tokens: MemoryMcpTokenStore(),
      foregroundService: foreground,
      lanPermission: lanPermission,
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
            );
            hosts.add(host);
            return host;
          },
    );
    addTearDown(controller.dispose);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 900);
    addTearDown(tester.view.reset);
    await controller.restore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mcpServerControllerProvider.overrideWithValue(controller)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: McpSettingsContent(),
            ),
          ),
        ),
      ),
    );

    expect(find.text('允许局域网访问'), findsOneWidget);
    expect(find.byIcon(app_icons.Icons.lan), findsOneWidget);
    expect(find.byType(InfoHintCard), findsOneWidget);
    expect(find.textContaining('Android 默认只监听 127.0.0.1'), findsNothing);
    expect(find.textContaining('adb forward tcp:19002'), findsNothing);

    await tester.tap(find.text('启用 MCP 服务'));
    await tester.pumpAndSettle();

    expect(foreground.permissionRequests, 1);
    expect(hosts, isEmpty);
    expect(controller.status, McpServerStatus.error);
    expect(controller.error, McpServerError.notificationPermission);
    expect(find.text('需要允许通知权限才能显示 MCP 前台服务通知，请在系统设置中允许后重试'), findsOneWidget);
    final hints = find.byType(InfoHintCard);
    expect(hints, findsNWidgets(2));
    final firstHintRect = tester.getRect(hints.at(0));
    final errorHintRect = tester.getRect(hints.at(1));
    expect(errorHintRect.top - firstHintRect.bottom, closeTo(16, 0.01));
    expect(
      tester.getRect(find.byType(SegmentedList).first).top -
          errorHintRect.bottom,
      closeTo(16, 0.01),
    );

    foreground.grantOnRequest = true;
    await tester.ensureVisible(find.text('重试启动'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试启动'));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.running);
    expect(foreground.running, isTrue);
    expect(hosts.single.started, isTrue);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '允许局域网访问'),
          )
          .onChanged,
      isNull,
    );

    foreground.running = false;
    await controller.refreshForegroundState();
    await tester.pumpAndSettle();
    expect(find.text('Android 前台服务未能保持运行，MCP 监听已关闭，请重试启动'), findsOneWidget);
    expect(find.text('允许局域网访问'), findsOneWidget);
  });

  testWidgets('Android 局域网开关复用现有设置并在授权后显示局域网地址', (tester) async {
    final gateway = FakeMcpDriveGateway();
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    final foreground = FakeMcpForegroundService();
    final lanPermission = FakeMcpLanPermission(permissionGranted: false);
    final hosts = <FakeMcpHost>[];
    final controller = McpServerController(
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      preferences: MemoryMcpPreferencesStore(port: 19003),
      tokens: MemoryMcpTokenStore(),
      foregroundService: foreground,
      lanPermission: lanPermission,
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
            );
            hosts.add(host);
            return host;
          },
    );
    addTearDown(controller.dispose);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add(
            (call.arguments as Map<Object?, Object?>)['text'] as String,
          );
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 900);
    addTearDown(tester.view.reset);
    await controller.restore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mcpServerControllerProvider.overrideWithValue(controller)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: McpSettingsContent(),
            ),
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('允许局域网访问'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '允许局域网访问'),
          )
          .value,
      isFalse,
    );

    await tester.tap(find.text('允许局域网访问'));
    await tester.pumpAndSettle();

    expect(lanPermission.requests, 1);
    expect(controller.allowLanAccess, isFalse);
    expect(controller.error, McpServerError.localNetworkPermission);
    expect(
      find.text('需要允许系统“本地网络”权限才能开放 Android 局域网访问，请在系统设置中允许后重试'),
      findsOneWidget,
    );

    lanPermission.grantOnRequest = true;
    await tester.ensureVisible(find.text('允许局域网访问'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('允许局域网访问'));
    await tester.pumpAndSettle();

    expect(lanPermission.requests, 2);
    expect(controller.allowLanAccess, isTrue);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, '允许局域网访问'),
          )
          .value,
      isTrue,
    );

    await tester.ensureVisible(find.text('启用 MCP 服务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用 MCP 服务'));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.running);
    expect(hosts.single.allowLanAccess, isTrue);
    expect(foreground.running, isTrue);
    final endpointTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '连接地址'),
    );
    expect((endpointTile.subtitle! as Text).data, '2 个地址');
    expect(endpointTile.enabled, isTrue);
    expect(endpointTile.onTap, isNotNull);
    expect(endpointTile.trailing, isNull);
    expect(find.text('http://127.0.0.1:19003/mcp'), findsNothing);
    expect(find.text('http://192.168.1.20:19003/mcp'), findsNothing);
    expect(find.text('2 个地址'), findsOneWidget);

    Future<void> openEndpointDialog() async {
      final endpointEntry = find.widgetWithText(ListTile, '连接地址');
      await tester.ensureVisible(endpointEntry);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: endpointEntry, matching: find.byTooltip('复制')),
        findsNothing,
      );
      await tester.tap(endpointEntry);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('连接地址')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.byType(DialogListGroup)),
        findsOneWidget,
      );
      final options = tester
          .widgetList<ListTile>(
            find.descendant(of: dialog, matching: find.byType(ListTile)),
          )
          .toList();
      expect(options, hasLength(2));
      expect(options.map((tile) => (tile.title! as Text).data), [
        'http://127.0.0.1:19003/mcp',
        'http://192.168.1.20:19003/mcp',
      ]);
      expect(options.map((tile) => (tile.subtitle! as Text).data), [
        '本机',
        '局域网',
      ]);
      expect(options.every((tile) => tile.trailing == null), isTrue);
      expect(
        find.descendant(
          of: dialog,
          matching: find.byIcon(app_icons.Icons.chevron_right),
        ),
        findsNothing,
      );
    }

    await openEndpointDialog();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('http://127.0.0.1:19003/mcp'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(clipboard, ['http://127.0.0.1:19003/mcp']);

    await openEndpointDialog();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('http://192.168.1.20:19003/mcp'),
      ),
    );
    await tester.pumpAndSettle();
    expect(clipboard.last, 'http://192.168.1.20:19003/mcp');

    await tester.ensureVisible(find.text('复制连接配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制连接配置'));
    await tester.pumpAndSettle();
    final configDialog = find.byType(AlertDialog);
    expect(configDialog, findsOneWidget);
    final configOptions = tester
        .widgetList<ListTile>(
          find.descendant(of: configDialog, matching: find.byType(ListTile)),
        )
        .toList();
    expect(configOptions.map((tile) => (tile.title! as Text).data), [
      'http://127.0.0.1:19003/mcp',
      'http://192.168.1.20:19003/mcp',
    ]);
    await tester.tap(
      find.descendant(
        of: configDialog,
        matching: find.text('http://192.168.1.20:19003/mcp'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final multiConfig = jsonDecode(clipboard.last) as Map<String, Object?>;
    final multiServer =
        (multiConfig['mcpServers'] as Map<String, Object?>)['lancloud']
            as Map<String, Object?>;
    expect(multiServer['url'], 'http://192.168.1.20:19003/mcp');
    expect(
      (multiServer['headers'] as Map<String, Object?>)['Authorization'],
      'Bearer ${controller.token}',
    );
  });
}
