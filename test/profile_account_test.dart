import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/transfer/transfer_issue.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/upload_policy.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/profile_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/profile_page_test_support.dart';

import 'support/l10n_test_support.dart';

class _ProfileRefreshClient extends LanzouClient {
  _ProfileRefreshClient(String uid) : super(uid: uid);

  Completer<void>? gate;
  CancelToken? lastCancelToken;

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
    lastCancelToken = cancelToken;
    final gate = this.gate;
    if (gate != null) await gate.future;
    if (cancelToken?.isCancelled ?? false) throw cancelToken!.cancelError!;
    return (
      nickname: '刷新昵称$uid',
      username: '刷新账号$uid',
      level: '白',
      uploadPolicy: LanzouUploadPolicy.fallback,
    );
  }
}

LanzouClientRegistry _refreshClients() =>
    LanzouClientRegistry(factory: (uid) => _ProfileRefreshClient(uid));

void main() {
  testWidgets('「我的」账号卡片：普通用户不显示等级卡片，会员等级显示', (tester) async {
    Widget tree(AppEnvironment app) => ProfileTestProviders.value(
      value: app,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: const ProfilePage(),
      ),
    );

    final app = AppEnvironment();
    addTearDown(app.dispose);
    app.accountState.store.accounts.add(
      Account(
        uid: '100002',
        cookie: 'c',
        nickname: '示例',
        username: 'sample-user',
      ),
    );
    app.accountState.store.activeUid = '100002';
    await tester.pumpWidget(tree(app));
    await tester.pumpAndSettle();

    expect(find.text('示例'), findsOneWidget);
    expect(find.text('sample-user'), findsOneWidget);
    // 头像首字母是装饰：读屏跳过它（账号信息由标题 / 副标题播报）
    expect(
      find.ancestor(
        of: find.byType(CircleAvatar),
        matching: find.byType(ExcludeSemantics),
      ),
      findsOneWidget,
    );
    // 等级还没取到（按普通用户「普」处理）：不显示卡片
    expect(find.text('普'), findsNothing);

    // 截取到会员等级后显示小卡片
    app.accountState.store.byUid('100002')!.level = '白';
    app.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();
    expect(find.text('白'), findsOneWidget);

    // 调成普通用户「普」：卡片隐藏
    app.accountState.store.byUid('100002')!.level = '普';
    app.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();
    expect(find.text('普'), findsNothing);
  });

  testWidgets('账号卡片按昵称、账号名与 UID 回退决定标题和副标题', (tester) async {
    final app = AppEnvironment();
    addTearDown(app.dispose);
    final account = Account(uid: '12345', cookie: 'c');
    app.accountState.store.accounts.add(account);
    app.accountState.store.activeUid = account.uid;
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tileFinder = find
        .descendant(
          of: find.byType(ProfileAccountTile),
          matching: find.byType(ListTile),
        )
        .first;
    final avatarFinder = find.descendant(
      of: find.byType(ProfileAccountTile),
      matching: find.byType(CircleAvatar),
    );
    ListTile tile() => tester.widget<ListTile>(tileFinder);
    CircleAvatar avatar() => tester.widget<CircleAvatar>(avatarFinder);
    void expectAvatarSpacing() {
      final tileRect = tester.getRect(tileFinder);
      final avatarRect = tester.getRect(avatarFinder);
      expect(tile().minTileHeight, 72);
      expect(tileRect.height, 72);
      expect(avatarRect.top - tileRect.top, 16);
      expect(tileRect.bottom - avatarRect.bottom, 16);
    }

    expect(find.text(testL10n.userUid('12345')), findsOneWidget);
    expect(tile().subtitle, isNull);
    expect(avatar().radius, 20);
    expect(tester.getSize(avatarFinder).width, 40);
    expectAvatarSpacing();

    account.nickname = '自定义昵称';
    app.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();
    expect(find.text('自定义昵称'), findsOneWidget);
    expect(tile().subtitle, isNull);
    expectAvatarSpacing();

    account.username = 'login-name';
    app.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();
    expect(find.text('自定义昵称'), findsOneWidget);
    expect(find.text('login-name'), findsOneWidget);
    expectAvatarSpacing();

    account.nickname = '';
    app.accountState.notifyAccountChanged();
    await tester.pumpAndSettle();
    expect(find.text('login-name'), findsOneWidget);
    expect(tile().subtitle, isNull);
    expectAvatarSpacing();
  });

  testWidgets('管理账号弹窗：两个列表组，容器色比弹窗底高一档、窗体边距 16dp', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final client = _ProfileRefreshClient('100002');
    final app = AppEnvironment(
      clientRegistry: LanzouClientRegistry(factory: (_) => client),
    );
    addTearDown(app.dispose);
    final manager = buildTransferManagerForEnvironment(app);
    addTearDown(manager.dispose);
    app.accountState.store.accounts.add(
      Account(uid: '100002', cookie: 'c', nickname: '示例', username: 'old-user'),
    );
    app.accountState.store.activeUid = '100002';
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        transferManager: manager,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.switchAccountShort));
    await tester.pumpAndSettle();

    // 弹窗里：账号组 + 退出登录组，共 2 组
    final lists = tester
        .widgetList<SegmentedList>(
          find.descendant(
            of: find.byType(M3EBottomSheet),
            matching: find.byType(SegmentedList),
          ),
        )
        .toList();
    expect(lists, hasLength(2));
    final scheme = Theme.of(tester.element(find.byType(ProfilePage)))
        .colorScheme;
    for (final list in lists) {
      // 比弹窗底（surfaceContainerLow）高一档容器色
      expect(list.color, scheme.surfaceContainer);
    }
    // 组 1 是普通组外边距；组 2 是弹窗内容的最后一块：底边与左右同值（16dp）
    expect(lists[0].margin, const EdgeInsets.fromLTRB(16, 4, 16, 4));
    expect(lists[1].margin, SheetListGroup.endMargin);
    expect(
      find.descendant(
        of: find.byType(M3EBottomSheet),
        matching: find.text('示例'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(M3EBottomSheet),
        matching: find.text('old-user'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(M3EBottomSheet),
        matching: find.text(testL10n.uidLabel('100002')),
      ),
      findsNothing,
    );
    // 更新账号信息与退出登录在同一个动作组
    expect(
      find.descendant(
        of: find.byWidget(lists[1]),
        matching: find.text(testL10n.updateAccountInfo),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byWidget(lists[1]),
        matching: find.text(testL10n.logout),
      ),
      findsOneWidget,
    );

    expect(find.text(testL10n.updateAccountInfo), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(testL10n.updateAccountInfo)).dy,
      lessThan(tester.getTopLeft(find.text(testL10n.logout)).dy),
    );
    await tester.tap(find.text(testL10n.updateAccountInfo));
    await tester.pumpAndSettle();
    expect(app.accountState.store.byUid('100002')!.nickname, '刷新昵称100002');
    expect(app.accountState.store.byUid('100002')!.username, '刷新账号100002');
    expect(app.accountState.store.byUid('100002')!.level, '白');
    expect(find.text('刷新昵称100002'), findsOneWidget);
    expect(find.text('刷新账号100002'), findsOneWidget);
    expect(find.text(testL10n.accountInfoUpdated), findsOneWidget);

    // 第二次更新挂起后取消：只关闭进度弹窗并中止请求，不显示失败提示。
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    client.gate = Completer<void>();
    await tester.tap(find.text(testL10n.switchAccountShort));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.updateAccountInfo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('cancelable-loading-cancel')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('cancelable-loading-cancel')));
    await tester.pumpAndSettle();
    expect(client.lastCancelToken?.isCancelled, isTrue);
    expect(
      find.byKey(const ValueKey('cancelable-loading-cancel')),
      findsNothing,
    );

    client.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text(testL10n.accountInfoUpdateFailed), findsNothing);
  });

  testWidgets('切换账号会确认中断上传，并把任务保留为可重试失败记录', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final app = AppEnvironment(clientRegistry: _refreshClients());
    addTearDown(app.dispose);
    final manager = buildTransferManagerForEnvironment(app);
    addTearDown(manager.dispose);
    app.accountState.store.accounts.addAll([
      Account(
        uid: 'a',
        cookie: 'cookie-a',
        nickname: '昵称 A',
        username: '账号名 A',
      ),
      Account(
        uid: 'b',
        cookie: 'cookie-b',
        nickname: '昵称 B',
        username: '账号名 B',
      ),
    ]);
    app.accountState.store.activeUid = 'a';
    final upload =
        TransferTask(
            id: 'u1',
            kind: TransferKind.upload,
            name: 'running.zip',
            accountUid: 'a',
          )
          ..status = TransferStatus.running
          ..total = 100
          ..received = 30;
    manager.tasks.add(upload);
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        transferManager: manager,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(testL10n.switchAccountShort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('昵称 B'));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.switchAccountUploadsTitle), findsOneWidget);
    expect(
      find.textContaining(testL10n.switchAccountUploadsMessage(1)),
      findsOneWidget,
    );

    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(app.accountState.store.activeUid, 'a');
    expect(upload.status, TransferStatus.running);

    await tester.tap(find.text(testL10n.switchAccountShort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('昵称 B'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('switch-account-upload-confirm')),
    );
    await tester.pumpAndSettle();

    expect(app.accountState.store.activeUid, 'b');
    expect(app.accountState.store.byUid('b')!.nickname, '刷新昵称b');
    expect(app.accountState.store.byUid('b')!.username, '刷新账号b');
    expect(upload.status, TransferStatus.failed);
    expect(
      TransferIssue.decode(upload.error)?.code,
      TransferIssueCode.uploadInterruptedByAccountSwitch,
    );
  });

  testWidgets('移除账号弹窗：列表组复选行「清除使用数据」，勾选后确认即移除账号', (tester) async {
    // 移除账号会写安全存储：测试里换成内存实现
    FlutterSecureStorage.setMockInitialValues({});
    final app = AppEnvironment();
    addTearDown(app.dispose);
    final manager = buildTransferManagerForEnvironment(app);
    addTearDown(manager.dispose);
    app.accountState.store.accounts.add(
      Account(
        uid: '100002',
        cookie: 'c',
        nickname: '示例',
        username: 'sample-user',
      ),
    );
    app.accountState.store.activeUid = '100002';
    await tester.pumpWidget(
      ProfileTestProviders.value(
        value: app,
        transferManager: manager,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const ProfilePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.switchAccountShort));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.logout));
    await tester.pumpAndSettle();

    // 确认弹窗：消息 + 「清除使用数据」复选行（列表组样式）
    expect(find.text(testL10n.removeAccountTitle), findsOneWidget);
    expect(find.text(testL10n.clearUsageData), findsOneWidget);
    expect(find.text(testL10n.clearUsageDataSubtitle), findsOneWidget);
    Checkbox checkbox() => tester.widget<Checkbox>(find.byType(Checkbox));
    expect(checkbox().value, isFalse);

    // 点行勾选（默认没勾：移除账号不动使用数据）
    await tester.tap(find.text(testL10n.clearUsageData));
    await tester.pumpAndSettle();
    expect(checkbox().value, isTrue);

    // 取消：账号还在
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();
    expect(app.accountState.store.accounts, hasLength(1));

    // 重新打开并确认移除：账号从本机删掉
    await tester.tap(find.text(testL10n.switchAccountShort));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.logout));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.clearUsageData));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.remove));
    await tester.pumpAndSettle();
    expect(app.accountState.store.accounts, isEmpty);
    expect(app.accountState.store.activeUid, isNull);
  });
}
