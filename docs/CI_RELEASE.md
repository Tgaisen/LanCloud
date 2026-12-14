# 发布 CI

GitHub Actions 的发布流程由 [`.github/workflows/release.yml`](../.github/workflows/release.yml)
驱动，复用 `tools/release/` 下的脚本：

| 阶段 | 本地脚本 | CI 任务 |
| --- | --- | --- |
| 校验 | `tools/release/validate.ps1` | `validate` |
| Android 构建 | `tools/release/build_android.ps1` | `android` |
| Linux Preview 构建 | `tools/release/build_linux_deb.sh` / `build_linux_rpm.sh` | `linux` |
| Windows 构建 | `tools/release/build_windows.ps1` | `windows` |
| 产物发布 | `tools/release/publish.ps1` | `release` |

发版流程拆成校验、Android、Windows、Linux Preview 构建和产物发布；日常发版走
CI，本地脚本复用校验与 Android/Windows 构建。

`linux/` 复用独立 CI 构建 DEB/RPM，安装后执行 15 秒启动 smoke；两类产物进入
GitHub Release，并在发布说明中标记为 Linux Preview。步骤见
[LINUX_BUILD.md](LINUX_BUILD.md)。

`tools/release.ps1` 仍然保留，作为本地一键发版的编排入口；日常构建与发布
统一使用 `tools\agent.cmd` 和 `tools/release/` 下的正式脚本。

## 触发方式

- **自动**：推送到 `main` 且修改了 `pubspec.yaml` 时运行
  [Release workflow](https://github.com/Tgaisen/LanCloud/actions/workflows/release.yml)
  的校验；当前版本尚未发布时才构建并创建 draft Release，已发布版本会直接跳过。
- **手动**：在 Actions 页面从 `main` 运行 `Release`，或执行：

  ```powershell
  gh workflow run release.yml -f draft=true
  ```

自动和手动触发都**默认创建 draft Release**。构建完成后到 GitHub Releases
页面检查产物和说明，确认无误再点发布。

只有确认不需要人工检查时，才用 `-f draft=false` 直接发布。手动运行时请选择
`main` 分支。

如果运行一个已经发布过的版本，校验阶段会识别出来并跳过后续构建；
如果同名 Release 还是 draft，重新运行会覆盖上传产物，便于修复失败任务。

如果同名 draft 创建后 main 又有了新提交，可以在手动触发时显式替换 draft：

```powershell
gh workflow run release.yml -f draft=true -f replace_draft=true
```

`replace_draft` 默认关闭，并且只在手动触发、`draft=true` 时生效。校验 job 只有
只读权限，可能看不到 draft，因此显式替换时会先放行构建；Android、Windows
和 Linux 都构建成功后，有写权限的发布任务会再次确认 Release 仍是 draft，再通过
`--force-with-lease` 把 tag 条件更新到本次提交。替换时会清理旧 draft 中不属于
本次产物清单的文件，Release 仍保持 draft，不会直接公开。

已正式发布的版本始终不可替换。如果旧 draft 已经分发给测试者，或同名 tag 已被
下游使用，应递增版本号，不要复用该版本。

注意：只有修改 `pubspec.yaml` 的 `main` push 会自动触发 Release。普通代码、
文档和依赖更新不会启动发布流程；需要提前构建时使用手动触发。

### 最短发版流程

1. 运行 `dart run tool/bump_version.dart` 更新版本号，确认
   `pubspec.yaml` 与 `lib/core/app_info.dart` 一致。
2. 提交并推送到 `main`。
3. 等待 `Release` workflow 的校验、Android、Windows、Linux 和发布任务全部成功。
4. 打开 [Releases](https://github.com/Tgaisen/LanCloud/releases)，检查六个
   二进制产物、Linux Preview 说明和更新日志，确认后点击发布。

如果构建失败，修复后重新运行整个 workflow；详见下面的常见问题。

## 必需的 Android 签名 secrets

CI 没有本地的 `android/key.properties`，因此必须在仓库
`Settings → Secrets and variables → Actions` 中配置以下 secrets：

| Secret | 内容 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | release keystore 的 Base64 文本 |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | key alias |
| `ANDROID_KEY_PASSWORD` | key 密码 |

在已配置好本地签名的机器上，可以用 GitHub CLI 上传。先确认
`android/key.properties` 里的 `storeFile` 指向正确的 keystore：

```powershell
$keystore = Join-Path $env:USERPROFILE 'secrets\lancloud-release.jks'  # 换成 storeFile 指向的文件
$base64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
$base64 | gh secret set ANDROID_KEYSTORE_BASE64

# 下面三条会交互式读取，不会把密码写进 PowerShell 历史
gh secret set ANDROID_KEYSTORE_PASSWORD
gh secret set ANDROID_KEY_ALIAS
gh secret set ANDROID_KEY_PASSWORD
```

`key.properties` 里的 `storeFile` 如果是相对路径，Gradle 会按
`android/app/` 解析；按上面的方式上传时请确认实际指向的文件。

GitHub 不允许重新读取 secret 原文。配置完成后，最直接的验证方式是运行一次
`Release` workflow，确认 Android 任务的「配置 release 签名」和「构建并校验签名」
两步都成功；后者会实际检查证书 SHA-256。

不要把 keystore、`key.properties`、Base64 文本或密码提交到仓库。
Android 构建结束后会逐个用 `apksigner` 校验三个 APK 的证书 SHA-256，
任一指纹不匹配都会直接失败，避免漏配签名时把 debug 签名的包发出去。

上传完成后请删除临时生成的 Base64 文本（例如
`android/app/keystore.base64.txt`）。该路径已经加入 `.gitignore`，但它仍然是
签名私钥的可还原副本。

## 依赖锁定与 Android 启动回归

`pubspec.lock` 使用官方 `pub.dev` 源生成。CI workflow 固定设置
`PUB_HOSTED_URL=https://pub.dev`，并用 `flutter pub get --enforce-lockfile`
取依赖；两个构建脚本也会给 `flutter build` 传 `--no-pub`，避免构建阶段再次
解析依赖。不要删掉这些保护，否则不同包源下的 lockfile 会被视为另一套
依赖来源，导致 CI 无法按锁定版本解析。

如果以后需要临时切换到 Pub 镜像，必须同时修改 workflow 的
`PUB_HOSTED_URL` 并重新生成 `pubspec.lock`；只改环境变量而不重建 lockfile
会使 `--enforce-lockfile` 失败。

Flutter SDK 缓存会在 PR 中复用，但按 `pubspec.lock` 生成、绑定到 PR merge ref
的 Pub 缓存只在 `push` 事件写入，避免每个 PR 都留下一份约 120 MB 的一次性
缓存。PR 获取依赖略慢，仓库缓存总额更稳定。

`pubspec.yaml` 要求 `shared_preferences_android` 至少为 `2.5.2`。2.5.0/2.5.1
的 release/R8 构建会丢掉 JNI 使用的 Kotlin 挂起方法签名，启动时
`SharedPreferencesApiRegistrar.getAll` 抛出 `NoSuchMethodError`，界面会永久
停在启动页。2.5.2 通过 consumer R8 rules 保留 JNI 反射使用的 Kotlin 类；
后续再升级该包时仍必须生成新的 release APK，并在 Android 真机或模拟器上
实际冷启动验证：

```text
https://github.com/flutter/flutter/issues/194649
```

## 依赖自动更新

Dependabot 配置位于 [`.github/dependabot.yml`](../.github/dependabot.yml)，
每周一上午按 Asia/Shanghai 时区检查以下依赖：

| 生态 | 范围 | 更新策略 |
| --- | --- | --- |
| Pub | `pubspec.yaml` / `pubspec.lock` | minor 与 patch 合并；major 单独开 PR |
| Gradle | `android/` | minor 与 patch 合并；major 单独开 PR |
| GitHub Actions | `.github/workflows/` | 全部 action 合并到一个 PR |

Dependabot 只负责创建或更新 PR，不自动合并。Pub 依赖 PR 会运行现有
`CI: Flutter`；改动 `android/`、`pubspec.yaml` 或 `pubspec.lock` 的 PR
会在同一个 workflow 中额外运行 Android release/R8 构建，避免 Gradle 和
插件升级只通过静态分析。
该检查不读取发布签名 secrets；本地和 CI 缺少正式签名时按项目现有逻辑生成
debug 签名 APK，只用于编译验证，不会上传或发布。

配置合入默认分支后才会生效，不需要额外 secret 或个人访问令牌。本仓库已在
`Settings → Code security` 中启用 Dependabot alerts 和 security updates；
重建仓库或迁移到新仓库时需要重新启用这两项。

Flutter 版本以 `pubspec.yaml` 的 `environment.flutter` 为唯一来源，所有
workflow 都通过 `flutter-version-file` 读取。单独的 Material UI 组件栈
（`material_ui`、`m3e_core`、`cupertino_ui`）会独立分组，避免与普通
minor/patch 更新互相阻塞。

## Actions 质量检查

- `CI: Flutter` 会根据改动路径统一调度 Flutter、Android、Linux、Windows 和
  Workflow Lint；只有全部命中或跳过都符合预期时，`CI required` 才会成功。
- Workflow Lint 在 `.github/**` 或 `tools/**` 改动时运行 Actionlint、YAML
  语法检查，并用 PowerShell Parser 检查 `tools` 下的脚本语法；Android 与
  Windows 的工具安装步骤分别由 `.github/actions/setup-*` 共用。
- 纯文档、`.github/**` 或 `tools/**` 改动不会额外运行完整的 Flutter
  format/analyze/test，相关脚本由 Workflow Lint 覆盖。
- `CI: Dependency Review` 在每个 PR 检查新引入的依赖漏洞，高危问题会阻止合并。
- `CI: Cache Cleanup` 每周删除超过 14 天、属于 PR merge ref 的一次性缓存，
  保留 main 分支和长期 Flutter SDK 缓存。
- `CI: Flutter` 在 `windows/**`、`pubspec.yaml`、`pubspec.lock` 或对应
  workflow 改动时执行 Windows release 构建，避免原生插件问题拖到正式发版
  才暴露。构建 job 会上传与正式发布结构一致的 `windows-portable` 便携版
  Artifact，独立的冒烟 job 下载解压后执行 15 秒启动检查，便于单独定位构建
  或启动问题。
- `CI: Flutter` 在 `linux/**`、应用图标、Linux 打包脚本、依赖锁或对应
  workflow 改动时执行 Linux release 构建：Ubuntu 生成并安装 DEB，Fedora 43
  容器生成并安装 RPM；两条链都会在 Xvfb/DBus 会话中确认应用持续运行 15 秒。
  正式 Release workflow 复用该任务，并把 DEB/RPM 上传到 GitHub Release。
- Linux 产物标记为 Preview；CI 构建成功不代表已完成与 Android、Windows
  相同范围的产品验收。
- 仓库默认 `GITHUB_TOKEN` 权限应为只读；只有创建 Release 的任务显式申请
  `contents: write`。

## 权限与运行环境

- workflow 使用 GitHub Actions 内置的 `GITHUB_TOKEN`，并声明
  `contents: write`，用于创建 tag 和 Release；不需要额外的 Personal Access Token。
- Android 在 `ubuntu-latest` 构建，安装 JDK 17、Android SDK Platform 37.0、
  build-tools 36.0.0、NDK 28.2.13676358 和 CMake 3.22.1。Android 15/17
  启动白屏已定位为依赖解析问题，不是 Linux 构建链问题，因此不需要固定到
  Windows runner。原生或依赖相关 PR 会用 x86_64 release APK 在 API 31
  模拟器上执行冷启动冒烟。
- Windows 在 `windows-latest` 构建，workflow 会启用开发者模式并准备 NuGet，
  以支持 Flutter 插件符号链接和 WebView2 SDK。CI 构建和 Release 便携包都会
  启动进程并检查存活 15 秒，提前退出会打印日志并失败。
- NuGet CLI 固定为 `7.9.0` 并在执行前校验 SHA-256；不使用可变 URL
  `.../latest/nuget.exe`。
- 首次运行需要下载 SDK、Gradle、Flutter 引擎等冷缓存内容，通常比后续运行慢；
  当前实测整条 Release workflow 约 13–20 分钟。任务显示进行中但暂时没有
  新日志时，先等待构建步骤完成。
- tag 只在 Android、Windows 和 Linux 都构建成功后的 `release` job 中创建；
  如果上传阶段失败，tag 或 draft 可能已经存在，重跑同一个 workflow 会补齐或
  覆盖产物。

## 产物

成功后会得到六个二进制产物：

```text
LanCloud_android_<版本>_arm64-v8a.apk
LanCloud_android_<版本>_armeabi-v7a.apk
LanCloud_android_<版本>_x86_64.apk
LanCloud_windows_<版本>_x64_portable.zip
LanCloud_linux_<版本>_amd64.deb
LanCloud_linux_<版本>_x86_64.rpm
```

GitHub Release 页面会直接展示每个资产的 SHA-256，因此不再额外生成和上传
`SHA256SUMS.txt`。重跑已有 draft 时，发布会清理历史遗留的校验和文件。

Windows 产物是绿色便携版，解压后运行；内嵌网页功能仍需要系统安装 WebView2
运行时。构建目录中的 `lancloud.exe.WebView2` 属于本机运行数据，不会被打进
发布 zip。

Linux DEB/RPM 只提供 x86_64。当前理论支持范围为 Ubuntu 24.04+ / Debian 13+
与 Fedora 43/44；实测环境包括 Ubuntu 26.04.1、Fedora 44 WSL2 和 Fedora 43
构建容器。RHEL 与其他发行版暂不承诺。应用会读取 `/etc/os-release` 选择
DEB 或 RPM，无法可靠识别时回退 Release 页面。

构建时间会写入「关于 → 构建信息」和「相关信息」的 `BUILD_TIME`。本地
`build-*` / `package-*` 只注入构建时间；`GIT_COMMIT` 只由 GitHub Actions
根据 `GITHUB_SHA` 注入，本地构建不会把工作区 HEAD 当作发布提交号。

## 本地发版

本地流程与 CI 共用同一组脚本：

```powershell
# 校验 + Android + Windows + 创建 draft Release
powershell -ExecutionPolicy Bypass -File tools/release.ps1

# 确认无需人工检查时，直接创建正式 Release
powershell -ExecutionPolicy Bypass -File tools/release.ps1 -Draft:$false

# 只做检查，不构建、不发布
powershell -ExecutionPolicy Bypass -File tools/release.ps1 -DryRun
```

常用参数：

| 参数 | 用途 |
| --- | --- |
| `-Draft:$false` | 跳过草稿，直接创建正式 Release |
| `-SkipTests` | 跳过格式检查、静态分析和测试 |
| `-SkipWindows` | 只构建 Android |
| `-SkipAndroid` | 只构建 Windows |
| `-DryRun` | 只打印将执行的命令 |
| `-NotesFile <路径>` | 指定手写发布说明 |

本地发布会检查工作区是否干净、`HEAD` 是否已经推送到 `origin/main`，以及
远端 tag 是否已经存在。CI 会从 `main` 的提交直接构建，不需要你在本地手动
打 tag 或推送 tag；`release` job 会在产物齐全后创建并推送 `v<版本>`。

本地 Windows 一键发布只构建 Android 与 Windows；完整 Linux Preview Release
应使用 GitHub Actions。若直接调用 `publish.ps1` 并要求 Linux 资产，可传
`-RequireLinux:$true`，脚本会校验恰好存在一个 DEB 和一个 RPM。

本地脚本和 CI 都默认创建 draft Release，避免误公开。确认产物和说明后，再到
GitHub Releases 页面点击发布。

## 发布说明

发布说明以 GitHub Releases 为唯一归档，不再在仓库中保存各版本副本。CI 和本地
默认都使用 `gh --generate-notes`，分类规则见
[`.github/release.yml`](../.github/release.yml)。

Release CI 会在自动生成的说明末尾追加固定的 `## Linux Preview` 小节，声明
当前支持范围与验收边界；已存在的小节不会重复追加。

需要临时覆盖时，可给 `tools/release.ps1` 或 `tools/release/publish.ps1` 传入
显式的 `-NotesFile <路径>`。文件格式和 App 更新日志的截取约定见
[RELEASE_NOTES.md](RELEASE_NOTES.md)。

## 常见问题

**Android 任务报缺少 secret**：按上面的表格配置四个 secrets，然后重新运行
workflow。

**版本已经发过，工作流被跳过**：这是预期行为。当前 tag 对应的 Release 已经
正式发布时会输出 `should_release=false`，不允许再次替换。要发新版本，先运行
`dart run tool/bump_version.dart` 并提交版本号变化。

**同名 draft 期间改了代码，怎么复用版本号**：手动运行 `Release`，同时选择
`draft=true`、`replace_draft=true`。普通 push 和默认手动触发仍要求 tag 与本次
提交一致，不会静默移动 tag。

**CI 失败了怎么重跑**：在 Actions 页面打开对应的 `Release` run，选择
`Re-run all jobs`；也可以执行 `gh run rerun <run-id>`。重新运行会基于同一个
提交重建产物，并补齐同名 draft Release。

**Windows 构建找不到 Visual Studio / NuGet**：本地先按
`tools/release/build_windows.ps1` 开头的提示安装 C++ 工作负载和 NuGet；
CI 使用托管 runner，不需要本地配置。

**Release 是 draft，怎么发布**：打开 Releases 页面，检查六个二进制产物、
Linux Preview 说明和更新日志后点击发布。draft 不会被普通用户看到，也不会被
更新检查当作正式版本。

**构建很慢或看起来没有日志**：首次运行要下载 SDK、Gradle 和 Flutter 引擎，
构建步骤可能长时间没有新日志。当前实测整条流程约 13–20 分钟，先看 job
是否仍在 `in_progress`，不要急着取消。
