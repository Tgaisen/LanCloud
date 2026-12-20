import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
              readOnly: access.readOnly,
              requireWriteConfirmation: access.requireWriteConfirmation,
              allowShareLinkAccess: access.allowShareLinkAccess,
              allowDownloadLinkAccess: access.allowDownloadLinkAccess,
            );
            hosts.add(host);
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
    expect(find.text('访问权限'), findsOneWidget);
    expect(find.text('工具'), findsOneWidget);
    expect(find.text('工具列表'), findsOneWidget);
    expect(find.text('工具调用记录'), findsOneWidget);
    expect(find.text('暂无记录'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('访问权限')).dy,
      lessThan(tester.getTopLeft(find.text('工具')).dy),
    );
    expect(find.byIcon(app_icons.Icons.plug_connect), findsOneWidget);
    expect(find.text('list_accounts'), findsNothing);
    final enableTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '启用 MCP 服务'),
    );
    expect(enableTile.subtitle, isNull);
    expect(enableTile.onChanged, isNotNull);
    final allowLanTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '允许局域网访问'),
    );
    final readOnlyTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '只读模式'),
    );
    final confirmationTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '写入操作需二次确认'),
    );
    final shareLinkTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '允许读取分享链接'),
    );
    final downloadLinkTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '允许解析临时直链'),
    );
    expect(allowLanTile.value, isFalse);
    expect(readOnlyTile.value, isFalse);
    expect(confirmationTile.value, isTrue);
    expect(shareLinkTile.value, isFalse);
    expect(downloadLinkTile.value, isFalse);
    expect(allowLanTile.onChanged, isNotNull);
    expect(readOnlyTile.onChanged, isNotNull);
    expect(confirmationTile.onChanged, isNotNull);
    expect(shareLinkTile.onChanged, isNotNull);
    expect(downloadLinkTile.onChanged, isNotNull);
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
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text('工具列表'));
    await tester.pumpAndSettle();
    expect(find.byType(SheetNestedScrollView), findsOneWidget);
    expect(find.text('列出账号'), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, '列出账号')).leading,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('只读模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('只读模式'));
    await tester.pumpAndSettle();
    expect(controller.readOnly, isTrue);
    expect(find.text('6 个工具'), findsOneWidget);
    await tester.tap(find.text('工具列表'));
    await tester.pumpAndSettle();
    expect(find.textContaining('prepare_drive_plan'), findsNothing);
    expect(find.text('搜索网盘项目'), findsOneWidget);
    expect(find.text('解析公开分享链接'), findsOneWidget);
    expect(find.byType(SheetNestedScrollView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('只读模式'));
    await tester.pumpAndSettle();
    expect(controller.readOnly, isFalse);
    expect(find.text('9 个工具'), findsOneWidget);

    await tester.ensureVisible(
      find.widgetWithText(SwitchListTile, '启用 MCP 服务'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用 MCP 服务'));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.running);
    expect(find.text('http://127.0.0.1:19001/mcp'), findsOneWidget);
    expect(find.textContaining('list_accounts'), findsNothing);
    expect(hosts.single.started, isTrue);
    expect(hosts.single.allowLanAccess, isFalse);
    expect(hosts.single.readOnly, isFalse);
    expect(hosts.single.requireWriteConfirmation, isTrue);
    for (final title in [
      '允许局域网访问',
      '只读模式',
      '写入操作需二次确认',
      '允许读取分享链接',
      '允许解析临时直链',
    ]) {
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
            .onChanged,
        isNull,
        reason: title,
      );
    }
    final tokenBefore = controller.token;
    await tester.tap(find.text('访问令牌'));
    await tester.pumpAndSettle();
    expect(find.text('更换访问令牌'), findsOneWidget);
    await tester.tap(find.text('取消'));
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
    final copyY = tester.getTopLeft(find.text('复制连接配置')).dy;
    expect(copyY, greaterThan(portY));
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, '复制连接配置')).enabled,
      isTrue,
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
    expect(hosts.single.stopCalls, 1);
    for (final title in [
      '允许局域网访问',
      '只读模式',
      '写入操作需二次确认',
      '允许读取分享链接',
      '允许解析临时直链',
    ]) {
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
            .onChanged,
        isNotNull,
        reason: title,
      );
    }
  });

  testWidgets('工具列表底部弹窗在顶部继续下滑可关闭', (tester) async {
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
    );
    addTearDown(controller.dispose);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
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
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () => showMcpToolListSheet(context),
                  child: const Text('打开工具列表'),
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
  });
}
