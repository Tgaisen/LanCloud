import 'package:flutter/widgets.dart';
import 'package:lancloud/l10n/app_localizations.dart';

/// 测试断言默认读取的简体中文文案。
///
/// 直接使用 `gen-l10n` 的最新产物，文案调整后测试无需同步修改期望字符串。
final AppLocalizations testL10n = lookupAppLocalizations(const Locale('zh'));
