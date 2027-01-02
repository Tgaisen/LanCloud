import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/search_settings_state.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/share_folder_page.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart'
    show buildTransferManagerForEnvironment;

Future<AppEnvironment> pumpShareFolder(
  WidgetTester tester,
  FolderShareDetail folder, {
  Size size = const Size(400, 600),
}) async {
  // 本文件校验顶栏浮层的滚动渐隐：默认用 Compact 窗口（<600dp）保持单列列表
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final environment = AppEnvironment();
  environment.settingsState.store.hideTopBar = true;
  addTearDown(environment.dispose);
  final transfers = buildTransferManagerForEnvironment(environment);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transferManagerProvider.overrideWithValue(transfers),
        navigationAppearanceSettingsStateProvider.overrideWithValue(
          environment.navigationAppearanceSettings,
        ),
        navigationStateProvider.overrideWithValue(environment.navigation),
        searchSettingsStateProvider.overrideWithValue(
          environment.searchSettings,
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: ShareFolderPage(
          folder: folder,
          link: 'https://example.com/share',
          pwd: '',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return environment;
}

void main() {
  testWidgets('大屏分享页正文裁在圆角窗格内', (tester) async {
    await pumpShareFolder(
      tester,
      FolderShareDetail(
        name: '长分享',
        files: [
          for (var i = 0; i < 20; i++)
            ShareFileItem(
              name: 'file$i.txt',
              time: '2026-10-01',
              size: '1 M',
              url: 'https://example.com/$i',
            ),
        ],
      ),
      size: const Size(900, 700),
    );

    final clipFinder = find.byKey(const ValueKey('shell-body-content-clip'));
    expect(clipFinder, findsOneWidget);
    final clipSize = tester.getSize(clipFinder);
    final clip = tester
        .widget<ClipPath>(clipFinder)
        .clipper!
        .getClip(clipSize)
        .getBounds();
    final card = tester.widget<Positioned>(
      find.byKey(const ValueKey('md3e-card-background')),
    );
    expect(clip.top, closeTo(card.top!, 0.01));
    // 顶栏已延伸到安全区边缘，正文裁剪范围必须与内缩后的卡片边界重合。
    expect(clip.left, closeTo(card.left!, 0.01));
    expect(clip.right, closeTo(clipSize.width - card.right!, 0.01));
    expect(clip.bottom, clipSize.height);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(clipFinder, findsOneWidget);
  });

  // 长按进入多选：整条顶栏淡入淡出（与网盘页同款），不是直接换掉
  testWidgets('分享文件夹页：长按进多选时顶栏是淡入的', (tester) async {
    await pumpShareFolder(
      tester,
      FolderShareDetail(
        name: '测试分享',
        files: [
          ShareFileItem(
            name: 'a.txt',
            time: '2026-10-01',
            size: '1 M',
            url: 'https://example.com/a',
          ),
        ],
      ),
    );

    await tester.longPress(find.text('a.txt'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    // 多选顶栏已经在树里，但还在淡入（透明度介于 0~1）
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('share-selection-appbar')),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, greaterThan(0));
    expect(fade.opacity.value, lessThan(1));

    await tester.pumpAndSettle();
    expect(fade.opacity.value, 1.0);
    expect(find.text(testL10n.selectedCount(1)), findsOneWidget);
  });

  testWidgets('分享文件夹页：说明 / 子目录 / 文件正常渲染，顶栏为浮层', (tester) async {
    await pumpShareFolder(
      tester,
      FolderShareDetail(
        name: '测试分享',
        desc: '分享说明',
        folders: [SubFolder(name: '子目录', url: 'https://example.com/f')],
        files: [
          ShareFileItem(
            name: 'a.txt',
            time: '2026-10-01',
            size: '1 M',
            url: 'https://example.com/a',
          ),
        ],
      ),
    );

    expect(find.byType(TopBarOverlayScaffold), findsOneWidget);
    expect(find.text('测试分享'), findsOneWidget);
    expect(find.text('分享说明'), findsOneWidget);
    expect(find.text('子目录'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.byType(ListEnterAnimation), findsNothing);
  });

  // 条目 ⋯ 菜单：文件夹给「打开 / 复制链接 / 收藏」，文件多一个「下载」、
  // 打开项叫「查看」（等于点条目本身，弹属性弹窗）
  testWidgets('分享浏览页条目 ⋯ 菜单：文件夹三项、文件四项', (tester) async {
    await pumpShareFolder(
      tester,
      FolderShareDetail(
        name: '测试分享',
        folders: [SubFolder(name: '子目录', url: 'https://example.com/f')],
        files: [
          ShareFileItem(
            name: 'a.txt',
            time: '2026-10-01',
            size: '1 M',
            url: 'https://example.com/a',
          ),
        ],
      ),
    );

    List<String> menuLabels() => tester
        .widgetList<ListTile>(
          find.descendant(
            of: find.byKey(const ValueKey('adaptive-m3e-menu-sheet')),
            matching: find.byType(ListTile),
          ),
        )
        .map((tile) => (tile.title! as Text).data!)
        .toList();

    Future<void> openMenu(String name) async {
      final row = find.ancestor(
        of: find.text(name),
        matching: find.byType(Md3ListItem),
      );
      await tester.tap(
        find.descendant(
          of: row,
          matching: find.byTooltip(testL10n.moreActions),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    // 顶栏 ⋯ 菜单也走自适应菜单：Compact 下显示为底部面板。
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('share-normal-appbar')),
        matching: find.byTooltip(testL10n.moreActions),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(menuLabels(), [
      testL10n.multiSelect,
      testL10n.copyLink,
      testL10n.loadAllRemaining,
      testL10n.favorite,
    ]);
    await tester.tapAt(const Offset(5, 300));
    await tester.pumpAndSettle();

    // 子文件夹：打开 / 复制链接 / 收藏
    await openMenu('子目录');
    expect(menuLabels(), [testL10n.open, testL10n.copyLink, testL10n.favorite]);
    // 点菜单外收起（菜单有遮罩，点不到下面的列表）
    await tester.tapAt(const Offset(5, 300));
    await tester.pumpAndSettle();

    // 文件：查看 / 下载 / 复制链接 / 收藏
    await openMenu('a.txt');
    expect(menuLabels(), [
      testL10n.view,
      testL10n.download,
      testL10n.copyLink,
      testL10n.favorite,
    ]);
    await tester.tapAt(const Offset(5, 300));
    await tester.pumpAndSettle();
  });

  testWidgets('分享浏览页 ⋯ 菜单：已加入下载的文件「下载」项置灰', (tester) async {
    await pumpShareFolder(
      tester,
      FolderShareDetail(
        name: '测试分享',
        files: [
          ShareFileItem(
            name: 'a.txt',
            time: '2026-10-01',
            size: '1 M',
            url: 'https://example.com/a',
          ),
        ],
      ),
    );
    // 页面里读的就是同一个管理器：直接塞一条匹配的任务（含下载中）
    final manager = ProviderScope.containerOf(
      tester.element(find.byType(ShareFolderPage)),
      listen: false,
    ).read(transferManagerProvider);
    manager.tasks.add(
      TransferTask(
        id: 'd1',
        kind: TransferKind.download,
        name: 'a.txt',
        accountUid: '',
        referer: 'https://example.com/a',
      )..status = TransferStatus.running,
    );

    final row = find.ancestor(
      of: find.text('a.txt'),
      matching: find.byType(Md3ListItem),
    );
    await tester.tap(
      find.descendant(of: row, matching: find.byTooltip(testL10n.moreActions)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final downloadRow = tester.widget<ListTile>(
      find.ancestor(
        of: find.descendant(
          of: find.byKey(const ValueKey('adaptive-m3e-menu-sheet')),
          matching: find.text(testL10n.download),
        ),
        matching: find.byType(ListTile),
      ),
    );
    expect(downloadRow.enabled, isFalse);
  });

  testWidgets('空分享居中显示提示', (tester) async {
    await pumpShareFolder(tester, FolderShareDetail(name: '空分享'));

    expect(find.text(testL10n.shareEmpty), findsOneWidget);
    expect(find.byType(TopBarOverlayScaffold), findsOneWidget);
  });

  testWidgets('顶栏上滑同样随手指渐隐，且不动外壳进度', (tester) async {
    final environment = await pumpShareFolder(
      tester,
      FolderShareDetail(
        name: '长分享',
        files: [
          for (var i = 0; i < 12; i++)
            ShareFileItem(
              name: 'file$i.txt',
              time: '2026-10-01',
              size: '1 M',
              url: 'https://example.com/$i',
            ),
        ],
      ),
    );
    double barTop() =>
        tester.getTopLeft(find.byType(AppBar, skipOffstage: false)).dy;
    double contentOpacity() => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byType(AppBar, skipOffstage: false),
                matching: find.byType(Opacity, skipOffstage: false),
              )
              .first,
        )
        .opacity;

    expect(barTop(), 0);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(barTop(), -kToolbarHeight);
    expect(contentOpacity(), closeTo(0, 0.01));
    expect(environment.navigation.topBarHide.value, 0);
  });
}
