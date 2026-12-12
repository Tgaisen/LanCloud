import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/file_open_result.dart';
import 'package:lancloud/core/system_open.dart';

class _FakeSystemOpenAdapter implements SystemOpenAdapter {
  final List<String> opened = [];
  final List<String> openedDirectories = [];
  final List<String> revealed = [];

  @override
  Future<FileOpenResult> openFile(String path, {String? name}) async {
    opened.add(path);
    return const FileOpenResult.success();
  }

  @override
  Future<bool> openDirectory(String path) async {
    openedDirectories.add(path);
    return true;
  }

  @override
  Future<bool> revealInExplorer(String path) async {
    revealed.add(path);
    return true;
  }
}

Future<File> _createTempFile() async {
  final directory = await Directory.systemTemp.createTemp(
    'lancloud_system_open_',
  );
  addTearDown(() => directory.delete(recursive: true));
  final file = File('${directory.path}${Platform.pathSeparator}a.zip');
  await file.writeAsString('test');
  return file;
}

String _command(String executable, List<String> arguments) {
  return '$executable ${arguments.join(' ')}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('lancloud/saf');

  test('Android 打开文件保留 FileProvider 参数，注入 adapter 时直接转发', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return <Object?, Object?>{'ok': true};
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final result = await openFileWithSystem(
      '/storage/emulated/0/Download/LanCloud/a.zip',
      name: 'a.zip',
    );

    expect(result.isSuccess, isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'openFile');
    expect(
      calls.single.arguments['uri'],
      '/storage/emulated/0/Download/LanCloud/a.zip',
    );
    expect(calls.single.arguments['mime'], 'application/zip');
    expect(calls.single.arguments['displayName'], 'a.zip');

    final gateway = _FakeSystemOpenAdapter();
    expect(
      await openFileWithSystem('/tmp/a.zip', name: 'a.zip', adapter: gateway),
      isA<FileOpenResult>().having((result) => result.isSuccess, '成功', true),
    );
    expect(await openDirectoryWithSystem('/tmp', adapter: gateway), isTrue);
    expect(await revealInExplorer('/tmp/a.zip', adapter: gateway), isTrue);
    expect(gateway.opened, ['/tmp/a.zip']);
    expect(gateway.openedDirectories, ['/tmp']);
    expect(gateway.revealed, ['/tmp/a.zip']);
  });

  test('平台工厂为 Android、Windows、macOS、Linux 选择对应 adapter', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(
      systemOpenAdapterForCurrentPlatform(),
      isA<AndroidSystemOpenAdapter>(),
    );

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(
      systemOpenAdapterForCurrentPlatform(),
      isA<WindowsSystemOpenAdapter>(),
    );

    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(
      systemOpenAdapterForCurrentPlatform(),
      isA<MacOSSystemOpenAdapter>(),
    );

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(
      systemOpenAdapterForCurrentPlatform(),
      isA<LinuxSystemOpenAdapter>(),
    );
  });

  test('Windows 使用 explorer.exe 打开和定位文件', () async {
    final file = await _createTempFile();
    final processCalls = <String>[];
    final adapter = WindowsSystemOpenAdapter(
      startProcess: (executable, arguments) async {
        processCalls.add(_command(executable, arguments));
      },
    );

    expect((await adapter.openFile(file.path)).isSuccess, isTrue);
    expect(await adapter.openDirectory(file.parent.path), isTrue);
    expect(await adapter.revealInExplorer(file.path), isTrue);
    expect(processCalls, [
      'explorer.exe ${file.path}',
      'explorer.exe ${file.parent.path}',
      'explorer.exe /select,${file.path}',
    ]);
  });

  test('macOS 使用 open 打开文件并定位所在目录', () async {
    final file = await _createTempFile();
    final processCalls = <String>[];
    final adapter = MacOSSystemOpenAdapter(
      startProcess: (executable, arguments) async {
        processCalls.add(_command(executable, arguments));
      },
    );

    expect((await adapter.openFile(file.path)).isSuccess, isTrue);
    expect(await adapter.openDirectory(file.parent.path), isTrue);
    expect(await adapter.revealInExplorer(file.path), isTrue);
    expect(processCalls, [
      'open ${file.path}',
      'open ${file.parent.path}',
      'open ${file.parent.path}',
    ]);
  });

  test('Linux 优先使用 xdg-open 打开文件并定位所在目录', () async {
    final file = await _createTempFile();
    final processCalls = <String>[];
    final adapter = LinuxSystemOpenAdapter(
      runCommand: (executable, arguments) async {
        processCalls.add(_command(executable, arguments));
        return 0;
      },
    );

    expect((await adapter.openFile(file.path)).isSuccess, isTrue);
    expect(await adapter.openDirectory(file.parent.path), isTrue);
    expect(await adapter.revealInExplorer(file.path), isTrue);
    expect(processCalls, [
      'xdg-open ${file.path}',
      'xdg-open ${file.parent.path}',
      'xdg-open ${file.parent.path}',
    ]);
  });

  test('Linux 的 xdg-open 不可用时回退到 gio open', () async {
    final file = await _createTempFile();
    final processCalls = <String>[];
    final adapter = LinuxSystemOpenAdapter(
      runCommand: (executable, arguments) async {
        processCalls.add(_command(executable, arguments));
        if (executable == 'xdg-open') {
          throw ProcessException(executable, arguments, '命令不存在', 2);
        }
        return 0;
      },
    );

    expect((await adapter.openFile(file.path)).isSuccess, isTrue);
    expect(processCalls, ['xdg-open ${file.path}', 'gio open ${file.path}']);
  });

  test('Linux 没有可打开文件的关联程序时返回明确失败', () async {
    final file = await _createTempFile();
    final processCalls = <String>[];
    final adapter = LinuxSystemOpenAdapter(
      runCommand: (executable, arguments) async {
        processCalls.add(_command(executable, arguments));
        return 4;
      },
    );

    final result = await adapter.openFile(file.path);

    expect(result.failure, FileOpenFailure.noAssociatedApp);
    expect(processCalls, ['xdg-open ${file.path}', 'gio open ${file.path}']);
  });

  test('Linux 文件不存在时直接返回，不调用打开命令', () async {
    final processCalls = <String>[];
    final adapter = LinuxSystemOpenAdapter(
      runCommand: (executable, arguments) async {
        processCalls.add(_command(executable, arguments));
        return 0;
      },
    );

    final result = await adapter.openFile(
      '${Directory.systemTemp.path}${Platform.pathSeparator}missing.zip',
    );

    expect(result.failure, FileOpenFailure.fileNotFound);
    expect(processCalls, isEmpty);
  });
}
