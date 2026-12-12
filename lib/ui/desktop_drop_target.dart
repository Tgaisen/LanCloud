import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/drag_drop.dart';
import '../core/platform_capabilities.dart';

/// 桌面端窗口级拖拽：把文件从资源管理器拖进窗口。
///
/// Android 那边是原生通道直接把事件推进来（见 [DragDropChannel]），
/// 这里用 desktop_drop 的窗口 drop target 接住桌面事件，转成同一套
/// [DropHover] / [DropPayload]，后面的处理流程完全共用。
///
/// 注意：desktop_drop 在 Windows 上拿不到拖拽的文本内容（rawText 为 null），
/// 所以桌面端只支持拖文件，不支持把链接文字拖进来（仍可用粘贴 / 剪贴板识别）。
class DesktopDropTarget extends ConsumerWidget {
  const DesktopDropTarget({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supportsDesktopDrop = ref
        .watch(platformCapabilitiesProvider)
        .supportsDesktopDrop;
    if (!supportsDesktopDrop) return child;
    final hover = DragDropChannel.instance.hover;
    return DropTarget(
      onDragEntered: (_) => hover.value = const DropHover(files: 1),
      onDragExited: (_) => hover.value = null,
      onDragDone: (details) {
        hover.value = null;
        unawaited(_dispatch(details.files));
      },
      child: child,
    );
  }

  /// 拖入的目录展开成里面的文件（上传任务只认文件路径）。
  static Future<void> _dispatch(List<DropItem> items) async {
    final files = await expandDroppedItems(items);
    if (files.isEmpty) return;
    DragDropChannel.instance.onDrop?.call(DropPayload(files: files));
  }

  /// 把桌面拖入项规范化为唯一文件列表。
  ///
  /// Linux/Windows 插件会把目录也包装成 [DropItemFile]；这里再按文件系统
  /// 类型检查一次，递归展开目录并跳过符号链接，避免把目录误当上传文件或
  /// 因链接循环重复遍历。
  @visibleForTesting
  static Future<List<DropFile>> expandDroppedItems(
    Iterable<DropItem> items,
  ) async {
    final files = <DropFile>[];
    final paths = <String>{};
    for (final item in items) {
      if (await _isDirectory(item)) {
        await _appendDirectoryFiles(item.path, files, paths);
        continue;
      }
      if (paths.add(item.path)) files.add(await _toDropFile(item));
    }
    return files;
  }

  static Future<bool> _isDirectory(DropItem item) async {
    if (item is DropItemDirectory) return true;
    try {
      return await FileSystemEntity.type(item.path, followLinks: false) ==
          FileSystemEntityType.directory;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _appendDirectoryFiles(
    String directoryPath,
    List<DropFile> files,
    Set<String> paths,
  ) async {
    final childPaths = <String>[];
    try {
      await for (final entity in Directory(
        directoryPath,
      ).list(recursive: true, followLinks: false)) {
        if (entity is File) childPaths.add(entity.path);
      }
    } catch (_) {
      return;
    }
    childPaths.sort();
    for (final path in childPaths) {
      if (!paths.add(path)) continue;
      files.add(await _toDropFile(DropItemFile(path)));
    }
  }

  static Future<DropFile> _toDropFile(DropItem item) async {
    var size = 0;
    try {
      size = await item.length();
    } catch (_) {
      // 读不到大小不影响上传（上传时按文件本身算）
    }
    return DropFile(
      uri: Uri.file(item.path).toString(),
      name: item.name,
      // 桌面端拖进来的是真实本地路径，不需要再复制到缓存
      path: item.path,
      size: size,
      mime: item.mimeType ?? '',
    );
  }
}
