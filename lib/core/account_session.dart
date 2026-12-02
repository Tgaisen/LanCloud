import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'account_state.dart';
import 'api/lanzou_client.dart';
import 'api/lanzou_client_registry.dart';
import 'data/app_db.dart';
import 'drive_cache.dart';

/// 一次账号资料刷新结果。
///
/// [success] 表示本次至少取到了昵称或等级；[changed] 表示本地账号字段
/// 确实发生了变化。页面没有变化也可能是成功的刷新。
class AccountInfoRefreshResult {
  const AccountInfoRefreshResult.success({required this.changed})
    : success = true;

  const AccountInfoRefreshResult.failed() : success = false, changed = false;

  final bool success;
  final bool changed;
}

/// 账号切换、移除与账号资料刷新的唯一业务入口。
class AccountSession {
  AccountSession({
    required this.accountState,
    required this.clients,
    required this.driveCache,
    required this.db,
  });

  final AccountState accountState;
  final LanzouClientRegistry clients;
  final DriveCache driveCache;
  final AppDb db;

  Future<void> switchAccount(String uid) async {
    await accountState.store.setActive(uid);
    await driveCache.bindAccount(uid);
    accountState.notifyAccountChanged();
    // 切换后只刷新新当前账号。旧账号留到下次切换过去时再刷新，避免短时间
    // 内连续请求多个用户的网页资料。
    await refreshAccountInfo(uid);
  }

  Future<void> removeAccount(String uid, {bool clearData = false}) async {
    if (clearData) {
      try {
        await db.clearUsageData(uid);
      } catch (_) {
        // 本地库异常不能挡住退出登录。
      }
    }
    await accountState.store.remove(uid);
    clients.remove(uid);
    await driveCache.bindAccount(accountState.store.activeUid);
    accountState.notifyAccountChanged();
  }

  /// 串行化账号资料刷新；切换账号与手动更新不会同时访问不同用户页面。
  Future<void> _profileRefreshTail = Future<void>.value();

  /// 强制重新抓取指定账号的资料，并只覆盖本次成功取到的有效字段。
  Future<AccountInfoRefreshResult> refreshAccountInfo(
    String uid, {
    CancelToken? cancelToken,
  }) {
    final result = Completer<AccountInfoRefreshResult>();
    _profileRefreshTail = _profileRefreshTail.then((_) async {
      try {
        result.complete(
          await _refreshAccountInfoNow(uid, cancelToken: cancelToken),
        );
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<AccountInfoRefreshResult> _refreshAccountInfoNow(
    String uid, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw cancelToken!.cancelError!;
    }
    final account = accountState.store.byUid(uid);
    if (account == null) return const AccountInfoRefreshResult.failed();
    try {
      final info = await clients
          .clientFor(uid, cookie: account.cookie)
          .fetchAccountInfo(refresh: true, cancelToken: cancelToken);
      if (cancelToken?.isCancelled ?? false) {
        throw cancelToken!.cancelError!;
      }
      final nickname = info.nickname?.trim() ?? '';
      final usableNickname = nickname == kFallbackAccountNickname
          ? ''
          : nickname;
      final level = info.level.trim();
      if (usableNickname.isEmpty && level.isEmpty) {
        return const AccountInfoRefreshResult.failed();
      }
      final changed = await accountState.store.updateProfile(
        uid,
        nickname: usableNickname,
        level: level,
      );
      if (changed) accountState.notifyAccountChanged();
      return AccountInfoRefreshResult.success(changed: changed);
    } on DioException catch (error) {
      if (cancelToken?.isCancelled ??
          false || error.type == DioExceptionType.cancel) {
        rethrow;
      }
      return const AccountInfoRefreshResult.failed();
    } catch (_) {
      // 资料页是补充信息，失败不改变账号登录态，也不覆盖已有资料。
      return const AccountInfoRefreshResult.failed();
    }
  }
}

/// 应用级账号会话服务；由 AppEnvironment 构造并通过 provider 覆盖。
final accountSessionProvider = Provider<AccountSession>((ref) {
  throw StateError('accountSessionProvider 必须由应用入口覆盖');
});
