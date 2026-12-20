import 'mcp_drive_write_service.dart';
import 'mcp_sensitive_access_service.dart';

/// 待确认网盘写入请求出现和结束时提醒用户的窄接口。
abstract interface class McpPlanAttentionSink {
  Future<void> showMcpPlanPending(McpDrivePlan plan);

  Future<void> showMcpSensitivePending(McpSensitiveRequest request);

  Future<void> clearMcpPlanPending();
}
