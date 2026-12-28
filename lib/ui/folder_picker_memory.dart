import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 目标文件夹选择器的使用场景。
enum FolderPickerPurpose { upload, move }

/// 本次运行期间记住的上传 / 移动目标目录。
///
/// 按账号分别保存，上传与移动互不影响；不落盘，应用重启后自然清空。
class FolderPickerMemory {
  final Map<String, Map<FolderPickerPurpose, String>> _targets = {};

  String? targetFor({
    required String accountUid,
    required FolderPickerPurpose purpose,
  }) => _targets[accountUid]?[purpose];

  void remember({
    required String accountUid,
    required FolderPickerPurpose purpose,
    required String folderId,
  }) {
    if (folderId.isEmpty) return;
    _targets.putIfAbsent(accountUid, () => {})[purpose] = folderId;
  }

  void forget({
    required String accountUid,
    required FolderPickerPurpose purpose,
  }) {
    final slots = _targets[accountUid];
    if (slots == null) return;
    slots.remove(purpose);
    if (slots.isEmpty) _targets.remove(accountUid);
  }
}

/// 应用级选择器会话记忆：非 autoDispose，随 ProviderContainer 存活。
final folderPickerMemoryProvider = Provider<FolderPickerMemory>(
  (ref) => FolderPickerMemory(),
);
