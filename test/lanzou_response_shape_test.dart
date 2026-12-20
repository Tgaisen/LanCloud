import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this.bodies);

  final List<String> bodies;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await requestStream?.drain<void>();
    final body = bodies[(requests.length - 1).clamp(0, bodies.length - 1)];
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

({LanzouClient client, _ScriptedAdapter adapter}) _clientWith(
  List<String> bodies,
) {
  final adapter = _ScriptedAdapter(bodies);
  final client = LanzouClient(uid: '0')..dio.httpClientAdapter = adapter;
  return (client: client, adapter: adapter);
}

Matcher _throwsLanzouError(LanzouErrorCode code) =>
    throwsA(isA<LanzouException>().having((error) => error.code, 'code', code));

const _malformedInfoValues = <Object?>['not-a-map', <Object?>[]];

void main() {
  setUp(() => LanzouClient.requestInterval = Duration.zero);
  tearDown(
    () => LanzouClient.requestInterval = const Duration(milliseconds: 300),
  );

  for (final malformed in _malformedInfoValues) {
    final shape = malformed is List ? '列表' : '字符串';

    test('文件分享 info 为$shape时返回结构化错误', () async {
      final setup = _clientWith([
        jsonEncode({'info': malformed}),
      ]);

      await expectLater(
        setup.client.shareInfoOfFile('file-id'),
        _throwsLanzouError(LanzouErrorCode.fileShareInfoFailed),
      );
      expect(setup.adapter.requests.length, 1);
    });

    test('文件夹分享 info 为$shape时返回结构化错误', () async {
      final setup = _clientWith([
        jsonEncode({'zt': 1, 'info': malformed}),
      ]);

      await expectLater(
        setup.client.shareInfoOfFolder('folder-id'),
        _throwsLanzouError(LanzouErrorCode.folderShareInfoFailed),
      );
      expect(setup.adapter.requests.length, 1);
    });

    test('读取文件夹信息时 info 为$shape不会继续写回', () async {
      final descSetup = _clientWith([
        jsonEncode({'info': malformed}),
      ]);

      await expectLater(
        descSetup.client.setFolderDesc('folder-id', '新描述'),
        _throwsLanzouError(LanzouErrorCode.readFolderInfoFailed),
      );
      expect(
        descSetup.adapter.requests.length,
        1,
        reason: '读取失败后不应继续发送 task 4 保存请求',
      );

      final renameSetup = _clientWith([
        jsonEncode({'info': malformed}),
      ]);
      await expectLater(
        renameSetup.client.renameFolder('folder-id', '新名称'),
        _throwsLanzouError(LanzouErrorCode.readFolderInfoFailed),
      );
      expect(
        renameSetup.adapter.requests.length,
        1,
        reason: '重命名读取失败后也不应继续发送 task 4 保存请求',
      );
    });
  }

  test('合法 info 对象仍可解析文件分享信息', () async {
    final setup = _clientWith([
      jsonEncode({
        'info': {
          'is_newd': 'https://pan.lanzouo.com',
          'f_id': 'iabc123',
          'onof': 1,
          'pwd': 'secret',
          'name': 'fallback.zip',
        },
      }),
      jsonEncode({'text': 'archive.zip', 'info': '说明'}),
    ]);

    final info = await setup.client.shareInfoOfFile('file-id');

    expect(info.url, 'https://pan.lanzouo.com/iabc123');
    expect(info.pwd, 'secret');
    expect(info.name, 'archive.zip');
    expect(info.desc, '说明');
  });

  test('批量分享信息可跳过 task 12 详情请求', () async {
    final setup = _clientWith([
      jsonEncode({
        'info': {
          'is_newd': 'https://pan.lanzouo.com',
          'f_id': 'iabc123',
          'onof': 0,
          'pwd': '',
          'name': 'fallback.zip',
        },
      }),
    ]);

    final info = await setup.client.shareInfoOfFile(
      'file-id',
      withDetails: false,
    );

    expect(info.name, 'fallback.zip');
    expect(info.desc, isEmpty);
    expect(setup.adapter.requests, hasLength(1));
    expect(setup.adapter.requests.single.data, containsPair('task', 22));
  });

  test('重命名文件夹时保留 task 18 返回的原简介', () async {
    final setup = _clientWith([
      jsonEncode({
        'info': {'name': '旧文件夹', 'des': '原简介'},
      }),
      jsonEncode({'zt': 1}),
    ]);

    await setup.client.renameFolder('folder-id', '新文件夹');

    expect(setup.adapter.requests, hasLength(2));
    expect(setup.adapter.requests.first.data, containsPair('task', 18));
    expect(
      setup.adapter.requests.last.data,
      allOf(
        containsPair('task', 4),
        containsPair('folder_name', '新文件夹'),
        containsPair('folder_description', '原简介'),
      ),
    );
  });

  test('新建文件夹默认复用同名目录，MCP 可选择始终创建新 ID', () async {
    final existing = jsonEncode({
      'text': [
        {'fol_id': 'old-id', 'name': '同名目录', 'folder_des': ''},
      ],
      'info': <Object?>[],
    });
    final reuseSetup = _clientWith([existing]);

    expect(await reuseSetup.client.mkdir('-1', '同名目录'), 'old-id');
    expect(reuseSetup.adapter.requests, hasLength(1));

    final createSetup = _clientWith([
      existing,
      jsonEncode({'zt': 1}),
      jsonEncode({
        'text': [
          {'fol_id': 'old-id', 'name': '同名目录', 'folder_des': ''},
          {'fol_id': 'new-id', 'name': '同名目录', 'folder_des': ''},
        ],
        'info': <Object?>[],
      }),
    ]);

    expect(
      await createSetup.client.mkdir('-1', '同名目录', reuseExisting: false),
      'new-id',
    );
    expect(createSetup.adapter.requests, hasLength(3));
    expect(
      createSetup.adapter.requests[1].data,
      allOf(containsPair('task', 2), containsPair('folder_name', '同名目录')),
    );
  });
}
