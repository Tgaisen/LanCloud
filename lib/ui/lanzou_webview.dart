import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_all/webview_all.dart';

import '../core/app_log.dart';
import '../core/webview_diagnostics.dart';
import 'lanzou_mobile_profile_compat.dart';

typedef LanCloudWebViewProgressCallback = void Function(int progress);
typedef LanCloudWebViewPageCallback = void Function(String url);
typedef LanCloudWebViewToastCallback = void Function(String message);
typedef LanCloudWebViewFailureCallback = void Function(
  LanCloudWebViewFailure failure,
);
typedef LanCloudWebViewErrorCallback = void Function(
  Object error,
  StackTrace stackTrace,
);

@immutable
final class LanCloudWebViewFailure {
  const LanCloudWebViewFailure({
    required this.url,
    required this.code,
    required this.description,
  });

  final String? url;
  final Object code;
  final String description;
}

/// 把 webview_all 的控制器细节收在一个 UI 适配层里。
///
/// 页面只负责加载状态和业务回调；Cookie 写入顺序、用户脚本注入和 JS 通道
/// 注册都由这里统一保证。这样以后调整 WebView 实现时不需要再改两个页面。
final class LanCloudWebViewController {
  LanCloudWebViewController({
    required this.uri,
    required this.diagnostics,
    Map<String, String> cookies = const {},
    this.userAgent,
    this.enableZoom = true,
    this.enableProfileCompatibility = false,
    this.onProgress,
    this.onPageStarted,
    this.onPageFinished,
    this.onProfileToast,
    this.onFailure,
    this.onLoadRequested,
    this.onInitializationError,
  }) : _cookies = Map.unmodifiable(cookies);

  final Uri uri;
  final WebViewDiagnostics diagnostics;
  final String? userAgent;
  final bool enableZoom;
  final bool enableProfileCompatibility;
  final LanCloudWebViewProgressCallback? onProgress;
  final LanCloudWebViewPageCallback? onPageStarted;
  final LanCloudWebViewPageCallback? onPageFinished;
  final LanCloudWebViewToastCallback? onProfileToast;
  final LanCloudWebViewFailureCallback? onFailure;
  final VoidCallback? onLoadRequested;
  final LanCloudWebViewErrorCallback? onInitializationError;

  final WebViewController _controller = WebViewController();
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  final Map<String, String> _cookies;

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      diagnostics.created();
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.enableZoom(enableZoom);
      if (userAgent case final value?) {
        await _controller.setUserAgent(value);
      }
      await _controller.setNavigationDelegate(_navigationDelegate());
      if (enableProfileCompatibility) {
        await _controller.addJavaScriptChannel(
          lanzouMobileProfileToastHandler,
          onMessageReceived: (message) {
            final text = lanzouMobileProfileToastMessage([message.message]);
            if (text != null) onProfileToast?.call(text);
          },
        );
        await _controller.addUserScript(
          const WebViewUserScript(
            source: lanzouMobileProfileCompatibilityScript,
            injectionTime: WebViewUserScriptInjectionTime.documentEnd,
          ),
        );
      }
      await loadWithCookies(_cookies);
    } catch (error, stackTrace) {
      AppLog.instance.error('webview', error, stackTrace);
      onInitializationError?.call(error, stackTrace);
    }
  }

  NavigationDelegate _navigationDelegate() {
    return NavigationDelegate(
      onPageStarted: (url) {
        diagnostics.loadStarted(url);
        onPageStarted?.call(url);
      },
      onPageFinished: (url) {
        diagnostics.loadStopped(url);
        onPageFinished?.call(url);
      },
      onProgress: (progress) {
        diagnostics.progress(progress);
        onProgress?.call(progress);
      },
      onWebResourceError: (error) {
        final code = error.errorType?.name ?? error.errorCode;
        diagnostics.loadFailed(error.url, code, error.description);
        onFailure?.call(
          LanCloudWebViewFailure(
            url: error.url,
            code: code,
            description: error.description,
          ),
        );
      },
    );
  }

  Future<void> loadWithCookies(Map<String, String> cookies) async {
    await _writeCookies(cookies);
    await _verifyCookies(cookies);
    diagnostics.loadRequested(uri.toString());
    await _controller.loadRequest(uri);
    onLoadRequested?.call();
  }

  Future<void> reload() => _controller.reload();

  Future<Map<String, String>> readCookies() async {
    final values = await _cookieManager.getCookies(domain: uri);
    return {
      for (final cookie in values)
        if (cookie.name.isNotEmpty) cookie.name: cookie.value,
    };
  }

  Future<void> _writeCookies(Map<String, String> cookies) async {
    if (cookies.isEmpty) return;
    final domain = uri.host;
    if (domain.isEmpty) {
      throw StateError('WebView Cookie 缺少域名');
    }
    for (final MapEntry(:key, :value) in cookies.entries) {
      if (key.trim().isEmpty) continue;
      await _cookieManager.setCookie(
        WebViewCookie(
          name: key.trim(),
          value: value.trim(),
          domain: domain,
          path: '/',
          isSecure: uri.scheme == 'https',
        ),
      );
    }
  }

  Future<void> _verifyCookies(Map<String, String> expected) async {
    final required = [
      for (final name in const ['ylogin', 'phpdisk_info'])
        if (expected.containsKey(name)) name,
    ];
    if (required.isEmpty) return;
    final actual = await readCookies();
    for (final name in required) {
      if (actual[name] != expected[name]) {
        throw StateError('写入登录凭据失败');
      }
    }
  }
}

class LanCloudWebView extends StatefulWidget {
  const LanCloudWebView({super.key, required this.controller});

  final LanCloudWebViewController controller;

  @override
  State<LanCloudWebView> createState() => _LanCloudWebViewState();
}

class _LanCloudWebViewState extends State<LanCloudWebView> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.initialize());
  }

  @override
  Widget build(BuildContext context) {
    return WebViewWidget(controller: widget.controller._controller);
  }
}
