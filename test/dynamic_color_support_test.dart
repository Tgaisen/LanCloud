import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/dynamic_color_support.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:material_ui/material_ui.dart';

class _FakeDynamicColorProbe implements DynamicColorProbe {
  _FakeDynamicColorProbe({this.core = false, this.accent = false, this.error});

  final bool core;
  final bool accent;
  final Object? error;
  final List<String> calls = [];

  static final _schemes = DynamicColorSchemes(
    light: const ColorScheme.light(primary: Color(0xFF3366CC)),
    dark: const ColorScheme.dark(primary: Color(0xFF99BBFF)),
  );

  @override
  Future<DynamicColorSchemes?> corePaletteSchemes() async {
    calls.add('core');
    final currentError = error;
    if (currentError != null) throw currentError;
    return core ? _schemes : null;
  }

  @override
  Future<DynamicColorSchemes?> accentColorSchemes() async {
    calls.add('accent');
    final currentError = error;
    if (currentError != null) throw currentError;
    return accent ? _schemes : null;
  }
}

void main() {
  group('DynamicColorSupport', () {
    test('wallpaper 优先 CorePalette，拿不到时回退 AccentColor', () async {
      final coreProbe = _FakeDynamicColorProbe(core: true);
      final coreSchemes = await DynamicColorSupport.resolve(
        refresh: true,
        capabilities: PlatformCapabilities.android,
        probe: coreProbe,
      );
      expect(coreSchemes, isNotNull);
      expect(coreProbe.calls, ['core']);
      expect(
        await DynamicColorSupport.isSupported(
          capabilities: PlatformCapabilities.android,
        ),
        isTrue,
      );

      final accentProbe = _FakeDynamicColorProbe(accent: true);
      final accentSchemes = await DynamicColorSupport.resolve(
        refresh: true,
        capabilities: PlatformCapabilities.android,
        probe: accentProbe,
      );
      expect(accentSchemes, isNotNull);
      expect(accentProbe.calls, ['core', 'accent']);
    });

    test('CorePalette 异常时仍回退 AccentColor', () async {
      final coreErrorProbe = _CoreErrorAccentProbe();
      final schemes = await DynamicColorSupport.resolve(
        refresh: true,
        capabilities: PlatformCapabilities.android,
        probe: coreErrorProbe,
      );
      expect(schemes, isNotNull);
      expect(coreErrorProbe.calls, ['core', 'accent']);
    });

    test('systemAccent 只查询 AccentColor', () async {
      for (final capabilities in [
        PlatformCapabilities.windows,
        PlatformCapabilities.linux,
      ]) {
        final probe = _FakeDynamicColorProbe(accent: true);
        final schemes = await DynamicColorSupport.resolve(
          refresh: true,
          capabilities: capabilities,
          probe: probe,
        );
        expect(schemes, isNotNull);
        expect(probe.calls, ['accent']);
      }
    });

    test('none 来源直接返回 null 且不调用插件', () async {
      for (final capabilities in [
        PlatformCapabilities.ios,
        PlatformCapabilities.macOS,
        PlatformCapabilities.unsupported,
      ]) {
        final probe = _FakeDynamicColorProbe(core: true, accent: true);
        expect(
          await DynamicColorSupport.resolve(
            refresh: true,
            capabilities: capabilities,
            probe: probe,
          ),
          isNull,
        );
        expect(probe.calls, isEmpty);
      }
    });

    test('插件异常返回 null，isSupported 为 false', () async {
      final probe = _FakeDynamicColorProbe(
        error: PlatformException(code: 'unsupported'),
      );
      expect(
        await DynamicColorSupport.isSupported(
          refresh: true,
          capabilities: PlatformCapabilities.android,
          probe: probe,
        ),
        isFalse,
      );
    });

    test('相同来源复用缓存，切换来源后重新探测', () async {
      final first = _FakeDynamicColorProbe(core: true);
      final firstSchemes = await DynamicColorSupport.resolve(
        refresh: true,
        capabilities: PlatformCapabilities.android,
        probe: first,
      );
      expect(firstSchemes, isNotNull);

      final cachedProbe = _FakeDynamicColorProbe();
      final cachedSchemes = await DynamicColorSupport.resolve(
        capabilities: PlatformCapabilities.android,
        probe: cachedProbe,
      );
      expect(cachedSchemes, same(firstSchemes));
      expect(cachedProbe.calls, isEmpty);

      final windowsProbe = _FakeDynamicColorProbe(accent: true);
      expect(
        await DynamicColorSupport.isSupported(
          capabilities: PlatformCapabilities.windows,
          probe: windowsProbe,
        ),
        isTrue,
      );
      expect(windowsProbe.calls, ['accent']);
    });
  });
}

class _CoreErrorAccentProbe implements DynamicColorProbe {
  final List<String> calls = [];

  @override
  Future<DynamicColorSchemes?> corePaletteSchemes() async {
    calls.add('core');
    throw PlatformException(code: 'not_implemented');
  }

  @override
  Future<DynamicColorSchemes?> accentColorSchemes() async {
    calls.add('accent');
    return _FakeDynamicColorProbe._schemes;
  }
}
