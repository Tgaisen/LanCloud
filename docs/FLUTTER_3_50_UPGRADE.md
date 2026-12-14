# Flutter 与组件栈升级约束

修改 Flutter、Material 组件栈、Android 构建工具或本地化生成器前先读本文。
范围与 Agent 入口以 [AGENTS.md](../AGENTS.md) 为准。

## 当前工具链

| 项目 | 版本 |
| --- | --- |
| Flutter | `3.50.3` stable |
| Dart | `3.14.3`（项目约束 `^3.14.0`） |
| AGP / Gradle / KGP | `9.5.1` / `9.8.2` / `2.4.21` |
| `material_ui` / `m3e_core` / `cupertino_ui` | `1.12.0` / `1.1.6` / `1.1.7` |

当前 AGP / Gradle 高于 Flutter 3.50 发布时列出的已知测试上限。升级 Gradle 或 AGP
时，要重新验证官方工具链是否覆盖目标版本。

## 必须保持的约束

- `material_ui`、`m3e_core`、`cupertino_ui` 成组升级。界面从
  `material_ui` / `cupertino_ui` 导入，MD3E 控件从 `ui/m3e.dart` 获取；不要恢复
  `package:flutter/material.dart` 或框架内 Cupertino 导入。
- 升级组件栈时检查 `RoundedPolygon`、`ColorScheme`、主题和本地化 delegate 的
  同名类型冲突。Dependabot 将三者放在同一组更新。
- 本地化生成结果必须可重复，且生成文件不依赖告警豁免。升级 Flutter 后运行
  `tools\agent.cmd gen-l10n`，确认它仍从 `material_ui` 取得 delegate。
- Flutter 3.50.x 的 `--no-pub` release 构建仍可能保留 `integration_test` 的
  dev 插件注册。Agent、CI 和发布脚本会在实际构建前运行不带 `--no-pub` 的
  `flutter build apk --config-only --release`。保留这一步，直到所用 Flutter
  版本不再需要它；实际 APK 构建仍使用 `--no-pub`。
- Android profile 的标准包名是 `com.lancloud.lancloud.profile`；release 是
  `com.lancloud.lancloud`。不要把包名修正重新做成临时构建脚本补丁。

## 升级检查

1. 更新版本约束，运行 `tools\agent.cmd pub-get` 刷新锁文件。
2. 运行 `tools\agent.cmd gen-l10n`，检查生成差异只包含预期变化。
3. 运行 `tools\agent.cmd format`、`analyze`、`test`。
4. 构建 Android debug，核对三个 ABI 的包名和 versionCode；再构建 profile 和
   release，核对包名与插件注册。
5. 在 Windows 运行构建和 integration smoke，并人工回归 WebView 登录、分享接收、
   后台传输、通知、生物识别和拖放。

`desktop_drop`、`m3e_core` 的 KGP 兼容警告，以及 Windows 插件触发的 MSVC 警告，
目前由现有构建兼容设置处理。升级对应插件后复查是否需要保留。
