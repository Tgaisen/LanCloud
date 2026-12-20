import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_local_host.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/mcp_settings_page.dart';
import 'package:material_ui/material_ui.dart';

import 'support/mcp_test_support.dart';

void main() {
  testWidgets('MCP 设置页可启停本地服务并展示工具和审计入口', (tester) async {
    final hosts = <FakeMcpHost>[];
    final gateway = FakeMcpDriveGateway();
    final reads = McpDriveService(gateway);
    final controller = McpServerController(
      drive: reads,
      writes: McpDriveWriteService(gateway: gateway, reads: reads),
      preferences: MemoryMcpPreferencesStore(port: 19001),
      tokens: MemoryMcpTokenStore(),
      tokenGenerator: () => 'ui-test-token-012345678901234567890123456789',
      hostFactory:
          ({
            required port,
            required token,
            required drive,
            required writes,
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
    expect(find.text('list_accounts'), findsNothing);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.running);
    expect(find.text('http://127.0.0.1:19001/mcp'), findsOneWidget);
    expect(find.textContaining('list_accounts'), findsOneWidget);
    expect(hosts.single.started, isTrue);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(controller.status, McpServerStatus.stopped);
    expect(find.text('启动服务后显示'), findsOneWidget);
    expect(hosts.single.stopCalls, 1);
  });
}
