import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';

import 'support/l10n_test_support.dart';

// 出口只透出自己的 wrapper；测试要断言 m3e_core 的具体控件就直连它。
import 'package:m3e_core/m3e_core.dart'
    show
        M3ECircularProgressIndicator,
        M3ELinearProgressIndicator,
        M3ELinearWavyProgressIndicator,
        M3ELoadingIndicator;

/// m3e_core 与应用同处 material_ui 之上，这里守住「MD3E 控件能正常渲染 /
/// 打开」这条底线（迁移前它们之间还需要一层主题桥，现已删除）。
Widget host(Widget child) => MaterialApp(
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E6BE6)),
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('独立页面阅读宽度：宽屏限制 680dp，窄屏仅保留内容边距', (tester) async {
    Future<double> measure(
      double screenWidth, {
      double maxWidth = kM3eReadingMaxWidth,
    }) async {
      tester.view.physicalSize = Size(screenWidth, 800);
      tester.view.devicePixelRatio = 1;
      final key = UniqueKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                M3eReadingSliverPadding(
                  maxWidth: maxWidth,
                  sliver: SliverToBoxAdapter(
                    child: SizedBox(key: key, height: 20),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return tester.getSize(find.byKey(key)).width;
    }

    addTearDown(tester.view.reset);
    expect(await measure(1200), kM3eReadingMaxWidth);
    expect(
      await measure(1200, maxWidth: kProfileDetailPaneContentMaxWidth),
      kProfileDetailPaneContentMaxWidth,
    );
    expect(await measure(400), 400 - kM3eSectionPagePadding.horizontal);

    // 列表-详情右窗格：未到上限时保持普通页 16dp；超过后内容固定 1000dp，
    // 两侧留白按窗格宽度继续扩大。
    expect(centeredContentHorizontalPadding(856), 16);
    expect(centeredContentHorizontalPadding(1000), 16);
    expect(centeredContentHorizontalPadding(1032), 16);
    expect(centeredContentHorizontalPadding(1040), 20);
    expect(centeredContentHorizontalPadding(1200), 100);
    expect(centeredContentWidth(856), 824);
    expect(centeredContentWidth(1032), 1000);
    expect(centeredContentWidth(1200), 1000);
  });

  testWidgets('MD3E 加载指示器 / 进度条能在框架主题下渲染', (tester) async {
    await tester.pumpWidget(
      host(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            M3eLoadingIndicator(semanticsLabel: '加载中'),
            M3eLinearProgressIndicator(value: 0.5),
            M3eLinearProgressIndicator(value: 0.5, wavy: true, waveSpeed: 0),
            M3eCircularProgressIndicator(value: 0.25),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 32));

    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<M3ELinearWavyProgressIndicator>(
            find.byType(M3ELinearWavyProgressIndicator),
          )
          .waveSpeed,
      0,
    );
    expect(find.byType(M3ELoadingIndicator), findsOneWidget);
    expect(find.byType(M3ELinearProgressIndicator), findsOneWidget);
    expect(find.byType(M3ELinearWavyProgressIndicator), findsOneWidget);
    expect(find.byType(M3ECircularProgressIndicator), findsOneWidget);
    expect(find.bySemanticsLabel('加载中'), findsOneWidget);
    expect(
      tester.widget<M3eLoadingIndicator>(find.byType(M3eLoadingIndicator)).size,
      kM3ePageLoadingIndicatorSize,
    );
  });

  testWidgets('线性进度条：平直按线宽传，波浪按容器高度传', (tester) async {
    Future<Size> measure(Widget child) async {
      final Key key = UniqueKey();
      await tester.pumpWidget(host(KeyedSubtree(key: key, child: child)));
      return tester.getSize(find.byKey(key));
    }

    // 平直：默认 4dp；显式值即线宽（备份页 AppBar 下那条 2dp 细线靠它）。
    expect((await measure(const M3eLinearProgressIndicator())).height, 4);
    expect(
      (await measure(const M3eLinearProgressIndicator(height: 2))).height,
      2,
    );
    // 波浪：这个参数是容器高度（波幅叠在 4dp 线宽上），默认 10dp。
    expect(
      (await measure(const M3eLinearProgressIndicator(wavy: true))).height,
      10,
    );
  });

  testWidgets('MD3E 模态底部弹窗能在根 Navigator 上打开', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF2E6BE6),
            brightness: Brightness.dark,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showM3EModalBottomSheet<void>(
                  context: context,
                  builder: (_) => const M3EBottomSheet(
                    title: Text('测试弹窗'),
                    child: SizedBox(height: 120),
                  ),
                ),
                child: Text(testL10n.open),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text(testL10n.open));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(M3EBottomSheet), findsOneWidget);
    expect(find.text('测试弹窗'), findsOneWidget);
  });

  testWidgets('属性卡与加载对话框里的等待态用 M3E 环形进度条', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              pageContext = context;
              return const PropertyHeaderCard(
                icon: Icons.folder_outlined,
                title: '测试文件夹',
                loading: true,
              );
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 32));

    // 属性卡标题右侧的小圆环
    expect(find.byType(M3eCircularProgressIndicator), findsOneWidget);
    // 尺寸跟标题字号一致（视觉重量对齐左侧文字）
    expect(
      tester
          .widget<M3eCircularProgressIndicator>(
            find.byType(M3eCircularProgressIndicator),
          )
          .size,
      Theme.of(pageContext).textTheme.titleMedium?.fontSize,
    );
    expect(tester.takeException(), isNull);

    // 加载对话框（提取码 / 网页登录完成共用）：同样用 M3E 环形进度条
    unawaited(showLoadingDialog(pageContext, '处理中'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(find.byType(M3eCircularProgressIndicator), findsNWidgets(2));

    Navigator.of(pageContext).pop();
    // 不确定进度的圆环会一直转，不能等它 settle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('异步操作等待弹窗在完成前保持显示并自动关闭', (tester) async {
    late BuildContext pageContext;
    final action = Completer<int>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              pageContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    final result = runWithLoadingDialog<int>(
      pageContext,
      text: testL10n.addingUploadTasks,
      action: () => action.future,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));

    expect(find.text(testL10n.addingUploadTasks), findsOneWidget);
    expect(find.byType(M3eCircularProgressIndicator), findsOneWidget);

    action.complete(3);
    expect(await result, 3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(testL10n.addingUploadTasks), findsNothing);
  });

  testWidgets('弹窗打开期间切换深浅色，弹窗背景跟着变', (tester) async {
    late BuildContext pageContext;
    const seed = Color(0xFF2E6BE6);
    Widget app(Brightness brightness) => MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
        ),
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    await tester.pumpWidget(app(Brightness.light));
    unawaited(
      showAppSheet<void>(pageContext, child: const SizedBox(height: 80)),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<M3EBottomSheet>(find.byType(M3EBottomSheet))
          .backgroundColor,
      ColorScheme.fromSeed(seedColor: seed).surfaceContainerLow,
    );

    // 打开期间切到深色：背景要跟着换成深色板（否则弹窗里的控件会看不清）
    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<M3EBottomSheet>(find.byType(M3EBottomSheet))
          .backgroundColor,
      ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.dark,
      ).surfaceContainerLow,
    );
  });

  test('M3E 强调排版：字号与基线一致、字重更重', () {
    // 用带完整字号 / 字重的 M3 typography 做基线比对。
    final base = Typography.dense2021;
    final emphasized = m3eEmphasizedTextTheme(base);

    expect(emphasized.titleLarge!.fontSize, base.titleLarge!.fontSize);
    expect(
      emphasized.titleLarge!.fontWeight!.value,
      greaterThan(base.titleLarge!.fontWeight!.value),
    );
    expect(emphasized.bodyMedium!.fontSize, base.bodyMedium!.fontSize);
    expect(
      emphasized.bodyMedium!.fontWeight!.value,
      greaterThan(base.bodyMedium!.fontWeight!.value),
    );
  });

  testWidgets('context.m3eEmphasizedTheme 基于已本地化的排版派生', (tester) async {
    late TextTheme base;
    late TextTheme emphasized;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorSchemeSeed: const Color(0xFF2E6BE6)),
        home: Builder(
          builder: (context) {
            base = Theme.of(context).textTheme;
            emphasized = context.m3eEmphasizedTheme;
            return const SizedBox();
          },
        ),
      ),
    );

    expect(emphasized.titleLarge!.fontSize, base.titleLarge!.fontSize);
    expect(
      emphasized.titleLarge!.fontWeight!.value,
      greaterThan(base.titleLarge!.fontWeight!.value),
    );
    expect(
      emphasized.labelLarge!.fontWeight!.value,
      greaterThan(base.labelLarge!.fontWeight!.value),
    );
  });
}
