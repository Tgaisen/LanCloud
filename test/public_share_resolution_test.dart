import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/api/share_page_probe.dart';

final class _ProbeClient extends LanzouClient {
  _ProbeClient({required this.desktop, required this.mobile}) : super(uid: '0');

  final SharePageDocument desktop;
  final SharePageDocument mobile;
  final List<String> calls = [];
  ShareFolderPaging? lastPaging;
  Object? pagingError;

  @override
  Future<SharePageDocument> fetchSharePageDocument(
    String url, {
    String? referer,
    String? userAgent,
    bool enforcePublicNetwork = false,
    CancelToken? cancelToken,
  }) async {
    final mobileRequest = userAgent != null;
    calls.add('${mobileRequest ? 'mobile' : 'desktop'}:$url');
    return mobileRequest ? mobile : desktop;
  }

  @override
  Future<({List<ShareFileItem> files, bool hasMore})> fetchShareFolderFiles(
    ShareFolderPaging paging,
    int page, {
    CancelToken? cancelToken,
  }) async {
    lastPaging = paging;
    final error = pagingError;
    if (error != null) throw error;
    return (files: const <ShareFileItem>[], hasMore: false);
  }
}

String _folderHtml({required bool modernEndpoint}) {
  final endpoint = modernEndpoint
      ? "https://apifile2.woozooo.com/ajaxfolder.php?file=778899"
      : "/filemoreajax.php?file=778899";
  return '''
<html><head><title>私有资料</title></head><body>
<div id="infos"></div>
<script>
var a1b2c3 = '1234567890';
var d4e5f6 = 'abcdefghijklmnop';
data: { 'lx': '2', 'fid': '778899', 'uid': '10001', 'puid': '' },
url: '$endpoint'
</script>
</body></html>
''';
}

final class _RedirectAdapter implements HttpClientAdapter {
  _RedirectAdapter(this.location);

  static const _body = '<div id="infos"></div>';

  final String location;
  final List<Uri> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    requests.add(options.uri);
    if (requests.length == 1) {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [location],
        },
      );
    }
    return ResponseBody.fromString(
      _body,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('桌面风控页改用移动页面识别自定义域名文件夹，密码检查不参与类型判断', () async {
    final finalUri = Uri.parse('https://wwa.lanzoui.com/b00alias');
    final client = _ProbeClient(
      desktop: SharePageDocument(
        uri: finalUri,
        html: '<html><body>蓝奏云 访问过于频繁，请稍后再试</body></html>',
      ),
      mobile: SharePageDocument(
        uri: finalUri,
        html: '${_folderHtml(modernEndpoint: true)}<div id="pwdload"></div>',
      ),
    );

    await expectLater(
      client.resolvePublicShareLink('https://share.example.com/任意短码', pwd: ''),
      throwsA(isA<NeedPasswordException>()),
    );
    expect(client.calls, [
      'desktop:https://share.example.com/任意短码',
      'mobile:https://wwa.lanzoui.com/b00alias',
    ]);
    expect(client.lastPaging, isNull);
  });

  test('目录链接查询参数里的 pwd 会作为未单独传入时的提取码', () async {
    final uri = Uri.parse('https://share.example.com/b00pwd?pwd=from-query');
    final html = '${_folderHtml(modernEndpoint: true)}<div id="pwdload"></div>';
    final client = _ProbeClient(
      desktop: SharePageDocument(uri: uri, html: html),
      mobile: SharePageDocument(uri: uri, html: html),
    );

    final result = await client.resolvePublicShareLink(uri.toString());

    expect(result, isA<ResolvedLanzouFolderShare>());
    expect(client.lastPaging!.pwd, 'from-query');
  });

  test('自定义域名文件夹用最终页面主机和新版绝对目录接口解析文件列表', () async {
    final finalUri = Uri.parse('https://pan.lanzoum.com/b00alias');
    final client = _ProbeClient(
      desktop: SharePageDocument(
        uri: finalUri,
        html: '<html><body>请稍后再试</body></html>',
      ),
      mobile: SharePageDocument(
        uri: finalUri,
        html: _folderHtml(modernEndpoint: true),
      ),
    );

    final result = await client.resolvePublicShareLink(
      'https://short.example/folder',
      pwd: 'abcd',
      enforcePublicNetwork: true,
    );

    expect(result, isA<ResolvedLanzouFolderShare>());
    final folder = (result as ResolvedLanzouFolderShare).folder;
    expect(folder.name, '私有资料');
    final paging = client.lastPaging!;
    expect(paging.base, 'https://pan.lanzoum.com');
    expect(paging.referer, finalUri.toString());
    expect(paging.enforcePublicNetwork, isTrue);
    expect(
      paging.endpoint,
      'https://apifile2.woozooo.com/ajaxfolder.php?file=778899',
    );
    expect(
      paging.fallbackEndpoints,
      contains('https://w1.lanzn.com/filemoreajax.php?file=778899'),
    );
  });

  test('桌面页面已明确是目录时不额外请求移动模板', () async {
    final finalUri = Uri.parse('https://a.lanzouw.com/b710887');
    final client = _ProbeClient(
      desktop: SharePageDocument(
        uri: finalUri,
        html: '${_folderHtml(modernEndpoint: false)}<div id="passwddiv"></div>',
      ),
      mobile: SharePageDocument(uri: finalUri, html: '<html></html>'),
    );

    final result = await client.resolvePublicShareLink(
      'https://a.lanzouw.com/任意别名',
    );

    expect(result, isA<ResolvedLanzouFolderShare>());
    expect(client.calls, ['desktop:https://a.lanzouw.com/任意别名']);
    expect(
      client.lastPaging!.endpoint,
      'https://a.lanzouw.com/filemoreajax.php?file=778899',
    );
  });

  test('已知目录入口遇到桌面风控页也会用移动页面回退', () async {
    final finalUri = Uri.parse('https://pan.lanzoui.com/b66477');
    final client = _ProbeClient(
      desktop: SharePageDocument(
        uri: finalUri,
        html: '<div class="off1"></div>',
      ),
      mobile: SharePageDocument(
        uri: finalUri,
        html: _folderHtml(modernEndpoint: false),
      ),
    );

    final folder = await client.resolveFolderShare(
      'https://pan.lanzoui.com/b66477',
    );

    expect(folder.name, '私有资料');
    expect(client.calls, [
      'desktop:https://pan.lanzoui.com/b66477',
      'mobile:https://pan.lanzoui.com/b66477',
    ]);
  });

  test('目录密码错误原样传播，不被文件流程覆盖', () async {
    final uri = Uri.parse('https://example.com/folder');
    final client = _ProbeClient(
      desktop: SharePageDocument(
        uri: uri,
        html: _folderHtml(modernEndpoint: false),
      ),
      mobile: SharePageDocument(uri: uri, html: '<html></html>'),
    )..pagingError = const WrongPasswordException();

    await expectLater(
      client.resolvePublicShareLink('https://example.com/folder', pwd: 'bad'),
      throwsA(isA<WrongPasswordException>()),
    );
  });

  test('普通公网网页不会因为无法识别而进入文件解析', () async {
    final uri = Uri.parse('https://share.example.com/page');
    final client = _ProbeClient(
      desktop: SharePageDocument(uri: uri, html: '<html>普通网页</html>'),
      mobile: SharePageDocument(uri: uri, html: '<html>普通网页</html>'),
    );

    await expectLater(
      client.resolvePublicShareLink('https://share.example.com/page'),
      throwsA(
        isA<LanzouException>().having(
          (error) => error.code,
          'code',
          LanzouErrorCode.sharePageParseFailed,
        ),
      ),
    );
  });

  test('短链逐跳跟随到蓝奏主机并保留最终地址', () async {
    final previous = LanzouClient.requestInterval;
    LanzouClient.requestInterval = Duration.zero;
    addTearDown(() => LanzouClient.requestInterval = previous);
    final adapter = _RedirectAdapter('https://wwa.lanzoui.com/b00short');
    final client = LanzouClient(uid: '0')..dio.httpClientAdapter = adapter;

    final document = await client.fetchSharePageDocument(
      'https://93.184.216.34/short',
      enforcePublicNetwork: true,
    );

    expect(document.uri.toString(), 'https://wwa.lanzoui.com/b00short');
    expect(document.html, contains('id="infos"'));
    expect(adapter.requests.map((uri) => uri.host), [
      '93.184.216.34',
      'wwa.lanzoui.com',
    ]);
  });

  test('公网短链跳转到本机或私网时在发请求前拦截', () async {
    final previous = LanzouClient.requestInterval;
    LanzouClient.requestInterval = Duration.zero;
    addTearDown(() => LanzouClient.requestInterval = previous);
    final adapter = _RedirectAdapter('http://127.0.0.1/private');
    final client = LanzouClient(uid: '0')..dio.httpClientAdapter = adapter;

    await expectLater(
      client.fetchSharePageDocument(
        'https://93.184.216.34/short',
        enforcePublicNetwork: true,
      ),
      throwsA(
        isA<LanzouException>().having(
          (error) => error.code,
          'code',
          LanzouErrorCode.resolveShareFailed,
        ),
      ),
    );
    expect(adapter.requests, hasLength(1));
  });

  test('普通界面解析也拒绝直接输入本机或私网字面量', () async {
    final adapter = _RedirectAdapter('https://wwa.lanzoui.com/unused');
    final client = LanzouClient(uid: '0')..dio.httpClientAdapter = adapter;

    for (final url in ['http://127.0.0.1/a', 'http://192.168.1.8/a']) {
      await expectLater(
        client.fetchSharePageDocument(url),
        throwsA(isA<LanzouException>()),
        reason: url,
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('界面普通解析不做 DNS 公网复检，代理 fake-IP 场景不被误拦', () async {
    final previous = LanzouClient.requestInterval;
    LanzouClient.requestInterval = Duration.zero;
    addTearDown(() => LanzouClient.requestInterval = previous);
    final adapter = _RedirectAdapter('http://cdn.example.com/cdn-file');
    final client = LanzouClient(uid: '0')..dio.httpClientAdapter = adapter;

    final document = await client.fetchSharePageDocument(
      'https://93.184.216.34/short',
    );

    expect(document.uri.host, 'cdn.example.com');
    expect(adapter.requests, hasLength(2));
  });
}
