import '../api/lanzou_client.dart';
import '../api/lanzou_client_registry.dart';
import '../api/models.dart';
import '../data/account_store.dart';
import '../share_link_resolver.dart';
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
      final resolved = await resolveLanzouShareLink(
        client,
        url,
        pwd: password,
        withDescription: true,
      );
      return switch (resolved) {
        ResolvedLanzouFolderShare(:final folder) => McpPublicShareInfo(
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
        ),
        // 文件解析仍会生成临时直链来完成元信息校验，但模型只接收
        // 公开元信息，直链不能离开这一层。
        ResolvedLanzouFileShare(:final file) => McpPublicShareInfo(
          kind: McpPublicShareKind.file,
          name: file.name,
          description: file.desc,
          sharer: file.sharer,
          size: file.size,
          modifiedTime: file.time,
        ),
      };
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
