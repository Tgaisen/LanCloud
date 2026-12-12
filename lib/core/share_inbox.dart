import 'dart:async';

import 'package:flutter/services.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'platform_capabilities.dart';

/// 其他应用分享进来的内容收件箱：
/// 冷启动读取初始分享，运行中通过流接收新分享，交给 RootShell 处理。
///
/// 只有当前实现具备接收分享能力时，才会读取初始内容或订阅运行中媒体流。
class SharedInbox {
  SharedInbox({PlatformCapabilities? capabilities})
    : _capabilities = capabilities ?? PlatformCapabilities.current;

  static final SharedInbox instance = SharedInbox();

  final PlatformCapabilities _capabilities;

  String? pendingText;
  List<String> pendingFiles = [];
  void Function(String text)? onText;
  void Function(List<String> files)? onFiles;

  StreamSubscription<List<SharedMediaFile>>? _mediaSub;
  static const MethodChannel _nativeChannel = MethodChannel(
    'lancloud/share_inbox',
  );
  bool _usesNativeFiles = false;

  Future<void> init() async {
    if (!_capabilities.supportsIncomingShare) return;
    final nativeFiles = await _readNativeInitialFiles();
    if (nativeFiles != null) {
      _usesNativeFiles = true;
      _addFiles(nativeFiles);
      return;
    }
    try {
      final media = await ReceiveSharingIntent.instance.getInitialMedia();
      for (final m in media) {
        if (m.type == SharedMediaType.text || m.type == SharedMediaType.url) {
          if (m.path.trim().isNotEmpty) pendingText ??= m.path.trim();
        } else if (m.path.isNotEmpty) {
          pendingFiles.add(m.path);
        }
      }
    } catch (_) {}
  }

  void attach() {
    if (!_capabilities.supportsIncomingShare) return;
    if (_usesNativeFiles) {
      _nativeChannel.setMethodCallHandler((MethodCall call) async {
        if (call.method != 'files') return;
        final args = call.arguments;
        if (args is! List) return;
        final files = _filesFrom(args);
        if (files.isNotEmpty) onFiles?.call(files);
      });
      unawaited(_notifyNative('ready'));
      return;
    }
    _mediaSub ??= ReceiveSharingIntent.instance.getMediaStream().listen((
      files,
    ) {
      final texts = <String>[];
      final paths = <String>[];
      for (final f in files) {
        if (f.type == SharedMediaType.text || f.type == SharedMediaType.url) {
          if (f.path.trim().isNotEmpty) texts.add(f.path.trim());
        } else {
          paths.add(f.path);
        }
      }
      if (texts.isNotEmpty) onText?.call(texts.join(' '));
      if (paths.isNotEmpty) onFiles?.call(paths);
    });
  }

  void dispose() {
    _mediaSub?.cancel();
    _mediaSub = null;
    if (_usesNativeFiles) {
      _nativeChannel.setMethodCallHandler(null);
      unawaited(_notifyNative('detach'));
    }
  }

  Future<List<String>?> _readNativeInitialFiles() async {
    try {
      final files = await _nativeChannel.invokeMethod<List<Object?>>(
        'getInitialFiles',
      );
      return _filesFrom(files ?? const []);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  void _addFiles(Iterable<String> files) {
    for (final path in files) {
      if (!pendingFiles.contains(path)) {
        pendingFiles.add(path);
      }
    }
  }

  static List<String> _filesFrom(Iterable<Object?> values) => [
    for (final value in values)
      if (value is String && value.trim().isNotEmpty) value,
  ];

  Future<void> _notifyNative(String method) async {
    try {
      await _nativeChannel.invokeMethod<void>(method);
    } on PlatformException {
      // 原生分享通道不可用时保持现有收件状态。
    } on MissingPluginException {
      // Android 使用 receive_sharing_intent，没有这套文件通道。
    }
  }
}
