# AGENTS.md — LanCloud（蓝云）

蓝奏云第三方 Flutter 客户端，个人维护的生产项目。默认保持现有行为；改动应聚焦
当前问题，不顺手扩大范围。

## 先读什么

| 场景 | 文档 |
| --- | --- |
| 每次任务开始 | `docs/ARCHITECTURE.md`，从“需求 → 先读文件”定位入口 |
| 判断测试红灯或已知限制 | `docs/BASELINE.md` |
| 修改版本号 | `docs/VERSIONING.md` |
| 修改网络或协议逻辑 | `docs/PROTOCOL.md` |
| 升级 Flutter、Material 组件栈或 Android 构建工具 | `docs/FLUTTER_3_50_UPGRADE.md` |
| 修改 Android 选择器、权限、深链或分享接收 | `docs/MANUAL_ACCEPTANCE.md` |
| 修改 Linux 平台壳、构建或桌面能力 | `docs/MANUAL_ACCEPTANCE.md`、`docs/PLATFORM_COMPATIBILITY.md` |
| 修改发布流程或发布说明 | `docs/CI_RELEASE.md`、`docs/RELEASE_NOTES.md` |

## 工具链

日常任务只通过 `tools\agent.cmd` 执行。它与发布脚本共用
`tools/toolchain.psm1` 解析出的 Flutter、JDK、Android SDK 和 Pub 环境。不要直接
调用 `flutter`、`dart` 或兼容入口 `tools\flutter.cmd`；版本脚本是明确例外。

```powershell
tools\agent.cmd help          # 动词、选项与构建/安装说明
tools\agent.cmd pub-get       # 需要安装或刷新依赖时
tools\agent.cmd format
tools\agent.cmd analyze
tools\agent.cmd test          # 按改动选测；仅有无关非 Dart 改动时跳过
tools\agent.cmd test test\favorites_page_test.dart  # 调试阶段仅跑相关用例
tools\agent.cmd test --full   # 强制全量
tools\agent.cmd gen-l10n      # 修改 arb 后
```

- 命令不接管道。调试阶段可用 `tools\agent.cmd test <测试文件...>` 只跑相关用例，
  缩短定位失败的反馈回路；验证通过后，交付前仍须执行下方完整标准门禁。
  `analyze` 按工作区改动选择增量范围，未改 `lib` 时跑全量。不带范围参数的标准
  `test` 按 Dart 改动映射受影响用例；仅涉及文档、CI、平台构建配置或工具脚本等
  无关改动时跳过，需要强制全量时使用 `tools\agent.cmd test --full`。`pubspec.*`、
  本地化文案、资源等全局测试输入变化或 Dart 改动无法映射时会自动跑全量，标准
  门禁仍须完整执行。
- `format` 只格式化 Dart；改了 Dart 后先格式化，再运行 `analyze` 和 `test`。
  CI 检查 `lib test integration_test tool` 是否已格式化。
- 日常命令已内置 `--no-pub`。安装依赖用 `pub-get`，不要再让其他命令隐式更新。
- `build-*` 只编译，`package-*` 才生成正式分发包并写入 `outputs/`。具体安装与
  ABI 选项见 `tools\agent.cmd help`。Android release 的 `--config-only` 兼容步骤
  由脚本处理，原因和移除条件见 `docs/FLUTTER_3_50_UPGRADE.md`。
- `tool/` 只放 Dart 仓库脚本，用 `dart run tool/...` 调用；`tools/` 放 PowerShell、
  CMD 和 Node 等平台工具。
- 版本号只能运行 `dart run tool/bump_version.dart` 修改。不要手改 `pubspec.yaml`
  或 `lib/core/app_info.dart` 的版本行，也不要用 `--build-number` 代替 versionCode。

## 依赖与平台约束

- `material_ui`、`m3e_core`、`cupertino_ui` 必须成组升级。Flutter 3.50 起分别
  从 `material_ui`、`cupertino_ui` 导入设计库，MD3E 控件统一从 `ui/m3e.dart`
  取；不要恢复框架内的 Material / Cupertino 导入。
- `webview_all` 固定为 `1.5.5`。升级前必须回归 Android、Windows 的 Cookie、
  JS Channel、个人中心用户脚本和 Windows WebView2。
- 新增第三方依赖前先征得同意，不要直接运行 `pub add`。
- 产品能力按 `PlatformCapabilities` 判断，未知平台默认关闭；Android ABI 等底层
  探测留在 `PlatformSupport` 或专用适配器。输入形态用 `PointerSupport` 与可用
  宽度判断。业务 UI 不直接写 `Platform.is*`。
- 当前交付平台是 Android、Windows、Linux；Linux 功能未经完整验证，仍需按
  `docs/MANUAL_ACCEPTANCE.md` 记录人工验收。iOS 只保留 Flutter 平台壳，没有
  `macos/` 或 `web/`。HarmonyOS NEXT 已搁置，不创建 `ohos/`，也不提前接入相关
  插件或发布配置。

## 代码约定

- 注释、提交信息、UI 文案用中文，标识符用英文。用户可见文案使用
  `AppLocalizations.of(context)!.xxx`；模板是 `app_zh.arb`，中英文同步修改。
- Widget 测试断言不得复制用户可见文案。标题、按钮、菜单、Tooltip、语义标签和
  错误提示统一通过 `testL10n`（`test/support/l10n_test_support.dart`）或与当前
  `Locale` 对应的 `lookupAppLocalizations(locale)` 读取；行为定位优先使用 key、
  控件类型、图标或语义角色。文件名、目录名、服务端原文、协议样例和旧数据兼容值
  可以硬编码；纯组件测试的合成标签不要复用真实界面文案。确需保留与当前 ARB 相同
  的字面量时，在该行或上一行注明 `// l10n-ignore: 具体原因`，守卫为
  `test/localization_copy_usage_guard_test.dart`。
- 文本输入与可选内容必须显式接入桌面右键菜单：`TextField`、`TextFormField`、
  `SelectableText` 传 `contextMenuBuilder: m3eEditableTextContextMenuBuilder`，
  `SelectionArea` 传 `contextMenuBuilder: m3eSelectableRegionContextMenuBuilder`；
  builder 定义在 `lib/ui/m3e.dart`，遗漏或配错会被
  `test/text_context_menu_usage_guard_test.dart` 拦截。
- 文档和测试示例使用仓库相对路径、环境变量或明确的合成占位数据，不写入真实
  本机用户名、家目录、设备名、账号或网盘目录标识，也不放本机日志和截图路径。
  需要验证平台绝对路径时，使用明显虚构的通用路径。
- 应用级状态统一由 Riverpod 管理，应用级 provider 不使用 `autoDispose`。
  `AppEnvironment` 只组装并持有应用对象，`AppStartup` 编排启动与存储重载，
  `AppCompositionRoot` 把已初始化对象绑定到容器，不触发启动副作用。
  页面局部状态可以留在页面或使用 `autoDispose` / `family`。
- 页面按变化范围订阅：优先 `select(...)`、`ValueListenableBuilder`，高频进度、
  滚动和动画继续用 `ValueNotifier`。不要新建宽泛的全局通知或第二套可写状态。
- 弹层统一封装为 `Future<结果类型?> showXxx(BuildContext context)`，返回类型化
  结果；不要在 widget 内联拼接 `showDialog(...)`。
- 项目没有路由库。跨页面用 `Navigator.push`，页面内切换由现有外壳状态处理，
  不要引入 `go_router` 或 `auto_route`。
- 分析保持 0 issue。禁止用 `ignore`、`dynamic` 或 `as dynamic` 压过
  `strict-casts`、`strict-inference`、`strict-raw-types`；确需豁免时写明具体理由，
  并在交付时单独说明。
- `core/api/` 的显式 JSON 断言是解码边界的一部分。需要运行时结构校验时放在入口，
  不要散落到调用点。

## 边界与交付

不要修改 `refs/`、`outputs/`、`build/`、`ohos/`、`.vscode/`、生成的
`lib/l10n/app_localizations*.dart`、`android/gradle.properties` 中的
`force-version-code-ignoring-abi`、`lib/core/third_party_licenses.dart` 的登记结构，
以及 `analysis_options.yaml` 的 `exclude` 列表。

一次只改一个模块。跨 `core` 与 `ui` 的改动先给计划；预计超过 5 个文件时先说明
拆分方案。触及 `core/api/`、`core/data/`、`core/transfer/`、`core/backup/` 或
`core/update/` 时必须补对应测试。不要自行提交或推送。

交付前依次运行：

```powershell
tools\agent.cmd format
tools\agent.cmd analyze
tools\agent.cmd test
```

前三项是完成门槛；用例总数变化时同步更新 `docs/BASELINE.md`。汇报写清修改文件、
原因、验证命令与结果、遗留风险。
