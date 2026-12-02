import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:lancloud/core/account_session.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/lanzou_client_registry.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/data/app_db.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:lancloud/core/upload_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RefreshProbe {
  final List<String> uids = [];
  final List<bool> refreshFlags = [];
  int active = 0;
  int maxActive = 0;
}

class _RefreshClient extends LanzouClient {
  _RefreshClient(String uid, this.probe, {required this.fail})
    : super(uid: uid);

  final _RefreshProbe probe;
  final bool fail;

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
    probe.uids.add(uid);
    probe.refreshFlags.add(refresh);
    probe.active += 1;
    if (probe.active > probe.maxActive) probe.maxActive = probe.active;
    try {
      await Future<void>.delayed(Duration.zero);
      if (fail) throw StateError('模拟资料页更新失败');
      return (
        nickname: uid == 'b' ? '用户' : '刷新昵称 $uid',
        username: '刷新账号 $uid',
        level: '白',
        uploadPolicy: LanzouUploadPolicy.fallback,
      );
    } finally {
      probe.active -= 1;
    }
  }
}

void main() {
  test('账号切换刷新新账号，手动更新只刷新当前账号并串行执行', () async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final accountState = AccountState(
      store: AccountStore()
        ..accounts = [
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
          Account(
            uid: 'c',
            cookie: 'cookie-c',
            nickname: '昵称 C',
            username: '账号名 C',
          ),
        ]
        ..activeUid = 'a',
    );
    addTearDown(accountState.dispose);
    final probe = _RefreshProbe();
    final session = AccountSession(
      accountState: accountState,
      clients: LanzouClientRegistry(
        factory: (uid) => _RefreshClient(uid, probe, fail: uid == 'c'),
      ),
      driveCache: DriveCache(),
      db: AppDb.instance,
    );
    var notifications = 0;
    accountState.addListener(() => notifications += 1);

    await session.switchAccount('b');
    expect(accountState.store.activeUid, 'b');
    expect(accountState.store.byUid('b')!.nickname, '用户');
    expect(accountState.store.byUid('b')!.username, '刷新账号 b');
    expect(accountState.store.byUid('b')!.level, '白');
    expect(probe.uids, ['b']);
    expect(probe.refreshFlags, [true]);
    expect(notifications, 2);

    final manual = await session.refreshAccountInfo('b');
    expect(manual.success, isTrue);
    expect(manual.changed, isFalse);
    expect(probe.uids, ['b', 'b']);
    expect(notifications, 2);

    final failed = await session.refreshAccountInfo('c');
    expect(failed.success, isFalse);
    expect(accountState.store.byUid('c')!.nickname, '昵称 C');
    expect(accountState.store.byUid('c')!.username, '账号名 C');
    expect(notifications, 2);

    final canceled = CancelToken()..cancel('用户取消');
    await expectLater(
      session.refreshAccountInfo('b', cancelToken: canceled),
      throwsA(isA<DioException>()),
    );
    expect(probe.uids, ['b', 'b', 'c']);

    await Future.wait([
      session.refreshAccountInfo('a'),
      session.refreshAccountInfo('b'),
    ]);
    expect(probe.maxActive, 1, reason: '不同账号的资料刷新必须串行');

    await session.removeAccount('a');
    expect(accountState.store.accounts.map((account) => account.uid), [
      'b',
      'c',
    ]);
    expect(accountState.store.activeUid, 'b');
    expect(notifications, 4);
  });

  test('账号会话 provider 必须由应用入口覆盖', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(
      () => container.read(accountSessionProvider),
      throwsA(isA<ProviderException>()),
    );
  });
}
