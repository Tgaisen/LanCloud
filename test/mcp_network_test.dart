import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_network.dart';

void main() {
  test('局域网地址只接受私有和链路本地 IPv4', () {
    for (final address in [
      '10.0.0.1',
      '10.255.255.255',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.20',
      '169.254.10.20',
    ]) {
      expect(isMcpPrivateLanIpv4(address), isTrue, reason: address);
    }
    for (final address in [
      '127.0.0.1',
      '172.15.255.255',
      '172.32.0.1',
      '192.169.1.1',
      '8.8.8.8',
      '100.64.0.1',
      '::1',
      'not-an-ip',
    ]) {
      expect(isMcpPrivateLanIpv4(address), isFalse, reason: address);
    }
  });

  test('客户端来源校验在关闭局域网访问时只放行回环地址', () {
    final loopback = InternetAddress.loopbackIPv4;
    final lan = InternetAddress('192.168.1.30');
    final public = InternetAddress('8.8.8.8');

    expect(isMcpAllowedClientAddress(loopback, allowLanAccess: false), isTrue);
    expect(isMcpAllowedClientAddress(lan, allowLanAccess: false), isFalse);
    expect(isMcpAllowedClientAddress(lan, allowLanAccess: true), isTrue);
    expect(isMcpAllowedClientAddress(public, allowLanAccess: true), isFalse);
  });

  test('规范化局域网地址会去重、排序并过滤公网地址', () {
    expect(
      normalizeMcpLanIpv4Addresses([
        '192.168.1.20',
        '8.8.8.8',
        '10.0.0.2',
        '192.168.1.20',
        '127.0.0.1',
      ]),
      ['10.0.0.2', '192.168.1.20'],
    );
  });
}
