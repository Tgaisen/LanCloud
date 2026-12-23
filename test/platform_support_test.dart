import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/platform_support.dart';
import 'package:lancloud/ui/system_ui.dart';

void main() {
  test('平台语义 getter 应该显式映射 TargetPlatform', () {
    for (final (:name, :platform, :desktop, :windows, :android, :mobile) in [
      (
        name: 'Android',
        platform: TargetPlatform.android,
        desktop: false,
        windows: false,
        android: true,
        mobile: true,
      ),
      (
        name: 'Windows',
        platform: TargetPlatform.windows,
        desktop: true,
        windows: true,
        android: false,
        mobile: false,
      ),
      (
        name: 'iOS',
        platform: TargetPlatform.iOS,
        desktop: false,
        windows: false,
        android: false,
        mobile: true,
      ),
      (
        name: 'macOS',
        platform: TargetPlatform.macOS,
        desktop: true,
        windows: false,
        android: false,
        mobile: false,
      ),
      (
        name: 'Linux',
        platform: TargetPlatform.linux,
        desktop: true,
        windows: false,
        android: false,
        mobile: false,
      ),
      (
        name: 'Fuchsia',
        platform: TargetPlatform.fuchsia,
        desktop: false,
        windows: false,
        android: false,
        mobile: false,
      ),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      try {
        expect(PlatformSupport.isDesktop, desktop, reason: name);
        expect(PlatformSupport.isWindows, windows, reason: name);
        expect(PlatformSupport.isAndroid, android, reason: name);
        expect(PlatformSupport.isMobile, mobile, reason: name);

        // 退出应用：桌面端直接结束进程（Windows 无 SystemNavigator.pop
        // 处理），移动端 / 其它平台交给系统返回。
        var exitCode = -1;
        var systemPopped = false;
        exitApplication(
          exitProcess: (code) => exitCode = code,
          systemPop: () => systemPopped = true,
        );
        expect(exitCode, desktop ? 0 : -1, reason: '$name 退出方式');
        expect(systemPopped, !desktop, reason: '$name 退出方式');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });
}
