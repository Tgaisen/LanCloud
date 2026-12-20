import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_local_host.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:lancloud/core/upload_policy.dart';

final class FakeMcpDriveGateway implements McpDriveGateway {
  FakeMcpDriveGateway({List<McpGatewayAccount>? accounts, this.activeUid})
    : accounts = accounts ?? const [];

  @override
  final List<McpGatewayAccount> accounts;

  @override
  String? activeUid;

  McpFolderSnapshot folders = (folders: const [], path: const []);
  List<LzFile> files = [];
  Map<String, McpFolderSnapshot> foldersByFolder = {};
  Map<String, List<LzFile>> filesByFolder = {};
  List<List<LzFile>> filePages = [];
  final Map<String, String> descriptions = {};
  final Map<String, McpGatewayAccountInfo> accountInfoByUid = {};
  McpGatewayAccountInfo defaultAccountInfo = const McpGatewayAccountInfo(
    level: '普',
    uploadPolicy: LanzouUploadPolicy.fallback,
  );
  final List<({String url, String password})> publicShareRequests = [];
  McpPublicShareInfo? publicShare;
  McpDriveException? publicShareError;
  final List<(String, String)> folderRequests = [];
  final List<(String, String, int)> filePageRequests = [];
  final List<(String, String)> fileRequests = [];
  final List<String> mutations = [];
  String? failMutation;
  String createdFolderId = 'created-folder';

  @override
  Future<McpFolderSnapshot> listFolders(String uid, String folderId) async {
    folderRequests.add((uid, folderId));
    return foldersByFolder[folderId] ?? folders;
  }

  @override
  Future<McpFilePageSnapshot> listFilesPage(
    String uid,
    String folderId,
    int page,
  ) async {
    filePageRequests.add((uid, folderId, page));
    if (filePages.isNotEmpty) {
      final index = page - 1;
      return (
        files: index >= 0 && index < filePages.length
            ? filePages[index]
            : const <LzFile>[],
        hasMore: index + 1 < filePages.length,
      );
    }
    return (files: files, hasMore: false);
  }

  @override
  Future<List<LzFile>> listFiles(String uid, String folderId) async {
    fileRequests.add((uid, folderId));
    return filesByFolder[folderId] ?? files;
  }

  @override
  Future<String> fileDescription(String uid, String fileId) async {
    final value = descriptions[fileId];
    if (value == null) throw StateError('missing description');
    return value;
  }

  @override
  Future<McpGatewayAccountInfo> accountInfo(String uid) async =>
      accountInfoByUid[uid] ?? defaultAccountInfo;

  @override
  Future<McpPublicShareInfo> resolvePublicShare({
    required String url,
    required String password,
  }) async {
    publicShareRequests.add((url: url, password: password));
    final error = publicShareError;
    if (error != null) throw error;
    return publicShare ??
        const McpPublicShareInfo(
          kind: McpPublicShareKind.file,
          name: '示例文件.zip',
          size: '1 MB',
        );
  }

  @override
  Future<String> createFolder(
    String uid,
    String parentId,
    String name, {
    required String description,
  }) async {
    _recordMutation('createFolder');
    mutations.add('$parentId:$name:$description');
    return createdFolderId;
  }

  @override
  Future<void> renameFolder(String uid, String folderId, String name) async {
    _recordMutation('renameFolder');
    mutations.add('$folderId:$name');
  }

  @override
  Future<void> renameFile(String uid, String fileId, String name) async {
    _recordMutation('renameFile');
    mutations.add('$fileId:$name');
  }

  @override
  Future<void> moveFile(
    String uid,
    String fileId,
    String targetFolderId,
  ) async {
    _recordMutation('moveFile');
    mutations.add('$fileId:$targetFolderId');
  }

  void _recordMutation(String name) {
    if (failMutation == name) throw StateError('mutation failed: $name');
    mutations.add(name);
  }
}

final class MemoryMcpPreferencesStore implements McpServerPreferencesStore {
  MemoryMcpPreferencesStore({
    bool enabled = false,
    int port = defaultMcpServerPort,
    bool allowLanAccess = false,
    bool readOnly = false,
    bool requireWriteConfirmation = true,
  }) : _enabled = enabled,
       _port = port,
       _allowLanAccess = allowLanAccess,
       _readOnly = readOnly,
       _requireWriteConfirmation = requireWriteConfirmation;

  bool _enabled;
  int _port;
  bool _allowLanAccess;
  bool _readOnly;
  bool _requireWriteConfirmation;

  bool get enabled => _enabled;

  int get port => _port;

  bool get allowLanAccess => _allowLanAccess;

  bool get readOnly => _readOnly;

  bool get requireWriteConfirmation => _requireWriteConfirmation;

  @override
  Future<McpServerPreferences> load() async => McpServerPreferences(
    enabled: _enabled,
    port: _port,
    allowLanAccess: _allowLanAccess,
    readOnly: _readOnly,
    requireWriteConfirmation: _requireWriteConfirmation,
  );

  @override
  Future<void> setEnabled(bool value) async {
    _enabled = value;
  }

  @override
  Future<void> setPort(int value) async {
    _port = value;
  }

  @override
  Future<void> setAllowLanAccess(bool value) async {
    _allowLanAccess = value;
  }

  @override
  Future<void> setReadOnly(bool value) async {
    _readOnly = value;
  }

  @override
  Future<void> setRequireWriteConfirmation(bool value) async {
    _requireWriteConfirmation = value;
  }
}

final class MemoryMcpTokenStore implements McpTokenStore {
  MemoryMcpTokenStore([this.value]);

  String? value;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
    writes += 1;
  }
}

final class FakeMcpHost implements McpLocalHost {
  FakeMcpHost({
    required this.requestedPort,
    required this.token,
    required this.onCall,
    this.allowLanAccess = false,
    this.lanAddresses = const [],
    this.readOnly = false,
    this.requireWriteConfirmation = true,
    this.failStart = false,
  });

  final int requestedPort;
  final String token;
  final void Function(McpToolInvocation invocation) onCall;
  final bool allowLanAccess;
  final List<String> lanAddresses;
  final bool readOnly;
  final bool requireWriteConfirmation;
  bool failStart;
  int startCalls = 0;
  int stopCalls = 0;
  bool started = false;

  @override
  int get port => requestedPort == 0 ? 43123 : requestedPort;

  @override
  Future<void> start() async {
    startCalls += 1;
    if (failStart) throw StateError('port unavailable');
    started = true;
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
    started = false;
  }
}
