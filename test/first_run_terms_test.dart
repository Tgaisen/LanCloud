import 'package:animations/animations.dart' show SharedAxisTransition;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/first_run_terms.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/onboarding_layout.dart';
import 'package:lancloud/ui/system_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

void main() {
  testWidgets('安全区在 Scaffold 清空 padding 后仍保留 viewPadding', (tester) async {
    late EdgeInsets insets;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.fromLTRB(6, 120, 9, 96),
          ),
          child: Builder(
            builder: (context) {
              insets = systemUiSafeInsets(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(insets, const EdgeInsets.fromLTRB(6, 120, 9, 96));
  });

  testWidgets('欢迎页滚动视口铺满全屏，安全区只放在滚动内容里', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        builder: (context, child) => MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.fromLTRB(0, 120, 0, 96),
          ),
          child: child!,
        ),
        home: FirstRunTerms(onAccepted: () {}),
      ),
    );
    await tester.pumpAndSettle();

    // Bouncing 回弹的滚动视口不能被安全区缩小，否则只会在状态栏 /
    // 导航栏边缘被裁断；安全区应是视口内部的 padding。
    expect(
      tester.getSize(find.byType(SingleChildScrollView)),
      const Size(400, 800),
    );
    expect(find.byKey(const ValueKey('onboarding-main-card')), findsNothing);
    final iconBox = tester.widget<M3eShapedIcon>(find.byType(M3eShapedIcon));
    expect(
      tester.getTopLeft(find.byType(M3eShapedIcon)).dy,
      greaterThanOrEqualTo(120),
    );
    // 与「开始使用」页同一套 MD3E 主视觉，图标使用 Login。
    expect(iconBox.size, 88);
    expect(iconBox.iconSize, 44);
    expect(iconBox.icon, app_icons.Icons.login);
    expect(iconBox.shape, Shapes.c4SidedCookie);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('引导页切换宿主：PC 与移动端宽屏用 Shared Axis，移动端窄屏保留 Cupertino', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final showStart = ValueNotifier(false);
    addTearDown(showStart.dispose);
    final scenarios = <({TargetPlatform platform, Size size, bool sharedAxis})>[
      (
        platform: TargetPlatform.windows,
        size: const Size(1200, 800),
        sharedAxis: true,
      ),
      (
        platform: TargetPlatform.android,
        size: const Size(1200, 800),
        sharedAxis: true,
      ),
      (
        platform: TargetPlatform.android,
        size: const Size(400, 800),
        sharedAxis: false,
      ),
    ];

    for (final scenario in scenarios) {
      tester.view.physicalSize = scenario.size;
      showStart.value = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: scenario.platform),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: ValueListenableBuilder<bool>(
            valueListenable: showStart,
            builder: (context, start, _) {
              final scheme = Theme.of(context).colorScheme;
              final l10n = AppLocalizations.of(context);
              return OnboardingPageTransitionSwitcher(
                child: KeyedSubtree(
                  key: ValueKey(start),
                  child: Scaffold(
                    backgroundColor: scheme.surfaceContainer,
                    body: Center(
                      child: Text(
                        start ? l10n.startUsingTitle : l10n.firstRunWelcome,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      showStart.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      if (scenario.sharedAxis) {
        expect(find.byType(SharedAxisTransition), findsWidgets);
        expect(find.byType(CupertinoPageTransition), findsNothing);
      } else {
        expect(find.byType(CupertinoPageTransition), findsWidgets);
        expect(find.byType(SharedAxisTransition), findsNothing);
      }
      expect(find.text(testL10n.firstRunWelcome), findsOneWidget);
      expect(find.text(testL10n.startUsingTitle), findsOneWidget);
      if (scenario.size.width >= kOnboardingWideBreakpoint) {
        final scheme = Theme.of(
          tester.element(find.text(testL10n.firstRunWelcome)),
        ).colorScheme;
        expect(
          find.ancestor(
            of: find.text(testL10n.firstRunWelcome),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox &&
                  widget.color == scheme.surfaceContainer,
            ),
          ),
          findsWidgets,
        );
      }

      await tester.pumpAndSettle();
      expect(find.text(testL10n.firstRunWelcome), findsNothing);
      expect(find.text(testL10n.startUsingTitle), findsOneWidget);
    }
  });

  testWidgets('窄屏英文大字号下协议行仍整体居中且可正常勾选', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: FirstRunTerms(onAccepted: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final checkbox = find.byType(Checkbox);
    final consentRow = find
        .ancestor(of: checkbox, matching: find.byType(Row))
        .first;
    final next = find.widgetWithText(
      M3eButton,
      lookupAppLocalizations(const Locale('en')).agreeAndContinue,
    );
    expect(
      tester.getCenter(consentRow).dx,
      closeTo(tester.getCenter(next).dx, 1),
    );
    expect(tester.getSize(consentRow).width, lessThanOrEqualTo(288));
    expect(tester.widget<M3eButton>(next).onPressed, isNull);

    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<M3eButton>(next).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('欢迎页的导航栏也沉浸：透明、不加系统遮罩、图标随主题', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: FirstRunTerms(onAccepted: () {}),
      ),
    );
    await tester.pumpAndSettle();

    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find
          .descendant(
            of: find.byType(FirstRunTerms),
            matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          )
          .first,
    );
    // 和主界面同一份系统栏样式：状态栏 / 导航栏都透明
    expect(region.value.statusBarColor, Colors.transparent);
    expect(region.value.systemNavigationBarColor, Colors.transparent);
    expect(region.value.systemNavigationBarDividerColor, Colors.transparent);
    // Android 15+ 强制透明，垫在后面的系统遮罩必须关掉
    expect(region.value.systemNavigationBarContrastEnforced, isFalse);
    // 浅色主题 → 导航栏用深色图标
    expect(region.value.systemNavigationBarIconBrightness, Brightness.dark);
  });

  testWidgets('协议勾选读出完整句子，两个协议链接保持独立可访问', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: FirstRunTerms(onAccepted: () {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.bySemanticsLabel(
        '${testL10n.agreementConsentPrefix}'
        '${testL10n.aboutTerms}'
        '${testL10n.agreementConjunction}'
        '${testL10n.aboutPrivacy}',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(testL10n.aboutTerms), findsOneWidget);
    expect(find.bySemanticsLabel(testL10n.aboutPrivacy), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('大屏欢迎页：勾选协议后才启用下一步并保存同意版本', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var accepted = false;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: FirstRunTerms(onAccepted: () => accepted = true),
      ),
    );
    await tester.pumpAndSettle();

    final cardFinder = find.byKey(const ValueKey('onboarding-main-card'));
    expect(cardFinder, findsOneWidget);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      Theme.of(tester.element(find.byType(FirstRunTerms)))
          .colorScheme
          .surfaceContainer,
    );
    expect(
      tester.widget<Material>(cardFinder).color,
      Theme.of(tester.element(cardFinder)).scaffoldBackgroundColor,
    );
    final cardRect = tester.getRect(cardFinder);
    expect(cardRect.left, moreOrLessEquals(336, epsilon: 0.01));
    expect(cardRect.top, 8);
    expect(cardRect.right, 1192);
    expect(cardRect.bottom, 792);
    expect(
      tester.getRect(find.byType(M3eShapedIcon)).right,
      lessThan(cardRect.left),
    );

    final next = find.widgetWithText(M3eButton, testL10n.agreeAndContinue);
    final exit = find.widgetWithText(M3eButton, testL10n.disagreeAndExit);
    expect(next, findsOneWidget);
    expect(exit, findsOneWidget);
    // 两个按钮统一尺寸，只通过颜色区分主次。
    expect(tester.getSize(next), const Size(360, 48));
    expect(tester.getSize(exit), const Size(360, 48));
    final contentBox = find.ancestor(
      of: next,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ConstrainedBox &&
            widget.constraints.maxWidth == kOnboardingContentMaxWidth,
      ),
    );
    expect(contentBox, findsOneWidget);
    expect(tester.getSize(contentBox).width, 824);
    expect(tester.widget<M3eButton>(next).onPressed, isNull);
    expect(tester.widget<M3eButton>(exit).onPressed, isNotNull);
    expect(tester.widget<M3eButton>(next).style, M3EButtonStyle.filled);
    expect(tester.widget<M3eButton>(exit).style, M3EButtonStyle.text);

    Material materialOf(Finder button) => tester.widget<Material>(
      find.descendant(of: button, matching: find.byType(Material)).first,
    );
    double radiusOf(Finder button) {
      final shape = materialOf(button).shape! as RoundedRectangleBorder;
      return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x;
    }

    final scheme = Theme.of(tester.element(next)).colorScheme;
    // 静止统一使用 M3E square 档（12dp 圆角），只通过配色区分主次。
    expect(radiusOf(next), moreOrLessEquals(12, epsilon: 0.5));
    expect(radiusOf(exit), moreOrLessEquals(12, epsilon: 0.5));
    expect(materialOf(next).color, isNot(materialOf(exit).color));
    expect(materialOf(next).color, isNot(scheme.primary));
    expect(materialOf(exit).color, Colors.transparent);
    final exitLabel = tester.widget<Text>(
      find.descendant(of: exit, matching: find.byType(Text)),
    );
    expect(exitLabel.style?.color, scheme.primary);

    final checkbox = find.byType(Checkbox);
    expect(find.byType(CheckboxListTile), findsNothing);
    final consentRow = find
        .ancestor(of: checkbox, matching: find.byType(Row))
        .first;
    // 复选框与协议文案收缩到实际内容宽度后整体居中，不再铺满 400dp 而偏左。
    expect(tester.getSize(consentRow).width, lessThan(380));
    expect(
      tester.getCenter(consentRow).dx,
      closeTo(tester.getCenter(next).dx, 1),
    );
    // 普通文案区域不响应勾选，只有 Checkbox 本身可以切换。
    final copy = find.byKey(const ValueKey('agreement-copy'));
    await tester.tapAt(tester.getTopLeft(copy) + const Offset(8, 10));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);

    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<M3eButton>(next).onPressed, isNotNull);
    // 勾选协议后启用主操作：形状保持 12dp square，配色切换为主色。
    expect(radiusOf(next), moreOrLessEquals(12, epsilon: 0.5));
    expect(materialOf(next).color, scheme.primary);

    // 按下统一形变到 8dp 方角，松开弹回各自的静止形状。
    final nextPress = await tester.press(next);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 120));
    expect(radiusOf(next), lessThan(12));
    await nextPress.cancel();
    await tester.pumpAndSettle();
    expect(radiusOf(next), moreOrLessEquals(12, epsilon: 0.5));

    final exitPress = await tester.press(exit);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 120));
    expect(radiusOf(exit), lessThan(12));
    await exitPress.cancel();
    await tester.pumpAndSettle();
    expect(radiusOf(exit), moreOrLessEquals(12, epsilon: 0.5));

    // 超宽窗口：右卡片超过 1032dp 后，正文保持 1000dp 并随宽度居中扩张留白。
    tester.view.physicalSize = const Size(1800, 900);
    await tester.pumpAndSettle();
    final ultraCardRect = tester.getRect(cardFinder);
    expect(tester.getSize(contentBox).width, closeTo(1000, 0.01));
    expect(
      tester.getTopLeft(contentBox).dx,
      closeTo(ultraCardRect.left + (ultraCardRect.width - 1000) / 2, 0.01),
    );

    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(accepted, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('terms_accepted_version'), isNotNull);

    // 桌面端点按“不同意并退出”必须触发退出动作，而不是无响应的系统返回。
    var exited = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: FirstRunTerms(
          key: const ValueKey('exit-test'),
          onAccepted: () {},
          onExit: () => exited = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(M3eButton, testL10n.disagreeAndExit));
    await tester.pumpAndSettle();
    expect(exited, isTrue);
  });
}
