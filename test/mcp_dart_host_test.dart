import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/mcp/mcp_access_mode.dart';
import 'package:lancloud/core/mcp/mcp_dart_host.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';
import 'package:lancloud/core/mcp/mcp_sensitive_access_service.dart';
import 'package:lancloud/l10n/app_localizations.dart';
import 'package:lancloud/core/upload_policy.dart';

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
    var languageSetting = 'en';
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'test-mcp-access-token-0123456789abcdef';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      writeMode: McpAccessMode.askEveryTime,
      language: () => languageSetting,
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
    expect(initializeResult['instructions'], en.mcpInstructions);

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
    expect(tools, [
      'list_accounts',
      'get_account_info',
      'list_drive_items',
      'get_item',
      'search_items',
      'resolve_share_link',
      'prepare_drive_request',
      'get_drive_request',
      'apply_drive_request',
    ]);
    final firstTool =
        ((listResult['tools'] as List<dynamic>).first as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(firstTool['title'], en.mcpToolTitleListAccounts);
    expect(firstTool['description'], en.mcpToolDescListAccounts);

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
    final prepared = await _post(
      client,
      endpoint,
      const {
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': {
          'name': 'prepare_drive_request',
          'arguments': {
            'actions': [
              {
                'type': 'create_folder',
                'parent_id': '-1',
                'new_name': '协议测试文件夹',
              },
            ],
          },
        },
      },
      token: token,
      sessionId: sessionId,
    );
    final preparedResult =
        (_jsonObject(prepared.body)['result'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(preparedResult['isError'], isNot(true));
    final planJson =
        (preparedResult['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    final planId = planJson['request_id'] as String;
    expect(planJson['status'], 'pending_confirmation');

    languageSetting = 'zh';
    final unconfirmed = await _post(
      client,
      endpoint,
      {
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'tools/call',
        'params': {
          'name': 'apply_drive_request',
          'arguments': {'request_id': planId},
        },
      },
      token: token,
      sessionId: sessionId,
    );
    final unconfirmedResult =
        (_jsonObject(unconfirmed.body)['result'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(unconfirmedResult['isError'], isTrue);
    expect(
      (unconfirmedResult['structuredContent']
          as Map<dynamic, dynamic>)['error'],
      allOf(
        containsPair('code', 'confirmation_required'),
        containsPair('message', zh.mcpErrorConfirmationRequired),
      ),
    );
    expect(gateway.mutations, isEmpty);

    writes.approve(planId);
    final applied = await _post(
      client,
      endpoint,
      {
        'jsonrpc': '2.0',
        'id': 6,
        'method': 'tools/call',
        'params': {
          'name': 'apply_drive_request',
          'arguments': {'request_id': planId},
        },
      },
      token: token,
      sessionId: sessionId,
    );
    final appliedResult =
        (_jsonObject(applied.body)['result'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(appliedResult['isError'], isNot(true));
    final appliedJson =
        (appliedResult['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(appliedJson['status'], 'completed');
    expect(gateway.mutations, ['createFolder', '-1:协议测试文件夹:']);

    languageSetting = 'en';
    final finished = await _post(
      client,
      endpoint,
      {
        'jsonrpc': '2.0',
        'id': 7,
        'method': 'tools/call',
        'params': {
          'name': 'apply_drive_request',
          'arguments': {'request_id': planId},
        },
      },
      token: token,
      sessionId: sessionId,
    );
    final finishedResult =
        (_jsonObject(finished.body)['result'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(
      (finishedResult['structuredContent'] as Map<dynamic, dynamic>)['error'],
      allOf(
        containsPair('code', 'request_finished'),
        containsPair('message', en.mcpErrorRequestFinished),
      ),
    );
    expect(calls, [
      'list_accounts',
      'prepare_drive_request',
      'apply_drive_request',
      'apply_drive_request',
      'apply_drive_request',
    ]);
  });

  test('MCP 工具错误消息跟随当前界面语言且保留稳定错误码', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    final en = lookupAppLocalizations(const Locale('en'));
    final messages = <(String, String, String)>[
      ('busy', zh.mcpErrorBusy, en.mcpErrorBusy),
      ('no_account', zh.mcpErrorNoAccount, en.mcpErrorNoAccount),
      (
        'no_active_account',
        zh.mcpErrorNoActiveAccount,
        en.mcpErrorNoActiveAccount,
      ),
      (
        'account_not_found',
        zh.mcpErrorAccountNotFound,
        en.mcpErrorAccountNotFound,
      ),
      (
        'invalid_arguments',
        zh.mcpErrorInvalidArguments,
        en.mcpErrorInvalidArguments,
      ),
      (
        'operation_not_allowed',
        zh.mcpErrorWriteOperationNotAllowed,
        en.mcpErrorWriteOperationNotAllowed,
      ),
      ('item_not_found', zh.mcpErrorItemNotFound, en.mcpErrorItemNotFound),
      (
        'request_in_progress',
        zh.mcpErrorRequestInProgress,
        en.mcpErrorRequestInProgress,
      ),
      ('duplicate_item', zh.mcpErrorDuplicateItem, en.mcpErrorDuplicateItem),
      ('no_change', zh.mcpErrorNoChange, en.mcpErrorNoChange),
      (
        'request_not_found',
        zh.mcpErrorRequestNotFound,
        en.mcpErrorRequestNotFound,
      ),
      (
        'confirmation_required',
        zh.mcpErrorConfirmationRequired,
        en.mcpErrorConfirmationRequired,
      ),
      (
        'approval_rejected',
        zh.mcpErrorApprovalRejected,
        en.mcpErrorApprovalRejected,
      ),
      (
        'approval_expired',
        zh.mcpErrorApprovalExpired,
        en.mcpErrorApprovalExpired,
      ),
      (
        'request_finished',
        zh.mcpErrorRequestFinished,
        en.mcpErrorRequestFinished,
      ),
      (
        'preflight_failed',
        zh.mcpErrorPreflightFailed,
        en.mcpErrorPreflightFailed,
      ),
      ('request_stale', zh.mcpErrorPlanStale, en.mcpErrorPlanStale),
      (
        'membership_required',
        zh.mcpErrorMembershipRequired,
        en.mcpErrorMembershipRequired,
      ),
      (
        'share_password_required',
        zh.mcpErrorSharePasswordRequired,
        en.mcpErrorSharePasswordRequired,
      ),
      (
        'share_password_invalid',
        zh.mcpErrorSharePasswordInvalid,
        en.mcpErrorSharePasswordInvalid,
      ),
      (
        'share_unavailable',
        zh.mcpErrorShareUnavailable,
        en.mcpErrorShareUnavailable,
      ),
      (
        'share_parse_failed',
        zh.mcpErrorShareParseFailed,
        en.mcpErrorShareParseFailed,
      ),
      (
        'share_info_failed',
        zh.mcpErrorShareInfoFailed,
        en.mcpErrorShareInfoFailed,
      ),
      (
        'download_link_failed',
        zh.mcpErrorDownloadLinkFailed,
        en.mcpErrorDownloadLinkFailed,
      ),
      (
        'file_description_cannot_be_empty',
        zh.mcpErrorFileDescriptionCannotBeEmpty,
        en.mcpErrorFileDescriptionCannotBeEmpty,
      ),
      (
        'password_update_failed',
        zh.mcpErrorPasswordUpdateFailed,
        en.mcpErrorPasswordUpdateFailed,
      ),
      ('upstream_failed', zh.mcpErrorUpstreamFailed, en.mcpErrorUpstreamFailed),
      (
        'operation_failed',
        zh.mcpErrorOperationFailed,
        en.mcpErrorOperationFailed,
      ),
    ];

    for (final (code, chinese, english) in messages) {
      expect(mcpErrorMessage(zh, code), chinese, reason: code);
      expect(mcpErrorMessage(en, code), english, reason: code);
    }
  });

  test('禁止写入时只暴露查询工具', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    final server = McpDartHost(
      port: 0,
      token: 'readonly-token-0123456789abcdef0123456789',
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      language: () => 'zh',
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    const token = 'readonly-token-0123456789abcdef0123456789';

    final session = await _openSession(client, endpoint, token);
    final zh = lookupAppLocalizations(const Locale('zh'));

    expect(session.instructions, zh.mcpInstructions);
    final tools = await _toolNames(client, endpoint, token, session.sessionId);
    expect(tools, [
      'list_accounts',
      'get_account_info',
      'list_drive_items',
      'get_item',
      'search_items',
      'resolve_share_link',
    ]);
  });

  test('新增只读工具返回账号能力、搜索结果与公开分享元信息', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.defaultAccountInfo = const McpGatewayAccountInfo(
      level: 'VIP',
      uploadPolicy: LanzouUploadPolicy(
        maxFileBytes: 300 * 1024 * 1024,
        allowedExtensions: {'zip', 'txt'},
      ),
    );
    gateway.foldersByFolder = {
      '-1': (
        folders: [LzFolder(id: 'folder-1', name: '项目文件夹', desc: '')],
        path: const [],
      ),
      'folder-1': (
        folders: [LzFolder(id: 'folder-2', name: '项目子目录', desc: '')],
        path: [PathNode(id: 'folder-1', name: '项目文件夹')],
      ),
    };
    gateway.filesByFolder = {
      '-1': [LzFile(id: 'file-1', name: '项目报告.pdf', time: '今天', size: '1 MB')],
      'folder-1': [
        LzFile(id: 'file-2', name: '项目清单.txt', time: '', size: '2 KB'),
      ],
    };
    gateway.folderStatsByFolder['folder-1'] = const McpFolderStats(
      size: '12.5 MB',
      fileCount: 8,
    );
    gateway.publicShare = const McpPublicShareInfo(
      kind: McpPublicShareKind.folder,
      name: '公开资料',
      description: '共享说明',
      sharer: '张三',
      files: [
        McpPublicShareFile(name: '示例.zip', size: '10 MB', modifiedTime: '昨天'),
      ],
      folders: [McpPublicShareFolder(name: '子目录', description: '说明')],
      hasMore: true,
    );
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'priority-token-0123456789abcdef0123456789';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final session = await _openSession(client, endpoint, token);

    final account = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_account_info',
      const {},
    );
    final accountJson = (account['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(accountJson['label'], '测试账号');
    expect(accountJson['level'], 'VIP');
    expect(accountJson['is_free_tier'], isFalse);
    expect(accountJson['max_upload_bytes'], 300 * 1024 * 1024);
    expect(accountJson['max_upload_size'], '300 MB');
    expect(accountJson['allowed_upload_extensions'], ['txt', 'zip']);
    expect(accountJson['account_id'], matches(RegExp(r'^acct_')));
    expect(accountJson['account_id'], isNot(contains('uid-1')));

    final search = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'search_items',
      const {'query': '项目', 'max_depth': 1, 'max_folders': 5},
    );
    final searchJson = (search['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(searchJson['scanned_folders'], 2);
    expect(searchJson['truncated'], isFalse);
    final hits = (searchJson['items'] as List<dynamic>)
        .map((item) => (item as Map<dynamic, dynamic>).cast<String, dynamic>())
        .toList();
    expect(hits.map((item) => item['name']), [
      '项目文件夹',
      '项目报告.pdf',
      '项目子目录',
      '项目清单.txt',
    ]);
    final nested = hits.last;
    final nestedPath = (nested['path'] as List<dynamic>)
        .map((node) => (node as Map<dynamic, dynamic>)['name'])
        .toList();
    expect(nestedPath, ['项目文件夹', '项目清单.txt']);
    expect(gateway.folderStatsRequests, isEmpty);

    final folderDetails = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_item',
      const {'item_id': 'folder-1', 'kind': 'folder'},
    );
    expect(folderDetails['isError'], isNot(true));
    final folderDetailsJson =
        (folderDetails['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    final folderItem = (folderDetailsJson['item'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(folderItem['kind'], 'folder');
    expect(folderItem['size'], '12.5 MB');
    expect(folderItem['file_count'], 8);
    expect(folderItem.containsKey('downloads'), isFalse);
    expect(gateway.folderStatsRequests, ['folder-1']);

    final share = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'resolve_share_link',
      const {'url': 'http://wwa.lanzoui.com/iabc123', 'password': ' abcd '},
    );
    expect(share['isError'], isNot(true));
    final shareJson = (share['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(shareJson['kind'], 'folder');
    expect(shareJson['name'], '公开资料');
    expect(shareJson['sharer'], '张三');
    expect(shareJson['has_more_files'], isTrue);
    expect(shareJson.containsKey('url'), isFalse);
    expect(shareJson['files'], [
      {
        'name': '示例.zip',
        'size': '10 MB',
        'modified_time': '昨天',
        'invalid': false,
      },
    ]);
    expect(shareJson['folders'], [
      {'name': '子目录', 'description': '说明'},
    ]);
    expect(gateway.publicShareRequests.single, (
      url: 'https://wwa.lanzoui.com/iabc123',
      password: 'abcd',
    ));
  });

  test('敏感工具需要单独权限并经 request_id 二次调用返回一次性结果', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.files = [
      LzFile(id: 'file-1', name: '应用.apk', time: '', size: '10 MB'),
    ];
    gateway.shareInfo = ShareInfo(
      url: 'https://wwa.lanzoui.com/iaccount',
      pwd: 'abcd',
      isFile: true,
      name: '应用.apk',
    );
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    var sequence = 0;
    final sensitive = McpSensitiveAccessService(
      gateway: gateway,
      reads: reads,
      requestIdGenerator: () => 'req_host_${++sequence}',
    );
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'sensitive-token-0123456789abcdef0123456789';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      shareLinkMode: McpAccessMode.askEveryTime,
      downloadLinkMode: McpAccessMode.askEveryTime,
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final session = await _openSession(client, endpoint, token);

    final tools = await _toolNames(client, endpoint, token, session.sessionId);
    expect(tools, containsAll(['get_share_link', 'resolve_download_link']));

    final pendingShare = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_share_link',
      const {'item_id': 'file-1', 'kind': 'file'},
    );
    final pendingShareJson =
        (pendingShare['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(pendingShareJson['status'], 'pending_confirmation');
    expect(pendingShareJson['request_id'], 'req_host_1');
    expect(gateway.shareInfoRequests, isEmpty);

    final stillPending = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_share_link',
      const {'request_id': 'req_host_1'},
    );
    expect(
      (stillPending['structuredContent'] as Map<dynamic, dynamic>)['status'],
      'pending_confirmation',
    );
    expect(sensitive.approve('req_host_1'), isTrue);

    final completedShare = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_share_link',
      const {'request_id': 'req_host_1'},
    );
    final completedShareJson =
        (completedShare['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(completedShareJson['status'], 'completed');
    expect(completedShareJson['url'], 'https://wwa.lanzoui.com/iaccount');
    expect(completedShareJson['password'], 'abcd');
    expect(gateway.shareInfoRequests, [(McpDriveItemKind.file, 'file-1')]);

    final replay = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_share_link',
      const {'request_id': 'req_host_1'},
    );
    expect(replay['isError'], isTrue);
    expect(
      (replay['structuredContent'] as Map<dynamic, dynamic>)['error'],
      containsPair('code', 'request_finished'),
    );

    final pendingDownload = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'resolve_download_link',
      const {'item_id': 'file-1'},
    );
    final pendingDownloadJson =
        (pendingDownload['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    final downloadRequestId = pendingDownloadJson['request_id'] as String;
    expect(downloadRequestId, 'req_host_2');
    expect(sensitive.approve(downloadRequestId), isTrue);
    final completedDownload = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'resolve_download_link',
      {'request_id': downloadRequestId},
    );
    final completedDownloadJson =
        (completedDownload['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(completedDownloadJson['status'], 'completed');
    expect(
      completedDownloadJson['url'],
      'https://download-secret.invalid/file',
    );
    expect(completedDownloadJson['ephemeral'], isTrue);
    expect(gateway.downloadLinkRequests, ['file-1']);
  });

  test('协议可准备并执行文件和文件夹简介更新写入请求', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.folders = (
      folders: [LzFolder(id: 'folder-1', name: '资料', desc: '旧文件夹简介')],
      path: const [],
    );
    gateway.files = [
      LzFile(id: 'file-1', name: '文件.txt', time: '', size: '', hasDes: true),
    ];
    gateway.descriptions['file-1'] = '旧文件简介';
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'description-token-0123456789abcdef01234567';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      writeMode: McpAccessMode.askEveryTime,
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final session = await _openSession(client, endpoint, token);

    final prepared = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'prepare_drive_request',
      const {
        'actions': [
          {
            'type': 'update_file_description',
            'parent_id': '-1',
            'item_id': 'file-1',
            'description': '新文件简介',
          },
          {
            'type': 'update_folder_description',
            'parent_id': '-1',
            'item_id': 'folder-1',
            'description': '新文件夹简介',
          },
        ],
      },
    );
    final preparedJson =
        (prepared['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    final planId = preparedJson['request_id'] as String;
    final actions = (preparedJson['actions'] as List<dynamic>)
        .map((item) => (item as Map<dynamic, dynamic>).cast<String, dynamic>())
        .toList();
    expect(actions.first['type'], 'update_file_description');
    expect(actions.first['current_description'], '旧文件简介');
    expect(actions.first['description'], '新文件简介');
    expect(actions.last['current_description'], '旧文件夹简介');
    expect(writes.approve(planId), isTrue);

    final applied = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'apply_drive_request',
      {'request_id': planId},
    );
    final appliedJson = (applied['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(appliedJson['status'], 'completed');
    expect(gateway.descriptions['file-1'], '新文件简介');
    expect(gateway.folders.folders.single.desc, '新文件夹简介');
  });

  test('允许的写入操作会过滤协议动作，修改提取码不回显新提取码', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.folders = (
      folders: [LzFolder(id: 'folder-1', name: '资料', desc: '', hasPwd: true)],
      path: const [],
    );
    gateway.files = [LzFile(id: 'file-1', name: '文件.txt', time: '', size: '')];
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'allowed-write-token-0123456789abcdef01234567';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      writeMode: McpAccessMode.askEveryTime,
      allowedWriteOperations: const {McpDriveChangeKind.updateItemPassword},
      language: () => 'zh',
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final session = await _openSession(client, endpoint, token);

    final listed = await _post(
      client,
      endpoint,
      const {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
      token: token,
      sessionId: session.sessionId,
    );
    final tools =
        (_jsonObject(listed.body)['result'] as Map<dynamic, dynamic>)['tools']
            as List<dynamic>;
    final prepareTool = tools
        .map((item) => (item as Map<dynamic, dynamic>).cast<String, dynamic>())
        .singleWhere((tool) => tool['name'] == 'prepare_drive_request');
    final inputSchema = (prepareTool['inputSchema'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    final actionSchema =
        ((inputSchema['properties'] as Map<dynamic, dynamic>)['actions']
                as Map<dynamic, dynamic>)['items']
            as Map<dynamic, dynamic>;
    final typeSchema =
        ((actionSchema['properties'] as Map<dynamic, dynamic>)['type']
            as Map<dynamic, dynamic>);
    expect(typeSchema['enum'], ['update_item_password']);

    final prepared = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'prepare_drive_request',
      const {
        'actions': [
          {
            'type': 'update_item_password',
            'parent_id': '-1',
            'item_id': 'file-1',
            'kind': 'file',
            'password': 'a1b2',
          },
          {
            'type': 'update_item_password',
            'parent_id': '-1',
            'item_id': 'folder-1',
            'kind': 'folder',
            'password': '',
          },
        ],
      },
    );
    expect(prepared['isError'], isNot(true));
    final planJson = (prepared['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    final actions = (planJson['actions'] as List<dynamic>)
        .map((item) => (item as Map<dynamic, dynamic>).cast<String, dynamic>())
        .toList();
    expect(actions.first['type'], 'update_item_password');
    expect(actions.first['item_kind'], 'file');
    expect(actions.first['password_action'], 'set');
    expect(actions.first['requires_membership'], isFalse);
    expect(actions.first, isNot(contains('password')));
    expect(actions.last['item_kind'], 'folder');
    expect(actions.last['password_action'], 'clear');
    expect(actions.last['requires_membership'], isTrue);
    expect(actions.last, isNot(contains('password')));
    expect(planJson.toString(), isNot(contains('a1b2')));

    final planId = planJson['request_id'] as String;
    expect(writes.approve(planId), isTrue);
    final applied = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'apply_drive_request',
      {'request_id': planId},
    );
    expect(applied['isError'], isNot(true));
    expect(
      (applied['structuredContent'] as Map<dynamic, dynamic>)['status'],
      'completed',
    );
    expect(gateway.mutations, [
      'setFilePassword',
      'file-1:a1b2',
      'setFolderPassword',
      'folder-1:',
    ]);
  });

  test('敏感权限设为允许时直接返回结果且不创建确认请求', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.files = [
      LzFile(id: 'file-1', name: '应用.apk', time: '', size: '10 MB'),
    ];
    gateway.shareInfo = ShareInfo(
      url: 'https://wwa.lanzoui.com/iaccount',
      pwd: 'abcd',
      isFile: true,
      name: '应用.apk',
    );
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'allowed-token-0123456789abcdef0123456789';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      shareLinkMode: McpAccessMode.allowed,
      downloadLinkMode: McpAccessMode.allowed,
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final session = await _openSession(client, endpoint, token);

    final tools = await _toolNames(client, endpoint, token, session.sessionId);
    expect(tools, [
      'list_accounts',
      'get_account_info',
      'list_drive_items',
      'get_item',
      'search_items',
      'resolve_share_link',
      'get_share_link',
      'resolve_download_link',
    ]);

    final share = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'get_share_link',
      const {'item_id': 'file-1', 'kind': 'file'},
    );
    final shareJson = (share['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(shareJson['status'], 'completed');
    expect(shareJson['url'], 'https://wwa.lanzoui.com/iaccount');
    expect(shareJson['password'], 'abcd');
    expect(shareJson.containsKey('request_id'), isFalse);
    expect(sensitive.pendingConfirmation, isNull);

    final download = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'resolve_download_link',
      const {'item_id': 'file-1'},
    );
    final downloadJson =
        (download['structuredContent'] as Map<dynamic, dynamic>)
            .cast<String, dynamic>();
    expect(downloadJson['status'], 'completed');
    expect(downloadJson['url'], 'https://download-secret.invalid/file');
    expect(downloadJson['ephemeral'], isTrue);
    expect(gateway.shareInfoRequests, [(McpDriveItemKind.file, 'file-1')]);
    expect(gateway.downloadLinkRequests, ['file-1']);
    expect(sensitive.currentRequest, isNull);
  });

  test('关闭二次确认时写入请求直接批准并可执行', () async {
    final gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'no-confirm-token-0123456789abcdef0123456789';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      writeMode: McpAccessMode.allowed,
      language: () => 'zh',
      onCall: (_) {},
    );
    await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final session = await _openSession(client, endpoint, token);
    final zh = lookupAppLocalizations(const Locale('zh'));
    final toolDescriptions = await _tools(
      client,
      endpoint,
      token,
      session.sessionId,
    );
    expect(
      toolDescriptions['prepare_drive_request'],
      zh.mcpToolDescPrepareDrivePlanNoConfirmation,
    );

    final prepared = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'prepare_drive_request',
      const {
        'actions': [
          {'type': 'create_folder', 'parent_id': '-1', 'new_name': '免确认文件夹'},
        ],
      },
    );
    final plan = (prepared['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(plan['status'], 'approved');
    expect(plan['execution_expires_at'], isNotNull);
    expect(writes.pendingConfirmation, isNull);

    final planId = plan['request_id'] as String;
    final applied = await _callTool(
      client,
      endpoint,
      token,
      session.sessionId,
      'apply_drive_request',
      {'request_id': planId},
    );
    expect(applied['isError'], isNot(true));
    final result = (applied['structuredContent'] as Map<dynamic, dynamic>)
        .cast<String, dynamic>();
    expect(result['status'], 'completed');
    expect(gateway.mutations, ['createFolder', '-1:免确认文件夹:']);
  });

  test('允许局域网访问时仍要求令牌并从回环地址正常初始化', () async {
    final gateway = FakeMcpDriveGateway();
    final reads = McpDriveService(gateway);
    final writes = McpDriveWriteService(gateway: gateway, reads: reads);
    final sensitive = McpSensitiveAccessService(gateway: gateway, reads: reads);
    addTearDown(writes.dispose);
    addTearDown(sensitive.dispose);
    const token = 'lan-token-0123456789abcdef0123456789abcdef';
    final server = McpDartHost(
      port: 0,
      token: token,
      drive: reads,
      writes: writes,
      sensitive: sensitive,
      allowLanAccess: true,
      lanAddresses: const ['192.168.1.20'],
      onCall: (_) {},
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
    expect(unauthorized.status, anyOf(401, 403));
    final session = await _openSession(client, endpoint, token);
    expect(session.sessionId, isNotEmpty);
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

Future<({String sessionId, Object? instructions})> _openSession(
  HttpClient client,
  Uri endpoint,
  String token,
) async {
  final initialized = await _post(client, endpoint, _initialize, token: token);
  expect(
    initialized.status,
    200,
    reason: '${initialized.status}: ${initialized.body}',
  );
  final sessionId = initialized.headers.value('mcp-session-id');
  expect(sessionId, isNotNull);
  final initializeJson = _jsonObject(initialized.body);
  final result = (initializeJson['result'] as Map<dynamic, dynamic>)
      .cast<String, dynamic>();
  final notification = await _post(
    client,
    endpoint,
    const {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
    token: token,
    sessionId: sessionId,
  );
  expect(notification.status, anyOf(200, 202));
  return (sessionId: sessionId!, instructions: result['instructions']);
}

Future<Map<String, String>> _tools(
  HttpClient client,
  Uri endpoint,
  String token,
  String sessionId,
) async {
  final listed = await _post(
    client,
    endpoint,
    const {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
    token: token,
    sessionId: sessionId,
  );
  final result = (_jsonObject(listed.body)['result'] as Map<dynamic, dynamic>)
      .cast<String, dynamic>();
  final tools = result['tools'] as List<dynamic>;
  return {
    for (final raw in tools)
      if (raw is Map) '${raw['name']}': '${raw['description'] ?? ''}',
  };
}

Future<List<String>> _toolNames(
  HttpClient client,
  Uri endpoint,
  String token,
  String sessionId,
) async => (await _tools(client, endpoint, token, sessionId)).keys.toList();

Future<Map<String, dynamic>> _callTool(
  HttpClient client,
  Uri endpoint,
  String token,
  String sessionId,
  String name,
  Map<String, Object?> arguments,
) async {
  final response = await _post(
    client,
    endpoint,
    {
      'jsonrpc': '2.0',
      'id': 9,
      'method': 'tools/call',
      'params': {'name': name, 'arguments': arguments},
    },
    token: token,
    sessionId: sessionId,
  );
  return (_jsonObject(response.body)['result'] as Map<dynamic, dynamic>)
      .cast<String, dynamic>();
}
