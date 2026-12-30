import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/transfer/resumable_downloader.dart';
import 'package:lancloud/core/transfer/transfer_dependencies.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_settings_port.dart';

import 'support/transfer_manager_test_support.dart';

final class _HeaderCaptureDownloader implements TransferDownloader {
  Map<String, String>? headers;

  @override
  Future<TransferDownloadResult> download({
    required Dio dio,
    required String url,
    required String partialPath,
    required int expectedTotal,
    required CancelToken cancelToken,
    required Map<String, String> headers,
    required Duration receiveTimeout,
    required TransferDownloadProgress onProgress,
  }) async {
    this.headers = Map<String, String>.from(headers);
    await File(partialPath).writeAsBytes(const [1, 2, 3]);
    onProgress(3, 3);
    return const TransferDownloadResult(total: 3, resumed: false);
  }
}

void main() {
  test('最终文件下载使用配置后的桌面 UA', () async {
    final tempDir = Directory.systemTemp.createTempSync('lancloud-transfer-ua');
    addTearDown(() async {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });
    addTearDown(
      () => LanzouClient.configureUserAgents(desktop: '', mobile: ''),
    );
    LanzouClient.configureUserAgents(
      desktop: 'Desktop-Download-UA',
      mobile: 'Mobile-Runtime-UA',
    );
    final downloader = _HeaderCaptureDownloader();
    final manager = TransferManager.withDependencies(
      TransferDependencies(
        store: FakeTransferStore(),
        accounts: FakeTransferAccountPort(),
        download: FakeTransferDownloadPort(tempDir.path),
        settings: StoreTransferSettingsPort(SettingsStore()..maxDownloads = 1),
      ),
      downloader: downloader,
    );
    addTearDown(manager.dispose);

    manager.addDownload(
      url: 'https://cdn.example/file',
      name: 'archive.zip',
      size: 3,
    );

    await waitForTransferCondition(
      () => manager.tasks.single.status == TransferStatus.done,
    );
    expect(downloader.headers?['User-Agent'], 'Desktop-Download-UA');
  });
}
