# Linux 构建与运行

Linux 以 DEB/RPM Preview 发布，尚未完成与 Android、Windows 相同范围的产品验收。
内嵌网页使用 `webview_all_linux` 和 WebKitGTK 4.1，不需要编译 WPE WebKit。

## 构建依赖

Ubuntu 26.04 可安装：

```bash
sudo apt-get install \
  clang cmake ninja-build pkg-config libgtk-3-dev \
  libwebkit2gtk-4.1-dev libsecret-1-dev libpolkit-gobject-1-dev \
  libsqlite3-dev gnome-keyring libsecret-tools fonts-noto-cjk
```

Linux 必须使用 Linux 版 Flutter SDK，不能使用 Windows 挂载目录中的 SDK。以下命令
在仓库根目录执行，`$FLUTTER_ROOT` 指本机 SDK：

```bash
$FLUTTER_ROOT/bin/flutter pub get --enforce-lockfile
$FLUTTER_ROOT/bin/flutter build linux --release --no-pub
```

Release bundle 位于 `build/linux/x64/release/bundle/`，其中包含可执行文件、桌面
入口和 XDG hicolor 图标。bundle 的 `.desktop` 记录构建时的绝对路径，直接移动
bundle 后需要重新构建；正式安装包使用 `/usr/bin/lancloud`。可直接运行
`desktop-file-validate` 检查 bundle 的桌面入口。

运行日志优先写入可写的 `/var/log/lancloud/lancloud.log`；普通用户不可写时回退到
`$XDG_STATE_HOME/lancloud/logs/lancloud.log`，未设置该变量时使用
`~/.local/state/lancloud/logs/lancloud.log`。

## WSLg 运行

确认 D-Bus 用户会话和 `gnome-keyring` 已运行，然后启动 Release bundle：

```bash
cd build/linux/x64/release/bundle
GDK_BACKEND=x11 ./lancloud
```

WSLg 默认使用软件渲染，DRI3 或 Vulkan 警告不表示应用失败。

## DEB / RPM

先生成 Linux Release bundle，再在对应发行版上打包：

```bash
# Debian / Ubuntu
bash tools/release/build_linux_deb.sh

# Fedora 43 / 44，须在该发行版上重新构建 bundle
bash tools/release/build_linux_rpm.sh
```

产物分别写入 `outputs/LanCloud_linux_<版本>_amd64.deb` 与
`outputs/LanCloud_linux_<版本>_x86_64.rpm`。安装：

```bash
sudo apt install ./LanCloud_linux_<版本>_amd64.deb
sudo dnf install ./LanCloud_linux_<版本>_x86_64.rpm
```

安装包包含 `/opt/lancloud/` 的程序、`/usr/bin/lancloud` 启动包装器、桌面入口、
图标和 Polkit 策略，系统库依赖由包管理器处理。Polkit 策略只随系统安装包安装；
直接运行 Flutter bundle 时敏感操作保持不可用。DEB 面向 Ubuntu 24.04+ / Debian
13+ x86_64；RPM 面向 Fedora 43/44 x86_64，不能复用 Ubuntu 构建的 bundle。
打包脚本负责布局、依赖、RUNPATH 和安装内容校验，细节见脚本及其 spec 模板。

## CI 与更新

`.github/workflows/linux-ci.yml` 在 Ubuntu 生成并安装 DEB，在 Fedora 43 容器中
重新构建并安装 RPM；两者都在 Xvfb/DBus 会话中确认安装后的应用持续运行 15 秒。
正式 Release workflow 复用该任务并上传两类产物，步骤以 workflow 为准。

应用读取 `/etc/os-release` 选择更新包：Ubuntu/Debian 系使用 amd64 DEB，Fedora
使用 x86_64 RPM，未知发行版回退 Release 页面。

功能验证范围、待补测场景和复验步骤见
[LINUX_ACCEPTANCE.md](LINUX_ACCEPTANCE.md)。完成 Linux 构建后，切回 Windows
工具链前要恢复 package config：

```powershell
tools\agent.cmd pub-get --enforce-lockfile
```
