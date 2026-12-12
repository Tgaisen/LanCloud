# Linux 构建与运行

> 状态：Ubuntu 真机已有初步可用反馈，但尚未完成系统化功能验收，仍不属于
> Android、Windows 的产品发布与 CI 范围。

`linux/` 使用 `webview_all_linux`，内嵌网页由 WebKitGTK 4.1 提供。当前不依赖
WPE WebKit，也不需要源码编译 WebView。

## 构建依赖

Ubuntu 26.04 WSL 可安装：

```bash
sudo apt-get install \
  clang cmake ninja-build pkg-config libgtk-3-dev \
  libwebkit2gtk-4.1-dev libsecret-1-dev libsqlite3-dev \
  gnome-keyring libsecret-tools fonts-noto-cjk
```

Flutter 必须使用 Linux SDK，不能使用 Windows 挂载目录下的 SDK。例如：

```bash
$FLUTTER_ROOT/bin/flutter --version
```

## 构建

```bash
cd /path/to/LanCloud
$FLUTTER_ROOT/bin/flutter pub get --enforce-lockfile
$FLUTTER_ROOT/bin/flutter build linux --release --no-pub
```

产物位于：

```text
build/linux/x64/release/bundle/
```

`pubspec.yaml` 已为 Linux 配置系统 SQLite；`linux/CMakeLists.txt` 显式固定
bundle 安装前缀，兼容 CMake 4.x。

bundle 同时包含桌面入口和应用图标，布局如下：

```text
bundle/
├── lancloud
├── data/
├── lib/
└── share/
    ├── applications/com.lancloud.lancloud.desktop
    └── icons/hicolor/
        ├── 192x192/apps/com.lancloud.lancloud.png
        └── scalable/apps/com.lancloud.lancloud.svg
```

当前没有安装包，`.desktop` 的 `Exec` 指向构建时 bundle 的绝对路径；移动 bundle
后需要重新构建。该入口属于 Linux 本地预览 bundle，不代表 Linux 已进入正式
发布范围。

在 Ubuntu 上可执行以下基础验证：

```bash
bundle=build/linux/x64/release/bundle
desktop-file-validate \
  "$bundle/share/applications/com.lancloud.lancloud.desktop"
update-desktop-database "$bundle/share/applications"
test -x "$bundle/lancloud"
test -f "$bundle/share/icons/hicolor/192x192/apps/com.lancloud.lancloud.png"
test -f "$bundle/share/icons/hicolor/scalable/apps/com.lancloud.lancloud.svg"
```

`desktop-file-validate` 应无输出；`update-desktop-database` 应正常退出。本批没有
声明 `MimeType`，因此不会注册蓝奏云链接或文件类型，MIME cache 为空是预期结果。
图标通过 XDG hicolor 主题解析；当前 bundle 不携带自己的 `index.theme`，避免
覆盖系统 hicolor 主题。

运行日志优先写入可写的 `/var/log/lancloud/lancloud.log`。普通桌面用户无法写
`/var/log` 时，回退到 `$XDG_STATE_HOME/lancloud/logs/lancloud.log`；未设置
`XDG_STATE_HOME` 时使用 `~/.local/state/lancloud/logs/lancloud.log`。

## Debian / Ubuntu 安装包

Release 构建完成后，可用系统自带的 `dpkg-deb` 生成 amd64 安装包：

```bash
bash tools/release/build_linux_deb.sh
```

产物写入 `outputs/LanCloud_linux_<版本>_amd64.deb`。安装布局为：

```text
/opt/lancloud/                         程序、私有 Flutter 库和资源
/usr/bin/lancloud                      启动包装器
/usr/share/applications/               桌面入口
/usr/share/icons/hicolor/              应用图标
```

脚本会重新校验 bundle、解包生成结果、`desktop-file-validate` 和包装器路径。
安装依赖由包管理器处理，不会在应用目录中重复打包 GTK、WebKitGTK、libsecret
或 SQLite。

## Fedora / RPM 安装包

RPM 必须在 Fedora 43 或 44 x86_64 上重新构建 Flutter Release bundle，不能复用
Ubuntu 产物。安装 `rpm-build`、`patchelf`、GTK 3、WebKitGTK 4.1、libsecret
和 SQLite 开发依赖后执行：

```bash
flutter build linux --release --no-pub
bash tools/release/build_linux_rpm.sh
```

产物写入 `outputs/LanCloud_linux_<版本>_x86_64_fc<版本>.rpm`。安装布局与 DEB
一致；自动依赖生成负责 ELF 库依赖，脚本额外声明 FFI 使用的 `sqlite-libs`。
打包前会把插件库的 RUNPATH 从 Flutter 构建目录改写为 `$ORIGIN`，满足 Fedora
RPM 对 RPATH 的检查要求。
首版仅承诺 Fedora 43/44，RHEL 产物需要单独构建和运行验收。

## Linux CI

`.github/workflows/linux-ci.yml` 提供两条构建链：

- Ubuntu：构建 Release bundle，生成 DEB，安装后检查程序、包装器和桌面入口；
- Fedora 43 容器：重新构建 Linux Release，生成 RPM，安装后执行同样的结构
  检查。

Linux CI 上传 `linux-deb` 和 `linux-rpm` Actions artifact，但当前不会进入
tag 或 GitHub Release。`CI: Flutter` 在 Linux 原生工程、应用图标、Linux
打包脚本、依赖锁或对应 workflow 改动时调度该 job。

## WSLg 运行

确保 D-Bus 用户会话和 `gnome-keyring` 已经运行，然后执行：

```bash
cd build/linux/x64/release/bundle
GDK_BACKEND=x11 ./lancloud
```

WSLg 默认软件渲染；DRI3 或 Vulkan 警告不等于应用失败。

目前已知 Ubuntu 真机可以完成多数常规功能。文件打开/定位、单实例、另存为和
文件/目录拖放、终态本地通知已完成基础 smoke，单实例已由用户确认不会创建
新窗口；数据目录、真实全量删除、默认/自定义下载目录、文件分享定位、下载
重名/路径安全/取消清理及无关联文件错误均已验证。真实账号 WebView 登录、
个人中心和 Cookie 冷启动恢复通过；Secret Service 正常和缺失路径已受控，
非敏感本地备份已导出，本地恢复/WebDAV 组合测试通过。真实 keyring 锁定、
真实 WebDAV 服务器和原生分享面板仍待验收。查看 Cookie 在无 Linux 身份验证时
已明确禁用并 fail closed。差异清单见
[PLATFORM_COMPATIBILITY.md](./PLATFORM_COMPATIBILITY.md)。

## 回到 Windows 工具链

Linux `pub get` 会改写被忽略的 `.dart_tool/package_config.json`。完成 Linux
构建后，必须先恢复 Windows package config：

```powershell
tools\agent.cmd pub-get --enforce-lockfile
```
