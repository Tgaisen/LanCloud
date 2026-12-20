import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/mcp/mcp_drive_write_service.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';

/// 在应用内承载 MCP 写计划确认，模型无法绕过或代替用户作答。
class McpPlanApprovalHost extends ConsumerStatefulWidget {
  const McpPlanApprovalHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<McpPlanApprovalHost> createState() =>
      _McpPlanApprovalHostState();
}

class _McpPlanApprovalHostState extends ConsumerState<McpPlanApprovalHost> {
  McpDriveWriteService? _service;
  String? _dialogPlanId;
  bool _presenting = false;
  bool _dialogOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
          icon: const Icon(Icons.edit_note),
          title: Text(l10n.mcpPlanApprovalTitle),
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
                        ListTile(
                          leading: Icon(_actionIcon(action.kind)),
                          title: Text(_actionLabel(l10n, action)),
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

String _actionLabel(AppLocalizations l10n, McpDrivePlanAction action) {
  String folder(String? name) => name ?? l10n.mcpRootFolder;
  return switch (action.kind) {
    McpDriveChangeKind.createFolder => l10n.mcpPlanCreateFolder(
      folder(action.parentName),
      action.newName!,
    ),
    McpDriveChangeKind.renameFolder => l10n.mcpPlanRenameFolder(
      action.currentName!,
      action.newName!,
    ),
    McpDriveChangeKind.renameFile => l10n.mcpPlanRenameFile(
      action.currentName!,
      action.newName!,
    ),
    McpDriveChangeKind.moveFile => l10n.mcpPlanMoveFile(
      action.currentName!,
      folder(action.parentName),
      folder(action.targetFolderName),
    ),
  };
}
