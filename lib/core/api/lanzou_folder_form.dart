/// 解析分享目录页 AJAX 配置里的表单字段。
///
/// 新版密码目录除 `lx/fid/t/k` 外还会携带 `ls`、`webfoldersign` 等字段；
/// 少发字段时服务端可能把已提交密码的请求仍判为受保护。这里保留页面给出的
/// 静态字段，页码、重试计数和提取码由调用方按本次请求覆盖。
Map<String, String> lanzouFolderFormFields(String html) {
  final rawBlock = RegExp(
    r'''url\s*:\s*(['"])[^'"]*(?:filemoreajax|ajaxfolder)\.php[^'"]*\1[\s\S]*?data\s*:\s*\{([^}]+)\}''',
    caseSensitive: false,
  ).firstMatch(html)?.group(2);
  if (rawBlock == null) return const {};
  final result = <String, String>{};
  for (final match in RegExp(
    r'''['"](\w+)['"]\s*:\s*('(?:\\.|[^'])*'|"(?:\\.|[^"])*"|\d+|[A-Za-z_$][\w$]*)''',
  ).allMatches(rawBlock)) {
    final key = match.group(1)!;
    final raw = match.group(2)!;
    final value = _resolveFolderFieldValue(html, key, raw);
    if (value != null) result[key] = value;
  }
  return result;
}

String? _resolveFolderFieldValue(String html, String key, String raw) {
  if (raw.length >= 2 &&
      ((raw.startsWith("'") && raw.endsWith("'")) ||
          (raw.startsWith('"') && raw.endsWith('"')))) {
    return _decodeJsString(raw.substring(1, raw.length - 1));
  }
  if (RegExp(r'^\d+$').hasMatch(raw)) return raw;
  if (key == 'pwd') return '';
  if (raw == 'pgs') return '1';
  if (!RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(raw)) return null;
  final escaped = RegExp.escape(raw);
  final definition = RegExp(
    "(?:var|let|const)\\s+$escaped\\s*=\\s*(?:'([^']*)'|\"([^\"]*)\"|(\\d+))",
  ).firstMatch(html);
  if (definition == null) return null;
  final literal = definition.group(1) ?? definition.group(2);
  if (literal != null) return _decodeJsString(literal);
  return definition.group(3);
}

String _decodeJsString(String value) {
  return value
      .replaceAll(r'\/', '/')
      .replaceAll(r"\'", "'")
      .replaceAll(r'\"', '"')
      .replaceAll(r'\\', r'\');
}
