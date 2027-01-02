import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/ui/common.dart';
import 'package:material_ui/material_ui.dart';

import 'support/l10n_test_support.dart';

void main() {
  final theme = buildLanCloudTheme(
    brightness: Brightness.light,
    seed: const Color(0xFF2E6BE6),
    oledDark: false,
  );

  testWidgets('带数字角标的分组小标题沿用设置页的 MD3E 强调样式', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        // l10n-ignore: 通用组件的合成样例
        home: const Scaffold(body: SectionHeader(title: '收藏夹', count: 3)),
      ),
    );

    final title = tester.widget<Text>(
      find.text(testL10n.backupSectionFavorites),
    );
    expect(title.style?.fontWeight, FontWeight.w700);
    expect(title.style?.color, theme.colorScheme.primary);

    final padding = tester.widget<Padding>(
      find
          .descendant(
            of: find.byType(SectionHeader),
            matching: find.byType(Padding),
          )
          .first,
    );
    expect(padding.padding, const EdgeInsets.fromLTRB(0, 16, 0, 8));
  });

  testWidgets('紧凑分栏标题仍保留底部8dp', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: ListView(
            children: [
              SectionHeader(
                title: testL10n.backupSectionFavorites,
                count: 3,
                compact: true,
              ),
            ],
          ),
        ),
      ),
    );

    final padding = tester.widget<Padding>(
      find
          .descendant(
            of: find.byType(SectionHeader),
            matching: find.byType(Padding),
          )
          .first,
    );
    expect(padding.padding, const EdgeInsets.only(bottom: 8));
  });

  testWidgets('稳定操作栏标题固定在顶部16dp且操作垂直居中', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: ListView(
            children: [
              SectionHeader(
                title: testL10n.backupSectionFavorites,
                count: 3,
                stableActionHeight: true,
                actions: const [
                  SizedBox(
                    key: ValueKey('stable-action'),
                    width: 48,
                    height: 24,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final headerRect = tester.getRect(find.byType(SectionHeader));
    final titleRect = tester.getRect(
      find.text(testL10n.backupSectionFavorites),
    );
    final actionRect = tester.getRect(
      find.byKey(const ValueKey('stable-action')),
    );
    expect(headerRect.height, kMinInteractiveDimension);
    expect(titleRect.top - headerRect.top, closeTo(16, 0.01));
    expect(actionRect.center.dy, closeTo(headerRect.center.dy, 0.01));
  });

  testWidgets('分组标题的多个操作靠右并保持单行', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SectionHeader(
            // l10n-ignore: 通用组件的合成样例
            title: '文件夹',
            count: 5,
            actions: [
              TextButton(
                key: const ValueKey('first-action'),
                onPressed: () {},
                // l10n-ignore: 通用组件的合成样例
                child: const Text('选择失效'),
              ),
              TextButton(
                key: const ValueKey('second-action'),
                onPressed: () {},
                // l10n-ignore: 通用组件的合成样例
                child: const Text('选择'),
              ),
            ],
          ),
        ),
      ),
    );

    final headerRect = tester.getRect(find.byType(SectionHeader));
    final firstRect = tester.getRect(
      find.byKey(const ValueKey('first-action')),
    );
    final secondRect = tester.getRect(
      find.byKey(const ValueKey('second-action')),
    );

    expect(firstRect.center.dy, closeTo(secondRect.center.dy, 0.1));
    expect(secondRect.right, closeTo(headerRect.right, 0.1));
  });

  testWidgets('单行提示卡的文字在容器内垂直居中', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: Center(
            child: SizedBox(width: 400, child: InfoHintCard(text: '单行提示')),
          ),
        ),
      ),
    );

    final row = tester.widget<Row>(
      find
          .descendant(of: find.byType(InfoHintCard), matching: find.byType(Row))
          .first,
    );
    expect(row.crossAxisAlignment, CrossAxisAlignment.center);

    final surface = find
        .descendant(
          of: find.byType(InfoHintCard),
          matching: find.byType(Container),
        )
        .first;
    expect(
      tester.getCenter(find.text('单行提示')).dy,
      moreOrLessEquals(tester.getCenter(surface).dy, epsilon: 0.5),
    );
  });

  testWidgets('宽屏 SnackBar 使用最大宽度并在视口内居中', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => Theme(
          data: withResponsiveSnackBarWidth(
            Theme.of(context),
            MediaQuery.sizeOf(context).width,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('提示'))),
              child: const Text('show'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    final material = find.descendant(
      of: find.byType(SnackBar),
      matching: find.byType(Material),
    );
    expect(tester.getSize(material).width, kSnackBarMaxWidth);
    expect(tester.getCenter(material).dx, 500);

    // SnackBar 的 Hero 外层 ClipRect 仍需覆盖整屏，给左右阴影留出绘制空间。
    final clip = find
        .ancestor(of: material, matching: find.byType(ClipRect))
        .first;
    expect(tester.getSize(clip).width, 1000);
    expect(
      tester.getRect(material).left,
      greaterThan(tester.getRect(clip).left),
    );
  });

  testWidgets('带动作的 SnackBar 超时后自动展示排队中的下一条', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              final messenger = ScaffoldMessenger.of(context);
              return Column(
                children: [
                  TextButton(
                    onPressed: () => messenger.showSnackBar(
                      SnackBar(
                        content: const Text('链接提示'),
                        persist: false,
                        // l10n-ignore: 通用组件的合成样例
                        action: SnackBarAction(label: '打开', onPressed: () {}),
                      ),
                    ),
                    child: const Text('show-action'),
                  ),
                  TextButton(
                    onPressed: () => messenger.showSnackBar(
                      const SnackBar(content: Text('后续提示')),
                    ),
                    child: const Text('show-next'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('show-action'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('show-next'));
    await tester.pump();
    expect(find.text('链接提示'), findsOneWidget);
    expect(find.text('后续提示'), findsNothing);

    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('链接提示'), findsNothing);
    expect(find.text('后续提示'), findsOneWidget);
  });
}
