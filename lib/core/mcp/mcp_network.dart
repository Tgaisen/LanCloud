import 'dart:io';

const String mcpLoopbackBindAddress = '127.0.0.1';
const String mcpAnyIpv4BindAddress = '0.0.0.0';

/// 是否为可对局域网开放的 IPv4 地址。
///
/// 只接受 RFC 1918 私有网段与 IPv4 链路本地网段；公网地址即使出现在本机
/// 网卡上也不会写入允许列表。
bool isMcpPrivateLanIpv4(String address) {
  final parts = address.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final part in parts) {
    if (part.isEmpty || !RegExp(r'^\d{1,3}$').hasMatch(part)) return false;
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return false;
    octets.add(value);
  }
  final first = octets[0];
  final second = octets[1];
  return first == 10 ||
      (first == 172 && second >= 16 && second <= 31) ||
      (first == 192 && second == 168) ||
      (first == 169 && second == 254);
}

/// 校验 MCP 请求来源；关闭局域网访问时只允许回环连接。
bool isMcpAllowedClientAddress(
  InternetAddress address, {
  required bool allowLanAccess,
}) {
  if (address.isLoopback) return true;
  if (!allowLanAccess || address.type != InternetAddressType.IPv4) {
    return false;
  }
  return isMcpPrivateLanIpv4(address.address);
}

/// 筛选出可展示、可接受连接的本机局域网 IPv4 地址。
List<String> normalizeMcpLanIpv4Addresses(Iterable<String> addresses) {
  final result = <String>{
    for (final address in addresses)
      if (isMcpPrivateLanIpv4(address)) address,
  }.toList(growable: false);
  result.sort();
  return result;
}

/// 列出当前机器可用的私有 / 链路本地 IPv4 地址。
Future<List<String>> resolveMcpLanIpv4Addresses() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return normalizeMcpLanIpv4Addresses([
      for (final interface in interfaces)
        for (final address in interface.addresses) address.address,
    ]);
  } catch (_) {
    return const [];
  }
}
