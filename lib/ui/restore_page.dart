import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken, DioException, DioExceptionType;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/backup/backup_service.dart';
import '../core/backup/backup_service_provider.dart';
import '../core/backup/webdav_client.dart';
import '../core/backup/webdav_store.dart';
import '../core/cookie_auth.dart';
import '../core/navigation_appearance_settings_state.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'backup_unlock_dialog.dart';
import 'backup_preview_view.dart';
import 'common.dart';
import 'm3e.dart';
import 'onboarding_layout.dart';
import 'reduce_motion.dart';
import 'scroll_tint.dart';
import 'system_ui.dart';

/// 恢复页返回给登录页的结果；普通返回不会带结果。
enum RestorePageResult { restored }

enum _RestoreStage { source, credentials, versions, preview }

enum _RestoreSource { local, cloud }

/// 未登录状态下可用的恢复向导。
///
/// 向导只读取和检查备份，用户确认后才调用 [BackupService.restoreFromString]。
/// 如果 Cookie 失效、蓝奏云不可达或备份本来就不含 Cookie，仍可只恢复数据。
class RestorePage extends ConsumerStatefulWidget {
  const RestorePage({
    super.key,
    this.embedded = false,
    this.onClose,
    this.onRestored,
  }) : assert(!embedded || onClose != null),
       assert(!embedded || onRestored != null);

  /// 由大屏「开始使用」页托管时，不推新路由；返回和完成都交还给宿主。
  final bool embedded;
  final VoidCallback? onClose;
  final ValueChanged<RestorePageResult>? onRestored;

  @override
  ConsumerState<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends ConsumerState<RestorePage> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _path = TextEditingController(
    text: WebdavStore.defaultPath,
  );

  late final BackupService _service;
  final ValueNotifier<double> _topBarHide = ValueNotifier(0);
  _RestoreStage _stage = _RestoreStage.source;
  _RestoreSource? _source;
  List<WebdavEntry> _remoteEntries = const [];
  BackupPreview? _preview;
  String _content = '';
  String _label = '';
  String _backupPassphrase = '';
  String? _error;
  bool _busy = false;
  bool _showProgress = false;
  bool _showPassword = false;
  bool _sensitiveAuthorized = false;
  bool _forward = true;
  CancelToken? _networkCancel;

  @override
  void initState() {
    super.initState();
    _service = ref.read(backupServiceProvider);
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _path.dispose();
    _topBarHide.dispose();
    _networkCancel?.cancel('恢复页已关闭');
    super.dispose();
  }

  void _goBack() {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _topBarHide.value = 0;
    switch (_stage) {
      case _RestoreStage.source:
        if (widget.embedded) {
          widget.onClose!();
        } else {
          Navigator.of(context).pop();
        }
        return;
      case _RestoreStage.credentials:
        setState(() {
          _forward = false;
          _stage = _RestoreStage.source;
          _error = null;
        });
        return;
      case _RestoreStage.versions:
        setState(() {
          _forward = false;
          _stage = _RestoreStage.credentials;
          _error = null;
        });
        return;
      case _RestoreStage.preview:
        setState(() {
          _forward = false;
          _stage = _source == _RestoreSource.cloud
              ? _RestoreStage.versions
              : _RestoreStage.source;
          _error = null;
        });
        return;
    }
  }

  Future<void> _run(
    Future<void> Function(CancelToken cancelToken) action,
  ) async {
    if (_busy) return;
    final cancelToken = CancelToken();
    _networkCancel = cancelToken;
    setState(() {
      _busy = true;
      _showProgress = true;
      _error = null;
    });
    try {
      await action(cancelToken);
    } on DioException catch (error) {
      if (cancelToken.isCancelled || error.type == DioExceptionType.cancel) {
        return;
      }
      if (mounted) setState(() => _error = error.message ?? error.type.name);
    } on BackupException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FormatException {
      if (mounted) setState(() => _error = context.l10n.restoreFileInvalid);
    } on FileSystemException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (identical(_networkCancel, cancelToken)) _networkCancel = null;
      if (mounted) {
        setState(() {
          _busy = false;
          _showProgress = false;
        });
      }
    }
  }

  Future<void> _pickLocalFile() async {
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        dialogTitle: context.l10n.chooseBackupFile,
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
      return;
    }
    final selectedFile = file;
    if (selectedFile == null || !mounted) return;
    // 系统文件选择器本身不显示页面内进度；用户选中文件后才进入读取阶段。
    await _run((_) async {
      final content = utf8.decode(await selectedFile.readAsBytes());
      _source = _RestoreSource.local;
      await _inspectAndPreview(content, selectedFile.name);
    });
  }

  Future<bool> _confirmInsecureConnection(String url) async {
    final scheme = Uri.tryParse(url)?.scheme.toLowerCase();
    if (scheme != 'http') return true;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.restoreInsecureTitle),
        content: Text(l10n.restoreInsecureMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.continueLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _connectCloud() async {
    final l10n = context.l10n;
    final url = _url.text.trim();
    final username = _username.text.trim();
    final password = _password.text;
    final path = _path.text.trim();
    String? validationError;
    if (url.isEmpty) {
      validationError = l10n.pleaseEnterWebdavServer;
    } else if (!WebdavClient.isValidUrl(url)) {
      validationError = l10n.webdavUrlFormatError;
    } else if (username.isEmpty) {
      validationError = l10n.pleaseEnterUsername;
    } else if (password.isEmpty) {
      validationError = l10n.pleaseEnterPassword;
    }
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    if (!await _confirmInsecureConnection(url) || !mounted) return;
    await _run((cancelToken) async {
      final entries = await _service.remoteBackupsWithConnection(
        url: url,
        username: username,
        password: password,
        path: path.isEmpty ? WebdavStore.defaultPath : path,
        cancelToken: cancelToken,
      );
      if (!mounted) return;
      if (entries.isEmpty) {
        setState(() => _error = l10n.webdavNoBackups);
        return;
      }
      _source = _RestoreSource.cloud;
      _topBarHide.value = 0;
      setState(() {
        _forward = true;
        _remoteEntries = entries;
        _stage = _RestoreStage.versions;
      });
    });
  }

  Future<void> _selectRemote(WebdavEntry entry) async {
    await _run((cancelToken) async {
      final content = await _service.webdavDownloadWithConnection(
        entry.name,
        url: _url.text.trim(),
        username: _username.text.trim(),
        password: _password.text,
        path: _path.text.trim().isEmpty
            ? WebdavStore.defaultPath
            : _path.text.trim(),
        cancelToken: cancelToken,
      );
      await _inspectAndPreview(content, entry.name);
    });
  }

  Future<void> _inspectAndPreview(String content, String label) async {
    var plaintext = content;
    _backupPassphrase = '';
    if (BackupService.isEncrypted(content)) {
      // 解密弹窗自身显示验证进度；顶栏进度只在弹窗关闭后的检查阶段出现。
      setState(() => _showProgress = false);
      final unlocked = await showBackupUnlockDialog(context, content: content);
      if (unlocked == null || !mounted) return;
      plaintext = unlocked.content;
      _backupPassphrase = unlocked.passphrase;
      setState(() => _showProgress = true);
    }
    final preview = BackupService.inspect(plaintext);
    if (!mounted) return;
    _topBarHide.value = 0;
    setState(() {
      _content = plaintext;
      _label = label;
      _preview = preview;
      _sensitiveAuthorized = false;
      _error = null;
      _forward = true;
      _stage = _RestoreStage.preview;
    });
  }

  Future<void> _restore({required bool includeAccounts}) async {
    if (_preview == null || _content.isEmpty) return;
    if (includeAccounts &&
        _preview!.hasSensitiveData &&
        !_sensitiveAuthorized) {
      final l10n = context.l10n;
      final result = await CookieAuth.instance.verifyFor(
        SensitiveAuthAction.restoreCredentials,
        l10n.restoreSensitiveAuthReason,
        messages: authMessagesFor(l10n),
      );
      if (!mounted) return;
      switch (result) {
        case CookieAuthResult.ok:
          _sensitiveAuthorized = true;
        case CookieAuthResult.canceled:
          return;
        case CookieAuthResult.unavailable:
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l10n.cookieAuthUnavailable)));
          return;
        case CookieAuthResult.failed:
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(l10n.cookieAuthFailed)));
          return;
      }
    }
    await _run((_) async {
      await _service.restoreFromString(
        _content,
        mergeFavorites: true,
        restoreAccounts: includeAccounts,
      );
      // 云端恢复使用的临时连接在成功后转为持久配置；若备份本身恢复了
      // WebDAV 账号，则保留备份中的完整配置，避免被恢复页输入覆盖。
      final restoredWebdavCredentials =
          includeAccounts && (_preview?.hasWebdavCredentials ?? false);
      if (_source == _RestoreSource.cloud && !restoredWebdavCredentials) {
        await _service.webdav.saveServer(
          url: _url.text.trim(),
          username: _username.text.trim(),
          password: _password.text,
          backupPassphrase: _backupPassphrase,
          path: _path.text.trim().isEmpty
              ? WebdavStore.defaultPath
              : _path.text.trim(),
        );
      }
      if (mounted) {
        if (widget.embedded) {
          widget.onRestored!(RestorePageResult.restored);
        } else {
          Navigator.of(context).pop(RestorePageResult.restored);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(navigationAppearanceSettingsStateProvider);
    return ListenableBuilder(
      listenable: appearance.revision,
      builder: (context, _) => _buildPage(context, appearance.hideTopBar),
    );
  }

  Widget _buildPage(BuildContext context, bool hideTopBar) {
    final wide = MediaQuery.sizeOf(context).width >= kOnboardingWideBreakpoint;
    final Widget body;
    if (wide) {
      final pane = _buildWideBody(context, hideTopBar);
      if (widget.embedded) {
        body = pane;
      } else {
        final l10n = context.l10n;
        body = OnboardingWideCanvas(
          brand: OnboardingBrand(
            icon: Icons.login,
            title: l10n.startUsingTitle,
            subtitle: l10n.startUsingSubtitle,
            wide: true,
          ),
          child: pane,
        );
      }
    } else {
      body = _buildStandardBody(context, hideTopBar);
    }
    return PopScope(
      canPop: !widget.embedded && !_busy && _stage == _RestoreStage.source,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _goBack();
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              if (!_busy) _goBack();
              return null;
            },
          ),
        },
        child: body,
      ),
    );
  }

  AppBar _buildAppBar(BuildContext context, CancelToken? cancelToken) {
    final l10n = context.l10n;
    final title = switch (_stage) {
      _RestoreStage.source => l10n.restoreExistingBackup,
      _RestoreStage.credentials => l10n.webdavAccount,
      _RestoreStage.versions => l10n.restoreChooseCopy,
      _RestoreStage.preview => l10n.restorePreviewTitle,
    };
    return AppBar(
      backgroundColor: Colors.transparent,
      scrolledUnderElevation: 0,
      title: Semantics(liveRegion: true, child: Text(title)),
      leading: AppBarBackButton(onPressed: _busy ? () {} : _goBack),
      actions: [
        if (_busy && cancelToken != null)
          IconButton(
            tooltip: l10n.cancel,
            onPressed: () => cancelToken.cancel('用户取消'),
            icon: const Icon(Icons.close),
          ),
      ],
      bottom: _showProgress
          ? const PreferredSize(
              preferredSize: Size.fromHeight(4),
              child: M3eLinearProgressIndicator(height: 4),
            )
          : null,
    );
  }

  Widget _buildAnimatedStages(
    BuildContext context,
    double topInset,
    EdgeInsets contentInsets,
  ) {
    return AnimatedSwitcher(
      duration: reduceMotionOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      // 每个步骤都占满同一个视口。旧内容和新内容在固定尺寸的
      // Stack 中沿 X 轴交接，不会因为高度不同先掉到下面。
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final incoming = child.key == ValueKey(_stage);
        const distance = 0.06;
        final slide = Offset(_forward ? distance : -distance, 0);
        return SlideTransition(
          position: Tween<Offset>(
            begin: incoming ? slide : -slide,
            end: Offset.zero,
          ).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        );
      },
      child: KeyedSubtree(
        key: ValueKey(_stage),
        child: _buildStageViewport(context, topInset, contentInsets),
      ),
    );
  }

  Widget _buildStandardBody(BuildContext context, bool hideTopBar) {
    final safeInsets = systemUiSafeInsets(context);
    final large = isLargeLayout(context);
    // 大屏时 Md3eBodyCard 已经让开窗口边缘与系统导航栏，内容内不再重复加。
    final contentInsets = large ? EdgeInsets.zero : safeInsets;
    return ScrollTint(
      hideDistance: safeInsets.top + kToolbarHeight + 4,
      readBarsHidden: () => _topBarHide.value,
      onBarsHidden: hideTopBar ? (value) => _topBarHide.value = value : null,
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          final appBar = _buildAppBar(context, _networkCancel);
          final topInset = safeInsets.top + appBar.preferredSize.height;
          return Scaffold(
            backgroundColor: large
                ? Theme.of(context).colorScheme.surfaceContainer
                : null,
            body: Stack(
              children: [
                Md3eBodyCard(
                  topBarHeight: topInset,
                  hide: _topBarHide,
                  // 640–839dp 的大屏兜底：navigation area 用 surfaceContainer，
                  // 正文仍进入统一圆角 surface 卡片；更宽的首次启动页改走两栏外框。
                  child: ValueListenableBuilder<double>(
                    valueListenable: _topBarHide,
                    // 步骤切换内容与顶栏收起进度无关，作为 child 缓存。
                    child: _buildAnimatedStages(
                      context,
                      topInset,
                      contentInsets,
                    ),
                    builder: (context, value, child) {
                      final t = hideTopBar ? value.clamp(0.0, 1.0) : 0.0;
                      // 与二级设置页 / Md3eBodyCard 同一套裁剪：大屏时正文
                      // 只能出现在卡片圆角范围内，并随顶栏收起同步上移，
                      // 不能滚进顶栏所在的 navigation area。
                      return ClipPath(
                        key: const ValueKey('restore-body-content-clip'),
                        clipper: _RestoreBodyContentClipper(
                          top: topInset * (1 - t),
                          clip: large,
                        ),
                        child: child,
                      );
                    },
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: TopBarOverlay(
                    height: topInset,
                    progress: _topBarHide,
                    // 小屏顶栏背景随滚动从 surface 渐变到 surfaceContainer；
                    // 大屏透明并使用下层导航区色。内容随收起进度滑出。
                    background: topBarBackgroundColor(context, scheme),
                    builder: (context) => appBar,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 宽屏右栏：顶栏坐在 navigation area，圆角主区域卡片从顶栏下沿开始。
  ///
  /// 卡片底与正文使用同一份收起进度；阶段切换只替换卡片内的滚动内容。
  Widget _buildWideBody(BuildContext context, bool hideTopBar) {
    final topInset = MediaQuery.paddingOf(context).top;
    final headerHeight = topInset + kToolbarHeight;
    return ScrollTint(
      hideDistance: headerHeight + 4,
      readBarsHidden: () => _topBarHide.value,
      onBarsHidden: hideTopBar ? (value) => _topBarHide.value = value : null,
      child: Builder(
        builder: (context) {
          final appBar = _buildAppBar(context, _networkCancel);
          final topBarHeight = topInset + appBar.preferredSize.height;
          return ValueListenableBuilder<double>(
            valueListenable: _topBarHide,
            child: _buildAnimatedStages(context, headerHeight, EdgeInsets.zero),
            builder: (context, value, child) {
              final t = hideTopBar ? value.clamp(0.0, 1.0) : 0.0;
              final cardTop = headerHeight * (1 - t);
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    key: const ValueKey('restore-pane-card'),
                    left: 0,
                    right: 0,
                    top: cardTop,
                    bottom: 0,
                    child: const OnboardingMainCard(child: SizedBox.expand()),
                  ),
                  Positioned.fill(
                    child: ClipPath(
                      key: const ValueKey('restore-pane-content-clip'),
                      clipper: _RestoreBodyContentClipper(
                        top: cardTop,
                        clip: true,
                      ),
                      child: child,
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: TopBarOverlay(
                      height: topBarHeight,
                      progress: _topBarHide,
                      // 顶栏直接坐在 navigation area 上色，卡片从它的下沿开始。
                      background: Colors.transparent,
                      builder: (context) => appBar,
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildStageViewport(
    BuildContext context,
    double topInset,
    EdgeInsets safeInsets,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          safeInsets.left + (constraints.maxWidth < 600 ? 16 : 24),
          topInset + 16,
          safeInsets.right + (constraints.maxWidth < 600 ? 16 : 24),
          safeInsets.bottom + 24,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: _buildStage(context),
          ),
        ),
      ),
    );
  }

  Widget _buildStage(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          _ErrorBanner(message: _error!),
          const SizedBox(height: 16),
        ],
        switch (_stage) {
          _RestoreStage.source => _buildSource(context),
          _RestoreStage.credentials => _buildCredentials(context),
          _RestoreStage.versions => _buildVersions(context),
          _RestoreStage.preview => _buildPreview(context),
        },
      ],
    );
  }

  Widget _buildSource(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.restoreIntro,
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
        ),
        const SizedBox(height: 20),
        SegmentedList(
          children: [
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: Text(l10n.restoreLocalSource),
              subtitle: Text(l10n.restoreLocalSourceSubtitle),
              onTap: _busy ? null : _pickLocalFile,
            ),
            ListTile(
              leading: const Icon(Icons.cloud_outlined),
              title: Text(l10n.restoreCloudSource),
              subtitle: Text(l10n.restoreCloudSourceSubtitle),
              onTap: _busy
                  ? null
                  : () => setState(() {
                      _topBarHide.value = 0;
                      _forward = true;
                      _stage = _RestoreStage.credentials;
                      _error = null;
                    }),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCredentials(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.webdavRestoreIntro,
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _url,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: l10n.webdavServer,
            hintText: l10n.webdavServerHint,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _username,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: l10n.webdavUsername,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: !_showPassword,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: l10n.webdavPassword,
            suffixIcon: IconButton(
              tooltip: _showPassword ? l10n.hidePassword : l10n.showPassword,
              onPressed: () => setState(() => _showPassword = !_showPassword),
              icon: Icon(
                _showPassword ? Icons.visibility_off : Icons.visibility,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _path,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_busy) _connectCloud();
          },
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: l10n.webdavPath,
            hintText: l10n.webdavPathHint,
          ),
        ),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SizedBox(
              width: double.infinity,
              child: M3eButton(
                label: l10n.restoreConnect,
                style: M3EButtonStyle.filled,
                onPressed: _busy ? null : _connectCloud,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVersions(BuildContext context) {
    final l10n = context.l10n;
    return SegmentedList(
      children: [
        for (var i = 0; i < _remoteEntries.length; i++)
          ListTile(
            leading: Icon(
              _remoteEntries[i].name == BackupService.latestName
                  ? Icons.cached_outlined
                  : Icons.cloud_outlined,
            ),
            title: Text(_remoteEntries[i].name),
            subtitle: Text(
              _restoreEntrySubtitle(l10n, _remoteEntries[i], latest: i == 0),
            ),
            onTap: _busy ? null : () => _selectRemote(_remoteEntries[i]),
          ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context) {
    final l10n = context.l10n;
    final preview = _preview!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BackupPreviewDetails(
          preview: preview,
          fileName: _label,
          infoText: preview.hasSensitiveData
              ? l10n.restoreSensitivePreview
              : null,
        ),
        const SizedBox(height: 20),
        if (preview.hasSensitiveData) ...[
          M3eButton(
            label: l10n.restoreCredentialsAndData,
            style: M3EButtonStyle.filled,
            onPressed: _busy ? null : () => _restore(includeAccounts: true),
          ),
          const SizedBox(height: 8),
          M3eButton(
            label: l10n.restoreOnlyData,
            style: M3EButtonStyle.tonal,
            onPressed: _busy ? null : () => _restore(includeAccounts: false),
          ),
        ] else
          M3eButton(
            label: l10n.restoreData,
            style: M3EButtonStyle.filled,
            onPressed: _busy ? null : () => _restore(includeAccounts: false),
          ),
      ],
    );
  }

  String _restoreEntrySubtitle(
    AppLocalizations l10n,
    WebdavEntry entry, {
    required bool latest,
  }) {
    return [
      if (entry.modified != null) formatRelativeTime(l10n, entry.modified!),
      if (entry.size > 0) formatBytes(entry.size),
      if (latest) l10n.restoreLatestTag,
    ].join(' · ');
  }
}

/// 恢复向导正文在大屏下的裁剪范围：与 [Md3eBodyCard] 的卡片圆角一致，
/// 顶边跟随顶栏收起进度上移。小屏不裁（顶栏自带不透明底色，正文可滚到
/// 顶栏后方）。
class _RestoreBodyContentClipper extends CustomClipper<Path> {
  const _RestoreBodyContentClipper({required this.top, required this.clip});

  final double top;
  final bool clip;

  @override
  Path getClip(Size size) {
    if (!clip) return Path()..addRect(Offset.zero & size);
    final clippedTop = top.clamp(0.0, size.height).toDouble();
    return Path()..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(0, clippedTop, size.width, size.height),
        const Radius.circular(16),
      ),
    );
  }

  @override
  bool shouldReclip(_RestoreBodyContentClipper oldClipper) =>
      oldClipper.top != top || oldClipper.clip != clip;
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}
