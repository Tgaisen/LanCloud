import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/foreground_task_coordinator.dart';
import 'package:lancloud/core/transfer/transfer_dependencies.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_settings_port.dart';
import 'package:lancloud/core/transfer/transfer_time_limit.dart';

import 'support/transfer_manager_test_support.dart';

final class _RecordingForegroundBackend implements ForegroundTaskBackend {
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
  group('TransferTimeLimitMonitor', () {
    test('前台不计时，后台满 5.5 小时后只提醒一次并在回前台后重置', () async {
      var now = DateTime.utc(2026, 12, 21, 8);
      var warnings = 0;
      var cleared = 0;
      final monitor = TransferTimeLimitMonitor(
        isSupported: () async => true,
        showWarning: () async {
          warnings += 1;
        },
        clearWarning: () async {
          cleared += 1;
        },
        onLimitReached: () {},
        clock: () => now,
        warningAfter: const Duration(hours: 1),
        limitAfter: const Duration(hours: 2),
        tickInterval: const Duration(days: 1),
      );
      addTearDown(monitor.dispose);
      await monitor.initialize();
      monitor.setDataSyncActive(true);
      monitor.setTransferActive(true);

      now = now.add(const Duration(hours: 3));
      monitor.debugSample();
      expect(monitor.elapsed, Duration.zero);
      expect(warnings, 0);

      monitor.setAppInForeground(false);
      now = now.add(const Duration(minutes: 59));
      monitor.debugSample();
      expect(warnings, 0);
      now = now.add(const Duration(minutes: 1));
      monitor.debugSample();
      expect(warnings, 1);
      expect(monitor.warningShown, isTrue);

      now = now.add(const Duration(minutes: 30));
      monitor.debugSample();
      expect(warnings, 1);

      monitor.setAppInForeground(true);
      expect(cleared, 1);
      expect(monitor.elapsed, Duration.zero);
      expect(monitor.warningShown, isFalse);

      monitor.setAppInForeground(false);
      now = now.add(const Duration(hours: 1));
      monitor.debugSample();
      expect(warnings, 2);
    });

    test('满六小时触发一次保护回调', () async {
      var now = DateTime.utc(2026, 12, 21, 8);
      var limits = 0;
      late TransferTimeLimitMonitor monitor;
      monitor = TransferTimeLimitMonitor(
        isSupported: () async => true,
        showWarning: () async {},
        clearWarning: () async {},
        onLimitReached: () {
          limits += 1;
          monitor.setTransferActive(false);
        },
        clock: () => now,
        warningAfter: const Duration(hours: 1),
        limitAfter: const Duration(hours: 2),
        tickInterval: const Duration(days: 1),
      );
      addTearDown(monitor.dispose);
      await monitor.initialize();
      monitor.setDataSyncActive(true);
      monitor.setTransferActive(true);
      monitor.setAppInForeground(false);

      now = now.add(const Duration(hours: 2));
      monitor.debugSample();
      expect(limits, 1);
      expect(monitor.limitReached, isTrue);

      now = now.add(const Duration(hours: 1));
      monitor.debugSample();
      expect(limits, 1);
    });

    test('不支持的 Android 版本不启动计时', () async {
      var now = DateTime.utc(2026, 12, 21, 8);
      var warnings = 0;
      var limits = 0;
      final monitor = TransferTimeLimitMonitor(
        isSupported: () async => false,
        showWarning: () async {
          warnings += 1;
        },
        clearWarning: () async {},
        onLimitReached: () => limits += 1,
        clock: () => now,
        warningAfter: const Duration(hours: 1),
        limitAfter: const Duration(hours: 2),
        tickInterval: const Duration(days: 1),
      );
      addTearDown(monitor.dispose);
      await monitor.initialize();
      monitor.setDataSyncActive(true);
      monitor.setTransferActive(true);
      monitor.setAppInForeground(false);
      now = now.add(const Duration(hours: 10));
      monitor.debugSample();

      expect(monitor.supported, isFalse);
      expect(monitor.elapsed, Duration.zero);
      expect(warnings, 0);
      expect(limits, 0);
    });

    test('收藏/备份占用共享额度时不提醒，随后传输立即补提醒', () async {
      var now = DateTime.utc(2026, 12, 21, 8);
      var warnings = 0;
      final monitor = TransferTimeLimitMonitor(
        isSupported: () async => true,
        showWarning: () async {
          warnings += 1;
        },
        clearWarning: () async {},
        onLimitReached: () {},
        clock: () => now,
        warningAfter: const Duration(hours: 1),
        limitAfter: const Duration(hours: 2),
        tickInterval: const Duration(days: 1),
      );
      addTearDown(monitor.dispose);
      await monitor.initialize();
      monitor
        ..setAppInForeground(false)
        ..setDataSyncActive(true);

      now = now.add(const Duration(hours: 1));
      monitor.debugSample();
      expect(monitor.elapsed, const Duration(hours: 1));
      expect(warnings, 0);

      monitor.setTransferActive(true);
      await Future<void>.delayed(Duration.zero);
      expect(warnings, 1);
    });
  });

  group('TransferManager 系统时限保护', () {
    test('前台汇总通知显示当前未结束任务数', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'lancloud-transfer-summary',
      );
      addTearDown(() async {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      });
      final payload = List<int>.generate(128, (index) => index);
      final downloader = PausingDownloader(payload);
      final backend = _RecordingForegroundBackend();
      final coordinator = ForegroundTaskCoordinator(backend);
      final manager = TransferManager.withDependencies(
        TransferDependencies(
          store: FakeTransferStore(),
          accounts: FakeTransferAccountPort(),
          download: FakeTransferDownloadPort(tempDir.path),
          settings: StoreTransferSettingsPort(
            SettingsStore()..maxDownloads = 1,
          ),
        ),
        notifications: RecordingNotificationSink(),
        downloader: downloader,
        foregroundTasks: coordinator,
      );
      addTearDown(manager.dispose);
      manager.addDownload(
        url: 'https://cdn.example/one',
        name: 'one.zip',
        size: payload.length,
      );
      await downloader.started.future;
      await coordinator.idle;

      expect(backend.events.last, 'start:正在传输 1 个任务:点按打开应用');

      manager.addDownload(
        url: 'https://cdn.example/two',
        name: 'two.zip',
        size: payload.length,
      );
      await coordinator.idle;

      expect(backend.events.last, 'update:正在传输 2 个任务:点按打开应用');
      manager.handleSystemTimeLimitReached();
      await downloader.paused.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await coordinator.idle;
      expect(
        manager.tasks.map((task) => task.status),
        everyElement(TransferStatus.paused),
      );
      expect(backend.events.last, 'stop');
    });

    test('下载任务暂停并保留断点', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'lancloud-transfer-time-limit-download',
      );
      addTearDown(() async {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      });
      final payload = List<int>.generate(2048, (index) => index % 197);
      final downloader = PausingDownloader(payload);
      final manager = TransferManager.withDependencies(
        TransferDependencies(
          store: FakeTransferStore(),
          accounts: FakeTransferAccountPort(),
          download: FakeTransferDownloadPort(tempDir.path),
          settings: StoreTransferSettingsPort(
            SettingsStore()..maxDownloads = 1,
          ),
        ),
        downloader: downloader,
      );
      addTearDown(manager.dispose);
      manager.addDownload(
        url: 'https://cdn.example/file',
        name: 'archive.zip',
        size: payload.length,
      );
      final task = manager.tasks.single;
      await downloader.started.future;

      manager.handleSystemTimeLimitReached();

      expect(task.status, TransferStatus.paused);
      await downloader.paused.future;
      expect(task.received, payload.length ~/ 2);
    });

    test('上传任务中断为可重试失败而不是取消', () async {
      final accounts = BlockingUploadAccountPort();
      final manager = TransferManager.withDependencies(
        TransferDependencies(
          store: FakeTransferStore(),
          accounts: accounts,
          download: const FakeTransferDownloadPort(''),
          settings: StoreTransferSettingsPort(SettingsStore()),
        ),
      );
      addTearDown(manager.dispose);
      manager.addUpload(
        name: 'upload.zip',
        folderId: '-1',
        streamFactory: () => const Stream<List<int>>.empty(),
        size: 2,
      );
      final task = manager.tasks.single;
      await accounts.client.started.future;

      manager.handleSystemTimeLimitReached();
      await waitForTransferCondition(() => task.cancelToken.isCancelled);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(task.interruptedBySystemTimeLimit, isTrue);
      expect(task.status, TransferStatus.failed);
      expect(task.error, '后台运行达到系统时限，传输已中断，请打开应用后重试');
    });
  });
}
