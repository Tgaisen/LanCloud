import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:dio/dio.dart' show CancelToken, DioException, DioExceptionType;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/account_state.dart';
import '../core/api/lanzou_client.dart';
import '../core/api/lanzou_client_registry.dart';
import '../core/api/models.dart';
import '../core/cache_page_settings_state.dart';
import '../core/data/app_db.dart';
import '../core/data/app_db_provider.dart';
import '../core/drive_cache.dart';
import '../core/drive_mutation_service.dart';
import '../core/drive_state.dart';
import '../core/duplicate_files.dart';
import '../core/file_picker_channel.dart';
import '../core/file_name_collation.dart';
import '../core/folder_colors.dart';
import '../core/list_home_settings_state.dart';
import '../core/navigation_appearance_settings_state.dart';
import '../core/navigation_state.dart';
import '../core/platform_capabilities.dart';
import '../core/rename_rule.dart';
import '../core/search_options.dart';
import '../core/search_settings_state.dart';
import '../core/transfer/transfer_manager.dart';
import '../core/transfer/transfer_manager_provider.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'download_mark.dart';
import 'duplicate_file_sheet.dart';
import 'folder_color_picker.dart';
import 'folder_picker_memory.dart';
import 'm3e.dart';
import 'reduce_motion.dart';
import 'rename_dialogs.dart';
import 'search_options_button.dart';
import 'scroll_tint.dart';
import 'top_level_transition.dart';

/// 目录进入动画：总时长要容纳常见一屏条目的错峰起点；单项动画与步长
/// 仍保持原来的 232 / 26ms，后续条目再按列表数量缩放到可用时间内。
const Duration _driveEnterDuration = Duration(milliseconds: 720);
const double _driveEnterDurationMs = 720;
const double _driveEnterItemDurationMs = 232;
const double _driveEnterStepMs = 26;

/// 网盘预览窗格的固定宽度，以及开启两栏时左侧列表至少要保留的宽度。
const double kDrivePreviewPaneWidth = 360;
const double kDrivePreviewPaneMinListWidth = 520;
const double kDrivePreviewPaneGap = 8;
const double kDrivePreviewPaneBreakpoint =
    kDrivePreviewPaneWidth +
    kDrivePreviewPaneMinListWidth +
    kDrivePreviewPaneGap;
const double _previewPaneListReservation =
    kDrivePreviewPaneWidth + kDrivePreviewPaneGap;
const Duration _previewPaneOpenLayoutDuration = Duration(milliseconds: 250);
const Duration _previewPaneCloseLayoutDuration = Duration(milliseconds: 120);

/// 右窗格当前展示的对象；模型随列表刷新更新，目标 ID 不变时属性页继续保留。
sealed class _DrivePreviewTarget {
  const _DrivePreviewTarget();

  String get id;
}

final class _FilePreviewTarget extends _DrivePreviewTarget {
  const _FilePreviewTarget(this.file);

  final LzFile file;

  @override
  String get id => file.id;
}

final class _FolderPreviewTarget extends _DrivePreviewTarget {
  const _FolderPreviewTarget(this.folder);

  final LzFolder folder;

  @override
  String get id => folder.id;
}

/// 文件夹没有时间 / 大小字段，按网盘页的既有约定处理：
/// 时间升序沿用服务端顺序，降序反转；名称按拼音比较；大小 / 下载数保持原序。
List<LzFolder> _sortLzFoldersForDisplay(
  List<LzFolder> folders, {
  required String sortMode,
  required bool ascending,
}) {
  var list = List<LzFolder>.of(folders);
  if (sortMode == 'name') {
    list.sort(
      (a, b) => lanzouNameSortKey(a.name).compareTo(lanzouNameSortKey(b.name)),
    );
    if (!ascending) list = list.reversed.toList();
  } else if (sortMode != 'size' && sortMode != 'downloads' && !ascending) {
    list = list.reversed.toList();
  }
  return list;
}

/// 网盘页文件条目 ⋯ 菜单里的动作。
enum _FileMenuAction {
  download,
  properties,
  copyLink,
  password,
  move,
  rename,
  editDescription,
  delete,
}

/// 网盘页文件夹条目 ⋯ 菜单里的动作。
enum _FolderMenuAction {
  open,
  properties,
  toggleQuickAccess,
  copyLink,
  changeColor,
  password,
  rename,
  editDescription,
  delete,
}

/// 网盘顶栏菜单里的动作。
enum _DriveMenuAction {
  multiSelect,
  refresh,
  loadAllRemaining,
  cleanSameNamedFiles,
  toggleQuickAccess,
  folderProperties,
}

/// 网盘“添加”FAB 菜单里的动作。
enum _AddMenuAction { newFolder, uploadFile, uploadFromApp }

/// 网盘多选操作栏“更多”菜单里的动作。
enum _BatchMoreAction { password, move, rename, editDescription }

/// 文件条目和文件属性页共用的动作菜单。
///
/// 属性页已经提供下载 / 复制链接等快捷按钮，并负责承载“属性”内容本身，
/// 所以从属性页打开时只保留其余操作，避免重复动作和嵌套打开属性页。
Future<_FileMenuAction?> _showFileActionMenu(
  BuildContext context, {
  required Rect anchor,
  Offset? pointerPosition,
  bool propertyContext = false,
}) {
  final l10n = context.l10n;
  final readonlyItems = <M3eMenuItem<_FileMenuAction>>[
    M3eMenuItem(
      value: _FileMenuAction.download,
      label: l10n.download,
      icon: Icons.download_outlined,
    ),
    M3eMenuItem(
      value: _FileMenuAction.properties,
      label: l10n.properties,
      icon: Icons.info_outline,
    ),
    M3eMenuItem(
      value: _FileMenuAction.copyLink,
      label: l10n.copyLink,
      icon: Icons.copy,
    ),
  ];
  final modifyingItems = <M3eMenuItem<_FileMenuAction>>[
    M3eMenuItem(
      value: _FileMenuAction.password,
      label: l10n.accessPassword,
      icon: Icons.lock_outline,
    ),
    M3eMenuItem(
      value: _FileMenuAction.move,
      label: l10n.move,
      icon: Icons.drive_file_move_outline,
    ),
    M3eMenuItem(
      value: _FileMenuAction.rename,
      label: l10n.rename,
      icon: Icons.input_field,
    ),
    M3eMenuItem(
      value: _FileMenuAction.editDescription,
      label: l10n.editDesc,
      icon: Icons.description_outlined,
    ),
    M3eMenuItem(
      value: _FileMenuAction.delete,
      label: l10n.delete,
      icon: Icons.delete_outline,
    ),
  ];
  return showAdaptiveM3eMenu<_FileMenuAction>(
    context: context,
    anchor: anchor,
    pointerPosition: pointerPosition,
    allowSheet: !propertyContext,
    // ⋯ 贴着右边缘：菜单右缘对齐，免得被屏幕右上角夹歪
    alignEnd: true,
    sections: [
      if (!propertyContext) M3eMenuSection(items: readonlyItems),
      M3eMenuSection(items: modifyingItems),
    ],
  );
}

/// 文件夹条目和文件夹属性页共用的动作菜单。
///
/// 属性页打开时去掉“打开 / 属性 / 复制链接”，其中复制链接已经放在快捷按钮里。
Future<_FolderMenuAction?> _showFolderActionMenu(
  BuildContext context, {
  required Rect anchor,
  Offset? pointerPosition,
  bool propertyContext = false,
  bool pinned = false,
}) {
  final l10n = context.l10n;
  final readonlyItems = <M3eMenuItem<_FolderMenuAction>>[
    M3eMenuItem(
      value: _FolderMenuAction.open,
      label: l10n.open,
      icon: Icons.open_in_new,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.properties,
      label: l10n.properties,
      icon: Icons.info_outline,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.toggleQuickAccess,
      label: pinned ? l10n.removeFromQuickAccess : l10n.addToQuickAccess,
      icon: pinned ? Icons.keep_off : Icons.keep,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.copyLink,
      label: l10n.copyLink,
      icon: Icons.copy,
    ),
  ];
  final modifyingItems = <M3eMenuItem<_FolderMenuAction>>[
    M3eMenuItem(
      value: _FolderMenuAction.changeColor,
      label: l10n.changeFolderColor,
      icon: Icons.palette_outlined,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.password,
      label: l10n.accessPassword,
      icon: Icons.lock_outline,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.rename,
      label: l10n.rename,
      icon: Icons.input_field,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.editDescription,
      label: l10n.editDesc,
      icon: Icons.description_outlined,
    ),
    M3eMenuItem(
      value: _FolderMenuAction.delete,
      label: l10n.delete,
      icon: Icons.delete_outline,
    ),
  ];
  return showAdaptiveM3eMenu<_FolderMenuAction>(
    context: context,
    anchor: anchor,
    pointerPosition: pointerPosition,
    allowSheet: !propertyContext,
    alignEnd: true,
    sections: [
      if (!propertyContext) M3eMenuSection(items: readonlyItems),
      M3eMenuSection(items: modifyingItems),
    ],
  );
}

class DrivePage extends ConsumerStatefulWidget {
  const DrivePage({
    super.key,
    this.initialFolderId = '-1',
    this.initialName,
    this.tabIndex,
  });

  final String initialFolderId;
  final String? initialName;

  /// 外壳中的 page 视图下标；作为独立路由打开时为 null（不响应切换通知）。
  final int? tabIndex;

  @override
  ConsumerState<DrivePage> createState() => _DrivePageState();
}

class _DrivePageState extends ConsumerState<DrivePage>
    with
        TickerProviderStateMixin,
        AutomaticKeepAliveClientMixin,
        WidgetsBindingObserver {
  static const _anim = Duration(milliseconds: 200);

  @override
  bool get wantKeepAlive => true;

  late final AnimationController _selAnim = AnimationController(
    vsync: this,
    duration: _anim,
  );

  /// 目录切换：当前内容先淡出（[_exitAnim]），新内容再按 index 错峰淡入。
  /// 整张列表共享同一个 [_enterAnim]，滑动时新构建的条目只会读到当前进度，
  /// 所以“逐个显现”只在目录加载完成后播放一次，滑动不会重播。
  late final AnimationController _enterAnim = AnimationController(
    vsync: this,
    duration: _driveEnterDuration,
    value: 1,
  );

  late final AnimationController _exitAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
  );

  late final Animation<double> _contentFade = Tween<double>(
    begin: 1,
    end: 0,
  ).animate(CurvedAnimation(parent: _exitAnim, curve: Curves.easeIn));

  /// 局部刷新的行内动画状态：正在淡出 / 刚出现 / 刚被修改的条目 id。
  final Set<String> _removingFiles = {};
  final Set<String> _removingFolders = {};
  final Set<String> _appearingFiles = {};
  final Set<String> _appearingFolders = {};
  final Set<String> _pulsingFiles = {};
  final Set<String> _pulsingFolders = {};
  bool _directorySwitching = false;
  int _enterItemCount = 1;

  final ScrollController _scroll = ScrollController();
  final ScrollController _previewScroll = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  /// 预览窗格展开进度。使用无界弹簧控制器保留速度，连续开关时可从当前
  /// 位置和速度反向；布局只读取钳制到 0..1 后的可见进度。
  late final AnimationController _previewPaneAnim =
      AnimationController.unbounded(vsync: this);
  late final AnimationController _previewPaneLayoutAnim = AnimationController(
    vsync: this,
    value: 0,
  );
  bool _previewPaneMotionOpen = false;
  bool _previewPaneSyncScheduled = false;
  bool _previewPaneClearOnClose = false;
  int _previewPaneMotionToken = 0;
  int _previewPaneSession = 0;

  double get _previewPaneReveal =>
      _previewPaneAnim.value.clamp(0.0, 1.0).toDouble();

  double get _previewPaneLayoutProgress =>
      _previewPaneLayoutAnim.value.clamp(0.0, 1.0).toDouble();

  /// 预览窗格中的单条选择；与多选集合分开，关闭窗格或切换目录时清空。
  _DrivePreviewTarget? _previewTarget;

  /// 列表中的单条预览高亮。由左窗格是否处于双卡片布局派生，只在显隐
  /// 真正翻转时 setState；窗口瞬间最大化 / 还原也能在下一次构建同步。
  bool _previewPaneTargetHighlighted = false;

  /// 当前页面宽度能否同时容纳预览窗格和最小列表；由 build 中的
  /// LayoutBuilder 写入，点按回调据此决定走右窗格还是原属性弹窗。
  bool _previewPaneFits = false;

  bool get _previewPaneVisible =>
      _previewPaneFits && _cacheSettings.drivePreviewPane;

  late String _folderId = widget.initialFolderId;
  List<PathNode> _path = [];
  List<LzFolder> _folders = [];
  Map<String, FolderColorPreset> _folderColors = const {};
  Set<String> _pinnedFolderIds = const {};
  List<LzFile> _files = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;

  /// 目录快照的代数：刷新、切目录或换账号后，旧请求不得再写入当前列表。
  int _listingGeneration = 0;
  CancelToken? _listingCancelToken;
  bool _cacheRefreshRunning = false;
  bool _cacheRefreshPending = false;

  /// 目录导航代数：返回键可以立即取代正在进行的进入目录动作。
  int _directoryNavGeneration = 0;
  String? _pendingDirectoryId;

  /// 首页跨 Tab 直达目录时，在目标目录路径返回前保留原位置。
  String? _directoryOriginId;
  List<PathNode>? _directoryOriginPath;

  /// 上一次拉取下一页失败（且还有下一页）：底部给出「重试」入口。
  bool _loadFailed = false;

  /// 自动补页失败后的剩余重试次数：网络抖一下也能自己恢复。
  int _autoRetriesLeft = _maxAutoRetries;
  static const int _maxAutoRetries = 3;

  /// 已经排了下一帧的补页检查；同一帧里重复调用只排一次。
  bool _fillCheckScheduled = false;
  String? _error;
  bool _searching = false;
  String _filter = '';
  String _sortMode = 'default';
  bool _sortAscending = false;
  final Map<String, double> _folderOffsets = {};
  bool _suppressTopBarScrollWhileRestoring = false;
  bool _selecting = false;
  final Set<String> _selectedFiles = {};
  final Set<String> _selectedFolders = {};

  /// 键盘是否弹出（悬浮底栏的 FAB 留白跟随它，见 didChangeMetrics）。
  final ValueNotifier<bool> _keyboardUp = ValueNotifier(false);
  late final AccountState _accounts;
  late final NavigationState _navigation;
  late final DriveState _drive;
  late final AppDb _db;
  late final CachePageSettingsState _cacheSettings;
  late final ListHomeSettingsState _listHome;
  late final NavigationAppearanceSettingsState _appearance;
  late final SearchSettingsState _searchSettings;

  /// 传输管理器：注册与注销监听成对，dispose 时不能再读 context
  /// （元素正在卸载，InheritedWidget 查询会抛 "Null check operator used
  /// on a null value"），所以 initState 里存下来。
  late TransferManager _transfers;

  /// 拖拽判定用的探针：当前是否"可见地"处于网盘页（底栏 tab 或独立路由）。
  late final bool Function() _dropProbe = _visibleAsDropTarget;

  bool _visibleAsDropTarget() {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    // 底栏形态：只有当前激活的 tab 才算；独立页面：在最上层就算
    if (route == null || route.isFirst) {
      return widget.tabIndex != null &&
          _dependenciesReady &&
          _navigation.activeTab.value == widget.tabIndex;
    }
    return true;
  }

  /// didChangeDependencies 之前还不能启用目录可见性探针，用这个标记兜底。
  bool _dependenciesReady = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // initState 里不能做 InheritedWidget 查询（View.of 会触发 debug 断言），
    // 这里直接读窗口指标；didChangeMetrics 之后照旧用 View.of。
    _keyboardUp.value =
        WidgetsBinding
            .instance
            .platformDispatcher
            .views
            .first
            .viewInsets
            .bottom >
        0;
    _accounts = ref.read(accountStateProvider);
    _navigation = ref.read(navigationStateProvider);
    _drive = ref.read(driveStateProvider);
    _db = ref.read(appDbProvider);
    _db.folderColorRevision.addListener(_onFolderColorsChanged);
    _db.revision.addListener(_onPinnedFoldersChanged);
    unawaited(_loadFolderColors());
    unawaited(_loadPinnedFolders());
    _cacheSettings = ref.read(cachePageSettingsStateProvider);
    _listHome = ref.read(listHomeSettingsStateProvider);
    _appearance = ref.read(navigationAppearanceSettingsStateProvider);
    _searchSettings = ref.read(searchSettingsStateProvider)
      ..options.addListener(_onSearchOptionsChanged);
    _sortMode = _listHome.sortMode;
    _sortAscending = _listHome.sortAscending;
    _transfers = ref.read(transferManagerProvider);
    if (widget.initialName != null) {
      _path = [PathNode(id: widget.initialFolderId, name: widget.initialName!)];
    }
    _scroll.addListener(_onScroll);
    _previewPaneLayoutAnim.addListener(_onPreviewPaneLayoutChanged);
    _drive.folderRequest.addListener(_onDriveFolderRequest);
    _drive.cache.addChangeListener(_onDriveCacheChanged);
    if (_drive.folderRequest.value != null) {
      // 首页请求的目录：直接加载目标目录，不再先加载根目录
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _onDriveFolderRequest(),
      );
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _db.folderColorRevision.removeListener(_onFolderColorsChanged);
    _db.revision.removeListener(_onPinnedFoldersChanged);
    _drive.removeDriveProbe(_dropProbe);
    _keyboardUp.dispose();
    _drive.folderRequest.removeListener(_onDriveFolderRequest);
    _drive.cache.removeChangeListener(_onDriveCacheChanged);
    _searchSettings.options.removeListener(_onSearchOptionsChanged);
    _listingCancelToken?.cancel();
    if (_isShellPage) {
      _navigation.onDriveBack = null;
      // 外壳里的网盘页卸载后不再拦截返回，交回系统（预测性返回桌面）。
      _navigation.driveCanHandleBack.value = false;
    }
    if (_selecting) {
      _navigation.setSelectionMode(false);
      _navigation.onRequestExitSelection = null;
    }
    _selAnim.dispose();
    _enterAnim.dispose();
    _exitAnim.dispose();
    _previewPaneLayoutAnim.removeListener(_onPreviewPaneLayoutChanged);
    _previewPaneAnim.dispose();
    _previewPaneLayoutAnim.dispose();
    _scroll.dispose();
    _previewScroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    // 底栏外壳的 Scaffold 会消耗键盘 inset（页面内 MediaQuery.viewInsets 归零），
    // 所以直接读窗口的原始 inset 判断键盘是否弹出；只在状态变化时通知 FAB 重建。
    _keyboardUp.value = View.of(context).viewInsets.bottom > 0;
  }

  /// 系统「移除动画 / 减弱动态效果」：initState 里查不了 MediaQuery
  /// （同步命中目录缓存时会走到那儿），在 didChangeDependencies 缓存一份。
  bool _systemReduceMotion = false;

  bool get _animationsEnabled =>
      _appearance.transitionAnimations && !_systemReduceMotion;

  void _selectPreviewTarget(_DrivePreviewTarget target) {
    if (!_previewPaneVisible || _selecting) return;
    setState(() => _previewTarget = target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _previewScroll.hasClients) {
        _previewScroll.jumpTo(0);
      }
    });
  }

  /// 列表或过滤条件变化后重新核对目标：仍在当前可见结果中才保留。
  /// 刚进入的当前文件夹不在自己的列表里，因此单独按 `_folderId` 视为有效。
  _DrivePreviewTarget? _validatedPreviewTarget() {
    final target = _previewTarget;
    if (target == null) return null;
    switch (target) {
      case _FilePreviewTarget():
        for (final file in _visibleFiles) {
          if (file.id == target.id) return _FilePreviewTarget(file);
        }
        return null;
      case _FolderPreviewTarget():
        if (target.id == _folderId && _folderId != '-1') {
          final name = _path.isEmpty ? target.folder.name : _path.last.name;
          return _FolderPreviewTarget(
            LzFolder(
              id: target.folder.id,
              name: name,
              desc: target.folder.desc,
              hasPwd: target.folder.hasPwd,
            ),
          );
        }
        for (final folder in _visibleFolders) {
          if (folder.id == target.id) return _FolderPreviewTarget(folder);
        }
        return null;
    }
  }

  void _clearPreviewTarget({String? fileId, String? folderId}) {
    final target = _previewTarget;
    if (target == null) return;
    final matches = switch (target) {
      _FilePreviewTarget() => fileId == null || target.id == fileId,
      _FolderPreviewTarget() => folderId == null || target.id == folderId,
    };
    if (matches) setState(() => _previewTarget = null);
  }

  bool get _shouldHighlightPreviewTarget =>
      !_selecting && _previewTarget != null && _previewPaneLayoutProgress > 0;

  void _syncPreviewPaneTargetHighlight({required bool notifyWidgets}) {
    final next = _shouldHighlightPreviewTarget;
    if (next == _previewPaneTargetHighlighted) return;
    _previewPaneTargetHighlighted = next;
    if (notifyWidgets && mounted) setState(() {});
  }

  void _onPreviewPaneLayoutChanged() {
    _syncPreviewPaneTargetHighlight(notifyWidgets: true);
  }

  /// 页面首次布局、宽度跨过断点或设置被外部恢复时，窗格直接到位；
  /// 只有用户点开关才播放进入/退出弹簧。仅宽度不足造成的隐藏不清目标。
  void _schedulePreviewPaneMotionSync() {
    final desired = _previewPaneFits && _cacheSettings.drivePreviewPane;
    if (desired == _previewPaneMotionOpen || _previewPaneSyncScheduled) {
      return;
    }
    _previewPaneSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _previewPaneSyncScheduled = false;
      if (!mounted) return;
      final nowDesired = _previewPaneFits && _cacheSettings.drivePreviewPane;
      if (nowDesired == _previewPaneMotionOpen) return;
      _previewPaneClearOnClose =
          !nowDesired && !_cacheSettings.drivePreviewPane;
      _setPreviewPaneMotion(open: nowDesired, animate: false);
    });
  }

  void _setPreviewPaneMotion({required bool open, required bool animate}) {
    _previewPaneMotionOpen = open;
    final token = ++_previewPaneMotionToken;
    if (!animate || !_animationsEnabled) {
      _previewPaneAnim
        ..stop()
        ..value = open ? 1 : 0;
      _previewPaneLayoutAnim
        ..stop()
        ..value = open ? 1 : 0;
      _finishPreviewPaneMotion(open: open, token: token);
      return;
    }
    final motion = open
        ? M3EMotion.expressiveSpatialDefault
        : M3EMotion.expressiveSpatialFast;
    _previewPaneAnim
        .animateWith(
          SpringSimulation(
            SpringDescription.withDampingRatio(
              mass: 1,
              stiffness: motion.stiffness,
              ratio: motion.damping,
            ),
            _previewPaneAnim.value,
            open ? 1 : 0,
            _previewPaneAnim.velocity,
          ),
        )
        .whenComplete(() {
          _finishPreviewPaneMotion(open: open, token: token);
        });
    // 左卡片、间隙和 FAB 不跟随弹簧：分别用匹配两档空间运动节奏的
    // 固定时长缓动，避免列表宽度在退场时回弹。
    _previewPaneLayoutAnim
      ..stop()
      ..duration = open
          ? _previewPaneOpenLayoutDuration
          : _previewPaneCloseLayoutDuration;
    unawaited(
      _previewPaneLayoutAnim.animateTo(
        open ? 1 : 0,
        curve: open ? Curves.easeOutSine : Curves.easeOutCubic,
      ),
    );
  }

  void _finishPreviewPaneMotion({required bool open, required int token}) {
    if (!mounted || token != _previewPaneMotionToken) return;
    _previewPaneAnim.stop();
    _previewPaneAnim.value = open ? 1 : 0;
    _previewPaneLayoutAnim.stop();
    _previewPaneLayoutAnim.value = open ? 1 : 0;
    if (!open && _previewPaneClearOnClose) {
      _previewPaneClearOnClose = false;
      // 换一颗 switcher：退场结束时窗格已处于 TickerMode 暂停区，
      // 让旧详情立即随 State 释放，不在下次打开时恢复成待播放的转场。
      setState(() {
        _previewPaneSession += 1;
        _previewTarget = null;
      });
    }
  }

  Future<void> _togglePreviewPane() async {
    if (_cacheSettings.drivePreviewPane) {
      // 手动关闭代表结束当前预览；目标等退场完成后再清，避免滑出途中
      // 闪回占位提示。因窗口变窄而自动隐藏不会走这里。
      _previewPaneClearOnClose = _previewTarget != null;
      final saved = _cacheSettings.setDrivePreviewPane(false);
      _setPreviewPaneMotion(open: false, animate: true);
      await saved;
    } else {
      _previewPaneClearOnClose = false;
      final saved = _cacheSettings.setDrivePreviewPane(true);
      _setPreviewPaneMotion(open: true, animate: true);
      await saved;
    }
  }

  void _setFilter(String value) {
    setState(() {
      _filter = value.trim();
      _previewTarget = _validatedPreviewTarget();
    });
  }

  /// 首页选择“网盘页打开”时：跳转到请求的目录。
  void _onDriveFolderRequest() {
    final folderId = _drive.folderRequest.value;
    if (folderId == null) return;
    _drive.folderRequest.value = null;
    if (!mounted) return;
    _openFolderById(folderId);
  }

  /// 直接定位到指定目录（路径由接口返回，从根目录算起）。
  Future<void> _openFolderById(String folderId) async {
    if (_directorySwitching || folderId == _folderId) return;
    final navGeneration = ++_directoryNavGeneration;
    _directoryOriginId = _folderId;
    _directoryOriginPath = List<PathNode>.of(_path);
    _directorySwitching = true;
    _pendingDirectoryId = folderId;
    if (_previewTarget != null) setState(() => _previewTarget = null);
    _publishCanHandleBack();
    _cancelListingRequest();
    try {
      _revealTopBarForDirectoryChange();
      _rememberFolderOffset();
      await _animateDirectorySwitch(folderId);
      if (!mounted || navGeneration != _directoryNavGeneration) return;
      setState(() {
        _folderId = folderId;
        _filter = '';
        _searchController.clear();
        _path = const [];
        _pendingDirectoryId = null;
      });
      // 再次进入已缓存目录时也要播放入场动画（缓存分支不会自己播放）。
      await _load(animateEnter: true);
      if (!mounted || navGeneration != _directoryNavGeneration) return;
      _clearDirectoryOrigin();
      _restoreFolderOffset(folderId);
    } finally {
      if (navGeneration == _directoryNavGeneration) {
        _endDirectorySwitch();
      }
    }
  }

  LanzouClient? _activeClient() {
    final accounts = _accounts.store;
    final uid = accounts.activeUid;
    if (uid == null) return null;
    return ref
        .read(lanzouClientRegistryProvider)
        .clientFor(uid, cookie: accounts.byUid(uid)?.cookie);
  }

  /// 其它页面、MCP 或后台上传改动目录后，刷新当前仍受影响的页面。
  void _onDriveCacheChanged(DriveCacheInvalidation change) {
    if (!mounted || identical(change.origin, this)) return;
    final activeUid = _loadedUid ?? _accounts.store.activeUid;
    if (activeUid == null || change.accountUid != activeUid) return;
    final itemId = change.itemId;
    final subtreeChanged =
        itemId != null &&
        (change.kind == DriveMutationKind.renameFolder ||
            change.kind == DriveMutationKind.deleteFolder) &&
        (_folderId == itemId || _path.any((node) => node.id == itemId));
    if (!change.folderIds.contains(_folderId) && !subtreeChanged) return;
    _cacheRefreshPending = true;
    unawaited(_drainCacheRefresh());
  }

  Future<void> _drainCacheRefresh() async {
    if (_cacheRefreshRunning) return;
    _cacheRefreshRunning = true;
    try {
      while (mounted && _cacheRefreshPending) {
        _cacheRefreshPending = false;
        final ok = await _refreshInPlace(refreshFolders: true);
        if (!mounted) return;
        if (!ok && !_cacheRefreshPending) {
          await _reloadAfterChange();
        }
      }
    } finally {
      _cacheRefreshRunning = false;
    }
  }

  void _cancelListingRequest() {
    _listingCancelToken?.cancel('目录已切换');
    _listingCancelToken = null;
  }

  void _throwIfCancelled(CancelToken cancelToken) {
    if (cancelToken.isCancelled) throw cancelToken.cancelError!;
  }

  void _clearDirectoryOrigin() {
    _directoryOriginId = null;
    _directoryOriginPath = null;
  }

  bool _restoreDirectoryOrigin() {
    final originId = _directoryOriginId;
    final originPath = _directoryOriginPath;
    if (originId == null || originPath == null) return false;
    ++_directoryNavGeneration;
    ++_listingGeneration;
    _pendingDirectoryId = null;
    _directorySwitching = false;
    _cancelListingRequest();
    setState(() {
      _folderId = originId;
      _path = List<PathNode>.of(originPath);
      _previewTarget = null;
      _filter = '';
      _searchController.clear();
      _loading = false;
      _loadingMore = false;
      _error = null;
    });
    _playEnterAnimation(animate: true);
    _clearDirectoryOrigin();
    _restoreFolderOffset(originId);
    return true;
  }

  void _cancelPendingDirectoryNavigation() {
    ++_directoryNavGeneration;
    _pendingDirectoryId = null;
    _directorySwitching = false;
    _cancelListingRequest();
    setState(() {
      _loading = false;
      _loadingMore = false;
      _error = null;
    });
    unawaited(_load(force: true, animateEnter: true));
  }

  /// 局部刷新：保持当前列表可见，拉取完成后按差异播放新增/移除动画。
  /// [refreshFolders] 为 true 时同时重新拉取文件夹列表（新建/移动之后需要）。
  Future<bool> _refreshInPlace({bool refreshFolders = false}) async {
    final client = _activeClient();
    if (client == null) return false;
    if (_loadingMore) setState(() => _loadingMore = false);
    _cancelListingRequest();
    final cancelToken = CancelToken();
    _listingCancelToken = cancelToken;
    final generation = ++_listingGeneration;
    final folderId = _folderId;
    final cacheToken = _drive.cache.tokenFor(folderId);
    try {
      // 已经加载过几页就刷新几页，避免局部刷新把后面的条目吞掉
      final listing = await _fetchListing(
        client,
        maxPages: math.max(_page, 1),
        withFolders: refreshFolders,
        cancelToken: cancelToken,
      );
      if (!mounted ||
          generation != _listingGeneration ||
          _folderId != folderId ||
          !_drive.cache.isFresh(cacheToken)) {
        return false;
      }
      _applyListing(
        folders: refreshFolders ? listing.folders : _folders,
        files: listing.files,
        path: refreshFolders ? listing.path : null,
        page: listing.page,
        hasMore: listing.hasMore,
        cacheToken: cacheToken,
      );
      return true;
    } catch (_) {
      if (cancelToken.isCancelled) return false;
      // 局部刷新失败不打扰用户，下拉或菜单刷新可兜底
      return false;
    } finally {
      if (identical(_listingCancelToken, cancelToken)) {
        _listingCancelToken = null;
      }
    }
  }

  /// 拉取当前目录快照；[maxPages] 控制最多加载多少页（默认按“全部加载”设置）。
  Future<_Listing> _fetchListing(
    LanzouClient client, {
    int? maxPages,
    bool withFolders = true,
    bool showProgress = false,
    required CancelToken cancelToken,
  }) async {
    final foldersResult = withFolders
        ? await client.listFolders(_folderId, cancelToken: cancelToken)
        : null;
    final limit = maxPages ?? (_cacheSettings.loadAllPages ? 60 : 1);
    _throwIfCancelled(cancelToken);
    final first = await client.listFilesPage(
      _folderId,
      1,
      cancelToken: cancelToken,
    );
    var files = first.files;
    var hasMore = first.hasMore;
    var page = 1;
    var canceled = false;
    if (mounted && showProgress && hasMore && limit > 1) {
      final loadedPages = ValueNotifier<int>(page);
      var progressOpen = true;
      final navigator = Navigator.of(context);
      final progressDone = showPageLoadProgressDialog(
        context,
        loadedPages: loadedPages,
        onCancel: () {
          canceled = true;
          cancelToken.cancel('canceled');
        },
      );
      unawaited(
        progressDone.then(
          (_) => progressOpen = false,
          onError: (Object _, StackTrace _) => progressOpen = false,
        ),
      );
      try {
        while (mounted && !canceled && hasMore && page < limit) {
          final nextPage = page + 1;
          final next = await client.listFilesPage(
            _folderId,
            nextPage,
            cancelToken: cancelToken,
          );
          if (!mounted || canceled) break;
          files = [...files, ...next.files];
          hasMore = next.hasMore;
          page = nextPage;
          loadedPages.value = page;
        }
      } catch (_) {
        if (!canceled) rethrow;
      } finally {
        if (progressOpen && mounted && navigator.canPop()) {
          navigator.pop();
        }
        await progressDone;
      }
      loadedPages.dispose();
    }
    return _Listing(
      folders: foldersResult?.folders ?? const [],
      files: files,
      path: foldersResult?.path ?? const [],
      page: page,
      hasMore: hasMore,
      canceled: canceled,
    );
  }

  /// 把最新快照合并进列表：新增条目渐入、消失条目留在原位淡出，
  /// 动画结束后再对齐到全量快照。
  void _applyListing({
    required List<LzFolder> folders,
    required List<LzFile> files,
    int? page,
    bool? hasMore,
    List<PathNode>? path,
    required DriveCacheToken cacheToken,
  }) {
    final animate = _animationsEnabled;
    final generation = _listingGeneration;
    final folderId = _folderId;
    // 以逻辑上仍存在的条目为比较基准；新一轮刷新会接管旧动画的收尾。
    final oldFolders = [
      for (final folder in _folders)
        if (!_removingFolders.contains(folder.id)) folder,
    ];
    final oldFiles = [
      for (final file in _files)
        if (!_removingFiles.contains(file.id)) file,
    ];
    final oldFolderIds = {for (final f in oldFolders) f.id};
    final oldFileIds = {for (final f in oldFiles) f.id};
    final folderIds = {for (final f in folders) f.id};
    final fileIds = {for (final f in files) f.id};
    final addedFolders = folderIds.difference(oldFolderIds);
    final addedFiles = fileIds.difference(oldFileIds);
    final goneFolders = animate
        ? oldFolderIds.difference(folderIds)
        : const <String>{};
    final goneFiles = animate
        ? oldFileIds.difference(fileIds)
        : const <String>{};

    setState(() {
      _removingFolders.clear();
      _removingFiles.clear();
      _appearingFolders.clear();
      _appearingFiles.clear();
      _removingFolders.addAll(goneFolders);
      _removingFiles.addAll(goneFiles);
      _appearingFolders.addAll(addedFolders);
      _appearingFiles.addAll(addedFiles);
      _folders = goneFolders.isEmpty
          ? folders
          : _mergeVanishing(oldFolders, folders, goneFolders, (f) => f.id);
      _files = goneFiles.isEmpty
          ? files
          : _mergeVanishing(oldFiles, files, goneFiles, (f) => f.id);
      _page = page ?? _page;
      _hasMore = hasMore ?? _hasMore;
      if (path != null) _path = path;
      final target = _previewTarget;
      if ((target is _FilePreviewTarget && goneFiles.contains(target.id)) ||
          (target is _FolderPreviewTarget && goneFolders.contains(target.id))) {
        _previewTarget = null;
      }
      _previewTarget = _validatedPreviewTarget();
    });

    if (addedFolders.isNotEmpty || addedFiles.isNotEmpty) {
      Future<void>.delayed(const Duration(milliseconds: 420), () {
        if (!mounted ||
            generation != _listingGeneration ||
            _folderId != folderId) {
          return;
        }
        setState(() {
          _appearingFolders.removeAll(addedFolders);
          _appearingFiles.removeAll(addedFiles);
        });
      });
    }
    if (goneFolders.isNotEmpty || goneFiles.isNotEmpty) {
      Future<void>.delayed(const Duration(milliseconds: 240), () {
        if (!mounted ||
            generation != _listingGeneration ||
            _folderId != folderId) {
          return;
        }
        setState(() {
          _removingFolders.removeAll(goneFolders);
          _removingFiles.removeAll(goneFiles);
          _folders = folders;
          _files = files;
          _previewTarget = _validatedPreviewTarget();
        });
        _updateCacheSnapshot(cacheToken);
      });
    } else {
      _updateCacheSnapshot(cacheToken);
    }
  }

  /// 保留正在淡出的旧条目，并按原索引插回结果，避免它们瞬间消失。
  List<T> _mergeVanishing<T>(
    List<T> oldList,
    List<T> newList,
    Set<String> goneIds,
    String Function(T item) idOf,
  ) {
    final result = [...newList];
    for (var i = 0; i < oldList.length; i++) {
      final item = oldList[i];
      if (!goneIds.contains(idOf(item))) continue;
      result.insert(math.min(i, result.length), item);
    }
    return result;
  }

  /// 先播放移除动画再从列表里移除；无动画时直接移除。
  Future<void> _removeItemsWithAnimation({
    Set<String> fileIds = const {},
    Set<String> folderIds = const {},
  }) async {
    if (fileIds.isEmpty && folderIds.isEmpty) return;
    final folderId = _folderId;
    if (_animationsEnabled) {
      setState(() {
        _removingFiles.addAll(fileIds);
        _removingFolders.addAll(folderIds);
      });
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!mounted || _folderId != folderId) return;
    }
    setState(() {
      _removingFiles.removeAll(fileIds);
      _removingFolders.removeAll(folderIds);
      _files = [
        for (final file in _files)
          if (!fileIds.contains(file.id)) file,
      ];
      _folders = [
        for (final folder in _folders)
          if (!folderIds.contains(folder.id)) folder,
      ];
      _previewTarget = _validatedPreviewTarget();
    });
  }

  /// 条目内容被修改后播放一次高亮闪烁。
  void _pulseItems({
    Set<String> fileIds = const {},
    Set<String> folderIds = const {},
  }) {
    if (!_animationsEnabled || (fileIds.isEmpty && folderIds.isEmpty)) return;
    setState(() {
      _pulsingFiles.addAll(fileIds);
      _pulsingFolders.addAll(folderIds);
    });
    Future<void>.delayed(const Duration(milliseconds: 720), () {
      if (!mounted) return;
      setState(() {
        _pulsingFiles.removeAll(fileIds);
        _pulsingFolders.removeAll(folderIds);
      });
    });
  }

  /// 目录切换动画：先淡出当前内容，再把已收起的悬浮顶栏顺势滑下来
  /// （滑动的过程发生在内容淡出之后，视觉上只有顶栏在动），
  /// 然后调用方才真正切换数据。等新内容就绪后再播放错峰出现动画。
  Future<void> _animateDirectorySwitch(String targetFolderId) async {
    if (!_animationsEnabled || _loading) return;
    await _exitAnim.forward(from: 0);
    if (!mounted || !_scroll.hasClients) return;
    final target = _folderOffsets[targetFolderId] ?? 0;
    final from = _scroll.position.pixels;
    if (target >= from) return;
    await _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  /// 内容就绪：只有联网取得的新快照才播放一次错峰出现动画。
  void _playEnterAnimation({required bool animate}) {
    // 在本次动画开始时固定整张列表的条目总数（文件夹 + 文件按同一套顺序
    // 连续错峰）。自动补页可能紧接着追加条目；
    // 继续用新总数重算步长会让正在播放的条目突然跳变。
    _enterItemCount = math.max(
      1,
      _visibleFolders.length + _visibleFiles.length,
    );
    if (!animate || !_animationsEnabled) {
      _enterAnim.value = 1;
      return;
    }
    _enterAnim.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _systemReduceMotion = reduceMotionOf(context);
    _dependenciesReady = true;
    _drive.addDriveProbe(_dropProbe); // 拖拽判定：当前网盘页是否可见
    if (_isShellPage) {
      _navigation.onDriveBack = _handleDriveBack;
    }
    // 首次挂载后同步一次返回能力（例如 initState 里同步命中的目录缓存）。
    // didChangeDependencies 发生在 build 期间，直接改 notifier 会让 RootShell
    // 在 build 中重建，所以放到当前帧结束之后。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishCanHandleBack();
    });
    // 换账号兜底：页面状态如果被保留下来，也要丢掉上一个账号的目录内容
    final uid = _accounts.store.activeUid;
    if (_loadedUid == null) {
      _loadedUid = uid;
    } else if (_loadedUid != uid) {
      _loadedUid = uid;
      WidgetsBinding.instance.addPostFrameCallback((_) => _resetForAccount());
    }
  }

  /// 路径 / 搜索 / 多选都通过 [setState] 改动，统一在改动后同步返回能力，
  /// 避免漏掉某个状态点导致返回手势被错误地交给系统（那一按就会退出应用）。
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _publishCanHandleBack();
  }

  /// 当前已加载数据的账号，用于换账号时重置页面。
  String? _loadedUid;

  /// 换账号：清掉目录内容并回到根目录重新加载（缓存已按账号清空）。
  void _resetForAccount() {
    if (!mounted) return;
    _folderOffsets.clear();
    _searchController.clear();
    setState(() {
      _folderId = '-1';
      _path = const [];
      _previewTarget = null;
      _folders = [];
      _files = [];
      _filter = '';
      _searching = false;
      _page = 1;
      _hasMore = false;
      _loading = true;
      _error = null;
    });
    _load(force: true);
  }

  /// 是否是外壳底栏里的网盘页：只有它参与 RootShell 的返回决策，
  /// 独立路由打开的网盘页（首页 → 目录）由路由自己维护返回栈。
  bool get _isShellPage =>
      widget.initialFolderId == '-1' && widget.initialName == null;

  /// 当前网盘页是否要自己消费返回手势：多选 > 搜索栏 > 上一级目录。
  bool get _canHandleBack =>
      _selecting ||
      _searching ||
      _path.isNotEmpty ||
      _pendingDirectoryId != null;

  /// 上报给 RootShell（见 NavigationState.driveCanHandleBack）：需要消费返回时
  /// 置 true，由 Flutter 拦截手势；false 时交给系统，系统才会播放
  /// 「退回桌面」的预测性返回动画。
  void _publishCanHandleBack() {
    if (!_dependenciesReady || !_isShellPage) return;
    final notifier = _navigation.driveCanHandleBack;
    final value = _canHandleBack;
    if (notifier.value != value) notifier.value = value;
  }

  /// 返回键：多选 > 搜索栏 > 上一级目录 > 交给外壳处理
  Future<bool> _handleDriveBack() async {
    if (_selecting) {
      _exitSelection();
      return true;
    }
    if (_searching) {
      _closeSearch();
      return true;
    }
    if (_pendingDirectoryId != null) {
      if (!_restoreDirectoryOrigin()) {
        _cancelPendingDirectoryNavigation();
      }
      return true;
    }
    if (_path.isEmpty && _directoryOriginId != null) {
      _restoreDirectoryOrigin();
      return true;
    }
    if (_path.isNotEmpty) {
      await _jumpTo(_path.length - 2, supersede: true, animateCached: true);
      return true;
    }
    // 根目录没有上一级可去：先停掉在途请求，再交给外壳决定切页或退出。
    final hadListingRequest = _listingCancelToken != null;
    _cancelListingRequest();
    if (hadListingRequest && mounted) {
      setState(() {
        _loading = false;
        _loadingMore = false;
      });
    }
    return false;
  }

  /// 关闭搜索栏并清空过滤条件。
  void _closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _searching = false;
      _filter = '';
      _searchController.clear();
      _previewTarget = _validatedPreviewTarget();
    });
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pixels = _scroll.position.pixels;
    if (pixels >= _scroll.position.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  CachedFolder _snapshot() => CachedFolder(
    folders: _folders,
    files: _files,
    path: _path,
    page: _page,
    hasMore: _hasMore,
  );

  void _updateCacheSnapshot(DriveCacheToken cacheToken) {
    if (!_cacheSettings.cacheFolders) return;
    _drive.cache.putIfFresh(_folderId, _snapshot(), cacheToken);
  }

  Future<void> _load({bool force = false, bool animateEnter = false}) async {
    unawaited(_loadFolderColors());
    unawaited(_loadPinnedFolders());
    final client = _activeClient();
    if (client == null) return;
    _cancelListingRequest();
    final generation = ++_listingGeneration;
    final folderId = _folderId;
    final cacheToken = _drive.cache.tokenFor(folderId);

    final cached = _cacheSettings.cacheFolders
        ? _drive.cache.get(folderId)
        : null;
    if (!force && cached != null) {
      _exitAnim.value = 0;
      setState(() {
        _folders = cached.folders;
        _files = cached.files;
        _path = _folderId == '-1'
            ? const <PathNode>[]
            : (cached.path.isEmpty ? _path : cached.path);
        _page = cached.page;
        _hasMore = cached.hasMore;
        _loading = false;
        _loadFailed = false;
        _autoRetriesLeft = _maxAutoRetries;
        _error = null;
        _previewTarget = _validatedPreviewTarget();
      });
      _playEnterAnimation(animate: animateEnter);
      if (_cacheSettings.loadAllPages && _hasMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadAllRemaining();
        });
      } else {
        // 缓存里也还留着「还有下一页」时，同样按需补页
        _fillViewportIfNeeded();
      }
      return;
    }

    // 旧内容已经淡出，加载指示器需要恢复可见
    _exitAnim.value = 0;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    final cancelToken = CancelToken();
    _listingCancelToken = cancelToken;
    try {
      final listing = await _fetchListing(
        client,
        showProgress: _cacheSettings.loadAllPages,
        cancelToken: cancelToken,
      );
      if (!mounted ||
          generation != _listingGeneration ||
          _folderId != folderId ||
          !_drive.cache.isFresh(cacheToken)) {
        return;
      }
      _exitAnim.value = 0;
      setState(() {
        _folders = listing.folders;
        _path = _folderId == '-1'
            ? const <PathNode>[]
            : (listing.path.isEmpty ? _path : listing.path);
        _files = listing.files;
        _page = listing.page;
        _hasMore = listing.hasMore;
        _loading = false;
        _loadFailed = false;
        _autoRetriesLeft = _maxAutoRetries;
        _selectedFiles.clear();
        _selectedFolders.clear();
        _removingFiles.clear();
        _removingFolders.clear();
        _appearingFiles.clear();
        _appearingFolders.clear();
        _pulsingFiles.clear();
        _pulsingFolders.clear();
        _previewTarget = _validatedPreviewTarget();
      });
      _playEnterAnimation(animate: animateEnter || !force);
      // 目录内容不足一屏时继续补页，让「已经到底了」立刻可见
      if (!listing.canceled) {
        _fillViewportIfNeeded();
      }
      if (_cacheSettings.cacheFolders) {
        _drive.cache.putIfFresh(folderId, _snapshot(), cacheToken);
      }
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return;
      }
      if (!mounted || generation != _listingGeneration) return;
      setState(() {
        _error = context.l10n.lanzouError(error);
        _loading = false;
      });
    } catch (e) {
      if (cancelToken.isCancelled) return;
      if (!mounted || generation != _listingGeneration) return;
      setState(() {
        _error = context.l10n.lanzouError(e);
        _loading = false;
      });
    } finally {
      if (identical(_listingCancelToken, cancelToken)) {
        _listingCancelToken = null;
        if (mounted && cancelToken.isCancelled && _loadingMore) {
          setState(() => _loadingMore = false);
        }
      }
    }
  }

  /// 加载下一页文件；[auto] 表示这次是「内容不满一屏，自动补页」发起的。
  Future<void> _loadMore({bool auto = false}) async {
    if (_loading || _directorySwitching || _loadingMore || !_hasMore) return;
    if (_filter.isNotEmpty) return;
    final client = _activeClient();
    if (client == null) return;
    final folderId = _folderId;
    final uid = _loadedUid;
    final generation = _listingGeneration;
    final cacheToken = _drive.cache.tokenFor(folderId);
    final cancelToken = CancelToken();
    _listingCancelToken = cancelToken;
    setState(() {
      _loadingMore = true;
      _loadFailed = false;
    });
    try {
      final next = await client.listFilesPage(
        folderId,
        _page + 1,
        cancelToken: cancelToken,
      );
      if (!mounted ||
          cancelToken.isCancelled ||
          generation != _listingGeneration ||
          _folderId != folderId ||
          _loadedUid != uid ||
          !_drive.cache.isFresh(cacheToken)) {
        return;
      }
      setState(() {
        _files = [..._files, ...next.files];
        _page += 1;
        _hasMore = next.hasMore;
        _loadingMore = false;
      });
      _autoRetriesLeft = _maxAutoRetries;
      if (_cacheSettings.cacheFolders) {
        _drive.cache.putIfFresh(folderId, _snapshot(), cacheToken);
      }
      // 内容还不满一屏时继续补页：否则「已经到底了」要等用户滑一下才出现
      _fillViewportIfNeeded();
    } catch (_) {
      if (!mounted ||
          cancelToken.isCancelled ||
          generation != _listingGeneration ||
          _folderId != folderId ||
          _loadedUid != uid) {
        return;
      }
      setState(() {
        _loadingMore = false;
        _loadFailed = true;
      });
      // 自动补页失败：退避重试几次，别让短目录停在「什么都没有」的状态
      if (auto && _autoRetriesLeft > 0) {
        _autoRetriesLeft -= 1;
        await Future.any<void>([
          Future<void>.delayed(const Duration(milliseconds: 700)),
          cancelToken.whenCancel.then<void>((_) {}),
        ]);
        if (!mounted || cancelToken.isCancelled) return;
        // 定时器链路上没有帧在跑，直接查一次（不用等 post-frame）
        _fillViewportIfNeeded(immediate: true);
      }
    } finally {
      if (identical(_listingCancelToken, cancelToken)) {
        _listingCancelToken = null;
      }
    }
  }

  /// 显式加载当前目录剩余全部分页；用户取消时保留已成功提交的页面。
  Future<void> _loadAllRemaining() async {
    if (_loading || _directorySwitching || _loadingMore || !_hasMore) return;
    final client = _activeClient();
    if (client == null) return;

    final folderId = _folderId;
    final uid = _loadedUid;
    final generation = ++_listingGeneration;
    final cancelToken = CancelToken();
    _listingCancelToken = cancelToken;
    final loadedPages = ValueNotifier<int>(_page);
    var cancelRequested = false;
    var progressOpen = true;
    final navigator = Navigator.of(context);
    final progressDone = showPageLoadProgressDialog(
      context,
      loadedPages: loadedPages,
      onCancel: () {
        cancelRequested = true;
        cancelToken.cancel('canceled');
      },
    );
    unawaited(
      progressDone.then(
        (_) => progressOpen = false,
        onError: (Object _, StackTrace _) => progressOpen = false,
      ),
    );

    setState(() {
      _loadingMore = true;
      _loadFailed = false;
    });
    try {
      while (mounted && !cancelRequested && _hasMore) {
        final cacheToken = _drive.cache.tokenFor(folderId);
        final next = await client.listFilesPage(
          folderId,
          _page + 1,
          cancelToken: cancelToken,
        );
        if (!mounted ||
            cancelRequested ||
            generation != _listingGeneration ||
            _folderId != folderId ||
            _loadedUid != uid ||
            !_drive.cache.isFresh(cacheToken)) {
          break;
        }
        setState(() {
          _files = [..._files, ...next.files];
          _page += 1;
          _hasMore = next.hasMore;
        });
        loadedPages.value = _page;
        _autoRetriesLeft = _maxAutoRetries;
        if (_cacheSettings.cacheFolders) {
          _drive.cache.putIfFresh(folderId, _snapshot(), cacheToken);
        }
      }
    } catch (e) {
      if (mounted &&
          !cancelRequested &&
          !cancelToken.isCancelled &&
          generation == _listingGeneration &&
          _folderId == folderId &&
          _loadedUid == uid) {
        setState(() => _loadFailed = true);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      }
    } finally {
      if (identical(_listingCancelToken, cancelToken)) {
        _listingCancelToken = null;
      }
      if (mounted) {
        setState(() => _loadingMore = false);
      }
      if (progressOpen && mounted && navigator.canPop()) {
        navigator.pop();
      }
      await progressDone;
      loadedPages.dispose();
    }
  }

  /// 内容不足一屏时继续加载下一页（最多到填满或加载完为止）。
  ///
  /// 默认排到下一帧再判断（此时布局刚更新）；[immediate] 用于定时器重试这类
  /// 没有帧在跑的场景，直接按当前布局判断。
  void _fillViewportIfNeeded({bool immediate = false}) {
    if (!mounted || !_hasMore || _loading || _loadingMore) return;
    if (_directorySwitching || _filter.isNotEmpty) return;
    if (!immediate) {
      if (_fillCheckScheduled) return;
      _fillCheckScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _fillCheckScheduled = false;
        _fillViewportIfNeeded(immediate: true);
      });
      // post-frame 回调不会自己排帧：界面静止时它会一直悬着
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    if (!_scroll.hasClients) return;
    // 与滚动加载共用同一个预加载阈值
    if (_scroll.position.maxScrollExtent <= _scroll.position.pixels + 320) {
      _loadMore(auto: true);
    }
  }

  Future<void> _reloadAfterChange() async {
    _drive.cache.clear();
    await _load(force: true);
  }

  List<LzFolder> get _visibleFolders {
    final matcher = SearchQuery.parse(_filter, _searchSettings.options.value);
    final list = _folders.where((f) => matcher.matches(f.name)).toList();
    return _sortLzFoldersForDisplay(
      list,
      sortMode: _sortMode,
      ascending: _sortAscending,
    );
  }

  List<LzFile> get _visibleFiles {
    final matcher = SearchQuery.parse(_filter, _searchSettings.options.value);
    var list = _files.where((f) => matcher.matches(f.name)).toList();
    final direction = _sortAscending ? 1 : -1;
    switch (_sortMode) {
      case 'size':
        list.sort(
          (a, b) =>
              direction *
              lzSizeToBytes(a.size).compareTo(lzSizeToBytes(b.size)),
        );
      case 'downloads':
        list.sort((a, b) => direction * a.downs.compareTo(b.downs));
      case 'default':
      case 'time':
        if (!_sortAscending) list = list.reversed.toList();
      default:
        list.sort(
          (a, b) =>
              direction *
              lanzouNameSortKey(a.name).compareTo(lanzouNameSortKey(b.name)),
        );
    }
    return list;
  }

  void _onSearchOptionsChanged() {
    if (mounted) {
      setState(() => _previewTarget = _validatedPreviewTarget());
    }
  }

  void _enterSelection({String? fileId, String? folderId}) {
    final wasSelecting = _selecting;
    setState(() {
      _selecting = true;
      if (fileId != null) _selectedFiles.add(fileId);
      if (folderId != null) _selectedFolders.add(folderId);
    });
    _selAnim.forward();
    _navigation.onRequestExitSelection = _exitSelection;
    _navigation.setSelectionMode(true);
    // 只在「刚进入多选」时播报，继续长按其它条目不再重复
    if (!wasSelecting) announceEnteredMultiSelect(context);
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedFiles.clear();
      _selectedFolders.clear();
    });
    _selAnim.reverse();
    _navigation.onRequestExitSelection = null;
    _navigation.setSelectionMode(false);
  }

  /// 切换单个文件 / 文件夹的选中态；选中数归零时自动退出多选。
  void _toggleFileSelection(String id) {
    setState(() {
      if (!_selectedFiles.remove(id)) _selectedFiles.add(id);
    });
    if (_selectedFiles.isEmpty && _selectedFolders.isEmpty) _exitSelection();
  }

  void _toggleFolderSelection(String id) {
    setState(() {
      if (!_selectedFolders.remove(id)) _selectedFolders.add(id);
    });
    if (_selectedFiles.isEmpty && _selectedFolders.isEmpty) _exitSelection();
  }

  void _selectAll() {
    setState(() {
      _selectedFiles.addAll(_visibleFiles.map((f) => f.id));
      _selectedFolders.addAll(_visibleFolders.map((f) => f.id));
    });
    if (_selectedFiles.isEmpty && _selectedFolders.isEmpty) _exitSelection();
  }

  void _invertSelection() {
    setState(() {
      for (final id in _visibleFiles.map((f) => f.id)) {
        if (!_selectedFiles.remove(id)) _selectedFiles.add(id);
      }
      for (final id in _visibleFolders.map((f) => f.id)) {
        if (!_selectedFolders.remove(id)) _selectedFolders.add(id);
      }
    });
    if (_selectedFiles.isEmpty && _selectedFolders.isEmpty) _exitSelection();
  }

  PreferredSizeWidget _selectionAppBar(int count) => AppBar(
    key: const ValueKey('selection-appbar'),
    // 底色由外层 Material（topBarBackgroundColor）提供，与普通顶栏一致
    backgroundColor: Colors.transparent,
    scrolledUnderElevation: 0,
    leading: IconButton(
      tooltip: context.l10n.exitSelection,
      icon: const Icon(Icons.close),
      onPressed: _exitSelection,
    ),
    title: Text(context.l10n.selectedCount(count)),
    actions: [
      AppBarIconAction(
        tooltip: context.l10n.selectAll,
        icon: Icons.select_all,
        onPressed: _selectAll,
      ),
      AppBarIconAction(
        tooltip: context.l10n.invertSelection,
        icon: Icons.flip,
        onPressed: _invertSelection,
      ),
    ],
  );

  Future<void> _openFolder(LzFolder folder) async {
    if (_selecting) {
      _toggleFolderSelection(folder.id);
      return;
    }
    if (_directorySwitching) return;
    // 先让右窗格进入加载态；目录切换完成后仍把刚进入的文件夹视为
    // 当前目录属性，直到用户点选其它内容或离开这个目录。
    if (_previewPaneVisible) {
      _selectPreviewTarget(_FolderPreviewTarget(folder));
    }
    final navGeneration = ++_directoryNavGeneration;
    _directorySwitching = true;
    _pendingDirectoryId = folder.id;
    _publishCanHandleBack();
    _cancelListingRequest();
    try {
      await _db.addRecent(
        account: _accounts.store.activeUid ?? '',
        kind: 'folder',
        name: folder.name,
        ref: folder.id,
        limit: _listHome.recentLimit,
      );
      // 进入新目录时若顶/底栏处于收起状态，先带动画恢复显示，
      // 否则目录内容较少无法滚动时底栏就唤不出来。
      _revealTopBarForDirectoryChange();
      _rememberFolderOffset();
      await _animateDirectorySwitch(folder.id);
      if (!mounted || navGeneration != _directoryNavGeneration) return;
      setState(() {
        _folderId = folder.id;
        _path = [..._path, PathNode(id: folder.id, name: folder.name)];
        _filter = '';
        _searchController.clear();
        _pendingDirectoryId = null;
        _previewTarget = _validatedPreviewTarget();
      });
      // 再次进入已缓存目录时也要播放入场动画（缓存分支不会自己播放）。
      await _load(animateEnter: true);
      if (!mounted || navGeneration != _directoryNavGeneration) return;
      _restoreFolderOffset(folder.id);
    } finally {
      if (navGeneration == _directoryNavGeneration) {
        _endDirectorySwitch();
      }
    }
  }

  Future<void> _jumpTo(
    int index, {
    bool supersede = false,
    bool animateCached = false,
  }) async {
    if (_directorySwitching && !supersede) return;
    final navGeneration = ++_directoryNavGeneration;
    _directorySwitching = true;
    final newPath = index < 0 ? <PathNode>[] : _path.sublist(0, index + 1);
    final targetId = newPath.isEmpty ? '-1' : newPath.last.id;
    _pendingDirectoryId = targetId;
    _publishCanHandleBack();
    _cancelListingRequest();
    try {
      _revealTopBarForDirectoryChange();
      _rememberFolderOffset();
      await _animateDirectorySwitch(targetId);
      if (!mounted || navGeneration != _directoryNavGeneration) return;
      setState(() {
        _path = newPath;
        _folderId = targetId;
        _previewTarget = null;
        _filter = '';
        _searchController.clear();
        _pendingDirectoryId = null;
      });
      await _load(animateEnter: animateCached);
      if (!mounted || navGeneration != _directoryNavGeneration) return;
      _restoreFolderOffset(targetId);
    } finally {
      if (navGeneration == _directoryNavGeneration) {
        _endDirectorySwitch();
      }
    }
  }

  /// 目录切换（进文件夹 / 路径跳转 / 首页请求打开目录）收尾。
  ///
  /// 切换期间 `_load` 末尾那次补页检查会被 [_directorySwitching] 挡住，
  /// 内容长度没变化时也不会有 ScrollMetricsNotification；这里再补一次，
  /// 否则条目少的目录要等用户滑一下才出现「已经到底了」。
  void _endDirectorySwitch() {
    _directorySwitching = false;
    _fillViewportIfNeeded();
  }

  void _rememberFolderOffset() {
    if (_scroll.hasClients) {
      _folderOffsets[_folderId] = _scroll.position.pixels;
    }
  }

  void _revealTopBarForDirectoryChange() {
    _suppressTopBarScrollWhileRestoring = true;
    _navigation.animateBarsHide(0, reduceMotion: _systemReduceMotion);
  }

  void _restoreFolderOffset(String folderId) {
    final target = _folderOffsets[folderId] ?? 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_scroll.hasClients) {
        _suppressTopBarScrollWhileRestoring = false;
        return;
      }
      final max = _scroll.position.maxScrollExtent;
      final to = target.clamp(0.0, max);
      final from = _scroll.position.pixels;
      // 恢复目录滚动位置属于程序化跳转，不应被 ScrollTint 当成用户上滑
      // 再次收起顶栏；等恢复动画结束再重新启用滚动驱动。
      final slideTopBar = _animationsEnabled && _appearance.hideTopBar;
      if (slideTopBar && to < from) {
        _scroll
            .animateTo(
              to,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted) _suppressTopBarScrollWhileRestoring = false;
            });
      } else {
        _scroll.jumpTo(to);
        _suppressTopBarScrollWhileRestoring = false;
      }
    });
  }

  void _scrollToTop() {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<bool> _folderIsPinned(String folderId) async {
    final activeUid = ref.read(accountStateProvider).store.activeUid ?? '';
    try {
      return await ref.read(appDbProvider).isPinned(activeUid, folderId);
    } catch (_) {
      return false;
    }
  }

  /// 添加 / 移除文件夹的快速访问；返回操作后的固定态，失败返回 null。
  Future<bool?> _toggleFolderQuickAccess(LzFolder folder) async {
    final db = ref.read(appDbProvider);
    final activeUid = ref.read(accountStateProvider).store.activeUid ?? '';
    try {
      final pinned = await db.isPinned(activeUid, folder.id);
      final nextPinned = !pinned;
      if (pinned) {
        await db.removePin(folder.id);
      } else {
        final isCurrent = _path.isNotEmpty && _path.last.id == folder.id;
        final parents = isCurrent ? _path.sublist(0, _path.length - 1) : _path;
        await db.addPin(
          account: activeUid,
          name: folder.name,
          ref: folder.id,
          path: parents.map((node) => node.name).join('/'),
        );
      }
      if (mounted && (_accounts.store.activeUid ?? '') == activeUid) {
        setState(() {
          final next = Set<String>.of(_pinnedFolderIds);
          if (nextPinned) {
            next.add(folder.id);
          } else {
            next.remove(folder.id);
          }
          _pinnedFolderIds = Set.unmodifiable(next);
        });
      }
      return nextPinned;
    } catch (_) {
      return null;
    }
  }

  /// 路径栏排序菜单：排序字段单选 + “升序”复选，变化即时生效并保持菜单打开。
  Future<void> _showSortMenu(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    await showAdaptiveM3eChoiceMenu<String>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      radioValue: _sortMode,
      checkedValues: _sortAscending
          ? const <String>{'ascending'}
          : const <String>{},
      sections: [
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: 'default',
              label: l10n.sortTime,
              icon: Icons.schedule,
              selectionRole: M3eMenuSelectionRole.radio,
            ),
            M3eMenuItem(
              value: 'name',
              label: l10n.sortName,
              icon: Icons.sort_by_alpha,
              selectionRole: M3eMenuSelectionRole.radio,
            ),
            M3eMenuItem(
              value: 'size',
              label: l10n.sortSize,
              icon: Icons.draft,
              selectionRole: M3eMenuSelectionRole.radio,
            ),
            M3eMenuItem(
              value: 'downloads',
              label: l10n.propertyDownloadCount,
              icon: Icons.download,
              selectionRole: M3eMenuSelectionRole.radio,
            ),
          ],
        ),
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: 'ascending',
              label: l10n.ascending,
              icon: Icons.arrow_upward,
              selectionRole: M3eMenuSelectionRole.checkbox,
            ),
          ],
        ),
      ],
      onChanged: (choice) {
        final sort = choice.radioValue ?? _sortMode;
        final ascending = choice.checkedValues.contains('ascending');
        if (sort == _sortMode && ascending == _sortAscending) return;
        setState(() {
          _sortMode = sort;
          _sortAscending = ascending;
        });
        if (sort != _listHome.sortMode) _listHome.setSortMode(sort);
        if (ascending != _listHome.sortAscending) {
          _listHome.setSortAscending(ascending);
        }
      },
    );
  }

  Future<void> _showViewMenu(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    final selected = await showAdaptiveM3eSingleSelectMenu<String>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      selected: _cacheSettings.gridView ? 'grid' : 'list',
      items: [
        M3eMenuItem(value: 'list', label: l10n.listView, icon: Icons.view_list),
        M3eMenuItem(value: 'grid', label: l10n.gridView, icon: Icons.grid_view),
      ],
    );
    if (!mounted || selected == null) return;
    final grid = selected == 'grid';
    if (grid != _cacheSettings.gridView) {
      await _cacheSettings.setGridView(grid);
    }
  }

  /// 网盘菜单：布局与排序移到路径栏，这里只保留列表操作。
  Future<void> _showDriveMenu(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final isRoot = _folderId == '-1';
    final currentFolder = isRoot || _path.isEmpty
        ? null
        : LzFolder(id: _path.last.id, name: _path.last.name, desc: '');
    final pinned =
        currentFolder != null && await _folderIsPinned(currentFolder.id);
    if (!mounted) return;
    final l10n = context.l10n;
    final action = await showAdaptiveM3eMenu<_DriveMenuAction>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      sections: [
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: _DriveMenuAction.multiSelect,
              label: l10n.multiSelect,
              icon: Icons.checklist,
            ),
            M3eMenuItem(
              value: _DriveMenuAction.refresh,
              label: l10n.refresh,
              icon: Icons.refresh,
              enabled: !_loadingMore,
            ),
          ],
        ),
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: _DriveMenuAction.loadAllRemaining,
              label: l10n.loadAllRemaining,
              icon: Icons.last_page,
              enabled: _hasMore && !_loading && !_loadingMore,
            ),
            M3eMenuItem(
              value: _DriveMenuAction.cleanSameNamedFiles,
              label: l10n.cleanSameNamedFiles,
              icon: Icons.file_copy,
              enabled: !_loading && !_loadingMore,
            ),
          ],
        ),
        if (currentFolder != null || !isRoot)
          M3eMenuSection(
            items: [
              if (currentFolder != null)
                M3eMenuItem(
                  value: _DriveMenuAction.toggleQuickAccess,
                  label: pinned
                      ? l10n.removeFromQuickAccess
                      : l10n.addToQuickAccess,
                  icon: pinned ? Icons.keep_off : Icons.keep,
                ),
              if (!isRoot)
                M3eMenuItem(
                  value: _DriveMenuAction.folderProperties,
                  label: l10n.folderProperties,
                  icon: Icons.info_outline,
                ),
            ],
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _DriveMenuAction.multiSelect:
        _enterSelection();
      case _DriveMenuAction.refresh:
        await _reloadAfterChange();
      case _DriveMenuAction.loadAllRemaining:
        await _loadAllRemaining();
      case _DriveMenuAction.cleanSameNamedFiles:
        await _cleanSameNamedFiles();
      case _DriveMenuAction.toggleQuickAccess:
        if (currentFolder != null) {
          await _toggleFolderQuickAccess(currentFolder);
        }
      case _DriveMenuAction.folderProperties:
        await _showFolderProperties(
          LzFolder(id: _folderId, name: _path.last.name, desc: ''),
        );
    }
  }

  Future<void> _cleanSameNamedFiles() async {
    if (_loading || _loadingMore) return;
    final folderId = _folderId;
    final uid = _loadedUid;
    final selected = await showSameNamedFilesSheet(
      context,
      scan: scanDuplicateFiles(_files),
      hasMore: _hasMore,
    );
    if (!mounted ||
        selected == null ||
        selected.isEmpty ||
        folderId != _folderId ||
        uid != _loadedUid) {
      return;
    }

    final result = await _deleteItemIds(fileIds: selected);
    if (!mounted) return;
    if (result.failed == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.sameNamedFilesDeleteSuccess(
              result.deletedFileIds.length,
            ),
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.deletePartialResult(
              result.deletedFileIds.length,
              result.failed,
            ),
          ),
        ),
      );
    }
  }

  Future<void> _showAddMenu(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    final capabilities = ref.read(platformCapabilitiesProvider);
    final action = await showAdaptiveM3eMenu<_AddMenuAction>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      items: [
        M3eMenuItem(
          value: _AddMenuAction.newFolder,
          label: l10n.newFolder,
          icon: Icons.create_new_folder_outlined,
        ),
        M3eMenuItem(
          value: _AddMenuAction.uploadFile,
          label: l10n.uploadFile,
          icon: Icons.upload_file_outlined,
        ),
        // 只有当前平台具备文档提供器上传通道时才显示独立入口。
        if (capabilities.supportsDocumentProviderUpload)
          M3eMenuItem(
            value: _AddMenuAction.uploadFromApp,
            label: l10n.uploadFromApp,
            icon: Icons.file_open,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _AddMenuAction.newFolder:
        await _mkdir();
      case _AddMenuAction.uploadFile:
        await _upload();
      case _AddMenuAction.uploadFromApp:
        await _uploadFromApp();
    }
  }

  Future<void> _upload() async {
    // 选择器是独立 Activity；关闭后原生仍可能复制文件，提前挂载等待层
    // 才能覆盖 DocumentsUI 返回与 Flutter 收到结果之间的空窗。
    final counts = await runWithLoadingDialog(
      context,
      text: context.l10n.addingUploadTasks,
      action: () async {
        final files = await FilePicker.pickFiles(
          dialogTitle: context.l10n.filePickerUploadFilesTitle,
        );
        if (files.isEmpty || !mounted) return null;
        await _activeClient()?.fetchAccountInfo();
        if (!mounted) return null;
        final transfers = _transfers;
        var skipped = 0;
        var added = 0;
        for (final file in files) {
          final path = file.path;
          if (path == null) continue;
          final int size;
          try {
            size = await File(path).length();
          } catch (_) {
            continue;
          }
          final result = transfers.addUpload(
            name: file.name,
            folderId: _folderId,
            folderName: _folderId == '-1' || _path.isEmpty
                ? ''
                : _path.last.name,
            path: path,
            size: size,
          );
          if (result.accepted) {
            added += 1;
          } else {
            skipped += 1;
          }
        }
        return (added: added, skipped: skipped);
      },
    );
    if (counts == null || !mounted) return;
    final (:added, :skipped) = counts;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          skipped > 0
              ? context.l10n.uploadSkipped(added + skipped, skipped)
              : context.l10n.uploadAdded(added),
        ),
      ),
    );
  }

  /// 从其他应用/文档提供器选取文件上传（ACTION_OPEN_DOCUMENT）。
  Future<void> _uploadFromApp() async {
    try {
      final counts = await runWithLoadingDialog(
        context,
        text: context.l10n.addingUploadTasks,
        action: () async {
          final paths = await ProviderFilePicker.pickFiles(
            dialogTitle: context.l10n.filePickerUploadFilesTitle,
          );
          if (paths.isEmpty || !mounted) return null;
          await _activeClient()?.fetchAccountInfo();
          if (!mounted) return null;
          final transfers = _transfers;
          var added = 0;
          var skipped = 0;
          for (final path in paths) {
            final size = await File(path).length();
            final result = transfers.addUpload(
              name: p.basename(path),
              folderId: _folderId,
              folderName: _folderId == '-1' || _path.isEmpty
                  ? ''
                  : _path.last.name,
              path: path,
              size: size,
            );
            if (result.accepted) {
              added += 1;
            } else {
              skipped += 1;
            }
          }
          return (added: added, skipped: skipped);
        },
      );
      if (counts == null || !mounted) return;
      final (:added, :skipped) = counts;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            skipped > 0
                ? context.l10n.uploadSkipped(added + skipped, skipped)
                : context.l10n.uploadTasksAdded(added),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
    }
  }

  Future<void> _mkdir() async {
    // 控制器由弹窗自己持有（见 _ItemFormDialog）
    final result = await showDialog<({String name, String desc})>(
      context: context,
      builder: (_) => _ItemFormDialog(
        title: context.l10n.newFolder,
        confirmLabel: context.l10n.create,
      ),
    );
    if (result == null || !mounted) return;
    // 名称为空由弹窗自己的 error state 拦住，到这里一定非空
    final name = result.name;
    final client = _activeClient();
    if (client == null) return;
    try {
      await _drive.mutations.createFolder(
        client,
        _folderId,
        name,
        desc: result.desc,
        origin: this,
      );
      // 局部刷新：只重新拉取文件夹列表，新文件夹淡入出现
      final ok = await _refreshInPlace(refreshFolders: true);
      if (!ok) await _reloadAfterChange();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
    }
  }

  /// 删除前的确认弹窗：默认 MD3 弹窗 + 消极（取消）/ 积极（删除）按钮，
  /// 与设置里的弹窗同款；单条与批量删除共用。
  Future<bool> _confirmDelete(String message) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteConfirmTitle),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteSelected() async {
    final count = _selectedFiles.length + _selectedFolders.length;
    if (count == 0) return;
    final l10n = context.l10n;
    if (!await _confirmDelete(l10n.deleteConfirmMessage(count))) return;
    if (!mounted) return;
    final fileIds = _selectedFiles.toList();
    final folderIds = _selectedFolders.toList();
    final result = await _deleteItemIds(fileIds: fileIds, folderIds: folderIds);
    if (!mounted) return;

    setState(() {
      _selectedFiles.removeAll(result.deletedFileIds);
      _selectedFolders.removeAll(result.deletedFolderIds);
    });
    if (_selectedFiles.isEmpty && _selectedFolders.isEmpty) {
      _exitSelection();
    }
    if (!result.canceled && result.failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.deletePartialResult(
              result.deletedFileIds.length + result.deletedFolderIds.length,
              result.failed,
            ),
          ),
        ),
      );
    }
    if (result.canceled) {
      await _refreshInPlace(refreshFolders: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.canceled)));
    }
  }

  /// 按 id 删除文件和文件夹；单项失败不会中断其余项。
  Future<
    ({
      Set<String> deletedFileIds,
      Set<String> deletedFolderIds,
      int failed,
      bool canceled,
    })
  >
  _deleteItemIds({
    Iterable<String> fileIds = const <String>[],
    Iterable<String> folderIds = const <String>[],
  }) async {
    final fileIdList = fileIds.toList();
    final folderIdList = folderIds.toList();
    final activeUid = _accounts.store.activeUid ?? '';
    final total = fileIdList.length + folderIdList.length;
    if (total == 0) {
      return (
        deletedFileIds: const <String>{},
        deletedFolderIds: const <String>{},
        failed: 0,
        canceled: false,
      );
    }
    final client = _activeClient();
    if (client == null) {
      return (
        deletedFileIds: const <String>{},
        deletedFolderIds: const <String>{},
        failed: total,
        canceled: false,
      );
    }
    final parentId = _folderId;

    final fileNames = {for (final f in _files) f.id: f.name};
    final folderNames = {for (final f in _folders) f.id: f.name};
    final deletedFileIds = <String>{};
    final deletedFolderIds = <String>{};
    var failed = 0;
    final batch = await runBatchWithProgress(
      context,
      title: context.l10n.delete,
      total: total,
      cancelable: true,
      run: (report, cancelToken) async {
        var done = 0;
        for (final id in fileIdList) {
          if (cancelToken.isCancelled) break;
          report(++done, fileNames[id] ?? '');
          try {
            await _drive.mutations.deleteFile(
              client,
              parentId: parentId,
              fileId: id,
              cancelToken: cancelToken,
              origin: this,
            );
            deletedFileIds.add(id);
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
        for (final id in folderIdList) {
          if (cancelToken.isCancelled) break;
          report(++done, folderNames[id] ?? '');
          try {
            await _drive.mutations.deleteFolder(
              client,
              parentId: parentId,
              folderId: id,
              cancelToken: cancelToken,
              origin: this,
            );
            deletedFolderIds.add(id);
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
      },
    );
    if (deletedFolderIds.isNotEmpty) {
      await _db.removePins(deletedFolderIds.toList());
      await _db.removeFolderColors(activeUid, deletedFolderIds);
    }
    if (mounted && (deletedFileIds.isNotEmpty || deletedFolderIds.isNotEmpty)) {
      await _removeItemsWithAnimation(
        fileIds: deletedFileIds,
        folderIds: deletedFolderIds,
      );
    }
    return (
      deletedFileIds: Set<String>.unmodifiable(deletedFileIds),
      deletedFolderIds: Set<String>.unmodifiable(deletedFolderIds),
      failed: failed,
      canceled: batch.canceled,
    );
  }

  Future<void> _batchDownload() async {
    if (_selectedFiles.isEmpty) return;
    final transfers = _transfers;
    final client = _activeClient();
    final activeUid = _accounts.store.activeUid ?? '';
    final l10n = context.l10n;
    final ids = _selectedFiles.toList();
    final names = {for (final file in _files) file.id: file.name};
    var added = 0;
    var skipped = 0;
    var failed = 0;
    final messenger = ScaffoldMessenger.of(context);
    final batch = await runBatchWithProgress(
      context,
      title: l10n.batchDownload,
      total: ids.length,
      cancelable: true,
      run: (report, cancelToken) async {
        for (var i = 0; i < ids.length; i++) {
          if (cancelToken.isCancelled) break;
          final id = ids[i];
          final name = names[id] ?? '';
          final ref = '$activeUid:$id';
          report(i + 1, name);
          if (shouldSkipDriveBatchDownload(ref: ref, transfers: transfers)) {
            skipped += 1;
            continue;
          }
          try {
            final info = await client!.shareInfoOfFile(
              id,
              withDetails: false,
              cancelToken: cancelToken,
            );
            transfers.addDownload(
              url: '',
              name: info.name.isEmpty ? name : info.name,
              referer: info.url,
              pwd: info.pwd,
              refId: ref,
            );
            added += 1;
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
      },
    );
    if (!mounted) return;
    _exitSelection();
    if (batch.canceled) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.canceled)));
      return;
    }
    final summary = switch ((skipped, failed)) {
      (0, 0) => l10n.addedDownloads(added),
      (0, _) => l10n.addedDownloadsPartial(added, failed),
      (_, 0) => l10n.addedDownloadsSkipped(added, skipped),
      _ => l10n.addedDownloadsPartialSkipped(added, skipped, failed),
    };
    messenger.showSnackBar(SnackBar(content: Text(summary)));
  }

  /// 批量复制分享链接（提取码一起复制）。
  Future<void> _batchCopyLinks() async {
    final fileIds = _selectedFiles.toList();
    final folderIds = _selectedFolders.toList();
    if (fileIds.isEmpty && folderIds.isEmpty) return;
    final client = _activeClient();
    final l10n = context.l10n;
    final lines = <String>[];
    final fileNames = {for (final f in _files) f.id: f.name};
    final folderNames = {for (final f in _folders) f.id: f.name};
    final batch = await runBatchWithProgress(
      context,
      title: l10n.copyLink,
      total: fileIds.length + folderIds.length,
      cancelable: true,
      run: (report, cancelToken) async {
        var done = 0;
        for (final id in fileIds) {
          if (cancelToken.isCancelled) break;
          final name = fileNames[id] ?? '';
          report(++done, name);
          try {
            final info = await client!.shareInfoOfFile(
              id,
              cancelToken: cancelToken,
            );
            lines.add(
              info.pwd.isEmpty
                  ? '$name ${info.url}'
                  : l10n.linkWithPassword('$name ${info.url}', info.pwd),
            );
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
          }
        }
        for (final id in folderIds) {
          if (cancelToken.isCancelled) break;
          final name = folderNames[id] ?? '';
          report(++done, name);
          try {
            final info = await client!.shareInfoOfFolder(
              id,
              cancelToken: cancelToken,
            );
            final linkName = info.name.isEmpty ? name : info.name;
            lines.add(
              info.pwd.isEmpty
                  ? '$linkName ${info.url}'
                  : l10n.linkWithPassword('$linkName ${info.url}', info.pwd),
            );
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
          }
        }
      },
    );
    if (!mounted) return;
    _exitSelection();
    if (batch.canceled) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.canceled)));
      return;
    }
    if (lines.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noLinksToCopy)));
      return;
    }
    await copyText(context, lines.join('\n'));
  }

  Future<void> _batchFavorite() async {
    final client = _activeClient();
    final db = _db;
    final sharer = _accounts.store.active?.nickname ?? '';
    final fileIds = _selectedFiles.toList();
    final folderIds = _selectedFolders.toList();
    var count = 0;
    var failed = 0;
    if (client != null) {
      final files = {for (final f in _files) f.id: f};
      final folders = {for (final f in _folders) f.id: f};
      final batch = await runBatchWithProgress(
        context,
        title: context.l10n.favorite,
        total: fileIds.length + folderIds.length,
        cancelable: true,
        run: (report, cancelToken) async {
          var done = 0;
          for (final id in fileIds) {
            if (cancelToken.isCancelled) break;
            final file = files[id];
            report(++done, file?.name ?? '');
            try {
              final info = await client.shareInfoOfFile(
                id,
                cancelToken: cancelToken,
              );
              await db.addFavorite(
                kind: 'shareFile',
                name: file?.name ?? '',
                ref: info.url,
                pwd: info.pwd,
                size: file?.size ?? '',
                fileTime: file?.time ?? '',
                sharer: sharer,
                requiresPassword: info.pwd.isNotEmpty,
              );
              count += 1;
            } on DioException catch (error) {
              if (error.type == DioExceptionType.cancel) rethrow;
              failed += 1;
            } catch (_) {
              if (cancelToken.isCancelled) rethrow;
              failed += 1;
            }
          }
          for (final id in folderIds) {
            if (cancelToken.isCancelled) break;
            final folder = folders[id];
            report(++done, folder?.name ?? '');
            try {
              final info = await client.shareInfoOfFolder(
                id,
                cancelToken: cancelToken,
              );
              await db.addFavorite(
                kind: 'shareFolder',
                name: folder?.name ?? '',
                ref: info.url,
                pwd: info.pwd,
                sharer: sharer,
                requiresPassword: info.pwd.isNotEmpty,
              );
              if (!mounted) return;
              await captureFavoriteFolderBaseline(context, info.url);
              count += 1;
            } on DioException catch (error) {
              if (error.type == DioExceptionType.cancel) rethrow;
              failed += 1;
            } catch (_) {
              if (cancelToken.isCancelled) rethrow;
              failed += 1;
            }
          }
        },
      );
      if (batch.canceled) {
        if (!mounted) return;
        _exitSelection();
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.canceled)));
        return;
      }
    }
    if (mounted) _exitSelection();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? context.l10n.favoritedCount(count)
              : context.l10n.favoritedPartial(count, failed),
        ),
      ),
    );
  }

  Future<void> _batchMore(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    final action = await showAdaptiveM3eMenu<_BatchMoreAction>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      items: [
        M3eMenuItem(
          value: _BatchMoreAction.password,
          label: l10n.accessPassword,
          icon: Icons.lock_outline,
        ),
        M3eMenuItem(
          value: _BatchMoreAction.move,
          label: l10n.move,
          icon: Icons.drive_file_move_outline,
          enabled: _selectedFiles.isNotEmpty,
        ),
        M3eMenuItem(
          value: _BatchMoreAction.rename,
          label: l10n.rename,
          icon: Icons.input_field,
        ),
        M3eMenuItem(
          value: _BatchMoreAction.editDescription,
          label: l10n.editDesc,
          icon: Icons.description_outlined,
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case _BatchMoreAction.password:
        await _batchSetPasswd();
      case _BatchMoreAction.move:
        await _batchMove();
      case _BatchMoreAction.rename:
        await _batchRename();
      case _BatchMoreAction.editDescription:
        await _batchSetDesc();
      case null:
        return;
    }
  }

  Future<void> _batchMove() async {
    final client = _activeClient();
    if (client == null) return;
    final fileIds = _selectedFiles.toList();
    if (fileIds.isEmpty) return;
    final target = await showFolderPicker(
      context,
      client: client,
      purpose: FolderPickerPurpose.move,
      excludeIds: fileIds.toSet(),
    );
    if (target == null || !mounted) return;
    final sourceFolderId = _folderId;
    final fileNames = {for (final f in _files) f.id: f.name};
    var failed = 0;
    var moved = 0;
    final batch = await runBatchWithProgress(
      context,
      title: context.l10n.move,
      total: fileIds.length,
      cancelable: true,
      run: (report, cancelToken) async {
        var done = 0;
        for (final id in fileIds) {
          if (cancelToken.isCancelled) break;
          report(++done, fileNames[id] ?? '');
          try {
            await _drive.mutations.moveFile(
              client,
              sourceFolderId: sourceFolderId,
              targetFolderId: target.folderId,
              fileId: id,
              cancelToken: cancelToken,
              origin: this,
            );
            moved += 1;
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
      },
    );
    if (!mounted) return;
    _exitSelection();
    // 局部刷新：移走的条目原位淡出，其余条目保持不动
    final ok = await _refreshInPlace(refreshFolders: true);
    if (!ok) await _reloadAfterChange();
    if (!mounted) return;
    if (batch.canceled) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.canceled)));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? context.l10n.movedTo(moved, target.name)
              : context.l10n.movedPartial(moved, failed),
        ),
      ),
    );
  }

  Future<void> _batchRename() async {
    final files = [
      for (final file in _files)
        if (_selectedFiles.contains(file.id)) file,
    ];
    final folders = [
      for (final folder in _folders)
        if (_selectedFolders.contains(folder.id)) folder,
    ];
    if (files.isEmpty && folders.isEmpty) return;

    // 文件和文件夹的 ID 命名空间不保证互斥，批量规则使用带类型前缀的
    // 临时 ID，应用结果时再映射回各自集合。
    final fileTargets = {for (final file in files) 'file:${file.id}': file};
    final folderTargets = {
      for (final folder in folders) 'folder:${folder.id}': folder,
    };
    final freeTier = _accounts.store.active?.isFreeTier ?? false;
    final changes = await showBatchRenameDialog(
      context,
      targets: [
        for (final entry in fileTargets.entries)
          RenameTarget(
            id: entry.key,
            name: entry.value.name,
            kind: RenameTargetKind.file,
          ),
        for (final entry in folderTargets.entries)
          RenameTarget(
            id: entry.key,
            name: entry.value.name,
            kind: RenameTargetKind.folder,
          ),
      ],
      supportingText: files.isNotEmpty && freeTier
          ? context.l10n.fileRenameMembershipHint
          : null,
      keyPrefix: 'drive-batch-rename',
    );
    if (changes == null || !mounted) return;

    final client = _activeClient();
    if (client == null) return;
    final parentId = _folderId;
    final successful = <String, String>{};
    var failed = 0;
    final batch = await runBatchWithProgress(
      context,
      title: context.l10n.rename,
      total: changes.length,
      cancelable: true,
      run: (report, cancelToken) async {
        var done = 0;
        for (final change in changes) {
          if (cancelToken.isCancelled) break;
          report(++done, change.originalName);
          try {
            if (fileTargets[change.id] case final file?) {
              await _drive.mutations.renameFile(
                client,
                parentId: parentId,
                fileId: file.id,
                name: change.newName,
                cancelToken: cancelToken,
                origin: this,
              );
            } else {
              final folder = folderTargets[change.id];
              if (folder == null) continue;
              await _drive.mutations.renameFolder(
                client,
                parentId: parentId,
                folderId: folder.id,
                name: change.newName,
                cancelToken: cancelToken,
                origin: this,
              );
            }
            successful[change.id] = change.newName;
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
      },
    );
    if (!mounted) return;
    _exitSelection();

    final renamedFiles = {
      for (final entry in successful.entries)
        if (fileTargets[entry.key] case final file?) file.id: entry.value,
    };
    final renamedFolders = {
      for (final entry in successful.entries)
        if (folderTargets[entry.key] case final folder?) folder.id: entry.value,
    };
    if (renamedFiles.isNotEmpty || renamedFolders.isNotEmpty) {
      setState(() {
        _files = [
          for (final file in _files)
            if (renamedFiles[file.id] case final name?)
              LzFile(
                id: file.id,
                name: name,
                time: file.time,
                size: file.size,
                downs: file.downs,
                hasPwd: file.hasPwd,
                hasDes: file.hasDes,
              )
            else
              file,
        ];
        _folders = [
          for (final folder in _folders)
            if (renamedFolders[folder.id] case final name?)
              LzFolder(
                id: folder.id,
                name: name,
                desc: folder.desc,
                hasPwd: folder.hasPwd,
              )
            else
              folder,
        ];
        _path = [
          for (final node in _path)
            if (renamedFolders[node.id] case final name?)
              PathNode(id: node.id, name: name)
            else
              node,
        ];
        _previewTarget = _validatedPreviewTarget();
      });
      _pulseItems(
        fileIds: renamedFiles.keys.toSet(),
        folderIds: renamedFolders.keys.toSet(),
      );
    }
    if (!mounted) return;
    if (batch.canceled) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.canceled)));
      return;
    }
    final renamed = successful.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? context.l10n.renamedItems(renamed)
              : context.l10n.renamedItemsPartial(renamed, failed),
        ),
      ),
    );
  }

  Future<void> _batchSetDesc() async {
    // 控制器由弹窗自己持有（见 _EditDescDialog）
    final desc = await showDialog<String>(
      context: context,
      builder: (_) => const _EditDescDialog(),
    );
    if (desc == null || !mounted) return;
    final client = _activeClient();
    if (client == null) return;
    final parentId = _folderId;
    final fileIds = _selectedFiles.toList();
    final folderIds = _selectedFolders.toList();
    final fileNames = {for (final f in _files) f.id: f.name};
    final folderNames = {for (final f in _folders) f.id: f.name};
    final successfulFileIds = <String>{};
    final successfulFolderIds = <String>{};
    var failed = 0;
    final batch = await runBatchWithProgress(
      context,
      title: context.l10n.editDesc,
      total: fileIds.length + folderIds.length,
      cancelable: true,
      run: (report, cancelToken) async {
        var done = 0;
        for (final id in fileIds) {
          if (cancelToken.isCancelled) break;
          report(++done, fileNames[id] ?? '');
          try {
            await _drive.mutations.updateFileDescription(
              client,
              parentId: parentId,
              fileId: id,
              description: desc,
              cancelToken: cancelToken,
              origin: this,
            );
            successfulFileIds.add(id);
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
        for (final id in folderIds) {
          if (cancelToken.isCancelled) break;
          report(++done, folderNames[id] ?? '');
          try {
            await _drive.mutations.updateFolderDescription(
              client,
              parentId: parentId,
              folderId: id,
              description: desc,
              cancelToken: cancelToken,
              origin: this,
            );
            successfulFolderIds.add(id);
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
      },
    );
    if (!mounted) return;
    _exitSelection();
    setState(() {
      _files = [
        for (final f in _files)
          successfulFileIds.contains(f.id)
              ? LzFile(
                  id: f.id,
                  name: f.name,
                  time: f.time,
                  size: f.size,
                  downs: f.downs,
                  hasPwd: f.hasPwd,
                  hasDes: true,
                )
              : f,
      ];
      _folders = [
        for (final fo in _folders)
          successfulFolderIds.contains(fo.id)
              ? LzFolder(
                  id: fo.id,
                  name: fo.name,
                  desc: desc,
                  hasPwd: fo.hasPwd,
                )
              : fo,
      ];
      _previewTarget = _validatedPreviewTarget();
    });
    _pulseItems(fileIds: successfulFileIds, folderIds: successfulFolderIds);
    if (!mounted) return;
    if (batch.canceled) {
      await _refreshInPlace(refreshFolders: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.canceled)));
      return;
    }
    final count = successfulFileIds.length + successfulFolderIds.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? context.l10n.descUpdatedCount(count)
              : context.l10n.descUpdatedPartial(count, failed),
        ),
      ),
    );
  }

  Future<void> _batchSetPasswd() async {
    final fileIds = _selectedFiles.toList();
    final folderIds = _selectedFolders.toList();
    final freeTier = _accounts.store.active?.isFreeTier ?? false;
    // 批量不逐项取密码，默认按“启用”打开（留空即关闭）。
    // 文件提取码限 2-6 位、文件夹可到 12 位：只选一种时一个输入框就够；
    // 两种都选时分成两个输入框（文件夹一个、文件一个），各按自己的规则填写。
    String filePwd;
    String folderPwd;
    if (fileIds.isNotEmpty && folderIds.isNotEmpty) {
      final result = await showBatchPasswordDialog(context, freeTier: freeTier);
      if (result == null || !mounted) return;
      filePwd = result.enabled ? result.filePwd : '';
      folderPwd = result.enabled ? result.folderPwd : '';
    } else {
      final result = await showPasswordDialog(
        context,
        enabled: true,
        pwd: '',
        maxLength: folderIds.isNotEmpty ? 12 : 6,
        freeTier: freeTier,
      );
      if (result == null || !mounted) return;
      final pwd = result.enabled ? result.pwd : '';
      filePwd = pwd;
      folderPwd = pwd;
    }
    final client = _activeClient();
    if (client == null) return;
    final parentId = _folderId;
    final fileNames = {for (final f in _files) f.id: f.name};
    final folderNames = {for (final f in _folders) f.id: f.name};
    final successfulFileIds = <String>{};
    final successfulFolderIds = <String>{};
    var failed = 0;
    final batch = await runBatchWithProgress(
      context,
      title: context.l10n.setPassword,
      total: fileIds.length + folderIds.length,
      cancelable: true,
      run: (report, cancelToken) async {
        var done = 0;
        for (final id in fileIds) {
          if (cancelToken.isCancelled) break;
          report(++done, fileNames[id] ?? '');
          try {
            await _drive.mutations.updateFilePassword(
              client,
              parentId: parentId,
              fileId: id,
              password: filePwd,
              cancelToken: cancelToken,
              origin: this,
            );
            successfulFileIds.add(id);
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
        for (final id in folderIds) {
          if (cancelToken.isCancelled) break;
          report(++done, folderNames[id] ?? '');
          try {
            await _drive.mutations.updateFolderPassword(
              client,
              parentId: parentId,
              folderId: id,
              password: folderPwd,
              cancelToken: cancelToken,
              origin: this,
            );
            successfulFolderIds.add(id);
          } on DioException catch (error) {
            if (error.type == DioExceptionType.cancel) rethrow;
            failed += 1;
          } catch (_) {
            if (cancelToken.isCancelled) rethrow;
            failed += 1;
          }
        }
      },
    );
    if (!mounted) return;
    _exitSelection();
    if (!mounted) return;
    setState(() {
      _files = [
        for (final f in _files)
          successfulFileIds.contains(f.id)
              ? LzFile(
                  id: f.id,
                  name: f.name,
                  time: f.time,
                  size: f.size,
                  downs: f.downs,
                  hasPwd: filePwd.isNotEmpty,
                  hasDes: f.hasDes,
                )
              : f,
      ];
      _folders = [
        for (final fo in _folders)
          successfulFolderIds.contains(fo.id)
              ? LzFolder(
                  id: fo.id,
                  name: fo.name,
                  desc: fo.desc,
                  hasPwd: folderPwd.isNotEmpty,
                )
              : fo,
      ];
      _previewTarget = _validatedPreviewTarget();
    });
    _pulseItems(fileIds: successfulFileIds, folderIds: successfulFolderIds);
    if (batch.canceled) {
      await _refreshInPlace(refreshFolders: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.canceled)));
      return;
    }
    final count = successfulFileIds.length + successfulFolderIds.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? (filePwd.isEmpty && folderPwd.isEmpty
                    ? context.l10n.passwordClearedCount(count)
                    : context.l10n.passwordSetCount(count))
              : context.l10n.passwordSetPartial(count, failed),
        ),
      ),
    );
  }

  /// 本地生成二维码（不经过任何服务器）。
  Future<void> _showQr(String title, String url, String pwd) async {
    if (!mounted) return;
    // 与分享链接里的「显示二维码」共用同一个弹窗
    await showQrDialog(context, title: title, url: url, pwd: pwd);
  }

  /// 显示文件的分享链接二维码。
  ///
  /// [share] 是属性弹窗已经取回来的分享信息（打开弹窗时为了收藏判定取过），
  /// 传进来就不再重复请求。
  Future<void> _showFileQr(
    LzFile file, {
    ShareInfo? share,
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return;
    try {
      final info =
          share ??
          await client.shareInfoOfFile(file.id, cancelToken: cancelToken);
      if (!mounted) return;
      await _showQr(file.name, info.url, info.pwd);
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
    }
  }

  /// 显示文件夹的分享链接二维码；[share] 同上，属性弹窗取过就直接用。
  Future<void> _showFolderQr(
    LzFolder folder, {
    ShareInfo? share,
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return;
    try {
      final info =
          share ??
          await client.shareInfoOfFolder(folder.id, cancelToken: cancelToken);
      if (!mounted) return;
      await _showQr(folder.name, info.url, info.pwd);
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
    }
  }

  Future<void> _fileActions(LzFile file) async {
    await _showFileProperties(file);
  }

  /// 点文件本身：属性弹窗（属性、链接、二维码、下载、收藏）
  ///
  /// 简介与下载数变动快，不做缓存：弹窗先展示列表里的现有信息，
  /// 打开后由 [_FileInfoSheet] 拉取最新简介与所在分页的最新条目渐入更新。
  Future<void> _showFileProperties(LzFile file) async {
    if (_selecting) {
      _toggleFileSelection(file.id);
      return;
    }
    if (_previewPaneVisible) {
      _selectPreviewTarget(_FilePreviewTarget(file));
      return;
    }
    // 与文件夹属性等弹窗保持一致：统一使用 showAppSheet（内容自适应高度 +
    // 到顶后继续下拉带走弹窗的手感）
    await showAppSheet<void>(
      context,
      child: _FileInfoSheet(file: file, page: this),
    );
  }

  /// 取文件所在分页的最新条目（下载数等字段变化快，不做缓存）。
  ///
  /// 只扫描已经加载的前几页；找不到或出错时返回 null，由调用方沿用现有信息。
  Future<LzFile?> _freshFileEntry(
    String fileId, {
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return null;
    final maxPage = math.max(1, math.min(_page, 3));
    for (var page = 1; page <= maxPage; page++) {
      try {
        final result = await client.listFilesPage(
          _folderId,
          page,
          cancelToken: cancelToken,
        );
        for (final item in result.files) {
          if (item.id == fileId) return item;
        }
        if (!result.hasMore) break;
      } catch (_) {
        if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
        return null;
      }
    }
    return null;
  }

  /// 把最新条目合并回当前列表（顺序不变、不播放动画），
  /// 用于文件属性弹窗里刷新下载数等易变字段。
  void _replaceFileEntry(LzFile fresh) {
    if (!mounted) return;
    setState(() {
      _files = [for (final f in _files) f.id == fresh.id ? fresh : f];
      _previewTarget = _validatedPreviewTarget();
    });
  }

  /// 点 ⋯：MD3E 弹出菜单
  /// （下载 / 属性 / 复制链接 / 提取码 / 移动 / 重命名 / 修改简介 / 删除）。
  ///
  /// [buttonContext] 是那颗 ⋯ 按钮的 context——菜单贴它下方右对齐弹出。
  Future<void> _fileMenu(
    LzFile file,
    BuildContext buttonContext, {
    Offset? pointerPosition,
  }) async {
    if (_selecting) {
      _toggleFileSelection(file.id);
      return;
    }
    final Rect? anchor = m3eMenuAnchorOf(buttonContext);
    if (anchor == null) return;
    final _FileMenuAction? action = await _showFileActionMenu(
      context,
      anchor: anchor,
      pointerPosition: pointerPosition,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _FileMenuAction.download:
        await _downloadFileFromMenu(file);
      case _FileMenuAction.properties:
        await _showFileProperties(file);
      case _FileMenuAction.copyLink:
        await _copyShareLink(file);
      case _FileMenuAction.move:
        await _moveSingleFile(file);
      case _FileMenuAction.password:
        await _singleSetPasswd(file);
      case _FileMenuAction.rename:
        await _renameFile(file);
      case _FileMenuAction.editDescription:
        await _editFileDescFromMenu(file);
      case _FileMenuAction.delete:
        await _deleteFile(file);
    }
  }

  /// 文件菜单的「下载」：与批量下载使用同一套传输列表去重和入队逻辑。
  Future<void> _downloadFileFromMenu(LzFile file) async {
    final transfers = _transfers;
    final activeUid = _accounts.store.activeUid ?? '';
    final ref = driveDownloadKey(activeUid, file.id);
    if (shouldSkipDriveBatchDownload(ref: ref, transfers: transfers)) {
      showAppToast(context, context.l10n.downloadSkippedInTransfers);
      return;
    }
    final client = _activeClient();
    if (client == null) return;
    try {
      final info = await client.shareInfoOfFile(file.id, withDetails: false);
      transfers.addDownload(
        url: '',
        name: info.name.isEmpty ? file.name : info.name,
        referer: info.url,
        pwd: info.pwd,
        refId: ref,
      );
      if (!mounted) return;
      showAppToast(context, context.l10n.downloadStarted);
    } catch (e) {
      if (!mounted) return;
      showAppToast(context, context.l10n.lanzouError(e));
    }
  }

  /// ⋯ 菜单里的「修改简介」：列表项没有简介正文，先取一次再开弹窗。
  Future<void> _editFileDescFromMenu(LzFile file) async {
    final client = _activeClient();
    var desc = '';
    if (client != null) {
      try {
        desc = await client.fileDesc(file.id);
      } catch (_) {}
    }
    if (!mounted) return;
    await _editFileDesc(file, desc: desc);
  }

  /// 返回是否实际移动完成；属性页据此决定何时关闭。
  Future<bool> _moveSingleFile(LzFile file) async {
    final client = _activeClient();
    if (client == null) return false;
    final target = await showFolderPicker(
      context,
      client: client,
      purpose: FolderPickerPurpose.move,
      excludeIds: {file.id},
    );
    if (target == null || !mounted) return false;
    final sourceFolderId = _folderId;
    try {
      await _drive.mutations.moveFile(
        client,
        sourceFolderId: sourceFolderId,
        targetFolderId: target.folderId,
        fileId: file.id,
        origin: this,
      );
      // 局部刷新：被移走的条目原位淡出
      final ok = await _refreshInPlace(refreshFolders: true);
      if (!ok) await _reloadAfterChange();
      if (!mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.movedTo(1, target.name))),
      );
      return true;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return false;
    }
  }

  Future<void> _singleSetPasswd(LzFile file) async {
    final client = _activeClient();
    if (client == null) return;
    // 先取当前是否启用与密码，用于预填开关和输入框
    String currentPwd = '';
    try {
      final lookup = await runWithCancelableLoadingDialog<String>(
        context,
        text: context.l10n.resolving,
        action: (cancelToken) async {
          final info = await client.shareInfoOfFile(
            file.id,
            cancelToken: cancelToken,
          );
          return info.pwd;
        },
      );
      if (lookup.canceled) return;
      currentPwd = lookup.value ?? '';
    } catch (_) {
      // 取不到就按未启用处理
    }
    if (!mounted) return;
    final result = await showPasswordDialog(
      context,
      enabled: currentPwd.isNotEmpty,
      pwd: currentPwd,
      freeTier: _accounts.store.active?.isFreeTier ?? false,
    );
    if (result == null || !mounted) return;
    final pwd = result.enabled ? result.pwd : '';
    final parentId = _folderId;
    try {
      await _drive.mutations.updateFilePassword(
        client,
        parentId: parentId,
        fileId: file.id,
        password: pwd,
        origin: this,
      );
      if (!mounted) return;
      setState(() {
        _files = [
          for (final f in _files)
            f.id == file.id
                ? LzFile(
                    id: f.id,
                    name: f.name,
                    time: f.time,
                    size: f.size,
                    downs: f.downs,
                    hasPwd: pwd.isNotEmpty,
                    hasDes: f.hasDes,
                  )
                : f,
        ];
        _previewTarget = _validatedPreviewTarget();
      });
      _pulseItems(fileIds: {file.id});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            pwd.isEmpty
                ? context.l10n.passwordCleared
                : context.l10n.passwordSet,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
    }
  }

  void _onFolderColorsChanged() {
    unawaited(_loadFolderColors());
  }

  void _onPinnedFoldersChanged() {
    unawaited(_loadPinnedFolders());
  }

  /// 读取当前账号的文件夹颜色；账号在读取期间切换时丢弃旧结果。
  Future<void> _loadFolderColors() async {
    final uid = _accounts.store.activeUid ?? '';
    try {
      final colors = await _db.folderColors(uid);
      if (!mounted || (_accounts.store.activeUid ?? '') != uid) return;
      setState(() => _folderColors = Map.unmodifiable(colors));
    } catch (_) {
      // 本地读取失败时按跟随主题显示，不影响网盘目录本身。
    }
  }

  /// 读取当前账号加入快速访问的文件夹；账号在读取期间切换时丢弃旧结果。
  Future<void> _loadPinnedFolders() async {
    final uid = _accounts.store.activeUid ?? '';
    try {
      final pins = await _db.pins(uid);
      if (!mounted || (_accounts.store.activeUid ?? '') != uid) return;
      final next = <String>{for (final pin in pins) pin.ref};
      if (next.length == _pinnedFolderIds.length &&
          next.containsAll(_pinnedFolderIds)) {
        return;
      }
      setState(() => _pinnedFolderIds = Set.unmodifiable(next));
    } catch (_) {
      // 本地读取失败时只是不显示快速访问小标记，不影响目录本身。
    }
  }

  /// 打开颜色面板并把类型化结果写入本地库。
  Future<void> _changeFolderColor(LzFolder folder) async {
    final result = await showFolderColorPicker(
      context,
      selected: _folderColors[folder.id],
    );
    if (result == null || !mounted) return;
    final uid = _accounts.store.activeUid ?? '';
    if (uid.isEmpty) return;
    try {
      await _db.setFolderColor(
        account: uid,
        folderId: folder.id,
        color: result.preset,
      );
      if (!mounted) return;
      setState(() {
        final next = Map<String, FolderColorPreset>.of(_folderColors);
        if (result.preset == null) {
          next.remove(folder.id);
        } else {
          next[folder.id] = result.preset!;
        }
        _folderColors = Map.unmodifiable(next);
      });
    } catch (_) {
      if (mounted) showAppToast(context, context.l10n.folderColorSaveFailed);
    }
  }

  String _parentIdForFolder(String folderId) {
    if (folderId != _folderId) return _folderId;
    return _path.length >= 2 ? _path[_path.length - 2].id : '-1';
  }

  /// 文件夹改名 / 简介 / 密码变化后同步到列表、路径与缓存。
  void _applyFolderUpdate(
    String folderId, {
    String? name,
    String? desc,
    bool? hasPwd,
  }) {
    setState(() {
      _folders = [
        for (final folder in _folders)
          folder.id == folderId
              ? LzFolder(
                  id: folder.id,
                  name: name ?? folder.name,
                  desc: desc ?? folder.desc,
                  hasPwd: hasPwd ?? folder.hasPwd,
                )
              : folder,
      ];
      if (name != null) {
        _path = [
          for (final node in _path)
            node.id == folderId ? PathNode(id: node.id, name: name) : node,
        ];
      }
      _previewTarget = _validatedPreviewTarget();
    });
    _pulseItems(folderIds: {folderId});
  }

  /// 文件夹提取码：先取当前是否启用与密码，再弹开关 + 密码框。
  Future<void> _setFolderPasswd(LzFolder folder) async {
    final client = _activeClient();
    if (client == null) return;
    var currentPwd = '';
    try {
      final lookup = await runWithCancelableLoadingDialog<String>(
        context,
        text: context.l10n.resolving,
        action: (cancelToken) async {
          final info = await client.shareInfoOfFolder(
            folder.id,
            cancelToken: cancelToken,
          );
          return info.pwd;
        },
      );
      if (lookup.canceled) return;
      currentPwd = lookup.value ?? '';
    } catch (_) {
      // 取不到就按未启用处理
    }
    if (!mounted) return;
    final result = await showPasswordDialog(
      context,
      enabled: currentPwd.isNotEmpty,
      pwd: currentPwd,
      // 文件夹提取码可以到 12 位（文件仍限 2-6 位）
      maxLength: 12,
      freeTier: _accounts.store.active?.isFreeTier ?? false,
    );
    if (result == null || !mounted) return;
    final pwd = result.enabled ? result.pwd : '';
    final parentId = _parentIdForFolder(folder.id);
    try {
      await _drive.mutations.updateFolderPassword(
        client,
        parentId: parentId,
        folderId: folder.id,
        password: pwd,
        origin: this,
      );
      if (!mounted) return;
      _applyFolderUpdate(folder.id, hasPwd: pwd.isNotEmpty);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            pwd.isEmpty
                ? context.l10n.passwordCleared
                : context.l10n.passwordSet,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
    }
  }

  /// 重命名单个文件，成功后返回新名称给属性弹窗刷新。
  Future<String?> _renameFile(LzFile file) async {
    final client = _activeClient();
    if (client == null) return null;
    final freeTier = _accounts.store.active?.isFreeTier ?? false;
    final name = await showRenameDialog(
      context,
      initialName: file.name,
      kind: RenameTargetKind.file,
      // 普通账号改不了文件名（重命名接口只对会员开放），在弹窗正文里说明。
      supportingText: freeTier ? context.l10n.fileRenameMembershipHint : null,
      keyPrefix: 'drive-rename',
    );
    if (name == null || !mounted) return null;
    if (name == file.name) return name;
    final parentId = _folderId;
    try {
      await _drive.mutations.renameFile(
        client,
        parentId: parentId,
        fileId: file.id,
        name: name,
        origin: this,
      );
      if (!mounted) return null;
      setState(() {
        _files = [
          for (final f in _files)
            f.id == file.id
                ? LzFile(
                    id: f.id,
                    name: name,
                    time: f.time,
                    size: f.size,
                    downs: f.downs,
                    hasPwd: f.hasPwd,
                    hasDes: f.hasDes,
                  )
                : f,
        ];
        _previewTarget = _validatedPreviewTarget();
      });
      _pulseItems(fileIds: {file.id});
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.renamedItems(1))));
      return name;
    } catch (e) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return null;
    }
  }

  /// 修改单个文件简介，成功后返回新简介给属性弹窗刷新。
  Future<String?> _editFileDesc(LzFile file, {required String desc}) async {
    final client = _activeClient();
    if (client == null) return null;
    final newDesc = await showDialog<String>(
      context: context,
      builder: (_) => _EditDescDialog(initialDesc: desc),
    );
    if (newDesc == null || !mounted) return null;
    final parentId = _folderId;
    try {
      await _drive.mutations.updateFileDescription(
        client,
        parentId: parentId,
        fileId: file.id,
        description: newDesc,
        origin: this,
      );
      if (!mounted) return null;
      setState(() {
        _files = [
          for (final f in _files)
            f.id == file.id
                ? LzFile(
                    id: f.id,
                    name: f.name,
                    time: f.time,
                    size: f.size,
                    downs: f.downs,
                    hasPwd: f.hasPwd,
                    hasDes: true,
                  )
                : f,
        ];
        _previewTarget = _validatedPreviewTarget();
      });
      _pulseItems(fileIds: {file.id});
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.descUpdated)));
      return newDesc;
    } catch (e) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return null;
    }
  }

  /// 重命名单个文件夹，成功后返回新名称给属性弹窗刷新。
  Future<String?> _renameFolder(LzFolder folder) async {
    final client = _activeClient();
    if (client == null) return null;
    final name = await showRenameDialog(
      context,
      initialName: folder.name,
      kind: RenameTargetKind.folder,
      keyPrefix: 'drive-rename',
    );
    if (name == null || !mounted) return null;
    if (name == folder.name) return name;
    final parentId = _parentIdForFolder(folder.id);
    try {
      await _drive.mutations.renameFolder(
        client,
        parentId: parentId,
        folderId: folder.id,
        name: name,
        origin: this,
      );
      if (!mounted) return null;
      _applyFolderUpdate(folder.id, name: name);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.renamedItems(1))));
      return name;
    } catch (e) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return null;
    }
  }

  /// 修改单个文件夹简介，成功后返回新简介给属性弹窗刷新。
  Future<String?> _editFolderDesc(LzFolder folder) async {
    final client = _activeClient();
    if (client == null) return null;
    final desc = await showDialog<String>(
      context: context,
      builder: (_) => _EditDescDialog(initialDesc: folder.desc),
    );
    if (desc == null || !mounted) return null;
    final parentId = _parentIdForFolder(folder.id);
    try {
      await _drive.mutations.updateFolderDescription(
        client,
        parentId: parentId,
        folderId: folder.id,
        description: desc,
        origin: this,
      );
      if (!mounted) return null;
      _applyFolderUpdate(folder.id, desc: desc);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.descUpdated)));
      return desc;
    } catch (e) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return null;
    }
  }

  /// 点文件夹 ⋯：MD3E 弹出菜单
  /// （打开 / 属性 / 复制链接 / 提取码 / 重命名 / 修改简介 / 删除）。
  ///
  /// [buttonContext] 是那颗 ⋯ 按钮的 context（桌面端右键时是整行）——
  /// 菜单贴它下方右对齐弹出。
  Future<void> _folderMenu(
    LzFolder folder,
    BuildContext buttonContext, {
    Offset? pointerPosition,
  }) async {
    if (_selecting) {
      _toggleFolderSelection(folder.id);
      return;
    }
    final anchor = m3eMenuAnchorOf(buttonContext);
    if (anchor == null) return;
    final pinned = await _folderIsPinned(folder.id);
    if (!mounted) return;
    final _FolderMenuAction? action = await _showFolderActionMenu(
      context,
      anchor: anchor,
      pointerPosition: pointerPosition,
      pinned: pinned,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _FolderMenuAction.open:
        // 与点这个文件夹卡片一样：进目录（顺手记一条最近使用）
        await _openFolder(folder);
      case _FolderMenuAction.properties:
        await _showFolderProperties(folder);
      case _FolderMenuAction.toggleQuickAccess:
        await _toggleFolderQuickAccess(folder);
      case _FolderMenuAction.copyLink:
        await _copyFolderShareLink(folder);
      case _FolderMenuAction.changeColor:
        await _changeFolderColor(folder);
      case _FolderMenuAction.password:
        await _setFolderPasswd(folder);
      case _FolderMenuAction.rename:
        await _renameFolder(folder);
      case _FolderMenuAction.editDescription:
        await _editFolderDescFromMenu(folder);
      case _FolderMenuAction.delete:
        await _deleteFolder(folder);
    }
  }

  /// ⋯ 菜单 / 顶栏「目录属性」进入的文件夹属性弹窗。
  ///
  /// 从 ⋯ 菜单进来时说的就是这个文件夹本身，不用再给一个「打开」。
  Future<void> _showFolderProperties(LzFolder folder) async {
    if (_previewPaneVisible) {
      _selectPreviewTarget(_FolderPreviewTarget(folder));
      return;
    }
    await showAppSheet<void>(
      context,
      child: _FolderInfoSheet(folder: folder, page: this),
    );
  }

  /// ⋯ 菜单里的「修改简介」：列表项带的简介可能是截断过的，先取最新全文。
  Future<void> _editFolderDescFromMenu(LzFolder folder) async {
    final client = _activeClient();
    var desc = folder.desc;
    if (client != null) {
      try {
        final info = await client.shareInfoOfFolder(folder.id);
        if (info.desc.isNotEmpty) desc = info.desc;
      } catch (_) {}
    }
    if (!mounted) return;
    await _editFolderDesc(
      LzFolder(
        id: folder.id,
        name: folder.name,
        desc: desc,
        hasPwd: folder.hasPwd,
      ),
    );
  }

  /// 下载自己网盘里的文件（先换分享信息，再解析直链入队）。
  ///
  /// [share] 由属性弹窗传入：打开弹窗时为了收藏判定已经取过分享信息，
  /// 直接复用可以省掉 2 个请求。
  /// 解析分享信息 + 直链并入队。返回值给属性弹窗用：false = 没入队
  /// （解析失败 / 未登录），调用方据此把「解析中」状态恢复原状。
  Future<bool> _downloadOwnFile(
    LzFile file, {
    ShareInfo? share,
    CancelToken? cancelToken,
  }) async {
    final transfers = _transfers;
    final client = _activeClient();
    if (client == null) return false;
    final publicClient = ref.read(lanzouClientRegistryProvider).publicClient;
    final accountUid = _accounts.store.activeUid ?? '';
    try {
      final info =
          share ??
          await client.shareInfoOfFile(file.id, cancelToken: cancelToken);
      if (!mounted) return false;
      final direct = await publicClient.resolveFileShare(
        info.url,
        pwd: info.pwd,
        cancelToken: cancelToken,
      );
      transfers.addDownload(
        url: direct.url,
        name: direct.name.isEmpty ? file.name : direct.name,
        referer: info.url,
        pwd: info.pwd,
        via: publicClient,
        refId: '$accountUid:${file.id}',
      );
      if (!mounted) return true;
      // 属性弹窗不再关闭：反馈要走盖在弹窗之上的轻提示
      showAppToast(context, context.l10n.addedToQueue);
      return true;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return false;
      if (!mounted) return false;
      showAppToast(context, context.l10n.lanzouError(e));
      return false;
    }
  }

  Future<void> _copyShareLink(
    LzFile file, {
    ShareInfo? share,
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return;
    try {
      final info =
          share ??
          await client.shareInfoOfFile(file.id, cancelToken: cancelToken);
      if (!mounted) return;
      await copyText(
        context,
        info.pwd.isEmpty
            ? info.url
            : context.l10n.linkWithPassword(info.url, info.pwd),
        asToast: true,
      );
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return;
      if (!mounted) return;
      showAppToast(context, context.l10n.lanzouError(e));
    }
  }

  Future<void> _copyFolderShareLink(
    LzFolder folder, {
    ShareInfo? share,
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return;
    try {
      final info =
          share ??
          await client.shareInfoOfFolder(folder.id, cancelToken: cancelToken);
      if (!mounted) return;
      await copyText(
        context,
        info.pwd.isEmpty
            ? info.url
            : context.l10n.linkWithPassword(info.url, info.pwd),
        asToast: true,
      );
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return;
      if (!mounted) return;
      showAppToast(context, context.l10n.lanzouError(e));
    }
  }

  /// 解析文件的下载直链（与 [_downloadOwnFile] 同一套：先取分享信息，
  /// 再换出可直连下载的地址）。
  Future<String?> _resolveFileDirectLink(
    LzFile file, {
    ShareInfo? share,
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return null;
    final publicClient = ref.read(lanzouClientRegistryProvider).publicClient;
    final info =
        share ??
        await client.shareInfoOfFile(file.id, cancelToken: cancelToken);
    final direct = await publicClient.resolveFileShare(
      info.url,
      pwd: info.pwd,
      cancelToken: cancelToken,
    );
    return direct.url;
  }

  /// 复制下载直链。
  Future<void> _copyDirectLink(LzFile file, {ShareInfo? share}) async {
    CancelableLoadingResult<String?> resolved;
    try {
      resolved = await runWithCancelableLoadingDialog<String?>(
        context,
        text: context.l10n.resolving,
        action: (cancelToken) => _resolveFileDirectLink(
          file,
          share: share,
          cancelToken: cancelToken,
        ),
      );
    } catch (e) {
      if (mounted) showAppToast(context, context.l10n.lanzouError(e));
      return;
    }
    if (resolved.canceled) return;
    final url = resolved.value;
    if (!mounted || url == null) return;
    await copyText(context, url, asToast: true);
  }

  /// 用二维码显示下载直链。
  Future<void> _showDirectLinkQr(LzFile file, {ShareInfo? share}) async {
    CancelableLoadingResult<String?> resolved;
    try {
      resolved = await runWithCancelableLoadingDialog<String?>(
        context,
        text: context.l10n.resolving,
        action: (cancelToken) => _resolveFileDirectLink(
          file,
          share: share,
          cancelToken: cancelToken,
        ),
      );
    } catch (e) {
      if (mounted) showAppToast(context, context.l10n.lanzouError(e));
      return;
    }
    if (resolved.canceled) return;
    final url = resolved.value;
    if (!mounted || url == null) return;
    await _showQr(file.name, url, '');
  }

  /// 取消收藏（收藏表按分享链接去重，所以要先取回分享信息）。
  ///
  /// 返回是否成功：调用方（属性弹窗）要按结果回滚按钮的选中态。
  Future<bool> _unfavoriteFile(LzFile file, {CancelToken? cancelToken}) async {
    final client = _activeClient();
    if (client == null) return false;
    try {
      final info = await client.shareInfoOfFile(
        file.id,
        cancelToken: cancelToken,
      );
      await _db.removeFavorite(info.url);
      if (!mounted) return false;
      showAppToast(context, context.l10n.unfavorited);
      return true;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return false;
      if (!mounted) return false;
      showAppToast(context, context.l10n.lanzouError(e));
      return false;
    }
  }

  /// 取消收藏文件夹。
  Future<bool> _unfavoriteFolder(
    LzFolder folder, {
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return false;
    try {
      final info = await client.shareInfoOfFolder(
        folder.id,
        cancelToken: cancelToken,
      );
      await _db.removeFavorite(info.url);
      if (!mounted) return false;
      showAppToast(context, context.l10n.unfavorited);
      return true;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return false;
      if (!mounted) return false;
      showAppToast(context, context.l10n.lanzouError(e));
      return false;
    }
  }

  /// 收藏文件。返回是否成功，供属性弹窗按结果回滚选中态。
  Future<bool> _favoriteFile(LzFile file, {CancelToken? cancelToken}) async {
    final client = _activeClient();
    if (client == null) return false;
    try {
      final info = await client.shareInfoOfFile(
        file.id,
        cancelToken: cancelToken,
      );
      await _db.addFavorite(
        kind: 'shareFile',
        name: file.name,
        ref: info.url,
        pwd: info.pwd,
        size: file.size,
        fileTime: file.time,
        sharer: _accounts.store.active?.nickname ?? '',
        requiresPassword: info.pwd.isNotEmpty,
      );
      if (!mounted) return false;
      showAppToast(context, context.l10n.favorited);
      return true;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return false;
      if (!mounted) return false;
      showAppToast(context, context.l10n.lanzouError(e));
      return false;
    }
  }

  /// 收藏文件夹。返回是否成功，供属性弹窗按结果回滚选中态。
  Future<bool> _favoriteFolder(
    LzFolder folder, {
    CancelToken? cancelToken,
  }) async {
    final client = _activeClient();
    if (client == null) return false;
    try {
      final info = await client.shareInfoOfFolder(
        folder.id,
        cancelToken: cancelToken,
      );
      await _db.addFavorite(
        kind: 'shareFolder',
        name: folder.name,
        ref: info.url,
        pwd: info.pwd,
        sharer: _accounts.store.active?.nickname ?? '',
        requiresPassword: info.pwd.isNotEmpty,
      );
      if (!mounted) return false;
      await captureFavoriteFolderBaseline(context, info.url);
      if (!mounted) return true;
      showAppToast(context, context.l10n.favorited);
      return true;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) return false;
      if (!mounted) return false;
      showAppToast(context, context.l10n.lanzouError(e));
      return false;
    }
  }

  /// 返回是否实际删除完成；属性页据此决定何时关闭。
  Future<bool> _deleteFile(LzFile file) async {
    final l10n = context.l10n;
    if (!await _confirmDelete(l10n.deleteConfirmSingle(file.name))) {
      return false;
    }
    if (!mounted) return false;
    final client = _activeClient();
    if (client == null) return false;
    final parentId = _folderId;
    try {
      await _drive.mutations.deleteFile(
        client,
        parentId: parentId,
        fileId: file.id,
        origin: this,
      );
      if (!mounted) return true;
      await _removeItemsWithAnimation(fileIds: {file.id});
      return true;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return false;
    }
  }

  /// 返回是否实际删除完成；属性页据此决定何时关闭。
  Future<bool> _deleteFolder(LzFolder folder) async {
    final l10n = context.l10n;
    if (!await _confirmDelete(l10n.deleteConfirmSingle(folder.name))) {
      return false;
    }
    if (!mounted) return false;
    final client = _activeClient();
    if (client == null) return false;
    // 删的是当前所在目录：删除成功后这个目录已经不存在了，要退回上一级
    final deletingCurrent = folder.id == _folderId;
    final activeUid = _accounts.store.activeUid ?? '';
    final parentId = _parentIdForFolder(folder.id);
    try {
      await _drive.mutations.deleteFolder(
        client,
        parentId: parentId,
        folderId: folder.id,
        origin: this,
      );
      // 删除已经在服务端完成：即使页面随后被卸载，也要清理本地颜色。
      await _db.removeFolderColors(activeUid, [folder.id]);
      if (!mounted) return true;
      // 删除的目录如果固定在快速访问里，一并移除
      await _db.removePin(folder.id);
      if (deletingCurrent) {
        // 父目录与当前目录子树已由统一写入服务作废，退回时重新拉取。
        await _jumpTo(_path.length - 2);
        return true;
      }
      await _removeItemsWithAnimation(folderIds: {folder.id});
      return true;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.lanzouError(e))));
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _syncPreviewPaneTargetHighlight(notifyWidgets: false);
    // 发布当前目录：拖拽文件落下来时的确认条要显示"上传到 根目录/abc"
    _drive.location.value = DriveLocation(
      id: _folderId,
      path: [for (final node in _path) node.name].join('/'),
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _previewPaneFits =
            constraints.maxWidth.isFinite &&
            constraints.maxWidth >= kDrivePreviewPaneBreakpoint;
        return AnimatedBuilder(
          animation: Listenable.merge([
            _selAnim,
            _exitAnim,
            _cacheSettings.revision,
            _appearance.revision,
          ]),
          builder: (context, _) {
            final viewSettings = (
              gridView: _cacheSettings.gridView,
              floatingNavBar: _appearance.floatingNavBar,
              hideTopBar: _appearance.hideTopBar,
              hideBottomBar: _appearance.hideBottomBar,
            );
            final grid = viewSettings.gridView;
            final selectedCount =
                _selectedFiles.length + _selectedFolders.length;
            final headerHeight =
                MediaQuery.paddingOf(context).top +
                kToolbarHeight +
                kDrivePathBarHeight;
            // 底部被占住的高度（外壳底栏 / 系统导航栏），用来把 FAB 抬到它上面。
            // 必须在页面上下文里读：FAB 槽位的 MediaQuery 已经把底部内边距清掉了。
            final bottomObstruction = bottomObstructionHeight(context);
            // 悬浮胶囊只在外壳里有；独立页面按系统导航栏避让即可。
            final floatingNavInShell =
                inRootShell(context) && viewSettings.floatingNavBar;
            _schedulePreviewPaneMotionSync();
            return Scaffold(
              // 大屏外壳里的页面：背景交给外壳的圆角卡片
              backgroundColor: transparentPageBackground(context)
                  ? Colors.transparent
                  : null,
              // 键盘弹出时不压缩页面：搜索框在顶栏，页面由外层底栏 Scaffold
              // 压到键盘上沿即可（FAB 的留白见 floatingActionButton）
              resizeToAvoidBottomInset: false,
              body: Stack(
                children: [
                  // 小屏：正文区整体让开左右挖孔 / 侧边导航栏；顶栏（浮层）保持原样
                  BodySideInset(
                    child: _buildPaneLayout(
                      grid: grid,
                      hideTopBar: viewSettings.hideTopBar,
                      headerHeight: headerHeight,
                    ),
                  ),
                  // 顶栏浮层：与底栏共用收起进度，切换视图时会下滑出现
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: TopBarOverlay(
                      height: headerHeight,
                      background: topBarBackgroundColor(
                        context,
                        Theme.of(context).colorScheme,
                      ),
                      // 显式高度：带 bottom（路径栏）的 AppBar 需要有限高度约束
                      builder: (context) => SizedBox(
                        height: headerHeight,
                        child: _topBar(context),
                      ),
                    ),
                  ),
                  // 多选时只覆盖顶栏；路径栏保持可见，平时透明且不拦截点击
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: IgnorePointer(
                      ignoring: !_selecting,
                      child: Opacity(
                        opacity: _selAnim.value,
                        child: Material(
                          elevation: 0,
                          // 多选条需要独立不透明底：小屏跟随滚动渐变色，大屏
                          // 固定侧栏同色 surfaceContainer。
                          color: selectionBarBackgroundColor(
                            context,
                            Theme.of(context).colorScheme,
                          ),
                          // 显式高度：Stack 的 Positioned 不提供高度约束
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _scrollToTop,
                            child: SizedBox(
                              height:
                                  MediaQuery.paddingOf(context).top +
                                  kToolbarHeight,
                              child: _selectionAppBar(selectedCount),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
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
                            BatchAction(
                              icon: Icons.download_outlined,
                              label: context.l10n.download,
                              onPressed: _selectedFiles.isEmpty
                                  ? null
                                  : _batchDownload,
                            ),
                            BatchAction(
                              icon: Icons.copy,
                              label: context.l10n.copyLink,
                              onPressed: selectedCount == 0
                                  ? null
                                  : _batchCopyLinks,
                            ),
                            BatchAction(
                              icon: Icons.star_outline,
                              label: context.l10n.favorite,
                              onPressed: selectedCount == 0
                                  ? null
                                  : _batchFavorite,
                            ),
                            BatchAction(
                              icon: Icons.delete_outline,
                              label: context.l10n.delete,
                              onPressed: selectedCount == 0
                                  ? null
                                  : _deleteSelected,
                            ),
                            Builder(
                              builder: (BuildContext anchorContext) =>
                                  BatchAction(
                                    icon: Icons.more_horiz,
                                    label: context.l10n.more,
                                    onPressed: selectedCount == 0
                                        ? null
                                        : () => _batchMore(anchorContext),
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              floatingActionButton: AnimatedBuilder(
                animation: _previewPaneLayoutAnim,
                child: ValueListenableBuilder<double>(
                  valueListenable: _navigation.barsHide,
                  builder: (context, hide, child) {
                    // 只跟随“底栏收起”设置：底栏跟随滚动时 FAB 也同步下滑，
                    // 多选等程序化隐藏则用补间动画，方向统一为上滑显示、下滑消失。
                    final follow = viewSettings.hideBottomBar
                        ? hide.clamp(0.0, 1.0)
                        : 0.0;
                    return ValueListenableBuilder<bool>(
                      valueListenable: _keyboardUp,
                      builder: (context, keyboardUp, _) {
                        // 悬浮底栏留白：键盘弹出时底栏沉在键盘下方、屏幕上看不见，
                        // 此时页面已被外层 Scaffold 压到键盘上沿，FAB 停在键盘上方即可，
                        // 不能再叠加底栏高度，否则会高出约一个底栏的距离。
                        // 普通底栏同理：外壳开了 extendBody 后，FAB 按系统手势区
                        // 算出来的位置会落到底栏下面，这里按底栏总高度把它抬回去。
                        // 悬浮样式的胶囊自带上下留白（16 / 12），减 20 后落在胶囊上沿之上。
                        final lift = keyboardUp
                            ? 0.0
                            : math.max(
                                0.0,
                                floatingNavInShell
                                    ? bottomObstruction - 20.0
                                    : bottomObstruction,
                              );
                        return AnimatedPadding(
                          padding: EdgeInsets.only(bottom: lift),
                          duration: _anim,
                          curve: Curves.easeOutCubic,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: _selecting ? 1.0 : 0.0),
                            duration: _anim,
                            curve: Curves.easeOutCubic,
                            builder: (context, selecting, child) {
                              // 搜索展开键盘时直接收起：FAB 浮到键盘上方没什么用，
                              // 还会挡住列表内容
                              final t = math.max(
                                math.max(selecting, follow),
                                keyboardUp ? 1.0 : 0.0,
                              );
                              return IgnorePointer(
                                ignoring: t > 0.85,
                                child: Opacity(
                                  opacity: (1 - t).clamp(0.0, 1.0),
                                  child: Transform.translate(
                                    offset: Offset(0, 150 * t),
                                    child: child,
                                  ),
                                ),
                              );
                            },
                            child: Builder(
                              builder: (BuildContext anchorContext) =>
                                  FloatingActionButton.extended(
                                    onPressed: () =>
                                        _showAddMenu(anchorContext),
                                    icon: const Icon(Icons.add),
                                    label: Text(context.l10n.add),
                                  ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                builder: (BuildContext context, Widget? child) => Padding(
                  padding: EdgeInsets.only(
                    right:
                        _previewPaneListReservation *
                        _previewPaneLayoutProgress,
                  ),
                  child: child,
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 双窗格时左侧列表和右侧属性各占一张 16dp 圆角卡片；关闭窗格后列表
  /// 恢复原来的整页表面。右侧子树始终保留，因此只是因宽度不足自动隐藏时，
  /// 已选中的属性和加载结果都能在恢复宽度后继续显示。
  Widget _buildPaneLayout({
    required bool grid,
    required bool hideTopBar,
    required double headerHeight,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final body = _buildBody(grid, hideTopBar);
    final previewContent = _buildPreviewPane(headerHeight);
    return AnimatedBuilder(
      animation: Listenable.merge([_previewPaneAnim, _previewPaneLayoutAnim]),
      builder: (BuildContext context, _) {
        final layoutProgress = _previewPaneLayoutProgress;
        final paneProgress = _previewPaneReveal;
        final listFramed = layoutProgress > 0;
        final previewFramed = paneProgress > 0;
        final surfaceProgress = math.max(layoutProgress, paneProgress);
        final reservation = _previewPaneListReservation * layoutProgress;
        return ColoredBox(
          color: Color.lerp(
            Colors.transparent,
            scheme.surfaceContainer,
            surfaceProgress,
          )!,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                right: reservation,
                top: 0,
                bottom: 0,
                child: _DrivePaneSurface(
                  key: const ValueKey('drive-list-pane-surface'),
                  hide: _navigation.topBarHide,
                  hideTopBar: hideTopBar,
                  headerHeight: headerHeight,
                  framed: listFramed,
                  backgroundKey: const ValueKey('drive-list-pane'),
                  child: body,
                ),
              ),
              Positioned(
                right: -kDrivePreviewPaneWidth * (1 - paneProgress),
                bottom: 0,
                top: 0,
                width: kDrivePreviewPaneWidth,
                child: Offstage(
                  offstage: !previewFramed,
                  child: TickerMode(
                    enabled: previewFramed,
                    child: _DrivePaneSurface(
                      key: const ValueKey('drive-preview-pane'),
                      hide: _navigation.topBarHide,
                      hideTopBar: hideTopBar,
                      headerHeight: headerHeight,
                      framed: previewFramed,
                      backgroundKey: const ValueKey('drive-preview-pane-card'),
                      child: previewContent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 顶栏（含路径栏）：作为浮层显示，与底栏共用收起进度。
  Widget _topBar(BuildContext context) {
    // 点顶栏空白处回到列表顶部（子级按钮 / 路径胶囊自行响应，不会误触）
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _scrollToTop,
      child: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        // 搜索时关闭按钮放左侧（与收藏页一致），否则是返回按钮
        leading: _searching
            ? IconButton(
                tooltip: context.l10n.closeSearch,
                icon: const Icon(Icons.close),
                onPressed: _closeSearch,
              )
            : ((ModalRoute.of(context)?.isFirst ?? true)
                  ? null
                  : const AppBarBackButton()),
        // 标题 ↔ 搜索框带显示 / 隐藏动画，不要直接闪出来
        title: AppBarSearchSwitcher(
          searching: _searching,
          title: Text(context.l10n.tabDrive),
          searchField: TextField(
            contextMenuBuilder: m3eEditableTextContextMenuBuilder,
            controller: _searchController,
            autofocus: true,
            decoration: InputDecoration(
              hintText: context.l10n.searchCurrentFolder,
              border: InputBorder.none,
            ),
            onChanged: _setFilter,
          ),
        ),
        actions: _searching
            ? [SearchOptionsButton(settings: _searchSettings)]
            : [
                AppBarIconAction(
                  tooltip: context.l10n.search,
                  icon: Icons.search,
                  onPressed: () => setState(() => _searching = true),
                ),
                Builder(
                  builder: (BuildContext anchorContext) => AppBarIconAction(
                    tooltip: context.l10n.menu,
                    icon: Icons.more_vert,
                    onPressed: () => _showDriveMenu(anchorContext),
                  ),
                ),
              ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(kDrivePathBarHeight),
          // 多选期间禁用路径切换，但路径栏保持可见；
          // bottom 拿到的是无界高度，必须自己声明固定高度，否则会把工具栏挤成 0
          child: SizedBox(height: kDrivePathBarHeight, child: _pathBar()),
        ),
      ),
    );
  }

  /// 顶栏不参与列表布局，列表顶部留出等高占位。
  Widget _buildBody(bool grid, bool hideTopBar) {
    final headerInset =
        MediaQuery.of(context).padding.top +
        kToolbarHeight +
        kDrivePathBarHeight;
    return ScrollTint(
      hideDistance: headerInset,
      readBarsHidden: () => _navigation.topBarHide.value,
      onBarsHidden: hideTopBar
          ? (value) {
              if (_suppressTopBarScrollWhileRestoring) return;
              _navigation.setTopBarHideFromScroll(value);
            }
          : null,
      // 列表快速滑动条（可拖拽）
      child: FastScrollbar(
        controller: _scroll,
        // 顶栏 + 路径栏是浮层：滑块从它们下方开始，底部让开底栏 / FAB 区域
        padding: EdgeInsets.only(
          top: headerInset,
          bottom: shellBottomBarInset(context),
        ),
        // MD3E 下拉刷新（overlay 版）：内容位移仍归滚动 physics（iOS 橡皮筋
        // 原样保留），指示器固定在上边缘、只读滚动通知算进度，两者互不叠加，
        // 所以不会再出现「小球 + 一层回弹留白」。
        child: M3ePullToRefresh(
          onRefresh: _reloadAfterChange,
          // 页面自己在加载（居中转圈）时不响应下拉刷新，避免两个指示同时出现
          enabled: !_loading,
          // 顶栏 / 路径栏是浮层：指示器从它们下缘下方留一点空出现
          // （overlay 不参与列表布局，不会顶列表）。
          edgeOffset: headerInset + 16,
          // 小球在拖动过程中的滑动行程：128 比默认 70 长，拉的时候能跟着走一段，
          // 不会一露头就停住。
          indicatorHeight: 128,
          semanticsLabel: MaterialLocalizations.of(context)
              .refreshIndicatorSemanticLabel,
          // 列表尺寸一变化（进页面、补页、窗口大小变化）就重新评估要不要补页：
          // 这条触发不依赖「下一帧还会不会有帧」，界面静止时也能自己补齐，
          // 否则内容不满一屏时「已经到底了」要等用户滑一下才出现。
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              if (notification.metrics.hasContentDimensions) {
                _fillViewportIfNeeded();
              }
              return false;
            },
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                // 顶栏 / 路径栏是浮层：列表顶部留出等高占位，内容不从它下面穿过。
                // （下拉刷新的 overlay 只是浮在上面，不替列表让位。）
                SliverToBoxAdapter(child: SizedBox(height: headerInset)),
                // 目录切换时内容整体淡出（顶栏与路径栏不受影响）
                ..._contentSlivers(grid).map(
                  (sliver) => SliverFadeTransition(
                    opacity: _contentFade,
                    sliver: sliver,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pathBar() {
    final grid = _cacheSettings.gridView;
    final compact = MediaQuery.sizeOf(context).width < kLargeLayoutBreakpoint;
    return Padding(
      // 与 AppBar actions 共用末尾 4dp 留白：M3eIconButton 的 40dp 容器在
      // 48dp 槽位中已有 4dp 内缩，补上后视觉右缘同为 8dp，48dp 槽位也上下对齐。
      padding: const EdgeInsetsDirectional.only(end: kAppBarActionsEndPadding),
      child: Row(
        children: [
          Expanded(
            child: IgnorePointer(
              // 多选期间只禁路径跳转，排序 / 视图仍可使用。
              ignoring: _selecting,
              child: PathBar(
                // 胶囊内部统一 12dp；路径栏起始只留 4dp，
                // 使「根目录」文字与 AppBar 标题默认的 16dp 起点对齐。
                leadingPadding: 4,
                segments: [
                  PathSegment(id: '-1', label: context.l10n.root),
                  for (final node in _path)
                    PathSegment(id: node.id, label: node.name),
                ],
                // 点当前目录 = 刷新；点上一级 = 返回该目录
                onTap: (index) => index == _path.length
                    ? _reloadAfterChange()
                    : _jumpTo(index - 1, supersede: true, animateCached: true),
              ),
            ),
          ),
          if (!compact) const SizedBox(width: 4),
          Builder(
            builder: (BuildContext anchorContext) => M3eIconButton(
              tooltip: context.l10n.sort,
              icon: Icons.sort,
              onPressed: () => _showSortMenu(anchorContext),
            ),
          ),
          if (compact) ...[
            Builder(
              builder: (BuildContext anchorContext) => M3eIconButton(
                tooltip: context.l10n.viewMode,
                icon: grid ? Icons.grid_view : Icons.view_list,
                onPressed: () => _showViewMenu(anchorContext),
              ),
            ),
          ] else ...[
            const SizedBox(width: 4),
            SizedBox(
              // 两个 48dp 按钮 + 连接组固定 2dp 间隙。
              width: 98,
              child: M3eConnectedButtonGroup<String>(
                values: const ['list', 'grid'],
                selected: grid ? 'grid' : 'list',
                onSelected: (value) =>
                    _cacheSettings.setGridView(value == 'grid'),
                semanticLabelOf: (value) => value == 'grid'
                    ? context.l10n.gridView
                    : context.l10n.listView,
                iconOf: (value) => Tooltip(
                  message: value == 'grid'
                      ? context.l10n.gridView
                      : context.l10n.listView,
                  child: Icon(
                    value == 'grid' ? Icons.grid_view : Icons.view_list,
                  ),
                ),
                expand: true,
                semanticLabel: context.l10n.layout,
              ),
            ),
          ],
          if (_previewPaneFits) ...[
            const SizedBox(width: 4),
            M3eIconButton(
              key: const ValueKey('drive-preview-pane-toggle'),
              tooltip: _previewPaneVisible
                  ? context.l10n.hidePreviewPane
                  : context.l10n.showPreviewPane,
              icon: Icons.thumbnail_bar,
              selected: _previewPaneVisible,
              containerColor: _previewPaneVisible
                  ? Theme.of(context).colorScheme.secondary
                  : Theme.of(context).colorScheme.secondaryContainer,
              iconColor: _previewPaneVisible
                  ? Theme.of(context).colorScheme.onSecondary
                  : Theme.of(context).colorScheme.onSecondaryContainer,
              onPressed: () => unawaited(_togglePreviewPane()),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewPane(double headerHeight) {
    final target = _previewTarget;
    final safeBottom = bottomObstructionHeight(context);
    final emptyBottom = safeBottom + 24;
    final Widget property = switch (target) {
      _FilePreviewTarget() => KeyedSubtree(
        key: ValueKey('drive-preview-file-${target.file.id}'),
        child: _FileInfoSheet(file: target.file, page: this, embedded: true),
      ),
      _FolderPreviewTarget() => KeyedSubtree(
        key: ValueKey('drive-preview-folder-${target.folder.id}'),
        child: _FolderInfoSheet(
          folder: target.folder,
          page: this,
          embedded: true,
        ),
      ),
      null => const SizedBox.shrink(),
    };
    final contentKey = switch (target) {
      _FilePreviewTarget() => 'file-${target.file.id}',
      _FolderPreviewTarget() => 'folder-${target.folder.id}',
      null => 'empty',
    };
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 预览窗格内容从顶栏下沿开始：空态保留 8dp；信息卡自身顶边距 4dp，
        // 这里再留 12dp，使卡片顶部到窗格上沿的可见留白同为 16dp，与左右一致。
        final topGap = target == null ? 8.0 : 12.0;
        final viewportRest = math.max(
          0.0,
          constraints.maxHeight - headerHeight - topGap,
        );
        final content = target == null
            ? SizedBox(
                height: viewportRest,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, emptyBottom),
                  child: EmptyHint(
                    icon: Icons.document_search,
                    text: context.l10n.previewPaneEmpty,
                  ),
                ),
              )
            : Padding(
                key: const ValueKey('drive-preview-property-bottom-safe-area'),
                padding: EdgeInsets.only(bottom: safeBottom),
                child: property,
              );
        return FastScrollbar(
          controller: _previewScroll,
          padding: EdgeInsets.only(top: headerHeight),
          child: CustomScrollView(
            controller: _previewScroll,
            slivers: [
              // 与左侧列表一致：内容从顶栏下沿开始，滚动后可以进入顶栏区域。
              SliverToBoxAdapter(
                child: SizedBox(height: headerHeight + topGap),
              ),
              SliverToBoxAdapter(
                child: PageTransitionSwitcher(
                  key: ValueKey('drive-preview-switcher-$_previewPaneSession'),
                  duration: _animationsEnabled
                      ? kTopLevelTransitionDuration
                      : Duration.zero,
                  reverse: false,
                  transitionBuilder: topLevelTransitionBuilder,
                  layoutBuilder: (List<Widget> entries) =>
                      Stack(alignment: Alignment.topCenter, children: entries),
                  child: KeyedSubtree(
                    key: ValueKey('drive-preview-content-$contentKey'),
                    child: content,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 顶栏与路径栏之外的剩余 slivers，按加载状态切换。
  List<Widget> _contentSlivers(bool grid) {
    // 底栏盖在正文上方（extendBody）时，各种占满高度的空状态
    // 要靠这份留白保持在可见区域居中，而不是被底栏压住。
    final cover = shellBottomBarInset(context);
    if (_loading) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: cover),
            child: const Center(child: M3eLoadingIndicator()),
          ),
        ),
      ];
    }
    if (_error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: cover),
            child: FadeIn(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.cloud_off,
                        size: 40,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        context.l10n.loadFailed(_error!),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => _load(force: true),
                        child: Text(context.l10n.retry),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ];
    }
    final folders = _visibleFolders;
    final files = _visibleFiles;
    if (folders.isEmpty && files.isEmpty && !_loadingMore) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: cover),
            child: _EmptyFolderView(
              filter: _filter,
              searchIncomplete: _filter.isNotEmpty && _hasMore,
            ),
          ),
        ),
      ];
    }
    final showFolders = _filter.isEmpty || folders.isNotEmpty;
    final animate = _animationsEnabled;
    final folderCount = showFolders ? folders.length : 0;
    final listItemCount = folderCount + files.length;
    return [
      if (grid && showFolders && folders.isNotEmpty)
        SliverPadding(
          // 网格与列表共用普通页的 16dp 可见留白。
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 150,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.86,
            ),
            itemCount: folders.length,
            itemBuilder: (context, index) => _folderItem(
              folders[index],
              index,
              itemCount: _enterItemCount,
              grid: true,
              animate: animate,
            ),
          ),
        ),
      if (grid && files.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 150,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.86,
            ),
            itemCount: files.length,
            itemBuilder: (context, index) => _fileItem(
              files[index],
              folderCount + index,
              itemCount: _enterItemCount,
              grid: true,
              animate: animate,
            ),
          ),
        ),
      if (!grid && listItemCount > 0)
        SliverPadding(
          // 列表组自身不再叠加外边距，页面容器直接给 16dp。
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          // 列表视图始终单列：多栏浏览由显式网格模式承担，避免用户选了
          // 列表却在大窗口里被自动改成多列按钮卡片；其他页面仍按各自的
          // SegmentedSliverList(adaptive: true) 自适应多列。
          sliver: SegmentedSliverList(
            itemCount: listItemCount,
            isSelected: (int index) => index < folderCount
                ? _selectedFolders.contains(folders[index].id)
                : _selectedFiles.contains(files[index - folderCount].id),
            // 背景外框由 SegmentedSliverList 绘制，入场动画必须包在外框之外，
            // 否则内容在渐显时列表底色会先整块出现。
            itemWrapperBuilder: (context, index, itemBox) {
              final isFolder = index < folderCount;
              final itemKey = isFolder
                  ? ValueKey('$_folderId-f-${folders[index].id}')
                  : ValueKey('$_folderId-l-${files[index - folderCount].id}');
              final appearing = isFolder
                  ? _appearingFolders.contains(folders[index].id)
                  : _appearingFiles.contains(files[index - folderCount].id);
              return _AnimatedListItem(
                key: itemKey,
                index: index,
                itemCount: _enterItemCount,
                enter: _enterAnim,
                enabled: animate,
                appearing: appearing,
                child: itemBox,
              );
            },
            itemBuilder: (BuildContext context, int index) =>
                index < folderCount
                ? _folderItem(
                    folders[index],
                    index,
                    itemCount: _enterItemCount,
                    grid: false,
                    animate: animate,
                  )
                : _fileItem(
                    files[index - folderCount],
                    index,
                    itemCount: _enterItemCount,
                    grid: false,
                    animate: animate,
                  ),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          // 底栏让位统一由 shellBottomBarInset 负责；这里额外给悬浮的
          // 「添加」FAB 让位（FAB 高 56、距底栏上沿 16），
          // 否则滚到底时最后一行会被它压住
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 72),
          child: Center(
            // 失败后的自动重试还在排队时继续显示转圈：马上会再试一次，
            // 闪一下「重试」反而像是让用户去点
            child: (_filter.isNotEmpty && (_hasMore || _loadingMore))
                ? Text(
                    context.l10n.searchIncomplete,
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                : (_loadingMore ||
                      (_loadFailed && _hasMore && _autoRetriesLeft > 0))
                ? const M3eCircularProgressIndicator(size: 24, strokeWidth: 3)
                // 还有下一页但拉取失败：给一个手动重试入口，别只留空白
                : (_loadFailed && _hasMore
                      ? TextButton(
                          onPressed: () => _loadMore(),
                          child: Text(context.l10n.retry),
                        )
                      : Text(
                          _hasMore
                              ? ''
                              : (_filter.isEmpty
                                    ? context.l10n.reachedEnd
                                    : context.l10n.filterResult),
                          style: Theme.of(context).textTheme.bodySmall,
                        )),
          ),
        ),
      ),
      // 底栏盖在正文上方（extendBody）时，补足列表末尾留白
      SliverToBoxAdapter(child: SizedBox(height: shellBottomBarInset(context))),
    ];
  }

  /// 单个文件夹条目的动画包装（共享错峰控制器 + 局部刷新动画）。
  Widget _folderItem(
    LzFolder folder,
    int index, {
    required int itemCount,
    required bool grid,
    required bool animate,
  }) {
    final previewed =
        _previewPaneTargetHighlighted &&
        _previewTarget is _FolderPreviewTarget &&
        _previewTarget!.id == folder.id;
    final selected = _selectedFolders.contains(folder.id);
    final highlighted = selected || previewed;
    final colorPreset = _folderColors[folder.id];
    final quickAccess = _pinnedFolderIds.contains(folder.id);
    final removing = _removingFolders.contains(folder.id);
    final pulsing = _pulsingFolders.contains(folder.id);
    if (grid) {
      // 网格卡片本身就是完整背景，直接由 _AnimatedListItem 包裹。
      return _AnimatedListItem(
        key: ValueKey('$_folderId-f-${folder.id}'),
        index: index,
        itemCount: itemCount,
        enter: _enterAnim,
        enabled: animate,
        removing: removing,
        appearing: _appearingFolders.contains(folder.id),
        pulsing: pulsing,
        pulsePadding: const EdgeInsets.all(4),
        pulseRadius: 18,
        child: _FolderTile(
          folder: folder,
          colorPreset: colorPreset,
          quickAccess: quickAccess,
          selected: selected,
          previewed: previewed,
          selecting: _selecting,
          onTap: () => _openFolder(folder),
          onMenu: (buttonContext, {pointerPosition}) => _folderMenu(
            folder,
            buttonContext,
            pointerPosition: pointerPosition,
          ),
          onLongPress: () => _enterSelection(folderId: folder.id),
        ),
      );
    }
    // 列表模式的背景外框由 SegmentedSliverList 绘制，入场 / 新增动画由
    // itemWrapperBuilder 包在外框之外；移除与高亮继续交给 Md3ListItem。
    return Semantics(
      selected: highlighted ? true : null,
      child: _FolderRow(
        folder: folder,
        colorPreset: colorPreset,
        quickAccess: quickAccess,
        selected: selected,
        previewed: previewed,
        selecting: _selecting,
        removing: removing,
        pulse: pulsing ? 1 : 0,
        onTap: () => _openFolder(folder),
        onMenu: (buttonContext, {pointerPosition}) => _folderMenu(
          folder,
          buttonContext,
          pointerPosition: pointerPosition,
        ),
        onLongPress: () => _enterSelection(folderId: folder.id),
      ),
    );
  }

  /// 单个文件条目的动画包装。
  Widget _fileItem(
    LzFile file,
    int index, {
    required int itemCount,
    required bool grid,
    required bool animate,
  }) {
    final previewed =
        _previewPaneTargetHighlighted &&
        _previewTarget is _FilePreviewTarget &&
        _previewTarget!.id == file.id;
    final selected = _selectedFiles.contains(file.id);
    final highlighted = selected || previewed;
    final downloadKey = driveDownloadKey(
      _accounts.store.activeUid ?? '',
      file.id,
    );
    final removing = _removingFiles.contains(file.id);
    final pulsing = _pulsingFiles.contains(file.id);
    if (grid) {
      return _AnimatedListItem(
        key: ValueKey('$_folderId-l-${file.id}'),
        index: index,
        itemCount: itemCount,
        enter: _enterAnim,
        enabled: animate,
        removing: removing,
        appearing: _appearingFiles.contains(file.id),
        pulsing: pulsing,
        pulsePadding: const EdgeInsets.all(4),
        pulseRadius: 18,
        child: _FileTile(
          file: file,
          downloadKey: downloadKey,
          selected: selected,
          previewed: previewed,
          selecting: _selecting,
          onTap: () => _fileActions(file),
          onMenu: (buttonContext, {pointerPosition}) =>
              _fileMenu(file, buttonContext, pointerPosition: pointerPosition),
          onLongPress: () => _enterSelection(fileId: file.id),
        ),
      );
    }
    return Semantics(
      selected: highlighted ? true : null,
      child: _FileRow(
        file: file,
        downloadKey: downloadKey,
        selected: selected,
        previewed: previewed,
        selecting: _selecting,
        removing: removing,
        pulse: pulsing ? 1 : 0,
        onTap: () => _fileActions(file),
        onMenu: (buttonContext, {pointerPosition}) =>
            _fileMenu(file, buttonContext, pointerPosition: pointerPosition),
        onLongPress: () => _enterSelection(fileId: file.id),
      ),
    );
  }
}

/// 一块独立的网盘窗格：卡片底和内容共用同一个圆角与顶边位置。
///
/// 顶栏可收起时卡片顶边与内容裁剪一起上移；左侧列表仍按原滚动偏移
/// 从顶栏下穿过，因此双窗格不会改变原来的滚动收起行为。
class _DrivePaneSurface extends StatelessWidget {
  const _DrivePaneSurface({
    super.key,
    required this.hide,
    required this.hideTopBar,
    required this.headerHeight,
    required this.framed,
    required this.backgroundKey,
    required this.child,
  });

  final ValueListenable<double> hide;
  final bool hideTopBar;
  final double headerHeight;
  final bool framed;
  final Key backgroundKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: hide,
      child: child,
      builder: (BuildContext context, double value, Widget? child) {
        final t = hideTopBar ? value.clamp(0.0, 1.0) : 0.0;
        final top = framed ? headerHeight * (1 - t) : 0.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: top,
              bottom: 0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(framed ? 16 : 0),
                child: ColoredBox(
                  key: backgroundKey,
                  color: framed
                      ? Theme.of(context).scaffoldBackgroundColor
                      : Colors.transparent,
                ),
              ),
            ),
            Positioned.fill(
              child: ClipPath(
                clipper: _DrivePaneContentClipper(top: top, rounded: framed),
                child: child!,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DrivePaneContentClipper extends CustomClipper<Path> {
  const _DrivePaneContentClipper({required this.top, required this.rounded});

  final double top;
  final bool rounded;

  @override
  Path getClip(Size size) {
    final clippedTop = top.clamp(0.0, size.height).toDouble();
    final rect = Rect.fromLTRB(0, clippedTop, size.width, size.height);
    if (!rounded) return Path()..addRect(rect);
    return Path()
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(16)));
  }

  @override
  bool shouldReclip(_DrivePaneContentClipper oldClipper) =>
      oldClipper.top != top || oldClipper.rounded != rounded;
}

/// 列表项动画：
/// - [enter] 目录加载后的错峰出现（整张列表共享一个控制器，
///   滑到新构建的条目时只会读到当前进度，不会重播动画）；
/// - [appearing] 局部刷新新增条目的淡入；
/// - [removing] 网格卡片移除前的淡出与缩小；
/// - [pulsing] 网格卡片修改描述/密码后的高亮闪烁。
///
/// 列表模式的移除收起与高亮由行内的 Md3ListItem 自己处理。
class _AnimatedListItem extends StatelessWidget {
  const _AnimatedListItem({
    super.key,
    required this.index,
    required this.itemCount,
    required this.enter,
    required this.enabled,
    required this.child,
    this.appearing = false,
    this.removing = false,
    this.pulsing = false,
    this.pulsePadding = EdgeInsets.zero,
    this.pulseRadius = 18,
  });

  final int index;
  final int itemCount;

  /// 目录进入动画的共享进度（0..1，动画结束后为 1）。
  final Animation<double> enter;
  final bool enabled;
  final Widget child;
  final bool appearing;
  final bool removing;
  final bool pulsing;

  /// 与条目真实 Material / Card 可点区域一致的高亮内缩。
  final EdgeInsetsGeometry pulsePadding;

  /// 与条目正在使用的 Material 外形一致。
  final double pulseRadius;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    // 系统要求少动效：出现 / 消失 / 高亮都直接到位，不做淡入淡出
    if (reduceMotionOf(context)) return child;
    var item = child;

    if (removing) {
      item = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInCubic,
        builder: (context, t, child) => Opacity(
          opacity: (1 - t).clamp(0.0, 1.0),
          child: Transform.scale(scale: 1 - 0.06 * t, child: child),
        ),
        child: item,
      );
    } else if (appearing) {
      item = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(
          opacity: t,
          child: Transform.scale(scale: 0.94 + 0.06 * t, child: child),
        ),
        child: item,
      );
    }

    if (pulsing) {
      final scheme = Theme.of(context).colorScheme;
      item = TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: 0),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOut,
        builder: (context, t, child) => Stack(
          children: [
            child!,
            Positioned.fill(
              child: IgnorePointer(
                child: Padding(
                  padding: pulsePadding,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.16 * t),
                      borderRadius: BorderRadius.circular(pulseRadius),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: item,
      );
    }

    if (removing || appearing) return item;
    // 共享错峰出现：动画结束后进度恒为 1，之后滑动出来的条目直接显示。
    return AnimatedBuilder(
      animation: enter,
      child: item,
      builder: (context, child) {
        final count = math.max(1, itemCount);
        final step = math.min(
          _driveEnterStepMs,
          (_driveEnterDurationMs - _driveEnterItemDurationMs) /
              math.max(1, count - 1),
        );
        final delay = index.clamp(0, count - 1) * step;
        final progress =
            ((enter.value * _driveEnterDurationMs - delay) /
                    _driveEnterItemDurationMs)
                .clamp(0.0, 1.0);
        final t = Curves.easeOutCubic.transform(progress);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

/// 空目录 / 无匹配结果：整块居中显示并带显隐渐变。
class _EmptyFolderView extends StatelessWidget {
  const _EmptyFolderView({
    required this.filter,
    required this.searchIncomplete,
  });

  final String filter;
  final bool searchIncomplete;

  @override
  Widget build(BuildContext context) {
    final hint = EmptyHint(
      icon: Icons.folder_open,
      text: filter.isEmpty
          ? context.l10n.emptyFolder
          : context.l10n.noMatchContent(filter),
    );
    if (!searchIncomplete) return hint;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          hint,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              context.l10n.searchIncomplete,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一次目录拉取的结果。
class _Listing {
  const _Listing({
    required this.folders,
    required this.files,
    required this.path,
    required this.page,
    required this.hasMore,
    required this.canceled,
  });

  final List<LzFolder> folders;
  final List<LzFile> files;
  final List<PathNode> path;
  final int page;
  final bool hasMore;
  final bool canceled;
}

/// 文件夹状态小标记：快速访问 Keep 与密码锁并排显示，没有标记时不占位。
class _FolderStatusBadges extends StatelessWidget {
  const _FolderStatusBadges({
    required this.quickAccess,
    required this.hasPassword,
    required this.iconSize,
  });

  final bool quickAccess;
  final bool hasPassword;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (quickAccess)
          Icon(
            Icons.keep,
            size: iconSize,
            color: scheme.onSurfaceVariant,
            semanticLabel: l10n.quickAccess,
          ),
        if (quickAccess && hasPassword) const SizedBox(width: 4),
        if (hasPassword)
          Icon(
            Icons.lock_outline,
            size: iconSize,
            color: scheme.onSurfaceVariant,
            semanticLabel: l10n.accessPasswordSet,
          ),
      ],
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.folder,
    required this.colorPreset,
    required this.quickAccess,
    required this.selected,
    required this.previewed,
    required this.selecting,
    required this.onTap,
    required this.onMenu,
    required this.onLongPress,
  });

  final LzFolder folder;
  final FolderColorPreset? colorPreset;
  final bool quickAccess;
  final bool selected;

  /// 单条预览目标：用与悬停相同的轻量色层，不显示多选的勾选图标。
  final bool previewed;

  /// 多选期间隐藏行内 ⋯ 菜单（和收藏 / 传输页一致），避免误触。
  final bool selecting;
  final VoidCallback onTap;

  /// ⋯（或鼠标右键）触发；鼠标右键时额外带上全局坐标。
  final void Function(BuildContext buttonContext, {Offset? pointerPosition})
  onMenu;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final titleSemanticsLabel = joinSemanticParts([
      folder.name,
      folderSemanticsLabel(l10n, colorPreset),
    ]);
    final previewColor = Color.alphaBlend(
      scheme.onSurfaceVariant.withValues(alpha: 0.08),
      scheme.surfaceContainerLow,
    );
    return M3ePressMotion(
      builder: (context, onHighlightChanged, scaleChild) => Card(
        clipBehavior: Clip.antiAlias,
        // 与列表项（Md3ListItem）同底色
        color: selected
            ? scheme.primaryContainer
            : previewed
            ? previewColor
            : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        // 选中态标在可点节点外层：读屏聚焦卡片本体时能听到「已选中」。
        // 注意不能包进 InkWell 里面（内容层）：那样整张卡片的文字会并进
        // ⋯ 按钮那颗节点，卡片本体反而成了没有 label 的节点，读屏进不去。
        child: Semantics(
          // 只在选中时标注：普通浏览不额外读「未选中」
          selected: selected || previewed ? true : null,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            onHighlightChanged: onHighlightChanged,
            // 鼠标右键 = 点 ⋯ 菜单（同一套操作；多选时和 ⋯ 一起失效）
            onSecondaryTapUp: selecting
                ? null
                : (TapUpDetails details) =>
                      onMenu(context, pointerPosition: details.globalPosition),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 10),
              child: scaleChild(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconBoxTap(
                          onTap: iconTapFor(
                            selected: selected,
                            onTap: onTap,
                            onLongPress: onLongPress,
                          ),
                          child: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              // 与文件项同款的图标块底色（只有图标颜色不同）
                              color: selected
                                  ? scheme.surface
                                  : scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: M3eSelectionIcon(
                              selected: selected,
                              icon: Icons.folder,
                              selectedIcon: Icons.check_circle,
                              size: 21,
                              color: folderColorValue(context, colorPreset),
                              selectedColor: scheme.primary,
                              fill: colorPreset == null ? 0 : 1,
                            ),
                          ),
                        ),
                        const Spacer(),
                        // 多选时只隐藏不占位变化：条目高度 / 文字宽度保持一致
                        HideKeepingSpace(
                          hidden: selecting,
                          child: Builder(
                            builder: (BuildContext buttonContext) =>
                                M3eIconButton(
                                  tooltip: context.l10n.folderActions,
                                  icon: Icons.more_vert,
                                  onPressed: () => onMenu(buttonContext),
                                ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      folder.name,
                      semanticsLabel: titleSemanticsLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (quickAccess || folder.hasPwd)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: _FolderStatusBadges(
                          quickAccess: quickAccess,
                          hasPassword: folder.hasPwd,
                          iconSize: 14,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({
    required this.file,
    required this.downloadKey,
    required this.selected,
    required this.previewed,
    required this.selecting,
    required this.onTap,
    required this.onMenu,
    required this.onLongPress,
  });

  final LzFile file;

  /// 「已加入下载」标记的匹配键；多选期间沿用同一个 key。
  final String downloadKey;

  final bool selected;

  /// 单条预览目标：用与悬停相同的轻量色层，不显示多选的勾选图标。
  final bool previewed;

  /// 多选期间隐藏行内 ⋯ 菜单（和收藏 / 传输页一致），避免误触。
  final bool selecting;
  final VoidCallback onTap;

  /// ⋯（或鼠标右键）触发；鼠标右键时额外带上全局坐标。
  final void Function(BuildContext buttonContext, {Offset? pointerPosition})
  onMenu;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final sizeText = prettyLzSize(file.size);
    final titleSemanticsLabel = joinSemanticParts([
      file.name,
      fileKindLabel(fileKindFor(file.name), l10n),
      sizeText,
    ]);
    final previewColor = Color.alphaBlend(
      scheme.onSurfaceVariant.withValues(alpha: 0.08),
      scheme.surfaceContainerLow,
    );
    return M3ePressMotion(
      builder: (context, onHighlightChanged, scaleChild) => Card(
        clipBehavior: Clip.antiAlias,
        // 与列表项（Md3ListItem）同底色
        color: selected
            ? scheme.primaryContainer
            : previewed
            ? previewColor
            : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        // 选中态标在可点节点外层：读屏聚焦卡片本体时能听到「已选中」。
        // 注意不能包进 InkWell 里面（内容层）：那样整张卡片的文字会并进
        // ⋯ 按钮那颗节点，卡片本体反而成了没有 label 的节点，读屏进不去。
        child: Semantics(
          // 只在选中时标注：普通浏览不额外读「未选中」
          selected: selected || previewed ? true : null,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            onHighlightChanged: onHighlightChanged,
            // 鼠标右键 = 点 ⋯ 菜单（同一套操作；多选时和 ⋯ 一起失效）
            onSecondaryTapUp: selecting
                ? null
                : (TapUpDetails details) =>
                      onMenu(context, pointerPosition: details.globalPosition),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 10),
              child: scaleChild(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconBoxTap(
                          onTap: iconTapFor(
                            selected: selected,
                            onTap: onTap,
                            onLongPress: onLongPress,
                          ),
                          child: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.surface
                                  : scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: M3eSelectionIcon(
                              selected: selected,
                              icon: iconForFile(file.name),
                              selectedIcon: Icons.check_circle,
                              size: 21,
                              color: fileIconColor(
                                file.name,
                                brightness: scheme.brightness,
                              ),
                              selectedColor: scheme.primary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        HideKeepingSpace(
                          hidden: selecting,
                          child: Builder(
                            builder: (BuildContext buttonContext) =>
                                M3eIconButton(
                                  tooltip: context.l10n.fileActions,
                                  icon: Icons.more_vert,
                                  onPressed: () => onMenu(buttonContext),
                                ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      file.name,
                      semanticsLabel: titleSemanticsLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    // 密码图标和大小同一行：文件名占满两行时，两者各占一行会把大小顶到
                    // 卡片边缘。图标跟着 bodySmall 的字号走（12dp），和大小文本观感一致。
                    Row(
                      children: [
                        // 网格状态行从标题左缘开始；与密码锁之间仍保留 4dp。
                        DownloadMarkIcon(
                          markKey: downloadKey,
                          size: 12,
                          gap: 0,
                          trailingGap: 4,
                        ),
                        if (file.hasPwd) ...[
                          Icon(
                            Icons.lock_outline,
                            size: 12,
                            semanticLabel: l10n.accessPasswordSet,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: ExcludeSemantics(
                            child: Text(
                              sizeText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 网盘列表项：外观与尺寸统一交给公共 [Md3ListItem]（图标 42dp / 圆角 12、
/// 内边距 10/8、标题 bodyLarge、副标题 bodyMedium、尾部 M3eIconButton），
/// 外层底色、圆角与分隔由 [SegmentedSliverList] 统一绘制。
class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.colorPreset,
    required this.quickAccess,
    required this.selected,
    required this.previewed,
    required this.selecting,
    required this.removing,
    required this.pulse,
    required this.onTap,
    required this.onMenu,
    required this.onLongPress,
  });

  final LzFolder folder;
  final FolderColorPreset? colorPreset;
  final bool quickAccess;
  final bool selected;

  /// 单条预览目标：只叠一层轻量色层，保持普通行形，不切换成多选样式。
  final bool previewed;

  /// 多选期间隐藏行内 ⋯ 菜单（和收藏 / 传输页一致），避免误触。
  final bool selecting;

  /// 删除前置 true：交给 [Md3ListItem] 淡出并收起高度。
  final bool removing;

  /// 修改后由 0 变 1：交给 [Md3ListItem] 播放一次高亮闪烁。
  final int pulse;
  final VoidCallback onTap;

  /// ⋯（或鼠标右键）触发；鼠标右键时额外带上全局坐标。
  final void Function(BuildContext buttonContext, {Offset? pointerPosition})
  onMenu;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final previewColor = Color.alphaBlend(
      scheme.onSurfaceVariant.withValues(alpha: 0.08),
      scheme.surfaceContainerLow,
    );
    return ColoredBox(
      // 选中态由 Md3ListItem 自己使用整行主色容器；预览态只在未选中时
      // 叠一层与网格卡片一致的轻量底色。
      color: previewed && !selected ? previewColor : Colors.transparent,
      child: Builder(
        builder: (BuildContext rowContext) => Md3ListItem(
          icon: Icons.folder,
          iconColor: folderColorValue(context, colorPreset),
          iconFill: colorPreset == null ? 0 : 1,
          title: folder.name,
          subtitle: folder.desc,
          semanticsType: folderSemanticsLabel(l10n, colorPreset),
          selected: selected,
          removing: removing,
          pulse: pulse,
          onTap: onTap,
          onLongPress: onLongPress,
          onIconTap: iconTapFor(
            selected: selected,
            onTap: onTap,
            onLongPress: onLongPress,
          ),
          // 桌面端右键 = 点 ⋯ 菜单（同一套操作；多选时和 ⋯ 一起失效）
          onSecondaryTap: selecting
              ? null
              : (Offset position) =>
                    onMenu(rowContext, pointerPosition: position),
          badge: quickAccess || folder.hasPwd
              ? Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: _FolderStatusBadges(
                    quickAccess: quickAccess,
                    hasPassword: folder.hasPwd,
                    iconSize: 16,
                  ),
                )
              : null,
          // 多选时隐藏 ⋯，但保留占位：条目高度不会跳
          trailing: HideKeepingSpace(
            hidden: selecting,
            child: Builder(
              builder: (BuildContext buttonContext) => M3eIconButton(
                tooltip: l10n.folderActions,
                icon: Icons.more_vert,
                onPressed: () => onMenu(buttonContext),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.file,
    required this.downloadKey,
    required this.selected,
    required this.previewed,
    required this.selecting,
    required this.removing,
    required this.pulse,
    required this.onTap,
    required this.onMenu,
    required this.onLongPress,
  });

  final LzFile file;

  /// 「已加入下载」标记的匹配键。
  final String downloadKey;

  final bool selected;

  /// 单条预览目标：只叠一层轻量色层，保持普通行形，不切换成多选样式。
  final bool previewed;

  /// 多选期间隐藏行内 ⋯ 菜单（和收藏 / 传输页一致），避免误触。
  final bool selecting;

  /// 删除前置 true：交给 [Md3ListItem] 淡出并收起高度。
  final bool removing;

  /// 修改后由 0 变 1：交给 [Md3ListItem] 播放一次高亮闪烁。
  final int pulse;
  final VoidCallback onTap;

  /// ⋯（或鼠标右键）触发；鼠标右键时额外带上全局坐标。
  final void Function(BuildContext buttonContext, {Offset? pointerPosition})
  onMenu;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final previewColor = Color.alphaBlend(
      scheme.onSurfaceVariant.withValues(alpha: 0.08),
      scheme.surfaceContainerLow,
    );
    return ColoredBox(
      color: previewed && !selected ? previewColor : Colors.transparent,
      child: Builder(
        builder: (BuildContext rowContext) => Md3ListItem(
          icon: iconForFile(file.name),
          iconColor: fileIconColor(file.name, brightness: scheme.brightness),
          title: file.name,
          subtitle: lzFileListSubtitle(context, file),
          semanticsType: fileKindLabel(fileKindFor(file.name), l10n),
          selected: selected,
          removing: removing,
          pulse: pulse,
          onTap: onTap,
          onLongPress: onLongPress,
          onIconTap: iconTapFor(
            selected: selected,
            onTap: onTap,
            onLongPress: onLongPress,
          ),
          // 桌面端右键 = 点 ⋯ 菜单（同一套操作；多选时和 ⋯ 一起失效）
          onSecondaryTap: selecting
              ? null
              : (Offset position) =>
                    onMenu(rowContext, pointerPosition: position),
          // 已加入下载标记与提取码锁并排放在尾部操作前：
          // 文件夹没有下载任务，只有锁。
          badge: file.hasPwd
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DownloadMarkIcon(markKey: downloadKey, size: 16),
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.lock_outline,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                        semanticLabel: l10n.accessPasswordSet,
                      ),
                    ),
                  ],
                )
              : DownloadMarkIcon(markKey: downloadKey, size: 16),
          // 多选时隐藏 ⋯，但保留占位：条目高度不会跳
          trailing: HideKeepingSpace(
            hidden: selecting,
            child: Builder(
              builder: (BuildContext buttonContext) => M3eIconButton(
                tooltip: l10n.fileActions,
                icon: Icons.more_vert,
                onPressed: () => onMenu(buttonContext),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 文件夹「名称 + 简介」弹窗：新建文件夹与修改文件夹信息共用。
/// 输入控制器随弹窗 State 一起释放，避免弹窗退场动画期间 TextField
/// 重建时用到已 dispose 的控制器。
class _ItemFormDialog extends StatefulWidget {
  const _ItemFormDialog({required this.title, required this.confirmLabel});

  final String title;
  final String confirmLabel;

  @override
  State<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<_ItemFormDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _desc = TextEditingController();

  /// 名称为空时的 error state（MD3E：错误文本 + 尾部红色 fill 风格 Error 图标）
  String? _nameError;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      // 不关弹窗：原地标错，让用户接着改
      setState(() => _nameError = context.l10n.pleaseEnterName);
      return;
    }
    Navigator.of(context).pop((name: name, desc: _desc.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return formDialog(
      context,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            contextMenuBuilder: m3eEditableTextContextMenuBuilder,
            controller: _name,
            autofocus: true,
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
            decoration: errorState(
              context,
              InputDecoration(labelText: context.l10n.nameLabel),
              _nameError,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            contextMenuBuilder: m3eEditableTextContextMenuBuilder,
            controller: _desc,
            // 蓝奏云的文件夹简介支持换行，输入框也要能录入多行
            minLines: 2,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(labelText: context.l10n.descOptional),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// 修改简介弹窗（文件 / 文件夹批量共用）：控制器随弹窗 State 释放。
class _EditDescDialog extends StatefulWidget {
  const _EditDescDialog({this.initialDesc = ''});

  final String initialDesc;

  @override
  State<_EditDescDialog> createState() => _EditDescDialogState();
}

class _EditDescDialogState extends State<_EditDescDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialDesc,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return formDialog(
      context,
      title: Text(context.l10n.editDesc),
      content: TextField(
        contextMenuBuilder: m3eEditableTextContextMenuBuilder,
        controller: _controller,
        maxLines: 3,
        autofocus: true,
        decoration: InputDecoration(hintText: context.l10n.newDescHint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(context.l10n.confirm),
        ),
      ],
    );
  }
}

/// 新建文件夹（只填名称）弹窗：控制器随弹窗 State 释放。
class _FolderNameDialog extends StatefulWidget {
  const _FolderNameDialog();

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  final TextEditingController _controller = TextEditingController();

  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = context.l10n.pleaseEnterName);
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return formDialog(
      context,
      title: Text(context.l10n.newFolder),
      content: TextField(
        contextMenuBuilder: m3eEditableTextContextMenuBuilder,
        controller: _controller,
        autofocus: true,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: errorState(
          context,
          InputDecoration(labelText: context.l10n.nameLabel),
          _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(context.l10n.create)),
      ],
    );
  }
}

/// 文件属性弹窗：简介与下载数变动快，不读缓存——打开时先展示列表里的
/// 现有信息，随后重新拉取最新简介与所在分页的最新条目渐入更新。
class _FileInfoSheet extends ConsumerStatefulWidget {
  const _FileInfoSheet({
    required this.file,
    required this.page,
    this.embedded = false,
  });

  final LzFile file;
  final _DrivePageState page;
  final bool embedded;

  @override
  ConsumerState<_FileInfoSheet> createState() => _FileInfoSheetState();
}

/// 文件属性弹窗顶部那一行常用操作（图标按钮组）。
enum _FileQuickAction { download, link, qr, favorite, more }

class _FileInfoSheetState extends ConsumerState<_FileInfoSheet> {
  late LzFile _file = widget.file;

  /// 当前名称（重命名后头部和后续操作都用新的）。
  late String _name = widget.file.name;
  String _desc = '';
  bool _loading = true;

  /// 收藏态：null = 还没查到（分享信息 + 收藏表查完才有）。
  bool? _favorite;

  /// 打开弹窗时取回的分享信息：收藏判定要用，也留给下载 / 复制链接 /
  /// 二维码复用（它们自己再取一次要 2 个请求）。null = 还没取回来。
  ShareInfo? _share;

  /// 当前（可能已改过名称的）文件：后续动作都按这份走。
  LzFile get _currentFile => LzFile(
    id: _file.id,
    name: _name,
    time: _file.time,
    size: _file.size,
    downs: _file.downs,
    hasPwd: _file.hasPwd,
    hasDes: _file.hasDes,
  );

  /// 「复制链接 / 二维码」二选一菜单的锚点：那一行图标按钮组（菜单要贴在
  /// 被点的那一段下面，所以要量它的位置）。
  final GlobalKey _quickActionGroupKey = GlobalKey();
  _FileQuickAction? _menuTarget;

  /// 正在解析直链（点了下载、任务还没入队）：按钮位显示不确定态小环，
  /// 解析失败恢复原状。
  bool _resolvingDownload = false;

  final CancelToken _networkCancel = CancelToken();

  @override
  void didUpdateWidget(covariant _FileInfoSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.file, oldWidget.file)) return;
    _file = widget.file;
    // 外部改名时同步名称；属性页自己改名时状态已更新，不能退回父级旧快照。
    if (_name == oldWidget.file.name) _name = widget.file.name;
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _networkCancel.cancel('文件属性弹窗已关闭');
    super.dispose();
  }

  Future<void> _refresh() async {
    final client = widget.page._activeClient();
    final db = ref.read(appDbProvider);
    // 下载数：重新取文件所在分页的条目，命中后同步列表（找不到就沿用现值）
    LzFile? fresh;
    try {
      fresh = await widget.page._freshFileEntry(
        widget.file.id,
        cancelToken: _networkCancel,
      );
    } catch (_) {
      if (_networkCancel.isCancelled) return;
    }
    if (!mounted) return;
    if (fresh != null) {
      final current = fresh;
      setState(() {
        _file = current;
        _name = current.name;
      });
      widget.page._replaceFileEntry(current);
    }
    if (client != null) {
      // 简介：每次都现取，不做缓存
      try {
        final desc = await client.fileDesc(
          widget.file.id,
          cancelToken: _networkCancel,
        );
        if (mounted) setState(() => _desc = desc);
      } catch (_) {
        if (_networkCancel.isCancelled) return;
      }
      // 分享信息 + 收藏态：收藏表按分享链接去重，所以先取回分享信息再查；
      // 取回的这份顺便给下载 / 复制链接 / 二维码用
      try {
        final info = await client.shareInfoOfFile(
          widget.file.id,
          cancelToken: _networkCancel,
        );
        if (mounted) setState(() => _share = info);
        // 收藏表查不到（例如库不可用）就保持未知：收藏按钮继续置灰，
        // 但不影响已经拿到分享信息的几个按钮
        final favorite = await db.isFavorite(info.url);
        if (mounted) setState(() => _favorite = favorite);
      } catch (_) {
        if (_networkCancel.isCancelled) return;
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  /// 普通动作按钮（下载 / 复制链接 / 二维码 / 更多操作）。
  void _runQuickAction(_FileQuickAction action) {
    switch (action) {
      case _FileQuickAction.download:
        final mark = _downloadTask;
        if (mark != null) {
          // 已加入下载：入口改成状态展示，点它弹二级菜单（打开 / 分享 /
          // 取消下载 / 重新下载）
          _openDownloadMenu(mark);
        } else if (!_resolvingDownload) {
          // 解析中忽略再次点击，避免并发解析两条
          _startDownload();
        }
        break;
      case _FileQuickAction.link:
      case _FileQuickAction.qr:
        _openLinkMenu(action);
      case _FileQuickAction.more:
        _openMoreMenu();
      case _FileQuickAction.favorite:
        // 开关型按钮走 onToggled，这里不会命中
        break;
    }
  }

  /// 点「下载」：解析期间先在按钮位显示不确定态环；失败恢复原状。
  Future<void> _startDownload() async {
    if (_resolvingDownload) return;
    setState(() => _resolvingDownload = true);
    await widget.page._downloadOwnFile(
      _currentFile,
      share: _share,
      cancelToken: _networkCancel,
    );
    if (!mounted) return;
    // 成功的话任务已经入队（标记接管显示）；失败恢复原状
    setState(() => _resolvingDownload = false);
  }

  /// 这个文件的「已加入下载」标记：按「账号uid:文件id」查传输任务。
  TransferTask? get _downloadTask {
    final activeUid = ref.read(accountStateProvider).store.activeUid ?? '';
    return ref
        .read(transferManagerProvider)
        .downloadMarkOf(driveDownloadKey(activeUid, _file.id));
  }

  /// 「已加入下载」二级菜单：挂在下载按钮所在的那一段下方（和复制链接同一套锚点）。
  Future<void> _openDownloadMenu(TransferTask task) async {
    final RenderBox? group =
        _quickActionGroupKey.currentContext?.findRenderObject() as RenderBox?;
    if (group == null || !group.hasSize) return;
    await showDownloadTaskMenu(
      context,
      anchor: _actionMenuAnchor(group, 0),
      task: task,
      // 重新下载：旧任务已经删掉，这里重新解析直链再入队；解析期间同样
      // 走「解析中」状态（按钮位显示不确定态环）
      onRedownload: _startDownload,
    );
  }

  /// 打开二选一菜单。菜单内容依赖被点的是「复制链接」还是「二维码」，
  /// 所以先重建那一帧再量按钮组的位置，最后挂在被点那一段下方弹出。
  Future<void> _openLinkMenu(_FileQuickAction target) async {
    if (_menuTarget != target) setState(() => _menuTarget = target);
    // 等这一帧画完：按钮组的 RenderBox 这时才有位置可量（endOfFrame 在空闲
    // 时会自己安排一帧，不必依赖别处 setState 触发）。
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final RenderBox? group =
        _quickActionGroupKey.currentContext?.findRenderObject() as RenderBox?;
    if (group == null || !group.hasSize) return;
    final l10n = context.l10n;
    final bool qr = target == _FileQuickAction.qr;
    final bool? direct = await showM3eMenu<bool>(
      context: context,
      anchor: _linkMenuAnchor(group, target),
      items: [
        M3eMenuItem(
          value: false,
          label: qr ? l10n.shareLinkQr : l10n.copyShareLink,
          icon: Icons.share_outlined,
        ),
        M3eMenuItem(
          value: true,
          label: qr ? l10n.directLinkQr : l10n.copyDirectLink,
          icon: Icons.file_present,
        ),
      ],
    );
    if (direct == null || !mounted) return;
    _pickLinkMenu(direct: direct);
  }

  /// 被点那一段（复制链接 / 二维码）的全局矩形。
  ///
  /// 段宽用和按钮组同一个公式算，保证菜单左缘和那一段对齐；窄窗口按钮组会
  /// 横向滚动，这里不补偿滚动偏移（和原来挂在组上的做法一致）。
  /// 按钮组里第 [index] 段的全局矩形（段宽与按钮组内部同一个公式）。
  Rect _actionMenuAnchor(RenderBox group, int index) =>
      _quickActionAnchor(group, index);

  Rect _linkMenuAnchor(RenderBox group, _FileQuickAction target) =>
      _actionMenuAnchor(group, target == _FileQuickAction.qr ? 2 : 1);

  /// 属性页里的“更多操作”：只展示没有放进快捷按钮、也不会递归打开
  /// 属性页的动作。
  Future<void> _openMoreMenu() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final RenderBox? group =
        _quickActionGroupKey.currentContext?.findRenderObject() as RenderBox?;
    if (group == null || !group.hasSize) return;
    final action = await _showFileActionMenu(
      context,
      anchor: _actionMenuAnchor(group, 4),
      propertyContext: true,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _FileMenuAction.password:
        await _editPassword();
      case _FileMenuAction.move:
        final moved = await widget.page._moveSingleFile(_currentFile);
        if (moved && mounted) _finishAfterRemoval();
      case _FileMenuAction.rename:
        await _rename();
      case _FileMenuAction.editDescription:
        await _editDescription();
      case _FileMenuAction.delete:
        final deleted = await widget.page._deleteFile(_currentFile);
        if (deleted && mounted) _finishAfterRemoval();
      case _FileMenuAction.download:
      case _FileMenuAction.properties:
      case _FileMenuAction.copyLink:
        break;
    }
  }

  void _finishAfterRemoval() {
    if (widget.embedded) {
      widget.page._clearPreviewTarget(fileId: _currentFile.id);
    } else {
      Navigator.of(context).pop();
    }
  }

  /// 菜单里选了「分享链接」还是「下载直链」。
  ///
  /// 选完先收起属性弹窗再执行：复制提示条 / 二维码弹窗才不会被属性弹窗盖住。
  void _pickLinkMenu({required bool direct}) {
    final page = widget.page;
    final file = _currentFile;
    final qr = _menuTarget == _FileQuickAction.qr;
    if (qr) {
      if (direct) {
        page._showDirectLinkQr(file, share: _share);
      } else {
        page._showFileQr(file, share: _share, cancelToken: _networkCancel);
      }
    } else {
      if (direct) {
        page._copyDirectLink(file, share: _share);
      } else {
        page._copyShareLink(file, share: _share, cancelToken: _networkCancel);
      }
    }
  }

  /// 提取码：弹窗盖在属性弹窗上（与文件夹属性一致），改完再刷新一次
  /// 「有没有提取码」，让详情里的密码状态跟上。
  Future<void> _editPassword() async {
    await widget.page._singleSetPasswd(_currentFile);
    if (mounted) await _refresh();
  }

  Future<void> _rename() async {
    final name = await widget.page._renameFile(_currentFile);
    if (name == null || !mounted) return;
    setState(() => _name = name);
  }

  Future<void> _editDescription() async {
    final desc = await widget.page._editFileDesc(_currentFile, desc: _desc);
    if (desc == null || !mounted) return;
    setState(() => _desc = desc);
  }

  /// 收藏是开关型按钮：就地切换选中态（乐观更新），失败再回滚。
  ///
  /// 不关弹窗——反馈走轻提示，按钮自己的选中态就是最直接的反馈。
  Future<void> _toggleFavorite(bool checked) async {
    final page = widget.page;
    final file = _currentFile;
    setState(() => _favorite = checked);
    final ok = checked
        ? await page._favoriteFile(file, cancelToken: _networkCancel)
        : await page._unfavoriteFile(file, cancelToken: _networkCancel);
    if (!mounted || ok) return;
    setState(() => _favorite = !checked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final file = _currentFile;
    final shareUrl = _share?.url ?? '';
    final sharePwd = _share?.pwd ?? '';
    final scheme = Theme.of(context).colorScheme;
    final transfers = ref.read(transferManagerProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PropertyHeaderCard(
          icon: iconForFile(file.name),
          iconColor: fileIconColor(file.name, brightness: scheme.brightness),
          title: _name,
          desc: _desc,
          loading: _loading,
          backgroundColor: widget.embedded ? scheme.surfaceContainerLow : null,
        ),
        // 常用操作：一行纯图标的标准按钮组（间距 6dp、md 尺寸、
        // 宽度自适应弹窗，最多 80dp）
        Padding(
          // 信息卡底边距 16dp；按钮组 bottom 12dp + 属性列表 top 4dp，
          // 配合本行顶部 0dp，两段垂直间距均为 16dp。
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          // 菜单（showM3eMenu）要贴在被点的那一段下面，所以这里得量按钮组的
          // 真实位置：挂个 GlobalKey 给它。
          child: KeyedSubtree(
            key: _quickActionGroupKey,
            // 监听传输管理器：下载中时把进度环画在「下载」按钮的图标位上
            // （只重建这一行，弹窗关掉就停）
            child: ListenableBuilder(
              listenable: Listenable.merge([
                transfers,
                transfers.marksRevision,
              ]),
              builder: (BuildContext context, _) {
                final scheme = Theme.of(context).colorScheme;
                final mark = _downloadTask;
                final resolving = _resolvingDownload;
                final tooltip = resolving
                    ? l10n.resolving
                    : downloadStatusLabel(l10n, mark?.status);
                // 按钮组是 tonal 配色：选中容器 secondary、未选中
                // secondaryContainer；进度环用各自配套的 on 色，和底色的
                // 对比度才够（默认 primary 和选中态强调色太接近）
                M3eCircularProgressIndicator ring({
                  required Color color,
                  double? value,
                }) => M3eCircularProgressIndicator(
                  value: value,
                  color: color,
                  backgroundColor: color.withValues(alpha: 0.2),
                  size: 24,
                  strokeWidth: 2.5,
                );
                return M3EIconButtonGroup<_FileQuickAction>(
                  items: [
                    M3EIconAction(
                      value: _FileQuickAction.download,
                      icon: Icons.download_outlined,
                      checkedIcon: Icons.download_done,
                      tooltip: tooltip,
                      // 有任务（未取消）即 checked；解析中还不算，解析成功才选中
                      checked: mark != null,
                      // 解析中按钮还没选中，环挂在未选中图标位（容器
                      // secondaryContainer）；用配套的 onSecondaryContainer 色
                      iconWidget: !resolving
                          ? null
                          : ring(color: scheme.onSecondaryContainer),
                      checkedIconWidget: switch (mark?.status) {
                        // 排队中：静态 Downloading 图标，不显示不确定态圆环
                        TransferStatus.queued => const Icon(Icons.downloading),
                        TransferStatus.resolving => ring(
                          color: scheme.onSecondary,
                        ),
                        // 下载中：确定态；大小未知时退回不确定态
                        TransferStatus.running => ring(
                          color: scheme.onSecondary,
                          value: (mark?.total ?? 0) > 0 ? mark?.progress : null,
                        ),
                        TransferStatus.resuming => ring(
                          color: scheme.onSecondary,
                        ),
                        TransferStatus.paused => ring(
                          color: scheme.onSecondary,
                          value: (mark?.total ?? 0) > 0 ? mark?.progress : null,
                        ),
                        TransferStatus.saving => ring(
                          color: scheme.onSecondary,
                          value: (mark?.total ?? 0) > 0 ? mark?.progress : null,
                        ),
                        // 下载失败：隐藏小环，换成「下载关闭」图标
                        TransferStatus.failed => const Icon(
                          Icons.file_download_off,
                        ),
                        _ => null, // 已完成：用 checkedIcon（download_done）
                      },
                      // 没有任务时要等分享信息才能下载；有任务 / 解析中随时可操作
                      enabled: mark != null || resolving || _share != null,
                    ),
                    M3EIconAction(
                      value: _FileQuickAction.link,
                      icon: Icons.link_outlined,
                      checkedIcon: Icons.link,
                      tooltip: l10n.copyLink,
                      enabled: _share != null,
                    ),
                    M3EIconAction(
                      value: _FileQuickAction.qr,
                      icon: Icons.qr_code,
                      checkedIcon: Icons.qr_code,
                      tooltip: l10n.showQr,
                      enabled: _share != null,
                    ),
                    M3EIconAction(
                      value: _FileQuickAction.favorite,
                      icon: Icons.star_border,
                      checkedIcon: Icons.star_outline,
                      tooltip: _favorite == true
                          ? l10n.unfavorite
                          : l10n.addFavorite,
                      checked: _favorite == true,
                      isToggle: true,
                      // 收藏态要等分享信息 + 收藏表回来才知道，之前先置灰
                      enabled: _favorite != null,
                    ),
                    M3EIconAction(
                      value: _FileQuickAction.more,
                      icon: Icons.more_vert,
                      checkedIcon: Icons.more_vert,
                      tooltip: l10n.moreActions,
                    ),
                  ],
                  onPressed: _runQuickAction,
                  onToggled: (action, checked) {
                    if (action == _FileQuickAction.favorite) {
                      _toggleFavorite(checked);
                    }
                  },
                );
              },
            ),
          ),
        ),
        SheetListGroup(
          margin: SheetListGroup.endMargin,
          color: widget.embedded ? scheme.surfaceContainerLow : null,
          children: [
            PropertyDetailRow(
              label: l10n.propertyType,
              value: propertyFileTypeLabel(file.name, l10n),
            ),
            PropertyDetailRow(
              label: l10n.propertySize,
              value: file.size.isEmpty
                  ? l10n.unknownSize
                  : prettyLzSize(file.size),
            ),
            PropertyDetailRow(
              label: l10n.propertyTime,
              value: file.time.isEmpty ? l10n.unknownValue : file.time,
            ),
            PropertyDetailRow(
              label: l10n.propertyDownloadCount,
              value: '${file.downs}',
            ),
            PropertyDetailRow(
              label: l10n.shareLink,
              value: shareUrl.isEmpty ? l10n.unknownValue : shareUrl,
            ),
            PropertyDetailRow(
              label: l10n.accessPassword,
              value: file.hasPwd
                  ? (sharePwd.isEmpty ? l10n.unknownValue : sharePwd)
                  : l10n.propertyPasswordDisabled,
            ),
          ],
        ),
      ],
    );
  }
}

/// 属性页 5 个快捷按钮中，第 [index] 个按钮的全局矩形。
Rect _quickActionAnchor(RenderBox group, int index) {
  final double segment = m3eIconButtonWidth(group.size.width, 5);
  final Offset origin = group.localToGlobal(Offset.zero);
  return Rect.fromLTWH(
    origin.dx + index * (segment + kM3EIconButtonSpacing),
    origin.dy,
    segment,
    group.size.height,
  );
}

/// 文件夹属性弹窗：简介与统计信息变动快，不读缓存——每次打开都重新拉取，
/// 拉取期间先展示列表里的现有简介并显示加载指示。
/// 文件夹属性弹窗顶部那一行常用操作（图标按钮组）。
enum _FolderQuickAction { link, qr, favorite, quickAccess, more }

class _FolderInfoSheet extends ConsumerStatefulWidget {
  const _FolderInfoSheet({
    required this.folder,
    required this.page,
    this.embedded = false,
  });

  final LzFolder folder;
  final _DrivePageState page;
  final bool embedded;

  @override
  ConsumerState<_FolderInfoSheet> createState() => _FolderInfoSheetState();
}

class _FolderInfoSheetState extends ConsumerState<_FolderInfoSheet> {
  late String _name = widget.folder.name;
  String? _desc;
  String? _folderSize;
  int? _fileCount;

  /// 简介与统计信息都不再缓存：打开弹窗时总会重新拉取。
  bool _loading = true;

  /// “更多操作”菜单贴在该按钮组下方弹出。
  final GlobalKey _quickActionGroupKey = GlobalKey();

  /// 是否已固定到快速访问：null = 还在读本地库。
  bool? _pinned;

  /// 收藏态：null = 还没查到（分享信息 + 收藏表查完才有）。
  bool? _favorite;

  /// 打开弹窗时取回的分享信息：复制链接 / 二维码直接复用，不再各请求一次。
  ShareInfo? _share;
  late bool _hasPwd = widget.folder.hasPwd;
  final CancelToken _networkCancel = CancelToken();

  @override
  void didUpdateWidget(covariant _FolderInfoSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.folder, oldWidget.folder)) return;
    if (_name == oldWidget.folder.name) _name = widget.folder.name;
    if (_desc == null || _desc == oldWidget.folder.desc) {
      _desc = widget.folder.desc.isEmpty ? _desc : widget.folder.desc;
    }
    if (_hasPwd == oldWidget.folder.hasPwd) {
      _hasPwd = widget.folder.hasPwd;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadPinned();
    _fetch();
  }

  @override
  void dispose() {
    _networkCancel.cancel('文件夹属性弹窗已关闭');
    super.dispose();
  }

  /// 读「是否已固定到快速访问」。读不到就按未固定显示——属性弹窗的其它
  /// 内容不该被一次本地库读取失败拖下水。
  Future<void> _loadPinned() async {
    try {
      final activeUid = ref.read(accountStateProvider).store.activeUid ?? '';
      final pinned = await ref
          .read(appDbProvider)
          .isPinned(activeUid, widget.folder.id);
      if (mounted) setState(() => _pinned = pinned);
    } catch (_) {}
  }

  Future<void> _toggleQuickAccess() async {
    final next = await widget.page._toggleFolderQuickAccess(widget.folder);
    if (mounted && next != null) setState(() => _pinned = next);
  }

  LzFolder get _folder => LzFolder(
    id: widget.folder.id,
    name: _name,
    desc: _desc ?? widget.folder.desc,
    hasPwd: _hasPwd,
  );

  /// 普通动作按钮（复制链接 / 二维码 / 快速访问 / 更多操作）。
  void _runQuickAction(_FolderQuickAction action) {
    final page = widget.page;
    final folder = _folder;
    switch (action) {
      case _FolderQuickAction.link:
        // 不关弹窗：复制完弹轻提示，可以接着扫码 / 收藏
        page._copyFolderShareLink(
          folder,
          share: _share,
          cancelToken: _networkCancel,
        );
      case _FolderQuickAction.qr:
        page._showFolderQr(folder, share: _share, cancelToken: _networkCancel);
      case _FolderQuickAction.quickAccess:
        // 开关型留在弹窗里，选中态即时更新（提示条不参与）
        _toggleQuickAccess();
      case _FolderQuickAction.more:
        _openMoreMenu();
      case _FolderQuickAction.favorite:
        // 开关型按钮走 onToggled，这里不会命中
        break;
    }
  }

  /// 收藏：与文件属性一致，就地切换选中态（乐观更新），失败回滚。
  Future<void> _toggleFavorite(bool checked) async {
    final page = widget.page;
    final folder = _folder;
    setState(() => _favorite = checked);
    final ok = checked
        ? await page._favoriteFolder(folder, cancelToken: _networkCancel)
        : await page._unfavoriteFolder(folder, cancelToken: _networkCancel);
    if (!mounted || ok) return;
    setState(() => _favorite = !checked);
  }

  Future<void> _rename() async {
    final name = await widget.page._renameFolder(_folder);
    if (name == null || !mounted) return;
    setState(() => _name = name);
  }

  Future<void> _editDescription() async {
    final desc = await widget.page._editFolderDesc(_folder);
    if (desc == null || !mounted) return;
    setState(() => _desc = desc);
  }

  Future<void> _editPassword() async {
    await widget.page._setFolderPasswd(_folder);
    // 改完刷新「有没有提取码」，让详情里的密码状态跟上。
    if (mounted) await _fetch();
  }

  /// 属性页里的“更多操作”：不重复展示快捷按钮，也不再次打开属性页。
  Future<void> _openMoreMenu() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final RenderBox? group =
        _quickActionGroupKey.currentContext?.findRenderObject() as RenderBox?;
    if (group == null || !group.hasSize) return;
    final action = await _showFolderActionMenu(
      context,
      anchor: _quickActionAnchor(group, 4),
      propertyContext: true,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _FolderMenuAction.changeColor:
        await widget.page._changeFolderColor(_folder);
        if (mounted) setState(() {});
      case _FolderMenuAction.password:
        await _editPassword();
      case _FolderMenuAction.rename:
        await _rename();
      case _FolderMenuAction.editDescription:
        await _editDescription();
      case _FolderMenuAction.delete:
        final deleted = await widget.page._deleteFolder(_folder);
        if (deleted && mounted) _finishAfterRemoval();
      case _FolderMenuAction.open:
      case _FolderMenuAction.properties:
      case _FolderMenuAction.toggleQuickAccess:
      case _FolderMenuAction.copyLink:
        break;
    }
  }

  void _finishAfterRemoval() {
    if (widget.embedded) {
      widget.page._clearPreviewTarget(folderId: widget.folder.id);
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _fetch() async {
    final id = widget.folder.id;
    final client = widget.page._activeClient();
    final db = ref.read(appDbProvider);
    // 简介：每次打开都现取，不做缓存
    try {
      final info = await client?.shareInfoOfFolder(
        id,
        cancelToken: _networkCancel,
      );
      if (info != null && info.desc.isNotEmpty && mounted) {
        setState(() => _desc = info.desc);
      }
      if (info != null && mounted) {
        setState(() {
          _share = info;
          _hasPwd = info.pwd.isNotEmpty;
        });
        // 收藏态：收藏表按分享链接去重，用刚取回的分享信息查
        final favorite = await db.isFavorite(info.url);
        if (mounted) setState(() => _favorite = favorite);
      }
    } catch (_) {
      if (_networkCancel.isCancelled) return;
    }
    // 统计信息：同样现取；接口失败时保持 null，界面显示「未知」。
    try {
      final stats = await client?.folderStats(id, cancelToken: _networkCancel);
      // 这个方法是 initState 里同步调用的：initState 结束前读 context.l10n 在
      // debug 下会抛 "called before ...initState() completed"，导致 _fetch 中断、
      // _loading 永远为 true（属性弹窗一直转圈）。放到首次 await 之后再取。
      if (!mounted) return;
      if (stats != null) {
        if (stats.desc.isNotEmpty) {
          setState(() => _desc = stats.desc);
        }
        setState(() {
          _folderSize = stats.size.isEmpty ? null : stats.size;
          _fileCount = stats.count;
        });
      }
    } catch (_) {
      if (_networkCancel.isCancelled) return;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final folder = _folder;
    final shareUrl = _share?.url ?? '';
    final sharePwd = _share?.pwd ?? '';
    final colorPreset = widget.page._folderColors[widget.folder.id];
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PropertyHeaderCard(
          icon: Icons.folder,
          iconColor: folderColorValue(context, colorPreset),
          iconFill: colorPreset == null ? 0 : 1,
          title: _name,
          desc: _desc ?? folder.desc,
          loading: _loading,
          backgroundColor: widget.embedded ? scheme.surfaceContainerLow : null,
        ),
        // 常用操作：一行纯图标的标准按钮组（间距 6dp、md 尺寸、
        // 宽度自适应弹窗，最多 80dp）
        Padding(
          // 信息卡底边距 16dp；按钮组 bottom 12dp + 属性列表 top 4dp，
          // 配合本行顶部 0dp，两段垂直间距均为 16dp。
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: KeyedSubtree(
            key: _quickActionGroupKey,
            child: M3EIconButtonGroup<_FolderQuickAction>(
              items: [
                M3EIconAction(
                  value: _FolderQuickAction.link,
                  icon: Icons.link_outlined,
                  checkedIcon: Icons.link,
                  tooltip: l10n.copyLink,
                  // 复用弹窗打开时取的分享信息，等它回来再放开
                  enabled: _share != null,
                ),
                M3EIconAction(
                  value: _FolderQuickAction.qr,
                  icon: Icons.qr_code,
                  checkedIcon: Icons.qr_code,
                  tooltip: l10n.showQr,
                  enabled: _share != null,
                ),
                M3EIconAction(
                  value: _FolderQuickAction.favorite,
                  icon: Icons.star_border,
                  checkedIcon: Icons.star_outline,
                  tooltip: _favorite == true
                      ? l10n.unfavorite
                      : l10n.addFavorite,
                  checked: _favorite == true,
                  isToggle: true,
                  // 收藏态要等分享信息 + 收藏表回来才知道，之前先置灰
                  enabled: _favorite != null,
                ),
                M3EIconAction(
                  value: _FolderQuickAction.quickAccess,
                  icon: Icons.push_pin_outlined,
                  checkedIcon: Icons.push_pin,
                  tooltip: _pinned == true
                      ? l10n.removeFromQuickAccess
                      : l10n.addToQuickAccess,
                  checked: _pinned == true,
                  isToggle: true,
                  // 固定态要读一次本地库，回来之前先置灰
                  enabled: _pinned != null,
                ),
                M3EIconAction(
                  value: _FolderQuickAction.more,
                  icon: Icons.more_vert,
                  checkedIcon: Icons.more_vert,
                  tooltip: l10n.moreActions,
                ),
              ],
              onPressed: _runQuickAction,
              onToggled: (action, checked) {
                if (action == _FolderQuickAction.favorite) {
                  _toggleFavorite(checked);
                } else if (action == _FolderQuickAction.quickAccess) {
                  _toggleQuickAccess();
                }
              },
            ),
          ),
        ),
        SheetListGroup(
          margin: SheetListGroup.endMargin,
          color: widget.embedded ? scheme.surfaceContainerLow : null,
          children: [
            PropertyDetailRow(label: l10n.propertyType, value: l10n.folder),
            PropertyDetailRow(
              label: l10n.propertySize,
              value: _folderSize == null
                  ? l10n.unknownValue
                  : prettyLzSize(_folderSize!),
            ),
            PropertyDetailRow(
              label: l10n.propertyFileCount,
              value: _fileCount?.toString() ?? l10n.unknownValue,
            ),
            PropertyDetailRow(
              label: l10n.shareLink,
              value: shareUrl.isEmpty ? l10n.unknownValue : shareUrl,
            ),
            PropertyDetailRow(
              label: l10n.accessPassword,
              value: _hasPwd
                  ? (sharePwd.isEmpty ? l10n.unknownValue : sharePwd)
                  : l10n.propertyPasswordDisabled,
            ),
          ],
        ),
      ],
    );
    return widget.embedded ? content : SafeArea(child: content);
  }
}

class FolderPickResult {
  const FolderPickResult(this.folderId, this.name, {this.fileName});

  final String folderId;
  final String name;
  final String? fileName;
}

typedef FolderPickerMetadataLoader =
    Future<
      ({
        Map<String, FolderColorPreset> folderColors,
        Set<String> pinnedFolderIds,
      })
    >
    Function();

Future<
  ({Map<String, FolderColorPreset> folderColors, Set<String> pinnedFolderIds})
>
_loadFolderPickerMetadata(AppDb db, String accountUid) async {
  final colors = await db.folderColors(accountUid);
  final pins = await db.pins(accountUid);
  return (
    folderColors: colors,
    pinnedFolderIds: <String>{for (final pin in pins) pin.ref},
  );
}

/// 目标文件夹选择弹窗（移动 / 上传共用）。
///
/// 上传和移动分别记住当前账号本次运行最后一次确认的目录；显式传入
/// [initialFolderId] 时从该目录开始，[rememberSelection] 为 false 时不更新记忆。
Future<FolderPickResult?> showFolderPicker(
  BuildContext context, {
  required LanzouClient client,
  required FolderPickerPurpose purpose,
  Set<String> excludeIds = const {},
  String? confirmLabel,
  String? initialName,
  String? initialFolderId,
  bool rememberSelection = true,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final sortSettings = container.read(listHomeSettingsStateProvider);
  final memory = container.read(folderPickerMemoryProvider);
  final db = container.read(appDbProvider);
  final mutations = container.read(driveStateProvider).mutations;
  final remembered = initialFolderId == null
      ? memory.targetFor(accountUid: client.uid, purpose: purpose)
      : null;
  final startFolderId = initialFolderId ?? remembered ?? '-1';
  final result = await showDialog<FolderPickResult>(
    context: context,
    builder: (_) => FolderPickerDialog(
      client: client,
      sortSettings: sortSettings,
      excludeIds: excludeIds,
      confirmLabel: confirmLabel,
      initialName: initialName,
      initialFolderId: startFolderId,
      mutations: mutations,
      loadMetadata: () => _loadFolderPickerMetadata(db, client.uid),
      onInitialFolderUnavailable: remembered == null
          ? null
          : () => memory.forget(accountUid: client.uid, purpose: purpose),
    ),
  );
  if (result != null && rememberSelection) {
    memory.remember(
      accountUid: client.uid,
      purpose: purpose,
      folderId: result.folderId,
    );
  }
  return result;
}

/// 目标文件夹选择弹窗：路径栏可横滑点击，支持新建文件夹；
/// 上传模式下顶部可修改文件名。
class FolderPickerDialog extends StatefulWidget {
  const FolderPickerDialog({
    super.key,
    required this.client,
    required this.sortSettings,
    required this.excludeIds,
    this.confirmLabel,
    this.initialName,
    this.initialFolderId = '-1',
    required this.mutations,
    this.loadMetadata,
    this.onInitialFolderUnavailable,
  });

  final LanzouClient client;
  final ListHomeSettingsState sortSettings;

  /// 需要排除的条目 id（避免把文件夹移进它自己）。
  final Set<String> excludeIds;
  final String? confirmLabel;

  /// 上传时预填的文件名；为 null 表示移动模式，不显示名称输入框。
  final String? initialName;
  final String initialFolderId;
  final DriveMutationService mutations;

  /// 读取当前账号的文件夹颜色与快速访问记录，用于列表项的外观和标记。
  final FolderPickerMetadataLoader? loadMetadata;

  /// 仅当初始目录来自会话记忆且服务端无法定位时调用，用来清除失效记忆。
  final VoidCallback? onInitialFolderUnavailable;

  @override
  State<FolderPickerDialog> createState() => _FolderPickerDialogState();
}

class _FolderPickerDialogState extends State<FolderPickerDialog> {
  String _folderId = '-1';
  List<LzFolder> _folders = [];
  List<PathNode> _path = [];
  Map<String, FolderColorPreset> _folderColors = const {};
  Set<String> _pinnedFolderIds = const {};
  bool _loading = true;
  String? _error;
  String _sortMode = 'time';
  bool _sortAscending = true;

  /// 上传模式下文件名为空时的 error state
  String? _nameError;

  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialName ?? '',
  );

  @override
  void initState() {
    super.initState();
    _sortMode = widget.sortSettings.folderPickerSortMode;
    _sortAscending = widget.sortSettings.folderPickerSortAscending;
    _load(
      widget.initialFolderId.isEmpty ? '-1' : widget.initialFolderId,
      validatingInitial: true,
    );
    unawaited(_loadFolderMetadata());
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool _pathMatchesFolder(List<PathNode> path, String folderId) =>
      path.isNotEmpty && path.last.id == folderId;

  Future<void> _loadFolderMetadata() async {
    final loader = widget.loadMetadata;
    if (loader == null) return;
    try {
      final metadata = await loader();
      if (!mounted) return;
      setState(() {
        _folderColors = Map.unmodifiable(metadata.folderColors);
        _pinnedFolderIds = Set.unmodifiable(metadata.pinnedFolderIds);
      });
    } catch (_) {
      // 颜色或快速访问记录读取失败时按默认外观继续选目录。
    }
  }

  Future<void> _load(String folderId, {bool validatingInitial = false}) async {
    final targetId = folderId.isEmpty ? '-1' : folderId;
    setState(() {
      _folderId = targetId;
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.client.listFolders(targetId);
      if (!mounted) return;
      if (targetId != '-1' && !_pathMatchesFolder(result.path, targetId)) {
        if (validatingInitial) widget.onInitialFolderUnavailable?.call();
        await _load('-1');
        return;
      }
      setState(() {
        _folders = result.folders;
        _path = result.path;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (validatingInitial && targetId != '-1') {
        try {
          final root = await widget.client.listFolders('-1');
          if (!mounted) return;
          widget.onInitialFolderUnavailable?.call();
          setState(() {
            _folderId = '-1';
            _folders = root.folders;
            _path = root.path;
            _loading = false;
            _error = null;
          });
          return;
        } catch (_) {
          if (!mounted) return;
        }
      }
      setState(() {
        _loading = false;
        _error = context.l10n.lanzouError(e);
      });
    }
  }

  void _jumpTo(int index) {
    final newPath = index < 0 ? <PathNode>[] : _path.sublist(0, index + 1);
    _load(newPath.isEmpty ? '-1' : newPath.last.id);
  }

  Future<void> _mkdir() async {
    // 控制器由弹窗自己持有（见 _FolderNameDialog）
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _FolderNameDialog(),
    );
    // 名称为空由弹窗自己的 error state 拦住
    if (name == null || !mounted) return;
    try {
      await widget.mutations.createFolder(widget.client, _folderId, name);
      await _load(_folderId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = context.l10n.lanzouError(e));
    }
  }

  String _targetName(AppLocalizations l10n) =>
      _path.isEmpty ? l10n.root : _path.last.name;

  List<LzFolder> get _visibleFolders => _sortLzFoldersForDisplay(
    _folders.where((folder) => !widget.excludeIds.contains(folder.id)).toList(),
    sortMode: _sortMode,
    ascending: _sortAscending,
  );

  Future<void> _showFolderSortMenu(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    await showAdaptiveM3eChoiceMenu<String>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      radioValue: _sortMode,
      checkedValues: _sortAscending
          ? const <String>{'ascending'}
          : const <String>{},
      sections: [
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: 'time',
              label: l10n.sortTime,
              icon: Icons.schedule,
              selectionRole: M3eMenuSelectionRole.radio,
            ),
            M3eMenuItem(
              value: 'name',
              label: l10n.sortName,
              icon: Icons.sort_by_alpha,
              selectionRole: M3eMenuSelectionRole.radio,
            ),
          ],
        ),
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: 'ascending',
              label: l10n.ascending,
              icon: Icons.arrow_upward,
              selectionRole: M3eMenuSelectionRole.checkbox,
            ),
          ],
        ),
      ],
      onChanged: (choice) {
        final sort = choice.radioValue ?? _sortMode;
        final ascending = choice.checkedValues.contains('ascending');
        if (sort == _sortMode && ascending == _sortAscending) return;
        setState(() {
          _sortMode = sort;
          _sortAscending = ascending;
        });
        if (sort != widget.sortSettings.folderPickerSortMode) {
          widget.sortSettings.setFolderPickerSortMode(sort);
        }
        if (ascending != widget.sortSettings.folderPickerSortAscending) {
          widget.sortSettings.setFolderPickerSortAscending(ascending);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final visible = _visibleFolders;
    // 选目标文件夹（可选改名输入框）：套上「不被输入法压扁 + 上移聚焦」外壳
    return formDialogPan(
      context,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        // 横向留白下沉到具体内容：路径栏视口一直延伸到弹窗左边缘，
        // 滑动时胶囊可贴边裁切；首段文字再由 PathBar 的内部留白对齐标题。
        contentPadding: const EdgeInsets.only(top: 16, bottom: 24),
        title: Text(l10n.chooseTargetFolder),
        content: SizedBox(
          // 横向内容边距下沉后宽度补回，保持弹窗原宽度。
          width: 408,
          height: math.min(440.0, MediaQuery.sizeOf(context).height * 0.55),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.initialName != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: TextField(
                    contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                    controller: _nameController,
                    onChanged: (_) {
                      if (_nameError != null) {
                        setState(() => _nameError = null);
                      }
                    },
                    decoration: errorState(
                      context,
                      InputDecoration(
                        isDense: true,
                        border: const OutlineInputBorder(),
                        labelText: l10n.nameLabel,
                      ),
                      _nameError,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: PathBar(
                      segments: [
                        PathSegment(id: '-1', label: l10n.root),
                        for (final node in _path)
                          PathSegment(id: node.id, label: node.name),
                      ],
                      onTap: (index) => _jumpTo(index - 1),
                      leadingPadding: 12,
                      horizontalPadding: 0,
                    ),
                  ),
                  Builder(
                    builder: (BuildContext anchorContext) => M3eIconButton(
                      tooltip: l10n.sort,
                      icon: Icons.sort,
                      onPressed: _loading
                          ? null
                          : () => _showFolderSortMenu(anchorContext),
                    ),
                  ),
                  Padding(
                    // 按钮自带 12dp 视觉内缩，右留 12dp 后图标与列表右缘对齐。
                    padding: const EdgeInsets.only(right: 12),
                    child: M3eIconButton(
                      tooltip: l10n.newFolder,
                      icon: Icons.create_new_folder_outlined,
                      onPressed: _loading ? null : _mkdir,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: _loading
                      ? const Center(child: M3eLoadingIndicator())
                      : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              l10n.loadFailed(_error!),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : visible.isEmpty
                      ? Center(
                          child: Text(
                            l10n.noSubfolders,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        )
                      : CustomScrollView(
                          slivers: [
                            SegmentedSliverList(
                              color: scheme.surfaceContainerHighest,
                              margin: EdgeInsets.zero,
                              itemCount: visible.length,
                              itemBuilder: (context, index) =>
                                  _folderTile(visible[index]),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: _loading
                ? null
                : () {
                    final edited = _nameController.text.trim();
                    // 上传模式带改名框：空名字原地标错，不关弹窗
                    if (widget.initialName != null && edited.isEmpty) {
                      setState(() => _nameError = l10n.pleaseEnterName);
                      return;
                    }
                    Navigator.of(context).pop(
                      FolderPickResult(
                        _folderId,
                        _targetName(l10n),
                        fileName: widget.initialName == null ? null : edited,
                      ),
                    );
                  },
            child: Text(widget.confirmLabel ?? l10n.moveHere),
          ),
        ],
      ),
    );
  }

  /// 目录列表交给共享 MD3E 分段列表组负责底色、圆角和按压形变。
  Widget _folderTile(LzFolder folder) {
    final l10n = context.l10n;
    final colorPreset = _folderColors[folder.id];
    final quickAccess = _pinnedFolderIds.contains(folder.id);
    return Md3ListItem(
      icon: Icons.folder,
      iconColor: folderColorValue(context, colorPreset),
      iconFill: colorPreset == null ? 0 : 1,
      title: folder.name,
      semanticsType: folderSemanticsLabel(l10n, colorPreset),
      badge: quickAccess
          ? const Padding(
              padding: EdgeInsets.only(left: 4, right: 8),
              child: _FolderStatusBadges(
                quickAccess: true,
                hasPassword: false,
                iconSize: 16,
              ),
            )
          : null,
      onTap: () => _load(folder.id),
    );
  }
}
