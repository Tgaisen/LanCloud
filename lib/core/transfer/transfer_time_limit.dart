import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_log.dart';

typedef TransferTimeLimitClock = DateTime Function();

/// Android 15+ 的后台 `dataSync` 六小时额度守护。
///
/// 只在应用处于后台且存在传输任务时计时；回到前台会按系统语义重置额度并
/// 清理提醒。5 小时 30 分提醒一次，达到 6 小时时通知调用方安全中断任务。
class TransferTimeLimitMonitor {
  TransferTimeLimitMonitor({
    required this.isSupported,
    required this.showWarning,
    required this.clearWarning,
    required this.onLimitReached,
    TransferTimeLimitClock? clock,
    this.warningAfter = const Duration(hours: 5, minutes: 30),
    this.limitAfter = const Duration(hours: 6),
    this.tickInterval = const Duration(minutes: 1),
  }) : _clock = clock ?? DateTime.now;

  final Future<bool> Function() isSupported;
  final Future<void> Function() showWarning;
  final Future<void> Function() clearWarning;
  final void Function() onLimitReached;
  final TransferTimeLimitClock _clock;
  final Duration warningAfter;
  final Duration limitAfter;
  final Duration tickInterval;

  bool _initialized = false;
  bool _supported = false;
  bool _appInForeground = true;
  bool _dataSyncActive = false;
  bool _transferActive = false;
  bool _warningShown = false;
  bool _limitReached = false;
  bool _disposed = false;
  Duration _elapsed = Duration.zero;
  DateTime? _lastSample;
  Timer? _timer;

  @visibleForTesting
  bool get supported => _supported;

  @visibleForTesting
  Duration get elapsed => _elapsed;

  @visibleForTesting
  bool get warningShown => _warningShown;

  @visibleForTesting
  bool get limitReached => _limitReached;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    try {
      _supported = await isSupported();
    } catch (error, stack) {
      AppLog.instance.error('transfer_time_limit', error, stack);
      _supported = false;
    }
    if (_disposed) return;
    _syncTimer();
    _evaluate();
  }

  void setTransferActive(bool active) {
    if (_disposed || _transferActive == active) return;
    _sample();
    _transferActive = active;
    _evaluate();
  }

  /// 任意传输、收藏检测或备份占用 dataSync 服务时都累计系统额度。
  void setDataSyncActive(bool active) {
    if (_disposed || _dataSyncActive == active) return;
    _sample();
    _dataSyncActive = active;
    if (!active) {
      _lastSample = null;
    } else if (!_appInForeground) {
      _lastSample = _clock();
    }
    _syncTimer();
  }

  void setAppInForeground(bool foreground) {
    if (_disposed) return;
    if (foreground) {
      if (_appInForeground) return;
      _appInForeground = true;
      _timer?.cancel();
      _timer = null;
      _lastSample = null;
      _elapsed = Duration.zero;
      _limitReached = false;
      final hadWarning = _warningShown;
      _warningShown = false;
      if (hadWarning) unawaited(_clearWarningSafely());
      return;
    }
    if (!_appInForeground) return;
    _appInForeground = false;
    if (_dataSyncActive) _lastSample = _clock();
    _evaluate();
    _syncTimer();
  }

  @visibleForTesting
  void debugSample() => _sample();

  bool get _counting =>
      _initialized &&
      _supported &&
      !_appInForeground &&
      _dataSyncActive &&
      !_limitReached &&
      !_disposed;

  void _sample() {
    if (!_counting) return;
    final now = _clock();
    final last = _lastSample;
    if (last != null) {
      final delta = now.difference(last);
      if (!delta.isNegative && delta > Duration.zero) _elapsed += delta;
    }
    _lastSample = now;
    _evaluate();
  }

  void _evaluate() {
    if (_disposed ||
        !_initialized ||
        !_supported ||
        _appInForeground ||
        !_transferActive) {
      return;
    }
    if (!_warningShown && _elapsed >= warningAfter) {
      _warningShown = true;
      unawaited(_showWarningSafely());
    }
    if (!_limitReached && _elapsed >= limitAfter) {
      _limitReached = true;
      _timer?.cancel();
      _timer = null;
      try {
        onLimitReached();
      } catch (error, stack) {
        AppLog.instance.error('transfer_time_limit', error, stack);
      }
    }
  }

  void _syncTimer() {
    if (_counting) {
      _timer ??= Timer.periodic(tickInterval, (_) => _sample());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _showWarningSafely() async {
    try {
      await showWarning();
    } catch (error, stack) {
      AppLog.instance.error('transfer_time_limit', error, stack);
    }
  }

  Future<void> _clearWarningSafely() async {
    try {
      await clearWarning();
    } catch (error, stack) {
      AppLog.instance.error('transfer_time_limit', error, stack);
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
