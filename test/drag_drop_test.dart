import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/drag_drop.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/lanzou_link.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/core/upload_policy.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/app_localizations_zh.dart';
import 'package:lancloud/ui/common.dart' show kSnackBarMaxWidth;
import 'package:lancloud/ui/desktop_drop_target.dart';
import 'package:lancloud/ui/drive_page.dart';
import 'package:lancloud/ui/drop_actions.dart';
import 'package:lancloud/ui/share_page.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/transfer_test_support.dart';

import 'support/l10n_test_support.dart';

class _PickerUploadClient extends LanzouClient {
  _PickerUploadClient() : super(uid: 'u1');

  final List<String> requestedFolders = [];
  int fetchCount = 0;

  @override
  Future<({List<LzFolder> folders, List<PathNode> path})> listFolders(
    String folderId, {
    CancelToken? cancelToken,
  }) async {
    requestedFolders.add(folderId);
    return (
      folders: const <LzFolder>[],
      path: folderId == '-1'
          ? const <PathNode>[]
          : <PathNode>[PathNode(id: folderId, name: '目标目录')],
    );
  }

  @override
  Future<
    ({
      String? nickname,
      String? username,
      String level,
      LanzouUploadPolicy uploadPolicy,
    })
  >
  fetchAccountInfo({bool refresh = false, CancelToken? cancelToken}) async {
    fetchCount += 1;
    return (
      nickname: null,
      username: null,
      level: '',
      uploadPolicy: LanzouUploadPolicy.fallback,
    );
  }
}

Widget _host(
  AppEnvironment environment,
  Widget home, {
  LanzouClientRegistry? clientRegistry,
  TransferManager? manager,
}) => ProviderScope(
  overrides: [
    accountStateProvider.overrideWithValue(environment.accountState),
    lanzouClientRegistryProvider.overrideWithValue(
      clientRegistry ?? environment.clientRegistry,
    ),
    appDbProvider.overrideWithValue(environment.db),
    driveStateProvider.overrideWithValue(environment.drive),
    listHomeSettingsStateProvider.overrideWithValue(
      environment.listHomeSettings,
    ),
    if (manager != null) transferManagerProvider.overrideWithValue(manager),
  ],
  child: MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: home,
  ),
);

Widget _dropTargetHost(PlatformCapabilities capabilities, Widget child) =>
    ProviderScope(
      overrides: [platformCapabilitiesProvider.overrideWithValue(capabilities)],
      child: MaterialApp(home: Scaffold(body: child)),
    );

void main() {
  test('parseAll：一段文本里提取多条链接、去重，密码按就近原则', () {
    const text =
        '第一个 https://wwa.lanzoua.com/iabc123 密码: abcd\n'
        '第二个 www.lanzoub.com/iXYZ789\n'
        '重复的 https://wwa.lanzoua.com/iabc123';
    final links = LanzouLink.parseAll(text);

    expect(links.length, 2);
    expect(links[0].url, 'https://wwa.lanzoua.com/iabc123');
    expect(links[0].pwd, 'abcd');
    expect(links[1].url, 'https://www.lanzoub.com/iXYZ789');
    // 第二条不该继承第一条的密码
    expect(links[1].pwd, isNull);
  });

  test('parseAll：单条链接时整段文本里找密码；没有链接时返回空', () {
    final single = LanzouLink.parseAll(
      // l10n-ignore: 分享文本解析样例
      '提取码：5a88\nhttps://wwx.lanzoux.com/i123456',
    );
    expect(single.length, 1);
    expect(single.single.pwd, '5a88');

    expect(LanzouLink.parseAll('普通文本，没有链接'), isEmpty);
    expect(LanzouLink.parseAll(null), isEmpty);
  });

  test('parseAll：换行分隔的多条短链', () {
    final links = LanzouLink.parseAll(
      'https://a.lanzoue.com/iAAAAAA\nhttps://b.lanzoue.com/iBBBBBB',
    );
    expect(links.map((l) => l.url), [
      'https://a.lanzoue.com/iAAAAAA',
      'https://b.lanzoue.com/iBBBBBB',
    ]);
  });

  test('payloadFrom：解析原生传来的文本与文件（忽略空项）', () {
    final payload = DragDropChannel.payloadFrom({
      'texts': ['hi', '', '   ', 'https://x'],
      'files': [
        {
          'uri': 'content://a/1',
          'name': 'a.zip',
          'size': 12,
          'mime': 'application/zip',
        },
        {'uri': '', 'name': 'bad'},
      ],
    });

    expect(payload.texts, ['hi', 'https://x']);
    expect(payload.files.length, 1);
    expect(payload.files.single.name, 'a.zip');
    expect(payload.files.single.size, 12);
    expect(payload.hasFiles, isTrue);
    expect(payload.hasText, isTrue);
  });

  test('payloadFrom：原生没给内容时返回空 payload', () {
    expect(DragDropChannel.payloadFrom(null).hasFiles, isFalse);
    expect(
      DragDropChannel.payloadFrom({'texts': <Object?>[], 'files': <Object?>[]})
          .hasText,
      isFalse,
    );
  });

  test('拖拽链接目标：按当前视图决定', () {
    expect(dropLinkTarget(onFavoritesPage: true), DropLinkTarget.favorites);
    expect(dropLinkTarget(onFavoritesPage: false), DropLinkTarget.linkDialog);
  });

  test('DropHover：混合内容与相等判断', () {
    expect(const DropHover(texts: 1, files: 1).isMixed, isTrue);
    expect(const DropHover(files: 2).hasFiles, isTrue);
    expect(const DropHover(texts: 2).hasText, isTrue);
    expect(DropHover.empty.isEmpty, isTrue);
    expect(const DropHover(files: 1), const DropHover(files: 1));
  });

  testWidgets('Windows 拖拽能力启用时挂载窗口 drop target', (tester) async {
    for (final capabilities in [
      PlatformCapabilities.windows,
      PlatformCapabilities.linux,
    ]) {
      await tester.pumpWidget(
        _dropTargetHost(
          capabilities,
          const DesktopDropTarget(child: Text('拖拽内容')),
        ),
      );

      expect(find.byType(DropTarget), findsOneWidget);
      expect(find.text('拖拽内容'), findsOneWidget);
    }
  });

  test('桌面拖拽目录即使包装成文件也会递归展开并去重', () async {
    final root = await Directory.systemTemp.createTemp('lancloud_drop_');
    addTearDown(() => root.delete(recursive: true));
    final nested = Directory('${root.path}${Platform.pathSeparator}nested');
    await nested.create();
    final first = File('${root.path}${Platform.pathSeparator}a.txt');
    final second = File('${nested.path}${Platform.pathSeparator}b.zip');
    await first.writeAsString('first');
    await second.writeAsString('second');

    final files = await DesktopDropTarget.expandDroppedItems([
      DropItemFile(root.path),
      DropItemFile(first.path),
    ]);

    expect(files.map((file) => file.name), ['a.txt', 'b.zip']);
    expect(files.map((file) => file.path), [first.path, second.path]);
    expect(files.map((file) => file.size), [5, 6]);
    expect(files.every((file) => Uri.parse(file.uri).scheme == 'file'), isTrue);
  });

  testWidgets('不支持拖拽的平台保持原始子组件', (tester) async {
    await tester.pumpWidget(
      _dropTargetHost(
        PlatformCapabilities.ios,
        const DesktopDropTarget(child: Text('拖拽内容')),
      ),
    );

    expect(find.byType(DropTarget), findsNothing);
    expect(find.text('拖拽内容'), findsOneWidget);
  });

  testWidgets('其它页面拖入链接：走「打开链接」弹窗', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  await handleExternalDrop(
                    context,
                    const DropPayload(
                      texts: ['https://wwa.lanzoua.com/iabc123'],
                    ),
                    onFavoritesPage: false,
                  );
                },
                child: const Text('drop'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('drop'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(ShareLinkDialog), findsOneWidget);
    // 弹窗会自动解析（测试环境网络不可用，会停在错误提示上），这里只验证它被打开
    // 让解析请求的定时器跑完，避免用例结束时报 pending timer
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('收藏页拖入链接：先弹确认条，取消则不解析', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    DropOutcome? outcome;
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  outcome = await handleExternalDrop(
                    context,
                    const DropPayload(
                      texts: [
                        'https://wwa.lanzoua.com/iabc123\n'
                            'https://wwa.lanzoua.com/iabc456',
                      ],
                    ),
                    onFavoritesPage: true,
                  );
                },
                child: const Text('drop'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('drop'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizationsZh();
    expect(find.text(l10n.dropLinksCount(2)), findsOneWidget);
    expect(find.text(l10n.dropAddFavorites), findsOneWidget);

    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(outcome?.canceled, isTrue);
  });

  testWidgets('没有可导入内容：提示不支持', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => handleExternalDrop(
                  context,
                  const DropPayload(texts: ['普通文本']),
                  onFavoritesPage: false,
                ),
                child: const Text('drop'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('drop'));
    await tester.pumpAndSettle();
    expect(
      find.text(AppLocalizationsZh().shareTargetUnsupported),
      findsOneWidget,
    );
  });

  testWidgets('混合内容：文件这一步取消后，链接仍然继续处理', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final l10n = AppLocalizationsZh();
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => handleExternalDrop(
                  context,
                  const DropPayload(
                    texts: ['https://wwa.lanzoua.com/iabc123'],
                    files: [DropFile(uri: 'content://a/1', name: 'a.zip')],
                  ),
                  onFavoritesPage: true,
                ),
                child: const Text('drop'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('drop'));
    await tester.pumpAndSettle();
    // 混合内容先确认
    expect(find.text(l10n.dropMixedTitle), findsOneWidget);
    await tester.tap(find.text(l10n.dropContinue));
    await tester.pumpAndSettle();

    // 文件这步因为未登录直接跳过（提示未登录），链接这步继续：弹出收藏确认条
    expect(find.text(l10n.notLoggedIn), findsOneWidget);
    expect(find.text(l10n.dropLinksCount(1)), findsOneWidget);
    expect(find.text(l10n.dropAddFavorites), findsOneWidget);
  });

  testWidgets('其它页面拖入多条链接：可在弹窗里选择批量收藏或逐个打开', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final l10n = AppLocalizationsZh();
    DropOutcome? outcome;
    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  outcome = await handleExternalDrop(
                    context,
                    const DropPayload(
                      texts: [
                        'https://wwa.lanzoua.com/iabc123\n'
                            'https://wwa.lanzoua.com/iabc456',
                      ],
                    ),
                    onFavoritesPage: false,
                  );
                },
                child: const Text('drop'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('drop'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.dropLinksCount(2)), findsOneWidget);
    expect(find.text(l10n.dropOpenLinksHint), findsOneWidget);
    expect(find.text(l10n.dropOpenLinks), findsOneWidget);
    expect(find.text(l10n.dropBatchFavorite), findsOneWidget);

    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(outcome?.canceled, isTrue);
  });

  testWidgets('拖入文件时总是先弹出选择目标文件夹，再加入上传任务', (tester) async {
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.accountState.store.accounts.add(
      Account(uid: 'u1', cookie: 'phpdisk_info=x'),
    );
    environment.accountState.store.activeUid = 'u1';
    environment.settingsState.store.autoStartUploads = false;
    final client = _PickerUploadClient();
    final registry = LanzouClientRegistry(factory: (_) => client);
    final manager = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(manager.dispose);

    final dir = Directory.systemTemp.createTempSync('lancloud-drop-upload-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}note.txt')
      ..writeAsStringSync('hello');
    DropOutcome? outcome;

    await tester.pumpWidget(
      _host(
        environment,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  outcome = await handleExternalDrop(
                    context,
                    DropPayload(
                      files: [
                        DropFile(
                          uri: 'content://share/note.txt',
                          name: 'note.txt',
                          path: file.path,
                        ),
                      ],
                    ),
                    onFavoritesPage: false,
                  );
                },
                child: const Text('drop'),
              ),
            ),
          ),
        ),
        clientRegistry: registry,
        manager: manager,
      ),
    );

    await tester.tap(find.text('drop'));
    await tester.pumpAndSettle();
    expect(find.byType(FolderPickerDialog), findsOneWidget);
    expect(find.text(testL10n.chooseTargetFolder), findsOneWidget);
    expect(find.text('note.txt'), findsOneWidget);

    await tester.tap(find.text(testL10n.uploadHere));
    await tester.pumpAndSettle();

    expect(client.requestedFolders, ['-1']);
    expect(client.fetchCount, 1);
    expect(outcome?.uploaded, 1);
    expect(manager.tasks, hasLength(1));
    expect(manager.tasks.single.name, 'note.txt');
    expect(manager.tasks.single.folderId, '-1');
    expect(manager.tasks.single.localFilePath, file.path);
  });

  testWidgets('文件拖拽提示使用兜底文案，并与 SnackBar 保持相同最大宽度', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    final hover = DragDropChannel.instance.hover;
    hover.value = const DropHover(files: 1);
    addTearDown(() => hover.value = null);

    await tester.pumpWidget(
      _host(environment, const Scaffold(body: DropHoverBanner())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(testL10n.dropHoverPickFolder), findsOneWidget);
    final material = find.descendant(
      of: find.byType(DropHoverBanner),
      matching: find.byType(Material),
    );
    expect(tester.getSize(material).width, kSnackBarMaxWidth);
    expect(tester.getCenter(material).dx, 500);
  });
}
