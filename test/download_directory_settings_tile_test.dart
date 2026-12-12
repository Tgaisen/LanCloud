import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/data/settings_store.dart';
import 'package:lancloud/core/download_directory_settings_state.dart';
import 'package:lancloud/core/download_path_service.dart';
import 'package:lancloud/core/platform_capabilities.dart';
import 'package:lancloud/core/saf_storage.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/l10n/delegates.dart';
import 'package:lancloud/ui/download_directory_settings_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDownloadPathService implements DownloadPathService {
  const _FakeDownloadPathService(this.path);

  final String path;

  @override
  Future<String> defaultDownloadDirPath() async => path;
}

Future<void> _pump(
  WidgetTester tester, {
  required DownloadDirectorySettingsState state,
  required String defaultPath,
  PlatformCapabilities capabilities = PlatformCapabilities.windows,
  Future<SafDirectory?> Function(String? initialUri)? pickSafDirectory,
  Future<Uri?> Function()? pickDirectory,
}) async {
  final container = ProviderContainer(
    overrides: [
      downloadDirectorySettingsStateProvider.overrideWithValue(state),
      platformCapabilitiesProvider.overrideWithValue(capabilities),
      downloadPathServiceProvider.overrideWithValue(
        _FakeDownloadPathService(defaultPath),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: DownloadDirectorySettingsTile(
            pickSafDirectory: pickSafDirectory,
            pickDirectory: pickDirectory,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Linux 普通下载目录使用 Riverpod 状态，并局部刷新', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore();
    final state = DownloadDirectorySettingsState(store);
    final pickedUri = Uri.file(p.join(p.current, 'downloads', 'new'));
    final expectedPath = p.normalize(pickedUri.toFilePath());
    await _pump(
      tester,
      state: state,
      defaultPath: '/default/LanCloud',
      capabilities: PlatformCapabilities.linux,
      pickDirectory: () async => pickedUri,
    );

    expect(find.text('默认（/default/LanCloud）'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, '下载目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.downloadDir, expectedPath);
    expect(state.revision.value, 1);
    expect(find.text(expectedPath), findsOneWidget);
  });

  testWidgets('SAF 能力启用时选择内容目录并保存授权', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore()
      ..downloadDirTree = 'content://tree/old'
      ..downloadDirLabel = 'Old';
    final state = DownloadDirectorySettingsState(
      store,
      releaseSaf: (_) async {},
    );
    String? initialUri;
    await _pump(
      tester,
      state: state,
      defaultPath: '/default/LanCloud',
      capabilities: PlatformCapabilities.android,
      pickSafDirectory: (uri) async {
        initialUri = uri;
        return const SafDirectory(uri: 'content://tree/new', label: 'New');
      },
    );

    await tester.tap(find.widgetWithText(ListTile, '下载目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改'));
    await tester.pumpAndSettle();

    expect(initialUri, 'content://tree/old');
    expect(store.downloadDirTree, 'content://tree/new');
    expect(store.downloadDirLabel, 'New');
    expect(state.revision.value, 1);
  });

  testWidgets('普通下载目录拒绝非 file URI，不会保存不可读路径', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const contentUri =
        'content://com.android.externalstorage.documents/tree/primary%3ADownload';
    final store = SettingsStore()..downloadDir = r'C:\downloads\old';
    final state = DownloadDirectorySettingsState(store);
    await _pump(
      tester,
      state: state,
      defaultPath: '/default/LanCloud',
      pickDirectory: () async => Uri.parse(contentUri),
    );

    await tester.tap(find.widgetWithText(ListTile, '下载目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更改'));
    await tester.pumpAndSettle();

    expect(store.downloadDir, r'C:\downloads\old');
    expect(state.revision.value, 0);
    expect(find.text('选择目录失败：$contentUri'), findsOneWidget);
  });

  testWidgets('恢复默认目录会释放旧 SAF 授权并局部刷新', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SettingsStore()
      ..downloadDirTree = 'content://tree/old'
      ..downloadDirLabel = 'Old';
    final released = <String>[];
    final state = DownloadDirectorySettingsState(
      store,
      releaseSaf: (uri) async => released.add(uri),
    );
    await _pump(tester, state: state, defaultPath: '/default/LanCloud');

    await tester.tap(find.widgetWithText(ListTile, '下载目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();

    expect(store.downloadDirTree, isNull);
    expect(released, ['content://tree/old']);
    expect(state.revision.value, 1);
    expect(find.text('默认（/default/LanCloud）'), findsOneWidget);
  });
}
