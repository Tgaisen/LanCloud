import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/cookie_auth.dart';
import 'package:lancloud/core/data/account_store.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/app_localizations_zh.dart';
import 'package:lancloud/ui/cookie_sheet.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth/local_auth.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

class _FakeAuth extends CookieAuth {
  _FakeAuth(this.result);

  final CookieAuthResult result;
  int calls = 0;
  SensitiveAuthAction? lastAction;

  @override
  Future<CookieAuthResult> verifyFor(
    SensitiveAuthAction action,
    String reason, {
    Iterable<AuthMessages> messages = const <AuthMessages>[],
  }) async {
    calls += 1;
    lastAction = action;
    return result;
  }
}

const _cookie =
    'ylogin=1234567; phpdisk_info=AbCdEfGhIjKlMnOpQrStUvWxYz0123456789';

final _account = Account(uid: '1234567', cookie: _cookie, nickname: '测试账号');

Future<void> pumpHost(
  WidgetTester tester, {
  PlatformCapabilities capabilities = PlatformCapabilities.android,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [platformCapabilitiesProvider.overrideWithValue(capabilities)],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showCookieFlow(context, _account),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> openFlow(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  late _FakeAuth fake;

  setUp(() {
    fake = _FakeAuth(CookieAuthResult.ok);
    CookieAuth.instance = fake;
  });

  tearDown(() {
    CookieAuth.instance = CookieAuth();
  });

  testWidgets('风险提示取消后不做身份验证，也不显示 Cookie', (tester) async {
    await pumpHost(tester);
    await openFlow(tester);

    expect(find.text(testL10n.cookieRiskTitle), findsOneWidget);
    await tester.tap(find.text(testL10n.cancel));
    await tester.pumpAndSettle();

    expect(fake.calls, 0);
    expect(find.text(_cookie), findsNothing);
  });

  testWidgets('确认并验证通过后展示 Cookie，复制写入剪贴板', (tester) async {
    final platformCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformCalls.add(call);
        return null;
      },
    );

    await pumpHost(tester);
    await openFlow(tester);
    await tester.tap(find.text(testL10n.continueLabel));
    await tester.pumpAndSettle();

    expect(fake.calls, 1);
    expect(fake.lastAction, SensitiveAuthAction.showCookie);
    expect(find.text(testL10n.cookieSheetTitle), findsOneWidget);
    expect(find.text(_cookie), findsOneWidget);

    await tester.tap(find.text(testL10n.copy));
    await tester.pumpAndSettle();
    final setData = platformCalls.lastWhere(
      (call) => call.method == 'Clipboard.setData',
    );
    expect((setData.arguments as Map)['text'], _cookie);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  testWidgets('验证失败提示后不显示 Cookie', (tester) async {
    fake = _FakeAuth(CookieAuthResult.failed);
    CookieAuth.instance = fake;

    await pumpHost(tester);
    await openFlow(tester);
    await tester.tap(find.text(testL10n.continueLabel));
    await tester.pumpAndSettle();

    expect(find.text(testL10n.cookieAuthFailed), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(_cookie), findsNothing);
  });

  testWidgets('设备未设置锁屏时提示不可用', (tester) async {
    fake = _FakeAuth(CookieAuthResult.unavailable);
    CookieAuth.instance = fake;

    await pumpHost(tester);
    await openFlow(tester);
    await tester.tap(find.text(testL10n.continueLabel));
    await tester.pumpAndSettle();

    expect(
      find.text(AppLocalizationsZh().cookieAuthUnavailable),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('导出把 Cookie 交给系统分享通道', (tester) async {
    MethodCall? shared;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('lancloud/share'),
      (call) async {
        shared = call;
        return true;
      },
    );

    await pumpHost(tester);
    await openFlow(tester);
    await tester.tap(find.text(testL10n.continueLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.cookieExport));
    await tester.pumpAndSettle();

    expect(shared?.method, 'shareText');
    expect((shared!.arguments as Map)['text'], _cookie);

    await tester.tap(find.text(testL10n.close));
    await tester.pumpAndSettle();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('lancloud/share'),
      null,
    );

    MethodCall? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') clipboard = call;
        return null;
      },
    );

    await pumpHost(tester, capabilities: PlatformCapabilities.windows);
    await openFlow(tester);
    await tester.tap(find.text(testL10n.continueLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.cookieExport));
    await tester.pumpAndSettle();

    expect((clipboard!.arguments as Map)['text'], _cookie);
    expect(find.text(testL10n.copiedToClipboard), findsOneWidget);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  test('身份验证错误码映射：取消 / 不可用 / 失败', () {
    expect(
      cookieAuthResultFor(LocalAuthExceptionCode.userCanceled),
      CookieAuthResult.canceled,
    );
    expect(
      cookieAuthResultFor(LocalAuthExceptionCode.noCredentialsSet),
      CookieAuthResult.unavailable,
    );
    expect(
      cookieAuthResultFor(LocalAuthExceptionCode.temporaryLockout),
      CookieAuthResult.failed,
    );
  });
}
