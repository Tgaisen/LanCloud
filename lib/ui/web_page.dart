import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/app_log.dart';
import '../core/cookie_header.dart';
import '../core/external_link.dart';
import '../core/webview_diagnostics.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'lanzou_webview.dart';
import 'm3e.dart';

/// 统一 WebView 页：个人中心与分享页在应用内打开。
///
/// 账号 Cookie 会先完整写入 WebView，再开始首次导航，避免蓝奏云把残缺登录态
/// 当成退出。WebView 随页面进入直接参与显示，不再为转场暂缓显示或退出截图。
class WebPage extends StatefulWidget {
  const WebPage({
    super.key,
    required this.title,
    required this.url,
    this.cookie,
    this.enableLanzouMobileProfileCompatibility = false,
  });

  final String title;
  final String url;
  final String? cookie;
  final bool enableLanzouMobileProfileCompatibility;

  @override
  State<WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<WebPage> {
  late final WebViewDiagnostics _diagnostics;
  late final LanCloudWebViewController _webView;
  late final Map<String, String> _cookies;

  double _progress = 0;
  bool _preparing = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _diagnostics = WebViewDiagnostics(name: 'web-page:${widget.title}')
      ..opened(widget.url);
    _cookies = parseCookieHeader(widget.cookie ?? '');
    _webView = LanCloudWebViewController(
      uri: Uri.parse(widget.url),
      diagnostics: _diagnostics,
      cookies: _cookies,
      enableProfileCompatibility: widget.enableLanzouMobileProfileCompatibility,
      onProgress: (progress) {
        if (mounted) setState(() => _progress = progress / 100);
      },
      onLoadRequested: () {
        if (mounted) setState(() => _preparing = false);
      },
      onProfileToast: (message) {
        if (mounted) showAppToast(context, message);
      },
      onInitializationError: (error, _) {
        if (!mounted) return;
        setState(() {
          _preparing = false;
          _loadError = '$error';
        });
      },
    );
  }

  @override
  void dispose() {
    _diagnostics.closed();
    super.dispose();
  }

  Future<void> _reload() async {
    if (_preparing) return;
    if (_loadError != null) {
      await _loadWithCookies();
      return;
    }
    try {
      await _webView.reload();
    } catch (error, stackTrace) {
      AppLog.instance.error('webview', error, stackTrace);
      if (mounted) setState(() => _loadError = '$error');
    }
  }

  Future<void> _loadWithCookies() async {
    if (!mounted) return;
    setState(() {
      _preparing = true;
      _loadError = null;
      _progress = 0;
    });
    try {
      await _webView.loadWithCookies(_cookies);
    } catch (error, stackTrace) {
      AppLog.instance.error('webview', error, stackTrace);
      if (mounted) setState(() => _loadError = '$error');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final large = isLargeLayout(context);
    return Scaffold(
      backgroundColor: large
          ? Theme.of(context).colorScheme.surfaceContainer
          : null,
      appBar: AppBar(
        backgroundColor: large ? Colors.transparent : null,
        scrolledUnderElevation: 0,
        title: Text(widget.title),
        leading: const AppBarBackButton(),
        actions: [
          IconButton(
            tooltip: l10n.refresh,
            icon: const Icon(Icons.refresh),
            onPressed: _preparing ? null : _reload,
          ),
          IconButton(
            tooltip: l10n.openLink,
            icon: const Icon(Icons.open_in_browser),
            onPressed: () => openExternalUrl(Uri.parse(widget.url)),
          ),
        ],
      ),
      body: Md3eBodyCard(
        clipContent: true,
        child: BodySideInset(
          child: Stack(
            children: [
              LanCloudWebView(controller: _webView),
              if (!_preparing && _loadError == null && _progress < 1)
                Align(
                  alignment: Alignment.topCenter,
                  child: M3eLinearProgressIndicator(value: _progress),
                ),
              if (_preparing)
                Center(
                  child: M3eLoadingIndicator(semanticsLabel: l10n.loading),
                ),
              if (_loadError case final error?)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.cloud_off,
                          size: 40,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l10n.loadFailed(error),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _loadWithCookies,
                          child: Text(l10n.retry),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
