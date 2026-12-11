import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/lanzou_mobile_profile_compat.dart';

void main() {
  test('移动端个人中心兼容脚本补齐 Toast 与浏览器存储', () {
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains('shellApi.toast = function'),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains('apiLib.setStorage = function'),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains('apiLib.getStorage = function'),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains('window.localStorage'),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains("window.jQuery('.pwd6').text('保存')"),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      isNot(contains('os.localStorage')),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains(lanzouMobileProfileToastHandler),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      contains('channel.postMessage(message)'),
    );
    expect(
      lanzouMobileProfileCompatibilityScript,
      isNot(contains('flutter_inappwebview')),
    );
  });

  test('Toast 只接受非空字符串并去除首尾空白', () {
    expect(lanzouMobileProfileToastMessage(const []), isNull);
    expect(lanzouMobileProfileToastMessage(const [42]), isNull);
    expect(lanzouMobileProfileToastMessage(const ['   ']), isNull);
    expect(lanzouMobileProfileToastMessage(const ['  保存成功  ']), '保存成功');
  });
}
