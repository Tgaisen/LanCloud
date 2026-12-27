import 'dart:io';

final RegExp _officialLanzouHostPattern = RegExp(
  r'^(?:[a-z0-9-]+\.)*(?:lanzou[a-z]*|lan[zs]o[ux]|lanzn)\.(?:com|cn)$',
  caseSensitive: false,
);

/// 当前蓝奏官方及轮换域名。只用于跳过公网 DNS 校验和识别无需回退的链接。
bool isOfficialLanzouShareHost(String host) =>
    _officialLanzouHostPattern.hasMatch(host.toLowerCase());

/// 把主机名转成真正发请求前可接受的公网候选。
///
/// 这里只做同步、无需 DNS 的判断；实际请求前还会调用 [ensurePublicShareHost]
/// 检查解析出的全部地址，并在每一次重定向时重复检查。
bool isPlausiblePublicShareHost(String host) {
  var value = host.trim().toLowerCase();
  if (value.endsWith('.')) value = value.substring(0, value.length - 1);
  if (value.isEmpty) return false;
  if (isOfficialLanzouShareHost(value)) return true;
  final literal = InternetAddress.tryParse(value);
  if (literal != null) return isPublicInternetAddress(literal);
  if (value == 'localhost' ||
      value.endsWith('.localhost') ||
      value.endsWith('.local') ||
      value.endsWith('.internal') ||
      value.endsWith('.home.arpa') ||
      !value.contains('.')) {
    return false;
  }
  return RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
  ).hasMatch(value);
}

/// 请求第三方分享页、跳转目标或页面给出的接口前，确认主机只解析到公网地址。
Future<void> ensurePublicShareHost(String host) async {
  var value = host.trim().toLowerCase();
  if (value.endsWith('.')) value = value.substring(0, value.length - 1);
  if (isOfficialLanzouShareHost(value)) return;
  if (!isPlausiblePublicShareHost(value)) {
    throw FormatException('不允许访问本机、局域网或内网主机：$host');
  }
  final literal = InternetAddress.tryParse(value);
  if (literal != null) {
    if (!isPublicInternetAddress(literal)) {
      throw FormatException('不允许访问非公网地址：$host');
    }
    return;
  }
  final addresses = await InternetAddress.lookup(value)
      .timeout(const Duration(seconds: 4));
  if (addresses.isEmpty || !addresses.every(isPublicInternetAddress)) {
    throw FormatException('主机解析到了非公网地址：$host');
  }
}

/// IP 地址是否属于可路由的公网单播地址。
bool isPublicInternetAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 && bytes.length == 4) {
    return _isPublicIpv4(bytes);
  }
  if (address.type != InternetAddressType.IPv6 || bytes.length != 16) {
    return false;
  }
  final allZeroTo9 = bytes.sublist(0, 10).every((byte) => byte == 0);
  // ::/128 未指定地址与 ::1/128 回环。
  if (allZeroTo9 && bytes[10] == 0 && bytes[11] == 0) {
    if (bytes.sublist(12).every((byte) => byte == 0)) return false;
    if (bytes.sublist(12, 15).every((byte) => byte == 0) && bytes[15] == 1) {
      return false;
    }
  }
  // IPv4 映射（::ffff:a.b.c.d）和 IPv4 兼容（::a.b.c.d）按内嵌 IPv4 判断。
  if (allZeroTo9 &&
      ((bytes[10] == 0xff && bytes[11] == 0xff) ||
          (bytes[10] == 0 && bytes[11] == 0))) {
    return _isPublicIpv4(bytes.sublist(12));
  }
  // NAT64 常见前缀 64:ff9b::/96：按嵌入的 IPv4 判断。
  if (bytes[0] == 0x00 &&
      bytes[1] == 0x64 &&
      bytes[2] == 0xff &&
      bytes[3] == 0x9b &&
      bytes.sublist(4, 12).every((byte) => byte == 0)) {
    return _isPublicIpv4(bytes.sublist(12));
  }
  // fc00::/7 唯一本地、fe80::/10 链路本地、fec0::/10 站点本地、ff00::/8 组播。
  if ((bytes[0] & 0xfe) == 0xfc ||
      (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
      (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0) ||
      bytes[0] == 0xff) {
    return false;
  }
  // 2001:db8::/32 文档地址。
  if (bytes[0] == 0x20 &&
      bytes[1] == 0x01 &&
      bytes[2] == 0x0d &&
      bytes[3] == 0xb8) {
    return false;
  }
  return true;
}

bool _isPublicIpv4(List<int> bytes) {
  final a = bytes[0];
  final b = bytes[1];
  final c = bytes[2];
  if (a == 0 || a == 10 || a >= 224) return false;
  if (a == 100 && b >= 64 && b <= 127) return false;
  if (a == 127) return false;
  if (a == 169 && b == 254) return false;
  if (a == 172 && b >= 16 && b <= 31) return false;
  if (a == 192 && b == 0 && c == 0) return false;
  if (a == 192 && b == 0 && c == 2) return false;
  if (a == 192 && b == 168) return false;
  if (a == 198 && (b == 18 || b == 19)) return false;
  if (a == 198 && b == 51 && c == 100) return false;
  if (a == 203 && b == 0 && c == 113) return false;
  return true;
}
