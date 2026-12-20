import 'dart:async';
import 'dart:convert';

import 'package:cryptography/dart.dart';

import '../api/models.dart';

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

typedef McpFolderSnapshot = ({List<LzFolder> folders, List<PathNode> path});

typedef McpFilePageSnapshot = ({List<LzFile> files, bool hasMore});

/// MCP 能力层依赖的窄接口；生产实现复用现有账号和蓝奏云客户端，测试可替换。
abstract interface class McpDriveGateway {
  List<McpGatewayAccount> get accounts;

  String? get activeUid;

  Future<McpFolderSnapshot> listFolders(String uid, String folderId);

  Future<McpFilePageSnapshot> listFilesPage(
    String uid,
    String folderId,
    int page,
  );

  Future<List<LzFile>> listFiles(String uid, String folderId);

  Future<String> fileDescription(String uid, String fileId);

  Future<String> createFolder(
    String uid,
    String parentId,
    String name, {
    required String description,
  });

  Future<void> renameFolder(String uid, String folderId, String name);

  Future<void> renameFile(String uid, String fileId, String name);

  Future<void> moveFile(String uid, String fileId, String targetFolderId);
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

final class McpPathEntry {
  const McpPathEntry({required this.id, required this.name});

  final String id;
  final String name;
}

enum McpDriveItemKind { file, folder }

final class McpDriveItemSummary {
  const McpDriveItemSummary({
    required this.id,
    required this.kind,
    required this.name,
    this.description,
    this.size,
    this.modifiedTime,
    this.downloads,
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
              return McpDriveItemDetails(
                accountId: publicAccountId(account.uid),
                parentId: parentId,
                parentPath: path,
                item: _folderSummary(folder),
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

McpDriveItemSummary _folderSummary(LzFolder folder) => McpDriveItemSummary(
  id: folder.id,
  kind: McpDriveItemKind.folder,
  name: folder.name,
  description: folder.desc.isEmpty ? null : folder.desc,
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
