import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/linux_polkit_auth.dart';
import 'package:lancloud/core/sensitive_action_auth.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  setUp(() {
    calls = [];
  });

  LinuxPolkitSensitiveActionAuthenticator create({
    required Future<Object?> Function(MethodCall call) handler,
    bool policyInstalled = true,
    bool sessionAvailable = true,
  }) {
    const channel = MethodChannel(
      LinuxPolkitSensitiveActionAuthenticator.channelName,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return handler(call);
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    return LinuxPolkitSensitiveActionAuthenticator(
      channel: channel,
      policyInstalled: () => policyInstalled,
      sessionAvailable: () => sessionAvailable,
    );
  }

  test('policy or desktop session missing fails before native call', () async {
    final noPolicy = LinuxPolkitSensitiveActionAuthenticator(
      policyInstalled: () => false,
      sessionAvailable: () => true,
    );
    final noSession = LinuxPolkitSensitiveActionAuthenticator(
      policyInstalled: () => true,
      sessionAvailable: () => false,
    );

    expect(noPolicy.isSupported, isFalse);
    expect(noSession.isSupported, isFalse);
    expect(
      await noPolicy.verify(
        SensitiveAuthAction.showCookie,
        'reason',
        messages: const [],
      ),
      CookieAuthResult.unavailable,
    );
    expect(calls, isEmpty);
  });

  test('maps each sensitive action to a dedicated Polkit action', () async {
    final authenticator = create(handler: (_) async => true);

    for (final action in SensitiveAuthAction.values) {
      expect(
        await authenticator.verify(action, 'reason', messages: const []),
        CookieAuthResult.ok,
      );
    }

    expect(calls.map((call) => (call.arguments as Map)['action']), [
      'com.lancloud.lancloud.show-cookie',
      'com.lancloud.lancloud.export-credentials',
      'com.lancloud.lancloud.restore-credentials',
    ]);
  });

  test(
    'maps native cancellation and unavailability without collapsing it',
    () async {
      var code = 'canceled';
      final authenticator = create(
        handler: (_) async => throw PlatformException(code: code),
      );

      expect(
        await authenticator.verify(
          SensitiveAuthAction.showCookie,
          'reason',
          messages: const [],
        ),
        CookieAuthResult.canceled,
      );

      code = 'unavailable';
      expect(
        await authenticator.verify(
          SensitiveAuthAction.showCookie,
          'reason',
          messages: const [],
        ),
        CookieAuthResult.unavailable,
      );

      code = 'authError';
      expect(
        await authenticator.verify(
          SensitiveAuthAction.showCookie,
          'reason',
          messages: const [],
        ),
        CookieAuthResult.failed,
      );
    },
  );
}
