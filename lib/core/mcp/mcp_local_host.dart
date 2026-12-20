import 'package:flutter/foundation.dart';

import 'mcp_drive_service.dart';
import 'mcp_drive_write_service.dart';
import 'mcp_sensitive_access_service.dart';

@immutable
final class McpToolInvocation {
  const McpToolInvocation({required this.toolName, required this.succeeded});

  final String toolName;
  final bool succeeded;
}

/// 启动 MCP 监听器时固化的访问策略；运行期间只能在关闭服务后修改。
@immutable
final class McpAccessPolicy {
  const McpAccessPolicy({
    this.allowLanAccess = false,
    this.lanAddresses = const [],
    this.readOnly = false,
    this.requireWriteConfirmation = true,
    this.allowShareLinkAccess = false,
    this.allowDownloadLinkAccess = false,
  });

  final bool allowLanAccess;
  final List<String> lanAddresses;
  final bool readOnly;
  final bool requireWriteConfirmation;
  final bool allowShareLinkAccess;
  final bool allowDownloadLinkAccess;
}

/// 本地 MCP 监听器的窄生命周期接口，便于测试控制器而不启动真实端口。
abstract interface class McpLocalHost {
  /// 实际绑定的端口；配置为自动端口时可能与请求端口不同。
  int get port;

  Future<void> start();

  Future<void> stop();
}

typedef McpHostFactory = McpLocalHost Function({
  required int port,
  required String token,
  required McpDriveService drive,
  required McpDriveWriteService writes,
  required McpSensitiveAccessService sensitive,
  required McpAccessPolicy access,
  required String Function() language,
  required void Function(McpToolInvocation invocation) onCall,
});
