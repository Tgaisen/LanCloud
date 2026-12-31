import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/scroll_tint.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/l10n_test_support.dart';

/// 复刻页面结构：顶栏浮层 + 等高占位 + 列表，
/// 并用 ScrollTint 按顶栏自身高度驱动收起进度。
class ProbePage extends ConsumerStatefulWidget {
  const ProbePage({super.key});

  @override
  ConsumerState<ProbePage> createState() => ProbePageState();
}

class ProbePageState extends ConsumerState<ProbePage> {
  static const double headerHeight = kToolbarHeight;

  final ScrollController scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(navigationAppearanceSettingsStateProvider);
    final navigation = ref.watch(navigationStateProvider);
    return ListenableBuilder(
      listenable: appearance.revision,
      builder: (context, _) => Scaffold(
        body: Stack(
          children: [
            ScrollTint(
              hideDistance: headerHeight,
              readBarsHidden: () => navigation.topBarHide.value,
              onBarsHidden: appearance.hideTopBar
                  ? navigation.setTopBarHideFromScroll
                  : null,
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  const SliverToBoxAdapter(
                    child: SizedBox(height: headerHeight),
                  ),
                  SliverList.builder(
                    itemCount: 40,
                    itemBuilder: (context, index) =>
                        SizedBox(height: 60, child: Text('row $index')),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: TopBarOverlay(
                height: headerHeight,
                background: Colors.white,
                builder: (context) => AppBar(title: const Text('BAR')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

double topOf(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text, skipOffstage: false)).dy;

/// 顶栏本身的顶边位置（含浮层位移）。
double barTop(WidgetTester tester) =>
    tester.getTopLeft(find.byType(AppBar, skipOffstage: false)).dy;

/// 顶栏内容的渐隐进度（TopBarOverlay 里包住 AppBar 的那个 Opacity）。
double barContentOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find
          .ancestor(
            of: find.byType(AppBar, skipOffstage: false),
            matching: find.byType(Opacity, skipOffstage: false),
          )
          .first,
    )
    .opacity;

/// 顶栏底色（不参与渐隐，始终不透明）。
Color barBackground(WidgetTester tester) => tester
    .widget<ColoredBox>(
      find
          .descendant(
            of: find.byType(TopBarOverlay, skipOffstage: false),
            matching: find.byType(ColoredBox, skipOffstage: false),
          )
          .first,
    )
    .color;

Widget navigationHost(AppEnvironment app, Widget home) => ProviderScope(
  overrides: [
    navigationAppearanceSettingsStateProvider.overrideWithValue(
      app.navigationAppearanceSettings,
    ),
    navigationStateProvider.overrideWithValue(app.navigation),
  ],
  child: MaterialApp(navigatorObservers: [topBarRouteObserver], home: home),
);

/// 复刻独立页面结构：TopBarOverlayScaffold + 长列表。
class ScaffoldProbePage extends StatefulWidget {
  const ScaffoldProbePage({super.key});

  @override
  State<ScaffoldProbePage> createState() => ScaffoldProbePageState();
}

class ScaffoldProbePageState extends State<ScaffoldProbePage> {
  final ScrollController scroll = ScrollController();

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TopBarOverlayScaffold(
      controller: scroll,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('BAR'),
      ),
      slivers: [
        SliverList.builder(
          itemCount: 40,
          itemBuilder: (context, index) =>
              SizedBox(height: 60, child: Text('row $index')),
        ),
      ],
    );
  }
}

/// 复刻独立打开的标签页（传输 / 收藏 / 网盘）：页面自绘顶栏，
/// 底色取 [topBarBackgroundColor]（读外层 ScrollTint 的滚动进度）。
class FramedTabProbePage extends StatelessWidget {
  const FramedTabProbePage({super.key});

  static const double headerHeight = kToolbarHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Stack(
        children: [
          ListView.builder(
            padding: const EdgeInsets.only(top: headerHeight),
            itemCount: 40,
            itemBuilder: (context, index) =>
                SizedBox(height: 60, child: Text('row $index')),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: TopBarOverlay(
              height: headerHeight,
              background: topBarBackgroundColor(context, scheme),
              builder: (context) => AppBar(title: const Text('BAR')),
            ),
          ),
        ],
      ),
    );
  }
}

/// 模拟隐藏底栏后独立打开的网盘 / 传输 / 收藏页：页面自身持有搜索、
/// 多选和滚动状态。
class SecondaryPageStateProbe extends StatefulWidget {
  const SecondaryPageStateProbe({super.key});

  @override
  State<SecondaryPageStateProbe> createState() =>
      SecondaryPageStateProbeState();
}

class SecondaryPageStateProbeState extends State<SecondaryPageStateProbe> {
  final TextEditingController search = TextEditingController();
  bool selecting = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: search),
            Text(selecting ? '已进入多选' : '普通状态'),
            TextButton(
              onPressed: () => setState(() => selecting = true),
              child: Text(testL10n.enteredMultiSelect),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  testWidgets('连续滚动不会重置顶栏渐变，200ms 缓动在滚动期间可见', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var tint = 0.0;
    var scopeTint = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScrollTint(
            onTintChanged: (value) => tint = value,
            child: Builder(
              builder: (context) {
                scopeTint = ScrollTint.of(context);
                return ListView.builder(
                  controller: scroll,
                  itemCount: 40,
                  itemBuilder: (context, index) =>
                      SizedBox(height: 60, child: Text('row $index')),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final leaving = <(double, double)>[];
    for (var i = 1; i <= 5; i++) {
      scroll.jumpTo(i * 20);
      await tester.pump(const Duration(milliseconds: 16));
      leaving.add((tint, scopeTint));
    }
    expect(
      leaving.any((v) => v.$1 > 0 && v.$1 < 1),
      isTrue,
      reason: '连续滚动通知不能反复重置动画，回调应收到中间进度',
    );
    expect(
      leaving.any((v) => v.$2 > 0 && v.$2 < 1),
      isTrue,
      reason: '普通页面读取的 ScrollTint.of 也应随动画过渡',
    );
    expect(
      leaving.where((v) => v.$1 > 0 && v.$1 < 1).length,
      greaterThanOrEqualTo(2),
      reason: '渐变应跨多帧缓出，不能在最初几帧内接近完成',
    );
    expect(
      tint,
      inExclusiveRange(0, 1),
      reason: '持续滚动 80ms 时仍应处于过渡中，50ms 动画会已到终点',
    );
    expect(scopeTint, inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tint, 1.0);
    expect(scopeTint, 1.0);

    scroll.jumpTo(0);
    final returning = <(double, double)>[];
    for (var i = 1; i <= 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      returning.add((tint, scopeTint));
    }
    expect(
      returning.any((v) => v.$1 > 0 && v.$1 < 1),
      isTrue,
      reason: '回到顶部同样应平滑渐变，不能瞬间切换',
    );
    expect(returning.any((v) => v.$2 > 0 && v.$2 < 1), isTrue);
    expect(
      returning.where((v) => v.$1 > 0 && v.$1 < 1).length,
      greaterThanOrEqualTo(2),
    );
    expect(tint, inExclusiveRange(0, 1));
    expect(scopeTint, inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tint, 0.0);
    expect(scopeTint, 0.0);
  });

  testWidgets('独立二级页面跨宽窄布局保持搜索与多选状态', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      navigationHost(
        app,
        const Md3ePageFrame(child: SecondaryPageStateProbe()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '保留我');
    await tester.tap(find.text(testL10n.enteredMultiSelect));
    await tester.pumpAndSettle();

    final stateBeforeResize = tester.state<SecondaryPageStateProbeState>(
      find.byType(SecondaryPageStateProbe),
    );
    expect(stateBeforeResize.search.text, '保留我');
    expect(stateBeforeResize.selecting, isTrue);

    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();
    expect(
      tester.state<SecondaryPageStateProbeState>(
        find.byType(SecondaryPageStateProbe),
      ),
      same(stateBeforeResize),
    );
    expect(stateBeforeResize.search.text, '保留我');
    expect(find.text('已进入多选'), findsOneWidget);

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(
      tester.state<SecondaryPageStateProbeState>(
        find.byType(SecondaryPageStateProbe),
      ),
      same(stateBeforeResize),
    );
    expect(find.text('已进入多选'), findsOneWidget);
  });

  testWidgets('独立页面跨宽窄布局保持滚动位置', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(navigationHost(app, const ScaffoldProbePage()));
    await tester.pumpAndSettle();
    final state = tester.state<ScaffoldProbePageState>(
      find.byType(ScaffoldProbePage),
    );
    expect(
      tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byType(BodySideInset),
              matching: find.byType(ColoredBox),
            ),
          )
          .color,
      Colors.transparent,
    );
    state.scroll.jumpTo(300);
    await tester.pumpAndSettle();
    expect(state.scroll.offset, 300);

    // 折叠 / 横屏时左右系统 inset 可能出现；正文让位包装也必须保持同一元素。
    tester.view.padding = const FakeViewPadding(left: 24, right: 24);
    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();
    expect(state.scroll.offset, 300);

    tester.view.physicalSize = const Size(400, 600);
    await tester.pumpAndSettle();
    expect(state.scroll.offset, 300);
  });

  testWidgets('独立打开的标签页：顶栏底色随滚动变色（与外壳里一致）', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      navigationHost(app, const Md3ePageFrame(child: FramedTabProbePage())),
    );
    await tester.pumpAndSettle();
    final initial = barBackground(tester);
    // 上滑一段：顶栏底色应当从 surface 过渡到 surfaceContainer
    await tester.drag(find.byType(ListView), const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(barBackground(tester), isNot(initial));
  });

  testWidgets('独立页面顶栏 1:1 跟随滚动：内容渐隐、底色不渐隐，不动外壳进度', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await app.navigationAppearanceSettings.setHideTopBar(true);
    await tester.pumpWidget(navigationHost(app, const ScaffoldProbePage()));
    final state = tester.state<ScaffoldProbePageState>(
      find.byType(ScaffoldProbePage),
    );
    await tester.pumpAndSettle();
    expect(barTop(tester), 0);
    expect(barContentOpacity(tester), 1);

    // 滑过半个顶栏高度：顶栏只上移一半，内容淡到一半，底色仍不透明
    state.scroll.jumpTo(kToolbarHeight / 2);
    await tester.pumpAndSettle();
    expect(barTop(tester), -kToolbarHeight / 2);
    expect(barContentOpacity(tester), closeTo(0.5, 0.01));
    expect(barBackground(tester).a, 1);

    // 滑过一个顶栏高度：内容完全淡出
    state.scroll.jumpTo(kToolbarHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), -kToolbarHeight);
    expect(barContentOpacity(tester), closeTo(0, 0.01));
    // 独立页面用自己的收起进度，不污染标签页共用的外壳进度
    expect(app.navigation.topBarHide.value, 0);
    expect(app.navigation.barsHide.value, 0);

    // 回到顶部恢复显示
    state.scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(barTop(tester), greaterThan(-0.5));
    expect(barContentOpacity(tester), 1);
  });

  testWidgets('顶栏与手指 1:1 跟随：滑动多少就上移多少，且不影响列表位置', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await app.navigationAppearanceSettings.setHideTopBar(true);
    await tester.pumpWidget(navigationHost(app, const ProbePage()));
    final state = tester.state<ProbePageState>(find.byType(ProbePage));
    await tester.pumpAndSettle();
    final rowBefore = topOf(tester, 'row 0');

    // 滑过半个顶栏高度：顶栏只上移一半
    state.scroll.jumpTo(ProbePageState.headerHeight / 2);
    await tester.pumpAndSettle();
    expect(barTop(tester), -ProbePageState.headerHeight / 2);

    // 滑过一个顶栏高度：完全收起
    state.scroll.jumpTo(ProbePageState.headerHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), -ProbePageState.headerHeight);
    // 列表内容位置只由滚动决定，没有额外位移
    expect(topOf(tester, 'row 0') - rowBefore, -ProbePageState.headerHeight);

    // 切换视图：带动画下滑出现，滚动位置不变
    app.navigation.animateBarsHide(0, reduceMotion: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final mid = barTop(tester);
    expect(mid, lessThan(0));
    expect(mid, greaterThan(-ProbePageState.headerHeight));

    await tester.pump(const Duration(milliseconds: 300));
    expect(barTop(tester), greaterThan(-0.5));
    expect(state.scroll.position.pixels, ProbePageState.headerHeight);
  });

  testWidgets('回到顶部恢复显示；关闭“顶栏收起”时顶栏不跟随进度', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await app.navigationAppearanceSettings.setHideTopBar(true);
    await tester.pumpWidget(navigationHost(app, const ProbePage()));
    final state = tester.state<ProbePageState>(find.byType(ProbePage));

    state.scroll.jumpTo(ProbePageState.headerHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), -ProbePageState.headerHeight);

    state.scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(barTop(tester), greaterThan(-0.5));

    // 关掉设置后，滚动不再驱动顶栏
    await app.navigationAppearanceSettings.setHideTopBar(false);
    await tester.pumpAndSettle();
    state.scroll.jumpTo(ProbePageState.headerHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), greaterThan(-0.5));
  });

  testWidgets('独立页面顶栏从 Riverpod 导航外观状态读取收起开关', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(navigationHost(app, const ScaffoldProbePage()));
    final state = tester.state<ScaffoldProbePageState>(
      find.byType(ScaffoldProbePage),
    );
    await tester.pumpAndSettle();

    state.scroll.jumpTo(kToolbarHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), greaterThan(-0.5));

    await app.navigationAppearanceSettings.setHideTopBar(true);
    await tester.pumpAndSettle();
    state.scroll.jumpTo(0);
    await tester.pumpAndSettle();
    state.scroll.jumpTo(kToolbarHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), -kToolbarHeight);
  });

  testWidgets('共享顶栏从二级路由返回时展开', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      navigationHost(
        app,
        const SharedTopBarRouteReveal(child: Scaffold(body: Text('根路由'))),
      ),
    );
    await tester.pumpAndSettle();
    app.navigation
      ..topBarHide.value = 0.6
      ..barsHide.value = 0.6;

    Navigator.of(tester.element(find.text('根路由'))).push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('二级路由')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('二级路由'), findsOneWidget);

    Navigator.of(tester.element(find.text('二级路由'))).pop();
    await tester.pumpAndSettle();

    expect(app.navigation.topBarHide.value, 0);
    expect(app.navigation.barsHide.value, 0);
  });

  testWidgets('独立页面从二级路由返回时保留滚动位置并展开顶栏', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final app = AppEnvironment();
    addTearDown(app.dispose);
    await app.navigationAppearanceSettings.setHideTopBar(true);
    await tester.pumpWidget(navigationHost(app, const ScaffoldProbePage()));
    final state = tester.state<ScaffoldProbePageState>(
      find.byType(ScaffoldProbePage),
    );
    await tester.pumpAndSettle();

    state.scroll.jumpTo(kToolbarHeight);
    await tester.pumpAndSettle();
    expect(barTop(tester), -kToolbarHeight);

    Navigator.of(tester.element(find.byType(ScaffoldProbePage))).push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('二级页面')),
      ),
    );
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('二级页面'))).pop();
    await tester.pumpAndSettle();

    expect(state.scroll.position.pixels, kToolbarHeight);
    expect(barTop(tester), closeTo(0, 0.5));
  });
}
