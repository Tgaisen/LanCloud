import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/mcp/mcp_server_controller.dart';
import '../core/transfer/transfer_manager_provider.dart';

/// 在应用根组件观察前后台切换，驱动 MCP 状态核对和传输六小时计时。
///
/// 这里不持有业务状态；桌面端相关调用为空操作。
class AppForegroundLifecycleObserver extends ConsumerStatefulWidget {
  const AppForegroundLifecycleObserver({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppForegroundLifecycleObserver> createState() =>
      _AppForegroundLifecycleObserverState();
}

class _AppForegroundLifecycleObserverState
    extends ConsumerState<AppForegroundLifecycleObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final transfers = ref.read(transferManagerProvider);
    if (state == AppLifecycleState.resumed) {
      transfers.setAppInForeground(true);
      unawaited(ref.read(mcpServerControllerProvider).refreshForegroundState());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      transfers.setAppInForeground(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
