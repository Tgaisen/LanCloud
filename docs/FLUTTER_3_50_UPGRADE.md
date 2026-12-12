# Flutter 3.50 升级跟进

> 快照日期：2026-12-12。
> 初始升级提交：`fdc46b8 chore(flutter): 升级至 Flutter 3.50`。
> 最近更新：升级至 Flutter 3.50.3，并清理已在 3.50.x 修复的兼容措施。

本文记录 LanCloud 升级到 Flutter 3.50 后的临时兼容措施、必须保持的规则和后续清理项。
以后升级 Flutter 3.50.x、Android Gradle Plugin、Material 组件栈或本地化生成器时，
先检查本文是否仍有未关闭的事项。

## 当前基线

| 项目 | 当前值 |
| --- | --- |
| Flutter | `3.50.3` stable |
| Dart | `3.14.3` |
| DevTools | `2.61.0` |
| AGP / Gradle / KGP | `9.5.1` / `9.8.2` / `2.4.21` |
| `material_ui` | `1.12.0` |
| `m3e_core` | `1.1.6` |
| `cupertino_ui` | `1.1.7` |

Flutter 3.50 的最低 Android 构建要求低于项目当前工具链。但项目使用的 AGP 和 Gradle
高于 Flutter 3.50 源码当时标出的已知测试上限（AGP 9.4、Gradle 9.5.0）。当前 debug
构建通过，但后续升级 Gradle 时不要假设 Flutter 工具链已经覆盖该版本。

## 已完成事项

- `pubspec.yaml` 固定 Flutter `3.50.3`，Dart 约束为 `^3.14.0`。
- `pubspec.lock` 已用 Dart 3.14.3 重新生成。
- 业务界面继续使用 `material_ui` / `m3e_core` / `cupertino_ui`，没有回退到框架内
  Material / Cupertino 导入。
- Flutter 3.50.2 已修复 `gen-l10n` 的 delegate 生成；兼容头已删除，生成文件
  现在从 `material_ui` 获取 `GlobalMaterialLocalizations.delegates`。
- Flutter 3.50.1 已修复 Android profile 包名继承问题；`profile` 已恢复标准
  `applicationIdSuffix` 写法。
- `--no-pub` release 构建仍不能包含正确的 dev dependency 注册，暂保留 Agent、
  CI 与发布脚本的 `--config-only` 兼容步骤。
- Flutter 3.50.3 下全量测试 1113 个用例通过；debug 三 ABI、profile 和
  universal release APK 均构建通过，Windows integration smoke 4 项通过、
  5 个 Android-only 用例跳过。

## 本地化生成器兼容（已解决）

### 历史现象

Flutter 3.50.0 的 `gen-l10n` 模板仍从 `flutter_localizations` 生成：

- `GlobalMaterialLocalizations`
- `GlobalCupertinoLocalizations`

这两个类在 3.50 已标记为过时，因此生成的
`lib/l10n/app_localizations*.dart` 会产生 `deprecated_member_use`。上游问题：
[flutter/flutter#196475](https://github.com/flutter/flutter/issues/196475)。

### 当前状态

- Flutter 3.50.2 已包含上游修复
  [flutter/flutter#191072](https://github.com/flutter/flutter/issues/191072)，
  `#196475` 也已关闭。
- `l10n.yaml` 中用于忽略生成文件告警的 `header` 已删除。
- 在依赖 `material_ui` 的项目中，生成文件现在直接导入：
  `package:material_ui/material_ui.dart`，并把
  `GlobalMaterialLocalizations.delegates` 展开到
  `AppLocalizations.localizationsDelegates`。
- `lib/l10n/delegates.dart` 继续作为应用统一入口，但直接引用生成的 delegate
  列表，不再手工拼接。

### 后续检查

1. 每次升级 Flutter 3.50.x 后运行 `tools\agent.cmd gen-l10n`，确认生成结果可重复。
2. 保持生成文件无 `deprecated_member_use` 豁免，并继续使用 `material_ui` delegate。

## Android profile 包名兼容（已解决）

### 历史现象

Flutter 3.50.0 会把 app 的 build type 通过 `initWith` 复制到插件库。如果
`profile` build type 设置 `applicationIdSuffix = ".profile"`，任意原生插件库都会
报：

```text
Library projects cannot set applicationIdSuffix
```

上游问题：[flutter/flutter#196412](https://github.com/flutter/flutter/issues/196412)。

### 当前状态

- Flutter 3.50.1 已修复插件库错误继承应用 build type 配置的问题，`#196412`
  已关闭。
- `android/app/build.gradle.kts` 已恢复在 `profile` build type 上直接设置
  `applicationIdSuffix = ".profile"`。
- `androidComponents` 现在只负责按 ABI 调整 versionCode。

### 后续回归

- 每次升级 Flutter 3.50.x 后至少构建一次 profile APK，确认包名仍为
  `com.lancloud.lancloud.profile`。
- 2026-12-12 已在 Flutter 3.50.3 下完成回归，`app-profile.apk` 的包名为
  `com.lancloud.lancloud.profile`。
- 不要只验证 debug 配置；这个问题最初会在 debug 任务配置阶段触发，但最终必须验证
  profile 产物。

## Android release dev dependency 注册

### 现象

Flutter 3.50.x 在 `--no-pub` release 构建中会排除 `integration_test` 这类
dev dependency 原生插件，但如果先执行过普通 `flutter pub get`，生成的
`GeneratedPluginRegistrant.java` 仍可能包含：

```text
dev.flutter.plugins.integration_test.IntegrationTestPlugin
```

最终 `compileReleaseJavaWithJavac` 报 package 不存在。上游相关记录：
[flutter/flutter#169336](https://github.com/flutter/flutter/issues/169336) 和
[flutter/flutter#163774](https://github.com/flutter/flutter/issues/163774)。

### 当前处理

- Flutter 3.50.3 未包含该问题修复；上游 `#169336` 与 `#163774` 仍处于打开状态。
- 实际 APK 构建仍使用 `--no-pub`。
- 构建前先执行 `flutter build apk --config-only --release`，且这一步**不能**
  添加 `--no-pub`；否则 Flutter 会跳过 release 平台工具生成。
- CI、`tools\agent.cmd build-android --release` 和 `package-android` 已内置该步骤。
- `integration_test` 继续留在 `dev_dependencies`，不能为了绕过问题改成生产依赖。
- 2026-12-12 已在 Flutter 3.50.3 下完成 release APK 构建，生成的
  `GeneratedPluginRegistrant.java` 不含 `integration_test`。

### 后续检查

- Flutter 修复 `--no-pub` 的 release 插件注册后，删除三处 `--config-only` 兼容步骤。
- 每次升级 Flutter 后至少跑一次 release APK 构建，并确认生成的
  `GeneratedPluginRegistrant.java` 不含 `integration_test`。

## Material 组件栈规则

`material_ui`、`m3e_core`、`cupertino_ui` 必须作为一组升级，但不再设置固定的
`material_ui <1.8.0` 上限。历史上 `material_ui` 1.8 的 `RoundedPolygon` 与
`m3e_core` 1.1.4 存在同名类型冲突；当前已使用 `material_ui 1.12.0`、
`m3e_core 1.1.6` 和 `cupertino_ui 1.1.7`。

后续升级这组依赖时：

- 保持三者版本配套，避免只推进其中一个。
- 检查 `RoundedPolygon`、`ColorScheme`、主题和本地化 delegate 是否出现同名类型冲突。
- 运行 `tools\agent.cmd format`、`analyze`、`test`。
- Dependabot 继续把三者放在同一组中更新，不再对整个 `material_ui` 版本范围做忽略。

## 每次升级 3.50.x 的检查清单

1. 更新 `pubspec.yaml` 中精确的 Flutter 版本。
2. 运行 `tools\agent.cmd pub-get` 生成锁文件。
3. 运行 `tools\agent.cmd gen-l10n`，确认本地化生成 diff 可重复。
4. 运行 `tools\agent.cmd format`、`analyze`、`test`。
5. 运行 `tools\agent.cmd build-android`，核对三个 `app-<abi>-debug.apk`
   的包名与 versionCode。
6. 手动构建 profile，核对 `com.lancloud.lancloud.profile`。
7. 通过 CI 覆盖 Android release/冷启动和 Windows release/启动冒烟。
8. 人工回归网页登录 WebView、分享 Intent、后台传输通知、生物识别和 Windows 拖放。

## 仍需留意

- `--no-pub` release 构建的 dev dependency 注册问题仍未修复；三个
  `--config-only` 兼容步骤必须保留。
- `desktop_drop` 和 `m3e_core` 仍会触发 KGP 未来兼容警告。
- `webview_all 1.5.5` 的 Android / Windows 原生路径需要通过实机回归。
- iOS 不在当前产品验收范围内，升级 Flutter 不改变这一约定。
- OHOS 仍固定在自己的 Flutter 3.47 社区适配线，不要与官方 Flutter 3.50 升级混在一起。
