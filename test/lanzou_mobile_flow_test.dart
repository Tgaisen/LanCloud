import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_client.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/api/share_page_probe.dart';

const _restriction = '含有测试限制，无法查看文件';
const _shareUrl = 'https://share.example.com/sample-file';
const _mobileShareHtml = '''
<html><head><title>文件网盘</title>
<meta name="description" content="文件大小：10.3 M" /></head><body>
<div class="md">* for *_2.5.12.apk</div>
<a href="/tp/#1" id="ddown">下载</a>
<script>const link = document.getElementById('ddown');
link.href = '/tp/sample-file?webtp=token';</script>
</body></html>
''';

const _mobileDownloadHtml = '''
<html><head><title>示例安装包.apk</title></head><body>
<div class="md">示例安装包.apk <span class="mtt">( 10.3 M )</span></div>
<div class="mf"><span class="mt2">时间:</span>2025-03-14
<span class="mt2">分享者:</span>示例分享者
<span class="mt2"><a href="/report">举报</a></span></div>
<div class="mdo">
<span>下载说明:</span>
<span>1,建议使用最快的网络比如电信，联通，移动等。</span>
<span>2,如果发现文件不能下载可以给我们反馈。</span>
</div>
<div class="mh"><a id="submit">下载( 10.3 M )</a></div>
<script>
var lanosso = '';
var vkjxld = 'https://download.example.com/file/';
if (typeof(killdns) == 'undefined') { var lanosso = '&lanosso2'; }
var hyggid = '?token+abc';
</script>
</body></html>
''';

final class _MobileFlowAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    requests.add(options);
    if (options.method == 'POST' && options.uri.path == '/file/ajax.php') {
      return ResponseBody.fromString(
        jsonEncode({'zt': 1, 'url': 'https://93.184.216.34/cdn/file.apk'}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.uri.host == 'download.example.com') {
      return ResponseBody.fromString(
        r'''<script>function down_r(){} $.ajax({url:'ajax.php',data:{'file':'f1','sign':'s1'}});</script>''',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      'x',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/octet-stream'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _MobileFlowClient extends LanzouClient {
  _MobileFlowClient() : super(uid: '0');

  final List<String> pageRequests = [];

  @override
  Future<SharePageDocument> fetchSharePageDocument(
    String url, {
    String? referer,
    String? userAgent,
    bool enforcePublicNetwork = false,
    CancelToken? cancelToken,
  }) async {
    pageRequests.add('${userAgent == null ? 'desktop' : 'mobile'}:$url');
    final uri = Uri.parse(url);
    if (userAgent == null) {
      return SharePageDocument(
        uri: uri,
        html:
            '<div class="off"><div class="off0"><div class="off1"></div></div>$_restriction</div>',
      );
    }
    if (uri.path.startsWith('/tp/')) {
      return SharePageDocument(uri: uri, html: _mobileDownloadHtml);
    }
    return SharePageDocument(uri: uri, html: _mobileShareHtml);
  }
}

final class _AlwaysRestrictedClient extends LanzouClient {
  _AlwaysRestrictedClient() : super(uid: '0');

  @override
  Future<SharePageDocument> fetchSharePageDocument(
    String url, {
    String? referer,
    String? userAgent,
    bool enforcePublicNetwork = false,
    CancelToken? cancelToken,
  }) async => SharePageDocument(
    uri: Uri.parse(url),
    html:
        '<div class="off"><div class="off0"><div class="off1"></div></div>$_restriction</div>',
  );
}

void main() {
  late Duration previousInterval;
  late Duration previousVerifyDelay;

  setUp(() {
    previousInterval = LanzouClient.requestInterval;
    previousVerifyDelay = LanzouClient.mobileVerificationDelay;
    LanzouClient.requestInterval = Duration.zero;
    LanzouClient.mobileVerificationDelay = Duration.zero;
    LanzouClient.configureUserAgents(desktop: '', mobile: '');
  });

  tearDown(() {
    LanzouClient.requestInterval = previousInterval;
    LanzouClient.mobileVerificationDelay = previousVerifyDelay;
    LanzouClient.configureUserAgents(desktop: '', mobile: '');
  });

  test('打开链接遇到桌面限制页会自动读取移动页元信息', () async {
    final client = _MobileFlowClient();

    final resolved = await client.resolvePublicShareLink(
      _shareUrl,
      withDescription: true,
    );

    expect(resolved, isA<ResolvedLanzouFileShare>());
    final file = (resolved as ResolvedLanzouFileShare).file;
    expect(file.name, '示例安装包.apk');
    expect(file.size, '10.3M');
    expect(file.time, '2025-03-14');
    expect(file.sharer, '示例分享者');
    expect(file.desc, isEmpty, reason: '蓝奏默认下载说明不应作为文件简介显示');
    expect(file.url, isEmpty, reason: '打开链接只取元信息，下载时再生成直链');
    expect(client.pageRequests, [
      'desktop:$_shareUrl',
      'mobile:$_shareUrl',
      'mobile:https://share.example.com/tp/sample-file?webtp=token',
    ]);
  });

  test('下载遇到桌面限制页会走移动下载页与二次验证取得直链', () async {
    LanzouClient.configureUserAgents(
      desktop: 'Configured-Desktop-UA',
      mobile: 'Configured-Mobile-UA',
    );
    final client = _MobileFlowClient();
    final adapter = _MobileFlowAdapter();
    client.dio.httpClientAdapter = adapter;

    final file = await client.resolveFileShare(
      _shareUrl,
      withDescription: true,
    );

    expect(file.name, '示例安装包.apk');
    expect(file.size, '10.3M');
    expect(file.time, '2025-03-14');
    expect(file.sharer, '示例分享者');
    expect(file.desc, isEmpty, reason: '蓝奏默认下载说明不应作为文件简介显示');
    expect(file.url, 'https://93.184.216.34/cdn/file.apk');
    final verify = adapter.requests.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(verify.uri.path, '/file/ajax.php');
    expect(verify.data, {'file': 'f1', 'el': '2', 'sign': 's1'});
    expect(verify.headers['Origin'], 'https://download.example.com');
    expect(
      adapter.requests.map((request) => request.headers['User-Agent']),
      everyElement('Configured-Desktop-UA'),
    );
  });

  test('移动页仍受限时原样显示服务端提示，不再报下载参数解析失败', () async {
    final client = _AlwaysRestrictedClient();

    await expectLater(
      client.resolveFileShare(_shareUrl),
      throwsA(
        isA<LanzouException>()
            .having((error) => error.message, 'message', _restriction)
            .having((error) => error.code, 'code', isNull),
      ),
    );
    await expectLater(
      client.fetchFileShareDetails(_shareUrl),
      throwsA(
        isA<LanzouException>().having(
          (error) => error.message,
          'message',
          _restriction,
        ),
      ),
    );
  });
}
