# 平台功能与适配差异

> 文档状态：当前仓库实现快照，不是对未适配平台的功能承诺。
>
> 核验日期：2026-12-13。
>
> 产品范围：Android、Windows 为当前交付平台；HarmonyOS NEXT 尚未接入；
> iOS 仅保留平台目录；Linux 以 DEB/RPM Preview 发布但尚未完成正式验收；
> macOS 没有平台工程。

本文基于仓库中的 Dart 平台分支、Android/Windows/iOS/Linux 工程、插件注册、
CI 与发布脚本整理。**“已接入”表示代码和平台配置存在，不等于已完成对应系统的
逐项人工验收。** Android、Windows 的构建状态见
[BASELINE.md](./BASELINE.md)，功能级人工验收仍需另行记录。

Dart 侧可先实施的拆分、能力开关和分批改造计划见
[DART_PLATFORM_ADAPTER_ROADMAP.md](./DART_PLATFORM_ADAPTER_ROADMAP.md)。
当前分支、已提交范围、最终例外和后续维护规则也统一记录在该路线图中。

## 1. 先说结论

- 业务、网络、模型、状态管理、本地化、备份格式和绝大部分 UI 都在共享 Dart
  代码中，新平台的主要工作是补齐系统能力，不是重写产品。
- Android 与 Windows 已经形成可构建、可发布的交付链。两者最大的差异集中在
  文件选择/保存、系统分享、深链、后台保活、通知和更新方式。
- 产品级静态能力已集中在 `PlatformCapabilities`，未知平台 fail closed；
  Android ABI 等底层探测仍由 `PlatformSupport` 负责。
  当前仍剩 10 个 Dart 文件、16 处分支 getter，均为低层实现或 adapter factory
  例外，不再以“清零引用”为验收目标。
- HarmonyOS NEXT 当前没有 `ohos/` 工程，不能把“Dart 代码可复用”理解为
  “已经支持”。依赖替换、原生通道、HAP 签名和发布流程仍按
  [OHOS_ADAPTATION.md](./OHOS_ADAPTATION.md) 的草案执行。
- iOS 目录是 Flutter 平台壳，部署目标为 iOS 15；共享 UI、普通 `file_picker`
  选择/保存、默认下载目录和主要静态能力门控已经接线，但仍没有 Swift 自定义
  通道、分享扩展、深链声明、Darwin 通知初始化和发布链路，不能直接视为可用版本。
- Linux 目录是 Flutter 平台壳，WebView 使用 WebKitGTK 4.1。用户在 Ubuntu
  真机上确认应用可以启动且多数常规功能可用；DEB/RPM 已作为 Preview 进入
  GitHub Release，但该反馈不替代系统化验收。
- macOS 没有 `macos/` 工程。`PlatformSupport.isDesktop` 虽然包含 macOS，
  只表示部分共享代码会走桌面分支，并不表示 macOS 已适配。
- 收藏自动检测、WebDAV 自动备份都只在应用启动或回到前台且到期时补做；进程被
  系统结束后不会定时唤醒。这一点与平台无关，后续平台不应承诺“后台常驻定时”。

## 2. 标记口径

| 标记 | 含义 |
| --- | --- |
| ✅ 已接入 | 有共享代码、平台实现/插件注册和对应配置；Android/Windows 继续以构建基线为准 |
| ◐ 待补齐 | 平台工程或插件能力存在，但缺少关键原生实现、权限配置、初始化或验收 |
| ○ 未实现 | 当前平台明确没有该能力，或已有目标但代码路径不成立 |
| — 未适配 | 没有平台工程或不在当前产品范围；共享代码可能仍可复用 |
| N/A | 该系统不存在对应概念，或桌面进程模型使该能力不适用 |

“未知”只用于确实无法从仓库判断的外部行为。当前仓库中，鸿蒙、iOS、Linux、macOS
的大多数答案可以由“是否已有平台实现”直接判断，因此本文不再用“未知”代替
“未适配”或“待补齐”。

## 3. 当前平台基线

| 项目 | Android | Windows | HarmonyOS NEXT | iOS | Linux | macOS |
| --- | --- | --- | --- | --- | --- | --- |
| 当前产品支持 | ✅ 是 | ✅ 是 | — 否，技术验证暂缓 | — 否，仅保留目录 | ◐ Preview | — 否 |
| 平台工程 | ✅ `android/` | ✅ `windows/` | — 无 `ohos/` | ◐ `ios/` Flutter 壳 | ✅ `linux/` Flutter 壳 | — 无 `macos/` |
| 构建与发布 CI | ✅ APK 构建/发布 | ✅ x64 便携版构建/发布 | ○ 未接入 | ○ 未接入 | ✅ DEB/RPM Preview 构建/发布 | — 未接入 |
| 当前产物 | arm64-v8a、armeabi-v7a、x86_64 APK | x64 portable ZIP | — | ○ 无 | amd64 DEB、x86_64 RPM | — 无 |
| 运行要求 | Android 7+，targetSdk 37 | Windows 10 1809+；网页功能需要 WebView2 | 按 OHOS 文档为 API 26 方案草案 | iOS 15+ 工程配置，未验收 | x86_64；Ubuntu 24.04+/Debian 13+ 或 Fedora 43/44 | — |
| 人工功能验收 | ◐ 仅部分记录 | ◐ 构建/启动冒烟为主 | — | ○ 无 | ◐ Ubuntu 真机初步 smoke；包生命周期已验证 | — |

## 4. 功能矩阵

### 4.1 共享能力与数据基础

| 功能 | Android | Windows | Linux | HarmonyOS NEXT | iOS | macOS |
| --- | --- | --- | --- | --- | --- | --- |
| 业务/UI/状态/本地化 | ✅ | ✅ | ◐ Ubuntu 真机初步可用 | — 高复用，需接入平台工程 | ◐ 共享代码可复用，待构建验收 | — 高复用，无工程 |
| 网络、账号、收藏、备份格式 | ✅ | ✅ | ✅ 账号、收藏和非敏感本地备份已真机验证 | — 协议层可复用 | ◐ 协议层可复用 | — 协议层可复用 |
| SQLite 数据库 | ✅ `sqflite` 原生实现 | ✅ `sqflite_common_ffi` | ◐ `sqflite_common_ffi`；真机待专项验收 | — 需 OHOS 适配实现 | ◐ `sqflite_darwin` 路径存在，未验收 | — 可走 FFI，无工程 |
| 系统安全存储 | ✅ Android Keystore 路径 | ✅ Windows 加密存储路径 | ✅ Linux libsecret 路径；正常/缺失 Secret Service 均受控，锁定错误映射已覆盖 | — 需替换为 OHOS 安全存储插件 | ◐ Keychain 插件路径存在，未验收 | — 插件声明支持，无工程 |
| 网页登录与 Cookie 读取 | ✅ 系统 WebView | ✅ WebView2 | ✅ webview_all + WebKitGTK；真实账号登录、Cookie 落盘与冷启动恢复通过 | — WebView 适配是 P0 | ◐ WKWebView 插件路径存在，未验收 | — 插件声明支持，无工程 |
| 自适应导航/大屏双栏 | ✅ | ✅ | ✅ 共享布局与鼠标适配 | — 共享 UI 可复用 | ◐ 共享 UI 可复用 | — 共享 UI 可复用 |
| 无障碍语义与少动效 | ✅ 额外读取 Android 动画缩放/读屏状态 | ✅ 使用 Flutter 系统信号 | ◐ Flutter 系统信号；桌面读屏待验收 | — 待接入系统信号 | ◐ 共享信号路径，待验收 | — 未适配 |
| 局域网 WebDAV | ✅ API 37 需运行时本地网络权限 | ✅ | ◐ 无额外运行时权限；同步、失败冷却与自动备份由自动化覆盖，真实服务器待验收 | — 需网络权限适配 | ○ Info.plist 尚无本地网络用途声明 | — 无工程 |

### 4.2 主题、窗口与导航

| 功能 | Android | Windows | Linux | HarmonyOS NEXT | iOS | macOS |
| --- | --- | --- | --- | --- | --- | --- |
| 动态主题色 | ✅ 系统取色；不支持时回退固定主题色 | ✅ 跟随系统强调色 | ✅ 跟随系统强调色；XDG Portal 优先，GTK 主题色回退 | — 建议首版降级为固定主题色 | ○ 当前取色插件无 iOS 实现 | ○ 插件支持 macOS，但现有代码主动禁用非 Windows 桌面动态色 |
| 明暗主题跟随系统 | ✅ | ✅ | ✅ `ThemeMode.system` | ◐ 共享 `ThemeMode.system` 可复用 | ◐ 共享实现，待验收 | — 无工程 |
| OLED 纯黑深色 | ✅ | ✅ | ✅ 共享实现 | ◐ 共享实现可复用 | ◐ 共享实现可复用 | — 无工程 |
| 窗口边框/标题栏跟随应用主题 | N/A | ✅ DWM 深色边框同步 | ○ 使用桌面原生标题栏，未同步主题 | — | N/A | — 未适配 |
| 默认窗口尺寸与最小尺寸 | N/A | ✅ `856×620`，最小客户区 `425×445` | ✅ `856×620`，最小 `425×445`，默认尺寸不超过工作区 | — | N/A | — 未验证 |
| 启动屏幕 | ✅ Android 12+ SplashScreen API，低版本启动窗口 | ○ 无专用启动图；窗口隐藏到 Flutter 首帧 | ○ 无专用启动图 | — | ◐ 默认 Flutter LaunchScreen 存在，未产品化验收 | — 无工程 |
| 系统栏 / edge-to-edge | ✅ | N/A | N/A | — 需安全区与系统栏适配 | ○ 能力关闭；共享安全区布局可复用 | — |
| 预测性返回 | ✅ Android 13+ 声明，页面转场支持跟手 | N/A | N/A；桌面使用普通路由返回 | — 需系统返回语义适配 | ○ 不是 Android Predictive Back；普通侧滑返回由 Cupertino 转场提供 | — |
| 桌面鼠标侧键返回 | N/A | ✅ | ○ 当前鼠标侧键监听限定 Windows | — | N/A | — 未实现 |

### 4.3 文件、传输与二维码

| 功能 | Android | Windows | Linux | HarmonyOS NEXT | iOS | macOS |
| --- | --- | --- | --- | --- | --- | --- |
| 选择文件上传 | ✅ 系统文件选择器，支持多选 | ✅ `file_picker` | ◐ `file_picker` Linux；初步可用 | — 需文件选择器适配 | ◐ 普通上传已接 `file_picker`，iOS 构建与人工验收待补 | — 插件路径可复用 |
| 从其他应用/文档提供器上传 | ✅ 原生 `ACTION_GET_CONTENT`/文档提供器 | ○ 无独立入口 | N/A；桌面无独立入口 | — | ○ 能力关闭且入口隐藏；无 Swift 文档提供器通道 | — 无独立入口 |
| 二维码拍照识别 | ✅ 系统相机拍照后纯 Dart 解码，无需相机权限 | ○ 无拍照入口 | ○ 无相机入口 | — 需要相机或图片选择能力 | ○ 能力关闭且入口隐藏；自定义拍照通道未实现 | — 无工程 |
| 二维码相册/图片识别 | ✅ | ✅ 系统文件选择 | ◐ 系统文件选择 + 纯 Dart 解码 | — 图片选择 + 纯 Dart 解码可复用 | ◐ 图片选择与纯 Dart 解码可复用 | — 可复用，无工程 |
| 默认下载位置 | ✅ Android 10+ 公共 `Download/LanCloud`；旧系统回退应用目录 | ✅ 系统下载目录下的 `LanCloud` | ✅ 系统 Downloads 下的 `LanCloud`；回退应用文档目录 | — 需文档目录/公共目录适配 | ◐ 已改为系统 Downloads → 应用文档目录，iOS 构建与人工验收待补 | — 可走系统下载目录，无工程 |
| 公共 Downloads 写入 | ✅ Android 10+ MediaStore | N/A | N/A；直接写普通文件路径 | — 需 OHOS 公共目录设计 | ○ 未实现 | — |
| 自定义下载目录 | ✅ SAF 持久授权；部分公共目录直接用路径 | ✅ 系统目录选择器 | ✅ `FilePicker.pickDirectory`；选择、持久化与实际下载均通过真机验证 | — DocumentViewPicker/文件框架待适配 | ○ 当前无 iOS 专用目录授权实现 | — 可复用目录选择器，无工程 |
| “另存为”导出 | ✅ `ACTION_CREATE_DOCUMENT` | ✅ `file_picker` 保存 | ✅ `file_picker.saveFile`；门户保存真实日志文件已验证 | — 需文件保存能力 | ◐ 已接 `file_picker.saveFile`，iOS 构建与人工验收待补 | — 桌面保存路径可复用 |
| 打开已下载文件 | ✅ URI/FileProvider 经系统应用打开 | ✅ 文件关联程序 | ◐ Linux 使用 `xdg-open` 并回退 `gio open`，单元测试通过；真机 UI 待验收 | — 需文件 URI 与 MIME 适配 | ◐ `open_filex` 路径可复用 | — `open` 路径可复用 |
| 分享/导出已下载文件 | ✅ 单文件、多文件系统分享 | ✅ 用资源管理器定位文件替代系统分享面板 | ◐ 文本走剪贴板；文件定位已复用 Linux adapter，无原生分享面板 | — 需 Share Kit | ○ gateway 关闭原生分享；自定义 Swift 通道未实现 | — 当前只会定位文件，不会调系统分享面板 |
| 多任务队列、暂停/继续、断点续传 | ✅ | ✅ | ◐ Dart/文件路径逻辑初步可用，待专项验收 | — Dart 逻辑可复用，存储与文件权限待适配 | ◐ Dart 逻辑可复用，待验收 | — Dart 逻辑可复用 |
| 应用在前台时传输 | ✅ | ✅ | ◐ 初步可用 | ◐ 可复用 | ◐ 可复用 | — 无工程 |
| 移动端前台服务保活 | ✅ | N/A；窗口关闭即结束进程 | N/A；窗口关闭即结束进程 | — 首版可能只能前台传输 | ○ 能力关闭；Info.plist 未配置后台任务 | — |

### 4.4 系统集成

| 功能 | Android | Windows | Linux | HarmonyOS NEXT | iOS | macOS |
| --- | --- | --- | --- | --- | --- | --- |
| 接收其他应用分享的文本/文件 | ✅ 已声明单文件和多文件 Intent | ○ 无系统分享接收 | ◐ 支持显式文件参数和单实例转发；不注册 MIME 类型候选 | — Share Kit/入口待实现 | ○ 插件支持 iOS，但分享扩展和 App Group 未配置 | — 无工程 |
| 作为蓝奏云链接默认打开方式 | ✅ 声明 `lanzoua.com` 至 `lanzouz.com` 的 `VIEW` 过滤 | ○ | ○ Linux 不处理 URL 默认打开 | — Ability/URI 入口待实现 | ○ 无 URL Types/Universal Links 声明 | — 无工程 |
| 拖拽文件 | ✅ | ✅；目录会展开为文件 | ✅ `desktop_drop`；普通文件和目录递归展开已真机验收 | — 可选能力，插件需适配 | N/A | — `desktop_drop` 支持，无工程 |
| 拖拽分享链接文本 | ✅ | ○ Windows 插件拿不到拖拽文本 | ○ 当前能力关闭；桌面文本拖拽未验证 | — | N/A | — 桌面端当前同样只接收文件 |
| 识别剪贴板中的蓝奏云链接 | ✅ 默认关闭，回前台时读取 | ✅ | ◐ Flutter 剪贴板路径可复用，待桌面生命周期验收 | — 共享逻辑可复用 | ◐ 共享逻辑可复用，系统剪贴板提示待验收 | — 共享逻辑可复用 |
| 打开外部网页 | ✅ 优先 Custom Tabs，失败回退默认浏览器 | ✅ 默认浏览器 | ✅ `url_launcher` 默认浏览器；依赖系统 URL handler | — 系统浏览器/Ability | ◐ 默认浏览器路径可复用 | — 默认浏览器 |
| 系统身份验证 | ✅ | ✅ Windows Hello 路径 | ◐ DEB/RPM 使用 Polkit `auth_self`；密码弹窗待交互验收 | — 需平台认证方案 | ◐ 插件可走 Face ID/密码；缺 Face ID 用途声明，未验收 | — 插件声明支持，无工程 |
| 本地通知 | ✅ 传输进度、完成、收藏检测/更新、WebDAV 进度 | ✅ 完成/失败和收藏更新提醒；不显示常驻进度，进度设置入口隐藏 | ✅ 终态和收藏更新通知；无声音、默认动作“打开”，常驻进度关闭 | — 基础通知优先，进度能力待验证 | ○ `supportsLocalNotifications=false`；Darwin 初始化未接入 | ○ 未初始化 |
| 通知权限管理 | ✅ | N/A | N/A | — | ○ 能力关闭；设置入口隐藏 | — |
| 安装未知来源应用 | ✅ | N/A | N/A | — HAP 不能复用 APK 安装流程 | N/A | N/A |
| 忽略电池优化 | ✅ | N/A | N/A | — | N/A | N/A |
| 系统设置跳转/权限入口 | ✅ 通知、安装、电池优化；另有本地网络请求 | ○ 设置页隐藏 Android 专用入口 | ○ 桌面无对应入口 | — | ○ Android 专用入口已按能力隐藏 | — |
| 清除应用数据 / 打开数据目录 | ✅ 由系统应用设置提供 | ✅ 清除数据弹窗可打开应用数据与日志目录，并可删除全部本机数据 | ✅ 桌面清理入口；应用数据与日志目录已真机打开，删除流程有隔离测试 | — | ○ 无应用内入口；由系统卸载管理 | — |
| 单实例窗口 | ✅ `singleTask` | ✅ 命名 Mutex + 激活已有窗口 | ✅ `GtkApplication` 唯一性；真机确认重复启动不会创建新窗口 | — | N/A | — |

### 4.5 更新与分发

| 功能 | Android | Windows | Linux | HarmonyOS NEXT | iOS | macOS |
| --- | --- | --- | --- | --- | --- | --- |
| 应用内更新检查 | ✅ GitHub Release，按稳定/测试通道过滤 | ✅ 同一套检查 | ✅ 同一套检查 | — 不应继续使用 APK 逻辑 | ○ `UpdateArtifact.none`，入口显示“不支持”且不检查 GitHub | — 无工程 |
| 更新下载动作 | ✅ 按 ABI 选择 APK 后交给浏览器下载 | ✅ 打开 Windows portable ZIP 下载 | ✅ 按 `/etc/os-release` 选择 DEB/RPM；未知发行版回退 Release 页 | — 需 HAP 安装/市场更新方案 | ○ 无 | — 无 |
| 应用内自动替换/安装 | ○ 安装通道代码存在但当前未调用；更新按钮只打开下载页 | ○ 便携版需手动替换 | ○ 打开安装包下载；仍需包管理器手动升级 | — | ○ 应由 App Store 管理 | — |
| Release 产物 | ✅ 三个 ABI APK | ✅ x64 portable ZIP | ✅ amd64 DEB、x86_64 RPM（Preview） | — HAP 未构建 | ○ 无 | — 无 |

## 5. 关键差异说明

### 5.1 动态取色与明暗主题

- Android 使用系统动态色板，取不到时回退用户选择的主题种子。
- Windows 使用系统强调色生成完整 Material 色板，因此设置页把这一项显示为
  “跟随系统”。
- Linux 使用 `dynamic_color` 的 XDG Desktop Portal `accent-color`，取不到时
  回退 GTK 主题的 `theme_selected_bg_color`，设置页同样显示“跟随系统”。
- iOS 当前的 `dynamic_color` 依赖没有 iOS 平台实现；macOS 虽有插件实现，
  `DynamicColorSupport` 仍主动把 macOS 判为不支持。
- 明暗模式本身是共享的 `ThemeMode.system`，不需要各平台重写；新平台主要验证
  系统亮度变化是否传到 Flutter。

### 5.2 文件选择不是同一种交互

- Android 普通上传使用系统文件选择器；单独的“从其他应用上传”走自定义
  `ACTION_GET_CONTENT`，可以把文档提供器内容复制到缓存。
- Windows 两类入口等价，因此不单独显示“从其他应用上传”。
- iOS 普通上传已使用 `file_picker`；“从其他应用上传”和拍照仍缺少 Swift 实现，
  对应能力为 false，入口不再显示。
- 保存文件分两条实现：Android 走 `ACTION_CREATE_DOCUMENT`，其他已支持平台走
  `file_picker.saveFile`；iOS 已获得 Dart 保存路径，但尚未构建验收。

### 5.3 下载目录与文件后续动作

- Android 最完整：公共 Downloads、固定路径、SAF 目录授权和 content URI
  打开/分享/删除并存。
- Windows 直接写普通文件路径，下载后可以打开或定位到资源管理器。
- iOS 默认目录已改为系统 Downloads → 应用文档目录，不再调用 external storage；
  仍没有专门的“文件”App 目录授权或系统分享面板。
- 后续平台应分别回答“下载到哪里”“用户能否改目录”“文件离开应用后 URI 是否
  仍有效”，不能只看传输队列能否跑通。

### 5.4 分享、深链和拖拽

- Android 已声明文本/文件分享入口、蓝奏云域名深链和系统拖拽通道。
- Windows 只实现文件拖入，拖拽文本不可用；没有接收系统分享和链接默认打开。
- Linux 使用 `desktop_drop` 接收文件与目录，目录会递归展开为普通文件后进入
  统一上传流程；拖拽文本仍未开启。Linux 保留显式命令行 URL 参数和单实例
  转发的底层能力，但不注册 HTTPS MIME handler，不作为蓝奏云链接默认打开方式。
  文件收件同样只支持显式文件参数；不注册具体 MIME 类型，不进入文件管理器默认
  打开候选。
- iOS 的 `receive_sharing_intent` 插件声明支持 iOS，但要真正接收分享还需 Share
  Extension、App Group、Info.plist 和扩展目标配置；当前工程均没有。
- macOS 可复用 `desktop_drop` 的桌面文件拖入，但系统分享目前仍会被降级为
  “在文件管理器中定位”。

### 5.5 通知、前台服务与后台行为

- Android 进度通知使用常驻通知，前台服务覆盖传输、收藏检测和 WebDAV 备份。
- Windows 只显示完成/失败等消息，不显示常驻进度；最小化时进程仍可继续传输，
  关闭窗口后进程结束。
- iOS 插件本身支持 `flutter_foreground_task`，但项目尚未声明
  `UIBackgroundModes` 和 `BGTaskSchedulerPermittedIdentifiers`；通知初始化也没有
  `DarwinInitializationSettings`。因此 iOS 的 edge-to-edge、前台任务和本地通知
  均由静态能力关闭，不会初始化对应插件。
- HarmonyOS NEXT 的首版不应把“后台传输”当作核心能力门禁，优先保证前台传输和
  可恢复任务，再单独验证持续任务能力。
- 自动收藏检测和自动备份不是在系统后台常驻定时任务，所有平台都应沿用“启动/
  回前台补检”的产品语义。

Windows 和 Linux 没有 Android 的“系统设置 → 存储 → 清除数据”入口，因此
设置页额外提供应用数据目录、运行日志目录和危险区；Windows 另提供通知注册表
项目清理。Windows 运行日志位于 `%LOCALAPPDATA%\LanCloud\logs`；Linux 优先
使用可写的 `/var/log/lancloud`，普通桌面用户回退到 XDG state 下的
`lancloud/logs`。删除全部数据会取消全部传输、关闭数据库、清理安全存储 /
设置 / SQLite / 日志 / 缓存及通知集成数据，然后退出应用；用户已下载到其他
目录的文件和 WebDAV 远程备份不在删除范围内。若文件仍被系统占用，应用在
下次启动初始化日志与数据库之前继续补清理。

### 5.6 生物识别与权限

- Android 使用 `FlutterFragmentActivity`，支持指纹/面部/锁屏验证；列表还管理
  通知、APK 安装和电池优化权限。
- Windows 使用 `local_auth_windows`，生物识别依赖 Windows Hello 可用性。
- iOS/macOS 的 `local_auth_darwin` 已在依赖中声明，但 iOS 还没有
  `NSFaceIDUsageDescription`，且未构建验收。生物识别不可用时，业务会回退为
  不允许显示 Cookie，而不是绕过验证。
- Linux 没有 `local_auth` 平台实现。`CookieAuth` 在 Linux 使用项目自有的
  `SensitiveActionAuthenticator` 端口，通过 `polkit-gobject-1` 调用桌面认证代理。
  DEB/RPM 安装三个 `auth_self` action；缺少策略文件、D-Bus 会话或认证代理时
  返回 `unavailable`，敏感入口保持 fail closed。
- Android 17 的本地网络权限是运行时访问 WebDAV 前请求的能力，不属于设置页
  “管理权限”的三项列表。iOS 上 Android 专用设置入口和通知开关已按能力隐藏。

### 5.7 更新

- “应用内更新”目前应理解为：应用内检查 GitHub Release、选择当前平台产物并
  打开下载地址。它不会自动下载、替换或安装。
- Android 的独立 `ApkInstaller` 通道存在，但当前没有 Dart 调用点；用户打开已
  下载 APK 时走的是系统文件打开/安装流程。
- Windows 更新后仍需手动解压并替换便携版。
- iOS 应使用 App Store/TestFlight，不能复用 GitHub APK/ZIP 更新；HarmonyOS
  NEXT 应使用应用市场或独立 HAP 安装策略。

### 5.8 Linux 初步真机反馈与剩余差异

用户在 Ubuntu 真机上已确认应用可以启动，且多数常规功能可用。DEB/RPM 现以
Preview 发布；当前仍不视为正式验收平台，因为桌面系统集成还存在下列差异：

| 领域 | 当前代码路径 | 差异与处理方向 | 优先级 |
| --- | --- | --- | --- |
| 构建与发布 | Flutter Linux + WebKitGTK + FFI SQLite | DEB/RPM 已进入 CI 和 GitHub Release，安装后 15 秒启动 smoke 通过 | **P2D 完成** |
| WebView 登录 / 个人中心 | `webview_all`、Cookie、JS Channel | Linux 已用真实账号验证登录、Cookie、桌面/移动个人中心、中文输入与保存；冷启动可恢复 | **P1 初步完成** |
| 文件选择与下载 | `file_picker`、Downloads/LanCloud、普通路径 | 默认/自定义目录、重名、特殊字符、路径穿越和运行中取消清理均已覆盖 | **P1 完成** |
| 打开文件 / 定位文件夹 | `MacOSSystemOpenAdapter` / `LinuxSystemOpenAdapter` | macOS 保持 `open`；Linux TXT/PDF/PNG/ZIP、目录定位和无关联结果均真机通过，launcher 3 秒超时避免阻塞 | **P0 完成** |
| “另存为” | `file_picker.saveFile` + XDG portal | Linux 能力已开启；运行日志通过门户保存并核对内容，备份导出复用同一路径 | **P1 已完成** |
| 单实例 | Linux runner 使用 `GtkApplication` 唯一性 | 第二次启动已转发 `Activate` 并退出；用户真机确认不创建新窗口，并发数据场景待专项验收 | **P0 已完成** |
| 拖放上传 | `desktop_drop` + 统一目录展开 | Linux 已开启；普通文件与目录拖入均通过真机上传，拖拽文本仍关闭 | **P1 已完成** |
| 本地通知 | `flutter_local_notifications` + `LinuxInitializationSettings` | Linux 已初始化并发送真实终态通知；无声音、默认动作“打开”，常驻进度保持关闭 | **P1 已完成** |
| 安全存储 | `flutter_secure_storage_linux` + Secret Service + D-Bus owner 守卫 | 正常服务、账号重启、全量删除和缺失服务均验证；真实 keyring 锁定未主动制造 | **P1 初步完成** |
| 敏感操作验证 | `local_auth` / Linux Polkit + `SensitiveActionAuthenticator` | Android、Windows 保留 `local_auth`；Linux 查看 Cookie 与敏感备份的真实密码窗口、取消和密码错误已通过，凭据恢复待专项确认 | **P1 初步通过** |
| 应用数据目录 / 全量清理 | `PlatformAppDataResetService` + 桌面目录打开端口 | Linux 入口、目录打开与真实全量删除均已通过；补删标记使用 XDG runtime | **P1 完成** |
| 系统分享 | 桌面文本走剪贴板，文件走“定位” | 文本可用；文件定位已复用 `SystemOpenAdapter` 并真机打开所在目录，无原生分享面板 | **P1 定位完成** |
| 深链 / 分享收件箱 | URL/文件参数和单实例底层转发已接入 | Linux 不处理 URL 默认打开，也不注册具体 MIME 类型进入文件管理器候选 | **P2B 完成** |
| 应用图标 / 桌面入口 | Linux bundle 与 DEB/RPM | `.desktop`、desktop database 已接入；图标按圆角 tile 裁切，中文环境应用名为“蓝云” | **P2A 完成** |
| 动态主题色 | `dynamic_color` Linux 插件 | 已开启 `DynamicColorSource.systemAccent`；XDG Portal 与 GTK 回退均在 GNOME 真机确认 | **P2C 完成** |
| 应用内更新 | `UpdateArtifact.linuxPackage` | `/etc/os-release` 识别 DEB/RPM；更新按钮打开匹配安装包，未知发行版回退 Release 页 | **P2E 完成** |

## 6. 未来平台适配清单

### 6.1 HarmonyOS NEXT

详细方案、依赖候选和 HAP 发布流程见
[OHOS_ADAPTATION.md](./OHOS_ADAPTATION.md)。这里只列与功能矩阵直接相关的门禁：

- 建立独立 `ohos/` 目标或下游分支，不复用 Android 原生工程。
- 优先打通 WebView 登录/Cookie、安全存储、SQLite、文件选择和下载闭环。
- 提供文件 URI、打开、分享和用户目录授权适配；不要把 Android `content://`
  语义直接暴露给共享 UI。
- 验证基础通知与权限；进度通知、持续任务可作为第二阶段。
- 深链、分享接收、生物识别、动态色分别按能力开关显示或降级。
- HAP 更新与 APK 更新彻底分离，版本号和签名策略不能照搬 Android ABI 位。

### 6.2 iOS

共享 UI、API、数据库、Keychain、WebView 和标准文件选择具备较高复用价值。达到
可发布版本至少还需要：

- 普通上传和另存为继续使用 `file_picker`；如产品仍需要原生拍照或“从其他应用
  上传”，再实现对应 Swift 通道并翻转能力值。
- 对已接线的 `DownloadPathService`、`file_picker` 保存路径做 iOS 构建和真机
  文件写入验收。
- 实现文件分享，或引入经过评估的系统分享插件；补齐 `lancloud/share` 调用点。
- 配置 Share Extension、App Group 和分享文件类型，验证冷启动/热启动收件箱。
- 为蓝奏云域名配置 URL Types 或 Universal Links，并实现
  `lancloud/links` 的初始/运行中链接投递。
- 补 `NSFaceIDUsageDescription`、相机/相册用途说明、本地网络用途说明等
  Info.plist 配置；实际键以最终采用的插件和系统 API 为准。
- 在通知初始化中加入 Darwin 平台设置与权限流程；如启用后台任务，补
  `UIBackgroundModes` 和任务标识。
- 复核后续新增入口继续按能力隐藏，而不是按“是否移动端”判断。
- 改为 App Store/TestFlight 分发，并建立签名、审核和隐私清单。

### 6.3 macOS

- 先创建 `macos/` 目标，逐个确认 `sqflite`、WebView、安全存储、文件选择、
  `desktop_drop` 和 `local_auth` 的 macOS 实现可用。
- 桌面 adapter factory 会让文件打开和目录选择走桌面实现；拖拽仍需显式打开
  `supportsDesktopDrop`。系统分享、通知和窗口主题仍需单独接入。
- 决定是否启用 `dynamic_color`。插件支持 macOS，但当前代码明确关闭了非 Windows
  桌面的动态取色。
- 补 macOS 通知初始化、沙盒网络/文件权限、签名和 notarization。
- 不应复用 Windows 的资源管理器定位作为“分享”；macOS 有必要调用原生分享面板。

### 6.4 Linux

- 具体人工验收步骤和当前缺口见 [LINUX_ACCEPTANCE.md](./LINUX_ACCEPTANCE.md)。
- 已保留 `linux/` Flutter 平台壳，应用 ID 为 `com.lancloud.lancloud`。
- 内嵌网页统一使用 `webview_all`，Linux 后端为 WebKitGTK 4.1；不再依赖
  `flutter_inappwebview_linux` 的 WPE WebKit 源码构建。
- Ubuntu 真机已有初步可用反馈；文件打开/定位 adapter 已拆分并通过 Windows、
  Ubuntu 单元测试及 Linux Release 构建/启动 smoke。Linux 单实例也已通过双启动
  和数据库 smoke，并经用户真机确认不会创建新窗口；后续继续完成真实 UI
  打开/定位和数据并发验收。Linux `file_picker.saveFile` 已通过日志导出真机
  验证，备份导出复用该路径。
- 第二阶段继续开启并验收已有实现：WebView 边界场景和真实 keyring 锁定恢复。
- 产品级桌面集成已接入 `.desktop`、图标、显式文件收件、动态色、DEB/RPM
  构建与发布；Linux 不处理 URL 默认打开，也不注册具体 MIME 类型。
- Linux Preview 复用 GitHub Release 通道；应用读取 `/etc/os-release` 选择
  DEB/RPM。首发理论支持 x86_64 的 Ubuntu 24.04+/Debian 13+ 与 Fedora 43/44，
  实测环境为 Ubuntu 26.04.1、Fedora 44 WSL2 和 Fedora 43 构建容器。
- Linux 已进入 CI 与 Preview Release，但尚未完成正式功能验收；原生分享面板、
  RPM 物理机启动、真实 WebDAV、keyring 锁定和 WebView 长边界仍需后续补测。

## 7. 当前实现中的适配风险

| 风险 | 影响 | 处理方向 |
| --- | --- | --- |
| iOS `file_picker` 普通选择/保存未构建验收 | 共享测试通过不代表 iOS 权限、sandbox 与文件 URI 行为已验证 | 做 iOS 构建和真机文件读写验收后再评估发布 |
| 剩余 10 个文件、16 处 `PlatformSupport` 分支 getter | 已确认均为低层实现或 adapter factory；新增平台时仍可能误复用 | 默认保留；只在出现明确产品语义或新平台实现时拆窄接口 |
| Darwin 通知初始化尚未接入 | iOS/macOS 即使接入目标也无法正常发本地通知 | 增加 Darwin 初始化与权限分支 |
| 全桌面平台共用“分享 = 复制文本/定位文件” | macOS 会失去原生分享体验 | 增加桌面分享能力适配，保留降级 |
| Linux Preview 已有初步真机反馈但未系统验收 | 打开文件/定位、单实例、另存为、文件/目录拖放、终态通知、清理、Cookie、WebView、安全存储、备份、下载与 DEB/RPM 生命周期已通过基础验证，但原生分享面板和部分真实环境仍缺失 | 继续收集 Preview 反馈；补真实 WebDAV、keyring 锁定、RPM 物理机和 WebView 长边界场景 |
| HAP 与 APK 更新语义不同 | 直接复用更新服务会向鸿蒙用户展示错误制品 | 使用独立 `UpdateAdapter` 和发布通道 |
| 后台自动任务只在启动/回前台补检 | 用户可能误以为关闭应用后仍会定时执行 | 在 UI、文档和商店说明中保持同一承诺 |

## 8. 代码证据入口

| 领域 | 先看 |
| --- | --- |
| 实现状态与保留例外 | [`docs/DART_PLATFORM_ADAPTER_ROADMAP.md`](./DART_PLATFORM_ADAPTER_ROADMAP.md) |
| 静态能力矩阵 | [`lib/core/platform_capabilities.dart`](../lib/core/platform_capabilities.dart) |
| 底层平台探测 | [`lib/core/platform_support.dart`](../lib/core/platform_support.dart) |
| 指针与输入形态 | [`lib/ui/pointer_support.dart`](../lib/ui/pointer_support.dart) |
| 内嵌网页与 Cookie | [`lib/ui/lanzou_webview.dart`](../lib/ui/lanzou_webview.dart)、[`lib/core/cookie_header.dart`](../lib/core/cookie_header.dart)、[`lib/ui/web_login_page.dart`](../lib/ui/web_login_page.dart)、[`lib/ui/web_page.dart`](../lib/ui/web_page.dart) |
| 主题与动态色 | [`lib/app.dart`](../lib/app.dart)、[`lib/core/dynamic_color_support.dart`](../lib/core/dynamic_color_support.dart)、[`lib/ui/theme_settings_tile.dart`](../lib/ui/theme_settings_tile.dart) |
| 文件选择与保存 | [`lib/core/file_picker_channel.dart`](../lib/core/file_picker_channel.dart)、[`lib/core/system_file_saver.dart`](../lib/core/system_file_saver.dart)、[`lib/core/saf_storage.dart`](../lib/core/saf_storage.dart) |
| 下载目标与公开 Downloads | [`lib/core/download_target.dart`](../lib/core/download_target.dart)、[`lib/core/download_path_service.dart`](../lib/core/download_path_service.dart)、[`lib/core/shared_downloads_storage.dart`](../lib/core/shared_downloads_storage.dart) |
| 打开、分享、拖拽 | [`lib/core/system_open.dart`](../lib/core/system_open.dart)、[`lib/core/system_share.dart`](../lib/core/system_share.dart)、[`lib/core/drag_drop.dart`](../lib/core/drag_drop.dart)、[`lib/ui/desktop_drop_target.dart`](../lib/ui/desktop_drop_target.dart) |
| 分享接收与深链 | [`lib/core/share_inbox.dart`](../lib/core/share_inbox.dart)、[`lib/core/incoming_links.dart`](../lib/core/incoming_links.dart) |
| 通知与前台任务 | [`lib/core/notifications.dart`](../lib/core/notifications.dart)、[`lib/core/foreground_task_coordinator.dart`](../lib/core/foreground_task_coordinator.dart)、[`lib/main.dart`](../lib/main.dart) |
| 清除应用数据 | [`lib/core/app_data_reset.dart`](../lib/core/app_data_reset.dart)、[`lib/ui/clear_data_dialog.dart`](../lib/ui/clear_data_dialog.dart)、[`lib/main.dart`](../lib/main.dart) |
| 生物识别与权限 | [`lib/core/cookie_auth.dart`](../lib/core/cookie_auth.dart)、[`lib/core/app_permissions.dart`](../lib/core/app_permissions.dart) |
| 更新与发布 | [`lib/core/update/update_service.dart`](../lib/core/update/update_service.dart)、[`.github/workflows/release.yml`](../.github/workflows/release.yml) |
| Android 原生实现 | [`MainActivity.kt`](../android/app/src/main/kotlin/com/lancloud/lancloud/MainActivity.kt)、[`AndroidManifest.xml`](../android/app/src/main/AndroidManifest.xml) |
| Windows 原生实现 | [`flutter_window.cpp`](../windows/runner/flutter_window.cpp)、[`generated_plugin_registrant.cc`](../windows/flutter/generated_plugin_registrant.cc) |
| iOS 当前工程 | [`Info.plist`](../ios/Runner/Info.plist)、[`AppDelegate.swift`](../ios/Runner/AppDelegate.swift)、[`SceneDelegate.swift`](../ios/Runner/SceneDelegate.swift) |
| Linux 当前工程 | [`linux/CMakeLists.txt`](../linux/CMakeLists.txt)、[`my_application.cc`](../linux/runner/my_application.cc) |

## 9. 维护规则

- 新增平台能力时，同时更新本文对应行和“代码证据入口”，不要只改一张总表。
- `✅` 只用于已有平台实现/注册的当前平台；新增插件候选不能提前标为 `✅`。
- 每次完成 Android/Windows/Linux 的人工功能验收，可在对应格补“已验收”，并优先更新
  `BASELINE.md`，不要把构建成功当成功能验收。
- 每次完成能力批次后同步路线文档与交接文档；引用数量必须重新用 `rg` 核对，
  不手工沿用上一轮数字。
- HarmonyOS NEXT 的平台方案改变时，先更新
  [OHOS_ADAPTATION.md](./OHOS_ADAPTATION.md)，再同步本文摘要。
- 新增第三方依赖或平台插件前，先确认已阅读 AGENTS.md 的依赖锁定规则并取得确认。
