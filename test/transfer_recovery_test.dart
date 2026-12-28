import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/download_target.dart';
import 'package:lancloud/core/transfer/transfer_dependencies.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_settings_port.dart';

import 'support/transfer_manager_test_support.dart';

void main() {
  group('TransferManager 暂停与继续', () {
    test('should 识别人机校验页后刷新直链并重新下载', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'lancloud-transfer-challenge',
      );
      addTearDown(() async {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      });
      final payload = List<int>.generate(2048, (index) => index % 193);
      final padding = List<String>.filled(700, 'x').join();
      final challenge =
          '<html><script>$padding'
                  "var arg1='7E8382F8567F0B54329AFED098ECFC4F8EAC90CD';"
                  "document.cookie='acw_sc__v2=token';"
                  '</script></html>'
              .codeUnits;
      final downloader = ChallengeThenSuccessDownloader(
        challenge: challenge,
        payload: payload,
      );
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
      var resolved = 0;
      manager.debugResolveShare = (url, pwd) async {
        resolved += 1;
        return DirectFile(
          name: 'archive.apk',
          url: 'https://cdn.example/fresh',
        );
      };

      manager.addDownload(
        url: 'https://cdn.example/stale',
        name: 'archive.apk',
        referer: 'https://example.com/share',
      );
      final task = manager.tasks.single;
      await waitForTransferCondition(
        () =>
            task.status == TransferStatus.done ||
            task.status == TransferStatus.failed,
      );

      expect(task.status, TransferStatus.done);
      expect(resolved, 1);
      expect(downloader.urls, <String>[
        'https://cdn.example/stale',
        'https://cdn.example/fresh',
      ]);
      expect(await File(task.savedPath!).readAsBytes(), payload);
    });

    test('should 将退出时仍可续传的下载恢复为暂停并保留最近进度', () async {
      const interrupted = <TransferStatus>[
        TransferStatus.queued,
        TransferStatus.resolving,
        TransferStatus.running,
        TransferStatus.resuming,
      ];
      final store = FakeTransferStore(<Map<String, Object?>>[
        for (var i = 0; i < interrupted.length; i++)
          <String, Object?>{
            'id': 'd-${interrupted[i].name}',
            'kind': 'download',
            'name': '${interrupted[i].name}.zip',
            'status': interrupted[i].name,
            'total': 1000 + i,
            'received': 100 * (i + 1),
            'error': '退出前遗留错误',
            'referer': 'https://example.com/${interrupted[i].name}',
          },
        <String, Object?>{
          'id': 'u-running',
          'kind': 'upload',
          'name': 'upload.zip',
          'status': 'running',
          'total': 500,
          'received': 200,
        },
      ]);
      final manager = TransferManager.withDependencies(
        TransferDependencies(
          store: store,
          accounts: FakeTransferAccountPort(),
          download: const FakeTransferDownloadPort(''),
          settings: StoreTransferSettingsPort(SettingsStore()),
        ),
      );
      addTearDown(manager.dispose);

      await waitForTransferCondition(
        () => manager.tasks.length == interrupted.length + 1,
      );
      final downloads = manager.tasks
          .where((task) => task.kind == TransferKind.download)
          .toList();
      for (var i = 0; i < interrupted.length; i++) {
        final task = downloads[i];
        expect(task.status, TransferStatus.paused, reason: task.id);
        expect(task.error, isNull, reason: task.id);
        expect(task.total, 1000 + i, reason: task.id);
        expect(task.received, 100 * (i + 1), reason: task.id);
      }

      final pausedRows = store.saved
          .where((row) => row['status'] == 'paused')
          .toList();
      expect(pausedRows, hasLength(interrupted.length));
      for (final row in pausedRows) {
        expect(row['error'], '');
      }

      // 上传不能断点续传：仍保持原来的中断失败行为。
      final upload = manager.tasks.singleWhere(
        (task) => task.kind == TransferKind.upload,
      );
      expect(upload.status, TransferStatus.failed);
      expect(upload.error, '应用已退出，任务中断');
    });

    test('should 从退出前的断点继续已完成恢复的下载', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'lancloud-transfer-restore-resume',
      );
      addTearDown(() async {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      });
      final payload = List<int>.generate(2048, (index) => index % 197);
      final partial = File('${tempDir.path}/d-running.part');
      await partial.writeAsBytes(payload.sublist(0, payload.length ~/ 2));
      final downloader = PausingDownloader(payload)..calls = 1;
      final store = FakeTransferStore(<Map<String, Object?>>[
        <String, Object?>{
          'id': 'd-running',
          'kind': 'download',
          'name': 'archive.zip',
          'status': 'running',
          'total': payload.length,
          'received': payload.length ~/ 2,
          'referer': 'https://example.com/share',
          'pwd': '',
          'account': 'u1',
        },
      ]);
      final manager = TransferManager.withDependencies(
        TransferDependencies(
          store: store,
          accounts: FakeTransferAccountPort(),
          download: FakeTransferDownloadPort(tempDir.path),
          settings: StoreTransferSettingsPort(SettingsStore()),
        ),
        downloader: downloader,
      );
      addTearDown(manager.dispose);
      var resolved = 0;
      manager.debugResolveShare = (url, pwd) async {
        resolved += 1;
        return DirectFile(
          name: 'archive.zip',
          url: 'https://cdn.example/fresh',
        );
      };

      await waitForTransferCondition(() => manager.tasks.isNotEmpty);
      final task = manager.tasks.single;
      expect(task.status, TransferStatus.paused);
      expect(task.received, payload.length ~/ 2);
      expect(await partial.length(), payload.length ~/ 2);

      expect(await manager.resume(task.id), isNull);
      await waitForTransferCondition(() => task.status == TransferStatus.done);

      expect(resolved, 1);
      expect(downloader.calls, 2);
      expect(await File(task.savedPath!).readAsBytes(), payload);
      expect(await partial.exists(), isFalse);
    });

    test('should 将退出时的保存任务恢复为暂停且只重做本地导出', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'lancloud-transfer-restore-saving',
      );
      addTearDown(() async {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      });
      final payload = List<int>.generate(2048, (index) => index % 193);
      final staging = File('${tempDir.path}/d-saving.part');
      await staging.writeAsBytes(payload);
      final store = FakeTransferStore(<Map<String, Object?>>[
        <String, Object?>{
          'id': 'd-saving',
          'kind': 'download',
          'name': 'archive.zip',
          'status': 'saving',
          'total': payload.length,
          'received': 256,
          'referer': 'https://example.com/share',
          'pwd': '',
          'account': 'u1',
        },
      ]);
      final downloader = PausingDownloader(payload);
      final sharedDownloads = BlockingSharedDownloads(payload.length);
      final manager = TransferManager.withDependencies(
        TransferDependencies(
          store: store,
          accounts: FakeTransferAccountPort(),
          download: FakeTransferDownloadPort(
            tempDir.path,
            mode: DownloadTargetMode.sharedDownloads,
          ),
          settings: StoreTransferSettingsPort(SettingsStore()),
        ),
        downloader: downloader,
        sharedDownloads: sharedDownloads,
      );
      addTearDown(manager.dispose);
      var resolved = 0;
      manager.debugResolveShare = (url, pwd) async {
        resolved += 1;
        return DirectFile(
          name: 'archive.zip',
          url: 'https://cdn.example/should-not-request',
        );
      };

      await waitForTransferCondition(() => manager.tasks.isNotEmpty);
      final task = manager.tasks.single;
      expect(task.status, TransferStatus.paused);
      expect(task.error, isNull);
      expect(task.received, payload.length);
      expect(task.total, payload.length);
      expect(task.progress, 1);

      expect(await manager.resume(task.id), isNull);
      await sharedDownloads.started.future;
      expect(task.status, TransferStatus.saving);
      expect(task.received, 256);
      expect(task.progress, closeTo(256 / payload.length, 0.0001));
      expect(resolved, 0);
      expect(downloader.calls, 0);

      sharedDownloads.release.complete();
      await waitForTransferCondition(() => task.status == TransferStatus.done);
      expect(task.savedPath, 'content://saved/archive.zip');
      expect(await staging.exists(), isFalse);
      expect(store.saved.last['status'], 'done');
    });
  });
}
