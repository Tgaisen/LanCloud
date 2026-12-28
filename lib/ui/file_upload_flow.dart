import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/account_state.dart';
import '../core/api/lanzou_client.dart';
import '../core/api/lanzou_client_registry.dart';
import '../core/drag_drop.dart';
import '../core/saf_storage.dart';
import '../core/transfer/transfer_manager.dart';
import '../core/transfer/transfer_manager_provider.dart';
import '../l10n/l10n.dart';
import 'drive_page.dart';
import 'folder_picker_memory.dart';

/// 待上传的一份文件来源。拖拽、外部分享和已完成下载都转换成它。
class UploadFileSource {
  const UploadFileSource({
    required this.name,
    this.path = '',
    this.contentUri = '',
    this.size = 0,
  });

  factory UploadFileSource.fromPath(String path) =>
      UploadFileSource(name: p.basename(path), path: path);

  factory UploadFileSource.fromDrop(DropFile file) => UploadFileSource(
    name: file.name,
    path: file.path,
    contentUri: file.uri,
    size: file.size,
  );

  final String name;
  final String path;

  /// 需要交给原生层复制到缓存后再上传的 `content://` URI。
  final String contentUri;
  final int size;
}

/// 一次外部文件上传流程的结果。
class FileUploadResult {
  const FileUploadResult({
    this.uploaded = 0,
    this.skippedUploads = 0,
    this.failed = 0,
    this.canceled = false,
  });

  static const userCanceled = FileUploadResult(canceled: true);

  final int uploaded;
  final int skippedUploads;
  final int failed;
  final bool canceled;
}

/// 统一处理外部分享、拖拽和下载记录发起的上传：总是先选目标文件夹。
Future<FileUploadResult> uploadFilesToDrive(
  BuildContext context,
  List<UploadFileSource> files, {
  LanzouClient? Function()? clientResolver,
}) async {
  if (files.isEmpty) return const FileUploadResult();
  final container = ProviderScope.containerOf(context, listen: false);
  final l10n = context.l10n;
  final client = _resolveClient(container, clientResolver);
  if (client == null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.notLoggedIn)));
    return FileUploadResult.userCanceled;
  }

  final names = [for (final file in files) _sourceName(file)];
  final target = await showFolderPicker(
    context,
    client: client,
    purpose: FolderPickerPurpose.upload,
    confirmLabel: l10n.uploadHere,
    initialName: names.length == 1 ? names.single : null,
  );
  if (target == null || !context.mounted) {
    return FileUploadResult.userCanceled;
  }

  await client.fetchAccountInfo();
  if (!context.mounted) return FileUploadResult.userCanceled;
  final transfers = container.read(transferManagerProvider);
  var uploaded = 0;
  var skippedUploads = 0;
  var failed = 0;
  for (var i = 0; i < files.length; i++) {
    if (!context.mounted) break;
    final path = await _materialize(files[i]);
    if (path == null || path.isEmpty) {
      failed += 1;
      continue;
    }
    final edited = names.length == 1 ? target.fileName : null;
    final name = edited != null && edited.isNotEmpty ? edited : names[i];
    final result = transfers.addUpload(
      name: name,
      folderId: target.folderId,
      folderName: target.folderId == '-1' ? '' : target.name,
      path: path,
    );
    if (result.accepted) {
      uploaded += 1;
    } else {
      skippedUploads += 1;
    }
  }
  return FileUploadResult(
    uploaded: uploaded,
    skippedUploads: skippedUploads,
    failed: failed,
  );
}

/// 上传入队后的统一汇总提示。
void showFileUploadSummary(BuildContext context, FileUploadResult result) {
  if (!context.mounted || result.canceled) return;
  final l10n = context.l10n;
  final parts = <String>[
    if (result.uploaded > 0) l10n.dropUploaded(result.uploaded),
    if (result.skippedUploads > 0)
      l10n.dropSkippedUploads(result.skippedUploads),
    if (result.failed > 0) l10n.dropFailed(result.failed),
  ];
  if (parts.isEmpty) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(parts.join('，'))));
}

LanzouClient? _resolveClient(
  ProviderContainer container,
  LanzouClient? Function()? clientResolver,
) {
  if (clientResolver != null) return clientResolver();
  final accounts = container.read(accountStateProvider).store;
  final uid = accounts.activeUid;
  if (uid == null) return null;
  return container
      .read(lanzouClientRegistryProvider)
      .clientFor(uid, cookie: accounts.byUid(uid)?.cookie);
}

String _sourceName(UploadFileSource source) {
  if (source.name.trim().isNotEmpty) return source.name;
  if (source.path.isNotEmpty && !SafStorage.isContentUri(source.path)) {
    return p.basename(source.path);
  }
  return 'file';
}

/// 本地路径可直接入队；`content://` 先像拖拽文件一样复制到应用缓存。
Future<String?> _materialize(UploadFileSource source) async {
  if (source.path.isNotEmpty && !SafStorage.isContentUri(source.path)) {
    return source.path;
  }
  final uri = source.contentUri.isNotEmpty
      ? source.contentUri
      : (SafStorage.isContentUri(source.path) ? source.path : '');
  if (!SafStorage.isContentUri(uri)) return null;
  return DragDropChannel.instance.copyToCache(
    DropFile(uri: uri, name: _sourceName(source), size: source.size),
  );
}
