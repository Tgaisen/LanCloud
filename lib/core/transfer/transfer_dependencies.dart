import '../drive_mutation_service.dart';
import 'transfer_account_port.dart';
import 'transfer_download_port.dart';
import 'transfer_settings_port.dart';
import 'transfer_store.dart';

/// `TransferManager` 的显式应用级依赖集合。
class TransferDependencies {
  const TransferDependencies({
    required this.store,
    required this.accounts,
    required this.download,
    required this.settings,
    this.mutations,
  });

  final TransferStore store;
  final TransferAccountPort accounts;
  final TransferDownloadPort download;
  final TransferSettingsPort settings;
  final DriveMutationSink? mutations;
}
