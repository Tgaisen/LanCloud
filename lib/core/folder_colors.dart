/// 用户可选的固定文件夹颜色。
///
/// 持久化只保存稳定的 [id]，不保存屏幕色值；深浅色主题、配色调整和后续
/// 无障碍修正都由界面层根据同一标识解析。`null` 表示跟随主题，不写入数据库。
enum FolderColorPreset {
  brown('brown'),
  mutedRed('muted_red'),
  red('red'),
  coral('coral'),
  orange('orange'),
  amber('amber'),
  yellow('yellow'),
  paleYellow('pale_yellow'),
  lime('lime'),
  green('green'),
  emerald('emerald'),
  mint('mint'),
  aqua('aqua'),
  cyan('cyan'),
  skyBlue('sky_blue'),
  blue('blue'),
  periwinkle('periwinkle'),
  lavender('lavender'),
  purple('purple'),
  magenta('magenta'),
  pink('pink'),
  rose('rose'),
  taupe('taupe');

  const FolderColorPreset(this.id);

  /// 写入本地数据库和备份的稳定标识。
  final String id;

  /// 解析数据库或备份里的标识；未知值返回 `null`，由界面回退到主题色。
  static FolderColorPreset? fromId(Object? value) {
    if (value is! String || value.isEmpty) return null;
    for (final preset in values) {
      if (preset.id == value) return preset;
    }
    return null;
  }
}
