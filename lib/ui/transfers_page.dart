import 'dart:async';

import 'package:animations/animations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/account_state.dart';
import '../core/api/lanzou_client.dart';
import '../core/api/lanzou_client_registry.dart';
import '../core/file_open_result.dart';
import '../core/navigation_appearance_settings_state.dart';
import '../core/navigation_state.dart';
import '../core/platform_capabilities.dart';
import '../core/saved_file.dart';
import '../core/system_open.dart';
import '../core/system_share.dart';
import '../core/transfer/transfer_manager.dart';
import '../core/transfer/transfer_manager_provider.dart';
import '../core/transfer/transfer_issue.dart';
import '../core/transfer/upload_rename.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'drive_page.dart';
import 'file_upload_flow.dart';
import 'file_open_feedback.dart';
import 'folder_picker_memory.dart';
import 'm3e.dart';
import 'reduce_motion.dart';
import 'scroll_tint.dart';
import 'top_level_transition.dart';
import 'transfer_rename_dialogs.dart';

/// 传输条目 ⋯ 菜单里的动作。
///
/// 「打开 / 分享」只对已下载完成的条目有意义，「重试」只对失败条目有意义，
/// 「删除记录与文件」只对下载且文件已落盘、任务已停下（不在跑）的条目给出。
enum _TransferMenuAction {
  open,
  share,
  uploadToDrive,
  pause,
  resume,
  cancel,
  rename,
  changeFolder,
  retry,
  uploadAnyway,
  removeRecord,
  removeRecordAndFile,
}

enum TransferDeleteReason {
  selected,
  cancelActive,
  clearCompleted,
  clearFailed,
  clearSkipped,
  clearPending,
}

class TransferDeleteResult {
  const TransferDeleteResult({required this.deleteFiles});

  final bool deleteFiles;
}

/// 传输记录删除确认。仅在下载场景显示“同时删除文件”，并把无选择掩码的
/// 批量操作与多选删除使用各自面向用户的文案。
Future<TransferDeleteResult?> showTransferDeleteDialog(
  BuildContext context, {
  required TransferKind kind,
  required int count,
  required TransferDeleteReason reason,
  required bool showDeleteFiles,
}) {
  final l10n = context.l10n;
  final title = switch (reason) {
    TransferDeleteReason.selected => l10n.transferDeleteConfirmTitle,
    TransferDeleteReason.cancelActive => l10n.cancelInProgressTransfers,
    TransferDeleteReason.clearCompleted => l10n.clearFinishedTransfers,
    TransferDeleteReason.clearFailed => l10n.clearFailedTransfers,
    TransferDeleteReason.clearSkipped => l10n.clearSkippedUploads,
    TransferDeleteReason.clearPending => l10n.clearPendingUploads,
  };
  final message = switch (reason) {
    TransferDeleteReason.selected => l10n.transferDeleteConfirmMessage(count),
    TransferDeleteReason.cancelActive =>
      kind == TransferKind.upload
          ? l10n.cancelAllUploadsConfirmMessage(count)
          : l10n.cancelAllDownloadsConfirmMessage(count),
    TransferDeleteReason.clearCompleted =>
      kind == TransferKind.upload
          ? l10n.clearFinishedUploadsConfirmMessage(count)
          : l10n.clearFinishedDownloadsConfirmMessage(count),
    TransferDeleteReason.clearFailed => l10n.clearFailedConfirmMessage(count),
    TransferDeleteReason.clearSkipped => l10n.clearSkippedUploadsConfirmMessage(
      count,
    ),
    TransferDeleteReason.clearPending => l10n.clearPendingUploadsConfirmMessage(
      count,
    ),
  };
  final confirmLabel = switch (reason) {
    TransferDeleteReason.selected => l10n.delete,
    TransferDeleteReason.cancelActive => l10n.cancelAll,
    TransferDeleteReason.clearCompleted => l10n.clearAll,
    TransferDeleteReason.clearFailed => l10n.clearAll,
    TransferDeleteReason.clearSkipped => l10n.clearAll,
    TransferDeleteReason.clearPending => l10n.clearAll,
  };
  var deleteFiles = false;
  return showDialog<TransferDeleteResult>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: Text(title),
        // M3 对话框内容边距 24dp；列表组外边距 0，组沿落在 24dp 上
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(message),
            if (showDeleteFiles) ...[
              const SizedBox(height: 16),
              DialogListGroup(
                children: [
                  M3ePickTile(
                    label: l10n.deleteFilesToo,
                    selected: deleteFiles,
                    onTap: () =>
                        setDialogState(() => deleteFiles = !deleteFiles),
                  ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('transfer-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(
              TransferDeleteResult(deleteFiles: showDeleteFiles && deleteFiles),
            ),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ),
  );
}

typedef TransferFileOpener = Future<FileOpenResult> Function(
  String path, {
  String? name,
});

bool _isInProgressTask(TransferTask task) =>
    task.status == TransferStatus.queued ||
    task.status == TransferStatus.resolving ||
    task.status == TransferStatus.running ||
    task.status == TransferStatus.resuming ||
    task.status == TransferStatus.paused ||
    task.status == TransferStatus.saving;

bool _isCompletedTask(TransferTask task) => task.status == TransferStatus.done;

bool _isFailedTask(TransferTask task) => task.status == TransferStatus.failed;

List<TransferTask> _newestFirst(Iterable<TransferTask> tasks) =>
    tasks.toList().reversed.toList();

bool _isSkippedUpload(TransferTask task) =>
    task.kind == TransferKind.upload && task.status == TransferStatus.skipped;

bool _isPendingUpload(TransferTask task) =>
    task.kind == TransferKind.upload && task.status == TransferStatus.pending;

bool _isUploadableDownload(TransferTask task) =>
    task.kind == TransferKind.download &&
    task.status == TransferStatus.done &&
    (task.savedPath?.isNotEmpty ?? false);

bool _isPausableDownload(TransferTask task) =>
    task.kind == TransferKind.download &&
    (task.status == TransferStatus.queued ||
        task.status == TransferStatus.running) &&
    !task.exporting;

class TransfersPage extends ConsumerStatefulWidget {
  const TransfersPage({super.key, this.openFile, this.activeUploadClient});

  /// 打开已下载文件；默认交给系统「打开」，测试注入以免真的调起系统应用。
  final TransferFileOpener? openFile;

  /// 修改上传目录时使用的当前账号客户端；测试可注入以避免网络。
  final LanzouClient Function()? activeUploadClient;

  @override
  ConsumerState<TransfersPage> createState() => _TransfersPageState();
}

class _TransfersPageState extends ConsumerState<TransfersPage>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  static const _anim = Duration(milliseconds: 200);

  /// 传输页默认展示下载列表。
  int _tab = 1;

  /// 上传 / 下载各自保留滚动位置；切换转场期间旧、新滚动视图会短暂并存。
  final Map<TransferKind, double> _scrollOffsets = {};
  int _scrollToTopRevision = 0;
  bool _selecting = false;
  bool _bulkResumeRunning = false;
  final Set<String> _selected = {};

  /// 正在播放删除动画的记录（动画播完再真正移除）
  final Set<String> _removing = {};

  /// 上传任务修改成功后的高亮闪烁计数。
  final Map<String, int> _pulse = {};

  /// 外壳导航状态：dispose 里不能再读 context，退出多选要用它。
  late final NavigationState _navigation;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(navigationStateProvider);
  }

  @override
  void dispose() {
    if (_selecting) {
      _navigation.setSelectionMode(false);
      _navigation.onRequestExitSelection = null;
    }
    super.dispose();
  }

  TransferKind get _kind =>
      _tab == 0 ? TransferKind.upload : TransferKind.download;

  String? get _activeUploadUid =>
      ref.read(accountStateProvider).store.activeUid;

  List<TransferTask> _tasksOf(TransferManager manager) => switch (_kind) {
    TransferKind.upload => manager.uploadsForAccount(_activeUploadUid),
    TransferKind.download => manager.byKind(TransferKind.download),
  };

  LanzouClient? _activeUploadClient() {
    final injected = widget.activeUploadClient;
    if (injected != null) return injected();
    final account = ref.read(accountStateProvider).store.active;
    if (account == null) return null;
    return ref
        .read(lanzouClientRegistryProvider)
        .clientFor(account.uid, cookie: account.cookie);
  }

  void _enterSelection({String? taskId}) {
    final wasSelecting = _selecting;
    if (!_selecting) {
      // 其它页面可能正处于多选：先退出，避免两处状态打架
      _navigation.onRequestExitSelection?.call();
    }
    setState(() {
      _selecting = true;
      if (taskId != null) _selected.add(taskId);
    });
    _navigation.onRequestExitSelection = _exitSelection;
    _navigation.setSelectionMode(true);
    if (!wasSelecting) announceEnteredMultiSelect(context);
  }

  void _exitSelection() {
    if (!_selecting) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    _navigation.onRequestExitSelection = null;
    _navigation.setSelectionMode(false);
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
    // 选中数归零 → 自动退出多选
    if (_selected.isEmpty) _exitSelection();
  }

  void _selectAll() {
    final manager = ref.read(transferManagerProvider);
    setState(() {
      _selected
        ..clear()
        ..addAll(_tasksOf(manager).map((t) => t.id));
    });
    if (_selected.isEmpty) _exitSelection();
  }

  /// 点顶栏空白处回到列表顶部（与网盘页一致）。
  void _scrollToTop() {
    setState(() => _scrollToTopRevision++);
  }

  void _invertSelection() {
    final manager = ref.read(transferManagerProvider);
    setState(() {
      for (final task in _tasksOf(manager)) {
        if (!_selected.remove(task.id)) _selected.add(task.id);
      }
    });
    if (_selected.isEmpty) _exitSelection();
  }

  void _pulseTask(String id) {
    _pulseTasks([id]);
  }

  void _pulseTasks(Iterable<String> ids) {
    if (!mounted) return;
    final changedIds = ids.toSet();
    if (changedIds.isEmpty) return;
    setState(() {
      for (final id in changedIds) {
        _pulse[id] = (_pulse[id] ?? 0) + 1;
      }
    });
  }

  Future<void> _cancelActive() async {
    final manager = ref.read(transferManagerProvider);
    final tasks = _tasksOf(manager)
        .where(_isInProgressTask)
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final result = await showTransferDeleteDialog(
      context,
      kind: _kind,
      count: tasks.length,
      reason: TransferDeleteReason.cancelActive,
      showDeleteFiles: false,
    );
    if (result == null || !mounted) return;
    manager.removeTasks([for (final task in tasks) task.id]);
    // “全部取消”按用户预期连带清理下载文件。
    if (_kind == TransferKind.download) await _deleteTaskFiles(tasks);
  }

  Future<void> _clearCompletedSection() async {
    final manager = ref.read(transferManagerProvider);
    final tasks = _tasksOf(manager)
        .where(_isCompletedTask)
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final result = await showTransferDeleteDialog(
      context,
      kind: _kind,
      count: tasks.length,
      reason: TransferDeleteReason.clearCompleted,
      showDeleteFiles: _kind == TransferKind.download,
    );
    if (result == null || !mounted) return;
    final removed = manager.clearCompleted(
      _kind,
      uploadAccountUid: _activeUploadUid,
    );
    if (result.deleteFiles) await _deleteTaskFiles(removed);
  }

  Future<void> _clearFailedSection() async {
    final manager = ref.read(transferManagerProvider);
    final tasks = _tasksOf(manager)
        .where(_isFailedTask)
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final result = await showTransferDeleteDialog(
      context,
      kind: _kind,
      count: tasks.length,
      reason: TransferDeleteReason.clearFailed,
      showDeleteFiles: false,
    );
    if (result == null || !mounted) return;
    manager.clearFailed(_kind, uploadAccountUid: _activeUploadUid);
  }

  Future<void> _clearSkippedSection() async {
    final manager = ref.read(transferManagerProvider);
    final tasks = _tasksOf(manager)
        .where(_isSkippedUpload)
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final result = await showTransferDeleteDialog(
      context,
      kind: TransferKind.upload,
      count: tasks.length,
      reason: TransferDeleteReason.clearSkipped,
      showDeleteFiles: false,
    );
    if (result == null || !mounted) return;
    manager.clearSkippedUploads(uploadAccountUid: _activeUploadUid);
  }

  Future<void> _clearPendingSection() async {
    final manager = ref.read(transferManagerProvider);
    final tasks = _tasksOf(manager)
        .where(_isPendingUpload)
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final result = await showTransferDeleteDialog(
      context,
      kind: TransferKind.upload,
      count: tasks.length,
      reason: TransferDeleteReason.clearPending,
      showDeleteFiles: false,
    );
    if (result == null || !mounted) return;
    manager.clearPendingUploads(uploadAccountUid: _activeUploadUid);
  }

  Future<void> _renameTask(TransferTask task) async {
    final name = await showSingleUploadRenameDialog(context, task: task);
    if (name == null || !mounted) return;
    final applied = ref.read(transferManagerProvider).renameUploads([
      UploadRenameChange(id: task.id, originalName: task.name, newName: name),
    ]);
    if (applied == 0 || !mounted) return;
    _pulseTask(task.id);
  }

  Future<void> _renameSelected() async {
    final tasks = ref
        .read(transferManagerProvider)
        .tasks
        .where(
          (task) =>
              _selected.contains(task.id) &&
              (task.status == TransferStatus.pending ||
                  task.status == TransferStatus.skipped),
        )
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final changes = await showBatchUploadRenameDialog(context, tasks: tasks);
    if (changes == null || !mounted) return;
    final manager = ref.read(transferManagerProvider);
    final namesBefore = {for (final task in tasks) task.id: task.name};
    final applied = manager.renameUploads(changes);
    _exitSelection();
    if (applied == 0 || !mounted) return;
    _pulseTasks({
      for (final task in tasks)
        if (namesBefore[task.id] != task.name) task.id,
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.renamedUploads(applied))),
    );
  }

  Future<void> _changeUploadFolder(TransferTask task) async {
    if (!_isPendingUpload(task)) return;
    final changed = await _changeUploadFolders([
      task,
    ], showUpdatedSnackbar: false);
    _pulseTasks(changed);
  }

  Future<void> _changeSelectedUploadFolder() async {
    final manager = ref.read(transferManagerProvider);
    final tasks = _tasksOf(manager)
        .where((task) => _selected.contains(task.id) && _isPendingUpload(task))
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final changed = await _changeUploadFolders(tasks);
    if (changed.isEmpty || !mounted) return;
    _exitSelection();
    _pulseTasks(changed);
  }

  Future<Set<String>> _changeUploadFolders(
    List<TransferTask> tasks, {
    bool showUpdatedSnackbar = true,
  }) async {
    final account = ref.read(accountStateProvider).store.active;
    if (account == null || tasks.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.notLoggedIn)));
      }
      return const <String>{};
    }
    final client = _activeUploadClient();
    if (client == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.notLoggedIn)));
      }
      return const <String>{};
    }
    final currentFolders = {for (final task in tasks) task.folderId};
    final initialFolderId = currentFolders.length == 1
        ? currentFolders.single
        : '-1';
    final picked = await showFolderPicker(
      context,
      client: client,
      purpose: FolderPickerPurpose.upload,
      initialFolderId: initialFolderId,
      rememberSelection: false,
      confirmLabel: context.l10n.uploadHere,
    );
    if (picked == null || !mounted) return const <String>{};
    final foldersBefore = {
      for (final task in tasks) task.id: (task.folderId, task.folderName),
    };
    final changed = ref
        .read(transferManagerProvider)
        .movePendingUploads(
          ids: tasks.map((task) => task.id),
          folderId: picked.folderId,
          folderName: picked.folderId == '-1' ? '' : picked.name,
          accountUid: account.uid,
        );
    if (changed == 0 || !mounted) return const <String>{};
    final changedIds = {
      for (final task in tasks)
        if (foldersBefore[task.id] != (task.folderId, task.folderName)) task.id,
    };
    if (showUpdatedSnackbar) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.updatedUploadFolders(changedIds.length)),
        ),
      );
    }
    return changedIds;
  }

  void _uploadSelected() {
    final ids = ref
        .read(transferManagerProvider)
        .tasks
        .where(
          (task) =>
              _selected.contains(task.id) &&
              task.status == TransferStatus.pending,
        )
        .map((task) => task.id)
        .toList(growable: false);
    if (ids.isEmpty) return;
    _exitSelection();
    ref.read(transferManagerProvider).startUploads(ids);
  }

  void _selectSection(Iterable<String> ids) {
    if (!_selecting) return;
    final values = ids.toSet();
    if (values.isEmpty) return;
    setState(() => _selected.addAll(values));
  }

  void _uploadPendingSection() {
    final ids = ref
        .read(transferManagerProvider)
        .uploadsForAccount(_activeUploadUid)
        .where(_isPendingUpload)
        .map((task) => task.id)
        .toList(growable: false);
    if (ids.isEmpty) return;
    ref.read(transferManagerProvider).startUploads(ids);
  }

  Future<void> _uploadDownloadTasks(Iterable<TransferTask> tasks) async {
    final uploadable = tasks
        .where(_isUploadableDownload)
        .toList(growable: false);
    if (uploadable.isEmpty || !mounted) return;
    final result = await uploadFilesToDrive(context, [
      for (final task in uploadable)
        UploadFileSource(name: task.name, path: task.savedPath!),
    ], clientResolver: _activeUploadClient);
    if (!mounted || result.canceled) return;
    showFileUploadSummary(context, result);
  }

  Future<void> _uploadSelectedDownloads() async {
    final tasks = ref
        .read(transferManagerProvider)
        .tasks
        .where(
          (task) => _selected.contains(task.id) && _isUploadableDownload(task),
        )
        .toList(growable: false);
    if (tasks.isEmpty) return;
    _exitSelection();
    await _uploadDownloadTasks(tasks);
  }

  Future<void> _shareSelected() async {
    final tasks = ref
        .read(transferManagerProvider)
        .tasks
        .where(
          (task) => _selected.contains(task.id) && _isUploadableDownload(task),
        )
        .toList(growable: false);
    if (tasks.isEmpty) return;
    final paths = <String>{for (final task in tasks) ?task.savedPath};
    if (paths.isEmpty || !mounted) return;
    final subject = context.l10n.share;
    final mime = tasks.length == 1 ? _shareMimeFor(tasks.single.name) : null;
    _exitSelection();
    await SystemShare.shareFiles(
      paths,
      subject: subject,
      mime: mime,
      capabilities: ref.read(platformCapabilitiesProvider),
    );
  }

  void _pauseAll() {
    final manager = ref.read(transferManagerProvider);
    final ids = _tasksOf(manager)
        .where(_isPausableDownload)
        .map((task) => task.id)
        .toList(growable: false);
    manager.pauseDownloads(ids);
  }

  Future<void> _resumeAll() async {
    if (_bulkResumeRunning) return;
    final manager = ref.read(transferManagerProvider);
    final ids = _tasksOf(manager)
        .where((task) => task.status == TransferStatus.paused)
        .map((task) => task.id)
        .toList(growable: false);
    if (ids.isEmpty) return;
    setState(() => _bulkResumeRunning = true);
    final failed = await manager.resumeDownloads(ids);
    if (!mounted) return;
    setState(() => _bulkResumeRunning = false);
    if (failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.resumeAllPartialFailed(failed))),
      );
    }
  }

  /// 删除选中的传输记录（进行中的会先取消）。
  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final manager = ref.read(transferManagerProvider);
    final tasks = manager.tasks.where((t) => _selected.contains(t.id)).toList();
    if (tasks.isEmpty) return;
    final result = await showTransferDeleteDialog(
      context,
      kind: _kind,
      count: tasks.length,
      reason: TransferDeleteReason.selected,
      showDeleteFiles: _kind == TransferKind.download,
    );
    if (result == null || !mounted) return;
    final ids = [for (final task in tasks) task.id];
    _exitSelection();
    // 批量删除不逐条播动画：一次落库、一次通知，列表整体刷新一遍
    manager.removeTasks(ids);
    // 下载到本地的文件由本应用写入：普通路径直接删，SAF 文件走系统授权删
    if (result.deleteFiles) await _deleteTaskFiles(tasks);
  }

  /// 重试选中的失败项（其它状态忽略）。
  ///
  /// 重启后的下载任务要先重新解析直链，所以整批都放在进度弹窗里跑
  /// （和首页批量下载同一套样式），结束后提示结果。
  Future<void> _retrySelected() async {
    final manager = ref.read(transferManagerProvider);
    final l10n = context.l10n;
    final failed = _tasksOf(manager)
        .where(
          (t) => _selected.contains(t.id) && t.status == TransferStatus.failed,
        )
        .toList();
    if (failed.isEmpty) return;
    _exitSelection();
    var failedCount = 0;
    await runBatchWithProgress(
      context,
      title: l10n.batchRetry,
      total: failed.length,
      run: (report, _) async {
        for (var i = 0; i < failed.length; i++) {
          final task = failed[i];
          report(i + 1, task.name);
          final message = await manager.retry(task.id);
          if (message != null) failedCount += 1;
        }
      },
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failedCount == 0
              ? l10n.retriedDownloads(failed.length)
              : l10n.retriedDownloadsPartial(
                  failed.length - failedCount,
                  failedCount,
                ),
        ),
      ),
    );
  }

  /// 打开已下载的文件（与点击条目同一个入口，测试注入的 openFile 也走这里）。
  Future<FileOpenResult> _openTaskFile(TransferTask task) async {
    try {
      return await (widget.openFile ?? openFileWithSystem)(
        task.savedPath!,
        name: task.name,
      );
    } catch (_) {
      return const FileOpenResult.failed(FileOpenFailure.systemError);
    }
  }

  /// 条目 ⋯ 菜单：按条目状态给出可用动作。
  ///
  /// [anchorContext] 是那颗 ⋯ 按钮（鼠标右键时是整行）的 context——
  /// 菜单贴它下方右对齐弹出。
  Future<void> _taskMenu(
    TransferTask task,
    BuildContext anchorContext, {
    Offset? pointerPosition,
  }) async {
    if (task.status == TransferStatus.saving) return;
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    final manager = ref.read(transferManagerProvider);
    final path = task.savedPath;
    final done = task.status == TransferStatus.done && path != null;
    final failed = task.status == TransferStatus.failed;
    final resolving = task.status == TransferStatus.resolving;
    final resuming = task.status == TransferStatus.resuming;
    final paused = task.status == TransferStatus.paused;
    final skipped = _isSkippedUpload(task);
    final pending = _isPendingUpload(task);
    final active =
        task.status == TransferStatus.queued ||
        task.status == TransferStatus.running;
    // 「删除记录与文件」只在任务停下之后给：正在写的半截文件删掉会打断下载器
    final stopped =
        task.status != TransferStatus.running &&
        task.status != TransferStatus.queued &&
        task.status != TransferStatus.resolving &&
        task.status != TransferStatus.resuming;
    final capabilities = ref.read(platformCapabilitiesProvider);
    final canShare =
        capabilities.supportsSystemShare ||
        capabilities.formFactor == PlatformFormFactor.desktop;
    final revealFallback =
        !capabilities.supportsSystemShare &&
        capabilities.formFactor == PlatformFormFactor.desktop;
    final _TransferMenuAction?
    action = await showAdaptiveM3eMenu<_TransferMenuAction>(
      context: context,
      anchor: anchor,
      pointerPosition: pointerPosition,
      // ⋯ 贴着右边缘：菜单右缘对齐，免得被屏幕右上角夹歪
      alignEnd: true,
      items: [
        if (task.kind == TransferKind.download && done) ...[
          M3eMenuItem(
            value: _TransferMenuAction.open,
            label: l10n.open,
            icon: Icons.open_in_new,
          ),
          if (canShare)
            M3eMenuItem(
              value: _TransferMenuAction.share,
              label: revealFallback ? l10n.openContainingFolder : l10n.share,
              icon: revealFallback ? Icons.folder_open : Icons.share_outlined,
            ),
        ],
        if (failed)
          M3eMenuItem(
            value: _TransferMenuAction.retry,
            label: l10n.retry,
            icon: Icons.refresh,
          ),
        if (pending || skipped)
          M3eMenuItem(
            value: _TransferMenuAction.rename,
            label: l10n.rename,
            icon: Icons.input_field,
          ),
        if (pending)
          M3eMenuItem(
            value: _TransferMenuAction.changeFolder,
            label: l10n.changeUploadFolder,
            icon: Icons.drive_file_move_outline,
          ),
        if (skipped)
          M3eMenuItem(
            value: _TransferMenuAction.uploadAnyway,
            label: l10n.uploadAnyway,
            icon: Icons.upload,
          ),
        if (task.kind == TransferKind.download && active)
          M3eMenuItem(
            value: _TransferMenuAction.pause,
            label: l10n.pauseDownload,
            icon: Icons.pause,
          ),
        if (task.kind == TransferKind.download && paused)
          M3eMenuItem(
            value: _TransferMenuAction.resume,
            label: l10n.resumeDownload,
            icon: Icons.play_arrow,
          ),
        if (task.kind == TransferKind.download &&
            (active || resolving || resuming || paused))
          M3eMenuItem(
            value: _TransferMenuAction.cancel,
            label: l10n.cancelDownload,
            icon: Icons.close,
          ),
        if (_isUploadableDownload(task))
          M3eMenuItem(
            value: _TransferMenuAction.uploadToDrive,
            label: l10n.uploadToDrive,
            icon: Icons.cloud_upload_outlined,
          ),
        if (pending)
          M3eMenuItem(
            value: _TransferMenuAction.cancel,
            label: l10n.cancelUpload,
            icon: Icons.close,
          )
        else
          M3eMenuItem(
            value: _TransferMenuAction.removeRecord,
            label: l10n.deleteRecord,
            icon: Icons.playlist_remove,
          ),
        if (task.kind == TransferKind.download &&
            stopped &&
            path != null &&
            path.isNotEmpty)
          M3eMenuItem(
            value: _TransferMenuAction.removeRecordAndFile,
            label: l10n.deleteRecordAndFile,
            icon: Icons.delete_outline,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _TransferMenuAction.open:
        final opened = await _openTaskFile(task);
        if (!opened.isSuccess && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                fileOpenFailureMessage(
                  l10n,
                  opened.failure ?? FileOpenFailure.systemError,
                ),
              ),
            ),
          );
        }
      case _TransferMenuAction.share:
        await SystemShare.shareFile(
          path!,
          subject: task.name,
          mime: _shareMimeFor(task.name),
          capabilities: capabilities,
        );
      case _TransferMenuAction.uploadToDrive:
        await _uploadDownloadTasks([task]);
      case _TransferMenuAction.pause:
        manager.pause(task.id);
      case _TransferMenuAction.resume:
        final message = await manager.resume(task.id);
        if (!mounted) return;
        if (message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
        }
      case _TransferMenuAction.cancel:
        await _removeTask(task);
      case _TransferMenuAction.rename:
        await _renameTask(task);
      case _TransferMenuAction.changeFolder:
        await _changeUploadFolder(task);
      case _TransferMenuAction.retry:
        final message = await manager.retry(task.id);
        if (!mounted) return;
        if (message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
        }
      case _TransferMenuAction.uploadAnyway:
        final message = await manager.uploadSkipped(task.id);
        if (!mounted) return;
        if (message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
        }
      case _TransferMenuAction.removeRecord:
        await _removeTask(task);
      case _TransferMenuAction.removeRecordAndFile:
        await _removeTask(task, deleteFile: true);
    }
  }

  /// 删除一条传输记录：先播删除动画（与收藏页一致），动画放完再真正移除；
  /// [deleteFile] 为真时连同本地文件一起删。
  Future<void> _removeTask(TransferTask task, {bool deleteFile = false}) async {
    final manager = ref.read(transferManagerProvider);
    setState(() => _removing.add(task.id));
    await Future<void>.delayed(const Duration(milliseconds: 220));
    // 动画期间页面可能已经被移出树（比如返回了上一页）：记录照删
    if (mounted) {
      setState(() {
        _removing.remove(task.id);
        _pulse.remove(task.id);
      });
    }
    manager.removeTasks([task.id]);
    // 文件删除放最后、不挡动画，失败也静默（和批量删除同一个口径）
    if (deleteFile) unawaited(_deleteTaskFile(task));
  }

  /// 删掉下载下来的本地文件（文件由本应用写入，删除属于正常操作）。
  Future<void> _deleteTaskFile(TransferTask task) => _deleteTaskFiles([task]);

  Future<void> _deleteTaskFiles(Iterable<TransferTask> tasks) async {
    final paths = <String>{
      for (final task in tasks)
        if (task.savedPath case final path? when path.isNotEmpty) path,
    };
    for (final path in paths) {
      await deleteSavedFile(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final accountState = ref.watch(accountStateProvider);
    final appearance = ref.watch(navigationAppearanceSettingsStateProvider);
    final manager = ref.watch(transferManagerProvider);
    final capabilities = ref.watch(platformCapabilitiesProvider);
    return ListenableBuilder(
      listenable: accountState,
      builder: (context, _) => ListenableBuilder(
        listenable: appearance.revision,
        builder: (context, _) => ListenableBuilder(
          listenable: manager,
          builder: (context, _) => _buildPage(
            context,
            appearance.hideTopBar,
            _navigation,
            manager,
            capabilities,
          ),
        ),
      ),
    );
  }

  Widget _buildPage(
    BuildContext context,
    bool hideTopBar,
    NavigationState navigation,
    TransferManager manager,
    PlatformCapabilities capabilities,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final headerHeight =
        MediaQuery.paddingOf(context).top + kToolbarHeight + 58;
    final activeKind = _kind;
    final tasks = _tasksOf(manager);
    final selectedCount = _selected.length;
    final uploadTab = _kind == TransferKind.upload;
    final pendingCount = uploadTab
        ? tasks
              .where(
                (task) =>
                    _selected.contains(task.id) &&
                    task.status == TransferStatus.pending,
              )
              .length
        : 0;
    final renameCount = uploadTab
        ? tasks
              .where(
                (task) =>
                    _selected.contains(task.id) &&
                    (task.status == TransferStatus.pending ||
                        task.status == TransferStatus.skipped),
              )
              .length
        : 0;
    final uploadCount = !uploadTab
        ? tasks
              .where(
                (task) =>
                    _selected.contains(task.id) && _isUploadableDownload(task),
              )
              .length
        : 0;
    final shareCount = !uploadTab
        ? tasks
              .where(
                (task) =>
                    _selected.contains(task.id) && _isUploadableDownload(task),
              )
              .length
        : 0;
    final retryCount = tasks
        .where(
          (t) => _selected.contains(t.id) && t.status == TransferStatus.failed,
        )
        .length;
    final listSliver = _TransferListSliver(
      kind: activeKind,
      manager: manager,
      tasks: tasks,
      selecting: _selecting,
      selected: _selected,
      removing: _removing,
      pulse: _pulse,
      onToggle: _toggleSelected,
      onLongPress: _enterSelection,
      onMenu: _taskMenu,
      onRemove: (task) => _removeTask(task),
      openFile: widget.openFile ?? openFileWithSystem,
      onCancelActive: _cancelActive,
      onClearCompleted: _clearCompletedSection,
      onClearFailed: _clearFailedSection,
      onClearSkipped: _clearSkippedSection,
      onClearPending: _clearPendingSection,
      onUploadPending: _uploadPendingSection,
      onSelectTasks: _selectSection,
      onPauseAll: _pauseAll,
      onResumeAll: _resumeAll,
      bulkResumeRunning: _bulkResumeRunning,
    );
    return PopScope(
      // 独立页面（_openView 打开的二级路由）没有外壳的返回处理：
      // 多选状态下返回先退出多选；位于底栏（首个路由）时交给外壳统一处理。
      canPop: inRootShell(context) || !_selecting,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_selecting) _exitSelection();
      },
      child: Scaffold(
        // 大屏外壳里的页面：背景交给外壳的圆角卡片
        backgroundColor: transparentPageBackground(context)
            ? Colors.transparent
            : null,
        body: Stack(
          children: [
            // 小屏：正文区整体让开左右挖孔 / 侧边导航栏；顶栏（浮层）保持原样
            BodySideInset(
              child: ScrollTint(
                hideDistance: headerHeight,
                readBarsHidden: () => navigation.topBarHide.value,
                onBarsHidden: hideTopBar
                    ? navigation.setTopBarHideFromScroll
                    : null,
                child: PageTransitionSwitcher(
                  duration: reduceMotionOf(context)
                      ? Duration.zero
                      : kTopLevelTransitionDuration,
                  layoutBuilder: (entries) =>
                      Stack(fit: StackFit.expand, children: entries),
                  transitionBuilder: topLevelTransitionBuilder,
                  child: _TransferScrollPane(
                    key: ValueKey(activeKind),
                    listSliver: listSliver,
                    headerHeight: headerHeight,
                    bottomInset: shellBottomBarInset(context),
                    hasTasks: tasks.isNotEmpty,
                    initialOffset: _scrollOffsets[activeKind] ?? 0,
                    scrollToTopRevision: _scrollToTopRevision,
                    onOffsetChanged: (offset) {
                      _scrollOffsets[activeKind] = offset;
                    },
                  ),
                ),
              ),
            ),
            // 顶栏浮层：与底栏共用收起进度，切换视图时会下滑出现
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: TopBarOverlay(
                height: headerHeight,
                background: topBarBackgroundColor(context, scheme),
                // 显式高度：带 bottom 的 AppBar 需要有限高度约束
                builder: (context) => SizedBox(
                  height: headerHeight,
                  // 点顶栏空白处回到列表顶部（按钮 / 分段按钮自行响应）
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _scrollToTop,
                    child: AppBar(
                      backgroundColor: Colors.transparent,
                      scrolledUnderElevation: 0,
                      leading: (ModalRoute.of(context)?.isFirst ?? true)
                          ? null
                          : const AppBarBackButton(),
                      title: Text(l10n.transfers),
                      actions: [
                        AppBarIconAction(
                          tooltip: l10n.multiSelect,
                          icon: Icons.checklist,
                          onPressed: () => _enterSelection(),
                        ),
                      ],
                      bottom: PreferredSize(
                        preferredSize: const Size.fromHeight(
                          kTransfersTabBarHeight,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                          // 多选期间也可以切换上传 / 下载：切换后自动退出多选
                          child: Align(
                            alignment: Alignment.center,
                            heightFactor: 1,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: kSnackBarMaxWidth,
                              ),
                              child: SizedBox(
                                width: double.infinity,
                                child: M3eConnectedButtonGroup<int>(
                                  // 下载更高频，固定在左侧并作为默认页面。
                                  values: const [1, 0],
                                  selected: _tab,
                                  onSelected: (value) {
                                    if (value == _tab) return;
                                    if (_selecting) _exitSelection();
                                    setState(() => _tab = value);
                                  },
                                  labelOf: (value) => Text(
                                    value == 1 ? l10n.download : l10n.upload,
                                  ),
                                  iconOf: (value) => Icon(
                                    value == 1 ? Icons.download : Icons.upload,
                                  ),
                                  semanticLabel:
                                      '${l10n.download} / ${l10n.upload}',
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 多选顶栏：覆盖标题行（上传/下载切换保留在下方）
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                ignoring: !_selecting,
                child: AnimatedOpacity(
                  opacity: _selecting ? 1 : 0,
                  duration: _anim,
                  curve: Curves.easeInOut,
                  child: Material(
                    elevation: 0,
                    // 与网盘页多选条一致：小屏随滚动渐变，大屏保持侧栏同色。
                    color: selectionBarBackgroundColor(context, scheme),
                    // 显式高度：Stack 的 Positioned 不提供高度约束
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _scrollToTop,
                      child: SizedBox(
                        height:
                            MediaQuery.paddingOf(context).top + kToolbarHeight,
                        child: AppBar(
                          key: const ValueKey('transfers-selection-appbar'),
                          // 底色由外层 Material 提供（与网盘页多选条一致），
                          // 否则 AppBar 会用自己的 surface 把外层颜色盖住
                          backgroundColor: Colors.transparent,
                          scrolledUnderElevation: 0,
                          leading: IconButton(
                            tooltip: l10n.exitSelection,
                            icon: const Icon(Icons.close),
                            onPressed: _exitSelection,
                          ),
                          title: Text(l10n.selectedCount(selectedCount)),
                          actions: [
                            AppBarIconAction(
                              tooltip: l10n.selectAll,
                              icon: Icons.select_all,
                              onPressed: _selectAll,
                            ),
                            AppBarIconAction(
                              tooltip: l10n.invertSelection,
                              icon: Icons.flip,
                              onPressed: _invertSelection,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 多选操作栏
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_selecting,
                child: AnimatedOpacity(
                  opacity: _selecting ? 1 : 0,
                  duration: _anim,
                  curve: Curves.easeInOut,
                  child: BatchActionBar(
                    children: [
                      if (uploadTab) ...[
                        BatchAction(
                          icon: Icons.upload,
                          label: l10n.upload,
                          onPressed: pendingCount == 0 ? null : _uploadSelected,
                        ),
                        BatchAction(
                          icon: Icons.input_field,
                          label: l10n.rename,
                          onPressed: renameCount == 0 ? null : _renameSelected,
                        ),
                        BatchAction(
                          icon: Icons.drive_file_move_outline,
                          label: l10n.changeUploadFolder,
                          onPressed: pendingCount == 0
                              ? null
                              : _changeSelectedUploadFolder,
                        ),
                      ],
                      if (!uploadTab && capabilities.supportsSystemShare)
                        BatchAction(
                          icon: Icons.share_outlined,
                          label: l10n.share,
                          onPressed: shareCount == 0 ? null : _shareSelected,
                        ),
                      if (!uploadTab)
                        BatchAction(
                          icon: Icons.cloud_upload_outlined,
                          label: l10n.uploadToDrive,
                          onPressed: uploadCount == 0
                              ? null
                              : _uploadSelectedDownloads,
                        ),
                      BatchAction(
                        icon: Icons.delete_outline,
                        label: l10n.delete,
                        onPressed: selectedCount == 0 ? null : _deleteSelected,
                      ),
                      BatchAction(
                        icon: Icons.refresh,
                        label: l10n.retry,
                        onPressed: retryCount == 0 ? null : _retrySelected,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单个传输 Tab 的滚动正文。
///
/// 每个 PageTransitionSwitcher child 自己持有控制器，确保 TopLevel 转场期间
/// 旧、新列表并存时不会把同一个 ScrollController 挂到两个 ScrollView 上。
class _TransferScrollPane extends StatefulWidget {
  const _TransferScrollPane({
    super.key,
    required this.listSliver,
    required this.headerHeight,
    required this.bottomInset,
    required this.hasTasks,
    required this.initialOffset,
    required this.scrollToTopRevision,
    required this.onOffsetChanged,
  });

  final Widget listSliver;
  final double headerHeight;
  final double bottomInset;
  final bool hasTasks;
  final double initialOffset;
  final int scrollToTopRevision;
  final ValueChanged<double> onOffsetChanged;

  @override
  State<_TransferScrollPane> createState() => _TransferScrollPaneState();
}

class _TransferScrollPaneState extends State<_TransferScrollPane> {
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.initialOffset,
  )..addListener(_rememberOffset);

  void _rememberOffset() {
    if (_scroll.hasClients) widget.onOffsetChanged(_scroll.offset);
  }

  @override
  void didUpdateWidget(covariant _TransferScrollPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scrollToTopRevision == oldWidget.scrollToTopRevision) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_rememberOffset)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FastScrollbar(
      controller: _scroll,
      // 顶栏（含上传/下载分段条）是浮层：滑块从它下方开始
      padding: EdgeInsets.only(
        top: widget.headerHeight,
        bottom: widget.bottomInset,
      ),
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          // 顶栏不占布局，这里留出等高占位
          SliverToBoxAdapter(child: SizedBox(height: widget.headerHeight)),
          widget.listSliver,
          // 底栏盖在正文上方（extendBody）时，补足列表末尾留白。
          // 空列表的占位已经算好可见区域，不要再加这份留白。
          if (widget.hasTasks)
            SliverToBoxAdapter(child: SizedBox(height: widget.bottomInset)),
        ],
      ),
    );
  }
}

class _TransferListSliver extends StatelessWidget {
  const _TransferListSliver({
    required this.kind,
    required this.manager,
    required this.tasks,
    required this.selecting,
    required this.selected,
    required this.removing,
    required this.pulse,
    required this.onToggle,
    required this.onLongPress,
    required this.onMenu,
    required this.onRemove,
    required this.openFile,
    required this.onCancelActive,
    required this.onClearCompleted,
    required this.onClearFailed,
    required this.onClearSkipped,
    required this.onClearPending,
    required this.onUploadPending,
    required this.onSelectTasks,
    required this.onPauseAll,
    required this.onResumeAll,
    required this.bulkResumeRunning,
  });

  final TransferKind kind;
  final TransferManager manager;
  final List<TransferTask> tasks;
  final bool selecting;
  final Set<String> selected;

  /// 正在播放删除动画的记录 id。
  final Set<String> removing;

  /// 单项修改后的高亮闪烁计数，按任务 id 索引。
  final Map<String, int> pulse;

  final void Function(String id) onToggle;
  final void Function({String? taskId}) onLongPress;

  /// 点 ⋯ / 鼠标右键：打开条目菜单（锚点是行或⋯按钮的 context）。
  final void Function(
    TransferTask task,
    BuildContext anchorContext, {
    Offset? pointerPosition,
  })
  onMenu;

  /// 单项取消 / 删除：先播放移除动画，再交给管理器删除记录。
  final Future<void> Function(TransferTask task) onRemove;

  /// 打开已下载的文件（外壳注入，默认交给系统默认程序）。
  final TransferFileOpener openFile;

  final VoidCallback onCancelActive;
  final VoidCallback onClearCompleted;
  final VoidCallback onClearFailed;
  final VoidCallback onClearSkipped;
  final VoidCallback onClearPending;
  final VoidCallback onUploadPending;
  final void Function(Iterable<String>) onSelectTasks;
  final VoidCallback onPauseAll;
  final VoidCallback onResumeAll;
  final bool bulkResumeRunning;

  /// 点击条目：多选中切换选中；否则只有「下载完成」的条目能打开文件，
  /// 上传条目（以及进行中 / 失败的下载）点击不做任何反应。
  Future<void> _handleTap(BuildContext context, TransferTask task) async {
    if (selecting) {
      onToggle(task.id);
      return;
    }
    final path = task.savedPath;
    if (task.kind == TransferKind.download &&
        task.status == TransferStatus.done &&
        path != null) {
      final opened = await openFile(path, name: task.name);
      if (!opened.isSuccess && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              fileOpenFailureMessage(
                context.l10n,
                opened.failure ?? FileOpenFailure.systemError,
              ),
            ),
          ),
        );
      }
    }
  }

  Widget _actionButton({
    required String key,
    required String label,
    required VoidCallback? onPressed,
  }) {
    return TextButton(
      key: ValueKey(key),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      child: Text(label, maxLines: 1, softWrap: false),
    );
  }

  List<Widget> _sectionActions({
    required AppLocalizations l10n,
    required String key,
    required Iterable<TransferTask> tasks,
    required List<Widget> actions,
  }) {
    if (!selecting) return actions;
    return [
      _actionButton(
        key: key,
        label: l10n.select,
        onPressed: () => onSelectTasks(tasks.map((task) => task.id)),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final compactHeader = useCompactSectionHeader(context);
    // 紧凑标题自身不带上边距，组间补足 16dp；宽屏标题自带这一档。
    final sectionGap = compactHeader ? kPageContentBlockGap : 0.0;
    if (tasks.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          // 底栏盖在正文上方时，空状态保持在可见区域居中
          padding: EdgeInsets.only(bottom: shellBottomBarInset(context)),
          child: Center(
            child: EmptyHint(
              icon: kind == TransferKind.upload ? Icons.upload : Icons.download,
              text: kind == TransferKind.upload
                  ? l10n.noUploads
                  : l10n.noDownloads,
            ),
          ),
        ),
      );
    }
    final pending = _newestFirst(tasks.where(_isPendingUpload));
    final active = _newestFirst(tasks.where(_isInProgressTask));
    final skipped = _newestFirst(tasks.where(_isSkippedUpload));
    final failed = _newestFirst(tasks.where(_isFailedTask));
    final completed = _newestFirst(tasks.where(_isCompletedTask));
    final paused = active
        .where((task) => task.status == TransferStatus.paused)
        .length;
    final pausable = active.where(_isPausableDownload).length;
    final activeActions = <Widget>[];
    if (kind == TransferKind.upload) {
      activeActions.add(
        _actionButton(
          key: 'transfers-cancel-all',
          label: l10n.cancelAll,
          onPressed: onCancelActive,
        ),
      );
    } else if (paused == 0) {
      activeActions.add(
        _actionButton(
          key: 'transfers-pause-all',
          label: l10n.pauseAll,
          onPressed: pausable == 0 ? null : onPauseAll,
        ),
      );
    } else if (pausable > 0) {
      activeActions.add(
        _actionButton(
          key: 'transfers-resume-all',
          label: l10n.resumeAll,
          onPressed: bulkResumeRunning ? null : onResumeAll,
        ),
      );
    } else {
      activeActions.addAll([
        _actionButton(
          key: 'transfers-cancel-all',
          label: l10n.cancelAll,
          onPressed: onCancelActive,
        ),
        _actionButton(
          key: 'transfers-resume-all',
          label: l10n.resumeAll,
          onPressed: bulkResumeRunning ? null : onResumeAll,
        ),
      ]);
    }
    return SliverPadding(
      // 紧凑标题由页面容器补足顶部 16dp；宽屏标题自带这一档。
      padding: EdgeInsets.fromLTRB(16, compactHeader ? 16 : 0, 16, 16),
      sliver: SliverMainAxisGroup(
        slivers: [
          if (active.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionHeader(
                title: l10n.inProgress,
                count: active.length,
                compact: compactHeader,
                actions: _sectionActions(
                  l10n: l10n,
                  key: 'transfers-select-active',
                  tasks: active,
                  actions: activeActions,
                ),
              ),
            ),
            // MD3E 连接式列表（懒加载）：组外侧 16dp / 组内相邻 4dp，和收藏页同款
            SegmentedSliverList(
              adaptive: true,
              minItemWidth: kAdaptiveDenseListItemMinWidth,
              // 幸存条目按 key 复用元素，删除后不重播出现动画
              findChildIndexCallback: childIndexLookup(
                active,
                (t) => ValueKey('transfer-${t.id}'),
              ),
              itemCount: active.length,
              isSelected: (index) => selected.contains(active[index].id),
              itemBuilder: (context, index) => _TransferTile(
                key: ValueKey('transfer-${active[index].id}'),
                task: active[index],
                manager: manager,
                onRemove: onRemove,
                removing: removing.contains(active[index].id),
                pulse: pulse[active[index].id] ?? 0,
                selecting: selecting,
                selected: selected.contains(active[index].id),
                onTap: () => _handleTap(context, active[index]),
                onLongPress: () => onLongPress(taskId: active[index].id),
                onMenu: (anchorContext, {pointerPosition}) => onMenu(
                  active[index],
                  anchorContext,
                  pointerPosition: pointerPosition,
                ),
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: sectionGap)),
          ],
          if (pending.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionHeader(
                title: l10n.pendingUploads,
                count: pending.length,
                compact: compactHeader,
                actions: _sectionActions(
                  l10n: l10n,
                  key: 'transfers-select-pending',
                  tasks: pending,
                  actions: [
                    _actionButton(
                      key: 'transfers-clear-pending',
                      label: l10n.clearAll,
                      onPressed: onClearPending,
                    ),
                    _actionButton(
                      key: 'transfers-upload-pending',
                      label: l10n.upload,
                      onPressed: onUploadPending,
                    ),
                  ],
                ),
              ),
            ),
            SegmentedSliverList(
              adaptive: true,
              minItemWidth: kAdaptiveDenseListItemMinWidth,
              findChildIndexCallback: childIndexLookup(
                pending,
                (t) => ValueKey('transfer-${t.id}'),
              ),
              itemCount: pending.length,
              isSelected: (index) => selected.contains(pending[index].id),
              itemBuilder: (context, index) => _TransferTile(
                key: ValueKey('transfer-${pending[index].id}'),
                task: pending[index],
                manager: manager,
                onRemove: onRemove,
                removing: removing.contains(pending[index].id),
                pulse: pulse[pending[index].id] ?? 0,
                selecting: selecting,
                selected: selected.contains(pending[index].id),
                onTap: () => _handleTap(context, pending[index]),
                onLongPress: () => onLongPress(taskId: pending[index].id),
                onMenu: (anchorContext, {pointerPosition}) => onMenu(
                  pending[index],
                  anchorContext,
                  pointerPosition: pointerPosition,
                ),
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: sectionGap)),
          ],
          if (skipped.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionHeader(
                title: l10n.skippedUploads,
                count: skipped.length,
                compact: compactHeader,
                actions: _sectionActions(
                  l10n: l10n,
                  key: 'transfers-select-skipped',
                  tasks: skipped,
                  actions: [
                    _actionButton(
                      key: 'transfers-clear-skipped',
                      label: l10n.clearAll,
                      onPressed: onClearSkipped,
                    ),
                  ],
                ),
              ),
            ),
            SegmentedSliverList(
              adaptive: true,
              minItemWidth: kAdaptiveDenseListItemMinWidth,
              findChildIndexCallback: childIndexLookup(
                skipped,
                (t) => ValueKey('transfer-${t.id}'),
              ),
              itemCount: skipped.length,
              isSelected: (index) => selected.contains(skipped[index].id),
              itemBuilder: (context, index) => _TransferTile(
                key: ValueKey('transfer-${skipped[index].id}'),
                task: skipped[index],
                manager: manager,
                onRemove: onRemove,
                removing: removing.contains(skipped[index].id),
                pulse: pulse[skipped[index].id] ?? 0,
                selecting: selecting,
                selected: selected.contains(skipped[index].id),
                onTap: () => _handleTap(context, skipped[index]),
                onLongPress: () => onLongPress(taskId: skipped[index].id),
                onMenu: (anchorContext, {pointerPosition}) => onMenu(
                  skipped[index],
                  anchorContext,
                  pointerPosition: pointerPosition,
                ),
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: sectionGap)),
          ],
          if (failed.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionHeader(
                title: l10n.failed,
                count: failed.length,
                compact: compactHeader,
                actions: _sectionActions(
                  l10n: l10n,
                  key: 'transfers-select-failed',
                  tasks: failed,
                  actions: [
                    _actionButton(
                      key: 'transfers-clear-failed',
                      label: l10n.clearAll,
                      onPressed: onClearFailed,
                    ),
                  ],
                ),
              ),
            ),
            SegmentedSliverList(
              adaptive: true,
              minItemWidth: kAdaptiveDenseListItemMinWidth,
              findChildIndexCallback: childIndexLookup(
                failed,
                (t) => ValueKey('transfer-${t.id}'),
              ),
              itemCount: failed.length,
              isSelected: (index) => selected.contains(failed[index].id),
              itemBuilder: (context, index) => _TransferTile(
                key: ValueKey('transfer-${failed[index].id}'),
                task: failed[index],
                manager: manager,
                onRemove: onRemove,
                removing: removing.contains(failed[index].id),
                pulse: pulse[failed[index].id] ?? 0,
                selecting: selecting,
                selected: selected.contains(failed[index].id),
                onTap: () => _handleTap(context, failed[index]),
                onLongPress: () => onLongPress(taskId: failed[index].id),
                onMenu: (anchorContext, {pointerPosition}) => onMenu(
                  failed[index],
                  anchorContext,
                  pointerPosition: pointerPosition,
                ),
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: sectionGap)),
          ],
          if (completed.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionHeader(
                title: l10n.finished,
                count: completed.length,
                compact: compactHeader,
                actions: _sectionActions(
                  l10n: l10n,
                  key: 'transfers-select-finished',
                  tasks: completed,
                  actions: [
                    _actionButton(
                      key: 'transfers-clear-finished',
                      label: l10n.clearAll,
                      onPressed: onClearCompleted,
                    ),
                  ],
                ),
              ),
            ),
            SegmentedSliverList(
              adaptive: true,
              minItemWidth: kAdaptiveDenseListItemMinWidth,
              findChildIndexCallback: childIndexLookup(
                completed,
                (t) => ValueKey('transfer-${t.id}'),
              ),
              // 与收藏页同色（SegmentedList 默认 surfaceContainerLow）
              itemCount: completed.length,
              isSelected: (index) => selected.contains(completed[index].id),
              itemBuilder: (context, index) => _TransferTile(
                key: ValueKey('transfer-${completed[index].id}'),
                task: completed[index],
                manager: manager,
                onRemove: onRemove,
                removing: removing.contains(completed[index].id),
                pulse: pulse[completed[index].id] ?? 0,
                selecting: selecting,
                selected: selected.contains(completed[index].id),
                onTap: () => _handleTap(context, completed[index]),
                onLongPress: () => onLongPress(taskId: completed[index].id),
                onMenu: (anchorContext, {pointerPosition}) => onMenu(
                  completed[index],
                  anchorContext,
                  pointerPosition: pointerPosition,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 单条传输记录：MD3E 列表条目 —— 文件类型图标（圆角容器）+ 名称/状态 + 操作，
/// 进行中在下方显示进度条。
class _TransferTile extends StatelessWidget {
  const _TransferTile({
    super.key,
    required this.task,
    required this.manager,
    required this.onRemove,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onMenu,
    this.removing = false,
    this.pulse = 0,
  });

  final TransferTask task;
  final TransferManager manager;
  final Future<void> Function(TransferTask task) onRemove;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// 点 ⋯ / 鼠标右键：打开条目菜单（锚点分别为按钮 / 整行）。
  final void Function(BuildContext anchorContext, {Offset? pointerPosition})
  onMenu;
  final bool removing;
  final int pulse;

  String? _issueText(AppLocalizations l10n) {
    final issue = TransferIssue.decode(task.error);
    if (issue == null) return null;
    return switch (issue.code) {
      TransferIssueCode.skippedOversize =>
        issue.detail.isEmpty
            ? null
            : l10n.uploadSkippedReasonOversize(issue.detail),
      TransferIssueCode.skippedUnsupported =>
        l10n.uploadSkippedReasonUnsupported,
      TransferIssueCode.uploadSourceMissing => l10n.retryUploadFileGone,
      TransferIssueCode.uploadPermissionExpired =>
        l10n.retryUploadPermissionExpired,
      TransferIssueCode.uploadSourceUnavailable => l10n.retryUploadUnavailable,
      TransferIssueCode.uploadNeedLogin => l10n.uploadNeedLogin,
      TransferIssueCode.uploadInterruptedByAccountSwitch =>
        l10n.uploadInterruptedByAccountSwitch,
    };
  }

  String _statusText(AppLocalizations l10n) {
    switch (task.status) {
      case TransferStatus.pending:
        return l10n.pendingUploads;
      case TransferStatus.queued:
        return l10n.queued;
      case TransferStatus.resolving:
        return l10n.resolving;
      case TransferStatus.running:
        return task.kind == TransferKind.upload
            ? l10n.uploading
            : l10n.downloading;
      case TransferStatus.resuming:
        return l10n.resumingDownload;
      case TransferStatus.paused:
        return l10n.paused;
      case TransferStatus.saving:
        return l10n.saving;
      case TransferStatus.skipped:
        return l10n.skippedUploads;
      case TransferStatus.done:
        return l10n.completed;
      case TransferStatus.failed:
        return _issueText(l10n) ??
            l10n.transferFailureDetail(error: task.error);
      case TransferStatus.canceled:
        return l10n.canceled;
    }
  }

  String _sizeText(AppLocalizations l10n) {
    if (task.total <= 0) {
      return task.status == TransferStatus.running ||
              task.status == TransferStatus.resolving ||
              task.status == TransferStatus.resuming ||
              task.status == TransferStatus.saving
          ? l10n.unknownSize
          : '';
    }
    if (task.status == TransferStatus.pending) return formatBytes(task.total);
    if (task.received >= task.total) {
      final total = formatBytes(task.total);
      // 保存阶段重启后的暂停代表“下载已完成，只待本地发布”，保留两个完整
      // 数值让用户一眼看出字节已齐全；真正继续导出后会重新显示复制进度。
      if (task.status == TransferStatus.paused && task.exporting) {
        return '$total / $total';
      }
      return total;
    }
    return '${formatBytes(task.received)} / ${formatBytes(task.total)}';
  }

  String _statusLine(AppLocalizations l10n) {
    final status = _statusText(l10n);
    if (task.status == TransferStatus.done) {
      return task.total > 0 ? formatBytes(task.total) : '';
    }
    if (task.status == TransferStatus.failed) return status;
    if (task.status == TransferStatus.pending) {
      final issueText = _issueText(l10n);
      if (issueText != null) return issueText;
      final folder = task.folderId == '-1'
          ? l10n.root
          : task.folderName.trim().isEmpty
          ? l10n.targetFolder
          : task.folderName;
      final size = task.total > 0 ? formatBytes(task.total) : l10n.unknownSize;
      return l10n.uploadToFolder(folder, size);
    }
    if (task.status == TransferStatus.skipped) {
      final issueText = _issueText(l10n);
      if (issueText != null) return issueText;
      final reason = task.error?.trim() ?? '';
      if (reason.isEmpty) return status;
      return reason;
    }
    final size = _sizeText(l10n);
    return size.isEmpty ? status : '$status · $size';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final active =
        task.status == TransferStatus.running ||
        task.status == TransferStatus.queued;
    final resolving = task.status == TransferStatus.resolving;
    final resuming = task.status == TransferStatus.resuming;
    final paused = task.status == TransferStatus.paused;
    final saving = task.status == TransferStatus.saving;
    final skipped = _isSkippedUpload(task);
    final pending = _isPendingUpload(task);
    final completed = _isCompletedTask(task);
    final failed = _isFailedTask(task);
    final terminal = completed || failed;
    // 与首页 / 收藏共用同一套列表项布局，圆角由外层 SegmentedList 控制
    // 菜单要贴在被点的那颗 ⋯（鼠标右键时是整行）下方，所以这里得拿到两个 context
    return Builder(
      builder: (BuildContext rowContext) => Md3ListItem(
        key: ValueKey('transfer-${task.id}'),
        removing: removing,
        pulse: pulse,
        icon: iconForFile(task.name),
        iconColor: fileIconColor(task.name, brightness: scheme.brightness),
        title: task.name,
        subtitle: _statusLine(l10n),
        semanticsType: fileKindLabel(fileKindFor(task.name), l10n),
        titleMaxLines: 2,
        subtitleMaxLines: 2,
        selected: selected,
        onTap: onTap,
        onLongPress: onLongPress,
        // 鼠标：点图标块 = 进入多选并选中 / 已选中时取消选中
        onIconTap: iconTapFor(
          selected: selected,
          onTap: onTap,
          onLongPress: onLongPress,
        ),
        // 右键与 ⋯ 菜单可用性一致：多选和进行中任务都不响应。
        onSecondaryTap: selecting || (!terminal && !skipped && !pending)
            ? null
            : (Offset position) =>
                  onMenu(rowContext, pointerPosition: position),
        // 多选期间隐藏行内操作（避免误触），但保留占位：条目高度不跳
        trailing: HideKeepingSpace(
          hidden: selecting,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (task.kind == TransferKind.download &&
                  (active || resolving || resuming || saving))
                M3eIconButton(
                  tooltip: l10n.pauseDownload,
                  icon: Icons.pause,
                  onPressed: active ? () => manager.pause(task.id) : null,
                ),
              if (paused)
                M3eIconButton(
                  tooltip: l10n.resumeDownload,
                  icon: Icons.play_arrow,
                  onPressed: () => manager.resume(task.id),
                ),
              if (active || resolving || resuming || paused || saving)
                M3eIconButton(
                  tooltip: l10n.cancelTask,
                  icon: Icons.close,
                  onPressed: saving ? null : () => unawaited(onRemove(task)),
                ),
              if (pending)
                M3eIconButton(
                  key: ValueKey('upload-start-${task.id}'),
                  tooltip: l10n.upload,
                  icon: Icons.upload,
                  onPressed: () => manager.startUploads([task.id]),
                ),
              if (terminal || skipped || pending)
                Builder(
                  builder: (BuildContext buttonContext) => M3eIconButton(
                    tooltip: l10n.moreActions,
                    icon: Icons.more_vert,
                    onPressed: () => onMenu(buttonContext),
                  ),
                ),
            ],
          ),
        ),
        bottom: active || resolving || resuming || paused || saving
            ? M3eLinearProgressIndicator(
                // 上传 / 下载真正运行时都用波浪；解析、排队、暂停、恢复和
                // 保存阶段保持平直，避免和实际传输状态混淆。
                // 进度 / 轨道用 M3 的默认角色（primary / secondary container），
                // 不再另外指定颜色。
                value: resolving ? null : task.progress,
                wavy: task.status == TransferStatus.running,
              )
            : null,
      ),
    );
  }
}

/// 分享下载文件时用的 MIME：APK 单独识别（其它应用按包安装），
/// 其余交给系统按扩展名兜底。
String _shareMimeFor(String name) => name.toLowerCase().endsWith('.apk')
    ? 'application/vnd.android.package-archive'
    : 'application/octet-stream';
