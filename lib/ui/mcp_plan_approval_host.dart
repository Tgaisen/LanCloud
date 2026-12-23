import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/mcp/mcp_drive_service.dart';
import '../core/mcp/mcp_drive_write_service.dart';
import '../core/mcp/mcp_plan_attention.dart';
import '../core/mcp/mcp_sensitive_access_service.dart';
import '../core/notifications_provider.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';

/// 在应用内承载 MCP 网盘写入请求确认，模型无法绕过或代替用户作答。
class McpPlanApprovalHost extends ConsumerStatefulWidget {
  const McpPlanApprovalHost({
    super.key,
    required this.child,
    this.attentionSink,
  });

  final Widget child;
  final McpPlanAttentionSink? attentionSink;

  @override
  ConsumerState<McpPlanApprovalHost> createState() =>
      _McpPlanApprovalHostState();
}

class _McpPlanApprovalHostState extends ConsumerState<McpPlanApprovalHost> {
  McpDriveWriteService? _service;
  McpSensitiveAccessService? _sensitiveService;
  McpPlanAttentionSink? _attentionSink;
  String? _activeKey;
  bool _presenting = false;
  bool _dialogOpen = false;
  bool _attentionActive = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attentionSink =
        widget.attentionSink ?? ref.read(notificationServiceProvider);
    final service = ref.read(mcpDriveWriteServiceProvider);
    final sensitive = ref.read(mcpSensitiveAccessServiceProvider);
    if (!identical(service, _service)) {
      _service?.removeListener(_onServiceChanged);
      _service = service..addListener(_onServiceChanged);
    }
    if (!identical(sensitive, _sensitiveService)) {
      _sensitiveService?.removeListener(_onServiceChanged);
      _sensitiveService = sensitive..addListener(_onServiceChanged);
    }
    _onServiceChanged();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final pendingPlan = _service?.pendingConfirmation;
    final pendingSensitive = _sensitiveService?.pendingConfirmation;
    final String? activeKey = pendingPlan != null
        ? 'plan:${pendingPlan.plan.id}'
        : pendingSensitive != null
        ? 'sensitive:${pendingSensitive.request.id}'
        : null;
    if (activeKey == null) {
      if (_attentionActive) {
        _attentionActive = false;
        final attention = _attentionSink;
        if (attention != null) unawaited(attention.clearMcpPlanPending());
      }
      _activeKey = null;
      _presenting = false;
      if (_dialogOpen) {
        setState(() => _dialogOpen = false);
        Navigator.of(context, rootNavigator: true).pop();
      }
      return;
    }
    if (_activeKey == activeKey || _presenting) return;
    _activeKey = activeKey;
    _presenting = true;
    _attentionActive = true;
    final attention = _attentionSink;
    if (attention != null) {
      if (pendingPlan != null) {
        unawaited(attention.showMcpPlanPending(pendingPlan.plan));
      } else if (pendingSensitive != null) {
        unawaited(attention.showMcpSensitivePending(pendingSensitive.request));
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        _presentConfirmation(
          pendingPlan: pendingPlan,
          pendingSensitive: pendingSensitive,
        ),
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _presentConfirmation({
    required McpPlanConfirmation? pendingPlan,
    required McpSensitiveConfirmation? pendingSensitive,
  }) async {
    final key = pendingPlan != null
        ? 'plan:${pendingPlan.plan.id}'
        : 'sensitive:${pendingSensitive!.request.id}';
    if (!mounted || _activeKey != key) {
      _presenting = false;
      return;
    }
    _dialogOpen = true;
    final bool approved;
    if (pendingPlan != null) {
      approved = await showMcpPlanApprovalDialog(
        context,
        plan: pendingPlan.plan,
      );
    } else {
      approved = await showMcpSensitiveApprovalDialog(
        context,
        request: pendingSensitive!.request,
      );
    }
    _dialogOpen = false;
    _presenting = false;
    if (!mounted || _activeKey != key) return;
    _activeKey = null;
    if (pendingPlan != null) {
      final service = _service;
      if (service?.pendingConfirmation?.plan.id != pendingPlan.plan.id) return;
      if (approved) {
        service!.approve(pendingPlan.plan.id);
      } else {
        service!.reject(pendingPlan.plan.id);
      }
    } else {
      final service = _sensitiveService;
      if (service?.pendingConfirmation?.request.id !=
          pendingSensitive!.request.id) {
        return;
      }
      if (approved) {
        service!.approve(pendingSensitive.request.id);
      } else {
        service!.reject(pendingSensitive.request.id);
      }
    }
  }

  @override
  void dispose() {
    _service?.removeListener(_onServiceChanged);
    _sensitiveService?.removeListener(_onServiceChanged);
    if (_attentionActive) {
      _attentionActive = false;
      final attention = _attentionSink;
      if (attention != null) unawaited(attention.clearMcpPlanPending());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<bool> showMcpPlanApprovalDialog(
  BuildContext context, {
  required McpDrivePlan plan,
}) async {
  final l10n = context.l10n;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(l10n.mcpPlanApprovalTitle),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InfoHintCard(
                    text:
                        '${l10n.mcpPlanApprovalAccount(plan.accountLabel)}\n${l10n.mcpPlanApprovalWarning}',
                  ),
                  const SizedBox(height: 12),
                  DialogListGroup(
                    children: [
                      for (final action in plan.actions)
                        Builder(
                          builder: (context) {
                            final description = _actionDescription(
                              l10n,
                              action,
                            );
                            return ListTile(
                              leading: Icon(_actionIcon(action.kind)),
                              title: Text(description.title),
                              subtitle: description.details.isEmpty
                                  ? null
                                  : Text(description.details),
                            );
                          },
                        ),
                    ],
                  ),
                  if (plan.actions.any(
                    (action) => action.requiresMembership,
                  )) ...[
                    const SizedBox(height: 12),
                    InfoHintCard(
                      icon: Icons.warning_outlined,
                      text: l10n.mcpPlanMembershipHint,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.mcpPlanReject),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.mcpPlanApprove),
            ),
          ],
        ),
      ) ??
      false;
}

Future<bool> showMcpSensitiveApprovalDialog(
  BuildContext context, {
  required McpSensitiveRequest request,
}) async {
  final l10n = context.l10n;
  final warning = switch (request.kind) {
    McpSensitiveRequestKind.shareLink => l10n.mcpShareLinkApprovalWarning,
    McpSensitiveRequestKind.downloadLink => l10n.mcpDownloadLinkApprovalWarning,
  };
  final actionTitle = switch (request.kind) {
    McpSensitiveRequestKind.shareLink => l10n.mcpSensitiveShareLinkAction,
    McpSensitiveRequestKind.downloadLink => l10n.mcpSensitiveDownloadLinkAction,
  };
  final idText = request.itemKind == McpDriveItemKind.folder
      ? l10n.mcpPlanFolderId(_shortId(request.itemId))
      : l10n.mcpPlanFileId(_shortId(request.itemId));
  final path = _itemPathLabel(l10n, request.parentPath, request.itemName);
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(l10n.mcpSensitiveApprovalTitle),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InfoHintCard(
                    text:
                        '${l10n.mcpPlanApprovalAccount(request.accountLabel)}\n$warning',
                  ),
                  const SizedBox(height: 12),
                  DialogListGroup(
                    children: [
                      ListTile(
                        leading: Icon(
                          request.kind == McpSensitiveRequestKind.shareLink
                              ? Icons.link
                              : Icons.download_outlined,
                        ),
                        title: Text(actionTitle),
                        subtitle: Text('$path\n$idText'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.mcpPlanReject),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.mcpPlanApprove),
            ),
          ],
        ),
      ) ??
      false;
}

IconData _actionIcon(McpDriveChangeKind kind) => switch (kind) {
  McpDriveChangeKind.createFolder => Icons.create_new_folder_outlined,
  McpDriveChangeKind.renameFolder ||
  McpDriveChangeKind.renameFile => Icons.input_field,
  McpDriveChangeKind.moveFile => Icons.drive_file_move_outline,
  McpDriveChangeKind.updateFileDescription ||
  McpDriveChangeKind.updateFolderDescription => Icons.description_outlined,
  McpDriveChangeKind.updateFilePassword ||
  McpDriveChangeKind.updateFolderPassword => Icons.lock_outline,
};

({String title, String details}) _actionDescription(
  AppLocalizations l10n,
  McpDrivePlanAction action,
) {
  final parentPath = _folderPathLabel(l10n, action.parentPath);
  final details = switch (action.kind) {
    McpDriveChangeKind.createFolder =>
      action.parentId == McpDriveService.defaultFolderId
          ? ''
          : l10n.mcpPlanParentFolderId(_shortId(action.parentId)),
    McpDriveChangeKind.renameFolder => l10n.mcpPlanFolderId(
      _shortId(action.itemId!),
    ),
    McpDriveChangeKind.renameFile => l10n.mcpPlanFileId(
      _shortId(action.itemId!),
    ),
    McpDriveChangeKind.moveFile => [
      l10n.mcpPlanFileId(_shortId(action.itemId!)),
      if (action.targetFolderId != McpDriveService.defaultFolderId)
        l10n.mcpPlanTargetFolderId(_shortId(action.targetFolderId!)),
    ].join(' · '),
    McpDriveChangeKind.updateFileDescription ||
    McpDriveChangeKind.updateFolderDescription => [
      action.kind == McpDriveChangeKind.updateFileDescription
          ? l10n.mcpPlanFileId(_shortId(action.itemId!))
          : l10n.mcpPlanFolderId(_shortId(action.itemId!)),
      l10n.mcpPlanOldDescription(
        _descriptionLabel(l10n, action.currentDescription),
      ),
      l10n.mcpPlanNewDescription(_descriptionLabel(l10n, action.description)),
    ].join('\n'),
    McpDriveChangeKind.updateFilePassword ||
    McpDriveChangeKind.updateFolderPassword => [
      action.kind == McpDriveChangeKind.updateFilePassword
          ? l10n.mcpPlanFileId(_shortId(action.itemId!))
          : l10n.mcpPlanFolderId(_shortId(action.itemId!)),
      action.password!.isEmpty
          ? l10n.mcpPlanClearPassword
          : l10n.mcpPlanSetPassword(action.password!),
    ].join('\n'),
  };
  final title = switch (action.kind) {
    McpDriveChangeKind.createFolder => l10n.mcpPlanCreateFolder(
      parentPath,
      action.newName!,
    ),
    McpDriveChangeKind.renameFolder => l10n.mcpPlanRenameFolder(
      _itemPathLabel(l10n, action.parentPath, action.currentName!),
      _itemPathLabel(l10n, action.parentPath, action.newName!),
    ),
    McpDriveChangeKind.renameFile => l10n.mcpPlanRenameFile(
      _itemPathLabel(l10n, action.parentPath, action.currentName!),
      _itemPathLabel(l10n, action.parentPath, action.newName!),
    ),
    McpDriveChangeKind.moveFile => l10n.mcpPlanMoveFile(
      action.currentName!,
      parentPath,
      _folderPathLabel(l10n, action.targetFolderPath),
    ),
    McpDriveChangeKind.updateFileDescription =>
      l10n.mcpPlanUpdateFileDescription(
        _itemPathLabel(l10n, action.parentPath, action.currentName!),
      ),
    McpDriveChangeKind.updateFolderDescription =>
      l10n.mcpPlanUpdateFolderDescription(
        _itemPathLabel(l10n, action.parentPath, action.currentName!),
      ),
    McpDriveChangeKind.updateFilePassword => l10n.mcpPlanUpdateFilePassword(
      _itemPathLabel(l10n, action.parentPath, action.currentName!),
    ),
    McpDriveChangeKind.updateFolderPassword => l10n.mcpPlanUpdateFolderPassword(
      _itemPathLabel(l10n, action.parentPath, action.currentName!),
    ),
  };
  return (title: title, details: details);
}

String _descriptionLabel(AppLocalizations l10n, String? value) {
  final text = value?.trim() ?? '';
  return text.isEmpty ? l10n.mcpPlanEmptyDescription : text;
}

String _folderPathLabel(AppLocalizations l10n, List<McpPathEntry> path) =>
    path.isEmpty
    ? l10n.mcpRootFolder
    : '${l10n.mcpRootFolder}/${path.map((node) => node.name).join('/')}';

String _itemPathLabel(
  AppLocalizations l10n,
  List<McpPathEntry> parentPath,
  String name,
) => '${_folderPathLabel(l10n, parentPath)}/$name';

String _shortId(String id) =>
    id.length <= 8 ? id : '…${id.substring(id.length - 6)}';
