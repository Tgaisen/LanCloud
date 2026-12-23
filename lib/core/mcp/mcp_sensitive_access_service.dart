import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/models.dart';
import '../app_log.dart';
import 'mcp_drive_service.dart';

enum McpSensitiveRequestKind { shareLink, downloadLink }

enum McpSensitiveRequestStatus {
  pendingConfirmation,
  approved,
  applying,
  completed,
  rejected,
  expired,
  failed,
}

final class McpSensitiveRequest {
  const McpSensitiveRequest({
    required this.id,
    required this.kind,
    required this.status,
    required this.accountId,
    required this.accountLabel,
    required this.parentId,
    required this.parentPath,
    required this.itemId,
    required this.itemName,
    required this.itemKind,
    required this.createdAt,
    required this.expiresAt,
    this.executionExpiresAt,
    this.failureCode,
  });

  final String id;
  final McpSensitiveRequestKind kind;
  final McpSensitiveRequestStatus status;
  final String accountId;
  final String accountLabel;
  final String parentId;
  final List<McpPathEntry> parentPath;
  final String itemId;
  final String itemName;
  final McpDriveItemKind itemKind;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? executionExpiresAt;
  final String? failureCode;

  List<McpPathEntry> get itemPath => List.unmodifiable([
    ...parentPath,
    McpPathEntry(id: itemId, name: itemName),
  ]);

  McpSensitiveRequest copyWith({
    McpSensitiveRequestStatus? status,
    DateTime? executionExpiresAt,
    String? failureCode,
  }) => McpSensitiveRequest(
    id: id,
    kind: kind,
    status: status ?? this.status,
    accountId: accountId,
    accountLabel: accountLabel,
    parentId: parentId,
    parentPath: parentPath,
    itemId: itemId,
    itemName: itemName,
    itemKind: itemKind,
    createdAt: createdAt,
    expiresAt: expiresAt,
    executionExpiresAt: executionExpiresAt ?? this.executionExpiresAt,
    failureCode: failureCode ?? this.failureCode,
  );
}

final class McpSensitiveConfirmation {
  const McpSensitiveConfirmation(this.request);

  final McpSensitiveRequest request;
}

final class McpSensitivePayload {
  const McpSensitivePayload.share(this.shareInfo) : directFile = null;

  const McpSensitivePayload.download(this.directFile) : shareInfo = null;

  final ShareInfo? shareInfo;
  final DirectFile? directFile;
}

final class _StoredSensitiveRequest {
  const _StoredSensitiveRequest({
    required this.accountUid,
    required this.request,
  });

  final String accountUid;
  final McpSensitiveRequest request;
}

final class _FolderState {
  const _FolderState({
    required this.folders,
    required this.files,
    required this.path,
  });

  final List<LzFolder> folders;
  final List<LzFile> files;
  final List<PathNode> path;
}

/// 管理分享链接和临时直链的一次性敏感读取请求。
///
/// 请求在内存中保存确认状态和目标元信息，不保存分享结果或临时直链。
final class McpSensitiveAccessService extends ChangeNotifier {
  factory McpSensitiveAccessService({
    required McpDriveGateway gateway,
    required McpDriveService reads,
    McpDriveExecutor? executor,
    DateTime Function()? now,
    String Function()? requestIdGenerator,
    Duration pendingTtl = const Duration(minutes: 10),
    Duration approvedTtl = const Duration(minutes: 5),
  }) => McpSensitiveAccessService._(
    gateway,
    reads,
    executor ?? McpDriveExecutor(),
    now ?? DateTime.now,
    requestIdGenerator ?? _generateRequestId,
    pendingTtl,
    approvedTtl,
  );

  McpSensitiveAccessService._(
    this._gateway,
    this._reads,
    this._executor,
    this._now,
    this._requestIdGenerator,
    this.pendingTtl,
    this.approvedTtl,
  );

  final McpDriveGateway _gateway;
  final McpDriveService _reads;
  final McpDriveExecutor _executor;
  final DateTime Function() _now;
  final String Function() _requestIdGenerator;
  final Duration pendingTtl;
  final Duration approvedTtl;

  _StoredSensitiveRequest? _current;
  Timer? _expiryTimer;
  bool _disposed = false;

  McpSensitiveRequest? get currentRequest => _current?.request;

  McpSensitiveConfirmation? get pendingConfirmation {
    final request = _current?.request;
    return request?.status == McpSensitiveRequestStatus.pendingConfirmation
        ? McpSensitiveConfirmation(request!)
        : null;
  }

  Future<McpSensitiveRequest> prepare({
    required McpSensitiveRequestKind kind,
    String? accountId,
    String parentId = McpDriveService.defaultFolderId,
    required String itemId,
    required McpDriveItemKind itemKind,
  }) {
    return _executor.run(() async {
      _expireIfNeeded();
      final current = _current?.request;
      if (current != null &&
          (current.status == McpSensitiveRequestStatus.pendingConfirmation ||
              current.status == McpSensitiveRequestStatus.approved ||
              current.status == McpSensitiveRequestStatus.applying)) {
        throw const McpDriveException(
          'request_in_progress',
          '已有敏感读取请求等待处理，请先完成或等待其过期。',
        );
      }
      if (kind == McpSensitiveRequestKind.downloadLink &&
          itemKind != McpDriveItemKind.file) {
        throw const McpDriveException(
          'invalid_arguments',
          'resolve_download_link 只能解析文件直链。',
        );
      }
      final normalizedParentId = _requiredId(parentId, 'parent_id');
      final normalizedItemId = _requiredId(itemId, 'item_id');
      final account = _reads.resolveAccount(accountId);
      final snapshot = await _loadFolder(account.uid, normalizedParentId);
      final parentPath = _folderPath(snapshot, normalizedParentId);
      final String itemName;
      if (itemKind == McpDriveItemKind.folder) {
        itemName = _findFolder(snapshot, normalizedItemId).name;
      } else {
        itemName = _findFile(snapshot, normalizedItemId).name;
      }
      final now = _now();
      final publicAccountId = _reads.publicAccountId(account.uid);
      final summary = _reads
          .listAccounts()
          .where((item) => item.id == publicAccountId)
          .firstOrNull;
      final request = McpSensitiveRequest(
        id: _requestIdGenerator(),
        kind: kind,
        status: McpSensitiveRequestStatus.pendingConfirmation,
        accountId: publicAccountId,
        accountLabel: summary?.label ?? '当前账号',
        parentId: normalizedParentId,
        parentPath: parentPath,
        itemId: normalizedItemId,
        itemName: itemName,
        itemKind: itemKind,
        createdAt: now,
        expiresAt: now.add(pendingTtl),
      );
      _current = _StoredSensitiveRequest(
        accountUid: account.uid,
        request: request,
      );
      _scheduleExpiry();
      _notify();
      return request;
    });
  }

  /// 已获“允许”策略时直接校验目标并读取结果，不创建确认请求。
  Future<McpSensitivePayload> resolveDirect({
    required McpSensitiveRequestKind kind,
    String? accountId,
    String parentId = McpDriveService.defaultFolderId,
    required String itemId,
    required McpDriveItemKind itemKind,
  }) {
    return _executor.run(() async {
      if (kind == McpSensitiveRequestKind.downloadLink &&
          itemKind != McpDriveItemKind.file) {
        throw const McpDriveException(
          'invalid_arguments',
          'resolve_download_link 只能解析文件直链。',
        );
      }
      final normalizedParentId = _requiredId(parentId, 'parent_id');
      final normalizedItemId = _requiredId(itemId, 'item_id');
      final account = _reads.resolveAccount(accountId);
      final snapshot = await _loadFolder(account.uid, normalizedParentId);
      if (itemKind == McpDriveItemKind.folder) {
        _findFolder(snapshot, normalizedItemId);
      } else {
        _findFile(snapshot, normalizedItemId);
      }
      return _loadPayload(
        account.uid,
        kind: kind,
        itemKind: itemKind,
        itemId: normalizedItemId,
      );
    });
  }

  McpSensitiveRequest getRequest(String requestId) {
    _expireIfNeeded();
    final stored = _current;
    if (stored == null || stored.request.id != requestId) {
      throw const McpDriveException('request_not_found', '找不到该敏感读取请求。');
    }
    return stored.request;
  }

  bool approve(String requestId) {
    _expireIfNeeded();
    final stored = _requirePending(requestId);
    if (stored == null) return false;
    final now = _now();
    _current = _StoredSensitiveRequest(
      accountUid: stored.accountUid,
      request: stored.request.copyWith(
        status: McpSensitiveRequestStatus.approved,
        executionExpiresAt: now.add(approvedTtl),
      ),
    );
    _scheduleExpiry();
    _notify();
    return true;
  }

  bool reject(String requestId) {
    _expireIfNeeded();
    final stored = _requirePending(requestId);
    if (stored == null) return false;
    _current = _StoredSensitiveRequest(
      accountUid: stored.accountUid,
      request: stored.request.copyWith(
        status: McpSensitiveRequestStatus.rejected,
      ),
    );
    _expiryTimer?.cancel();
    _notify();
    return true;
  }

  /// 权限变化时让所有未完成请求失效，包括已批准但尚未交付的请求。
  bool invalidateActive() {
    _expireIfNeeded();
    final stored = _current;
    final request = stored?.request;
    if (stored == null || request == null) return false;
    final nextStatus = switch (request.status) {
      McpSensitiveRequestStatus.pendingConfirmation =>
        McpSensitiveRequestStatus.rejected,
      McpSensitiveRequestStatus.approved ||
      McpSensitiveRequestStatus.applying => McpSensitiveRequestStatus.expired,
      _ => null,
    };
    if (nextStatus == null) return false;
    _current = _StoredSensitiveRequest(
      accountUid: stored.accountUid,
      request: request.copyWith(status: nextStatus),
    );
    _expiryTimer?.cancel();
    _notify();
    return true;
  }

  /// 用户批准后执行一次敏感读取，并把结果仅返回给本次调用；不缓存结果。
  Future<McpSensitivePayload> resolve(String requestId) async {
    _expireIfNeeded();
    final stored = _current;
    if (stored == null || stored.request.id != requestId) {
      throw const McpDriveException('request_not_found', '找不到该敏感读取请求。');
    }
    switch (stored.request.status) {
      case McpSensitiveRequestStatus.pendingConfirmation:
        throw const McpDriveException(
          'confirmation_required',
          '敏感操作尚未得到用户在蓝云中的确认。',
        );
      case McpSensitiveRequestStatus.rejected:
        throw const McpDriveException('approval_rejected', '用户已拒绝该敏感操作。');
      case McpSensitiveRequestStatus.expired:
        throw const McpDriveException('approval_expired', '该敏感操作已过期。');
      case McpSensitiveRequestStatus.applying:
        throw const McpDriveException('request_in_progress', '该敏感请求正在执行。');
      case McpSensitiveRequestStatus.completed:
      case McpSensitiveRequestStatus.failed:
        throw const McpDriveException('request_finished', '该敏感请求已经结束，不能重复使用。');
      case McpSensitiveRequestStatus.approved:
        break;
    }
    final applying = stored.request.copyWith(
      status: McpSensitiveRequestStatus.applying,
    );
    _current = _StoredSensitiveRequest(
      accountUid: stored.accountUid,
      request: applying,
    );
    _expiryTimer?.cancel();
    _notify();
    try {
      final payload = await _executor.run(
        () => _loadPayload(
          stored.accountUid,
          kind: applying.kind,
          itemKind: applying.itemKind,
          itemId: applying.itemId,
        ),
      );
      _current = _StoredSensitiveRequest(
        accountUid: stored.accountUid,
        request: applying.copyWith(status: McpSensitiveRequestStatus.completed),
      );
      _notify();
      return payload;
    } on McpDriveException catch (error) {
      if (error.code == 'busy') {
        _current = _StoredSensitiveRequest(
          accountUid: stored.accountUid,
          request: applying.copyWith(
            status: McpSensitiveRequestStatus.approved,
          ),
        );
        _scheduleExpiry();
      } else {
        _current = _StoredSensitiveRequest(
          accountUid: stored.accountUid,
          request: applying.copyWith(
            status: McpSensitiveRequestStatus.failed,
            failureCode: error.code,
          ),
        );
      }
      _notify();
      rethrow;
    } catch (error, stack) {
      AppLog.instance.error('mcp_sensitive', error, stack);
      const failure = McpDriveException('upstream_failed', '敏感读取请求失败。');
      _current = _StoredSensitiveRequest(
        accountUid: stored.accountUid,
        request: applying.copyWith(
          status: McpSensitiveRequestStatus.failed,
          failureCode: failure.code,
        ),
      );
      _notify();
      throw failure;
    }
  }

  Future<_FolderState> _loadFolder(String uid, String folderId) async {
    final folders = await _gateway.listFolders(uid, folderId);
    final files = await _gateway.listFiles(uid, folderId);
    return _FolderState(
      folders: folders.folders,
      files: files,
      path: folders.path,
    );
  }

  Future<McpSensitivePayload> _loadPayload(
    String uid, {
    required McpSensitiveRequestKind kind,
    required McpDriveItemKind itemKind,
    required String itemId,
  }) async => switch (kind) {
    McpSensitiveRequestKind.shareLink => McpSensitivePayload.share(
      await _gateway.shareInfoOfItem(uid, kind: itemKind, itemId: itemId),
    ),
    McpSensitiveRequestKind.downloadLink => McpSensitivePayload.download(
      await _gateway.resolveDownloadLink(uid, fileId: itemId),
    ),
  };

  List<McpPathEntry> _folderPath(_FolderState state, String folderId) {
    if (folderId == McpDriveService.defaultFolderId) return const [];
    if (state.path.isEmpty) {
      return List.unmodifiable([McpPathEntry(id: folderId, name: folderId)]);
    }
    return List.unmodifiable([
      for (final node in state.path) McpPathEntry(id: node.id, name: node.name),
    ]);
  }

  LzFolder _findFolder(_FolderState state, String id) {
    for (final folder in state.folders) {
      if (folder.id == id) return folder;
    }
    throw const McpDriveException('item_not_found', '在指定文件夹中找不到该文件夹。');
  }

  LzFile _findFile(_FolderState state, String id) {
    for (final file in state.files) {
      if (file.id == id) return file;
    }
    throw const McpDriveException('item_not_found', '在指定文件夹中找不到该文件。');
  }

  _StoredSensitiveRequest? _requirePending(String requestId) {
    final stored = _current;
    if (stored == null || stored.request.id != requestId) return null;
    return stored.request.status ==
            McpSensitiveRequestStatus.pendingConfirmation
        ? stored
        : null;
  }

  String _requiredId(Object? value, String name) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 128 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      throw McpDriveException('invalid_arguments', '$name 无效。');
    }
    return value;
  }

  void _expireIfNeeded() {
    final stored = _current;
    if (stored == null) return;
    final request = stored.request;
    final now = _now();
    if ((request.status == McpSensitiveRequestStatus.pendingConfirmation &&
            !now.isBefore(request.expiresAt)) ||
        (request.status == McpSensitiveRequestStatus.approved &&
            request.executionExpiresAt != null &&
            !now.isBefore(request.executionExpiresAt!))) {
      _current = _StoredSensitiveRequest(
        accountUid: stored.accountUid,
        request: request.copyWith(status: McpSensitiveRequestStatus.expired),
      );
      _expiryTimer?.cancel();
      _notify();
    }
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final request = _current?.request;
    if (request == null) return;
    final expiry = switch (request.status) {
      McpSensitiveRequestStatus.pendingConfirmation => request.expiresAt,
      McpSensitiveRequestStatus.approved => request.executionExpiresAt,
      _ => null,
    };
    if (expiry == null) return;
    final delay = expiry.difference(_now());
    _expiryTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      _expireIfNeeded();
      _scheduleExpiry();
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiryTimer?.cancel();
    super.dispose();
  }
}

String _generateRequestId() {
  final random = Random.secure();
  final value = base64Url
      .encode(List<int>.generate(18, (_) => random.nextInt(256)))
      .replaceAll('=', '');
  return 'req_$value';
}

final mcpSensitiveAccessServiceProvider = Provider<McpSensitiveAccessService>((
  ref,
) {
  throw StateError('mcpSensitiveAccessServiceProvider 必须由应用入口覆盖');
});
