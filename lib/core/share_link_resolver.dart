import 'package:dio/dio.dart' show CancelToken;

import 'api/lanzou_client.dart';
import 'api/models.dart';

export 'api/models.dart'
    show
        LanzouShareResolution,
        ResolvedLanzouFileShare,
        ResolvedLanzouFolderShare;

/// 解析公开蓝奏云分享链接，供“打开链接”和 MCP 共用。
///
/// 类型由分享页内容决定；域名和路径只用于在页面不可达时尝试官方镜像，
/// 不再作为文件或文件夹的判据。
Future<LanzouShareResolution> resolveLanzouShareLink(
  LanzouClient client,
  String link, {
  String pwd = '',
  bool withDescription = false,
  bool enforcePublicNetwork = false,
  CancelToken? cancelToken,
}) => client.resolvePublicShareLink(
  link,
  pwd: pwd,
  withDescription: withDescription,
  enforcePublicNetwork: enforcePublicNetwork,
  cancelToken: cancelToken,
);
