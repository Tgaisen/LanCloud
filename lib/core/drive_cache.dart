import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api/models.dart';

class CachedFolder {
  CachedFolder({
    required this.folders,
    required this.files,
    required this.path,
    required this.page,
    required this.hasMore,
  });

  final List<LzFolder> folders;
  final List<LzFile> files;
  final List<PathNode> path;
  final int page;
  final bool hasMore;

  Map<String, dynamic> toJson() => {
    'folders': folders.map((f) => f.toJson()).toList(),
    'files': files.map((f) => f.toJson()).toList(),
    'path': path.map((p) => p.toJson()).toList(),
    'page': page,
    'hasMore': hasMore,
  };

  factory CachedFolder.fromJson(Map<String, dynamic> j) => CachedFolder(
    folders: (j['folders'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(LzFolder.fromJson)
        .toList(),
    files: (j['files'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(LzFile.fromJson)
        .toList(),
    path: (j['path'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(PathNode.fromJson)
        .toList(),
    page: (j['page'] as num?)?.toInt() ?? 1,
    hasMore: j['hasMore'] as bool? ?? false,
  );
}

/// 一次网盘写入的语义化描述，供缓存层统一判断受影响目录。
enum DriveMutationKind {
  createFolder,
  uploadFile,
  renameFolder,
  renameFile,
  moveFile,
  deleteFile,
  deleteFolder,
  updateFileDescription,
  updateFolderDescription,
  updateFilePassword,
  updateFolderPassword,
}

final class DriveMutation {
  const DriveMutation({
    required this.accountUid,
    required this.kind,
    this.parentId,
    this.targetFolderId,
    this.itemId,
    this.origin,
  });

  final String accountUid;
  final DriveMutationKind kind;

  /// 新建、上传目标或源目录；文件/文件夹操作时为所在父目录。
  final String? parentId;

  /// 仅移动文件使用：目标目录。
  final String? targetFolderId;

  /// 被修改的文件或文件夹 ID。
  final String? itemId;

  /// 发起写入的页面对象；发起页自行维护即时状态，其他页面据此刷新。
  final Object? origin;
}

/// 缓存失效通知：包含账号、实际删除的缓存键以及触发它的写入类型。
final class DriveCacheInvalidation {
  DriveCacheInvalidation({
    required this.accountUid,
    required Set<String> folderIds,
    required this.kind,
    this.itemId,
    this.origin,
  }) : folderIds = Set<String>.unmodifiable(folderIds);

  final String accountUid;
  final Set<String> folderIds;
  final DriveMutationKind kind;
  final String? itemId;
  final Object? origin;
}

/// 读取目录前取得的版本凭证；失效或新的快照写入后旧凭证自动作废。
final class DriveCacheToken {
  const DriveCacheToken._(
    this._uid,
    this._epoch,
    this.folderId,
    this._generation,
  );

  final String? _uid;
  final int _epoch;
  final int _generation;
  final String folderId;
}

typedef DriveCacheChangeListener = void Function(DriveCacheInvalidation change);

/// 网盘目录的内存缓存：返回上一级时直接命中，避免重复请求。
/// 根目录（-1）会持久化，冷启动时可直接展示。
/// 缓存按账号隔离：换账号时会整体清空，根快照也按账号分开存。
class DriveCache {
  static const _prefsPrefix = 'drive_cache_root';

  /// 旧版本只有一个全局快照，无法判断属于哪个账号，绑定账号时直接丢弃。
  static const _legacyPrefsKey = 'drive_cache_root';

  final Map<String, CachedFolder> _folders = {};
  final Map<String, int> _generations = {};
  final List<DriveCacheChangeListener> _changeListeners = [];
  String? _uid;
  int _epoch = 0;
  Future<void> _diskTail = Future<void>.value();

  String _prefsKeyFor(String? uid) => '${_prefsPrefix}_${uid ?? 'anon'}';

  int _generationOf(String folderId) => _generations[folderId] ?? 0;

  int _bumpGeneration(String folderId) {
    final next = _generationOf(folderId) + 1;
    _generations[folderId] = next;
    return next;
  }

  void addChangeListener(DriveCacheChangeListener listener) {
    _changeListeners.add(listener);
  }

  void removeChangeListener(DriveCacheChangeListener listener) {
    _changeListeners.remove(listener);
  }

  /// 绑定当前账号：账号变化时清空内存缓存，并读取该账号自己的根快照。
  Future<void> bindAccount(String? uid) async {
    if (_uid == uid) return;
    _uid = uid;
    _epoch += 1;
    _folders.clear();
    _generations.clear();
    await loadFromDisk();
  }

  CachedFolder? get(String folderId) => _folders[folderId];

  /// 开始读取/刷新某目录时取得版本凭证。
  DriveCacheToken tokenFor(String folderId) =>
      DriveCacheToken._(_uid, _epoch, folderId, _generationOf(folderId));

  bool isFresh(DriveCacheToken token) =>
      token._uid == _uid &&
      token._epoch == _epoch &&
      token._generation == _generationOf(token.folderId);

  void put(String folderId, CachedFolder value) {
    _folders[folderId] = value;
    final generation = _bumpGeneration(folderId);
    // 键名在这里就取好：写入是异步的，期间可能已经换了账号或该目录已失效
    if (folderId == '-1') {
      unawaited(
        _persistRoot(
          _uid,
          value,
          expectedEpoch: _epoch,
          expectedGeneration: generation,
        ),
      );
    }
  }

  /// 仅当读取期间目录未失效、也没有被更新的快照覆盖时写入结果。
  bool putIfFresh(String folderId, CachedFolder value, DriveCacheToken token) {
    if (token.folderId != folderId || !isFresh(token)) return false;
    put(folderId, value);
    return true;
  }

  /// 按写入语义精确作废受影响目录，并通知页面处理可见的旧状态。
  Future<void> invalidateForMutation(DriveMutation mutation) {
    final affected = <String>{};
    void addFolder(String? folderId) {
      if (folderId != null && folderId.isNotEmpty) affected.add(folderId);
    }

    switch (mutation.kind) {
      case DriveMutationKind.createFolder ||
          DriveMutationKind.uploadFile ||
          DriveMutationKind.renameFile ||
          DriveMutationKind.deleteFile ||
          DriveMutationKind.updateFileDescription ||
          DriveMutationKind.updateFolderDescription ||
          DriveMutationKind.updateFilePassword ||
          DriveMutationKind.updateFolderPassword:
        addFolder(mutation.parentId);
      case DriveMutationKind.moveFile:
        addFolder(mutation.parentId);
        addFolder(mutation.targetFolderId);
      case DriveMutationKind.renameFolder || DriveMutationKind.deleteFolder:
        addFolder(mutation.parentId);
        final itemId = mutation.itemId;
        if (itemId != null && mutation.accountUid == _uid) {
          for (final entry in _folders.entries) {
            if (entry.key == itemId ||
                entry.value.path.any((node) => node.id == itemId)) {
              affected.add(entry.key);
            }
          }
        }
    }
    return _invalidate(mutation.accountUid, affected, mutation);
  }

  Future<void> _invalidate(
    String accountUid,
    Set<String> folderIds,
    DriveMutation mutation,
  ) async {
    if (folderIds.isEmpty) return;
    if (accountUid == _uid) {
      for (final folderId in folderIds) {
        _folders.remove(folderId);
        _bumpGeneration(folderId);
      }
    }
    final change = DriveCacheInvalidation(
      accountUid: accountUid,
      folderIds: folderIds,
      kind: mutation.kind,
      itemId: mutation.itemId,
      origin: mutation.origin,
    );
    for (final listener in List<DriveCacheChangeListener>.of(
      _changeListeners,
    )) {
      try {
        listener(change);
      } catch (_) {
        // 单个页面监听器异常不能影响已经完成的网盘写入或其它页面刷新。
      }
    }
    if (folderIds.contains('-1')) {
      await _removePersistedRoot(accountUid);
    }
  }

  /// 文件夹改名后同步缓存：父目录快照里的条目、以及各快照路径里的节点。
  /// 不做的话再进入该目录时，路径栏 / 列表会显示改名前的旧名称。
  void renameFolder(String folderId, String newName) {
    final uid = _uid;
    final epoch = _epoch;
    for (final entry in _folders.entries.toList()) {
      final cached = entry.value;
      var changed = false;

      final folders = <LzFolder>[];
      for (final folder in cached.folders) {
        if (folder.id == folderId && folder.name != newName) {
          folders.add(
            LzFolder(
              id: folder.id,
              name: newName,
              desc: folder.desc,
              hasPwd: folder.hasPwd,
            ),
          );
          changed = true;
        } else {
          folders.add(folder);
        }
      }

      final path = <PathNode>[];
      for (final node in cached.path) {
        if (node.id == folderId && node.name != newName) {
          path.add(PathNode(id: node.id, name: newName));
          changed = true;
        } else {
          path.add(node);
        }
      }

      if (!changed) continue;
      final updated = CachedFolder(
        folders: folders,
        files: cached.files,
        path: path,
        page: cached.page,
        hasMore: cached.hasMore,
      );
      _folders[entry.key] = updated;
      final generation = _bumpGeneration(entry.key);
      if (entry.key == '-1') {
        unawaited(
          _persistRoot(
            uid,
            updated,
            expectedEpoch: epoch,
            expectedGeneration: generation,
          ),
        );
      }
    }
  }

  /// 冷启动 / 换账号时读取该账号上次持久化的根目录快照。
  Future<void> loadFromDisk() async {
    final uid = _uid;
    final epoch = _epoch;
    final generation = _generationOf('-1');
    try {
      final prefs = await SharedPreferences.getInstance();
      // 旧版本的全局快照作废，避免新账号读到别的账号的目录
      if (prefs.containsKey(_legacyPrefsKey)) {
        await prefs.remove(_legacyPrefsKey);
      }
      final raw = prefs.getString(_prefsKeyFor(uid));
      if (raw == null ||
          raw.isEmpty ||
          _uid != uid ||
          _epoch != epoch ||
          _generationOf('-1') != generation ||
          _folders.containsKey('-1')) {
        return;
      }
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        final cached = CachedFolder.fromJson(map);
        // 根目录快照不应带路径；坏快照直接丢弃，冷启动走网络重拉
        if (cached.path.isEmpty &&
            _uid == uid &&
            _epoch == epoch &&
            _generationOf('-1') == generation &&
            !_folders.containsKey('-1')) {
          _folders['-1'] = cached;
        }
      }
    } catch (_) {
      // 缓存损坏时忽略，走正常网络加载
    }
  }

  Future<void> _persistRoot(
    String? uid,
    CachedFolder value, {
    required int expectedEpoch,
    required int expectedGeneration,
  }) {
    final key = _prefsKeyFor(uid);
    bool stillFresh() =>
        _uid == uid &&
        _epoch == expectedEpoch &&
        _generationOf('-1') == expectedGeneration;
    final operation = _diskTail.then((_) async {
      try {
        if (!stillFresh()) return;
        final prefs = await SharedPreferences.getInstance();
        if (!stillFresh()) return;
        await prefs.setString(key, jsonEncode(value.toJson()));
        if (!stillFresh()) await prefs.remove(key);
      } catch (_) {}
    });
    _diskTail = operation;
    return operation;
  }

  Future<void> _removePersistedRoot(String? uid) {
    final key = _prefsKeyFor(uid);
    final operation = _diskTail.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(key);
      } catch (_) {}
    });
    _diskTail = operation;
    return operation;
  }

  void clear() {
    _folders.clear();
    _generations.clear();
    _epoch += 1;
    unawaited(_removePersistedRoot(_uid));
  }

  void dispose() {
    _changeListeners.clear();
  }
}
