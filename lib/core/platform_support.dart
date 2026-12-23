import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 平台能力判断。
///
/// 桌面端（Windows）没有 Android 的那套原生通道（前台服务、分享接收、
/// 系统保存面板等），各处的差异判断集中在这里，业务代码只问能力，
/// 不再到处散落 `Platform.isXXX`。
///
/// 统一用 [defaultTargetPlatform]：真机/真桌面按实际平台取值，
/// 而 `flutter test` 里固定为 Android（Flutter 的约定），
/// 现有测试的移动端行为不受影响。
class PlatformSupport {
  PlatformSupport._();

  /// 桌面端：Windows（当前唯一适配目标，顺带覆盖 macOS / Linux）。
  static bool get isDesktop => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux => true,
    _ => false,
  };

  static bool get isWindows => defaultTargetPlatform == TargetPlatform.windows;

  static bool get isLinux => defaultTargetPlatform == TargetPlatform.linux;

  /// Android：SAF（系统目录授权）等能力只有这里有。
  static bool get isAndroid => defaultTargetPlatform == TargetPlatform.android;

  /// 移动端：前台服务、分享接收、APK 安装等都只有这里才有。
  static bool get isMobile => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  /// 相机拍照入口（扫码里的「拍一张」）：只有移动端有。
  static bool get hasCameraCapture => isMobile;

  /// 设备支持的 ABI 列表（按系统给的优先级）；非 Android 或读取失败时为
  /// null。更新检测用它挑对应架构的安装包（见 UpdateService.downloadUrl）。
  static List<String>? _supportedAbis;
  static bool _supportedAbisLoaded = false;

  static int? _androidSdkInt;
  static bool _androidSdkIntLoaded = false;

  /// 读取 Android API level；用于 Android 15+ 的 dataSync 六小时限制等功能。
  /// 非 Android、通道不可用或旧测试环境返回 null。
  static Future<int?> loadAndroidSdkInt() async {
    if (_androidSdkIntLoaded) return _androidSdkInt;
    _androidSdkIntLoaded = true;
    if (!isAndroid) return null;
    try {
      final info = await const MethodChannel('lancloud/system')
          .invokeMapMethod<String, Object?>('deviceInfo');
      final value = info?['sdkInt'];
      _androidSdkInt = value is int
          ? value
          : value is num
          ? value.toInt()
          : null;
    } catch (_) {
      _androidSdkInt = null;
    }
    return _androidSdkInt;
  }

  /// 读取并缓存设备 ABI 列表（整个进程只读一次）。
  static Future<List<String>?> loadSupportedAbis() async {
    if (_supportedAbisLoaded) return _supportedAbis;
    _supportedAbisLoaded = true;
    if (!isAndroid) return null;
    try {
      final list = await const MethodChannel('lancloud/system')
          .invokeMethod<List<Object?>>('supportedAbis');
      _supportedAbis = list?.whereType<String>().toList(growable: false);
    } catch (_) {
      // 测试环境 / 通道不可用：保持 null，调用方退回 Release 页面
      _supportedAbis = null;
    }
    return _supportedAbis;
  }
}
