import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/lanzou_client.dart';
import '../core/account_login.dart';
import '../core/account_state.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'm3e.dart';
import 'onboarding_layout.dart';
import 'predictive_back_transitions.dart';
import 'restore_page.dart';
import 'system_ui.dart';
import 'web_login_page.dart';

/// 打开登录弹窗（MD3E 底部弹窗）；返回 true 表示登录成功。
Future<bool> showLoginSheet(BuildContext context) async {
  final ok = await showAppSheet<bool>(context, child: const LoginSheet());
  return ok == true;
}

/// 登录入口弹窗：网页登录 / Cookie 登录（不含 logo）。
class LoginSheet extends StatelessWidget {
  const LoginSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              l10n.login,
              style: context.m3eEmphasizedTheme.titleLarge,
            ),
          ),
          const LoginEntries(onSheet: true),
        ],
      ),
    );
  }
}

/// 登录方式入口：网页登录、Cookie 登录。弹窗与兜底页面共用。
class LoginEntries extends StatelessWidget {
  const LoginEntries({super.key, this.onSheet = false, this.onRestore});

  /// 在底部弹窗里（弹窗底色 surfaceContainerLow，列表组要高一档才不糊在一起）。
  final bool onSheet;

  /// 未登录的首次启动页传入；添加账号弹窗不提供恢复入口。
  final VoidCallback? onRestore;

  Future<void> _webLogin(BuildContext context) async {
    final ok = await Navigator.of(
      context,
    ).push<bool>(LanCloudPageRoute<bool>(builder: (_) => const WebLoginPage()));
    if (!context.mounted || ok != true) return;
    // 弹窗场景：登录成功后关闭弹窗；页面场景：外壳会自动切到主界面
    if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
  }

  Future<void> _cookieLogin(BuildContext context) async {
    final ok = await showCookieLoginDialog(context);
    if (!context.mounted || !ok) return;
    if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final loginChildren = <Widget>[
      ListTile(
        leading: const Icon(Icons.public),
        title: Text(l10n.webLogin),
        subtitle: Text(l10n.webLoginRecommended),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _webLogin(context),
      ),
      ListTile(
        leading: const Icon(Icons.badge_outlined),
        title: Text(l10n.cookieLogin),
        onTap: () => _cookieLogin(context),
      ),
    ];
    if (onSheet) {
      // 弹窗自身已有“登录”标题，列表组直接作为内容最后一块。
      return SheetListGroup(
        margin: SheetListGroup.endMargin,
        children: loginChildren,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 页面或右窗格容器已负责顶部 16dp。
        M3eSectionHeader(l10n.login, topPadding: 0),
        SegmentedList(children: loginChildren),
        if (onRestore != null) ...[
          M3eSectionHeader(l10n.restoreGroupTitle),
          SegmentedList(
            children: [
              ListTile(
                leading: const Icon(Icons.settings_backup_restore),
                title: Text(l10n.restoreExistingBackup),
                trailing: const Icon(Icons.chevron_right),
                onTap: onRestore,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Cookie 登录弹窗：获取步骤 + 粘贴框 + 校验登录；返回 true 表示登录成功。
Future<bool> showCookieLoginDialog(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => const _CookieLoginDialog(),
  );
  return ok == true;
}

class _CookieLoginDialog extends ConsumerStatefulWidget {
  const _CookieLoginDialog();

  @override
  ConsumerState<_CookieLoginDialog> createState() => _CookieLoginDialogState();
}

class _CookieLoginDialogState extends ConsumerState<_CookieLoginDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final cookie = _controller.text.trim();
    if (cookie.isEmpty) {
      setState(() => _error = l10n.pleasePasteCookie);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(accountLoginProvider).addAccountFromCookie(cookie);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on CookieFormatException {
      _showError(l10n.cookieMissingYlogin);
    } on CookieInvalidException {
      _showError(l10n.cookieInvalid);
    } on LanzouException catch (e) {
      _showError(l10n.lanzouError(e));
    } catch (e) {
      _showError('$e');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return formDialogPan(
      context,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        title: Text(l10n.cookieLogin),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.howToGetCookie,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.cookieSteps,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                TextField(
                  contextMenuBuilder: m3eEditableTextContextMenuBuilder,
                  controller: _controller,
                  maxLines: 6,
                  minLines: 3,
                  decoration: errorState(
                    context,
                    InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: l10n.lanzouCookie,
                      hintText: l10n.cookieHint,
                    ),
                    _error,
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.cookiePrivacy,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? l10n.verifying : l10n.saveAndLogin),
          ),
        ],
      ),
    );
  }
}

/// 无账号时的兜底页面（已同意协议但未登录）。
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({
    super.key,
    this.firstRun = false,
    this.credentialsResetNotice = false,
  });

  final bool firstRun;

  /// 安全存储跨大版本后不可迁移时，明确说明为什么回到了登录页。
  final bool credentialsResetNotice;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  bool _restoreOpen = false;
  bool _restoreForward = true;
  int _restoreGeneration = 0;

  /// 宽屏内嵌恢复流程跨过 840dp 来回缩放时，靠它保留正在填写的表单和阶段。
  GlobalKey? _embeddedRestoreKey;
  final FocusNode _paneFocus = FocusNode(debugLabel: '开始使用右窗格');

  @override
  void dispose() {
    _paneFocus.dispose();
    super.dispose();
  }

  Future<void> _restoreThroughRoute() async {
    final result = await Navigator.of(context).push<RestorePageResult>(
      LanCloudPageRoute<RestorePageResult>(builder: (_) => const RestorePage()),
    );
    if (!mounted) return;
    // 完整恢复会由 RootShell 自动切到主界面；仅恢复数据时仍停留在这里。
    if (result == RestorePageResult.restored &&
        ref.read(accountStateProvider).store.activeUid == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.restoreDataDone)));
    }
  }

  Future<void> _handleRestoreTap() async {
    if (_restoreOpen) return;
    if (MediaQuery.sizeOf(context).width >= kOnboardingWideBreakpoint) {
      setState(() {
        _restoreGeneration += 1;
        _embeddedRestoreKey = GlobalKey();
        _restoreForward = true;
        _restoreOpen = true;
      });
      _paneFocus.requestFocus();
      return;
    }
    await _restoreThroughRoute();
  }

  void _closeEmbeddedRestore(int generation) {
    if (!mounted || !_restoreOpen || generation != _restoreGeneration) return;
    setState(() {
      _restoreForward = false;
      _restoreOpen = false;
    });
    _paneFocus.requestFocus();
  }

  void _handleEmbeddedRestored(int generation, RestorePageResult result) {
    if (!mounted ||
        !_restoreOpen ||
        generation != _restoreGeneration ||
        result != RestorePageResult.restored) {
      return;
    }
    // 带着有效登录态恢复时，RootShell 会直接换成主界面，不能在这里 pop 根路由。
    if (ref.read(accountStateProvider).store.activeUid != null) return;
    setState(() {
      _restoreForward = false;
      _restoreOpen = false;
    });
    _paneFocus.requestFocus();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.restoreDataDone)));
  }

  RestorePage _buildHostedRestore() {
    final generation = _restoreGeneration;
    return RestorePage(
      key: _embeddedRestoreKey,
      embedded: true,
      onClose: () => _closeEmbeddedRestore(generation),
      onRestored: (result) => _handleEmbeddedRestored(generation, result),
    );
  }

  Widget _brand(BuildContext context, {required bool wide}) {
    final l10n = context.l10n;
    return OnboardingBrand(
      icon: Icons.person,
      title: l10n.startUsingTitle,
      subtitle: l10n.startUsingSubtitle,
      wide: wide,
    );
  }

  Widget _actions(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.credentialsResetNotice) ...[
          Semantics(
            liveRegion: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.secureStorageResetTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      context.l10n.secureStorageResetMessage,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
        ],
        LoginEntries(
          onRestore: widget.firstRun ? () => _handleRestoreTap() : null,
        ),
      ],
    );
  }

  Widget _buildWideLandingPane(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Padding(
      padding: EdgeInsets.only(top: topInset + OnboardingWideFrame.outerGap),
      child: OnboardingMainCard(
        child: LayoutBuilder(
          builder: (context, constraints) {
            const verticalPadding = 32.0;
            final viewportHeight = math.max(
              0.0,
              constraints.maxHeight - verticalPadding * 2,
            );
            final horizontalPadding = onboardingHorizontalPadding(
              constraints.maxWidth,
            );
            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: verticalPadding,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: viewportHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: kOnboardingContentMaxWidth,
                    ),
                    child: _actions(context),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildWideFirstRun(BuildContext context) {
    final Widget pane;
    if (_restoreOpen) {
      _embeddedRestoreKey ??= GlobalKey();
      pane = _buildHostedRestore();
    } else {
      pane = _buildWideLandingPane(context);
    }
    return OnboardingWideCanvas(
      brand: _brand(context, wide: true),
      child: Focus(
        focusNode: _paneFocus,
        skipTraversal: true,
        child: OnboardingPageTransitionSwitcher(
          reverse: !_restoreForward,
          child: KeyedSubtree(
            key: _restoreOpen
                ? ValueKey('onboarding-restore-$_restoreGeneration')
                : const ValueKey('onboarding-login-pane'),
            child: pane,
          ),
        ),
      ),
    );
  }

  Widget _buildCompactFirstRun(BuildContext context, EdgeInsets systemInsets) {
    final Widget page = _restoreOpen
        ? _buildHostedRestore()
        : Scaffold(body: _responsiveBody(systemInsets: systemInsets));
    return OnboardingPageTransitionSwitcher(
      reverse: !_restoreForward,
      child: KeyedSubtree(
        key: _restoreOpen
            ? ValueKey('onboarding-compact-restore-$_restoreGeneration')
            : const ValueKey('onboarding-compact-landing'),
        child: page,
      ),
    );
  }

  Widget _responsiveBody({EdgeInsets systemInsets = EdgeInsets.zero}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return _responsiveBodyForSize(
          context,
          availableWidth: constraints.maxWidth,
          availableHeight: constraints.maxHeight,
          systemInsets: systemInsets,
        );
      },
    );
  }

  Widget _responsiveBodyForSize(
    BuildContext context, {
    required double availableWidth,
    required double availableHeight,
    EdgeInsets systemInsets = EdgeInsets.zero,
  }) {
    final wide = availableWidth >= kOnboardingWideBreakpoint;
    // 宽屏添加账号与引导页一样是左右窗格。左品牌列保持原位置和宽度，
    // 右操作区延伸到窗口右缘，再按普通列表-详情的 16 / 1000dp 规则留白。
    if (wide && !widget.firstRun) {
      return _buildWideAddAccount(context, availableWidth, availableHeight);
    }
    final pagePadding = onboardingHorizontalPadding(availableWidth);
    // 非首次启动的添加账号页保持原宽度；引导流程与恢复页共用正文上限。
    final contentMaxWidth = widget.firstRun
        ? kOnboardingContentMaxWidth
        : 480.0;
    final contentHeight = math.max(
      0.0,
      availableHeight - systemInsets.vertical,
    );
    final actions = _actions(context);
    return SingleChildScrollView(
      child: Padding(
        padding: systemInsets,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: contentHeight),
          child: Padding(
            padding: EdgeInsets.all(pagePadding),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(flex: 5, child: _brand(context, wide: true)),
                          const SizedBox(width: 48),
                          SizedBox(width: contentMaxWidth, child: actions),
                        ],
                      )
                    : ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: contentMaxWidth),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _brand(context, wide: false),
                            const SizedBox(height: 32),
                            actions,
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWideAddAccount(
    BuildContext context,
    double availableWidth,
    double availableHeight,
  ) {
    // 添加账号原先在一个最宽 1120dp 的居中行里，左侧品牌占去间距和 480dp
    // 操作列以外的空间。保留这段左栏几何，只把右窗格延伸到窗口右侧。
    const legacyPageGutter = 24.0;
    const legacyContentMaxWidth = 1120.0;
    const paneGap = 48.0;
    const legacyActionWidth = 480.0;
    final rowWidth = math.max(
      0.0,
      math.min(availableWidth - legacyPageGutter * 2, legacyContentMaxWidth),
    );
    final rowStart = (availableWidth - rowWidth) / 2;
    final brandWidth = math.max(0.0, rowWidth - paneGap - legacyActionWidth);
    final paneWidth = math.max(
      0.0,
      availableWidth - rowStart - brandWidth - paneGap,
    );
    final horizontalPadding = onboardingHorizontalPadding(paneWidth);
    const verticalPadding = 16.0;
    final viewportHeight = math.max(0.0, availableHeight - verticalPadding * 2);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: verticalPadding),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: viewportHeight),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(width: rowStart),
            SizedBox(
              width: brandWidth,
              // 与原 Expanded 一样保持左对齐的紧宽约束，
              // 不能把品牌列缩成自身宽度后居中。
              child: Align(
                alignment: Alignment.centerLeft,
                child: _brand(context, wide: true),
              ),
            ),
            const SizedBox(width: paneGap),
            SizedBox(
              width: paneWidth,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                child: _actions(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final safeInsets = systemUiSafeInsets(context);
    final wide = MediaQuery.sizeOf(context).width >= kOnboardingWideBreakpoint;
    final Widget page;
    if (widget.firstRun && wide) {
      page = _buildWideFirstRun(context);
    } else if (widget.firstRun) {
      // 宽屏内嵌向导后缩窄窗口时，仍由同一转场宿主保留流程状态。
      page = _buildCompactFirstRun(context, safeInsets);
    } else {
      // 添加账号等非首次启动场景仍沿用原页面结构。
      page = TopBarOverlayScaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
          title: Text(context.l10n.addAccount),
          leading: const AppBarBackButton(),
        ),
        // 内容自带 SafeArea 让开导航栏，末尾不用再补一段留白
        bottomSafeInset: false,
        slivers: [
          SliverLayoutBuilder(
            builder: (context, constraints) {
              final bottomInset = MediaQuery.paddingOf(context).bottom;
              return SliverFillRemaining(
                hasScrollBody: false,
                child: SafeArea(
                  top: false,
                  child: _responsiveBodyForSize(
                    context,
                    availableWidth: constraints.crossAxisExtent,
                    availableHeight: math.max(
                      0,
                      constraints.remainingPaintExtent - bottomInset,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiOverlayStyleFor(theme.brightness),
      child: page,
    );
  }
}
