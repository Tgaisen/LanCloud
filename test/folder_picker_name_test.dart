import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:lancloud/core/drive_mutation_service.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/folder_colors.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/drive_page.dart';
import 'package:lancloud/ui/folder_color_picker.dart';
import 'package:lancloud/ui/folder_picker_memory.dart';
import 'package:lancloud/ui/m3e.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

/// 返回固定目录，不打网络。
class _FakeClient extends LanzouClient {
  _FakeClient({this.folders = const <LzFolder>[]}) : super(uid: '1');

  final List<String> requestedFolders = [];
  final List<LzFolder> folders;

  @override
  Future<({List<LzFolder> folders, List<PathNode> path})> listFolders(
    String folderId, {
    CancelToken? cancelToken,
  }) async {
    requestedFolders.add(folderId);
    return (
      folders: folders,
      path: folderId == '-1'
          ? const <PathNode>[]
          : <PathNode>[PathNode(id: folderId, name: '子目录')],
    );
  }
}

class _MemoryPickerClient extends LanzouClient {
  _MemoryPickerClient(
    String uid, {
    this.folders = const {},
    this.paths = const {},
  }) : super(uid: uid);

  final Map<String, List<LzFolder>> folders;
  final Map<String, List<PathNode>> paths;
  final List<String> requestedFolders = [];

  @override
  Future<({List<LzFolder> folders, List<PathNode> path})> listFolders(
    String folderId, {
    CancelToken? cancelToken,
  }) async {
    requestedFolders.add(folderId);
    return (
      folders: folders[folderId] ?? const <LzFolder>[],
      path: folderId == '-1'
          ? const <PathNode>[]
          : (paths[folderId] ?? const <PathNode>[]),
    );
  }
}

Future<Future<FolderPickResult?>> pumpPicker(
  WidgetTester tester, {
  String? initialName,
  String? initialFolderId,
  LanzouClient? client,
  ListHomeSettingsState? sortSettings,
  FolderPickerMemory? memory,
  FolderPickerPurpose purpose = FolderPickerPurpose.upload,
  bool rememberSelection = true,
}) async {
  late Future<FolderPickResult?> result;
  final pickerClient = client ?? _FakeClient();
  final pickerSortSettings =
      sortSettings ?? ListHomeSettingsState(SettingsStore());
  final driveState = DriveState();
  addTearDown(driveState.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDbProvider.overrideWithValue(AppDb.instance),
        driveStateProvider.overrideWithValue(driveState),
        listHomeSettingsStateProvider.overrideWithValue(pickerSortSettings),
        if (memory != null)
          folderPickerMemoryProvider.overrideWithValue(memory),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () {
                  result = showFolderPicker(
                    context,
                    client: pickerClient,
                    purpose: purpose,
                    confirmLabel: testL10n.uploadHere,
                    initialName: initialName,
                    initialFolderId: initialFolderId,
                    rememberSelection: rememberSelection,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return result;
}

void main() {
  testWidgets('上传到文件夹：名称为空点「上传到此」→ 原地 error state，弹窗不关', (tester) async {
    await pumpPicker(tester, initialName: 'a.zip');
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(testL10n.pleaseEnterName), findsOneWidget);
    // 尾部红色 fill 风格 Error 图标
    expect(find.byIcon(Icons.error), findsOneWidget);
    expect(find.byType(FolderPickerDialog), findsOneWidget);
  });

  testWidgets('上传到文件夹：改名后确认返回新文件名', (tester) async {
    final result = await pumpPicker(tester, initialName: 'a.zip');
    await tester.enterText(find.byType(TextField), 'b.zip');
    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect((await result)?.fileName, 'b.zip');
  });

  testWidgets('移动模式（没有名称输入框）：不会误报名称错误', (tester) async {
    final result = await pumpPicker(tester, initialName: null);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(testL10n.pleaseEnterName), findsNothing);
    expect((await result)?.fileName, isNull);
  });

  testWidgets('指定初始目录时直接加载该目录，供修改上传目录复用', (tester) async {
    final client = _FakeClient();
    await pumpPicker(tester, initialFolderId: 'child', client: client);

    expect(client.requestedFolders, ['child']);
    expect(find.text('子目录'), findsOneWidget);
  });

  testWidgets('弹窗使用本地时间升序，并可切换到名称排序', (tester) async {
    final sortSettings = ListHomeSettingsState(SettingsStore());
    final client = _FakeClient(
      folders: [
        LzFolder(id: 'z', name: 'Zulu', desc: ''),
        LzFolder(id: 'b', name: 'Banana', desc: ''),
        LzFolder(id: 'a', name: 'Apple', desc: ''),
      ],
    );
    await pumpPicker(tester, client: client, sortSettings: sortSettings);

    final pathBar = tester.widget<PathBar>(find.byType(PathBar));
    expect(pathBar.horizontalPadding, 0);
    final titleLeft = tester
        .getTopLeft(find.text(testL10n.chooseTargetFolder))
        .dx;
    final rootLeft = tester
        .getTopLeft(
          find.descendant(
            of: find.byType(PathBar),
            matching: find.text(testL10n.root),
          ),
        )
        .dx;
    expect(rootLeft, closeTo(titleLeft, 0.5));
    final dialogCard = find
        .ancestor(of: find.byType(PathBar), matching: find.byType(Material))
        .first;
    expect(
      tester.getRect(find.byType(PathBar)).left,
      closeTo(tester.getRect(dialogCard).left, 0.5),
      reason: '路径栏滚动视口延伸到弹窗左边缘，滑动时胶囊可贴边裁切',
    );

    expect(find.byType(M3eIconButton), findsNWidgets(2));
    expect(find.byIcon(Icons.chevron_right), findsNothing);

    final sortButton = find.byTooltip(testL10n.sort);
    final newFolderButton = find.byTooltip(testL10n.newFolder);
    expect(sortButton, findsOneWidget);
    expect(newFolderButton, findsOneWidget);
    expect(
      tester
          .widget<M3eIconButton>(
            find
                .ancestor(of: sortButton, matching: find.byType(M3eIconButton))
                .first,
          )
          .containerColor,
      isNull,
    );
    expect(
      tester
          .widget<M3eIconButton>(
            find
                .ancestor(
                  of: newFolderButton,
                  matching: find.byType(M3eIconButton),
                )
                .first,
          )
          .containerColor,
      isNull,
    );
    expect(
      tester.getRect(newFolderButton).left - tester.getRect(sortButton).right,
      0,
      reason: '路径栏独立按钮与 AppBar actions 一样相邻无额外间距',
    );
    final newFolderIcon = find.descendant(
      of: newFolderButton,
      matching: find.byIcon(Icons.create_new_folder_outlined),
    );
    final listSurface = find
        .descendant(
          of: find.byType(SegmentedSliverList),
          matching: find.byType(AnimatedContainer),
        )
        .first;
    expect(
      tester.getRect(newFolderIcon).right,
      closeTo(tester.getRect(listSurface).right, 0.5),
    );

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Zulu'), lessThan(top('Banana')));
    expect(top('Banana'), lessThan(top('Apple')));

    final list = tester.widget<SegmentedSliverList>(
      find.byType(SegmentedSliverList),
    );
    final scheme = Theme.of(tester.element(find.byType(PathBar))).colorScheme;
    expect(list.color, scheme.surfaceContainerHighest);
    expect(list.margin, EdgeInsets.zero);

    await tester.tap(sortButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(testL10n.sortTime), findsOneWidget);
    expect(find.text(testL10n.sortName), findsOneWidget);
    expect(find.text(testL10n.sortSize), findsNothing);
    expect(
      find.byKey(const ValueKey('m3e-menu-selected-check-升序')),
      findsOneWidget,
    );

    await tester.tap(find.text(testL10n.ascending));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(top('Apple'), lessThan(top('Banana')));
    expect(top('Banana'), lessThan(top('Zulu')));

    await tester.tap(sortButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(testL10n.sortName));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.sortTime), findsNothing);

    await tester.tap(sortButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(testL10n.ascending));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(top('Apple'), lessThan(top('Banana')));
    expect(top('Banana'), lessThan(top('Zulu')));
    expect(sortSettings.folderPickerSortMode, 'name');
    expect(sortSettings.folderPickerSortAscending, isTrue);
  });

  testWidgets('重新打开弹窗沿用已保存的名称升序', (tester) async {
    final sortSettings = ListHomeSettingsState(SettingsStore());
    sortSettings.store.folderPickerSortMode = 'name';
    sortSettings.store.folderPickerSortAscending = true;
    final client = _FakeClient(
      folders: [
        LzFolder(id: 'z', name: 'Zulu', desc: ''),
        LzFolder(id: 'b', name: 'Banana', desc: ''),
        LzFolder(id: 'a', name: 'Apple', desc: ''),
      ],
    );
    await pumpPicker(tester, client: client, sortSettings: sortSettings);

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Apple'), lessThan(top('Banana')));
    expect(top('Banana'), lessThan(top('Zulu')));

    await tester.tap(find.byTooltip(testL10n.sort));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('m3e-menu-selected-check-升序')),
      findsOneWidget,
    );
  });

  testWidgets('上传与移动独立记忆，并且按账号隔离', (tester) async {
    final folders = <String, List<LzFolder>>{
      '-1': <LzFolder>[
        LzFolder(id: 'upload', name: '上传目录', desc: ''),
        LzFolder(id: 'move', name: '移动目录', desc: ''),
      ],
    };
    final paths = <String, List<PathNode>>{
      'upload': <PathNode>[PathNode(id: 'upload', name: '上传目录')],
      'move': <PathNode>[PathNode(id: 'move', name: '移动目录')],
    };
    final memory = FolderPickerMemory();
    final client = _MemoryPickerClient('u1', folders: folders, paths: paths);

    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    final upload = await pumpPicker(tester, client: client, memory: memory);
    await tester.tap(find.text('上传目录'));
    await settle();
    await tester.tap(find.text(testL10n.uploadHere));
    await settle();
    expect((await upload)?.folderId, 'upload');

    final move = await pumpPicker(
      tester,
      client: client,
      memory: memory,
      purpose: FolderPickerPurpose.move,
    );
    await tester.tap(find.text('移动目录'));
    await settle();
    await tester.tap(find.text(testL10n.uploadHere));
    await settle();
    expect((await move)?.folderId, 'move');

    final reopenUpload = await pumpPicker(
      tester,
      client: client,
      memory: memory,
    );
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(await reopenUpload, isNull);

    final reopenMove = await pumpPicker(
      tester,
      client: client,
      memory: memory,
      purpose: FolderPickerPurpose.move,
    );
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(await reopenMove, isNull);
    expect(client.requestedFolders, [
      '-1',
      'upload',
      '-1',
      'move',
      'upload',
      'move',
    ]);

    final otherAccount = _MemoryPickerClient(
      'u2',
      folders: folders,
      paths: paths,
    );
    final other = await pumpPicker(
      tester,
      client: otherAccount,
      memory: memory,
    );
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(await other, isNull);
    expect(otherAccount.requestedFolders, ['-1']);
  });

  testWidgets('记忆中的目录失效时清除记忆并回退根目录', (tester) async {
    final memory = FolderPickerMemory()
      ..remember(
        accountUid: '1',
        purpose: FolderPickerPurpose.upload,
        folderId: 'gone',
      );
    final client = _MemoryPickerClient(
      '1',
      folders: {
        '-1': <LzFolder>[LzFolder(id: 'fresh', name: '新目录', desc: '')],
      },
    );

    final first = await pumpPicker(tester, client: client, memory: memory);
    await tester.pumpAndSettle();
    expect(client.requestedFolders, ['gone', '-1']);
    expect(
      memory.targetFor(accountUid: '1', purpose: FolderPickerPurpose.upload),
      isNull,
    );
    expect(find.text(testL10n.root), findsOneWidget);
    expect(find.text('新目录'), findsOneWidget);
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(await first, isNull);

    final second = await pumpPicker(tester, client: client, memory: memory);
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(await second, isNull);
    expect(client.requestedFolders, ['gone', '-1', '-1']);
  });

  testWidgets('显式指定目录且不记入会话时不会覆盖上传记忆', (tester) async {
    final memory = FolderPickerMemory()
      ..remember(
        accountUid: '1',
        purpose: FolderPickerPurpose.upload,
        folderId: 'upload',
      );
    final client = _MemoryPickerClient(
      '1',
      folders: {
        '-1': <LzFolder>[LzFolder(id: 'upload', name: '上传目录', desc: '')],
      },
    );

    final result = await pumpPicker(
      tester,
      client: client,
      memory: memory,
      initialFolderId: '-1',
      rememberSelection: false,
    );
    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pumpAndSettle();

    expect(client.requestedFolders, ['-1']);
    expect((await result)?.folderId, '-1');
    expect(
      memory.targetFor(accountUid: '1', purpose: FolderPickerPurpose.upload),
      'upload',
    );
  });

  testWidgets('目标文件夹列表使用 Md3ListItem，显示自定义颜色与快速访问标记', (tester) async {
    final client = _FakeClient(
      folders: [
        LzFolder(id: 'colored', name: '彩色目录', desc: ''),
        LzFolder(id: 'plain', name: '普通目录', desc: ''),
      ],
    );
    final sortSettings = ListHomeSettingsState(SettingsStore());
    Future<
      ({
        Map<String, FolderColorPreset> folderColors,
        Set<String> pinnedFolderIds,
      })
    >
    loadMetadata() async => (
      folderColors: const {'colored': FolderColorPreset.red},
      pinnedFolderIds: const {'colored'},
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => FolderPickerDialog(
                    client: client,
                    sortSettings: sortSettings,
                    excludeIds: const {},
                    mutations: DriveMutationService(DriveCache()),
                    loadMetadata: loadMetadata,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(Md3ListItem), findsNWidgets(2));
    final coloredRow = find.ancestor(
      of: find.text('彩色目录'),
      matching: find.byType(Md3ListItem),
    );
    final plainRow = find.ancestor(
      of: find.text('普通目录'),
      matching: find.byType(Md3ListItem),
    );
    final coloredIcon = tester.widget<Icon>(
      find.descendant(of: coloredRow, matching: find.byIcon(Icons.folder)),
    );
    expect(
      coloredIcon.color,
      folderColorValue(tester.element(coloredRow), FolderColorPreset.red),
    );
    expect(coloredIcon.fill, 1);
    expect(
      find.descendant(of: coloredRow, matching: find.byIcon(Icons.keep)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: plainRow, matching: find.byIcon(Icons.keep)),
      findsNothing,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(of: plainRow, matching: find.byIcon(Icons.folder)),
          )
          .fill,
      0,
    );
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });
}
