import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../api/lanzou_client.dart';
import '../api/models.dart';
import '../app_cache.dart';
import '../download_target.dart';
import '../drive_cache.dart';
import '../foreground_task_coordinator.dart';
import '../notifications.dart';
import '../saf_storage.dart';
import '../saved_file.dart';
import '../shared_downloads_gateway.dart';
import '../upload_policy.dart';
import 'resumable_downloader.dart';
import 'transfer_dependencies.dart';
import 'transfer_issue.dart';
import 'transfer_time_limit.dart';
import 'upload_rename.dart';

enum TransferKind { upload, download }

enum UploadAddResult { pending, queued, skippedOversize, skippedUnsupported }

extension UploadAddResultStatus on UploadAddResult {
  /// 任务已成功保存；具体是待开始还是排队中由自动开始设置决定。
  bool get accepted =>
      this == UploadAddResult.pending || this == UploadAddResult.queued;
}

enum TransferStatus {
  pending,
  queued,
  resolving,
  running,
  resuming,
  paused,
  saving,
  skipped,
  done,
  failed,
  canceled,
}

const int _downloadChallengeProbeBytes = 64 * 1024;

class _DownloadChallengeException implements Exception {
  const _DownloadChallengeException();
}

class TransferTask {
  TransferTask({
    required this.id,
    required this.kind,
    required this.name,
    required this.accountUid,
    this.total = 0,
    this.folderId = '',
    this.folderName = '',
    this.localFilePath = '',
    this.url = '',
    this.referer = '',
    this.pwd = '',
    this.streamFactory,
    this.sourceSize = 0,
    this.via,
    this.refId,
  });

  final String id;
  final TransferKind kind;
  String name;
  final String accountUid;
  String folderId;
  String folderName;
  final String localFilePath;

  /// 解析后的直链。应用重启后为空，重试时会按 [referer] 重新解析。
  String url;

  /// 分享链接（下载来源）：重试时用它重新解析直链，也用作下载请求的 Referer。
  final String referer;

  /// 分享密码（无密码为空串）：应用重启后重试解析用。
  final String pwd;

  final Stream<List<int>> Function()? streamFactory;
  final int sourceSize;

  /// 下载走的客户端（带解析时拿到的 Cookie 等）；重启后重试时会换回
  /// 新解析用的客户端，所以不是 final。
  LanzouClient? via;
  final String? refId;
  CancelToken cancelToken = CancelToken();

  int total;
  int received = 0;
  DateTime _lastProgressNotification = DateTime.fromMillisecondsSinceEpoch(0);
  TransferStatus status = TransferStatus.queued;
  String? error;
  String? savedPath;
  String? partialPath;

  /// 正在导出到最终目录；从 `saving` 恢复后也保持为 true，用于识别只需重做
  /// 本地导出的任务。跨进程由数据库里的 `saving` 状态重新建立。
  bool exporting = false;
  bool autoRefreshTried = false;

  /// 切换账号导致的主动中断：Dio 取消后仍把任务保留为失败，供切回账号后重试。
  bool interruptedByAccountSwitch = false;

  /// Android 15+ dataSync 时长达到系统上限导致的中断；失败后保留重试入口。
  bool interruptedBySystemTimeLimit = false;

  /// 已被用户删除：进行中的任务结束后不再写回记录。
  bool removed = false;

  double get progress =>
      total > 0 ? (received / total).clamp(0, 1).toDouble() : 0;

  bool shouldNotifyProgress(DateTime now, Duration interval) {
    if (now.difference(_lastProgressNotification) < interval) return false;
    _lastProgressNotification = now;
    return true;
  }

  /// 开始新传输阶段时立即允许一个进度样本，避免沿用上一阶段的节流时间。
  void restartProgressWindow() {
    _lastProgressNotification = DateTime.fromMillisecondsSinceEpoch(0);
  }
}

class TransferManager extends ChangeNotifier {
  TransferManager.withDependencies(
    TransferDependencies dependencies, {
    TransferNotificationSink? notifications,
    SharedDownloadsGateway? sharedDownloads,
    TransferDownloader? downloader,
    ForegroundTaskCoordinator? foregroundTasks,
    this.timeLimitMonitor,
    this._progressUpdateInterval = const Duration(seconds: 1),
  }) : _dependencies = dependencies,
       _notifications = notifications ?? NotificationService.instance,
       _sharedDownloads =
           sharedDownloads ?? const PlatformSharedDownloadsGateway(),
       _downloader =
           downloader ??
           DioTransferDownloader(
             segmentConnectionsProvider: () =>
                 dependencies.settings.downloadConnections,
           ),
       _foregroundTasks =
           foregroundTasks ?? ForegroundTaskCoordinator.instance {
    _restore();
  }

  static const int maxUploads = 1;
  static const int maxDownloads = 3;

  final TransferDependencies _dependencies;
  final Duration _progressUpdateInterval;
  final TransferNotificationSink _notifications;
  final SharedDownloadsGateway _sharedDownloads;
  final TransferDownloader _downloader;
  final ForegroundTaskCoordinator _foregroundTasks;
  final TransferTimeLimitMonitor? timeLimitMonitor;
  final List<TransferTask> tasks = [];
  final List<void Function(TransferTask)> _taskListeners = [];
  final Map<String, Future<void>> _activeStarts = {};

  /// `resume` / `retry` 已确认中转文件完整、等待调度直接进入导出阶段的任务。
  final Set<String> _localExportReady = <String>{};
  final Set<String> _notificationsNeedResync = {};
  int _seq = 0;
  bool _resettingForDataReset = false;
  bool _appInForeground = true;

  /// 测试注入：重启后重试时用来重新解析直链；默认走账号端口的公开客户端。
  @visibleForTesting
  Future<DirectFile> Function(String shareUrl, String pwd)? debugResolveShare;

  /// 「已加入下载」标记的低频版本号：任务增删 / 状态变化时自增，下载中的进度
  /// 更新**不**触发。列表里的下载标记监听它，避免长列表跟着进度高频重建。
  final ValueNotifier<int> marksRevision = ValueNotifier(0);

  void _bumpMarks() => marksRevision.value += 1;

  void _reportProgress(TransferTask task, int received, int total) {
    if (_resettingForDataReset) return;
    if (!task.shouldNotifyProgress(DateTime.now(), _progressUpdateInterval)) {
      return;
    }
    task.received = received;
    if (total > 0) task.total = total;
    // 下载断点本身由临时文件 / 分片清单保存；这里把界面同频的进度一并落库，
    // 进程退出后恢复为暂停时才能直接显示退出前的进度。上传进度不可续传，
    // 保持只在状态变化时写入。
    if (task.kind == TransferKind.download) {
      unawaited(_persist(task));
    }
    notifyListeners();
    _syncTaskNotification(task);
  }

  /// 某个文件的下载状态（用于「已加入下载」标记）：找最近一条匹配的下载任务，
  /// 已取消的不算。
  ///
  /// [key] 对网盘文件是 `"账号uid:文件id"`（匹配任务的 [TransferTask.refId]），
  /// 对分享文件是分享链接（匹配任务的 [TransferTask.referer]）。
  TransferTask? downloadMarkOf(String key) {
    if (key.isEmpty) return null;
    for (var i = tasks.length - 1; i >= 0; i--) {
      final task = tasks[i];
      if (task.kind != TransferKind.download) continue;
      if (task.status == TransferStatus.canceled) continue;
      if (task.refId == key || task.referer == key) return task;
    }
    return null;
  }

  void addTaskListener(void Function(TransferTask) listener) {
    _taskListeners.add(listener);
  }

  void removeTaskListener(void Function(TransferTask) listener) {
    _taskListeners.remove(listener);
  }

  Future<void> _restore() async {
    try {
      final rows = await _dependencies.store.loadTransfers();
      for (final row in rows) {
        final kind = '${row['kind']}' == 'upload'
            ? TransferKind.upload
            : TransferKind.download;
        final originalStatus = '${row['status']}';
        var status = TransferStatus.values.firstWhere(
          (s) => s.name == originalStatus,
          orElse: () => TransferStatus.failed,
        );
        final recoveringSaving =
            kind == TransferKind.download && status == TransferStatus.saving;
        if (status == TransferStatus.canceled) {
          _notifications.cancelTransferTask('${row['id']}');
          await _dependencies.store.deleteTransfer('${row['id']}');
          continue;
        }
        var error = '${row['error'] ?? ''}';
        if (status == TransferStatus.running ||
            status == TransferStatus.queued ||
            status == TransferStatus.resolving ||
            status == TransferStatus.resuming ||
            status == TransferStatus.saving) {
          // 下载在进程退出后统一进入暂停：未完成时续传，保存阶段则已把完整
          // 文件放进应用专属中转目录，恢复后直接重试导出而不重新走网络。
          if (kind == TransferKind.download) {
            status = TransferStatus.paused;
            error = '';
          } else {
            status = TransferStatus.failed;
            error = NotificationService.i18n?.taskInterrupted ?? '应用已退出，任务中断';
          }
        }
        final task = TransferTask(
          id: '${row['id']}',
          kind: kind,
          name: '${row['name']}',
          // 上传要带账号 Cookie；老记录没存账号时退回到当前激活账号
          accountUid: '${row['account'] ?? ''}'.isEmpty
              ? (_dependencies.accounts.activeUid ?? '')
              : '${row['account']}',
          folderId: '${row['folder_id'] ?? ''}',
          folderName: '${row['folder_name'] ?? ''}',
          localFilePath: '${row['local_path'] ?? ''}',
          referer: '${row['referer'] ?? ''}',
          pwd: '${row['pwd'] ?? ''}',
          refId: '${row['ref'] ?? ''}'.isEmpty ? null : '${row['ref']}',
        );
        task.total = (row['total'] as int?) ?? 0;
        // 保存阶段的中转文件已经是完整下载结果；复制进度只用于中断诊断，
        // 恢复到界面时按满进度展示，避免把尚未发布误认为下载未完成。数据库
        // 里的 saving 行保持原样，实际继续导出时再切回正常的复制进度。
        task.received = recoveringSaving
            ? task.total
            : (row['received'] as int?) ?? 0;
        task.status = status;
        task.exporting = recoveringSaving;
        task.error = error.isEmpty ? null : error;
        final savedPath = '${row['saved_path'] ?? ''}';
        task.savedPath = savedPath.isEmpty ? null : savedPath;
        tasks.add(task);
        if (task.status.name != originalStatus) {
          // 保存阶段保留数据库里的 `saving`：界面按暂停展示，但再次被杀后仍能
          // 恢复为“只需本地导出”；用户点继续时新的状态才会覆盖它。
          if (!recoveringSaving) await _persist(task);
          _notifications.cancelTransferTask(task.id);
        }
        if (task.kind == TransferKind.upload &&
            task.status == TransferStatus.done) {
          await _deleteTemporaryUploadSource(task);
        }
      }
      _bumpMarks();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persist(TransferTask task) async {
    if (_resettingForDataReset || task.removed) return;
    try {
      await _dependencies.store.saveTransfer(
        id: task.id,
        kind: task.kind == TransferKind.upload ? 'upload' : 'download',
        name: task.name,
        status: task.status.name,
        total: task.total,
        received: task.received,
        error: task.error ?? '',
        savedPath: task.savedPath ?? '',
        ref: task.refId ?? '',
        folderId: task.folderId,
        folderName: task.folderName,
        referer: task.referer,
        pwd: task.pwd,
        localPath: task.localFilePath,
        account: task.accountUid,
      );
    } catch (_) {}
  }

  List<TransferTask> byKind(TransferKind kind) =>
      tasks.where((t) => t.kind == kind).toList();

  /// 上传任务所属账号。旧记录没有账号时沿用管理器的兼容规则：
  /// 只在当前账号视图里展示，并继续用当前账号上传。
  bool _uploadBelongsToAccount(TransferTask task, String accountUid) {
    if (task.kind != TransferKind.upload) return false;
    return task.accountUid == accountUid ||
        (task.accountUid.isEmpty && accountUid.isNotEmpty);
  }

  /// 当前账号上传 Tab 可见的任务；下载任务不按账号隔离。
  List<TransferTask> uploadsForAccount(String? accountUid) {
    final uid = accountUid ?? '';
    return tasks
        .where((task) => _uploadBelongsToAccount(task, uid))
        .toList(growable: false);
  }

  bool _isActiveUpload(TransferTask task) =>
      task.kind == TransferKind.upload &&
      (task.status == TransferStatus.queued ||
          task.status == TransferStatus.running ||
          task.status == TransferStatus.saving);

  /// 当前会继续执行或马上被调度的上传数量。
  int get activeUploadCount => tasks.where(_isActiveUpload).length;

  UploadAddResult addUpload({
    required String name,
    required String folderId,
    String folderName = '',
    String path = '',
    Stream<List<int>> Function()? streamFactory,
    int size = 0,
  }) {
    final uid = _dependencies.accounts.activeUid ?? '';
    var effectiveSize = size;
    if (effectiveSize <= 0 && path.isNotEmpty) {
      try {
        effectiveSize = File(path).lengthSync();
      } catch (_) {}
    }
    final uploadPolicy = _uploadPolicyFor(uid);
    final skipReason = _uploadSkipResult(
      name: name,
      size: effectiveSize,
      policy: uploadPolicy,
    );
    final task = TransferTask(
      id: 'u${DateTime.now().millisecondsSinceEpoch}_${_seq++}',
      kind: TransferKind.upload,
      name: name,
      accountUid: uid,
      folderId: folderId,
      folderName: folderName,
      localFilePath: path,
      streamFactory: streamFactory,
      sourceSize: effectiveSize,
    )..total = effectiveSize;
    if (skipReason != null) {
      task.status = TransferStatus.skipped;
      task.error = switch (skipReason) {
        UploadAddResult.skippedOversize => TransferIssue(
          TransferIssueCode.skippedOversize,
          uploadPolicy.limitLabel,
        ).encode(),
        UploadAddResult.skippedUnsupported => const TransferIssue(
          TransferIssueCode.skippedUnsupported,
        ).encode(),
        UploadAddResult.pending || UploadAddResult.queued => null,
      };
    } else if (!_dependencies.settings.autoStartUploads) {
      task.status = TransferStatus.pending;
    }
    tasks.add(task);
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _pump();
    return skipReason ??
        (_dependencies.settings.autoStartUploads
            ? UploadAddResult.queued
            : UploadAddResult.pending);
  }

  LanzouUploadPolicy _uploadPolicyFor(String uid) {
    if (uid.isEmpty || !_dependencies.accounts.hasAccount(uid)) {
      return LanzouUploadPolicy.fallback;
    }
    try {
      return _dependencies.accounts.clientFor(uid).uploadPolicy;
    } catch (_) {
      return LanzouUploadPolicy.fallback;
    }
  }

  UploadAddResult? _uploadSkipResult({
    required String name,
    required int size,
    required LanzouUploadPolicy policy,
  }) {
    if (_dependencies.settings.skipOversizeUploads &&
        size > policy.maxFileBytes) {
      return UploadAddResult.skippedOversize;
    }
    if (_dependencies.settings.skipUnsupportedUploads &&
        !policy.allowsFile(name)) {
      return UploadAddResult.skippedUnsupported;
    }
    return null;
  }

  void addDownload({
    required String url,
    required String name,
    String accountUid = '',
    String referer = '',
    String pwd = '',
    int size = 0,
    LanzouClient? via,
    String? refId,
  }) {
    final task = TransferTask(
      id: 'd${DateTime.now().millisecondsSinceEpoch}_${_seq++}',
      kind: TransferKind.download,
      name: name,
      accountUid: accountUid.isEmpty
          ? (_dependencies.accounts.activeUid ?? '')
          : accountUid,
      url: url,
      referer: referer,
      pwd: pwd,
      via: via,
      refId: refId,
    )..total = size;
    tasks.add(task);
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _pump();
  }

  /// 取消下载或上传等同于删除任务记录；取消后不再保留“已下载”状态。
  void cancel(String id) => removeTask(id);

  /// 暂停下载。只中止网络读取，已写入的 `.part` 文件保留供继续。
  void pause(String id) {
    final task = _find(id);
    if (task == null ||
        task.kind != TransferKind.download ||
        (task.status != TransferStatus.running &&
            task.status != TransferStatus.queued) ||
        task.exporting) {
      return;
    }
    task.status = TransferStatus.paused;
    if (task.cancelToken.isCancelled) {
      task.cancelToken = CancelToken();
    } else {
      task.cancelToken.cancel('user paused');
    }
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _pump();
    _syncTaskNotification(task);
  }

  /// 批量暂停下载：每批只持久化和通知一次，避免整页随任务数反复重建。
  void pauseDownloads(Iterable<String> ids) {
    var changed = false;
    final changedTasks = <TransferTask>[];
    for (final id in ids.toSet()) {
      final task = _find(id);
      if (task == null ||
          task.kind != TransferKind.download ||
          (task.status != TransferStatus.running &&
              task.status != TransferStatus.queued) ||
          task.exporting) {
        continue;
      }
      task.status = TransferStatus.paused;
      if (task.cancelToken.isCancelled) {
        task.cancelToken = CancelToken();
      } else {
        task.cancelToken.cancel('user paused');
      }
      _persist(task);
      changed = true;
      changedTasks.add(task);
    }
    if (!changed) return;
    _bumpMarks();
    notifyListeners();
    _pump();
    for (final task in changedTasks) {
      _syncTaskNotification(task);
    }
  }

  /// 继续暂停的下载；未完成时由下载器读取断点继续，中转文件已完整时直接
  /// 进入保存阶段，不再解析直链或请求网络。
  Future<String?> resume(String id) async {
    final task = _find(id);
    if (task == null ||
        task.kind != TransferKind.download ||
        task.status != TransferStatus.paused) {
      return null;
    }
    task.status = TransferStatus.resuming;
    task.error = null;
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _syncTaskNotification(task);
    final localExport =
        task.exporting && await _hasCompleteStagedDownload(task);
    if (task.removed || task.status != TransferStatus.resuming) return null;
    _localExportReady.remove(task.id);
    if (localExport) _localExportReady.add(task.id);
    if (!localExport) {
      final message = await _ensureDownloadUrl(task);
      if (task.removed) return null;
      if (message != null) {
        task.status = TransferStatus.paused;
        task.error = message;
        _bumpMarks();
        _persist(task);
        notifyListeners();
        _syncTaskNotification(task);
        return message;
      }
    }
    if (task.status != TransferStatus.resuming) return null;
    task.autoRefreshTried = false;
    task.status = TransferStatus.queued;
    task.error = null;
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _syncTaskNotification(task);
    _pump();
    return null;
  }

  /// 批量恢复暂停的下载，返回无法恢复的任务数。
  ///
  /// 恢复可能需要重新解析直链，因此仍然逐项执行；单项 [resume] 会负责每次
  /// 状态变化的持久化与通知。
  Future<int> resumeDownloads(Iterable<String> ids) async {
    var failed = 0;
    for (final id in ids.toSet()) {
      final message = await resume(id);
      if (message != null) failed += 1;
    }
    return failed;
  }

  /// 重试失败任务。
  ///
  /// 下载任务在应用重启后只剩分享链接（[TransferTask.referer]）与密码，
  /// 通常先重新解析出直链再入队；中转文件已经完整时跳过解析，直接重试导出。
  /// 返回需要提示给用户的错误信息；成功入队（或无需处理）返回 null。
  Future<String?> retry(String id) async {
    final task = _find(id);
    if (task == null || task.status != TransferStatus.failed) return null;
    final expectedStatus = task.status;
    if (task.kind == TransferKind.upload) {
      final message = _applyUploadSourceIssue(task);
      if (message != null) {
        return message;
      }
    }
    if (task.kind == TransferKind.download) {
      final localExport =
          task.exporting && await _hasCompleteStagedDownload(task);
      if (task.removed || task.status != expectedStatus) return null;
      _localExportReady.remove(task.id);
      if (localExport) _localExportReady.add(task.id);
      if (!localExport) {
        final message = await _ensureDownloadUrl(task);
        if (message != null) return message;
        if (task.removed || task.status != expectedStatus) return null;
      }
    }
    task.status = TransferStatus.queued;
    task.error = null;
    task.autoRefreshTried = false;
    task.interruptedByAccountSwitch = false;
    if (task.kind == TransferKind.upload) task.received = 0;
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _syncTaskNotification(task);
    _pump();
    return null;
  }

  ({TransferIssue issue, String message, bool permanent})? _uploadSourceIssue(
    TransferTask task,
  ) {
    final i18n = NotificationService.i18n;
    if (task.localFilePath.isNotEmpty) {
      if (SafStorage.isContentUri(task.localFilePath)) {
        return (
          issue: const TransferIssue(TransferIssueCode.uploadPermissionExpired),
          message: i18n?.retryUploadPermissionExpired ?? '文件访问授权已过期，请重新选择文件上传',
          permanent: true,
        );
      }
      // 源文件路径已持久化，重启后一般还在缓存目录里；被清理掉时提示重选
      if (!File(task.localFilePath).existsSync()) {
        return (
          issue: const TransferIssue(TransferIssueCode.uploadSourceMissing),
          message: i18n?.retryUploadFileGone ?? '源文件已不存在，请重新选择文件上传',
          permanent: true,
        );
      }
    } else if (task.streamFactory == null) {
      // 旧记录没留源文件路径，来源也只是一次性的流：没法继续
      return (
        issue: const TransferIssue(TransferIssueCode.uploadSourceUnavailable),
        message: i18n?.retryUploadUnavailable ?? '应用重启后无法继续该上传，请重新上传',
        permanent: true,
      );
    }
    // 上传必须带账号 Cookie：账号被移除、或记录里没有可用账号时先拦下，
    // 别发出请求让服务端回 "login not"
    if (_uploadAccountUid(task).isEmpty) {
      return (
        issue: const TransferIssue(TransferIssueCode.uploadNeedLogin),
        message: i18n?.uploadNeedLogin ?? '请先登录后再上传',
        permanent: false,
      );
    }
    return null;
  }

  String? _applyUploadSourceIssue(TransferTask task) {
    final issue = _uploadSourceIssue(task);
    if (issue == null) return null;
    if (issue.permanent) task.status = TransferStatus.failed;
    task.error = issue.issue.encode();
    _bumpMarks();
    _persist(task);
    notifyListeners();
    return issue.message;
  }

  /// 用户确认仍然上传后，绕过登录时抓到的上传筛选规则。
  Future<String?> uploadSkipped(String id) async {
    final task = _find(id);
    if (task == null ||
        task.kind != TransferKind.upload ||
        task.status != TransferStatus.skipped) {
      return null;
    }
    final message = _applyUploadSourceIssue(task);
    if (message != null) {
      return message;
    }
    task.status = TransferStatus.queued;
    task.error = null;
    task.received = 0;
    task.autoRefreshTried = false;
    if (task.cancelToken.isCancelled) task.cancelToken = CancelToken();
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _pump();
    return null;
  }

  /// 应用单条或批量上传任务重命名，并重新检查待开始 / 被跳过状态。
  ///
  /// 通过当前上传规则的任务统一回到「待开始」，避免改名后直接绕过用户
  /// 关闭自动开始上传的选择；仍不符合规则的任务继续留在「被跳过」。
  int renameUploads(Iterable<UploadRenameChange> changes) {
    var changed = 0;
    for (final change in changes) {
      final task = _find(change.id);
      if (task == null ||
          task.kind != TransferKind.upload ||
          (task.status != TransferStatus.pending &&
              task.status != TransferStatus.skipped) ||
          change.newName.trim().isEmpty ||
          change.newName == task.name) {
        continue;
      }

      task.name = change.newName;
      final policy = _uploadPolicyFor(_policyUidFor(task));
      final skipReason = _uploadSkipResult(
        name: task.name,
        size: _sourceSizeOf(task),
        policy: policy,
      );
      if (skipReason == null) {
        task.status = TransferStatus.pending;
        task.error = null;
      } else {
        task.status = TransferStatus.skipped;
        task.error = _encodedSkipReason(skipReason, policy);
      }
      _persist(task);
      changed += 1;
    }
    if (changed == 0) return 0;
    _bumpMarks();
    notifyListeners();
    return changed;
  }

  /// 修改待开始上传的目标目录。账号在应用内切换后目录 ID 不再可靠，
  /// 因此这里必须同时校验任务仍属于指定账号。
  int movePendingUploads({
    required Iterable<String> ids,
    required String folderId,
    required String folderName,
    required String accountUid,
  }) {
    if (folderId.trim().isEmpty ||
        accountUid != (_dependencies.accounts.activeUid ?? '')) {
      return 0;
    }
    var changed = 0;
    for (final id in ids.toSet()) {
      final task = _find(id);
      if (task == null ||
          !_uploadBelongsToAccount(task, accountUid) ||
          task.status != TransferStatus.pending) {
        continue;
      }
      if (task.folderId == folderId && task.folderName == folderName) {
        continue;
      }
      task.folderId = folderId;
      task.folderName = folderName;
      _persist(task);
      changed += 1;
    }
    if (changed == 0) return 0;
    notifyListeners();
    return changed;
  }

  /// 手动开始待开始的上传任务，返回实际转入调度的数量。
  ///
  /// 源文件或账号不可用的任务不会入队：永久失效转为失败，登录等可恢复问题
  /// 继续保留在待开始，等待用户处理后再次点击上传。
  int startUploads(Iterable<String> ids) {
    var started = 0;
    var changed = false;
    for (final id in ids.toSet()) {
      final task = _find(id);
      if (task == null ||
          task.kind != TransferKind.upload ||
          task.status != TransferStatus.pending) {
        continue;
      }
      final issue = _uploadSourceIssue(task);
      if (issue != null) {
        if (issue.permanent) task.status = TransferStatus.failed;
        task.error = issue.issue.encode();
        _persist(task);
        changed = true;
        continue;
      }
      task.status = TransferStatus.queued;
      task.error = null;
      task.received = 0;
      task.autoRefreshTried = false;
      if (task.cancelToken.isCancelled) task.cancelToken = CancelToken();
      _persist(task);
      started += 1;
      changed = true;
    }
    if (!changed) return 0;
    _bumpMarks();
    notifyListeners();
    _pump();
    return started;
  }

  Future<String?> _ensureDownloadUrl(TransferTask task) async {
    if (task.kind != TransferKind.download || task.url.isNotEmpty) return null;
    final i18n = NotificationService.i18n;
    if (task.referer.isEmpty) {
      final message = i18n?.retryUnavailable ?? '应用重启后请重新发起下载';
      task.error = message;
      _persist(task);
      notifyListeners();
      return message;
    }
    task.error = i18n?.retryResolving ?? '正在重新解析下载链接…';
    notifyListeners();
    try {
      final DirectFile direct;
      final resolver = debugResolveShare;
      if (resolver != null) {
        direct = await resolver(task.referer, task.pwd);
        task.via = null;
      } else {
        final client = _dependencies.accounts.publicClient;
        direct = await client.resolveFileShare(task.referer, pwd: task.pwd);
        task.via = client;
      }
      if (task.removed) return null;
      task.url = direct.url;
      return null;
    } catch (e) {
      if (task.removed) return null;
      final message = i18n?.retryResolveFailed('$e') ?? '重新解析下载链接失败：$e';
      task.error = message;
      _persist(task);
      notifyListeners();
      return message;
    }
  }

  /// 清空指定类型的已完成任务，返回快照供调用方处理本地文件。
  List<TransferTask> clearCompleted(
    TransferKind kind, {
    String? uploadAccountUid,
  }) {
    final removed = tasks
        .where(
          (t) =>
              t.kind == kind &&
              t.status == TransferStatus.done &&
              (kind != TransferKind.upload ||
                  uploadAccountUid == null ||
                  _uploadBelongsToAccount(t, uploadAccountUid)),
        )
        .toList(growable: false);
    if (removed.isEmpty) return const <TransferTask>[];
    removeTasks([for (final task in removed) task.id]);
    return removed;
  }

  /// 清空指定类型的失败任务。
  List<TransferTask> clearFailed(
    TransferKind kind, {
    String? uploadAccountUid,
  }) {
    final removed = tasks
        .where(
          (t) =>
              t.kind == kind &&
              t.status == TransferStatus.failed &&
              (kind != TransferKind.upload ||
                  uploadAccountUid == null ||
                  _uploadBelongsToAccount(t, uploadAccountUid)),
        )
        .toList(growable: false);
    if (removed.isEmpty) return const <TransferTask>[];
    removeTasks([for (final task in removed) task.id]);
    return removed;
  }

  /// 清空「被跳过」的上传记录。
  List<TransferTask> clearSkippedUploads({String? uploadAccountUid}) {
    final removed = tasks
        .where(
          (task) =>
              task.kind == TransferKind.upload &&
              task.status == TransferStatus.skipped &&
              (uploadAccountUid == null ||
                  _uploadBelongsToAccount(task, uploadAccountUid)),
        )
        .toList(growable: false);
    if (removed.isEmpty) return const <TransferTask>[];
    removeTasks([for (final task in removed) task.id]);
    return removed;
  }

  /// 清空待开始的上传记录。
  List<TransferTask> clearPendingUploads({String? uploadAccountUid}) {
    final removed = tasks
        .where(
          (task) =>
              task.kind == TransferKind.upload &&
              task.status == TransferStatus.pending &&
              (uploadAccountUid == null ||
                  _uploadBelongsToAccount(task, uploadAccountUid)),
        )
        .toList(growable: false);
    if (removed.isEmpty) return const <TransferTask>[];
    removeTasks([for (final task in removed) task.id]);
    return removed;
  }

  String _policyUidFor(TransferTask task) {
    if (task.accountUid.isNotEmpty) return task.accountUid;
    return _dependencies.accounts.activeUid ?? '';
  }

  int _sourceSizeOf(TransferTask task) =>
      task.sourceSize > 0 ? task.sourceSize : task.total;

  String _encodedSkipReason(UploadAddResult reason, LanzouUploadPolicy policy) {
    return switch (reason) {
      UploadAddResult.skippedOversize => TransferIssue(
        TransferIssueCode.skippedOversize,
        policy.limitLabel,
      ).encode(),
      UploadAddResult.skippedUnsupported => const TransferIssue(
        TransferIssueCode.skippedUnsupported,
      ).encode(),
      UploadAddResult.pending || UploadAddResult.queued => '',
    };
  }

  /// 删除一条传输记录：进行中的先取消，避免残留记录被写回。
  void removeTask(String id) {
    final task = _find(id);
    if (task == null) return;
    _localExportReady.remove(id);
    task.removed = true;
    final active =
        task.status == TransferStatus.running ||
        task.status == TransferStatus.saving;
    if (active) {
      task.status = TransferStatus.canceled;
      if (!task.cancelToken.isCancelled) {
        task.cancelToken.cancel('removed');
      }
    } else {
      unawaited(_deletePartial(task));
      unawaited(_deleteTemporaryUploadSource(task));
    }
    tasks.remove(task);
    _notifications.cancelTransferTask(task.id);
    _dependencies.store.deleteTransfer(id).catchError((_) {});
    _bumpMarks();
    notifyListeners();
    _pump();
  }

  /// 批量删除传输记录：一次通知、一次落库，列表整体刷新一遍
  /// （逐条删时每条都会重播一次列表动画，条目多时又卡又乱）。
  void removeTasks(List<String> ids) {
    final removed = <String>[];
    final sourceCleanup = <TransferTask>[];
    for (final id in ids) {
      final task = _find(id);
      if (task == null) continue;
      _localExportReady.remove(id);
      task.removed = true;
      final active =
          task.status == TransferStatus.running ||
          task.status == TransferStatus.saving;
      if (active) {
        task.status = TransferStatus.canceled;
        if (!task.cancelToken.isCancelled) {
          task.cancelToken.cancel('removed');
        }
      } else {
        unawaited(_deletePartial(task));
        sourceCleanup.add(task);
      }
      tasks.remove(task);
      _notifications.cancelTransferTask(task.id);
      removed.add(id);
    }
    if (removed.isEmpty) return;
    _dependencies.store.deleteTransfers(removed).catchError((_) {});
    for (final task in sourceCleanup) {
      unawaited(_deleteTemporaryUploadSource(task));
    }
    _bumpMarks();
    notifyListeners();
    _pump();
  }

  TransferTask? _find(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  void _launch(TransferTask task) {
    final future = _start(task);
    _activeStarts[task.id] = future;
    unawaited(
      future.whenComplete(() {
        _activeStarts.remove(task.id);
      }),
    );
  }

  /// 中断所有会继续执行的上传，并把记录保留为可重试的失败任务。
  ///
  /// 先同步把排队任务移出调度，再等待正在运行的请求完成取消，避免账号已经
  /// 切换后旧请求仍在收尾，或取消一个任务后调度器又启动下一个旧账号任务。
  Future<int> interruptActiveUploads() async {
    final active = tasks.where(_isActiveUpload).toList(growable: false);
    if (active.isEmpty) return 0;
    const issue = TransferIssue(
      TransferIssueCode.uploadInterruptedByAccountSwitch,
    );
    for (final task in active) {
      task.interruptedByAccountSwitch = true;
      task.status = TransferStatus.failed;
      task.error = issue.encode();
      if (!task.cancelToken.isCancelled) {
        task.cancelToken.cancel('account-switch');
      }
      _persist(task);
    }
    _bumpMarks();
    notifyListeners();
    final running = <Future<void>>[
      for (final task in active) ?_activeStarts[task.id],
    ];
    if (running.isNotEmpty) {
      await Future.wait(running);
    }
    _pump();
    return active.length;
  }

  /// 是否存在排队、解析、传输或保存中的任务。
  bool get hasActiveTransfers =>
      tasks.any((task) => _isActiveTransferStatus(task.status));

  /// 删除全部本机数据前停止调度、取消全部传输并等待在途请求退出。
  ///
  /// 这里不删除数据库记录，因为调用方随后会直接删除整个数据库。
  Future<void> cancelAllForDataReset() async {
    if (_resettingForDataReset) return;
    _resettingForDataReset = true;
    final running = _activeStarts.values.toList(growable: false);
    final cancelledTasks = List<TransferTask>.of(tasks);
    _localExportReady.clear();
    for (final task in cancelledTasks) {
      task.removed = true;
      if (!task.cancelToken.isCancelled) {
        task.cancelToken.cancel('data-reset');
      }
      _notifications.cancelTransferTask(task.id);
    }
    tasks.clear();
    _bumpMarks();
    notifyListeners();
    if (running.isNotEmpty) {
      await Future.wait(running);
    }
    final cleanup = <Future<void>>[];
    for (final task in cancelledTasks) {
      cleanup.add(_deletePartial(task));
      if (task.kind == TransferKind.upload) {
        cleanup.add(_deleteTemporaryUploadSource(task));
      }
    }
    if (cleanup.isNotEmpty) {
      await Future.wait(cleanup);
    }
    _syncForegroundService();
  }

  void _pump() {
    if (_resettingForDataReset) return;
    var runningUploads = tasks
        .where(
          (t) =>
              t.kind == TransferKind.upload &&
              t.status == TransferStatus.running,
        )
        .length;
    var runningDownloads = tasks
        .where(
          (t) =>
              t.kind == TransferKind.download &&
              (t.status == TransferStatus.running ||
                  t.status == TransferStatus.resolving ||
                  t.status == TransferStatus.resuming),
        )
        .length;
    for (final task in tasks) {
      if (task.status != TransferStatus.queued) continue;
      if (task.kind == TransferKind.upload &&
          runningUploads < _dependencies.settings.maxUploads) {
        runningUploads += 1;
        _launch(task);
      } else if (task.kind == TransferKind.download &&
          runningDownloads < _dependencies.settings.maxDownloads) {
        runningDownloads += 1;
        _launch(task);
      }
    }
    _syncForegroundService();
  }

  /// 有进行中任务时启动前台服务保持后台传输；全部结束则停止服务。
  void _syncForegroundService() {
    final activeCount = tasks
        .where((task) => _isActiveTransferStatus(task.status))
        .length;
    final i18n = NotificationService.i18n;
    final title =
        i18n?.transferForegroundServiceTitle(activeCount) ??
        '正在传输 $activeCount 个任务';
    final text = i18n?.foregroundServiceRunningBody ?? '点按打开应用';
    if (activeCount > 0) {
      _foregroundTasks.acquire(
        ForegroundTaskReason.transfers,
        title: title,
        text: text,
      );
    } else {
      _foregroundTasks.release(ForegroundTaskReason.transfers);
    }
    timeLimitMonitor?.setTransferActive(activeCount > 0);
  }

  /// 由应用根生命周期观察器同步前后台，供 Android 15+ 六小时计时使用。
  void setAppInForeground(bool foreground) {
    _foregroundTasks.setAppInForeground(foreground);
    timeLimitMonitor?.setAppInForeground(foreground);
    final wasForeground = _appInForeground;
    _appInForeground = foreground;
    if (foreground && !wasForeground) _resyncNotificationsAfterForeground();
  }

  /// Android 可能在后台限流通知或停止前台服务；回前台时按真实状态补齐一次。
  void _resyncNotificationsAfterForeground() {
    final dirty = Set<String>.of(_notificationsNeedResync);
    _notificationsNeedResync.clear();
    for (final task in List<TransferTask>.of(tasks)) {
      if (_isActiveTransferStatus(task.status) ||
          task.status == TransferStatus.paused ||
          dirty.contains(task.id)) {
        task.restartProgressWindow();
        _syncTaskNotification(task);
      }
    }
    _syncForegroundService();
    unawaited(_foregroundTasks.verifyRunning());
  }

  /// 达到系统时限前已提醒；到点后暂停可续传下载并中断无法续传的上传。
  void handleSystemTimeLimitReached() {
    if (_resettingForDataReset) return;
    final message =
        NotificationService.i18n?.transferTimeLimitInterrupted ??
        '后台运行达到系统时限，传输已中断，请打开应用后重试';
    var changed = false;
    for (final task in List<TransferTask>.of(tasks)) {
      if (!_isActiveTransferStatus(task.status)) continue;
      if (task.kind == TransferKind.download) {
        if (task.exporting || task.status == TransferStatus.saving) continue;
        task.status = TransferStatus.paused;
        if (task.cancelToken.isCancelled) {
          task.cancelToken = CancelToken();
        } else {
          task.cancelToken.cancel('system time limit');
        }
        _persist(task);
        _syncTaskNotification(task);
        changed = true;
        continue;
      }
      if (task.status != TransferStatus.queued &&
          task.status != TransferStatus.running) {
        continue;
      }
      task.interruptedBySystemTimeLimit = true;
      task.status = TransferStatus.failed;
      task.error = message;
      if (!task.cancelToken.isCancelled) {
        task.cancelToken.cancel('system time limit');
      }
      _persist(task);
      _syncTaskNotification(task);
      changed = true;
    }
    if (!changed) return;
    _bumpMarks();
    notifyListeners();
    _pump();
  }

  static bool _isActiveTransferStatus(TransferStatus status) =>
      status == TransferStatus.queued ||
      status == TransferStatus.resolving ||
      status == TransferStatus.running ||
      status == TransferStatus.resuming ||
      status == TransferStatus.saving;

  Future<void> _start(TransferTask task) async {
    if (_resettingForDataReset) return;
    if (task.cancelToken.isCancelled) task.cancelToken = CancelToken();
    task.restartProgressWindow();
    final localExport = _localExportReady.remove(task.id);
    final needsResolution =
        task.kind == TransferKind.download && task.url.isEmpty && !localExport;
    task.status = localExport
        ? TransferStatus.saving
        : needsResolution
        ? TransferStatus.resolving
        : TransferStatus.running;
    task.error = null;
    _bumpMarks();
    _persist(task);
    notifyListeners();
    _syncTaskNotification(task);
    try {
      if (task.kind == TransferKind.upload) {
        await _runUpload(task);
      } else {
        if (needsResolution) {
          final message = await _ensureDownloadUrl(task);
          if (task.removed || task.status != TransferStatus.resolving) return;
          if (message != null) {
            task.status = TransferStatus.failed;
            task.error = message;
            return;
          }
          task.status = TransferStatus.running;
          task.error = null;
          _bumpMarks();
          _persist(task);
          notifyListeners();
          _syncTaskNotification(task);
        }
        await _runDownload(task);
      }
      if (!task.interruptedByAccountSwitch &&
          !task.interruptedBySystemTimeLimit &&
          task.status != TransferStatus.canceled &&
          task.status != TransferStatus.paused &&
          task.status != TransferStatus.failed) {
        task.status = TransferStatus.done;
      }
    } on DioException catch (e) {
      if (task.interruptedByAccountSwitch ||
          task.interruptedBySystemTimeLimit) {
        task.status = TransferStatus.failed;
      } else if (task.status == TransferStatus.paused) {
        // 暂停保留当前状态，等用户继续。
      } else if (task.status == TransferStatus.canceled ||
          CancelToken.isCancel(e)) {
        task.status = TransferStatus.canceled;
      } else if (task.kind == TransferKind.download &&
          task.referer.isNotEmpty &&
          !task.autoRefreshTried &&
          _shouldRefreshDirectUrl(e.response?.statusCode)) {
        task.autoRefreshTried = true;
        task.url = '';
        task.via = null;
        final message = await _ensureDownloadUrl(task);
        if (task.status == TransferStatus.canceled ||
            task.status == TransferStatus.paused) {
          // 重新解析期间用户已经取消或暂停。
        } else if (message == null && !task.removed) {
          task.status = TransferStatus.queued;
          task.error = null;
        } else {
          task.status = TransferStatus.failed;
          task.error ??= message ?? e.message;
        }
      } else {
        task.status = TransferStatus.failed;
        task.error = _dioMessage(e);
      }
    } on _DownloadChallengeException {
      if (task.interruptedByAccountSwitch ||
          task.interruptedBySystemTimeLimit) {
        task.status = TransferStatus.failed;
      } else if (task.status == TransferStatus.paused) {
        // 暂停保留当前状态，等用户继续。
      } else if (task.kind == TransferKind.download &&
          task.referer.isNotEmpty &&
          !task.autoRefreshTried) {
        task.autoRefreshTried = true;
        task.url = '';
        task.via = null;
        final message = await _ensureDownloadUrl(task);
        if (task.status == TransferStatus.canceled ||
            task.status == TransferStatus.paused) {
          // 重新解析期间用户已经取消或暂停。
        } else if (message == null && !task.removed) {
          task.status = TransferStatus.queued;
          task.error = null;
        } else {
          task.status = TransferStatus.failed;
          task.error ??=
              message ??
              NotificationService.i18n?.downloadBlocked ??
              '下载被风控拦截，请稍后重试';
        }
      } else {
        task.status = TransferStatus.failed;
        if (!task.interruptedByAccountSwitch) {
          task.error =
              NotificationService.i18n?.downloadBlocked ?? '下载被风控拦截，请稍后重试';
        }
      }
    } on LanzouException catch (e) {
      task.status = TransferStatus.failed;
      if (!task.interruptedByAccountSwitch &&
          !task.interruptedBySystemTimeLimit) {
        task.error = NotificationService.i18n?.lanzouError(e) ?? e.message;
      }
    } catch (e) {
      task.status = TransferStatus.failed;
      if (!task.interruptedByAccountSwitch &&
          !task.interruptedBySystemTimeLimit) {
        task.error = '$e';
      }
    } finally {
      if (task.kind == TransferKind.upload &&
          (task.status == TransferStatus.done ||
              task.status == TransferStatus.canceled ||
              task.removed)) {
        await _deleteTemporaryUploadSource(task);
      }
      if (!_resettingForDataReset) {
        _bumpMarks();
        _persist(task);
        notifyListeners();
        _pump();
        _syncTaskNotification(task);
        if (task.status == TransferStatus.done) {
          if (task.kind == TransferKind.upload) {
            final uid = _uploadAccountUid(task);
            final mutations = _dependencies.mutations;
            if (uid.isNotEmpty && mutations != null) {
              await mutations.record(
                DriveMutation(
                  accountUid: uid,
                  kind: DriveMutationKind.uploadFile,
                  parentId: task.folderId,
                ),
              );
            }
          }
          for (final listener in _taskListeners) {
            listener(task);
          }
        }
      }
    }
  }

  /// 按任务和设置同步单条通知。进行中任务受“传输进度通知”控制，
  /// 完成 / 失败受“传输完成通知”控制。
  void _syncTaskNotification(TransferTask task) {
    if (!_appInForeground) _notificationsNeedResync.add(task.id);
    if (_resettingForDataReset) {
      _notifications.cancelTransferTask(task.id);
      return;
    }
    if (task.interruptedByAccountSwitch) {
      _notifications.cancelTransferTask(task.id);
      return;
    }
    // 上传完成后留通知意义不大；失败通知仍然保留，方便用户判断原因。
    if (task.kind == TransferKind.upload &&
        task.status == TransferStatus.done) {
      _notifications.cancelTransferTask(task.id);
      return;
    }
    final state = switch (task.status) {
      TransferStatus.resolving => TransferNotificationState.resolving,
      TransferStatus.resuming => TransferNotificationState.resuming,
      TransferStatus.running =>
        task.kind == TransferKind.upload
            ? TransferNotificationState.uploading
            : TransferNotificationState.downloading,
      TransferStatus.paused => TransferNotificationState.paused,
      TransferStatus.saving => TransferNotificationState.saving,
      TransferStatus.skipped => null,
      TransferStatus.done => TransferNotificationState.done,
      TransferStatus.failed => TransferNotificationState.failed,
      TransferStatus.pending ||
      TransferStatus.queued ||
      TransferStatus.canceled => null,
    };
    if (task.removed || state == null) {
      _notifications.cancelTransferTask(task.id);
      return;
    }
    final terminal =
        state == TransferNotificationState.done ||
        state == TransferNotificationState.failed;
    final enabled = terminal
        ? _dependencies.settings.notifyDone
        : _dependencies.settings.notifyProgress;
    if (!enabled) {
      _notifications.cancelTransferTask(task.id);
      return;
    }
    _notifications.showTransferTask(
      TransferNotificationSnapshot(
        taskId: task.id,
        name: task.name,
        kind: task.kind == TransferKind.upload
            ? TransferNotificationKind.upload
            : TransferNotificationKind.download,
        state: state,
        received: task.received,
        total: task.total,
        savedPath: task.savedPath,
        error: task.error,
      ),
    );
  }

  /// 上传要用的账号 uid：任务自带账号优先，老记录退回到当前激活账号；
  /// 账号不在账号列表里（被移除 / 已登出）时返回空串。
  String _uploadAccountUid(TransferTask task) {
    final uid = task.accountUid.isEmpty
        ? (_dependencies.accounts.activeUid ?? '')
        : task.accountUid;
    if (uid.isEmpty || !_dependencies.accounts.hasAccount(uid)) return '';
    return uid;
  }

  Future<void> _runUpload(TransferTask task) async {
    final uid = _uploadAccountUid(task);
    if (uid.isEmpty) {
      throw LanzouException(
        NotificationService.i18n?.uploadNeedLogin ?? '请先登录后再上传',
      );
    }
    final client = _dependencies.accounts.clientFor(uid);
    await client.uploadFile(
      name: task.name,
      folderId: task.folderId,
      path: task.localFilePath.isEmpty ? null : task.localFilePath,
      streamFactory: task.streamFactory,
      size: task.sourceSize > 0 ? task.sourceSize : null,
      cancelToken: task.cancelToken,
      onProgress: (sent, total) => _reportProgress(task, sent, total),
    );
  }

  /// 已结束或被删除的上传不再需要应用缓存里的源副本。
  ///
  /// 只处理临时目录内的路径；用户选择的普通文件、失败任务用于重试的副本
  /// 都不会在这里被删除。
  Future<void> _deleteTemporaryUploadSource(TransferTask task) async {
    if (task.kind != TransferKind.upload || task.localFilePath.isEmpty) return;
    await AppCache.deleteTemporaryFile(task.localFilePath);
  }

  /// 当前下载目标是否已经拿到完整的中转文件：是则剩下的只有本地导出。
  Future<bool> _hasCompleteStagedDownload(TransferTask task) async {
    if (task.kind != TransferKind.download || task.total <= 0) return false;
    try {
      final target = await _dependencies.download.targetMode();
      final treeUri = target == DownloadTargetMode.safDirectory
          ? _dependencies.download.safTreeUri
          : null;
      final staged =
          treeUri != null || target == DownloadTargetMode.sharedDownloads;
      if (!staged) return false;
      final path = await _dependencies.download.partialFilePath(
        task.id,
        task.name,
        staged: true,
      );
      return await DioTransferDownloader.isCompleteLocalFile(
        path,
        expectedTotal: task.total,
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _runDownload(TransferTask task) async {
    task.exporting = false;
    final previouslyKnownTotal = task.total;
    // SAF 目录和公共 Downloads 都先下到应用专属中转目录，完成后由原生
    // 流式写入目标；固定路径 / 应用专属目录仍可直接写。
    final target = await _dependencies.download.targetMode();
    final treeUri = target == DownloadTargetMode.safDirectory
        ? _dependencies.download.safTreeUri
        : null;
    final staged =
        treeUri != null || target == DownloadTargetMode.sharedDownloads;
    final path = staged
        ? await _dependencies.download.partialFilePath(
            task.id,
            task.name,
            staged: true,
          )
        : await _dependencies.download.partialFilePath(
            task.id,
            task.name,
            staged: false,
          );
    task.partialPath = path;
    var completed = false;
    try {
      final localComplete =
          staged &&
          await DioTransferDownloader.isCompleteLocalFile(
            path,
            expectedTotal: task.total,
          );
      final TransferDownloadResult result;
      if (localComplete) {
        // 中转文件已完整：上次退出发生在保存阶段或刚下载完尚未发布，只重做本地导出。
        result = TransferDownloadResult(total: task.total, resumed: true);
      } else {
        final dio = task.via?.dio ?? Dio();
        result = await _downloader.download(
          dio: dio,
          url: task.url,
          partialPath: path,
          expectedTotal: task.total,
          cancelToken: task.cancelToken,
          headers: <String, String>{
            'User-Agent': LanzouClient.desktopUserAgent,
            if (task.referer.isNotEmpty) 'Referer': task.referer,
          },
          receiveTimeout: const Duration(hours: 2),
          onProgress: (received, total) =>
              _reportProgress(task, received, total),
        );
      }
      // 被风控拦截时会保存成校验页，这里识别并清理
      final file = File(path);
      if (await file.exists()) {
        task.received = await file.length();
        final head = await file
            .openRead(0, _downloadChallengeProbeBytes)
            .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
        final text = String.fromCharCodes(head);
        final normalized = text.toLowerCase();
        if (normalized.contains('acw_sc__v2') ||
            normalized.trimLeft().startsWith('<!doctype')) {
          await DioTransferDownloader.deleteState(path);
          task.savedPath = null;
          task.partialPath = null;
          task.received = 0;
          task.total = previouslyKnownTotal;
          throw const _DownloadChallengeException();
        }
      }
      if (result.total > 0) task.total = result.total;
      if (task.total <= 0) task.total = task.received;
      if (!staged) {
        final finalPath = await _dependencies.download.uniqueSavePath(
          task.name,
        );
        await file.rename(finalPath);
        task.savedPath = finalPath;
        task.partialPath = null;
        completed = true;
        return;
      }
      // 用户已取消：不把中转文件写进最终目录
      if (task.status == TransferStatus.canceled ||
          task.status == TransferStatus.paused ||
          task.cancelToken.isCancelled) {
        return;
      }
      task.status = TransferStatus.saving;
      task.exporting = true;
      task.received = 0;
      task.restartProgressWindow();
      _bumpMarks();
      notifyListeners();
      _syncTaskNotification(task);
      await _persist(task);
      if (treeUri != null) {
        await _exportToSafDir(task, treeUri, path);
      } else {
        await _exportToSharedDownloads(task, path);
      }
      completed = true;
      // 复制阶段被打断不了：取消得晚的话把已经写入的文件清掉，保持
      // 「取消 = 没有文件」的直觉
      if (task.status == TransferStatus.canceled) {
        final saved = task.savedPath;
        task.savedPath = null;
        if (saved != null && saved.isNotEmpty) {
          await deleteSavedFile(saved);
        }
      }
    } finally {
      final preserveForResume =
          !completed &&
          !task.removed &&
          task.status != TransferStatus.canceled &&
          (task.status == TransferStatus.paused ||
              !task.cancelToken.isCancelled);
      if (!preserveForResume) await _deletePartialPath(task, path);
    }
  }

  Future<void> _deletePartial(TransferTask task) async {
    if (task.kind != TransferKind.download) return;
    try {
      final target = await _dependencies.download.targetMode();
      final path =
          task.partialPath ??
          await _partialPathFor(
            task,
            staged:
                target == DownloadTargetMode.sharedDownloads ||
                _dependencies.download.safTreeUri != null,
          );
      await _deletePartialPath(task, path);
    } catch (_) {}
  }

  Future<String> _partialPathFor(TransferTask task, {required bool staged}) =>
      _dependencies.download.partialFilePath(
        task.id,
        task.name,
        staged: staged,
      );

  Future<void> _deletePartialPath(TransferTask task, String path) async {
    try {
      await DioTransferDownloader.deleteState(path);
      if (task.partialPath == path) task.partialPath = null;
    } catch (_) {}
  }

  /// 把中转文件写入 Android 10+ 的公共 `Download/LanCloud`。
  Future<void> _exportToSharedDownloads(TransferTask task, String path) async {
    final i18n = NotificationService.i18n;
    // 下载阶段已到 100%，复制阶段重新从 0 开始显示
    task.received = 0;
    try {
      final saved = await _sharedDownloads.save(
        sourcePath: path,
        fileName: task.name,
        mime: mimeForFileName(task.name),
        jobId: task.id,
        onProgress: (copied, total) => _reportProgress(task, copied, total),
      );
      task.savedPath = saved.uri;
    } on PlatformException catch (e) {
      throw LanzouException(
        i18n?.safExportFailed(e.message ?? e.code) ??
            '写入下载目录失败：${e.message ?? e.code}',
      );
    }
  }

  /// 把中转文件写入用户授权的目录，复制进度直接更新任务进度。
  Future<void> _exportToSafDir(
    TransferTask task,
    String treeUri,
    String path,
  ) async {
    final i18n = NotificationService.i18n;
    // 下载阶段已到 100%，复制阶段重新从 0 开始显示
    task.received = 0;
    try {
      final saved = await SafStorage.export(
        treeUri: treeUri,
        sourcePath: path,
        fileName: task.name,
        mime: mimeForFileName(task.name),
        jobId: task.id,
        onProgress: (copied, total) => _reportProgress(task, copied, total),
      );
      task.savedPath = saved.uri;
    } on PlatformException catch (e) {
      if (e.code == 'perm_denied') {
        throw LanzouException(
          i18n?.safDirPermissionLost ?? '下载目录授权已失效，请在设置里重新选择下载目录',
        );
      }
      throw LanzouException(
        i18n?.safExportFailed(e.message ?? e.code) ??
            '写入下载目录失败：${e.message ?? e.code}',
      );
    }
  }

  String _dioMessage(DioException e) {
    final i18n = NotificationService.i18n;
    final status = e.response?.statusCode;
    if (status != null) {
      return i18n?.networkErrorHttp(status) ?? '网络错误（HTTP $status）';
    }
    return e.message ?? i18n?.networkError ?? '网络错误';
  }

  bool _shouldRefreshDirectUrl(int? statusCode) =>
      statusCode == 401 ||
      statusCode == 403 ||
      statusCode == 404 ||
      statusCode == 410;
}
