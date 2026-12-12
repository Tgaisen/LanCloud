import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/app_log.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lancloud-log-test');
  });

  tearDown(() async {
    await _deleteTempDirectory(dir);
  });

  Future<void> initLog({
    int maxBytes = 512 * 1024,
    Duration repeatWindow = const Duration(seconds: 60),
  }) => AppLog.instance.init(
    directory: dir,
    maxBytes: maxBytes,
    repeatWindow: repeatWindow,
  );

  File currentFile() => File(p.join(dir.path, 'lancloud.log'));

  File rotatedFile(int index) => File(p.join(dir.path, 'lancloud.$index.log'));

  test('未超过上限时只保留当前文件', () async {
    await initLog();
    AppLog.instance.log('test', 'hello');

    expect(await currentFile().readAsString(), contains('hello'));
    expect(rotatedFile(1).existsSync(), isFalse);
  });

  test('写满后滚动，最多保留 7 份旧日志并删掉最老的', () async {
    await initLog(maxBytes: 200);
    for (var index = 0; index < 60; index++) {
      AppLog.instance.log('test', 'entry-$index-${'x' * 40}');
    }

    for (var index = 1; index <= 7; index++) {
      expect(rotatedFile(index).existsSync(), isTrue, reason: '$index 号应存在');
    }
    expect(rotatedFile(8).existsSync(), isFalse);
    // 目录里只有 7 份旧日志 + 当前日志
    final names = Directory(dir.path)
        .listSync()
        .map((entity) => p.basename(entity.path))
        .toSet();
    expect(names, hasLength(8));
  });

  test('导出按 最老 → 最新 拼接，被删掉的旧内容不再出现', () async {
    await initLog(maxBytes: 200);
    for (var index = 0; index < 60; index++) {
      AppLog.instance.log('test', 'entry-$index ${'y' * 40}');
    }

    final parts = await AppLog.instance.exportParts();
    expect(parts, hasLength(8));
    final text = StringBuffer();
    for (final part in parts) {
      text.write(await part.readAsString());
    }
    final numbers = RegExp(r'entry-(\d+) ')
        .allMatches(text.toString())
        .map((match) => int.parse(match.group(1)!))
        .toList();
    expect(numbers, isNotEmpty);
    expect(numbers.last, 59);
    expect(numbers.first, greaterThan(0));
    // 序号连续递增，说明导出顺序是 最老 → 最新
    expect(
      numbers,
      orderedEquals(List.generate(numbers.length, (i) => numbers.first + i)),
    );
  });

  test('同一位置的异常在去重窗口内只写一条', () async {
    await initLog();
    AppLog.instance.error('net', 'Bad state: boom', null);
    AppLog.instance.error('net', 'Bad state: boom', null);
    AppLog.instance.error('net', 'Bad state: boom', null);
    AppLog.instance.error('net', 'other failure', null);

    final text = await currentFile().readAsString();
    expect('Bad state: boom'.allMatches(text).length, 1);
    expect(text, contains('other failure'));
  });

  test('清除日志：删掉全部文件，之后仍能继续记录', () async {
    await initLog(maxBytes: 200);
    for (var index = 0; index < 60; index++) {
      AppLog.instance.log('test', 'entry-$index ${'z' * 40}');
    }
    expect(rotatedFile(1).existsSync(), isTrue);
    expect(currentFile().existsSync(), isTrue);

    Future<void> clearAndWait() async {
      for (var attempt = 0; attempt < 10; attempt++) {
        await AppLog.instance.clear();
        if (Directory(dir.path).listSync().isEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    Future<void> logAndWait() async {
      for (var attempt = 0; attempt < 10; attempt++) {
        AppLog.instance.log('test', 'after-clear');
        if (currentFile().existsSync()) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    await clearAndWait();

    // 目录里不再有任何日志文件
    expect(Directory(dir.path).listSync(), isEmpty);

    // 清除后继续记录：文件重新出现，且只有清除之后的新内容
    await logAndWait();
    final text = await currentFile().readAsString();
    expect(text, contains('after-clear'));
    expect(text, isNot(contains('entry-59')));
  });

  test('超过去重窗口后再次记录并标注省略次数', () async {
    await initLog(repeatWindow: const Duration(milliseconds: 80));
    AppLog.instance.error('net', 'boom', null);
    AppLog.instance.error('net', 'boom', null);
    AppLog.instance.error('net', 'boom', null);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    AppLog.instance.error('net', 'boom', null);

    final text = await currentFile().readAsString();
    expect(text, contains('（相同错误重复 2 次已省略）'));
  });

  test('桌面日志目录按平台选择并支持权限回退', () async {
    final root = await Directory.systemTemp.createTemp('lancloud-log-path');
    addTearDown(() async {
      try {
        await root.delete(recursive: true);
      } catch (_) {}
    });
    final stateRoot = Directory(p.join(root.path, 'state'));
    final localAppData = Directory(p.join(root.path, 'local-app-data'));
    final windowsLogs = await AppLog.resolveDefaultDirectory(
      isWindows: true,
      environment: {'LOCALAPPDATA': localAppData.path},
    );
    expect(windowsLogs.path, p.join(localAppData.path, 'LanCloud', 'logs'));

    final writableSystemLog = Directory(p.join(root.path, 'var-log-lancloud'));

    final preferred = await AppLog.resolveDefaultDirectory(
      isLinux: true,
      environment: {'XDG_STATE_HOME': stateRoot.path},
      systemLogDirectory: writableSystemLog,
    );
    expect(preferred.path, writableSystemLog.path);

    final blockingFile = File(p.join(root.path, 'blocked'));
    await blockingFile.writeAsString('not a directory');
    final unwritableSystemLog = Directory(
      p.join(blockingFile.path, 'lancloud'),
    );
    final fallback = await AppLog.resolveDefaultDirectory(
      isLinux: true,
      environment: {'XDG_STATE_HOME': stateRoot.path},
      systemLogDirectory: unwritableSystemLog,
    );
    expect(fallback.path, p.join(stateRoot.path, 'lancloud', 'logs'));
  });
}

/// Windows 上刚写入的临时日志目录偶尔会短暂显示为非空。
/// 测试清理只做有界重试，最终仍失败也不影响下一条测试使用新的唯一目录。
Future<void> _deleteTempDirectory(Directory dir) async {
  for (var attempt = 0; attempt < 8; attempt++) {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 7) return;
      await Future<void>.delayed(Duration(milliseconds: 20 * (attempt + 1)));
    }
  }
}
