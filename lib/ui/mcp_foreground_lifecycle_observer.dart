import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/mcp/mcp_server_controller.dart';

/// 在应用根组件观察回到前台，核对 Android MCP 前台服务是否仍与监听器一致。
///
/// 桌面端控制器没有前台服务，核对为空操作；这里不持有额外状态。
class McpForegroundLifecycleObserver extends ConsumerStatefulWidget {
  const McpForegroundLifecycleObserver({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<McpForegroundLifecycleObserver> createState() =>
      _McpForegroundLifecycleObserverState();
}

class _McpForegroundLifecycleObserverState
    extends ConsumerState<McpForegroundLifecycleObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(ref.read(mcpServerControllerProvider).refreshForegroundState());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
