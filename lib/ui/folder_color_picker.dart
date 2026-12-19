import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/folder_colors.dart';
import '../l10n/l10n.dart';
import 'app_icons.dart';
import 'common.dart';
import 'm3e.dart';

/// 颜色面板的类型化结果；[preset] 为 null 表示跟随主题。
final class FolderColorSelection {
  const FolderColorSelection(this.preset);

  final FolderColorPreset? preset;
}

/// 展示文件夹颜色面板；取消返回 null，跟随主题返回非空的空值结果。
Future<FolderColorSelection?> showFolderColorPicker(
  BuildContext context, {
  FolderColorPreset? selected,
}) {
  return showDialog<FolderColorSelection>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      title: Text(dialogContext.l10n.folderColorPickerTitle),
      content: _FolderColorPicker(selected: selected),
    ),
  );
}

const Map<FolderColorPreset, Color> _folderColorValues = {
  FolderColorPreset.brown: Color(0xFF9D7462),
  FolderColorPreset.mutedRed: Color(0xFFCE746C),
  FolderColorPreset.red: Color(0xFFF0442D),
  FolderColorPreset.coral: Color(0xFFFF5841),
  FolderColorPreset.orange: Color(0xFFFF782E),
  FolderColorPreset.amber: Color(0xFFFFA62B),
  FolderColorPreset.yellow: Color(0xFFFFD454),
  FolderColorPreset.paleYellow: Color(0xFFFFED8B),
  FolderColorPreset.lime: Color(0xFFC3E05B),
  FolderColorPreset.green: Color(0xFF7DCE41),
  FolderColorPreset.emerald: Color(0xFF10A85D),
  FolderColorPreset.mint: Color(0xFF35CE8C),
  FolderColorPreset.aqua: Color(0xFF86DDBE),
  FolderColorPreset.cyan: Color(0xFF86DBE2),
  FolderColorPreset.skyBlue: Color(0xFF90C5E7),
  FolderColorPreset.blue: Color(0xFF4389F2),
  FolderColorPreset.periwinkle: Color(0xFF8795FA),
  FolderColorPreset.lavender: Color(0xFFB98FFF),
  FolderColorPreset.purple: Color(0xFFA36CDD),
  FolderColorPreset.magenta: Color(0xFFD57AE6),
  FolderColorPreset.pink: Color(0xFFF291B6),
  FolderColorPreset.rose: Color(0xFFD6A5A5),
  FolderColorPreset.taupe: Color(0xFFCDB7B2),
};

/// 解析文件夹图标与色块在当前主题下使用的颜色。
///
/// 未设置固定颜色时使用主题强调色；深色主题适当提高较暗预设色的亮度，
/// 使彩色图标和主题色图标保持接近的可见度。
Color folderColorValue(BuildContext context, FolderColorPreset? preset) {
  final scheme = Theme.of(context).colorScheme;
  if (preset == null) return scheme.primary;
  final value = _folderColorValues[preset]!;
  if (scheme.brightness == Brightness.light) return value;
  final hsl = HSLColor.fromColor(value);
  return hsl
      .withLightness(hsl.lightness < 0.62 ? 0.62 : hsl.lightness)
      .toColor();
}

String _folderColorLabel(AppLocalizations l10n, FolderColorPreset? preset) {
  return switch (preset) {
    null => l10n.folderColorFollowTheme,
    FolderColorPreset.brown => l10n.folderColorBrown,
    FolderColorPreset.mutedRed => l10n.folderColorMutedRed,
    FolderColorPreset.red => l10n.folderColorRed,
    FolderColorPreset.coral => l10n.folderColorCoral,
    FolderColorPreset.orange => l10n.folderColorOrange,
    FolderColorPreset.amber => l10n.folderColorAmber,
    FolderColorPreset.yellow => l10n.folderColorYellow,
    FolderColorPreset.paleYellow => l10n.folderColorPaleYellow,
    FolderColorPreset.lime => l10n.folderColorLime,
    FolderColorPreset.green => l10n.folderColorGreen,
    FolderColorPreset.emerald => l10n.folderColorEmerald,
    FolderColorPreset.mint => l10n.folderColorMint,
    FolderColorPreset.aqua => l10n.folderColorAqua,
    FolderColorPreset.cyan => l10n.folderColorCyan,
    FolderColorPreset.skyBlue => l10n.folderColorSkyBlue,
    FolderColorPreset.blue => l10n.folderColorBlue,
    FolderColorPreset.periwinkle => l10n.folderColorPeriwinkle,
    FolderColorPreset.lavender => l10n.folderColorLavender,
    FolderColorPreset.purple => l10n.folderColorPurple,
    FolderColorPreset.magenta => l10n.folderColorMagenta,
    FolderColorPreset.pink => l10n.folderColorPink,
    FolderColorPreset.rose => l10n.folderColorRose,
    FolderColorPreset.taupe => l10n.folderColorTaupe,
  };
}

/// 文件夹在读屏中的类型说明：未手动设置颜色时只读“文件夹”，
/// 设置后复用颜色面板的本地化颜色名。
String folderSemanticsLabel(AppLocalizations l10n, FolderColorPreset? preset) =>
    preset == null
    ? l10n.folder
    : l10n.folderWithColor(_folderColorLabel(l10n, preset));

class _FolderColorPicker extends StatelessWidget {
  const _FolderColorPicker({required this.selected});

  final FolderColorPreset? selected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // AlertDialog 会用 IntrinsicWidth 测量内容，不能在其中放 LayoutBuilder；
    // 沿用表单弹窗的宽度计算，颜色按钮与路径栏小图标按钮同为 48dp 触控目标。
    final contentWidth = dialogFormWidth(context).clamp(0.0, 440.0).toDouble();
    return SizedBox(
      width: contentWidth,
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 4,
        runSpacing: 4,
        children: [
          _FolderColorSwatch(
            preset: null,
            label: _folderColorLabel(l10n, null),
            color: folderColorValue(context, null),
            selected: selected == null,
          ),
          for (final preset in FolderColorPreset.values)
            _FolderColorSwatch(
              preset: preset,
              label: _folderColorLabel(l10n, preset),
              color: folderColorValue(context, preset),
              selected: selected == preset,
            ),
        ],
      ),
    );
  }
}

class _FolderColorSwatch extends StatelessWidget {
  const _FolderColorSwatch({
    required this.preset,
    required this.label,
    required this.color,
    required this.selected,
  });

  final FolderColorPreset? preset;
  final String label;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    void select() => Navigator.of(context).pop(FolderColorSelection(preset));
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: select,
      excludeSemantics: true,
      child: M3eIconButton(
        key: ValueKey('folder-color-${preset?.id ?? 'theme'}'),
        tooltip: label,
        onPressed: select,
        containerColor: color,
        iconColor: foreground,
        borderSide: BorderSide(
          color: selected ? scheme.onSurface : scheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
        iconBuilder: (context, iconColor) => selected
            ? Icon(Icons.check, size: 24, color: iconColor)
            : const SizedBox.shrink(),
      ),
    );
  }
}
