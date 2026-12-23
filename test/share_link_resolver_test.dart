import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/share_link_resolver.dart';

final class _RecordingClient extends LanzouClient {
  _RecordingClient() : super(uid: '0');

  final List<String> calls = [];
  Object? fileError;
  Object? folderError;
  DirectFile file = DirectFile(
    name: '示例文件.zip',
    url: 'https://example.invalid/file',
  );
  FolderShareDetail folder = FolderShareDetail(name: '示例文件夹');

  @override
  Future<DirectFile> resolveFileShare(
    String shareUrl, {
    String pwd = '',
    bool withDescription = false,
    CancelToken? cancelToken,
  }) async {
    calls.add('file:$pwd:$withDescription');
    final error = fileError;
    if (error != null) throw error;
    return file;
  }

  @override
  Future<FolderShareDetail> resolveFolderShare(
    String shareUrl, {
    String pwd = '',
    CancelToken? cancelToken,
  }) async {
    calls.add('folder:$pwd');
    final error = folderError;
    if (error != null) throw error;
    return folder;
  }
}

void main() {
  test('仅常见的蓝奏云 /b 链接被预判为文件夹', () {
    expect(
      looksLikeLanzouFolderShareLink('https://wwa.lanzoui.com/b0abcdefghij'),
      isTrue,
    );
    expect(
      looksLikeLanzouFolderShareLink('https://wwa.lanzoui.com/s/b0abcdefghij'),
      isTrue,
    );
    expect(
      looksLikeLanzouFolderShareLink('https://wwa.lanzoui.com/iabcdefg'),
      isFalse,
    );
    expect(
      looksLikeLanzouFolderShareLink('https://pan.example.com/b0abcdefghij'),
      isFalse,
    );
  });

  test('形似文件夹的链接只调用文件夹解析', () async {
    final client = _RecordingClient();

    final result = await resolveLanzouShareLink(
      client,
      'https://wwa.lanzoui.com/b0abcdefghij',
      pwd: '1234',
    );

    expect(result, isA<ResolvedLanzouFolderShare>());
    expect((result as ResolvedLanzouFolderShare).folder.name, '示例文件夹');
    expect(client.calls, ['folder:1234']);
  });

  test('普通文件链接文件解析成功后不回退到文件夹', () async {
    final client = _RecordingClient();

    final result = await resolveLanzouShareLink(
      client,
      'https://wwa.lanzoui.com/iabcdefg',
      pwd: '1234',
      withDescription: true,
    );

    expect(result, isA<ResolvedLanzouFileShare>());
    expect((result as ResolvedLanzouFileShare).file.name, '示例文件.zip');
    expect(client.calls, ['file:1234:true']);
  });

  test('文件解析遇到非密码业务异常时回退到文件夹解析', () async {
    final client = _RecordingClient()
      ..fileError = const LanzouException(
        '分享页结构解析失败',
        code: LanzouErrorCode.sharePageParseFailed,
      );

    final result = await resolveLanzouShareLink(
      client,
      'https://wwa.lanzoui.com/iabcdefg',
      pwd: '1234',
    );

    expect(result, isA<ResolvedLanzouFolderShare>());
    expect(client.calls, ['file:1234:false', 'folder:1234']);
  });

  test('文件解析的密码异常不会靠回退文件夹掩盖', () async {
    for (final error in const [
      NeedPasswordException(),
      WrongPasswordException(),
    ]) {
      final client = _RecordingClient()..fileError = error;

      await expectLater(
        resolveLanzouShareLink(client, 'https://wwa.lanzoui.com/iabcdefg'),
        throwsA(same(error)),
      );
      expect(client.calls, ['file::false']);
    }
  });
}
