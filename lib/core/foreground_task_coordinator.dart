import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_log.dart';
import 'platform_capabilities.dart';

enum ForegroundTaskReason { transfers, favoriteCheck, webdavBackup }

abstract interface class ForegroundTaskBackend {
  Future<void> start({required String title, required String text});

  Future<void> update({required String title, required String text});

  Future<void> stop();

  Future<bool> isRunning();
}

abstract interface class ForegroundTaskPlatform {
  Future<void> start({required String title, required String text});

  Future<void> update({required String title, required String text});

  Future<void> stop();

  Future<bool> isRunning();
}

final class _FlutterForegroundTaskPlatform implements ForegroundTaskPlatform {
  const _FlutterForegroundTaskPlatform();

  @override
  Future<void> start({required String title, required String text}) async {
    final result = await FlutterForegroundTask.startService(
      serviceId: 1000,
      serviceTypes: const [ForegroundServiceTypes.dataSync],
      notificationTitle: title,
      notificationText: text,
    );
    _throwIfFailed(result);
  }

  @override
  Future<void> update({required String title, required String text}) async {
    final result = await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
    _throwIfFailed(result);
  }

  @override
  Future<void> stop() async {
    final result = await FlutterForegroundTask.stopService();
    _throwIfFailed(result);
  }

  @override
  Future<bool> isRunning() => FlutterForegroundTask.isRunningService;

  void _throwIfFailed(ServiceRequestResult result) {
    if (result is ServiceRequestFailure) throw result.error;
  }
}

class FlutterForegroundTaskBackend implements ForegroundTaskBackend {
  FlutterForegroundTaskBackend({
    PlatformCapabilities? capabilities,
    ForegroundTaskPlatform? platform,
  }) : _capabilities = capabilities ?? PlatformCapabilities.current,
       _platform = platform ?? const _FlutterForegroundTaskPlatform();

  final PlatformCapabilities _capabilities;
  final ForegroundTaskPlatform _platform;

  @override
  Future<void> start({required String title, required String text}) async {
    if (!_capabilities.supportsForegroundTask) return;
    await _platform.start(title: title, text: text);
  }

  @override
  Future<void> update({required String title, required String text}) async {
    if (!_capabilities.supportsForegroundTask) return;
    await _platform.update(title: title, text: text);
  }

  @override
  Future<void> stop() async {
    if (!_capabilities.supportsForegroundTask) return;
    await _platform.stop();
  }

  @override
  Future<bool> isRunning() async {
    if (!_capabilities.supportsForegroundTask) return false;
    return _platform.isRunning();
  }
}

/// 传输、收藏检测和 WebDAV 备份共享的唯一前台服务。
///
/// 每个功能只持有自己的 reason；只有所有 reason 都释放后才停止服务，避免
/// 收藏检测结束时误停仍在运行的传输保活。
class ForegroundTaskCoordinator {
  ForegroundTaskCoordinator(this._backend, {this.watchdogInterval});

  static final ForegroundTaskCoordinator instance = ForegroundTaskCoordinator(
    FlutterForegroundTaskBackend(),
  );

  final ForegroundTaskBackend _backend;
  Duration? watchdogInterval;
  final Map<ForegroundTaskReason, ({String title, String text})> _active = {};
  final Set<void Function(bool active)> _activityListeners = {};
  bool _serviceRunning = false;
  bool _syncing = false;
  bool _syncRequested = false;
  bool _verifyRequested = false;
  bool _appInForeground = true;
  ({String title, String text})? _shownDetails;
  Future<void>? _drainFuture;
  Timer? _watchdog;

  @visibleForTesting
  Set<ForegroundTaskReason> get activeReasons => _active.keys.toSet();

  bool get hasActiveReasons => _active.isNotEmpty;

  @visibleForTesting
  bool get running => _serviceRunning;

  /// 等待已排队的启动、更新和停止操作全部完成；测试用来断言真实调用顺序。
  @visibleForTesting
  Future<void> get idle => _drainFuture ?? Future<void>.value();

  /// 监听是否任意任务占用 dataSync 前台服务；传输六小时守护按共享额度计时。
  void addActivityListener(void Function(bool active) listener) {
    _activityListeners.add(listener);
  }

  void removeActivityListener(void Function(bool active) listener) {
    _activityListeners.remove(listener);
  }

  /// 生产入口启用存活巡检；测试默认不创建周期定时器。
  void enableWatchdog([Duration interval = const Duration(seconds: 30)]) {
    watchdogInterval = interval;
    _syncWatchdog(_active.isNotEmpty);
  }

  /// 同步应用前后台；Android 12+ 禁止从后台启动 FGS，后台巡检只诊断，
  /// 回到前台后才允许重新启动服务。这里不会因退后台而主动停止服务。
  void setAppInForeground(bool foreground) {
    if (_appInForeground == foreground) return;
    _appInForeground = foreground;
    if (foreground && _active.isNotEmpty) {
      _verifyRequested = true;
      _scheduleSync();
    }
  }

  void acquire(
    ForegroundTaskReason reason, {
    required String title,
    required String text,
  }) {
    _active[reason] = (title: title, text: text);
    _scheduleSync();
  }

  void update(
    ForegroundTaskReason reason, {
    required String title,
    required String text,
  }) {
    if (!_active.containsKey(reason)) return;
    _active[reason] = (title: title, text: text);
    _scheduleSync();
  }

  void release(ForegroundTaskReason reason) {
    if (_active.remove(reason) == null) return;
    _scheduleSync();
  }

  ({String title, String text})? get _desiredDetails => _active.isEmpty
      ? null
      : _active[ForegroundTaskReason.transfers] ??
            _active[ForegroundTaskReason.favoriteCheck] ??
            _active[ForegroundTaskReason.webdavBackup]!;

  /// 所有平台调用串行执行；连续 acquire/update/release 会合并为最终状态。
  void _scheduleSync() {
    final active = _active.isNotEmpty;
    _syncWatchdog(active);
    for (final listener in List<void Function(bool)>.of(_activityListeners)) {
      listener(active);
    }
    if (_syncing) {
      _syncRequested = true;
      return;
    }
    _syncing = true;
    _syncRequested = false;
    final future = _drain();
    _drainFuture = future;
    unawaited(future);
  }

  void _syncWatchdog(bool active) {
    final interval = watchdogInterval;
    if (!active || interval == null) {
      _watchdog?.cancel();
      _watchdog = null;
      return;
    }
    _watchdog ??= Timer.periodic(interval, (_) {
      if (_active.isNotEmpty) unawaited(verifyRunning());
    });
  }

  Future<void> _drain() async {
    try {
      do {
        _syncRequested = false;
        if (_verifyRequested) {
          _verifyRequested = false;
          await _verifyActualState();
        }
        await _reconcile();
      } while (_syncRequested || _verifyRequested);
    } finally {
      _syncing = false;
      _drainFuture = null;
      if (_syncRequested) _scheduleSync();
    }
  }

  /// 主动巡检前台服务是否仍存活；OEM 清理通知后用于重建服务与通知。
  Future<void> verifyRunning() {
    if (_active.isEmpty) return Future<void>.value();
    _verifyRequested = true;
    if (!_syncing) _scheduleSync();
    return _drainFuture ?? Future<void>.value();
  }

  Future<void> _verifyActualState() async {
    if (_active.isEmpty) return;
    _serviceRunning = await _queryRunning();
    // 即使服务进程仍在，也强制重发一次通知，修复厂商单独移除常驻通知的情况。
    _shownDetails = null;
  }

  Future<void> _reconcile() async {
    final desired = _desiredDetails;
    if (desired == null) {
      if (!_serviceRunning) {
        _shownDetails = null;
        return;
      }
      if (await _attempt('停止', _backend.stop)) {
        _serviceRunning = false;
        _shownDetails = null;
        return;
      }
      _serviceRunning = await _queryRunning();
      if (!_serviceRunning) _shownDetails = null;
      return;
    }

    if (!_serviceRunning) {
      if (!_appInForeground) {
        _shownDetails = null;
        return;
      }
      if (await _attempt(
        '启动',
        () => _backend.start(title: desired.title, text: desired.text),
      )) {
        _serviceRunning = true;
        _shownDetails = desired;
        return;
      }
      // 启动请求可能因“服务已经在运行”而失败，按真实状态继续更新通知。
      _serviceRunning = await _queryRunning();
      _shownDetails = null;
      if (!_serviceRunning) return;
    }

    if (_shownDetails == desired) return;
    if (await _attempt(
      '更新通知',
      () => _backend.update(title: desired.title, text: desired.text),
    )) {
      _shownDetails = desired;
      return;
    }
    _serviceRunning = await _queryRunning();
    _shownDetails = null;
    if (_serviceRunning) return;

    if (!_appInForeground) return;

    // 服务在更新前已经消失，立即用同一份期望状态尝试恢复一次。
    if (await _attempt(
      '重新启动',
      () => _backend.start(title: desired.title, text: desired.text),
    )) {
      _serviceRunning = true;
      _shownDetails = desired;
    } else {
      _serviceRunning = await _queryRunning();
      _shownDetails = null;
    }
  }

  Future<bool> _attempt(
    String operation,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      return true;
    } catch (error, stack) {
      AppLog.instance.error(
        'foreground_task',
        StateError('前台服务$operation失败：$error'),
        stack,
      );
      return false;
    }
  }

  Future<bool> _queryRunning() async {
    try {
      return await _backend.isRunning();
    } catch (error, stack) {
      AppLog.instance.error('foreground_task', error, stack);
      return false;
    }
  }
}

final foregroundTaskCoordinatorProvider = Provider<ForegroundTaskCoordinator>(
  (_) => ForegroundTaskCoordinator.instance,
);
