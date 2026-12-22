import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/common.dart';

Widget host() => MaterialApp(
  home: Scaffold(
    body: SegmentedList(
      children: const [
        ListTile(title: Text('A')),
        ListTile(title: Text('B')),
        ListTile(title: Text('C')),
      ],
    ),
  ),
);

BorderRadius radiusOf(WidgetTester tester, int index) {
  final containers = tester
      .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
      .toList();
  final decoration = containers[index].decoration! as BoxDecoration;
  return decoration.borderRadius! as BorderRadius;
}

void main() {
  testWidgets('连接式列表：外侧 16dp、相邻处 4dp，选中项保持四角 16dp', (tester) async {
    await tester.pumpWidget(host());

    expect(
      radiusOf(tester, 0),
      const BorderRadius.only(
        topLeft: Radius.circular(16),
        topRight: Radius.circular(16),
        bottomLeft: Radius.circular(4),
        bottomRight: Radius.circular(4),
      ),
    );
    expect(radiusOf(tester, 1), BorderRadius.circular(4));
    expect(
      radiusOf(tester, 2),
      const BorderRadius.only(
        topLeft: Radius.circular(4),
        topRight: Radius.circular(4),
        bottomLeft: Radius.circular(16),
        bottomRight: Radius.circular(16),
      ),
    );

    // 条目之间是空白间隔，没有分割线
    expect(find.byType(Divider), findsNothing);
    expect(find.byType(SizedBox), findsNWidgets(2));

    var selectedIndex = 1;
    late StateSetter setHost;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setHost = setState;
              return SegmentedList(
                isSelected: (index) => index == selectedIndex,
                children: const [
                  ListTile(title: Text('A')),
                  ListTile(title: Text('B')),
                  ListTile(title: Text('C')),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 中间项选中后不再被组内的 4dp 连接圆角收窄，相邻项保持原分组形状。
    expect(radiusOf(tester, 1), BorderRadius.circular(16));
    expect(radiusOf(tester, 0).bottomLeft, const Radius.circular(4));

    // 按下已选中项也保持 16dp，不触发表面形状的放大。
    final gesture = await tester.startGesture(tester.getCenter(find.text('B')));
    await tester.pumpAndSettle();
    expect(radiusOf(tester, 1), BorderRadius.circular(16));
    expect(radiusOf(tester, 0).bottomLeft, const Radius.circular(4));
    await gesture.up();
    await tester.pumpAndSettle();

    setHost(() => selectedIndex = -1);
    await tester.pumpAndSettle();
    expect(radiusOf(tester, 1), BorderRadius.circular(4));

    // 懒加载的 sliver 版本使用同一套选中态外轮廓。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              SegmentedSliverList(
                itemCount: 3,
                isSelected: (index) => index == 1,
                itemWrapperBuilder: (context, index, itemBox) => Opacity(
                  key: ValueKey('sliver-wrapped-$index'),
                  opacity: 0.5,
                  child: itemBox,
                ),
                itemBuilder: (context, index) =>
                    ListTile(title: Text(String.fromCharCode(65 + index))),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(radiusOf(tester, 1), BorderRadius.circular(16));
    expect(radiusOf(tester, 0).bottomLeft, const Radius.circular(4));
    // 包装器拿到的是已绘制底色和圆角的外框，而不是只有行内容。
    final wrapped = find.byKey(const ValueKey('sliver-wrapped-0'));
    expect(wrapped, findsOneWidget);
    expect(
      find.descendant(of: wrapped, matching: find.byType(AnimatedContainer)),
      findsOneWidget,
    );
  });

  testWidgets('按下条目做 shape morphing，相邻条目相邻角同步收圆', (tester) async {
    await tester.pumpWidget(host());

    final gesture = await tester.startGesture(tester.getCenter(find.text('B')));
    await tester.pumpAndSettle();

    // 按下项整体放大
    expect(radiusOf(tester, 1), BorderRadius.circular(28));
    // 上下相邻条目的相邻角收圆到外侧圆角
    expect(radiusOf(tester, 0).bottomLeft, const Radius.circular(16));
    expect(radiusOf(tester, 0).bottomRight, const Radius.circular(16));
    expect(radiusOf(tester, 2).topLeft, const Radius.circular(16));
    expect(radiusOf(tester, 2).topRight, const Radius.circular(16));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(radiusOf(tester, 1), BorderRadius.circular(4));
    expect(radiusOf(tester, 0).bottomLeft, const Radius.circular(4));
  });
}
