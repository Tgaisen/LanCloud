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
