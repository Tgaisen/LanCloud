import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:lancloud/ui/common.dart';
import 'package:lancloud/ui/m3e.dart';

import 'package:lancloud/l10n/delegates.dart';

import 'support/l10n_test_support.dart';

Future<BuildContext> host(WidgetTester tester) async {
  late BuildContext pageContext;
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return pageContext;
}

void main() {
  testWidgets('密码弹窗预填开关与密码，关闭开关后确认表示清除密码', (tester) async {
    final context = await host(tester);
    final result = showPasswordDialog(context, enabled: true, pwd: '1234');
    await tester.pumpAndSettle();

    // 开关按当前状态预填为开启，密码框预填当前密码
    expect(find.text(testL10n.enablePassword), findsOneWidget);
    expect(
      tester.widget<M3eSwitchTile>(find.byType(M3eSwitchTile)).value,
      isTrue,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '1234',
    );

    // 关闭开关：密码框禁用
    await tester.tap(find.byType(M3eSwitchTile));
    await tester.pumpAndSettle();
    expect(
      tester.widget<M3eSwitchTile>(find.byType(M3eSwitchTile)).value,
      isFalse,
    );
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);

    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    final value = await result;
    expect(value, (enabled: false, pwd: ''));
  });

  testWidgets('开启密码但过短时提示且不关闭弹窗', (tester) async {
    final context = await host(tester);
    final result = showPasswordDialog(context, enabled: false, pwd: '');
    await tester.pumpAndSettle();
    expect(
      tester.widget<M3eSwitchTile>(find.byType(M3eSwitchTile)).value,
      isFalse,
    );

    // 打开开关后直接确定：提示密码过短，弹窗保持
    await tester.tap(find.byType(M3eSwitchTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    expect(find.text(testL10n.pwdTooShort), findsOneWidget);
    final invalidField = tester.widget<TextField>(find.byType(TextField));
    expect(invalidField.decoration!.errorText, testL10n.pwdTooShort);
    // 与其它输入弹窗一致：尾部红色 fill 风格 Error 图标
    expect(find.byIcon(app_icons.Icons.error), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    // 输入合法密码后确定
    await tester.enterText(find.byType(TextField), 'ab12');
    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    final value = await result;
    expect(value, (enabled: true, pwd: 'ab12'));
  });

  testWidgets('文件夹提取码可到 12 位；免费账号提示关闭需会员；开关整行铺满弹窗', (tester) async {
    final context = await host(tester);
    final result = showPasswordDialog(
      context,
      enabled: false,
      pwd: '',
      maxLength: 12,
      freeTier: true,
    );
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byType(TextField)).maxLength, 12);
    expect(find.text(testL10n.pwdHint12), findsOneWidget);
    // 免费账号：开关下面说明「关闭提取码需要开通会员」
    expect(find.text(testL10n.disablePasswordHint), findsOneWidget);
    // 开关行铺满列表组（内容宽度 = dialogFormWidth，组外边距为 0）
    expect(
      tester.getSize(find.byType(M3eSwitchTile)).width,
      dialogFormWidth(context),
    );

    // 12 位密码可以确认
    await tester.tap(find.byType(M3eSwitchTile));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'abc123456789');
    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    expect(await result, (enabled: true, pwd: 'abc123456789'));
  });

  testWidgets('批量密码弹窗（文件 + 文件夹）：两个输入框按各自规则限长', (tester) async {
    final context = await host(tester);
    final result = showBatchPasswordDialog(context);
    await tester.pumpAndSettle();

    // 文件夹、文件各一个输入框：12 / 6 位上限，浮起标签写明用途
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields, hasLength(2));
    expect(fields[0].maxLength, 12);
    expect(fields[1].maxLength, 6);
    expect(find.text(testL10n.folderPassword), findsOneWidget);
    expect(find.text(testL10n.filePassword), findsOneWidget);

    // 两个都填合法密码：结果分别带回
    await tester.enterText(find.byType(TextField).at(0), 'abc123456789');
    await tester.enterText(find.byType(TextField).at(1), 'ab12');
    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    expect(await result, (
      enabled: true,
      filePwd: 'ab12',
      folderPwd: 'abc123456789',
    ));
  });

  testWidgets('批量密码弹窗：两个输入框分别给出错误；关闭开关表示清除', (tester) async {
    final context = await host(tester);
    final result = showBatchPasswordDialog(context, freeTier: true);
    await tester.pumpAndSettle();
    expect(find.text(testL10n.disablePasswordHint), findsOneWidget);

    // 只填 1 位文件夹密码、文件留空：两个框各自报错，弹窗保持
    await tester.enterText(find.byType(TextField).at(0), 'a');
    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byType(TextField).at(0))
          .decoration!
          .errorText,
      testL10n.pwdTooShort,
    );
    expect(
      tester
          .widget<TextField>(find.byType(TextField).at(1))
          .decoration!
          .errorText,
      testL10n.pwdTooShort,
    );
    expect(find.byIcon(app_icons.Icons.error), findsNWidgets(2));
    expect(find.byType(AlertDialog), findsOneWidget);

    // 关闭开关：两个输入框都禁用且清掉错误；确认后表示清除密码
    await tester.tap(find.byType(M3eSwitchTile));
    await tester.pumpAndSettle();
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.enabled, isFalse);
      expect(field.decoration!.errorText, isNull);
    }
    await tester.tap(find.text(testL10n.confirm));
    await tester.pumpAndSettle();
    expect(await result, (enabled: false, filePwd: '', folderPwd: ''));
  });
}
