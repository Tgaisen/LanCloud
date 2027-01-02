import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/settings_page.dart';
import 'package:m3e_core/m3e_core.dart' show M3EHorizontalFloatingToolbar;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/app_test_scope.dart';

import 'support/l10n_test_support.dart';

Widget host(Widget child) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: Scaffold(body: Center(child: child)),
  );
}

/// 语义树里是否存在包含 [target] 的文本（label 或 tooltip，节点位置不重要）。
/// IconButton 的 tooltip 走的是 SemanticsData.tooltip，TalkBack 会把它当
/// 控件名称读出来，所以这里两种都要看。
bool hasLabel(WidgetTester tester, String target) {
  // 语义树挂在 RenderView 的 PipelineOwner 上（binding.pipelineOwner 已弃用）。
  final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
  var found = false;
  void walk(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.label.contains(target) || data.tooltip.contains(target)) {
      found = true;
    }
    node.visitChildren((child) {
      walk(child);
      return true;
    });
  }

  walk(owner.rootSemanticsNode!);
  return found;
}

/// 语义树里第一个「label 或 tooltip 包含 [target]」的节点数据。
SemanticsData? semanticsData(WidgetTester tester, String target) {
  // 语义树挂在 RenderView 的 PipelineOwner 上（binding.pipelineOwner 已弃用）。
  final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
  SemanticsData? found;
  void walk(SemanticsNode node) {
    if (found != null) return;
    final data = node.getSemanticsData();
    if (data.label.contains(target) || data.tooltip.contains(target)) {
      found = data;
      return;
    }
    node.visitChildren((child) {
      walk(child);
      return true;
    });
  }

  walk(owner.rootSemanticsNode!);
  return found;
}

/// 语义树里的全部节点（先序遍历）。
List<SemanticsNode> semanticsNodes(WidgetTester tester) {
  final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
  final result = <SemanticsNode>[];
  void walk(SemanticsNode node) {
    result.add(node);
    node.visitChildren((child) {
      walk(child);
      return true;
    });
  }

  walk(owner.rootSemanticsNode!);
  return result;
}

void main() {
  final navigationItems = <M3eShellNavigationItem>[
    M3eShellNavigationItem(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home_outlined),
      label: testL10n.tabHome,
    ),
    M3eShellNavigationItem(
      icon: Icon(Icons.folder_outlined),
      selectedIcon: Icon(Icons.folder),
      label: testL10n.tabDrive,
    ),
    M3eShellNavigationItem(
      icon: Icon(Icons.swap_vert_outlined),
      selectedIcon: Icon(Icons.swap_vert),
      label: testL10n.tabTransfers,
    ),
    M3eShellNavigationItem(
      icon: Icon(Icons.star_border),
      selectedIcon: Icon(Icons.star_outline),
      label: testL10n.favorite,
    ),
    M3eShellNavigationItem(
      icon: Icon(Icons.person_outline),
      selectedIcon: Icon(Icons.person),
      label: testL10n.tabProfile,
    ),
  ];

  testWidgets('悬浮导航开关动态切换原生 NavigationBar 与 M3E 工具栏', (tester) async {
    var floating = false;
    late StateSetter setHostState;
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return SizedBox(
              width: 360,
              child: M3eShellNavigationBar(
                floating: floating,
                items: navigationItems,
                selectedIndex: 0,
                onDestinationSelected: (_) {},
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(M3EHorizontalFloatingToolbar), findsNothing);

    setHostState(() => floating = true);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(M3EHorizontalFloatingToolbar), findsOneWidget);
    expect(tester.takeException(), isNull);

    setHostState(() => floating = false);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(M3EHorizontalFloatingToolbar), findsNothing);
  });

  testWidgets('M3E 悬浮导航：五项不溢出，名称、Tab 位置和选中态完整', (tester) async {
    final handle = tester.ensureSemantics();
    var selectedIndex = 0;
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 360,
          child: StatefulBuilder(
            builder: (context, setState) => M3eShellNavigationBar(
              floating: true,
              items: navigationItems,
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) {
                setState(() => selectedIndex = index);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final home = tester
        .getSemantics(find.byKey(const ValueKey('m3e-nav-tab-0-of-5')))
        .getSemanticsData();
    final drive = tester
        .getSemantics(find.byKey(const ValueKey('m3e-nav-tab-1-of-5')))
        .getSemanticsData();
    expect(home.label, contains(testL10n.tabHome));
    expect(home.label, contains('1'));
    expect(home.flagsCollection.isSelected.name, 'isTrue');
    expect(home.flagsCollection.isButton, isTrue);
    expect(home.hasAction(SemanticsAction.tap), isTrue);
    expect(drive.label, contains(testL10n.tabDrive));
    expect(drive.flagsCollection.isSelected.name, 'isFalse');

    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    final driveNode = tester.getSemantics(
      find.byKey(const ValueKey('m3e-nav-tab-1-of-5')),
    );
    owner.performAction(driveNode.id, SemanticsAction.tap);
    await tester.pumpAndSettle();

    expect(selectedIndex, 1);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('m3e-nav-tab-1-of-5')))
          .getSemanticsData()
          .flagsCollection
          .isSelected
          .name,
      'isTrue',
    );
    handle.dispose();
  });

  testWidgets('M3E 悬浮导航：宽度跟随内容且不绘制阴影', (tester) async {
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 360,
          child: Center(
            child: M3eShellNavigationBar(
              floating: true,
              items: navigationItems.take(3).toList(growable: false),
              selectedIndex: 0,
              onDestinationSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final toolbarFinder = find.byType(M3EHorizontalFloatingToolbar);
    final toolbar = tester.widget<M3EHorizontalFloatingToolbar>(toolbarFinder);
    final scheme = Theme.of(tester.element(toolbarFinder)).colorScheme;
    expect(tester.getSize(toolbarFinder).width, lessThan(300));
    expect(
      toolbar.decoration?.contentPadding,
      const EdgeInsets.symmetric(horizontal: 8),
    );
    expect(toolbar.decoration?.motion, M3EMotion.expressiveSpatialFast);
    expect(
      toolbar.decoration?.colors?.toolbarContainerColor,
      scheme.surfaceContainer,
    );
    expect(toolbar.decoration?.colors?.toolbarContentColor, scheme.onSurface);
    expect(toolbar.decoration?.expandedShadowElevation, 0);
    expect(toolbar.decoration?.collapsedShadowElevation, 0);
    expect(
      (tester
                  .widget<Ink>(
                    find.byKey(const ValueKey('m3e-nav-visual-0-of-3')),
                  )
                  .decoration
              as BoxDecoration)
          .color,
      scheme.secondaryContainer,
    );
    expect(
      tester
          .widget<IconTheme>(find.byKey(const ValueKey('m3e-nav-icon-0-of-3')))
          .data
          .color,
      scheme.onSecondaryContainer,
    );
    expect(
      tester
          .widget<IconTheme>(find.byKey(const ValueKey('m3e-nav-icon-1-of-3')))
          .data
          .color,
      scheme.onSurfaceVariant,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('M3E 悬浮导航：从最后一项切换时动画全程不溢出', (tester) async {
    var selectedIndex = 2;
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 360,
          child: Center(
            child: StatefulBuilder(
              builder: (context, setState) => M3eShellNavigationBar(
                floating: true,
                items: navigationItems.take(3).toList(growable: false),
                selectedIndex: selectedIndex,
                onDestinationSelected: (index) {
                  setState(() => selectedIndex = index);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('m3e-nav-tab-0-of-3')));
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();

    expect(selectedIndex, 0);
  });

  // 首页快捷操作栏：图标按钮的文字标签在可点区域下面，必须显式合成语义节点，
  // 否则 TalkBack 聚焦到按钮上读不出名称（读屏用户反馈过的问题）。
  testWidgets('快捷操作按钮读出名称且可激活', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(
        ExpressiveIconButton(
          icon: Icons.open_in_new,
          label: testL10n.openLink,
          onPressed: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final data = tester
        .getSemantics(find.byType(ExpressiveIconButton))
        .getSemanticsData();
    expect(data.label, testL10n.openLink);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  testWidgets('带角标的快捷操作把数量并进标签', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(
        ExpressiveIconButton(
          icon: Icons.swap_vert,
          label: testL10n.tabTransfers,
          badge: '2',
          onPressed: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final label = tester
        .getSemantics(find.byType(ExpressiveIconButton))
        .getSemanticsData()
        .label;
    expect(label, contains(testL10n.tabTransfers));
    expect(label, contains('2'));
    handle.dispose();
  });

  testWidgets('带数量角标的分栏标题合并为一个语义节点', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(SectionHeader(title: testL10n.inProgress, count: 3)),
    );
    await tester.pumpAndSettle();

    final nodes = semanticsNodes(tester)
        .where(
          (node) =>
              node.getSemanticsData().label.contains(testL10n.inProgress) ||
              node.getSemanticsData().label == '3',
        )
        .toList();
    expect(nodes, hasLength(1));
    expect(
      nodes.single.getSemanticsData().label,
      contains(testL10n.inProgress),
    );
    expect(nodes.single.getSemanticsData().label, contains('3'));
    handle.dispose();
  });

  // 置灰的操作项（onPressed == null）此前没有自己的语义节点，文字会冒泡到
  // 上层：读屏聚焦窗口最外层会念出「下载」。这里钉住「有自己的节点 + 带停用状态」。
  testWidgets('置灰的多选操作项有自己的标签与停用状态', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(
        BatchAction(
          icon: Icons.download_outlined,
          label: testL10n.download,
          onPressed: null,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final data = tester
        .getSemantics(find.byType(BatchAction))
        .getSemanticsData();
    expect(data.label, testL10n.download);
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    // 读屏据此播报「已停用」
    expect(data.flagsCollection.isEnabled.name, 'isFalse');

    // 根节点不应把「下载」吸上去（修复前正是这个症状）
    // 语义树挂在 RenderView 的 PipelineOwner 上（binding.pipelineOwner 已弃用）。
    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    final root = owner.rootSemanticsNode!;
    expect(root.getSemanticsData().label, isNot(contains(testL10n.download)));
    handle.dispose();
  });

  // 分区标题与展开/收起按钮读屏读成连贯的一项，且语义节点自带切换动作
  // （触摸仍然只有右侧按钮能点，见 home_section_test）。
  testWidgets('分区标题读作「收起/展开 + 标题」且可点', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(
        SectionCard(
          title: testL10n.quickAccess,
          expanded: true,
          onToggle: () {},
          child: const SizedBox(height: 10),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final data = semanticsData(
      tester,
      testL10n.collapseSection(testL10n.quickAccess),
    );
    expect(data, isNotNull);
    expect(data!.hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  testWidgets('返回按钮读得出名称', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(Builder(builder: (context) => AppBarBackButton(onPressed: () {}))),
    );
    await tester.pumpAndSettle();

    // 名称来自 MaterialLocalizations 的返回按钮 tooltip
    expect(hasLabel(tester, '返回'), isTrue);
    handle.dispose();
  });

  // 多选选中态（选中只换了图标，读屏看不出来）。
  testWidgets('多选选中的条目带 selected 状态', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(
        Md3ListItem(
          icon: Icons.folder_outlined,
          title: '测试文件夹',
          subtitle: testL10n.folder,
          selected: true,
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final data = tester
        .getSemantics(find.byType(Md3ListItem))
        .getSemanticsData();
    expect(data.flagsCollection.isSelected.name, 'isTrue');
    handle.dispose();
  });

  testWidgets('Md3ListItem 按标题类型、副标题顺序提供读屏名称，尾部按钮保持独立', (tester) async {
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      host(
        Md3ListItem(
          icon: Icons.folder,
          title: '示例文件夹名称',
          subtitle: '副标题内容',
          semanticsType: testL10n.folderWithColor(testL10n.folderColorGreen),
          selected: true,
          onTap: () {},
          trailing: M3eIconButton(
            tooltip: testL10n.moreActions,
            icon: Icons.more_vert,
            onPressed: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nodes = semanticsNodes(tester);
    final row = nodes
        .firstWhere((node) => node.getSemanticsData().label.contains('示例文件夹名称'))
        .getSemanticsData();
    expect(row.label, '示例文件夹名称. 文件夹的颜色为绿色\n副标题内容');
    expect(row.label, isNot(contains(testL10n.moreActions)));
    expect(row.hasAction(SemanticsAction.tap), isTrue);
    expect(row.flagsCollection.isSelected.name, 'isTrue');

    final menu = nodes
        .firstWhere(
          (node) => node.getSemanticsData().label == testL10n.moreActions,
        )
        .getSemanticsData();
    expect(menu.hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  // 「进入多选」的播报文案走本地化，且只有真正进入多选那一刻才发。
  testWidgets('进入多选播报本地化文案', (tester) async {
    final announcements = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (
          message,
        ) async {
          final event = message as Map<dynamic, dynamic>;
          if (event['type'] == 'announce') {
            announcements.add(
              (event['data'] as Map<dynamic, dynamic>)['message'] as String,
            );
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
    );

    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => announceEnteredMultiSelect(context),
            child: const Text('进入'),
          ),
        ),
      ),
    );
    // 只是把界面搭起来（多选条常驻在树里）不能有播报
    expect(announcements, isEmpty);

    await tester.tap(find.text('进入'));
    await tester.pumpAndSettle();
    // 播报延后到「下一帧 + 250ms」：等这一帧的语义树更新落地后再发，
    // 否则读屏会把刚排队的播报冲掉。
    await tester.pump(const Duration(milliseconds: 400));
    expect(announcements, [testL10n.enteredMultiSelect]);
  });

  // 设置页滑杆：M3ESlider 是自绘控件，滑杆语义是在 SettingsSliderTile 外面合成的。
  // 钉住「TalkBack 按 SeekBar 读出标题与当前值 + 上/下滑可调」；同时钉住
  // 内部手势语义已被屏蔽——暴露的 tap 会让读屏双击按中心点按、跳到中间档。
  testWidgets('设置页滑杆：读出滑杆角色与当前值，上/下滑调节并落盘', (tester) async {
    final handle = tester.ensureSemantics();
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
          home: const SettingsCategoryPage(
            category: SettingsCategory.transferConnection,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final entry = find.text(testL10n.requestInterval);
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    // ensureVisible 会把条目贴到浮层顶栏下面（语义节点被裁剪）：往回滚一点
    await tester.drag(find.byType(SettingsCategoryPage), const Offset(0, 240));
    await tester.pumpAndSettle();

    final slider = find.byKey(
      const ValueKey('settings-slider-semantics-网络请求间隔'),
    );
    expect(slider, findsOneWidget);

    SemanticsData data() => tester.getSemantics(slider).getSemanticsData();
    expect(data().flagsCollection.isSlider, isTrue);
    expect(data().label, testL10n.requestInterval);
    expect(data().hint, isNotEmpty);
    expect(data().value, testL10n.requestIntervalSubtitle(100));
    expect(data().increasedValue, testL10n.requestIntervalSubtitle(150));
    expect(data().decreasedValue, testL10n.requestIntervalSubtitle(75));
    expect(data().hasAction(SemanticsAction.increase), isTrue);
    expect(data().hasAction(SemanticsAction.decrease), isTrue);
    final matchingNodes = semanticsNodes(tester).where((node) {
      final nodeData = node.getSemanticsData();
      return nodeData.label == testL10n.requestInterval ||
          nodeData.hint == data().hint ||
          nodeData.value == testL10n.requestIntervalSubtitle(100);
    });
    expect(matchingNodes, hasLength(1));
    // 内部手势语义不再暴露：读屏双击不会把值按到中间档
    expect(data().hasAction(SemanticsAction.tap), isFalse);
    expect(data().hasAction(SemanticsAction.scrollRight), isFalse);

    // 模拟 TalkBack 上滑：+1 档、写设置，节点值跟着更新
    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    owner.performAction(
      tester.getSemantics(slider).id,
      SemanticsAction.increase,
    );
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.requestInterval, 150);
    expect(data().value, testL10n.requestIntervalSubtitle(150));

    // 下滑：回到原档并写回
    owner.performAction(
      tester.getSemantics(slider).id,
      SemanticsAction.decrease,
    );
    await tester.pumpAndSettle();
    expect(environment.settingsState.store.requestInterval, 100);
    expect(data().value, testL10n.requestIntervalSubtitle(100));

    handle.dispose();
  });

  // 按钮组（网盘页「布局 / 排序」、收藏页排序、设置页主题模式等）：
  // m3e_core 的 M3EToggleButton 会在按钮外再套一层 `Semantics(checked:)`，
  // 每个按钮因此有两个重叠节点——先「复选框」（无名称无动作）、再「按钮」。
  // 组件层（m3e.dart）现在合成一个节点：名称 + 选中态 + 点击。这里钉住
  // 「一个按钮一个节点」以及节点几何与真实按钮一致。
  testWidgets('连接式按钮组：一个按钮一个语义节点（名称 + 选中 + 点击）', (tester) async {
    final handle = tester.ensureSemantics();
    String? picked;
    await tester.pumpWidget(
      host(
        M3eConnectedButtonGroup<String>(
          values: [testL10n.system, testL10n.light, testL10n.dark],
          selected: testL10n.system,
          onSelected: (value) => picked = value,
          labelOf: (value) => Text(value),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nodes = semanticsNodes(tester);
    List<SemanticsNode> nodesOf(String label) => [
      for (final node in nodes)
        if (node.getSemanticsData().label == label) node,
    ];
    for (final label in [testL10n.system, testL10n.light, testL10n.dark]) {
      final matches = nodesOf(label);
      expect(matches, hasLength(1), reason: '每个按钮应只有一个语义节点（$label）');
      final data = matches.single.getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isChecked.name, isNot('none'));
    }
    // 选中态只在当前项
    expect(
      nodesOf(testL10n.system).single
          .getSemanticsData()
          .flagsCollection
          .isChecked
          .name,
      'isTrue',
    );
    expect(
      nodesOf(testL10n.light).single
          .getSemanticsData()
          .flagsCollection
          .isChecked
          .name,
      'isFalse',
    );
    // 单选组（与列表选择 M3ePickTile 同一套语义：checked + 互斥组）
    expect(
      nodesOf(testL10n.system).single
          .getSemanticsData()
          .flagsCollection
          .isInMutuallyExclusiveGroup,
      isTrue,
    );

    // 几何：语义节点与真实按钮一一对齐（宽度、间距一致）
    // 组内部还有一组 Opacity(0) 的测量用按钮，用 hitTestable 过滤掉。
    final buttons = find.byType(M3EToggleButton).hitTestable();
    expect(buttons, findsNWidgets(3));
    final buttonRects = [
      for (var i = 0; i < 3; i++) tester.getRect(buttons.at(i)),
    ];
    final nodeRects = [
      for (final label in [testL10n.system, testL10n.light, testL10n.dark])
        nodesOf(label).single.rect,
    ];
    // 节点 rect 是自身坐标系，相对父节点的位置在 transform 的平移里。
    final nodePos = [
      for (final label in [testL10n.system, testL10n.light, testL10n.dark])
        nodesOf(label).single.transform!.getTranslation(),
    ];
    final dx = buttonRects[0].left - nodePos[0].x;
    final dy = buttonRects[0].top - nodePos[0].y;
    for (var i = 0; i < 3; i++) {
      expect(
        nodePos[i].x + dx,
        moreOrLessEquals(buttonRects[i].left, epsilon: 0.5),
      );
      expect(
        nodePos[i].y + dy,
        moreOrLessEquals(buttonRects[i].top, epsilon: 0.5),
      );
      expect(
        nodeRects[i].width,
        moreOrLessEquals(buttonRects[i].width, epsilon: 0.5),
      );
      expect(
        nodeRects[i].height,
        moreOrLessEquals(buttonRects[i].height, epsilon: 0.5),
      );
    }

    // 读屏点击（SemanticsAction.tap）能选中另一项
    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    owner.performAction(nodesOf(testL10n.light).single.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(picked, testL10n.light);
    handle.dispose();
  });

  // 图标按钮组（属性菜单「下载 / 复制链接 / 二维码 / 收藏 / 更多操作」）：
  // 动作按钮报「按钮」，开关按钮带选中态，置灰不可点；每个按钮同样只有一个
  // 语义节点，且读屏点击按和触摸一致的路由派发。
  testWidgets('图标按钮组：动作/开关/置灰各自一个语义节点，点击按语义派发', (tester) async {
    final handle = tester.ensureSemantics();
    final pressed = <String>[];
    final toggled = <(String, bool)>[];
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 300,
          child: M3EIconButtonGroup<String>(
            items: [
              M3EIconAction<String>(
                value: 'dl',
                icon: Icons.download_outlined,
                checkedIcon: Icons.download_done,
                tooltip: testL10n.download,
              ),
              M3EIconAction<String>(
                value: 'fav',
                icon: Icons.star_outline,
                checkedIcon: Icons.star_border,
                tooltip: testL10n.favorite,
                isToggle: true,
              ),
              M3EIconAction<String>(
                value: 'off',
                icon: Icons.file_download_off,
                checkedIcon: Icons.file_download_off,
                tooltip: '离线',
                enabled: false,
              ),
            ],
            onPressed: pressed.add,
            onToggled: (value, checked) => toggled.add((value, checked)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nodes = semanticsNodes(tester);
    List<SemanticsNode> nodesOf(String label) => [
      for (final node in nodes)
        if (node.getSemanticsData().label == label) node,
    ];
    SemanticsNode nodeOf(String label) {
      final matches = nodesOf(label);
      expect(matches, hasLength(1), reason: '每个按钮应只有一个语义节点（$label）');
      return matches.single;
    }

    final dl = nodeOf(testL10n.download).getSemanticsData();
    expect(dl.flagsCollection.isChecked.name, 'none'); // 动作按钮：不报选中态
    expect(dl.hasAction(SemanticsAction.tap), isTrue);

    final fav = nodeOf(testL10n.favorite).getSemanticsData();
    expect(fav.flagsCollection.isChecked.name, 'isFalse');
    expect(fav.hasAction(SemanticsAction.tap), isTrue);

    final off = nodeOf('离线').getSemanticsData();
    expect(off.hasAction(SemanticsAction.tap), isFalse); // 置灰不可点
    expect(off.flagsCollection.isEnabled.name, 'isFalse');

    // 几何：语义节点与真实按钮对齐（等宽 + spacing 一致）
    final buttons = find.byType(M3EToggleButton).hitTestable();
    expect(buttons, findsNWidgets(3));
    final buttonRects = [
      for (var i = 0; i < 3; i++) tester.getRect(buttons.at(i)),
    ];
    final nodeRects = [
      for (final label in [testL10n.download, testL10n.favorite, '离线'])
        nodeOf(label).rect,
    ];
    final nodePos = [
      for (final label in [testL10n.download, testL10n.favorite, '离线'])
        nodeOf(label).transform!.getTranslation(),
    ];
    final dx = buttonRects[0].left - nodePos[0].x;
    final dy = buttonRects[0].top - nodePos[0].y;
    for (var i = 0; i < 3; i++) {
      expect(
        nodePos[i].x + dx,
        moreOrLessEquals(buttonRects[i].left, epsilon: 0.5),
      );
      expect(
        nodePos[i].y + dy,
        moreOrLessEquals(buttonRects[i].top, epsilon: 0.5),
      );
      expect(
        nodeRects[i].width,
        moreOrLessEquals(buttonRects[i].width, epsilon: 0.5),
      );
      expect(
        nodeRects[i].height,
        moreOrLessEquals(buttonRects[i].height, epsilon: 0.5),
      );
    }

    // 读屏点击：动作按钮 → onPressed；开关按钮 → onToggled(切换后状态)
    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    owner.performAction(
      nodesOf(testL10n.download).single.id,
      SemanticsAction.tap,
    );
    await tester.pumpAndSettle();
    owner.performAction(
      nodesOf(testL10n.favorite).single.id,
      SemanticsAction.tap,
    );
    await tester.pumpAndSettle();
    expect(pressed, ['dl']);
    expect(toggled, [('fav', true)]);
    handle.dispose();
  });
}
