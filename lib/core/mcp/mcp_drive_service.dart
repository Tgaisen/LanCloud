import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:cryptography/dart.dart';

import '../api/models.dart';
import '../upload_policy.dart';

/// 账号列表所需的本地资料，不包含 Cookie 或原始 uid 的公开表示。
final class McpGatewayAccount {
  const McpGatewayAccount({
    required this.uid,
    required this.nickname,
    required this.username,
  });

  final String uid;
  final String nickname;
  final String username;
}

final class McpGatewayAccountInfo {
  const McpGatewayAccountInfo({
    required this.level,
    required this.uploadPolicy,
  });

  final String level;
  final LanzouUploadPolicy uploadPolicy;
}

enum McpPublicShareKind { file, folder }

final class McpPublicShareFile {
  const McpPublicShareFile({
    required this.name,
    this.size = '',
    this.modifiedTime = '',
    this.invalid = false,
  });

  final String name;
  final String size;
  final String modifiedTime;
  final bool invalid;
}

final class McpPublicShareFolder {
  const McpPublicShareFolder({required this.name, this.description = ''});

  final String name;
  final String description;
}

final class McpPublicShareInfo {
  const McpPublicShareInfo({
    required this.kind,
    required this.name,
    this.description = '',
    this.sharer = '',
    this.size = '',
    this.modifiedTime = '',
    this.files = const [],
    this.folders = const [],
    this.hasMore = false,
  });

  final McpPublicShareKind kind;
  final String name;
  final String description;
  final String sharer;
  final String size;
  final String modifiedTime;
  final List<McpPublicShareFile> files;
  final List<McpPublicShareFolder> folders;
  final bool hasMore;
}

typedef McpFolderSnapshot = ({List<LzFolder> folders, List<PathNode> path});

typedef McpFilePageSnapshot = ({List<LzFile> files, bool hasMore});

/// 非根文件夹的可选统计信息；上游页面无法解析时由网关返回 null。
final class McpFolderStats {
  const McpFolderStats({this.size, this.fileCount});

  final String? size;
  final int? fileCount;
}

/// MCP 能力层依赖的窄接口；生产实现复用现有账号和蓝奏云客户端，测试可替换。
abstract interface class McpDriveGateway {
  List<McpGatewayAccount> get accounts;

  String? get activeUid;

  Future<McpFolderSnapshot> listFolders(String uid, String folderId);

  Future<McpFolderStats?> folderStats(String uid, String folderId);

  Future<McpFilePageSnapshot> listFilesPage(
    String uid,
    String folderId,
    int page,
  );

  Future<List<LzFile>> listFiles(String uid, String folderId);

  Future<String> fileDescription(String uid, String fileId);

  Future<McpGatewayAccountInfo> accountInfo(String uid);

  Future<McpPublicShareInfo> resolvePublicShare({
    required String url,
    required String password,
  });

  Future<String> createFolder(
    String uid,
    String parentId,
    String name, {
    required String description,
  });

  Future<void> renameFolder(String uid, String folderId, String name);

  Future<void> renameFile(String uid, String fileId, String name);

  Future<void> moveFile(String uid, String fileId, String targetFolderId);

  Future<void> setFileDescription(
    String uid,
    String fileId,
    String description,
  );

  Future<void> setFolderDescription(
    String uid,
    String folderId,
    String description,
  );

  Future<void> setFilePassword(String uid, String fileId, String password);

  Future<void> setFolderPassword(String uid, String folderId, String password);

  Future<ShareInfo> shareInfoOfItem(
    String uid, {
    required McpDriveItemKind kind,
    required String itemId,
  });

  Future<DirectFile> resolveDownloadLink(String uid, {required String fileId});
}

final class McpDriveException implements Exception {
  const McpDriveException(this.code, [this.diagnostic = '']);

  /// 稳定的机器错误码；对外消息由 MCP 适配层按界面语言生成。
  final String code;

  /// 仅用于本地日志与调试，不直接返回给 MCP 客户端。
  final String diagnostic;

  @override
  String toString() => diagnostic.isEmpty ? code : '$code: $diagnostic';
}

final class McpAccountSummary {
  const McpAccountSummary({
    required this.id,
    required this.label,
    required this.active,
  });

  final String id;
  final String label;
  final bool active;
}

final class McpAccountInfo {
  const McpAccountInfo({
    required this.id,
    required this.label,
    required this.active,
    required this.level,
    required this.isFreeTier,
    required this.maxUploadBytes,
    required this.maxUploadSize,
    required this.allowedUploadExtensions,
  });

  final String id;
  final String label;
  final bool active;
  final String level;
  final bool isFreeTier;
  final int maxUploadBytes;
  final String maxUploadSize;
  final List<String> allowedUploadExtensions;
}

final class McpPathEntry {
  const McpPathEntry({required this.id, required this.name});

  final String id;
  final String name;
}

enum McpDriveItemKind { file, folder }

enum McpSearchKind { all, file, folder }

final class McpDriveItemSummary {
  const McpDriveItemSummary({
    required this.id,
    required this.kind,
    required this.name,
    this.description,
    this.size,
    this.modifiedTime,
    this.downloads,
    this.fileCount,
    this.hasPassword = false,
    this.hasDescription = false,
  });

  final String id;
  final McpDriveItemKind kind;
  final String name;
  final String? description;
  final String? size;
  final String? modifiedTime;
  final int? downloads;
  final int? fileCount;
  final bool hasPassword;
  final bool hasDescription;
}

final class McpDriveListing {
  const McpDriveListing({
    required this.accountId,
    required this.folderId,
    required this.path,
    required this.folders,
    required this.nextFolderOffset,
    required this.files,
    required this.nextFilePage,
  });

  final String accountId;
  final String folderId;
  final List<McpPathEntry> path;
  final List<McpDriveItemSummary> folders;
  final int? nextFolderOffset;
  final List<McpDriveItemSummary> files;
  final int? nextFilePage;
}

final class McpDriveItemDetails {
  const McpDriveItemDetails({
    required this.accountId,
    required this.parentId,
    required this.parentPath,
    required this.item,
  });

  final String accountId;
  final String parentId;
  final List<McpPathEntry> parentPath;
  final McpDriveItemSummary item;
}

final class McpSearchHit {
  const McpSearchHit({
    required this.parentId,
    required this.parentPath,
    required this.path,
    required this.item,
  });

  final String parentId;
  final List<McpPathEntry> parentPath;
  final List<McpPathEntry> path;
  final McpDriveItemSummary item;
}

final class McpSearchResult {
  const McpSearchResult({
    required this.accountId,
    required this.folderId,
    required this.path,
    required this.query,
    required this.kind,
    required this.items,
    required this.scannedFolders,
    required this.truncated,
  });

  final String accountId;
  final String folderId;
  final List<McpPathEntry> path;
  final String query;
  final McpSearchKind kind;
  final List<McpSearchHit> items;
  final int scannedFolders;
  final bool truncated;
}

/// 只读与写操作共用的串行执行器，同时限制排队数量。
final class McpDriveExecutor {
  static const maxPendingCalls = 8;

  Future<void> _tail = Future<void>.value();
  int _pendingCalls = 0;

  Future<T> run<T>(Future<T> Function() action) {
    if (_pendingCalls >= maxPendingCalls) {
      return Future<T>.error(
        const McpDriveException('busy', '网盘请求较多，请等待当前调用完成后再试。'),
      );
    }
    _pendingCalls += 1;
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        _pendingCalls -= 1;
        gate.complete();
      }
    }();
  }
}

/// 外部 agent 可调用的只读网盘能力。
///
/// 此层不依赖 MCP。所有调用按顺序执行，避免并发遍历触发上游限流。
final class McpDriveService {
  McpDriveService(this._gateway, {McpDriveExecutor? executor})
    : _executor = executor ?? McpDriveExecutor();

  static const defaultFolderId = '-1';
  static const maxFolderPageSize = 200;
  static const maxFilePage = 60;
  static const maxFolderOffset = 1000000;
  static const maxSearchDepth = 5;
  static const maxSearchFolders = 100;
  static const maxSearchResults = 50;

  final McpDriveGateway _gateway;
  final McpDriveExecutor _executor;

  List<McpAccountSummary> listAccounts() {
    final activeUid = _gateway.activeUid;
    final accounts = _gateway.accounts;
    return [
      for (var i = 0; i < accounts.length; i++)
        McpAccountSummary(
          id: publicAccountId(accounts[i].uid),
          label: _accountLabel(accounts[i], i),
          active: accounts[i].uid == activeUid,
        ),
    ];
  }

  Future<McpAccountInfo> getAccountInfo({String? accountId}) {
    return _serial(
      {'accountId': accountId},
      (input) => _validateOptionalAccountId(input['accountId']),
      () async {
        final account = resolveAccount(accountId);
        final details = await _gateway.accountInfo(account.uid);
        final accounts = _gateway.accounts;
        final index = accounts.indexWhere((item) => item.uid == account.uid);
        final level = details.level.trim().isEmpty ? '普' : details.level.trim();
        final extensions = details.uploadPolicy.allowedExtensions.toList(
          growable: false,
        )..sort();
        return McpAccountInfo(
          id: publicAccountId(account.uid),
          label: _accountLabel(account, index < 0 ? 0 : index),
          active: account.uid == _gateway.activeUid,
          level: level,
          isFreeTier: level == '普',
          maxUploadBytes: details.uploadPolicy.maxFileBytes,
          maxUploadSize: formatUploadSize(details.uploadPolicy.maxFileBytes),
          allowedUploadExtensions: List.unmodifiable(extensions),
        );
      },
    );
  }

  Future<McpDriveListing> listItems({
    String? accountId,
    String folderId = defaultFolderId,
    int folderOffset = 0,
    int folderLimit = 100,
    int filePage = 1,
  }) {
    return _serial(
      {
        'accountId': accountId,
        'folderId': folderId,
        'folderOffset': folderOffset,
        'folderLimit': folderLimit,
        'filePage': filePage,
      },
      _validateListItems,
      () async {
        final account = resolveAccount(accountId);
        final folders = await _gateway.listFolders(account.uid, folderId);
        final files = await _gateway.listFilesPage(
          account.uid,
          folderId,
          filePage,
        );
        final end = (folderOffset + folderLimit).clamp(
          0,
          folders.folders.length,
        );
        final pageFolders = folders.folders
            .skip(folderOffset)
            .take(end - folderOffset)
            .map(_folderSummary)
            .toList(growable: false);
        return McpDriveListing(
          accountId: publicAccountId(account.uid),
          folderId: folderId,
          path: [
            for (final node in folders.path)
              McpPathEntry(id: node.id, name: node.name),
          ],
          folders: pageFolders,
          nextFolderOffset: end < folders.folders.length ? end : null,
          files: files.files.map(_fileSummary).toList(growable: false),
          nextFilePage: files.hasMore ? filePage + 1 : null,
        );
      },
    );
  }

  Future<McpDriveItemDetails> getItem({
    String? accountId,
    String parentId = defaultFolderId,
    required String itemId,
    required McpDriveItemKind kind,
  }) {
    return _serial(
      {
        'accountId': accountId,
        'parentId': parentId,
        'itemId': itemId,
        'kind': kind,
      },
      _validateGetItem,
      () async {
        final account = resolveAccount(accountId);
        final folders = await _gateway.listFolders(account.uid, parentId);
        final path = [
          for (final node in folders.path)
            McpPathEntry(id: node.id, name: node.name),
        ];
        if (kind == McpDriveItemKind.folder) {
          for (final folder in folders.folders) {
            if (folder.id == itemId) {
              McpFolderStats? stats;
              if (folder.id != defaultFolderId) {
                try {
                  stats = await _gateway.folderStats(account.uid, folder.id);
                } on Exception {
                  // 统计属于补充信息，失败不应阻断基础文件夹详情。
                  stats = null;
                }
              }
              return McpDriveItemDetails(
                accountId: publicAccountId(account.uid),
                parentId: parentId,
                parentPath: path,
                item: _folderSummary(
                  folder,
                  size: stats?.size,
                  fileCount: stats?.fileCount,
                ),
              );
            }
          }
        } else {
          final files = await _gateway.listFiles(account.uid, parentId);
          for (final file in files) {
            if (file.id != itemId) continue;
            String? description;
            if (file.hasDes) {
              try {
                description = await _gateway.fileDescription(
                  account.uid,
                  file.id,
                );
              } on Exception {
                // 描述读取失败不应遮蔽已取得的文件元数据。
                description = null;
              }
            }
            return McpDriveItemDetails(
              accountId: publicAccountId(account.uid),
              parentId: parentId,
              parentPath: path,
              item: _fileSummary(file, description: description),
            );
          }
        }
        throw const McpDriveException(
          'item_not_found',
          '在指定文件夹中找不到该项目；它可能已被移动或删除。',
        );
      },
    );
  }

  Future<McpSearchResult> searchItems({
    String? accountId,
    String folderId = defaultFolderId,
    required String query,
    McpSearchKind kind = McpSearchKind.all,
    int maxDepth = 2,
    int maxFolders = 30,
    int maxResults = 20,
  }) {
    final normalizedQuery = query.trim();
    return _serial(
      {
        'accountId': accountId,
        'folderId': folderId,
        'query': normalizedQuery,
        'kind': kind,
        'maxDepth': maxDepth,
        'maxFolders': maxFolders,
        'maxResults': maxResults,
      },
      _validateSearchItems,
      () async {
        final account = resolveAccount(accountId);
        final loweredQuery = normalizedQuery.toLowerCase();
        final queue = Queue<({String id, int depth})>()
          ..add((id: folderId, depth: 0));
        final visited = <String>{folderId};
        final hits = <McpSearchHit>[];
        var scopePath = const <McpPathEntry>[];
        var scannedFolders = 0;
        var truncated = false;

        searchLoop:
        while (queue.isNotEmpty) {
          if (scannedFolders >= maxFolders) {
            truncated = true;
            break;
          }
          final current = queue.removeFirst();
          final folderSnapshot = await _gateway.listFolders(
            account.uid,
            current.id,
          );
          final files = kind == McpSearchKind.folder
              ? const <LzFile>[]
              : await _gateway.listFiles(account.uid, current.id);
          scannedFolders += 1;
          final currentPath = [
            for (final node in folderSnapshot.path)
              McpPathEntry(id: node.id, name: node.name),
          ];
          if (current.id == folderId) {
            scopePath = List.unmodifiable(currentPath);
          }

          for (final folder in folderSnapshot.folders) {
            if (kind != McpSearchKind.file &&
                folder.name.toLowerCase().contains(loweredQuery)) {
              if (hits.length >= maxResults) {
                truncated = true;
                break searchLoop;
              }
              hits.add(
                McpSearchHit(
                  parentId: current.id,
                  parentPath: List.unmodifiable(currentPath),
                  path: List.unmodifiable([
                    ...currentPath,
                    McpPathEntry(id: folder.id, name: folder.name),
                  ]),
                  item: _folderSummary(folder),
                ),
              );
            }
            if (current.depth < maxDepth && visited.add(folder.id)) {
              if (scannedFolders + queue.length >= maxFolders) {
                truncated = true;
              } else {
                queue.addLast((id: folder.id, depth: current.depth + 1));
              }
            }
          }

          for (final file in files) {
            if (!file.name.toLowerCase().contains(loweredQuery)) continue;
            if (hits.length >= maxResults) {
              truncated = true;
              break searchLoop;
            }
            hits.add(
              McpSearchHit(
                parentId: current.id,
                parentPath: List.unmodifiable(currentPath),
                path: List.unmodifiable([
                  ...currentPath,
                  McpPathEntry(id: file.id, name: file.name),
                ]),
                item: _fileSummary(file),
              ),
            );
          }
        }

        return McpSearchResult(
          accountId: publicAccountId(account.uid),
          folderId: folderId,
          path: scopePath,
          query: normalizedQuery,
          kind: kind,
          items: List.unmodifiable(hits),
          scannedFolders: scannedFolders,
          truncated: truncated,
        );
      },
    );
  }

  Future<McpPublicShareInfo> resolvePublicShare({
    required String url,
    String password = '',
  }) async {
    final normalizedUrl = normalizeMcpPublicShareUrl(url);
    final normalizedPassword = password.trim();
    if (normalizedPassword.length > 64 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(normalizedPassword)) {
      throw const McpDriveException('invalid_arguments', 'password 无效。');
    }
    return _serial(
      {'url': normalizedUrl, 'password': normalizedPassword},
      (_) {},
      () => _gateway.resolvePublicShare(
        url: normalizedUrl,
        password: normalizedPassword,
      ),
    );
  }

  McpGatewayAccount resolveAccount(String? publicId) {
    final accounts = _gateway.accounts;
    if (accounts.isEmpty) {
      throw const McpDriveException('no_account', '蓝云中还没有已登录账号。');
    }
    if (publicId == null) {
      final activeUid = _gateway.activeUid;
      for (final account in accounts) {
        if (account.uid == activeUid) return account;
      }
      throw const McpDriveException(
        'no_active_account',
        '当前没有选中的账号，请先指定 account_id。',
      );
    }
    for (final account in accounts) {
      if (publicAccountId(account.uid) == publicId) return account;
    }
    throw const McpDriveException('account_not_found', '找不到指定账号，请重新列出账号。');
  }

  String publicAccountId(String uid) => _publicAccountId(uid);

  void _validateListItems(Map<String, Object?> input) {
    _validateOptionalAccountId(input['accountId']);
    _validateId(input['folderId'], 'folder_id');
    final folderOffset = input['folderOffset'];
    if (folderOffset is! int ||
        folderOffset < 0 ||
        folderOffset > maxFolderOffset) {
      throw const McpDriveException(
        'invalid_arguments',
        'folder_offset 超出允许范围。',
      );
    }
    final folderLimit = input['folderLimit'];
    if (folderLimit is! int ||
        folderLimit < 1 ||
        folderLimit > maxFolderPageSize) {
      throw const McpDriveException(
        'invalid_arguments',
        'folder_limit 超出允许范围。',
      );
    }
    final filePage = input['filePage'];
    if (filePage is! int || filePage < 1 || filePage > maxFilePage) {
      throw const McpDriveException('invalid_arguments', 'file_page 超出允许范围。');
    }
  }

  void _validateGetItem(Map<String, Object?> input) {
    _validateOptionalAccountId(input['accountId']);
    _validateId(input['parentId'], 'parent_id');
    _validateId(input['itemId'], 'item_id');
  }

  void _validateSearchItems(Map<String, Object?> input) {
    _validateOptionalAccountId(input['accountId']);
    _validateId(input['folderId'], 'folder_id');
    final query = input['query'];
    if (query is! String ||
        query.isEmpty ||
        query.length > 100 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(query)) {
      throw const McpDriveException(
        'invalid_arguments',
        'query 去除首尾空白后必须为 1 到 100 个字符。',
      );
    }
    final kind = input['kind'];
    if (kind is! McpSearchKind) {
      throw const McpDriveException('invalid_arguments', 'kind 无效。');
    }
    final maxDepth = input['maxDepth'];
    if (maxDepth is! int || maxDepth < 0 || maxDepth > maxSearchDepth) {
      throw const McpDriveException('invalid_arguments', 'max_depth 超出允许范围。');
    }
    final maxFolders = input['maxFolders'];
    if (maxFolders is! int || maxFolders < 1 || maxFolders > maxSearchFolders) {
      throw const McpDriveException('invalid_arguments', 'max_folders 超出允许范围。');
    }
    final maxResults = input['maxResults'];
    if (maxResults is! int || maxResults < 1 || maxResults > maxSearchResults) {
      throw const McpDriveException('invalid_arguments', 'max_results 超出允许范围。');
    }
  }

  void _validateOptionalAccountId(Object? value) {
    if (value == null) return;
    if (value is! String || !RegExp(r'^acct_[0-9a-f]{16}$').hasMatch(value)) {
      throw const McpDriveException('invalid_arguments', 'account_id 无效。');
    }
  }

  void _validateId(Object? value, String name) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 128 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      throw McpDriveException('invalid_arguments', '$name 无效。');
    }
  }

  Future<T> _serial<T>(
    Map<String, Object?> input,
    void Function(Map<String, Object?> input) validate,
    Future<T> Function() action,
  ) {
    return _executor.run(() async {
      validate(input);
      return action();
    });
  }
}

final RegExp _lanShareHostPattern = RegExp(
  r'^(?:[a-z0-9-]+\.)*lanzou[a-z]*\.(?:com|cn)$',
  caseSensitive: false,
);

/// 校验并规范化公开蓝奏云分享链接，禁止任意主机的服务端请求。
String normalizeMcpPublicShareUrl(String value) {
  final raw = value.trim();
  if (raw.isEmpty ||
      raw.length > 2048 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
    throw const McpDriveException('invalid_arguments', 'url 无效。');
  }
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      !_lanShareHostPattern.hasMatch(uri.host) ||
      uri.path.isEmpty ||
      uri.path == '/') {
    throw const McpDriveException('invalid_arguments', 'url 必须是蓝奏云分享链接。');
  }
  return uri
      .replace(scheme: 'https', host: uri.host.toLowerCase())
      .removeFragment()
      .toString();
}

String _publicAccountId(String uid) {
  final digest = const DartSha256().hashSync(
    utf8.encode('lancloud-mcp-account:$uid'),
  );
  final hex = digest.bytes
      .take(8)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return 'acct_$hex';
}

String _accountLabel(McpGatewayAccount account, int index) {
  final nickname = account.nickname.trim();
  if (nickname.isNotEmpty) return nickname;
  final username = account.username.trim();
  if (username.isNotEmpty) return username;
  return '账号 ${index + 1}';
}

McpDriveItemSummary _folderSummary(
  LzFolder folder, {
  String? size,
  int? fileCount,
}) => McpDriveItemSummary(
  id: folder.id,
  kind: McpDriveItemKind.folder,
  name: folder.name,
  description: folder.desc.isEmpty ? null : folder.desc,
  size: size,
  fileCount: fileCount,
  hasPassword: folder.hasPwd,
  hasDescription: folder.desc.isNotEmpty,
);

McpDriveItemSummary _fileSummary(LzFile file, {String? description}) =>
    McpDriveItemSummary(
      id: file.id,
      kind: McpDriveItemKind.file,
      name: file.name,
      description: description,
      size: file.size.isEmpty ? null : file.size,
      modifiedTime: file.time.isEmpty ? null : file.time,
      downloads: file.downs,
      hasPassword: file.hasPwd,
      hasDescription: file.hasDes,
    );
