# 工程地图

用最少读取量定位入口。先看“需求 → 先读文件”，再读对应源码里的注释和测试；
这里只保留跨文件的结构与约束，不维护逐类说明。

## 启动与装配

具体顺序以 [`lib/main.dart`](../lib/main.dart) 为准，职责边界如下：

- `main` 先补做上次未完成的数据清理，再初始化日志和平台服务，构造应用对象并
  调用 `AppStartup.initialize()`。
- `AppEnvironment` 构造并保持应用级状态、存储和服务的实例同一性，不执行启动
  副作用。
- `AppStartup` 加载账号与设置、同步运行时状态、绑定目录、恢复用户启用的本地 MCP
  监听器，并编排启动和恢复后的重载。
- `AppCompositionRoot` 把已初始化对象和显式回调装配为备份服务、传输依赖及
  `ProviderContainer`。生产入口在 `runApp` 前主动创建传输管理器，以保持任务恢复
  和后台服务启停顺序。
- 收藏检测和自动备份只在启动或回到前台且到期时补做；进程退出后不会定时唤醒。
  自动与手动备份共用同一实例和 single-flight。
- 传输、收藏检测和 WebDAV 备份共享唯一的 `dataSync` 前台服务；平台调用串行
  执行并按插件真实状态纠正，服务不随系统粘性重启，任务划除或进程结束后由下次
  启动的任务恢复流程处理中断记录。通用通知展示当前主任务，传输另保留单任务进度；
  Android 15+ 后台累计 `dataSync` 时长并在接近六小时上限时提醒和保护性中断。
- 传输通知按任务串行合并，只保留最新快照并带发送超时；厂商限制后台通知或停止
  前台服务时，存活巡检会恢复服务，回到前台会补发后台期间变化的终态通知。

## 状态归属

- 应用级状态统一由 Riverpod 管理，应用级 provider 不使用 `autoDispose`。
  `TransferManager` 通过 `transferManagerProvider` 提供唯一实例，由容器释放。
- `AccountState` 独占账号存储，`SettingsState` 独占设置存储；两者派生出的只读
  provider 不构成第二份可写数据。账号切换、移除和资料刷新走 `AccountSession`。
- `DriveState` 持有目录缓存、请求和当前位置；`NavigationState` 持有当前页、多选、
  返回处理和高频进度；页面导航配置与主题偏好分别由对应设置状态持有。
- `TransferManager`、更新与收藏检测是各自任务状态的唯一所有者。网络端口、
  存储、通知和平台动作通过构造参数注入，测试可替换窄接口。
- 页面高频变化用 `ValueNotifier` / `ValueListenableBuilder`，低频全局变化用
  Riverpod `select(...)`。已下载标记等派生 UI 只监听所需 revision 或计数。

## UI 外壳

根组件 `LanCloudApp` 组合主题、语言、`AgreementGate`、更新提示和 `RootShell`。
`RootShell` 用 `PageView` 管理首页、网盘、传输和“我的”；小屏在导航栏与 M3E
悬浮栏间选择，宽屏使用 `NavigationRail`。跨页面使用 `Navigator.push`，项目没有
路由库。弹层一律收进返回类型化结果的 `showXxx` 函数。

## 子系统入口

| 位置 | 职责 |
| --- | --- |
| `lib/core/api/` | HTTP 客户端、模型、ACW_SC_V2 与账号客户端注册；协议见 [PROTOCOL.md](PROTOCOL.md) |
| `lib/core/data/` | SQLite、设置、账号和安全存储 |
| `lib/core/transfer/` | 队列、暂停与恢复、可续传下载、保存端口和传输依赖 |
| `lib/core/backup/` | 本地及 WebDAV 备份、加密、分片与恢复依赖 |
| `lib/core/favorites/` | 收藏快照、公开分享探测、互斥任务和进度报告 |
| `lib/core/update/` | 更新状态、更新设置、制品选择和平台交付 |
| `lib/core/mcp/` | 网盘查询、基于写入请求的可逆变更、令牌与监听器生命周期、`mcp_dart` 协议适配；Android 使用同进程专用前台服务保活并按需申请本地网络权限，桌面端保持进程内监听 |
| `lib/core/platform_capabilities.dart` | 产品级静态能力矩阵 |
| `lib/core/platform_support.dart` | ABI、通道和适配器工厂所需的低层平台探测 |
| `lib/ui/lanzou_webview.dart` | `webview_all` 适配、Cookie 顺序、JS 通道和用户脚本 |
| `lib/ui/m3e.dart` | MD3E 控件统一出口与悬浮导航组件 |

## 需求 → 先读文件

下表中的源码路径均相对仓库根目录。

| 需求 | 先读 |
| --- | --- |
| 下载、断点续传、传输队列 | `lib/core/transfer/transfer_manager.dart`、`lib/core/transfer/resumable_downloader.dart`、`lib/core/transfer/transfer_download_port.dart`、`lib/ui/transfers_page.dart` |
| 上传、文件选择、另存为 | `lib/core/file_picker_channel.dart`、`lib/core/system_file_saver.dart`、`lib/core/shared_downloads_storage.dart`、`lib/ui/drop_actions.dart` |
| 同名文件与分页 | `lib/ui/drive_page.dart`、`lib/ui/duplicate_file_sheet.dart`、`lib/core/duplicate_files.dart`、`lib/core/file_name_collation.dart` |
| 登录、鉴权、反爬、内嵌网页 | `lib/core/cookie_auth.dart`、`lib/core/cookie_header.dart`、`lib/core/api/acw_sc_v2.dart`、`lib/ui/login_page.dart`、`lib/ui/web_page.dart`、`lib/ui/lanzou_webview.dart` |
| 分享链接、提取码、分享文件夹 | `lib/core/lanzou_link.dart`、`lib/ui/share_page.dart`、`lib/ui/share_file_sheet.dart`、`lib/ui/share_folder_page.dart` |
| 收藏更新与失效 | `lib/core/favorites/`、`lib/core/favorite_monitor_models.dart`、`lib/core/data/app_db.dart`、`lib/ui/favorites_page.dart` |
| 备份、恢复、WebDAV | `lib/core/backup/`、`lib/ui/backup_page.dart`、`lib/ui/restore_page.dart`、`lib/ui/restore_dialogs.dart` |
| 自动更新与安装 | `lib/core/update/`、`lib/core/apk_installer.dart`、`lib/ui/update_page.dart`、`lib/ui/update_prompt.dart` |
| 设置与本地数据 | `lib/core/data/`、`lib/core/settings_state.dart`、`lib/core/account_state.dart`、`lib/ui/settings_page.dart` |
| 平台差异与系统集成 | `lib/core/platform_capabilities.dart`、`lib/core/platform_support.dart`、`lib/ui/pointer_support.dart`、[PLATFORM_COMPATIBILITY.md](PLATFORM_COMPATIBILITY.md) |
| 主题、动效、无障碍 | `lib/app.dart`、`lib/ui/m3e.dart`、`lib/core/system_motion.dart`、`lib/ui/reduce_motion.dart` |
| 日志与诊断 | `lib/core/app_log.dart`、`lib/core/webview_diagnostics.dart` |
| 本地 MCP 服务 | `lib/core/mcp/mcp_drive_service.dart`、`lib/core/mcp/mcp_drive_write_service.dart`、`lib/core/mcp/mcp_server_controller.dart`、`lib/core/mcp/mcp_dart_host.dart`、`lib/ui/mcp_settings_page.dart`、`lib/ui/mcp_plan_approval_host.dart` |
| 文案与本地化 | `lib/l10n/app_zh.arb`、`lib/l10n/app_en.arb`、`l10n.yaml` |
| 版本与发布 | `tool/bump_version.dart`、[VERSIONING.md](VERSIONING.md)、[CI_RELEASE.md](CI_RELEASE.md) |

## 修改前确认

- 产品能力集中到 `PlatformCapabilities`；平台实现未具备时保持关闭，未知平台
  fail closed。系统权限和硬件可用性仍要运行时探测。
- 高频状态用 `ValueNotifier`，应用级状态用 Riverpod；保持单一可写所有者。
- 依赖路径以真实导入和测试为准：先改一个模块，再用测试锁定行为。
- 版本、组件栈、文案和受保护文件的具体规则见 [AGENTS.md](../AGENTS.md)。
