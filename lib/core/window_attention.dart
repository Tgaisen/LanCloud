import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'platform_support.dart';

/// 平台窗口提醒能力的窄接口，便于在测试中记录闪烁请求。
abstract interface class WindowAttentionSink {
  void request();

  void stop();
}

/// Windows 任务栏提醒；其他平台保持无操作，由系统通知承担提醒。
final class SystemWindowAttention implements WindowAttentionSink {
  const SystemWindowAttention();

  static const String _windowClassName = 'FLUTTER_RUNNER_WIN32_WINDOW';
  static const int _flashCaption = 0x00000001;
  static const int _flashTray = 0x00000002;
  static const int _flashTimerNoForeground = 0x0000000C;

  @override
  void request() =>
      _flash(_flashCaption | _flashTray | _flashTimerNoForeground);

  @override
  void stop() => _flash(0);

  void _flash(int flags) {
    if (!PlatformSupport.isWindows) return;
    final className = calloc<Uint16>(_windowClassName.length + 1);
    final info = calloc<_FlashWindowInfo>();
    try {
      for (var i = 0; i < _windowClassName.length; i++) {
        className[i] = _windowClassName.codeUnitAt(i);
      }
      final window = FindWindow(PCWSTR(className.cast<Utf16>()), null).value;
      if (window.address == 0) return;
      info.ref
        ..cbSize = sizeOf<_FlashWindowInfo>()
        ..hwnd = window.cast<Void>()
        ..dwFlags = flags
        ..uCount = 0
        ..dwTimeout = 0;
      final flashWindowEx = DynamicLibrary.open('user32.dll')
          .lookupFunction<
            Int32 Function(Pointer<_FlashWindowInfo>),
            int Function(Pointer<_FlashWindowInfo>)
          >('FlashWindowEx');
      flashWindowEx(info);
    } catch (_) {
      // 闪烁只是辅助提醒，失败时不能影响确认弹窗和通知。
    } finally {
      calloc.free(info);
      calloc.free(className);
    }
  }
}

final class _FlashWindowInfo extends Struct {
  @Uint32()
  external int cbSize;

  external Pointer<Void> hwnd;

  @Uint32()
  external int dwFlags;

  @Uint32()
  external int uCount;

  @Uint32()
  external int dwTimeout;
}
