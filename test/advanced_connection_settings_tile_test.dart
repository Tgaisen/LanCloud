import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/transfer_connection_settings_state.dart';
import 'package:lancloud/core/user_agent_defaults.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/advanced_connection_settings_tile.dart';
import 'package:lancloud/ui/app_icons.dart' as app_icons;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<TransferConnectionSettingsState> _pump(
  WidgetTester tester,
  SettingsStore store,
  AdvancedConnectionSetting setting,
) async {
  final state = TransferConnectionSettingsState(store);
  final container = ProviderContainer(
    overrides: [
      transferConnectionSettingsStateProvider.overrideWithValue(state),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(body: AdvancedConnectionSettingsTile(setting: setting)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  setUp(() {
    LanzouClient.apiBase = 'https://pc.woozooo.com';
    LanzouClient.configureUserAgents(desktop: '', mobile: '');
    LanzouClient.uploadPath = 'html5up.php';
  });

  tearDown(() {
    LanzouClient.apiBase = 'https://pc.woozooo.com';
    LanzouClient.configureUserAgents(desktop: '', mobile: '');
    LanzouClient.uploadPath = 'html5up.php';
  });

  testWidgets('接口域名使用 Riverpod 状态，并同步客户端配置', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = await _pump(tester, store, AdvancedConnectionSetting.apiHost);

    await tester.tap(find.widgetWithText(ListTile, '网盘接口域名'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('up.woozooo.com'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.apiHost, 'up');
    expect(LanzouClient.apiBase, 'https://up.woozooo.com');
    expect(state.revision.value, 1);
    expect(find.text('up.woozooo.com'), findsOneWidget);
  });

  testWidgets('上传路径使用 Riverpod 状态，并同步客户端配置', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = await _pump(
      tester,
      store,
      AdvancedConnectionSetting.uploadPath,
    );

    await tester.tap(find.widgetWithText(ListTile, '上传接口路径'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('fileup.php'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.uploadPath, 'fileup.php');
    expect(LanzouClient.uploadPath, 'fileup.php');
    expect(state.revision.value, 1);
    expect(find.text('fileup.php'), findsOneWidget);
  });

  testWidgets('桌面与移动 User-Agent 支持保存和恢复默认，运行配置重启后生效', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = await _pump(
      tester,
      store,
      AdvancedConnectionSetting.userAgent,
    );

    final entry = find.widgetWithText(ListTile, '自定义 User-Agent');
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('desktop-user-agent-field')),
          )
          .controller!
          .text,
      kDefaultDesktopUserAgent,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('mobile-user-agent-field')),
          )
          .controller!
          .text,
      kDefaultMobileUserAgent,
    );
    expect(
      find.text(
        '仅影响应用发起的网盘接口、分享解析与下载请求。应用优先使用桌面 User-Agent，'
        '在部分场景会改用移动 User-Agent。设置后需重启应用生效，错误的 User-Agent '
        '可能导致登录、解析或下载失败',
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('desktop-user-agent-field')),
      'LanCloud-Desktop-Test',
    );
    await tester.enterText(
      find.byKey(const ValueKey('mobile-user-agent-field')),
      'LanCloud-Mobile-Test',
    );
    await tester.tap(find.text('保存'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.desktopUserAgent, 'LanCloud-Desktop-Test');
    expect(store.mobileUserAgent, 'LanCloud-Mobile-Test');
    expect(LanzouClient.desktopUserAgent, kDefaultDesktopUserAgent);
    expect(LanzouClient.mobileUserAgent, kDefaultMobileUserAgent);
    expect(state.revision.value, 1);

    await tester.tap(entry);
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.desktopUserAgent, isEmpty);
    expect(store.mobileUserAgent, isEmpty);
    expect(LanzouClient.desktopUserAgent, kDefaultDesktopUserAgent);
    expect(LanzouClient.mobileUserAgent, kDefaultMobileUserAgent);
    expect(state.revision.value, 2);
    expect(tester.widget<ListTile>(entry).subtitle, isNull);
  });

  testWidgets('两个 User-Agent 编辑框的错误态均显示右侧错误图标', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await _pump(tester, store, AdvancedConnectionSetting.userAgent);
    await tester.tap(find.widgetWithText(ListTile, '自定义 User-Agent'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('desktop-user-agent-field')),
      'bad\nagent',
    );
    await tester.enterText(
      find.byKey(const ValueKey('mobile-user-agent-field')),
      'bad\nmobile',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('User-Agent 不能包含换行或控制字符，且长度不能超过 1024'), findsNWidgets(2));
    expect(find.byIcon(app_icons.Icons.error), findsNWidgets(2));
    expect(store.desktopUserAgent, isEmpty);
  });
}
