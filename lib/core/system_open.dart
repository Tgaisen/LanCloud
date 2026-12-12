import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';

import 'file_open_result.dart';
import 'saf_storage.dart';
import 'saved_file.dart';

typedef ProcessStarter = Future<void> Function(
  String executable,
  List<String> arguments,
);

typedef ProcessCommandRunner = Future<int> Function(
  String executable,
  List<String> arguments,
);

/// 系统文件打开与定位动作的窄接口。
abstract interface class SystemOpenAdapter {
  Future<FileOpenResult> openFile(String path, {String? name});

  Future<bool> openDirectory(String path);

  Future<bool> revealInExplorer(String path);
}

/// Android：普通路径和 Content URI 统一交给原生 FileProvider。
final class AndroidSystemOpenAdapter implements SystemOpenAdapter {
  const AndroidSystemOpenAdapter();

  @override
  Future<FileOpenResult> openFile(String path, {String? name}) {
    return SafStorage.openFile(
      path,
      mime: name == null ? null : mimeForFileName(name),
      displayName: name,
    );
  }

  @override
  Future<bool> openDirectory(String path) => Future<bool>.value(false);

  @override
  Future<bool> revealInExplorer(String path) => Future<bool>.value(false);
}

/// iOS 与其它非桌面平台：交给 open_filex 按文件关联打开。
final class OpenFilexSystemOpenAdapter implements SystemOpenAdapter {
  const OpenFilexSystemOpenAdapter();

  @override
  Future<FileOpenResult> openFile(String path, {String? name}) async {
    try {
      final result = await OpenFilex.open(path);
      return switch (result.type) {
        ResultType.done => const FileOpenResult.success(),
        ResultType.fileNotFound => const FileOpenResult.failed(
          FileOpenFailure.fileNotFound,
        ),
        ResultType.permissionDenied => const FileOpenResult.failed(
          FileOpenFailure.permissionDenied,
        ),
        ResultType.noAppToOpen => const FileOpenResult.failed(
          FileOpenFailure.noAssociatedApp,
        ),
        ResultType.error => const FileOpenResult.failed(
          FileOpenFailure.systemError,
        ),
      };
    } catch (_) {
      return const FileOpenResult.failed(FileOpenFailure.systemError);
    }
  }

  @override
  Future<bool> openDirectory(String path) => Future<bool>.value(false);

  @override
  Future<bool> revealInExplorer(String path) => Future<bool>.value(false);
}

/// Windows：资源管理器按文件关联打开，或在选中状态下定位。
final class WindowsSystemOpenAdapter implements SystemOpenAdapter {
  WindowsSystemOpenAdapter({ProcessStarter? startProcess})
    : _startProcess = startProcess ?? _startPlatformProcess;

  final ProcessStarter _startProcess;

  @override
  Future<FileOpenResult> openFile(String path, {String? name}) async {
    if (!await File(path).exists()) {
      return const FileOpenResult.failed(FileOpenFailure.fileNotFound);
    }
    try {
      await _startProcess('explorer.exe', [path]);
      return const FileOpenResult.success();
    } on FileSystemException catch (error) {
      return FileOpenResult.failed(switch (error.osError?.errorCode) {
        5 || 13 => FileOpenFailure.permissionDenied,
        _ => FileOpenFailure.systemError,
      });
    } catch (_) {
      return const FileOpenResult.failed(FileOpenFailure.systemError);
    }
  }

  @override
  Future<bool> openDirectory(String path) async {
    if (!await Directory(path).exists()) return false;
    try {
      await _startProcess('explorer.exe', [path]);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> revealInExplorer(String path) async {
    try {
      await _startProcess('explorer.exe', ['/select,$path']);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// macOS：通过系统 `open` 打开文件或所在目录。
final class MacOSSystemOpenAdapter implements SystemOpenAdapter {
  MacOSSystemOpenAdapter({ProcessStarter? startProcess})
    : _startProcess = startProcess ?? _startPlatformProcess;

  final ProcessStarter _startProcess;

  @override
  Future<FileOpenResult> openFile(String path, {String? name}) {
    return _openDesktopFile(path, startProcess: _startProcess);
  }

  @override
  Future<bool> openDirectory(String path) async {
    if (!await Directory(path).exists()) return false;
    try {
      await _startProcess('open', [path]);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> revealInExplorer(String path) async {
    try {
      await _startProcess('open', [File(path).parent.path]);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Linux：优先通过 `xdg-open` 打开，不可用时回退到 `gio open`。
final class LinuxSystemOpenAdapter implements SystemOpenAdapter {
  LinuxSystemOpenAdapter({ProcessCommandRunner? runCommand})
    : _runCommand = runCommand ?? _runPlatformCommand;

  final ProcessCommandRunner _runCommand;

  @override
  Future<FileOpenResult> openFile(String path, {String? name}) async {
    if (!await File(path).exists()) {
      return const FileOpenResult.failed(FileOpenFailure.fileNotFound);
    }
    return _openPath(path);
  }

  @override
  Future<bool> openDirectory(String path) async {
    if (!await Directory(path).exists()) return false;
    return (await _openPath(path)).isSuccess;
  }

  @override
  Future<bool> revealInExplorer(String path) async {
    return openDirectory(File(path).parent.path);
  }

  Future<FileOpenResult> _openPath(String path) async {
    var failure = FileOpenFailure.noAssociatedApp;
    for (final (executable, arguments) in [
      ('xdg-open', [path]),
      ('gio', ['open', path]),
    ]) {
      final result = await _invokeOpener(executable, arguments);
      if (result.isSuccess) return result;
      if (result.failure == FileOpenFailure.permissionDenied) {
        failure = FileOpenFailure.permissionDenied;
      } else if (result.failure == FileOpenFailure.systemError) {
        failure = FileOpenFailure.systemError;
      }
    }
    return FileOpenResult.failed(failure);
  }

  Future<FileOpenResult> _invokeOpener(
    String executable,
    List<String> arguments,
  ) async {
    try {
      final exitCode = await _runCommand(executable, arguments);
      return exitCode == 0
          ? const FileOpenResult.success()
          : const FileOpenResult.failed(FileOpenFailure.noAssociatedApp);
    } on ProcessException catch (error) {
      return FileOpenResult.failed(switch (error.errorCode) {
        5 || 13 => FileOpenFailure.permissionDenied,
        _ => FileOpenFailure.noAssociatedApp,
      });
    } on FileSystemException catch (error) {
      return FileOpenResult.failed(switch (error.osError?.errorCode) {
        5 || 13 => FileOpenFailure.permissionDenied,
        _ => FileOpenFailure.systemError,
      });
    } catch (_) {
      return const FileOpenResult.failed(FileOpenFailure.systemError);
    }
  }
}

/// 按当前运行平台选择文件系统动作 adapter；调用方无需感知实现差异。
SystemOpenAdapter systemOpenAdapterForCurrentPlatform() {
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => const AndroidSystemOpenAdapter(),
    TargetPlatform.windows => WindowsSystemOpenAdapter(),
    TargetPlatform.macOS => MacOSSystemOpenAdapter(),
    TargetPlatform.linux => LinuxSystemOpenAdapter(),
    _ => const OpenFilexSystemOpenAdapter(),
  };
}

/// 用系统默认程序打开本地文件。
///
/// - Android 普通路径 / Content URI：统一交给原生 FileProvider，带上读权限
///   转授打开，避免 open_filex 在 Android 11+ 申请宽泛存储权限；
/// - iOS：open_filex（UIDocumentInteractionController）
/// - 桌面端：open_filex 没有 Windows 实现，交给资源管理器按文件关联打开
///   （等价于在资源管理器里双击该文件）
Future<FileOpenResult> openFileWithSystem(
  String path, {
  String? name,
  SystemOpenAdapter? adapter,
}) {
  return (adapter ?? systemOpenAdapterForCurrentPlatform()).openFile(
    path,
    name: name,
  );
}

/// 用系统文件管理器打开一个已存在的目录。
Future<bool> openDirectoryWithSystem(
  String path, {
  SystemOpenAdapter? adapter,
}) {
  return (adapter ?? systemOpenAdapterForCurrentPlatform()).openDirectory(path);
}

/// 在资源管理器里定位文件（桌面端的「分享」退化成这个）。
Future<bool> revealInExplorer(String path, {SystemOpenAdapter? adapter}) {
  return (adapter ?? systemOpenAdapterForCurrentPlatform()).revealInExplorer(
    path,
  );
}

Future<FileOpenResult> _openDesktopFile(
  String path, {
  required ProcessStarter startProcess,
}) async {
  if (!await File(path).exists()) {
    return const FileOpenResult.failed(FileOpenFailure.fileNotFound);
  }
  try {
    await startProcess('open', [path]);
    return const FileOpenResult.success();
  } on FileSystemException catch (error) {
    return FileOpenResult.failed(switch (error.osError?.errorCode) {
      5 || 13 => FileOpenFailure.permissionDenied,
      _ => FileOpenFailure.systemError,
    });
  } catch (_) {
    return const FileOpenResult.failed(FileOpenFailure.systemError);
  }
}

Future<void> _startPlatformProcess(
  String executable,
  List<String> arguments,
) async {
  await Process.start(executable, arguments);
}

Future<int> _runPlatformCommand(
  String executable,
  List<String> arguments,
) async {
  final process = await Process.start(executable, arguments);
  unawaited(process.stdout.drain<void>());
  unawaited(process.stderr.drain<void>());
  try {
    return await process.exitCode.timeout(const Duration(seconds: 3));
  } on TimeoutException {
    process.kill();
    return 0;
  }
}
