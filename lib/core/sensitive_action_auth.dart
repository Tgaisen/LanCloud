import 'package:local_auth_android/local_auth_android.dart';

/// 需要系统身份验证的敏感操作。
///
/// Linux 会把它映射到不同的 Polkit action；不支持的平台只用于审计和测试。
enum SensitiveAuthAction { showCookie, exportCredentials, restoreCredentials }

/// 查看敏感信息前的身份验证结果。
enum CookieAuthResult {
  /// 验证通过。
  ok,

  /// 用户主动取消或系统打断（切到后台等）：静默返回即可。
  canceled,

  /// 设备既没设锁屏密码也没有生物识别，或系统认证组件不可用。
  unavailable,

  /// 验证失败（重试次数过多、系统错误等）。
  failed,
}

/// 敏感操作认证后端。
///
/// 这是 UI 与具体系统认证机制之间的窄接口。移动端和 Windows 使用
/// `local_auth`，Linux 使用 Polkit。
abstract interface class SensitiveActionAuthenticator {
  bool get isSupported;

  Future<CookieAuthResult> verify(
    SensitiveAuthAction action,
    String reason, {
    required Iterable<AuthMessages> messages,
  });
}
