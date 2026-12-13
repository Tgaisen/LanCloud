# Linux 构建与运行

> 状态：Linux DEB/RPM 以 Preview 进入 GitHub Release；构建、安装和 headless
> 启动已接入 CI。Linux 尚未完成与 Android、Windows 相同范围的产品验收。

`linux/` 使用 `webview_all_linux`，内嵌网页由 WebKitGTK 4.1 提供。当前不依赖
WPE WebKit，也不需要源码编译 WebView。

## 构建依赖

Ubuntu 26.04 WSL 可安装：

```bash
sudo apt-get install \
  clang cmake ninja-build pkg-config libgtk-3-dev \
  libwebkit2gtk-4.1-dev libsecret-1-dev libpolkit-gobject-1-dev \
  libsqlite3-dev \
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

bundle 中的 `.desktop` 使用构建时 bundle 的绝对路径；直接移动 bundle 后需要
重新构建。正式预览安装包会改用 `/usr/bin/lancloud`，见下面的 DEB/RPM 章节。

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
/usr/share/polkit-1/actions/           敏感操作认证策略
```

脚本会重新校验 bundle、解包生成结果、`desktop-file-validate` 和包装器路径。
安装依赖由包管理器处理，不会在应用目录中重复打包 GTK、WebKitGTK、libsecret
、Polkit 或 SQLite。Polkit 策略只随系统安装包安装；直接运行 Flutter bundle 时
没有系统 action，“显示 Cookie”和敏感备份会安全地保持不可用。

理论支持下限为 Ubuntu 24.04+ / Debian 13+ x86_64；当前实测环境为 Ubuntu
26.04.1。安装示例：

```bash
sudo apt install ./LanCloud_linux_<版本>_amd64.deb
```

## Fedora / RPM 安装包

RPM 必须在 Fedora 43 或 44 x86_64 上重新构建 Flutter Release bundle，不能复用
Ubuntu 产物。安装 `rpm-build`、`patchelf`、GTK 3、WebKitGTK 4.1、libsecret
、Polkit 和 SQLite 开发依赖后执行：

```bash
flutter build linux --release --no-pub
bash tools/release/build_linux_rpm.sh
```

产物写入 `outputs/LanCloud_linux_<版本>_x86_64.rpm`。安装布局与 DEB
一致；自动依赖生成负责 ELF 库依赖，脚本额外声明 FFI 使用的 `sqlite-libs`。
打包前会把插件库的 RUNPATH 从 Flutter 构建目录改写为 `$ORIGIN`，满足 Fedora
RPM 对 RPATH 的检查要求。文件名不带 `fc*` 后缀，避免用户误以为只能安装到
某个 Fedora 版本；RPM 内部的 `Release` 元数据仍保留 Fedora 的 dist tag。
首版仅承诺 Fedora 43/44，RHEL 产物需要单独构建和运行验收。

安装示例：

```bash
sudo dnf install ./LanCloud_linux_<版本>_x86_64.rpm
```

## Linux CI

`.github/workflows/linux-ci.yml` 提供两条构建链：

- Ubuntu：构建 Release bundle，生成 DEB，安装后检查程序、包装器和桌面入口；
- Fedora 43 容器：重新构建 Linux Release，生成 RPM，安装后执行同样的结构
  检查。

两条链都会通过 `dbus-run-session` + `xvfb-run` 启动真实安装后的
`/usr/bin/lancloud`，只有保持运行满 15 秒、由 `timeout` 以 `124` 结束才算通过。
Linux CI 上传 `linux-deb` 和 `linux-rpm` Actions artifact；正式
`.github/workflows/release.yml` 复用该任务，并把两类产物上传到 GitHub Release。
发布说明会自动追加 `## Linux Preview` 小节。`CI: Flutter` 在 Linux 原生工程、
应用图标、Linux 打包脚本、依赖锁或对应 workflow 改动时调度该 job。

应用内更新通过读取 `/etc/os-release` 识别发行版族：Ubuntu/Debian 系选择当前
Release 的 amd64 DEB，Fedora 选择 x86_64 RPM；无法可靠识别或其他发行版回退
Release 页面，不会猜测安装包。

## WSLg 运行

确保 D-Bus 用户会话和 `gnome-keyring` 已经运行，然后执行：

```bash
cd build/linux/x64/release/bundle
GDK_BACKEND=x11 ./lancloud
```

WSLg 默认软件渲染；DRI3 或 Vulkan 警告不等于应用失败。

目前已知 Ubuntu 真机可以完成多数常规功能。DEB 安装、升级、卸载和启动，
以及 Fedora 44 WSL2 中的 RPM 安装、升级、卸载和启动已完成基础验收。文件打开/
定位、单实例、另存为和
文件/目录拖放、终态本地通知已完成基础 smoke，单实例已由用户确认不会创建
新窗口；数据目录、真实全量删除、默认/自定义下载目录、文件分享定位、下载
重名/路径安全/取消清理及无关联文件错误均已验证。真实账号 WebView 登录、
个人中心和 Cookie 冷启动恢复通过；Secret Service 正常和缺失路径已受控，
非敏感本地备份已导出，本地恢复/WebDAV 组合测试通过。真实 keyring 锁定、
真实 WebDAV 服务器和原生分享面板仍待验收。Linux DEB/RPM 通过 Polkit
`auth_self` 为 Cookie 查看和敏感备份恢复提供系统认证；用户已在 Ubuntu 真机
确认查看 Cookie 与敏感备份的成功、取消和密码错误路径，凭据恢复仍待专项
确认。差异清单见
[PLATFORM_COMPATIBILITY.md](./PLATFORM_COMPATIBILITY.md)。

## 回到 Windows 工具链

Linux `pub get` 会改写被忽略的 `.dart_tool/package_config.json`。完成 Linux
构建后，必须先恢复 Windows package config：

```powershell
tools\agent.cmd pub-get --enforce-lockfile
```
