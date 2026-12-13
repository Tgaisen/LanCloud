import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/cookie_auth.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

void main() {
  group('CookieAuth', () {
    test('unsupported Linux does not touch local_auth', () async {
      final authenticator = _RecordingAuthenticator(isSupported: false);
      final auth = CookieAuth(
        platform: TargetPlatform.linux,
        authenticator: authenticator,
      );

      expect(auth.supportsPlatformVerification, isFalse);
      expect(await auth.verify('reason'), CookieAuthResult.unavailable);
      expect(authenticator.calls, isEmpty);
    });

    test('delegates legacy verify calls as showCookie', () async {
      final authenticator = _RecordingAuthenticator();
      final auth = CookieAuth(
        platform: TargetPlatform.android,
        authenticator: authenticator,
      );

      expect(await auth.verify('legacy reason'), CookieAuthResult.ok);
      expect(authenticator.calls, [
        (SensitiveAuthAction.showCookie, 'legacy reason'),
      ]);
    });

    test('delegates typed sensitive actions', () async {
      final authenticator = _RecordingAuthenticator(
        result: CookieAuthResult.canceled,
      );
      final auth = CookieAuth(
        platform: TargetPlatform.windows,
        authenticator: authenticator,
      );

      expect(
        await auth.verifyFor(
          SensitiveAuthAction.restoreCredentials,
          'restore reason',
        ),
        CookieAuthResult.canceled,
      );
      expect(authenticator.calls, [
        (SensitiveAuthAction.restoreCredentials, 'restore reason'),
      ]);
    });
  });

  group('cookieAuthResultFor', () {
    test(
      'maps cancellation and unavailability without collapsing failures',
      () {
        expect(
          cookieAuthResultFor(LocalAuthExceptionCode.userCanceled),
          CookieAuthResult.canceled,
        );
        expect(
          cookieAuthResultFor(LocalAuthExceptionCode.noCredentialsSet),
          CookieAuthResult.unavailable,
        );
        expect(
          cookieAuthResultFor(LocalAuthExceptionCode.unknownError),
          CookieAuthResult.failed,
        );
      },
    );
  });
}

final class _RecordingAuthenticator implements SensitiveActionAuthenticator {
  _RecordingAuthenticator({
    this.result = CookieAuthResult.ok,
    this.isSupported = true,
  });

  final CookieAuthResult result;
  final List<(SensitiveAuthAction, String)> calls = [];

  @override
  final bool isSupported;

  @override
  Future<CookieAuthResult> verify(
    SensitiveAuthAction action,
    String reason, {
    required Iterable<AuthMessages> messages,
  }) async {
    calls.add((action, reason));
    return result;
  }
}
