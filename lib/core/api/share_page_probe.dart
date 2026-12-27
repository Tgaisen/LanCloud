import 'lanzou_mobile_share.dart';

/// 分享页的一次响应：保留跳转后的最终地址，供目录接口和相对资源解析使用。
class SharePageDocument {
  const SharePageDocument({required this.uri, required this.html});

  final Uri uri;
  final String html;
}

/// 分享页本身能证明的项目类型；页面被风控或模板未知时为 [unknown]。
enum LanzouSharePageKind { file, folder, unknown }

/// 只根据页面内容识别分享类型，不根据域名或路径猜测。
///
/// 目录页的脚本会请求文件列表，并带有目录根节点；文件页则包含下载 iframe、
/// 下载脚本或密码入口。先判目录，避免页面其它位置偶然出现文件下载字样。
LanzouSharePageKind classifyLanzouSharePage(String html) {
  final lower = html.toLowerCase();
  if (_hasFolderMarkers(lower)) return LanzouSharePageKind.folder;
  if (_hasFileMarkers(lower)) return LanzouSharePageKind.file;
  return LanzouSharePageKind.unknown;
}

bool _hasFolderMarkers(String lower) {
  if (lower.contains('filemoreajax') ||
      lower.contains('ajaxfolder.php') ||
      lower.contains('mbxfolder') ||
      lower.contains('file_more')) {
    return true;
  }
  return RegExp(
    r'''id\s*=\s*["']infos["']|class\s*=\s*["'][^"']*\b(?:filemore|mbxfolder)\b''',
  ).hasMatch(lower);
}

bool _hasFileMarkers(String lower) {
  return lower.contains('id="ddown"') ||
      lower.contains("id='ddown'") ||
      lower.contains('id="downurl"') ||
      lower.contains("id='downurl'") ||
      lower.contains('<iframe') ||
      lower.contains('ajaxfile.php') ||
      lower.contains('ajaxfiles.php') ||
      lower.contains('ajaxm.php') ||
      lower.contains('id="pwdload"') ||
      lower.contains("id='pwdload'") ||
      lower.contains('id="passwddiv"') ||
      lower.contains("id='passwddiv'") ||
      lower.contains('down_p') ||
      lower.contains('filethetext') ||
      lower.contains('n_box_des') ||
      lower.contains('appinfotime') ||
      lower.contains('请输入密码');
}

/// 页面是否具有可以确认属于蓝奏分享页的特征（包括已失效提示页）。
///
/// 用于第三方短链、自定义域名：跳转后的页面必须仍是蓝奏页面，不能把任意
/// 公网网页交给后续解析器。
bool looksLikeLanzouSharePage(String html) {
  if (looksLikeLanzouMobileShareFile(html)) return true;
  if (classifyLanzouSharePage(html) != LanzouSharePageKind.unknown) return true;
  final lower = html.toLowerCase();
  return lower.contains('蓝奏云') ||
      lower.contains('lanzou') ||
      lower.contains('lanzn') ||
      lower.contains('class="off1"') ||
      lower.contains("class='off1'") ||
      lower.contains('文件不存在') ||
      lower.contains('文件取消') ||
      lower.contains('取消分享') ||
      lower.contains('地址错误') ||
      lower.contains('来晚');
}
