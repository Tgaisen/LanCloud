import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data/settings_store.dart';
import 'data/settings_store_provider.dart';
import 'dynamic_color_support.dart';
import 'system_motion.dart';

typedef DynamicColorSchemesLoader = Future<DynamicColorSchemes?> Function({
  bool refresh,
});

/// 主题、动态取色和全局动画设置的明确读写入口。
class ThemeSettingsState {
  ThemeSettingsState(
    this.store, {
    DynamicColorSchemesLoader? dynamicColorLoader,
  }) : _dynamicColorLoader = dynamicColorLoader ?? _loadDynamicColorSchemes;

  static Future<DynamicColorSchemes?> _loadDynamicColorSchemes({
    bool refresh = false,
  }) => DynamicColorSupport.resolve(refresh: refresh);

  final SettingsStore store;
  final DynamicColorSchemesLoader _dynamicColorLoader;
  final ValueNotifier<int> revision = ValueNotifier(0);

  DynamicColorSchemes? _dynamicColorSchemes;
  Future<DynamicColorSchemes?>? _dynamicColorLoad;

  String get themeMode => store.themeMode;
  int get themeSeed => store.themeSeed;
  bool get oledBlack => store.oledBlack;
  bool get dynamicColor => store.dynamicColor;
  bool get dynamicColorChosen => store.dynamicColorChosen;
  String get motionMode => store.motionMode;

  /// 当前设置下、指定亮度应使用的系统动态色板。
  ///
  /// 未选择动态取色、或系统色尚未解析完成时返回 null，主题会回退到手动 seed。
  ColorScheme? dynamicColorSchemeFor(Brightness brightness) {
    if (!dynamicColor) return null;
    return _dynamicColorSchemes?.forBrightness(brightness);
  }

  Future<void> setThemeMode(String value) async {
    await store.setThemeMode(value);
    revision.value += 1;
  }

  Future<void> setThemeSeed(int value) async {
    await store.setThemeSeed(value);
    revision.value += 1;
  }

  Future<void> setOledBlack(bool value) async {
    await store.setOledBlack(value);
    revision.value += 1;
  }

  Future<void> setDynamicColor(bool value) async {
    // 先确保系统色板已就绪，再落盘并通知根组件重建，避免首帧或切换时
    // 短暂落回手动颜色。取色失败时仍保留原有回退到 seed 的行为。
    if (value) await _ensureDynamicColorSchemes();
    await store.setDynamicColor(value);
    revision.value += 1;
  }

  /// 读取系统动态色板；并发调用复用同一个请求，失败结果不长期缓存。
  Future<DynamicColorSchemes?> _ensureDynamicColorSchemes({
    bool refresh = false,
  }) {
    final existing = _dynamicColorSchemes;
    if (!refresh && existing != null) return Future.value(existing);
    if (!refresh) {
      final pending = _dynamicColorLoad;
      if (pending != null) return pending;
    }
    late final Future<DynamicColorSchemes?> loading;
    loading = _readDynamicColorSchemes(refresh: refresh)
        .then((schemes) {
          if (schemes != null || refresh) _dynamicColorSchemes = schemes;
          return schemes;
        })
        .whenComplete(() {
          if (identical(_dynamicColorLoad, loading)) {
            _dynamicColorLoad = null;
          }
        });
    _dynamicColorLoad = loading;
    return loading;
  }

  Future<DynamicColorSchemes?> _readDynamicColorSchemes({
    required bool refresh,
  }) async {
    try {
      return await _dynamicColorLoader(refresh: refresh);
    } catch (_) {
      return null;
    }
  }

  /// 启动早期预热系统主题色，与存储加载并行执行。
  Future<DynamicColorSchemes?> warmUpDynamicColor() =>
      _ensureDynamicColorSchemes();

  /// 首帧前按当前设置准备系统主题色。
  ///
  /// 已选择跟随系统时等待取色结果，让首帧直接使用系统色；从未选择过时若系统
  /// 支持则自动开启并等待取色；用户已明确选择固定颜色时不阻塞首帧。
  Future<void> prepareDynamicColorForStartup() async {
    final loading = _ensureDynamicColorSchemes();
    if (dynamicColor) {
      await loading;
      return;
    }
    if (dynamicColorChosen) return;
    final schemes = await loading;
    if (schemes == null) return;
    if (dynamicColorChosen || dynamicColor) return;
    await setDynamicColor(true);
  }

  /// 设备支持动态取色且用户从未手动选择时，默认开启一次。
  Future<void> enableDynamicColorIfUnset() async {
    if (dynamicColorChosen || dynamicColor) return;
    final schemes = await _ensureDynamicColorSchemes();
    if (schemes == null) return;
    // 探测期间用户可能已经手动选择。
    if (dynamicColorChosen || dynamicColor) return;
    await setDynamicColor(true);
  }

  /// 备份恢复后重新校验系统主题色；不支持时落回默认蓝并清除跟随系统状态。
  Future<void> normalizeDynamicColorAfterRestore() async {
    if (!dynamicColor) return;
    final schemes = await _ensureDynamicColorSchemes(refresh: true);
    if (schemes != null) return;
    // 探测期间用户可能已手动改过主题色，避免覆盖新的选择。
    if (!dynamicColor) return;
    await setDynamicColor(false);
    if (store.themeSeed != 0xFF2E6BE6) await setThemeSeed(0xFF2E6BE6);
  }

  Future<void> setMotionMode(String value) async {
    await store.setMotionMode(value);
    SystemMotion.motionMode.value = store.motionMode;
    revision.value += 1;
  }

  /// 设置已从其他入口重新加载后，通知订阅者重新读取。
  void refresh() => revision.value += 1;
}

final themeSettingsStateProvider = Provider<ThemeSettingsState>(
  (ref) => ThemeSettingsState(ref.watch(settingsStoreProvider)),
);
