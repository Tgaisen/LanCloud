# Linux 构建与运行

> 状态：仅保留平台壳和本地构建/启动冒烟，不属于 Android、Windows 的产品验收
> 或发布范围。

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

Flutter 必须使用 Linux SDK，不能使用 `/mnt/c` 下的 Windows SDK。例如：

```bash
/home/potato/development/flutter/bin/flutter --version
```

## 构建

```bash
cd /mnt/c/Users/Potato/Desktop/LanCloud
/home/potato/development/flutter/bin/flutter pub get --enforce-lockfile
/home/potato/development/flutter/bin/flutter build linux --release --no-pub
```

产物位于：

```text
build/linux/x64/release/bundle/
```

`pubspec.yaml` 已为 Linux 配置系统 SQLite；`linux/CMakeLists.txt` 显式固定
bundle 安装前缀，兼容 CMake 4.x。

## WSLg 运行

确保 D-Bus 用户会话和 `gnome-keyring` 已经运行，然后执行：

```bash
cd build/linux/x64/release/bundle
GDK_BACKEND=x11 ./lancloud
```

WSLg 默认软件渲染；DRI3 或 Vulkan 警告不等于应用失败。

## 回到 Windows 工具链

Linux `pub get` 会改写被忽略的 `.dart_tool/package_config.json`。完成 Linux
构建后，必须先恢复 Windows package config：

```powershell
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd pub-get --enforce-lockfile
```
