import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/folder_colors.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/app_localizations_zh.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/folder_color_picker.dart';

import 'support/l10n_test_support.dart';

import 'package:material_ui/material_ui.dart' hide Icons;

void main() {
  testWidgets('颜色面板包含主题与 23 个固定色，选择后返回类型化结果', (tester) async {
    FolderColorSelection? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showFolderColorPicker(context);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text(testL10n.folderColorPickerTitle), findsOneWidget);
    for (final preset in [null, ...FolderColorPreset.values]) {
      expect(
        find.byKey(ValueKey('folder-color-${preset?.id ?? 'theme'}')),
        findsOneWidget,
      );
    }

    final red = find.byKey(const ValueKey('folder-color-red'));
    final inkFinder = find.descendant(
      of: red,
      matching: find.byType(InkResponse),
    );
    Material material() => tester.widget<Material>(
      find.descendant(of: red, matching: find.byType(Material)).first,
    );
    double radius() {
      final shape = material().shape! as RoundedRectangleBorder;
      return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x;
    }

    // 与路径栏排序按钮同为 48dp 触控目标、40dp 容器；波纹跟随容器形状裁剪。
    expect(tester.getSize(red), const Size(48, 48));
    expect(tester.getSize(inkFinder), const Size(40, 40));
    expect(material().clipBehavior, Clip.antiAlias);
    final ink = tester.widget<InkResponse>(inkFinder);
    expect(ink.containedInkWell, isTrue);
    expect(ink.customBorder, material().shape);
    expect(radius(), 20);

    // 每行按钮在内容区内水平居中，左右留白对称。
    final grid = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(Wrap),
    );
    expect(grid, findsOneWidget);
    final gridRect = tester.getRect(grid);
    final firstRect = tester.getRect(
      find.byKey(const ValueKey('folder-color-theme')),
    );
    final rowEndRect = tester.getRect(
      find.byKey(const ValueKey('folder-color-yellow')),
    );
    expect(
      firstRect.left - gridRect.left,
      moreOrLessEquals(gridRect.right - rowEndRect.right, epsilon: 0.01),
    );

    // 按住时圆形按钮按 MD3E 规则形变到 8dp 圆角，取消后弹回正圆。
    final gesture = await tester.press(red);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 120));
    expect(radius(), lessThan(20));
    final pressedShape = tester.widget<InkResponse>(inkFinder).customBorder!;
    final pressedBorder = pressedShape as RoundedRectangleBorder;
    expect(
      pressedBorder.borderRadius.resolve(TextDirection.ltr).topLeft.x,
      radius(),
    );
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(radius(), moreOrLessEquals(20, epsilon: 0.5));

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('folder-color-theme')),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    await tester.tap(red);
    await tester.pumpAndSettle();
    expect(result?.preset, FolderColorPreset.red);
    expect(find.text(testL10n.folderColorPickerTitle), findsNothing);
  });

  testWidgets('当前使用固定色时显示对勾，选择跟随主题返回非空结果', (tester) async {
    FolderColorSelection? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showFolderColorPicker(
                context,
                selected: FolderColorPreset.blue,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('folder-color-blue')),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('folder-color-theme')),
        matching: find.byIcon(Icons.check),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('folder-color-theme')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result?.preset, isNull);
  });

  test('颜色标识稳定解析，未知标识回退跟随主题', () {
    expect(FolderColorPreset.fromId('red'), FolderColorPreset.red);
    expect(FolderColorPreset.fromId('future_color'), isNull);
    expect(FolderColorPreset.fromId(null), isNull);
  });

  test('文件夹读屏说明复用颜色名，未手动设置颜色时不读颜色', () {
    final l10n = AppLocalizationsZh();
    expect(folderSemanticsLabel(l10n, null), l10n.folder);
    expect(
      folderSemanticsLabel(l10n, FolderColorPreset.green),
      l10n.folderWithColor(l10n.folderColorGreen),
    );
    final labels = {
      for (final preset in FolderColorPreset.values)
        folderSemanticsLabel(l10n, preset),
    };
    expect(labels.length, FolderColorPreset.values.length);
    expect(
      labels.every((label) => label.startsWith(l10n.folderWithColor(''))),
      isTrue,
    );
  });
}
