import 'package:animations/animations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/drive_page.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/top_level_transition.dart';
// 应用用的是自己的 Symbols 图标集，和框架的 Icons 同名，按应用代码的习惯隐藏后者
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/drive_property_test_support.dart';

import 'support/l10n_test_support.dart';

final Finder _previewPane = find.byKey(const ValueKey('drive-preview-pane'));

Finder _inPane(String text) =>
    find.descendant(of: _previewPane, matching: find.text(text));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('默认开启独立窗格：固定 360dp，空间不足时隐藏入口且不挤压列表', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app, viewSize: const Size(887, 800));

    expect(find.byTooltip(testL10n.hidePreviewPane), findsNothing);
    expect(find.byTooltip(testL10n.showPreviewPane), findsNothing);
    expect(_previewPane, findsNothing);
    expect(
      tester.getCenter(find.byTooltip(testL10n.gridView)).dx,
      tester.getCenter(find.byTooltip(testL10n.menu)).dx,
    );

    tester.view.physicalSize = const Size(888, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(_previewPane, findsOneWidget);
    expect(tester.getSize(_previewPane).width, kDrivePreviewPaneWidth);
    expect(tester.getTopLeft(_previewPane).dx, 528);
    final listPane = find.byKey(const ValueKey('drive-list-pane'));
    expect(listPane, findsOneWidget);
    expect(tester.getSize(listPane).width, kDrivePreviewPaneMinListWidth);
    expect(
      tester.getTopLeft(_previewPane).dx - tester.getTopRight(listPane).dx,
      kDrivePreviewPaneGap,
    );
    expect(tester.getTopLeft(listPane).dx, 0);
    expect(tester.getTopRight(listPane).dx, kDrivePreviewPaneMinListWidth);
    expect(tester.getTopRight(_previewPane).dx, 888);
    expect(tester.getBottomLeft(listPane).dy, 800);
    expect(tester.getBottomLeft(_previewPane).dy, 800);
    expect(
      tester.getBottomLeft(listPane).dy,
      tester.getBottomLeft(_previewPane).dy,
    );
    final previewElement = tester.element(_previewPane);
    final scheme = Theme.of(previewElement).colorScheme;
    expect(
      tester.widget<ColoredBox>(listPane).color,
      Theme.of(previewElement).scaffoldBackgroundColor,
    );
    expect(
      tester
          .widget<ColoredBox>(
            find.byKey(const ValueKey('drive-preview-pane-card')),
          )
          .color,
      scheme.surface,
    );
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
    expect(find.byTooltip(testL10n.hidePreviewPane), findsOneWidget);
    final toggle = tester.widget<M3eIconButton>(
      find.byKey(const ValueKey('drive-preview-pane-toggle')),
    );
    expect(toggle.icon, Icons.thumbnail_bar);
    expect(toggle.selected, isTrue);
    final toggleFinder = find.byKey(
      const ValueKey('drive-preview-pane-toggle'),
    );
    expect(
      tester
          .widget<Material>(
            find.descendant(of: toggleFinder, matching: find.byType(Material)),
          )
          .color,
      scheme.secondary,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: toggleFinder,
              matching: find.byIcon(Icons.thumbnail_bar),
            ),
          )
          .color,
      scheme.onSecondary,
    );
    expect(
      tester.getCenter(find.byTooltip(testL10n.hidePreviewPane)).dx,
      tester.getCenter(find.byTooltip(testL10n.menu)).dx,
    );
    expect(
      tester.getTopRight(find.byType(FloatingActionButton)).dx,
      lessThanOrEqualTo(520),
    );
  });

  testWidgets('文件点按只更新窗格；手动关闭后恢复弹窗，再开启回到占位提示', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane('a.zip'), findsOneWidget);
    expect(_inPane('文件简介'), findsOneWidget);
    expect(_inPane(testL10n.propertyFileType('ZIP')), findsOneWidget);
    expect(_inPane(testL10n.shareLink), findsOneWidget);
    expect(_inPane(FakeDriveClient.fileUrl), findsOneWidget);
    expect(_inPane('abcd'), findsOneWidget);
    expect(_inPane(testL10n.propertyPasswordEnabled), findsNothing);
    expect(
      tester.getTopLeft(_inPane(testL10n.shareLink)).dy,
      lessThan(tester.getTopLeft(_inPane(testL10n.accessPassword)).dy),
    );
    final scheme = Theme.of(tester.element(find.byType(DrivePage))).colorScheme;

    await tester.tap(find.byTooltip(testL10n.hidePreviewPane));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(app.environment.cachePageSettings.drivePreviewPane, isFalse);
    expect(_previewPane, findsNothing);
    final collapsedList = find.byKey(const ValueKey('drive-list-pane'));
    expect(tester.getSize(collapsedList).width, 1000);
    expect(tester.widget<ColoredBox>(collapsedList).color, Colors.transparent);
    final collapsedToggle = find.byKey(
      const ValueKey('drive-preview-pane-toggle'),
    );
    expect(
      tester
          .widget<Material>(
            find.descendant(
              of: collapsedToggle,
              matching: find.byType(Material),
            ),
          )
          .color,
      scheme.secondaryContainer,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: collapsedToggle,
              matching: find.byIcon(Icons.thumbnail_bar),
            ),
          )
          .color,
      scheme.onSecondaryContainer,
    );

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);
    expect(find.byType(M3EBottomSheet), findsOneWidget);
    expect(sheetText('a.zip'), findsOneWidget);
    final modalHeader = tester.widget<PropertyHeaderCard>(
      find.descendant(
        of: find.byType(M3EBottomSheet),
        matching: find.byType(PropertyHeaderCard),
      ),
    );
    final modalGroup = tester.widget<SheetListGroup>(
      find.descendant(
        of: find.byType(M3EBottomSheet),
        matching: find.byType(SheetListGroup),
      ),
    );
    expect(modalHeader.backgroundColor, isNull);
    expect(modalGroup.color, isNull);

    Navigator.of(tester.element(find.byType(M3EBottomSheet))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip(testL10n.showPreviewPane));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(app.environment.cachePageSettings.drivePreviewPane, isTrue);
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
    expect(_inPane('文件简介'), findsNothing);
  });

  testWidgets('嵌入窗格使用独立容器色，列表底部只保留自身的 16dp 外边距', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app, viewSize: const Size(1000, 1200));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final scheme = Theme.of(tester.element(_previewPane)).colorScheme;
    final header = tester.widget<PropertyHeaderCard>(
      find.descendant(
        of: _previewPane,
        matching: find.byType(PropertyHeaderCard),
      ),
    );
    final group = tester.widget<SheetListGroup>(
      find.descendant(of: _previewPane, matching: find.byType(SheetListGroup)),
    );
    expect(header.backgroundColor, scheme.surfaceContainerLow);
    expect(group.color, scheme.surfaceContainerLow);
    final headerPadding = tester.widget<Padding>(
      find
          .descendant(
            of: find.byType(PropertyHeaderCard),
            matching: find.byType(Padding),
          )
          .first,
    );
    expect(headerPadding.padding, SheetListGroup.endMargin);
    // 信息卡顶部看起来的留白（窗格顶部到卡片上沿）与左右留白一致。
    final paneRect = tester.getRect(
      find.byKey(const ValueKey('drive-preview-pane-card')),
    );
    final cardRect = tester.getRect(
      find
          .descendant(
            of: find.byType(PropertyHeaderCard),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(cardRect.left - paneRect.left, closeTo(16, 0.01));
    expect(cardRect.top - paneRect.top, closeTo(16, 0.01));
    // 信息卡、快捷按钮组、属性列表上下之间的间距均为 16dp。
    final buttonRect = tester.getRect(
      find
          .descendant(of: _previewPane, matching: find.byType(M3EToggleButton))
          .first,
    );
    final listRect = tester.getRect(
      find
          .descendant(
            of: find.byType(SheetListGroup),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    expect(buttonRect.top - cardRect.bottom, closeTo(16, 0.01));
    expect(listRect.top - buttonRect.bottom, closeTo(16, 0.01));
    expect(SheetListGroup.endMargin.left, 16);
    expect(SheetListGroup.endMargin.right, 16);
    expect(SheetListGroup.endMargin.bottom, 16);
    final safeArea = tester.widget<Padding>(
      find.byKey(const ValueKey('drive-preview-property-bottom-safe-area')),
    );
    expect(safeArea.padding, const EdgeInsets.only(bottom: 0));
  });

  testWidgets('手动开关使用可中断的移入移出动画，关闭完成前保留预览内容', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getRect(_previewPane).left, 640);

    await tester.tap(find.byTooltip(testL10n.hidePreviewPane));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(app.environment.cachePageSettings.drivePreviewPane, isFalse);
    final closing = tester.getRect(_previewPane);
    expect(closing.left, greaterThan(640));
    expect(closing.right, greaterThan(1000));
    expect(_inPane('文件简介'), findsOneWidget);
    const reservation = kDrivePreviewPaneWidth + kDrivePreviewPaneGap;
    const closeTick = 50 / 120;
    final closeLayout = Curves.easeOutCubic.transform(closeTick);
    final listPane = find.byKey(const ValueKey('drive-list-pane'));
    expect(
      tester.getSize(listPane).width,
      closeTo(1000 - reservation * (1 - closeLayout), 1),
    );

    // 退场中途反向打开：从当前位置和速度继续，不跳回起点，也不丢目标。
    await tester.tap(find.byTooltip(testL10n.showPreviewPane));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(app.environment.cachePageSettings.drivePreviewPane, isTrue);
    final reopenedListWidth = tester.getSize(listPane).width;
    expect(
      reopenedListWidth,
      inExclusiveRange(
        1000 - reservation,
        1000 - reservation * (1 - closeLayout),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(tester.getRect(_previewPane).left, closeTo(640, 0.01));
    expect(_inPane('文件简介'), findsOneWidget);

    await tester.tap(find.byTooltip(testL10n.hidePreviewPane));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_inPane('文件简介'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_previewPane, findsNothing);

    await tester.tap(find.byTooltip(testL10n.showPreviewPane));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
  });

  testWidgets('关闭过渡动画时手动开关立即生效', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await app.environment.navigationAppearanceSettings.setTransitionAnimations(
      false,
    );
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    expect(
      tester
          .widget<PageTransitionSwitcher>(
            find.descendant(
              of: _previewPane,
              matching: find.byType(PageTransitionSwitcher),
            ),
          )
          .duration,
      Duration.zero,
    );

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip(testL10n.hidePreviewPane));
    await tester.pump();
    expect(_previewPane, findsNothing);

    await tester.tap(find.byTooltip(testL10n.showPreviewPane));
    await tester.pump();
    expect(_previewPane, findsOneWidget);
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
  });

  testWidgets('窗口变窄自动隐藏时保留目标与已加载内容，恢复后不重复请求', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(client.shareFileCalls, 1);
    expect(_inPane('文件简介'), findsOneWidget);

    tester.view.physicalSize = const Size(800, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_previewPane, findsNothing);
    expect(
      find.byKey(const ValueKey('drive-preview-pane'), skipOffstage: false),
      findsOneWidget,
    );
    expect(app.environment.cachePageSettings.drivePreviewPane, isTrue);

    tester.view.physicalSize = const Size(1000, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_inPane('文件简介'), findsOneWidget);
    expect(client.shareFileCalls, 1);
  });

  testWidgets('瞬间改变窗口宽度时，预览悬停层与临时隐藏、恢复同步显隐', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    // 该用例验证网格卡片上的预览悬停底色。
    app.environment.cachePageSettings.store.gridView = true;
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final item = find.byKey(const ValueKey('-1-l-f1'));
    final scheme = Theme.of(tester.element(item)).colorScheme;
    Color? fill() => tester
        .widget<Card>(find.descendant(of: item, matching: find.byType(Card)))
        .color;
    final previewFill = Color.alphaBlend(
      scheme.onSurfaceVariant.withValues(alpha: 0.08),
      scheme.surfaceContainerLow,
    );
    expect(fill(), previewFill);

    // 模拟最大化 / 还原式的单次约束变化：不拖动、不点项目、不滚动。
    tester.view.physicalSize = const Size(800, 800);
    await tester.pump();
    await tester.pump();
    expect(_previewPane, findsNothing);
    expect(fill(), scheme.surfaceContainerLow);

    tester.view.physicalSize = const Size(1000, 800);
    await tester.pump();
    await tester.pump();
    expect(_previewPane, findsOneWidget);
    expect(fill(), previewFill);
  });

  testWidgets('点击文件夹进入并显示该文件夹；路径栏离开后回到占位提示', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    // 测试环境没有数据库插件；进入目录时不必记录最近使用。
    app.environment.settingsState.store.recentLimit = 0;
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('子文件夹'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane('子文件夹'), findsOneWidget);
    expect(_inPane('文件夹简介'), findsOneWidget);
    expect(_inPane('7'), findsOneWidget);
    expect(_inPane(testL10n.shareLink), findsOneWidget);
    expect(_inPane(FakeDriveClient.folderUrl), findsOneWidget);
    expect(_inPane('efgh'), findsOneWidget);
    expect(_inPane(testL10n.propertyPasswordEnabled), findsNothing);
    expect(
      tester.getTopLeft(_inPane(testL10n.shareLink)).dy,
      lessThan(tester.getTopLeft(_inPane(testL10n.accessPassword)).dy),
    );
    expect(client.shareFolderCalls, 1);
    final scheme = Theme.of(tester.element(_previewPane)).colorScheme;
    expect(
      tester
          .widget<PropertyHeaderCard>(
            find.descendant(
              of: _previewPane,
              matching: find.byType(PropertyHeaderCard),
            ),
          )
          .backgroundColor,
      scheme.surfaceContainerLow,
    );
    expect(
      tester
          .widget<SheetListGroup>(
            find.descendant(
              of: _previewPane,
              matching: find.byType(SheetListGroup),
            ),
          )
          .color,
      scheme.surfaceContainerLow,
    );

    await tester.tap(find.text(testL10n.root));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
  });

  testWidgets('文件菜单的“属性”路由到属性窗格', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.byTooltip(testL10n.fileActions));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(menuRowText(testL10n.properties));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane('a.zip'), findsOneWidget);
    expect(_inPane('文件简介'), findsOneWidget);
  });

  testWidgets('顶栏“目录属性”在当前目录的非根目录下显示到窗格', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(
      tester,
      app,
      viewSize: const Size(1000, 800),
      folderId: 'fd1',
      folderName: '子文件夹',
    );

    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(menuRowText(testL10n.folderProperties));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane('子文件夹'), findsOneWidget);
    expect(_inPane('文件夹简介'), findsOneWidget);
  });

  testWidgets('窗格内重命名原地更新标题和列表，不关闭页面或弹出属性弹窗', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(
      tester,
      app,
      viewSize: const Size(1000, 800),
      freeTier: true,
    );

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.descendant(
        of: _previewPane,
        matching: find.byTooltip(testL10n.moreActions),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(menuRowText(testL10n.rename));
    await settleSheet(tester);
    await tester.enterText(
      find.byKey(const ValueKey('drive-rename-field')),
      'b.zip',
    );
    await tester.tap(find.byKey(const ValueKey('drive-rename-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(client.renamedFiles, ['b.zip']);
    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane('b.zip'), findsOneWidget);
    expect(_inPane('a.zip'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('窗格内删除成功后回到占位提示并移除列表项', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.descendant(
        of: _previewPane,
        matching: find.byTooltip(testL10n.moreActions),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(menuRowText(testL10n.delete));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: dialog, matching: find.text(testL10n.delete)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(client.deletedItems, [(id: 'f1', isFile: true)]);
    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
    expect(find.text('a.zip'), findsNothing);
  });

  testWidgets('筛选隐藏当前文件时清空窗格目标', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(_inPane('文件简介'), findsOneWidget);

    await tester.tap(find.byTooltip(testL10n.search));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
    expect(_inPane('文件简介'), findsNothing);
  });

  testWidgets('多选沿用原有点按规则，不改变当前预览内容', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(_inPane('文件简介'), findsOneWidget);

    final tile = find.byKey(const ValueKey('-1-l-f1'));
    await tester.longPress(tile);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_inPane('文件简介'), findsOneWidget);
    expect(find.text(testL10n.selectedCount(1)), findsOneWidget);

    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(M3EBottomSheet), findsNothing);
    expect(_inPane('文件简介'), findsOneWidget);
  });

  testWidgets('刷新后目标仍存在时保留同一预览，不重复挂载属性内容', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    await tester.tap(find.text('a.zip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(client.shareFileCalls, 1);

    await tester.tap(find.byTooltip(testL10n.menu));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(menuRowText(testL10n.refresh));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();

    expect(_inPane('a.zip'), findsOneWidget);
    expect(_inPane('文件简介'), findsOneWidget);
    expect(client.shareFileCalls, 1);
    expect(
      find.descendant(
        of: _previewPane,
        matching: find.byType(TopLevelTransition),
      ),
      findsOneWidget,
    );
  });

  testWidgets('属性窗格内容切换复用 TopLevelTransition，同级对象之间淡出后淡入', (tester) async {
    final app = FakeDriveApp(ManyFilesClient());
    await pumpDrive(tester, app, viewSize: const Size(1000, 800));

    PageTransitionSwitcher switcher() => tester.widget<PageTransitionSwitcher>(
      find.descendant(
        of: _previewPane,
        matching: find.byType(PageTransitionSwitcher),
      ),
    );
    Finder transitions() => find.descendant(
      of: _previewPane,
      matching: find.byType(TopLevelTransition),
    );

    expect(switcher().duration, kTopLevelTransitionDuration);
    expect(switcher().reverse, isFalse);
    expect(transitions(), findsOneWidget);
    final initialState = tester.state(find.byType(PageTransitionSwitcher));
    final initialChildKey = switcher().child?.key;

    await tester.tap(find.text('file1.zip'));
    await tester.pump();
    expect(
      tester.state(find.byType(PageTransitionSwitcher)),
      same(initialState),
    );
    expect(switcher().duration, kTopLevelTransitionDuration);
    expect(switcher().child?.key, isNot(initialChildKey));
    expect(_inPane(testL10n.previewPaneEmpty), findsOneWidget);
    expect(_inPane('file1.zip'), findsOneWidget);
    expect(transitions(), findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 250));
    expect(transitions(), findsOneWidget);
    expect(_inPane(testL10n.previewPaneEmpty), findsNothing);
    expect(_inPane('file1.zip'), findsOneWidget);

    await tester.tap(find.text('file2.zip'));
    await tester.pump();
    expect(transitions(), findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 250));
    expect(transitions(), findsOneWidget);
    expect(_inPane('file1.zip'), findsNothing);
    expect(_inPane('file2.zip'), findsOneWidget);
  });

  for (final grid in <bool>[true, false]) {
    testWidgets('预览目标使用轻量悬停态，进入多选后才换成选中态（${grid ? '网格' : '列表'}）', (
      tester,
    ) async {
      final app = FakeDriveApp(FakeDriveClient());
      app.environment.settingsState.store.gridView = grid;
      await pumpDrive(tester, app, viewSize: const Size(1000, 800));

      await tester.tap(find.text('a.zip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final item = find.byKey(const ValueKey('-1-l-f1'));
      final scheme = Theme.of(tester.element(item)).colorScheme;
      Color? fill() {
        if (grid) {
          return tester
              .widget<Card>(
                find.descendant(of: item, matching: find.byType(Card)),
              )
              .color;
        }
        // 列表项由 Md3ListItem 自己负责选中底色；未选中时 Material 透明，
        // 预览态是叠在列表项下的轻量色层（见 _FileRow / _FolderRow）。
        final materials = tester.widgetList<Material>(
          find.descendant(of: item, matching: find.byType(Material)),
        );
        for (final material in materials) {
          if (material.color != null && material.color != Colors.transparent) {
            return material.color;
          }
        }
        final previewLayer = tester.widgetList<ColoredBox>(
          find.descendant(of: item, matching: find.byType(ColoredBox)),
        );
        return previewLayer.isEmpty
            ? Colors.transparent
            : previewLayer.first.color;
      }

      expect(fill(), isNot(scheme.primaryContainer));
      expect(fill(), isNot(Colors.transparent));
      expect(
        find.descendant(of: item, matching: find.byIcon(Icons.check_circle)),
        findsNothing,
      );

      await tester.longPress(item);
      await tester.pump(const Duration(milliseconds: 400));
      expect(fill(), scheme.primaryContainer);
      expect(
        find.descendant(of: item, matching: find.byIcon(Icons.check_circle)),
        findsOneWidget,
      );
    });
  }
}
