# 发布与 CI

正式发布由
[`.github/workflows/release.yml`](../.github/workflows/release.yml) 驱动，复用
`tools/release/` 下的校验、构建和发布脚本。各 job 的条件、runner 依赖、路径筛选
和脚本参数以 workflow、脚本参数注释及
[`.github/dependabot.yml`](../.github/dependabot.yml) 为准，本文只列操作流程和
必须守住的安全边界。

完整发布走 CI。本地一键脚本只构建 Android 与 Windows；Linux DEB/RPM 应通过
CI 构建和验证。

## 常规发版

1. 运行 `dart run tool/bump_version.dart` 更新版本号，再提交并推送。
2. 推送到 `main` 且修改了 `pubspec.yaml` 时自动运行 `Release`；其他改动需要
   在 Actions 页面从 `main` 手动运行，或执行：

   ```powershell
   gh workflow run release.yml
   ```

3. 等待校验、Android、Windows、Linux 和发布任务全部成功。
4. 打开 [Releases](https://github.com/Tgaisen/LanCloud/releases)，检查六个二进制
   产物和更新日志，再发布 draft。

合并到 `main` 不再重复运行普通 PR CI，`CI required` 以 PR 的 merge ref 结果为准。
由 `pubspec.yaml` push 自动触发的 Release 不再重复执行格式、分析和全量测试，只做
版本/tag 校验与平台构建；通过 `workflow_dispatch` 手动运行时仍保留完整校验与测试。

自动与手动运行都默认创建 draft。只有确认不需要人工检查时才传
`-f draft=false`。已经正式发布的版本会跳过构建，不能被替换；要重新发布必须递增
版本号。同名 draft 可以直接重跑 workflow 补齐产物。

如果 draft 创建后 `main` 又有提交，可对手动运行显式替换同名草稿：

```powershell
gh workflow run release.yml -f draft=true -f replace_draft=true
```

`replace_draft` 只对手动触发的 draft 生效，发布任务会在全部产物构建成功后再次
确认 Release 仍是 draft，才条件更新 tag 并清理旧草稿中多余的资产。已发布 Release
始终不可替换；草稿若已分发给测试者，或 tag 已被下游使用，应递增版本号。校验和
条件更新逻辑见 `tools/release/validate.ps1`、`publish.ps1` 的注释。

## Android 签名 secrets

在仓库 `Settings → Secrets and variables → Actions` 配置：

| Secret | 内容 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | release keystore 的 Base64 文本 |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | key alias |
| `ANDROID_KEY_PASSWORD` | key 密码 |

在已配置本地签名的机器上，可确认 `android/key.properties` 的 `storeFile` 指向正确
keystore 后上传。相对 `storeFile` 由 Gradle 按 `android/app/` 解析：

```powershell
$keystore = Join-Path $env:USERPROFILE 'secrets\lancloud-release.jks'
$base64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
$base64 | gh secret set ANDROID_KEYSTORE_BASE64
gh secret set ANDROID_KEYSTORE_PASSWORD
gh secret set ANDROID_KEY_ALIAS
gh secret set ANDROID_KEY_PASSWORD
```

后三条会交互式读取输入，不进入 PowerShell 历史。GitHub 不允许回读 secret 原文，
配置后运行一次 `Release`，确认 Android 任务的签名配置和证书指纹校验成功即可。
不要提交 keystore、`key.properties`、密码或 Base64 文本。CI 会对三个 APK 运行
`apksigner` 并核对预期 SHA-256；预期指纹同时记录在 README 和 release workflow。

## 发布边界

- `pubspec.lock` 使用官方 `pub.dev` 生成。CI 固定 `PUB_HOSTED_URL` 并用
  `--enforce-lockfile`、构建阶段 `--no-pub` 锁定依赖。切换镜像时必须同步重建
  lockfile，不能只改环境变量。
- 发布只需要 GitHub 内置 `GITHUB_TOKEN`。默认权限为只读，只有创建 Release 的
  job 显式申请 `contents: write`；不要改成全局写权限或增加长期个人令牌。
- 依赖更新、CI 路径筛选和产物启动 smoke 分别由 `.github/dependabot.yml` 与
  `.github/workflows/` 维护；修改这些规则时直接改配置和对应脚本，不在本文复制。

## 产物

完整发布包含：

```text
LanCloud_android_<版本>_arm64-v8a.apk
LanCloud_android_<版本>_armeabi-v7a.apk
LanCloud_android_<版本>_x86_64.apk
LanCloud_windows_<版本>_x64_portable.zip
LanCloud_linux_<版本>_amd64.deb
LanCloud_linux_<版本>_x86_64.rpm
```

Linux 功能未经完整验证；CI 安装和 headless 启动通过不等于完成正式功能验收。
GitHub Release 页面直接展示每个资产的 SHA-256，不再生成 `SHA256SUMS.txt`。
Windows 便携版内嵌网页仍依赖系统 WebView2。

发布说明默认由 `gh --generate-notes` 生成；分类和显式覆盖见
[RELEASE_NOTES.md](RELEASE_NOTES.md)。

## 本地发布

本地入口为 `tools/release.ps1`，默认同样创建 draft：

```powershell
powershell -ExecutionPolicy Bypass -File tools/release.ps1
```

参数和示例写在脚本开头的帮助注释中，可用
`Get-Help .\tools\release.ps1 -Detailed` 查看。脚本会检查工作区、推送状态和 tag
冲突；CI 会基于 `main` 提交构建，并在全部产物齐全后创建 tag。
