import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_mobile_share.dart';

void main() {
  test('从 off1 提示页提取服务端原文并解码实体', () {
    const html = '''
<div class="off"><div class="off0"><div class="off1"></div></div>
含有测试限制 &amp; 无法查看文件</div>
''';
    expect(lanzouShareRestrictionMessage(html), '含有测试限制 & 无法查看文件');
    expect(lanzouShareRestrictionMessage('<div class="off1"></div>'), isNull);
  });

  test('识别移动文件页并优先采用脚本写入的真实下载页地址', () {
    const html = '''
<a href="/tp/#123" id="ddown">下载</a>
<script>const link = document.getElementById('ddown');
link.href = '/tp/sample?webtp=token&amp;part=1';</script>
''';
    final uri = Uri.parse('https://share.example.com/sample');

    expect(looksLikeLanzouMobileShareFile(html), isTrue);
    expect(
      lanzouMobileDownloadPageUrl(html, uri),
      'https://share.example.com/tp/sample?webtp=token&part=1',
    );
  });

  test('按最后一次基础域名赋值生成移动中转地址候选', () {
    const html = '''
<script>
var lanosso = '';
var vkjxld = 'https://first.example/file/';
if (typeof(killdns) == 'undefined') { var lanosso = '&lanosso2'; }
if (typeof(killdns2) == 'undefined') { var vkjxld = 'https://last.example:661/file/'; }
var hyggid = '?token+abc';
</script>
''';

    expect(lanzouMobileJumpUrls(html), [
      'https://last.example:661/file/?token+abc&lanosso2',
      'https://last.example:661/file/?token+abc',
      'https://first.example/file/?token+abc&lanosso2',
      'https://first.example/file/?token+abc',
    ]);
  });

  test('读取验证页的 file 与 sign', () {
    const html = r'''
<script>
$.ajax({ data: { 'file':'abc_123','el':2,'sign':'sig+456' } });
</script>
''';
    final fields = lanzouMobileVerifyFields(html);

    expect(fields, isNotNull);
    expect(fields!.file, 'abc_123');
    expect(fields.sign, 'sig+456');
    expect(lanzouMobileVerifyFields('<script></script>'), isNull);
  });
}
