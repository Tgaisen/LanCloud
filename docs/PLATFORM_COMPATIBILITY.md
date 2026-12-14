# 平台范围与能力边界

本文说明产品范围、能力如何选择和当前平台限制。具体能力值以
[`lib/core/platform_capabilities.dart`](../lib/core/platform_capabilities.dart)
及其测试为准；底层探测在
[`lib/core/platform_support.dart`](../lib/core/platform_support.dart) 和各平台
适配器中。

## 产品范围

| 平台 | 状态 | 边界 |
| --- | --- | --- |
| Android | 正式支持 | Android 7+；按 ABI 交付 APK；系统集成最多 |
| Windows | 正式支持 | Windows 10 1809+；x64 便携版；网页功能需要 WebView2 |
| Linux Preview | 已发布，继续验收 | x86_64 DEB / RPM；Ubuntu 24.04+、Debian 13+、Fedora 43/44；未达到正式平台验收范围 |
| HarmonyOS NEXT | 已搁置 | 不创建 `ohos/`，不预接插件、能力或发布配置 |
| iOS | 仅保留 Flutter 壳 | 没有自定义通道、分享扩展、深链、通知初始化和发布链路，不作为可用版本 |
| macOS、Web | 不在范围 | 没有 `macos/`、`web/` 工程 |

“代码已接入”或“构建成功”不等于完成对应平台的逐项人工验收。

从 [Releases](https://github.com/Tgaisen/LanCloud/releases) 获取安装包：Android
优先 `arm64-v8a`，旧设备选 `armeabi-v7a`，模拟器选 `x86_64`；Windows 解压便携
版后使用，内嵌网页需要
[WebView2 运行时](https://developer.microsoft.com/zh-cn/microsoft-edge/webview2/)。
Linux 安装、构建和运行细节见 [LINUX_BUILD.md](LINUX_BUILD.md)。

## 能力选择

- 产品级能力集中在 `PlatformCapabilities`：输入与形态、文件与下载、系统动作、
  通知、动态色来源和更新制品等。未知平台默认 fail closed。
- `PlatformSupport` 只保留 ABI、MethodChannel 和适配器工厂所需的低层判断。
  UI 和业务代码不直接使用 `Platform.is*`，也不为了清零分支把实现细节改成业务
  能力。
- 鼠标/触摸偏好用 `PointerSupport` 和运行时信号，布局按实际宽度决定。
- 权限、生物识别硬件、动态色和 WebView 的实际可用性仍要运行时探测；静态能力
  只表示产品是否提供这条路径。
- 新平台先实现平台工程和原生通道，再翻转能力值。不要用未来计划填充当前矩阵。

## 各平台要点

Android 的文件选择、保存和下载包含 SAF 与公共 Downloads 两条路径；分享接收、
深链、运行时通知权限和前台服务由原生集成提供。系统选择器、权限和分享入口的
真机流程见 [DEVICE_ACCEPTANCE.md](DEVICE_ACCEPTANCE.md)。

Windows 使用系统另存为、拖放和终态通知。网页登录依赖 WebView2；没有 Android
式前台服务、SAF 或移动相机能力。桌面窗口关闭后，传输和后台任务随进程停止。

Linux 使用 WebKitGTK 4.1、GTK 单实例、XDG portal 文件保存、桌面拖放和终态
通知。敏感 Cookie 操作通过 Polkit 策略做系统认证；策略或认证代理不可用时保持
fail closed。构建、依赖和 WSLg 运行见 [LINUX_BUILD.md](LINUX_BUILD.md)，安装包、
桌面集成和仍需补测的真实环境流程见 [LINUX_ACCEPTANCE.md](LINUX_ACCEPTANCE.md)。

iOS 当前只有共享 Dart 代码和基础 Flutter 工程。macOS、HarmonyOS NEXT 的适配
工作需要先立项，并单独确认工具链、依赖和原生边界。

## 与平台无关的后台限制

收藏自动检测与 WebDAV 自动备份只在应用启动或回到前台且到期时补做，进程结束后
不会定时唤醒。检测或备份期间的 Android 前台服务只保证当前任务，不代表常驻
定时任务。

## 修改检查

- 新增平台实现时，更新能力矩阵、相关单元测试和本文对应边界；未知平台测试必须
  继续 fail closed。
- 平台值只有在有实现、可执行路径和对应验证后才能开启。人工流程分别记录在
  [DEVICE_ACCEPTANCE.md](DEVICE_ACCEPTANCE.md) 与
  [LINUX_ACCEPTANCE.md](LINUX_ACCEPTANCE.md)，不要把构建通过记成功能验收。
- 平台输入、语义和目录变化先查 [ARCHITECTURE.md](ARCHITECTURE.md) 的需求映射。
