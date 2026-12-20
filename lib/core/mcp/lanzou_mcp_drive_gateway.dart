import '../api/lanzou_client.dart';
import '../api/lanzou_client_registry.dart';
import '../api/models.dart';
import '../data/account_store.dart';
import 'mcp_drive_service.dart';

/// 把只读 MCP 能力接到蓝云现有账号与客户端实例。
final class LanzouMcpDriveGateway implements McpDriveGateway {
  LanzouMcpDriveGateway({
    required this.accountStore,
    required this.clientRegistry,
  });

  final AccountStore accountStore;
  final LanzouClientRegistry clientRegistry;

  @override
  List<McpGatewayAccount> get accounts => [
    for (final account in accountStore.accounts)
      McpGatewayAccount(
        uid: account.uid,
        nickname: account.nickname,
        username: account.username,
      ),
  ];

  @override
  String? get activeUid => accountStore.activeUid;

  @override
  Future<McpFolderSnapshot> listFolders(String uid, String folderId) async {
    final result = await _client(uid).listFolders(folderId);
    return (folders: result.folders, path: result.path);
  }

  @override
  Future<McpFilePageSnapshot> listFilesPage(
    String uid,
    String folderId,
    int page,
  ) async {
    final result = await _client(uid).listFilesPage(folderId, page);
    return (files: result.files, hasMore: result.hasMore);
  }

  @override
  Future<List<LzFile>> listFiles(String uid, String folderId) =>
      _client(uid).listFiles(folderId);

  @override
  Future<String> fileDescription(String uid, String fileId) =>
      _client(uid).fileDesc(fileId);

  @override
  Future<McpGatewayAccountInfo> accountInfo(String uid) async {
    final account = accountStore.byUid(uid);
    if (account == null) {
      throw const McpDriveException('account_not_found', 'MCP 账号已不存在');
    }
    final details = await _client(uid).fetchAccountInfo();
    final level = details.level.trim().isEmpty
        ? account.level
        : details.level.trim();
    return McpGatewayAccountInfo(
      level: level,
      uploadPolicy: details.uploadPolicy,
    );
  }

  @override
  Future<McpPublicShareInfo> resolvePublicShare({
    required String url,
    required String password,
  }) async {
    final client = clientRegistry.publicClient;
    try {
      try {
        final folder = await client.resolveFolderShare(url, pwd: password);
        return McpPublicShareInfo(
          kind: McpPublicShareKind.folder,
          name: folder.name,
          description: folder.desc,
          sharer: folder.sharer,
          files: [
            for (final file in folder.files)
              McpPublicShareFile(
                name: file.name,
                size: file.size,
                modifiedTime: file.time,
                invalid: file.invalid,
              ),
          ],
          folders: [
            for (final subFolder in folder.folders)
              McpPublicShareFolder(
                name: subFolder.name,
                description: subFolder.desc,
              ),
          ],
          hasMore: folder.hasMore,
        );
      } on NeedPasswordException {
        rethrow;
      } on WrongPasswordException {
        rethrow;
      } on LanzouException catch (error) {
        if (error.code != LanzouErrorCode.sharePageParseFailed &&
            error.code != LanzouErrorCode.folderShareUnavailable &&
            error.code != LanzouErrorCode.resolveShareFailed) {
          rethrow;
        }
      }

      // 文件夹解析失败时回退到文件分享解析；最终只保留页面元信息，
      // 丢弃 resolveFileShare 生成的临时直链，不能交给 MCP 客户端。
      final file = await client.resolveFileShare(
        url,
        pwd: password,
        withDescription: true,
      );
      return McpPublicShareInfo(
        kind: McpPublicShareKind.file,
        name: file.name,
        description: file.desc,
        sharer: file.sharer,
        size: file.size,
        modifiedTime: file.time,
      );
    } catch (error) {
      throw _publicShareException(error);
    }
  }

  @override
  Future<String> createFolder(
    String uid,
    String parentId,
    String name, {
    required String description,
  }) =>
      _client(uid)
          .mkdir(parentId, name, desc: description, reuseExisting: false);

  @override
  Future<void> renameFolder(String uid, String folderId, String name) =>
      _client(uid).renameFolder(folderId, name);

  @override
  Future<void> renameFile(String uid, String fileId, String name) =>
      _client(uid).setFileName(fileId, name);

  @override
  Future<void> moveFile(String uid, String fileId, String targetFolderId) =>
      _client(uid).moveFile(fileId, targetFolderId);

  LanzouClient _client(String uid) {
    final account = accountStore.byUid(uid);
    if (account == null) {
      throw StateError('MCP 账号已不存在');
    }
    return clientRegistry.clientFor(uid, cookie: account.cookie);
  }
}

McpDriveException _publicShareException(Object error) {
  if (error is NeedPasswordException) {
    return const McpDriveException('share_password_required', '该分享需要提取码。');
  }
  if (error is WrongPasswordException) {
    return const McpDriveException('share_password_invalid', '提取码错误。');
  }
  if (error is LanzouException) {
    final code = switch (error.code) {
      LanzouErrorCode.fileShareUnavailable ||
      LanzouErrorCode.folderShareUnavailable => 'share_unavailable',
      LanzouErrorCode.sharePageParseFailed ||
      LanzouErrorCode.resolveShareFailed => 'share_parse_failed',
      _ => 'upstream_failed',
    };
    return McpDriveException(code, error.message);
  }
  return McpDriveException('upstream_failed', '$error');
}
