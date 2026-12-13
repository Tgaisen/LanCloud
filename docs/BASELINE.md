# 回归基线

> 当前快照日期：2026-12-13。
>
> 本文件只记录当前仓库状态；逐次迁移和增量测试历史见
> [BASELINE_HISTORY.md](BASELINE_HISTORY.md)。

## 当前自动化基线

| 命令 | 口径 | 结果 | 耗时 |
| --- | --- | --- | --- |
| `tools\agent.cmd test` | 全量（Windows，Linux Polkit 认证端口与恢复数据开关） | **1143 tests, all passed** | 约 3 min 40 s |
| `tools\agent.cmd test` | 增量（Linux Polkit Dart adapter，18 个测试文件） | **76 tests, all passed** | 约 17 s |
| `tools\agent.cmd test` | 增量（敏感操作类型化调用点，17 个测试文件） | **73 tests, all passed** | 约 20 s |
| `tools\agent.cmd test` | 全量（Windows，Flutter 3.50.3 升级后） | **1130 tests, all passed** | 约 3 min 23 s |
| `tools\agent.cmd test` | 增量（WebView/Cookie 迁移收口，28 个测试文件） | **176 tests, all passed** | 约 24 s |
| `tools\agent.cmd test` | 增量（Linux DEB/RPM 更新识别，31 个测试文件） | **207 tests, all passed** | 约 34 s |
| `tools\agent.cmd test` | 增量（Linux 系统文件打开 adapter，1 个测试文件） | **8 tests, all passed** | 约 13 s |
| `tools\agent.cmd test` | 增量（Linux 桌面拖拽与目录展开，24 个测试文件） | **167 tests, all passed** | 约 27 s |
| `tools\agent.cmd test` | 增量（Linux 本地通知能力，31 个测试文件） | **195 tests, all passed** | 约 26 s |
| `tools\agent.cmd test` | 增量（XDG 数据目录与桌面清理入口，9 个测试文件） | **73 tests, all passed** | 约 12 s |
| `tools\agent.cmd test` | 增量（Linux Cookie 验证降级，7 个测试文件） | **25 tests, all passed** | 约 6 s |
| `tools\agent.cmd test` | 增量（Linux 文件分享定位复用，1 个测试文件） | **6 tests, all passed** | 约 9 s |
| `tools\agent.cmd test` | 增量（Linux URL 收件与原生通道握手，1 个测试文件） | **3 tests, all passed** | 约 11 s |
| `tools\agent.cmd test` | 增量（桌面日志目录与清理共用解析器，6 个测试文件） | **36 tests, all passed** | 约 18 s |
| `tools\agent.cmd test` | 增量（Linux 默认与自定义下载目录，2 个测试文件） | **10 tests, all passed** | 约 10 s |
| `tools\agent.cmd test` | 增量（Linux 下载文件名与路径安全，4 个测试文件） | **26 tests, all passed** | 约 15 s |
| `tools\agent.cmd test` | 增量（Linux 取消下载与断点清理，1 个测试文件） | **3 tests, all passed** | 约 8 s |
| `tools\agent.cmd test` | 增量（Linux 安全存储异常与 Secret Service 守卫，21 个测试文件） | **144 tests, all passed** | 约 29 s |
| `tools\agent.cmd test` | 增量（Linux 本地备份与 WebDAV 组合回归，4 个测试文件） | **23 tests, all passed** | 约 51 s |
| `tools\agent.cmd format` | Linux Polkit 认证端口 | 428 files，0 changed | 约 3 s |
| `tools\agent.cmd analyze` | 增量（Linux Polkit 认证与恢复数据开关，10 个 Dart 文件） | No issues found | 约 8 s |
| `tools\agent.cmd format` | WebView/Cookie 迁移 | 423 files，0 changed | 约 6 s |
| `tools\agent.cmd analyze` | 全量 | No issues found | 约 15–22 s |
| `tools\agent.cmd analyze` | 增量（移动端个人中心 WebView 兼容层，3 个 Dart 文件） | No issues found | 约 8 s |
| `tools\agent.cmd analyze` | 增量（顶部切页与右窗格动效，2 个 Dart 文件） | No issues found | 约 19 s |
| `tools\agent.cmd analyze` | 增量（数据清理与迁移，10 个 Dart 文件） | No issues found | 约 19 s |
| `tools\agent.cmd test` | 全量（Windows，含 Golden；新增三例前） | **1108 tests, all passed** | 约 3 min 21 s |
| `tools\agent.cmd test` | 增量（移动端个人中心 WebView 兼容层，8 个测试文件） | **39 tests, all passed** | 约 17 s |
| `tools\agent.cmd test` | 增量（网盘返回缓存动画，`drive_paging_test`） | **15 tests, all passed** | 约 19 s |
| `tools\agent.cmd test` | 增量（大屏分享正文裁剪，`share_folder_top_bar_test`） | **7 tests, all passed** | 约 12 s |
| `tools\agent.cmd test` | 增量（传输页 Fade Through，8 个测试文件） | **67 tests, all passed** | 约 26 s |
| `tools\agent.cmd test` | 增量（顶部切页与右窗格动效，17 个测试文件） | **71 tests, all passed** | 约 23 s |
| `tools\agent.cmd test` | 增量（Golden，2 个测试文件） | **4 tests, all passed** | 约 13 s |
| `tools\agent.cmd test` | 增量（测试基座与拆分文件，41 个测试文件） | **339 tests, all passed** | 约 1 min 8 s |
| `tools\agent.cmd test` | 增量（file_picker 目录 URI，1 个测试文件） | **4 tests, all passed** | 约 9 s |
| `tools\agent.cmd coverage` | 全量（Windows，含 Golden；WebView 迁移后） | **1113 tests, all passed**；生产代码行覆盖 80.2% | 约 4 min 54 s |
| `tools\agent.cmd integration-test windows` | Windows；新增 WebView2 + Cookie smoke，Android-only 用例跳过 | **4 tests passed, 5 skipped** | 缓存构建约 1 min 53 s |
| `tools\agent.cmd integration-test emulator-5554` | Android 17 / API 37，逐文件验证 | `app_smoke` 2/2、备份 1/1、Android 原生 5/5 | 构建约 2–4 min |
| `tools\agent.cmd format` | 移动端个人中心 WebView 兼容层 | 420 files，0 changed | 约 3 s |
| `tools\agent.cmd build-android` | debug，拆分 ABI | `app-<abi>-debug.apk` | 首次构建约 5 min 46 s |
| `tools\agent.cmd build-android` | debug，拆分 ABI；`webview_all` 迁移后 | `app-<abi>-debug.apk` | 约 6 min 33 s |
| `tools\agent.cmd build-android` | debug；移除 Android SDK 预热后的二次增量构建 | `app-<abi>-debug.apk` | 约 3 min 32 s |
| `tools\agent.cmd build-windows` | debug；`webview_all` 迁移后 | `lancloud.exe` | 约 3 min 10 s |
| `tools\agent.cmd build-android --release --universal` | release，含插件注册兼容步骤 | `app-release.apk`（74.8 MB） | 约 4 min 17 s |

当前分析结果为 0 issue 是硬基线。出现红灯时，先判断是否为本次改动引入；
不要把增量结果当成全量结论。本次 Flutter 3.50.3 升级涉及的 4 个 Dart 文件
增量分析通过；最近一次全量分析基线来自 Flutter 3.50.0，仍为 No issues found。

普通测试用例总数为 1143，包含 4 项 Windows golden 测试；本轮净增 6 个
Linux Polkit / 敏感认证端口用例并重跑全量。另有 4 项 Windows integration
smoke，独立通过且不计入 1143。既有基线包含降级数据库幂等迁移、
Windows 数据目录入口、全量数据清理、传输取消与启动补清理覆盖；
此前相比 `ff3ea87` 的 1061 项增加了目录与拖拽、Golden、
首次启动 integration 等覆盖；
组件测试；Batch 8B–10 均通过各自受影响测试。
平台能力矩阵覆盖
Android、Windows、iOS、macOS、Linux 与未知 TargetPlatform 的 fail-closed
行为，以及动态色来源、更新产物、只读 const 能力和 Riverpod 测试覆盖。设置页、
网盘添加菜单、普通文件选择、系统另存为、二维码来源与分享收件箱已改为按具体
能力执行，默认下载目录、传输 SAF 路由、启动系统栏与前台任务也按能力矩阵选择，
系统分享已收敛为 Android 原生、桌面降级与 unsupported gateway，权限与系统设置
通道已收敛为可注入 transport 并按能力 fail closed，更新检查与下载产物已由
`UpdateArtifact` 和 adapter 统一解析，本地通知初始化与权限入口由
`supportsLocalNotifications` 门控，常驻进度通知另由
`supportsPersistentProgressNotifications` 控制，Windows 进度设置和上报均隐藏；
应用缓存清理由私有临时目录与 SAF 能力选择，设备信息分支统一走
`PlatformSupport`。
WebView 登录 UA 由 `usesMobileWebUserAgent` 决定，动态色插件探测由
`DynamicColorSource` 选择；全局滚动条和自适应菜单改由运行时鼠标信号控制。
收藏与传输分栏标题改由实际宽度决定，文件分享入口按原生分享、桌面定位和
unsupported 三态显示；外部网页与文件打开动作已收敛到可注入 gateway/adapter。
全量覆盖
收藏分栏高度稳定、批量消除更新标志、分享目录分页取消后保留当前页面与已加载
内容，同时保留 WebDAV 自动备份互斥和补检覆盖。
测试入口在受影响文件超过 60 个时自动回退全量，避免 Windows 命令行长度上限导致
测试尚未启动就报错。

## 规模

| 指标 | 当前值 |
| --- | ---: |
| `lib` Dart 文件 | 178 |
| `lib` 总行数 | 67,953 |
| `test` 测试文件 | 234 个 `*_test.dart` + 7 个 `test/support/*.dart` |
| `test` 总行数 | 44,147 |
| `test` 用例数 | 1135 |
| `integration_test` 文件 / 用例 | 3 / 9（Windows 4 项 + Android 原生 5 项） |
| `lib/ui` 平铺文件 | 68 |
| `lib/core` | 65 个平铺文件 + 6 个子系统目录 |
| 文案（`app_zh.arb`） | 1,830 行 |

## 工具链与依赖

- Flutter `3.50.3` stable / Dart `3.14.3` / DevTools `2.61.0`。
- `flutter_riverpod: ^3.5.0`。
- `webview_all: 1.5.5`，替换 `flutter_inappwebview`；Linux 使用 WebKitGTK 4.1。
- `animations: ^3.0.0`（Flutter 官方包，用于顶部导航 Fade Through 与右窗格 Shared Axis）。
- `integration_test` 作为 Flutter SDK 开发依赖接入；未引入第三方测试框架。
- `provider` 依赖和 `ChangeNotifierProvider` 已移除。
- `AppController` 已删除；应用级对象由 `AppEnvironment` 组装，
  `AppStartup` 编排启动与备份恢复后的状态同步。
- 应用级 provider 不使用 `autoDispose`；高频滚动、动画和传输进度继续使用
  `ValueNotifier` / `ValueListenableBuilder`。

## 测试安全网

- 当前用例总数为 1135；最近一次 Windows 全量 1130 项全部通过，新增的
  Linux URL 收件与桌面日志目录测试均已通过增量验证；
  平台能力矩阵与 UI、
  扫码、分享、文件、下载、启动、系统分享、系统设置、更新交付、本地通知门控
  通知设置可见性、缓存清理、设备信息分支、WebView 登录 UA、动态色来源路由
  鼠标滚动条、自适应菜单、分栏宽度及文件分享入口语义已由全量测试覆盖；
  项目已有 4 个 Windows golden test、4 个 Windows integration smoke，以及
  5 个 Android-only 原生插件 smoke。
- Golden 覆盖 `SectionHeader` 与 `EmptyHint` 的明暗主题，固定 DPR 1 和中文
  locale；当前基准图在 Windows 生成，其他平台跳过，避免字体与光栅差异造成
  跨平台误报。
- 更新 golden 基准图使用 `tools\agent.cmd golden-update`；普通
  `tools\agent.cmd test` 仍负责校验 golden。
- `tools\agent.cmd integration-test` 无参数时在 `windows` 设备运行
  `integration_test`；其他平台或 Android 设备可在命令后显式指定设备 ID。
- `tools\agent.cmd coverage` 默认跑全量并写入 `coverage/lcov.info`；该目录
  已被 `.gitignore` 排除，不会进入提交。
- Integration smoke 使用 `AppEnvironment` 和现有测试宿主，不运行生产
  `main()`；数据库目录强制指向用例创建的临时目录并在结束时清理。
- 最近一次覆盖率审计排除生成的 `app_localizations*.dart` 后，生产代码行覆盖
  为 80.2%。该结果只作诊断，不作为硬门禁。
- Android 17 / API 37 模拟器上，`app_smoke_test.dart` 2 项、
  `backup_roundtrip_test.dart` 1 项和 `android_native_smoke_test.dart` 5 项
  分别通过；目录级一次运行曾因模拟器掉线和 Gradle daemon 退出未完成，
  不视为应用断言失败。
- Android 原生 smoke 覆盖真实 WebView 插件加载、本地通知 channel 初始化、
  安装/电池优化权限状态读取、公共 Downloads 写入/删除，以及前台服务按
  reason 启停；不依赖外部网络或系统权限弹窗。
- CI 的 Windows 测试任务在 PR 和 `main` push 中同时校验 golden 并运行
  integration smoke；Ubuntu 单元测试任务不执行 Windows golden 像素比较。
- `tools\agent.cmd analyze|test` 默认走增量；全量结果必须按上表单独记录。
- 增量推断出超过 60 个测试文件时，`agent.cmd test` 自动回退全量。
- 共享测试基座位于 `test/support/`；修改其中的 helper 时，选择器会带上
  所有导入该 helper 的测试文件，避免只运行非测试 helper 本身。
- `transfers_selection_test.dart` 与 `property_sheet_quick_actions_test.dart`
  已按功能拆分；用例总数不变，但单文件范围更大程度地对齐页面行为。
- `tools\agent.cmd` 已内置 `--no-pub`；需要安装依赖时使用 `agent.cmd pub-get`。
  Android release 的唯一例外是构建前执行
  `flutter build apk --config-only --release`，用于刷新 dev dependency 的 release
  插件注册；实际 APK 构建仍使用 `--no-pub`。

## 构建与安装快照

- Android：Flutter 3.50.3 下 debug 三 ABI、profile APK（105.4 MB）和 release
  APK（75.4 MB）构建成功。debug 包名均为 `com.lancloud.lancloud.debug`，
  versionCode 分别为 armeabi-v7a `260104999`、arm64-v8a `260107999`、
  x86_64 `260108999`；profile 包名为 `com.lancloud.lancloud.profile`，
  release 包名为 `com.lancloud.lancloud`。此前 3.47.9 下已在
  `NOH AN00`（Android 12 / API 31 / arm64）覆盖安装成功，保留应用数据。
- Android arm64 release / profile / debug 三档在 3.47.9 下均构建成功；
  3.50.3 的 profile / universal release 已本地补跑，拆 ABI release 仍由 CI 覆盖。
- Windows：x64 Release 构建成功，已启动 `lancloud.exe` 验证进程可正常运行。
- Flutter 3.50.3 下 Windows Debug 构建成功；Windows integration smoke
  `4 passed / 5 skipped`，跳过项均为 Android-only 用例。
- Windows 日志路径已切换为 `%LOCALAPPDATA%\LanCloud\logs`；Debug 构建后启动
  smoke 确认原生 runner 与 Dart 同时写入该目录下的 `lancloud.log`。
- Windows Debug 在 `webview_all 1.5.5` 迁移后构建成功；Windows integration
  smoke 已实际初始化 WebView2，并通过本地 HTTP 服务验证 Cookie 先写入再导航。
- Windows x64 release / profile / debug 三档均构建成功；文件描述、产品名与
  构建类型图标已通过 EXE 产物核对。
- Linux x64 Release 在 WSL2 / Ubuntu 26.04 下构建成功，并通过 WSLg 启动冒烟；
  用户另在 Ubuntu 真机确认应用可启动且多数常规功能可用。该结果仍属初步
  smoke；Linux 现以 DEB/RPM Preview 发布，但不属于正式产品验收范围。
- Linux DEB/RPM 安装生命周期已在隔离 WSL2 完成：Ubuntu 26.04.1 上从合成
  `26.1.0-0` 升级到真实 `26.1.0-1`；Fedora 44 上安装 `26.1.0-1.fc43` 后，
  用 `rpmrebuild` 生成仅用于测试的 `26.1.0-2.fc44` 并完成升级。两者均在
  Xvfb/DBus 会话中保持运行 15 秒（timeout 退出码 `124`），升级与卸载后
  用户数据和外部下载标记保留；卸载后应用文件移除。该结果是无桌面 WSL2
  包生命周期验证，不替代真实桌面环境最终回归。
- Linux Release 接入复用 `.github/workflows/linux-ci.yml`：Ubuntu 构建并安装
  DEB、Fedora 43 容器构建并安装 RPM，两边都要求真实安装后应用在
  Xvfb/DBus 中保持运行 15 秒（退出码 `124`）。Release job 只有同时拿到
  三个 APK、Windows ZIP、DEB 和 RPM 才创建 tag，并自动追加
  `## Linux Preview` 发布说明。应用内更新读取 `/etc/os-release` 选择
  Ubuntu/Debian DEB 或 Fedora RPM，未知发行版与缺失资产回退 Release 页面。
- 本次 Release 接入批次已补跑 Windows Debug、Android 三 ABI Debug 和
  Ubuntu 26.04.1 Linux x64 Release；新 DEB 生成后安装到隔离 Ubuntu WSL，
  desktop/图标校验通过，启动保持运行至 15 秒 timeout（退出码 `124`），
  卸载后应用文件移除且用户数据保留。
- Linux 系统文件打开 adapter 已在 Ubuntu 26.04.1 / GNOME / Wayland 真机上
  用 Flutter 3.50.3 完成 x64 Release 构建，并保持运行 6 秒通过启动 smoke；
  `system_open` 的 8 项测试在 Windows 与 Ubuntu 均全部通过。
- Linux 单实例已在 Ubuntu 26.04.1 / GNOME / Wayland 真机完成双启动 smoke：
  首实例保持运行，第二次启动返回 0 且进程数仍为 1；D-Bus 捕获到
  `org.gtk.Application.Activate`，运行中 SQLite `PRAGMA quick_check` 返回 `ok`。
  用户另已目视确认重复启动会显示“已就绪”提示，不会创建新窗口。
- Linux 系统另存为已在 Ubuntu 真机通过 `org.freedesktop.portal.FileChooser`
  完成日志导出；保存文件 6404 字节、69 行，内容包含真实启动与 WebView 日志，
  多次保存结果 SHA-256 一致。
- Linux 桌面拖拽已在 Ubuntu 真机完成普通文件与目录验收：单文件拖入得到 1 个
  文件，目录拖入递归展开为 2 个文件，全部上传成功；Linux 拖拽文本仍保持关闭。
- Linux 本地通知已通过真实 D-Bus 冒烟：`NotificationService` 初始化成功，
  `org.freedesktop.Notifications.Notify` 收到带“打开”动作、无声音的终态通知；
  常驻进度通知仍关闭。
- Linux 清除数据弹窗已显示“数据目录”和“危险区”，并隐藏 Windows 注册表项；
  应用数据目录实际打开 `~/.local/share/com.lancloud.lancloud`；日志目录优先
  `/var/log/lancloud`，普通用户不可写时回退 XDG state 下的 `lancloud/logs`。
  补删标记优先放在用户私有的 `XDG_RUNTIME_DIR`，避免共享 `/tmp` 名称碰撞。
  真实“删除所有数据”已执行：
  应用退出，应用数据目录、数据库、偏好与自有日志全部删除，补删标记已清理；
  冷启动回到首次协议页，外部下载文件保持不变。
- Linux DEB/RPM 通过三个专用 Polkit action 提供 `auth_self` 系统认证：
  Cookie 查看、敏感凭据导出和凭据恢复各自独立。`CookieAuth` 通过
  `SensitiveActionAuthenticator` 选择后端；策略、D-Bus 会话或认证代理缺失时
  仍返回 `unavailable` 并保持敏感功能 fail closed。
- Linux 文件分享的桌面定位已复用 `SystemOpenAdapter`；真机分享已下载文件时，
  文件管理器实际收到 `~/下载/LanCloud`。
- Linux 默认下载目录已确认为 `/home/potato/下载/LanCloud`；自定义目录选择、
  持久化和实际下载均通过真机验证，`bp.xml.zip` 成功保存到所选目录。
- Linux 下载文件名已做 basename 收敛，`../` 不能越出下载目录；中文、空格、
  多扩展名和重名生成 `name(1).ext` 均有专项测试，取消下载继续由现有传输/页面
  测试覆盖。
- Linux 固定目录运行中取消下载已验证：任务移除、`.part` 断点文件删除，
  不残留最终文件；分享页取消入口与传输管理器清理均有测试。
- Linux 文件打开/定位已用真实 adapter smoke 覆盖 TXT、PDF、PNG、ZIP 和目录，
  全部成功拉起关联程序/文件管理器；无关联二进制返回 `noAssociatedApp`。
  launcher 最多等待 3 秒，避免 LibreOffice 等前台应用阻塞打开操作。
- Linux WebView 已用真实账号完成网页登录、Cookie 捕获和账号落盘；桌面/移动端
  个人中心均加载成功。中文昵称“用户名”通过输入法修改并保存，冷启动后账号和
  昵称仍存在，二次打开个人中心仍能自动回写 Cookie 并完成 100% 加载。
- Linux Secret Service 正常时账号与 WebDAV 安全存储继续工作；隔离 D-Bus
  session 缺失 `org.freedesktop.secrets` 时，会先得到受控
  `SecretServiceUnavailable`，应用保持运行并显示通用安全存储提示，不再触发
  原生插件 abort。
- Linux 非敏感本地备份已在真机导出：格式 3，包含收藏、快速访问、最近使用和
  设置；`includeCookies=false`，不含账号、Cookie、WebDAV 密码或敏感设置。
  本地恢复与 WebDAV single-flight/失败冷却由自动化测试覆盖。
- 以上只证明构建与安装链路正常；登录、分享解析、后台传输、备份恢复、返回手势、
  Windows 拖放等人工功能验收仍需单独记录。

## 已知偏差与风险

- 首个 golden 使用 Flutter 测试默认 Ahem 字体，图中的文字会显示为方块；
  当前覆盖布局、尺寸、间距与颜色，不覆盖真实字形。若后续需要文字级视觉回归，
  应单独评估统一测试字体及其许可证。
- Integration smoke 当前覆盖 `RootShell` 主标签切换、首次启动条款门到
  RootShell / 登录页、Windows WebView2 初始化，以及收藏夹的本地备份导出与恢复
  round-trip；尚未覆盖
  生产 `main()` 启动、真实账号网络请求、通知、前台服务、WebDAV 或文件选择
  等原生链路。
- Android-only smoke 当前覆盖 WebView、通知 channel、权限状态、MediaStore
  Downloads 和前台服务；SAF 目录选择器、运行时授权弹窗和深链仍需后续设备级
  UI 编排。
- 上述设备 UI 流程已保留为
  [DEVICE_ACCEPTANCE.md](DEVICE_ACCEPTANCE.md) 人工验收清单；发布 Android
  版本前应完成并记录，不计入自动化用例数。
- 覆盖率低值主要集中在 `web_page` / `web_login_page`、`main`、
  `device_info` 和通知等 WebView / 原生通道适配层；这些路径仍依赖设备级
  Android 测试或人工验收，不能只看行覆盖数字判断风险。
- Android 构建仍对 `desktop_drop`、`m3e_core` 报 Kotlin Gradle Plugin（KGP）
  未来兼容警告；当前不影响构建，后续插件升级时需要处理。
- Flutter 3.50.3 的 `--no-pub` release 构建仍会排除 `integration_test` 原生模块，
  却保留开发态插件注册（上游 issue #169336 / #163774）。当前在 CI、Agent 和发布
  脚本中先执行不带 `--no-pub` 的 `build apk --config-only --release`，再执行
  `--no-pub` 实际构建。3.50.3 下已验证生成注册代码不含 `integration_test`；
  上游修复后应移除该兼容步骤。
- `webview_all_windows` 与 `local_auth_windows` 的 C++/WinRT 依赖仍会触发
  MSVC STL1011；当前在 Windows CMake 中定义
  `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`，上游移除旧头后应删除。
- Android debug 三 ABI 已构建成功；本次没有在连接设备上重跑 Android 原生
  WebView smoke，以避免覆盖设备现有应用数据。
- Linux Preview 已有初步真机反馈，但尚未建立完整正式验收。文件打开/定位已拆为 macOS
  `open` 与 Linux `LinuxSystemOpenAdapter`，Linux 优先 `xdg-open` 并回退
  `gio open`，单元测试已覆盖命令、文件缺失、无关联程序与定位目录；真实 UI
  打开/定位仍待人工验收。Linux runner 已启用 `GtkApplication` 唯一性，并在
  重复启动时呈现已有窗口；用户已确认不会创建新窗口，更完整的并发数据场景
  仍待人工验收。Linux 另存为、文件/目录拖放和终态通知已通过真机验证；
  `local_auth` 没有 Linux 实现；Linux 改由原生 `polkit-gobject-1` 通道处理
  显示 Cookie、敏感导出和凭据恢复。Ubuntu Release 构建、`ldd` 动态链接、
  DEB 策略文件布局和 headless 启动已通过；用户已确认真实 GNOME 密码弹窗的
  查看 Cookie / 敏感备份成功、取消和密码错误路径。凭据恢复、无代理路径和
  Fedora/KDE 认证代理仍待补测。
  清除数据入口、目录打开、真实全量删除、默认下载和自定义下载目录已通过真机
  验证；这些仍不应因为“常规功能初步可用”提前视为正式产品验收。Linux CI
  已包含 DEB/RPM 安装和启动硬门槛，但 RPM 物理机、原生分享面板、真实 WebDAV、
  keyring 锁定和 WebView 长边界仍需后续补测。人工验收清单见
  [LINUX_ACCEPTANCE.md](LINUX_ACCEPTANCE.md)。
- Windows OverlayPortal/UIA 上游间歇风险继续观察，不误判为业务回归。
- 日志清理已增加 Windows 临时目录有界重试，清理用例也会等待目录可见性与
  新文件重建；分享密码恢复测试的真实 sqlite 等待上限已从 5 秒调整为 30 秒。
  当前全量通过，后续继续观察较慢 CI 环境。
- 收藏文件夹自动检测只在应用启动或回到前台且到期时执行；应用进程被系统
  结束后不会定时唤醒，Windows 关闭窗口后同样停止。检测期间的进度通知与
  前台服务只用于本轮临时后台保活。
- 2026-11-21 自适应菜单批次的全量测试耗时 4 min 42 s、对应增量耗时
  2 min 29 s，明显高于相邻批次且无测试失败；后续继续观察是否为临时系统负载
  或测试并行度变化。
- WebDAV 自动备份同样只在应用启动或回到前台且到期时补做；应用被系统结束
  后不会定时唤醒。自动与手动备份共用 single-flight，失败后冷却一小时再补试。
- 开发环境 Flutter `3.50.3`，`pubspec.lock` 已记录 Dart `3.14.0` 约束与相同
  Flutter SDK 注记。
- 当前 Windows PowerShell 下 `tools\agent.cmd integration-test` 无参调用会把空设备
  传给 `-d`；显式使用 `tools\agent.cmd integration-test windows` 可正常运行，
  该脚本参数问题应独立修复。

## 维护约定

- 让全量用例数、分析结果或主要规模发生变化时，更新本文件。
- 只记录当前有效基线；逐次迁移细节追加到 `BASELINE_HISTORY.md`。
- 数字必须标明全量 / 增量口径，两者不可混写。
