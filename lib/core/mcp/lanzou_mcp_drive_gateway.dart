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
  Future<McpFolderStats?> folderStats(String uid, String folderId) async {
    final stats = await _client(uid).folderStats(folderId);
    if (stats == null) return null;
    final size = stats.size.trim();
    return McpFolderStats(
      size: size.isEmpty ? null : size,
      fileCount: stats.count,
    );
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
        enforcePublicNetwork: true,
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

  @override
  Future<void> setFileDescription(
    String uid,
    String fileId,
    String description,
  ) => _client(uid).setDesc(fileId, description);

  @override
  Future<void> setFolderDescription(
    String uid,
    String folderId,
    String description,
  ) => _client(uid).setFolderDesc(folderId, description);

  @override
  Future<void> setFilePassword(String uid, String fileId, String password) =>
      _client(uid).setPasswd(fileId, password);

  @override
  Future<void> setFolderPassword(
    String uid,
    String folderId,
    String password,
  ) => _client(uid).setFolderPasswd(folderId, password);

  @override
  Future<ShareInfo> shareInfoOfItem(
    String uid, {
    required McpDriveItemKind kind,
    required String itemId,
  }) async {
    try {
      final client = _client(uid);
      return kind == McpDriveItemKind.file
          ? await client.shareInfoOfFile(itemId, withDetails: true)
          : await client.shareInfoOfFolder(itemId);
    } on LanzouException catch (error) {
      throw McpDriveException('share_info_failed', error.message);
    } catch (error) {
      throw McpDriveException('share_info_failed', '$error');
    }
  }

  @override
  Future<DirectFile> resolveDownloadLink(
    String uid, {
    required String fileId,
  }) async {
    try {
      final client = _client(uid);
      final share = await client.shareInfoOfFile(fileId, withDetails: false);
      if (share.url.trim().isEmpty) {
        throw const LanzouException(
          '无法获取该文件的分享信息',
          code: LanzouErrorCode.fileShareInfoFailed,
        );
      }
      return await client.resolveFileShare(share.url, pwd: share.pwd);
    } on McpDriveException {
      rethrow;
    } on NeedPasswordException {
      throw const McpDriveException('download_link_failed', '该文件需要提取码');
    } on WrongPasswordException {
      throw const McpDriveException('download_link_failed', '提取码无效');
    } on LanzouException catch (error) {
      throw McpDriveException('download_link_failed', error.message);
    } catch (error) {
      throw McpDriveException('download_link_failed', '$error');
    }
  }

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
      LanzouErrorCode.folderPasswordProtected => 'share_password_required',
      LanzouErrorCode.sharePageParseFailed ||
      LanzouErrorCode.resolveShareFailed => 'share_parse_failed',
      _ => 'upstream_failed',
    };
    return McpDriveException(code, error.message);
  }
  return McpDriveException('upstream_failed', '$error');
}
