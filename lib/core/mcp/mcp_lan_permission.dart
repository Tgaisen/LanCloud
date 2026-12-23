import '../app_permissions.dart';

/// MCP 局域网访问所需的平台权限边界。
///
/// Windows/Linux 不注入实现；Android 通过现有本地网络权限通道检查和申请，
/// 避免控制器直接依赖页面或原生 MethodChannel。
abstract interface class McpLanPermission {
  Future<bool> hasPermission();

  Future<bool> requestPermission();
}

/// 复用 WebDAV 等 Android 功能共用的本地网络权限入口。
final class AppPermissionsMcpLanPermission implements McpLanPermission {
  const AppPermissionsMcpLanPermission();

  @override
  Future<bool> hasPermission() =>
      AppPermissions.instance.hasLocalNetworkPermission();

  @override
  Future<bool> requestPermission() =>
      AppPermissions.instance.requestLocalNetwork();
}
