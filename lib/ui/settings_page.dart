import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/account_state.dart';
import '../core/app_cache.dart';
import '../core/app_data_reset.dart';
import '../core/app_log.dart';
import '../core/app_permissions.dart';
import '../core/data/app_db.dart';
import '../core/data/app_db_provider.dart';
import '../core/data/settings_store.dart';
import '../core/data/settings_store_provider.dart';
import '../core/dynamic_color_support.dart';
import '../core/drive_state.dart';
import '../core/notifications.dart';
import '../core/platform_capabilities.dart';
import '../core/platform_support.dart';
import '../core/system_file_saver.dart';
import '../core/transfer/transfer_manager_provider.dart';
import '../l10n/l10n.dart';
import 'advanced_connection_settings_tile.dart';
import 'auto_start_upload_settings_tile.dart';
import 'app_icons.dart';
import 'backup_page.dart';
import 'cache_page_settings_tile.dart';
import 'clear_data_dialog.dart';
import 'clipboard_link_prompt_tile.dart';
import 'common.dart';
import 'download_directory_settings_tile.dart';
import 'favorite_monitor_settings_tile.dart';
import 'language_settings_tile.dart';
import 'licenses_page.dart';
import 'm3e.dart';
import 'mcp_settings_page.dart';
import 'navigation_appearance_settings_tile.dart';
import 'notification_settings_tile.dart';
import 'page_behavior_settings_tile.dart';
import 'predictive_back_transitions.dart';
import 'recent_limit_settings_tile.dart';
import 'request_interval_settings_tile.dart';
import 'show_cookie_settings_tile.dart';
import 'theme_settings_tile.dart';
import 'transfer_concurrency_settings_tile.dart';
import 'upload_filter_settings_tile.dart';

/// 「无障碍相关问题」反馈邮箱。
const String _kA11yFeedbackEmail = 'lancloud_feedback@outlook.com';

/// 设置大类：设置内容拆成 5 页。「我的」页里的「设置」类别列表、小屏
/// 独立打开的二级页、宽窗口下「我的」右侧详情窗格都用同一批页面。
enum SettingsCategory {
  appearanceLayout,
  behaviorPermissions,
  notificationsReminders,
  transferConnection,
  privacyData;

  /// 类别名（「我的」里类别行的标题 / 二级页标题）。
  String label(AppLocalizations l10n) => switch (this) {
    SettingsCategory.appearanceLayout => l10n.categoryAppearanceLayout,
    SettingsCategory.behaviorPermissions => l10n.categoryBehaviorPermissions,
    SettingsCategory.notificationsReminders =>
      l10n.categoryNotificationsReminders,
    SettingsCategory.transferConnection => l10n.categoryTransferConnection,
    SettingsCategory.privacyData => l10n.categoryPrivacyData,
  };

  /// 「我的」里类别行的图标。
  IconData get icon => switch (this) {
    SettingsCategory.appearanceLayout => Icons.palette_outlined,
    SettingsCategory.behaviorPermissions => Icons.view_cozy,
    SettingsCategory.notificationsReminders => Icons.notifications_outlined,
    SettingsCategory.transferConnection => Icons.router,
    SettingsCategory.privacyData => Icons.text_snippet,
  };
}

/// 大类页里的分组小标题（外观 / 布局 / 行为 / …）：
/// 每个小节渲染成「小标题 + 列表组」。
enum SettingsSection {
  appearance(SettingsCategory.appearanceLayout),
  layout(SettingsCategory.appearanceLayout),
  behavior(SettingsCategory.behaviorPermissions),
  accessibility(SettingsCategory.behaviorPermissions),
  permissions(SettingsCategory.behaviorPermissions),
  notification(SettingsCategory.notificationsReminders),
  reminder(SettingsCategory.notificationsReminders),
  download(SettingsCategory.transferConnection),
  upload(SettingsCategory.transferConnection),
  connection(SettingsCategory.transferConnection),
  backup(SettingsCategory.privacyData),
  privacy(SettingsCategory.privacyData),
  data(SettingsCategory.privacyData);

  const SettingsSection(this.category);

  /// 本小节属于哪个大类页。
  final SettingsCategory category;

  /// 分组小标题文案。
  String label(AppLocalizations l10n) => switch (this) {
    SettingsSection.appearance => l10n.categoryAppearance,
    SettingsSection.layout => l10n.sectionLayout,
    SettingsSection.behavior => l10n.categoryBehavior,
    SettingsSection.accessibility => l10n.categoryAccessibility,
    SettingsSection.permissions => l10n.categoryPermissions,
    SettingsSection.notification => l10n.notifications,
    SettingsSection.reminder => l10n.sectionReminder,
    SettingsSection.download => l10n.sectionDownload,
    SettingsSection.upload => l10n.sectionUpload,
    SettingsSection.connection => l10n.categoryConnection,
    SettingsSection.backup => l10n.backupAndRestore,
    SettingsSection.privacy => l10n.categoryPrivacy,
    SettingsSection.data => l10n.categoryData,
  };
}

/// 单个设置大类页：独立打开（小屏 push / 大屏单栏页）或嵌在「我的」右侧
/// 详情窗格里。两种形态共用同一份条目与搜索逻辑，只是外壳不同。
class SettingsCategoryPage extends ConsumerStatefulWidget {
  const SettingsCategoryPage({
    super.key,
    required this.category,
    this.embedded = false,
    this.searching = false,
    this.query = '',
    this.onSwitchCategory,
    this.onOpenSubPage,
    this.scrollController,
    this.contentMaxWidth,
  });

  /// 本页展示哪个大类。
  final SettingsCategory category;

  /// 嵌在「我的」右侧详情窗格里：不画顶栏，页内也只有正文
  /// （标题 / 搜索在「我的」页的顶栏上）。
  final bool embedded;

  /// 嵌入窗格时由外层顶栏持有的搜索状态：`true` 时正文换成搜索结果。
  final bool searching;

  /// 嵌入窗格时的搜索关键词。
  final String query;

  /// [embedded] 时：搜索命中其他类别、点击切换后通知外层更新选中项。
  final ValueChanged<SettingsCategory>? onSwitchCategory;

  /// [embedded] 时：点开设置二级页（高级覆盖项 / 备份与恢复）时
  /// 通知外层把窗格内容换成二级页；不传时按独立页 push。
  final ValueChanged<ProfileSubPage>? onOpenSubPage;

  /// 滚动控制器；不传时页面自建。嵌入窗格时由外层持有，
  /// 切换类别再切回来滚动位置不丢。
  final ScrollController? scrollController;

  /// 嵌入大屏右窗格时的正文最大宽度；为空时正文铺满可用宽度。
  final double? contentMaxWidth;

  @override
  ConsumerState<SettingsCategoryPage> createState() =>
      _SettingsCategoryPageState();
}

class _Entry {
  const _Entry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.keywords,
    required this.section,
    required this.build,
    this.visible,
    this.inAdvancedPage = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final List<String> keywords;

  /// 所属分组小节：决定它出现在哪个大类页的哪个小标题下。
  final SettingsSection section;

  final Widget Function(BuildContext context) build;

  /// 是否显示（默认显示）。跟随当前主题等运行时状态的条件项用它。
  final bool Function(BuildContext context)? visible;

  /// 只出现在「高级覆盖项」二级页：本页列表不渲染，仅参与搜索
  /// （搜索结果里点击直达高级覆盖项页）。
  final bool inAdvancedPage;
}

class _SettingsCategoryPageState extends ConsumerState<SettingsCategoryPage>
    with WidgetsBindingObserver {
  bool _searching = false;
  bool? _notifGranted;

  /// 动态取色支持情况：进入设置页探测一次（带缓存），不放在会随
  /// 搜索 / 滚动重建的 tile 里反复查询。
  bool? _dynamicColorSupported;
  PermissionSnapshot? _permissions;

  final TextEditingController _search = TextEditingController();

  /// 页面自建的滚动控制器；外层传入 [SettingsCategoryPage.scrollController]
  /// 时不用它，销毁时也不释放外层的。
  ScrollController? _ownScroll;

  /// 设置页列表；传给 TopBarOverlayScaffold / FastScrollbar 后
  /// 点顶栏空白即可回到顶部。
  ScrollController get _list =>
      widget.scrollController ?? (_ownScroll ??= ScrollController());

  /// 搜索态与关键词：独立页用自己的状态，嵌入窗格时用外层顶栏传进来的。
  bool get _searchActive => widget.embedded ? widget.searching : _searching;
  String get _searchText => widget.embedded ? widget.query : _search.text;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshNotifPermission();
    _refreshPermissions();
    _probeDynamicColor();
  }

  Future<void> _probeDynamicColor() async {
    final supported = await DynamicColorSupport.isSupported();
    if (mounted) setState(() => _dynamicColorSupported = supported);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    _ownScroll?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SettingsCategoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 独立页切到别的类别：收掉上一页的搜索状态
    //（嵌入窗格时搜索状态在外层「我的」页，不在这里处理）
    if (!widget.embedded &&
        oldWidget.category != widget.category &&
        _searching) {
      _searching = false;
      _search.clear();
    }
  }

  /// 从系统设置页返回时刷新权限状态。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
      _refreshNotifPermission();
    }
  }

  Future<void> _refreshNotifPermission() async {
    final granted = await NotificationService.instance.hasPermission();
    if (mounted) setState(() => _notifGranted = granted);
  }

  Future<void> _refreshPermissions() async {
    final snapshot = await AppPermissions.instance.status();
    if (mounted) setState(() => _permissions = snapshot);
  }

  List<_Entry> _entries(
    SettingsStore settings,
    PlatformCapabilities capabilities,
  ) {
    final l10n = context.l10n;
    String themeModeName() => switch (settings.themeMode) {
      'light' => l10n.light,
      'dark' => l10n.dark,
      _ => l10n.followSystem,
    };
    return [
      _Entry(
        id: 'language',
        title: l10n.language,
        subtitle: languageLabel(l10n, settings.language),
        keywords: const ['language', 'locale', 'zh', 'en', '语言', '中文', '英语'],
        section: SettingsSection.appearance,
        build: (context) => const LanguageSettingsTile(),
      ),
      _Entry(
        id: 'theme_mode',
        title: l10n.themeMode,
        subtitle: themeModeName(),
        keywords: l10n.themeModeKeywords.split(' '),
        section: SettingsSection.appearance,
        build: (context) =>
            const ThemeSettingsTile(type: ThemeSettingsTileType.mode),
      ),
      _Entry(
        id: 'oled',
        title: l10n.oled,
        subtitle: '',
        keywords: l10n.oledKeywords.split(' '),
        section: SettingsSection.appearance,
        // 纯黑只对深色界面有意义：深色模式、或「跟随系统」且系统是深色时
        // 才出现（等价于「当前实际是深色界面」）。
        visible: (context) => Theme.of(context).brightness == Brightness.dark,
        build: (context) =>
            const ThemeSettingsTile(type: ThemeSettingsTileType.oledBlack),
      ),
      _Entry(
        id: 'theme_seed',
        title: l10n.themeColor,
        subtitle: themeColorSettingLabel(
          l10n,
          dynamicColor: settings.dynamicColor,
          seed: settings.themeSeed,
          dynamicColorSource: capabilities.dynamicColorSource,
        ),
        keywords: [
          ...l10n.themeColorKeywords.split(' '),
          ...l10n.dynamicColorKeywords.split(' '),
        ],
        section: SettingsSection.appearance,
        // 探测完成前按「支持」处理（与旧开关一致），避免闪一下置灰。
        build: (context) => ThemeColorSettingsTile(
          dynamicSupported: _dynamicColorSupported ?? true,
        ),
      ),
      _Entry(
        id: 'hide_top_bar',
        title: l10n.hideTopBar,
        subtitle: '',
        keywords: l10n.hideTopBarKeywords.split(' '),
        section: SettingsSection.layout,
        build: (context) => const NavigationAppearanceSettingsTile(
          setting: NavigationAppearanceSetting.hideTopBar,
        ),
      ),
      _Entry(
        id: 'hide_bottom_bar',
        title: l10n.hideBottomBar,
        subtitle: '',
        keywords: l10n.hideBottomBarKeywords.split(' '),
        section: SettingsSection.layout,
        build: (context) => const NavigationAppearanceSettingsTile(
          setting: NavigationAppearanceSetting.hideBottomBar,
        ),
      ),
      _Entry(
        id: 'floating_nav',
        title: l10n.floatingNav,
        subtitle: '',
        keywords: l10n.floatingNavKeywords.split(' '),
        section: SettingsSection.appearance,
        build: (context) => const NavigationAppearanceSettingsTile(
          setting: NavigationAppearanceSetting.floatingNav,
        ),
      ),
      _Entry(
        id: 'nav_items',
        title: l10n.navBarItems,
        subtitle: navItemsLabel(
          l10n,
          transfers: settings.navShowTransfers,
          favorites: settings.navShowFavorites,
        ),
        keywords: l10n.navBarItemsKeywords.split(' '),
        section: SettingsSection.layout,
        build: (context) => const NavBarItemsSettingsTile(),
      ),
      _Entry(
        id: 'swipe_tabs',
        title: l10n.swipeTabs,
        subtitle: l10n.swipeTabsSubtitle,
        keywords: l10n.swipeTabsKeywords.split(' '),
        section: SettingsSection.layout,
        build: (context) => const NavigationAppearanceSettingsTile(
          setting: NavigationAppearanceSetting.swipeTabs,
        ),
      ),
      _Entry(
        id: 'transition_animations',
        title: l10n.transitionAnimations,
        subtitle: l10n.transitionAnimationsSubtitle,
        keywords: l10n.transitionAnimationsKeywords.split(' '),
        section: SettingsSection.appearance,
        build: (context) => const NavigationAppearanceSettingsTile(
          setting: NavigationAppearanceSetting.transitionAnimations,
        ),
      ),
      _Entry(
        id: 'download_dir',
        title: l10n.downloadDir,
        subtitle:
            settings.downloadDirTree ??
            settings.downloadDir ??
            l10n.defaultDownloadDir('…'),
        keywords: l10n.downloadDirKeywords.split(' '),
        section: SettingsSection.download,
        build: (context) => const DownloadDirectorySettingsTile(),
      ),
      _Entry(
        id: 'launch_page',
        title: l10n.launchPage,
        subtitle: launchPageLabel(l10n, settings.launchPage),
        keywords: l10n.launchPageKeywords.split(' '),
        section: SettingsSection.behavior,
        build: (context) => const LaunchPageSettingsTile(),
      ),
      _Entry(
        id: 'home_folder_open',
        title: l10n.homeFolderOpen,
        subtitle: homeFolderOpenLabel(l10n, settings.homeFolderOpenMode),
        keywords: l10n.homeFolderOpenKeywords.split(' '),
        section: SettingsSection.behavior,
        build: (context) => const HomeFolderOpenSettingsTile(),
      ),
      _Entry(
        id: 'cache_folders',
        title: l10n.cacheFolders,
        subtitle: l10n.cacheFoldersSubtitle,
        keywords: l10n.cacheFoldersKeywords.split(' '),
        section: SettingsSection.behavior,
        build: (context) => const CachePageSettingsTile(cacheFolders: true),
      ),
      _Entry(
        id: 'load_all_pages',
        title: l10n.loadAllPages,
        subtitle: l10n.loadAllPagesSubtitle,
        keywords: l10n.loadAllPagesKeywords.split(' '),
        section: SettingsSection.behavior,
        build: (context) => const CachePageSettingsTile(cacheFolders: false),
      ),
      _Entry(
        id: 'notify_progress',
        title: l10n.notifProgress,
        subtitle: l10n.notifProgressSubtitle,
        keywords: l10n.notifProgressKeywords.split(' '),
        section: SettingsSection.notification,
        visible: (_) => capabilities.supportsPersistentProgressNotifications,
        build: (context) => NotificationSettingsTile(
          done: false,
          onPermissionChanged: (granted) {
            if (mounted) setState(() => _notifGranted = granted);
          },
        ),
      ),
      _Entry(
        id: 'notify_done',
        title: l10n.notifDone,
        subtitle: l10n.notifDoneSubtitle,
        keywords: l10n.notifDoneKeywords.split(' '),
        section: SettingsSection.notification,
        visible: (_) => capabilities.supportsLocalNotifications,
        build: (context) => NotificationSettingsTile(
          done: true,
          onPermissionChanged: (granted) {
            if (mounted) setState(() => _notifGranted = granted);
          },
        ),
      ),
      _Entry(
        id: 'favorite_update_notify',
        title: l10n.favoriteUpdateNotify,
        subtitle: l10n.favoriteUpdateNotifySubtitle,
        keywords: const ['收藏', '文件夹', '更新', '通知'],
        section: SettingsSection.notification,
        visible: (_) => capabilities.supportsLocalNotifications,
        build: (context) => FavoriteUpdateNotificationSettingsTile(
          onPermissionChanged: (granted) {
            if (mounted) setState(() => _notifGranted = granted);
          },
        ),
      ),
      _Entry(
        id: 'clipboard_link',
        title: l10n.clipboardLinkPrompt,
        subtitle: l10n.clipboardLinkPromptSubtitle,
        keywords: l10n.clipboardLinkPromptKeywords.split(' '),
        section: SettingsSection.reminder,
        build: (context) => const ClipboardLinkPromptTile(),
      ),
      _Entry(
        id: 'favorite_auto_check',
        title: l10n.favoriteAutoCheck,
        subtitle: '',
        keywords: const ['收藏', '文件夹', '更新', '自动', '检测'],
        section: SettingsSection.reminder,
        build: (context) => FavoriteAutoCheckSettingsTile(
          onPermissionChanged: (granted) {
            if (mounted) setState(() => _notifGranted = granted);
          },
        ),
      ),
      _Entry(
        id: 'favorite_check_scope',
        title: l10n.favoriteCheckScope,
        subtitle: l10n.favoriteCheckScopeAll,
        keywords: const ['收藏', '文件夹', '检测', '范围'],
        section: SettingsSection.reminder,
        build: (context) => const FavoriteCheckScopeSettingsTile(),
      ),
      _Entry(
        id: 'favorite_check_frequency',
        title: l10n.favoriteCheckFrequency,
        subtitle: l10n.favoriteCheckWeekly,
        keywords: const ['收藏', '文件夹', '检测', '频率', '每天', '每周', '每月'],
        section: SettingsSection.reminder,
        build: (context) => const FavoriteCheckFrequencySettingsTile(),
      ),
      // 三项系统权限（通知 / 安装应用 / 忽略电池优化）收进一个弹窗，
      // 设置页只留一个「管理权限」入口
      _Entry(
        id: 'manage_permissions',
        title: l10n.managePermissions,
        subtitle: '',
        keywords: [
          ...l10n.managePermissionsKeywords.split(' '),
          ...l10n.permissionInstallKeywords.split(' '),
          ...l10n.permissionBatteryKeywords.split(' '),
          ...l10n.notifPermissionKeywords.split(' '),
        ],
        section: SettingsSection.permissions,
        visible: (_) => capabilities.supportsPermissionManagement,
        build: (context) => ListTile(
          leading: const Icon(Icons.shield),
          title: Text(context.l10n.managePermissions),
          onTap: () => _showManagePermissions(context),
        ),
      ),
      _Entry(
        id: 'default_links',
        title: l10n.manageDefaultLinks,
        subtitle: l10n.manageDefaultLinksSubtitle,
        keywords: l10n.manageDefaultLinksKeywords.split(' '),
        section: SettingsSection.permissions,
        visible: (_) => capabilities.supportsDefaultLinkSettings,
        build: (context) => ListTile(
          leading: const Icon(Icons.link_outlined),
          title: Text(context.l10n.manageDefaultLinks),
          subtitle: Text(context.l10n.manageDefaultLinksSubtitle),
          onTap: _openDefaultLinkSettings,
        ),
      ),
      _Entry(
        id: 'app_settings',
        title: l10n.openSystemSettings,
        subtitle: '',
        keywords: l10n.openSystemSettingsKeywords.split(' '),
        section: SettingsSection.permissions,
        visible: (_) => capabilities.supportsAppSettingsPage,
        build: (context) => ListTile(
          leading: const Icon(Icons.page_info),
          title: Text(context.l10n.openSystemSettings),
          onTap: _openAppSettings,
        ),
      ),
      _Entry(
        id: 'interval',
        title: l10n.requestInterval,
        subtitle: l10n.requestIntervalSubtitle(settings.requestInterval),
        keywords: l10n.requestIntervalKeywords.split(' '),
        section: SettingsSection.connection,
        build: (context) => const RequestIntervalSettingsTile(),
      ),
      _Entry(
        id: 'mcp_server',
        title: l10n.mcpServer,
        subtitle: l10n.mcpServerSubtitle,
        keywords: l10n.mcpServerKeywords.split(' '),
        section: SettingsSection.connection,
        visible: (_) => capabilities.supportsMcpServer,
        build: (context) => McpServerSettingsEntry(
          onTap: () => _openSubPage(context, ProfileSubPage.mcp),
        ),
      ),
      _Entry(
        id: 'max_uploads',
        title: l10n.maxUploads,
        subtitle: '${settings.maxUploads}',
        keywords: l10n.uploadKeywords.split(' '),
        section: SettingsSection.upload,
        build: (context) => const TransferConcurrencySettingsTile(
          setting: TransferConcurrencySetting.uploads,
        ),
      ),
      _Entry(
        id: 'auto_start_uploads',
        title: l10n.autoStartUploads,
        subtitle: l10n.autoStartUploadsSubtitle,
        keywords: l10n.autoStartUploadsKeywords.split(' '),
        section: SettingsSection.upload,
        build: (context) => const AutoStartUploadSettingsTile(),
      ),
      _Entry(
        id: 'skip_oversize_uploads',
        title: l10n.skipOversizeUploads,
        subtitle: l10n.skipOversizeUploadsSubtitle,
        keywords: l10n.skipOversizeUploadsKeywords.split(' '),
        section: SettingsSection.upload,
        build: (context) => const UploadFilterSettingsTile(
          setting: UploadFilterSetting.oversize,
        ),
      ),
      _Entry(
        id: 'skip_unsupported_uploads',
        title: l10n.skipUnsupportedUploads,
        subtitle: l10n.skipUnsupportedUploadsSubtitle,
        keywords: l10n.skipUnsupportedUploadsKeywords.split(' '),
        section: SettingsSection.upload,
        build: (context) => const UploadFilterSettingsTile(
          setting: UploadFilterSetting.unsupported,
        ),
      ),
      _Entry(
        id: 'max_downloads',
        title: l10n.maxDownloads,
        subtitle: '${settings.maxDownloads}',
        keywords: l10n.downloadKeywords.split(' '),
        section: SettingsSection.download,
        build: (context) => const TransferConcurrencySettingsTile(
          setting: TransferConcurrencySetting.downloads,
        ),
      ),
      _Entry(
        id: 'single_file_download_connections',
        title: l10n.singleFileDownloadConnections,
        subtitle: '${settings.downloadConnections}',
        keywords: l10n.singleFileDownloadConnectionsKeywords.split(' '),
        section: SettingsSection.download,
        build: (context) => const TransferConcurrencySettingsTile(
          setting: TransferConcurrencySetting.singleFileConnections,
        ),
      ),
      // 高级覆盖项入口：排在「连接」组最后（不再单占一组）
      _Entry(
        id: 'advanced',
        title: l10n.advanced,
        subtitle: '',
        keywords: const [
          'advanced',
          'api',
          '接口',
          '上传路径',
          'ua',
          'user agent',
          '覆盖',
        ],
        section: SettingsSection.connection,
        build: (context) => ListTile(
          leading: const Icon(Icons.tune),
          title: Text(context.l10n.advanced),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openSubPage(context, ProfileSubPage.advanced),
        ),
      ),
      _Entry(
        id: 'api_host',
        title: l10n.apiHost,
        subtitle: apiHostLabel(settings.apiHost),
        keywords: l10n.apiHostKeywords.split(' '),
        section: SettingsSection.connection,
        inAdvancedPage: true,
        build: (context) => const AdvancedConnectionSettingsTile(
          setting: AdvancedConnectionSetting.apiHost,
        ),
      ),
      _Entry(
        id: 'upload_path',
        title: l10n.uploadPath,
        subtitle: settings.uploadPath,
        keywords: l10n.uploadPathKeywords.split(' '),
        section: SettingsSection.connection,
        inAdvancedPage: true,
        build: (context) => const AdvancedConnectionSettingsTile(
          setting: AdvancedConnectionSetting.uploadPath,
        ),
      ),
      _Entry(
        id: 'user_agent',
        title: l10n.userAgent,
        subtitle: userAgentLabel(
          l10n,
          settings.desktopUserAgent,
          settings.mobileUserAgent,
        ),
        keywords: l10n.userAgentKeywords.split(' '),
        section: SettingsSection.connection,
        inAdvancedPage: true,
        build: (context) => const AdvancedConnectionSettingsTile(
          setting: AdvancedConnectionSetting.userAgent,
        ),
      ),
      _Entry(
        id: 'backup',
        title: l10n.backupAndRestore,
        subtitle: l10n.backupAndRestoreSubtitle,
        keywords: l10n.backupKeywords.split(' '),
        section: SettingsSection.backup,
        build: (context) => ListTile(
          leading: const Icon(Icons.sync),
          title: Text(context.l10n.backupAndRestore),
          subtitle: Text(context.l10n.backupAndRestoreSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openSubPage(context, ProfileSubPage.backup),
        ),
      ),
      _Entry(
        id: 'recent_limit',
        title: l10n.recentLimit,
        subtitle: settings.recentLimit <= 0
            ? l10n.recentLimitOff
            : l10n.recentLimitValue(settings.recentLimit),
        keywords: l10n.recentLimitKeywords.split(' '),
        section: SettingsSection.data,
        build: (context) => const RecentLimitSettingsTile(),
      ),
      _Entry(
        id: 'clear_cache',
        title: l10n.clearCache,
        subtitle: l10n.clearCacheSubtitle,
        keywords: l10n.clearCacheKeywords.split(' '),
        section: SettingsSection.data,
        build: (context) => ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: Text(context.l10n.clearCache),
          onTap: () => _clearCache(context),
        ),
      ),
      _Entry(
        id: 'clear_data',
        title: l10n.clearData,
        subtitle: '',
        keywords: l10n.clearDataKeywords.split(' '),
        section: SettingsSection.data,
        build: (context) => ListTile(
          leading: const Icon(Icons.ink_eraser),
          title: Text(context.l10n.clearData),
          onTap: () => _clearData(context),
        ),
      ),
      _Entry(
        id: 'show_cookie',
        title: l10n.showCookie,
        subtitle: l10n.showCookieSubtitle,
        keywords: l10n.showCookieKeywords.split(' '),
        section: SettingsSection.privacy,
        build: (context) => const ShowCookieSettingsTile(),
      ),
      _Entry(
        id: 'export_logs',
        title: l10n.exportLogs,
        subtitle: l10n.exportLogsSubtitle,
        keywords: l10n.exportLogsKeywords.split(' '),
        section: SettingsSection.privacy,
        build: (context) => ListTile(
          leading: const Icon(Icons.article_outlined),
          title: Text(context.l10n.exportLogs),
          subtitle: Text(context.l10n.exportLogsSubtitle),
          onTap: () => _exportLogs(context),
        ),
      ),
      _Entry(
        id: 'motion_mode',
        title: l10n.globalAnimations,
        subtitle: motionModeLabel(l10n, settings.motionMode),
        keywords: l10n.motionModeKeywords.split(' '),
        section: SettingsSection.accessibility,
        build: (context) => const MotionSettingsTile(),
      ),
      _Entry(
        id: 'a11y_feedback',
        title: l10n.a11yFeedback,
        subtitle: '',
        keywords: l10n.a11yFeedbackKeywords.split(' '),
        section: SettingsSection.accessibility,
        build: (context) => ListTile(
          leading: const Icon(Icons.mail_outlined),
          title: Text(context.l10n.a11yFeedback),
          onTap: () => _showA11yFeedbackDialog(context),
        ),
      ),
    ];
  }

  /// 退出搜索：清空关键词并切回分类列表（与收藏页同一套行为）。
  void _exitSearch() {
    setState(() {
      _searching = false;
      _search.clear();
    });
  }

  /// 打开设置二级页：嵌在「我的」右窗格时交给外层换窗格内容，
  /// 独立页保持 push。
  void _openSubPage(BuildContext context, ProfileSubPage sub) {
    final open = widget.onOpenSubPage;
    if (widget.embedded && open != null) {
      open(sub);
      return;
    }
    Navigator.of(context).push(
      LanCloudPageRoute<void>(
        builder: (_) => switch (sub) {
          ProfileSubPage.advanced => const _AdvancedPage(),
          ProfileSubPage.backup => const BackupPage(),
          ProfileSubPage.mcp => const McpSettingsPage(),
          ProfileSubPage.licenses => const LicensesPage(),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsStoreProvider);
    final capabilities = ref.watch(platformCapabilitiesProvider);
    final l10n = context.l10n;
    final entries = _entries(
      settings,
      capabilities,
    ).where((e) => e.visible?.call(context) ?? true).toList();
    final query = _searchText.trim().toLowerCase();

    final matching = entries
        .where(
          (e) =>
              e.title.toLowerCase().contains(query) ||
              e.subtitle.toLowerCase().contains(query) ||
              e.section.label(l10n).toLowerCase().contains(query) ||
              e.section.category.label(l10n).toLowerCase().contains(query) ||
              e.keywords.any((k) => k.toLowerCase().contains(query)),
        )
        .toList();

    // 本页内容：正常态 = 各分组小节；搜索态 = 本页命中 + 「其他设置项」
    final children = _searchActive
        ? _buildSearchResults(context, matching)
        : _buildSections(context, entries);

    if (widget.embedded) return _buildEmbedded(children);

    return PopScope(
      // 搜索时返回先退出搜索（与收藏页一致），再退出页面
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _searching) _exitSearch();
      },
      child: TopBarOverlayScaffold(
        controller: _list,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
          // 搜索时「关闭搜索」占用返回按钮的位置（与收藏页一致）
          leading: _searching
              ? IconButton(
                  tooltip: l10n.closeSearch,
                  icon: const Icon(Icons.close),
                  onPressed: _exitSearch,
                )
              : const AppBarBackButton(),
          // 标题 ↔ 搜索框带显示 / 隐藏动画，不要直接闪出来
          title: AppBarSearchSwitcher(
            searching: _searching,
            title: Text(widget.category.label(l10n)),
            searchField: TextField(
              contextMenuBuilder: m3eEditableTextContextMenuBuilder,
              controller: _search,
              autofocus: true,
              decoration: InputDecoration(
                hintText: l10n.searchSettings,
                border: InputBorder.none,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          actions: _searching
              ? const <Widget>[]
              : [
                  AppBarIconAction(
                    tooltip: l10n.searchSettings,
                    icon: Icons.search,
                    onPressed: () => setState(() => _searching = true),
                  ),
                ],
        ),
        slivers: [
          M3eReadingSliverPadding(
            padding: kM3eSectionPagePadding,
            // 整块布局：分组高度差异大，懒布局会让 maxScrollExtent 一直修正、
            // 滚动条滑块长度抖动（见 SliverColumn 注释）
            // 整块布局：分组高度差异大，懒布局会让 maxScrollExtent 一直修正、
            // 滚动条滑块长度抖动（见 SliverColumn 注释）
            sliver: SliverColumn(children: children),
          ),
        ],
      ),
    );
  }

  /// 嵌在「我的」右侧详情窗格里的形态：只有正文（标题 / 搜索在外层顶栏），
  /// 卡片外形（圆角、底色）由「我的」页统一提供。
  Widget _buildEmbedded(List<Widget> children) {
    // 顶栏是「我的」页的浮层：正文顶上留出等高占位（与其它页一致），
    // 顶栏收起时随内容滚走；滑块也不要从顶栏下面露头。
    final headerHeight = MediaQuery.paddingOf(context).top + kToolbarHeight;
    return FastScrollbar(
      controller: _list,
      padding: EdgeInsets.only(
        top: headerHeight,
        bottom: shellBottomBarInset(context),
      ),
      child: CustomScrollView(
        controller: _list,
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: headerHeight)),
          if (widget.contentMaxWidth case final contentMaxWidth?)
            M3eReadingSliverPadding(
              maxWidth: contentMaxWidth,
              padding: kM3eSectionPagePadding,
              // 整块布局：避免懒布局估算导致滚动条滑块抖动（见 SliverColumn）
              sliver: SliverColumn(children: children),
            )
          else
            SliverPadding(
              padding: kM3eSectionPagePadding,
              // 整块布局：避免懒布局估算导致滚动条滑块抖动（见 SliverColumn）
              sliver: SliverColumn(children: children),
            ),
        ],
      ),
    );
  }

  /// 本页的分组小节：每个小节 = 小标题 + 一组设置项列表。
  List<Widget> _buildSections(BuildContext context, List<_Entry> entries) {
    final widgets = <Widget>[];
    for (final section in SettingsSection.values) {
      if (section.category != widget.category) continue;
      // 高级覆盖项下的条目（接口域名 / 上传路径 / UA）只在二级页与搜索里出现
      final list = entries
          .where((e) => e.section == section && !e.inAdvancedPage)
          .toList();
      if (list.isEmpty) continue;
      widgets
        ..add(M3eSectionHeader(section.label(context.l10n)))
        ..add(
          SegmentedList(
            children: [for (final entry in list) entry.build(context)],
          ),
        );
    }
    return widgets;
  }

  String _installStatusText() => switch (_permissions?.install) {
    PermissionState.granted => context.l10n.permissionInstallGranted,
    PermissionState.denied => context.l10n.permissionInstallDenied,
    _ => context.l10n.permissionChecking,
  };

  String _batteryStatusText() => switch (_permissions?.battery) {
    PermissionState.granted => context.l10n.permissionBatteryGranted,
    PermissionState.denied => context.l10n.permissionBatteryRestricted,
    _ => context.l10n.permissionChecking,
  };

  Future<void> _openInstallSettings() async {
    final l10n = context.l10n;
    final ok = await AppPermissions.instance.openInstallSettings();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.permissionOpenFailed)));
    }
  }

  /// 打开系统的「默认打开链接」设置页（Android 12+）。
  Future<void> _openDefaultLinkSettings() async {
    final l10n = context.l10n;
    final ok = await AppPermissions.instance.openDefaultLinkSettings();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.permissionOpenFailed)));
    }
  }

  /// 打开系统设置里的本应用信息页。
  Future<void> _openAppSettings() async {
    final l10n = context.l10n;
    final ok = await AppPermissions.instance.openAppSettings();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.permissionOpenFailed)));
    }
  }

  /// 导出运行日志：合并本机日志，交给系统「保存文件」对话框。
  Future<void> _exportLogs(BuildContext context) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await AppLog.instance.exportBundle();
      if (!mounted) return;
      if (file == null) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.exportLogsEmpty)));
        return;
      }
      final saved = await SystemFileSaver.save(
        sourcePath: file.path,
        fileName: p.basename(file.path),
        dialogTitle: l10n.filePickerSaveLogsTitle,
        mime: 'text/plain',
      );
      if (!mounted || saved == null) return; // 用户取消保存
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.exportLogsSaved(saved))),
      );
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.exportLogsFailed)));
      }
    }
  }

  /// 「清理缓存」：临时文件（拖拽 / 选文件 / 拍照副本、备份与日志导出残留、
  /// 网页缓存）+ 图片缓存 + 网盘目录列表缓存。账号、设置和已下载的文件不受影响。
  Future<void> _clearCache(BuildContext context) async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    // 统计缓存大小要遍历整个缓存目录（Windows 上可能要好几秒）：先转圈再弹确认框
    showLoadingDialog(context, l10n.loading);
    int? size;
    try {
      size = await AppCache.size();
    } finally {
      navigator.pop();
    }
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.l10n.clearCache),
        content: Text(
          size == null
              ? dialogContext.l10n.clearCacheBodyUnknown
              : dialogContext.l10n.clearCacheBody(formatBytes(size)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(dialogContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dialogContext.l10n.clean),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // 清理同样要遍历目录：这段等待弹窗写「清理中…」
    showLoadingDialog(context, l10n.cleaning);
    int? freed;
    try {
      freed = await AppCache.clear();
      // 图片缓存（内存）与网盘目录列表缓存也一起清掉
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      ref.read(driveCacheProvider).clear();
    } finally {
      // 出啥岔子都要把等待弹窗收掉，别把用户卡在转圈里
      navigator.pop();
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.l10n.cacheCleared(formatBytes(freed ?? 0))),
      ),
    );
  }

  /// 「清除数据」：多选要清除的数据（此账号的快速访问 / 最近使用、其它数据），
  /// 确认后一次性清掉。样式与其它选择弹窗一致（分组小标题 + 列表组复选行）。
  Future<void> _clearData(BuildContext context) async {
    final accountState = ref.read(accountStateProvider);
    final db = ref.read(appDbProvider);
    final l10n = context.l10n;
    final capabilities = ref.read(platformCapabilitiesProvider);
    final result = await showClearDataDialog(
      context,
      signedIn: accountState.store.activeUid != null,
      showDesktopActions: capabilities.formFactor == PlatformFormFactor.desktop,
      showWindowsRegistryAction: PlatformSupport.isWindows,
    );
    if (result == null || !context.mounted) return;
    switch (result.action) {
      case ClearDataAction.openAppDataDirectory:
        final openedData = await ref
            .read(appDataResetProvider)
            .openAppDataDirectory();
        if (!openedData && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.clearDataOpenDirectoryFailed)),
          );
        }
        break;
      case ClearDataAction.openLogsDirectory:
        final openedLogs = await ref
            .read(appDataResetProvider)
            .openLogsDirectory();
        if (!openedLogs && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.clearDataOpenDirectoryFailed)),
          );
        }
        break;
      case ClearDataAction.deleteAll:
        await _deleteAllData(context);
        break;
      case ClearDataAction.clearSelected:
        await _clearSelectedData(context, db, result.selected);
        break;
    }
  }

  Future<void> _clearSelectedData(
    BuildContext context,
    AppDb db,
    Set<ClearDataOption> selected,
  ) async {
    final accountState = ref.read(accountStateProvider);
    final l10n = context.l10n;
    if (selected.isEmpty) {
      // 什么都没选就点「清除」：明确提示未选择，而不是假装清空成功
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.clearDataNothingSelected)));
      return;
    }
    final uid = accountState.store.activeUid ?? '';
    try {
      if (selected.contains(ClearDataOption.quickAccess)) {
        await db.clearPins(uid);
      }
      if (selected.contains(ClearDataOption.recents)) {
        await db.clearRecents(uid);
      }
      if (selected.contains(ClearDataOption.folderColors)) {
        await db.clearFolderColors(uid);
      }
      if (selected.contains(ClearDataOption.otherAccounts)) {
        await db.clearOtherUsageData(uid);
      }
    } catch (_) {
      // 本地库出错时静默跳过：清除是尽力而为，不打断用户
    }
    if (selected.contains(ClearDataOption.logs)) {
      await AppLog.instance.clear();
    }
    if (selected.contains(ClearDataOption.registry)) {
      NotificationService.removeWindowsRegistryEntry();
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.cleared)));
  }

  Future<void> _deleteAllData(BuildContext context) async {
    final transfers = ref.read(transferManagerProvider);
    final confirmed = await showDeleteAllDataConfirmation(
      context,
      hasActiveTransfers: transfers.hasActiveTransfers,
    );
    if (confirmed != true || !context.mounted) return;

    final navigator = Navigator.of(context, rootNavigator: true);
    final l10n = context.l10n;
    final db = ref.read(appDbProvider);
    final reset = ref.read(appDataResetProvider);
    unawaited(showLoadingDialog(context, l10n.clearDataClearingAll));
    var failed = false;
    try {
      await reset.resetAndExit(
        cancelTransfers: transfers.cancelAllForDataReset,
        deleteDatabase: db.closeAndDelete,
      );
    } catch (_) {
      failed = true;
    } finally {
      if (navigator.mounted) navigator.pop();
    }
    if (failed && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.clearDataDeleteAllFailed)));
    }
  }

  Future<void> _requestBatteryOptimization() async {
    final l10n = context.l10n;
    final ok = await AppPermissions.instance.requestBattery();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.permissionOpenFailed)));
    }
  }

  Future<void> _requestNotifPermission() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final granted = await NotificationService.instance.requestPermission();
    if (mounted) setState(() => _notifGranted = granted);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          granted
              ? l10n.notifPermissionGranted
              : l10n.notifPermissionDeniedHint,
        ),
      ),
    );
  }

  /// 「管理权限」弹窗：通知 / 安装应用 / 忽略电池优化三项系统权限。
  /// 样式与「识别二维码」弹窗一致（标题 + 分组列表），只有 Android 会用到。
  Future<void> _showManagePermissions(BuildContext context) {
    final l10n = context.l10n;
    final notifStatus = _notifGranted == null
        ? l10n.notifPermissionChecking
        : (_notifGranted!
              ? l10n.notifPermissionGranted
              : l10n.notifPermissionDenied);
    return showAppSheet<void>(
      context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              l10n.managePermissions,
              style: context.m3eEmphasizedTheme.titleLarge,
            ),
          ),
          SheetListGroup(
            margin: SheetListGroup.endMargin,
            children: [
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: Text(l10n.notifPermission),
                subtitle: Text(notifStatus),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).pop();
                  _requestNotifPermission();
                },
              ),
              ListTile(
                leading: const Icon(Icons.install_mobile),
                title: Text(l10n.permissionInstall),
                subtitle: Text(_installStatusText()),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).pop();
                  _openInstallSettings();
                },
              ),
              ListTile(
                leading: const Icon(Icons.battery_0_bar),
                title: Text(l10n.permissionBattery),
                subtitle: Text(_batteryStatusText()),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).pop();
                  _requestBatteryOptimization();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 搜索结果：优先本页命中的条目（按分组小节分块），其余类别归入
  /// 「其他设置项」，点击切换到对应设置页。
  List<Widget> _buildSearchResults(
    BuildContext context,
    List<_Entry> matching,
  ) {
    final l10n = context.l10n;
    if (_searchText.trim().isEmpty) {
      return [
        const SizedBox(height: 48),
        Center(child: Text(l10n.searchPlaceholder)),
      ];
    }
    final mine = matching
        .where(
          (e) => !e.inAdvancedPage && e.section.category == widget.category,
        )
        .toList();
    final others = matching
        .where((e) => e.inAdvancedPage || e.section.category != widget.category)
        .toList();
    if (mine.isEmpty && others.isEmpty) {
      return [const SizedBox(height: 48), Center(child: Text(l10n.noMatch))];
    }
    final widgets = <Widget>[];
    for (final section in SettingsSection.values) {
      if (section.category != widget.category) continue;
      final list = mine.where((e) => e.section == section).toList();
      if (list.isEmpty) continue;
      widgets
        ..add(M3eSectionHeader(section.label(l10n)))
        ..add(
          SegmentedList(
            children: [for (final entry in list) entry.build(context)],
          ),
        );
    }
    if (others.isNotEmpty) {
      widgets
        ..add(M3eSectionHeader(l10n.searchOtherSettings))
        ..add(
          SegmentedList(
            children: [
              for (final entry in others) _otherResultTile(context, entry),
            ],
          ),
        );
    }
    return widgets;
  }

  /// 「其他设置项」里的行：纯导航行（只显示所在大类），点击切到对应设置页。
  Widget _otherResultTile(BuildContext context, _Entry entry) {
    final l10n = context.l10n;
    final target = entry.inAdvancedPage
        ? l10n.categoryAdvanced
        : entry.section.category.label(l10n);
    return ListTile(
      title: Text(entry.title),
      subtitle: Text(target, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _openSearchTarget(entry),
    );
  }

  /// 搜索结果里点「其他设置项」：
  /// - 独立页：pushReplacement 换成目标页（小屏上来回点不会堆出一串设置页）；
  /// - 详情窗格：通知外层切换选中的类别；
  /// - 「高级覆盖项」下的条目：打开高级覆盖项页（窗格内直接盖一层）。
  void _openSearchTarget(_Entry entry) {
    if (entry.inAdvancedPage) {
      // 窗格内直接换成高级覆盖项页；独立页 pushReplacement 换成它
      if (widget.embedded && widget.onOpenSubPage != null) {
        widget.onOpenSubPage!(ProfileSubPage.advanced);
        return;
      }
      final route = LanCloudPageRoute<void>(
        builder: (_) => const _AdvancedPage(),
      );
      if (widget.embedded) {
        Navigator.of(context).push(route);
      } else {
        Navigator.of(context).pushReplacement(route);
      }
      return;
    }
    final target = entry.section.category;
    if (widget.embedded) {
      widget.onSwitchCategory?.call(target);
      return;
    }
    Navigator.of(context).pushReplacement(
      LanCloudPageRoute<void>(
        builder: (_) => SettingsCategoryPage(category: target),
      ),
    );
  }

  /// 「无障碍相关问题」：先在弹窗里说明用途，确认后复制反馈邮箱并唤起邮件。
  static Future<void> _showA11yFeedbackDialog(BuildContext context) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.a11yFeedbackDialogTitle),
        content: Text(l10n.a11yFeedbackDialogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.feedback),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    // 先复制邮箱：即使设备上没有邮件应用，用户也拿到了地址
    await Clipboard.setData(const ClipboardData(text: _kA11yFeedbackEmail));
    if (!context.mounted) return;
    showAppToast(context, l10n.emailCopied);
    await launchUrl(
      Uri(scheme: 'mailto', path: _kA11yFeedbackEmail),
      mode: LaunchMode.externalApplication,
    );
  }
}

/// 高级覆盖项正文：提示 + 接口域名 / 上传路径 / UA。
/// 独立页（push）与「我的」右窗格共用；外壳由宿主提供。
class AdvancedContent extends StatelessWidget {
  const AdvancedContent({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          // 页面容器负责左右留白，提示卡与下方列表之间保留 16dp。
          padding: const EdgeInsets.only(bottom: kPageContentBlockGap),
          child: InfoHintCard(text: l10n.advancedHint),
        ),
        SegmentedList(
          children: [
            const AdvancedConnectionSettingsTile(
              setting: AdvancedConnectionSetting.apiHost,
            ),
            const AdvancedConnectionSettingsTile(
              setting: AdvancedConnectionSetting.uploadPath,
            ),
            const AdvancedConnectionSettingsTile(
              setting: AdvancedConnectionSetting.userAgent,
            ),
          ],
        ),
      ],
    );
  }
}

/// 高级覆盖项二级页（独立打开）。
class _AdvancedPage extends StatelessWidget {
  const _AdvancedPage();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return TopBarOverlayScaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        leading: const AppBarBackButton(),
        title: Text(l10n.advanced),
      ),
      slivers: [
        M3eReadingSliverPadding(
          padding: kM3eSectionPagePadding.copyWith(top: 16),
          // 整块布局：避免懒布局估算导致滚动条滑块抖动（见 SliverColumn）
          sliver: const SliverToBoxAdapter(child: AdvancedContent()),
        ),
      ],
    );
  }
}
