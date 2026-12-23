import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../foreground_task_coordinator.dart';
import '../notifications_provider.dart';
import '../platform_support.dart';
import '../shared_downloads_gateway.dart';
import 'transfer_dependencies.dart';
import 'transfer_manager.dart';
import 'transfer_time_limit.dart';

/// 应用级传输依赖；生产入口必须注入显式依赖集合。
final transferDependenciesProvider = Provider<TransferDependencies>((ref) {
  throw StateError('transferDependenciesProvider 必须由应用入口覆盖');
});

/// 应用级传输管理器：非 autoDispose，由 ProviderContainer 负责释放。
final transferManagerProvider = Provider<TransferManager>((ref) {
  final notifications = ref.watch(notificationServiceProvider);
  final foregroundTasks = ref.watch(foregroundTaskCoordinatorProvider);
  late final TransferManager manager;
  final timeLimitMonitor = TransferTimeLimitMonitor(
    isSupported: () async =>
        PlatformSupport.isAndroid &&
        (await PlatformSupport.loadAndroidSdkInt() ?? 0) >= 35,
    showWarning: notifications.showTransferTimeLimitWarning,
    clearWarning: notifications.clearTransferTimeLimitWarning,
    onLimitReached: () => manager.handleSystemTimeLimitReached(),
  );
  void onForegroundActivityChanged(bool active) {
    timeLimitMonitor.setDataSyncActive(active);
  }

  foregroundTasks.addActivityListener(onForegroundActivityChanged);
  timeLimitMonitor.setDataSyncActive(foregroundTasks.hasActiveReasons);
  manager = TransferManager.withDependencies(
    ref.watch(transferDependenciesProvider),
    notifications: notifications,
    sharedDownloads: ref.watch(sharedDownloadsGatewayProvider),
    foregroundTasks: foregroundTasks,
    timeLimitMonitor: timeLimitMonitor,
  );
  unawaited(timeLimitMonitor.initialize());
  ref.onDispose(() {
    foregroundTasks.removeActivityListener(onForegroundActivityChanged);
    timeLimitMonitor.dispose();
    manager.dispose();
  });
  return manager;
});
