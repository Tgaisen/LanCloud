import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/dynamic_color_support.dart';
import 'package:lancloud/core/theme_settings_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _fakeSchemes = DynamicColorSchemes(
  light: const ColorScheme.light(primary: Color(0xFF112233)),
  dark: const ColorScheme.dark(primary: Color(0xFF445566)),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('设备支持且用户没选过：启动准备自动开启并拿到首帧色板', () async {
    final settings = SettingsStore();
    await settings.load();
    var loadCount = 0;
    final state = ThemeSettingsState(
      settings,
      dynamicColorLoader: ({bool refresh = false}) async {
        loadCount += 1;
        return _fakeSchemes;
      },
    );

    await state.prepareDynamicColorForStartup();

    expect(settings.dynamicColor, isTrue);
    expect(settings.dynamicColorChosen, isTrue);
    expect(loadCount, 1);
    expect(state.dynamicColorSchemeFor(Brightness.light), _fakeSchemes.light);
    expect(state.dynamicColorSchemeFor(Brightness.dark), _fakeSchemes.dark);
  });

  test('设备不支持动态取色：保持关闭并从手动 seed 回退', () async {
    final settings = SettingsStore();
    await settings.load();
    final state = ThemeSettingsState(
      settings,
      dynamicColorLoader: ({bool refresh = false}) async => null,
    );

    await state.prepareDynamicColorForStartup();

    expect(settings.dynamicColor, isFalse);
    expect(settings.dynamicColorChosen, isFalse);
    expect(state.dynamicColorSchemeFor(Brightness.light), isNull);
  });

  test('用户手动关掉后：不再自动开启，固定色不阻塞首帧', () async {
    SharedPreferences.setMockInitialValues({
      'dynamic_color': false,
      'dynamic_color_chosen': true,
    });
    final settings = SettingsStore();
    await settings.load();
    final pending = Completer<DynamicColorSchemes?>();
    final state = ThemeSettingsState(
      settings,
      dynamicColorLoader: ({bool refresh = false}) => pending.future,
    );

    await state.prepareDynamicColorForStartup().timeout(
      const Duration(milliseconds: 50),
    );

    expect(settings.dynamicColor, isFalse);
    expect(state.revision.value, 0);
    pending.complete(_fakeSchemes);
    await Future<void>.delayed(Duration.zero);
  });

  test('已选择跟随系统：启动等待后台预热结果，首帧直接可用', () async {
    SharedPreferences.setMockInitialValues({
      'dynamic_color': true,
      'dynamic_color_chosen': true,
      'theme_seed': 0xFF2E6BE6,
    });
    final settings = SettingsStore();
    await settings.load();
    final pending = Completer<DynamicColorSchemes?>();
    var loadCount = 0;
    final state = ThemeSettingsState(
      settings,
      dynamicColorLoader: ({bool refresh = false}) {
        loadCount += 1;
        return pending.future;
      },
    );

    final warmUp = state.warmUpDynamicColor();
    var prepared = false;
    final prepare = state.prepareDynamicColorForStartup().then((_) {
      prepared = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(prepared, isFalse);
    expect(loadCount, 1);

    pending.complete(_fakeSchemes);
    await Future.wait([warmUp, prepare]);
    expect(prepared, isTrue);
    expect(state.dynamicColorSchemeFor(Brightness.light), _fakeSchemes.light);
    expect(loadCount, 1);
  });
}
