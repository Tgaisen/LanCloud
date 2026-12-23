import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/upload_policy.dart';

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

  test('账号能力返回会员等级和上传策略且不泄漏原始 uid', () async {
    gateway.accountInfoByUid['private-10001'] = const McpGatewayAccountInfo(
      level: 'VIP',
      uploadPolicy: LanzouUploadPolicy(
        maxFileBytes: 300 * 1024 * 1024,
        allowedExtensions: {'zip', 'pdf'},
      ),
    );

    final vip = await service.getAccountInfo();

    expect(vip.id, service.listAccounts().first.id);
    expect(vip.id, isNot(contains('private')));
    expect(vip.label, '主账号');
    expect(vip.active, isTrue);
    expect(vip.level, 'VIP');
    expect(vip.isFreeTier, isFalse);
    expect(vip.maxUploadBytes, 300 * 1024 * 1024);
    expect(vip.maxUploadSize, '300 MB');
    expect(vip.allowedUploadExtensions, ['pdf', 'zip']);

    gateway.accountInfoByUid['private-10002'] = const McpGatewayAccountInfo(
      level: '',
      uploadPolicy: LanzouUploadPolicy.fallback,
    );
    final free = await service.getAccountInfo(
      accountId: service.listAccounts()[1].id,
    );
    expect(free.level, '普');
    expect(free.isFreeTier, isTrue);
    expect(free.active, isFalse);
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

  test('项目详情按类型解析，读取文件描述与非根文件夹统计', () async {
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
    gateway.folderStatsByFolder['folder-1'] = const McpFolderStats(
      size: '2.0 MB',
      fileCount: 7,
    );

    final folder = await service.getItem(
      itemId: 'folder-1',
      kind: McpDriveItemKind.folder,
    );
    final file = await service.getItem(
      itemId: 'file-1',
      kind: McpDriveItemKind.file,
    );

    expect(folder.item.description, '家庭照片');
    expect(folder.item.size, '2.0 MB');
    expect(folder.item.fileCount, 7);
    expect(folder.parentPath.single.name, '根目录');
    expect(file.item.size, '3 KB');
    expect(file.item.fileCount, isNull);
    expect(file.item.description, '文件说明');
    expect(gateway.folderStatsRequests, ['folder-1']);

    gateway.folderStatsError = Exception('stats unavailable');
    final fallback = await service.getItem(
      itemId: 'folder-1',
      kind: McpDriveItemKind.folder,
    );
    expect(fallback.item.description, '家庭照片');
    expect(fallback.item.size, isNull);
    expect(fallback.item.fileCount, isNull);
    expect(gateway.folderStatsRequests, ['folder-1', 'folder-1']);

    await expectLater(
      service.getItem(itemId: '-1', kind: McpDriveItemKind.folder),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'item_not_found',
        ),
      ),
    );
    expect(gateway.folderStatsRequests, hasLength(2));
  });

  test('搜索按层级广度优先返回完整路径并支持类型与数量限制', () async {
    gateway.foldersByFolder = {
      '-1': (
        folders: [LzFolder(id: 'folder-1', name: '项目文件夹', desc: '')],
        path: const [],
      ),
      'folder-1': (
        folders: [LzFolder(id: 'folder-2', name: '项目子目录', desc: '')],
        path: [PathNode(id: 'folder-1', name: '项目文件夹')],
      ),
      'folder-2': (
        folders: [LzFolder(id: 'folder-3', name: '更深目录', desc: '')],
        path: [
          PathNode(id: 'folder-1', name: '项目文件夹'),
          PathNode(id: 'folder-2', name: '项目子目录'),
        ],
      ),
    };
    gateway.filesByFolder = {
      '-1': [LzFile(id: 'file-1', name: '项目报告.pdf', time: '今天', size: '1 MB')],
      'folder-1': [
        LzFile(id: 'file-2', name: '项目清单.txt', time: '', size: '2 KB'),
      ],
      'folder-2': [
        LzFile(id: 'file-3', name: '项目深层说明.txt', time: '', size: '3 KB'),
      ],
    };

    final result = await service.searchItems(
      query: ' 项目 ',
      maxDepth: 1,
      maxFolders: 10,
      maxResults: 10,
    );

    expect(result.query, '项目');
    expect(result.scannedFolders, 2);
    expect(result.truncated, isFalse);
    expect(result.items.map((hit) => hit.item.name), [
      '项目文件夹',
      '项目报告.pdf',
      '项目子目录',
      '项目清单.txt',
    ]);
    expect(result.items.first.path.single.name, '项目文件夹');
    expect(result.items.last.parentId, 'folder-1');
    expect(result.items.last.parentPath.single.name, '项目文件夹');
    expect(result.items.last.path.map((node) => node.name), [
      '项目文件夹',
      '项目清单.txt',
    ]);

    gateway.fileRequests.clear();
    final foldersOnly = await service.searchItems(
      query: '项目',
      kind: McpSearchKind.folder,
      maxDepth: 0,
      maxFolders: 1,
      maxResults: 1,
    );
    expect(foldersOnly.items.single.item.kind, McpDriveItemKind.folder);
    expect(foldersOnly.items.single.item.name, '项目文件夹');
    expect(foldersOnly.truncated, isFalse);
    expect(foldersOnly.scannedFolders, 1);
    expect(gateway.fileRequests, isEmpty);

    final limited = await service.searchItems(
      query: '项目',
      maxDepth: 1,
      maxFolders: 1,
      maxResults: 10,
    );
    expect(limited.items, hasLength(2));
    expect(limited.truncated, isTrue);
    expect(limited.scannedFolders, 1);

    final capped = await service.searchItems(
      query: '项目',
      maxDepth: 1,
      maxFolders: 10,
      maxResults: 1,
    );
    expect(capped.items.single.item.name, '项目文件夹');
    expect(capped.truncated, isTrue);
  });

  test('公开分享链接仅接受蓝奏云域名且规范化后不暴露直链', () async {
    gateway.publicShare = const McpPublicShareInfo(
      kind: McpPublicShareKind.file,
      name: '示例.apk',
      description: '公开说明',
      sharer: '发布者',
      size: '10 MB',
      modifiedTime: '今天',
    );

    final result = await service.resolvePublicShare(
      url: ' http://WWW.LANZOUI.COM/iabc ',
      password: ' abcd ',
    );

    expect(result.kind, McpPublicShareKind.file);
    expect(result.name, '示例.apk');
    expect(result.description, '公开说明');
    expect(gateway.publicShareRequests.single, (
      url: 'https://www.lanzoui.com/iabc',
      password: 'abcd',
    ));
    for (final invalid in [
      'http://127.0.0.1/iabc',
      'https://lanzoui.com.evil.example/iabc',
      'https://user:pass@wwa.lanzoui.com/iabc',
      'https://wwa.lanzoui.com:8443/iabc',
      'https://wwa.lanzoui.com/',
      'ftp://wwa.lanzoui.com/iabc',
    ]) {
      await expectLater(
        service.resolvePublicShare(url: invalid),
        throwsA(
          isA<McpDriveException>().having(
            (error) => error.code,
            'code',
            'invalid_arguments',
          ),
        ),
        reason: invalid,
      );
    }
    gateway.publicShareError = const McpDriveException(
      'share_password_required',
      '需要提取码',
    );
    await expectLater(
      service.resolvePublicShare(url: 'https://wwa.lanzoui.com/iabc'),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'share_password_required',
        ),
      ),
    );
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
    await expectLater(
      service.searchItems(query: '   '),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'invalid_arguments',
        ),
      ),
    );
    await expectLater(
      service.searchItems(query: '测试', maxFolders: 101),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'invalid_arguments',
        ),
      ),
    );
  });
}
