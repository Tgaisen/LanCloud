# 架构地图

> 目的：让人和 AI 代理用最少的读取量定位到该改的文件。
> 「需求 → 先读哪些文件」一节是本文件最有价值的部分，改需求前先查表。

## 一句话

蓝奏云第三方 Flutter 客户端。单进程、无后端；网络协议在 `lib/core/api/`，
状态与依赖注入由 Riverpod 管理，页面在 `lib/ui/`（平铺）。

## 启动顺序（`lib/main.dart`，按实际代码）

启动前先检查 `lancloud_reset_pending`：Linux 优先放在用户私有的
`XDG_RUNTIME_DIR`，Windows 使用当前用户 TEMP。若上次「删除所有数据」因文件
占用未删净，会在 AppLog、数据库和插件初始化之前补清理。

1. `registerThirdPartyLicenses()` — 先登记素材许可证，开源许可页要用
2. `initializePlatformSystemUi()` — 仅在 `supportsEdgeToEdgeSystemUi` 时启用
   `SystemUiMode.edgeToEdge`
3. `AppLog.instance.init()` — 接管 `FlutterError.onError` / `PlatformDispatcher.onError` / `debugPrint`
4. `initializePlatformForegroundService()` — 仅在 `supportsForegroundTask` 时
   初始化传输 / 收藏检测 / WebDAV 备份共用的后台服务
5. `AppEnvironment()` + `AppStartup.initialize()` — 组装并初始化应用级状态
6. `AppCompositionRoot` 用已初始化的 `AppEnvironment`、恢复回调和平台能力构造
   `BackupService`、`TransferDependencies` 与应用 `ProviderContainer`；
7. `SystemMotion.init()`、`NotificationService.init()`、`SharedInbox`、`IncomingLinks`
8. `BackupService.maybeAutoBackup()`（不阻塞；冷启动和 `RootShell` 回到前台
   共用同一到期判断）
9. 创建更新容器、恢复传输管理器并初始化更新服务，再初始化收藏监控与
    启动到期补检，最后执行
    `runApp(UncontrolledProviderScope(...))` — 用 `AppEnvironment` 已初始化的
    状态覆盖 Riverpod 容器；启动前主动读取 `transferManagerProvider` 保持任务
    恢复顺序。`provider` 依赖与 `ChangeNotifierProvider` 均已移除。

## 状态层

`AppEnvironment` 唯一组装应用级状态与服务，`AppStartup` 负责启动和恢复后的
状态同步。`AppCompositionRoot` 只组装已初始化对象与 Riverpod 覆盖，不接管
平台服务启动；传输和下载装配已完全移出启动流程。
`TransferManager` 同样只由 Riverpod 容器提供。`core/update/` 的
`UpdateService` 使用 Riverpod `Notifier<UpdateState>`：

| 对象 | 文件 | 说明 |
| --- | --- | --- |
| `AppCompositionRoot` | `core/app_composition_root.dart` | 用 `AppEnvironment` 与显式恢复回调组装备份、传输依赖和 Riverpod 容器；不触发启动副作用 |
| `AppEnvironment` | `core/app_environment.dart` | 唯一组装导航、账号、设置、运行时、客户端与应用级服务，只保存实例，不触发启动副作用 |
| `PlatformAppDataResetService` | `core/app_data_reset.dart` | Windows / Linux 应用数据与日志目录入口及「删除所有数据」；取消传输、关闭数据库、清理账号设置日志缓存和平台通知集成数据，并用启动标记补删占用文件 |
| `AppStartup` | `core/app_startup.dart` | 编排安全存储检查、账号/设置加载、运行时同步、目录绑定、ready、恢复重载与后台任务 |
| `TransferManager` | `core/transfer/transfer_manager.dart` | 上传/下载任务队列、待开始/手动开始、重命名、暂停/继续、保存阶段、进度与重试 |
| `TransferStore` | `core/transfer/transfer_store.dart` | 传输记录恢复、保存与删除端口；`AppDbTransferStore` 适配既有数据库 |
| `DioTransferDownloader` / `TransferDownloader` | `core/transfer/resumable_downloader.dart` | 用稳定 `.part` 文件、HTTP Range 与 `Content-Range` 校验实现断点续传；服务端不支持时回退完整下载 |
| `TransferAccountPort` | `core/transfer/transfer_account_port.dart` | 当前 UID、账号存在性、账号客户端与公开客户端端口；包装账号存储和客户端注册表 |
| `TransferDownloadPort` | `core/transfer/transfer_download_port.dart` | 下载目标模式、SAF URI、中转路径与唯一保存路径端口 |
| `DefaultTransferDownloadPort` | `core/transfer/transfer_download_port.dart` | 从实时设置、下载目录服务和公共 Downloads 能力组装生产下载端口 |
| `TransferSettingsPort` | `core/transfer/transfer_settings_port.dart` | 并发数、进度/完成通知和传输设置读取端口 |
| `TransferDependencies` | `core/transfer/transfer_dependencies.dart` | 四个传输端口组成的显式应用级依赖集合；生产入口直接构造 |
| `transferManagerProvider` | `core/transfer/transfer_manager_provider.dart` | 应用级、非 autoDispose 的 `TransferManager` 唯一实例；容器负责释放 |
| `UpdateService` | `core/update/update_service.dart` | `Notifier<UpdateState>`；更新检查、缓存、失败冷却和一次性提醒的唯一所有者；`UpdateDeliveryAdapter` 按平台选择 APK、ZIP、DEB、RPM，并读取 `/etc/os-release` 识别 Linux 包族，无法确认时回退页面 |
| `FavoriteMonitor` | `core/favorites/favorite_monitor.dart` | 收藏文件夹首项快照、更新 / 失效检测、启动补检、批量互斥与取消传播的唯一任务所有者 |
| `FavoriteCheckGateway` | `core/favorites/favorite_check_gateway.dart` | 收藏检测的公开分享探测端口；文件夹走 `resolveFolderShare`，文件走分享页校验 |
| `FavoriteMonitorReporter` | `core/favorites/favorite_monitor_reporter.dart` | 按更新 / 失效模式报告检测进度、更新通知和前台保活的窄副作用端口；测试使用 no-op 实现 |
| `AppFavoriteMonitorReporter` | `core/favorites/favorite_monitor_reporter_adapter.dart` | 组合通知服务与前台服务租约，并为更新 / 失效检测选择对应进度标题的生产 reporter |
| `FavoriteMonitorSettingsState` | `core/favorite_monitor_settings_state.dart` | 自动检测开关、范围、频率和更新通知开关的读写边界 |
| `ForegroundTaskCoordinator` | `core/foreground_task_coordinator.dart` | 传输、收藏检测与 WebDAV 备份共享的唯一前台服务；按 reason 持有，最后一个释放后停止 |
| `PlatformCapabilities` | `core/platform_capabilities.dart` | 不可变静态能力矩阵、`forPlatform()`、当前平台能力与 Riverpod provider；SDK/ABI 等底层探测仍由 `PlatformSupport` 负责 |
| `BackupService` | `core/backup/backup_service.dart` | 本地 / WebDAV 备份恢复服务；自动与手动备份共用 single-flight，应用入口通过 `backupServiceProvider` 暴露与自动备份共用的同一实例 |
| `BackupDependencies` | `core/backup/backup_dependencies.dart` | 备份所需的账号、设置、数据库和恢复后重载窄接口 |
| `BackupStoreDependencies` | `core/backup/backup_dependencies.dart` | 用既有存储与显式重载回调组装备份依赖；生产启动直接使用该实现 |
| `AppDb` | `core/data/app_db_provider.dart` | 普通 `Provider` 暴露既有单例，不监听、不自动销毁 |
| `LanzouClientRegistry` | `core/api/lanzou_client_registry.dart` | 按 uid 缓存账号客户端并保留独立公开客户端；Provider 与 `AppEnvironment` 共用同一注册表 |
| `AppLog` | `core/app_log_provider.dart` | 启动时先初始化，再通过普通 `Provider` 暴露同一实例；更新服务已从容器读取 |
| `NotificationService` | `core/notifications_provider.dart` | 初始化后通过普通 `Provider` 暴露同一单例；`TransferManager` 的进度与完成通知使用构造注入实例；完成通知可携带类型化点击动作 |
| `SharedDownloadsGateway` | `core/shared_downloads_gateway.dart` | 公共 Downloads 能力接口；生产实现委托原 MethodChannel，目录解析与传输保存改用注入实例 |
| `SettingsStore` / `AccountStore` | `core/data/*_store_provider.dart` | 普通 `Provider` 暴露已加载的可写存储，不当作监听状态；更新服务已统一读取 `settingsStoreProvider` |
| `DownloadPathService` | `core/download_path_service.dart` | 无状态默认下载目录解析；由 `DefaultTransferDownloadPort` 和启动组合根使用 |
| `AppRuntimeState` | `core/app_runtime_state.dart` | 应用启动 ready、凭据重认证提示与系统少动效信号的唯一所有者；非 autoDispose |
| `NavigationState` | `core/navigation_state.dart` | 多选、返回处理器、`driveCanHandleBack`、当前 Tab 和顶/底栏高频进度的唯一所有者 |
| `DriveState` | `core/drive_state.dart` | 目录缓存、目录请求、当前位置和可见性探针的唯一所有者 |
| `DuplicateFileScan` | `core/duplicate_files.dart` | 当前目录同名文件分组、文件 id 去重、组名排序与“保留最新”选择；大结果由 UI 懒加载 |
| `lanzouNameSortKey` | `core/file_name_collation.dart` | 网盘文件名统一排序键：拉丁字符大小写不敏感、中文按拼音 |
| `AccountState` | `core/account_state.dart` | 唯一持有 `AccountStore`；`accountStoreProvider` 从它派生 |
| `AccountLogin` | `core/account_login.dart` | Cookie 登录验证、账号落盘、客户端缓存和网盘缓存切换；通过 `accountStateProvider` 通知账号变化 |
| `AccountSession` | `core/account_session.dart` | 账号切换、移除与账号资料刷新的唯一业务入口；资料刷新强制绕过缓存、按账号串行执行并支持 `CancelToken`，由 `AppEnvironment` 构造，页面通过 `accountSessionProvider` 读取 |
| `SettingsState` | `core/settings_state.dart` | 唯一持有 `SettingsStore`；`settingsStoreProvider` 从它派生 |
| `UpdateSettingsState` | `core/update/update_settings_state.dart` | 设置子组：更新通道与自动检查开关的读写边界，持久化仍由 `SettingsStore` 独占 |
| `NotificationSettingsState` | `core/notification_settings_state.dart` | 设置子组：进度通知与完成通知开关 |
| `SearchSettingsState` | `core/search_settings_state.dart` | 设置子组：网盘、收藏与分享文件夹共享的大小写 / 全字 / 正则搜索条件；`SearchQuery` 统一编译并执行名称匹配 |
| `NavigationAppearanceSettingsState` | `core/navigation_appearance_settings_state.dart` | 设置子组：侧滑、顶/底栏隐藏、悬浮导航、转场与导航项显示开关 |
| `ThemeSettingsState` | `core/theme_settings_state.dart` | 设置子组：主题模式/种子、OLED、动态取色与全局动画开关 |
| `TransferConnectionSettingsState` | `core/transfer_connection_settings_state.dart` | 设置子组：请求间隔、并发数、API 域名、UA、上传路径、自动开始与上传前筛选 |
| `LanzouUploadPolicy` | `core/upload_policy.dart` | 从账号页取得的单文件上限 / 扩展名白名单及内置回退值；筛选任务进入 `skipped` 后不自动调度 |
| `BatchRenameRule` | `core/rename_rule.dart` | 传输页与网盘页共用的批量查找替换、正则、大小写与空名称校验；只产出预览。`core/transfer/upload_rename.dart` 保留上传侧兼容别名 |
| `ListHomeSettingsState` | `core/list_home_settings_state.dart` | 设置子组：网盘 / 收藏 / 文件夹选择器排序、首页折叠、最近使用上限与文件夹打开模式 |
| `LanguageClipboardSettingsState` | `core/language_clipboard_settings_state.dart` | 设置子组：界面语言与复制分享链接提示 |
| `CachePageSettingsState` | `core/cache_page_settings_state.dart` | 设置子组：网格视图、启动页、目录缓存和自动加载全部页面 |
| `DownloadDirectorySettingsState` | `core/download_directory_settings_state.dart` | 设置子组：普通下载目录、SAF URI/标签、互斥写入和旧授权释放入口 |

消费现状：`AppController` 已删除，`lib` 与 `test` 均不导入
`package:provider`。传输页已从
Riverpod 读取应用级 `TransferManager`，并通过 `ListenableBuilder` 保留既有
`notifyListeners()` 刷新语义；多选回调、选择模式和顶栏进度改由
`NavigationState` 驱动，顶栏收起开关由导航外观状态 revision 驱动。`RootShell`
也已从 Riverpod 取得同一管理器，
并用局部计数桥只在运行中 / 排队任务数变化时重建外壳；管理器的进度通知不会
直接放大成整壳重建。“已下载”标记也从 Riverpod 读取管理器，继续只监听低频
`marksRevision`；已下载任务的二级菜单和分享文件属性弹窗也已从 Riverpod 读取。
传输页上传 Tab 按当前账号过滤，下载 Tab 保持全局；切换账号前会把当前活动的
上传任务中断为可重试失败记录，再切换账号。
`DrivePage` 已改用 `ConsumerStatefulWidget`；目录加载、缓存、导航、返回能力、
动画和排序已迁入 Riverpod；单条目菜单中的复制链接、重命名、修改简介、密码、收藏、
删除、属性卡、自有文件下载和直链解析也已改用账号、数据库、客户端与目录
provider；批量复制、下载、收藏、移动、简介、密码和删除同样改用现有状态依赖，
新建目录、设置快照、栏位滚动与多选兼容也已完成迁移，页面只依赖 Riverpod。
生命周期监听、批量下载
和已下载菜单全部从 Riverpod 取得管理器。对应的四个
直接测试宿主不再注册旧 `ChangeNotifierProvider<TransferManager>`。
分享文件夹页的条目菜单也已从 Riverpod 读取已下载状态。
共享的单文件与批量分享下载入口均已改为从 Riverpod 读取管理器。
拖放上传入口也已迁入 Riverpod。生产代码已无旧 Provider 的
`TransferManager` 读取 / 整体订阅；`RootShell` 与首页共用
`TransferRunningCount`，只在运行中 / 排队任务数变化时重建。
启动装配和测试宿主也已移除 `ChangeNotifierProvider<TransferManager>`。
自动化代码迁移已完成：应用外壳改用既有 Riverpod 状态和
`AppRuntimeState`，本地快照桥只在相关字段变化时重建；启动装配不再注册旧
`ChangeNotifierProvider`，`provider` 直接依赖和 lockfile 条目均已删除。
Android、Windows 的功能级人工验收仍需单独记录。
登录页已改用 `accountLoginProvider` 和 `accountStateProvider`；登录页与恢复页
测试宿主均使用 `AppEnvironment` / `ProviderScope`。
共享 `TopBarOverlay` / `TopBarOverlayScaffold` 只从
`NavigationAppearanceSettingsState.revision` 和 `NavigationState` 读取顶栏收起
状态，旧 Provider 回退已删除。
`UpdateContent` 的更新状态与更新设置均从 Riverpod
读取；设置 store 的变更通过局部 revision 触发。其余新增 UI 仍应优先用
`select` 或 `ValueListenableBuilder` 收窄订阅范围，不要继续放大。
设置页的“复制分享链接后提示”行也已迁为独立 Riverpod Widget。进度通知和完成
通知开关迁入 `NotificationSettingsTile`，权限申请通过可注入回调处理；“目录缓存”
和“自动加载全部页面”迁入 `CachePageSettingsTile`，由
`CachePageSettingsState.revision` 局部刷新。关闭目录缓存时清空 `DriveCache`
的逻辑已收拢到该状态。“悬浮导航”“滑动切页”
和“转场动画”迁入 `NavigationAppearanceSettingsTile`；其 revision 直接驱动
外壳刷新。“主题模式”和“纯黑深色”
迁入 `ThemeSettingsTile`，“主题色”迁入 `ThemeColorSettingsTile`；主题色弹窗
通过 `showThemeColorPicker` 返回类型化选择。`ThemeSettingsState.revision`
直接驱动根主题更新。设置页主体只读取 Riverpod 状态：搜索元数据来自
`SettingsStore`，清缓存来自
`DriveCache`，清数据来自 `AccountState` 与 `AppDb`。“显示 Cookie”行已改为
纯 Riverpod 组件并直接监听 `AccountState`。“语言”已迁入
`LanguageSettingsTile`，弹窗返回语言值后通过
`LanguageClipboardSettingsState` 写入；其 revision 直接驱动根
`MaterialApp.locale` 会立即切换。“默认启动页”和“首页目录打开方式”已迁入
`page_behavior_settings_tile.dart`，分别通过 `CachePageSettingsState` 与
`ListHomeSettingsState` 局部刷新。“全局动画”迁入 `MotionSettingsTile`，
`ThemeSettingsState.setMotionMode` 同时更新 `SystemMotion.motionMode`。
“底栏显示项”迁入 `NavBarItemsSettingsTile`，多选弹窗返回
类型化草稿，确认后通过 `NavigationAppearanceSettingsState.setNavItems`
一次写入并只递增一次 revision。设置滑杆已抽成公共
`SettingsSliderTile`；“上传并发数”和“下载并发数”迁入
`TransferConcurrencySettingsTile`，通过 `TransferConnectionSettingsState.revision`
局部刷新，传输调度仍实时读取设置值。“最近使用条数”迁入
`RecentLimitSettingsTile`；`ListHomeSettingsState.setRecentLimit` 统一执行
落盘、当前账号 `AppDb.trimRecents` 和 revision 通知。“网络请求间隔”迁入
`RequestIntervalSettingsTile`；`TransferConnectionSettingsState.setRequestInterval`
同时持久化并同步 `LanzouClient.requestInterval`。接口域名、上传路径和自定义
User-Agent 也迁入 `AdvancedConnectionSettingsTile`；对应 setter 统一同步
`LanzouClient.apiBase`、`uploadPath` 和 `userAgent`。
“隐藏顶/底栏”也已迁入 `NavigationAppearanceSettingsTile`；关闭时的栏位展开动画
由 `NavigationAppearanceSettingsState` 调用注入的 `NavigationState` 执行，并沿用
`AppEnvironment.motionReduced` 的少动效判断。“下载目录”迁入
`DownloadDirectorySettingsTile`；默认路径
解析、目录分类和系统选择器保留在 UI，普通路径与 SAF 字段的互斥写入、旧授权释放
由 `DownloadDirectorySettingsState` 独占。“我的”页主体已改用 `context.read`，
仅对 `hideTopBar` 做窄 `context.select`；账号卡片单独订阅登录态、昵称、账号名和会员等级，
不再因无关应用状态变化重建整页。`RootShell` 使用外壳配置快照和
一个外壳配置快照 `context.select` 读取，运行中任务数则从 Riverpod 管理器做
过滤计数，不再因任意账户、传输进度或通知列表变化重建整棵页面分页器。应用根
`LanCloudApp` 也已改为
`ConsumerStatefulWidget`，直接监听 `ThemeSettingsState.revision` 和
`LanguageClipboardSettingsState.revision`；备份恢复后的设置重载通过显式
`refresh()` 通知根主题与语言更新。共享顶栏组件只订阅 `hideTopBar`，
`BatchActionBar` 只订阅 `floatingNavBar`，正文、浮层和滚动进度仍由各自
`ValueNotifier` 驱动。拖拽悬停提示直接订阅 `DriveState` 的网盘/收藏可见性；
当前目录仍从 `DriveLocation` 实时读取。恢复页通过 `backupServiceProvider`
获取服务，并只从
导航外观状态订阅 `hideTopBar`；备份恢复状态机继续使用页面本地状态。首页不再
整体监听应用状态 / `TransferManager`；顶栏、切页、数据库、账号客户端
和运行中任务数均来自 Riverpod，快速访问与最近使用继续由页面本地状态及
`AppDb.revision` 驱动。网盘页只订阅网格、浮动导航和顶/底栏隐藏的配置快照；
目录、`DriveLocation`、多选和批量操作保持原有状态机。

## 导航与弹层

- 根：`app.dart` 的 `LanCloudApp`（含 `MaterialApp`、主题、`locale`）
  → `AgreementGate`（首启条款门）→ `UpdatePromptHost` → `RootShell`
- `RootShell`：`PageView` 外壳；小屏按“悬浮底栏”开关在原生
  `NavigationBar` 与 M3E 横向悬浮工具栏之间切换，大屏（≥640dp）统一使用
  `NavigationRail`。主 tab 页为
  `ui/home_page.dart`、`ui/drive_page.dart`、`ui/transfers_page.dart`、`ui/profile_page.dart`
  （以 `app.dart` 里 `RootShell` 的实际实现为准）
- **没有路由库**（无 `go_router` / `auto_route`），不要引入。跨页面用 `Navigator.push`，
  页面内切换用外壳状态。
- 弹层约定：一律写成 `Future<结果类型?> showXxx(BuildContext context)`，
  把「弹什么、返回什么」收敛到一个具名函数。现有例子：
  `showAppSheet`、`showM3eMenu`、`showLoginSheet`、`showBackupUnlockDialog`。
  **禁止在 widget 里内联 `showDialog(...)` 现场拼装。**

## 子系统地图

| 目录／文件 | 职责 |
| --- | --- |
| `core/api/lanzou_client.dart` | 蓝奏云 HTTP 客户端（`dio`），协议细节见 `docs/PROTOCOL.md` |
| `core/api/models.dart` | 接口模型 |
| `core/api/acw_sc_v2.dart` | 反爬 cookie 挑战（ACW_SC_V2）求解 |
| `core/data/app_db.dart` | `sqflite` 本地库；桌面端通过 `sqflite_common_ffi` 走 FFI |
| `core/data/settings_store.dart` | 设置项，`shared_preferences` |
| `core/data/account_store.dart`、`core/data/secure_storage.dart` | 账号与凭据，`flutter_secure_storage` |
| `core/data/account_data.dart` | 账号模型 |
| `core/transfer/transfer_manager.dart` | 任务队列、暂停/继续、保存阶段、进度、重试；网络续传委托给 `resumable_downloader.dart` |
| `core/backup/` | 本地备份与恢复：`backup_service`（编排）、`backup_crypto`（加解密）、`backup_sections`、`webdav_client` / `webdav_store` |
| `core/update/` | 更新检查：`update_service`、`release_info`、`changelog` |
| `core/favorites/` | 收藏文件夹更新与分享失效检测：快照比较、公开分享探测、任务互斥和报告端口 |
| `core/platform_capabilities.dart` | 产品级静态能力矩阵；UI、启动与服务选择能力的统一来源 |
| `core/platform_support.dart` | 底层平台判定、Android ABI 与低层通道能力 |
| `core/cookie_header.dart` | Cookie 请求头解析与序列化，不依赖具体 WebView 插件 |
| `ui/lanzou_webview.dart` | `webview_all` UI 适配层：Cookie 顺序、导航回调、JS 通道和用户脚本 |
| `ui/pointer_support.dart` | 运行时鼠标信号；滚动条、菜单形态等输入偏好使用它，不按平台猜测 |
| `core/cookie_auth.dart` | 登录态与 cookie |
| `core/lanzou_link.dart` | 分享链接解析 |
| `ui/m3e.dart` | MD3E 组件统一出口（`export` + 薄封装）与外壳悬浮导航栏；页面只从这里取 MD3E 控件 |
| `ui/common.dart` | 跨页面共用的小组件与常量 |
| `SheetNestedScrollView` | `ui/common.dart` 中的固定高度底部弹窗懒加载滚动视图，到边界后把同一手势交接给弹窗路由 |
| `ui/duplicate_file_sheet.dart` | 当前目录同名文件底部弹窗、组内多选与“保留最新” |
| `app.dart` | 主题构建（`buildTheme` / `buildLanCloudTheme`）、`MaterialApp`、`RootShell` |

## 需求 → 先读哪些文件

| 需求 | 先读 |
| --- | --- |
| 下载 / 传输队列 | `core/transfer/transfer_manager.dart`、`core/transfer/resumable_downloader.dart`、`core/download_target.dart`、`core/download_dir.dart`、`core/saved_file.dart`、`ui/transfers_page.dart`、`ui/download_mark.dart` |
| 上传 / 文件选择 / 保存 | `core/file_picker_channel.dart`、`core/system_file_saver.dart`、`core/shared_downloads_storage.dart`、`ui/drop_actions.dart` |
| 网盘同名文件清理 / 显式或自动加载全部分页 | `ui/drive_page.dart`（统一 `CancelToken` 与页数进度）、`ui/duplicate_file_sheet.dart`、`core/duplicate_files.dart`、`core/file_name_collation.dart` |
| 登录 / 鉴权 / 反爬 / 内嵌网页 | `core/cookie_auth.dart`、`core/cookie_header.dart`、`core/api/acw_sc_v2.dart`、`ui/login_page.dart`、`ui/web_login_page.dart`、`ui/web_page.dart`、`ui/lanzou_webview.dart`、`ui/cookie_sheet.dart` |
| 分享链接 / 提取码 | `core/lanzou_link.dart`、`ui/share_page.dart`、`ui/share_file_sheet.dart`、`ui/share_folder_page.dart`、`ui/share_password_dialog.dart` |
| 收藏文件夹更新 / 失效 | `core/favorites/*`、`core/favorite_monitor_models.dart`、`core/data/app_db.dart`、`ui/favorites_page.dart`、`ui/favorite_monitor_settings_tile.dart`、`core/notifications.dart` |
| 备份 / 恢复 / WebDAV | `core/backup/*`、`ui/backup_page.dart`、`ui/backup_options_page.dart`、`ui/restore_page.dart`、`ui/restore_dialogs.dart` |
| 自动更新 / APK 安装 | `core/update/*`、`core/apk_installer.dart`、`ui/update_page.dart`、`ui/update_prompt.dart` |
| 本地数据 / 设置项 | `core/data/*`（先看 `app_db.dart` 表结构，再看 `settings_store.dart`） |
| 平台差异（Android / Windows / Linux） | `core/platform_capabilities.dart`、`core/platform_support.dart`、`ui/pointer_support.dart`、`core/saf_storage.dart`、`core/system_open.dart`、`core/system_share.dart`、`core/window_frame.dart`、`core/drag_drop.dart`、`docs/PLATFORM_COMPATIBILITY.md` |
| 平台能力矩阵 / Dart 适配路线 / 当前例外 | `docs/PLATFORM_COMPATIBILITY.md`、`docs/DART_PLATFORM_ADAPTER_ROADMAP.md`、`core/platform_capabilities.dart`、`core/platform_support.dart` |
| 主题 / 动效 / 无障碍 | `app.dart`（主题）、`ui/m3e.dart`、`core/dynamic_color_support.dart`、`core/system_motion.dart`、`ui/reduce_motion.dart` |
| 日志 / 崩溃 / 诊断 | `core/app_log.dart`、`core/webview_diagnostics.dart` |
| 文案 / 国际化 | `lib/l10n/app_zh.arb`（模板）、`app_en.arb`、`l10n.yaml` |
| Flutter / Material 组件栈 / Android 构建升级 | `docs/FLUTTER_3_50_UPGRADE.md`、`pubspec.yaml`、`l10n.yaml`、`android/app/build.gradle.kts` |
| 版本号 | `docs/VERSIONING.md`、`tool/bump_version.dart`、`lib/core/app_info.dart` |

## 平台

- 有平台目录：`android/`、`ios/`、`windows/`、`linux/`。当前产品范围只验收
  Android 与 Windows；`ios/` 目录继续保留，`linux/` 已有 Ubuntu 真机初步
  可用反馈但仍未正式验收，不作为 Riverpod 迁移门禁。
- Linux 的本地依赖、构建和 WSLg 运行步骤见
  [LINUX_BUILD.md](./LINUX_BUILD.md)。
- Android 系统选择器、运行时权限、深链和 Share Inbox 的人工验收清单见
  [DEVICE_ACCEPTANCE.md](./DEVICE_ACCEPTANCE.md)。
- 产品能力先问 `PlatformCapabilities`；输入形态用 `PointerSupport` 与可用宽度；
  Android ABI 和具体原生通道实现继续留在
  `PlatformSupport` 或对应适配器内部。当前仍有 10 个 Dart 文件、16 处分支
  getter，其中 `isMobile` 已为 0；这些是已确认的低层实现和 adapter factory
  例外，不再作为常规迁移待办。
- 下一轮对话先读 [DART_PLATFORM_ADAPTER_ROADMAP.md](./DART_PLATFORM_ADAPTER_ROADMAP.md)；
  它保留当前接力状态、精确例外清单和后续维护规则。
- **没有** `web/`、`macos/`，不要创建，也不要写只在 web 生效的分支
- OHOS 适配见 `docs/OHOS_ADAPTATION.md`；仓库当前未跟踪 `ohos/` 目录，相关改动先问

## 不变量（改动前确认，别顺手破掉）

1. 版本号只能由 `tool/bump_version.dart` 同时改 `pubspec.yaml` 与 `lib/core/app_info.dart`（有测试校验）
2. `material_ui` / `m3e_core` / `cupertino_ui` 三件套必须作为一组升级；不得重新引入
   框架内 Material / Cupertino，当前兼容说明见 `docs/FLUTTER_3_50_UPGRADE.md`
3. 文案模板是 `app_zh.arb`，中英两份必须同时改，改完跑 `gen-l10n`
4. `android/gradle.properties` 的 `force-version-code-ignoring-abi` 是 versionCode 位段方案的一部分，不要动
5. `lib/core/third_party_licenses.dart` 的登记结构涉及许可证合规，新增素材要按同格式追加
