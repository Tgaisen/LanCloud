import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/ui/common.dart';
import 'package:material_ui/material_ui.dart';

ThemeData _theme() => buildLanCloudTheme(
  brightness: Brightness.light,
  seed: const Color(0xFF6750A4),
  oledDark: false,
);

void _useCompactSurface(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(480, 600);
  addTearDown(tester.view.reset);
}

void main() {
  for (final platform in const <TargetPlatform>[
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('AppBar 操作在 ${platform.name} 下左右留白和按钮间距均统一为 8dp', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      _useCompactSurface(tester);
      var moreTaps = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: Scaffold(
            appBar: AppBar(
              leading: AppBarBackButton(onPressed: () {}),
              title: const Text('标题'),
              actions: [
                AppBarIconAction(
                  tooltip: '搜索',
                  icon: Icons.search,
                  onPressed: () {},
                ),
                AppBarIconAction(
                  tooltip: '更多',
                  icon: Icons.more_vert,
                  onPressed: () => moreTaps += 1,
                ),
                AppBarTextAction(label: '完成', onPressed: () {}),
              ],
            ),
            body: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appBar = tester.getRect(find.byType(AppBar));
      final backSurface = tester.getRect(
        find
            .descendant(
              of: find.byType(AppBarBackButton),
              matching: find.byType(Material),
            )
            .first,
      );
      final search = tester.getRect(find.byTooltip('搜索'));
      final more = tester.getRect(find.byTooltip('更多'));
      final textSurface = tester.getRect(
        find
            .descendant(
              of: find.byType(TextButton),
              matching: find.byType(Material),
            )
            .first,
      );

      expect(backSurface.size, const Size(40, 40));
      expect(search.size, const Size(40, 40));
      expect(more.size, const Size(40, 40));
      expect(textSurface.height, 40);
      expect(backSurface.left - appBar.left, closeTo(8, 0.01));
      expect(more.left - search.right, closeTo(8, 0.01));
      expect(textSurface.left - more.right, closeTo(8, 0.01));
      expect(appBar.right - textSurface.right, closeTo(8, 0.01));

      expect(
        tester.getSize(find.byType(AppBarIconAction).at(0)),
        const Size.square(48),
      );
      expect(
        tester.getSize(find.byType(AppBarIconAction).at(1)),
        const Size.square(48),
      );
      expect(tester.getSize(find.byType(TextButton)).height, 48);

      // 视觉容器外的 4dp 透明扩展区也必须真正可点，而不只是占位。
      await tester.tapAt(Offset(more.right + 3, more.center.dy));
      expect(moreTaps, 1);
    });
  }

  testWidgets('大屏卡片内 AppBar 的左右视觉留白仍对称', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: Md3eBodyCard(
          child: Scaffold(
            appBar: AppBar(
              leading: AppBarBackButton(onPressed: () {}),
              title: const Text('标题'),
              actions: [
                AppBarIconAction(
                  tooltip: '搜索',
                  icon: Icons.search,
                  onPressed: () {},
                ),
              ],
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final backSurface = tester.getRect(
      find
          .descendant(
            of: find.byType(AppBarBackButton),
            matching: find.byType(Material),
          )
          .first,
    );
    final action = tester.getRect(find.byTooltip('搜索'));
    // 桌面内容卡片外侧 8dp + AppBar 自身 8dp，左右对称。
    expect(backSurface.left, closeTo(16, 0.01));
    expect(800 - action.right, closeTo(16, 0.01));
  });
}
