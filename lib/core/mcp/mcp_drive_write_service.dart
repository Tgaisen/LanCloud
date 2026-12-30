import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/lanzou_client.dart';
import '../api/models.dart';
import '../app_log.dart';
import '../drive_cache.dart';
import '../drive_mutation_service.dart';
import '../rename_rule.dart';
import 'mcp_drive_service.dart';

final RegExp _unsafeCreateFolderCharacters = RegExp(
  r'''[\$%^!*<>)(+=`'"/:;,? ]''',
);

enum McpDriveChangeKind {
  createFolder,
  renameFolder,
  renameFile,
  moveFile,
  updateFileDescription,
  updateFolderDescription,
  updateFilePassword,
  updateFolderPassword;

  bool get updatesDescription =>
      this == updateFileDescription || this == updateFolderDescription;
}

/// 全部受支持的写入操作；访问偏好缺省时允许其中所有操作。
const Set<McpDriveChangeKind> allMcpDriveChangeKinds = {
  McpDriveChangeKind.createFolder,
  McpDriveChangeKind.renameFolder,
  McpDriveChangeKind.renameFile,
  McpDriveChangeKind.moveFile,
  McpDriveChangeKind.updateFileDescription,
  McpDriveChangeKind.updateFolderDescription,
  McpDriveChangeKind.updateFilePassword,
  McpDriveChangeKind.updateFolderPassword,
};

final class McpDriveActionRequest {
  const McpDriveActionRequest({
    required this.kind,
    this.parentId,
    this.itemId,
    this.targetFolderId,
    this.newName,
    this.description,
    this.password,
  });

  final McpDriveChangeKind kind;
  final String? parentId;
  final String? itemId;
  final String? targetFolderId;
  final String? newName;
  final String? description;
  final String? password;
}

enum McpDrivePlanStatus {
  pendingConfirmation,
  approved,
  applying,
  completed,
  completedWithErrors,
  rejected,
  expired,
  failed,
}

final class McpDrivePlanAction {
  const McpDrivePlanAction({
    required this.kind,
    required this.parentId,
    required this.parentPath,
    this.itemId,
    this.currentName,
    this.newName,
    this.currentDescription,
    this.description,
    this.targetFolderId,
    this.targetFolderPath = const [],
    this.requiresMembership = false,
    this.currentHasPassword = false,
    this.password,
  });

  final McpDriveChangeKind kind;
  final String parentId;
  final List<McpPathEntry> parentPath;
  final String? itemId;
  final String? currentName;
  final String? newName;
  final String? currentDescription;
  final String? description;
  final String? targetFolderId;
  final List<McpPathEntry> targetFolderPath;
  final bool requiresMembership;
  final bool currentHasPassword;
  final String? password;

  String? get parentName => parentPath.isEmpty ? null : parentPath.last.name;

  String? get targetFolderName =>
      targetFolderPath.isEmpty ? null : targetFolderPath.last.name;
}

final class McpDrivePlanActionResult {
  const McpDrivePlanActionResult({
    required this.index,
    required this.kind,
    required this.succeeded,
    this.resultId,
    this.errorCode,
    this.rolledBack = false,
    this.rollbackFailed = false,
  });

  final int index;
  final McpDriveChangeKind kind;
  final bool succeeded;
  final String? resultId;
  final String? errorCode;
  final bool rolledBack;
  final bool rollbackFailed;

  McpDrivePlanActionResult copyWith({
    String? resultId,
    String? errorCode,
    bool? rolledBack,
    bool? rollbackFailed,
  }) => McpDrivePlanActionResult(
    index: index,
    kind: kind,
    succeeded: succeeded,
    resultId: resultId ?? this.resultId,
    errorCode: errorCode ?? this.errorCode,
    rolledBack: rolledBack ?? this.rolledBack,
    rollbackFailed: rollbackFailed ?? this.rollbackFailed,
  );
}

final class McpDrivePlan {
  const McpDrivePlan({
    required this.id,
    required this.accountId,
    required this.accountLabel,
    required this.status,
    required this.actions,
    required this.createdAt,
    required this.expiresAt,
    this.executionExpiresAt,
    this.results = const [],
    this.failureCode,
  });

  final String id;
  final String accountId;
  final String accountLabel;
  final McpDrivePlanStatus status;
  final List<McpDrivePlanAction> actions;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? executionExpiresAt;
  final List<McpDrivePlanActionResult> results;
  final String? failureCode;

  McpDrivePlan copyWith({
    McpDrivePlanStatus? status,
    DateTime? expiresAt,
    DateTime? executionExpiresAt,
    List<McpDrivePlanActionResult>? results,
    String? failureCode,
  }) => McpDrivePlan(
    id: id,
    accountId: accountId,
    accountLabel: accountLabel,
    status: status ?? this.status,
    actions: actions,
    createdAt: createdAt,
    expiresAt: expiresAt ?? this.expiresAt,
    executionExpiresAt: executionExpiresAt ?? this.executionExpiresAt,
    results: results ?? this.results,
    failureCode: failureCode ?? this.failureCode,
  );
}

final class McpPlanConfirmation {
  const McpPlanConfirmation(this.plan);

  final McpDrivePlan plan;
}

final class _StoredPlan {
  const _StoredPlan({required this.accountUid, required this.plan});

  final String accountUid;
  final McpDrivePlan plan;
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

/// 生成、确认并执行可逆网盘写入请求的内存协调器。
///
/// MCP 客户端只能创建和执行写入请求，不能代替用户确认。写入请求、冲突检查和结果都
/// 不写入磁盘；应用重启后所有未应用写入请求自然失效。
final class McpDriveWriteService extends ChangeNotifier {
  factory McpDriveWriteService({
    required McpDriveGateway gateway,
    required McpDriveService reads,
    McpDriveExecutor? executor,
    DriveMutationSink? mutations,
    DateTime Function()? now,
    String Function()? planIdGenerator,
    Duration pendingTtl = const Duration(minutes: 10),
    Duration approvedTtl = const Duration(minutes: 5),
    int maxActions = 20,
  }) => McpDriveWriteService._(
    gateway,
    reads,
    executor ?? McpDriveExecutor(),
    mutations,
    now ?? DateTime.now,
    planIdGenerator ?? _generateWriteRequestId,
    pendingTtl,
    approvedTtl,
    maxActions,
  );

  McpDriveWriteService._(
    this._gateway,
    this._reads,
    this._executor,
    this._mutations,
    this._now,
    this._planIdGenerator,
    this.pendingTtl,
    this.approvedTtl,
    this.maxActions,
  );

  final McpDriveGateway _gateway;
  final McpDriveService _reads;
  final McpDriveExecutor _executor;
  final DriveMutationSink? _mutations;
  final DateTime Function() _now;
  final String Function() _planIdGenerator;
  final Duration pendingTtl;
  final Duration approvedTtl;
  final int maxActions;

  _StoredPlan? _current;
  Timer? _expiryTimer;
  bool _disposed = false;

  McpDrivePlan? get currentPlan => _current?.plan;

  McpPlanConfirmation? get pendingConfirmation {
    final plan = _current?.plan;
    return plan?.status == McpDrivePlanStatus.pendingConfirmation
        ? McpPlanConfirmation(plan!)
        : null;
  }

  Future<McpDrivePlan> prepare({
    String? accountId,
    required List<McpDriveActionRequest> actions,
    bool requireConfirmation = true,
    Set<McpDriveChangeKind> allowedOperations = allMcpDriveChangeKinds,
  }) {
    return _executor.run(() async {
      _expireIfNeeded();
      final current = _current?.plan;
      if (current != null &&
          (current.status == McpDrivePlanStatus.pendingConfirmation ||
              current.status == McpDrivePlanStatus.approved ||
              current.status == McpDrivePlanStatus.applying)) {
        throw McpDriveException(
          'request_in_progress',
          current.status == McpDrivePlanStatus.pendingConfirmation
              ? '已有写入请求正在等待用户在应用中确认。'
              : '已有写入请求尚未执行完成，请先通过 get_drive_request 查看状态。',
        );
      }
      if (actions.isEmpty || actions.length > maxActions) {
        throw McpDriveException(
          'invalid_arguments',
          '写入请求必须包含 1 到 $maxActions 项操作。',
        );
      }
      for (final request in actions) {
        if (!allowedOperations.contains(request.kind)) {
          throw McpDriveException(
            'operation_not_allowed',
            '当前访问权限不允许执行 ${request.kind.name}。',
          );
        }
      }
      final account = _reads.resolveAccount(accountId);
      final cached = <String, _FolderState>{};
      Future<_FolderState> loadFolder(String folderId) async {
        final existing = cached[folderId];
        if (existing != null) return existing;
        final folders = await _gateway.listFolders(account.uid, folderId);
        final files = await _gateway.listFiles(account.uid, folderId);
        final state = _FolderState(
          folders: folders.folders,
          files: files,
          path: folders.path,
        );
        cached[folderId] = state;
        return state;
      }

      final prepared = <McpDrivePlanAction>[];
      final touchedItems = <String>{};
      for (final request in actions) {
        if (request.kind != McpDriveChangeKind.updateFilePassword &&
            request.kind != McpDriveChangeKind.updateFolderPassword &&
            request.password != null) {
          throw const McpDriveException(
            'invalid_arguments',
            '只有修改提取码操作接受 password。',
          );
        }
        switch (request.kind) {
          case McpDriveChangeKind.createFolder:
            if (request.itemId != null || request.targetFolderId != null) {
              throw const McpDriveException(
                'invalid_arguments',
                'create_folder 不接受 item_id 或 target_folder_id。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final name = _validatedName(
              request.newName,
              'new_name',
              RenameTargetKind.folder,
            );
            final description = _validatedDescription(
              request.description ?? '',
            );
            if (_unsafeCreateFolderCharacters.hasMatch(name)) {
              throw const McpDriveException(
                'invalid_arguments',
                'new_name 包含新建文件夹接口会改写的字符。',
              );
            }
            final parent = await loadFolder(parentId);
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(parent, parentId),
                newName: name,
                description: description.isEmpty ? null : description,
              ),
            );
          case McpDriveChangeKind.renameFolder:
            if (request.targetFolderId != null || request.description != null) {
              throw const McpDriveException(
                'invalid_arguments',
                'rename_folder 不接受 target_folder_id 或 description。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final itemId = _requiredId(request.itemId, 'item_id');
            _ensureUniqueItem(itemId, touchedItems);
            final name = _validatedName(
              request.newName,
              'new_name',
              RenameTargetKind.folder,
            );
            final parent = await loadFolder(parentId);
            final current = _findFolder(parent, itemId);
            if (current.name == name) {
              throw const McpDriveException('no_change', '新名称与当前名称相同。');
            }
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(parent, parentId),
                itemId: itemId,
                currentName: current.name,
                newName: name,
              ),
            );
          case McpDriveChangeKind.renameFile:
            if (request.targetFolderId != null || request.description != null) {
              throw const McpDriveException(
                'invalid_arguments',
                'rename_file 不接受 target_folder_id 或 description。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final itemId = _requiredId(request.itemId, 'item_id');
            _ensureUniqueItem(itemId, touchedItems);
            final name = _validatedName(
              request.newName,
              'new_name',
              RenameTargetKind.file,
            );
            final parent = await loadFolder(parentId);
            final current = _findFile(parent, itemId);
            if (current.name == name) {
              throw const McpDriveException('no_change', '新名称与当前名称相同。');
            }
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(parent, parentId),
                itemId: itemId,
                currentName: current.name,
                newName: name,
                requiresMembership: true,
              ),
            );
          case McpDriveChangeKind.moveFile:
            if (request.newName != null || request.description != null) {
              throw const McpDriveException(
                'invalid_arguments',
                'move_file 不接受 new_name 或 description。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final itemId = _requiredId(request.itemId, 'item_id');
            final targetId = _requiredId(
              request.targetFolderId,
              'target_folder_id',
            );
            _ensureUniqueItem(itemId, touchedItems);
            if (parentId == targetId) {
              throw const McpDriveException('no_change', '文件已经在目标文件夹中。');
            }
            final source = await loadFolder(parentId);
            final file = _findFile(source, itemId);
            final target = await loadFolder(targetId);
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(source, parentId),
                itemId: itemId,
                currentName: file.name,
                targetFolderId: targetId,
                targetFolderPath: _folderPath(target, targetId),
              ),
            );
          case McpDriveChangeKind.updateFileDescription:
            if (request.newName != null || request.targetFolderId != null) {
              throw const McpDriveException(
                'invalid_arguments',
                'update_file_description 不接受 new_name 或 target_folder_id。',
              );
            }
            if (request.description == null) {
              throw const McpDriveException(
                'invalid_arguments',
                'update_file_description 必须提供非空 description。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final itemId = _requiredId(request.itemId, 'item_id');
            _ensureUniqueItem(itemId, touchedItems);
            final description = _validatedDescription(request.description);
            if (description.isEmpty) {
              throw const McpDriveException(
                'file_description_cannot_be_empty',
                '蓝奏云不支持清空已设置的文件简介。',
              );
            }
            final parent = await loadFolder(parentId);
            final file = _findFile(parent, itemId);
            final currentDescription = file.hasDes
                ? await _readFileDescription(account.uid, itemId)
                : '';
            if (currentDescription == description) {
              throw const McpDriveException('no_change', '新简介与当前简介相同。');
            }
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(parent, parentId),
                itemId: itemId,
                currentName: file.name,
                currentDescription: currentDescription,
                description: description,
              ),
            );
          case McpDriveChangeKind.updateFolderDescription:
            if (request.newName != null || request.targetFolderId != null) {
              throw const McpDriveException(
                'invalid_arguments',
                'update_folder_description 不接受 new_name 或 target_folder_id。',
              );
            }
            if (request.description == null) {
              throw const McpDriveException(
                'invalid_arguments',
                'update_folder_description 必须提供 description，可为空字符串。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final itemId = _requiredId(request.itemId, 'item_id');
            _ensureUniqueItem(itemId, touchedItems);
            final description = _validatedDescription(request.description);
            final parent = await loadFolder(parentId);
            final folder = _findFolder(parent, itemId);
            if (folder.desc == description) {
              throw const McpDriveException('no_change', '新简介与当前简介相同。');
            }
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(parent, parentId),
                itemId: itemId,
                currentName: folder.name,
                currentDescription: folder.desc,
                description: description,
              ),
            );
          case McpDriveChangeKind.updateFilePassword ||
              McpDriveChangeKind.updateFolderPassword:
            if (request.newName != null ||
                request.targetFolderId != null ||
                request.description != null) {
              throw const McpDriveException(
                'invalid_arguments',
                '修改提取码操作不接受 new_name、target_folder_id 或 description。',
              );
            }
            final parentId = _requiredId(request.parentId, 'parent_id');
            final itemId = _requiredId(request.itemId, 'item_id');
            final itemKind =
                request.kind == McpDriveChangeKind.updateFilePassword
                ? McpDriveItemKind.file
                : McpDriveItemKind.folder;
            final password = _validatedPassword(request.password, itemKind);
            _ensureUniqueItem(itemId, touchedItems);
            final parent = await loadFolder(parentId);
            final String currentName;
            final bool currentHasPassword;
            if (itemKind == McpDriveItemKind.file) {
              final file = _findFile(parent, itemId);
              currentName = file.name;
              currentHasPassword = file.hasPwd;
            } else {
              final folder = _findFolder(parent, itemId);
              currentName = folder.name;
              currentHasPassword = folder.hasPwd;
            }
            if (password.isEmpty && !currentHasPassword) {
              throw const McpDriveException('no_change', '该项目当前没有设置提取码。');
            }
            prepared.add(
              McpDrivePlanAction(
                kind: request.kind,
                parentId: parentId,
                parentPath: _folderPath(parent, parentId),
                itemId: itemId,
                currentName: currentName,
                currentHasPassword: currentHasPassword,
                password: password,
                requiresMembership: password.isEmpty,
              ),
            );
        }
      }

      final now = _now();
      final publicAccountId = _reads.publicAccountId(account.uid);
      final summary = _reads
          .listAccounts()
          .where((item) => item.id == publicAccountId)
          .firstOrNull;
      final plan = McpDrivePlan(
        id: _planIdGenerator(),
        accountId: publicAccountId,
        accountLabel: summary?.label ?? '当前账号',
        status: requireConfirmation
            ? McpDrivePlanStatus.pendingConfirmation
            : McpDrivePlanStatus.approved,
        actions: List.unmodifiable(prepared),
        createdAt: now,
        expiresAt: now.add(requireConfirmation ? pendingTtl : approvedTtl),
        executionExpiresAt: requireConfirmation ? null : now.add(approvedTtl),
      );
      _current = _StoredPlan(accountUid: account.uid, plan: plan);
      _scheduleExpiry();
      _notify();
      return plan;
    });
  }

  McpDrivePlan getPlan(String planId) {
    _expireIfNeeded();
    final stored = _current;
    if (stored == null || stored.plan.id != planId) {
      throw const McpDriveException('request_not_found', '找不到该写入请求或已被新请求替换。');
    }
    return stored.plan;
  }

  bool approve(String planId) {
    _expireIfNeeded();
    final stored = _requirePending(planId);
    if (stored == null) return false;
    final now = _now();
    _current = _StoredPlan(
      accountUid: stored.accountUid,
      plan: stored.plan.copyWith(
        status: McpDrivePlanStatus.approved,
        executionExpiresAt: now.add(approvedTtl),
      ),
    );
    _scheduleExpiry();
    _notify();
    return true;
  }

  bool reject(String planId) {
    _expireIfNeeded();
    final stored = _requirePending(planId);
    if (stored == null) return false;
    _current = _StoredPlan(
      accountUid: stored.accountUid,
      plan: stored.plan.copyWith(status: McpDrivePlanStatus.rejected),
    );
    _expiryTimer?.cancel();
    _notify();
    return true;
  }

  /// 访问策略变化时使仍在等待确认的写入请求立即失效。
  bool rejectPending() {
    _expireIfNeeded();
    final pending = _current?.plan;
    if (pending?.status != McpDrivePlanStatus.pendingConfirmation) {
      return false;
    }
    return reject(pending!.id);
  }

  Future<McpDrivePlanApplyResult> apply(String planId) async {
    _expireIfNeeded();
    final stored = _current;
    if (stored == null || stored.plan.id != planId) {
      throw const McpDriveException('request_not_found', '找不到该写入请求或已被新请求替换。');
    }
    switch (stored.plan.status) {
      case McpDrivePlanStatus.pendingConfirmation:
        throw const McpDriveException(
          'confirmation_required',
          '写入请求尚未得到用户在应用中的确认。',
        );
      case McpDrivePlanStatus.rejected:
        throw const McpDriveException('approval_rejected', '用户已拒绝该写入请求。');
      case McpDrivePlanStatus.expired:
        throw const McpDriveException('approval_expired', '写入请求已过期，请重新生成。');
      case McpDrivePlanStatus.applying:
        throw const McpDriveException('request_in_progress', '该写入请求正在执行。');
      case McpDrivePlanStatus.completed:
      case McpDrivePlanStatus.completedWithErrors:
      case McpDrivePlanStatus.failed:
        throw const McpDriveException('request_finished', '该写入请求已经结束，不能重复执行。');
      case McpDrivePlanStatus.approved:
        break;
    }

    final applying = stored.plan.copyWith(status: McpDrivePlanStatus.applying);
    _current = _StoredPlan(accountUid: stored.accountUid, plan: applying);
    _expiryTimer?.cancel();
    _notify();

    try {
      final result = await _executor.run(() async {
        try {
          await _preflight(stored.accountUid, applying.actions);
        } on McpDriveException catch (error) {
          final failed = applying.copyWith(
            status: McpDrivePlanStatus.failed,
            failureCode: error.code,
          );
          _current = _StoredPlan(accountUid: stored.accountUid, plan: failed);
          _notify();
          rethrow;
        } catch (error, stack) {
          AppLog.instance.error('mcp_write_preflight', error, stack);
          const failure = McpDriveException(
            'preflight_failed',
            '无法重新检查网盘状态，写入请求未执行。',
          );
          final failed = applying.copyWith(
            status: McpDrivePlanStatus.failed,
            failureCode: failure.code,
          );
          _current = _StoredPlan(accountUid: stored.accountUid, plan: failed);
          _notify();
          throw failure;
        }

        final results = <McpDrivePlanActionResult>[];
        for (var i = 0; i < applying.actions.length; i++) {
          final action = applying.actions[i];
          try {
            final resultId = await _executeAction(stored.accountUid, action);
            final mutations = _mutations;
            if (mutations != null) {
              await mutations.record(
                _mutationForAction(stored.accountUid, action),
              );
            }
            results.add(
              McpDrivePlanActionResult(
                index: i,
                kind: action.kind,
                succeeded: true,
                resultId: resultId,
              ),
            );
          } catch (error, stack) {
            AppLog.instance.error('mcp_write', error, stack);
            final failure = _executionFailure(error);
            results.add(
              McpDrivePlanActionResult(
                index: i,
                kind: action.kind,
                succeeded: false,
                errorCode: failure,
              ),
            );
          }
        }
        final allSucceeded = results.every((item) => item.succeeded);
        if (!allSucceeded) {
          // 简介更新失败时尽量回滚本写入请求中已经成功的简介变更；其它类型
          // 仍沿用既有的部分成功语义，不做不可靠的逆向猜测。
          for (var i = results.length - 1; i >= 0; i--) {
            final item = results[i];
            if (!item.succeeded) continue;
            final action = applying.actions[item.index];
            if (!action.kind.updatesDescription) continue;
            try {
              await _restoreDescription(stored.accountUid, action);
              results[i] = item.copyWith(rolledBack: true);
            } catch (error, stack) {
              AppLog.instance.error('mcp_write_rollback', error, stack);
              results[i] = item.copyWith(rollbackFailed: true);
            }
          }
        }
        final finished = applying.copyWith(
          status: allSucceeded
              ? McpDrivePlanStatus.completed
              : McpDrivePlanStatus.completedWithErrors,
          results: List.unmodifiable(results),
        );
        _current = _StoredPlan(accountUid: stored.accountUid, plan: finished);
        _notify();
        return McpDrivePlanApplyResult(plan: finished);
      });
      return result;
    } on McpDriveException catch (error) {
      if (error.code == 'busy' &&
          _current?.plan.status == McpDrivePlanStatus.applying) {
        _current = _StoredPlan(
          accountUid: stored.accountUid,
          plan: applying.copyWith(status: McpDrivePlanStatus.approved),
        );
        _scheduleExpiry();
        _notify();
      }
      rethrow;
    }
  }

  Future<void> _preflight(String uid, List<McpDrivePlanAction> actions) async {
    final cached = <String, _FolderState>{};
    Future<_FolderState> load(String folderId) async {
      final existing = cached[folderId];
      if (existing != null) return existing;
      final folders = await _gateway.listFolders(uid, folderId);
      final files = await _gateway.listFiles(uid, folderId);
      final state = _FolderState(
        folders: folders.folders,
        files: files,
        path: folders.path,
      );
      cached[folderId] = state;
      return state;
    }

    for (final action in actions) {
      switch (action.kind) {
        case McpDriveChangeKind.createFolder:
          final parent = await load(action.parentId);
          _ensureFolderUnchanged(parent, action.parentId, action.parentPath);
        case McpDriveChangeKind.renameFolder:
          final parent = await load(action.parentId);
          _ensureFolderUnchanged(parent, action.parentId, action.parentPath);
          final current = _findFolder(parent, action.itemId!);
          _ensureUnchanged(current.name, action.currentName!);
        case McpDriveChangeKind.renameFile:
          final parent = await load(action.parentId);
          _ensureFolderUnchanged(parent, action.parentId, action.parentPath);
          final current = _findFile(parent, action.itemId!);
          _ensureUnchanged(current.name, action.currentName!);
        case McpDriveChangeKind.moveFile:
          final source = await load(action.parentId);
          _ensureFolderUnchanged(source, action.parentId, action.parentPath);
          final current = _findFile(source, action.itemId!);
          _ensureUnchanged(current.name, action.currentName!);
          final target = await load(action.targetFolderId!);
          _ensureFolderUnchanged(
            target,
            action.targetFolderId!,
            action.targetFolderPath,
          );
        case McpDriveChangeKind.updateFileDescription:
          final parent = await load(action.parentId);
          _ensureFolderUnchanged(parent, action.parentId, action.parentPath);
          final current = _findFile(parent, action.itemId!);
          _ensureUnchanged(current.name, action.currentName!);
          final currentDescription = current.hasDes
              ? await _readFileDescription(uid, action.itemId!)
              : '';
          _ensureDescriptionUnchanged(
            currentDescription,
            action.currentDescription ?? '',
          );
        case McpDriveChangeKind.updateFolderDescription:
          final parent = await load(action.parentId);
          _ensureFolderUnchanged(parent, action.parentId, action.parentPath);
          final current = _findFolder(parent, action.itemId!);
          _ensureUnchanged(current.name, action.currentName!);
          _ensureDescriptionUnchanged(
            current.desc,
            action.currentDescription ?? '',
          );
        case McpDriveChangeKind.updateFilePassword ||
            McpDriveChangeKind.updateFolderPassword:
          final parent = await load(action.parentId);
          _ensureFolderUnchanged(parent, action.parentId, action.parentPath);
          final String currentName;
          final bool currentHasPassword;
          if (action.kind == McpDriveChangeKind.updateFilePassword) {
            final current = _findFile(parent, action.itemId!);
            currentName = current.name;
            currentHasPassword = current.hasPwd;
          } else {
            final current = _findFolder(parent, action.itemId!);
            currentName = current.name;
            currentHasPassword = current.hasPwd;
          }
          _ensureUnchanged(currentName, action.currentName!);
          if (currentHasPassword != action.currentHasPassword) {
            throw const McpDriveException(
              'request_stale',
              '项目的提取码状态已发生变化，写入请求未执行。',
            );
          }
      }
    }
  }

  Future<String?> _executeAction(String uid, McpDrivePlanAction action) async {
    switch (action.kind) {
      case McpDriveChangeKind.createFolder:
        return _gateway.createFolder(
          uid,
          action.parentId,
          action.newName!,
          description: action.description ?? '',
        );
      case McpDriveChangeKind.renameFolder:
        await _gateway.renameFolder(uid, action.itemId!, action.newName!);
      case McpDriveChangeKind.renameFile:
        await _gateway.renameFile(uid, action.itemId!, action.newName!);
      case McpDriveChangeKind.moveFile:
        await _gateway.moveFile(uid, action.itemId!, action.targetFolderId!);
      case McpDriveChangeKind.updateFileDescription:
        await _gateway.setFileDescription(
          uid,
          action.itemId!,
          action.description ?? '',
        );
      case McpDriveChangeKind.updateFolderDescription:
        await _gateway.setFolderDescription(
          uid,
          action.itemId!,
          action.description ?? '',
        );
      case McpDriveChangeKind.updateFilePassword:
        await _gateway.setFilePassword(uid, action.itemId!, action.password!);
      case McpDriveChangeKind.updateFolderPassword:
        await _gateway.setFolderPassword(uid, action.itemId!, action.password!);
    }
    return null;
  }

  DriveMutation _mutationForAction(String uid, McpDrivePlanAction action) =>
      DriveMutation(
        accountUid: uid,
        kind: switch (action.kind) {
          McpDriveChangeKind.createFolder => DriveMutationKind.createFolder,
          McpDriveChangeKind.renameFolder => DriveMutationKind.renameFolder,
          McpDriveChangeKind.renameFile => DriveMutationKind.renameFile,
          McpDriveChangeKind.moveFile => DriveMutationKind.moveFile,
          McpDriveChangeKind.updateFileDescription =>
            DriveMutationKind.updateFileDescription,
          McpDriveChangeKind.updateFolderDescription =>
            DriveMutationKind.updateFolderDescription,
          McpDriveChangeKind.updateFilePassword =>
            DriveMutationKind.updateFilePassword,
          McpDriveChangeKind.updateFolderPassword =>
            DriveMutationKind.updateFolderPassword,
        },
        parentId: action.parentId,
        targetFolderId: action.kind == McpDriveChangeKind.moveFile
            ? action.targetFolderId
            : null,
        itemId: action.itemId,
      );

  _StoredPlan? _requirePending(String planId) {
    final stored = _current;
    if (stored == null || stored.plan.id != planId) return null;
    return stored.plan.status == McpDrivePlanStatus.pendingConfirmation
        ? stored
        : null;
  }

  void _ensureUniqueItem(String itemId, Set<String> touched) {
    if (!touched.add(itemId)) {
      throw const McpDriveException('duplicate_item', '同一项目在一个写入请求中只能出现一次。');
    }
  }

  LzFolder _findFolder(_FolderState state, String id) {
    for (final folder in state.folders) {
      if (folder.id == id) return folder;
    }
    throw McpDriveException('request_stale', '文件夹“$id”已不在原位置，写入请求未执行。');
  }

  LzFile _findFile(_FolderState state, String id) {
    for (final file in state.files) {
      if (file.id == id) return file;
    }
    throw McpDriveException('request_stale', '文件“$id”已不在原位置，写入请求未执行。');
  }

  void _ensureUnchanged(String current, String expected) {
    if (current != expected) {
      throw McpDriveException(
        'request_stale',
        '项目名称已从“$expected”变为“$current”，写入请求未执行。',
      );
    }
  }

  void _ensureFolderUnchanged(
    _FolderState state,
    String folderId,
    List<McpPathEntry> expected,
  ) {
    final current = _folderPath(state, folderId);
    final unchanged =
        current.length == expected.length &&
        List.generate(current.length, (index) => index).every(
          (index) =>
              current[index].id == expected[index].id &&
              current[index].name == expected[index].name,
        );
    if (!unchanged) {
      throw const McpDriveException('request_stale', '目标文件夹的名称或位置已变化，写入请求未执行。');
    }
  }

  List<McpPathEntry> _folderPath(_FolderState state, String folderId) {
    if (folderId == McpDriveService.defaultFolderId) return const [];
    if (state.path.isEmpty) {
      return List.unmodifiable([McpPathEntry(id: folderId, name: folderId)]);
    }
    return List.unmodifiable([
      for (final node in state.path) McpPathEntry(id: node.id, name: node.name),
    ]);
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

  String _validatedName(Object? value, String field, RenameTargetKind kind) {
    if (value is! String) {
      throw McpDriveException('invalid_arguments', '$field 必须是字符串。');
    }
    final name = value.trim();
    if (name.isEmpty || name.length > 100 || name != value) {
      throw McpDriveException(
        'invalid_arguments',
        '$field 去除首尾空白后必须为 1 到 100 个字符。',
      );
    }
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(name) ||
        containsInvalidRenameCharacters(name, kind)) {
      throw McpDriveException('invalid_arguments', '$field 包含不允许的字符。');
    }
    return name;
  }

  String _validatedDescription(Object? value) {
    if (value is! String) {
      throw const McpDriveException('invalid_arguments', 'description 必须是字符串。');
    }
    final description = value.trim();
    if (description.length > 1000 || description.contains('\u0000')) {
      throw const McpDriveException(
        'invalid_arguments',
        'description 最多 1000 个字符且不能包含空字符。',
      );
    }
    return description;
  }

  String _validatedPassword(Object? value, McpDriveItemKind kind) {
    if (value is! String) {
      throw const McpDriveException('invalid_arguments', 'password 必须是字符串。');
    }
    final password = value.trim();
    if (password.isEmpty) return '';
    final maxLength = kind == McpDriveItemKind.file ? 6 : 12;
    if (password.length < 2 ||
        password.length > maxLength ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(password)) {
      throw McpDriveException(
        'invalid_arguments',
        kind == McpDriveItemKind.file
            ? '文件提取码必须为 2 到 6 个字符。'
            : '文件夹提取码必须为 2 到 12 个字符。',
      );
    }
    return password;
  }

  Future<String> _readFileDescription(String uid, String fileId) async {
    try {
      return (await _gateway.fileDescription(uid, fileId)).trim();
    } catch (error) {
      throw McpDriveException('upstream_failed', '无法读取文件当前简介：$error');
    }
  }

  Future<void> _restoreDescription(
    String uid,
    McpDrivePlanAction action,
  ) async {
    final previous = action.currentDescription ?? '';
    switch (action.kind) {
      case McpDriveChangeKind.updateFileDescription:
        if (previous.isEmpty) {
          throw const McpDriveException(
            'file_description_cannot_be_empty',
            '蓝奏云不支持将已设置的文件简介恢复为空。',
          );
        }
        await _gateway.setFileDescription(uid, action.itemId!, previous);
      case McpDriveChangeKind.updateFolderDescription:
        await _gateway.setFolderDescription(uid, action.itemId!, previous);
      case McpDriveChangeKind.createFolder ||
          McpDriveChangeKind.renameFolder ||
          McpDriveChangeKind.renameFile ||
          McpDriveChangeKind.moveFile ||
          McpDriveChangeKind.updateFilePassword ||
          McpDriveChangeKind.updateFolderPassword:
        return;
    }
  }

  void _ensureDescriptionUnchanged(String current, String expected) {
    if (current != expected) {
      throw const McpDriveException('request_stale', '项目简介已发生变化，写入请求未执行。');
    }
  }

  String _executionFailure(Object error) {
    if (error is LanzouException &&
        error.code == LanzouErrorCode.renameRequiresMembership) {
      return 'membership_required';
    }
    if (error is LanzouException &&
        (error.code == LanzouErrorCode.updateFilePasswordFailed ||
            error.code == LanzouErrorCode.updateFolderPasswordFailed)) {
      return 'password_update_failed';
    }
    return 'upstream_failed';
  }

  void _expireIfNeeded() {
    final stored = _current;
    if (stored == null) return;
    final plan = stored.plan;
    final now = _now();
    if ((plan.status == McpDrivePlanStatus.pendingConfirmation &&
            !now.isBefore(plan.expiresAt)) ||
        (plan.status == McpDrivePlanStatus.approved &&
            plan.executionExpiresAt != null &&
            !now.isBefore(plan.executionExpiresAt!))) {
      _current = _StoredPlan(
        accountUid: stored.accountUid,
        plan: plan.copyWith(status: McpDrivePlanStatus.expired),
      );
      _expiryTimer?.cancel();
      _notify();
    }
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final plan = _current?.plan;
    if (plan == null) return;
    final expiry = switch (plan.status) {
      McpDrivePlanStatus.pendingConfirmation => plan.expiresAt,
      McpDrivePlanStatus.approved => plan.executionExpiresAt,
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

final class McpDrivePlanApplyResult {
  const McpDrivePlanApplyResult({required this.plan});

  final McpDrivePlan plan;
}

String _generateWriteRequestId() {
  final random = Random.secure();
  final value = base64Url
      .encode(List<int>.generate(18, (_) => random.nextInt(256)))
      .replaceAll('=', '');
  return 'req_$value';
}

final mcpDriveWriteServiceProvider = Provider<McpDriveWriteService>((ref) {
  throw StateError('mcpDriveWriteServiceProvider 必须由应用入口覆盖');
});
