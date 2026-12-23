import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';

import 'support/mcp_test_support.dart';

void main() {
  late FakeMcpDriveGateway gateway;
  late McpDriveService reads;
  late McpSensitiveAccessService service;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 12, 20, 12);
    gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.foldersByFolder = {
      '-1': (
        folders: [LzFolder(id: 'folder-1', name: '资料', desc: '')],
        path: const [],
      ),
      'folder-1': (
        folders: const [],
        path: [PathNode(id: 'folder-1', name: '资料')],
      ),
    };
    gateway.filesByFolder = {
      '-1': [LzFile(id: 'file-1', name: '说明.txt', time: '', size: '1 KB')],
      'folder-1': const [],
    };
    reads = McpDriveService(gateway);
    service = McpSensitiveAccessService(
      gateway: gateway,
      reads: reads,
      now: () => now,
      requestIdGenerator: () => 'req_test_1',
    );
    addTearDown(service.dispose);
  });

  test('分享链接请求确认后一次性返回结果，不把结果保存在请求状态中', () async {
    gateway.shareInfo = ShareInfo(
      url: 'https://wwa.lanzoui.com/iaccountshare',
      pwd: '1234',
      isFile: true,
      name: '说明.txt',
      desc: '公开说明',
    );
    final request = await service.prepare(
      kind: McpSensitiveRequestKind.shareLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );

    expect(request.status, McpSensitiveRequestStatus.pendingConfirmation);
    expect(request.accountLabel, '测试账号');
    expect(request.itemName, '说明.txt');
    expect(request.itemPath.single.name, '说明.txt');
    expect(request.expiresAt, now.add(const Duration(minutes: 10)));

    expect(service.approve(request.id), isTrue);
    expect(service.currentRequest?.status, McpSensitiveRequestStatus.approved);
    final payload = await service.resolve(request.id);

    expect(payload.shareInfo?.url, 'https://wwa.lanzoui.com/iaccountshare');
    expect(payload.shareInfo?.pwd, '1234');
    expect(gateway.shareInfoRequests.single, (McpDriveItemKind.file, 'file-1'));
    expect(service.currentRequest?.status, McpSensitiveRequestStatus.completed);
    await expectLater(
      service.resolve(request.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'request_finished',
        ),
      ),
    );
  });

  test('直链请求仅允许文件，拒绝后不会调用网关', () async {
    await expectLater(
      service.prepare(
        kind: McpSensitiveRequestKind.downloadLink,
        itemId: 'folder-1',
        itemKind: McpDriveItemKind.folder,
      ),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'invalid_arguments',
        ),
      ),
    );

    final request = await service.prepare(
      kind: McpSensitiveRequestKind.downloadLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );
    expect(service.reject(request.id), isTrue);
    await expectLater(
      service.resolve(request.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'approval_rejected',
        ),
      ),
    );
    expect(gateway.downloadLinkRequests, isEmpty);
  });

  test('临时直链请求批准后只返回一次短时结果', () async {
    final request = await service.prepare(
      kind: McpSensitiveRequestKind.downloadLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );

    expect(service.approve(request.id), isTrue);
    final payload = await service.resolve(request.id);

    expect(payload.directFile?.url, 'https://download-secret.invalid/file');
    expect(gateway.downloadLinkRequests, ['file-1']);
    expect(payload.shareInfo, isNull);
  });

  test('敏感请求超过待确认或批准有效期后失效', () async {
    final pending = await service.prepare(
      kind: McpSensitiveRequestKind.shareLink,
      itemId: 'file-1',
      itemKind: McpDriveItemKind.file,
    );
    now = now.add(const Duration(minutes: 11));
    expect(
      service.getRequest(pending.id).status,
      McpSensitiveRequestStatus.expired,
    );
    await expectLater(
      service.resolve(pending.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'approval_expired',
        ),
      ),
    );
  });
}
