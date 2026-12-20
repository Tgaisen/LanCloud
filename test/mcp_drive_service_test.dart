import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';

import 'support/mcp_test_support.dart';

void main() {
  late FakeMcpDriveGateway gateway;
  late McpDriveService service;

  setUp(() {
    gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(
          uid: 'private-10001',
          nickname: '主账号',
          username: 'owner',
        ),
        McpGatewayAccount(uid: 'private-10002', nickname: '', username: ''),
      ],
      activeUid: 'private-10001',
    );
    service = McpDriveService(gateway);
  });

  test('账号对外使用稳定临时标识且不泄漏原始 uid', () {
    final first = service.listAccounts();
    final second = service.listAccounts();

    expect(first, hasLength(2));
    expect(first[0].label, '主账号');
    expect(first[0].active, isTrue);
    expect(first[0].id, matches(RegExp(r'^acct_[0-9a-f]{16}$')));
    expect(first[0].id, second[0].id);
    expect(first[0].id, isNot(contains('private')));
    expect(first[1].label, '账号 2');
    expect(first[1].active, isFalse);
  });

  test('浏览目录分别返回文件夹分页和文件游标', () async {
    gateway.folders = (
      folders: [
        LzFolder(id: 'f1', name: '照片', desc: '旅行'),
        LzFolder(id: 'f2', name: '文档', desc: ''),
        LzFolder(id: 'f3', name: '归档', desc: ''),
      ],
      path: [PathNode(id: '-1', name: '根目录')],
    );
    gateway.filePages = [
      [
        LzFile(
          id: 'file-1',
          name: '说明.txt',
          time: '2026-12-20',
          size: '2 KB',
          hasPwd: true,
          hasDes: true,
        ),
      ],
      [LzFile(id: 'file-2', name: '第二页', time: '', size: '')],
    ];

    final result = await service.listItems(
      folderId: 'folder-a',
      folderOffset: 1,
      folderLimit: 1,
      filePage: 1,
    );

    expect(result.accountId, service.listAccounts().first.id);
    expect(result.folderId, 'folder-a');
    expect(result.path.single.name, '根目录');
    expect(result.folders.single.name, '文档');
    expect(result.nextFolderOffset, 2);
    expect(result.files.single.name, '说明.txt');
    expect(result.files.single.hasPassword, isTrue);
    expect(result.nextFilePage, 2);
    expect(gateway.folderRequests.single, ('private-10001', 'folder-a'));
    expect(gateway.filePageRequests.single, ('private-10001', 'folder-a', 1));
  });

  test('项目详情按类型解析并读取文件描述', () async {
    gateway.folders = (
      folders: [LzFolder(id: 'folder-1', name: '相册', desc: '家庭照片')],
      path: [PathNode(id: '-1', name: '根目录')],
    );
    gateway.files = [
      LzFile(
        id: 'file-1',
        name: '清单.txt',
        time: '昨天',
        size: '3 KB',
        hasDes: true,
      ),
    ];
    gateway.descriptions['file-1'] = '文件说明';

    final folder = await service.getItem(
      itemId: 'folder-1',
      kind: McpDriveItemKind.folder,
    );
    final file = await service.getItem(
      itemId: 'file-1',
      kind: McpDriveItemKind.file,
    );

    expect(folder.item.description, '家庭照片');
    expect(folder.parentPath.single.name, '根目录');
    expect(file.item.size, '3 KB');
    expect(file.item.description, '文件说明');
  });

  test('未知账号、越界分页和不存在项目返回稳定错误码', () async {
    await expectLater(
      service.listItems(accountId: 'acct_0000000000000000'),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'account_not_found',
        ),
      ),
    );
    await expectLater(
      service.listItems(folderLimit: 201),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'invalid_arguments',
        ),
      ),
    );
    await expectLater(
      service.getItem(itemId: 'missing', kind: McpDriveItemKind.folder),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'item_not_found',
        ),
      ),
    );
  });
}
