import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secure_storage.dart';

/// 读取账号展示名。旧版安全存储 / 备份只有 `nickname`，但该字段当时优先
/// 来自个人中心 `utcn()`，因此迁移时先把它当作账号名；活动账号随后会刷新补全。
({String nickname, String username}) _profileNamesFromJson(
  Map<dynamic, dynamic> j,
) {
  final nickname = '${j['nickname'] ?? ''}'.trim();
  if (!j.containsKey('username')) return (nickname: '', username: nickname);
  return (nickname: nickname, username: '${j['username'] ?? ''}'.trim());
}

class Account {
  Account({
    required this.uid,
    required this.cookie,
    this.nickname = '',
    this.username = '',
    this.level = '',
  });

  final String uid;
  String cookie;

  /// 旧版 `myfile.php?item=1&v2` 页面 `shownames` 中的自定义昵称。
  String nickname;

  /// 新版个人中心 `utcn()` URL `/u/<用户名>` 中的蓝奏登录账号名。
  String username;

  /// 网页版个人中心截取到的用户等级（如「普」）；空串表示还没取到。
  String level;

  /// 蓝奏云上普通（免费）用户的等级文本。
  static const freeLevel = '普';

  /// 展示用等级：没取到 / 截取失败都按普通用户「普」处理。
  String get levelLabel => level.isEmpty ? freeLevel : level;

  /// 是否普通（免费）账号——等级未知时同样按「普」处理。
  bool get isFreeTier => levelLabel == freeLevel;

  Map<String, dynamic> toJson() => {
    'uid': uid,
    'cookie': cookie,
    'nickname': nickname,
    'username': username,
    'level': level,
  };

  factory Account.fromJson(Map<String, dynamic> j) {
    final names = _profileNamesFromJson(j);
    return Account(
      uid: '${j['uid']}',
      cookie: '${j['cookie']}',
      nickname: names.nickname,
      username: names.username,
      level: '${j['level'] ?? ''}',
    );
  }
}

class AccountStore {
  /// [storage] 只用于测试注入内存实现，默认走系统安全存储。
  AccountStore([FlutterSecureStorage? storage])
    : _storage = storage ?? lanCloudSecureStorage;

  /// 登录凭据放安全存储；测试里注入内存实现。
  final FlutterSecureStorage _storage;

  static const _keyAccounts = 'lancloud_accounts';
  static const _keyActive = 'lancloud_active_uid';

  List<Account> accounts = [];
  String? activeUid;
  Object? secureStorageLoadError;

  bool get secureStorageUnavailable => secureStorageLoadError != null;

  Future<void> load() async {
    try {
      final raw = await _storage.read(key: _keyAccounts);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List;
        accounts = list
            .map((e) => Account.fromJson((e as Map).cast<String, dynamic>()))
            .toList();
      }
      activeUid = await _storage.read(key: _keyActive);
      secureStorageLoadError = null;
    } catch (error) {
      accounts = [];
      activeUid = null;
      secureStorageLoadError = error;
    }
    if (accounts.isNotEmpty &&
        (activeUid == null || byUid(activeUid!) == null)) {
      activeUid = accounts.first.uid;
    }
    if (accounts.isEmpty) activeUid = null;
  }

  Account? byUid(String uid) {
    for (final a in accounts) {
      if (a.uid == uid) return a;
    }
    return null;
  }

  Account? get active => activeUid == null ? null : byUid(activeUid!);

  Future<void> upsert(Account account) async {
    final existing = byUid(account.uid);
    if (existing == null) {
      accounts.add(account);
    } else {
      existing.nickname = account.nickname.isEmpty
          ? existing.nickname
          : account.nickname;
      existing.username = account.username.isEmpty
          ? existing.username
          : account.username;
      existing.level = account.level.isEmpty ? existing.level : account.level;
    }
    activeUid = account.uid;
    await _save();
  }

  Future<void> setActive(String uid) async {
    activeUid = uid;
    await _save();
  }

  Future<void> setNickname(String uid, String nickname) async {
    final account = byUid(uid);
    if (account == null || account.nickname == nickname) return;
    account.nickname = nickname;
    await _save();
  }

  /// 合并一次账号资料刷新结果；空值只表示本次没取到，不覆盖已有资料。
  ///
  /// 返回是否有字段实际变化，调用方据此决定是否通知账号状态。
  Future<bool> updateProfile(
    String uid, {
    String? nickname,
    String? username,
    String? level,
  }) async {
    final account = byUid(uid);
    if (account == null) return false;
    final previousNickname = account.nickname;
    final previousUsername = account.username;
    final previousLevel = account.level;
    var changed = false;
    final nextNickname = nickname?.trim() ?? '';
    if (nextNickname.isNotEmpty && account.nickname != nextNickname) {
      account.nickname = nextNickname;
      changed = true;
    }
    final nextUsername = username?.trim() ?? '';
    if (nextUsername.isNotEmpty && account.username != nextUsername) {
      account.username = nextUsername;
      changed = true;
    }
    final nextLevel = level?.trim() ?? '';
    if (nextLevel.isNotEmpty && account.level != nextLevel) {
      account.level = nextLevel;
      changed = true;
    }
    if (changed) {
      try {
        await _save();
      } catch (_) {
        account.nickname = previousNickname;
        account.username = previousUsername;
        account.level = previousLevel;
        rethrow;
      }
    }
    return changed;
  }

  /// 记录网页版个人中心截取到的用户等级；空串（没取到）不覆盖已有值。
  Future<void> setLevel(String uid, String level) async {
    final account = byUid(uid);
    if (account == null || level.isEmpty || account.level == level) return;
    account.level = level;
    await _save();
  }

  Future<void> remove(String uid) async {
    accounts.removeWhere((a) => a.uid == uid);
    if (activeUid == uid) {
      activeUid = accounts.isEmpty ? null : accounts.first.uid;
    }
    await _save();
  }

  // ------------------------------------------------------------------ backup

  /// 备份用：默认不导出 Cookie（Cookie 等同于账号凭据）。
  List<Map<String, Object?>> exportAccounts({bool includeCookies = false}) => [
    for (final a in accounts)
      {
        'uid': a.uid,
        'nickname': a.nickname,
        'username': a.username,
        'level': a.level,
        if (includeCookies) 'cookie': a.cookie,
      },
  ];

  /// 恢复账号：按 uid 合并，本地账号不会被删除。
  ///
  /// Cookie 只做"补空"：本机已有登录态（Cookie 非空）时保留本机的不动，
  /// 避免拿旧备份把当前可能已刷新的会话换掉；本机没有的账号只有在备份带了
  /// Cookie 时才会新增（否则没有凭据，加了也登录不了）。
  /// 返回受影响的账号数量。
  Future<int> importAccounts(
    List<dynamic> raw, {
    String? activeSnapshot,
  }) async {
    var changed = 0;
    for (final entry in raw) {
      if (entry is! Map) continue;
      final uid = '${entry['uid'] ?? ''}';
      if (uid.isEmpty) continue;
      final names = _profileNamesFromJson(entry);
      final nickname = names.nickname;
      final username = names.username;
      final level = '${entry['level'] ?? ''}'.trim();
      final cookie = entry['cookie'] == null ? '' : '${entry['cookie']}';
      final existing = byUid(uid);
      if (existing == null) {
        if (cookie.isEmpty) continue;
        accounts.add(
          Account(
            uid: uid,
            cookie: cookie,
            nickname: nickname,
            username: username,
            level: level,
          ),
        );
        changed += 1;
        continue;
      }
      if (username.isNotEmpty && username != existing.username) {
        existing.username = username;
        changed += 1;
      }
      if (nickname.isNotEmpty && nickname != existing.nickname) {
        existing.nickname = nickname;
        changed += 1;
      }
      if (level.isNotEmpty && level != existing.level) {
        existing.level = level;
        changed += 1;
      }
      if (cookie.isNotEmpty && existing.cookie.isEmpty) {
        existing.cookie = cookie;
        changed += 1;
      }
    }
    if (activeSnapshot != null &&
        activeSnapshot.isNotEmpty &&
        byUid(activeSnapshot) != null &&
        activeUid != activeSnapshot) {
      activeUid = activeSnapshot;
      changed += 1;
    }
    if (changed > 0) await _save();
    return changed;
  }

  Future<void> _save() async {
    await _storage.write(
      key: _keyAccounts,
      value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
    );
    if (activeUid == null) {
      await _storage.delete(key: _keyActive);
    } else {
      await _storage.write(key: _keyActive, value: activeUid);
    }
    secureStorageLoadError = null;
  }
}
