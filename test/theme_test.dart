import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/system_ui.dart';

void main() {
  test('主题保留默认图标颜色，避免深色模式下图标画成黑色', () {
    final dark = buildLanCloudTheme(
      brightness: Brightness.dark,
      seed: const Color(0xFF2E6BE6),
      oledDark: false,
    );

    // IconButton 依赖这里的颜色判断是否使用 M3 默认前景色；
    // 必须是主题默认的深色模式图标颜色（并且是同一个实例）。
    expect(dark.iconTheme.color, isNotNull);
    expect(identical(dark.iconTheme.color, kDefaultIconLightColor), isTrue);
  });

  test('Material Symbols 可变轴按设计设置：weight 400 / grade 0 / opsz 24', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = buildLanCloudTheme(
        brightness: brightness,
        seed: const Color(0xFF2E6BE6),
        oledDark: false,
      );
      expect(theme.iconTheme.fill, 0);
      expect(theme.iconTheme.weight, 400);
      expect(theme.iconTheme.grade, 0);
      expect(theme.iconTheme.opticalSize, 24);
    }
  });

  testWidgets('未显式指定边框的输入框使用描边，顶栏无边框搜索框保持原样', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLanCloudTheme(
          brightness: Brightness.light,
          seed: const Color(0xFF2E6BE6),
          oledDark: false,
        ),
        home: const Scaffold(
          body: Column(
            children: [
              TextField(decoration: InputDecoration(labelText: '默认输入框')),
              TextField(
                decoration: InputDecoration(
                  hintText: '无边框搜索框',
                  border: InputBorder.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final decorators = tester.widgetList<InputDecorator>(
      find.byType(InputDecorator),
    );
    final outlined = decorators.singleWhere(
      (decorator) => decorator.decoration.labelText == '默认输入框',
    );
    final borderless = decorators.singleWhere(
      (decorator) => decorator.decoration.hintText == '无边框搜索框',
    );
    expect(outlined.decoration.border, isA<OutlineInputBorder>());
    expect(borderless.decoration.border, same(InputBorder.none));
  });

  testWidgets('大屏导航轨图标沿用 Material Symbols 可变轴，避免比其它图标偏细', (tester) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = buildLanCloudTheme(
        brightness: brightness,
        seed: const Color(0xFF2E6BE6),
        oledDark: false,
      );
      final scheme = theme.colorScheme;
      final selectedIconTheme = theme.navigationRailTheme.selectedIconTheme!;
      final unselectedIconTheme =
          theme.navigationRailTheme.unselectedIconTheme!;
      for (final iconTheme in [selectedIconTheme, unselectedIconTheme]) {
        expect(iconTheme.size, 24);
        expect(iconTheme.fill, 0);
        expect(iconTheme.weight, 400);
        expect(iconTheme.grade, 0);
        expect(iconTheme.opticalSize, 24);
      }
      expect(selectedIconTheme.color, scheme.onSecondaryContainer);
      expect(unselectedIconTheme.color, scheme.onSurfaceVariant);
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLanCloudTheme(
          brightness: Brightness.light,
          seed: const Color(0xFF2E6BE6),
          oledDark: false,
        ),
        builder: (context, child) =>
            M3eComponentStyles(child: child ?? const SizedBox.shrink()),
        home: Scaffold(
          body: NavigationRail(
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            destinations: const [
              NavigationRailDestination(
                icon: Icon(app_icons.Icons.home_outlined),
                selectedIcon: Icon(app_icons.Icons.home_outlined, fill: 1),
                // l10n-ignore: 主题测试的合成导航标签
                label: Text('首页'),
              ),
              NavigationRailDestination(
                icon: Icon(app_icons.Icons.settings_outlined),
                // l10n-ignore: 主题测试的合成导航标签
                label: Text('设置'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    final selectedTheme = IconTheme.of(
      tester.element(find.byIcon(app_icons.Icons.home_outlined)),
    );
    final unselectedTheme = IconTheme.of(
      tester.element(find.byIcon(app_icons.Icons.settings_outlined)),
    );
    for (final iconTheme in [selectedTheme, unselectedTheme]) {
      expect(iconTheme.size, 24);
      expect(iconTheme.weight, 400);
      expect(iconTheme.grade, 0);
      expect(iconTheme.opticalSize, 24);
    }
  });

  test('动态取色也要补齐 surfaceContainer 等新角色（否则整屏一个颜色）', () {
    // 模拟 dynamic_color 插件返回的色板：只有旧版角色
    const dynamic = ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF3B5F90),
      onPrimary: Colors.white,
      secondary: Color(0xFF565E71),
      onSecondary: Colors.white,
      error: Color(0xFFBA1A1A),
      onError: Colors.white,
      surface: Color(0xFFF9F9FF),
      onSurface: Color(0xFF191C20),
    );
    final theme = buildLanCloudTheme(
      brightness: Brightness.light,
      seed: const Color(0xFF2E6BE6),
      oledDark: false,
      dynamicScheme: dynamic,
    );
    final scheme = theme.colorScheme;
    expect(scheme.surfaceContainer, isNot(scheme.surface));
    expect(scheme.surfaceContainerHigh, isNot(scheme.surface));
    expect(scheme.surfaceContainerLowest, isNot(scheme.surface));
    // 仍然跟随动态取色的色相（蓝色系主色）
    expect(scheme.primary, isNot(const Color(0xFF3B5F90)));
  });

  test('系统栏样式：导航栏透明 + 不加系统遮罩，图标明暗随主题', () {
    final light = systemUiOverlayStyleFor(Brightness.light);
    expect(light.statusBarColor, Colors.transparent);
    expect(light.systemNavigationBarColor, Colors.transparent);
    // Android 15+ 导航栏强制透明，垫在后面的系统遮罩必须关掉
    expect(light.systemNavigationBarContrastEnforced, isFalse);
    // 浅色底 → 深色图标；深色底 → 浅色图标
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(light.statusBarIconBrightness, Brightness.dark);
    final dark = systemUiOverlayStyleFor(Brightness.dark);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
    expect(dark.statusBarIconBrightness, Brightness.light);
  });

  test('SnackBar 仅在大屏限制最大宽度，小屏保留浮动安全边距', () {
    final theme = buildLanCloudTheme(
      brightness: Brightness.light,
      seed: const Color(0xFF2E6BE6),
      oledDark: false,
    );

    expect(withResponsiveSnackBarWidth(theme, 420).snackBarTheme.width, isNull);
    final wide = withResponsiveSnackBarWidth(theme, 800);
    expect(wide.snackBarTheme.width, isNull);
    expect(
      wide.snackBarTheme.insetPadding,
      const EdgeInsets.fromLTRB(100, 5, 100, 10),
    );
  });
}
