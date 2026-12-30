import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/transfer_connection_settings_state.dart';
import '../core/user_agent_defaults.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'm3e.dart';

/// 高级连接覆盖项类型。
enum AdvancedConnectionSetting { apiHost, uploadPath, userAgent }

/// API 域名显示文本。
String apiHostLabel(String host) =>
    host == 'up' ? 'up.woozooo.com' : 'pc.woozooo.com';

/// User-Agent 摘要；空覆盖值显示为内置默认。
String userAgentLabel(
  AppLocalizations l10n,
  String desktopUserAgent,
  String mobileUserAgent,
) {
  final desktop = desktopUserAgent.isEmpty
      ? l10n.defaultUserAgent
      : desktopUserAgent;
  final mobile = mobileUserAgent.isEmpty
      ? l10n.defaultUserAgent
      : mobileUserAgent;
  return '${l10n.desktopUserAgent}: $desktop · ${l10n.mobileUserAgent}: $mobile';
}

/// 选择蓝奏云接口域名。
Future<String?> showApiHostPicker(
  BuildContext context, {
  required String current,
}) {
  return _showChoice(
    context,
    title: context.l10n.apiHost,
    options: const [('pc', 'pc.woozooo.com'), ('up', 'up.woozooo.com')],
    current: current,
  );
}

/// 选择上传接口路径。
Future<String?> showUploadPathPicker(
  BuildContext context, {
  required String current,
}) {
  return _showChoice(
    context,
    title: context.l10n.uploadPath,
    options: const [
      ('html5up.php', 'html5up.php'),
      ('fileup.php', 'fileup.php'),
    ],
    current: current,
  );
}

typedef UserAgentDraft = ({String desktopUserAgent, String mobileUserAgent});

/// 编辑桌面与移动 User-Agent；空覆盖值表示使用内置默认。
Future<UserAgentDraft?> showUserAgentEditor(
  BuildContext context, {
  required String desktopUserAgent,
  required String mobileUserAgent,
}) async {
  return showDialog<UserAgentDraft>(
    context: context,
    builder: (_) => _UserAgentEditorDialog(
      desktopUserAgent: desktopUserAgent,
      mobileUserAgent: mobileUserAgent,
    ),
  );
}

class _UserAgentEditorDialog extends StatefulWidget {
  const _UserAgentEditorDialog({
    required this.desktopUserAgent,
    required this.mobileUserAgent,
  });

  final String desktopUserAgent;
  final String mobileUserAgent;

  @override
  State<_UserAgentEditorDialog> createState() => _UserAgentEditorDialogState();
}

class _UserAgentEditorDialogState extends State<_UserAgentEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _desktop = TextEditingController(
    text: widget.desktopUserAgent,
  );
  late final TextEditingController _mobile = TextEditingController(
    text: widget.mobileUserAgent,
  );

  @override
  void dispose() {
    _desktop.dispose();
    _mobile.dispose();
    super.dispose();
  }

  String? _validate(String? value, AppLocalizations l10n) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return l10n.userAgentRequired;
    if (!isValidUserAgent(text)) return l10n.userAgentInvalid;
    return null;
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop<UserAgentDraft>((
      desktopUserAgent: _desktop.text.trim(),
      mobileUserAgent: _mobile.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return formDialog(
      context,
      title: Text(l10n.userAgent),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const ValueKey('desktop-user-agent-field'),
              contextMenuBuilder: m3eEditableTextContextMenuBuilder,
              controller: _desktop,
              maxLines: 2,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: l10n.desktopUserAgent,
                hintText: l10n.userAgentHint,
              ),
              validator: (value) => _validate(value, l10n),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('mobile-user-agent-field'),
              contextMenuBuilder: m3eEditableTextContextMenuBuilder,
              controller: _mobile,
              maxLines: 2,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: l10n.mobileUserAgent,
                hintText: l10n.userAgentHint,
              ),
              validator: (value) => _validate(value, l10n),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.userAgentDescription,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context)
              .pop<UserAgentDraft>((desktopUserAgent: '', mobileUserAgent: '')),
          child: Text(l10n.restoreDefault),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.save)),
      ],
    );
  }
}

Future<T?> _showChoice<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T current,
}) {
  return showDialog<T>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DialogListGroup(
              children: [
                for (final entry in options)
                  M3ePickTile(
                    label: entry.$2,
                    selected: current == entry.$1,
                    singleSelect: true,
                    onTap: () => Navigator.of(dialogContext).pop<T>(entry.$1),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// 单个高级连接覆盖项。
class AdvancedConnectionSettingsTile extends ConsumerWidget {
  const AdvancedConnectionSettingsTile({super.key, required this.setting});

  final AdvancedConnectionSetting setting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(transferConnectionSettingsStateProvider);
    final l10n = context.l10n;
    return ValueListenableBuilder<int>(
      valueListenable: settings.revision,
      builder: (context, _, _) => switch (setting) {
        AdvancedConnectionSetting.apiHost => ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: Text(l10n.apiHost),
          subtitle: Text(apiHostLabel(settings.apiHost)),
          onTap: () => unawaited(_pickApiHost(context, settings)),
        ),
        AdvancedConnectionSetting.uploadPath => ListTile(
          leading: const Icon(Icons.cloud_upload_outlined),
          title: Text(l10n.uploadPath),
          subtitle: Text(
            settings.uploadPath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => unawaited(_pickUploadPath(context, settings)),
        ),
        AdvancedConnectionSetting.userAgent => ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: Text(l10n.userAgent),
          subtitle: Text(
            userAgentLabel(
              l10n,
              settings.desktopUserAgent,
              settings.mobileUserAgent,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => unawaited(_editUserAgent(context, settings)),
        ),
      },
    );
  }

  Future<void> _pickApiHost(
    BuildContext context,
    TransferConnectionSettingsState settings,
  ) async {
    final selected = await showApiHostPicker(
      context,
      current: settings.apiHost,
    );
    if (selected != null) await settings.setApiHost(selected);
  }

  Future<void> _pickUploadPath(
    BuildContext context,
    TransferConnectionSettingsState settings,
  ) async {
    final selected = await showUploadPathPicker(
      context,
      current: settings.uploadPath,
    );
    if (selected != null) await settings.setUploadPath(selected);
  }

  Future<void> _editUserAgent(
    BuildContext context,
    TransferConnectionSettingsState settings,
  ) async {
    final value = await showUserAgentEditor(
      context,
      desktopUserAgent: settings.effectiveDesktopUserAgent,
      mobileUserAgent: settings.effectiveMobileUserAgent,
    );
    if (value != null) {
      await settings.setUserAgents(
        desktop: value.desktopUserAgent,
        mobile: value.mobileUserAgent,
      );
    }
  }
}
