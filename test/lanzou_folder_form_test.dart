import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/lanzou_folder_form.dart';

void main() {
  test('提取目录 AJAX 的全部静态字段并解析 JS 变量', () {
    const html = r'''
<script>
var a1b2c3 = '1700000000';
var d4e5f6 = 'abcdefghijklmnopqr';
$.ajax({
  url: 'https://api.example.com/ajaxfolder.php?file=123456',
  data: {
    'lx': 2,
    'fid': 123456,
    'uid': '1001',
    'puid': 'opaque-share-token',
    'pg': pgs,
    'rep': '0',
    't': a1b2c3,
    'k': d4e5f6,
    'up': 1,
    'ls': 1,
    'vip': 1,
    'pwd': pwd
  }
});
</script>
''';

    expect(lanzouFolderFormFields(html), {
      'lx': '2',
      'fid': '123456',
      'uid': '1001',
      'puid': 'opaque-share-token',
      'pg': '1',
      'rep': '0',
      't': '1700000000',
      'k': 'abcdefghijklmnopqr',
      'up': '1',
      'ls': '1',
      'vip': '1',
      'pwd': '',
    });
  });

  test('普通页面没有目录 AJAX 配置时返回空字段', () {
    expect(lanzouFolderFormFields('<html><body>普通页面</body></html>'), isMap);
    expect(lanzouFolderFormFields('<html></html>'), isEmpty);
  });
}
