# Linux 人工验收

> 状态：Ubuntu 真机已完成 P0/P1 主体 smoke；DEB/RPM 包生命周期已在隔离
> WSL2 发行版完成，仍需在真实桌面环境补做最终回归。
>
> 本清单不是当前产品发布门禁，也不代表 Linux 已正式支持。平台差异和代码证据见
> [PLATFORM_COMPATIBILITY.md](./PLATFORM_COMPATIBILITY.md)。

## 测试环境

记录以下信息：

- Ubuntu 版本、桌面环境（GNOME/KDE/Xfce 等）、X11 或 Wayland；
- WebKitGTK、libsecret、SQLite 版本；
- 是否使用 WSLg、远程桌面或本地真机；
- 测试日期和构建来源。

首次测试建议清理应用数据，并从登录页开始。安全存储测试需确认 D-Bus 用户会话和
Secret Service 可用。

## 当前结论

用户已在 Ubuntu 真机确认应用可以启动，且多数常规功能可用。正式验收前仍存在
以下已知差异：

| 项目 | 当前状态 | 说明 |
| --- | --- | --- |
| 启动、主界面与共享 UI | ◐ 初步通过 | 待记录桌面环境与缩放比例 |
| 窗口尺寸 | ✅ 初步通过 | 默认 `856×620`，最小 `425×445`，默认尺寸不超过主显示器工作区 |
| WebView 登录、个人中心 | ✅ 初步通过 | 真实账号登录、Cookie 落盘、桌面/移动个人中心、中文输入保存与冷启动恢复通过 |
| SQLite、设置、账号存储 | ✅ 初步通过 | 账号重启持久化、非敏感备份导出和删除后冷启动已通过 |
| 文件选择、上传、下载 | ✅ 初步通过 | 目录、重名、特殊字符、路径安全与运行中取消清理均已覆盖 |
| 下载目录 | ✅ 初步通过 | 默认目录与自定义目录均已验证，自定义目录实际写入文件成功 |
| “另存为” | ✅ 初步通过 | `file_picker.saveFile` 已开启，通过 XDG portal 保存日志并核对文件内容 |
| 打开下载文件 / 定位文件夹 | ✅ 初步通过 | TXT/PDF/PNG/ZIP 与目录定位真实通过；无关联文件返回明确失败 |
| 文件拖放上传 | ✅ 初步通过 | 普通文件拖入 1 个、目录递归展开 2 个，真机全部上传成功 |
| 显式文件参数收件 | ✅ 初步通过 | `%F` 冷启动与单实例文件参数均接入；不注册具体 MIME 类型候选 |
| 应用图标与中文名称 | ✅ 初步通过 | Linux 图标按圆角 tile 裁切；中文 locale 下 GTK application name 与窗口标题为“蓝云” |
| 本地通知 | ✅ 初步通过 | Linux 初始化成功；终态/收藏更新通知可显示，默认动作“打开”，常驻进度仍关闭 |
| 安全存储 | ✅ 初步通过 | 正常 Secret Service、缺失服务、账号重启和全量删除通过；真实锁定未主动制造 |
| 数据目录与清理入口 | ✅ 初步通过 | 应用数据/日志目录真实打开；真实删除后进程退出，冷启动不恢复账号 |
| 文件分享定位 | ✅ 初步通过 | 分享已下载文件时文件管理器打开所在目录；Linux 暂无原生分享面板 |
| 查看 Cookie 身份验证 | ✅ 初步通过 | Polkit 密码窗口正常；成功、取消和密码错误路径已由用户确认 |
| 单实例 | ✅ 初步通过 | `GtkApplication` 唯一性已接入；用户确认重复启动显示“已就绪”且不创建新窗口 |
| 动态主题色 | ✅ 初步通过 | `DynamicColorSource.systemAccent` 已开启；XDG Portal 与 GTK 回退均取得真实强调色 |
| DEB/RPM 生命周期 | ✅ 初步通过 | 安装、启动、升级保留用户数据、卸载保留外部下载均已通过；WSL2 headless 环境仍需真实桌面回归 |
| 应用内更新 | ✅ 初步通过 | DEB/RPM 已随 Preview Release 发布；按 `/etc/os-release` 选择安装包，未知发行版回退 Release 页面 |

## P0：数据安全与桌面正确性

### 单实例

1. 连续启动两次应用。
2. 确认第二次启动激活已有窗口，而不是创建第二个进程。
3. 两个进程场景下同时执行下载、收藏修改和设置保存，确认不会出现
   `database is locked` 或数据覆盖。

### 打开文件与定位文件夹

1. 下载并打开 TXT、PDF、PNG 和 ZIP 各一个。
2. 使用传输中心“打开”和“打开所在文件夹”。
3. 确认分别调用系统文件关联程序和文件管理器。
4. 在未安装关联程序时确认返回可理解错误，不崩溃。

## P1：现有实现开启与验收

### 文件与传输

- 普通上传、多选上传、取消选择；
- 默认 `Downloads/LanCloud` 下载；
- 自定义下载目录、重名文件、中文/空格/特殊字符；
- 断点续传、暂停/继续、删除记录与本地文件；
- 备份导出和运行日志导出；
- 文件拖入和目录拖入上传。

### WebView 与账号

- 网页登录、Cookie 读取和账号落盘；
- 多账号切换、移除账号、重新登录；
- 个人中心兼容脚本、保存操作和 Toast；
- WebView 长页面、滚动、键盘输入、中文输入法；
- Secret Service 不可用、锁定和重新解锁时的错误提示。
- Polkit 密码认证成功、取消、认证失败和无桌面代理路径；
- 直接运行未安装 `.policy` 的 bundle 时，敏感入口保持禁用。

### 通知与备份

- 完成/失败通知；
- 收藏更新通知；
- WebDAV 手动与自动备份；
- 应用在前台或最小化时传输继续运行，关闭窗口后按桌面进程语义结束。
- 含 Cookie/WebDAV 凭据的备份必须先通过 Polkit，再强制设置独立备份密码；
- 恢复账号凭据时必须同时通过备份密码和 Polkit，仅恢复普通数据不触发 Polkit。

### 数据清理

- 打开应用数据目录和日志目录；
- 清除缓存；
- 删除全部本机数据后进程退出；
- 下次启动不会重新创建待删除账号或数据库。

## P2：产品化

- `.desktop` 文件、应用图标、desktop database（bundle 与 DEB/RPM 系统安装布局
  已通过；当前不注册具体 MIME 类型，因此不产生文件管理器候选）；
- MIME/URL handler、分享收件和单实例转发（P2B1 已完成 URL 参数、Dart
  通道握手与单实例 command-line 转发；Linux 不处理 URL 默认打开，不声明
  全局 HTTPS MIME handler；P2B2 已完成显式文件参数收件，不注册具体 MIME
  类型进入文件管理器候选）；
- Linux Preview GitHub Release、DEB/RPM 产物与发布说明；
- 应用内更新识别（Ubuntu/Debian 选 DEB，Fedora 选 RPM，未知发行版回退页面）。

## 验收记录

| 场景 | 结果 | Ubuntu / 桌面 / 显示协议 | 备注 |
| --- | --- | --- | --- |
| 应用启动与主界面 | 初步通过 | 待补充 | 用户真机反馈 |
| Release 构建与启动 smoke | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 当前 P0 adapter 批次运行 6 秒无崩溃；非完整人工验收 |
| 网页登录与 Cookie 落盘 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 真实账号登录成功，关闭登录页后账号自动保存 |
| 桌面/移动个人中心 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 两个个人中心均 100% 加载；移动端中文昵称修改并保存成功 |
| WebView 冷启动恢复 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 重启后账号与“用户名”昵称仍在，个人中心再次加载成功 |
| Secret Service 正常路径 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 账号与 Cookie 可持久化，重启后自动恢复 |
| Secret Service 缺失 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 隔离 D-Bus session 中受控报错并继续运行，原生插件未 abort |
| Secret Service 锁定与重解锁 | 未执行 |  | 未主动锁定真实 keyring；`KeyringLocked` 映射由单元测试与插件错误码覆盖 |
| 本地备份导出 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 格式 3；包含收藏/快速访问/最近使用/设置，不含 Cookie、账号或 WebDAV 密码 |
| 本地恢复与 WebDAV | 通过（自动化） | Ubuntu 26.04.1 / GNOME / Wayland | 恢复 round-trip、webdav single-flight、失败冷却和自动备份测试通过 |
| 文件选择与传输 | 初步通过 | 待补充 | 待专项回归 |
| 默认下载目录 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 默认路径为 `~/下载/LanCloud` |
| 自定义下载目录 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 目录选择与持久化成功，`bp.xml.zip` 实际下载到所选目录 |
| 下载文件重名与路径安全 | 通过（自动化） | Ubuntu 26.04.1 / GNOME / Wayland | 中文/空格/多扩展名保持；重名生成 `(1)`；`../` 不能越出下载目录 |
| 取消下载与断点清理 | 通过（自动化） | Ubuntu 26.04.1 / GNOME / Wayland | 运行中取消后任务移除、`.part` 删除，无最终文件残留 |
| 打开文件 / 定位文件夹 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 四类文件由关联程序打开，目录由文件管理器定位，无关联二进制返回明确失败 |
| 单实例双启动与数据库完整性 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 第二次启动返回 0、仅一个进程；D-Bus 收到 `Activate`，SQLite quick_check 为 `ok` |
| 另存为导出 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 保存的日志 6404 字节、69 行，内容有效；备份导出复用同一保存路径 |
| 文件拖放 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 单文件得到 1 个任务；目录得到 2 个任务并全部上传成功 |
| 本地通知 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | D-Bus 收到真实终态 `Notify`：标题、正文、默认“打开”动作有效，声音已抑制 |
| 打开应用数据目录 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 文件管理器收到 `~/.local/share/com.lancloud.lancloud` |
| 打开运行日志目录 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 优先 `/var/log/lancloud`；普通用户不可写时使用 XDG state 下的 `lancloud/logs` |
| 删除所有数据 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 进程退出；应用数据目录、DB、偏好、自有日志与补删标记清除；外部下载保留 |
| 删除后冷启动 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 回到首次用户协议页，没有恢复账号、设置或传输记录 |
| Linux Polkit 策略安装 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 安装后可弹出系统密码窗口，策略已由真实应用调用 |
| 查看 Cookie / 敏感备份认证 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 成功、取消和密码错误路径均由用户确认 |
| 凭据恢复认证 | 待执行 | Ubuntu 26.04.1 / GNOME / Wayland | 与敏感备份共用恢复 action，需补一次专项确认 |
| Linux Polkit 缺少策略 | 待执行 | 直接运行 bundle | 敏感入口禁用，不显示 Cookie，不生成敏感备份 |
| 文件分享桌面定位 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 文件管理器收到 `~/下载/LanCloud`；文本分享继续走剪贴板 |
| 单实例重复启动与窗口激活 | 通过 | Ubuntu 26.04.1 / GNOME / Wayland | 用户确认显示“已就绪”提示，不会创建新窗口 |
| 单实例并发写入 | 未执行 |  | 待覆盖下载、收藏修改和设置保存期间再次启动 |
| Bundle 桌面入口与图标 | 通过（静态集成） | Ubuntu 26.04.1 / GNOME / Wayland（SSH） | `desktop-file-validate` 无输出；Exec 存在且可执行；GTK 在 48/192/256px 均解析到 hicolor 图标；`update-desktop-database` 成功，当前无 MIME 关联 |
| URL 参数与单实例底层转发 | 通过（隔离 D-Bus） | Ubuntu 26.04.1 / GNOME / Wayland（SSH） | 冷启动携带 URL 后主实例保持运行；第二次启动返回 0 且主实例存活；`dbus-monitor` 捕获 `org.gtk.Application.CommandLine`；Dart 收件测试 3/3 通过 |
| 显式文件参数收件 | 通过（隔离 D-Bus） | Ubuntu 26.04.1 / GNOME / Wayland（SSH） | 冷启动携带中文/空格路径的两个文件后保持运行；第二次启动携带第三个文件返回 0；`org.gtk.Application.CommandLine` 转发成功；Ubuntu 收件测试 3/3 通过 |
| 动态主题色 | 通过（初步） | Ubuntu 26.04.1 / GNOME / Wayland（SSH） | XDG Portal accent-color 返回 `(0.929, 0.357, 0.0)`；GTK `theme_selected_bg_color` 回退返回 `rgb(233,84,32)`；Linux Debug/Release 构建成功，能力与探测测试 177 项通过 |
| DEB 安装、升级与卸载 | 通过 | Ubuntu 26.04.1 / WSL2 x64 / 无桌面（Xvfb） | 合成 `26.1.0-0` 安装后升级到真实 `26.1.0-1`；用户数据与外部下载标记均保留；安装后启动保持运行至 15 秒 timeout（退出码 `124`）；卸载后 `/opt/lancloud/lancloud`、`/usr/bin/lancloud` 与 desktop 文件删除，用户数据和下载标记保留 |
| RPM 安装、升级与卸载 | 通过 | Fedora Linux 44 / WSL2 x64 / 无桌面（Xvfb） | 真实 `26.1.0-1.fc43` 安装后 `rpm -V` 与 `desktop-file-validate` 通过，中英文名称、Exec、图标和 `StartupWMClass` 正确；启动保持运行至 15 秒 timeout（退出码 `124`）；用 `rpmrebuild` 生成仅用于测试的 `26.1.0-2.fc44` 升级后标记保留且再次启动通过；卸载后应用文件删除，用户数据和下载标记保留 |
| Linux 更新产物识别 | 通过（自动化） | Windows 单元测试 / Linux 兼容规则 | Ubuntu、Debian、Linux Mint 识别为 DEB；Fedora 识别为 RPM；RHEL/未知系统不猜测并回退 Release 页面；缺失对应资产同样安全回退 |
