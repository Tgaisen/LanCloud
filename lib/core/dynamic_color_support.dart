import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'platform_capabilities.dart';

/// 由系统主题色推导出的明暗两套色板。
@immutable
final class DynamicColorSchemes {
  const DynamicColorSchemes({required this.light, required this.dark});

  final ColorScheme light;
  final ColorScheme dark;

  ColorScheme forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// 动态色插件的运行时取色端口。
abstract interface class DynamicColorProbe {
  /// 系统壁纸取色（Android 12+）；取不到时返回 null。
  Future<DynamicColorSchemes?> corePaletteSchemes();

  /// 桌面系统强调色；取不到时返回 null。
  Future<DynamicColorSchemes?> accentColorSchemes();
}

final class DynamicColorPluginProbe implements DynamicColorProbe {
  const DynamicColorPluginProbe();

  @override
  Future<DynamicColorSchemes?> corePaletteSchemes() async {
    final palette = await DynamicColorPlugin.getCorePalette();
    if (palette == null) return null;
    return DynamicColorSchemes(
      light: palette.toColorScheme(),
      dark: palette.toColorScheme(brightness: Brightness.dark),
    );
  }

  @override
  Future<DynamicColorSchemes?> accentColorSchemes() async {
    final accent = await DynamicColorPlugin.getAccentColor();
    if (accent == null) return null;
    return DynamicColorSchemes(
      light: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.light,
      ),
      dark: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ),
    );
  }
}

/// 系统主题色解析与支持探测，结果带缓存。
///
/// 与 dynamic_color 的 `DynamicColorBuilder` 不同，这里会把系统取到的颜色
/// 直接解析成明暗色板，启动阶段可以在首帧前拿到结果，避免先闪一次手动主题色
/// 再整套重建。首次解析后按来源缓存，设置页等热路径不会重复探测。
class DynamicColorSupport {
  DynamicColorSupport._();

  static DynamicColorSource? _cachedSource;
  static bool _hasCachedResult = false;
  static DynamicColorSchemes? _cachedSchemes;

  /// 解析当前系统的动态色板；不支持或取色失败时返回 null。
  ///
  /// [refresh] 为 true 时重新探测。Android 先取壁纸 CorePalette，失败后回退
  /// 强调色；桌面系统只取强调色，避免在 Windows 上先请求未实现的 CorePalette
  /// 通道。
  static Future<DynamicColorSchemes?> resolve({
    bool refresh = false,
    PlatformCapabilities? capabilities,
    DynamicColorProbe probe = const DynamicColorPluginProbe(),
  }) async {
    final source =
        (capabilities ?? PlatformCapabilities.current).dynamicColorSource;
    if (!refresh && _hasCachedResult && _cachedSource == source) {
      return _cachedSchemes;
    }
    final schemes = await _resolveSource(source, probe);
    _cachedSource = source;
    _cachedSchemes = schemes;
    _hasCachedResult = true;
    return schemes;
  }

  /// 设备是否支持动态取色；[refresh] 为 true 时重新探测。
  static Future<bool> isSupported({
    bool refresh = false,
    PlatformCapabilities? capabilities,
    DynamicColorProbe probe = const DynamicColorPluginProbe(),
  }) async {
    final schemes = await resolve(
      refresh: refresh,
      capabilities: capabilities,
      probe: probe,
    );
    return schemes != null;
  }

  static Future<DynamicColorSchemes?> _resolveSource(
    DynamicColorSource source,
    DynamicColorProbe probe,
  ) async {
    switch (source) {
      case DynamicColorSource.none:
        return null;
      case DynamicColorSource.systemAccent:
        try {
          return await probe.accentColorSchemes();
        } on PlatformException {
          return null;
        } on MissingPluginException {
          return null;
        } catch (_) {
          return null;
        }
      case DynamicColorSource.wallpaper:
        try {
          final core = await probe.corePaletteSchemes();
          if (core != null) return core;
        } on PlatformException {
          // CorePalette 不可用时继续尝试强调色。
        } on MissingPluginException {
          // 旧版插件或非 Android 实现没有 CorePalette。
        } catch (_) {
          // 色板畸形时按不支持壁纸取色处理，继续尝试强调色。
        }
        try {
          return await probe.accentColorSchemes();
        } on PlatformException {
          return null;
        } on MissingPluginException {
          return null;
        } catch (_) {
          return null;
        }
    }
  }
}
