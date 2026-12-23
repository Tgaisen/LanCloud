import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/mcp/lanzou_mcp_drive_gateway.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/upload_policy.dart';

final class _StubLanzouClient extends LanzouClient {
  _StubLanzouClient() : super(uid: 'stub');

  String level = '';
  @override
  LanzouUploadPolicy uploadPolicy = LanzouUploadPolicy.fallback;
  FolderShareDetail? folder;
  Object? folderError;
  DirectFile? file;
  Object? fileError;
  ShareInfo? accountShareInfo;
  Object? shareInfoError;
  ({String size, int count, String name, String desc, String url})?
  folderStatsResult;
  final List<String> shareInfoCalls = [];
  final List<String> folderStatsCalls = [];
  final List<String> fileDescriptions = [];
  final List<String> folderDescriptions = [];
  final List<String> filePasswords = [];
  final List<String> folderPasswords = [];
  final List<String> shareCalls = [];

  @override
  Future<
    ({
      String? nickname,
      String? username,
      String level,
      LanzouUploadPolicy uploadPolicy,
    })
  >
  fetchAccountInfo({bool refresh = false, CancelToken? cancelToken}) async => (
    nickname: null,
    username: null,
    level: level,
    uploadPolicy: uploadPolicy,
  );

  @override
  Future<({String size, int count, String name, String desc, String url})?>
  folderStats(String folderId, {CancelToken? cancelToken}) async {
    folderStatsCalls.add(folderId);
    return folderStatsResult;
  }

  @override
  Future<void> setDesc(
    String fileId,
    String desc, {
    CancelToken? cancelToken,
  }) async {
    fileDescriptions.add('$fileId:$desc');
  }

  @override
  Future<void> setFolderDesc(
    String folderId,
    String desc, {
    CancelToken? cancelToken,
  }) async {
    folderDescriptions.add('$folderId:$desc');
  }

  @override
  Future<void> setPasswd(
    String fileId,
    String pwd, {
    CancelToken? cancelToken,
  }) async {
    filePasswords.add('$fileId:$pwd');
  }

  @override
  Future<void> setFolderPasswd(
    String folderId,
    String pwd, {
    CancelToken? cancelToken,
  }) async {
    folderPasswords.add('$folderId:$pwd');
  }

  @override
  Future<ShareInfo> shareInfoOfFile(
    String fileId, {
    bool withDetails = true,
    CancelToken? cancelToken,
  }) async {
    shareInfoCalls.add('file:$fileId:$withDetails');
    final error = shareInfoError;
    if (error != null) throw error;
    return accountShareInfo ??
        ShareInfo(
          url: 'https://wwa.lanzoui.com/iaccount',
          pwd: '1234',
          isFile: true,
          name: '应用.apk',
        );
  }

  @override
  Future<ShareInfo> shareInfoOfFolder(
    String folderId, {
    CancelToken? cancelToken,
  }) async {
    shareInfoCalls.add('folder:$folderId');
    final error = shareInfoError;
    if (error != null) throw error;
    return accountShareInfo ??
        ShareInfo(
          url: 'https://wwa.lanzoui.com/baccount',
          pwd: '',
          isFile: false,
          name: '资料',
        );
  }

  @override
  Future<FolderShareDetail> resolveFolderShare(
    String shareUrl, {
    String pwd = '',
    CancelToken? cancelToken,
  }) async {
    shareCalls.add('folder:$shareUrl:$pwd');
    final error = folderError;
    if (error != null) throw error;
    return folder!;
  }

  @override
  Future<DirectFile> resolveFileShare(
    String shareUrl, {
    String pwd = '',
    bool withDescription = false,
    CancelToken? cancelToken,
  }) async {
    shareCalls.add('file:$shareUrl:$pwd:$withDescription');
    final error = fileError;
    if (error != null) throw error;
    return file!;
  }
}

void main() {
  test('账号能力优先使用最新等级，空值时回退到已保存等级', () async {
    final accountClient = _StubLanzouClient();
    final publicClient = _StubLanzouClient();
    final store = AccountStore()
      ..accounts = [Account(uid: 'uid-1', cookie: 'secret', level: '已保存会员')]
      ..activeUid = 'uid-1';
    final gateway = LanzouMcpDriveGateway(
      accountStore: store,
      clientRegistry: LanzouClientRegistry(
        factory: (uid) => uid == '0' ? publicClient : accountClient,
      ),
    );
    accountClient.uploadPolicy = const LanzouUploadPolicy(
      maxFileBytes: 209715200,
      allowedExtensions: {'zip', 'txt'},
    );

    final fallback = await gateway.accountInfo('uid-1');
    expect(fallback.level, '已保存会员');
    expect(fallback.uploadPolicy.maxFileBytes, 209715200);
    expect(fallback.uploadPolicy.allowedExtensions, {'zip', 'txt'});

    accountClient.level = '最新会员';
    final fresh = await gateway.accountInfo('uid-1');
    expect(fresh.level, '最新会员');
  });

  test('公开文件夹分享只返回元信息并丢弃内部文件与子目录链接', () async {
    final publicClient = _StubLanzouClient()
      ..folder = FolderShareDetail(
        name: '公开资料',
        desc: '共享说明',
        sharer: '发布者',
        files: [
          ShareFileItem(
            remoteId: 'remote-1',
            name: '示例.zip',
            time: '昨天',
            size: '10 MB',
            url: 'https://share-secret.invalid/file-1',
          ),
          ShareFileItem(
            remoteId: '-1',
            name: '已失效.apk',
            time: '',
            size: '',
            url: '',
            invalid: true,
          ),
        ],
        folders: [
          SubFolder(
            name: '子目录',
            desc: '目录说明',
            url: 'https://share-secret.invalid/folder-1',
          ),
        ],
        hasMore: true,
      );
    final store = AccountStore();
    final gateway = LanzouMcpDriveGateway(
      accountStore: store,
      clientRegistry: LanzouClientRegistry(factory: (_) => publicClient),
    );

    final result = await gateway.resolvePublicShare(
      url: 'https://wwa.lanzoui.com/b0abcdefghij',
      password: '1234',
    );

    expect(result.kind, McpPublicShareKind.folder);
    expect(result.name, '公开资料');
    expect(result.description, '共享说明');
    expect(result.sharer, '发布者');
    expect(result.files.map((file) => file.name), ['示例.zip', '已失效.apk']);
    expect(result.files.last.invalid, isTrue);
    expect(result.folders.single.name, '子目录');
    expect(result.folders.single.description, '目录说明');
    expect(result.hasMore, isTrue);
    expect(publicClient.shareCalls, [
      'folder:https://wwa.lanzoui.com/b0abcdefghij:1234',
    ]);
  });

  test('文件分享直接解析成功时只请求文件解析并丢弃临时直链', () async {
    final publicClient = _StubLanzouClient()
      ..folderError = const LanzouException(
        '分享页结构解析失败',
        code: LanzouErrorCode.sharePageParseFailed,
      )
      ..file = DirectFile(
        name: '应用.apk',
        url: 'https://direct-secret.invalid/file',
        size: '10 MB',
        time: '今天',
        desc: '新版说明',
        sharer: '发布者',
      );
    final gateway = LanzouMcpDriveGateway(
      accountStore: AccountStore(),
      clientRegistry: LanzouClientRegistry(factory: (_) => publicClient),
    );

    final result = await gateway.resolvePublicShare(
      url: 'https://wwa.lanzoui.com/iabc',
      password: '1234',
    );

    expect(result.kind, McpPublicShareKind.file);
    expect(result.name, '应用.apk');
    expect(result.size, '10 MB');
    expect(result.modifiedTime, '今天');
    expect(result.description, '新版说明');
    expect(result.sharer, '发布者');
    expect(result.files, isEmpty);
    expect(publicClient.shareCalls, [
      'file:https://wwa.lanzoui.com/iabc:1234:true',
    ]);
  });

  test('公开分享错误映射为稳定 MCP 错误码', () async {
    final cases =
        <({Object folderError, Object? fileError, String expectedCode})>[
          (
            folderError: const LanzouException('不应回退'),
            fileError: const NeedPasswordException(),
            expectedCode: 'share_password_required',
          ),
          (
            folderError: const LanzouException('不应回退'),
            fileError: const WrongPasswordException(),
            expectedCode: 'share_password_invalid',
          ),
          (
            fileError: const LanzouException(
              '文件不存在',
              code: LanzouErrorCode.fileShareUnavailable,
            ),
            folderError: const LanzouException(
              '文件夹不存在',
              code: LanzouErrorCode.folderShareUnavailable,
            ),
            expectedCode: 'share_unavailable',
          ),
          (
            fileError: const LanzouException(
              '解析分享详情失败',
              code: LanzouErrorCode.resolveShareFailed,
            ),
            folderError: const LanzouException(
              '分享页结构解析失败',
              code: LanzouErrorCode.sharePageParseFailed,
            ),
            expectedCode: 'share_parse_failed',
          ),
        ];

    for (final (index, testCase) in cases.indexed) {
      final publicClient = _StubLanzouClient()
        ..folderError = testCase.folderError
        ..fileError = testCase.fileError;
      final gateway = LanzouMcpDriveGateway(
        accountStore: AccountStore(),
        clientRegistry: LanzouClientRegistry(factory: (_) => publicClient),
      );
      await expectLater(
        gateway.resolvePublicShare(
          url: 'https://wwa.lanzoui.com/icase$index',
          password: '1234',
        ),
        throwsA(
          isA<McpDriveException>().having(
            (error) => error.code,
            'code',
            testCase.expectedCode,
          ),
        ),
        reason: testCase.expectedCode,
      );
    }
  });

  test('账号分享信息、临时直链、简介、访问密码修改和文件夹统计走对应客户端接口', () async {
    final accountClient = _StubLanzouClient()
      ..accountShareInfo = ShareInfo(
        url: 'https://wwa.lanzoui.com/iaccount',
        pwd: '1234',
        isFile: true,
        name: '应用.apk',
        desc: '公开说明',
      )
      ..file = DirectFile(
        name: '应用.apk',
        url: 'https://direct-secret.invalid/app.apk',
        size: '10 MB',
      )
      ..folderStatsResult = (
        size: '2.0 MB',
        count: 7,
        name: '资料',
        desc: '',
        url: '',
      );
    final store = AccountStore()
      ..accounts = [Account(uid: 'uid-1', cookie: 'secret')]
      ..activeUid = 'uid-1';
    final gateway = LanzouMcpDriveGateway(
      accountStore: store,
      clientRegistry: LanzouClientRegistry(factory: (_) => accountClient),
    );

    final share = await gateway.shareInfoOfItem(
      'uid-1',
      kind: McpDriveItemKind.file,
      itemId: 'file-1',
    );
    final direct = await gateway.resolveDownloadLink('uid-1', fileId: 'file-1');
    await gateway.setFileDescription('uid-1', 'file-1', '新简介');
    await gateway.setFolderDescription('uid-1', 'folder-1', '文件夹简介');
    await gateway.setFilePassword('uid-1', 'file-1', 'a1b2');
    await gateway.setFolderPassword('uid-1', 'folder-1', 'folder-code');
    final stats = await gateway.folderStats('uid-1', 'folder-1');

    expect(share.url, 'https://wwa.lanzoui.com/iaccount');
    expect(share.pwd, '1234');
    expect(direct.url, 'https://direct-secret.invalid/app.apk');
    expect(accountClient.shareInfoCalls, [
      'file:file-1:true',
      'file:file-1:false',
    ]);
    expect(accountClient.fileDescriptions, ['file-1:新简介']);
    expect(accountClient.folderDescriptions, ['folder-1:文件夹简介']);
    expect(accountClient.filePasswords, ['file-1:a1b2']);
    expect(accountClient.folderPasswords, ['folder-1:folder-code']);
    expect(stats?.size, '2.0 MB');
    expect(stats?.fileCount, 7);

    accountClient.folderStatsResult = (
      size: '',
      count: 0,
      name: '',
      desc: '',
      url: '',
    );
    final emptyStats = await gateway.folderStats('uid-1', 'folder-1');
    expect(emptyStats?.size, isNull);
    expect(emptyStats?.fileCount, 0);

    accountClient.folderStatsResult = null;
    expect(await gateway.folderStats('uid-1', 'folder-missing'), isNull);
    expect(accountClient.folderStatsCalls, [
      'folder-1',
      'folder-1',
      'folder-missing',
    ]);
  });
}
