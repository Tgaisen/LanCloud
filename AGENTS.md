# AGENTS.md — LanCloud（蓝云）

蓝奏云第三方 Flutter 客户端，个人维护的**生产项目**。当前规模、测试数量和
耗时快照以 `docs/BASELINE.md` 为准，不在这里维护容易过期的行数。改动的默认
要求是「不破坏现有行为」，不是「尽量多写」。

## 动手前先读

| 文档 | 什么时候读 |
| --- | --- |
| `docs/ARCHITECTURE.md` | **每次任务开始**。先查「需求 → 先读哪些文件」表，别整仓乱翻 |
| `docs/BASELINE.md` | 需要判断某个红灯是不是你造成的；当前基线与已知偏差 |
| `docs/BASELINE_HISTORY.md` | 需要追溯历史增量结果或排障时间线 |
| `docs/VERSIONING.md` | 任何涉及版本号的改动 |
| `docs/PROTOCOL.md` | 改 `core/api/` 的网络与协议逻辑 |
| `docs/RIVERPOD_MIGRATION_ASSESSMENT.md` | 需要了解 Riverpod 迁移决策与历史；当前状态约定以本文件和架构文档为准 |
| `docs/FLUTTER_3_50_UPGRADE.md` | 升级 Flutter、Material 组件栈、Android 构建工具或本地化生成器 |
| `docs/DEVICE_ACCEPTANCE.md` | Android 系统选择器、运行时权限、深链或 Share Inbox 相关改动 |
| `docs/LINUX_BUILD.md` | 修改 Linux 平台壳、WebView Linux 后端或在 WSL 中构建运行 |

## 工具链：唯一入口是 `tools\agent.cmd`

`tools\agent.cmd` 是唯一入口。它和本地发布脚本通过 `tools/toolchain.psm1`
共用同一套 Flutter、JDK、Android SDK 与 Pub 环境；`tools\flutter.cmd` 只保留
兼容调用能力。
**不要直接调用 `flutter` / `dart`，也不要绕过 agent.cmd 去调 flutter.cmd 跑日常任务**
——会用到另一套环境（`flutter doctor` 报的是 Android Studio 自带的 JDK 25），出问题极难排查。

```powershell
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd analyze   # 有未提交改动→只分析它们；否则全量
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd test      # 自动推断受影响的测试；推断不出→全量
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd coverage  # 全量测试并生成 coverage\lcov.info
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd golden-update   # 更新 Windows golden 基准图
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd integration-test # 默认在 Windows 跑 integration_test
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd format    # 格式化 lib / test / integration_test / tool，与 CI 一致
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd gen-l10n  # 改完 arb 之后
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd build-android  # 默认 debug + 拆 ABI
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd build-windows  # 默认 debug
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd package-android
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd package-windows
C:\Users\Potato\Desktop\LanCloud\tools\agent.cmd help      # 全部动词
```

其他动词：`pub-get`、`golden-update`、`integration-test`、
`install-build-android`、`install-package-android`、
`logcat`、`devices`，
其余名字（`run`、`doctor`、`emulators`…）透传给 flutter。
`build-*` 只做原始编译；`package-*` 才生成正式分发包并写入 `outputs/`。
两个 `install-*-android` 都会读取已连接设备的主 ABI，只安装匹配的 APK。
`build-android --install` 会在本次构建成功后安装匹配 ABI 的新产物；
`build-android --universal` 用于显式生成不拆 ABI 的 universal APK。
长任务可追加 `--live` 实时输出原生命令日志，例如
`agent.cmd test --live`、`agent.cmd coverage --live`、
`agent.cmd build-android --live --install`；不加时仍只打印摘要。
本地 `build-*` / `package-*` 会注入 `BUILD_TIME`；`GIT_COMMIT` 只允许由
GitHub Actions 的 `GITHUB_SHA` 注入。

- **原样执行，不要追加 `| Select-Object`、`2>&1`、`;` 等修饰，也不要带无关参数。**
  免批准规则对「整条 PowerShell 脚本」做整串相等匹配（Codex 不拆分 `pwsh -Command`
  里的脚本），所以 `agent.cmd analyze lib\ui\x.dart` 这种带参数的写法同样不匹配，
  会弹一次批准。日常请用无参形式——动作由脚本自己判断（看 git 改动 / 推断测试）。
  长任务需要实时输出时只追加脚本定义的 `--live`；常用形式已经登记规则。
- 规则文件：`~/.codex/rules/default.rules`。里面每条规则都带 `match`/`not_match`
  内联测试，**写错会在加载时直接报错**。改完用
  `codex execpolicy check --rules <该文件> -- <pwsh 路径> -Command "<命令>"`
  自检，并重启 Codex 生效。新增 `agent.cmd` 动词时必须同步加一条规则。
- 一律 `--no-pub`（脚本已内置）：隐式 `pub get` 又慢又需要联网，沙箱里会直接失败。
  确实需要装依赖时用 `agent.cmd pub-get`。
  **唯一例外**：Android release 构建前必须先运行
  `flutter build apk --config-only --release`，此时不能加 `--no-pub`，否则 Flutter
  3.50 不会重建 release 插件注册，`integration_test` dev 插件会令
  `compileReleaseJavaWithJavac` 失败；实际 APK 构建仍坚持 `--no-pub`。
- 改完 Dart 文件后先跑 `tools\agent.cmd format`，再跑 analyze / test。CI 使用
  `dart format --output=none --set-exit-if-changed lib test integration_test tool`，
  未格式化会直接失败。
- 全量分析/测试留给人工兜底；你改完只需跑这两个无参命令（已是增量的）。
- 改版本只能 `dart run tool/bump_version.dart`（同时改 `pubspec.yaml` 与
  `lib/core/app_info.dart`，有测试校验）。禁止手改这两个文件的版本行，
  禁止用 `--build-number` 顶 versionCode。
- `tool/` 只放 Dart 脚本，使用 `dart run tool/...`；`tools/` 放 PowerShell、
  CMD 和 Node 等平台工具。两个目录名称接近但职责不同，不要合并。
- 本地 Windows 工具链路径只在 `tools/toolchain.psm1` 中维护；Agent、本地发布
  脚本和 `tools/flutter.cmd` 共用同一套解析结果。
  新增 `tools\agent.cmd` 动词时，必须同时在 `~/.codex/rules/default.rules` 加一条规则。

## 结构

```
lib/main.dart          启动装配（Provider、日志、通知、自动备份/更新）
lib/app.dart           主题构建 + MaterialApp + RootShell（NavigationBar + PageView）
lib/core/              逻辑与平台能力（52 个平铺文件 + 5 个子系统目录）
lib/core/api/          lanzou_client / models / acw_sc_v2
lib/core/data/         app_db(sqflite) / settings_store / account_store / secure_storage
lib/core/transfer/     transfer_manager
lib/core/backup/       backup_service / backup_crypto / webdav_client / webdav_store
lib/core/update/       update_service / release_info / changelog
lib/ui/                页面与组件（40 个平铺文件）
lib/l10n/              arb + 生成文件
tool/                  Dart 仓库工具（版本号、登录检查）
tools/                 Windows 工具链、Agent、构建和发布入口
```

## 依赖锁定（不得擅自增删升降）

- `material_ui`、`m3e_core`、`cupertino_ui` 三件套必须作为一组升级，不再设置
  `material_ui <1.8.0` 的固定上限；升级时检查 `RoundedPolygon`、主题和本地化类型冲突。
- Flutter 3.50 起 Material / Cupertino 设计库正式从框架弃用：用
  `package:material_ui/material_ui.dart` 和 `package:cupertino_ui/cupertino_ui.dart`，
  不存在 `package:flutter/material.dart` 这个导入。MD3E 控件从 `ui/m3e.dart` 取。
- `webview_all` 精确锁定 `1.5.5`；升级前必须回归 Android/Windows 的 Cookie、
  JS Channel、个人中心用户脚本和 Windows WebView2。Linux 仍不进入验收范围。
- 新增第三方依赖：**先问人**，不要直接 `pub add`。

## 代码约定（从现有代码归纳，不是理想规范）

- **语言**：注释、提交信息、UI 文案用中文；标识符用英文。
- **状态**：应用级对象由 `AppEnvironment` 组装，启动/恢复流程由 `AppStartup`
  编排；`TransferManager` 仍由 Riverpod 管理。新增 UI 需要订阅状态时优先
  Riverpod `select(...)` 或 `ValueListenableBuilder`，不要再建立新的宽泛全局通知。
- **弹层**：必须写成 `Future<结果类型?> showXxx(BuildContext context)`，返回带类型的结果；
  参考 `showAppSheet`、`showM3eMenu`、`showLoginSheet`、`showBackupUnlockDialog`。
  **禁止**在 widget 里内联 `showDialog(...)` 临时拼装。
- **导航**：没有路由库，不要引入 `go_router` / `auto_route`。跨页面用 `Navigator.push`。
- **平台分支**：只走 `core/platform_support.dart`，不要在 UI 里裸写 `Platform.isAndroid`。
- **文案**：一律 `AppLocalizations.of(context)!.xxx`，禁止硬编码用户可见字符串。
- **不要让静态分析变红，也不要「压」掉它**：`analysis_options.yaml` 已开启
  `strict-casts` / `strict-inference` / `strict-raw-types`，全仓当前 0 issue，这个基线要保持。
  **禁止**为过检查而加 `// ignore:`、改成 `dynamic`、或把类型断言换成 `as dynamic`。
  确需豁免时，`ignore` 注释必须写明具体理由，并在汇报里单独说明。
- **JSON 解码边界**：`core/api/` 里对 payload 的显式 `as Map` / `as List` 是开发者主动断言，
  不要为了"消除告警"去全量改成 `is` 判断——`strict-casts` 只管 `dynamic` 的隐式下转型，
  显式 `as` 本来就不报。若要做运行时加固，只在解码入口加结构校验，不要散落到调用点。

## 不要碰

- `refs/`（第三方参照源码）、`outputs/`、`build/`、`ohos/`、`.vscode/`
- `lib/l10n/app_localizations*.dart`（生成文件）
- `pubspec.yaml` 与 `lib/core/app_info.dart` 的版本行
- `android/gradle.properties` 里的 `force-version-code-ignoring-abi`
- `lib/core/third_party_licenses.dart` 的登记结构（许可证合规）
- `analysis_options.yaml` 的 `exclude` 列表

## 完成定义（DoD）

1. 跑过 `tools\agent.cmd format`，Dart 文件与 CI 格式检查一致
2. 跑过 `tools\agent.cmd analyze`（有未提交改动时即增量），无新增 issue
3. 跑过 `tools\agent.cmd test` 并通过；它推断不出受影响文件时会跑全量，属正常
4. 触及 `core/api/`、`core/data/`、`core/transfer/`、`core/backup/`、`core/update/`
   的改动**必须**带测试（新增或更新）
5. 若用例总数发生变化，同步 `docs/BASELINE.md` 里的用例数与耗时（标明全量/增量口径）
6. 汇报格式：**改了哪些文件 → 为什么 → 用哪条命令验证、结果如何 → 遗留风险**

没做到 1–4 就别说「完成」。

## 纪律

- 一次只改一个模块。跨 `core` × `ui` 的改动，**先给计划等人确认**再动手。
- 单个任务预计改动超过 5 个文件，停下来先说明拆分方案。
- 第一次进入某个子系统时，先读相关文件再提方案；不要凭印象改。
- 报错先读完整堆栈，禁止「猜一个改一个」。
- 不确定就问；不要默默扩大改动范围。
- 提交信息格式 `type(scope): 中文描述`（如 `fix(transfers): 修复批量删除后的动画重播`）。
  不要直接推 `main`，走分支 + PR。
- 不要自行 `git commit`，除非明确要求。

## 状态管理约定（迁移已完成）

Provider → Riverpod 迁移和 `AppController` 退役已于 2026-10-31 完成。当前架构与
历史决策分别见 `docs/ARCHITECTURE.md` 和 `docs/RIVERPOD_MIGRATION_ASSESSMENT.md`。

- `AppEnvironment` 唯一组装应用级状态与服务；`AppStartup` 编排启动与恢复同步。
- 应用级状态由 Riverpod 管理，不使用 `autoDispose`；页面局部状态可使用
  `autoDispose` / `family`。
- `provider` / `ChangeNotifierProvider` / `AppController` 已删除，不得重新引入；
  如需更换状态管理方案，先单独提出架构决策。
- 高频滚动、动画和下载进度继续使用 `ValueNotifier` + `ValueListenableBuilder`。
- 保持单一状态所有者，不允许同一字段存在两套可写来源。
- 测试优先使用 `ProviderScope`、`ProviderContainer` 和 `AppEnvironment` 注入依赖，
  不要再建立完整应用控制器式宿主。
- 当前使用 `flutter_riverpod 3.5.0`，不要采用 2.x 的 `StateNotifier` 写法。
- 暂不引入 `riverpod_generator` / `riverpod_lint` / `build_runner`；如需 codegen，
  作为独立改动评估依赖和生成文件影响。
- 每个提交保持 `analyze` 0 issue，并通过 `tools\agent.cmd test`。

## 进行中的决策（不要擅自执行）

- **OHOS 适配**：见 `docs/OHOS_ADAPTATION.md`，仓库当前未跟踪 `ohos/` 目录。

## 术语

| 词 | 含义 |
| --- | --- |
| 蓝奏云 | 网盘服务，本项目的对接对象 |
| 分享链接 / 提取码 | 蓝奏云的公开分享形式，需解析出真实下载地址 |
| `folsha2` / `folsha3` | 蓝奏云文件夹相关哈希参数 |
| WebDAV | 备份目标，见 `core/backup/webdav_*` |
| MD3E | Material 3 Expressive，通过 `m3e_core` 提供，入口 `ui/m3e.dart` |
| ACW_SC_V2 | 反爬 cookie 挑战，见 `core/api/acw_sc_v2.dart` |
| RootShell | 主外壳（NavigationBar + PageView），在 `app.dart` |
| 传输中心 | 上传/下载任务页 `ui/transfers_page.dart` + `TransferManager` |
