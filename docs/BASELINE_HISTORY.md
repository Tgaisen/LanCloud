# 回归基线历史

> 本文件保留 2026-10-30 起的主要逐次迁移、增量和全量验证记录。
> 当前仓库基线、规模与已知风险见 [BASELINE.md](BASELINE.md)。
>
> 历史数字只代表对应提交时点，不应直接作为当前仓库状态。

## 2026-12-13 Linux Polkit 敏感操作认证

- 将 `CookieAuth` 扩展为 `SensitiveActionAuthenticator` 端口，Android、iOS、
  macOS、Windows 继续调用 `local_auth`；Linux 使用独立原生通道调用
  `polkit-gobject-1` 的 `CheckAuthorization`。
- 新增 `show-cookie`、`export-credentials`、`restore-credentials` 三个
  `auth_self` Polkit action，仅允许活动会话认证。DEB/RPM 将策略安装到
  `/usr/share/polkit-1/actions`，CI 用 `pkaction` 校验。
- 恢复确认弹窗新增“同时恢复账号凭据”开关；关闭后只恢复设置、收藏等普通数据，
  不再触发系统认证。
- 验证结果：`format` 428 files / 0 changed；增量分析 10 个 Dart 文件 0 issue；
  Windows 全量 **1143 tests all passed**（约 3 min 40 s）；Ubuntu 26.04.1 /
  Flutter 3.50.3 / Polkit 127 上 Release 构建成功，`lancloud` 动态链接
  `libpolkit-gobject-1.so.0`，DEB 包含策略文件，隔离 D-Bus + Wayland smoke
  保持运行至 timeout（124）。
- 用户已在 Ubuntu 真机确认查看 Cookie 和敏感备份的系统密码窗口可正常弹出，
  成功、取消和密码错误路径均通过。凭据恢复、无 agent、Fedora RPM 安装与
  Fedora/KDE 认证代理仍待补测。

## 2026-12-12 WebView 统一迁移与 Linux 平台壳

- 将 `flutter_inappwebview 6.2.0-beta.3` 统一替换为 `webview_all 1.5.5`；
  Android、Windows、Linux 共用同一套登录页和个人中心 WebView 适配层。
- 新增 [`lanzou_webview.dart`](../lib/ui/lanzou_webview.dart) 适配入口：
  统一处理 Cookie 写入校验、
  导航回调、User-Agent、JS Channel 和个人中心用户脚本。
- 新增 `lib/core/cookie_header.dart`，把 Cookie 请求头解析/序列化从页面逻辑
  中抽离；移除仅服务于旧插件的 Android SDK 预热与 Hybrid Composition 分支。
- 创建 `linux/` Flutter 平台壳，Linux 使用 WebKitGTK 4.1；仍不纳入 Android、
  Windows 的产品验收或发布范围。
- 验证结果：全量 coverage **1113 tests all passed**（约 4 min 54 s），生产代码
  行覆盖 80.2%；Windows integration **4 passed / 5 skipped**，新增本地 HTTP
  Cookie 注入 smoke；Android debug 三 ABI、Windows debug 和 Linux x64 release
  均构建成功，Linux 已在 WSLg 启动。

## 2026-11-22 覆盖率审计与备份 integration

- 新增 `tools\agent.cmd coverage`，默认跑全量测试并生成
  `coverage/lcov.info`；同步增加对应免批准规则与自检。
- 覆盖率审计排除生成的本地化文件后，生产代码行覆盖为 79.7%：
  `core` 79.8%、`ui` 80.8%。审计结果只作改进参考，不加入 CI 硬门禁。
- 新增 Windows integration 备份 round-trip：真实 sqlite 收藏数据导出后删除，
  再通过 `BackupService.restoreFromString` 恢复并校验内容。
- 当前 Windows integration 为 2 个文件 / 3 项测试。覆盖率全量
  **1068 tests all passed**（约 4 min 11 s），integration
  **3 tests all passed**（约 1 min 15 s）。
- Android 17 / API 37（`emulator-5554`）逐文件验证：`app_smoke_test.dart`
  2/2 通过，`backup_roundtrip_test.dart` 1/1 通过。目录级运行出现过一次
  模拟器 ADB 掉线和 Gradle daemon 退出，属于近期环境稳定性风险。
- 新增 `android_native_smoke_test.dart`：在 API 37 模拟器上通过真实 WebView
  插件加载本地 `data:` URL，并完成本地通知插件与 channel 初始化，2/2 通过。
  Windows integration 为 3 项通过、2 项 Android-only 跳过。
- Android 原生 smoke 继续扩展到 4 项：新增安装/电池优化权限状态读取，以及
  前台服务按 reason 启停验证；API 37 下 4/4 通过。Windows integration 相应为
  3 项通过、4 项 Android-only 跳过。
- Android 原生 smoke 扩展到 5 项：新增公共 Downloads 的 MediaStore 写入与
  content URI 删除验证，API 37 下 5/5 通过。Windows integration 为 3 项通过、
  5 项 Android-only 跳过。
- SAF 目录选择器、运行时通知授权、Android 17 本地网络权限和深链/Share Inbox
  保留为人工设备验收，清单记录在 `docs/DEVICE_ACCEPTANCE.md`，不伪装成稳定
  自动化用例。

## 2026-11-22 测试分层第二批

- 将 `profile_page_test.dart` 拆为 6 个文件、`transfer_pause_resume_test.dart`
  拆为 6 个文件、`backup_page_test.dart` 拆为 5 个文件；原 63 项测试名称与
  行为保持不变，共享 fake / harness 迁入 `test/support/`。
- Golden 从 1 项扩展到 4 项：新增 `SectionHeader` 深色基准，以及
  `EmptyHint` 明暗基准；`golden-update` 现在拒绝在非 Windows 平台执行。
- Windows integration 从 1 项扩展到 2 项，新增“首次启动条款门 → RootShell
  → 登录页”旅程；CI 在 PR 和 `main` push 中都运行 golden 与 integration。
- 全量 `format` 为 403 files / 0 changed，全量分析 0 issue，
  **1068 tests all passed**（约 2 min 27 s）；Windows integration
  2 tests all passed（缓存构建约 48 s）。

## 2026-11-22 测试结构整理

- 将应用测试树与传输装配 helper 从 `_test.dart` 迁到 `test/support/`，
  更新 29 个测试文件的导入；增量选择器现在在共享 helper 改动时同时选中
  所有依赖测试，避免只运行 helper 文件本身。
- 将 2575 行的 `transfers_selection_test.dart` 拆为 6 个功能文件，将
  2131 行的 `property_sheet_quick_actions_test.dart` 拆为 6 个功能文件；
  用例没有删除或合并。
- 分享密码恢复测试的真实 sqlite 轮询上限由 5 秒调整为 30 秒，避免全量并行
  负载把等待超时误报为业务失败。
- 全量 `format` 为 383 files / 0 changed，全量分析 0 issue，
  **1064 tests all passed**（约 2 min 48 s）；无参增量为
  41 个测试文件 / 339 tests passed（约 1 min 8 s）。

## 2026-11-21 Dart 平台适配

- 平台适配交接文档合并：将原交接文档中的分支与提交、1064 tests 基线、
  能力快照、最终保留例外和后续维护规则合并到
  `DART_PLATFORM_ADAPTER_ROADMAP.md`，并删除独立交接文件。架构与兼容文档的
  入口同步改指路线图；本轮只改文档，不改变代码或测试基线。
- Batch 11 文档收口提交为 `8e3f7e7 docs(platform): 收口平台适配最终状态`。
  同步架构、基线、兼容矩阵、路线图和交接文档；最终剩余
  `PlatformSupport` 分支 getter 为 11 个文件 / 19 处（`isDesktop` 4、
  `isWindows` 10、`isAndroid` 5、`isMobile` 0），直接 `Platform.is*` 为 0。
  全量 `format` 为 369 files / 0 changed，全量分析 0 issue，
  **1064 tests all passed**（约 2 min 31 s）。
- `a59a1e3 refactor(platform): 收敛系统动作适配器` 完成 Batch 10：
  外部网页拆成 Custom Tabs 与默认浏览器 gateway，文件打开拆成 Android
  FileProvider、iOS `open_filex`、Windows Explorer 和 Unix desktop adapter；
  保留可注入入口与原有系统参数。4 个文件，增量分析 2 个 Dart 文件无问题，
  2 个测试文件 / 5 tests passed；平台引用降为 11 个文件 / 19 处。
- `31d9eec fix(settings): 隐藏 Windows 进度通知入口`：设置页进度通知改用
  `supportsPersistentProgressNotifications`，Windows 只保留完成/失败和收藏更新
  通知，Android 行为不变。2 个文件，增量分析 1 个 Dart 文件无问题，
  7 个测试文件 / 57 tests passed；用例总数保持 1064。
- `153642a fix(notifications): 区分常驻进度与终态提醒` 完成 Batch 9：
  能力矩阵新增 `supportsPersistentProgressNotifications`；Windows 可初始化本地
  通知并显示终态提醒，但不再上报传输、收藏检测或 WebDAV 常驻进度。
  4 个文件，增量分析 2 个 Dart 文件无问题，27 个测试文件 / 268 tests passed；
  平台引用降为 11 个文件 / 20 处，用例总数保持 1064。
- `094fee3 fix(platform): 按能力显示动态色与分享提示` 完成 Batch 8B：
  动态色文案、图标和提示跟随 `DynamicColorSource`；Cookie 导出直接消费
  `SystemShareGateway`，只在桌面剪贴板降级结果命中时提示。5 个文件，
  增量分析 3 个 Dart 文件无问题，9 个测试文件 / 67 tests passed；
  平台引用降为 11 个文件 / 23 处，用例总数保持 1064。
- `5466324 fix(platform): 按能力选择目录与拖拽语义` 完成 Batch 8A：
  下载目录改用 `supportsSafDirectory`，拖拽目标改用 `supportsDesktopDrop`；
  Android SAF、Windows 拖放实现保持不变。5 个文件，增量分析 2 个 Dart 文件
  无问题，2 个测试文件 / 17 tests passed，新增 3 项测试，用例总数由 1061
  增至 1064；平台引用降为 13 个文件 / 26 处。
- Batch 1–7 的纯 Dart 范围完成，提交范围 `02c55c0..bd19cdf`：
  新增 `PlatformCapabilities` 与不可变能力矩阵；设置页、网盘上传、扫码、
  分享收件箱、普通文件选择、系统另存为、默认下载目录、传输 SAF 路由、
  edge-to-edge、前台任务、系统分享、系统设置、更新产物和本地通知均已收口到
  能力判断或窄接口。
- `349a958` 先同步了当时的能力完成状态；随后 `349a958..ff3ea87` 的 8 个
  小批继续完成缓存清理、设备信息、WebView 登录 UA、动态色来源、鼠标滚动条、
  自适应菜单、按宽度布局的栏标题以及文件分享入口三态语义。
- 本阶段没有新增依赖、修改版本号或改 Android/Windows/iOS 原生工程。
  iOS 的普通文件选择/保存、默认下载目录和共享 UI 路径已接线，但构建与真机验收
  仍未完成；Darwin 通知、分享扩展、深链和原生分享仍缺原生实现。
- 截至功能提交 `ff3ea87`，仍有 15 个 Dart 文件使用 28 处
  `PlatformSupport` 分支 getter：`isDesktop` 9、`isWindows` 13、
  `isAndroid` 6、`isMobile` 0；`lib/` 中直接 `Platform.is*` 分支已清零。
  这些主要是低层实现、平台专属 UI 形态或系统动作边界，后续只迁移有明确
  产品语义的入口。
- 最终全量验证为分析 0 issue、**1061 tests all passed**（约 2 min 17 s），
  `format` 为 369 files / 0 changed。最后一次文件分享入口批次的增量为
  2 个 Dart 文件分析无问题、6 个测试文件 / 86 tests passed（约 51 s）。
  当时规模与风险快照见 [BASELINE.md](BASELINE.md)。

## 实测结果

| 命令 | 口径 | 结果 | 耗时 |
| --- | --- | --- | --- |
| `tools\agent.cmd analyze`（无改动→全量） | 全量 | No issues found | 冷缓存约 58 s / 热缓存约 16 s |
| `tools\agent.cmd analyze`（1–2 个文件） | 增量 | No issues found | **0.2–1.7 s**（进程启动约 7 s） |
| `tools\agent.cmd test`（strict 清理前） | 全量 | 616 tests, all passed | 约 92 s |
| `tools\agent.cmd test`（strict 清理后） | 全量 | **626 tests, all passed** | 约 96 s |
| `tools\agent.cmd test`（改过 35 个文件时） | 增量 | 236 tests, all passed | 数十秒 |
| `tools\agent.cmd test`（单文件） | 增量 | passed | 数秒 |
| `tools\agent.cmd analyze`（UpdateService 阶段 1） | 增量 | No issues found | 约 21 s |
| `tools\agent.cmd test`（UpdateService 阶段 1） | 增量 | **334 tests, all passed** | 约 68 s |
| `tools\agent.cmd test`（AppDb provider） | 增量 | **1 test, all passed** | 约 12 s |
| `tools\agent.cmd test`（LanzouClient 注册表） | 增量 | **311 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（AppLog provider） | 增量 | **339 tests, all passed** | 约 59 s |
| `tools\agent.cmd test`（NotificationService provider） | 增量 | **115 tests, all passed** | 约 25 s |
| `tools\agent.cmd test`（SharedDownloadsGateway） | 增量 | **311 tests, all passed** | 约 57 s |
| `tools\agent.cmd test`（Settings/Account store providers） | 增量 | **72 tests, all passed** | 约 12 s |
| `tools\agent.cmd test`（DownloadPathService） | 增量 | **312 tests, all passed** | 约 59 s |
| `tools\agent.cmd test`（NavigationState 阶段 3） | 增量 | **315 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（DriveState 阶段 3） | 增量 | **318 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（AccountState 阶段 3） | 增量 | **321 tests, all passed** | 约 63 s |
| `tools\agent.cmd test`（SettingsState 所有权） | 增量 | **322 tests, all passed** | 约 60 s |
| `tools\agent.cmd test`（UpdateSettingsState 子组） | 增量 | **325 tests, all passed** | 约 59 s |
| `tools\agent.cmd test`（NotificationSettingsState 子组） | 增量 | **328 tests, all passed** | 约 60 s |
| `tools\agent.cmd test`（NavigationAppearanceSettingsState） | 增量 | **331 tests, all passed** | 约 59 s |
| `tools\agent.cmd test`（ThemeSettingsState 子组） | 增量 | **334 tests, all passed** | 约 60 s |
| `tools\agent.cmd test`（TransferConnectionSettingsState） | 增量 | **337 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（ListHomeSettingsState） | 增量 | **340 tests, all passed** | 约 60 s |
| `tools\agent.cmd test`（LanguageClipboardSettingsState） | 增量 | **343 tests, all passed** | 约 63 s |
| `tools\agent.cmd test`（CachePageSettingsState） | 增量 | **346 tests, all passed** | 约 68 s |
| `tools\agent.cmd test`（DownloadDirectorySettingsState） | 增量 | **349 tests, all passed** | 约 62 s |
| `tools\agent.cmd analyze`（阶段 3 设置拆分后） | 全量 | No issues found | 约 19 s |
| `tools\agent.cmd test`（阶段 3 设置拆分后） | 全量 | **679 tests, all passed** | 约 95 s |
| `tools\agent.cmd test`（UpdateContent Riverpod 消费） | 增量 | **15 tests, all passed** | 约 16 s |
| `tools\agent.cmd test`（ClipboardLinkPromptTile） | 增量 | **49 tests, all passed** | 约 14 s |
| `tools\agent.cmd test`（NotificationSettingsTile + 文案） | 增量 | **308 tests, all passed** | 约 67 s |
| `tools\agent.cmd test`（CachePageSettingsTile） | 增量 | **351 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（NavigationAppearanceSettingsTile） | 增量 | **352 tests, all passed** | 约 65 s |
| `tools\agent.cmd test`（ThemeSettingsTile） | 增量 | **354 tests, all passed** | 约 72 s |
| `tools\agent.cmd test`（ThemeColorSettingsTile） | 增量 | **48 tests, all passed** | 约 16 s |
| `tools\agent.cmd test`（LanguageSettingsTile） | 增量 | **356 tests, all passed** | 约 69 s |
| `tools\agent.cmd test`（页面行为设置叶子） | 增量 | **51 tests, all passed** | 约 14 s |
| `tools\agent.cmd test`（MotionSettingsTile） | 增量 | **364 tests, all passed** | 约 66 s |
| `tools\agent.cmd test`（NavBarItemsSettingsTile） | 增量 | **53 tests, all passed** | 约 15 s |
| `tools\agent.cmd test`（传输并发滑杆） | 增量 | **51 tests, all passed** | 约 14 s |
| `tools\agent.cmd test`（RecentLimitSettingsTile） | 增量 | **357 tests, all passed** | 约 65 s |
| `tools\agent.cmd test`（RequestIntervalSettingsTile） | 增量 | **357 tests, all passed** | 约 65 s |
| `tools\agent.cmd test`（高级连接覆盖项） | 增量 | **360 tests, all passed** | 约 66 s |
| `tools\agent.cmd test`（隐藏顶/底栏） | 增量 | **357 tests, all passed** | 约 60 s |
| `tools\agent.cmd test`（DownloadDirectorySettingsTile） | 增量 | **357 tests, all passed** | 约 68 s |
| `tools\agent.cmd test`（设置页外层监听） | 增量 | **46 tests, all passed** | 约 13 s |
| `tools\agent.cmd test`（ProfilePage 消费端） | 增量 | **29 tests, all passed** | 约 11 s |
| `tools\agent.cmd test`（RootShell 消费端） | 增量 | **32 tests, all passed** | 约 12 s |
| `tools\agent.cmd test`（LanCloudApp 根主题/语言） | 增量 | **377 tests, all passed** | 约 68 s |
| `tools\agent.cmd test`（common 共享顶栏/操作栏） | 增量 | **291 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（DropHoverBanner） | 增量 | **12 tests, all passed** | 约 5 s |
| `tools\agent.cmd test`（RestorePage 顶栏订阅） | 增量 | **1 test, all passed** | 约 4 s |
| `tools\agent.cmd test`（HomePage 消费端） | 增量 | **6 tests, all passed** | 约 4 s |
| `tools\agent.cmd test`（DrivePage 消费端） | 增量 | **45 tests, all passed** | 约 19 s |
| `tools\agent.cmd test`（TransferAppAdapter） | 增量 | **357 tests, all passed** | 约 64 s |
| `tools\agent.cmd test`（TransferStore） | 增量 | **358 tests, all passed** | 约 65 s |
| `tools\agent.cmd test`（TransferAccountPort） | 增量 | **359 tests, all passed** | 约 62 s |
| `tools\agent.cmd test`（TransferDownloadPort） | 增量 | **360 tests, all passed** | 约 62 s |
| `tools\agent.cmd test`（TransferDependencies） | 增量 | **361 tests, all passed** | 约 64 s |
| `tools\agent.cmd test`（transferManagerProvider） | 增量 | **120 tests, all passed** | 约 26 s |
| `tools\agent.cmd test`（传输页消费端） | 增量 | **23 tests, all passed** | 约 26 s |
| `tools\agent.cmd test`（RootShell 传输订阅） | 增量 | **33 tests, all passed** | 约 21 s |
| `tools\agent.cmd test`（已下载标记消费端） | 增量 | **37 tests, all passed** | 约 26 s |
| `tools\agent.cmd test`（已下载菜单与分享属性弹窗） | 增量 | **13 tests, all passed** | 约 15 s |
| `tools\agent.cmd test`（DrivePage 生命周期监听） | 增量 | **45 tests, all passed** | 约 27 s |
| `tools\agent.cmd test`（DrivePage 传输交互与属性卡） | 增量 | **45 tests, all passed** | 约 27 s |
| `tools\agent.cmd test`（分享文件夹菜单） | 增量 | **19 tests, all passed** | 约 18 s |
| `tools\agent.cmd test`（共享单文件下载入口） | 增量 | **292 tests, all passed** | 约 61 s |
| `tools\agent.cmd test`（共享批量下载入口） | 增量 | **292 tests, all passed** | 约 55 s |
| `tools\agent.cmd test`（拖放上传入口） | 增量 | **12 tests, all passed** | 约 15 s |
| `tools\agent.cmd test`（首页运行任务计数） | 增量 | **40 tests, all passed** | 约 25 s |
| `tools\agent.cmd test`（移除传输旧 Provider 注册） | 全量 | **715 tests, all passed** | 约 108 s |
| `tools\agent.cmd test`（清理最后测试宿主） | 增量 | **17 tests, all passed** | 约 17 s |
| `tools\agent.cmd test`（阶段 5 最终收尾 HEAD） | 全量 | **715 tests, all passed** | 约 111 s |
| `tools\agent.cmd test`（阶段 6 准备首个切片） | 增量 | **366 tests, all passed** | 约 66 s |
| `tools\agent.cmd test`（登录页消费端） | 增量 | **16 tests, all passed** | 约 17 s |
| `tools\agent.cmd test`（共享顶栏消费端） | 增量 | **293 tests, all passed** | 约 75 s |
| `tools\agent.cmd test`（关于 / 协议叶子页测试） | 增量 | **7 tests, all passed** | 约 19 s |
| `tools\agent.cmd analyze`（阶段 4 消费端完成后） | 全量 | No issues found | 约 27 s |
| `tools\agent.cmd test`（阶段 4 消费端完成后） | 全量 | **707 tests, all passed** | 约 113 s |
| `tools\agent.cmd analyze`（阶段 5 消费端完成后） | 全量 | No issues found | 约 31 s |
| `tools\agent.cmd test`（阶段 5 消费端完成后） | 全量 | **715 tests, all passed** | 约 106 s |
| `tools\agent.cmd analyze`（分享文件夹页消费端） | 增量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（分享文件夹页消费端） | 增量 | **299 tests, all passed** | 约 58 s |
| `tools\agent.cmd test`（显示 Cookie 设置行） | 增量 | **1 test, all passed** | 约 15 s |
| `tools\agent.cmd test`（分享文件属性弹窗） | 增量 | **8 tests, all passed** | 约 14 s |
| `tools\agent.cmd test`（WebView 登录消费端） | 全量 | **719 tests, all passed** | 约 110 s |
| `tools\agent.cmd analyze`（阶段 6 准备后续切片） | 全量 | No issues found | 约 18 s |
| `tools\agent.cmd test`（共享收藏 / 分享下载 helper） | 增量 | **302 tests, all passed** | 约 57 s |
| `tools\agent.cmd test`（打开分享链接弹窗） | 增量 | **20 tests, all passed** | 约 17 s |
| `tools\agent.cmd test`（backupServiceProvider） | 增量 | **1 test, all passed** | 约 13 s |
| `tools\agent.cmd test`（备份内容 provider 注入） | 增量 | **54 tests, all passed** | 约 27 s |
| `tools\agent.cmd test`（恢复页 provider 注入） | 增量 | **13 tests, all passed** | 约 18 s |
| `tools\agent.cmd analyze`（备份恢复消费端完成后） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（备份恢复消费端完成后） | 全量 | **720 tests, all passed** | 约 113 s |
| `tools\agent.cmd test`（传输页导航依赖） | 增量 | **23 tests, all passed** | 约 12 s |
| `tools\agent.cmd test`（设置页搜索与事件依赖） | 增量 | **46 tests, all passed** | 约 25 s |
| `tools\agent.cmd test`（AccountSession 服务） | 增量 | **361 tests, all passed** | 约 53 s |
| `tools\agent.cmd test`（ProfilePage 账号会话消费端） | 增量 | **359 tests, all passed** | 约 52 s |
| `tools\agent.cmd test`（拖放动作依赖） | 增量 | **12 tests, all passed** | 约 15 s |
| `tools\agent.cmd test`（显示 Cookie 纯 Riverpod） | 增量 | **1 test, all passed** | 约 13 s |
| `tools\agent.cmd test`（共享顶栏 / 多选条回退移除） | 增量 | **302 tests, all passed** | 约 49 s |
| `tools\agent.cmd test`（收藏页消费端） | 增量 | **11 tests, all passed** | 约 18 s |
| `tools\agent.cmd test`（首页消费端与切页回调） | 增量 | **366 tests, all passed** | 约 52 s |
| `tools\agent.cmd test`（网盘目录加载与导航切片） | 增量 | **45 tests, all passed** | 约 25 s |
| `tools\agent.cmd analyze`（网盘单条目菜单切片） | 增量 | No issues found | 约 29 s |
| `tools\agent.cmd test`（网盘单条目菜单切片） | 增量 | **46 tests, all passed** | 约 36 s |
| `tools\agent.cmd analyze`（网盘属性卡与直链切片） | 增量 | No issues found | 约 22 s |
| `tools\agent.cmd test`（网盘属性卡与直链切片） | 增量 | **46 tests, all passed** | 约 28 s |
| `tools\agent.cmd analyze`（网盘批量操作切片） | 增量 | No issues found | 约 18 s |
| `tools\agent.cmd test`（网盘批量操作切片） | 增量 | **47 tests, all passed** | 约 27 s |
| `tools\agent.cmd analyze`（网盘页面外壳切片） | 增量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（网盘页面外壳切片） | 增量 | **47 tests, all passed** | 约 27 s |
| `tools\agent.cmd analyze`（AppRuntimeState） | 增量 | No issues found | 约 15 s |
| `tools\agent.cmd test`（AppRuntimeState） | 增量 | **363 tests, all passed** | 约 66 s |
| `tools\agent.cmd analyze`（RootShell 与移除 Provider） | 增量 | No issues found | 约 30 s |
| `tools\agent.cmd test`（RootShell 与移除 Provider） | 增量 | **382 tests, all passed** | 约 74 s |
| `tools\agent.cmd analyze`（BackupDependencies） | 增量 | No issues found | 约 19 s |
| `tools\agent.cmd test`（BackupDependencies） | 增量 | **373 tests, all passed** | 约 72 s |
| `tools\agent.cmd analyze`（BackupStoreDependencies） | 增量 | No issues found | 约 20 s |
| `tools\agent.cmd test`（BackupStoreDependencies） | 增量 | **3 tests, all passed** | 约 14 s |
| `tools\agent.cmd analyze`（备份测试夹具批次 1） | 全量 | No issues found | 约 29 s |
| `tools\agent.cmd test`（备份测试夹具批次 1） | 增量 | **31 tests, all passed** | 约 24 s |
| `tools\agent.cmd analyze`（备份测试夹具批次 2） | 全量 | No issues found | 约 19 s |
| `tools\agent.cmd test`（备份测试夹具批次 2） | 增量 | **72 tests, all passed** | 约 29 s |
| `tools\agent.cmd analyze`（移除 AppController 备份接口） | 增量 | No issues found | 约 19 s |
| `tools\agent.cmd test`（移除 AppController 备份接口） | 增量 | **373 tests, all passed** | 约 68 s |
| `tools\agent.cmd analyze`（DefaultTransferDownloadPort） | 增量 | No issues found | 约 15 s |
| `tools\agent.cmd test`（DefaultTransferDownloadPort） | 增量 | **365 tests, all passed** | 约 59 s |
| `tools\agent.cmd analyze`（入口直接组装传输依赖） | 增量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（入口直接组装传输依赖） | 增量 | **7 tests, all passed** | 约 14 s |
| `tools\agent.cmd analyze`（AppCompositionRoot） | 增量 | No issues found | 约 12 s |
| `tools\agent.cmd test`（AppCompositionRoot） | 增量 | **8 tests, all passed** | 约 13 s |
| `tools\agent.cmd analyze`（传输测试夹具批次 1） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（传输测试夹具批次 1） | 增量 | **23 tests, all passed** | 约 14 s |
| `tools\agent.cmd analyze`（传输测试夹具批次 2） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（传输测试夹具批次 2） | 增量 | **2 tests, all passed** | 约 15 s |
| `tools\agent.cmd analyze`（传输测试夹具批次 3） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（传输测试夹具批次 3） | 增量 | **11 tests, all passed** | 约 16 s |
| `tools\agent.cmd analyze`（网盘测试夹具批次 4） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（网盘测试夹具批次 4） | 增量 | **10 tests, all passed** | 约 17 s |
| `tools\agent.cmd analyze`（分享文件夹夹具批次 5） | 全量 | No issues found | 约 19 s |
| `tools\agent.cmd test`（分享文件夹夹具批次 5） | 增量 | **16 tests, all passed** | 约 24 s |
| `tools\agent.cmd analyze`（分享密码恢复夹具批次 6） | 全量 | No issues found | 约 20 s |
| `tools\agent.cmd test`（分享密码恢复夹具批次 6） | 增量 | **5 tests, all passed** | 约 20 s |
| `tools\agent.cmd analyze`（外壳夹具批次 7） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（外壳夹具批次 7） | 增量 | **9 tests, all passed** | 约 20 s |
| `tools\agent.cmd analyze`（属性弹窗夹具批次 8） | 全量 | No issues found | 约 20 s |
| `tools\agent.cmd test`（属性弹窗夹具批次 8） | 增量 | **26 tests, all passed** | 约 29 s |
| `tools\agent.cmd analyze`（分享文件弹窗夹具批次 9） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（分享文件弹窗夹具批次 9） | 增量 | **8 tests, all passed** | 约 17 s |
| `tools\agent.cmd analyze`（传输选择夹具批次 10） | 全量 | No issues found | 约 21 s |
| `tools\agent.cmd test`（传输选择夹具批次 10） | 增量 | **18 tests, all passed** | 约 26 s |
| `tools\agent.cmd analyze`（移除传输依赖兼容层） | 增量 | No issues found | 约 9 s |
| `tools\agent.cmd test`（移除传输依赖兼容层） | 增量 | **366 tests, all passed** | 约 68 s |
| `tools\agent.cmd analyze`（下载兼容测试迁移） | 全量 | No issues found | 约 32 s |
| `tools\agent.cmd test`（下载兼容测试迁移） | 增量 | **7 tests, all passed** | 约 15 s |
| `tools\agent.cmd analyze`（移除控制器下载兼容层） | 增量 | No issues found | 约 12 s |
| `tools\agent.cmd test`（移除控制器下载兼容层） | 增量 | **359 tests, all passed** | 约 57 s |
| `tools\agent.cmd analyze`（移除更新设置兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除更新设置兼容 API） | 增量 | **358 tests, all passed** | 约 53 s |
| `tools\agent.cmd analyze`（移除通知设置兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除通知设置兼容 API） | 增量 | **355 tests, all passed** | 约 52 s |
| `tools\agent.cmd analyze`（移除导航外观兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除导航外观兼容 API） | 增量 | **351 tests, all passed** | 约 52 s |
| `tools\agent.cmd analyze`（移除列表/首页兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除列表/首页兼容 API） | 增量 | **346 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（移除传输连接兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除传输连接兼容 API） | 增量 | **342 tests, all passed** | 约 52 s |
| `tools\agent.cmd analyze`（移除主题设置兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除主题设置兼容 API） | 增量 | **338 tests, all passed** | 约 54 s |
| `tools\agent.cmd analyze`（移除语言/剪贴板兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除语言/剪贴板兼容 API） | 增量 | **335 tests, all passed** | 约 50 s |
| `tools\agent.cmd analyze`（移除缓存页设置兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除缓存页设置兼容 API） | 增量 | **333 tests, all passed** | 约 50 s |
| `tools\agent.cmd analyze`（移除下载目录兼容 API） | 增量 | No issues found | 约 8 s |
| `tools\agent.cmd test`（移除下载目录兼容 API） | 增量 | **330 tests, all passed** | 约 50 s |
| `tools\agent.cmd analyze`（移除账号转发兼容 API） | 增量 | No issues found | 约 8 s |
| `tools\agent.cmd test`（移除账号转发兼容 API） | 增量 | **327 tests, all passed** | 约 54 s |
| `tools\agent.cmd analyze`（导航多选测试迁移） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（导航多选测试迁移） | 增量 | **28 tests, all passed** | 约 24 s |
| `tools\agent.cmd analyze`（移除导航多选兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除导航多选兼容 API） | 增量 | **327 tests, all passed** | 约 49 s |
| `tools\agent.cmd analyze`（移除导航返回处理器兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除导航返回处理器兼容 API） | 增量 | **327 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（移除导航 Tab 兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除导航 Tab 兼容 API） | 增量 | **327 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（栏位进度测试迁移） | 全量 | No issues found | 约 23 s |
| `tools\agent.cmd test`（栏位进度测试迁移） | 增量 | **33 tests, all passed** | 约 24 s |
| `tools\agent.cmd analyze`（移除导航进度兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除导航进度兼容 API） | 增量 | **318 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（移除 DriveState 转发兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除 DriveState 转发兼容 API） | 增量 | **315 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（移除 driveCache 转发 getter） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除 driveCache 转发 getter） | 增量 | **313 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（客户端访问测试迁移） | 全量 | No issues found | 约 20 s |
| `tools\agent.cmd test`（客户端访问测试迁移） | 增量 | **42 tests, all passed** | 约 26 s |
| `tools\agent.cmd analyze`（移除客户端访问兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除客户端访问兼容 API） | 增量 | **313 tests, all passed** | 约 51 s |
| `tools\agent.cmd analyze`（移除运行时状态兼容 API） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（移除运行时状态兼容 API） | 增量 | **313 tests, all passed** | 约 49 s |
| `tools\agent.cmd analyze`（动态取色默认探测迁移） | 增量 | No issues found | 约 7 s |
| `tools\agent.cmd test`（动态取色默认探测迁移） | 增量 | **317 tests, all passed** | 约 50 s |
| `tools\agent.cmd analyze`（生产入口脱离存储 getter） | 增量 | No issues found | 约 12 s |
| `tools\agent.cmd test`（生产入口脱离存储 getter） | 增量 | **8 tests, all passed** | 约 14 s |
| `tools\agent.cmd analyze`（存储访问测试批次 1） | 全量 | No issues found | 约 18 s |
| `tools\agent.cmd test`（存储访问测试批次 1） | 增量 | **15 tests, all passed** | 约 15 s |
| `tools\agent.cmd analyze`（存储访问测试批次 2） | 全量 | No issues found | 约 18 s |
| `tools\agent.cmd test`（存储访问测试批次 2） | 增量 | **49 tests, all passed** | 约 28 s |
| `tools\agent.cmd analyze`（存储访问测试批次 3） | 全量 | No issues found | 约 19 s |
| `tools\agent.cmd test`（存储访问测试批次 3） | 增量 | **42 tests, all passed** | 约 23 s |
| `tools\agent.cmd analyze`（存储访问测试批次 3 完成后） | 全量 | No issues found | 约 18 s |
| `tools\agent.cmd test`（存储访问测试批次 3 完成后） | 全量 | **716 tests, all passed** | 约 106 s |
| `tools\agent.cmd analyze`（存储访问测试批次 4） | 全量 | No issues found | 约 24 s |
| `tools\agent.cmd test`（存储访问测试批次 4） | 增量 | **20 tests, all passed** | 约 19 s |
| `tools\agent.cmd analyze`（存储访问测试批次 5） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（存储访问测试批次 5） | 增量 | **44 tests, all passed** | 约 28 s |
| `tools\agent.cmd analyze`（存储访问测试批次 6） | 全量 | No issues found | 约 26 s |
| `tools\agent.cmd test`（存储访问测试批次 6） | 增量 | **31 tests, all passed** | 约 19 s |
| `tools\agent.cmd analyze`（存储访问测试批次 7） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（存储访问测试批次 7） | 增量 | **1 test, all passed** | 约 13 s |
| `tools\agent.cmd analyze`（存储访问测试批次 8） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（存储访问测试批次 8） | 增量 | **40 tests, all passed** | 约 24 s |
| `tools\agent.cmd analyze`（存储访问测试批次 9） | 全量 | No issues found | 约 24 s |
| `tools\agent.cmd test`（存储访问测试批次 9） | 增量 | **6 tests, all passed** | 约 16 s |
| `tools\agent.cmd analyze`（移除控制器存储 getter） | 增量 | No issues found | 约 16 s |
| `tools\agent.cmd test`（移除控制器存储 getter） | 增量 | **298 tests, all passed** | 约 50 s |
| `tools\agent.cmd analyze`（AppEnvironment 状态组装） | 增量 | No issues found | 约 14 s |
| `tools\agent.cmd test`（AppEnvironment 状态组装） | 增量 | **299 tests, all passed** | 约 48 s |
| `tools\agent.cmd analyze`（组合根使用 AppEnvironment） | 增量 | No issues found | 约 20 s |
| `tools\agent.cmd test`（组合根使用 AppEnvironment） | 增量 | **299 tests, all passed** | 约 48 s |
| `tools\agent.cmd analyze`（AppStartup 启动编排） | 增量 | No issues found | 约 14 s |
| `tools\agent.cmd test`（AppStartup 启动编排） | 增量 | **301 tests, all passed** | 约 47 s |
| `tools\agent.cmd analyze`（环境测试树批次 1） | 全量 | No issues found | 约 30 s |
| `tools\agent.cmd test`（环境测试树批次 1） | 增量 | **17 tests, all passed** | 约 17 s |
| `tools\agent.cmd analyze`（环境测试树批次 2） | 全量 | No issues found | 约 24 s |
| `tools\agent.cmd test`（环境测试树批次 2） | 增量 | **42 tests, all passed** | 约 23 s |
| `tools\agent.cmd analyze`（环境测试树批次 3） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 3） | 增量 | **7 tests, all passed** | 约 15 s |
| `tools\agent.cmd analyze`（环境测试树批次 4） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 4） | 增量 | **21 tests, all passed** | 约 17 s |
| `tools\agent.cmd analyze`（环境测试树批次 5） | 全量 | No issues found | 约 28 s |
| `tools\agent.cmd test`（环境测试树批次 5） | 增量 | **11 tests, all passed** | 约 16 s |
| `tools\agent.cmd analyze`（环境测试树批次 6） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 6） | 增量 | **26 tests, all passed** | 约 20 s |
| `tools\agent.cmd analyze`（环境测试树批次 7） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 7） | 增量 | **42 tests, all passed** | 约 26 s |
| `tools\agent.cmd analyze`（环境测试树批次 8） | 全量 | No issues found | 约 24 s |
| `tools\agent.cmd test`（环境测试树批次 8） | 增量 | **23 tests, all passed** | 约 20 s |
| `tools\agent.cmd analyze`（环境测试树批次 9） | 全量 | No issues found | 约 27 s |
| `tools\agent.cmd test`（环境测试树批次 9） | 增量 | **40 tests, all passed** | 约 19 s |
| `tools\agent.cmd analyze`（环境测试树批次 10） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 10） | 增量 | **26 tests, all passed** | 约 23 s |
| `tools\agent.cmd analyze`（环境测试树批次 11） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 11） | 增量 | **20 tests, all passed** | 约 17 s |
| `tools\agent.cmd analyze`（环境测试树批次 12） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（环境测试树批次 12） | 增量 | **40 tests, all passed** | 约 27 s |
| `tools\agent.cmd test`（Profile 环境测试树） | 增量 | **19 tests, all passed** | 约 21 s |
| `tools\agent.cmd analyze`（删除 AppController） | 全量 | No issues found | 约 25 s |
| `tools\agent.cmd test`（删除 AppController） | 全量 | **719 tests, all passed** | 约 99 s |
| `tools\agent.cmd analyze`（网盘目录切片完成后） | 全量 | No issues found | 约 21 s |
| `tools\agent.cmd test`（网盘目录切片完成后） | 全量 | **722 tests, all passed** | 约 110 s |
| `tools\agent.cmd analyze`（拖放与 Cookie 行完成后） | 全量 | No issues found | 约 17 s |
| `tools\agent.cmd test`（拖放与 Cookie 行完成后） | 全量 | **722 tests, all passed** | 约 99 s |
| `tools\agent.cmd analyze`（账号会话消费端完成后） | 全量 | No issues found | 约 32 s |
| `tools\agent.cmd test`（账号会话消费端完成后） | 全量 | **722 tests, all passed** | 约 99 s |

工具链：Flutter 3.47.7（stable）/ Dart 3.13.5 / DevTools 2.60.0。
静态检查：`analysis_options.yaml` 已开启 `strict-casts` / `strict-inference` / `strict-raw-types`。

## 规模

| 指标 | 数量 |
| --- | ---: |
| `lib` Dart 文件 | 143 |
| `lib` 总行数 | 约 4.4 万 |
| `test` 测试文件 | 161（平铺，`<主题>_test.dart`） |
| `test` 总行数 | 约 2.1 万 |
| `test` 用例数 | 719（当前总数；含 AppEnvironment 与 AppStartup 顺序测试） |
| `lib/ui` 页面与组件 | 54 个平铺文件 |
| `lib/core` | 32 个平铺文件 + 5 个子系统目录 |
| 文案（`app_zh.arb`） | 1357 行 |

## 这个基线意味着什么

- 626 个测试是**唯一的自动化安全网**：没有 `integration_test`，没有 golden test。
  所以「跑测试」不是形式，是唯一能自动发现回归的手段。
- 全量 analyze 冷缓存约 58 s、热缓存约 16 s；全量 test 约 96 s；增量 analyze 只要 1–2 s。
  `tools\agent.cmd analyze|test` 会自动走增量：改完就跑这两个无参命令，全量由人兜底
  （见 `AGENTS.md`）。注意增量跑的是**受影响的子集**，不能拿它推断全量是否通过。
- `flutter analyze` / `flutter test` 默认会隐式执行 `pub get`；沙箱内联网被拦时会直接失败。
  `tools\agent.cmd` 已内置 `--no-pub`；需要装依赖时用 `agent.cmd pub-get`。
- 插件在 Stop 时会自动跑 `dart format` + `dart analyze`，其超时（90 s）与全量 analyze
  冷缓存耗时（58 s）贴得比较近：机器忙的时候可能超时，属已知情况，不算改动失败。
- 当前分析结果为 0 issue 是**硬基线**，不是「再看看」。新增告警要按类型修好，
  不许用 `// ignore:` / `dynamic` 消掉（见 `AGENTS.md` 代码约定）。

## 已知偏差

- 本基线对应版本 `26.1.0-pre.19` 之后的工作区（strict 清理完成时）。
- `pubspec.lock` 里的 SDK 注记已是 `flutter: "3.47.7"` 并已入库，不再每次 `pub get` 产生 diff。
- 2026-10-30 修整了 strict 类型检查暴露的 20 条既有 issue（1 error + 19 warnings），
  并在 `analysis_options.yaml` 正式启用三项 strict 开关；清理后全量 0 issue。
- 2026-10-30 的 UpdateService 阶段 1 试点新增 4 个测试（2 个状态模型、1 个
  并发状态合并、1 个 provider override）；增量 48 个文件 / 334 个测试通过，
  当前总数由 626 增至 630，
  尚未用本轮改动执行全量测试。
- 2026-10-30 的 AppDb provider 阶段 2 叶子新增 1 个测试，当前总数由 630 增至
  631；本次只运行了该 provider 的增量测试。
- 2026-10-30 的 LanzouClient 注册表切片新增 4 个测试，并覆盖备份恢复时保留
  公开客户端；增量 48 个文件 / 311 个测试通过，当前总数由 631 增至 635。
- 2026-10-30 的 AppLog provider 叶子新增 1 个测试，并将 UpdateService 的失败
  日志改为 provider 读取；增量 50 个文件 / 339 个测试通过，当前总数由 635 增至
  636。
- 2026-10-30 的 NotificationService provider 新增 1 个测试，并把
  `TransferManager` 的通知调用改为构造注入；增量 16 个文件 / 115 个测试通过，
  当前总数由 636 增至 637。
- 2026-10-30 的 SharedDownloadsGateway 新增 3 个测试，覆盖注入路径解析、模式
  查询和 provider override；增量 49 个文件 / 311 个测试通过，当前总数由 637
  增至 640。
- 2026-10-30 的 Settings/Account store provider 新增 2 个测试，并把更新服务
  统一到 `settingsStoreProvider`；增量 8 个文件 / 72 个测试通过，当前总数由
  640 增至 642。
- 2026-10-30 的 DownloadPathService 新增 2 个测试，覆盖注入目录解析和 provider
  override；增量 49 个文件 / 312 个测试通过，当前总数由 642 增至 644。
- 2026-10-30 的 NavigationState 阶段 3 首片新增 3 个测试，覆盖状态本身、
  `AppController` 转发和 provider override；增量 50 个文件 / 315 个测试通过，
  当前总数由 644 增至 647。
- 2026-10-30 的 DriveState 首片新增 3 个测试，覆盖目录状态、可见性探针、旧 API
  转发和 provider override；增量 51 个文件 / 318 个测试通过，当前总数由 647
  增至 650。
- 2026-10-30 的 AccountState 首片新增 1 个测试，覆盖旧 API 与 store 同一性；
  增量 52 个文件 / 321 个测试通过，当前总数由 650 增至 651。
- 2026-10-30 的 SettingsState 所有权首片新增 1 个测试，覆盖旧 API 与 store
  同一性；增量 52 个文件 / 322 个测试通过，当前总数由 651 增至 652。
- 2026-10-30 的 UpdateSettingsState 子组新增 3 个测试，覆盖 store 读写、旧 API
  通知语义和 provider override；增量 53 个文件 / 325 个测试通过，当前总数由
  652 增至 655。
- 2026-10-30 的 NotificationSettingsState 子组新增 3 个测试，覆盖 store 读写、
  旧 API 通知语义和 provider override；增量 54 个文件 / 328 个测试通过，当前
  总数由 655 增至 658。
- 2026-10-30 的 NavigationAppearanceSettingsState 新增 3 个测试，覆盖全部字段、
  隐藏栏立即展开副作用和 provider override；增量 55 个文件 / 331 个测试通过，
  当前总数由 658 增至 661。
- 2026-10-30 的 ThemeSettingsState 新增 3 个测试，覆盖全部主题字段、SystemMotion
  同步和 provider override；增量 56 个文件 / 334 个测试通过，当前总数由 661
  增至 664。
- 2026-10-30 的 TransferConnectionSettingsState 新增 3 个测试，覆盖全部连接字段、
  LanzouClient 静态同步和 provider override；增量 57 个文件 / 337 个测试通过，
  当前总数由 664 增至 667。
- 2026-10-30 的 ListHomeSettingsState 新增 3 个测试，覆盖全部列表/首页字段、
  旧 API 通知和 provider override；增量 58 个文件 / 340 个测试通过，当前总数由
  667 增至 670。
- 2026-10-30 的 LanguageClipboardSettingsState 新增 3 个测试，覆盖语言/剪贴板
  字段、旧 API 通知和 provider override；增量 59 个文件 / 343 个测试通过，当前
  总数由 670 增至 673。
- 2026-10-30 的 CachePageSettingsState 新增 3 个测试，覆盖页面/缓存字段、
  DriveCache 清理副作用和 provider override；增量 60 个文件 / 346 个测试通过，
  当前总数由 673 增至 676。
- 2026-10-30 的 DownloadDirectorySettingsState 新增 3 个测试，覆盖普通/SAF
  目录字段、旧 API 互斥写入和 provider override；增量 61 个文件 / 349 个测试
  通过，当前总数由 676 增至 679。
- 2026-10-30 的阶段 4 首片将 `UpdateContent` 改为纯 Riverpod 消费，并新增 1 个
  不使用 `AppController` 的作用域测试；增量 2 个文件 / 15 个测试通过，当前总数
  由 679 增至 680。
- 2026-10-30 的阶段 4 设置页首个叶子新增 `ClipboardLinkPromptTile` 和 1 个独立
  Widget 测试；增量 9 个文件 / 49 个测试通过，当前总数由 680 增至 681。
- 2026-10-30 的 NotificationSettingsTile 新增 1 个独立 Widget 测试，并把完成
  通知文案改为“传输完成通知 / 下载或上传完成、失败时通知”；增量 52 个文件 /
  308 个测试通过，当前总数由 681 增至 682。
- 2026-10-30 的 CachePageSettingsTile 新增 1 个独立 Widget 测试，并把关闭目录
  缓存时清空 `DriveCache` 的副作用收拢到 `CachePageSettingsState`；增量 62 个
  文件 / 351 个测试通过，当前总数由 682 增至 683。
- 2026-10-30 的 NavigationAppearanceSettingsTile 新增 1 个独立 Widget 测试和
  1 个控制器通知转发测试，覆盖悬浮导航、滑动切页、转场动画；增量 62 个文件 /
  352 个测试通过，当前总数由 683 增至 685。
- 2026-10-30 的 ThemeSettingsTile 新增 2 个独立 Widget 测试和 1 个控制器通知
  转发测试，覆盖主题模式与纯黑深色；增量 62 个文件 / 354 个测试通过，当前总数
  由 685 增至 688。
- 2026-10-30 的 ThemeColorSettingsTile 把主题色弹窗整理为
  `showThemeColorPicker` 并新增 1 个独立 Widget 测试，覆盖动态取色与 seed 互斥；
  增量 8 个文件 / 48 个测试通过，当前总数由 688 增至 689。
- 2026-10-30 的 LanguageSettingsTile 把语言弹窗整理为 `showLanguagePicker` 并
  新增 1 个独立 Widget 测试，同时把语言状态 revision 转发到旧控制器；增量 63 个
  文件 / 356 个测试通过，当前总数由 689 增至 690。
- 2026-10-30 的页面行为设置新增 2 个独立 Widget 测试，覆盖默认启动页与首页目录
  打开方式；`ListHomeSettingsState` 增加局部 revision，增量 10 个文件 / 51 个测试
  通过，当前总数由 690 增至 692。
- 2026-10-30 的 MotionSettingsTile 新增 1 个独立 Widget 测试，并把
  `SystemMotion.motionMode` 同步收拢到 `ThemeSettingsState`；增量 64 个文件 /
  364 个测试通过，当前总数由 692 增至 693。
- 2026-10-30 的 NavBarItemsSettingsTile 新增 1 个批量写入测试和 1 个独立 Widget
  测试，覆盖取消不写入、确认后一次提交；增量 10 个文件 / 53 个测试通过，当前
  总数由 693 增至 695。
- 2026-10-30 的上传/下载并发滑杆新增 2 个独立 Widget 测试，并把设置滑杆抽成
  公共 `SettingsSliderTile`；增量 10 个文件 / 51 个测试通过，当前总数由 695
  增至 697。
- 2026-10-30 的 RecentLimitSettingsTile 新增 1 个状态裁剪测试和 1 个独立 Widget
  测试，并把 `AppDb.trimRecents` 调用收拢到 `ListHomeSettingsState`；增量 63 个
  文件 / 357 个测试通过，当前总数由 697 增至 699。
- 2026-10-30 的 RequestIntervalSettingsTile 新增 1 个独立 Widget 测试，并把
  `LanzouClient.requestInterval` 同步收拢到 `TransferConnectionSettingsState`；
  增量 63 个文件 / 357 个测试通过，当前总数由 699 增至 700。
- 2026-10-30 的 AdvancedConnectionSettingsTile 新增 3 个独立 Widget 测试，覆盖
  API 域名、上传路径和 User-Agent 保存/恢复默认；对应 `LanzouClient` 静态配置
  同步已收拢到 `TransferConnectionSettingsState`，增量 64 个文件 / 360 个测试
  通过，当前总数由 700 增至 704。
- 2026-10-30 的隐藏顶/底栏复用 `NavigationAppearanceSettingsTile`，新增 1 个
  Riverpod 直属写入的少动效展开测试；增量 62 个文件 / 357 个测试通过，当前总数
  由 704 增至 705。
- 2026-10-30 的 DownloadDirectorySettingsTile 新增 2 个独立 Widget 测试，覆盖
  普通目录选择与恢复默认时释放旧 SAF 授权；状态层新增 revision 并独占互斥写入，
  增量 62 个文件 / 357 个测试通过，当前总数由 705 增至 707。
- 2026-10-30 的设置页移除外层 `context.watch<AppController>()`，新增 1 个
  “显示 Cookie”局部 UID 订阅测试；增量 8 个文件 / 46 个测试通过，当前总数由
  707 增至 708。
- 2026-10-30 的 ProfilePage 移除外层 `context.watch<AppController>()`，账号卡片
  改为局部账号摘要订阅，顶栏隐藏设置使用窄 `context.select`；增量 3 个文件 /
  29 个测试通过，用例总数保持 708。
- 2026-10-30 的 RootShell 移除 `AppController` / `TransferManager` 整体订阅，
  改为外壳配置快照与运行中任务数两个 `context.select`；增量 9 个文件 / 32 个测试
  通过，用例总数保持 708。
- 2026-10-30 的 LanCloudApp 改为直接订阅主题与语言状态 revision，并新增
  `refresh()` 覆盖备份恢复后的设置重载；增量 70 个文件 / 377 个测试通过，用例
  总数保持 708。
- 2026-10-30 的 common 共享顶栏与多选操作栏移除整体 AppController 订阅，改为
  `hideTopBar` / `floatingNavBar` 两个窄 select；增量 51 个文件 / 291 个测试通过，
  用例总数保持 708。
- 2026-10-30 的 DropHoverBanner 将网盘/收藏可见性收窄为双布尔快照；增量 1 个
  文件 / 12 个测试通过，用例总数保持 708。
- 2026-10-30 的 RestorePage 将整体 AppController 订阅收窄为 `hideTopBar` 布尔；
  增量 1 个文件 / 1 个测试通过，用例总数保持 708。
- 2026-10-30 的 HomePage 将整体 AppController / TransferManager 订阅收窄为
  `hideTopBar` 与运行中任务数；增量 2 个文件 / 6 个测试通过，用例总数保持 708。
- 2026-10-30 的 DrivePage 将整体 AppController 订阅收窄为视图设置快照；增量 5
  个文件 / 45 个测试通过，用例总数保持 708。生产代码中的整体 AppController
  watch 已清零。
- 2026-10-30 阶段 4 消费端迁移完成后的全量验证发现：此前按增量结果累计的用例数
  存在 1 条误差；以全量 **707 tests** 为准，相关历史增量的“当前总数”仅反映当时
  的累计记录口径。
- 2026-10-30 的阶段 5 `TransferAppAdapter` 新增 1 个边界测试，增量 63 个文件 /
  357 个测试通过，当前总数由全量 707 增至 708；`TransferManager` 已不再直接
  导入完整 `AppController`。
- 2026-10-30 的阶段 5 `TransferStore` 新增 1 个假存储恢复任务测试，增量 63 个
  文件 / 358 个测试通过，当前总数由 708 增至 709；`TransferManager` 已不再直接
  持有 `AppDb`。
- 2026-10-30 的阶段 5 `TransferAccountPort` 新增 1 个账号/客户端解析测试，增量
  63 个文件 / 359 个测试通过，当前总数由 709 增至 710；`TransferManager` 已不再
  直接接触账号存储或客户端注册表。
- 2026-10-30 的阶段 5 `TransferDownloadPort` 新增 1 个回调委托测试，增量 63 个
  文件 / 360 个测试通过，当前总数由 710 增至 711；`TransferManager` 的下载目标
  与路径解析已通过端口隔离。
- 2026-10-30 的阶段 5 `TransferDependencies` 新增 1 个设置端口测试，增量 63 个
  文件 / 361 个测试通过，当前总数由 711 增至 712；万能适配器已删除，管理器改为
  四个显式端口的依赖集合。
- 2026-10-30 的阶段 5 `transferManagerProvider` 新增 1 个共享实例测试，增量
  16 个文件 / 120 个测试通过，当前总数由 712 增至 713；管理器已由 Riverpod
  容器创建并负责释放。
- 2026-10-30 的传输页消费端迁移通过 `ProviderScope` 注入管理器；增量 4 个测试
  文件 / 23 个测试通过，用例总数保持 713。
- 2026-10-30 的 `RootShell` 传输订阅迁入 Riverpod，并新增任务角标随运行中任务数
  更新的测试；增量 9 个文件 / 33 个测试通过，当前总数由 713 增至 714。
- 2026-10-30 的“已下载”标记迁入 Riverpod；增量 3 个测试文件 / 37 个测试通过，
  用例总数保持 714。
- 2026-10-30 的已下载任务二级菜单与分享文件属性弹窗迁入 Riverpod；增量 2 个
  测试文件 / 13 个测试通过，用例总数保持 714。
- 2026-10-30 的 `DrivePage` 生命周期任务监听迁入 Riverpod；增量 5 个测试文件 /
  45 个测试通过，用例总数保持 714。
- 2026-10-30 的 `DrivePage` 上传、批量下载、自有文件下载和属性卡迁入 Riverpod；
  增量 5 个测试文件 / 45 个测试通过，用例总数保持 714。四个网盘页测试宿主已
  移除旧传输管理器 Provider，只保留 Riverpod override。
- 2026-10-30 的分享文件夹页条目菜单迁入 Riverpod；增量 4 个测试文件 / 19 个测试
  通过，用例总数保持 714。
- 2026-10-30 的共享 `downloadShareFile` 入口迁入 Riverpod；增量 51 个测试文件 /
  292 个测试通过，用例总数保持 714。
- 2026-10-30 的共享 `downloadShareFiles` 批量入口迁入 Riverpod；增量 51 个测试
  文件 / 292 个测试通过，用例总数保持 714；`common.dart` 已无旧传输管理器读取。
- 2026-10-30 的拖放上传入口迁入 Riverpod；增量 1 个测试文件 / 12 个测试通过，
  用例总数保持 714；生产代码只剩首页运行中任务数的旧 `select`。
- 2026-10-30 的共享 `TransferRunningCount` 接入首页并新增过滤重建测试；增量
  12 个文件 / 40 个测试通过，当前总数由 714 增至 715。生产代码已无旧 Provider
  的 `TransferManager` 读取或整体订阅。
- 2026-10-30 阶段 5 消费端完成后全量复验：`agent.cmd analyze` 0 issue；
  `agent.cmd test` 715 个测试全部通过。阶段 5 后台传输与跨平台行为仍需人工复验。
- 2026-10-30 从 `main.dart` 移除旧 `ChangeNotifierProvider<TransferManager>`；
  保留启动时主动创建 Riverpod 管理器。全量 715 个测试通过，用例总数不变。
- 2026-10-30 清理最后两个测试宿主中的旧传输 Provider；增量 2 个测试文件 /
  17 个测试通过，用例总数保持 715。全仓已无
  `ChangeNotifierProvider<TransferManager>`。
- 2026-10-30 阶段 5 最终 HEAD 全量复验：`agent.cmd test` 715 个测试全部通过。
  阶段 6 准入审计确认 AppController 的 Provider 消费面和集成测试盲区仍是
  主要阻塞项。
- 2026-10-30 Windows 间歇风险：Flutter 3.47.x 的 OverlayPortal 孤儿语义节点
  问题曾在传输页滚动和拖放释放时触发原生崩溃（flutter#190357）。重新构建的
  便携包和 `26.1.0-pre.19` 正式 Release 均未复现；修复 PR #193372 仍未进入
  稳定版 3.47.9，后续继续回归观察。iOS 无适配计划，不纳入迁移验收。
- 2026-10-30 阶段 6 准备首个切片新增 `AccountLogin`，覆盖成功登录以及 Cookie
  格式错误 / 验证失败两条用例；增量 65 个测试文件 / 366 个测试通过，当前总数
  由 715 增至 717。登录页 UI 尚未迁移。
- 2026-10-30 登录页消费端迁入 Riverpod；增量 2 个测试文件 / 16 个测试通过，
  用例总数保持 717。`LoginPage` 已无 AppController 读取；其测试宿主仅为尚未
  迁移的 `RestorePage` 保留旧 Provider。
- 2026-10-30 共享顶栏消费端迁入 Riverpod 并保留旧测试回退；增量 51 个测试文件
  / 293 个测试通过，当前总数由 717 增至 718。
- 2026-10-30 关于页和协议 / 首启页测试清理旧 Provider；增量 2 个测试文件 /
  7 个测试通过，用例总数保持 718。
- 2026-10-31 分享文件夹页、提取码弹窗和 `BatchActionBar` 改为 Riverpod 消费；
  `ShareFolderPage` 的公开客户端、收藏数据库和“自动加载全部页面”设置均从
  provider 读取。新增 1 条 `BatchActionBar` Riverpod 外观 revision 测试；增量
  53 个测试文件 / 299 个测试通过，当前总数由 718 增至 719。
- 2026-10-31 “显示 Cookie”设置行改为直接监听 `AccountState`；修改其他设置
  不会刷新该行，账号通知后才局部更新。增量 1 个测试文件 / 1 个测试通过，
  用例总数保持 719。
- 2026-10-31 分享文件属性弹窗的直链解析改从 `lanzouClientRegistryProvider`
  读取；增量 1 个测试文件 / 8 个测试通过，用例总数保持 719。收藏与下载共用
  入口仍暂时依赖旧控制器。
- 2026-10-31 WebView 登录页保存 Cookie 改走 `accountLoginProvider`；该页无直接
  Widget 测试，因此执行全量验证，719 个测试全部通过，用例总数保持 719。
- 2026-10-31 `common.dart` 的收藏查询、收藏切换、单文件下载和批量下载 helper
  统一改从 `appDbProvider`、`lanzouClientRegistryProvider` 与
  `transferManagerProvider` 读取依赖；分享属性弹窗和单文件下载测试已移除直接
  测试宿主中的 `ChangeNotifierProvider<AppController>`。增量 52 个测试文件 /
  302 个测试通过，用例总数保持 719。
- 2026-10-31 “打开分享链接”弹窗改用客户端注册表、`appDbProvider` 与
  `AccountState.store`；生产文件已无 `AppController` 读取。增量 2 个测试文件 /
  20 个测试通过，用例总数保持 719。
- 2026-10-31 新增应用级 `backupServiceProvider`，由 `main.dart` 用现有
  `BackupService.of(app)` 覆盖，自动备份与页面后续消费共用同一实例；新增
  1 个 provider 覆盖 / 同一性测试，当前总数由 719 增至 720。
- 2026-10-31 `BackupContent` 改从 `backupServiceProvider` 获取服务，备份页与
  “我的”大屏右窗格测试通过 override 注入假服务；增量 5 个测试文件 /
  54 个测试通过，用例总数保持 720。
- 2026-10-31 `RestorePage` 的服务与 `hideTopBar` 订阅均迁入 Riverpod，登录页
  测试不再注册旧 `AppController` Provider；增量 2 个测试文件 / 13 个测试通过，
  用例总数保持 720。
- 2026-10-31 `TransfersPage` 的多选回调、`NavigationState` 和顶栏收起进度改从
  Riverpod 读取；4 个直接测试文件不再注册旧 `AppController` Provider。增量
  4 个测试文件 / 23 个测试通过，用例总数保持 720。
- 2026-10-31 `SettingsCategoryPage` 的搜索元数据、清缓存和清数据依赖改从
  `settingsStoreProvider`、`driveCacheProvider`、`accountStateProvider` 与
  `appDbProvider` 读取；生产文件不再引用 `AppController`。增量 8 个测试文件 /
  46 个测试通过，用例总数保持 720。
- 2026-10-31 新增应用级 `AccountSession`，统一账号切换、移除、使用数据清理、
  客户端移除和网盘缓存重绑；`AppController` 兼容方法委托同一实例。新增
  2 条服务测试，当前总数由 720 增至 722。
- 2026-10-31 `ProfilePage` 的账号切换、移除和账号卡片改走
  `accountSessionProvider` / `AccountState`，页面本身不再读取
  `AppController`；`settings_search_test` 最后一个旧 Provider 宿主已移除。
  增量 63 个测试文件 / 359 个测试通过，用例总数保持 722。
- 2026-10-31 `drop_actions.dart` 的悬停提示、文件上传和批量收藏分别改从
  `driveStateProvider`、`accountStateProvider`、客户端注册表和
  `appDbProvider` 读取；拖放测试移除 5 个旧 `AppController` Provider 注册。
  增量 1 个测试文件 / 12 个测试通过，用例总数保持 722。
- 2026-10-31 `ShowCookieSettingsTile` 删除旧 Provider 回退，改为纯
  `ConsumerWidget + AccountState` 监听；增量 1 个测试文件 / 1 个测试通过，
  用例总数保持 722。
- 2026-10-31 移除 `TopBarOverlay` / `TopBarOverlayScaffold` /
  `BatchActionBar` 的 AppController 回退，共享组件现在只接受应用级 Riverpod
  导航状态。相关测试宿主补齐导航 provider override；增量 54 个测试文件 /
  302 个测试通过，用例总数保持 722。
- 2026-10-31 `FavoritesPage` 改用 `AppDb`、`NavigationState`、`DriveState`、
  客户端注册表和账号状态 provider；页面不再读取 `AppController`。收藏页、
  空状态和密码恢复测试移除对应旧 Provider 宿主；增量 3 个测试文件 /
  11 个测试通过，用例总数保持 722。
- 2026-10-31 `NavigationState` 接管切页回调，AppController 保留兼容转发；
  `HomePage` 改用数据库、导航目录、账号客户端、首页设置和传输计数 provider，
  不再读取 `AppController`。增量 65 个测试文件 / 366 个测试通过，用例总数
  保持 722。
- 2026-10-31 `DrivePage` 首个切片迁移目录加载、缓存、导航、返回能力、排序
  动画和首页目录请求，改用账号、数据库、客户端、目录、页面设置和导航 provider；
  文件操作仍暂用旧控制器。增量 5 个测试文件 / 45 个测试通过，用例总数保持
  722。
- 2026-10-31 `DrivePage` 单条目菜单切片将复制链接、二维码、修改信息、访问
  密码、移动、收藏和单条删除改为读取现有账号、数据库、客户端和目录 provider；
  新增“旧控制器客户端不可用时仍能完成复制、修改和删除”的回归测试。增量
  5 个测试文件 / 46 个测试通过，当前总数由 722 增至 723。
- 2026-10-31 `DrivePage` 属性卡与直链切片将文件 / 文件夹属性卡加载、收藏态、
  快速访问查询、自有文件下载和公开直链解析迁入 Riverpod；测试在旧
  `AppController.client` 为空时继续覆盖属性、下载和直链。页面内旧读取由
  20 处降至 11 处；增量 5 个测试文件 / 46 个测试通过，用例总数保持 723。
- 2026-10-31 `DrivePage` 批量操作切片将批量删除、下载、复制链接、收藏、移动、
  修改简介和访问密码迁入 Riverpod；新增“旧控制器客户端为空时批量复制和删除
  仍可用”的回归测试。页面内旧读取由 11 处降至 4 处；增量 5 个测试文件 /
  47 个测试通过，当前总数由 723 增至 724。
- 2026-10-31 `DrivePage` 页面外壳切片把设置快照改为既有状态 revision 驱动，
  目录位置、栏位滚动、多选兼容、下载键和新建目录均迁入 Riverpod/现有状态对象；
  `_app` 与 `provider` 导入已从页面删除。四个本页测试宿主移除旧
  `ChangeNotifierProvider<AppController>`。增量 5 个测试文件 / 47 个测试通过，
  用例总数保持 724；生产 `provider` 导入剩余 `app.dart` 与 `main.dart`。
- 2026-10-31 新增 `AppRuntimeState`，唯一持有 ready、凭据重认证提示和系统少动效
  信号；`AppController` 仅转发同一实例。新增 2 条状态/ provider 覆盖测试，
  增量 64 个测试文件 / 363 个测试通过，当前总数由 724 增至 726。
- 2026-10-31 `RootShell` 完成最终 Riverpod 消费迁移，使用本地快照桥限制重建；
  `app.dart`、`main.dart` 与最后 3 个测试包装移除旧 AppController Provider。
  随后删除 `provider` 依赖并刷新 lockfile。`lib` / `test` 均无旧 Provider 导入；
  增量 70 个测试文件 / 382 个测试通过，用例总数保持 726。Android / Windows
  人工验收仍未执行，阶段 6 不提前标记为全部完成。
- 2026-10-31 全量 `analyze` 0 issue、726 个测试全部通过；Android debug 在
  `NOH AN00` 与 x86_64 Android 17 模拟器安装，Windows Release 构建成功，
  人工测试未发现问题，阶段 6 完成。
- 2026-10-31 AppController 退役首片新增 `BackupDependencies`，备份服务不再直接
  依赖完整控制器；`AppController` 暂时实现该接口以保持调用兼容。新增 1 条
  接口兼容测试，增量 66 个测试文件 / 373 个测试通过，当前总数由 726 增至 727。
- 2026-10-31 新增 `BackupStoreDependencies`，生产入口直接使用既有存储与显式
  重载回调组装备份服务；新增 1 条适配器转发测试，增量 1 个测试文件 /
  3 个测试通过，当前总数由 727 增至 728。测试夹具与 `AppController` 接口移除
  仍待后续切片。
- 2026-10-31 备份测试夹具分两批迁到 `BackupStoreDependencies`：批次 1 覆盖
  备份脚本/分项/provider/登录页，4 个测试文件 31 个测试通过；批次 2 覆盖备份页/
  “我的”/恢复进度，7 个受影响测试文件 72 个测试通过。当前仅剩最终删除
  `AppController` 接口实现的兼容断言。
- 2026-10-31 删除 `AppController` 的 `BackupDependencies` 实现、相关
  `@override` 与临时兼容断言；`BackupService` 字段统一改为 `dependencies`，
  恢复弹窗改用窄依赖读取数据库。增量 66 个测试文件 / 373 个测试通过，
  用例总数由 728 调整为 727。
- 2026-10-31 新增 `DefaultTransferDownloadPort`，将下载目标模式、目录解析、
  SAF 中转、临时文件清理和唯一保存路径从 `AppController` 移入生产端口；
  控制器仅保留兼容转发。新增 1 条路径冲突测试，增量 64 个测试文件 /
  365 个测试通过，当前总数由 727 增至 728。
- 2026-10-31 生产入口直接组装 `TransferDependencies`，复用启动时已初始化的
  数据库、账号、设置、下载目录和共享 Downloads 对象；不再读取
  `AppController.transferDependencies`。`TransferManager(app)` 测试兼容面仍保留，
  待分批迁移夹具后删除。增量分析 1 个文件无问题，目标测试文件 7 个测试通过，
  用例总数保持 728。
- 2026-10-31 新增 `AppCompositionRoot`，集中构造备份服务、四个传输端口和
  Riverpod 容器覆盖；`main()` 仍先执行 `AppController().init()`，通知、自动
  备份、传输恢复和 `runApp()` 的外部顺序不变。新增 1 条“组合根复用应用级状态
  与依赖”测试；增量分析 2 个文件无问题，目标测试文件 8 个测试通过。当前总数
  按 728 条全量基线加 1 条增量记为 729，本片尚未全量复验。
- 2026-10-31 传输测试夹具第一批迁移完成：`download_mark_test`、
  `transfer_retry_test` 与 `transfer_running_count_test` 共 14 处
  `TransferManager(app)` 改为通过 `transfer_dependencies_test.dart` 中的
  `buildTransferManager` 显式构造依赖。相关 4 个测试文件 / 23 个测试通过，
  用例总数保持 729。
- 2026-10-31 传输测试夹具第二批迁移完成：`transfers_animation_test` 与
  `transfers_delete_dialog_test` 的 2 处 `TransferManager(app)` 改用
  `buildTransferManager`。相关 2 个测试文件 / 2 个测试通过，用例总数保持 729。
- 2026-10-31 传输测试夹具第三批迁移完成：`empty_state_layout_test` 与
  `file_icons_test` 的 2 处 `TransferManager(app)` 改用
  `buildTransferManager`，并移除替换后遗留的旧导入。相关 2 个测试文件 /
  11 个测试通过，用例总数保持 729。
- 2026-10-31 网盘测试夹具第四批迁移完成：`drive_multi_select_test` 与
  `drive_paging_test` 的 4 处 `TransferManager(app)` 改用
  `buildTransferManager`。相关 2 个测试文件 / 10 个测试通过，用例总数保持
  729。
- 2026-10-31 分享文件夹测试夹具第五批迁移完成：
  `share_folder_password_test`、`share_folder_top_bar_test` 与
  `share_folder_paging_test` 的 3 处 `TransferManager(app)` 改用
  `buildTransferManager`。相关 3 个测试文件 / 16 个测试通过，用例总数保持
  729。
- 2026-10-31 分享密码恢复夹具第六批迁移完成：
  `share_password_recovery_test` 的 2 处 `TransferManager(app)` 改用
  `buildTransferManager`。该测试文件 5 个测试通过，用例总数保持 729。
- 2026-10-31 外壳测试夹具第七批迁移完成：`shell_inset_test` 的 2 处
  `TransferManager(app)` 改用 `buildTransferManager`。该测试文件 9 个测试
  通过，用例总数保持 729。
- 2026-10-31 属性弹窗测试夹具第八批迁移完成：
  `property_sheet_quick_actions_test` 的 5 处 `TransferManager(app)` 改用
  `buildTransferManager`。该测试文件 26 个测试通过，用例总数保持 729。
- 2026-10-31 分享文件弹窗夹具第九批迁移完成：`share_file_sheet_test` 的
  6 处 `TransferManager(app)` 改用 `buildTransferManager`。该测试文件 8 个
  测试通过，用例总数保持 729。
- 2026-10-31 传输选择夹具第十批迁移完成：`transfers_selection_test` 的
  9 处 `TransferManager(app)` 全部改用 `buildTransferManager`。该测试文件
  18 个测试通过，用例总数保持 729；测试代码中的旧控制器构造入口已清零。
- 2026-10-31 移除传输依赖兼容层：删除 `TransferDependenciesProvider`、
  `TransferManager(TransferDependenciesProvider)` 工厂，以及 `AppController`
  中存储、账号、设置端口和 `TransferDependencies` 聚合。控制器仅保留
  `_transferDownload` 以支持现有 SAF 目录兼容方法与测试。增量分析 3 个生产
  文件无问题，64 个受影响测试文件 / 366 个测试通过，用例总数保持 729。
- 2026-10-31 下载兼容测试迁移完成：目录模式测试改为直接使用
  `DownloadDirectorySettingsState`，默认目录和公共 Downloads 测试改为验证
  `DownloadPathService` / `DefaultTransferDownloadPort`，不再读取
  `AppController` 下载兼容方法。相关 3 个测试文件 / 7 个测试通过，用例总数
  保持 729。
- 2026-10-31 移除 `AppController` 的下载兼容层：删除 `_sharedDownloads`、
  `_downloadPaths`、`_transferDownload` 以及默认目录 / 目标模式 / SAF 中转 /
  唯一路径方法；`main.dart` 与依赖测试改用无参控制器，下载能力继续由
  `DefaultTransferDownloadPort` 提供。增量分析 2 个生产文件无问题，61 个
  受影响测试文件 / 359 个测试通过，用例总数保持 729。
- 2026-10-31 移除更新设置兼容 API：删除
  `AppController.setUpdateChannel` / `setUpdateAutoCheck` 及仅验证旧控制器
  通知行为的测试；`UpdateSettingsState` 自身读写和 provider 覆盖测试保留。
  增量分析 1 个生产文件无问题，61 个受影响测试文件 / 358 个测试通过，
  用例总数由 729 调整为 728。
- 2026-10-31 移除通知设置兼容 API：删除
  `AppController.setNotifyProgress` / `setNotifyDone` 及只验证旧控制器通知
  行为的测试；`NotificationSettingsState` 自身读写和 provider 覆盖测试保留。
  增量分析 1 个生产文件无问题，60 个受影响测试文件 / 355 个测试通过，
  用例总数由 728 调整为 727。
- 2026-10-31 移除导航外观兼容 API：删除控制器上的滑动切页、顶/底栏隐藏、
  悬浮导航、转场动画和底栏显示项共 7 个转发方法，以及 2 条只验证旧控制器
  行为的测试。增量分析 1 个生产文件无问题，59 个受影响测试文件 / 351 个测试
  通过，用例总数由 727 调整为 725。
- 2026-10-31 移除列表/首页兼容 API：删除控制器上的排序、首页折叠、最近使用
  展开/上限和首页目录打开方式共 5 个转发方法及 1 条旧控制器专用测试；
  Cookie 设置行测试改为直接触发 `ListHomeSettingsState`。增量分析 1 个生产
  文件无问题，58 个受影响测试文件 / 346 个测试通过，用例总数由 725 调整为
  724。
- 2026-10-31 移除传输连接兼容 API：删除控制器上的请求间隔、上传/下载并发、
  API 域名、User-Agent 和上传路径共 6 个转发方法及 1 条旧控制器专用测试。
  增量分析 1 个生产文件无问题，57 个受影响测试文件 / 342 个测试通过，
  用例总数由 724 调整为 723。
- 2026-10-31 移除主题设置兼容 API：自动动态取色改走 `ThemeSettingsState`；
  删除控制器上的主题模式、全局动画、OLED、动态取色和主题色共 5 个转发方法，
  以及 2 条只验证旧控制器行为的测试。增量分析 1 个生产文件无问题，56 个
  受影响测试文件 / 338 个测试通过，用例总数由 723 调整为 721。
- 2026-10-31 移除语言/剪贴板兼容 API：删除控制器上的语言和剪贴板提示共
  2 个转发方法及 1 条旧控制器专用测试。增量分析 1 个生产文件无问题，55 个
  受影响测试文件 / 335 个测试通过，用例总数由 721 调整为 720。
- 2026-10-31 移除缓存页设置兼容 API：删除控制器上的网格视图、启动页、
  目录缓存和自动加载全部页面共 4 个转发方法；“关闭目录缓存时清空
  `DriveCache`”测试改为直接验证 `CachePageSettingsState`。增量分析 1 个
  生产文件无问题，54 个受影响测试文件 / 333 个测试通过，用例总数保持 720。
- 2026-10-31 移除下载目录兼容 API：删除控制器上的普通目录和 SAF 目录两个
  转发方法；“普通目录与 SAF 设置互斥写入”测试改为直接验证
  `DownloadDirectorySettingsState`。增量分析 1 个生产文件无问题，53 个
  受影响测试文件 / 330 个测试通过，用例总数保持 720。
- 2026-10-31 移除账号零调用转发 API：删除控制器的 `activeAccount`、
  `addAccountFromCookie`、`switchAccount` 和 `removeAccount`；对应业务继续由
  `AccountState`、`AccountLogin` 与 `AccountSession` 提供。增量分析 1 个生产
  文件无问题，52 个受影响测试文件 / 327 个测试通过，用例总数保持 720。
- 2026-10-31 导航多选测试迁移完成：`drive_multi_select_test`、
  `favorites_page_test` 与 `transfers_selection_test` 中 13 处
  `app.selectionMode` 改读 `app.navigation.selectionMode`；旧导航兼容测试仍
  保留 1 处，待 API 删除片同步处理。全量分析无问题，3 个测试文件 / 28 个测试
  通过，用例总数保持 720。
- 2026-10-31 移除导航多选兼容 API：删除 `AppController.selectionMode` 和
  `setSelectionMode`，同步移除旧导航兼容测试中的 1 处断言并把后续通知期望
  从 3 修正为 2。增量分析 1 个生产文件无问题，52 个受影响测试文件 / 327 个
  测试通过，用例总数保持 720。
- 2026-10-31 移除导航返回处理器兼容 API：删除控制器的
  `onRequestExitSelection`、`onDriveBack`、`onProfileBack` 和
  `driveCanHandleBack` 转发及对应旧 identity 断言。增量分析 1 个生产文件无
  问题，52 个受影响测试文件 / 327 个测试通过，用例总数保持 720。
- 2026-10-31 移除导航 Tab 兼容 API：删除控制器上的 `activeTab`、
  `onSwitchTab`、`switchTab` 和 `openFolderInDrive`；首页目录请求、导航
  兼容测试及传输动画切页模拟改为直接操作 `NavigationState` / `DriveState`。
  增量分析 1 个生产文件无问题，52 个受影响测试文件 / 327 个测试通过，
  用例总数保持 720。
- 2026-10-31 栏位进度测试迁移完成：`motion_test` 改为直接验证
  `NavigationState` 的滚动、动画打断和少动效行为；页面测试中的
  `topBarHide` 改读 `app.navigation.topBarHide`。全量分析无问题，4 个测试
  文件 / 33 个测试通过，用例总数保持 720。
- 2026-10-31 移除导航进度兼容 API：删除 `AppController` 的
  `barsHide`、`topBarHide`、两个滚动驱动方法和 `animateBarsHide`，并删除已
  无断言的旧控制器导航测试。增量分析 1 个生产文件无问题，50 个受影响测试
  文件 / 318 个测试通过，用例总数由 720 调整为 719。
- 2026-10-31 移除 `DriveState` 转发兼容 API：删除控制器的目录请求、当前位置、
  可见性探针和两个可见性 getter，以及 1 条旧控制器兼容测试；`driveCache`
  因控制器初始化与两个页面测试仍直接使用而保留。增量分析 1 个生产文件无
  问题，49 个受影响测试文件 / 315 个测试通过，用例总数由 719 调整为 718。
- 2026-10-31 移除 `driveCache` 转发 getter：控制器内部和两个页面测试统一
  使用 `drive.cache`，删除旧 `drive_cache.dart` 依赖。增量分析 1 个生产文件
  无问题，48 个受影响测试文件 / 313 个测试通过，用例总数保持 718。
- 2026-10-31 客户端访问测试迁移完成：4 个 AppController 测试子类移除
  `client/publicClient` 覆写和仅服务旧 getter 的 `exposeLegacyClient`；
  fake 客户端仍通过私有字段注入 Riverpod 客户端注册表。全量分析无问题，
  4 个测试文件 / 42 个测试通过，用例总数保持 718。
- 2026-10-31 移除客户端访问兼容 API：删除控制器的 `activeUid`、`client`、
  `clientFor` 和 `publicClient`；内部状态回调与账号资料刷新改为直接读取
  `AccountStore` / `LanzouClientRegistry`。增量分析 1 个生产文件无问题，
  48 个受影响测试文件 / 313 个测试通过，用例总数保持 718。
- 2026-10-31 移除运行时状态兼容 API：删除控制器 `ready`、安全存储重认证和
  系统少动效 getter/setter；`motionReduced` 收为私有计算。运行时测试改为直接
  覆盖 `AppRuntimeState`，外壳测试直接设置 `app.runtimeState.ready`。增量
  分析 1 个生产文件无问题，48 个受影响测试文件 / 313 个测试通过，用例总数
  保持 718。
- 2026-10-31 动态取色默认探测迁入 `ThemeSettingsState`：增加可注入的平台支持
  回调 `enableDynamicColorIfUnset()`，`AppController.init()` 直接调用状态；
  原有 3 条测试改为状态级测试。增量分析 2 个生产文件无问题，49 个受影响测试
  文件 / 317 个测试通过，用例总数保持 718。
- 2026-10-31 生产入口脱离 `AppController.accounts/settings`：启动组合根和
  `main.dart` 改为直接读取 `accountState.store` / `settingsState.store`；
  控制器 getter 暂时保留给测试夹具。增量分析 2 个生产文件无问题，组合根测试
  8 个全部通过，用例总数保持 718。
- 2026-10-31 存储访问测试批次 1 完成：`transfer_dependencies_test` 与两个
  备份夹具改读 `accountState.store` / `settingsState.store`；删除
  `storage_store_providers_test` 中 2 条仅验证控制器 getter 的测试。全量分析
  无问题，4 个测试文件 / 15 个测试通过，用例总数由 718 调整为 716。
- 2026-10-31 存储访问测试批次 2 完成：`backup_page_test`、
  `backup_sections_test`、`login_page_test` 与
  `restore_page_progress_test` 的备份依赖和设置断言改为直接读取状态 store。
  全量分析无问题，4 个测试文件 / 49 个测试通过，用例总数保持 716。
- 2026-10-31 存储访问测试批次 3 完成：`profile_page_test`、
  `settings_layout_test`、`settings_md3e_test` 与 `settings_a11y_test` 的
  账号/设置读取改为状态 store。全量分析无问题，4 个测试文件 / 42 个测试通过，
  用例总数保持 716。
- 2026-10-31 存储访问测试批次 4 完成：`accessibility_test`、
  `permissions_settings_test`、`settings_search_test` 与 `update_prompt_test`
  改为直接读取 `settingsState.store`；`settings_search_test` 与
  `update_prompt_test` 同时移除 `AppController` 测试宿主。全仓测试中的
  `app.accounts/settings` 由 29 行 / 13 个文件降至 23 行 / 9 个文件。全量分析
  无问题，4 个测试文件 / 20 个测试通过，用例总数保持 716。
- 2026-10-31 存储访问测试批次 5 完成：`drive_multi_select_test`、
  `drive_paging_test`、`file_icons_test` 与
  `property_sheet_quick_actions_test` 的账号/设置写入改为直接读取
  `accountState.store` / `settingsState.store`。全仓测试中的
  `app.accounts/settings` 由 23 行 / 9 个文件降至 15 行 / 5 个文件。全量分析
  无问题，4 个测试文件 / 44 个测试通过，用例总数保持 716。
- 2026-10-31 存储访问测试批次 6 完成：`shell_inset_test`、
  `show_cookie_settings_tile_test`、`transfer_retry_test` 与
  `update_page_test` 的账号/设置读取改为直接访问状态 store。全仓测试中的
  `app.accounts/settings` 由 15 行 / 5 个文件降至 1 行 / 1 个文件，仅剩共享
  `appTestTree` helper。全量分析无问题，4 个测试文件 / 31 个测试通过，用例
  总数保持 716。
- 2026-10-31 存储访问测试批次 7 完成：共享
  `update_test_scope_test.dart` 的 `appTestTree` 改为从
  `app.settingsState.store` 注入设置；测试代码中的 `app.accounts/settings`
  已清零。全量分析无问题，1 个测试文件 / 1 个测试通过，用例总数保持 716。
- 2026-10-31 存储访问测试批次 8 完成：`batch_action_bar_inset_test`、
  `login_page_test`、`profile_page_test` 与 `share_folder_paging_test` 中
  7 处 `AppController()..settings` 级联用法改为显式访问
  `settingsState.store`，测试初始化行为不变。全量分析无问题，4 个测试文件 /
  40 个测试通过，用例总数保持 716。
- 2026-10-31 存储访问测试批次 9 完成：`share_folder_top_bar_test` 的
  `AppController()..settings` 改为显式访问 `settingsState.store`。测试代码中
  已无真实 `AppController.accounts/settings` getter 调用。全量分析无问题，
  1 个测试文件 / 6 个测试通过，用例总数保持 716。
- 2026-10-31 移除 `AppController.accounts/settings` 兼容 getter：
  `AppController` 构造、启动、恢复重载、运行时设置同步和账号资料刷新均直接
  读取 `accountState.store` / `settingsState.store`，不再导入对应 store 类型。
  安全存储检查、账号/设置加载、运行时同步、目录缓存绑定和后台刷新的顺序不变。
  增量分析 1 个文件无问题，43 个受影响测试文件 / 298 个测试通过，用例总数保持
  716。
- 2026-10-31 新增 `AppEnvironment`，把导航、账号、设置、运行时、客户端、
  `AccountLogin`、`AccountSession` 和各设置子组的构造从 `AppController` 移出。
  控制器只持有环境并转发同一组实例，启动副作用、监听与恢复流程仍留在控制器。
  新增 1 条环境/控制器实例同一性测试；增量分析 2 个生产文件无问题，44 个测试
  文件 / 299 个测试通过，用例总数由 716 增至 717。
- 2026-10-31 `AppCompositionRoot` 改为直接接收 `AppEnvironment` 与显式的
  `reloadFromStorage` 回调，不再依赖完整 `AppController`。`main()` 仍先执行
  `app.init()`，再把 `app.environment` 和恢复方法交给组合根；所有 Riverpod
  override 继续指向环境中的同一批状态与服务。增量分析 4 个文件无问题，44 个
  测试文件 / 299 个测试通过，用例总数保持 717。
- 2026-10-31 新增 `AppStartup` 编排启动与备份恢复后的状态同步：
  安全存储检查先于账号加载，账号/设置加载后才同步运行时配置，目录缓存绑定后
  再设置 ready；账号资料刷新和动态取色探测保持非阻塞。`AppController.init()` /
  `reloadFromStorage()` 仅委托同一个启动协调器。新增 2 条顺序与非阻塞测试；
  增量分析 2 个生产文件无问题，45 个测试文件 / 301 个测试通过，用例总数由
  717 增至 719。
- 2026-10-31 环境测试树批次 1 完成：`appTestTree` 改为委托新增的
  `appEnvironmentTestTree`；`accessibility_test`、
  `permissions_settings_test` 与 `scroll_extent_stability_test` 直接构造
  `AppEnvironment`，不再创建 `AppController`。全量分析无问题，4 个测试文件 /
  17 个测试通过，用例总数保持 719；测试中的 `AppController` 引用现为
  53 个文件 / 172 处。
- 2026-10-31 环境测试树批次 2 完成：`settings_a11y_test`、
  `settings_layout_test` 与 `settings_md3e_test` 改用
  `AppEnvironment` 测试树；主题切换改监听 `ThemeSettingsState.revision`，
  账号数据变更改由 `AccountState` 通知。合并工作树验证 7 个测试文件 /
  42 个测试通过，用例总数保持 719；测试中的 `AppController` 引用现为
  50 个文件 / 165 处。
- 2026-10-31 环境测试树批次 3 完成：`about_page_test`、
  `licenses_page_test`、`app_bar_tap_to_top_test` 与
  `show_cookie_settings_tile_test` 改用 `AppEnvironment` 直接提供导航或账号
  状态。全量分析无问题，4 个测试文件 / 7 个测试通过，用例总数保持 719；
  测试中的 `AppController` 引用现为 46 个文件 / 156 处。
- 2026-10-31 环境测试树批次 4 完成：`batch_action_bar_inset_test`、
  `bottom_safe_inset_test`、`share_link_dialog_test` 与
  `favorites_page_test` 改用 `AppEnvironment` 提供导航、账号和数据库状态。
  全量分析无问题，4 个测试文件 / 21 个测试通过，用例总数保持 719；测试中的
  `AppController` 引用现为 42 个文件 / 142 处。
- 2026-10-31 环境测试树批次 5 完成：新增
  `buildTransferManagerForEnvironment` 过渡 helper；`transfers_animation_test`、
  `transfers_delete_dialog_test` 与 `transfer_running_count_test` 改用环境和该
  helper 构造传输管理器，旧 `buildTransferManager(AppController)` 暂保留。
  全量分析无问题，4 个测试文件 / 11 个测试通过，用例总数保持 719；测试中的
  `AppController` 引用现为 39 个文件 / 139 处。
- 2026-10-31 环境测试树批次 6 完成：`transfer_retry_test`、
  `download_mark_test`、`empty_state_layout_test` 与 `shell_inset_test` 改用
  `buildTransferManagerForEnvironment` 和 `AppEnvironment`，不再构造完整
  控制器。全量分析无问题，4 个测试文件 / 26 个测试通过，用例总数保持 719；
  测试中的 `AppController` 引用现为 35 个文件 / 120 处。
- 2026-10-31 环境测试树批次 7 完成：`share_folder_paging_test`、
  `share_folder_password_test`、`share_folder_top_bar_test` 与
  `property_sheet_quick_actions_test` 改用 `AppEnvironment`；属性弹窗的
  `_FakeApp` 改为不再继承控制器的普通 fixture。全量分析无问题，4 个测试
  文件 / 42 个测试通过，用例总数保持 719；测试中的 `AppController` 引用现为
  32 个文件 / 105 处。
- 2026-10-31 环境测试树批次 8 完成：`share_file_sheet_test`、
  `share_password_recovery_test`、`drive_multi_select_test` 与
  `drive_paging_test` 改用 `AppEnvironment`；两个 fake app fixture 改为普通
  环境包装器。全量分析无问题，4 个测试文件 / 23 个测试通过，用例总数保持
  719；测试中的 `AppController` 引用现为 28 个文件 / 99 处。
- 2026-10-31 环境测试树批次 9 完成：`file_icons_test`、`drag_drop_test`、
  `login_page_test` 与 `transfer_dependencies_test` 改用 `AppEnvironment`；
  旧传输 helper 暂只为 `transfers_selection_test` 保留。全量分析无问题，
  4 个测试文件 / 40 个测试通过，用例总数保持 719；测试中的 `AppController`
  引用现为 25 个文件 / 86 处。
- 2026-10-31 环境测试树批次 10 完成：`transfers_selection_test` 改用
  `AppEnvironment`，随后删除最后一个旧 `buildTransferManager(AppController)`
  兼容入口，`transfer_dependencies_test` 不再引用控制器。全量分析无问题，
  2 个测试文件 / 26 个测试通过，用例总数保持 719；测试中的 `AppController`
  引用现为 23 个文件 / 72 处。
- 2026-10-31 环境测试树批次 11 完成：新增
  `updateEnvironmentTestTree`；`update_page_test`、`top_bar_reveal_test` 与
  `backup_service_provider_test` 改用 `AppEnvironment`。旧更新测试树暂只为
  `profile_page_test` 保留。全量分析无问题，4 个测试文件 / 20 个测试通过，
  用例总数保持 719；测试中的 `AppController` 引用现为 21 个文件 / 62 处。
- 2026-10-31 环境测试树批次 12 完成：`backup_page_test`、
  `backup_script_import_test`、`backup_sections_test` 与
  `restore_page_progress_test` 改用 `AppEnvironment`；备份重载继续通过临时
  `AppStartup.reloadFromStorage` 保持原有恢复语义。全量分析无问题，4 个测试
  文件 / 40 个测试通过，用例总数保持 719；测试中的 `AppController` 引用现为
  17 个文件 / 42 处。
- 2026-10-31 Profile 环境测试树完成：`profile_page_test` 改用
  `AppEnvironment`，普通测试 fixture 通过 `AppStartup.reloadFromStorage`
  组装备份依赖；随后删除已无调用方的 `appTestTree` / `updateTestTree`
  兼容 helper。相关 2 个测试文件 / 19 个测试通过。
- 2026-10-31 AppController 退役完成：`main.dart` 直接创建
  `AppEnvironment` / `AppStartup`，不再经过兼容门面；`app_environment_test`
  改为验证设置子组与账号服务共享同一实例；删除 `lib/core/app_controller.dart`
  及剩余当前注释。全量分析 0 issue，全量 **719 个测试全部通过**。
- 2026-10-31 测试名称清理：14 个测试文件中的 21 处
  “不依赖 AppController”历史描述改为当前的 Riverpod 状态/客户端行为；
  `test` 目录中的 `AppController` 字样已清零。全量分析无问题，
  14 个受影响测试文件 / 59 个测试通过，用例总数保持 719。
- 2026-10-30 人工复验：Android `NOH AN00` / Android 12 / arm64，debug 覆盖安装
  保留数据；首页、我的、设置页、缓存/自动加载开关、深浅主题、并发/请求间隔和
  Android 下载目录提示正常，进程日志无本轮相关异常。Windows 10 x64 Release
  重新构建运行；导航、设置页、启动页弹窗、主题切换、传输并发、下载目录弹窗
  均正常，运行日志无本轮相关异常。
- 若临时再改 `analysis_options.yaml` 加规则，issue 数会变；先把预期数量记在这里再跑，
  避免和「本次改坏」混淆。
