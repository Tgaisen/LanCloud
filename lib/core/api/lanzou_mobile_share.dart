/// 从蓝奏 `off1` 提示页提取服务端原文，例如风控或内容限制原因。
String? lanzouShareRestrictionMessage(String html) {
  final lower = html.toLowerCase();
  // 正常目录/密码表单也会复用 off1 图形和提示节点；这类页面不是整页内容限制，
  // 不能让隐藏的密码提示提前截断目录解析。
  if (looksLikeLanzouMobileShareFile(html) ||
      lower.contains('filemoreajax') ||
      lower.contains('ajaxfolder.php') ||
      lower.contains('id="infos"') ||
      lower.contains("id='infos'") ||
      lower.contains('id="pwdload"') ||
      lower.contains("id='pwdload'") ||
      lower.contains('id="passwddiv"') ||
      lower.contains("id='passwddiv'")) {
    return null;
  }
  final match = RegExp(
    r'''class=["']off1["'][^>]*>\s*</div>\s*</div>\s*([^<]{2,160})<''',
    dotAll: true,
    caseSensitive: false,
  ).firstMatch(html);
  final message = _decodeHtml(match?.group(1) ?? '').trim();
  return message.isEmpty ? null : message;
}

/// 是否是带下载入口的移动版文件分享页。
bool looksLikeLanzouMobileShareFile(String html) {
  final lower = html.toLowerCase();
  return lower.contains('id="ddown"') ||
      lower.contains("id='ddown'") ||
      lower.contains('id="downurl"') ||
      lower.contains("id='downurl'");
}

/// 从移动版分享页提取 `/tp/` 下载页地址。
///
/// 新模板会把锚点先写成 `#` 占位，再由脚本写入带 `webtp` 的真实地址；
/// 因此脚本赋值优先于 DOM 上的占位链接。
String? lanzouMobileDownloadPageUrl(String html, Uri pageUri) {
  final rawCandidates = <String>[];
  for (final match in RegExp(
    r'''(?:link|submit)\s*\.\s*href\s*=\s*(['"])(.*?)\1''',
    dotAll: true,
    caseSensitive: false,
  ).allMatches(html)) {
    rawCandidates.add(match.group(2) ?? '');
  }
  for (final pattern in const [
    r'''<a\b[^>]*\bhref=["']([^"']+)["'][^>]*\bid=["'](?:downurl|ddown)["']''',
    r'''<a\b[^>]*\bid=["'](?:downurl|ddown)["'][^>]*\bhref=["']([^"']+)["']''',
  ]) {
    for (final match in RegExp(
      pattern,
      dotAll: true,
      caseSensitive: false,
    ).allMatches(html)) {
      rawCandidates.add(match.group(1) ?? '');
    }
  }
  for (final raw in rawCandidates) {
    final value = _decodeHtml(raw).trim();
    if (value.isEmpty || value == '#' || value == '##') continue;
    final resolved = pageUri.resolve(value).removeFragment();
    if (resolved.scheme != 'http' && resolved.scheme != 'https') continue;
    if (resolved.host.isEmpty) continue;
    // /tp/#123 只是旧锚点占位，真正地址必须带有查询参数或不是纯占位锚点。
    if (value.contains('#') && !value.contains('?')) continue;
    return resolved.toString();
  }
  return null;
}

/// 移动下载页里组成中转地址的候选：`vkjxld + hyggid + lanosso`。
///
/// 页面脚本会按外部 `kdns` 是否定义选择不同基础域名。静态解析无法执行外部脚本，
/// 因此先用最后一次 `vkjxld` 赋值（与当前页面默认分支一致），再保留较早赋值作回退。
List<String> lanzouMobileJumpUrls(String html) {
  final bases = _jsStringAssignments(html, 'vkjxld')
      .where(
        (value) => value.startsWith('http://') || value.startsWith('https://'),
      )
      .toList()
      .reversed
      .toSet();
  final queries = _jsStringAssignments(
    html,
    'hyggid',
  ).where((value) => value.isNotEmpty).toList();
  if (bases.isEmpty || queries.isEmpty) return const [];
  final query = queries.last;
  final suffixes = _jsStringAssignments(html, 'lanosso');
  final suffix = suffixes.firstWhere(
    (value) => value.isNotEmpty,
    orElse: () => '',
  );
  final result = <String>[];
  for (final base in bases) {
    for (final tail in [suffix, '']) {
      final raw = '$base$query$tail';
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        continue;
      }
      if (!result.contains(raw)) result.add(raw);
      if (tail.isEmpty) break;
    }
  }
  return result;
}

/// 从“验证并下载”页面读取二次验证所需的 `file` 与 `sign`。
({String file, String sign})? lanzouMobileVerifyFields(String html) {
  String? read(String name) {
    final match = RegExp(
      "['\"]$name['\"]\\s*:\\s*(['\"])([^'\"]+)\\1",
      caseSensitive: false,
    ).firstMatch(html);
    final value = _decodeJsString(match?.group(2) ?? '').trim();
    return value.isEmpty ? null : value;
  }

  final file = read('file');
  final sign = read('sign');
  if (file == null || sign == null) return null;
  return (file: file, sign: sign);
}

List<String> _jsStringAssignments(String html, String name) {
  final escaped = RegExp.escape(name);
  final pattern = RegExp(
    "(?<![\\w\$.])(?:(?:var|let|const)\\s+)?$escaped\\s*=\\s*(?:'([^']*)'|\"([^\"]*)\")",
    dotAll: true,
    caseSensitive: false,
  );
  final values = <String>[];
  for (final match in pattern.allMatches(html)) {
    final raw = match.group(1) ?? match.group(2) ?? '';
    values.add(_decodeJsString(raw));
  }
  return values;
}

String _decodeJsString(String value) {
  return value
      .replaceAll(r'\/', '/')
      .replaceAll(r"\'", "'")
      .replaceAll(r'\"', '"')
      .replaceAll(r'\\', r'\');
}

String _decodeHtml(String value) {
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#039;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&');
}
