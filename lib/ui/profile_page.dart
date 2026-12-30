import 'dart:async';
import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:flutter_riverpod/flutter_riverpod.dart' as riverpod;
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';

import '../core/account_state.dart';
import '../core/account_session.dart';
import '../core/api/lanzou_client.dart';
import '../core/backup/backup_sections.dart';
import '../core/data/account_store.dart';
import '../core/navigation_appearance_settings_state.dart';
import '../core/navigation_state.dart';
import '../core/transfer/transfer_manager_provider.dart';
import '../core/update/update_service.dart';
import '../l10n/l10n.dart';
import 'about_page.dart';
import 'app_icons.dart';
import 'backup_page.dart';
import 'backup_options_page.dart';
import 'common.dart';
import 'login_page.dart';
import 'licenses_page.dart';
import 'm3e.dart';
import 'mcp_settings_page.dart';
import 'predictive_back_transitions.dart';
import 'reduce_motion.dart';
import 'scroll_tint.dart';
import 'settings_page.dart';
import 'top_level_transition.dart';
import 'update_page.dart';
import 'web_page.dart';

enum _ProfileDeepPage { backupOptions, licenseDetail }

enum _ProfilePaneTransition { topLevel, forward, backward }

enum _ProfileLayout { compact, medium, large }

const Object _profileRootListKey = 'profile-root-list';

/// 一个逻辑页面在转场中需要的不可变身份；退场条目据此继续显示旧标题、
/// 旧动作和旧卡片，而不读取已经切换后的父级字段。
class _ProfilePaneSnapshot {
  const _ProfilePaneSnapshot({
    required this.detail,
    required this.scrollKey,
    required this.switcherKey,
    this.subPage,
    this.deepPage,
    this.deepTitle,
    this.licensePackage,
  });

  final _ProfileDetail detail;
  final ProfileSubPage? subPage;
  final _ProfileDeepPage? deepPage;
  final String? deepTitle;
  final LicensePackageGroup? licensePackage;
  final Object scrollKey;
  final Object switcherKey;
}

bool _usesDesktopMotion(BuildContext context) {
  final platform = Theme.of(context).platform;
  return platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;
}

/// 「我的」页内层级转场是否使用横向 Shared Axis：
/// PC 沿用桌面动效；移动端仅在 list-detail 两栏态的右窗格内启用，
/// 单栏态继续用 Cupertino。
bool _usesSharedAxisPaneMotion(BuildContext context, _ProfileLayout layout) {
  return layout == _ProfileLayout.large || _usesDesktopMotion(context);
}

Widget _sharedAxisPaneTransitionBuilder(
  Widget child,
  Animation<double> primaryAnimation,
  Animation<double> secondaryAnimation,
) {
  return SharedAxisTransition(
    animation: primaryAnimation,
    secondaryAnimation: secondaryAnimation,
    transitionType: SharedAxisTransitionType.horizontal,
    fillColor: Colors.transparent,
    child: child,
  );
}

Widget _cupertinoPaneTransitionBuilder(
  Widget child,
  Animation<double> primaryAnimation,
  Animation<double> secondaryAnimation,
) {
  return CupertinoPageTransition(
    primaryRouteAnimation: primaryAnimation,
    secondaryRouteAnimation: secondaryAnimation,
    linearTransition: false,
    child: child,
  );
}

/// 移动端沿用应用主题里的 Cupertino 路由转场；PC 端（含 macOS）统一使用
/// 横向 Shared Axis，并让前一页也采用同样转场，而不是混入桌面 Zoom。
class _ProfileDetailRoute extends LanCloudPageRoute<void> {
  _ProfileDetailRoute({
    required this.usesDesktopMotion,
    this.instant = false,
    required super.builder,
    super.settings,
  });

  final bool usesDesktopMotion;

  /// 仅用于宽度变化后重建现有路由栈：入场直接到位，避免宽度动画叠加
  /// 页间转场；之后用户主动返回仍使用正常反向时长。
  final bool instant;

  @override
  Duration get transitionDuration =>
      instant ? Duration.zero : super.transitionDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!usesDesktopMotion) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return SharedAxisTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      transitionType: SharedAxisTransitionType.horizontal,
      fillColor: Colors.transparent,
      child: child,
    );
  }

  @override
  DelegatedTransitionBuilder? get delegatedTransition => usesDesktopMotion
      ? _delegatedSharedAxisTransition
      : super.delegatedTransition;

  /// 让被新详情页覆盖的旧页也使用 SharedAxis；固定背景色留在渐隐层之外，
  /// 避免两级页面交接时露出 Navigator 的黑色底。
  ///
  /// 每个路由实例持有独立的方法闭包，确保连续压入多个详情页时，上一页不会
  /// 因委托函数相等而被 Flutter 判定为“无需更新委托”。
  Widget? _delegatedSharedAxisTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SharedAxisTransition(
        animation: animation,
        secondaryAnimation: secondaryAnimation,
        transitionType: SharedAxisTransitionType.horizontal,
        fillColor: Colors.transparent,
        child: child,
      ),
    );
  }
}

/// 页内层级前进 / 返回（Shared Axis 或 Cupertino）的转场时长。
const Duration _kProfilePaneTransitionDuration = Duration(milliseconds: 300);

/// 每个逻辑页面独立持有顶栏收起比例与滚动变色进度，避免新页面继承旧页位置。
class _ProfileTopBarProgress extends ChangeNotifier
    implements ValueListenable<double> {
  _ProfileTopBarProgress({double initialValue = 0})
    : _value = initialValue.clamp(0.0, 1.0).toDouble() {
    _ticker = Ticker(_tick, debugLabel: 'profile-top-bar-progress');
  }

  final ValueNotifier<double> tint = ValueNotifier<double>(0);
  late final Ticker _ticker;

  double _value;
  double _from = 0;
  double _elapsedMicros = 0;
  static const Duration _revealDuration = Duration(milliseconds: 240);

  @override
  double get value => _value;

  void _setValue(double next) {
    final clamped = next.clamp(0.0, 1.0).toDouble();
    if (_value == clamped) return;
    _value = clamped;
    notifyListeners();
  }

  void setFromScroll(double next) {
    if (_ticker.isActive) _ticker.stop();
    _setValue(next);
  }

  void setTint(double next) {
    final clamped = next.clamp(0.0, 1.0).toDouble();
    if (tint.value != clamped) tint.value = clamped;
  }

  void reveal({required bool reduceMotion}) {
    if (_value <= 0 || _ticker.isActive) return;
    if (reduceMotion) {
      _ticker.stop();
      _setValue(0);
      return;
    }
    _ticker.stop();
    _from = _value;
    _elapsedMicros = 0;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    _elapsedMicros = elapsed.inMicroseconds.toDouble();
    final total = _revealDuration.inMicroseconds;
    final t = total <= 0
        ? 1.0
        : (_elapsedMicros / total).clamp(0.0, 1.0).toDouble();
    _setValue(_from * (1 - Curves.easeOutCubic.transform(t)));
    if (t >= 1) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    tint.dispose();
    super.dispose();
  }
}

enum _AccountSwitcherAction { updateCurrentAccount }

enum _PersonalCenterTarget { web, mobile }

Future<_PersonalCenterTarget?> _showPersonalCenterPicker(BuildContext context) {
  final l10n = context.l10n;
  return showDialog<_PersonalCenterTarget>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.choosePersonalCenter),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      content: SingleChildScrollView(
        child: DialogListGroup(
          children: [
            ListTile(
              title: Text(l10n.personalCenterWeb),
              subtitle: Text(l10n.personalCenterWebSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(dialogContext).pop(_PersonalCenterTarget.web),
            ),
            ListTile(
              title: Text(l10n.personalCenterMobile),
              subtitle: Text(l10n.personalCenterMobileSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(dialogContext).pop(_PersonalCenterTarget.mobile),
            ),
          ],
        ),
      ),
    ),
  );
}

({String title, String? subtitle}) _accountPresentation(
  AppLocalizations l10n,
  Account account,
) {
  final nickname = account.nickname.trim();
  final username = account.username.trim();
  if (nickname.isNotEmpty && username.isNotEmpty) {
    return (title: nickname, subtitle: username);
  }
  if (nickname.isNotEmpty) return (title: nickname, subtitle: null);
  if (username.isNotEmpty) return (title: username, subtitle: null);
  return (title: l10n.userUid(account.uid), subtitle: null);
}

/// 切换账号会中断上传时使用的确认弹窗。
Future<bool> showAccountSwitchUploadDialog(
  BuildContext context, {
  required int count,
}) async {
  final l10n = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.switchAccountUploadsTitle),
      content: Text(l10n.switchAccountUploadsMessage(count)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('switch-account-upload-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.continueLabel),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// 「我的」视图：账号卡片 + 网页版/回收站 + 设置/关于。
/// 既作为底栏视图，也可作为独立路由打开。
class ProfilePage extends riverpod.ConsumerStatefulWidget {
  const ProfilePage({super.key, this.tabIndex});

  /// 外壳中的 page 视图下标；作为独立路由打开时为 null。
  final int? tabIndex;

  @override
  riverpod.ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends riverpod.ConsumerState<ProfilePage>
    with AutomaticKeepAliveClientMixin {
  /// 切到别的视图再切回来时保留本页状态（含列表滚动位置）。
  /// 「我的」在底栏最边上，PageView 只会保活相邻页，不声明就每次都会重建。
  @override
  bool get wantKeepAlive => true;

  /// 列表滚动位置：切到别的视图再切回来时保留（和首页 / 网盘等页面一致）。
  final ScrollController _scroll = ScrollController();

  /// 窄屏详情对应的真实路由栈；顺序与逻辑层级一致，底层是类别 / 关于 / 更新。
  final List<MaterialPageRoute<void>> _narrowRoutes = [];
  final Map<MaterialPageRoute<void>, _ProfilePaneSnapshot>
  _narrowRouteSnapshots = {};

  /// 因跨宽或逻辑替换而程序移除的路由，不再回滚逻辑位置。
  final Set<MaterialPageRoute<void>> _discardingNarrowRoutes = {};

  _ProfileLayout? _lastLayout;
  bool _wideRouteSyncPending = false;
  bool _restoringNarrowRoutes = false;

  /// 窄屏当前页面的顶栏变色进度，由该页自己的 ScrollTint 回报。
  final ValueNotifier<double> _singlePaneTint = ValueNotifier<double>(0);

  /// 每个逻辑详情页 / 中宽屏单栏页各自持有的顶栏进度。
  final Map<Object, _ProfileTopBarProgress> _topBarProgresses = {};
  _ProfileTopBarProgress? _activeEmbeddedProgress;

  /// 两栏时左窗格宽度的下限 / 上限；实际宽度按最长条目实测，见
  /// [_listPaneWidthFor]。
  static const double _listPaneWidthMin = 180;
  static const double _listPaneWidthMax = 320;

  /// 当前选中的详情（默认「账号」，与 M3「父-子」列表-详情一致）。
  _ProfileDetail _detail = _ProfileDetail.account;

  /// 当前详情层打开的二级页（高级覆盖项 / 备份与恢复 / 开源许可）；
  /// null = 停在类别层。列表-详情的第三层。
  ProfileSubPage? _subPage;

  /// 当前详情层第三级内容：备份选项 / 许可详情。
  _ProfileDeepPage? _deepPage;
  String? _deepTitle;

  Completer<BackupOptionsResult?>? _backupOptionsCompleter;
  BackupOptionsController? _backupOptionsController;
  Set<BackupSection> _backupInitialSections = const <BackupSection>{};
  String _backupInitialPassphrase = '';
  Future<bool> Function()? _backupVerifySensitive;
  String _backupConfirmLabel = '';

  LicensePackageGroup? _licensePackage;

  /// 大宽屏左栏切类别使用 Top level；层级前进 / 返回在 list-detail 右窗格
  /// 与 PC 端用 Shared Axis，移动端单栏态用 Cupertino。
  _ProfilePaneTransition _paneTransition = _ProfilePaneTransition.topLevel;

  /// 设置类别详情顶栏上的搜索状态：搜索只针对当前类别。
  bool _searching = false;
  final TextEditingController _search = TextEditingController();

  /// 备份与恢复（窗格内）的网络操作进度：显示成顶栏底下那条线。
  final ValueNotifier<bool> _subPageProgress = ValueNotifier<bool>(false);

  /// 详情内容的焦点节点：切类别 / 进二级页 / 从二级页返回后，把键盘焦点
  /// 移进详情区（见 [_focusDetailPane]）。
  /// skipTraversal：它只是落点，不占一个 Tab 位置——Tab 从这里直接进入
  /// 详情区里的第一个可聚焦控件。
  late final FocusNode _paneFocus = FocusNode(
    debugLabel: 'profile-detail-pane',
  );

  /// 页内各级详情各自的滚动控制器：切走再切回时滚动位置不丢。
  /// 键 = (类别, 二级页)：三级内容各自记住自己的滚动位置。
  final Map<Object, ScrollController> _paneScrolls = {};

  /// 窄屏路由页使用独立控制器，避免跨宽时同一控制器短暂同时挂在
  /// 正在移除的路由与页内窗格上。
  final Map<Object, ScrollController> _routeScrolls = {};

  /// 当前详情内容的滚动控制器键（类别 + 二级页）。
  Object get _paneKey => (_detail, _subPage, _deepPage, _licensePackage?.name);

  /// 当前是否位于「我的」的详情层。宽度变化只改变它的呈现方式。
  bool get _hasActiveDetail =>
      _detail != _ProfileDetail.account ||
      _subPage != null ||
      _deepPage != null;

  void _handleSinglePaneTint(double value) {
    if (_singlePaneTint.value == value) return;
    _singlePaneTint.value = value;
  }

  /// 页内切换身份。备份选项是备份内容发起的异步子页，进入后要保留
  /// [BackupContent] 的 State，否则确认选项后的保存/落盘 continuation 会
  /// 因原 State 已卸载而直接返回；因此备份内的深层切换由
  /// [_ProfilePaneReveal] 在原位完成，不再更换外层窗格 key。
  Object get _paneSwitcherKey =>
      _subPage == ProfileSubPage.backup ? (_detail, _subPage) : _paneKey;

  _ProfilePaneSnapshot _snapshotForBase(_ProfileDetail detail) {
    final key = (detail, null, null, null);
    return _ProfilePaneSnapshot(
      detail: detail,
      scrollKey: key,
      switcherKey: key,
    );
  }

  _ProfilePaneSnapshot _snapshotForSub(
    _ProfileDetail detail,
    ProfileSubPage subPage,
  ) {
    final key = (detail, subPage, null, null);
    return _ProfilePaneSnapshot(
      detail: detail,
      subPage: subPage,
      scrollKey: key,
      switcherKey: key,
    );
  }

  _ProfilePaneSnapshot _snapshotCurrent() => _ProfilePaneSnapshot(
    detail: _detail,
    subPage: _subPage,
    deepPage: _deepPage,
    deepTitle: _deepTitle,
    licensePackage: _licensePackage,
    scrollKey: _paneKey,
    switcherKey: _paneSwitcherKey,
  );

  List<_ProfilePaneSnapshot> _snapshotStack() {
    final snapshots = <_ProfilePaneSnapshot>[_snapshotForBase(_detail)];
    final sub = _subPage;
    if (sub != null) {
      snapshots.add(_snapshotForSub(_detail, sub));
      if (_deepPage != null) snapshots.add(_snapshotCurrent());
    }
    return snapshots;
  }

  ScrollController _paneScroll(Object key) =>
      _paneScrolls.putIfAbsent(key, () => ScrollController());

  ScrollController _routeScroll(Object key) =>
      _routeScrolls.putIfAbsent(key, () => ScrollController());

  ScrollController _scrollFor(
    _ProfilePaneSnapshot snapshot, {
    required bool routeMode,
  }) => routeMode
      ? _routeScroll(('route', snapshot.scrollKey))
      : _paneScroll(snapshot.scrollKey);

  /// 外壳导航状态：用于注册返回处理器。
  late final NavigationState _navigation;

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(navigationStateProvider);
    if (widget.tabIndex != null) {
      _navigation.activeTab.addListener(_onActiveTabChanged);
    }
    _subPageProgress.addListener(_onSubPageProgress);
    // 账号切换或独立打开的页面销毁后，下一份「我的」页从默认账号层开始。
    // 放到首帧后同步，避免在父级构建期间通知外壳重建。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishProfileBack();
    });
  }

  void _onSubPageProgress() {
    if (mounted) setState(() {});
  }

  bool get _isProfileViewActive =>
      widget.tabIndex == null || _navigation.activeTab.value == widget.tabIndex;

  void _onActiveTabChanged() {
    if (!mounted || !_isProfileViewActive) return;
    if (_layoutFor(context) != _ProfileLayout.compact ||
        _narrowRoutes.isNotEmpty ||
        !_hasActiveDetail) {
      return;
    }
    unawaited(_restoreNarrowRoutes());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final layout = _layoutFor(context);
    final previous = _lastLayout;
    _lastLayout = layout;
    if (layout != _ProfileLayout.medium && layout != _ProfileLayout.large) {
      _activeEmbeddedProgress = null;
    }
    if (previous == null || previous == layout) return;
    final crossingShellRegion =
        (previous == _ProfileLayout.compact) !=
        (layout == _ProfileLayout.compact);
    if (!crossingShellRegion) return;
    if (layout == _ProfileLayout.large && _narrowRoutes.isNotEmpty) {
      _wideRouteSyncPending = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncNarrowRoutesForLayout(layout);
    });
  }

  @override
  void dispose() {
    _subPageProgress.removeListener(_onSubPageProgress);
    _navigation.activeTab.removeListener(_onActiveTabChanged);
    _subPageProgress.dispose();
    final backupCompleter = _backupOptionsCompleter;
    if (backupCompleter != null && !backupCompleter.isCompleted) {
      backupCompleter.complete(null);
    }
    _backupOptionsController?.dispose();
    _paneFocus.dispose();
    // 别把已经失效的回调留在外壳上
    if (_navigation.onProfileBack == _handleProfileBack) {
      _navigation.onProfileBack = null;
    }
    for (final controller in _paneScrolls.values) {
      controller.dispose();
    }
    for (final controller in _routeScrolls.values) {
      controller.dispose();
    }
    _activeEmbeddedProgress = null;
    for (final progress in _topBarProgresses.values) {
      progress.dispose();
    }
    _search.dispose();
    _scroll.dispose();
    _singlePaneTint.dispose();
    super.dispose();
  }

  void _openWeb(
    BuildContext context,
    String url,
    String title, {
    bool enableLanzouMobileProfileCompatibility = false,
  }) {
    final account = ref.read(accountStateProvider).store.active;
    Navigator.of(context).push(
      LanCloudPageRoute<void>(
        builder: (_) => WebPage(
          title: title,
          url: url,
          cookie: account?.cookie,
          enableLanzouMobileProfileCompatibility:
              enableLanzouMobileProfileCompatibility,
        ),
      ),
    );
  }

  /// 点顶栏空白处回到当前窗格顶部（与网盘页一致）。
  void _scrollToTop(ScrollController controller) {
    if (!controller.hasClients) return;
    controller.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _resetSinglePaneTint() {
    if (_singlePaneTint.value != 0) _singlePaneTint.value = 0;
  }

  _ProfileLayout _layoutFor(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < kLargeLayoutBreakpoint) return _ProfileLayout.compact;
    if (width < kProfileTwoPaneBreakpoint) return _ProfileLayout.medium;
    return _ProfileLayout.large;
  }

  _ProfileTopBarProgress _topBarFor(Object key, {double initialValue = 0}) {
    final existing = _topBarProgresses[key];
    if (existing != null) return existing;
    final progress = _ProfileTopBarProgress(initialValue: initialValue);
    progress.addListener(() {
      if (mounted && identical(progress, _activeEmbeddedProgress)) {
        _navigation.setTopBarHideFromScroll(progress.value);
      }
    });
    _topBarProgresses[key] = progress;
    return progress;
  }

  _ProfileTopBarProgress _rootListProgress() => _topBarFor(
    _profileRootListKey,
    initialValue: _navigation.topBarHide.value,
  );

  _ProfileTopBarProgress _snapshotProgress(_ProfilePaneSnapshot snapshot) =>
      _topBarFor(snapshot.scrollKey);

  /// 外壳卡片与裁剪层只跟随当前活动页；页面自己仍读取各自的进度对象。
  void _bindEmbeddedProgress(_ProfileTopBarProgress progress) {
    if (identical(_activeEmbeddedProgress, progress)) return;
    _activeEmbeddedProgress = progress;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_activeEmbeddedProgress, progress)) return;
      _navigation.setTopBarHideFromScroll(progress.value);
    });
  }

  PageTransitionSwitcherTransitionBuilder _paneTransitionBuilder(
    BuildContext context,
    _ProfilePaneTransition transition, {
    required _ProfileLayout layout,
  }) {
    if (transition == _ProfilePaneTransition.topLevel) {
      return topLevelTransitionBuilder;
    }
    return _usesSharedAxisPaneMotion(context, layout)
        ? _sharedAxisPaneTransitionBuilder
        : _cupertinoPaneTransitionBuilder;
  }

  Duration _paneTransitionDuration(
    BuildContext context, {
    required bool topLevel,
  }) {
    if (reduceMotionOf(context)) return Duration.zero;
    return topLevel
        ? kTopLevelTransitionDuration
        : _kProfilePaneTransitionDuration;
  }

  MaterialPageRoute<void> _createNarrowRoute(
    _ProfilePaneSnapshot snapshot, {
    bool instant = false,
  }) {
    final name = [
      'profile-detail',
      snapshot.detail.name,
      if (snapshot.subPage != null) snapshot.subPage!.name,
      if (snapshot.deepPage != null) snapshot.deepPage!.name,
    ].join('/');
    return _ProfileDetailRoute(
      usesDesktopMotion: _usesDesktopMotion(context),
      instant: instant,
      settings: RouteSettings(name: name),
      builder: (_) => _ProfileRoutePage(
        host: this,
        snapshot: snapshot,
        progress: _snapshotProgress(snapshot),
      ),
    );
  }

  void _watchNarrowRoute(
    MaterialPageRoute<void> route,
    _ProfilePaneSnapshot snapshot,
  ) {
    unawaited(
      route.popped.then((_) {
        if (!mounted) return;
        _narrowRoutes.remove(route);
        _narrowRouteSnapshots.remove(route);
        if (_discardingNarrowRoutes.remove(route)) return;
        _rollbackNarrowSnapshot(snapshot);
      }),
    );
  }

  void _pushNarrowRoute(
    _ProfilePaneSnapshot snapshot, {
    bool replace = false,
    bool instant = false,
  }) {
    final navigator = Navigator.of(context);
    final replacing = replace && _narrowRoutes.isNotEmpty;
    final route = _createNarrowRoute(snapshot, instant: instant);
    _narrowRouteSnapshots[route] = snapshot;
    _watchNarrowRoute(route, snapshot);
    if (replacing) {
      final oldRoute = _narrowRoutes.removeLast();
      _discardingNarrowRoutes.add(oldRoute);
      _narrowRoutes.add(route);
      unawaited(navigator.pushReplacement<void, void>(route));
      return;
    }
    _narrowRoutes.add(route);
    unawaited(navigator.push<void>(route));
  }

  void _discardTopNarrowRoute() {
    if (_narrowRoutes.isEmpty) return;
    final route = _narrowRoutes.removeLast();
    _discardingNarrowRoutes.add(route);
    unawaited(Navigator.of(context).maybePop());
  }

  void _rollbackNarrowSnapshot(_ProfilePaneSnapshot snapshot) {
    if (!mounted) return;
    if (snapshot.deepPage != null) {
      final completer = _backupOptionsCompleter;
      final controller = _backupOptionsController;
      setState(_clearDeepPageFields);
      _disposePaneController(controller);
      if (completer != null && !completer.isCompleted) {
        completer.complete(null);
      }
    } else if (snapshot.subPage != null) {
      setState(() {
        _subPage = null;
        _paneTransition = _ProfilePaneTransition.backward;
      });
    } else {
      setState(() {
        _detail = _ProfileDetail.account;
        _subPage = null;
        _paneTransition = _ProfilePaneTransition.backward;
        _searching = false;
        _search.clear();
      });
    }
    _publishProfileBack();
    _showTopBar();
  }

  void _syncNarrowRoutesForLayout(_ProfileLayout layout) {
    if (!mounted) return;
    if (layout != _ProfileLayout.compact) {
      if (_narrowRoutes.isEmpty) {
        if (_wideRouteSyncPending) {
          setState(() => _wideRouteSyncPending = false);
        }
        return;
      }
      final routes = List<MaterialPageRoute<void>>.of(_narrowRoutes);
      _narrowRoutes.clear();
      final navigator = Navigator.of(context);
      for (final route in routes.reversed) {
        _discardingNarrowRoutes.add(route);
        _narrowRouteSnapshots.remove(route);
        navigator.removeRoute(route);
      }
      if (_wideRouteSyncPending && mounted) {
        setState(() => _wideRouteSyncPending = false);
      }
      return;
    }
    if (_wideRouteSyncPending && mounted) {
      setState(() => _wideRouteSyncPending = false);
    }
    if (_narrowRoutes.isNotEmpty ||
        !_hasActiveDetail ||
        !_isProfileViewActive) {
      return;
    }
    unawaited(_restoreNarrowRoutes());
  }

  Future<void> _restoreNarrowRoutes() async {
    if (_restoringNarrowRoutes) return;
    _restoringNarrowRoutes = true;
    try {
      for (final snapshot in _snapshotStack()) {
        if (!mounted ||
            _layoutFor(context) != _ProfileLayout.compact ||
            !_isProfileViewActive) {
          return;
        }
        _pushNarrowRoute(snapshot, instant: true);
        // 同一帧连续压入多个 MaterialPageRoute 会让 Navigator 的路由安装与
        // Hero/Semantics 清理交错；每层等下一帧再压入，宽窄恢复更稳定。
        final nextFrame = Completer<void>();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!nextFrame.isCompleted) nextFrame.complete();
        });
        await nextFrame.future;
      }
    } finally {
      _restoringNarrowRoutes = false;
    }
  }

  void _select(_ProfileDetail detail) {
    if (_detail == detail) return;
    final layout = _layoutFor(context);
    final compact = layout == _ProfileLayout.compact;
    _discardDeepPage();
    if (!compact) _resetSinglePaneTint();
    setState(() {
      _detail = detail;
      // 换类别 = 回到类别层（关掉可能开着的二级页）
      _subPage = null;
      _paneTransition = layout == _ProfileLayout.large
          ? _ProfilePaneTransition.topLevel
          : _ProfilePaneTransition.forward;
      // 切换窗格内容时收掉搜索：搜索只服务于「当前设置类别」
      _searching = false;
      _search.clear();
    });
    _publishProfileBack();
    if (compact) {
      _pushNarrowRoute(
        _snapshotForBase(detail),
        replace: _narrowRoutes.isNotEmpty,
      );
    }
    _showTopBar();
    if (!compact) _focusDetailPane();
  }

  /// 打开设置二级页（高级覆盖项 / 备份与恢复），内容进当前详情层。
  void _openSubPage(ProfileSubPage sub) {
    _discardDeepPage();
    final compact = _layoutFor(context) == _ProfileLayout.compact;
    if (!compact) _resetSinglePaneTint();
    setState(() {
      _subPage = sub;
      _paneTransition = _ProfilePaneTransition.forward;
      _searching = false;
      _search.clear();
    });
    _publishProfileBack();
    if (compact && _narrowRoutes.isNotEmpty) {
      _pushNarrowRoute(_snapshotCurrent());
    }
    _showTopBar();
    if (!compact) _focusDetailPane();
  }

  void _closeSubPage() {
    if (_deepPage != null) {
      _closeDeepPage();
      return;
    }
    if (_subPage == null) return;
    _resetSinglePaneTint();
    setState(() {
      _subPage = null;
      _paneTransition = _ProfilePaneTransition.backward;
    });
    _publishProfileBack();
    _showTopBar();
    _focusDetailPane();
  }

  /// 从单个类别 / 关于 / 更新退回默认层。窄屏 / 中宽屏回到「我的」列表，
  /// 大宽屏右窗格回到「账号管理」。
  void _popDetailToAccount() {
    if (_detail == _ProfileDetail.account && _subPage == null) return;
    _discardDeepPage();
    _resetSinglePaneTint();
    setState(() {
      _detail = _ProfileDetail.account;
      _subPage = null;
      _paneTransition = _ProfilePaneTransition.backward;
      _searching = false;
      _search.clear();
    });
    _publishProfileBack();
    _showTopBar();
    _focusDetailPane();
  }

  void _discardDeepPage() {
    final completer = _backupOptionsCompleter;
    final controller = _backupOptionsController;
    if (_deepPage == null && completer == null && controller == null) return;
    _clearDeepPageFields();
    _disposePaneController(controller);
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
  }

  void _clearDeepPageFields() {
    _deepPage = null;
    _deepTitle = null;
    _backupOptionsCompleter = null;
    _backupOptionsController = null;
    _backupInitialSections = const <BackupSection>{};
    _backupInitialPassphrase = '';
    _backupVerifySensitive = null;
    _backupConfirmLabel = '';
    _licensePackage = null;
  }

  void _disposePaneController(BackupOptionsController? controller) {
    if (controller == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  void _closeDeepPage() {
    if (_deepPage == null) return;
    final completer = _backupOptionsCompleter;
    final controller = _backupOptionsController;
    _resetSinglePaneTint();
    setState(() {
      _clearDeepPageFields();
      _paneTransition = _ProfilePaneTransition.backward;
    });
    _disposePaneController(controller);
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    _publishProfileBack();
    _showTopBar();
    _focusDetailPane();
  }

  Future<BackupOptionsResult?> _openBackupOptionsInPane(
    BuildContext context, {
    required Set<BackupSection> initialSections,
    required String confirmLabel,
    String? title,
    String initialPassphrase = '',
    Future<bool> Function()? verifySensitive,
  }) {
    _discardDeepPage();
    final compact = _layoutFor(context) == _ProfileLayout.compact;
    if (!compact) _resetSinglePaneTint();
    final completer = Completer<BackupOptionsResult?>();
    final controller = BackupOptionsController();
    setState(() {
      _deepPage = _ProfileDeepPage.backupOptions;
      _deepTitle = title ?? context.l10n.backupOptions;
      _backupOptionsCompleter = completer;
      _backupOptionsController = controller;
      _backupInitialSections = {...initialSections};
      _backupInitialPassphrase = initialPassphrase;
      _backupVerifySensitive = verifySensitive;
      _backupConfirmLabel = confirmLabel;
      _licensePackage = null;
      _paneTransition = _ProfilePaneTransition.forward;
    });
    _publishProfileBack();
    if (compact && _narrowRoutes.isNotEmpty) {
      _pushNarrowRoute(_snapshotCurrent());
    }
    _showTopBar();
    if (!compact) _focusDetailPane();
    return completer.future;
  }

  void _completeBackupOptions(BackupOptionsResult result) {
    final completer = _backupOptionsCompleter;
    final controller = _backupOptionsController;
    if (completer == null) return;
    final compact = _layoutFor(context) == _ProfileLayout.compact;
    setState(() {
      _clearDeepPageFields();
      _paneTransition = _ProfilePaneTransition.backward;
    });
    _disposePaneController(controller);
    if (!completer.isCompleted) completer.complete(result);
    _publishProfileBack();
    if (compact && _narrowRoutes.isNotEmpty) {
      _discardTopNarrowRoute();
    }
    _showTopBar();
    if (!compact) _focusDetailPane();
  }

  void _openLicensePackage(LicensePackageGroup package) {
    final compact = _layoutFor(context) == _ProfileLayout.compact;
    if (!compact) _resetSinglePaneTint();
    setState(() {
      _deepPage = _ProfileDeepPage.licenseDetail;
      _deepTitle = package.name;
      _licensePackage = package;
      _paneTransition = _ProfilePaneTransition.forward;
    });
    _publishProfileBack();
    if (compact && _narrowRoutes.isNotEmpty) {
      _pushNarrowRoute(_snapshotCurrent());
    }
    _showTopBar();
    if (!compact) _focusDetailPane();
  }

  /// 切窗格内容时把（可能已被滚走的）顶栏调出来：
  /// 「滑动时收起顶栏」开着时，否则新视图会带着收起的顶栏出现，
  /// 用户看不到标题 / 搜索 / 返回。
  void _showTopBar() {
    final layout = _layoutFor(context);
    if (layout == _ProfileLayout.compact && _narrowRoutes.isEmpty) {
      _navigation.animateBarsHide(0, reduceMotion: reduceMotionOf(context));
      return;
    }
    final progress = layout == _ProfileLayout.medium && !_hasActiveDetail
        ? _rootListProgress()
        : _snapshotProgress(_snapshotCurrent());
    progress.reveal(reduceMotion: reduceMotionOf(context));
  }

  /// 返回动作一开始就展开目标页顶栏，让旧页在退场转场期间就回到正确位置；
  /// 不等路由反向动画结束后才补一段展开。
  void _prepareNarrowRoutePop(MaterialPageRoute<void>? route) {
    if (!mounted) return;
    final popped = route == null ? null : _narrowRouteSnapshots[route];
    final current = _snapshotCurrent();
    if (popped != null && popped.scrollKey != current.scrollKey) {
      final layout = _layoutFor(context);
      if (layout == _ProfileLayout.compact && _narrowRoutes.isEmpty) {
        _navigation.animateBarsHide(0, reduceMotion: reduceMotionOf(context));
      } else {
        final progress = layout == _ProfileLayout.medium && !_hasActiveDetail
            ? _rootListProgress()
            : _snapshotProgress(current);
        progress.reveal(reduceMotion: reduceMotionOf(context));
      }
      return;
    }
    final stack = _snapshotStack();
    if (stack.length <= 1) {
      _navigation.animateBarsHide(0, reduceMotion: reduceMotionOf(context));
      return;
    }
    _snapshotProgress(stack[stack.length - 2])
        .reveal(reduceMotion: reduceMotionOf(context));
  }

  /// 详情内容换了之后，把键盘焦点带进详情区：大宽屏里内容换了焦点不能留在
  /// 左窗格，否则键盘用户得先穿过左栏剩下的条目才能到右边。
  ///
  /// 读屏播报不在这里做：详情内容外面挂了 liveRegion 语义（见
  /// [_buildTwoPane]），念什么、什么时候念由 TalkBack 自己按它那一版的逻辑
  /// 决定（引擎也提示过 announceForAccessibility 在 Android 上已废弃、应改用
  /// 语义属性）。Flutter 也没有「应用主动移动读屏焦点」的 API（dart:ui 里只有
  /// 入站的 SemanticsAction.focus / didGainAccessibilityFocus），所以读屏焦点
  /// 只能由用户自己滑过去。
  void _focusDetailPane() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _paneFocus.requestFocus();
    });
  }

  /// 详情（账号管理 / 设置某类别 / 关于）的条目文案。
  String _detailLabel(AppLocalizations l10n, _ProfileDetail detail) =>
      detail.settingsCategory?.label(l10n) ??
      switch (detail) {
        _ProfileDetail.about => l10n.about,
        _ProfileDetail.update => l10n.update,
        _ => l10n.accountManagement,
      };

  /// 「更新」条目的副标题：有效检测结果里发现新版本时显示「检测到更新」。
  String? _updateSubtitle(BuildContext context, UpdateStatus status) =>
      status == UpdateStatus.available
      ? context.l10n.updateDetectedSubtitle
      : null;

  void _startSearch() {
    setState(() => _searching = true);
    _publishProfileBack();
  }

  void _exitSearch() {
    if (!_searching) return;
    setState(() {
      _searching = false;
      _search.clear();
    });
    _publishProfileBack();
  }

  /// 让外壳的返回键先落在本页（退出搜索 / 关闭二级设置页）：
  /// 与网盘页处理「返回上一级 / 退出搜索」是同一套机制
  ///（见 NavigationState.onProfileBack）。
  void _publishProfileBack() {
    _navigation.setProfileDetailActive(_hasActiveDetail);
    final active = widget.tabIndex != null && (_searching || _hasActiveDetail);
    _navigation.onProfileBack = active ? _handleProfileBack : null;
  }

  /// 返回键：搜索 > 二级页 > 交给外壳（回默认视图）。
  Future<bool> _handleProfileBack() async {
    if (_searching) {
      _exitSearch();
      return true;
    }
    if (_deepPage != null) {
      _closeDeepPage();
      return true;
    }
    if (_subPage != null) {
      _closeSubPage();
      return true;
    }
    if (_detail != _ProfileDetail.account) {
      // 大宽屏左栏的顶层条目是并列目的地；再按返回交给外壳回启动页，
      // 不把“账号管理”当作这些页面的父级。
      if (_layoutFor(context) == _ProfileLayout.large) return false;
      _popDetailToAccount();
      return true;
    }
    return false;
  }

  bool _showsPaneBackButton(
    _ProfilePaneSnapshot snapshot,
    _ProfileLayout layout,
  ) {
    if (snapshot.subPage != null || snapshot.deepPage != null) return true;
    if (snapshot.detail == _ProfileDetail.account) return false;
    return layout != _ProfileLayout.large;
  }

  /// 右窗格当前内容的标题（顶栏标题，也是读屏朗读的文案）：
  /// 二级页用二级页名、设置类别用类别名、账号 / 关于用条目名。
  ///
  /// 类别用类别名而不是「设置」：单栏态 push 出来的类别页标题就是类别名
  /// （见 SettingsCategoryPage），两栏态对齐后读屏念顶栏标题才有信息量。
  String _paneTitle(AppLocalizations l10n, _ProfilePaneSnapshot snapshot) {
    final deepTitle = snapshot.deepTitle;
    if (deepTitle != null) return deepTitle;
    final sub = snapshot.subPage;
    if (sub != null) return sub.label(l10n);
    return _detailLabel(l10n, snapshot.detail);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin 要求
    final appearance = ref.watch(navigationAppearanceSettingsStateProvider);
    return ListenableBuilder(
      listenable: appearance.revision,
      builder: (context, _) =>
          _buildPage(context, appearance.hideTopBar, _navigation),
    );
  }

  Widget _buildPage(
    BuildContext context,
    bool hideTopBar,
    NavigationState navigation,
  ) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final headerHeight = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final standalone = !(ModalRoute.of(context)?.isFirst ?? true);
    final layout = _layoutFor(context);
    final embeddedLayout =
        layout == _ProfileLayout.large && _wideRouteSyncPending
        ? _ProfileLayout.medium
        : layout;
    // 两栏时左窗格宽度按当前语言的实测最长条目算（单栏用不到，给 0）
    final paneWidth = embeddedLayout == _ProfileLayout.large
        ? _listPaneWidthFor(context)
        : 0.0;

    final page = Scaffold(
      // 大屏外壳里的页面：背景交给外壳的圆角卡片；
      // 独立打开的大屏页面（非外壳）铺导航区色，与两窗格之间的底色一致
      backgroundColor: transparentPageBackground(context)
          ? Colors.transparent
          : (isLargeLayout(context) ? scheme.surfaceContainer : null),
      // 桌面端键盘：Esc 走 Flutter 的默认快捷键映射（Esc → DismissIntent，
      // 由 WidgetsApp 提供），这里用官方的 Actions/DismissIntent 接——
      // M3 的 Escape 语义是「关闭 / 移除焦点 / 清除选择」。弹窗、菜单自带更近
      // 的 DismissAction，自动优先于这里；没有可关的东西时这里是空操作。
      body: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              // 桌面 Esc 与系统返回走同一条路由返回链；顶层是否离开
              // 「我的」由外壳 PopScope 决定。
              unawaited(Navigator.of(context).maybePop());
              return null;
            },
          ),
        },
        child: switch (embeddedLayout) {
          _ProfileLayout.large => _buildTwoPane(
            context,
            navigation,
            headerHeight,
            paneWidth,
            hideTopBar,
          ),
          _ProfileLayout.medium => _buildSingleColumnHost(
            context,
            navigation,
            headerHeight,
            hideTopBar,
            standalone: standalone,
          ),
          _ProfileLayout.compact => Stack(
            children: [
              _buildSinglePane(context, navigation, headerHeight, hideTopBar),
              // 窄屏根列表自己保留顶栏；详情由压入的真实路由承载完整页面。
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _singlePaneTint,
                  builder: (context, singlePaneTint, _) => TopBarOverlay(
                    height: headerHeight,
                    background: topBarBackgroundColor(
                      context,
                      scheme,
                      progress: singlePaneTint,
                    ),
                    builder: (context) {
                      final bar = AppBar(
                        backgroundColor: Colors.transparent,
                        scrolledUnderElevation: 0,
                        leading: standalone ? const AppBarBackButton() : null,
                        title: Text(l10n.tabProfile),
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () => _scrollToTop(_scroll),
                        child: bar,
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        },
      ),
    );
    // 外壳标签页的返回由 RootShell 统一接管；独立打开的「我的」页没有
    // RootShell PopScope 在上面，因此在页面内自己处理同一份详情返回链。
    if (!standalone && widget.tabIndex != null) return page;
    final largePaneRoot =
        embeddedLayout == _ProfileLayout.large &&
        _subPage == null &&
        _deepPage == null;
    return PopScope(
      canPop: !_searching && (!_hasActiveDetail || largePaneRoot),
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleProfileBack();
      },
      child: page,
    );
  }

  Widget _buildPaneTopBar(
    BuildContext context, {
    required _ProfilePaneSnapshot snapshot,
    required double headerHeight,
    required bool searching,
    required TextEditingController searchController,
    required VoidCallback onStartSearch,
    required VoidCallback onExitSearch,
    required ValueChanged<String> onSearchChanged,
    required VoidCallback? onBack,
    required ScrollController topScroll,
    ValueListenable<double>? hideProgress,
    double tintProgress = 0,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return TopBarOverlay(
      height: headerHeight,
      progress: hideProgress,
      background: topBarBackgroundColor(
        context,
        scheme,
        progress: tintProgress,
      ),
      builder: (context) {
        final bar = AppBar(
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
          leading: searching
              ? IconButton(
                  tooltip: l10n.closeSearch,
                  icon: const Icon(Icons.close),
                  onPressed: onExitSearch,
                )
              : onBack != null
              ? AppBarBackButton(onPressed: onBack)
              : null,
          title: AppBarSearchSwitcher(
            searching: searching,
            title: Semantics(
              liveRegion: true,
              child: Text(_paneTitle(l10n, snapshot)),
            ),
            searchField: TextField(
              contextMenuBuilder: m3eEditableTextContextMenuBuilder,
              controller: searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: l10n.searchSettings,
                border: InputBorder.none,
              ),
              onChanged: onSearchChanged,
            ),
          ),
          actions: _paneActions(
            l10n,
            snapshot,
            searching: searching,
            onStartSearch: onStartSearch,
          ),
          bottom:
              snapshot.subPage == ProfileSubPage.backup &&
                  _subPageProgress.value
              ? kBackupProgressBar
              : null,
        );
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => _scrollToTop(topScroll),
          child: bar,
        );
      },
    );
  }

  List<Widget> _paneActions(
    AppLocalizations l10n,
    _ProfilePaneSnapshot snapshot, {
    required bool searching,
    required VoidCallback onStartSearch,
  }) {
    final backupController = _backupOptionsController;
    if (snapshot.deepPage == _ProfileDeepPage.backupOptions &&
        backupController != null) {
      return [
        ListenableBuilder(
          listenable: backupController,
          builder: (context, _) => AppBarTextAction(
            label: _backupConfirmLabel,
            onPressed: backupController.canConfirm
                ? backupController.confirm
                : null,
          ),
        ),
      ];
    }
    if (!searching &&
        snapshot.subPage == null &&
        snapshot.deepPage == null &&
        snapshot.detail.settingsCategory != null) {
      return [
        AppBarIconAction(
          tooltip: l10n.searchSettings,
          icon: Icons.search,
          onPressed: onStartSearch,
        ),
      ];
    }
    return const <Widget>[];
  }

  /// 单栏默认层（手机 / 窄窗）：账号 + 设置各大类 + 关于；点类别进入页内详情。
  /// （与 M3 一致：单栏下选中项离开列表、以页面承载详情）。
  Widget _buildSinglePane(
    BuildContext context,
    NavigationState navigation,
    double headerHeight,
    bool hideTopBar,
  ) {
    return ScrollTint(
      hideDistance: headerHeight,
      readBarsHidden: () => navigation.topBarHide.value,
      onBarsHidden: hideTopBar ? navigation.setTopBarHideFromScroll : null,
      onTintChanged: _handleSinglePaneTint,
      child: _buildSinglePaneBody(context, headerHeight),
    );
  }

  Widget _buildSinglePaneBody(BuildContext context, double headerHeight) {
    return BodySideInset(
      // 列表快速滑动条（可拖拽）
      child: FastScrollbar(
        controller: _scroll,
        padding: EdgeInsets.only(
          top: headerHeight,
          bottom: shellBottomBarInset(context),
        ),
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            // 顶栏不占布局，这里留出等高占位
            SliverToBoxAdapter(child: SizedBox(height: headerHeight)),
            SliverPadding(
              // 顶部留白与左右一致
              // 底部留白与首页 / 网盘 / 收藏 / 传输保持一致
              padding: kM3eSectionPagePadding,
              // 整块布局：避免懒布局估算导致滚动条滑块抖动（见 SliverColumn）
              sliver: SliverColumn(children: _singlePaneChildren(context)),
            ),
            // 底栏盖在正文上方（extendBody）时，补足列表末尾留白
            SliverToBoxAdapter(
              child: SizedBox(height: shellBottomBarInset(context)),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _singlePaneChildren(BuildContext context) {
    final l10n = context.l10n;
    return [
      // 组 1：账号（分组小标题 + 信息卡 + 网页版 / 个人中心 / 回收站）
      M3eSectionHeader(l10n.accountTitle),
      SegmentedList(
        children: [
          ProfileAccountTile(
            onSwitchAccount: () => _showAccountSwitcher(context),
          ),
          ..._webLinkTiles(context),
        ],
      ),
      // 组 2：设置（分组小标题 + 5 个大类）
      M3eSectionHeader(l10n.settings),
      SegmentedList(
        children: [
          for (final category in SettingsCategory.values)
            ListTile(
              leading: Icon(category.icon),
              title: Text(category.label(l10n)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _select(_ProfileDetail.ofCategory(category)),
            ),
        ],
      ),
      // 组 3：应用（分组小标题 + 更新 / 关于）
      M3eSectionHeader(l10n.appSection),
      SegmentedList(
        children: [
          // 自动检测到新版本时在副标题引导用户进入更新页
          riverpod.Consumer(
            builder: (context, ref, _) {
              final subtitle = _updateSubtitle(
                context,
                ref.watch(updateStatusProvider),
              );
              return ListTile(
                leading: const Icon(Icons.cloud_done),
                title: Text(l10n.update),
                subtitle: subtitle == null ? null : Text(subtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _select(_ProfileDetail.update),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(l10n.about),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _select(_ProfileDetail.about),
          ),
        ],
      ),
    ];
  }

  /// 两栏时的左窗格宽度：按「当前语言 + 文字缩放」实测最长条目，而不是写死。
  ///
  /// 中英文条目长度差得多（中文最长 5 个字，英文 “Notifications &
  /// reminders”），写死 280dp 在中文下会留出大片空白。测量用的样式和文字
  /// 缩放与条目实际渲染完全一致（labelLarge + MediaQuery.textScaler），所以
  /// 量出来的就是「刚好放得下最长条目一格」的宽度。
  ///
  /// 上下限只作护栏：下限避免窄语言（或将来更短的文案）把窗格挤成一条缝
  /// ——M3 展开导航栏给的 220–360dp 是含 FAB / 菜单 / 徽标的导航栏容器，
  /// 这里是列表性质的选择条目，按内容取更合适；上限避免长语言把详情窗格
  /// 挤压得太小。
  double _listPaneWidthFor(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);

    double measure(String text, TextStyle? style) => (TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout()).width;

    // 条目固定占位：左右外边距 16×2 + 指示器内边距 16×2 + 图标 24 +
    // 图标与文字的间距 8
    const itemChrome = 16.0 + 16.0 + 16.0 + 16.0 + 24.0 + 8.0;
    var width = 0.0;
    for (final label in [
      l10n.accountManagement,
      for (final category in SettingsCategory.values) category.label(l10n),
      l10n.update,
      l10n.about,
    ]) {
      final needed = itemChrome + measure(label, theme.textTheme.labelLarge);
      if (needed > width) width = needed;
    }
    // 分组小标题（账号 / 设置 / 应用）也要放得下：左缩进 32 + 右侧 16
    for (final label in [l10n.accountTitle, l10n.settings, l10n.appSection]) {
      final needed = 32.0 + 16.0 + measure(label, theme.textTheme.titleSmall);
      if (needed > width) width = needed;
    }
    // +1 是亚像素余量：别让最长的那条正好卡在换行边界上
    return (width + 1).clamp(_listPaneWidthMin, _listPaneWidthMax).toDouble();
  }

  /// 两栏（≥840dp）：左窗格 = 账号 / 设置 5 大类 / 关于（父），
  /// 右窗格 = 选中项的详情（子），默认选中账号。
  Widget _buildTwoPane(
    BuildContext context,
    NavigationState navigation,
    double headerHeight,
    double paneWidth,
    bool hideTopBar,
  ) {
    // 右窗格内容身份 = (类别, 二级页)：二级页进出同样走滑动切换
    final snapshot = _snapshotCurrent();
    final switcherKey = ValueKey(snapshot.switcherKey);
    final cardInset = Md3eBodyInsetScope.of(context);
    return BodySideInset(
      // 外层只让系统 inset；右窗格顶栏要延伸到卡片右侧留白，卡片边界由
      // _ProfileDetailPaneSurface 自己处理。
      includeBodyCardInset: false,
      child: Padding(
        // 独立打开时让开卡片左侧留白；外壳里左窗格本来就贴着侧栏。
        // 底部仍由下方右窗格单独让位，保证左窗格通到窗口底边。
        padding: EdgeInsets.only(
          left: cardInset.left,
          bottom: shellBottomBarInset(context),
        ),
        // 两窗格之间的“底”用导航区色（M3：窗格=surface、导航区=
        // surfaceContainer）。右窗格表面自己让开卡片右边与底边 8dp，
        // 顶栏则保留到安全区边缘，避免按钮再叠一次卡片留白。
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: paneWidth,
                // 左窗格不做卡片：直接坐在导航区底色上（类似 navigation
                // rail / drawer），只有选中行用次级容器色高亮
                // 键盘：M3 导航栏的语义是「Tab / 方向键在交互元素间移动、
                // Enter / Space 选中」，这里把 ↑ / ↓ 映射成焦点移动。
                // 只包住左窗格：右窗格里的方向键（滑杆、列表）不受影响
                child: Shortcuts(
                  shortcuts: const <ShortcutActivator, Intent>{
                    SingleActivator(LogicalKeyboardKey.arrowDown):
                        NextFocusIntent(),
                    SingleActivator(LogicalKeyboardKey.arrowUp):
                        PreviousFocusIntent(),
                  },
                  // 焦点在窗格内按阅读顺序移动，不窜到右窗格
                  child: FocusTraversalGroup(
                    child: CustomScrollView(
                      controller: _scroll,
                      slivers: [
                        // 左窗格是导航区、不被顶栏覆盖：只让开状态栏，
                        // 再留一点呼吸位（不然横屏无状态栏时几乎贴着屏幕顶边）
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: MediaQuery.paddingOf(context).top + 4,
                          ),
                        ),
                        SliverPadding(
                          // 左右留白由条目自己承担（16dp 指示器起点）；
                          // 上下收到 6 / 12：三条分组小标题加进来后，整列要在默认
                          // 窗口高度里放得下（否则最后一条会被视口裁掉一截）
                          padding: const EdgeInsets.fromLTRB(0, 6, 0, 12),
                          // 整块布局：避免懒布局估算导致滚动条滑块抖动
                          //（见 SliverColumn）
                          sliver: SliverColumn(
                            children: _listPaneChildren(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // 两窗格之间不另留间距：左窗格条目自带左右 16dp 内边距
              //（选中指示器离窗格边缘 16dp），再留一档就是双重边距。
              // M3 的窗格间距（24dp）假设窗格内容铺满整个窗格，这里不适用。
              Expanded(
                // 左窗格（导航区）通到窗口底边；右卡片照旧让开正文卡片
                // 底部那 8dp（独立页面外面已经套了卡片，helper 返回 0）
                child: Padding(
                  padding: EdgeInsets.only(bottom: shellBodyCardGap(context)),
                  child: Focus(
                    focusNode: _paneFocus,
                    skipTraversal: true,
                    child: PageTransitionSwitcher(
                      duration: _paneTransitionDuration(
                        context,
                        topLevel:
                            _paneTransition == _ProfilePaneTransition.topLevel,
                      ),
                      reverse:
                          _paneTransition == _ProfilePaneTransition.backward,
                      layoutBuilder: (entries) =>
                          Stack(fit: StackFit.expand, children: entries),
                      transitionBuilder: _paneTransitionBuilder(
                        context,
                        _paneTransition,
                        layout: _ProfileLayout.large,
                      ),
                      child: KeyedSubtree(
                        key: switcherKey,
                        child: _buildTransitionedEmbeddedPage(
                          context,
                          snapshot,
                          navigation,
                          headerHeight,
                          hideTopBar,
                          layout: _ProfileLayout.large,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 中宽屏：侧栏已出现，但「我的」仍为外壳正文卡片内的单栏页面。
  Widget _buildSingleColumnHost(
    BuildContext context,
    NavigationState navigation,
    double headerHeight,
    bool hideTopBar, {
    required bool standalone,
  }) {
    final hasDetail = _hasActiveDetail;
    final snapshot = hasDetail ? _snapshotCurrent() : null;
    final childKey = snapshot == null
        ? const ValueKey(_profileRootListKey)
        : ValueKey(snapshot.switcherKey);
    final Widget child;
    if (snapshot == null) {
      final progress = _rootListProgress();
      _bindEmbeddedProgress(progress);
      child = _buildEmbeddedRootPage(
        context,
        navigation,
        headerHeight,
        hideTopBar,
        progress,
        standalone: standalone,
      );
    } else {
      child = _buildTransitionedEmbeddedPage(
        context,
        snapshot,
        navigation,
        headerHeight,
        hideTopBar,
        layout: _ProfileLayout.medium,
      );
    }
    return PageTransitionSwitcher(
      duration: _paneTransitionDuration(context, topLevel: false),
      reverse: _paneTransition == _ProfilePaneTransition.backward,
      layoutBuilder: (entries) =>
          Stack(fit: StackFit.expand, children: entries),
      transitionBuilder: _paneTransitionBuilder(
        context,
        _paneTransition == _ProfilePaneTransition.topLevel
            ? _ProfilePaneTransition.forward
            : _paneTransition,
        layout: _ProfileLayout.medium,
      ),
      child: KeyedSubtree(key: childKey, child: child),
    );
  }

  Widget _buildEmbeddedRootPage(
    BuildContext context,
    NavigationState navigation,
    double headerHeight,
    bool hideTopBar,
    _ProfileTopBarProgress progress, {
    required bool standalone,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ScrollTint(
      hideDistance: headerHeight,
      readBarsHidden: () => progress.value,
      onBarsHidden: hideTopBar ? progress.setFromScroll : null,
      onTintChanged: progress.setTint,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ShellBodyClipScope(
            topBarHeight: headerHeight,
            hide: progress,
            hideTopBar: hideTopBar,
            clipContent: true,
            child: _buildSinglePaneBody(context, headerHeight),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ValueListenableBuilder<double>(
              valueListenable: progress.tint,
              builder: (context, tint, _) => TopBarOverlay(
                height: headerHeight,
                progress: progress,
                background: topBarBackgroundColor(
                  context,
                  scheme,
                  progress: tint,
                ),
                builder: (context) {
                  final bar = AppBar(
                    backgroundColor: Colors.transparent,
                    scrolledUnderElevation: 0,
                    leading: standalone ? const AppBarBackButton() : null,
                    title: Text(l10n.tabProfile),
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => _scrollToTop(_scroll),
                    child: bar,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 备份选项需要让 `BackupContent` 始终挂载，因此在整页视觉层做转场；
  /// 其他层级直接由外层 `PageTransitionSwitcher` 切换完整页面。
  Widget _buildTransitionedEmbeddedPage(
    BuildContext context,
    _ProfilePaneSnapshot snapshot,
    NavigationState navigation,
    double headerHeight,
    bool hideTopBar, {
    required _ProfileLayout layout,
  }) {
    if (snapshot.subPage == ProfileSubPage.backup) {
      final showingTop = snapshot.deepPage == _ProfileDeepPage.backupOptions;
      final bottomSnapshot = _snapshotForSub(
        snapshot.detail,
        ProfileSubPage.backup,
      );
      final bottomProgress = _snapshotProgress(bottomSnapshot);
      final bottom = _buildEmbeddedPageVisual(
        context,
        bottomSnapshot,
        navigation,
        headerHeight,
        hideTopBar,
        progress: bottomProgress,
        layout: layout,
      );
      _ProfileTopBarProgress? topProgress;
      Widget? top;
      if (showingTop) {
        topProgress = _snapshotProgress(snapshot);
        top = _buildEmbeddedPageVisual(
          context,
          snapshot,
          navigation,
          headerHeight,
          hideTopBar,
          progress: topProgress,
          layout: layout,
        );
      }
      _bindEmbeddedProgress(showingTop ? topProgress! : bottomProgress);
      return _ProfilePaneReveal(
        showingTop: showingTop,
        duration: _paneTransitionDuration(context, topLevel: false),
        transitionBuilder: _usesSharedAxisPaneMotion(context, layout)
            ? _sharedAxisPaneTransitionBuilder
            : _cupertinoPaneTransitionBuilder,
        bottom: bottom,
        top: top,
      );
    }
    final progress = _snapshotProgress(snapshot);
    _bindEmbeddedProgress(progress);
    return _buildEmbeddedPageVisual(
      context,
      snapshot,
      navigation,
      headerHeight,
      hideTopBar,
      progress: progress,
      layout: layout,
    );
  }

  /// 页内切换的一个完整页面。大宽屏把圆角卡片也包进来；中宽屏由外壳卡片
  /// 负责外框，这里保证 AppBar 与正文共用同一份页面进度。
  Widget _buildEmbeddedPageVisual(
    BuildContext context,
    _ProfilePaneSnapshot snapshot,
    NavigationState navigation,
    double headerHeight,
    bool hideTopBar, {
    required _ProfileTopBarProgress progress,
    required _ProfileLayout layout,
  }) {
    final Widget detail = _buildDetailPane(
      context,
      snapshot,
      contentMaxWidth: layout == _ProfileLayout.large
          ? kProfileDetailPaneContentMaxWidth
          : null,
    );
    final Widget content = layout == _ProfileLayout.large
        ? _ProfileDetailPaneSurface(
            hide: progress,
            hideTopBar: hideTopBar,
            headerHeight: headerHeight,
            child: detail,
          )
        : ShellBodyClipScope(
            topBarHeight: headerHeight,
            hide: progress,
            hideTopBar: hideTopBar,
            clipContent: true,
            child: BodySideInset(child: detail),
          );
    return ScrollTint(
      hideDistance: headerHeight,
      readBarsHidden: () => progress.value,
      onBarsHidden: hideTopBar ? progress.setFromScroll : null,
      onTintChanged: progress.setTint,
      child: Stack(
        fit: StackFit.expand,
        children: [
          content,
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ValueListenableBuilder<double>(
              valueListenable: progress.tint,
              builder: (context, tint, _) => _buildPaneTopBar(
                context,
                snapshot: snapshot,
                headerHeight: headerHeight,
                searching: _searching,
                searchController: _search,
                onStartSearch: _startSearch,
                onExitSearch: _exitSearch,
                onSearchChanged: (_) => setState(() {}),
                onBack: _showsPaneBackButton(snapshot, layout)
                    ? () => unawaited(_handleProfileBack())
                    : null,
                topScroll: _paneScroll(snapshot.scrollKey),
                hideProgress: progress,
                tintProgress: tint,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _listPaneChildren(BuildContext context) {
    final l10n = context.l10n;
    // 左窗格按 M3「展开导航栏」组织：条目之间 4dp 间距（collapsed rail
    // 的 ItemVerticalSpace 量级），每个分组前有一条小标题
    //（账号 / 设置 / 应用），小标题自身的内边距承担分组留白。
    final children = <Widget>[
      // 组 1：账号（分组小标题 + 账号管理）
      _RailSectionLabel(l10n.accountTitle),
      _PaneTile(
        icon: Icons.person_outline,
        label: l10n.accountManagement,
        selected: _detail == _ProfileDetail.account,
        onTap: () => _select(_ProfileDetail.account),
      ),
      // 组 2：设置（分组小标题 + 5 个大类）
      _RailSectionLabel(l10n.settings),
      for (final category in SettingsCategory.values)
        _PaneTile(
          icon: category.icon,
          label: category.label(l10n),
          selected: _detail.settingsCategory == category,
          onTap: () => _select(_ProfileDetail.ofCategory(category)),
        ),
      // 组 3：应用（分组小标题 + 更新 / 关于）
      _RailSectionLabel(l10n.appSection),
      // 自动检测到新版本时在副标题引导用户进入更新页
      riverpod.Consumer(
        builder: (context, ref, _) => _PaneTile(
          icon: Icons.cloud_done,
          label: l10n.update,
          subtitle: _updateSubtitle(context, ref.watch(updateStatusProvider)),
          selected: _detail == _ProfileDetail.update,
          onTap: () => _select(_ProfileDetail.update),
        ),
      ),
      _PaneTile(
        icon: Icons.info_outline,
        label: l10n.about,
        selected: _detail == _ProfileDetail.about,
        onTap: () => _select(_ProfileDetail.about),
      ),
    ];
    return [
      for (var i = 0; i < children.length; i++) ...[
        children[i],
        if (i != children.length - 1) const SizedBox(height: 4),
      ],
    ];
  }

  Widget _buildDetailPane(
    BuildContext context,
    _ProfilePaneSnapshot snapshot, {
    bool routeMode = false,
    bool? searchingOverride,
    String? queryOverride,
    double? contentMaxWidth,
  }) {
    final sub = snapshot.subPage;
    final deep = snapshot.deepPage;
    final optionsController = _backupOptionsController;
    final options =
        deep == _ProfileDeepPage.backupOptions && optionsController != null
        ? _paneScrollView(
            context,
            controller: _scrollFor(snapshot, routeMode: routeMode),
            contentMaxWidth: contentMaxWidth,
            children: [
              BackupOptionsPage(
                initialSections: _backupInitialSections,
                confirmLabel: _backupConfirmLabel,
                initialPassphrase: _backupInitialPassphrase,
                verifySensitive: _backupVerifySensitive,
                embedded: true,
                controller: optionsController,
                onResult: _completeBackupOptions,
              ),
            ],
          )
        : null;
    if (sub == ProfileSubPage.backup) {
      if (options != null) return options;
      return _buildBackupContentPane(
        context,
        scrollKey: snapshot.scrollKey,
        contentMaxWidth: contentMaxWidth,
      );
    }
    if (deep == _ProfileDeepPage.licenseDetail) {
      final package = snapshot.licensePackage;
      if (package == null) return const SizedBox.shrink();
      return _paneScrollView(
        context,
        controller: _scrollFor(snapshot, routeMode: routeMode),
        contentMaxWidth: contentMaxWidth,
        children: [LicenseDetailContent(package: package)],
        topPadding: 16,
      );
    }
    if (sub != null) {
      final topPadding = sub == ProfileSubPage.backup ? 8.0 : 16.0;
      final loadingMinHeight = math.max(
        0.0,
        MediaQuery.sizeOf(context).height -
            MediaQuery.paddingOf(context).top -
            kToolbarHeight -
            topPadding -
            kM3eSectionPagePadding.bottom,
      );
      return _paneScrollView(
        context,
        controller: _scrollFor(snapshot, routeMode: routeMode),
        contentMaxWidth: contentMaxWidth,
        children: [
          switch (sub) {
            ProfileSubPage.advanced => const AdvancedContent(),
            ProfileSubPage.backup => _buildBackupContentPane(
              context,
              scrollKey: snapshot.scrollKey,
              contentMaxWidth: contentMaxWidth,
            ),
            ProfileSubPage.mcp => const McpSettingsContent(),
            ProfileSubPage.licenses => LicensesContent(
              onOpenPackage: _openLicensePackage,
              loadingMinHeight: loadingMinHeight,
            ),
          },
        ],
        topPadding: topPadding,
      );
    }
    final category = snapshot.detail.settingsCategory;
    if (category != null) {
      return SettingsCategoryPage(
        category: category,
        embedded: true,
        searching: searchingOverride ?? _searching,
        query: queryOverride ?? _search.text,
        scrollController: _scrollFor(snapshot, routeMode: routeMode),
        contentMaxWidth: contentMaxWidth,
        onSwitchCategory: (target) =>
            _select(_ProfileDetail.ofCategory(target)),
        onOpenSubPage: _openSubPage,
      );
    }
    if (snapshot.detail == _ProfileDetail.about) {
      return _paneScrollView(
        context,
        controller: _scrollFor(snapshot, routeMode: routeMode),
        contentMaxWidth: contentMaxWidth,
        children: [
          AboutContent(
            onOpenLicenses: () => _openSubPage(ProfileSubPage.licenses),
          ),
        ],
      );
    }
    if (snapshot.detail == _ProfileDetail.update) {
      return _paneScrollView(
        context,
        controller: _scrollFor(snapshot, routeMode: routeMode),
        contentMaxWidth: contentMaxWidth,
        children: [const UpdateContent()],
      );
    }
    return _paneScrollView(
      context,
      controller: _scrollFor(snapshot, routeMode: routeMode),
      contentMaxWidth: contentMaxWidth,
      children: [
        SegmentedList(
          children: [
            ProfileAccountTile(
              onSwitchAccount: () => _showAccountSwitcher(context),
            ),
            ..._webLinkTiles(context),
          ],
        ),
      ],
      topPadding: 16,
    );
  }

  Widget _buildBackupContentPane(
    BuildContext context, {
    required Object scrollKey,
    double? contentMaxWidth,
  }) {
    return _paneScrollView(
      context,
      controller: _paneScroll(scrollKey),
      contentMaxWidth: contentMaxWidth,
      children: [
        BackupContent(
          progress: _subPageProgress,
          backupOptionsOpener: _openBackupOptionsInPane,
        ),
      ],
      topPadding: 0,
    );
  }

  /// 详情窗格里的滚动视图（快速滑动条 + 整块布局，与设置页嵌入形态一致）。
  Widget _paneScrollView(
    BuildContext context, {
    required ScrollController controller,
    required List<Widget> children,
    double? contentMaxWidth,
    double topPadding = 0,
  }) {
    // 顶栏是「我的」页的浮层：正文顶上留出等高占位（与其它页一致），
    // 顶栏收起时随内容滚走；滑块也不要从顶栏下面露头。
    final headerHeight = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final contentPadding = kM3eSectionPagePadding.copyWith(top: topPadding);
    final contentSliver = SliverColumn(children: children);
    return FastScrollbar(
      controller: controller,
      padding: EdgeInsets.only(
        top: headerHeight,
        bottom: shellBottomBarInset(context),
      ),
      child: CustomScrollView(
        controller: controller,
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: headerHeight)),
          if (contentMaxWidth == null)
            SliverPadding(
              padding: contentPadding,
              // 整块布局：避免懒布局估算导致滚动条滑块抖动（见 SliverColumn）
              sliver: contentSliver,
            )
          else
            M3eReadingSliverPadding(
              maxWidth: contentMaxWidth,
              padding: contentPadding,
              // 整块布局：避免懒布局估算导致滚动条滑块抖动（见 SliverColumn）
              sliver: contentSliver,
            ),
        ],
      ),
    );
  }

  /// 网页版 / 个人中心 / 回收站三个网页入口（单栏与详情窗格共用）。
  List<Widget> _webLinkTiles(BuildContext context) {
    final l10n = context.l10n;
    return [
      ListTile(
        leading: const Icon(Icons.public),
        title: Text(l10n.webManagement),
        trailing: const Icon(Icons.chevron_right),
        onTap: () =>
            _openWeb(context, LanzouClient.mydiskUrl, l10n.webManagement),
      ),
      // 个人中心：用设置里的网盘接口域名拼地址
      ListTile(
        leading: const Icon(Icons.user_attributes),
        title: Text(l10n.userCenter),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => unawaited(_choosePersonalCenter(context)),
      ),
      ListTile(
        leading: const Icon(Icons.restore_from_trash_outlined),
        title: Text(l10n.recycleBin),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openWeb(
          context,
          '${LanzouClient.mydiskUrl}?item=recycle',
          l10n.recycleBin,
        ),
      ),
    ];
  }

  Future<void> _choosePersonalCenter(BuildContext context) async {
    final target = await _showPersonalCenterPicker(context);
    if (!context.mounted || target == null) return;
    final l10n = context.l10n;
    switch (target) {
      case _PersonalCenterTarget.web:
        _openWeb(
          context,
          LanzouClient.accountProfileUrl,
          l10n.personalCenterWeb,
        );
        return;
      case _PersonalCenterTarget.mobile:
        _openWeb(
          context,
          LanzouClient.legacyProfileUrl,
          l10n.personalCenterMobile,
          enableLanzouMobileProfileCompatibility: true,
        );
        return;
    }
  }

  Future<bool> _confirmAccountChange() async {
    final manager = ref.read(transferManagerProvider);
    final count = manager.activeUploadCount;
    if (count == 0) return true;
    final confirmed = await showAccountSwitchUploadDialog(
      context,
      count: count,
    );
    if (!confirmed || !mounted) return false;
    await manager.interruptActiveUploads();
    return mounted;
  }

  Future<void> _showAccountSwitcher(BuildContext context) async {
    final pageContext = context;
    final accountState = ref.read(accountStateProvider);
    final session = ref.read(accountSessionProvider);
    final action = await showAppSheet<_AccountSwitcherAction>(
      context,
      child: ListenableBuilder(
        listenable: accountState,
        builder: (sheetContext, _) {
          final l10n = sheetContext.l10n;
          final accounts = accountState.store.accounts;
          final activeUid = accountState.store.activeUid;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  l10n.switchAccount,
                  style: sheetContext.m3eEmphasizedTheme.titleLarge,
                ),
              ),
              // 组 1：账号列表 + 添加账号
              SheetListGroup(
                children: [
                  for (final account in accounts)
                    M3ePickTile(
                      label: _accountPresentation(l10n, account).title,
                      subtitle: _accountPresentation(l10n, account).subtitle,
                      selected: account.uid == activeUid,
                      singleSelect: true,
                      onTap: () async {
                        if (account.uid == activeUid) {
                          Navigator.of(sheetContext).pop();
                          return;
                        }
                        Navigator.of(sheetContext).pop();
                        if (!await _confirmAccountChange()) return;
                        await session.switchAccount(account.uid);
                      },
                    ),
                  M3ePickTile.action(
                    label: l10n.addAccount,
                    leading: const Icon(Icons.add),
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      final manager = ref.read(transferManagerProvider);
                      final activeUploads = manager.activeUploadCount;
                      if (activeUploads > 0) {
                        final confirmed = await showAccountSwitchUploadDialog(
                          pageContext,
                          count: activeUploads,
                        );
                        if (!confirmed || !pageContext.mounted) return;
                      }
                      final loggedIn = await showLoginSheet(pageContext);
                      if (!loggedIn) return;
                      await manager.interruptActiveUploads();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 组 2：更新当前账号 + 退出登录
              SheetListGroup(
                margin: SheetListGroup.endMargin,
                children: [
                  M3ePickTile.action(
                    key: const ValueKey('update-account-info'),
                    label: l10n.updateAccountInfo,
                    leading: const Icon(Icons.refresh),
                    onTap: activeUid == null
                        ? () {}
                        : () => Navigator.of(sheetContext)
                              .pop(_AccountSwitcherAction.updateCurrentAccount),
                  ),
                  M3ePickTile.action(
                    label: l10n.logout,
                    leading: const Icon(Icons.logout),
                    onTap: () {
                      final uid = accountState.store.activeUid;
                      Navigator.of(sheetContext).pop();
                      if (uid != null) _removeAccount(pageContext, uid);
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    if (action == _AccountSwitcherAction.updateCurrentAccount && mounted) {
      await _updateCurrentAccountInfo();
    }
  }

  Future<void> _updateCurrentAccountInfo() async {
    final uid = ref.read(accountStateProvider).store.activeUid;
    if (uid == null) return;
    final session = ref.read(accountSessionProvider);
    final l10n = context.l10n;
    final result =
        await runWithCancelableLoadingDialog<AccountInfoRefreshResult>(
          context,
          text: l10n.updatingAccountInfo,
          action: (cancelToken) =>
              session.refreshAccountInfo(uid, cancelToken: cancelToken),
        );
    if (!mounted || result.canceled || result.value == null) return;
    showAppToast(
      context,
      result.value!.success
          ? l10n.accountInfoUpdated
          : l10n.accountInfoUpdateFailed,
    );
  }

  Future<void> _removeAccount(BuildContext context, String uid) async {
    final session = ref.read(accountSessionProvider);
    final l10n = context.l10n;
    var clearData = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(l10n.removeAccountTitle),
          // M3 对话框内容边距 24dp；列表组外边距 0，组沿落在 24dp 上
          contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.removeAccountMessage(uid)),
              const SizedBox(height: 16),
              // 复选行放进列表组（与选择弹窗同一套样式）
              DialogListGroup(
                children: [
                  M3ePickTile(
                    label: l10n.clearUsageData,
                    subtitle: l10n.clearUsageDataSubtitle,
                    selected: clearData,
                    onTap: () => setDialogState(() => clearData = !clearData),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.remove),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (!await _confirmAccountChange()) return;
    await session.removeAccount(uid, clearData: clearData);
  }
}

/// 窄屏详情路由：整页自带 AppBar 与滚动变色。移动端沿用 Cupertino / 预测性
/// 返回，PC 端由 [_ProfileDetailRoute] 为进出两侧统一套 Shared Axis。
class _ProfileRoutePage extends riverpod.ConsumerStatefulWidget {
  const _ProfileRoutePage({
    required this.host,
    required this.snapshot,
    required this.progress,
  });

  final _ProfilePageState host;
  final _ProfilePaneSnapshot snapshot;
  final _ProfileTopBarProgress progress;

  @override
  riverpod.ConsumerState<_ProfileRoutePage> createState() =>
      _ProfileRoutePageState();
}

class _ProfileRoutePageState extends riverpod.ConsumerState<_ProfileRoutePage> {
  bool _searching = false;
  final TextEditingController _search = TextEditingController();

  _ProfilePageState get _host => widget.host;

  @override
  void initState() {
    super.initState();
    _searching = _host._searching;
    _search.text = _host._search.text;
    _host._subPageProgress.addListener(_onProgress);
  }

  void _onProgress() {
    if (mounted) setState(() {});
  }

  void _syncSearchToHost() {
    _host._searching = _searching;
    if (_host._search.text != _search.text) {
      _host._search.value = _search.value;
    }
  }

  void _startSearch() {
    setState(() => _searching = true);
    _syncSearchToHost();
    _host._publishProfileBack();
  }

  void _exitSearch() {
    if (!_searching) return;
    setState(() {
      _searching = false;
      _search.clear();
    });
    _syncSearchToHost();
    _host._publishProfileBack();
  }

  @override
  void dispose() {
    _host._subPageProgress.removeListener(_onProgress);
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(navigationAppearanceSettingsStateProvider);
    return ListenableBuilder(
      listenable: appearance.revision,
      builder: (context, _) => _buildPage(context, appearance.hideTopBar),
    );
  }

  Widget _buildPage(BuildContext context, bool hideTopBar) {
    final headerHeight = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final topScroll = _host._scrollFor(widget.snapshot, routeMode: true);
    final page = Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) {
            unawaited(Navigator.of(context).maybePop());
            return null;
          },
        ),
      },
      child: PopScope(
        canPop: !_searching,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) {
            _host._prepareNarrowRoutePop(
              ModalRoute.of(context) as MaterialPageRoute<void>?,
            );
          } else if (_searching) {
            _exitSearch();
          }
        },
        child: ScrollTint(
          hideDistance: headerHeight,
          readBarsHidden: () => widget.progress.value,
          onBarsHidden: hideTopBar ? widget.progress.setFromScroll : null,
          onTintChanged: widget.progress.setTint,
          child: Builder(
            builder: (context) => Scaffold(
              body: Stack(
                children: [
                  BodySideInset(
                    child: _host._buildDetailPane(
                      context,
                      widget.snapshot,
                      routeMode: true,
                      searchingOverride: _searching,
                      queryOverride: _search.text,
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: ValueListenableBuilder<double>(
                      valueListenable: widget.progress.tint,
                      builder: (context, tint, _) => _host._buildPaneTopBar(
                        context,
                        snapshot: widget.snapshot,
                        headerHeight: headerHeight,
                        searching: _searching,
                        searchController: _search,
                        onStartSearch: _startSearch,
                        onExitSearch: _exitSearch,
                        onSearchChanged: (_) {
                          setState(() {});
                          _syncSearchToHost();
                        },
                        onBack: () =>
                            unawaited(Navigator.of(context).maybePop()),
                        topScroll: topScroll,
                        hideProgress: widget.progress,
                        tintProgress: tint,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return page;
  }
}

/// 宽屏右窗格的视觉层：圆角卡片底与正文由外层页面转场一起移动。
class _ProfileDetailPaneSurface extends StatelessWidget {
  const _ProfileDetailPaneSurface({
    required this.hide,
    required this.hideTopBar,
    required this.headerHeight,
    required this.child,
  });

  final ValueListenable<double> hide;
  final bool hideTopBar;
  final double headerHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cardInset = Md3eBodyInsetScope.of(context);
    return ValueListenableBuilder<double>(
      valueListenable: hide,
      child: child,
      builder: (context, value, child) {
        final t = hideTopBar ? value.clamp(0.0, 1.0) : 0.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            // 卡片底：顶边贴着顶栏下沿，顶栏收起时跟着上移。
            Positioned(
              key: const ValueKey('profile-detail-card'),
              left: 0,
              right: cardInset.right,
              top: headerHeight * (1 - t),
              bottom: 0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              right: cardInset.right,
              bottom: 0,
              child: ClipPath(
                key: const ValueKey('profile-detail-content-clip'),
                clipper: _ProfileDetailContentClipper(
                  top: headerHeight * (1 - t),
                ),
                child: child!,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 在同一页面区域内叠出 / 退回上一层完整页面视觉。
///
/// [bottom] 始终保持挂载（上层显示时只是 Offstage），这样「备份与恢复」里
/// 进入「立即备份 / 备份选项」再返回时，[BackupContent] 的 State 与异步
/// 保存流程不会因转场被卸载。上层退场期间保留最后一份内容直到动画结束。
class _ProfilePaneReveal extends StatefulWidget {
  const _ProfilePaneReveal({
    required this.showingTop,
    required this.duration,
    required this.transitionBuilder,
    required this.bottom,
    this.top,
  });

  final bool showingTop;
  final Duration duration;
  final PageTransitionSwitcherTransitionBuilder transitionBuilder;
  final Widget bottom;
  final Widget? top;

  @override
  State<_ProfilePaneReveal> createState() => _ProfilePaneRevealState();
}

class _ProfilePaneRevealState extends State<_ProfilePaneReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  Widget? _top;
  int _presentation = 0;
  bool _showingTop = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _showingTop = widget.showingTop && widget.top != null;
    if (_showingTop) {
      _top = widget.top;
      _presentation = 1;
      _controller.value = 1;
    }
    _controller.addStatusListener(_handleStatus);
  }

  void _handleStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed && _showingTop) {
      // 转场结束这一刻刷新 Offstage，让底层真正退出绘制、命中与语义树。
      setState(() {});
      return;
    }
    if (status == AnimationStatus.dismissed && !_showingTop && _top != null) {
      setState(() => _top = null);
    }
  }

  @override
  void didUpdateWidget(covariant _ProfilePaneReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    final nextShowing = widget.showingTop && widget.top != null;
    if (nextShowing) {
      // 仍在上层时跟随父级最新内容，保持同一个页面 State。
      _top = widget.top;
    }
    if (nextShowing == _showingTop) return;
    _showingTop = nextShowing;
    if (nextShowing) {
      _presentation += 1;
      if (widget.duration == Duration.zero) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
      return;
    }
    if (widget.duration == Duration.zero) {
      _top = null;
      _controller.value = 0;
    } else {
      _controller.reverse(from: 1);
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = _top;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          // 上层稳定显示后把底层移出布局；转场期间两层完整页面都参与动画。
          offstage: _showingTop && _controller.isCompleted,
          child: ExcludeSemantics(
            excluding: _showingTop,
            child: IgnorePointer(
              ignoring: _showingTop,
              child: widget.transitionBuilder(
                widget.bottom,
                const AlwaysStoppedAnimation<double>(1),
                _controller,
              ),
            ),
          ),
        ),
        if (top != null)
          IgnorePointer(
            ignoring: !_showingTop,
            child: ExcludeSemantics(
              excluding: !_showingTop,
              child: widget.transitionBuilder(
                KeyedSubtree(key: ValueKey<int>(_presentation), child: top),
                _controller,
                const AlwaysStoppedAnimation<double>(0),
              ),
            ),
          ),
      ],
    );
  }
}

/// 右窗格内容与卡片底使用完全相同的顶部位置和 16dp 圆角。
class _ProfileDetailContentClipper extends CustomClipper<Path> {
  const _ProfileDetailContentClipper({required this.top});

  final double top;

  @override
  Path getClip(Size size) {
    final clippedTop = top.clamp(0.0, size.height).toDouble();
    return Path()..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(0, clippedTop, size.width, size.height),
        const Radius.circular(16),
      ),
    );
  }

  @override
  bool shouldReclip(_ProfileDetailContentClipper oldClipper) =>
      oldClipper.top != top;
}

/// 账号信息卡（单栏与两栏详情窗格共用）；只订阅账号摘要字段。
class ProfileAccountTile extends riverpod.ConsumerWidget {
  const ProfileAccountTile({super.key, required this.onSwitchAccount});

  final VoidCallback onSwitchAccount;

  @override
  Widget build(BuildContext context, riverpod.WidgetRef ref) {
    final accountState = ref.watch(accountStateProvider);
    return ListenableBuilder(
      listenable: accountState,
      builder: (context, _) {
        final l10n = context.l10n;
        final account = accountState.store.active;
        final presentation = account == null
            ? null
            : _accountPresentation(l10n, account);
        final title = presentation?.title ?? l10n.notLoggedIn;
        final subtitle = presentation?.subtitle;
        return ListTile(
          minTileHeight: 72,
          // 头像首字母是装饰：完整标题与副标题会由列表项播报。
          leading: ExcludeSemantics(
            child: SizedBox.square(
              dimension: 40,
              child: CircleAvatar(
                radius: 20,
                child: Text(title.isEmpty ? '?' : title.substring(0, 1)),
              ),
            ),
          ),
          title: Row(
            children: [
              Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
              // 会员等级（网页版个人中心截取）；「普」
              //（含还没取到的情况）不显示，开通会员才有卡片。
              if (account != null && !account.isFreeTier) ...[
                const SizedBox(width: 8),
                _LevelChip(level: account.levelLabel),
              ],
            ],
          ),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: FilledButton.tonal(
            onPressed: onSwitchAccount,
            child: Text(l10n.switchAccountShort),
          ),
        );
      },
    );
  }
}

/// 昵称右侧的会员等级小卡片（普通用户「普」不显示）。
class _LevelChip extends StatelessWidget {
  const _LevelChip({required this.level});

  final String level;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        level,
        style: theme.textTheme.labelSmall?.copyWith(
          color: scheme.onSecondaryContainer,
          height: 1.3,
        ),
      ),
    );
  }
}

/// 两栏模式下「我的」右侧详情窗格显示的内容。
enum _ProfileDetail {
  account,
  appearanceLayout,
  behaviorPermissions,
  notificationsReminders,
  transferConnection,
  privacyData,
  update,
  about;

  static _ProfileDetail ofCategory(
    SettingsCategory category,
  ) => switch (category) {
    SettingsCategory.appearanceLayout => _ProfileDetail.appearanceLayout,
    SettingsCategory.behaviorPermissions => _ProfileDetail.behaviorPermissions,
    SettingsCategory.notificationsReminders =>
      _ProfileDetail.notificationsReminders,
    SettingsCategory.transferConnection => _ProfileDetail.transferConnection,
    SettingsCategory.privacyData => _ProfileDetail.privacyData,
  };

  /// 设置类别的详情返回对应大类页；账号 / 关于返回 null。
  SettingsCategory? get settingsCategory => switch (this) {
    _ProfileDetail.appearanceLayout => SettingsCategory.appearanceLayout,
    _ProfileDetail.behaviorPermissions => SettingsCategory.behaviorPermissions,
    _ProfileDetail.notificationsReminders =>
      SettingsCategory.notificationsReminders,
    _ProfileDetail.transferConnection => SettingsCategory.transferConnection,
    _ProfileDetail.privacyData => SettingsCategory.privacyData,
    _ => null,
  };
}

/// 左窗格（展开导航栏）里的一个导航条目。
///
/// **来自 M3（Expanded navigation rail）**：指示器高 56dp、图标 24dp、
/// 图标与文字间距 8dp、条目左侧留白 16dp；选中指示器是 pill（CornerFull），
/// 采用规范允许的「铺满整行」变体（贴近 navigation drawer 的样子）；
/// 选中内容用 on secondary container、未选中用 on surface variant；
/// 选中图标填充、未选中描边。
///
/// 高亮与波纹合并成一个：底色由 [Material] 自己画、波纹（[InkWell]）画在
/// 同一层的上面，并用同一个圆角裁剪——两者的区域、形状完全一致。
///
/// **本应用的设计决定（规范未公布条目文字字号）**：文字用 labelLarge。
class _PaneTile extends StatelessWidget {
  const _PaneTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String label;

  /// 可选副标题（如「检测到更新」）：在标签下方另起一行，字号更小。
  final String? subtitle;

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      // 条目左右各留 16dp：指示器（高亮 + 波纹）铺满整行但不到边
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          // 高亮底色和波纹在同一层、同一个圆角里（Material 画底色，
          // InkWell 的波纹盖在它上面，一起被这个圆角裁掉）
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                // 指示器内左侧留白 16dp（图标起点）
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 24,
                      fill: selected ? 1 : 0,
                      color: foreground,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 文字放大时条目纵向增长、最多两行（M3 无障碍要求）
                          Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: foreground,
                            ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: selected
                                    ? scheme.onSecondaryContainer.withValues(
                                        alpha: 0.75,
                                      )
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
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

/// 左窗格里的分组小标题（对应展开导航栏的 section label）。
/// M3 没有公布 section label 的排版规格：这里取 titleSmall + on surface
/// variant、左缩进 16dp（与条目指示器的起点对齐）。
class _RailSectionLabel extends StatelessWidget {
  const _RailSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // 左缩进与条目图标的起点对齐（条目 16dp 外边距 + 指示器内 16dp）；
      // 上 8 / 下 2：分组之间的留白由它承担，收到刚好能分清组
      padding: const EdgeInsets.fromLTRB(32, 8, 16, 2),
      child: Text(
        label,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
