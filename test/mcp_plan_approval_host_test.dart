import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/mcp_plan_approval_host.dart';
import 'package:material_ui/material_ui.dart';

import 'support/mcp_test_support.dart';

void main() {
  testWidgets('MCP 计划在应用内确认，拒绝和执行分别生效', (tester) async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    final reads = McpDriveService(gateway);
    var sequence = 0;
    final writes = McpDriveWriteService(
      gateway: gateway,
      reads: reads,
      planIdGenerator: () => 'plan_ui_${++sequence}',
    );
    addTearDown(writes.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mcpDriveWriteServiceProvider.overrideWithValue(writes)],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const McpPlanApprovalHost(
            child: Scaffold(body: SizedBox.expand()),
          ),
        ),
      ),
    );

    final rejected = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '新文件夹',
        ),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('确认整理网盘？'), findsOneWidget);
    expect(find.text('在“根目录”中新建文件夹“新文件夹”'), findsOneWidget);
    await tester.tap(find.text('拒绝'));
    await tester.pumpAndSettle();
    expect(writes.getPlan(rejected.id).status, McpDrivePlanStatus.rejected);
    expect(gateway.mutations, isEmpty);

    final approved = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '确认后的文件夹',
        ),
      ],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认执行'));
    await tester.pumpAndSettle();

    expect(writes.getPlan(approved.id).status, McpDrivePlanStatus.approved);
    final result = await writes.apply(approved.id);
    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.mutations, ['createFolder', '-1:确认后的文件夹:']);
  });
}
