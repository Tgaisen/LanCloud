import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/folder_colors.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/app_localizations_zh.dart';
import 'package:lancloud/ui/app_icons.dart';
import 'package:lancloud/ui/folder_color_picker.dart';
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
    expect(find.text('选择颜色'), findsOneWidget);
    for (final preset in [null, ...FolderColorPreset.values]) {
      expect(
        find.byKey(ValueKey('folder-color-${preset?.id ?? 'theme'}')),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('folder-color-theme')),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('folder-color-red')));
    await tester.pumpAndSettle();
    expect(result?.preset, FolderColorPreset.red);
    expect(find.text('选择颜色'), findsNothing);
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
    expect(folderSemanticsLabel(l10n, null), '文件夹');
    expect(folderSemanticsLabel(l10n, FolderColorPreset.green), '文件夹的颜色为绿色');
    final labels = {
      for (final preset in FolderColorPreset.values)
        folderSemanticsLabel(l10n, preset),
    };
    expect(labels.length, FolderColorPreset.values.length);
    expect(labels.every((label) => label.startsWith('文件夹的颜色为')), isTrue);
  });
}
