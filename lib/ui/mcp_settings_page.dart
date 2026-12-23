import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/mcp/mcp_access_mode.dart';
import '../core/mcp/mcp_drive_write_service.dart';
import '../core/mcp/mcp_network.dart';
import '../core/mcp/mcp_server_controller.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'm3e.dart';

enum _AccessModeTarget { write, shareLink, downloadLink }

typedef _McpEndpointOption = ({String address, bool isLocal});

List<_McpEndpointOption> _orderedMcpEndpoints(Iterable<String> endpoints) {
  final local = <_McpEndpointOption>[];
  final lan = <_McpEndpointOption>[];
  for (final address in endpoints) {
    final option = (
      address: address,
      isLocal: Uri.tryParse(address)?.host == mcpLoopbackBindAddress,
    );
    (option.isLocal ? local : lan).add(option);
  }
  return [...local, ...lan];
}

String _mcpEndpointTypeLabel(AppLocalizations l10n, bool isLocal) =>
    isLocal ? l10n.mcpEndpointLocal : l10n.mcpEndpointLan;

String _mcpEndpointSubtitle(
  AppLocalizations l10n,
  List<_McpEndpointOption> endpoints,
) {
  if (endpoints.isEmpty) return l10n.mcpEndpointUnavailable;
  if (endpoints.length == 1) return endpoints.single.address;
  return l10n.mcpEndpointCount(endpoints.length);
}

Future<String?> _showMcpEndpointPicker(
  BuildContext context, {
  required List<_McpEndpointOption> endpoints,
}) {
  final l10n = context.l10n;
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.mcpEndpoint),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      content: SingleChildScrollView(
        child: DialogListGroup(
          children: [
            for (final endpoint in endpoints)
              ListTile(
                title: Text(endpoint.address),
                subtitle: Text(_mcpEndpointTypeLabel(l10n, endpoint.isLocal)),
                onTap: () => Navigator.of(dialogContext).pop(endpoint.address),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<String?> _selectMcpEndpoint(
  BuildContext context,
  List<_McpEndpointOption> endpoints,
) async {
  if (endpoints.isEmpty) return null;
  if (endpoints.length == 1) return endpoints.single.address;
  return _showMcpEndpointPicker(context, endpoints: endpoints);
}

String _accessModeLabel(AppLocalizations l10n, McpAccessMode mode) =>
    switch (mode) {
      McpAccessMode.forbidden => l10n.mcpAccessForbidden,
      McpAccessMode.askEveryTime => l10n.mcpAccessAskEveryTime,
      McpAccessMode.allowed => l10n.mcpAccessAllowed,
    };

String _writeOperationLabel(AppLocalizations l10n, McpDriveChangeKind kind) =>
    switch (kind) {
      McpDriveChangeKind.createFolder => l10n.mcpWriteOperationCreateFolder,
      McpDriveChangeKind.renameFolder => l10n.mcpWriteOperationRenameFolder,
      McpDriveChangeKind.renameFile => l10n.mcpWriteOperationRenameFile,
      McpDriveChangeKind.moveFile => l10n.mcpWriteOperationMoveFile,
      McpDriveChangeKind.updateFileDescription =>
        l10n.mcpWriteOperationUpdateFileDescription,
      McpDriveChangeKind.updateFolderDescription =>
        l10n.mcpWriteOperationUpdateFolderDescription,
      McpDriveChangeKind.updateItemPassword =>
        l10n.mcpWriteOperationUpdateItemPassword,
    };

Future<Set<McpDriveChangeKind>?> showMcpAllowedWriteOperationsDialog(
  BuildContext context, {
  required Set<McpDriveChangeKind> selected,
}) {
  final draft = Set<McpDriveChangeKind>.of(selected);
  return showDialog<Set<McpDriveChangeKind>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final l10n = dialogContext.l10n;
        return AlertDialog(
          title: Text(l10n.mcpAllowedWriteOperations),
          contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          content: SingleChildScrollView(
            child: DialogListGroup(
              children: [
                for (final kind in McpDriveChangeKind.values)
                  M3ePickTile(
                    label: _writeOperationLabel(l10n, kind),
                    selected: draft.contains(kind),
                    singleSelect: false,
                    onTap: () => setDialogState(() {
                      if (!draft.remove(kind)) draft.add(kind);
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: draft.isEmpty
                  ? null
                  : () =>
                        Navigator.of(dialogContext)
                            .pop(Set<McpDriveChangeKind>.unmodifiable(draft)),
              child: Text(l10n.confirm),
            ),
          ],
        );
      },
    ),
  );
}

Future<McpAccessMode?> _showMcpAccessModePicker(
  BuildContext context, {
  required String title,
  required McpAccessMode current,
  required String allowedWarning,
  String? supportingText,
}) {
  final l10n = context.l10n;
  return showDialog<McpAccessMode>(
    context: context,
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (supportingText != null) ...[
                Text(
                  supportingText,
                  style: Theme.of(dialogContext).textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
              ],
              DialogListGroup(
                children: [
                  for (final mode in McpAccessMode.values)
                    M3ePickTile(
                      label: _accessModeLabel(l10n, mode),
                      subtitle: mode == McpAccessMode.allowed
                          ? allowedWarning
                          : null,
                      titleColor: mode == McpAccessMode.allowed
                          ? scheme.error
                          : null,
                      subtitleColor: mode == McpAccessMode.allowed
                          ? scheme.error
                          : null,
                      selected: current == mode,
                      singleSelect: true,
                      onTap: () => Navigator.of(dialogContext).pop(mode),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<int?> showMcpPortDialog(BuildContext context, {required int current}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _McpPortDialog(current: current),
  );
}

class _McpPortDialog extends StatefulWidget {
  const _McpPortDialog({required this.current});

  final int current;

  @override
  State<_McpPortDialog> createState() => _McpPortDialogState();
}

class _McpPortDialogState extends State<_McpPortDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.current}',
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _validate(String value) {
    final port = int.tryParse(value);
    setState(() {
      _errorText = port == null || !isValidMcpServerPort(port)
          ? context.l10n.mcpPortInvalid
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final port = int.tryParse(_controller.text);
    final canSave = port != null && isValidMcpServerPort(port);
    return formDialog(
      context,
      title: Text(l10n.mcpPortDialogTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onChanged: _validate,
        decoration: errorState(
          context,
          InputDecoration(labelText: l10n.mcpPort),
          _errorText,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: canSave ? () => Navigator.of(context).pop(port) : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

Future<bool> showMcpRotateTokenDialog(BuildContext context) async {
  final l10n = context.l10n;
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.mcpRotateToken),
          content: Text(l10n.mcpRotateBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.confirm),
            ),
          ],
        ),
      ) ??
      false;
}

String mcpStatusLabel(AppLocalizations l10n, McpServerController controller) {
  if (controller.status == McpServerStatus.error) {
    return switch (controller.error) {
      McpServerError.storage => l10n.mcpErrorStorage,
      McpServerError.startFailed => l10n.mcpErrorStartFailed,
      McpServerError.notificationPermission =>
        l10n.mcpErrorNotificationPermission,
      McpServerError.foregroundService => l10n.mcpErrorForegroundService,
      McpServerError.localNetworkPermission =>
        l10n.mcpErrorLocalNetworkPermission,
      null => l10n.mcpStatusError,
    };
  }
  return switch (controller.status) {
    McpServerStatus.stopped => l10n.mcpStatusStopped,
    McpServerStatus.starting => l10n.mcpStatusStarting,
    McpServerStatus.running =>
      controller.allowLanAccess
          ? l10n.mcpStatusRunningLan
          : l10n.mcpStatusRunning,
    McpServerStatus.stopping => l10n.mcpStatusStopping,
    McpServerStatus.error => l10n.mcpStatusError,
  };
}

/// 设置大类中的入口行；状态只读取 MCP 控制器，不触发启动。
class McpServerSettingsEntry extends ConsumerWidget {
  const McpServerSettingsEntry({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(mcpServerControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => ListTile(
        leading: const Icon(Icons.electrical_services),
        title: Text(context.l10n.mcpServer),
        subtitle: Text(mcpStatusLabel(context.l10n, controller)),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

class McpSettingsContent extends ConsumerStatefulWidget {
  const McpSettingsContent({super.key});

  @override
  ConsumerState<McpSettingsContent> createState() => _McpSettingsContentState();
}

class _McpSettingsContentState extends ConsumerState<McpSettingsContent> {
  bool _showToken = false;

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(mcpServerControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.l10n;
        final endpoints = _orderedMcpEndpoints(controller.endpoints);
        final endpointSubtitle = _mcpEndpointSubtitle(l10n, endpoints);
        final token = controller.token;
        final isError = controller.status == McpServerStatus.error;
        final canEditStopped = controller.canEditStoppedSettings;
        final canEditAllowedWriteOperations =
            canEditStopped && controller.writeMode != McpAccessMode.forbidden;
        final historyCount = controller.history.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: InfoHintCard(text: l10n.mcpServiceHint),
            ),
            if (isError && controller.usesForegroundService)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: InfoHintCard(
                  icon: Icons.error_outline,
                  text: mcpStatusLabel(l10n, controller),
                ),
              ),
            SegmentedList(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.electrical_services),
                  title: Text(l10n.mcpEnable),
                  value: controller.enabled,
                  onChanged: controller.busy
                      ? null
                      : (value) => unawaited(controller.setEnabled(value)),
                ),
                ListTile(
                  leading: const Icon(Icons.link),
                  title: Text(l10n.mcpEndpoint),
                  subtitle: Text(endpointSubtitle),
                  enabled: endpoints.isNotEmpty,
                  onTap: endpoints.isEmpty
                      ? null
                      : () => unawaited(
                          _copyEndpoint(
                            context,
                            endpoints,
                            l10n.copiedToClipboard,
                          ),
                        ),
                ),
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: Text(l10n.mcpPort),
                  subtitle: Text('${controller.port}'),
                  enabled: canEditStopped,
                  onTap: canEditStopped
                      ? () => unawaited(_editPort(controller))
                      : null,
                ),
                ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: Text(l10n.mcpAccessToken),
                  subtitle: Text(
                    token.isEmpty
                        ? l10n.mcpTokenUnavailable
                        : _showToken
                        ? token
                        : l10n.mcpTokenHidden,
                    maxLines: _showToken ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: token.isEmpty
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: _showToken
                                  ? l10n.mcpHideToken
                                  : l10n.mcpShowToken,
                              icon: Icon(
                                _showToken
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                              ),
                              onPressed: () =>
                                  setState(() => _showToken = !_showToken),
                            ),
                            IconButton(
                              tooltip: l10n.copy,
                              icon: const Icon(Icons.copy),
                              onPressed: () => unawaited(
                                _copy(context, token, l10n.copiedToClipboard),
                              ),
                            ),
                          ],
                        ),
                  onTap: token.isEmpty || controller.busy
                      ? null
                      : () => unawaited(_rotateToken(controller)),
                ),
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: Text(l10n.mcpCopyConfig),
                  enabled:
                      endpoints.isNotEmpty &&
                      token.isNotEmpty &&
                      !controller.busy,
                  onTap: endpoints.isEmpty || token.isEmpty || controller.busy
                      ? null
                      : () => unawaited(
                          _copyConnectionConfig(
                            context,
                            endpoints,
                            token,
                            l10n.copiedToClipboard,
                          ),
                        ),
                ),
                if (isError && controller.enabled)
                  ListTile(
                    leading: const Icon(Icons.refresh),
                    title: Text(l10n.mcpRetry),
                    enabled: !controller.busy,
                    onTap: controller.busy
                        ? null
                        : () => unawaited(controller.retry()),
                  ),
              ],
            ),
            M3eSectionHeader(l10n.mcpAccessSection),
            SegmentedList(
              children: [
                if (controller.supportsLanAccess)
                  SwitchListTile(
                    secondary: const Icon(Icons.lan),
                    title: Text(l10n.mcpAllowLan),
                    subtitle: Text(l10n.mcpAllowLanSubtitle),
                    value: controller.allowLanAccess,
                    onChanged: canEditStopped
                        ? (value) =>
                              unawaited(controller.setAllowLanAccess(value))
                        : null,
                  ),
                ListTile(
                  leading: const Icon(Icons.edit),
                  title: Text(l10n.mcpWriteAccess),
                  subtitle: Text(_accessModeLabel(l10n, controller.writeMode)),
                  enabled: canEditStopped,
                  onTap: canEditStopped
                      ? () => unawaited(
                          _pickAccessMode(controller, _AccessModeTarget.write),
                        )
                      : null,
                ),
                ListTile(
                  leading: const Icon(Icons.checklist),
                  title: Text(l10n.mcpAllowedWriteOperations),
                  subtitle: Text(
                    l10n.mcpAllowedWriteOperationCount(
                      controller.allowedWriteOperations.length,
                    ),
                  ),
                  enabled: canEditAllowedWriteOperations,
                  onTap: canEditAllowedWriteOperations
                      ? () => unawaited(_editAllowedWriteOperations(controller))
                      : null,
                ),
                ListTile(
                  leading: const Icon(Icons.link_outlined),
                  title: Text(l10n.mcpShareLinkAccess),
                  subtitle: Text(
                    _accessModeLabel(l10n, controller.shareLinkMode),
                  ),
                  enabled: canEditStopped,
                  onTap: canEditStopped
                      ? () => unawaited(
                          _pickAccessMode(
                            controller,
                            _AccessModeTarget.shareLink,
                          ),
                        )
                      : null,
                ),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: Text(l10n.mcpDownloadLinkAccess),
                  subtitle: Text(
                    _accessModeLabel(l10n, controller.downloadLinkMode),
                  ),
                  enabled: canEditStopped,
                  onTap: canEditStopped
                      ? () => unawaited(
                          _pickAccessMode(
                            controller,
                            _AccessModeTarget.downloadLink,
                          ),
                        )
                      : null,
                ),
              ],
            ),
            M3eSectionHeader(l10n.mcpCallHistorySection),
            SegmentedList(
              children: [
                ListTile(
                  leading: const Icon(Icons.service_toolbox),
                  title: Text(l10n.mcpToolList),
                  subtitle: Text(l10n.mcpToolListCount(controller.toolCount)),
                  onTap: () => unawaited(showMcpToolListSheet(context)),
                ),
                ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(l10n.mcpRecentCalls),
                  subtitle: Text(
                    historyCount == 0
                        ? l10n.mcpCallHistoryEmpty
                        : l10n.mcpCallHistoryCount(historyCount),
                  ),
                  onTap: () => unawaited(
                    showMcpCallHistorySheet(
                      context,
                      hasHistory: historyCount > 0,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _pickAccessMode(
    McpServerController controller,
    _AccessModeTarget target,
  ) async {
    final l10n = context.l10n;
    final title = switch (target) {
      _AccessModeTarget.write => l10n.mcpWriteAccess,
      _AccessModeTarget.shareLink => l10n.mcpShareLinkAccess,
      _AccessModeTarget.downloadLink => l10n.mcpDownloadLinkAccess,
    };
    final current = switch (target) {
      _AccessModeTarget.write => controller.writeMode,
      _AccessModeTarget.shareLink => controller.shareLinkMode,
      _AccessModeTarget.downloadLink => controller.downloadLinkMode,
    };
    final allowedWarning = switch (target) {
      _AccessModeTarget.write => l10n.mcpWriteAccessAllowedWarning,
      _AccessModeTarget.shareLink => l10n.mcpShareLinkAccessAllowedWarning,
      _AccessModeTarget.downloadLink =>
        l10n.mcpDownloadLinkAccessAllowedWarning,
    };
    final supportingText = switch (target) {
      _AccessModeTarget.write => l10n.mcpWriteAccessSupportingText,
      _AccessModeTarget.shareLink || _AccessModeTarget.downloadLink => null,
    };
    final selected = await _showMcpAccessModePicker(
      context,
      title: title,
      current: current,
      allowedWarning: allowedWarning,
      supportingText: supportingText,
    );
    if (selected == null || selected == current) return;
    switch (target) {
      case _AccessModeTarget.write:
        await controller.setWriteMode(selected);
      case _AccessModeTarget.shareLink:
        await controller.setShareLinkMode(selected);
      case _AccessModeTarget.downloadLink:
        await controller.setDownloadLinkMode(selected);
    }
  }

  Future<void> _editPort(McpServerController controller) async {
    final port = await showMcpPortDialog(
      context,
      current: controller.configuredPort,
    );
    if (port != null) await controller.setPort(port);
  }

  Future<void> _editAllowedWriteOperations(
    McpServerController controller,
  ) async {
    final selected = await showMcpAllowedWriteOperationsDialog(
      context,
      selected: controller.allowedWriteOperations,
    );
    if (selected != null) {
      await controller.setAllowedWriteOperations(selected);
    }
  }

  Future<void> _rotateToken(McpServerController controller) async {
    final confirmed = await showMcpRotateTokenDialog(context);
    if (confirmed) await controller.rotateToken();
  }

  Future<void> _copyEndpoint(
    BuildContext context,
    List<_McpEndpointOption> endpoints,
    String successMessage,
  ) async {
    final endpoint = await _selectMcpEndpoint(context, endpoints);
    if (endpoint == null || !context.mounted) return;
    await _copy(context, endpoint, successMessage);
  }

  Future<void> _copyConnectionConfig(
    BuildContext context,
    List<_McpEndpointOption> endpoints,
    String token,
    String successMessage,
  ) async {
    final endpoint = await _selectMcpEndpoint(context, endpoints);
    if (endpoint == null || !context.mounted) return;
    await _copy(context, _connectionConfig(endpoint, token), successMessage);
  }

  Future<void> _copy(
    BuildContext context,
    String value,
    String successMessage,
  ) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (context.mounted) showAppToast(context, successMessage);
  }
}

Future<void> showMcpCallHistorySheet(
  BuildContext context, {
  required bool hasHistory,
}) => showAppSheet<void>(
  context,
  fitContent: !hasHistory,
  maxHeightRatio: 0.72,
  child: const _McpCallHistorySheet(),
);

class _McpCallHistorySheet extends ConsumerWidget {
  const _McpCallHistorySheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(mcpServerControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.l10n;
        final theme = Theme.of(context);
        final history = controller.history;
        final header = Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            l10n.mcpRecentCalls,
            style: context.m3eEmphasizedTheme.titleLarge,
          ),
        );
        if (history.isEmpty) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              EmptyHint(icon: Icons.history, text: l10n.mcpNoCalls),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  SheetListGroup(
                    children: [
                      for (final entry in history)
                        ListTile(
                          leading: Icon(
                            entry.call.succeeded
                                ? Icons.check_circle
                                : Icons.error_outline,
                            color: entry.call.succeeded
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error,
                          ),
                          title: Text(entry.call.toolName),
                          subtitle: Text(
                            '${_clock(entry.time)} · '
                            '${entry.call.succeeded ? l10n.mcpCallSuccess : l10n.mcpCallFailed}',
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      l10n.mcpHistoryHint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<void> showMcpToolListSheet(BuildContext context) => showAppSheet<void>(
  context,
  fitContent: false,
  maxHeightRatio: 0.82,
  child: const _McpToolListSheet(),
);

class _McpToolListSheet extends ConsumerWidget {
  const _McpToolListSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(mcpServerControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.l10n;
        final writeMode = controller.writeMode;
        final allAuthorized =
            writeMode != McpAccessMode.forbidden &&
            controller.allowedWriteOperations.length ==
                allMcpDriveChangeKinds.length &&
            controller.shareLinkMode != McpAccessMode.forbidden &&
            controller.downloadLinkMode != McpAccessMode.forbidden;
        final hint = allAuthorized ? null : l10n.mcpToolListPartialHint;
        final writeNeedsConfirmation = writeMode == McpAccessMode.askEveryTime;
        final prepareSubtitle = writeNeedsConfirmation
            ? l10n.mcpToolPreparePlanSubtitle
            : l10n.mcpToolPreparePlanNoConfirmationSubtitle;
        final applySubtitle = writeNeedsConfirmation
            ? l10n.mcpToolApplyPlanSubtitle
            : l10n.mcpToolApplyPlanNoConfirmationSubtitle;
        final shareSubtitle = controller.shareLinkMode == McpAccessMode.allowed
            ? l10n.mcpToolAccountShareLinkAllowedSubtitle
            : l10n.mcpToolAccountShareLinkSubtitle;
        final downloadSubtitle =
            controller.downloadLinkMode == McpAccessMode.allowed
            ? l10n.mcpToolDownloadLinkAllowedSubtitle
            : l10n.mcpToolDownloadLinkSubtitle;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                l10n.mcpToolList,
                style: context.m3eEmphasizedTheme.titleLarge,
              ),
            ),
            Expanded(
              child: SheetNestedScrollView(
                slivers: [
                  if (hint != null)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      sliver: SliverToBoxAdapter(
                        child: InfoHintCard(text: hint),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SheetListGroup(
                      margin: SheetListGroup.endMargin,
                      children: [
                        ListTile(
                          title: Text(l10n.mcpToolAccounts),
                          subtitle: Text(
                            'list_accounts\n${l10n.mcpToolAccountsSubtitle}',
                          ),
                        ),
                        ListTile(
                          title: Text(l10n.mcpToolAccountInfo),
                          subtitle: Text(
                            'get_account_info\n${l10n.mcpToolAccountInfoSubtitle}',
                          ),
                        ),
                        ListTile(
                          title: Text(l10n.mcpToolDrive),
                          subtitle: Text(
                            'list_drive_items\n${l10n.mcpToolDriveSubtitle}',
                          ),
                        ),
                        ListTile(
                          title: Text(l10n.mcpToolItem),
                          subtitle: Text(
                            'get_item\n${l10n.mcpToolItemSubtitle}',
                          ),
                        ),
                        ListTile(
                          title: Text(l10n.mcpToolSearch),
                          subtitle: Text(
                            'search_items\n${l10n.mcpToolSearchSubtitle}',
                          ),
                        ),
                        ListTile(
                          title: Text(l10n.mcpToolShareLink),
                          subtitle: Text(
                            'resolve_share_link\n${l10n.mcpToolShareLinkSubtitle}',
                          ),
                        ),
                        if (controller.shareLinkMode != McpAccessMode.forbidden)
                          ListTile(
                            title: Text(l10n.mcpToolAccountShareLink),
                            subtitle: Text('get_share_link\n$shareSubtitle'),
                          ),
                        if (controller.downloadLinkMode !=
                            McpAccessMode.forbidden)
                          ListTile(
                            title: Text(l10n.mcpToolDownloadLink),
                            subtitle: Text(
                              'resolve_download_link\n$downloadSubtitle',
                            ),
                          ),
                        if (writeMode != McpAccessMode.forbidden) ...[
                          ListTile(
                            title: Text(l10n.mcpToolPreparePlan),
                            subtitle: Text(
                              'prepare_drive_request\n$prepareSubtitle',
                            ),
                          ),
                          ListTile(
                            title: Text(l10n.mcpToolGetPlan),
                            subtitle: Text(
                              'get_drive_request\n${l10n.mcpToolGetPlanSubtitle}',
                            ),
                          ),
                          ListTile(
                            title: Text(l10n.mcpToolApplyPlan),
                            subtitle: Text(
                              'apply_drive_request\n$applySubtitle',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

String _connectionConfig(String endpoint, String token) {
  return const JsonEncoder.withIndent('  ').convert({
    'mcpServers': {
      'lancloud': {
        'type': 'http',
        'url': endpoint,
        'headers': {'Authorization': 'Bearer $token'},
      },
    },
  });
}

String _clock(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

class McpSettingsPage extends StatelessWidget {
  const McpSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return TopBarOverlayScaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        leading: const AppBarBackButton(),
        title: Text(context.l10n.mcpServer),
      ),
      slivers: [
        M3eReadingSliverPadding(
          padding: kM3eSectionPagePadding.copyWith(top: 16),
          sliver: const SliverToBoxAdapter(child: McpSettingsContent()),
        ),
      ],
    );
  }
}
