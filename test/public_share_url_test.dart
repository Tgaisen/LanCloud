import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/public_share_url.dart';

void main() {
  test('识别蓝奏官方及轮换域名，不把优享版和仿冒后缀算进去', () {
    for (final host in [
      'wwa.lanzoui.com',
      'pan.lanzoux.com',
      'a.lanzouw.com',
      'wwaqg.lanzouu.com',
      'wow2333.lanzn.com',
      'wwc.lanzoub.cn',
    ]) {
      expect(isOfficialLanzouShareHost(host), isTrue, reason: host);
    }
    for (final host in [
      'www.ilanzou.com',
      'lanzoui.com.evil.example',
      'lanzou-evil.com',
      'notlanzn.com',
      'short.example.com',
    ]) {
      expect(isOfficialLanzouShareHost(host), isFalse, reason: host);
    }
  });

  test('同步校验接受公网域名和公网 IP，拒绝本机、私网与单标签主机', () {
    for (final host in ['share.example.com', 'short.example.net', '8.8.8.8']) {
      expect(isPlausiblePublicShareHost(host), isTrue, reason: host);
    }
    for (final host in [
      'localhost',
      'service.local',
      'printer.internal',
      'intranet',
      '127.0.0.1',
      '10.0.0.8',
      '172.16.0.1',
      '192.168.1.1',
      '169.254.169.254',
      '::1',
      'fc00::1',
      'fe80::1',
    ]) {
      expect(isPlausiblePublicShareHost(host), isFalse, reason: host);
    }
  });

  test('IP 公网判断覆盖 IPv4、IPv6、映射地址和保留网段', () {
    const publicAddresses = [
      '8.8.8.8',
      '1.1.1.1',
      '2606:4700:4700::1111',
      '::ffff:8.8.8.8',
      '64:ff9b::808:808',
    ];
    const nonPublicAddresses = [
      '0.0.0.0',
      '10.1.2.3',
      '100.64.0.1',
      '127.0.0.1',
      '169.254.10.20',
      '172.31.255.254',
      '192.0.2.1',
      '192.168.10.20',
      '198.18.0.1',
      '198.51.100.1',
      '203.0.113.1',
      '224.0.0.1',
      '255.255.255.255',
      '::',
      '::1',
      'fc00::1',
      'fe80::1',
      'fec0::1',
      'ff02::1',
      '2001:db8::1',
      '::ffff:127.0.0.1',
      '64:ff9b::a00:1',
    ];

    for (final raw in publicAddresses) {
      final address = InternetAddress.tryParse(raw)!;
      expect(isPublicInternetAddress(address), isTrue, reason: raw);
    }
    for (final raw in nonPublicAddresses) {
      final address = InternetAddress.tryParse(raw)!;
      expect(isPublicInternetAddress(address), isFalse, reason: raw);
    }
  });
}
