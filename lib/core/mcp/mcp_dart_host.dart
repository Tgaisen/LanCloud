import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:mcp_dart/mcp_dart.dart';

import '../app_info.dart';
import '../app_log.dart';
import '../../l10n/app_localizations.dart';
import 'mcp_access_mode.dart';
import 'mcp_drive_service.dart';
import 'mcp_drive_write_service.dart';
import 'mcp_local_host.dart';
import 'mcp_network.dart';
import 'mcp_sensitive_access_service.dart';

const String _accountIdPattern = r'^acct_[0-9a-f]{16}$';
const Set<String> _loopbackHosts = {'127.0.0.1', 'localhost'};

/// 使用 mcp_dart 承载协议；网盘权限与业务语义仍全部留在 [McpDriveService]。
final class McpDartHost implements McpLocalHost {
  factory McpDartHost({
    required int port,
    required String token,
    required McpDriveService drive,
    required McpDriveWriteService writes,
    required McpSensitiveAccessService sensitive,
    bool allowLanAccess = false,
    List<String> lanAddresses = const [],
    McpAccessMode writeMode = McpAccessMode.forbidden,
    Set<McpDriveChangeKind> allowedWriteOperations = allMcpDriveChangeKinds,
    McpAccessMode shareLinkMode = McpAccessMode.forbidden,
    McpAccessMode downloadLinkMode = McpAccessMode.forbidden,
    String Function()? language,
    required void Function(McpToolInvocation invocation) onCall,
  }) => McpDartHost._(
    port,
    token,
    drive,
    writes,
    sensitive,
    allowLanAccess,
    lanAddresses,
    writeMode,
    Set.unmodifiable(allowedWriteOperations),
    shareLinkMode,
    downloadLinkMode,
    language ?? () => 'zh',
    onCall,
  );

  McpDartHost._(
    int port,
    this._token,
    this._drive,
    this._writes,
    this._sensitive,
    this._allowLanAccess,
    List<String> lanAddresses,
    this._writeMode,
    this._allowedWriteOperations,
    this._shareLinkMode,
    this._downloadLinkMode,
    this._language,
    this._onCall,
  ) {
    final allowedLanHosts = _allowLanAccess
        ? normalizeMcpLanIpv4Addresses(lanAddresses)
        : const <String>[];
    final allowedHosts = <String>{
      ..._loopbackHosts,
      if (_allowLanAccess) ...allowedLanHosts,
      if (_allowLanAccess) Platform.localHostname.toLowerCase(),
    };
    _server = StreamableMcpServer(
      serverFactory: (_) => _createServer(),
      host: _allowLanAccess ? mcpAnyIpv4BindAddress : mcpLoopbackBindAddress,
      port: port,
      path: '/mcp',
      authenticationHandler: _authenticate,
      allowedHosts: allowedHosts,
      // 浏览器 Origin 在鉴权入口一律拒绝；此占位值关闭 SDK 对任意回环网页的
      // 默认 CORS 放行。
      allowedOrigins: const {'https://browser-access-disabled.invalid'},
      enableDnsRebindingProtection: true,
      strictProtocolVersionHeaderValidation: true,
      rejectBatchJsonRpcPayloads: true,
      enableJsonResponse: true,
    );
  }

  final String _token;
  final McpDriveService _drive;
  final McpDriveWriteService _writes;
  final McpSensitiveAccessService _sensitive;
  final bool _allowLanAccess;
  final McpAccessMode _writeMode;
  final Set<McpDriveChangeKind> _allowedWriteOperations;
  final McpAccessMode _shareLinkMode;
  final McpAccessMode _downloadLinkMode;
  final String Function() _language;
  final void Function(McpToolInvocation invocation) _onCall;
  late final StreamableMcpServer _server;

  @override
  int get port => _server.boundPort;

  @override
  Future<void> start() => _server.start();

  @override
  Future<void> stop() => _server.stop();

  AppLocalizations _localizations() {
    final setting = _language();
    final code = switch (setting) {
      'zh' || 'en' => setting,
      _ =>
        PlatformDispatcher.instance.locale.languageCode == 'zh' ? 'zh' : 'en',
    };
    return lookupAppLocalizations(Locale(code));
  }

  FutureOr<StreamableMcpAuthenticationResult> _authenticate(Object? raw) {
    if (raw is! HttpRequest) {
      return const StreamableMcpAuthenticationResult.unauthorized();
    }
    final request = raw;
    final l10n = _localizations();
    if (request.headers.value('origin') != null) {
      return StreamableMcpAuthenticationResult.unauthorized(
        errorDescription: l10n.mcpErrorBrowserOriginNotAllowed,
      );
    }
    final remoteAddress = request.connectionInfo?.remoteAddress;
    if (remoteAddress == null ||
        !isMcpAllowedClientAddress(
          remoteAddress,
          allowLanAccess: _allowLanAccess,
        )) {
      return const StreamableMcpAuthenticationResult.unauthorized();
    }
    final values = request.headers[HttpHeaders.authorizationHeader];
    if (values == null || values.length != 1) {
      return const StreamableMcpAuthenticationResult.unauthorized();
    }
    final header = values.single;
    const prefix = 'Bearer ';
    if (header.length <= prefix.length ||
        header.substring(0, prefix.length).toLowerCase() !=
            prefix.toLowerCase()) {
      return const StreamableMcpAuthenticationResult.unauthorized();
    }
    if (!_constantTimeEquals(header.substring(prefix.length), _token)) {
      return StreamableMcpAuthenticationResult.unauthorized(
        errorDescription: l10n.mcpErrorInvalidAccessToken,
      );
    }
    return const StreamableMcpAuthenticationResult.allow();
  }

  McpServer _createServer() {
    final l10n = _localizations();
    final server = McpServer(
      const Implementation(name: 'lancloud', version: appVersion),
      options: McpServerOptions(
        capabilities: const ServerCapabilities(
          tools: ServerCapabilitiesTools(),
        ),
        instructions: l10n.mcpInstructions,
      ),
    );
    _registerTools(server, l10n);
    return server;
  }

  void _registerTools(McpServer server, AppLocalizations l10n) {
    server.registerTool(
      'list_accounts',
      title: l10n.mcpToolTitleListAccounts,
      description: l10n.mcpToolDescListAccounts,
      inputSchema: JsonSchema.object(
        properties: const {},
        additionalProperties: false,
      ),
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: false,
      ),
      callback: (args, extra) => _safeCall('list_accounts', () {
        final accounts = _drive.listAccounts();
        return _structured({
          'accounts': [
            for (final account in accounts)
              {
                'id': account.id,
                'label': account.label,
                'active': account.active,
              },
          ],
        });
      }),
    );

    server.registerTool(
      'get_account_info',
      title: l10n.mcpToolTitleGetAccountInfo,
      description: l10n.mcpToolDescGetAccountInfo,
      inputSchema: JsonSchema.object(
        properties: {
          'account_id': JsonSchema.string(
            pattern: _accountIdPattern,
            description: l10n.mcpArgAccountId,
          ),
        },
        additionalProperties: false,
      ),
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: true,
      ),
      callback: (args, extra) => _safeCall('get_account_info', () async {
        final info = await _drive.getAccountInfo(
          accountId: _optionalString(args, 'account_id'),
        );
        return _structured({
          'account_id': info.id,
          'label': info.label,
          'active': info.active,
          'level': info.level,
          'is_free_tier': info.isFreeTier,
          'max_upload_bytes': info.maxUploadBytes,
          'max_upload_size': info.maxUploadSize,
          'allowed_upload_extensions': info.allowedUploadExtensions,
        });
      }),
    );

    server.registerTool(
      'list_drive_items',
      title: l10n.mcpToolTitleListDriveItems,
      description: l10n.mcpToolDescListDriveItems,
      inputSchema: JsonSchema.object(
        properties: {
          'account_id': JsonSchema.string(
            pattern: _accountIdPattern,
            description: l10n.mcpArgAccountId,
          ),
          'folder_id': JsonSchema.string(
            minLength: 1,
            maxLength: 128,
            defaultValue: McpDriveService.defaultFolderId,
            description: l10n.mcpArgFolderId,
          ),
          'folder_offset': JsonSchema.integer(
            minimum: 0,
            maximum: McpDriveService.maxFolderOffset,
            defaultValue: 0,
            description: l10n.mcpArgFolderOffset,
          ),
          'folder_limit': JsonSchema.integer(
            minimum: 1,
            maximum: McpDriveService.maxFolderPageSize,
            defaultValue: 100,
            description: l10n.mcpArgFolderLimit,
          ),
          'file_page': JsonSchema.integer(
            minimum: 1,
            maximum: McpDriveService.maxFilePage,
            defaultValue: 1,
            description: l10n.mcpArgFilePage,
          ),
        },
        additionalProperties: false,
      ),
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: true,
      ),
      callback: (args, extra) => _safeCall('list_drive_items', () async {
        final listing = await _drive.listItems(
          accountId: _optionalString(args, 'account_id'),
          folderId:
              _optionalString(args, 'folder_id') ??
              McpDriveService.defaultFolderId,
          folderOffset: _optionalInt(args, 'folder_offset') ?? 0,
          folderLimit: _optionalInt(args, 'folder_limit') ?? 100,
          filePage: _optionalInt(args, 'file_page') ?? 1,
        );
        return _structured({
          'account_id': listing.accountId,
          'folder_id': listing.folderId,
          'path': [
            for (final node in listing.path) {'id': node.id, 'name': node.name},
          ],
          'folders': {
            'items': [for (final folder in listing.folders) _itemJson(folder)],
            'next_offset': listing.nextFolderOffset,
          },
          'files': {
            'items': [for (final file in listing.files) _itemJson(file)],
            'next_page': listing.nextFilePage,
          },
        });
      }),
    );

    server.registerTool(
      'get_item',
      title: l10n.mcpToolTitleGetItem,
      description: l10n.mcpToolDescGetItem,
      inputSchema: JsonSchema.object(
        properties: {
          'account_id': JsonSchema.string(
            pattern: _accountIdPattern,
            description: l10n.mcpArgAccountId,
          ),
          'parent_id': JsonSchema.string(
            minLength: 1,
            maxLength: 128,
            defaultValue: McpDriveService.defaultFolderId,
            description: l10n.mcpArgParentId,
          ),
          'item_id': JsonSchema.string(
            minLength: 1,
            maxLength: 128,
            description: l10n.mcpArgItemId,
          ),
          'kind': JsonSchema.string(
            enumValues: ['file', 'folder'],
            description: l10n.mcpArgKind,
          ),
        },
        required: const ['item_id', 'kind'],
        additionalProperties: false,
      ),
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: true,
      ),
      callback: (args, extra) => _safeCall('get_item', () async {
        final details = await _drive.getItem(
          accountId: _optionalString(args, 'account_id'),
          parentId:
              _optionalString(args, 'parent_id') ??
              McpDriveService.defaultFolderId,
          itemId: _requiredString(args, 'item_id'),
          kind: _parseKind(_requiredString(args, 'kind')),
        );
        return _structured({
          'account_id': details.accountId,
          'parent_id': details.parentId,
          'parent_path': [
            for (final node in details.parentPath)
              {'id': node.id, 'name': node.name},
          ],
          'item': _itemJson(details.item),
        });
      }),
    );

    server.registerTool(
      'search_items',
      title: l10n.mcpToolTitleSearchItems,
      description: l10n.mcpToolDescSearchItems,
      inputSchema: JsonSchema.object(
        properties: {
          'account_id': JsonSchema.string(
            pattern: _accountIdPattern,
            description: l10n.mcpArgAccountId,
          ),
          'folder_id': JsonSchema.string(
            minLength: 1,
            maxLength: 128,
            defaultValue: McpDriveService.defaultFolderId,
            description: l10n.mcpArgSearchFolderId,
          ),
          'query': JsonSchema.string(
            minLength: 1,
            maxLength: 100,
            description: l10n.mcpArgQuery,
          ),
          'kind': JsonSchema.string(
            enumValues: ['all', 'file', 'folder'],
            defaultValue: 'all',
            description: l10n.mcpArgSearchKind,
          ),
          'max_depth': JsonSchema.integer(
            minimum: 0,
            maximum: McpDriveService.maxSearchDepth,
            defaultValue: 2,
            description: l10n.mcpArgMaxDepth,
          ),
          'max_folders': JsonSchema.integer(
            minimum: 1,
            maximum: McpDriveService.maxSearchFolders,
            defaultValue: 30,
            description: l10n.mcpArgMaxFolders,
          ),
          'max_results': JsonSchema.integer(
            minimum: 1,
            maximum: McpDriveService.maxSearchResults,
            defaultValue: 20,
            description: l10n.mcpArgMaxResults,
          ),
        },
        required: const ['query'],
        additionalProperties: false,
      ),
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: true,
      ),
      callback: (args, extra) => _safeCall('search_items', () async {
        final result = await _drive.searchItems(
          accountId: _optionalString(args, 'account_id'),
          folderId:
              _optionalString(args, 'folder_id') ??
              McpDriveService.defaultFolderId,
          query: _requiredString(args, 'query'),
          kind: _parseSearchKind(_optionalString(args, 'kind') ?? 'all'),
          maxDepth: _optionalInt(args, 'max_depth') ?? 2,
          maxFolders: _optionalInt(args, 'max_folders') ?? 30,
          maxResults: _optionalInt(args, 'max_results') ?? 20,
        );
        return _structured({
          'account_id': result.accountId,
          'folder_id': result.folderId,
          'path': _pathJson(result.path),
          'query': result.query,
          'kind': result.kind.name,
          'items': [
            for (final hit in result.items)
              {
                ..._itemJson(hit.item),
                'parent_id': hit.parentId,
                'parent_path': _pathJson(hit.parentPath),
                'path': _pathJson(hit.path),
              },
          ],
          'scanned_folders': result.scannedFolders,
          'truncated': result.truncated,
        });
      }),
    );

    server.registerTool(
      'resolve_share_link',
      title: l10n.mcpToolTitleResolveShareLink,
      description: l10n.mcpToolDescResolveShareLink,
      inputSchema: JsonSchema.object(
        properties: {
          'url': JsonSchema.string(
            minLength: 1,
            maxLength: 2048,
            description: l10n.mcpArgShareUrl,
          ),
          'password': JsonSchema.string(
            maxLength: 64,
            description: l10n.mcpArgSharePassword,
          ),
        },
        required: const ['url'],
        additionalProperties: false,
      ),
      annotations: const ToolAnnotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: true,
      ),
      callback: (args, extra) => _safeCall('resolve_share_link', () async {
        final result = await _drive.resolvePublicShare(
          url: _requiredString(args, 'url'),
          password: _optionalString(args, 'password') ?? '',
        );
        return _structured({
          'kind': result.kind.name,
          'name': result.name,
          if (result.description.isNotEmpty) 'description': result.description,
          if (result.sharer.isNotEmpty) 'sharer': result.sharer,
          if (result.size.isNotEmpty) 'size': result.size,
          if (result.modifiedTime.isNotEmpty)
            'modified_time': result.modifiedTime,
          if (result.kind == McpPublicShareKind.folder) ...{
            'folders': [
              for (final folder in result.folders)
                {
                  'name': folder.name,
                  if (folder.description.isNotEmpty)
                    'description': folder.description,
                },
            ],
            'files': [
              for (final file in result.files)
                {
                  'name': file.name,
                  if (file.size.isNotEmpty) 'size': file.size,
                  if (file.modifiedTime.isNotEmpty)
                    'modified_time': file.modifiedTime,
                  'invalid': file.invalid,
                },
            ],
            'has_more_files': result.hasMore,
          },
        });
      }),
    );

    if (_shareLinkMode != McpAccessMode.forbidden) {
      server.registerTool(
        'get_share_link',
        title: l10n.mcpToolTitleGetShareLink,
        description: _shareLinkMode == McpAccessMode.allowed
            ? l10n.mcpToolDescGetShareLinkAllowed
            : l10n.mcpToolDescGetShareLink,
        inputSchema: JsonSchema.object(
          properties: {
            'account_id': JsonSchema.string(
              pattern: _accountIdPattern,
              description: l10n.mcpArgAccountId,
            ),
            'parent_id': JsonSchema.string(
              minLength: 1,
              maxLength: 128,
              defaultValue: McpDriveService.defaultFolderId,
              description: l10n.mcpArgParentId,
            ),
            'item_id': JsonSchema.string(
              minLength: 1,
              maxLength: 128,
              description: l10n.mcpArgItemId,
            ),
            'kind': JsonSchema.string(
              enumValues: ['file', 'folder'],
              description: l10n.mcpArgKind,
            ),
            if (_shareLinkMode != McpAccessMode.allowed)
              'request_id': JsonSchema.string(
                minLength: 1,
                maxLength: 128,
                description: l10n.mcpArgApprovalRequestId,
              ),
          },
          required: _shareLinkMode == McpAccessMode.allowed
              ? const ['item_id', 'kind']
              : const [],
          additionalProperties: false,
        ),
        annotations: const ToolAnnotations(
          readOnlyHint: true,
          destructiveHint: false,
          idempotentHint: false,
          openWorldHint: true,
        ),
        callback: (args, extra) => _safeCall('get_share_link', () async {
          if (_shareLinkMode == McpAccessMode.allowed) {
            final itemKind = _parseKind(_requiredString(args, 'kind'));
            final payload = await _sensitive.resolveDirect(
              kind: McpSensitiveRequestKind.shareLink,
              accountId: _optionalString(args, 'account_id'),
              parentId:
                  _optionalString(args, 'parent_id') ??
                  McpDriveService.defaultFolderId,
              itemId: _requiredString(args, 'item_id'),
              itemKind: itemKind,
            );
            return _structured(
              _sensitivePayloadJson(
                payload: payload,
                kind: McpSensitiveRequestKind.shareLink,
                itemKind: itemKind,
              ),
            );
          }
          final resuming = _optionalString(args, 'request_id') != null;
          return _handleSensitiveTool(
            kind: McpSensitiveRequestKind.shareLink,
            itemKind: resuming
                ? McpDriveItemKind.file
                : _parseKind(_requiredString(args, 'kind')),
            args: args,
          );
        }),
      );
    }

    if (_downloadLinkMode != McpAccessMode.forbidden) {
      server.registerTool(
        'resolve_download_link',
        title: l10n.mcpToolTitleResolveDownloadLink,
        description: _downloadLinkMode == McpAccessMode.allowed
            ? l10n.mcpToolDescResolveDownloadLinkAllowed
            : l10n.mcpToolDescResolveDownloadLink,
        inputSchema: JsonSchema.object(
          properties: {
            'account_id': JsonSchema.string(
              pattern: _accountIdPattern,
              description: l10n.mcpArgAccountId,
            ),
            'parent_id': JsonSchema.string(
              minLength: 1,
              maxLength: 128,
              defaultValue: McpDriveService.defaultFolderId,
              description: l10n.mcpArgParentId,
            ),
            'item_id': JsonSchema.string(
              minLength: 1,
              maxLength: 128,
              description: l10n.mcpArgItemId,
            ),
            if (_downloadLinkMode != McpAccessMode.allowed)
              'request_id': JsonSchema.string(
                minLength: 1,
                maxLength: 128,
                description: l10n.mcpArgApprovalRequestId,
              ),
          },
          required: _downloadLinkMode == McpAccessMode.allowed
              ? const ['item_id']
              : const [],
          additionalProperties: false,
        ),
        annotations: const ToolAnnotations(
          readOnlyHint: true,
          destructiveHint: false,
          idempotentHint: false,
          openWorldHint: true,
        ),
        callback: (args, extra) => _safeCall('resolve_download_link', () async {
          if (_downloadLinkMode == McpAccessMode.allowed) {
            final payload = await _sensitive.resolveDirect(
              kind: McpSensitiveRequestKind.downloadLink,
              accountId: _optionalString(args, 'account_id'),
              parentId:
                  _optionalString(args, 'parent_id') ??
                  McpDriveService.defaultFolderId,
              itemId: _requiredString(args, 'item_id'),
              itemKind: McpDriveItemKind.file,
            );
            return _structured(
              _sensitivePayloadJson(
                payload: payload,
                kind: McpSensitiveRequestKind.downloadLink,
                itemKind: McpDriveItemKind.file,
              ),
            );
          }
          return _handleSensitiveTool(
            kind: McpSensitiveRequestKind.downloadLink,
            itemKind: McpDriveItemKind.file,
            args: args,
          );
        }),
      );
    }

    if (_writeMode != McpAccessMode.forbidden &&
        _allowedWriteOperations.isNotEmpty) {
      server.registerTool(
        'prepare_drive_request',
        title: l10n.mcpToolTitlePrepareDrivePlan,
        description: _writeMode == McpAccessMode.askEveryTime
            ? l10n.mcpToolDescPrepareDrivePlan
            : l10n.mcpToolDescPrepareDrivePlanNoConfirmation,
        inputSchema: JsonSchema.object(
          properties: {
            'account_id': JsonSchema.string(
              pattern: _accountIdPattern,
              description: l10n.mcpArgAccountId,
            ),
            'actions': JsonSchema.array(
              minItems: 1,
              maxItems: 20,
              items: JsonSchema.object(
                properties: {
                  'type': JsonSchema.string(
                    enumValues: [
                      for (final kind in McpDriveChangeKind.values)
                        if (_allowedWriteOperations.contains(kind))
                          _changeKindName(kind),
                    ],
                  ),
                  'parent_id': JsonSchema.string(minLength: 1, maxLength: 128),
                  'item_id': JsonSchema.string(minLength: 1, maxLength: 128),
                  'kind': JsonSchema.string(
                    enumValues: const ['file', 'folder'],
                    description: l10n.mcpArgKind,
                  ),
                  'target_folder_id': JsonSchema.string(
                    minLength: 1,
                    maxLength: 128,
                  ),
                  'new_name': JsonSchema.string(minLength: 1, maxLength: 100),
                  'description': JsonSchema.string(maxLength: 1000),
                  'password': JsonSchema.string(
                    maxLength: 12,
                    description: l10n.mcpArgItemPassword,
                  ),
                },
                required: const ['type'],
                additionalProperties: false,
              ),
            ),
          },
          required: const ['actions'],
          additionalProperties: false,
        ),
        annotations: const ToolAnnotations(
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: false,
          openWorldHint: true,
        ),
        callback: (args, extra) => _safeCall('prepare_drive_request', () async {
          final request = await _writes.prepare(
            accountId: _optionalString(args, 'account_id'),
            actions: _parseActionRequests(args['actions']),
            requireConfirmation: _writeMode == McpAccessMode.askEveryTime,
            allowedOperations: _allowedWriteOperations,
          );
          return _structured(_writeRequestJson(_localizations(), request));
        }),
      );

      server.registerTool(
        'get_drive_request',
        title: l10n.mcpToolTitleGetDrivePlan,
        description: l10n.mcpToolDescGetDrivePlan,
        inputSchema: JsonSchema.object(
          properties: {
            'request_id': JsonSchema.string(minLength: 1, maxLength: 128),
          },
          required: const ['request_id'],
          additionalProperties: false,
        ),
        annotations: const ToolAnnotations(
          readOnlyHint: true,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
        callback: (args, extra) => _safeCall('get_drive_request', () {
          final request = _writes.getPlan(_requiredString(args, 'request_id'));
          return _structured(_writeRequestJson(_localizations(), request));
        }),
      );

      server.registerTool(
        'apply_drive_request',
        title: l10n.mcpToolTitleApplyDrivePlan,
        description: _writeMode == McpAccessMode.askEveryTime
            ? l10n.mcpToolDescApplyDrivePlan
            : l10n.mcpToolDescApplyDrivePlanNoConfirmation,
        inputSchema: JsonSchema.object(
          properties: {
            'request_id': JsonSchema.string(minLength: 1, maxLength: 128),
          },
          required: const ['request_id'],
          additionalProperties: false,
        ),
        annotations: const ToolAnnotations(
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: false,
          openWorldHint: true,
        ),
        callback: (args, extra) => _safeCall('apply_drive_request', () async {
          final result = await _writes.apply(
            _requiredString(args, 'request_id'),
          );
          final payload = _writeRequestJson(_localizations(), result.plan);
          if (result.plan.status == McpDrivePlanStatus.completedWithErrors) {
            return CallToolResult(
              content: [TextContent(text: jsonEncode(payload))],
              structuredContent: payload,
              isError: true,
            );
          }
          return _structured(payload);
        }),
      );
    }
  }

  Future<CallToolResult> _handleSensitiveTool({
    required McpSensitiveRequestKind kind,
    required McpDriveItemKind itemKind,
    required Map<String, dynamic> args,
  }) async {
    final requestId = _optionalString(args, 'request_id');
    if (requestId == null) {
      final request = await _sensitive.prepare(
        kind: kind,
        accountId: _optionalString(args, 'account_id'),
        parentId:
            _optionalString(args, 'parent_id') ??
            McpDriveService.defaultFolderId,
        itemId: _requiredString(args, 'item_id'),
        itemKind: itemKind,
      );
      return _structured(_sensitiveRequestJson(request));
    }
    final request = _sensitive.getRequest(requestId);
    switch (request.status) {
      case McpSensitiveRequestStatus.pendingConfirmation:
        return _structured(_sensitiveRequestJson(request));
      case McpSensitiveRequestStatus.rejected:
        throw const McpDriveException('approval_rejected', '用户已拒绝该敏感操作。');
      case McpSensitiveRequestStatus.expired:
        throw const McpDriveException('approval_expired', '该敏感操作已过期。');
      case McpSensitiveRequestStatus.applying:
        throw const McpDriveException('request_in_progress', '该敏感请求正在执行。');
      case McpSensitiveRequestStatus.completed:
      case McpSensitiveRequestStatus.failed:
        throw const McpDriveException('request_finished', '该敏感请求已经结束，不能重复使用。');
      case McpSensitiveRequestStatus.approved:
        break;
    }
    final payload = await _sensitive.resolve(requestId);
    return _structured(
      _sensitivePayloadJson(
        payload: payload,
        kind: kind,
        itemKind: request.itemKind,
        requestId: requestId,
      ),
    );
  }

  Future<CallToolResult> _safeCall(
    String name,
    FutureOr<CallToolResult> Function() action,
  ) async {
    var succeeded = false;
    try {
      final result = await action();
      succeeded = !result.isError;
      return result;
    } on McpDriveException catch (error) {
      return _toolError(_localizations(), error.code);
    } catch (error, stack) {
      AppLog.instance.error('mcp_tool', error, stack);
      return _toolError(_localizations(), 'operation_failed');
    } finally {
      _onCall(McpToolInvocation(toolName: name, succeeded: succeeded));
    }
  }

  CallToolResult _structured(Map<String, dynamic> value) =>
      CallToolResult.fromStructuredContent(value);

  CallToolResult _toolError(AppLocalizations l10n, String code) {
    final payload = <String, dynamic>{
      'error': {'code': code, 'message': mcpErrorMessage(l10n, code)},
    };
    return CallToolResult(
      content: [TextContent(text: jsonEncode(payload))],
      structuredContent: payload,
      isError: true,
    );
  }
}

Map<String, dynamic> _itemJson(McpDriveItemSummary item) => {
  'id': item.id,
  'kind': item.kind.name,
  'name': item.name,
  if (item.description != null) 'description': item.description,
  if (item.size != null) 'size': item.size,
  if (item.fileCount != null) 'file_count': item.fileCount,
  if (item.modifiedTime != null) 'modified_time': item.modifiedTime,
  if (item.downloads != null) 'downloads': item.downloads,
  'has_password': item.hasPassword,
  'has_description': item.hasDescription,
};

Map<String, dynamic> _sensitiveRequestJson(McpSensitiveRequest request) => {
  'status': _sensitiveStatusName(request.status),
  'request_id': request.id,
  'kind': request.kind == McpSensitiveRequestKind.shareLink
      ? 'share_link'
      : 'download_link',
  'account_id': request.accountId,
  'account_label': request.accountLabel,
  'target': {
    'kind': request.itemKind.name,
    'id': request.itemId,
    'name': request.itemName,
    'parent_id': request.parentId,
    'parent_path': _pathJson(request.parentPath),
    'path': _pathJson(request.itemPath),
  },
  'created_at': request.createdAt.toUtc().toIso8601String(),
  'expires_at': request.expiresAt.toUtc().toIso8601String(),
  if (request.executionExpiresAt != null)
    'execution_expires_at': request.executionExpiresAt!
        .toUtc()
        .toIso8601String(),
  'next_step': 'wait_for_user_confirmation_then_retry_with_request_id',
};

Map<String, dynamic> _sensitivePayloadJson({
  required McpSensitivePayload payload,
  required McpSensitiveRequestKind kind,
  required McpDriveItemKind itemKind,
  String? requestId,
}) {
  final share = payload.shareInfo;
  if (share != null) {
    return {
      'status': 'completed',
      'request_id': ?requestId,
      'kind': 'share_link',
      'item_kind': itemKind.name,
      'name': share.name,
      'url': share.url,
      'password': share.pwd,
      if (share.desc.isNotEmpty) 'description': share.desc,
    };
  }
  final direct = payload.directFile!;
  return {
    'status': 'completed',
    'request_id': ?requestId,
    'kind': kind == McpSensitiveRequestKind.downloadLink
        ? 'download_link'
        : 'share_link',
    'item_kind': itemKind.name,
    'name': direct.name,
    'url': direct.url,
    if (direct.size.isNotEmpty) 'size': direct.size,
    if (direct.time.isNotEmpty) 'modified_time': direct.time,
    'ephemeral': true,
  };
}

String _sensitiveStatusName(McpSensitiveRequestStatus status) =>
    switch (status) {
      McpSensitiveRequestStatus.pendingConfirmation => 'pending_confirmation',
      McpSensitiveRequestStatus.approved => 'approved',
      McpSensitiveRequestStatus.applying => 'applying',
      McpSensitiveRequestStatus.completed => 'completed',
      McpSensitiveRequestStatus.rejected => 'rejected',
      McpSensitiveRequestStatus.expired => 'expired',
      McpSensitiveRequestStatus.failed => 'failed',
    };

List<McpDriveActionRequest> _parseActionRequests(Object? raw) {
  if (raw is! List<Object?> || raw.isEmpty) {
    throw const McpDriveException('invalid_arguments', 'actions 必须是非空数组。');
  }
  return [
    for (final rawAction in raw)
      if (rawAction is Map)
        _parseActionRequest(Map<Object?, Object?>.from(rawAction))
      else
        throw const McpDriveException('invalid_arguments', '每个 action 必须是对象。'),
  ];
}

McpDriveActionRequest _parseActionRequest(Map<Object?, Object?> action) {
  final type = action['type'];
  if (type is! String) {
    throw const McpDriveException('invalid_arguments', 'action.type 必须是字符串。');
  }
  String? optional(String key) {
    final value = action[key];
    if (value == null || value is String) return value as String?;
    throw McpDriveException('invalid_arguments', 'action.$key 必须是字符串。');
  }

  final changeKind = switch (type) {
    'create_folder' => McpDriveChangeKind.createFolder,
    'rename_folder' => McpDriveChangeKind.renameFolder,
    'rename_file' => McpDriveChangeKind.renameFile,
    'move_file' => McpDriveChangeKind.moveFile,
    'update_file_description' => McpDriveChangeKind.updateFileDescription,
    'update_folder_description' => McpDriveChangeKind.updateFolderDescription,
    'update_item_password' => McpDriveChangeKind.updateItemPassword,
    _ => throw McpDriveException(
      'invalid_arguments',
      '不支持的 action.type：$type。',
    ),
  };
  final kind = optional('kind');
  return McpDriveActionRequest(
    kind: changeKind,
    parentId: optional('parent_id'),
    itemId: optional('item_id'),
    targetFolderId: optional('target_folder_id'),
    newName: optional('new_name'),
    description: optional('description'),
    itemKind: kind == null ? null : _parseKind(kind),
    password: optional('password'),
  );
}

Map<String, dynamic> _writeRequestJson(
  AppLocalizations l10n,
  McpDrivePlan plan,
) => {
  'request_id': plan.id,
  'status': _planStatusName(plan.status),
  'account_id': plan.accountId,
  'account_label': plan.accountLabel,
  'created_at': plan.createdAt.toUtc().toIso8601String(),
  'expires_at': plan.expiresAt.toUtc().toIso8601String(),
  if (plan.executionExpiresAt != null)
    'execution_expires_at': plan.executionExpiresAt!.toUtc().toIso8601String(),
  'actions': [
    for (final action in plan.actions)
      {
        'type': _changeKindName(action.kind),
        'parent_id': action.parentId,
        'parent_name': action.parentName,
        'parent_path': _pathJson(action.parentPath),
        'item_id': action.itemId,
        'item_kind': action.itemKind?.name,
        'current_name': action.currentName,
        'current_description': action.currentDescription,
        'new_name': action.newName,
        'description': action.description,
        'password_action': action.password == null
            ? null
            : action.password!.isEmpty
            ? 'clear'
            : 'set',
        'target_folder_id': action.targetFolderId,
        'target_folder_name': action.targetFolderName,
        'target_folder_path': _pathJson(action.targetFolderPath),
        'requires_membership': action.requiresMembership,
      },
  ],
  if (plan.results.isNotEmpty)
    'results': [
      for (final result in plan.results)
        {
          'index': result.index,
          'type': _changeKindName(result.kind),
          'succeeded': result.succeeded,
          'result_id': result.resultId,
          'error_code': result.errorCode,
          'rolled_back': result.rolledBack,
          'rollback_failed': result.rollbackFailed,
          'message': result.errorCode == null
              ? null
              : mcpErrorMessage(l10n, result.errorCode!),
        },
    ],
  if (plan.failureCode != null) 'failure_code': plan.failureCode,
  if (plan.failureCode != null)
    'failure_message': mcpErrorMessage(l10n, plan.failureCode!),
};

String mcpErrorMessage(AppLocalizations l10n, String code) => switch (code) {
  'busy' => l10n.mcpErrorBusy,
  'no_account' => l10n.mcpErrorNoAccount,
  'no_active_account' => l10n.mcpErrorNoActiveAccount,
  'account_not_found' => l10n.mcpErrorAccountNotFound,
  'invalid_arguments' => l10n.mcpErrorInvalidArguments,
  'operation_not_allowed' => l10n.mcpErrorWriteOperationNotAllowed,
  'item_not_found' => l10n.mcpErrorItemNotFound,
  'duplicate_item' => l10n.mcpErrorDuplicateItem,
  'no_change' => l10n.mcpErrorNoChange,
  'confirmation_required' => l10n.mcpErrorConfirmationRequired,
  'preflight_failed' => l10n.mcpErrorPreflightFailed,
  'request_stale' => l10n.mcpErrorPlanStale,
  'membership_required' => l10n.mcpErrorMembershipRequired,
  'password_update_failed' => l10n.mcpErrorPasswordUpdateFailed,
  'approval_rejected' => l10n.mcpErrorApprovalRejected,
  'approval_expired' => l10n.mcpErrorApprovalExpired,
  'request_in_progress' => l10n.mcpErrorRequestInProgress,
  'request_not_found' => l10n.mcpErrorRequestNotFound,
  'request_finished' => l10n.mcpErrorRequestFinished,
  'share_info_failed' => l10n.mcpErrorShareInfoFailed,
  'download_link_failed' => l10n.mcpErrorDownloadLinkFailed,
  'file_description_cannot_be_empty' =>
    l10n.mcpErrorFileDescriptionCannotBeEmpty,
  'share_password_required' => l10n.mcpErrorSharePasswordRequired,
  'share_password_invalid' => l10n.mcpErrorSharePasswordInvalid,
  'share_unavailable' => l10n.mcpErrorShareUnavailable,
  'share_parse_failed' => l10n.mcpErrorShareParseFailed,
  'upstream_failed' => l10n.mcpErrorUpstreamFailed,
  _ => l10n.mcpErrorOperationFailed,
};

String _planStatusName(McpDrivePlanStatus status) => switch (status) {
  McpDrivePlanStatus.pendingConfirmation => 'pending_confirmation',
  McpDrivePlanStatus.approved => 'approved',
  McpDrivePlanStatus.applying => 'applying',
  McpDrivePlanStatus.completed => 'completed',
  McpDrivePlanStatus.completedWithErrors => 'completed_with_errors',
  McpDrivePlanStatus.rejected => 'rejected',
  McpDrivePlanStatus.expired => 'expired',
  McpDrivePlanStatus.failed => 'failed',
};

String _changeKindName(McpDriveChangeKind kind) => switch (kind) {
  McpDriveChangeKind.createFolder => 'create_folder',
  McpDriveChangeKind.renameFolder => 'rename_folder',
  McpDriveChangeKind.renameFile => 'rename_file',
  McpDriveChangeKind.moveFile => 'move_file',
  McpDriveChangeKind.updateFileDescription => 'update_file_description',
  McpDriveChangeKind.updateFolderDescription => 'update_folder_description',
  McpDriveChangeKind.updateItemPassword => 'update_item_password',
};

List<Map<String, dynamic>> _pathJson(List<McpPathEntry> path) => [
  for (final node in path) {'id': node.id, 'name': node.name},
];

String? _optionalString(Map<String, dynamic> args, String name) {
  final value = args[name];
  if (value == null) return null;
  if (value is String) return value;
  throw McpDriveException('invalid_arguments', '$name 必须是字符串。');
}

String _requiredString(Map<String, dynamic> args, String name) {
  final value = _optionalString(args, name);
  if (value == null) {
    throw McpDriveException('invalid_arguments', '$name 不能为空。');
  }
  return value;
}

int? _optionalInt(Map<String, dynamic> args, String name) {
  final value = args[name];
  if (value == null) return null;
  if (value is int) return value;
  throw McpDriveException('invalid_arguments', '$name 必须是整数。');
}

McpDriveItemKind _parseKind(String value) => switch (value) {
  'file' => McpDriveItemKind.file,
  'folder' => McpDriveItemKind.folder,
  _ => throw const McpDriveException('invalid_arguments', 'kind 无效。'),
};

McpSearchKind _parseSearchKind(String value) => switch (value) {
  'all' => McpSearchKind.all,
  'file' => McpSearchKind.file,
  'folder' => McpSearchKind.folder,
  _ => throw const McpDriveException('invalid_arguments', 'kind 无效。'),
};

bool _constantTimeEquals(String a, String b) {
  final left = a.codeUnits;
  final right = b.codeUnits;
  var difference = left.length ^ right.length;
  final maxLength = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < maxLength; i++) {
    final x = i < left.length ? left[i] : 0;
    final y = i < right.length ? right[i] : 0;
    difference |= x ^ y;
  }
  return difference == 0;
}
