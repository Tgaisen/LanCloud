import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/m3e.dart';
// 应用用的是自己的 Symbols 图标集，和框架的 Icons 同名，按应用代码的习惯隐藏后者
import 'package:material_ui/material_ui.dart' hide Icons;

import 'support/drive_property_test_support.dart';

import 'support/l10n_test_support.dart';

void main() {
  testWidgets('文件属性弹窗：快捷操作与详情分层，低频操作收进更多菜单', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);

    // 一行 5 个纯图标按钮：下载 / 复制链接 / 二维码 / 收藏 / 更多操作
    expect(sheetToggleButtons(), findsNWidgets(5));
    for (final tooltip in [
      testL10n.download,
      testL10n.copyLink,
      testL10n.showQr,
      testL10n.addFavorite,
      testL10n.moreActions,
    ]) {
      expect(toggleButton(tester, tooltip), isNotNull, reason: tooltip);
    }

    // 详细信息按「标签在上、值在下」集中为一个列表组。
    expect(sheetText(testL10n.propertyType), findsOneWidget);
    expect(sheetText(testL10n.propertyFileType('ZIP')), findsOneWidget);
    expect(sheetText(testL10n.propertySize), findsOneWidget);
    expect(sheetText('1.0 MB'), findsOneWidget);
    expect(sheetText(testL10n.propertyTime), findsOneWidget);
    expect(sheetText('3 天前'), findsOneWidget);
    expect(sheetText(testL10n.propertyDownloadCount), findsOneWidget);
    expect(sheetText('3'), findsOneWidget);
    expect(sheetText(testL10n.shareLink), findsOneWidget);
    expect(sheetText(FakeDriveClient.fileUrl), findsOneWidget);
    expect(sheetText(testL10n.accessPassword), findsOneWidget);
    expect(sheetText('abcd'), findsOneWidget);
    expect(sheetText(testL10n.propertyPasswordEnabled), findsNothing);
    expect(
      tester.getTopLeft(sheetText(testL10n.shareLink)).dy,
      lessThan(tester.getTopLeft(sheetText(testL10n.accessPassword)).dy),
    );

    // 低频动作不再直接铺在属性页里。
    expect(sheetText(testL10n.rename), findsNothing);
    expect(sheetText(testL10n.editDesc), findsNothing);
    expect(sheetText(testL10n.move), findsNothing);
    expect(sheetText(testL10n.delete), findsNothing);
    // 「打开链接」入口已删（提示条里的复制链接等照旧）
    expect(sheetText(testL10n.openLink), findsNothing);

    // 更多菜单复用条目菜单，但去掉快捷按钮里已有的动作和“属性”自身。
    await openPropertyMore(tester);
    final moreOrder = [
      testL10n.accessPassword,
      testL10n.move,
      testL10n.rename,
      testL10n.editDesc,
      testL10n.delete,
    ];
    expect(find.byType(M3eMenuRow), findsNWidgets(moreOrder.length));
    for (final label in moreOrder) {
      expect(menuRowText(label), findsOneWidget, reason: label);
    }
    expect(menuRowText(testL10n.properties), findsNothing);
    expect(menuRowText(testL10n.download), findsNothing);
    expect(menuRowText(testL10n.copyLink), findsNothing);
  });

  testWidgets('文件属性弹窗：移动取消保留弹窗，确认成功后再关闭', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);

    await openPropertyMore(tester);
    await tester.tap(menuRowText(testL10n.move));
    await settleSheet(tester);
    expect(find.text(testL10n.chooseTargetFolder), findsOneWidget);
    expect(find.byType(M3EBottomSheet), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(testL10n.cancel),
      ),
    );
    await settleSheet(tester);
    expect(find.byType(M3EBottomSheet), findsOneWidget);
    expect(client.movedFiles, isEmpty);

    await openPropertyMore(tester);
    await tester.tap(menuRowText(testL10n.move));
    await settleSheet(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final moveHere = find.widgetWithText(FilledButton, testL10n.moveHere);
    expect(tester.widget<FilledButton>(moveHere).onPressed, isNotNull);
    await tester.tap(moveHere);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(client.movedFiles, [(id: 'f1', folderId: '-1')]);
    expect(find.byType(M3EBottomSheet), findsNothing);
  });

  testWidgets('文件属性弹窗：删除取消保留弹窗，确认成功后再关闭', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);

    await openPropertyMore(tester);
    await tester.tap(menuRowText(testL10n.delete));
    await settleSheet(tester);
    expect(find.text(testL10n.deleteConfirmTitle), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(testL10n.cancel),
      ),
    );
    await settleSheet(tester);
    expect(find.byType(M3EBottomSheet), findsOneWidget);
    expect(client.deletedItems, isEmpty);

    await openPropertyMore(tester);
    await tester.tap(menuRowText(testL10n.delete));
    await settleSheet(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(testL10n.delete),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(client.deletedItems, [(id: 'f1', isFile: true)]);
    expect(find.byType(M3EBottomSheet), findsNothing);
  });

  testWidgets('文件属性弹窗：复制链接弹出 MD3E 菜单（分享链接 / 下载直链）', (tester) async {
    final clipboard = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') clipboard.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);
    await tester.tap(sheetTooltip(testL10n.copyLink));
    await settleSheet(tester);
    // 菜单是弹簧展开的：等它长出来再断言（真机上就是一两帧的事）
    await tester.pumpAndSettle();

    // 菜单是贴在被点那一段下面的弹出菜单：属性弹窗还在，菜单浮在它上面
    expect(sheetToggleButtons(), findsNWidgets(5));
    expect(find.byType(M3eMenuRow), findsNWidgets(2));
    expect(find.text(testL10n.copyShareLink), findsOneWidget);
    expect(find.text(testL10n.copyDirectLink), findsOneWidget);

    // 菜单左缘跟着被点的那一段（而不是整个按钮组），并且贴着它的下边缘
    final Rect button = tester.getRect(sheetTooltip(testL10n.copyLink));
    final Rect item = tester.getRect(find.byType(M3eMenuRow).first);
    expect(
      (item.left - button.left).abs(),
      lessThan(24),
      reason: '菜单左缘要对准被点的那一段',
    );
    expect(item.top, greaterThan(button.bottom), reason: '菜单要贴在那一段下方');

    await tester.tap(find.text(testL10n.copyDirectLink));
    await settleSheet(tester);
    expect(clipboard, hasLength(1));
    expect(
      '${(clipboard.single.arguments as Map)['text']}',
      'https://cdn.example/a.zip',
    );
  });

  testWidgets('文件属性弹窗：收藏态没加载出来前，收藏按钮置灰', (tester) async {
    final client = GatedDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);

    // 分享信息（收藏判定要用它的链接）还没回来：收藏按钮不可点，
    // 否则会在状态未知时点出「重复收藏 / 错误取消收藏」
    expect(toggleButton(tester, testL10n.addFavorite).enabled, isFalse);
    // 下载 / 复制链接 / 二维码都复用这份分享信息，等它回来再放开
    expect(toggleButton(tester, testL10n.download).enabled, isFalse);
    expect(toggleButton(tester, testL10n.copyLink).enabled, isFalse);
    expect(toggleButton(tester, testL10n.showQr).enabled, isFalse);
    // 更多菜单使用列表里的数据，不依赖这次分享请求。
    expect(toggleButton(tester, testL10n.moreActions).enabled, isTrue);
  });

  testWidgets('文件属性弹窗：下载 / 复制链接 / 二维码复用弹窗取回的分享信息', (tester) async {
    final client = FakeDriveClient();
    final app = FakeDriveApp(client);
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);
    // 打开弹窗时取过一次（收藏判定）
    expect(client.shareFileCalls, 1);

    // 弹菜单、选「复制分享链接」都不再请求分享信息
    await tester.tap(sheetTooltip(testL10n.copyLink));
    await tester.pumpAndSettle();
    expect(client.shareFileCalls, 1);
    await tester.tap(find.text(testL10n.copyShareLink));
    await settleSheet(tester);
    expect(client.shareFileCalls, 1);
    // 复制完属性弹窗还在（反馈走浮在最上层的轻提示）
    expect(sheetToggleButtons(), findsNWidgets(5));
  });

  testWidgets('文件属性弹窗：收藏就地切换，不关弹窗', (tester) async {
    final app = FakeDriveApp(FakeDriveClient());
    await pumpDrive(tester, app);

    await tester.tap(find.text('a.zip'));
    await settleSheet(tester);
    await tester.tap(find.byTooltip(testL10n.addFavorite));
    await settleSheet(tester);

    // 测试环境没有 sqflite：收藏会失败并回滚，但弹窗必须还在
    expect(sheetToggleButtons(), findsNWidgets(5));
    expect(toggleButton(tester, testL10n.addFavorite).checked, isFalse);
  });
}
