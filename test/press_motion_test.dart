import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/system_motion.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:material_ui/material_ui.dart';

import 'support/drive_property_test_support.dart';

import 'support/l10n_test_support.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

Finder _pressTransform(Finder motion) => find
    .descendant(
      of: motion,
      matching: find.byWidgetPredicate(
        (widget) => widget is Transform && !widget.transformHitTests,
      ),
    )
    .first;

double _scaleOf(WidgetTester tester, Finder motion) {
  final transform = tester.widget<Transform>(_pressTransform(motion));
  return transform.transform.entry(0, 0);
}

void main() {
  setUp(() {
    SystemMotion.motionMode.value = 'auto';
    SystemMotion.reduceMotion.value = false;
    SystemMotion.touchExploration.value = false;
  });

  tearDown(() {
    SystemMotion.motionMode.value = 'auto';
    SystemMotion.reduceMotion.value = false;
    SystemMotion.touchExploration.value = false;
  });

  testWidgets('M3ePressMotion 按下使用弹簧缩放，松手弹回', (tester) async {
    const motionKey = ValueKey('press-motion');
    final changes = <bool>[];
    await tester.pumpWidget(
      _host(
        M3ePressMotion(
          key: motionKey,
          builder: (context, onHighlightChanged, scaleChild) => Material(
            child: InkWell(
              onTap: () {},
              onHighlightChanged: (pressed) {
                changes.add(pressed);
                onHighlightChanged(pressed);
              },
              child: scaleChild(
                const SizedBox(
                  width: 120,
                  height: 56,
                  child: Center(child: Text('按压')),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final motion = find.byKey(motionKey);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('按压')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(changes, [true]);
    expect(
      find.ancestor(
        of: _pressTransform(motion),
        matching: find.byType(InkWell),
      ),
      findsOneWidget,
    );
    expect(_scaleOf(tester, motion), lessThan(1));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(_scaleOf(tester, motion), closeTo(1, 0.0001));
  });

  testWidgets('全局动画关闭时按压缩放直接到位', (tester) async {
    SystemMotion.motionMode.value = 'off';
    const motionKey = ValueKey('static-press-motion');
    await tester.pumpWidget(
      _host(
        M3ePressMotion(
          key: motionKey,
          builder: (context, onHighlightChanged, scaleChild) => Material(
            child: InkWell(
              onTap: () {},
              onHighlightChanged: onHighlightChanged,
              child: scaleChild(
                const SizedBox(
                  width: 120,
                  height: 56,
                  child: Center(child: Text('静态按压')),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final motion = find.byKey(motionKey);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('静态按压')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(_scaleOf(tester, motion), closeTo(0.98, 0.0001));

    await gesture.up();
    await tester.pump();
    expect(_scaleOf(tester, motion), closeTo(1, 0.0001));
  });

  testWidgets('M3eSelectionIcon 使用 spatial 与 effects 弹簧交叉过渡', (tester) async {
    const iconKey = ValueKey('selection-icon');
    var selected = false;
    late StateSetter setHost;
    List<double> opacities() => tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(iconKey),
            matching: find.byType(Opacity),
          ),
        )
        .map((opacity) => opacity.opacity)
        .toList();

    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) {
            setHost = setState;
            return M3eSelectionIcon(
              key: iconKey,
              selected: selected,
              icon: Icons.folder_outlined,
              selectedIcon: Icons.check_circle,
              size: 24,
              color: Colors.blue,
              selectedColor: Colors.green,
            );
          },
        ),
      ),
    );

    expect(opacities(), [1.0]);
    setHost(() => selected = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final mid = opacities();
    expect(mid[0], greaterThan(0));
    expect(mid[0], lessThan(1));
    expect(mid[1], greaterThan(0));
    expect(mid[1], lessThan(1));

    await tester.pumpAndSettle();
    final settled = opacities();
    expect(settled, hasLength(1));
    expect(settled.single, closeTo(1, 0.0001));
  });

  testWidgets('M3eSelectionIcon 在全局动画关闭时直接切换', (tester) async {
    SystemMotion.motionMode.value = 'off';
    const iconKey = ValueKey('static-selection-icon');
    var selected = false;
    late StateSetter setHost;
    List<double> opacities() => tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(iconKey),
            matching: find.byType(Opacity),
          ),
        )
        .map((opacity) => opacity.opacity)
        .toList();

    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) {
            setHost = setState;
            return M3eSelectionIcon(
              key: iconKey,
              selected: selected,
              icon: Icons.folder_outlined,
              selectedIcon: Icons.check_circle,
              size: 24,
              color: Colors.blue,
              selectedColor: Colors.green,
            );
          },
        ),
      ),
    );

    setHost(() => selected = true);
    await tester.pump();
    final static = opacities();
    expect(static, hasLength(1));
    expect(static.single, 1.0);
  });

  testWidgets('Md3ListItem 长按切换选中不会重建按压 State', (tester) async {
    var selected = false;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setHost) => Md3ListItem(
            icon: Icons.folder_outlined,
            title: '长按条目',
            selected: selected,
            onTap: () {},
            onLongPress: () => setHost(() => selected = true),
          ),
        ),
      ),
    );

    final motion = find.byType(M3ePressMotion);
    final stateBefore = tester.state<State<StatefulWidget>>(motion);
    final sizeBefore = tester.getSize(find.byType(Md3ListItem));
    expect(
      find.ancestor(
        of: _pressTransform(motion),
        matching: find.byType(InkWell),
      ),
      findsWidgets,
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('长按条目')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(selected, isFalse);
    expect(_scaleOf(tester, motion), lessThan(1));
    expect(tester.getSize(find.byType(Md3ListItem)), sizeBefore);

    await tester.pump(const Duration(milliseconds: 400));
    expect(selected, isTrue);
    expect(
      identical(stateBefore, tester.state<State<StatefulWidget>>(motion)),
      isTrue,
    );
    expect(_scaleOf(tester, motion), lessThan(1));

    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(_scaleOf(tester, motion), closeTo(1, 0.0001));
  });

  testWidgets('网盘列表、网格条目按压回弹，尾部菜单位置不缩放', (tester) async {
    for (final grid in [false, true]) {
      final app = FakeDriveApp(FakeDriveClient());
      app.environment.cachePageSettings.store.gridView = grid;
      await pumpDrive(tester, app);

      final motion = find
          .ancestor(
            of: find.text('a.zip'),
            matching: find.byType(M3ePressMotion),
          )
          .first;
      final fileGesture = await tester.startGesture(
        tester.getCenter(find.text('a.zip')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        _scaleOf(tester, motion),
        lessThan(1),
        reason: grid ? '网格条目应缩放' : '列表条目应缩放',
      );

      await fileGesture.cancel();
      await tester.pumpAndSettle();
      expect(_scaleOf(tester, motion), closeTo(1, 0.0001));

      final menu = find.descendant(
        of: motion,
        matching: find.byTooltip(testL10n.fileActions),
      );
      final menuGesture = await tester.startGesture(tester.getCenter(menu));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        _scaleOf(tester, motion),
        closeTo(1, 0.0001),
        reason: grid ? '网格尾部菜单不应缩放整卡' : '列表尾部菜单不应缩放整行',
      );
      await menuGesture.cancel();
      await tester.pumpAndSettle();

      final stateBefore = tester.state<State<StatefulWidget>>(motion);
      await tester.longPress(find.text('a.zip'));
      await tester.pump(const Duration(milliseconds: 200));
      final selectedMotion = find
          .ancestor(
            of: find.text('a.zip'),
            matching: find.byType(M3ePressMotion),
          )
          .first;
      expect(
        identical(
          stateBefore,
          tester.state<State<StatefulWidget>>(selectedMotion),
        ),
        isTrue,
        reason: grid ? '网格选中不应重建按压 State' : '列表选中不应重建按压 State',
      );
    }
  });
}
