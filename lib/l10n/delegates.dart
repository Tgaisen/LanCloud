import 'package:flutter/widgets.dart';

import 'app_localizations.dart';

/// 应用的本地化 delegate 列表。
///
/// Flutter 3.50.2 起，`gen-l10n` 会根据依赖从 `material_ui` 生成
/// `GlobalMaterialLocalizations.delegates`，其中已经包含 Cupertino 与 Widgets
/// delegate。这里保留具名入口，供应用统一引用生成的 delegate 列表。
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates =
    AppLocalizations.localizationsDelegates;
