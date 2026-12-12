/// Cookie 请求头里不属于 Cookie 键值对的属性名。
const _cookieAttributeNames = {
  'path',
  'domain',
  'expires',
  'max-age',
  'samesite',
  'secure',
  'httponly',
  'priority',
  'partitioned',
};

/// 解析 `name=value; ...` 形式的 Cookie 请求头。
///
/// 用户手动粘贴的整段 Cookie 可能包含 Path、Expires 等属性；这些属性不是
/// 独立 Cookie。同名的后者覆盖前者，与现有 WebView 写入行为保持一致。
Map<String, String> parseCookieHeader(String rawCookie) {
  final cookies = <String, String>{};
  for (final part in rawCookie.split(';')) {
    final separator = part.indexOf('=');
    if (separator <= 0) continue;
    final name = part.substring(0, separator).trim();
    if (name.isEmpty || _cookieAttributeNames.contains(name.toLowerCase())) {
      continue;
    }
    cookies[name] = part.substring(separator + 1).trim();
  }
  return cookies;
}

/// 把 Cookie 键值对序列化为请求头。
String serializeCookieHeader(Map<String, String> cookies) {
  return [
    for (final MapEntry(:key, :value) in cookies.entries)
      if (key.trim().isNotEmpty) '${key.trim()}=${value.trim()}',
  ].join('; ');
}
