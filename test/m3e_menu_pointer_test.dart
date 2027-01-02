import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:material_ui/material_ui.dart';

import 'support/l10n_test_support.dart';

Future<void> _pumpPointerMenu(
  WidgetTester tester,
  Offset pointerPosition,
) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(411, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Builder(
            builder: (BuildContext buttonContext) => TextButton(
              onPressed: () => showM3eMenu<String>(
                context: buttonContext,
                anchor: m3eMenuAnchorOf(buttonContext)!,
                pointerPosition: pointerPosition,
                items: [
                  M3eMenuItem(
                    value: 'open',
                    label: testL10n.open,
                    icon: Icons.open_in_new,
                  ),
                ],
              ),
              child: Text(testL10n.open),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text(testL10n.open));
  await tester.pump();
}

void main() {
  testWidgets('鼠标右键：菜单从全局坐标展开，并使用 M3E popup 弹簧', (tester) async {
    await _pumpPointerMenu(tester, const Offset(180, 160));

    final transformFinder = find.byKey(
      const ValueKey('m3e-menu-popup-surface'),
    );
    final animationTransform = tester.widget<Transform>(transformFinder);
    expect(animationTransform.transform.entry(0, 0), closeTo(0.8, 0.001));

    await tester.pump(const Duration(milliseconds: 150));
    final overshootTransform = tester.widget<Transform>(transformFinder);
    expect(
      overshootTransform.transform.entry(0, 0),
      greaterThan(1),
      reason: '空间弹簧应在展开过程中产生 M3E 风格的轻微 overshoot',
    );

    await tester.pumpAndSettle();
    final card = tester.getRect(find.byKey(const ValueKey('m3e-menu-card')));
    expect(card.top, closeTo(160, 0.1));
    expect(card.left, closeTo(180, 0.1));
    expect(
      tester.widget<Transform>(transformFinder).transform.entry(0, 0),
      closeTo(1, 0.001),
    );

    // 鼠标悬停只显示悬停态，不抢走焦点，移开后不会留下最后一项的焦点底色。
    final focusBeforeHover = FocusManager.instance.primaryFocus;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 5));
    await mouse.moveTo(
      tester.getCenter(
        find.descendant(
          of: find.byKey(const ValueKey('m3e-menu-card')),
          matching: find.text(testL10n.open),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(focusBeforeHover));
    await mouse.moveTo(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(focusBeforeHover));
    await mouse.removePointer();

    // 关闭时直接缩小并淡出，不把展开弹簧的 overshoot 倒放成先放大再缩小。
    await tester.tapAt(const Offset(8, 792));
    await tester.pump();
    var previousScale = tester
        .widget<Transform>(transformFinder)
        .transform
        .entry(0, 0);
    expect(previousScale, closeTo(1, 0.001));
    final cardFinder = find.byKey(const ValueKey('m3e-menu-card'));
    var sampledFrames = 0;
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (cardFinder.evaluate().isEmpty) break;
      final scale = tester
          .widget<Transform>(transformFinder)
          .transform
          .entry(0, 0);
      expect(scale, lessThanOrEqualTo(previousScale + 0.0001));
      expect(scale, lessThanOrEqualTo(1.0001));
      previousScale = scale;
      sampledFrames += 1;
    }
    expect(sampledFrames, greaterThan(0), reason: '关闭动画应至少保留一个可观测帧');
    expect(previousScale, lessThan(1));
    await tester.pumpAndSettle();
    expect(cardFinder, findsNothing);
  });

  testWidgets('鼠标靠近右边缘：菜单翻到鼠标左侧且右缘贴住坐标', (tester) async {
    await _pumpPointerMenu(tester, const Offset(390, 160));
    await tester.pumpAndSettle();

    final card = tester.getRect(find.byKey(const ValueKey('m3e-menu-card')));
    expect(card.top, closeTo(160, 0.1));
    expect(card.right, closeTo(390, 0.1));
    expect(card.left, greaterThanOrEqualTo(12));
  });
}
