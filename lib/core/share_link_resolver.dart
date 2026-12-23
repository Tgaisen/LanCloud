import 'package:dio/dio.dart' show CancelToken;

import 'api/lanzou_client.dart';
import 'api/models.dart';

sealed class LanzouShareResolution {
  const LanzouShareResolution();
}

final class ResolvedLanzouFileShare extends LanzouShareResolution {
  const ResolvedLanzouFileShare(this.file);

  final DirectFile file;
}

final class ResolvedLanzouFolderShare extends LanzouShareResolution {
  const ResolvedLanzouFolderShare(this.folder);

  final FolderShareDetail folder;
}

final RegExp _folderShareUrlPattern = RegExp(
  r'lanzou[a-z]*\.com/(s/)?b[a-zA-Z0-9]{7,}',
);

/// 仅按 URL 形态预判常见的蓝奏云文件夹分享链接。
///
/// 自定义域名或其它未知形式不会在这里被直接归类，而是交给解析器按
/// “文件优先、失败回退文件夹”的规则处理。
bool looksLikeLanzouFolderShareLink(String link) =>
    _folderShareUrlPattern.hasMatch(link);

/// 解析公开蓝奏云分享链接，供“打开链接”和 MCP 共用。
///
/// 形似文件夹的链接直接解析文件夹；其余先解析文件，只有遇到非密码类的
/// [LanzouException] 才回退到文件夹解析，避免正常文件分享多出一次页面请求。
/// 密码缺失或错误原样抛出，不能靠回退到另一类型掩盖。
Future<LanzouShareResolution> resolveLanzouShareLink(
  LanzouClient client,
  String link, {
  String pwd = '',
  bool withDescription = false,
  CancelToken? cancelToken,
}) async {
  if (looksLikeLanzouFolderShareLink(link)) {
    final folder = await client.resolveFolderShare(
      link,
      pwd: pwd,
      cancelToken: cancelToken,
    );
    return ResolvedLanzouFolderShare(folder);
  }
  try {
    final file = await client.resolveFileShare(
      link,
      pwd: pwd,
      withDescription: withDescription,
      cancelToken: cancelToken,
    );
    return ResolvedLanzouFileShare(file);
  } on NeedPasswordException {
    rethrow;
  } on WrongPasswordException {
    rethrow;
  } on LanzouException {
    final folder = await client.resolveFolderShare(
      link,
      pwd: pwd,
      cancelToken: cancelToken,
    );
    return ResolvedLanzouFolderShare(folder);
  }
}
