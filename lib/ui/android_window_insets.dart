import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/platform_support.dart';

const MethodChannel _systemChannel = MethodChannel('lancloud/system');

/// 修正 Android 桌面窗口中被重复计算的顶部系统栏高度。
///
/// Android 15 起，Flutter 引擎会把 `captionBar`（自由窗口顶部的系统标题栏）
/// 并入 `MediaQuery.padding.top`。在 Android 17 桌面窗口模式下，系统又已经让
/// Activity 的内容视图从标题栏下方开始，因此同一段高度会同时体现在内容视图
/// 的位置和 Flutter 的顶部安全区里。这里把原生侧确认“已经由内容视图让开”的
/// 像素从顶部 padding / viewPadding 中扣除，并随窗口模式、尺寸和 insets 变化刷新。
///
/// 普通全屏、左右分屏下 FlutterView 的顶部不在窗口 inset 内，原生侧返回 0，
/// 因而仍使用 Flutter 上报的真实系统安全区。
class AndroidWindowInsetNormalizer extends StatefulWidget {
  const AndroidWindowInsetNormalizer({super.key, required this.child});

  final Widget child;

  @override
  State<AndroidWindowInsetNormalizer> createState() =>
      _AndroidWindowInsetNormalizerState();
}

class _AndroidWindowInsetNormalizerState
    extends State<AndroidWindowInsetNormalizer>
    with WidgetsBindingObserver {
  int _consumedTopInsetPx = 0;
  bool _refreshing = false;
  bool _refreshAgain = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshConsumedTopInset());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    unawaited(_refreshConsumedTopInset());
  }

  Future<void> _refreshConsumedTopInset() async {
    if (!PlatformSupport.isAndroid) return;
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshAgain = false;
        var next = 0;
        try {
          next =
              await _systemChannel.invokeMethod<int>(
                'consumedWindowTopInsetPx',
              ) ??
              0;
        } on MissingPluginException {
          next = 0;
        } on PlatformException {
          next = 0;
        }
        if (!mounted) return;
        if (next < 0) next = 0;
        if (next != _consumedTopInsetPx) {
          setState(() => _consumedTopInsetPx = next);
        }
      } while (_refreshAgain);
    } finally {
      _refreshing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final consumed = PlatformSupport.isAndroid
        ? math.min(
            _consumedTopInsetPx / media.devicePixelRatio,
            media.viewPadding.top,
          )
        : 0.0;
    final adjusted = consumed <= 0
        ? media
        : media.copyWith(
            padding: media.padding.copyWith(
              top: math.max(0, media.padding.top - consumed),
            ),
            viewPadding: media.viewPadding.copyWith(
              top: math.max(0, media.viewPadding.top - consumed),
            ),
          );
    return MediaQuery(data: adjusted, child: widget.child);
  }
}
