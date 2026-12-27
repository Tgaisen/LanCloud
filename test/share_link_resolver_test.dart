import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/share_link_resolver.dart';

final class _RecordingClient extends LanzouClient {
  _RecordingClient() : super(uid: '0');

  final List<String> calls = [];
  Object? error;
  LanzouShareResolution result = ResolvedLanzouFileShare(
    DirectFile(name: '示例文件.zip', url: 'https://example.invalid/file'),
  );

  @override
  Future<LanzouShareResolution> resolvePublicShareLink(
    String shareUrl, {
    String pwd = '',
    bool withDescription = false,
    bool enforcePublicNetwork = false,
    CancelToken? cancelToken,
  }) async {
    calls.add('$shareUrl:$pwd:$withDescription:$enforcePublicNetwork');
    final failure = error;
    if (failure != null) throw failure;
    return result;
  }
}

void main() {
  test('自定义域名目录直接交给统一页面解析，不按 URL 猜类型', () async {
    final client = _RecordingClient()
      ..result = ResolvedLanzouFolderShare(FolderShareDetail(name: '示例文件夹'));

    final result = await resolveLanzouShareLink(
      client,
      'https://pan.example.com/任意短码',
      pwd: '1234',
      withDescription: true,
      enforcePublicNetwork: true,
    );

    expect(result, isA<ResolvedLanzouFolderShare>());
    expect((result as ResolvedLanzouFolderShare).folder.name, '示例文件夹');
    expect(client.calls, ['https://pan.example.com/任意短码:1234:true:true']);
  });

  test('普通文件原样返回统一解析结果', () async {
    final client = _RecordingClient();

    final result = await resolveLanzouShareLink(
      client,
      'https://wwa.lanzoui.com/iabcdefg',
      pwd: '1234',
    );

    expect(result, isA<ResolvedLanzouFileShare>());
    expect((result as ResolvedLanzouFileShare).file.name, '示例文件.zip');
    expect(client.calls, ['https://wwa.lanzoui.com/iabcdefg:1234:false:false']);
  });

  test('密码异常直接传播，不再靠换一种解析器掩盖', () async {
    for (final failure in const [
      NeedPasswordException(),
      WrongPasswordException(),
    ]) {
      final client = _RecordingClient()..error = failure;

      await expectLater(
        resolveLanzouShareLink(client, 'https://pan.example.com/folder'),
        throwsA(same(failure)),
      );
      expect(client.calls, ['https://pan.example.com/folder::false:false']);
    }
  });
}
