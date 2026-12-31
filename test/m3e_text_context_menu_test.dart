import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/m3e.dart';

import 'support/l10n_test_support.dart';

import 'package:material_ui/material_ui.dart' hide Icons;

List<String> _mockClipboard(
  WidgetTester tester, {
  String clipboardText = 'clipboard',
}) {
  final List<String> written = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (MethodCall call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          return <String, Object?>{'text': clipboardText};
        case 'Clipboard.hasStrings':
          return <String, Object?>{'value': true};
        case 'Clipboard.setData':
          final Map<Object?, Object?> arguments =
              call.arguments as Map<Object?, Object?>;
          written.add(arguments['text']! as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return written;
}

void _useDesktopSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 600);
  addTearDown(tester.view.reset);
}

Future<void> _rightClickAt(WidgetTester tester, Offset position) async {
  await tester.tapAt(
    position,
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _tapMenuAction(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
}

Future<void> _runOnPlatform(
  TargetPlatform platform,
  Future<void> Function() body,
) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  testWidgets('Windows TextField 右键打开 MD3E 菜单并执行本地化复制动作', (tester) async {
    await _runOnPlatform(TargetPlatform.windows, () async {
      _useDesktopSurface(tester);
      final List<String> clipboard = _mockClipboard(tester);
      final TextEditingController controller = TextEditingController(
        text: 'hello world',
      );
      final FocusNode focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await tester.pump(const Duration(milliseconds: 50));

      final Offset pointer =
          tester.getTopLeft(find.byType(TextField)) + const Offset(24, 24);
      await _rightClickAt(tester, pointer);

      final String copyLabel = MaterialLocalizations.of(
        tester.element(find.byType(TextField)),
      ).copyButtonLabel;
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsOneWidget);
      expect(find.byType(DesktopTextSelectionToolbar), findsNothing);
      expect(find.text(copyLabel), findsOneWidget);
      expect(focusNode.hasFocus, isTrue, reason: '菜单不能抢走文本框焦点，否则选区高亮会消失');
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .renderEditable
            .selectionColor,
        isNotNull,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('m3e-menu-card'))).topLeft,
        pointer,
      );

      await _tapMenuAction(tester, copyLabel);

      expect(clipboard, ['hello']);
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsNothing);
    });
  });

  testWidgets('Windows TextField 粘贴只替换当前选区或插入光标处', (tester) async {
    await _runOnPlatform(TargetPlatform.windows, () async {
      _useDesktopSurface(tester);
      _mockClipboard(tester, clipboardText: 'X');
      final TextEditingController controller = TextEditingController(
        text: 'hello world',
      );
      final FocusNode focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final Offset pointer =
          tester.getTopLeft(find.byType(TextField)) + const Offset(24, 24);
      final String pasteLabel = MaterialLocalizations.of(
        tester.element(find.byType(TextField)),
      ).pasteButtonLabel;

      await _rightClickAt(tester, pointer);
      expect(find.text(pasteLabel), findsOneWidget);
      await _tapMenuAction(tester, pasteLabel);

      expect(controller.text, 'X world');
      expect(controller.selection, const TextSelection.collapsed(offset: 1));
      expect(focusNode.hasFocus, isTrue);

      controller.selection = const TextSelection.collapsed(offset: 4);
      await tester.pump(const Duration(milliseconds: 50));
      await _rightClickAt(tester, pointer);
      expect(find.text(pasteLabel), findsOneWidget);
      await _tapMenuAction(tester, pasteLabel);

      expect(controller.text, 'X woXrld');
      expect(controller.selection, const TextSelection.collapsed(offset: 5));
      expect(focusNode.hasFocus, isTrue);
    });
  });

  testWidgets('Windows SelectableText 复用同一套 MD3E 菜单', (tester) async {
    await _runOnPlatform(TargetPlatform.windows, () async {
      _useDesktopSurface(tester);
      final List<String> clipboard = _mockClipboard(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SelectableText(
                'selectable content',
                contextMenuBuilder: m3eEditableTextContextMenuBuilder,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(SelectableText));
      await tester.pump();
      final EditableTextState editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      editable.selectAll(SelectionChangedCause.keyboard);
      await tester.pump(const Duration(milliseconds: 50));

      final Offset pointer = tester.getCenter(find.byType(SelectableText));
      await _rightClickAt(tester, pointer);

      final String copyLabel = MaterialLocalizations.of(
        tester.element(find.byType(SelectableText)),
      ).copyButtonLabel;
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsOneWidget);
      expect(find.text(copyLabel), findsOneWidget);

      await _tapMenuAction(tester, copyLabel);

      expect(clipboard, ['selectable content']);
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsNothing);
    });
  });

  testWidgets('Windows SelectionArea 使用 MD3E 菜单并可全选后复制', (tester) async {
    await _runOnPlatform(TargetPlatform.windows, () async {
      _useDesktopSurface(tester);
      final List<String> clipboard = _mockClipboard(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SelectionArea(
                contextMenuBuilder: m3eSelectableRegionContextMenuBuilder,
                child: const Text('alpha beta'),
              ),
            ),
          ),
        ),
      );

      final Offset pointer = tester.getCenter(find.text('alpha beta'));
      await _rightClickAt(tester, pointer);

      final BuildContext context = tester.element(find.byType(SelectionArea));
      final MaterialLocalizations localizations = MaterialLocalizations.of(
        context,
      );
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsOneWidget);
      expect(find.text(localizations.selectAllButtonLabel), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('m3e-menu-card'))).topLeft,
        pointer,
      );

      await _tapMenuAction(tester, localizations.selectAllButtonLabel);
      await _rightClickAt(tester, pointer);
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsOneWidget);
      expect(find.text(localizations.copyButtonLabel), findsOneWidget);

      await _tapMenuAction(tester, localizations.copyButtonLabel);
      expect(clipboard, ['alpha beta']);
    });
  });

  testWidgets('Android 保持 Flutter 默认文本菜单', (tester) async {
    await _runOnPlatform(TargetPlatform.android, () async {
      _useDesktopSurface(tester);
      _mockClipboard(tester);
      final TextEditingController controller = TextEditingController(
        text: 'mobile text',
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: TextField(
                controller: controller,
                contextMenuBuilder: m3eEditableTextContextMenuBuilder,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 6,
      );
      await tester.pump(const Duration(milliseconds: 50));

      await _rightClickAt(tester, tester.getCenter(find.byType(TextField)));

      expect(find.byKey(const ValueKey('m3e-menu-card')), findsNothing);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
    });
  });

  testWidgets('打开 MD3E 文本菜单后文本变化或点外部都会收起菜单', (tester) async {
    await _runOnPlatform(TargetPlatform.windows, () async {
      _useDesktopSurface(tester);
      _mockClipboard(tester);
      final TextEditingController controller = TextEditingController(
        text: 'hello world',
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: TextField(
                  controller: controller,
                  contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await tester.pump(const Duration(milliseconds: 50));
      final Offset pointer =
          tester.getTopLeft(find.byType(TextField)) + const Offset(24, 24);

      await _rightClickAt(tester, pointer);
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsOneWidget);

      controller.text = 'changed';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        find.byKey(const ValueKey('m3e-menu-card')),
        findsNothing,
        reason: '文本变化触发 Flutter 收起工具栏时，MD3E 菜单也要一起关闭',
      );

      controller.text = 'open again';
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 4,
      );
      await tester.pump(const Duration(milliseconds: 50));
      await _rightClickAt(tester, pointer);
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsOneWidget);

      await tester.tapAt(const Offset(8, 8));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('m3e-menu-card')), findsNothing);
    });
  });

  testWidgets('菜单项没有可靠图标时只显示文案并收起行首图标位', (tester) async {
    await _runOnPlatform(TargetPlatform.windows, () async {
      _useDesktopSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () => showM3eMenu<String>(
                  context: context,
                  anchor: const Rect.fromLTWH(100, 100, 48, 48),
                  items: const [
                    M3eMenuItem<String>(
                      value: 'custom',
                      label: '自定义操作',
                      icon: null,
                    ),
                  ],
                ),
                child: Text(testL10n.open),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text(testL10n.open));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      final Finder row = find.widgetWithText(M3eMenuRow, '自定义操作');
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(Icon)),
        findsNothing,
      );
    });
  });
}
