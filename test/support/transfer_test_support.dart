import 'package:lancloud/core/app_composition_root.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/download_path_service.dart';
import 'package:lancloud/core/shared_downloads_gateway.dart';
import 'package:lancloud/core/transfer/transfer_dependencies.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_store.dart';

/// UI 测试不访问传输持久化时使用，避免 sqflite 锁等待计时器污染用例清理。
class EmptyTransferStore implements TransferStore {
  const EmptyTransferStore();

  @override
  Future<List<Map<String, Object?>>> loadTransfers() async =>
      const <Map<String, Object?>>[];

  @override
  Future<void> saveTransfer({
    required String id,
    required String kind,
    required String name,
    required String status,
    int total = 0,
    int received = 0,
    String error = '',
    String savedPath = '',
    String ref = '',
    String folderId = '',
    String folderName = '',
    String referer = '',
    String pwd = '',
    String localPath = '',
    String account = '',
  }) async {}

  @override
  Future<void> deleteTransfer(String id) async {}

  @override
  Future<void> deleteTransfers(List<String> ids) async {}
}

TransferManager buildTransferManagerForEnvironment(
  AppEnvironment environment, {
  TransferStore? store,
}) {
  const sharedDownloads = PlatformSharedDownloadsGateway();
  final downloadPaths = PlatformDownloadPathService(
    sharedDownloads: sharedDownloads,
  );
  final composition = AppCompositionRoot(
    environment: environment,
    reloadFromStorage: () async {},
    sharedDownloads: sharedDownloads,
    downloadPaths: downloadPaths,
  );
  final dependencies = composition.transferDependencies;
  return TransferManager.withDependencies(
    TransferDependencies(
      store: store ?? dependencies.store,
      accounts: dependencies.accounts,
      download: dependencies.download,
      settings: dependencies.settings,
      mutations: dependencies.mutations,
    ),
    sharedDownloads: sharedDownloads,
  );
}
