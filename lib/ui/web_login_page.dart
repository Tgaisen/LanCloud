import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/account_login.dart';
import '../core/api/lanzou_client.dart';
import '../core/cookie_header.dart';
import '../core/platform_capabilities.dart';
import '../core/webview_diagnostics.dart';
import 'app_icons.dart';
import 'common.dart';
import 'lanzou_webview.dart';
import 'm3e.dart';
import '../l10n/l10n.dart';

const _mobileWebLoginUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) '
    'AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0.0.0 Mobile Safari/537.36';

/// 移动版登录页 UA；其它平台返回 null，交给 WebView 使用默认 UA。
String? webLoginUserAgentFor(PlatformCapabilities capabilities) {
  return capabilities.usesMobileWebUserAgent ? _mobileWebLoginUserAgent : null;
}

/// 用内嵌浏览器完成登录，登录成功后读取系统 Cookie 并保存账号。
class WebLoginPage extends ConsumerStatefulWidget {
  const WebLoginPage({super.key});

  @override
  ConsumerState<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends ConsumerState<WebLoginPage> {
  /// 登录页跟着「网盘接口域名」设置走（web_login_page 不写死 pc.woozooo.com）。
  String get _loginUrl => LanzouClient.loginUrl;

  bool _checking = false;
  bool _done = false;
  double _progress = 0;
  String? _error;
  late final WebViewDiagnostics _diagnostics;
  late final LanCloudWebViewController _webView;

  @override
  void initState() {
    super.initState();
    _diagnostics = WebViewDiagnostics(name: 'web-login')..opened(_loginUrl);
    _webView = LanCloudWebViewController(
      uri: Uri.parse(_loginUrl),
      diagnostics: _diagnostics,
      userAgent: webLoginUserAgentFor(ref.read(platformCapabilitiesProvider)),
      onProgress: (progress) {
        if (mounted) setState(() => _progress = progress / 100);
      },
      onPageFinished: _handlePageFinished,
      onInitializationError: (error, _) {
        if (mounted) setState(() => _error = '$error');
      },
    );
  }

  @override
  void dispose() {
    _diagnostics.closed();
    super.dispose();
  }

  Future<void> _tryCapture() async {
    if (_checking || _done) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    // 检测登录时显示与「解析中」同款的进度弹窗
    unawaited(showLoadingDialog(context, context.l10n.checking));
    var success = false;
    try {
      final map = await _webView.readCookies();
      final header = serializeCookieHeader(map);
      if ((map['ylogin'] ?? '').isEmpty ||
          (map['phpdisk_info'] ?? '').isEmpty) {
        if (mounted) {
          setState(() {
            _checking = false;
            _error = context.l10n.noLoginDetected;
          });
        }
        return;
      }
      await ref.read(accountLoginProvider).addAccountFromCookie(header);
      if (!mounted) return;
      setState(() {
        _done = true;
        _checking = false;
      });
      success = true;
    } on CookieFormatException {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = context.l10n.cookieMissingYlogin;
        });
      }
    } on CookieInvalidException {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = context.l10n.cookieInvalid;
        });
      }
    } on LanzouException catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = context.l10n.lanzouError(e);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _error = '$e';
        });
      }
    } finally {
      // 先关掉进度弹窗，再决定是否关闭本页
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (success && mounted) Navigator.of(context).pop(true);
  }

  void _handlePageFinished(String url) {
    if (mounted && url.contains('mydisk')) {
      unawaited(_tryCapture());
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final large = isLargeLayout(context);
    return Scaffold(
      backgroundColor: large ? scheme.surfaceContainer : null,
      appBar: AppBar(
        backgroundColor: large ? Colors.transparent : null,
        scrolledUnderElevation: 0,
        title: Text(l10n.webLogin),
        leading: const AppBarBackButton(),
        actions: [
          TextButton(
            onPressed: _checking ? null : _tryCapture,
            child: Text(_checking ? l10n.checking : l10n.finishLogin),
          ),
        ],
      ),
      body: Md3eBodyCard(
        // WebView 是不透明内容，裁到圆角卡片里；小屏保持整页布局。
        clipContent: true,
        child: BodySideInset(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                color: scheme.secondaryContainer,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Text(
                  l10n.webLoginGuide,
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
              if (_progress < 1) M3eLinearProgressIndicator(value: _progress),
              Expanded(child: LanCloudWebView(controller: _webView)),
              if (_error != null)
                Container(
                  width: double.infinity,
                  color: scheme.errorContainer,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 18,
                        color: scheme.onErrorContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(color: scheme.onErrorContainer),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
