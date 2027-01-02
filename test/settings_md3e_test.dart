import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/app_test_scope.dart';

import 'support/l10n_test_support.dart';

Future<AppEnvironment> pumpSettings(
  WidgetTester tester, [
  SettingsCategory category = SettingsCategory.appearanceLayout,
]) async {
  SharedPreferences.setMockInitialValues({});
  final environment = AppEnvironment();
  addTearDown(environment.dispose);
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(420, 900);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    appEnvironmentTestTree(
      environment: environment,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: SettingsCategoryPage(category: category),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return environment;
}

/// 弹窗里的选择行由 SegmentedList 的外层 AnimatedContainer 负责底色和圆角。
BoxDecoration pickRowDecoration(WidgetTester tester, String label) {
  final row = find
      .ancestor(
        of: find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(label),
        ),
        matching: find.byType(AnimatedContainer),
      )
      .first;
  return tester.widget<AnimatedContainer>(row).decoration! as BoxDecoration;
}

void main() {
  testWidgets('主题模式：行内 tonal 按钮组，选中项带对勾，点一下即切换', (tester) async {
    final environment = await pumpSettings(tester);

    final group = find.byType(M3eConnectedButtonGroup<String>);
    expect(group, findsOneWidget);
    // 组件内部会为「测量 / 选中态」多渲染几份文字，按组件的选中值断言更稳
    expect(
      tester.widget<M3eConnectedButtonGroup<String>>(group).selected,
      'system',
    );
    for (final label in [testL10n.system, testL10n.light, testL10n.dark]) {
      expect(
        find.descendant(of: group, matching: find.text(label)),
        findsWidgets,
      );
    }

    await tester.tap(
      find.descendant(of: group, matching: find.text(testL10n.dark)).first,
    );
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.themeMode, 'dark');
    expect(
      tester.widget<M3eConnectedButtonGroup<String>>(group).selected,
      'dark',
    );
  });

  testWidgets('网络请求间隔：行内滑杆（离散档位），拖动松手后落盘', (tester) async {
    final environment = await pumpSettings(
      tester,
      SettingsCategory.transferConnection,
    );

    final slider = find.byKey(const ValueKey('settings-slider-网络请求间隔'));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final entry = find.text(testL10n.requestInterval);
    expect(slider, findsOneWidget);
    // 滑杆上方有「间隔过小易触发服务器限流」的说明
    expect(find.text(testL10n.requestIntervalHint), findsOneWidget);
    // 值显示在行的尾部（不再开弹窗）
    expect(find.text(testL10n.requestIntervalSubtitle(100)), findsOneWidget);
    final scheme = Theme.of(tester.element(slider)).colorScheme;
    final valueText = tester.widget<Text>(
      find.text(testL10n.requestIntervalSubtitle(100)),
    );
    final subtitleText = tester.widget<Text>(
      find.text(testL10n.requestIntervalHint),
    );
    expect(valueText.style?.color, subtitleText.style?.color);
    expect(valueText.style?.color, scheme.onSurfaceVariant);

    // 滑杆绘制区向两端各溢出 thumbRadius；扣除后，轨道两端分别与标题
    // 左缘、当前值右缘对齐。
    final titleRect = tester.getRect(entry);
    final subtitleRect = tester.getRect(
      find.text(testL10n.requestIntervalHint),
    );
    final valueRect = tester.getRect(
      find.text(testL10n.requestIntervalSubtitle(100)),
    );
    final sliderRect = tester.getRect(slider);
    const endpointInset = M3ESliderDefaults.thumbRadius;
    expect(
      valueRect.center.dy,
      moreOrLessEquals((titleRect.top + subtitleRect.bottom) / 2, epsilon: 0.5),
      reason: '当前值应与标题和副标题组成的文字列整体垂直居中',
    );
    expect(
      sliderRect.left + endpointInset,
      moreOrLessEquals(titleRect.left, epsilon: 0.5),
    );
    expect(
      sliderRect.right - endpointInset,
      moreOrLessEquals(valueRect.right, epsilon: 0.5),
    );

    // 拖到最右 → 最大档 1000ms，松手才写设置
    await tester.drag(slider, const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.requestInterval, 1000);
    expect(find.text(testL10n.requestIntervalSubtitle(1000)), findsOneWidget);
  });

  testWidgets('单选弹窗：列表组 + radio 指示器，选中项 tonal 强调色，点击即生效', (tester) async {
    final environment = await pumpSettings(tester);

    await tester.tap(find.text(testL10n.language));
    await tester.pumpAndSettle();

    final scheme = Theme.of(tester.element(find.byType(AlertDialog)))
        .colorScheme;
    // 选中行：主容器色 + MD3E 16dp 外轮廓；文字使用配对的前景色。
    final selectedPickFinder = find.byWidgetPredicate(
      (widget) => widget is M3ePickTile && widget.selected,
    );
    expect(selectedPickFinder, findsOneWidget);
    final selectedPick = tester.widget<M3ePickTile>(selectedPickFinder);
    final selectedDecoration = pickRowDecoration(tester, selectedPick.label);
    expect(selectedDecoration.color, scheme.primaryContainer);
    expect(selectedDecoration.borderRadius, BorderRadius.circular(16));
    final selectedTile = tester.widget<ListTile>(
      find.descendant(of: selectedPickFinder, matching: find.byType(ListTile)),
    );
    expect(selectedTile.selected, isTrue);
    expect(selectedTile.selectedColor, scheme.onPrimaryContainer);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Radio<bool>),
      ),
      findsNWidgets(3),
    );
    // 单选列表用 radio：只有当前项选中
    final groups = tester
        .widgetList<RadioGroup<bool>>(find.byType(RadioGroup<bool>))
        .toList();
    expect(groups.where((group) => group.groupValue == true), hasLength(1));
    // 列表组容器色比弹窗底（surfaceContainerHigh）高一档
    expect(
      tester
          .widget<SegmentedList>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(SegmentedList),
            ),
          )
          .color,
      scheme.surfaceContainerHighest,
    );
    // M3 对话框内容边距 24dp（列表组外沿正好落在 24dp 上）
    expect(
      (tester.widget<AlertDialog>(find.byType(AlertDialog)).contentPadding!
              as EdgeInsets)
          .left,
      24,
    );
    // 未选中项保持列表组容器色，不被选中态覆盖。
    final unselectedPick = tester
        .widgetList<M3ePickTile>(find.byType(M3ePickTile))
        .firstWhere((tile) => !tile.selected);
    expect(
      pickRowDecoration(tester, unselectedPick.label).color,
      scheme.surfaceContainerHighest,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(testL10n.english),
      ),
    );
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.language, 'en');
  });

  testWidgets('多选弹窗：底栏显示项也是列表组 + tonal 选中态，确认后生效', (tester) async {
    final environment = await pumpSettings(tester);

    final entry = find.text(testL10n.navBarItems);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    // ensureVisible 会把条目贴到浮层顶栏下面（点不到）：往回滚一点再点
    await tester.drag(find.byType(SettingsCategoryPage), const Offset(0, 240));
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text(testL10n.navBarItemsHint)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.tabTransfers)).dy),
      reason: '提示文案应位于选项列表之前',
    );
    final scheme = Theme.of(tester.element(find.byType(AlertDialog)))
        .colorScheme;
    // 关闭状态：checkbox 未勾选，行保持列表组容器色。
    expect(
      pickRowDecoration(tester, testL10n.tabTransfers).color,
      scheme.surfaceContainerHighest,
    );
    expect(
      tester
          .widget<Checkbox>(
            find.descendant(
              of: find.widgetWithText(M3ePickTile, testL10n.tabTransfers),
              matching: find.byType(Checkbox),
            ),
          )
          .value,
      isFalse,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(testL10n.tabTransfers),
      ),
    );
    await tester.pumpAndSettle();
    // 打开后：checkbox 勾选，同一行切到主容器色并展开到 16dp 外轮廓。
    final selectedDecoration = pickRowDecoration(tester, testL10n.tabTransfers);
    expect(selectedDecoration.color, scheme.primaryContainer);
    expect(selectedDecoration.borderRadius, BorderRadius.circular(16));
    expect(
      tester
          .widget<Checkbox>(
            find.descendant(
              of: find.widgetWithText(M3ePickTile, testL10n.tabTransfers),
              matching: find.byType(Checkbox),
            ),
          )
          .value,
      isTrue,
    );

    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.navShowTransfers, isTrue);
  });

  testWidgets('设置页分组小标题：title 角色 + 强调字重，与列表项左边对齐', (tester) async {
    await pumpSettings(tester);

    final headerFinder = find.byType(M3eSectionHeader).first;
    final header = tester.widget<Text>(
      find.descendant(of: headerFinder, matching: find.byType(Text)),
    );
    // M3E 强调排版：尺寸不变、字重更重（title small → w700）
    expect(header.style?.fontWeight, FontWeight.w700);

    // 标题与列表组都由页面容器对齐到同一个 16dp 可见标尺。
    final headerLeft = tester
        .getTopLeft(
          find.descendant(of: headerFinder, matching: find.byType(Text)),
        )
        .dx;
    final itemLeft = tester
        .getTopLeft(
          find
              .descendant(
                of: find.byType(SegmentedList).first,
                matching: find.byType(ListTile),
              )
              .first,
        )
        .dx;
    expect(headerLeft, itemLeft);
  });

  testWidgets('高级覆盖项：提示卡片带 info 图标，容器用次级容器色 + 16dp 圆角', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(
      appEnvironmentTestTree(
        environment: environment,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: AdvancedContent(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final message = testL10n.advancedHint;
    expect(find.text(message), findsOneWidget);
    // 带 info 图标（提示卡片里唯一一个 info）
    expect(
      find.descendant(
        of: find.byType(AdvancedContent),
        matching: find.byIcon(Icons.info_outline),
      ),
      findsOneWidget,
    );

    // 卡片容器：次级容器色 + 16dp 圆角；文字用配对的 on 角色
    final scheme = Theme.of(tester.element(find.text(message))).colorScheme;
    final card = tester.widget<Container>(
      find
          .ancestor(of: find.text(message), matching: find.byType(Container))
          .first,
    );
    final decoration = card.decoration! as BoxDecoration;
    expect(decoration.color, scheme.secondaryContainer);
    expect(
      (decoration.borderRadius! as BorderRadius).topLeft.x,
      moreOrLessEquals(16),
    );
    expect(
      tester.widget<Text>(find.text(message)).style?.color,
      scheme.onSecondaryContainer,
    );
    final hintRect = tester.getRect(find.byType(InfoHintCard));
    // 页面容器直接提供 16dp 可见留白；上外边距同为 16dp。
    expect(hintRect.left, closeTo(16, 0.01));
    expect(hintRect.top, closeTo(hintRect.left, 0.01));
    expect(
      tester.getRect(find.byType(SegmentedList).first).top - hintRect.bottom,
      closeTo(16, 0.01),
    );
  });
}
