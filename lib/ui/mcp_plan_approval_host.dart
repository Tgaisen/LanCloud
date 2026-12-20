import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/mcp/mcp_drive_service.dart';
import '../core/mcp/mcp_drive_write_service.dart';
import '../core/mcp/mcp_plan_attention.dart';
import '../core/notifications_provider.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';

/// 在应用内承载 MCP 写计划确认，模型无法绕过或代替用户作答。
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
  McpPlanAttentionSink? _attentionSink;
  String? _dialogPlanId;
  bool _presenting = false;
  bool _dialogOpen = false;
  bool _attentionActive = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attentionSink =
        widget.attentionSink ?? ref.read(notificationServiceProvider);
    final service = ref.read(mcpDriveWriteServiceProvider);
    if (identical(service, _service)) return;
    _service?.removeListener(_onServiceChanged);
    _service = service..addListener(_onServiceChanged);
    _onServiceChanged();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final pending = _service?.pendingConfirmation;
    if (pending == null) {
      if (_attentionActive) {
        _attentionActive = false;
        final attention = _attentionSink;
        if (attention != null) unawaited(attention.clearMcpPlanPending());
      }
      _dialogPlanId = null;
      if (_dialogOpen) {
        setState(() => _dialogOpen = false);
        Navigator.of(context, rootNavigator: true).pop();
      }
      return;
    }
    final planId = pending.plan.id;
    if (_dialogPlanId == planId || _presenting) return;
    _dialogPlanId = planId;
    _presenting = true;
    _attentionActive = true;
    final attention = _attentionSink;
    if (attention != null) {
      unawaited(attention.showMcpPlanPending(pending.plan));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_presentConfirmation(pending.plan));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _presentConfirmation(McpDrivePlan plan) async {
    if (!mounted ||
        _dialogPlanId != plan.id ||
        _service?.pendingConfirmation?.plan.id != plan.id) {
      _presenting = false;
      return;
    }
    _dialogOpen = true;
    final approved = await showMcpPlanApprovalDialog(context, plan: plan);
    _dialogOpen = false;
    _presenting = false;
    if (!mounted || _dialogPlanId != plan.id) return;
    _dialogPlanId = null;
    final service = _service;
    if (service?.pendingConfirmation?.plan.id != plan.id) return;
    if (approved) {
      service!.approve(plan.id);
    } else {
      service!.reject(plan.id);
    }
  }

  @override
  void dispose() {
    _service?.removeListener(_onServiceChanged);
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

IconData _actionIcon(McpDriveChangeKind kind) => switch (kind) {
  McpDriveChangeKind.createFolder => Icons.create_new_folder_outlined,
  McpDriveChangeKind.renameFolder ||
  McpDriveChangeKind.renameFile => Icons.edit,
  McpDriveChangeKind.moveFile => Icons.drive_file_move_outline,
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
  };
  return (title: title, details: details);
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
