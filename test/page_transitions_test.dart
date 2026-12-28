import 'package:animations/animations.dart'
    show SharedAxisTransition, SharedAxisTransitionType;
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/predictive_back_transitions.dart';

const ValueKey<String> _firstPage = ValueKey<String>('first-page');
const ValueKey<String> _secondPage = ValueKey<String>('second-page');

/// 走真实的 `flutter/backgesture` 通道：系统事件 → 手势检测 → 路由动画，
/// 覆盖整条链路（而不是直接调路由的 handle* 方法）。
Future<void> backGesture(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? args,
]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    SystemChannels.backGesture.codec.encodeMethodCall(MethodCall(method, args)),
    (ByteData? _) {},
  );
  await tester.pump();
}

Map<String, Object?> backEvent(double progress) => <String, Object?>{
  'progress': progress,
  'swipeEdge': 0, // 左侧边缘往右滑
  'touchOffset': <double>[10 + progress * 400, 300],
};

/// 打开一个二级页面（测试里 [defaultTargetPlatform] 是 Android）。
Future<void> pumpSecondPage(
  WidgetTester tester, {
  TargetPlatform? platform,
}) async {
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      theme: ThemeData(
        platform: platform,
        pageTransitionsTheme: kLanCloudPageTransitionsTheme,
      ),
      home: const Scaffold(body: SizedBox.expand(key: _firstPage)),
    ),
  );
  navigatorKey.currentState!.push(
    LanCloudPageRoute<void>(
      builder: (_) => const Scaffold(body: SizedBox.expand(key: _secondPage)),
    ),
  );
  await tester.pumpAndSettle();
}

double pageDx(WidgetTester tester, Key key) =>
    tester.getTopLeft(find.byKey(key)).dx;

void main() {
  test('转场表：PC 使用横向 Shared Axis，移动端使用 iOS 视差', () {
    void expectSharedAxis(TargetPlatform platform) {
      final builder = kLanCloudPageTransitionBuilders[platform];
      expect(builder, isA<LanCloudSharedAxisPageTransitionsBuilder>());
      expect(
        (builder! as LanCloudSharedAxisPageTransitionsBuilder).transitionType,
        SharedAxisTransitionType.horizontal,
      );
    }

    expectSharedAxis(TargetPlatform.windows);
    expectSharedAxis(TargetPlatform.linux);
    expectSharedAxis(TargetPlatform.macOS);
    expect(
      kLanCloudPageTransitionBuilders[TargetPlatform.android],
      isA<CupertinoPredictiveBackPageTransitionsBuilder>(),
    );
    expect(
      kLanCloudPageTransitionBuilders[TargetPlatform.iOS],
      isA<CupertinoPageTransitionsBuilder>(),
    );
  });

  testWidgets('PC（Windows）：二级页面进出使用横向 Shared Axis', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: ThemeData(
          platform: TargetPlatform.windows,
          pageTransitionsTheme: kLanCloudPageTransitionsTheme,
        ),
        home: const Scaffold(body: SizedBox.expand(key: _firstPage)),
      ),
    );
    await tester.pumpAndSettle();

    navigatorKey.currentState!.push(
      LanCloudPageRoute<void>(
        builder: (_) => const Scaffold(body: SizedBox.expand(key: _secondPage)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(
      ModalRoute.of(tester.element(find.byKey(_secondPage)))?.barrierColor,
      isNull,
    );
    expect(find.byType(AnimatedModalBarrier), findsNothing);
    expect(find.byKey(_firstPage), findsOneWidget);
    expect(find.byKey(_secondPage), findsOneWidget);
    expect(pageDx(tester, _secondPage), greaterThan(0));
    expect(pageDx(tester, _firstPage), lessThan(0));

    await tester.pumpAndSettle();
    expect(pageDx(tester, _secondPage), 0);

    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SharedAxisTransition), findsWidgets);
    expect(pageDx(tester, _secondPage), greaterThan(0));
    expect(pageDx(tester, _firstPage), lessThan(0));
    await tester.pumpAndSettle();
    expect(find.byKey(_secondPage), findsNothing);
    expect(pageDx(tester, _firstPage), 0);
  });

  testWidgets('PC Shared Axis 的渐隐底色跟随浅色与深色 surfaceContainer', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final brightness in Brightness.values) {
      final navigatorKey = GlobalKey<NavigatorState>();
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF2E6BE6),
        brightness: brightness,
      );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(
            colorScheme: scheme,
            platform: TargetPlatform.windows,
            pageTransitionsTheme: kLanCloudPageTransitionsTheme,
          ),
          home: const Scaffold(body: SizedBox.expand(key: _firstPage)),
        ),
      );
      await tester.pumpAndSettle();

      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              const Scaffold(body: SizedBox.expand(key: _secondPage)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final transitions = tester
          .widgetList<SharedAxisTransition>(find.byType(SharedAxisTransition))
          .toList();
      expect(transitions, isNotEmpty);
      expect(
        transitions.every(
          (transition) => transition.fillColor == scheme.surfaceContainer,
        ),
        isTrue,
        reason: '$brightness 模式不应使用纯白或纯黑 canvasColor',
      );
      expect(scheme.surfaceContainer, isNot(Colors.white));
      expect(scheme.surfaceContainer, isNot(Colors.black));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Android：侧滑返回跟手滑动，上一页按 1/3 视差让位', (tester) async {
    await pumpSecondPage(tester);
    final double width = tester.getSize(find.byKey(_secondPage)).width;
    double barrierAlpha() => tester
        .widget<AnimatedModalBarrier>(find.byType(AnimatedModalBarrier))
        .color
        .value!
        .a;
    final settledBarrierAlpha = barrierAlpha();
    expect(
      ModalRoute.of(tester.element(find.byKey(_secondPage)))?.barrierColor,
      kLanCloudCupertinoPageTransitionBarrierColor,
    );
    expect(
      settledBarrierAlpha,
      closeTo(kLanCloudCupertinoPageTransitionBarrierColor.a, 1e-6),
    );
    expect(pageDx(tester, _secondPage), 0, reason: '静止时二级页面盖住整屏');

    await backGesture(tester, 'startBackGesture', backEvent(0));
    await backGesture(tester, 'updateBackGestureProgress', backEvent(0.4));
    final draggingBarrierAlpha = barrierAlpha();
    expect(draggingBarrierAlpha, greaterThan(0));
    expect(draggingBarrierAlpha, lessThan(settledBarrierAlpha));

    // 手指往回拖了 40%：新页面跟着滑出 40%（线性跟手，不是松手才动）
    expect(
      pageDx(tester, _secondPage),
      moreOrLessEquals(width * 0.4, epsilon: 0.5),
    );
    // 上一页同步让位：进度 60% × 1/3 屏宽
    expect(
      pageDx(tester, _firstPage),
      moreOrLessEquals(-width / 3 * 0.6, epsilon: 0.5),
    );

    // 往回拖回屏幕：新手势重新接管，位置再次跟手（不会累积偏差）
    await backGesture(tester, 'updateBackGestureProgress', backEvent(0.1));
    expect(
      pageDx(tester, _secondPage),
      moreOrLessEquals(width * 0.1, epsilon: 0.5),
    );
  });

  testWidgets('Android：松手取消按跟手位置回位，页面不出栈', (tester) async {
    await pumpSecondPage(tester);
    final double width = tester.getSize(find.byKey(_secondPage)).width;

    await backGesture(tester, 'startBackGesture', backEvent(0));
    await backGesture(tester, 'updateBackGestureProgress', backEvent(0.4));
    await backGesture(tester, 'cancelBackGesture');
    await tester.pump(const Duration(milliseconds: 100));

    final double midway = pageDx(tester, _secondPage);
    expect(midway, lessThan(width * 0.4), reason: '取消后开始回位');
    expect(midway, greaterThanOrEqualTo(0));

    await tester.pumpAndSettle();
    expect(pageDx(tester, _secondPage), 0);
    expect(find.byKey(_secondPage), findsOneWidget);
  });

  testWidgets('Android：松手提交从手指位置继续滑出，不弹回原位', (tester) async {
    await pumpSecondPage(tester);
    final double width = tester.getSize(find.byKey(_secondPage)).width;

    await backGesture(tester, 'startBackGesture', backEvent(0));
    await backGesture(tester, 'updateBackGestureProgress', backEvent(0.9));
    final double dragged = pageDx(tester, _secondPage);
    expect(dragged, moreOrLessEquals(width * 0.9, epsilon: 0.5));

    await backGesture(tester, 'commitBackGesture');
    // 提交瞬间不能弹回原位（框架原版会 reverse(from: 1.0) 重播整段退场）
    expect(pageDx(tester, _secondPage), greaterThanOrEqualTo(dragged - 0.5));

    // 剩余行程继续滑完，然后页面才出栈
    await tester.pump(const Duration(milliseconds: 60));
    expect(pageDx(tester, _secondPage), greaterThan(dragged + 1));
    await tester.pumpAndSettle();
    expect(find.byKey(_secondPage), findsNothing);
    expect(pageDx(tester, _firstPage), 0);
  });

  testWidgets('PC（Windows）：Shared Axis 不接管返回手势，提交后按系统返回出栈', (tester) async {
    await pumpSecondPage(tester, platform: TargetPlatform.windows);

    await backGesture(tester, 'startBackGesture', backEvent(0));
    await backGesture(tester, 'updateBackGestureProgress', backEvent(0.4));
    // 未实现预测性返回跟手：拖动阶段路由位置不变。
    expect(pageDx(tester, _secondPage), 0);

    await backGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(find.byKey(_secondPage), findsNothing);
  });
}
