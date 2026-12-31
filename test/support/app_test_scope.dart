import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lancloud/core/account_state.dart';
import 'package:lancloud/core/account_session.dart';
import 'package:lancloud/core/app_data_reset.dart';
import 'package:lancloud/core/app_environment.dart';
import 'package:lancloud/core/app_runtime_state.dart';
import 'package:lancloud/core/backup/backup_service.dart';
import 'package:lancloud/core/backup/backup_service_provider.dart';
import 'package:lancloud/core/cache_page_settings_state.dart';
import 'package:lancloud/core/data/app_db_provider.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/data/settings_store_provider.dart';
import 'package:lancloud/core/download_directory_settings_state.dart';
import 'package:lancloud/core/drive_state.dart';
import 'package:lancloud/core/language_clipboard_settings_state.dart';
import 'package:lancloud/core/list_home_settings_state.dart';
import 'package:lancloud/core/mcp/mcp_server_controller.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/core/navigation_appearance_settings_state.dart';
import 'package:lancloud/core/navigation_state.dart';
import 'package:lancloud/core/notification_settings_state.dart';
import 'package:lancloud/core/search_settings_state.dart';
import 'package:lancloud/core/theme_settings_state.dart';
import 'package:lancloud/core/transfer/transfer_manager.dart';
import 'package:lancloud/core/transfer/transfer_manager_provider.dart';
import 'package:lancloud/core/transfer_connection_settings_state.dart';
import 'package:lancloud/core/update/release_info.dart';
import 'package:lancloud/core/update/update_service.dart';

Future<List<ReleaseInfo>> _noReleases() async => const [];

/// 创建只包含更新试点依赖的测试容器。
ProviderContainer createUpdateContainer({
  required SettingsStore settings,
  UpdateFetcher fetch = _noReleases,
  UpdateClock? clock,
}) {
  return ProviderContainer(
    overrides: [
      settingsStoreProvider.overrideWithValue(settings),
      updateFetcherProvider.overrideWithValue(fetch),
      if (clock != null) updateClockProvider.overrideWithValue(clock),
    ],
  );
}

Widget updateEnvironmentTestTree({
  required AppEnvironment environment,
  required ProviderContainer container,
  required Widget child,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: ProviderScope(
      overrides: [
        accountStateProvider.overrideWithValue(environment.accountState),
        appDbProvider.overrideWithValue(environment.db),
        accountSessionProvider.overrideWithValue(environment.accountSession),
        navigationAppearanceSettingsStateProvider.overrideWithValue(
          environment.navigationAppearanceSettings,
        ),
        navigationStateProvider.overrideWithValue(environment.navigation),
      ],
      child: child,
    ),
  );
}

/// 用应用环境提供页面已迁移状态使用的 Riverpod 作用域。
Widget appEnvironmentTestTree({
  required AppEnvironment environment,
  required Widget child,
  BackupService? backupService,
  TransferManager? transferManager,
  AppDataResetService? appDataReset,
}) {
  return ProviderScope(
    overrides: [
      if (backupService != null)
        backupServiceProvider.overrideWithValue(backupService),
      if (transferManager != null)
        transferManagerProvider.overrideWithValue(transferManager),
      if (appDataReset != null)
        appDataResetProvider.overrideWithValue(appDataReset),
      accountStateProvider.overrideWithValue(environment.accountState),
      appRuntimeStateProvider.overrideWithValue(environment.runtimeState),
      accountSessionProvider.overrideWithValue(environment.accountSession),
      appDbProvider.overrideWithValue(environment.db),
      settingsStoreProvider.overrideWithValue(environment.settingsState.store),
      driveStateProvider.overrideWithValue(environment.drive),
      cachePageSettingsStateProvider.overrideWithValue(
        environment.cachePageSettings,
      ),
      navigationAppearanceSettingsStateProvider.overrideWithValue(
        environment.navigationAppearanceSettings,
      ),
      navigationStateProvider.overrideWithValue(environment.navigation),
      themeSettingsStateProvider.overrideWithValue(environment.themeSettings),
      listHomeSettingsStateProvider.overrideWithValue(
        environment.listHomeSettings,
      ),
      transferConnectionSettingsStateProvider.overrideWithValue(
        environment.transferConnectionSettings,
      ),
      mcpServerControllerProvider.overrideWithValue(environment.mcpServer),
      mcpDriveWriteServiceProvider.overrideWithValue(
        environment.mcpDriveWrites,
      ),
      mcpSensitiveAccessServiceProvider.overrideWithValue(
        environment.mcpSensitiveAccess,
      ),
      downloadDirectorySettingsStateProvider.overrideWithValue(
        environment.downloadDirectorySettings,
      ),
      notificationSettingsStateProvider.overrideWithValue(
        environment.notificationSettings,
      ),
      searchSettingsStateProvider.overrideWithValue(environment.searchSettings),
      languageClipboardSettingsStateProvider.overrideWithValue(
        environment.languageClipboardSettings,
      ),
    ],
    child: child,
  );
}
