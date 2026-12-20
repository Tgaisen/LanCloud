import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/mcp/mcp_dart_host.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';

import 'support/mcp_test_support.dart';

void main() {
  test('回环服务校验令牌拒绝浏览器 Origin 并可发现和调用只读工具', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    final calls = <String>[];
    const token = 'test-mcp-access-token-0123456789abcdef';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: McpDriveService(gateway),
      onCall: (call) => calls.add(call.toolName),
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');

    final unauthorized = await _post(
      client,
      endpoint,
      _initialize,
      token: null,
    );
    expect(
      unauthorized.status,
      anyOf(401, 403),
      reason: '${unauthorized.status}: ${unauthorized.body}',
    );

    final browser = await _post(
      client,
      endpoint,
      _initialize,
      token: token,
      origin: 'https://example.invalid',
    );
    expect(
      browser.status,
      anyOf(401, 403),
      reason: '${browser.status}: ${browser.body}',
    );

    final initialized = await _post(
      client,
      endpoint,
      _initialize,
      token: token,
    );
    expect(
      initialized.status,
      200,
      reason: '${initialized.status}: ${initialized.body}',
    );
    final sessionId = initialized.headers.value('mcp-session-id');
    final initializeJson = _jsonObject(initialized.body);
    final initializeResult = (initializeJson['result'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(
      (initializeResult['serverInfo'] as Map<dynamic, dynamic>)['name'],
      'lancloud',
    );

    final notification = await _post(
      client,
      endpoint,
      const {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      token: token,
      sessionId: sessionId,
    );
    expect(notification.status, anyOf(200, 202));

    final listed = await _post(
      client,
      endpoint,
      const {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
      token: token,
      sessionId: sessionId,
    );
    final listResult =
        (_jsonObject(listed.body)['result'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    final tools = (listResult['tools'] as List<dynamic>)
        .map((item) => (item as Map<dynamic, dynamic>)['name'])
        .toList();
    expect(tools, ['list_accounts', 'list_drive_items', 'get_item']);

    final called = await _post(
      client,
      endpoint,
      const {
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {'name': 'list_accounts', 'arguments': <String, Object?>{}},
      },
      token: token,
      sessionId: sessionId,
    );
    final callResult =
        (_jsonObject(called.body)['result'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(callResult['isError'], isNot(true));
    final structured =
        (callResult['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    final accounts = structured['accounts'] as List<dynamic>;
    final account = (accounts.single as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(account['label'], '测试账号');
    expect(account['id'], matches(RegExp(r'^acct_[0-9a-f]{16}$')));
    expect(calls, ['list_accounts']);
  });
}

const Map<String, Object?> _initialize = {
  'jsonrpc': '2.0',
  'id': 1,
  'method': 'initialize',
  'params': {
    'protocolVersion': '2025-11-25',
    'capabilities': <String, Object?>{},
    'clientInfo': {'name': 'lancloud-test', 'version': '1.0.0'},
  },
};

Future<({int status, HttpHeaders headers, String body})> _post(
  HttpClient client,
  Uri endpoint,
  Map<String, Object?> payload, {
  required String? token,
  String? origin,
  String? sessionId,
}) async {
  final request = await client.postUrl(endpoint);
  request.headers.contentType = ContentType.json;
  request.headers.set(
    HttpHeaders.acceptHeader,
    'application/json, text/event-stream',
  );
  if (token != null) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
  }
  if (origin != null) request.headers.set('origin', origin);
  if (sessionId != null) {
    request.headers.set('mcp-session-id', sessionId);
  }
  request.write(jsonEncode(payload));
  final response = await request.close();
  final body = await utf8.decoder.bind(response).join();
  return (status: response.statusCode, headers: response.headers, body: body);
}

Map<String, dynamic> _jsonObject(String body) {
  final decoded = jsonDecode(body);
  expect(decoded, isA<Map<String, dynamic>>());
  return decoded as Map<String, dynamic>;
}
