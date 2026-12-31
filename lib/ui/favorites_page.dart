import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/data/app_db_provider.dart';
import '../core/drive_state.dart';
import '../core/favorite_monitor_models.dart';
import '../core/favorites/favorite_monitor.dart';
import '../core/list_home_settings_state.dart';
import '../core/navigation_appearance_settings_state.dart';
import '../core/navigation_state.dart';
import '../core/search_options.dart';
import '../core/search_settings_state.dart';
import '../core/transfer/transfer_manager_provider.dart';
import 'download_mark.dart';
import '../core/data/app_db.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'm3e.dart';
import 'search_options_button.dart';
import 'scroll_tint.dart';
import 'share_file_sheet.dart';
import 'share_page.dart';

/// 收藏条目 ⋯ 菜单里的动作。
enum _FavoriteItemAction {
  open,
  download,
  copyLink,
  edit,
  checkUpdate,
  clearUpdate,
  unfavorite,
}

/// 收藏页顶栏菜单里的动作。
enum _FavoritesMenuAction {
  multiSelect,
  newFavorite,
  clearUpdateFlags,
  checkUpdates,
  checkAccess,
}

enum FavoriteCheckReportMode { batchUpdates, singleUpdate, access }

/// 收藏视图：独立底栏页，布局与传输页一致（分组 + 多选删除）。
class FavoritesPage extends ConsumerStatefulWidget {
  const FavoritesPage({super.key, this.tabIndex});

  /// 外壳中的 page 视图下标；作为独立路由打开时为 null（不响应切换通知）。
  final int? tabIndex;

  @override
  ConsumerState<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends ConsumerState<FavoritesPage>
    with AutomaticKeepAliveClientMixin, SingleTickerProviderStateMixin {
  static const _anim = Duration(milliseconds: 200);

  List<FavoriteItem> _folders = [];
  List<FavoriteItem> _files = [];
  bool _loading = true;
  bool _selecting = false;
  final Set<int> _selected = {};

  /// 正在播放删除动画的条目（动画播完再真正删库）
  final Set<int> _removing = {};

  /// 修改后的高亮闪烁计数（值变化触发一次）
  final Map<int, int> _pulse = {};
  final ScrollController _scroll = ScrollController();

  /// 顶栏搜索：与网盘页一致，在当前收藏里按名称过滤。
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  String _filter = '';

  /// 排序方式：time（收藏时间，默认）/ name / size。
  String _sort = 'time';
  bool _sortAscending = false;

  late final AppDb _db;
  late final NavigationState _navigation;
  late final DriveState _drive;
  late final ListHomeSettingsState _listHome;
  late final SearchSettingsState _searchSettings;

  /// 拖拽判定用的探针：当前是否"可见地"处于收藏页（底栏 tab 或独立路由）。
  late final bool Function() _dropProbe = _visibleAsDropTarget;

  bool _visibleAsDropTarget() {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    // 被别的页面（例如从收藏打开的子目录）盖住时不算
    if (route != null && !route.isCurrent) return false;
    // 底栏形态：只有当前激活的 tab 才算；独立页面：在最上层就算
    if (route == null || route.isFirst) {
      return widget.tabIndex != null &&
          _navigation.activeTab.value == widget.tabIndex;
    }
    return true;
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _db = ref.read(appDbProvider);
    _navigation = ref.read(navigationStateProvider);
    _drive = ref.read(driveStateProvider);
    _listHome = ref.read(listHomeSettingsStateProvider);
    _searchSettings = ref.read(searchSettingsStateProvider)
      ..options.addListener(_onSearchOptionsChanged);
    _sort = _listHome.favoritesSortMode;
    _sortAscending = _listHome.favoritesSortAscending;
    _db.revision.addListener(_load);
    _navigation.activeTab.addListener(_onActiveTabChanged);
    _drive.addFavoritesProbe(_dropProbe);
    _load();
  }

  @override
  void dispose() {
    _db.revision.removeListener(_load);
    _drive.removeFavoritesProbe(_dropProbe);
    _navigation.activeTab.removeListener(_onActiveTabChanged);
    _searchSettings.options.removeListener(_onSearchOptionsChanged);
    if (_selecting) {
      _navigation.setSelectionMode(false);
      _navigation.onRequestExitSelection = null;
    }
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// 切到本视图时重新读取收藏（可能在别处新增/删除了收藏）。
  void _onActiveTabChanged() {
    if (widget.tabIndex == null) return;
    if (_navigation.activeTab.value == widget.tabIndex) _load();
  }

  Future<void> _load() async {
    try {
      final all = await _db.favorites();
      if (!mounted) return;
      ref
          .read(favoriteMonitorProvider.notifier)
          .updateSummaryFromFavorites(all);
      setState(() {
        _folders = all.where((f) => f.kind == 'shareFolder').toList();
        _files = all.where((f) => f.kind == 'shareFile').toList();
        _loading = false;
        // 数据已刷新：清掉删除动画标记（清早了会让还没消失的条目反向展开）
        _removing.clear();
      });
    } catch (_) {
      // 读取失败时保持已有内容
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 当前可见（过滤 + 排序后）的收藏：全选 / 反选只作用于可见项。
  List<FavoriteItem> get _items => [..._visible(_folders), ..._visible(_files)];

  // -------------------------------------------------------------- 搜索 / 排序

  void _exitSearch() {
    setState(() {
      _searching = false;
      _filter = '';
      _search.clear();
    });
  }

  /// 过滤 + 排序：默认按收藏时间新到旧（数据库本身就是这个顺序）。
  List<FavoriteItem> _visible(List<FavoriteItem> source) {
    final matcher = SearchQuery.parse(_filter, _searchSettings.options.value);
    final items = matcher.isEmpty
        ? List<FavoriteItem>.of(source)
        : source
              .where(
                (item) =>
                    matcher.matches(item.name) || matcher.matches(item.title),
              )
              .toList();
    final direction = _sortAscending ? 1 : -1;
    switch (_sort) {
      case 'name':
        items.sort(
          (a, b) =>
              direction * a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case 'size':
        items.sort(
          (a, b) =>
              direction *
              lzSizeToBytes(a.size).compareTo(lzSizeToBytes(b.size)),
        );
      default:
        items.sort((a, b) => direction * a.createdAt.compareTo(b.createdAt));
    }
    return items;
  }

  void _onSearchOptionsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _showSortMenu(BuildContext anchorContext) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    await showAdaptiveM3eChoiceMenu<String>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      radioValue: _sort,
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
            M3eMenuItem(
              value: 'size',
              label: l10n.sortSize,
              icon: Icons.draft,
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
        final sort = choice.radioValue ?? _sort;
        final ascending = choice.checkedValues.contains('ascending');
        if (sort == _sort && ascending == _sortAscending) return;
        setState(() {
          _sort = sort;
          _sortAscending = ascending;
        });
        if (sort != _listHome.favoritesSortMode) {
          _listHome.setFavoritesSortMode(sort);
        }
        if (ascending != _listHome.favoritesSortAscending) {
          _listHome.setFavoritesSortAscending(ascending);
        }
      },
    );
  }

  /// 顶栏 ⋯ 菜单：多选、添加收藏、检测更新和失效。
  Future<void> _showMenu(
    BuildContext anchorContext, {
    required bool checking,
    required bool hasUpdates,
  }) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final l10n = context.l10n;
    final action = await showAdaptiveM3eMenu<_FavoritesMenuAction>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      sections: [
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: _FavoritesMenuAction.multiSelect,
              label: l10n.multiSelect,
              icon: Icons.checklist,
            ),
            M3eMenuItem(
              value: _FavoritesMenuAction.newFavorite,
              label: l10n.newFavorite,
              icon: Icons.playlist_add,
            ),
            M3eMenuItem(
              value: _FavoritesMenuAction.clearUpdateFlags,
              label: l10n.clearFavoriteUpdateFlags,
              icon: Icons.check_circle_unread,
              enabled: hasUpdates && !checking,
            ),
          ],
        ),
        M3eMenuSection(
          items: [
            M3eMenuItem(
              value: _FavoritesMenuAction.checkUpdates,
              label: l10n.checkFavoriteFolderUpdates,
              icon: Icons.folder_check,
              enabled: !checking,
            ),
            M3eMenuItem(
              value: _FavoritesMenuAction.checkAccess,
              label: l10n.checkFavoriteAccess,
              icon: Icons.document_search,
              enabled: !checking,
            ),
          ],
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _FavoritesMenuAction.multiSelect:
        _enterSelection();
      case _FavoritesMenuAction.newFavorite:
        await openShareSheet(context, addFavoriteOnResolve: true);
      case _FavoritesMenuAction.clearUpdateFlags:
        await ref
            .read(favoriteMonitorProvider.notifier)
            .markAllFolderUpdatesRead();
      case _FavoritesMenuAction.checkUpdates:
        await _checkFavoriteFolders();
      case _FavoritesMenuAction.checkAccess:
        await _checkFavoriteAccess();
    }
  }

  Future<void> _checkFavoriteFolders() async {
    final l10n = context.l10n;
    final monitor = ref.read(favoriteMonitorProvider.notifier);
    final total = await monitor.updateCheckTargetCount();
    if (!mounted) return;
    if (total == 0) {
      _showCheckResult(
        const FavoriteMonitorRunResult(total: 0, succeeded: 0, failed: 0),
        mode: FavoriteCheckReportMode.batchUpdates,
      );
      return;
    }
    FavoriteMonitorRunResult? result;
    final batch = await runBatchWithProgress(
      context,
      title: l10n.checkFavoriteFolderUpdates,
      total: total,
      cancelable: true,
      run: (report, cancelToken) async {
        result = await monitor.checkFolders(
          cancelToken: cancelToken,
          onProgress: (completed, total, name) => report(completed, name),
        );
      },
    );
    if (!mounted) return;
    if (batch.canceled) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.canceled)));
      return;
    }
    _showCheckResult(result, mode: FavoriteCheckReportMode.batchUpdates);
  }

  Future<void> _checkFavoriteAccess() async {
    final l10n = context.l10n;
    final monitor = ref.read(favoriteMonitorProvider.notifier);
    final total = await monitor.accessCheckTargetCount();
    if (!mounted) return;
    if (total == 0) {
      _showCheckResult(
        const FavoriteMonitorRunResult(total: 0, succeeded: 0, failed: 0),
        mode: FavoriteCheckReportMode.access,
      );
      return;
    }
    FavoriteMonitorRunResult? result;
    final batch = await runBatchWithProgress(
      context,
      title: l10n.checkFavoriteAccess,
      total: total,
      cancelable: true,
      run: (report, cancelToken) async {
        result = await monitor.checkAllShareAccess(
          cancelToken: cancelToken,
          onProgress: (completed, total, name) => report(completed, name),
        );
      },
    );
    if (!mounted) return;
    if (batch.canceled) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.canceled)));
      return;
    }
    _showCheckResult(result, mode: FavoriteCheckReportMode.access);
  }

  Future<void> _checkOneFolder(FavoriteItem item) async {
    final result = await ref
        .read(favoriteMonitorProvider.notifier)
        .checkFolder(item);
    if (!mounted) return;
    _showCheckResult(result, mode: FavoriteCheckReportMode.singleUpdate);
  }

  void _showCheckResult(
    FavoriteMonitorRunResult? result, {
    required FavoriteCheckReportMode mode,
  }) {
    final l10n = context.l10n;
    final message = result == null
        ? l10n.favoriteCheckAlreadyRunning
        : favoriteCheckResultMessage(l10n, result, mode);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  // ------------------------------------------------------------------ 多选

  void _enterSelection({int? id}) {
    final wasSelecting = _selecting;
    if (!_selecting) {
      // 其它页面可能正处于多选：先退出，避免两处状态打架
      _navigation.onRequestExitSelection?.call();
    }
    setState(() {
      _selecting = true;
      if (id != null) _selected.add(id);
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

  void _toggleSelected(int id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
    // 选中数归零 → 自动退出多选
    if (_selected.isEmpty) _exitSelection();
  }

  /// 点顶栏空白处回到列表顶部（与网盘页一致）。
  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _selectAll() {
    setState(() {
      _selected
        ..clear()
        ..addAll(_items.map((item) => item.id));
    });
    if (_selected.isEmpty) _exitSelection();
  }

  /// 加入某一分栏的全部条目；失效分组只加入明确标注为“已失效”的收藏。
  void _selectSection(
    Iterable<FavoriteItem> items, {
    bool unavailableOnly = false,
  }) {
    if (!_selecting) return;
    setState(() {
      _selected.addAll(
        items
            .where(
              (item) =>
                  !unavailableOnly ||
                  item.shareStatus == FavoriteShareStatus.unavailable,
            )
            .map((item) => item.id),
      );
    });
  }

  void _invertSelection() {
    setState(() {
      for (final item in _items) {
        if (!_selected.remove(item.id)) _selected.add(item.id);
      }
    });
    if (_selected.isEmpty) _exitSelection();
  }

  /// 批量复制分享链接：每行「名称 链接」，有提取码的一起复制
  /// （与分享文件夹浏览页的多选「复制链接」同一口径；多条一起复制时，
  /// 名称能把链接对上号）。
  Future<void> _copySelectedLinks() async {
    final items = _items.where((item) => _selected.contains(item.id)).toList();
    if (items.isEmpty) return;
    final l10n = context.l10n;
    final lines = [
      for (final item in items)
        item.pwd.isEmpty
            ? '${item.displayName} ${item.ref}'
            : l10n.linkWithPassword(
                '${item.displayName} ${item.ref}',
                item.pwd,
              ),
    ];
    _exitSelection();
    await copyText(context, lines.join('\n'));
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final l10n = context.l10n;
    final count = _selected.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.favoriteDeleteConfirmTitle),
        content: Text(l10n.favoriteDeleteConfirmMessage(count)),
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
    if (ok != true || !mounted) return;
    final ids = _selected.toList();
    _exitSelection();
    // 批量删除不逐条播动画：一次落库、一次 revision，列表整体刷新一遍
    await _db.removeFavoritesByIds(ids);
  }

  // ------------------------------------------------------------------ 条目

  /// 条目的副标题：列表已经按「文件夹 / 文件」分组，这里不再重复类型；
  /// 文件保留体积信息。
  String _subtitle(FavoriteItem item) =>
      favoriteItemSubtitle(item, context.l10n);

  Future<void> _open(FavoriteItem item) async {
    if (_selecting) {
      _toggleSelected(item.id);
      return;
    }
    if (item.kind == 'shareFile') {
      await showAppSheet<void>(
        context,
        child: ShareFileInfoSheet(
          name: item.name,
          url: item.ref,
          pwd: item.pwd,
          size: item.size,
          time: item.fileTime,
          sharer: item.sharer,
          requiresPassword: item.requiresPassword,
          // 解析出的最新名称 / 分享者同步写回收藏
          onResolved: (file) => _db.updateFavorite(
            item.id,
            name: file.name.isEmpty ? null : file.name,
            sharer: file.sharer.isEmpty ? null : file.sharer,
            // 有些入口收藏时没带 size：解析出来就补上
            size: file.size.isEmpty ? null : file.size,
            fileTime: file.time.isEmpty ? null : file.time,
            requiresPassword: file.requiresPassword,
          ),
          // 提取码不对时补一次密码；验证通过后把新密码写回收藏
          onPasswordUpdated: (pwd) =>
              _db.updateFavorite(item.id, pwd: pwd, requiresPassword: true),
        ),
      );
    } else {
      await _openFolder(item);
    }
  }

  /// 收藏文件菜单的「下载」：沿用网盘文件菜单的传输列表去重与入队提示。
  ///
  /// 收藏项已经持有分享链接与提取码，直接以空直链入队，由传输管理器统一解析，
  /// 避免菜单点击时再等待一次网络请求。
  void _downloadFavoriteFile(FavoriteItem item) {
    final transfers = ref.read(transferManagerProvider);
    if (shouldSkipDriveBatchDownload(ref: item.ref, transfers: transfers)) {
      showAppToast(context, context.l10n.downloadSkippedInTransfers);
      return;
    }
    transfers.addDownload(
      url: '',
      name: item.name,
      referer: item.ref,
      pwd: item.pwd,
    );
    showAppToast(context, context.l10n.downloadStarted);
  }

  /// 打开收藏的分享文件夹：先用收藏里的提取码解析；提取码失效时弹
  /// 「此文件夹需要密码」，验证通过后把新密码写回收藏，再进入浏览页。
  Future<void> _openFolder(FavoriteItem item) async {
    await openShareFolderWithLoading(
      context,
      url: item.ref,
      pwd: item.pwd,
      // 上传者改过提取码：同步写回收藏，下次直接用新的
      onPasswordUpdated: (pwd) => _db.updateFavorite(item.id, pwd: pwd),
    );
  }

  /// 条目 ⋯ 菜单（MD3E 弹出菜单）：打开 / 复制链接 / 修改信息 / 取消收藏。
  ///
  /// [anchorContext] 是那颗 ⋯ 按钮（桌面端右键时是整行）的 context——
  /// 菜单贴它下方右对齐弹出。
  Future<void> _itemOptions(
    FavoriteItem item,
    BuildContext anchorContext, {
    Offset? pointerPosition,
  }) async {
    final anchor = m3eMenuAnchorOf(anchorContext);
    if (anchor == null) return;
    final isFolder = item.kind == 'shareFolder';
    final hasUpdate =
        isFolder && item.folderHasUpdate && item.shareStatus.accessible;
    final checking = ref.read(favoriteCheckRunningProvider);
    final _FavoriteItemAction? action =
        await showAdaptiveM3eMenu<_FavoriteItemAction>(
          context: context,
          anchor: anchor,
          pointerPosition: pointerPosition,
          // ⋯ 贴着右边缘：菜单右缘对齐，免得被屏幕右上角夹歪
          alignEnd: true,
          sections: [
            M3eMenuSection(
              items: [
                M3eMenuItem(
                  value: _FavoriteItemAction.open,
                  label: context.l10n.open,
                  icon: Icons.open_in_new,
                ),
                if (item.kind == 'shareFile')
                  M3eMenuItem(
                    value: _FavoriteItemAction.download,
                    label: context.l10n.download,
                    icon: Icons.download_outlined,
                  ),
                M3eMenuItem(
                  value: _FavoriteItemAction.copyLink,
                  label: context.l10n.copyLink,
                  icon: Icons.copy,
                ),
                if (isFolder)
                  M3eMenuItem(
                    value: _FavoriteItemAction.checkUpdate,
                    label: context.l10n.checkFavoriteFolderUpdateShort,
                    icon: Icons.folder_check,
                    enabled: !checking,
                  ),
                if (hasUpdate)
                  M3eMenuItem(
                    value: _FavoriteItemAction.clearUpdate,
                    label: context.l10n.clearFavoriteUpdateFlag,
                    icon: Icons.check_circle_unread,
                    enabled: !checking,
                  ),
              ],
            ),
            M3eMenuSection(
              items: [
                M3eMenuItem(
                  value: _FavoriteItemAction.edit,
                  label: context.l10n.editInfo,
                  icon: Icons.edit,
                ),
                M3eMenuItem(
                  value: _FavoriteItemAction.unfavorite,
                  label: context.l10n.unfavorite,
                  // 与首页 / 分享浏览菜单一致：星形划斜杠（Remix star-off-line）
                  icon: Icons.star_off_line,
                ),
              ],
            ),
          ],
        );
    if (!mounted || action == null) return;
    switch (action) {
      case _FavoriteItemAction.open:
        await _open(item);
      case _FavoriteItemAction.download:
        _downloadFavoriteFile(item);
      case _FavoriteItemAction.copyLink:
        await copyText(
          context,
          item.pwd.isEmpty
              ? item.ref
              : context.l10n.linkWithPassword(item.ref, item.pwd),
        );
      case _FavoriteItemAction.edit:
        await _editFavorite(item);
      case _FavoriteItemAction.checkUpdate:
        await _checkOneFolder(item);
      case _FavoriteItemAction.clearUpdate:
        await ref
            .read(favoriteMonitorProvider.notifier)
            .markFolderUpdateRead(item);
      case _FavoriteItemAction.unfavorite:
        setState(() => _removing.add(item.id));
        await Future<void>.delayed(const Duration(milliseconds: 220));
        if (!mounted) return;
        await _db.removeFavoriteById(item.id);
    }
  }

  Future<void> _editFavorite(FavoriteItem item) async {
    final l10n = context.l10n;
    final titleController = TextEditingController(text: item.title);
    final linkController = TextEditingController(text: item.ref);
    final pwdController = TextEditingController(text: item.pwd);
    String? linkError;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => formDialog(
          dialogContext,
          title: Text(l10n.editInfo),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                controller: titleController,
                decoration: InputDecoration(
                  labelText: l10n.favoriteTitle,
                  hintText: l10n.favoriteTitleHint,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                controller: linkController,
                onChanged: (_) {
                  if (linkError != null) {
                    setDialogState(() => linkError = null);
                  }
                },
                decoration: errorState(
                  context,
                  InputDecoration(labelText: l10n.shareLink),
                  linkError,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                controller: pwdController,
                decoration: InputDecoration(labelText: l10n.passwordOptional),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                final link = linkController.text.trim();
                if (link.isEmpty) {
                  setDialogState(() => linkError = l10n.pleasePasteShareLink);
                  return;
                }
                Navigator.of(dialogContext).pop();
                final pwd = pwdController.text.trim();
                _db.updateFavorite(
                  item.id,
                  title: titleController.text.trim(),
                  ref: link,
                  pwd: pwd,
                  requiresPassword: pwd.isNotEmpty,
                );
                // 修改后闪一下，和网盘列表一致
                setState(() => _pulse[item.id] = (_pulse[item.id] ?? 0) + 1);
              },
              child: Text(l10n.save),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(FavoriteItem item) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected.contains(item.id);
    final isFolder = item.kind == 'shareFolder';
    final hasUpdate =
        isFolder && item.folderHasUpdate && item.shareStatus.accessible;
    // 菜单要贴在被点的 ⋯ 下方，所以这里得拿到行 / 按钮各自的 context
    return Builder(
      builder: (BuildContext rowContext) => Md3ListItem(
        key: ValueKey('favorite-${item.id}'),
        removing: _removing.contains(item.id),
        pulse: _pulse[item.id] ?? 0,
        icon: isFolder ? Icons.folder : iconForFile(item.name),
        // 图标块底色与文件项一致，文件夹只换图标颜色
        iconColor: isFolder
            ? scheme.primary
            : fileIconColor(item.name, brightness: scheme.brightness),
        iconIndicator: hasUpdate && !selected
            ? _FavoriteUpdateDot(
                key: ValueKey('favorite-update-dot-${item.id}'),
                color: scheme.error,
              )
            : null,
        title: item.displayName,
        subtitle: _subtitle(item),
        semanticsType: isFolder
            ? l10n.folder
            : fileKindLabel(fileKindFor(item.name), l10n),
        titleMaxLines: 2,
        subtitleMaxLines: 2,
        selected: selected,
        onTap: () => _open(item),
        onLongPress: () => _enterSelection(id: item.id),
        // 鼠标：点图标块 = 进入多选并选中 / 已选中时取消选中
        onIconTap: iconTapFor(
          selected: selected,
          onTap: () => _open(item),
          onLongPress: () => _enterSelection(id: item.id),
        ),
        // 桌面端右键：与 ⋯ 菜单同一套操作（多选时不响应，和 ⋯ 一起隐藏）
        onSecondaryTap: _selecting
            ? null
            : (Offset position) =>
                  _itemOptions(item, rowContext, pointerPosition: position),
        // 已加入下载的分享文件：标题右侧显示一个「已加入下载」小标记
        badge: isFolder ? null : DownloadMarkIcon(markKey: item.ref, size: 16),
        // 多选时隐藏 ⋯，但保留占位：条目高度不会跳
        trailing: HideKeepingSpace(
          hidden: _selecting,
          child: Builder(
            builder: (BuildContext buttonContext) => M3eIconButton(
              tooltip: l10n.moreActions,
              icon: Icons.more_vert,
              onPressed: () => _itemOptions(item, buttonContext),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionActionButton({
    required String key,
    required String label,
    required VoidCallback onPressed,
  }) => TextButton(
    key: ValueKey(key),
    onPressed: onPressed,
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 16),
    ),
    child: Text(label, maxLines: 1, softWrap: false),
  );

  List<Widget> _sectionActions({
    required AppLocalizations l10n,
    required String keyPrefix,
    required List<FavoriteItem> items,
  }) {
    if (!_selecting) return const <Widget>[];
    final hasUnavailable = items.any(
      (item) => item.shareStatus == FavoriteShareStatus.unavailable,
    );
    return [
      if (hasUnavailable)
        _sectionActionButton(
          key: '$keyPrefix-select-unavailable',
          label: l10n.selectUnavailable,
          onPressed: () => _selectSection(items, unavailableOnly: true),
        ),
      _sectionActionButton(
        key: '$keyPrefix-select-all',
        label: l10n.select,
        onPressed: () => _selectSection(items),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final appearance = ref.watch(navigationAppearanceSettingsStateProvider);
    final checking = ref.watch(favoriteCheckRunningProvider);
    final hasUpdates = ref.watch(favoriteUpdateCountProvider) > 0;
    return ListenableBuilder(
      listenable: appearance.revision,
      builder: (context, _) => _buildPage(
        context,
        appearance.hideTopBar,
        _navigation,
        checking,
        hasUpdates,
      ),
    );
  }

  Widget _buildPage(
    BuildContext context,
    bool hideTopBar,
    NavigationState navigation,
    bool checking,
    bool hasUpdates,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final headerHeight = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final compactHeader = useCompactSectionHeader(context);
    final selectedCount = _selected.length;
    final folders = _visible(_folders);
    final files = _visible(_files);
    return PopScope(
      // 独立页面（_openView 打开的二级路由）没有外壳的返回处理：
      // 多选 / 搜索状态下返回先退出，再退出页面；
      // 位于底栏（首个路由）时交给外壳统一处理。
      // 注意不能用 tabIndex 判断：独立打开时它也带着同一个值。
      canPop: inRootShell(context) || (!_selecting && !_searching),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_selecting) {
          _exitSelection();
        } else if (_searching) {
          _exitSearch();
        }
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
                // 列表快速滑动条（可拖拽）
                child: FastScrollbar(
                  controller: _scroll,
                  // 顶栏是浮层：滑块从顶栏下方开始，底部让开底栏
                  padding: EdgeInsets.only(
                    top: headerHeight,
                    bottom: shellBottomBarInset(context),
                  ),
                  child: CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      // 顶栏不占布局，这里留出等高占位
                      SliverToBoxAdapter(child: SizedBox(height: headerHeight)),
                      if (_loading)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            // 底栏盖在正文上方时，空状态保持在可见区域居中
                            padding: EdgeInsets.only(
                              bottom: shellBottomBarInset(context),
                            ),
                            child: const Center(child: M3eLoadingIndicator()),
                          ),
                        )
                      else if (folders.isEmpty && files.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.only(
                              bottom: shellBottomBarInset(context),
                            ),
                            child: EmptyHint(
                              icon: Icons.star_border,
                              text: _filter.trim().isEmpty
                                  ? l10n.favoritesHint
                                  : l10n.filterResult,
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          // 紧凑标题不带顶部内边距，由页面补足 16dp；宽屏标题
                          // 自己承担这一档，避免再次叠加。
                          padding: EdgeInsets.fromLTRB(
                            16,
                            compactHeader ? 16 : 0,
                            16,
                            16,
                          ),
                          sliver: SliverMainAxisGroup(
                            slivers: [
                              if (folders.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: SectionHeader(
                                    key: const ValueKey(
                                      'favorites-folders-header',
                                    ),
                                    title: l10n.favoriteFolders,
                                    count: folders.length,
                                    compact: compactHeader,
                                    stableActionHeight: true,
                                    actions: _sectionActions(
                                      l10n: l10n,
                                      keyPrefix: 'favorites-folders',
                                      items: folders,
                                    ),
                                  ),
                                ),
                                // 懒加载：收藏多了也只构建可见部分
                                SegmentedSliverList(
                                  adaptive: true,
                                  // 幸存条目按 key 复用元素，删除后不重建
                                  findChildIndexCallback: childIndexLookup(
                                    folders,
                                    (item) =>
                                        ValueKey('favorite-entry-${item.id}'),
                                  ),
                                  itemCount: folders.length,
                                  isSelected: (index) =>
                                      _selected.contains(folders[index].id),
                                  itemBuilder: (context, index) => KeyedSubtree(
                                    key: ValueKey(
                                      'favorite-entry-${folders[index].id}',
                                    ),
                                    child: _tile(folders[index]),
                                  ),
                                ),
                                SliverToBoxAdapter(
                                  // 紧凑标题自身不带上边距，组间补足 16dp；
                                  // 宽屏由下一个标题自带这一档。
                                  child: SizedBox(
                                    height: compactHeader
                                        ? kPageContentBlockGap
                                        : 0,
                                  ),
                                ),
                              ],
                              if (files.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: SectionHeader(
                                    key: const ValueKey(
                                      'favorites-files-header',
                                    ),
                                    title: l10n.favoriteFiles,
                                    count: files.length,
                                    compact: compactHeader,
                                    stableActionHeight: true,
                                    actions: _sectionActions(
                                      l10n: l10n,
                                      keyPrefix: 'favorites-files',
                                      items: files,
                                    ),
                                  ),
                                ),
                                SegmentedSliverList(
                                  adaptive: true,
                                  findChildIndexCallback: childIndexLookup(
                                    files,
                                    (item) =>
                                        ValueKey('favorite-entry-${item.id}'),
                                  ),
                                  itemCount: files.length,
                                  isSelected: (index) =>
                                      _selected.contains(files[index].id),
                                  itemBuilder: (context, index) => KeyedSubtree(
                                    key: ValueKey(
                                      'favorite-entry-${files[index].id}',
                                    ),
                                    child: _tile(files[index]),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      // 底栏盖在正文上方（extendBody）时，补足列表末尾留白
                      // 空列表时不要加：占满高度的空状态 / 加载中占位已经算好
                      // 可见区域，再加这份留白会让空白提示能往下滑
                      if (folders.isNotEmpty || files.isNotEmpty)
                        SliverToBoxAdapter(
                          child: SizedBox(height: shellBottomBarInset(context)),
                        ),
                    ],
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
                // 点顶栏空白处回到列表顶部（按钮 / 输入框自行响应，不会误触）
                builder: (context) => GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _scrollToTop,
                  child: AppBar(
                    backgroundColor: Colors.transparent,
                    scrolledUnderElevation: 0,
                    leading: _searching
                        ? IconButton(
                            tooltip: l10n.closeSearch,
                            icon: const Icon(Icons.close),
                            onPressed: _exitSearch,
                          )
                        : ((ModalRoute.of(context)?.isFirst ?? true)
                              ? null
                              : const AppBarBackButton()),
                    // 标题 ↔ 搜索框带显示 / 隐藏动画（与分享浏览页一致）
                    title: AppBarSearchSwitcher(
                      searching: _searching,
                      title: Text(l10n.myFavorites),
                      searchField: TextField(
                        contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                        controller: _search,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: l10n.searchFavorites,
                          border: InputBorder.none,
                        ),
                        onChanged: (value) => setState(() => _filter = value),
                      ),
                    ),
                    actions: _searching
                        ? [SearchOptionsButton(settings: _searchSettings)]
                        : [
                            AppBarIconAction(
                              tooltip: l10n.search,
                              icon: Icons.search,
                              onPressed: () =>
                                  setState(() => _searching = true),
                            ),
                            Builder(
                              builder: (BuildContext anchorContext) =>
                                  AppBarIconAction(
                                    tooltip: l10n.sort,
                                    icon: Icons.sort,
                                    onPressed: () =>
                                        _showSortMenu(anchorContext),
                                  ),
                            ),
                            Builder(
                              builder: (BuildContext anchorContext) =>
                                  AppBarIconAction(
                                    tooltip: l10n.menu,
                                    icon: Icons.more_vert,
                                    onPressed: () => _showMenu(
                                      anchorContext,
                                      checking: checking,
                                      hasUpdates: hasUpdates,
                                    ),
                                  ),
                            ),
                          ],
                  ),
                ),
              ),
            ),
            // 多选顶栏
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
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _scrollToTop,
                      child: SizedBox(
                        height: headerHeight,
                        child: AppBar(
                          key: const ValueKey('favorites-selection-appbar'),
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
                      BatchAction(
                        icon: Icons.copy,
                        label: l10n.copyLink,
                        onPressed: selectedCount == 0
                            ? null
                            : _copySelectedLinks,
                      ),
                      BatchAction(
                        icon: Icons.delete_outline,
                        label: l10n.delete,
                        onPressed: selectedCount == 0 ? null : _deleteSelected,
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

class _FavoriteUpdateDot extends StatelessWidget {
  const _FavoriteUpdateDot({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    child: const SizedBox.square(dimension: 11),
  );
}

String favoriteItemSubtitle(FavoriteItem item, AppLocalizations l10n) {
  if (item.shareStatus == FavoriteShareStatus.unavailable) {
    return l10n.favoriteShareUnavailable;
  }
  if (item.shareStatus == FavoriteShareStatus.passwordChanged) {
    return l10n.favoritePasswordChanged;
  }
  if (item.kind == 'shareFolder') {
    if (!item.folderHasUpdate) return '';
    final snapshot = item.folderSnapshot;
    if (snapshot is HeadFavoriteFolderSnapshot &&
        snapshot.head.time.isNotEmpty) {
      return l10n.favoriteFolderUpdated(snapshot.head.time);
    }
    return l10n.favoriteFolderUpdatedNoTime;
  }
  if (item.size.isEmpty) return '';
  return prettyLzSize(item.size);
}

String favoriteCheckResultMessage(
  AppLocalizations l10n,
  FavoriteMonitorRunResult result,
  FavoriteCheckReportMode mode,
) {
  if (mode == FavoriteCheckReportMode.singleUpdate) {
    if (result.failed > 0) return l10n.favoriteCheckSingleFailed;
    return result.updated > 0
        ? l10n.favoriteCheckSingleUpdated
        : l10n.favoriteCheckSingleNoUpdate;
  }

  if (result.total == 0) {
    return mode == FavoriteCheckReportMode.access
        ? l10n.favoriteCheckAccessNone
        : l10n.favoriteCheckNoFolders;
  }

  final base = switch (mode) {
    FavoriteCheckReportMode.access =>
      result.invalid > 0
          ? l10n.favoriteCheckAccessFound(result.invalid)
          : l10n.favoriteCheckAccessNone,
    FavoriteCheckReportMode.batchUpdates =>
      result.updated > 0
          ? l10n.favoriteCheckBatchUpdates(result.updated)
          : l10n.favoriteCheckBatchNoUpdates,
    FavoriteCheckReportMode.singleUpdate => l10n.favoriteCheckSingleNoUpdate,
  };
  return result.failed > 0
      ? '$base${l10n.favoriteCheckFailureSuffix(result.failed)}'
      : base;
}
