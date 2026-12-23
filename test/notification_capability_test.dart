import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/core/notifications.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:lancloud/core/window_attention.dart';
import 'package:lancloud/l10n/app_localizations.dart';

final class _FakeWindowAttention implements WindowAttentionSink {
  int requests = 0;
  int stops = 0;

  @override
  void request() => requests += 1;

  @override
  void stop() => stops += 1;
}

void main() {
  group('NotificationService', () {
    test('应该按平台能力暴露静态通知支持', () {
      for (final (:name, :capabilities, :supported, :progressNotifications) in [
        (
          name: 'Android',
          capabilities: PlatformCapabilities.android,
          supported: true,
          progressNotifications: true,
        ),
        (
          name: 'Windows',
          capabilities: PlatformCapabilities.windows,
          supported: true,
          progressNotifications: false,
        ),
        (
          name: 'iOS',
          capabilities: PlatformCapabilities.ios,
          supported: false,
          progressNotifications: false,
        ),
        (
          name: 'macOS',
          capabilities: PlatformCapabilities.macOS,
          supported: false,
          progressNotifications: false,
        ),
        (
          name: 'Linux',
          capabilities: PlatformCapabilities.linux,
          supported: true,
          progressNotifications: false,
        ),
        (
          name: 'unknown',
          capabilities: PlatformCapabilities.unsupported,
          supported: false,
          progressNotifications: false,
        ),
      ]) {
        final service = NotificationService(capabilities: capabilities);
        expect(service.supported, supported, reason: name);
        expect(
          service.supportsProgressNotifications,
          progressNotifications,
          reason: name,
        );
        expect(
          service.shouldShowTransferTask(
            const TransferNotificationSnapshot(
              taskId: 'progress',
              name: 'file.zip',
              kind: TransferNotificationKind.download,
              state: TransferNotificationState.downloading,
              received: 1,
              total: 2,
            ),
          ),
          progressNotifications,
          reason: '$name progress',
        );
        expect(
          service.shouldShowTransferTask(
            const TransferNotificationSnapshot(
              taskId: 'done',
              name: 'file.zip',
              kind: TransferNotificationKind.download,
              state: TransferNotificationState.done,
              received: 2,
              total: 2,
            ),
          ),
          supported,
          reason: '$name terminal',
        );
      }
    });

    test('不支持的平台应该在接触插件前 fail closed', () async {
      final service = NotificationService(
        capabilities: PlatformCapabilities.ios,
      );

      await service.init(null);
      await service.consumeLaunchDetails();
      expect(service.ready, isFalse);
      expect(await service.hasPermission(), isFalse);
      expect(await service.requestPermission(), isFalse);

      service.showTransferTask(
        const TransferNotificationSnapshot(
          taskId: 'task',
          name: 'file.zip',
          kind: TransferNotificationKind.download,
          state: TransferNotificationState.downloading,
          received: 1,
          total: 2,
        ),
      );
      service.cancelTransferTask('task');
      await service.showFavoriteFolderUpdate(
        ref: 'https://share.example/folder',
        name: '收藏夹',
        time: '刚刚',
      );
      await service.showTransferTimeLimitWarning();
      await service.clearTransferTimeLimitWarning();
    });

    test('MCP 待确认提醒会请求并停止窗口注意', () async {
      final attention = _FakeWindowAttention();
      final service = NotificationService(
        capabilities: PlatformCapabilities.windows,
        windowAttention: attention,
      );
      final zh = lookupAppLocalizations(const Locale('zh'));
      expect(zh.mcpNotificationTitle, 'MCP 操作待确认');
      expect(zh.mcpPlanNotificationBody(2), '2 项写入操作等待确认，请在 10 分钟内打开应用处理');
      expect(zh.mcpShareLinkNotificationBody, '请求读取分享链接，请在 10 分钟内打开应用处理');
      expect(zh.mcpDownloadLinkNotificationBody, '请求解析临时下载直链，请在 10 分钟内打开应用处理');
      final plan = McpDrivePlan(
        id: 'plan_attention',
        accountId: 'acct_0123456789abcdef',
        accountLabel: '测试账号',
        status: McpDrivePlanStatus.pendingConfirmation,
        actions: const [
          McpDrivePlanAction(
            kind: McpDriveChangeKind.createFolder,
            parentId: '-1',
            parentPath: [],
            newName: '新文件夹',
          ),
        ],
        createdAt: DateTime.utc(2026, 12, 20, 12),
        expiresAt: DateTime.utc(2026, 12, 20, 12, 10),
      );

      await service.showMcpPlanPending(plan);
      await service.clearMcpPlanPending();

      await service.showMcpSensitivePending(
        McpSensitiveRequest(
          id: 'req_attention',
          kind: McpSensitiveRequestKind.downloadLink,
          status: McpSensitiveRequestStatus.pendingConfirmation,
          accountId: 'acct_0123456789abcdef',
          accountLabel: '测试账号',
          parentId: '-1',
          parentPath: const [],
          itemId: 'file-1',
          itemName: '示例文件.zip',
          itemKind: McpDriveItemKind.file,
          createdAt: DateTime.utc(2026, 12, 20, 12),
          expiresAt: DateTime.utc(2026, 12, 20, 12, 10),
        ),
      );
      await service.clearMcpPlanPending();

      expect(attention.requests, 2);
      expect(attention.stops, 2);
    });
  });
}
