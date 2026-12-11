import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/cookie_header.dart';

void main() {
  test('Cookie 请求头只保留键值对并忽略属性', () {
    final cookies = parseCookieHeader(
      ' ylogin=556911; foo=bar=baz; Path=/; phpdisk_info=token; '
      'HttpOnly; Secure; SameSite=None',
    );

    expect(
      cookies,
      equals({'ylogin': '556911', 'foo': 'bar=baz', 'phpdisk_info': 'token'}),
    );
  });

  test('重复 Cookie 名保留最后一个值', () {
    expect(parseCookieHeader('foo=1; foo=2'), equals({'foo': '2'}));
  });

  test('Cookie 序列化保持键顺序并跳过空名称', () {
    expect(
      serializeCookieHeader({'ylogin': '556911', ' ': 'ignored', 'foo': 'bar'}),
      'ylogin=556911; foo=bar',
    );
  });
}
