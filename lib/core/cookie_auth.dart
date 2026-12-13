import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';

import 'linux_polkit_auth.dart';
import 'sensitive_action_auth.dart';

export 'sensitive_action_auth.dart';

/// 显示 Cookie 前的身份验证。生产实现走系统生物识别 / 锁屏密码，
/// 测试中可替换 [instance] 注入桩实现。
class CookieAuth {
  CookieAuth({
    TargetPlatform? platform,
    SensitiveActionAuthenticator? authenticator,
  }) : _authenticator =
           authenticator ??
           _defaultAuthenticator(platform ?? defaultTargetPlatform);

  static CookieAuth instance = CookieAuth();

  final SensitiveActionAuthenticator _authenticator;

  /// 当前平台是否安装了可用于敏感操作的认证后端。
  bool get supportsPlatformVerification => _authenticator.isSupported;

  /// [reason] 是弹窗里说明用途的一行文字；[messages] 用于本地化系统弹窗
  /// 自身的标题 / 副标题 / 取消按钮（不传则用插件自带的英文默认值）。
  Future<CookieAuthResult> verify(
    String reason, {
    Iterable<AuthMessages> messages = const <AuthMessages>[],
  }) => verifyFor(SensitiveAuthAction.showCookie, reason, messages: messages);

  /// 按敏感操作类型发起验证。
  Future<CookieAuthResult> verifyFor(
    SensitiveAuthAction action,
    String reason, {
    Iterable<AuthMessages> messages = const <AuthMessages>[],
  }) {
    if (!supportsPlatformVerification) {
      return Future<CookieAuthResult>.value(CookieAuthResult.unavailable);
    }
    return _authenticator.verify(action, reason, messages: messages);
  }
}

/// 选择与当前平台对应的敏感操作认证后端。
SensitiveActionAuthenticator _defaultAuthenticator(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.linux => LinuxPolkitSensitiveActionAuthenticator(),
      _ => _LocalAuthSensitiveActionAuthenticator(platform: platform),
    };

/// `local_auth` 支持的平台后端。
final class _LocalAuthSensitiveActionAuthenticator
    implements SensitiveActionAuthenticator {
  const _LocalAuthSensitiveActionAuthenticator({required this.platform});

  final TargetPlatform platform;

  @override
  bool get isSupported => switch (platform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.windows => true,
    _ => false,
  };

  @override
  Future<CookieAuthResult> verify(
    SensitiveAuthAction action,
    String reason, {
    required Iterable<AuthMessages> messages,
  }) async {
    if (!isSupported) return CookieAuthResult.unavailable;
    final auth = LocalAuthentication();
    bool supported;
    try {
      supported = await auth.isDeviceSupported();
    } catch (_) {
      return CookieAuthResult.unavailable;
    }
    if (!supported) return CookieAuthResult.unavailable;
    try {
      final ok = await auth.authenticate(
        localizedReason: reason,
        authMessages: messages,
      );
      return ok ? CookieAuthResult.ok : CookieAuthResult.failed;
    } on LocalAuthException catch (e) {
      return cookieAuthResultFor(e.code);
    } catch (_) {
      return CookieAuthResult.failed;
    }
  }
}

/// 把插件的错误码映射为界面需要的三种非成功结果。
CookieAuthResult cookieAuthResultFor(LocalAuthExceptionCode code) {
  const canceled = {
    LocalAuthExceptionCode.userCanceled,
    LocalAuthExceptionCode.systemCanceled,
    LocalAuthExceptionCode.timeout,
    LocalAuthExceptionCode.userRequestedFallback,
    LocalAuthExceptionCode.authInProgress,
  };
  const unavailable = {
    LocalAuthExceptionCode.noCredentialsSet,
    LocalAuthExceptionCode.noBiometricsEnrolled,
    LocalAuthExceptionCode.noBiometricHardware,
    LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable,
    LocalAuthExceptionCode.uiUnavailable,
  };
  if (canceled.contains(code)) return CookieAuthResult.canceled;
  if (unavailable.contains(code)) return CookieAuthResult.unavailable;
  return CookieAuthResult.failed;
}
