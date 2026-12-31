import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_access_mode.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_foreground_service.dart';
import 'package:lancloud/core/mcp/mcp_lan_permission.dart';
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
  final Map<String, McpFolderStats> folderStatsByFolder = {};
  final List<String> folderStatsRequests = [];
  Object? folderStatsError;
  ShareInfo? shareInfo;
  McpDriveException? shareInfoError;
  final List<(McpDriveItemKind, String)> shareInfoRequests = [];
  DirectFile directFile = DirectFile(
    name: '示例文件.zip',
    url: 'https://download-secret.invalid/file',
    size: '10 MB',
    // l10n-ignore: MCP 测试夹具的固定时间
    time: '今天',
  );
  McpDriveException? downloadLinkError;
  final List<String> downloadLinkRequests = [];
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
  Future<McpFolderStats?> folderStats(String uid, String folderId) async {
    folderStatsRequests.add(folderId);
    final error = folderStatsError;
    if (error != null) throw error;
    return folderStatsByFolder[folderId];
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

  @override
  Future<void> setFileDescription(
    String uid,
    String fileId,
    String description,
  ) async {
    _recordMutation('setFileDescription');
    mutations.add('$fileId:$description');
    descriptions[fileId] = description;
  }

  @override
  Future<void> setFolderDescription(
    String uid,
    String folderId,
    String description,
  ) async {
    _recordMutation('setFolderDescription');
    mutations.add('$folderId:$description');
    folders = (
      folders: _replaceFolderDescription(
        folders.folders,
        folderId,
        description,
      ),
      path: folders.path,
    );
    foldersByFolder = {
      for (final entry in foldersByFolder.entries)
        entry.key: (
          folders: _replaceFolderDescription(
            entry.value.folders,
            folderId,
            description,
          ),
          path: entry.value.path,
        ),
    };
  }

  @override
  Future<void> setFilePassword(
    String uid,
    String fileId,
    String password,
  ) async {
    _recordMutation('setFilePassword');
    mutations.add('$fileId:$password');
    final hasPwd = password.isNotEmpty;
    files = _replaceFilePassword(files, fileId, hasPwd);
    filesByFolder = {
      for (final entry in filesByFolder.entries)
        entry.key: _replaceFilePassword(entry.value, fileId, hasPwd),
    };
  }

  @override
  Future<void> setFolderPassword(
    String uid,
    String folderId,
    String password,
  ) async {
    _recordMutation('setFolderPassword');
    mutations.add('$folderId:$password');
    final hasPwd = password.isNotEmpty;
    folders = (
      folders: _replaceFolderPassword(folders.folders, folderId, hasPwd),
      path: folders.path,
    );
    foldersByFolder = {
      for (final entry in foldersByFolder.entries)
        entry.key: (
          folders: _replaceFolderPassword(
            entry.value.folders,
            folderId,
            hasPwd,
          ),
          path: entry.value.path,
        ),
    };
  }

  @override
  Future<ShareInfo> shareInfoOfItem(
    String uid, {
    required McpDriveItemKind kind,
    required String itemId,
  }) async {
    shareInfoRequests.add((kind, itemId));
    final error = shareInfoError;
    if (error != null) throw error;
    return shareInfo ??
        ShareInfo(
          url: 'https://wwa.lanzoui.com/iaccountshare',
          pwd: '',
          isFile: kind == McpDriveItemKind.file,
          name: '示例分享',
        );
  }

  @override
  Future<DirectFile> resolveDownloadLink(
    String uid, {
    required String fileId,
  }) async {
    downloadLinkRequests.add(fileId);
    final error = downloadLinkError;
    if (error != null) throw error;
    return directFile;
  }

  void _recordMutation(String name) {
    if (failMutation == name) throw StateError('mutation failed: $name');
    mutations.add(name);
  }

  List<LzFolder> _replaceFolderDescription(
    List<LzFolder> folders,
    String folderId,
    String description,
  ) => [
    for (final folder in folders)
      if (folder.id == folderId)
        LzFolder(
          id: folder.id,
          name: folder.name,
          desc: description,
          hasPwd: folder.hasPwd,
        )
      else
        folder,
  ];

  List<LzFile> _replaceFilePassword(
    List<LzFile> files,
    String fileId,
    bool hasPwd,
  ) => [
    for (final file in files)
      if (file.id == fileId)
        LzFile(
          id: file.id,
          name: file.name,
          time: file.time,
          size: file.size,
          downs: file.downs,
          hasPwd: hasPwd,
          hasDes: file.hasDes,
        )
      else
        file,
  ];

  List<LzFolder> _replaceFolderPassword(
    List<LzFolder> folders,
    String folderId,
    bool hasPwd,
  ) => [
    for (final folder in folders)
      if (folder.id == folderId)
        LzFolder(
          id: folder.id,
          name: folder.name,
          desc: folder.desc,
          hasPwd: hasPwd,
        )
      else
        folder,
  ];
}

final class MemoryMcpPreferencesStore implements McpServerPreferencesStore {
  MemoryMcpPreferencesStore({
    this.enabled = false,
    this.port = defaultMcpServerPort,
    this.allowLanAccess = false,
    this.writeMode = McpAccessMode.forbidden,
    this.allowedWriteOperations = allMcpDriveChangeKinds,
    this.shareLinkMode = McpAccessMode.forbidden,
    this.downloadLinkMode = McpAccessMode.forbidden,
  });

  bool enabled;
  int port;
  bool allowLanAccess;
  McpAccessMode writeMode;
  Set<McpDriveChangeKind> allowedWriteOperations;
  McpAccessMode shareLinkMode;
  McpAccessMode downloadLinkMode;

  @override
  Future<McpServerPreferences> load() async => McpServerPreferences(
    enabled: enabled,
    port: port,
    allowLanAccess: allowLanAccess,
    writeMode: writeMode,
    allowedWriteOperations: allowedWriteOperations,
    shareLinkMode: shareLinkMode,
    downloadLinkMode: downloadLinkMode,
  );

  @override
  Future<void> setEnabled(bool value) async {
    enabled = value;
  }

  @override
  Future<void> setPort(int value) async {
    port = value;
  }

  @override
  Future<void> setAllowLanAccess(bool value) async {
    allowLanAccess = value;
  }

  @override
  Future<void> setWriteMode(McpAccessMode value) async {
    writeMode = value;
  }

  @override
  Future<void> setAllowedWriteOperations(Set<McpDriveChangeKind> value) async {
    allowedWriteOperations = Set.unmodifiable(value);
  }

  @override
  Future<void> setShareLinkMode(McpAccessMode value) async {
    shareLinkMode = value;
  }

  @override
  Future<void> setDownloadLinkMode(McpAccessMode value) async {
    downloadLinkMode = value;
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
    this.writeMode = McpAccessMode.forbidden,
    this.allowedWriteOperations = allMcpDriveChangeKinds,
    this.shareLinkMode = McpAccessMode.forbidden,
    this.downloadLinkMode = McpAccessMode.forbidden,
    this.failStart = false,
  });

  final int requestedPort;
  final String token;
  final void Function(McpToolInvocation invocation) onCall;
  final bool allowLanAccess;
  final List<String> lanAddresses;
  final McpAccessMode writeMode;
  final Set<McpDriveChangeKind> allowedWriteOperations;
  final McpAccessMode shareLinkMode;
  final McpAccessMode downloadLinkMode;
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

final class FakeMcpForegroundService implements McpForegroundService {
  FakeMcpForegroundService({
    this.permissionGranted = true,
    this.running = false,
  });

  bool permissionGranted;
  bool grantOnRequest = false;
  bool running;
  bool failStart = false;
  bool failStop = false;
  McpForegroundServiceFailure startFailure =
      McpForegroundServiceFailure.unavailable;
  int permissionChecks = 0;
  int permissionRequests = 0;
  int startCalls = 0;
  int stopCalls = 0;
  int networkListenerSets = 0;
  bool allowLanAccess = false;
  void Function()? _networkListener;

  void emitNetworkChanged() => _networkListener?.call();

  @override
  Future<bool> hasPermission() async {
    permissionChecks += 1;
    return permissionGranted;
  }

  @override
  Future<bool> requestPermission() async {
    permissionRequests += 1;
    if (grantOnRequest) permissionGranted = true;
    return permissionGranted;
  }

  @override
  Future<void> start({required bool allowLanAccess}) async {
    startCalls += 1;
    this.allowLanAccess = allowLanAccess;
    if (failStart) {
      throw McpForegroundServiceException(startFailure);
    }
    running = true;
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
    if (failStop) {
      throw const McpForegroundServiceException(
        McpForegroundServiceFailure.unavailable,
      );
    }
    running = false;
  }

  @override
  Future<bool> isRunning() async => running;

  @override
  Future<void> setNetworkChangeListener(void Function()? listener) async {
    networkListenerSets += 1;
    _networkListener = listener;
  }
}

final class FakeMcpLanPermission implements McpLanPermission {
  FakeMcpLanPermission({this.permissionGranted = true});

  bool permissionGranted;
  bool grantOnRequest = false;
  int checks = 0;
  int requests = 0;

  @override
  Future<bool> hasPermission() async {
    checks += 1;
    return permissionGranted;
  }

  @override
  Future<bool> requestPermission() async {
    requests += 1;
    if (grantOnRequest) permissionGranted = true;
    return permissionGranted;
  }
}
