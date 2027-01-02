import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/user_agent_defaults.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('旧版单个自定义 UA 迁移到桌面 UA，移动 UA 保持内置默认', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'user_agent': 'Legacy-Agent',
    });
    final store = SettingsStore();

    await store.load();

    expect(store.desktopUserAgent, 'Legacy-Agent');
    expect(store.mobileUserAgent, isEmpty);
    expect(store.effectiveMobileUserAgent, kDefaultMobileUserAgent);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('desktop_user_agent'), 'Legacy-Agent');
    expect(prefs.getString('user_agent'), isNull);
  });

  test('两个 UA 覆盖值可持久化进备份并按原值恢复', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();

    await store.setUserAgents(desktop: 'Desktop-Agent', mobile: 'Mobile-Agent');
    final reloaded = SettingsStore();
    await reloaded.load();
    expect(reloaded.desktopUserAgent, 'Desktop-Agent');
    expect(reloaded.mobileUserAgent, 'Mobile-Agent');

    final backup = reloaded.toJson();
    expect(backup['desktop_user_agent'], 'Desktop-Agent');
    expect(backup['mobile_user_agent'], 'Mobile-Agent');
    expect(backup.containsKey('user_agent'), isFalse);

    final restored = SettingsStore();
    await restored.load();
    await restored.applyJson(backup);
    expect(restored.desktopUserAgent, 'Desktop-Agent');
    expect(restored.mobileUserAgent, 'Mobile-Agent');
    expect(restored.effectiveDesktopUserAgent, 'Desktop-Agent');
    expect(restored.effectiveMobileUserAgent, 'Mobile-Agent');
  });

  test('恢复旧备份时迁移单个 UA 并清除当前移动覆盖值', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'desktop_user_agent': 'Current-Desktop',
      'mobile_user_agent': 'Current-Mobile',
    });
    final store = SettingsStore();
    await store.load();

    await store.applyJson(<String, Object?>{'user_agent': 'Legacy-Agent'});

    expect(store.desktopUserAgent, 'Legacy-Agent');
    expect(store.mobileUserAgent, isEmpty);
    expect(store.effectiveMobileUserAgent, kDefaultMobileUserAgent);
  });

  test('与内置值相同的文本归一化为默认，不钉死旧内置 UA', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    await store.load();

    await store.setUserAgents(
      desktop: kDefaultDesktopUserAgent,
      mobile: kDefaultMobileUserAgent,
    );

    expect(store.desktopUserAgent, isEmpty);
    expect(store.mobileUserAgent, isEmpty);
  });

  test('启动应用运行时 UA 后，桌面与移动角色分别保存配置值', () {
    addTearDown(
      () => LanzouClient.configureUserAgents(desktop: '', mobile: ''),
    );

    LanzouClient.configureUserAgents(
      desktop: 'Desktop-Runtime-UA',
      mobile: 'Mobile-Runtime-UA',
    );

    expect(LanzouClient.desktopUserAgent, 'Desktop-Runtime-UA');
    expect(LanzouClient.mobileUserAgent, 'Mobile-Runtime-UA');
  });
}
