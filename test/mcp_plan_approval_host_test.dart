import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_plan_attention.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/mcp_plan_approval_host.dart';
import 'package:material_ui/material_ui.dart';

import 'support/mcp_test_support.dart';

import 'support/l10n_test_support.dart';

final class _FakeMcpPlanAttentionSink implements McpPlanAttentionSink {
  final List<McpDrivePlan> pendingPlans = [];
  final List<McpSensitiveRequest> pendingSensitive = [];
  int clearCalls = 0;

  @override
  Future<void> showMcpPlanPending(McpDrivePlan plan) async {
    pendingPlans.add(plan);
  }

  @override
  Future<void> showMcpSensitivePending(McpSensitiveRequest request) async {
    pendingSensitive.add(request);
  }

  @override
  Future<void> clearMcpPlanPending() async {
    clearCalls += 1;
  }
}

void main() {
  testWidgets('MCP 写入请求在应用内确认，拒绝和执行分别生效', (tester) async {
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
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    final attention = _FakeMcpPlanAttentionSink();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mcpDriveWriteServiceProvider.overrideWithValue(writes),
          mcpSensitiveAccessServiceProvider.overrideWithValue(sensitive),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: McpPlanApprovalHost(
            attentionSink: attention,
            child: const Scaffold(body: SizedBox.expand()),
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

    expect(attention.pendingPlans.single.id, rejected.id);
    expect(find.text(testL10n.mcpPlanApprovalTitle), findsOneWidget);
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialog.icon, isNull);
    expect(
      (dialog.title! as Align).alignment,
      AlignmentDirectional.centerStart,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byIcon(Icons.edit_note),
      ),
      findsNothing,
    );
    expect(
      find.text(testL10n.mcpPlanCreateFolder(testL10n.mcpRootFolder, '新文件夹')),
      findsOneWidget,
    );
    await tester.tap(find.text(testL10n.mcpPlanReject));
    await tester.pumpAndSettle();
    expect(attention.clearCalls, 1);
    expect(writes.getPlan(rejected.id).status, McpDrivePlanStatus.rejected);
    expect(gateway.mutations, isEmpty);

    gateway.foldersByFolder['3677350'] = (
      folders: const [],
      path: [
        PathNode(id: '3677349', name: '示例'),
        PathNode(id: '3677350', name: '新目录'),
      ],
    );
    gateway.filesByFolder['-1'] = [
      LzFile(id: '330094342', name: 'SHA256SUMS.txt', time: '', size: ''),
    ];
    final approved = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.moveFile,
          parentId: '-1',
          itemId: '330094342',
          targetFolderId: '3677350',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(attention.pendingPlans.map((plan) => plan.id), [
      rejected.id,
      approved.id,
    ]);
    expect(
      find.text(
        testL10n.mcpPlanMoveFile(
          'SHA256SUMS.txt',
          testL10n.mcpRootFolder,
          '${testL10n.mcpRootFolder}/示例/新目录',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        '${testL10n.mcpPlanFileId('330094342')} · '
        '${testL10n.mcpPlanTargetFolderId('3677350')}',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text(testL10n.mcpPlanApprove));
    await tester.pumpAndSettle();
    expect(attention.clearCalls, 2);

    expect(writes.getPlan(approved.id).status, McpDrivePlanStatus.approved);
    final result = await writes.apply(approved.id);
    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.mutations, ['moveFile', '330094342:3677350']);

    final passwordPlan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFilePassword,
          parentId: '-1',
          itemId: '330094342',
          password: 'a1b2',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        testL10n.mcpPlanUpdateFilePassword(
          '${testL10n.mcpRootFolder}/SHA256SUMS.txt',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        '${testL10n.mcpPlanFileId('330094342')}\n'
        '${testL10n.mcpPlanSetPassword('a1b2')}',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byIcon(app_icons.Icons.lock_outline),
      ),
      findsOneWidget,
    );
    expect(find.text(testL10n.mcpPlanMembershipHint), findsNothing);
    await tester.tap(find.text(testL10n.mcpPlanReject));
    await tester.pumpAndSettle();
    expect(writes.getPlan(passwordPlan.id).status, McpDrivePlanStatus.rejected);
    expect(gateway.mutations, ['moveFile', '330094342:3677350']);

    gateway.filesByFolder['-1'] = [
      LzFile(
        id: '330094342',
        name: 'SHA256SUMS.txt',
        time: '',
        size: '',
        hasPwd: true,
      ),
    ];
    final clearPasswordPlan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFilePassword,
          parentId: '-1',
          itemId: '330094342',
          password: '',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        testL10n.mcpPlanUpdateFilePassword(
          '${testL10n.mcpRootFolder}/SHA256SUMS.txt',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        '${testL10n.mcpPlanFileId('330094342')}\n'
        '${testL10n.mcpPlanClearPassword}',
      ),
      findsOneWidget,
    );
    expect(find.text(testL10n.mcpPlanMembershipHint), findsOneWidget);
    await tester.tap(find.text(testL10n.mcpPlanReject));
    await tester.pumpAndSettle();
    expect(
      writes.getPlan(clearPasswordPlan.id).status,
      McpDrivePlanStatus.rejected,
    );
    expect(gateway.mutations, ['moveFile', '330094342:3677350']);

    final renamePlan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: '330094342',
          newName: 'RENAMED.txt',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byIcon(app_icons.Icons.input_field),
      ),
      findsOneWidget,
    );
    expect(find.text(testL10n.mcpPlanMembershipHint), findsOneWidget);
    await tester.tap(find.text(testL10n.mcpPlanReject));
    await tester.pumpAndSettle();
    expect(writes.getPlan(renamePlan.id).status, McpDrivePlanStatus.rejected);
    expect(gateway.mutations, ['moveFile', '330094342:3677350']);
  });

  testWidgets('MCP 敏感读取也在应用内确认并通知', (tester) async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.files = [
      LzFile(id: 'file-1', name: '说明.txt', time: '', size: '1 KB'),
    ];
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(
      gateway: gateway,
      reads: reads,
      requestIdGenerator: () => 'req_ui_1',
    );
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    final attention = _FakeMcpPlanAttentionSink();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mcpDriveWriteServiceProvider.overrideWithValue(writes),
          mcpSensitiveAccessServiceProvider.overrideWithValue(sensitive),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: McpPlanApprovalHost(
            attentionSink: attention,
            child: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      ),
    );

    final rejected = await sensitive.prepare(
      kind: McpSensitiveRequestKind.downloadLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );
    await tester.pumpAndSettle();

    expect(attention.pendingSensitive.single.id, rejected.id);
    expect(find.text(testL10n.mcpSensitiveApprovalTitle), findsOneWidget);
    expect(find.text(testL10n.mcpSensitiveDownloadLinkAction), findsOneWidget);
    expect(
      find.textContaining(testL10n.mcpDownloadLinkApprovalWarning),
      findsOneWidget,
    );
    await tester.tap(find.text(testL10n.mcpPlanReject));
    await tester.pumpAndSettle();
    expect(
      sensitive.getRequest(rejected.id).status,
      McpSensitiveRequestStatus.rejected,
    );
    expect(attention.clearCalls, 1);

    final approved = await sensitive.prepare(
      kind: McpSensitiveRequestKind.shareLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );
    await tester.pumpAndSettle();
    expect(find.text(testL10n.mcpSensitiveShareLinkAction), findsOneWidget);
    await tester.tap(find.text(testL10n.mcpPlanApprove));
    await tester.pumpAndSettle();
    expect(
      sensitive.getRequest(approved.id).status,
      McpSensitiveRequestStatus.approved,
    );
    expect(attention.clearCalls, 2);
  });
}
