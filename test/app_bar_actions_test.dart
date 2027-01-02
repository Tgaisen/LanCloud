import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/ui/common.dart';
import 'package:material_ui/material_ui.dart';

import 'support/l10n_test_support.dart';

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
                  tooltip: testL10n.search,
                  icon: Icons.search,
                  onPressed: () {},
                ),
                AppBarIconAction(
                  tooltip: testL10n.more,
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
      final search = tester.getRect(find.byTooltip(testL10n.search));
      final more = tester.getRect(find.byTooltip(testL10n.more));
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

  testWidgets('大屏顶栏延伸进卡片外侧留白，按钮仍距窗口 8dp', (tester) async {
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
          extendTopBar: true,
          child: Scaffold(
            appBar: AppBar(
              leading: AppBarBackButton(onPressed: () {}),
              title: const Text('标题'),
              actions: [
                AppBarIconAction(
                  tooltip: testL10n.search,
                  icon: Icons.search,
                  onPressed: () {},
                ),
              ],
            ),
            body: const BodySideInset(
              child: SizedBox.expand(key: ValueKey('wide-card-body')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = tester.widget<Positioned>(
      find.byKey(const ValueKey('md3e-card-background')),
    );
    final backSurface = tester.getRect(
      find
          .descendant(
            of: find.byType(AppBarBackButton),
            matching: find.byType(Material),
          )
          .first,
    );
    final action = tester.getRect(find.byTooltip(testL10n.search));
    final body = tester.getRect(find.byKey(const ValueKey('wide-card-body')));
    // 顶栏延伸到安全区边缘，按钮仍按 AppBar 自身的 8dp 留白；正文继续
    // 收在卡片内，不能跟着顶栏一起伸进外侧 8dp。
    expect(card.left, 8);
    expect(card.right, 8);
    expect(backSurface.left, closeTo(8, 0.01));
    expect(800 - action.right, closeTo(8, 0.01));
    expect(body.left, closeTo(8, 0.01));
    expect(800 - body.right, closeTo(8, 0.01));
  });
}
