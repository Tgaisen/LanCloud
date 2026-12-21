import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/favorites/favorite_monitor_reporter_adapter.dart';
import 'package:lancloud/core/favorites/favorite_monitor_reporter.dart';
import 'package:lancloud/core/foreground_task_coordinator.dart';
import 'package:lancloud/core/notifications.dart';
import 'package:lancloud/core/platform_capabilities.dart';

class _RecordingBackend implements ForegroundTaskBackend {
  final List<String> events = [];
  int runningChecks = 0;
  bool running = false;
  Object? startError;
  Object? updateError;
  Object? stopError;
  Completer<void>? startGate;

  @override
  Future<void> start({required String title, required String text}) async {
    events.add('start:$title:$text');
    final gate = startGate;
    if (gate != null) await gate.future;
    final error = startError;
    if (error != null) throw error;
    running = true;
  }

  @override
  Future<void> update({required String title, required String text}) async {
    events.add('update:$title:$text');
    final error = updateError;
    if (error != null) throw error;
    if (!running) throw StateError('not running');
  }

  @override
  Future<void> stop() async {
    events.add('stop');
    final error = stopError;
    if (error != null) throw error;
    if (!running) throw StateError('not running');
    running = false;
  }

  @override
  Future<bool> isRunning() async {
    runningChecks += 1;
    return running;
  }
}

class _RecordingPlatform implements ForegroundTaskPlatform {
  final List<String> events = [];
  bool running = false;

  @override
  Future<void> start({required String title, required String text}) async {
    events.add('start:$title:$text');
    running = true;
  }

  @override
  Future<void> update({required String title, required String text}) async {
    events.add('update:$title:$text');
  }

  @override
  Future<void> stop() async {
    events.add('stop');
    running = false;
  }

  @override
  Future<bool> isRunning() async => running;
}

void main() {
  test('Android 前台后端等待插件调用并转发真实结果', () async {
    final platform = _RecordingPlatform();
    final backend = FlutterForegroundTaskBackend(
      capabilities: PlatformCapabilities.android,
      platform: platform,
    );

    await backend.start(title: '运行中', text: '传输中');
    expect(await backend.isRunning(), isTrue);
    await backend.update(title: '更新', text: '进度');
    await backend.stop();
    expect(await backend.isRunning(), isFalse);

    expect(platform.events, ['start:运行中:传输中', 'update:更新:进度', 'stop']);
  });

  test('Windows 与 iOS 前台后端 fail closed 且不触碰平台通道', () async {
    for (final (:name, :capabilities) in [
      (name: 'Windows', capabilities: PlatformCapabilities.windows),
      (name: 'iOS', capabilities: PlatformCapabilities.ios),
    ]) {
      final platform = _RecordingPlatform();
      final backend = FlutterForegroundTaskBackend(
        capabilities: capabilities,
        platform: platform,
      );

      await backend.start(title: '运行中', text: '传输中');
      await backend.update(title: '更新', text: '进度');
      await backend.stop();

      expect(await backend.isRunning(), isFalse, reason: name);
      expect(platform.events, isEmpty, reason: name);
    }
  });

  test('前台服务按 reason 共享并跳过不影响当前展示的更新', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);

    coordinator.acquire(
      ForegroundTaskReason.favoriteCheck,
      title: '收藏检测',
      text: '检查中',
    );
    await coordinator.idle;
    expect(backend.events, ['start:收藏检测:检查中']);

    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '传输任务',
      text: '进行中',
    );
    await coordinator.idle;
    expect(backend.events.last, 'update:传输任务:进行中');

    coordinator.update(
      ForegroundTaskReason.favoriteCheck,
      title: '收藏检测',
      text: '进度变化',
    );
    await coordinator.idle;
    expect(
      backend.events.where((event) => event.startsWith('update:')),
      hasLength(1),
    );

    coordinator.release(ForegroundTaskReason.transfers);
    await coordinator.idle;
    expect(backend.events.last, 'update:收藏检测:进度变化');

    coordinator.release(ForegroundTaskReason.favoriteCheck);
    await coordinator.idle;
    expect(backend.events.last, 'stop');
    expect(coordinator.activeReasons, isEmpty);
    expect(coordinator.running, isFalse);
  });

  test('重复释放同一 reason 不会提前停止其它保活', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);
    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '前台服务运行中',
      text: '后台任务运行中',
    );
    coordinator.release(ForegroundTaskReason.transfers);
    coordinator.release(ForegroundTaskReason.transfers);
    await coordinator.idle;

    expect(backend.events, ['start:前台服务运行中:后台任务运行中', 'stop']);
  });

  test('启动进行中收到释放会等待启动完成后再停止', () async {
    final gate = Completer<void>();
    final backend = _RecordingBackend()..startGate = gate;
    final coordinator = ForegroundTaskCoordinator(backend);

    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '传输任务',
      text: '进行中',
    );
    expect(backend.events, ['start:传输任务:进行中']);
    coordinator.release(ForegroundTaskReason.transfers);
    await Future<void>.delayed(Duration.zero);
    expect(backend.events, ['start:传输任务:进行中']);

    gate.complete();
    await coordinator.idle;

    expect(backend.events, ['start:传输任务:进行中', 'stop']);
    expect(backend.running, isFalse);
    expect(coordinator.running, isFalse);
  });

  test('启动失败后记录真实状态，后续更新会重试启动', () async {
    final backend = _RecordingBackend()..startError = StateError('blocked');
    final coordinator = ForegroundTaskCoordinator(backend);

    coordinator.acquire(
      ForegroundTaskReason.webdavBackup,
      title: '备份',
      text: '准备中',
    );
    await coordinator.idle;
    expect(backend.runningChecks, 1);
    expect(coordinator.running, isFalse);

    backend.startError = null;
    coordinator.update(
      ForegroundTaskReason.webdavBackup,
      title: '备份',
      text: '上传中',
    );
    await coordinator.idle;

    expect(backend.events, ['start:备份:准备中', 'start:备份:上传中']);
    expect(coordinator.running, isTrue);
    expect(backend.running, isTrue);
  });

  test('更新发现服务已消失时按真实状态重新启动', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);
    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '传输任务',
      text: '第一项',
    );
    await coordinator.idle;

    backend
      ..running = false
      ..updateError = StateError('service died');
    coordinator.update(
      ForegroundTaskReason.transfers,
      title: '传输任务',
      text: '第二项',
    );
    await coordinator.idle;

    expect(backend.events, [
      'start:传输任务:第一项',
      'update:传输任务:第二项',
      'start:传输任务:第二项',
    ]);
    expect(coordinator.running, isTrue);
    expect(backend.running, isTrue);
  });

  test('停止失败时保留真实运行状态，并允许后续重试停止', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);
    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '传输任务',
      text: '进行中',
    );
    await coordinator.idle;

    backend.stopError = StateError('stop rejected');
    coordinator.release(ForegroundTaskReason.transfers);
    await coordinator.idle;
    expect(coordinator.running, isTrue);
    expect(backend.running, isTrue);

    backend.stopError = null;
    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '传输任务',
      text: '进行中',
    );
    coordinator.release(ForegroundTaskReason.transfers);
    await coordinator.idle;

    expect(backend.events.where((event) => event == 'stop'), hasLength(2));
    expect(coordinator.running, isFalse);
    expect(backend.running, isFalse);
  });

  test('巡检会重发存活服务通知并重建已被系统停止的服务', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);
    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '正在传输 1 个任务',
      text: '点按打开应用',
    );
    await coordinator.idle;
    expect(backend.events, ['start:正在传输 1 个任务:点按打开应用']);

    await coordinator.verifyRunning();
    expect(backend.events.last, 'update:正在传输 1 个任务:点按打开应用');

    backend.running = false;
    await coordinator.verifyRunning();
    expect(
      backend.events.where((event) => event.startsWith('start:')),
      hasLength(2),
    );
    expect(coordinator.running, isTrue);

    coordinator.release(ForegroundTaskReason.transfers);
    await coordinator.idle;
    expect(backend.events.last, 'stop');
  });

  test('后台发现服务消失时不非法重启，回到前台后再恢复', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);
    coordinator.acquire(
      ForegroundTaskReason.transfers,
      title: '正在传输 1 个任务',
      text: '点按打开应用',
    );
    await coordinator.idle;
    expect(backend.events, ['start:正在传输 1 个任务:点按打开应用']);

    backend.running = false;
    coordinator.setAppInForeground(false);
    await coordinator.verifyRunning();
    await coordinator.idle;
    expect(
      backend.events.where((event) => event.startsWith('start:')),
      hasLength(1),
    );
    expect(coordinator.running, isFalse);

    coordinator.setAppInForeground(true);
    await coordinator.idle;
    expect(
      backend.events.where((event) => event.startsWith('start:')),
      hasLength(2),
    );
    expect(coordinator.running, isTrue);

    coordinator.release(ForegroundTaskReason.transfers);
    await coordinator.idle;
  });

  test('收藏检测 reporter 开始和结束成对持有前台服务', () async {
    final backend = _RecordingBackend();
    final coordinator = ForegroundTaskCoordinator(backend);
    final reporter = AppFavoriteMonitorReporter(
      notifications: NotificationService.instance,
      foregroundTasks: coordinator,
    );

    await reporter.start(
      total: 3,
      operation: FavoriteCheckOperation.folderUpdates,
    );
    await coordinator.idle;
    expect(coordinator.activeReasons, {ForegroundTaskReason.favoriteCheck});
    expect(backend.events.single, 'start:正在检测收藏夹更新:点按打开应用');

    await reporter.finish(total: 3, succeeded: 2, failed: 1);
    await coordinator.idle;
    expect(coordinator.activeReasons, isEmpty);
    expect(backend.events.last, 'stop');
  });
}
