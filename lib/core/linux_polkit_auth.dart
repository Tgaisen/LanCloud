import 'dart:io';

import 'package:flutter/services.dart';
import 'package:local_auth_android/local_auth_android.dart';

import 'sensitive_action_auth.dart';

/// LanCloud 的 Linux Polkit 敏感操作认证后端。
///
/// 具体的系统认证框与 PAM 流程由当前桌面环境的 Polkit agent 提供，应用只
/// 负责选择动作、等待结果和把错误映射回共享状态。
final class LinuxPolkitSensitiveActionAuthenticator
    implements SensitiveActionAuthenticator {
  LinuxPolkitSensitiveActionAuthenticator({
    MethodChannel? channel,
    bool Function()? policyInstalled,
    bool Function()? sessionAvailable,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _policyInstalled = policyInstalled ?? _hasInstalledPolicy,
       _sessionAvailable = sessionAvailable ?? _hasDesktopSession;

  static const channelName = 'lancloud/sensitive_auth';

  static const _policyPaths = <String>[
    '/usr/share/polkit-1/actions/com.lancloud.lancloud.policy',
    '/usr/local/share/polkit-1/actions/com.lancloud.lancloud.policy',
    '/run/polkit-1/actions/com.lancloud.lancloud.policy',
  ];

  final MethodChannel _channel;
  final bool Function() _policyInstalled;
  final bool Function() _sessionAvailable;

  @override
  bool get isSupported => _policyInstalled() && _sessionAvailable();

  @override
  Future<CookieAuthResult> verify(
    SensitiveAuthAction action,
    String reason, {
    required Iterable<AuthMessages> messages,
  }) async {
    if (!isSupported) return CookieAuthResult.unavailable;
    try {
      final authorized = await _channel.invokeMethod<bool>('authenticate', {
        'action': action.polkitActionId,
      });
      return authorized == true ? CookieAuthResult.ok : CookieAuthResult.failed;
    } on PlatformException catch (error) {
      return switch (error.code) {
        'canceled' => CookieAuthResult.canceled,
        'unavailable' => CookieAuthResult.unavailable,
        _ => CookieAuthResult.failed,
      };
    } on MissingPluginException {
      return CookieAuthResult.unavailable;
    } catch (_) {
      return CookieAuthResult.failed;
    }
  }

  static bool _hasInstalledPolicy() =>
      _policyPaths.any((path) => File(path).existsSync());

  static bool _hasDesktopSession() {
    final env = Platform.environment;
    final sessionBus = env['DBUS_SESSION_BUS_ADDRESS']?.trim() ?? '';
    return sessionBus.isNotEmpty;
  }
}

/// Polkit 策略文件与 Dart 侧共用的动作标识。
extension SensitiveAuthActionPolkitId on SensitiveAuthAction {
  String get polkitActionId => switch (this) {
    SensitiveAuthAction.showCookie => 'com.lancloud.lancloud.show-cookie',
    SensitiveAuthAction.exportCredentials =>
      'com.lancloud.lancloud.export-credentials',
    SensitiveAuthAction.restoreCredentials =>
      'com.lancloud.lancloud.restore-credentials',
  };
}
