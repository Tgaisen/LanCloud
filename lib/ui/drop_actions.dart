import 'package:material_ui/material_ui.dart' hide Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/lanzou_client.dart';
import '../core/api/lanzou_client_registry.dart';
import '../core/data/app_db_provider.dart';
import '../core/drag_drop.dart';
import '../core/drive_state.dart';
import '../core/favorites/favorite_monitor.dart';
import '../core/lanzou_link.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'file_upload_flow.dart';
import 'share_page.dart';

/// 拖入链接的处理目标。
enum DropLinkTarget {
  /// 收藏页：确认条 → 解析后直接收藏
  favorites,

  /// 其它页面：打开「打开链接」弹窗
  linkDialog,
}

DropLinkTarget dropLinkTarget({required bool onFavoritesPage}) =>
    onFavoritesPage ? DropLinkTarget.favorites : DropLinkTarget.linkDialog;

/// 一次拖拽的处理结果（用来拼汇总提示）。
class DropOutcome {
  const DropOutcome({
    this.uploaded = 0,
    this.skippedUploads = 0,
    this.favorited = 0,
    this.needsPassword = 0,
    this.duplicated = 0,
    this.failed = 0,
    this.canceled = false,
  });

  /// 用户取消了处理（不弹汇总提示）。
  static const userCanceled = DropOutcome(canceled: true);

  final int uploaded;
  final int skippedUploads;
  final int favorited;
  final int needsPassword;
  final int duplicated;
  final int failed;
  final bool canceled;

  bool get isEmpty =>
      uploaded == 0 &&
      skippedUploads == 0 &&
      favorited == 0 &&
      needsPassword == 0 &&
      duplicated == 0;

  DropOutcome merge(DropOutcome other) => DropOutcome(
    uploaded: uploaded + other.uploaded,
    skippedUploads: skippedUploads + other.skippedUploads,
    favorited: favorited + other.favorited,
    needsPassword: needsPassword + other.needsPassword,
    duplicated: duplicated + other.duplicated,
    failed: failed + other.failed,
  );
}

/// 处理一次拖拽落下。返回 null 表示用户取消、或没有可导入的内容。
Future<DropOutcome?> handleExternalDrop(
  BuildContext context,
  DropPayload payload, {
  required bool onFavoritesPage,
}) async {
  final l10n = context.l10n;
  final files = payload.files;
  final links = LanzouLink.parseAll(payload.texts.join('\n'));

  if (files.isEmpty && links.isEmpty) {
    if (payload.hasText && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.shareTargetUnsupported)));
    }
    return null;
  }

  // 文件和链接混在一起时需要分开处理（各自复用下面的流程）
  if (files.isNotEmpty && links.isNotEmpty) {
    if (!context.mounted) return null;
    final go = await _confirmMixed(context);
    if (go != true) return DropOutcome.userCanceled;
  }

  var outcome = const DropOutcome();
  var canceled = false;
  if (files.isNotEmpty) {
    if (!context.mounted) return null;
    final fileOutcome = await _handleDroppedFiles(context, [
      for (final file in files) UploadFileSource.fromDrop(file),
    ]);
    if (fileOutcome == null) {
      // 文件这步被取消：混合拖拽里链接仍然要继续处理（两步分开走）
      canceled = true;
    } else {
      outcome = outcome.merge(fileOutcome);
    }
  }
  if (links.isNotEmpty) {
    if (!context.mounted) {
      return outcome.isEmpty ? DropOutcome.userCanceled : outcome;
    }
    final linkOutcome = await _handleDroppedLinks(
      context,
      links,
      target: dropLinkTarget(onFavoritesPage: onFavoritesPage),
    );
    if (linkOutcome == null || linkOutcome.canceled) {
      // 链接这一步被取消：文件已经处理过就照常汇总
      if (outcome.isEmpty) return DropOutcome.userCanceled;
      return outcome;
    }
    outcome = outcome.merge(linkOutcome);
  }
  if (outcome.isEmpty && canceled) return DropOutcome.userCanceled;
  return outcome;
}

/// 汇总提示：已上传 N 个文件 · 已收藏 N 条 · N 条需要提取码 · N 条已在收藏中 · N 条失败。
void showDropSummary(BuildContext context, DropOutcome outcome) {
  final l10n = context.l10n;
  final parts = <String>[
    if (outcome.uploaded > 0) l10n.dropUploaded(outcome.uploaded),
    if (outcome.skippedUploads > 0)
      l10n.dropSkippedUploads(outcome.skippedUploads),
    if (outcome.favorited > 0) l10n.dropFavorited(outcome.favorited),
    if (outcome.needsPassword > 0)
      l10n.dropNeedsPassword(outcome.needsPassword),
    if (outcome.duplicated > 0) l10n.dropDuplicated(outcome.duplicated),
    if (outcome.failed > 0) l10n.dropFailed(outcome.failed),
  ];
  if (parts.isEmpty) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(parts.join('，'))));
}

/// 拖拽悬停提示条。
///
/// 挂在 App 顶层（Navigator 之上），所以包括设置、分享浏览这些二级页面
/// 在内的所有页面都能看到；内容常驻在树里，靠滑入 / 淡出过渡。
class DropHoverBanner extends ConsumerWidget {
  const DropHoverBanner({super.key});

  String _hintText(
    AppLocalizations l10n,
    DropHover hover, {
    required bool favoritesVisible,
  }) {
    if (hover.isMixed) return l10n.dropHoverMixed;
    if (hover.hasFiles) return l10n.dropHoverPickFolder;
    return favoritesVisible ? l10n.dropHoverFavorite : l10n.dropHoverOpenLink;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favoritesVisible = ref.watch(driveStateProvider).favoritesVisible;
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: DragDropChannel.instance.hover,
      builder: (context, _) {
        final hover = DragDropChannel.instance.hover.value;
        final visible = hover != null && !hover.isEmpty;
        return Align(
          alignment: Alignment.topCenter,
          child: SafeArea(
            bottom: false,
            child: IgnorePointer(
              ignoring: !visible,
              child: AnimatedSlide(
                offset: visible ? Offset.zero : const Offset(0, -1.4),
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: visible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: kSnackBarMaxWidth,
                      ),
                      child: Material(
                        elevation: 3,
                        borderRadius: BorderRadius.circular(16),
                        color: scheme.inverseSurface,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.trackpad_input,
                                size: 20,
                                color: scheme.onInverseSurface,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  hover == null
                                      ? ''
                                      : _hintText(
                                          l10n,
                                          hover,
                                          favoritesVisible: favoritesVisible,
                                        ),
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: scheme.onInverseSurface,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- 文件

/// 返回 null 表示用户取消（未登录 / 取消选目录）。
Future<DropOutcome?> _handleDroppedFiles(
  BuildContext context,
  List<UploadFileSource> files,
) async {
  final result = await uploadFilesToDrive(context, files);
  if (result.canceled) return null;
  return DropOutcome(
    uploaded: result.uploaded,
    skippedUploads: result.skippedUploads,
    failed: result.failed,
  );
}

// ---------------------------------------------------------------- 链接

Future<DropOutcome?> _handleDroppedLinks(
  BuildContext context,
  List<LanzouLink> links, {
  required DropLinkTarget target,
}) async {
  if (target == DropLinkTarget.favorites) {
    if (!context.mounted) return null;
    final go = await _confirmAddFavorites(context, links.length);
    if (go != true) return DropOutcome.userCanceled;
    if (!context.mounted) return null;
    return _addFavoritesFromLinks(context, links);
  }

  // 其它页面：多条链接先问「打开 / 批量收藏」；单条直接打开「打开链接」弹窗
  if (links.length > 1) {
    if (!context.mounted) return null;
    final action = await _confirmLinkActions(context, links.length);
    if (action == null || action == _LinkAction.cancel) {
      return DropOutcome.userCanceled;
    }
    if (action == _LinkAction.favorite) {
      if (!context.mounted) return null;
      return _addFavoritesFromLinks(context, links);
    }
  }
  for (final link in links) {
    if (!context.mounted) return const DropOutcome();
    await openShareSheet(context, initialLink: link.url, initialPwd: link.pwd);
  }
  return const DropOutcome();
}

Future<DropOutcome> _addFavoritesFromLinks(
  BuildContext context,
  List<LanzouLink> links,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final client = container.read(lanzouClientRegistryProvider).publicClient;
  final db = container.read(appDbProvider);
  var favorited = 0;
  var duplicated = 0;
  var failed = 0;
  final needPassword = <LanzouLink>[];

  for (final link in links) {
    if (!context.mounted) break;
    if (await db.isFavorite(link.url)) {
      duplicated += 1;
      continue;
    }
    try {
      // 与「打开链接」弹窗同序：先按文件解析，失败再按文件夹试一次
      try {
        final file = await client.resolveFileShare(
          link.url,
          pwd: link.pwd ?? '',
        );
        await db.addFavorite(
          kind: 'shareFile',
          name: file.name,
          ref: link.url,
          pwd: link.pwd ?? '',
          size: file.size,
          fileTime: file.time,
          requiresPassword: (link.pwd ?? '').isNotEmpty,
        );
        favorited += 1;
      } on NeedPasswordException {
        rethrow;
      } on WrongPasswordException {
        rethrow;
      } on LanzouException {
        final folder = await client.resolveFolderShare(
          link.url,
          pwd: link.pwd ?? '',
        );
        await db.addFavorite(
          kind: 'shareFolder',
          name: folder.name,
          ref: link.url,
          pwd: link.pwd ?? '',
          sharer: folder.sharer,
          requiresPassword: (link.pwd ?? '').isNotEmpty,
        );
        final favorite = await db.favoriteByRef(link.url);
        if (favorite != null) {
          await container
              .read(favoriteMonitorProvider.notifier)
              .saveFolderBaselineFromDetail(favorite, folder);
        }
        favorited += 1;
      }
    } on NeedPasswordException {
      needPassword.add(link);
    } on WrongPasswordException {
      needPassword.add(link);
    } on LanzouException {
      failed += 1;
    } catch (_) {
      failed += 1;
    }
  }

  // 需要提取码的：回退到「打开链接」弹窗，让用户补密码后收藏
  for (final link in needPassword) {
    if (!context.mounted) break;
    await openShareSheet(
      context,
      initialLink: link.url,
      initialPwd: link.pwd,
      addFavoriteOnResolve: true,
    );
  }

  return DropOutcome(
    favorited: favorited,
    needsPassword: needPassword.length,
    duplicated: duplicated,
    failed: failed,
  );
}

// ---------------------------------------------------------------- 确认弹窗

Future<bool?> _confirmMixed(BuildContext context) {
  final l10n = context.l10n;
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.dropMixedTitle),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.dropContinue),
        ),
      ],
    ),
  );
}

Future<bool?> _confirmAddFavorites(BuildContext context, int count) {
  final l10n = context.l10n;
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.dropLinksCount(count)),
      content: Text(
        l10n.dropAddFavoritesHint,
        style: Theme.of(dialogContext).textTheme.bodyMedium,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.dropAddFavorites),
        ),
      ],
    ),
  );
}

enum _LinkAction { open, favorite, cancel }

/// 非收藏页拖入多条链接：逐个打开，或者直接批量收藏。
Future<_LinkAction?> _confirmLinkActions(BuildContext context, int count) {
  final l10n = context.l10n;
  return showDialog<_LinkAction>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.dropLinksCount(count)),
      content: Text(
        l10n.dropOpenLinksHint,
        style: Theme.of(dialogContext).textTheme.bodyMedium,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(_LinkAction.cancel),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(dialogContext).pop(_LinkAction.favorite),
          child: Text(l10n.dropBatchFavorite),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(_LinkAction.open),
          child: Text(l10n.dropOpenLinks),
        ),
      ],
    ),
  );
}
