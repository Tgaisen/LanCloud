import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/app.dart';
import 'package:lancloud/core/agreements.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/first_run_terms.dart';
import 'package:lancloud/ui/login_page.dart';
import 'package:lancloud/ui/m3e.dart';
import 'package:lancloud/ui/onboarding_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/app_test_scope.dart';
import 'support/l10n_test_support.dart';
import 'support/transfer_test_support.dart';

Future<void> pumpApp(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('同意状态按版本记录', () async {
    expect(await Agreements.accepted(), isFalse);
    await Agreements.accept();
    expect(await Agreements.accepted(), isTrue);
  });

  testWidgets('首次启动勾选协议后进入下一步，未登录弹窗不再叠在欢迎页', (tester) async {
    var accepted = false;
    await pumpApp(tester, FirstRunTerms(onAccepted: () => accepted = true));

    expect(find.text(testL10n.firstRunWelcome), findsOneWidget);
    expect(find.text(testL10n.aboutTerms), findsOneWidget);
    expect(find.text(testL10n.aboutPrivacy), findsOneWidget);
    expect(find.text(testL10n.disagreeAndExit), findsOneWidget);

    expect(
      tester
          .widget<M3eButton>(
            find.widgetWithText(M3eButton, testL10n.agreeAndContinue),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.agreeAndContinue));
    await tester.pumpAndSettle();

    // 协议同意与登录解耦：这个回调负责让外壳切到下一步。
    expect(await Agreements.accepted(), isTrue);
    expect(accepted, isTrue);
    expect(find.byType(LoginSheet), findsNothing);
  });

  testWidgets('同意页可以打开用户协议与隐私政策弹窗', (tester) async {
    await pumpApp(tester, FirstRunTerms(onAccepted: () {}));

    await tester.tap(find.text(testL10n.aboutTerms));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining(testL10n.termsBody), findsOneWidget);
    // 原第 7 条免责声明与前文（第 1、3 条）重复，已删去
    expect(find.textContaining('免责声明'), findsNothing);

    await tester.tap(find.text(testL10n.close));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.aboutPrivacy));
    await tester.pumpAndSettle();
    expect(find.textContaining(testL10n.privacyBody), findsOneWidget);
  });

  testWidgets('未同意条款时进入同意页而不是主界面', (tester) async {
    await pumpApp(tester, const AgreementGate());

    expect(find.text(testL10n.firstRunWelcome), findsOneWidget);
    expect(find.text(testL10n.agreeAndContinue), findsOneWidget);
    expect(find.byType(OnboardingPageTransitionSwitcher), findsOneWidget);
  });

  testWidgets('启动已预读未同意状态时首帧直接显示同意页，不再出现加载占位', (tester) async {
    await pumpApp(tester, const AgreementGate(initialAccepted: false));

    expect(find.byType(M3eLoadingIndicator), findsNothing);
    expect(find.byType(FirstRunTerms), findsOneWidget);
  });

  testWidgets('启动已预读同意状态时首帧直接进入外壳，不经过加载转场', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final environment = AppEnvironment();
    addTearDown(environment.dispose);
    environment.runtimeState.ready.value = true;
    final transfers = buildTransferManagerForEnvironment(
      environment,
      store: const EmptyTransferStore(),
    );
    addTearDown(transfers.dispose);

    await tester.pumpWidget(
      appEnvironmentTestTree(
        environment: environment,
        transferManager: transfers,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const AgreementGate(initialAccepted: true),
        ),
      ),
    );

    expect(find.byType(M3eLoadingIndicator), findsNothing);
    expect(find.byType(LoginPage), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
