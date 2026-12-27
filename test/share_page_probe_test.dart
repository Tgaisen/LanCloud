import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/share_page_probe.dart';

void main() {
  test('按页面脚本与目录结构识别旧版和新版文件夹', () {
    for (final html in [
      '<script>url:"/filemoreajax.php?file=123"</script>',
      '<script>url:"https://apifile2.woozooo.com/ajaxfolder.php?file=123"</script>',
      '<div id="infos"></div>',
      '<div class="mbx mbxfolder"></div>',
      '<div class="filemore"></div>',
    ]) {
      expect(
        classifyLanzouSharePage(html),
        LanzouSharePageKind.folder,
        reason: html,
      );
    }
  });

  test('文件下载页与密码入口识别为文件，风控空页保持未知', () {
    for (final html in [
      '<iframe src="/fn?abc"></iframe>',
      '<script>url:"https://apifile.lanzouw.com/ajaxfile.php?file=1"</script>',
      '<script>url:"ajaxfiles.php?file=1"</script>',
      '<div id="pwdload"></div>',
      '<div id="passwddiv"></div>',
      '<div class="filethetext">示例文件</div>',
      '<div>请输入密码</div>',
    ]) {
      expect(
        classifyLanzouSharePage(html),
        LanzouSharePageKind.file,
        reason: html,
      );
    }

    expect(
      classifyLanzouSharePage('<div class="off1"></div>'),
      LanzouSharePageKind.unknown,
    );
    expect(
      classifyLanzouSharePage('<html></html>'),
      LanzouSharePageKind.unknown,
    );
  });

  test('只允许带蓝奏特征的第三方跳转页进入解析', () {
    expect(looksLikeLanzouSharePage('<div id="infos"></div>'), isTrue);
    expect(
      looksLikeLanzouSharePage('<div class="off1">文件不存在或已取消分享</div>'),
      isTrue,
    );
    expect(looksLikeLanzouSharePage('<html><body>普通网页</body></html>'), isFalse);
  });
}
