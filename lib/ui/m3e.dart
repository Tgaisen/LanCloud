import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:m3e_core/m3e_core.dart' as core;
import 'package:material_ui/material_ui.dart' hide Icons;

import '../core/platform_capabilities.dart';
import 'app_icons.dart';
import 'reduce_motion.dart';

export 'm3e_pull_refresh.dart';

/// 应用只需要认这一个入口：把用到的 MD3E 组件透出来。
///
/// 组件（进度条 / 加载指示器 / 按钮组 / 底部弹窗 / 强调排版 / 下拉刷新）都来自
/// m3e_core；弹出菜单（`showM3eMenu`）是自己画的（见文件末尾的说明）。
///
/// 业务代码只认本文件导出的名字，不要直接 import m3e_core。注意 `export` 不会
/// 让名字在本文件里可见：本文件自己用到的 m3e_core 类型要写 `core.` 前缀。
export 'package:m3e_core/m3e_core.dart'
    show
        M3EButtonGroupDensity,
        M3EButtonGroupOverflow,
        M3EButtonGroupType,
        M3EBottomSheet,
        M3EBottomSheetStyle,
        M3EBottomSheetTheme,
        M3EButtonShape,
        M3EButtonSize,
        M3EButtonStyle,
        M3EClipper,
        M3EMotion,
        M3ESlider,
        M3ESliderDefaults,
        M3EToggleButton,
        M3EToggleButtonDecoration,
        M3EToggleButtonGroup,
        M3EToggleButtonGroupAction,
        M3ETypography,
        Shapes,
        showM3EModalBottomSheet;

/// ────────────────────────────── M3E 排版 ──────────────────────────────

/// MD3E 装饰形状外框里的图标：默认套 9 边「饼干」（Cookie9Sided）形状。
///
/// M3 形状库是给**纯视觉元素**用的（图像裁切、头像蒙版、装饰、加载指示器
/// 这类），空状态图标正属于这一类；形状本身不承载语义——M3 明确要求
/// 不把某个形状固定解释成某种含义，所以这里只当装饰外框。
///
/// **参考 M3 规范**：形状取自 M3 形状库的 `Cookie9Sided`；容器色用次级
/// 容器角色（装饰、不抢注意力），图标用配对的 on 角色。
/// **本应用的设计决定（非 M3 规范）**：默认 72dp 外框 / 36dp 图标。
class M3eShapedIcon extends StatelessWidget {
  const M3eShapedIcon({
    super.key,
    required this.icon,
    this.size = 72,
    this.iconSize = 36,
    this.shape = core.Shapes.c9SidedCookie,
    this.color,
    this.iconColor,
  });

  final IconData icon;

  /// 外框的边长（形状按正方形排版）。
  final double size;
  final double iconSize;

  /// M3 形状库里的形状。
  final core.Shapes shape;

  /// 外框底色；默认次级容器色。
  final Color? color;

  /// 图标颜色；默认与底色配对的 on 角色。
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipPath(
      clipper: core.M3EClipper(shape),
      child: Container(
        width: size,
        height: size,
        color: color ?? scheme.secondaryContainer,
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: iconSize,
          color: iconColor ?? scheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

/// 依据 M3E 规范计算「强调排版」：字号 / 行高与基线一致，只加粗字重。
///
/// 强调排版不是用来整体替换基线排版的——它标记的是**例外**：选中项、
/// 主要操作、标题这类需要拉出层级的地方（见 M3E 排版指南）。
///
/// **参考 M3E 规范**：emphasis 后的字重（display/headline/titleLarge/body 为
/// w500，titleMedium/titleSmall/label 为 w700）与可变字体 `wght` 轴取自
/// `M3ETypography.emphasized`。
/// **本应用的设计决定（非 M3 规范）**：字号、行高、字距、字体仍用应用主题
/// 里那一份——它已经带上了中文（dense 脚本）的几何与 Windows 字体兜底，
/// 整体替换会让中文排版尺寸/基线跟着 M3E 的拉丁数值走。
///
/// 传入的 [base] 必须来自 `Theme.of(context).textTheme`（已合并脚本几何），
/// 而不是 `ThemeData.textTheme`（可能只有字体、没有字号）。
TextTheme m3eEmphasizedTextTheme(
  TextTheme base, {
  double rond = 0,
  double? bodyRond,
}) {
  final canon = core.M3ETypography.emphasized(
    base,
    rond: rond,
    bodyRond: bodyRond,
  );
  TextStyle? weigh(TextStyle? b, TextStyle? c) =>
      b?.copyWith(fontWeight: c?.fontWeight, fontVariations: c?.fontVariations);
  return TextTheme(
    displayLarge: weigh(base.displayLarge, canon.displayLarge),
    displayMedium: weigh(base.displayMedium, canon.displayMedium),
    displaySmall: weigh(base.displaySmall, canon.displaySmall),
    headlineLarge: weigh(base.headlineLarge, canon.headlineLarge),
    headlineMedium: weigh(base.headlineMedium, canon.headlineMedium),
    headlineSmall: weigh(base.headlineSmall, canon.headlineSmall),
    titleLarge: weigh(base.titleLarge, canon.titleLarge),
    titleMedium: weigh(base.titleMedium, canon.titleMedium),
    titleSmall: weigh(base.titleSmall, canon.titleSmall),
    bodyLarge: weigh(base.bodyLarge, canon.bodyLarge),
    bodyMedium: weigh(base.bodyMedium, canon.bodyMedium),
    bodySmall: weigh(base.bodySmall, canon.bodySmall),
    labelLarge: weigh(base.labelLarge, canon.labelLarge),
    labelMedium: weigh(base.labelMedium, canon.labelMedium),
    labelSmall: weigh(base.labelSmall, canon.labelSmall),
  );
}

/// 取 M3E 强调排版：`context.m3eEmphasizedTheme.titleLarge`。
///
/// （不用 `emphasizedTextTheme` 这个名字：m3e_core 自带的同扩展成员会撞名。）
extension M3eThemeX on BuildContext {
  /// 当前主题的强调排版（基于已合并脚本几何的基线排版派生）。
  TextTheme get m3eEmphasizedTheme =>
      m3eEmphasizedTextTheme(Theme.of(this).textTheme);
}

/// 把强调排版落到**组件级**样式上：顶栏标题、弹窗标题、主要按钮、
/// 导航栏 / 导航轨的选中项。
///
/// 这些主题字段必须是完整 TextStyle，而字号要等 `Theme.of` 合并脚本几何之后
/// 才有，所以只能在拿到 context 之后再套一层 [Theme]（见 app.dart 的
/// MaterialApp.builder）。没被点名的角色（正文、次要按钮、未选中项……）继续
/// 用基线排版——M3E 强调排版是标记例外，不是整份替换。
class M3eComponentStyles extends StatelessWidget {
  const M3eComponentStyles({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme;
    final emph = context.m3eEmphasizedTheme;
    return Theme(
      data: theme.copyWith(
        // 顶栏标题 → title（M3 文档角色分配）；标题 / 头条属于强调排版主场。
        appBarTheme: theme.appBarTheme.copyWith(
          titleTextStyle: emph.titleLarge,
        ),
        // 弹窗标题 → headline。
        dialogTheme: theme.dialogTheme.copyWith(
          titleTextStyle: emph.headlineSmall,
          // M3 basic dialog：宽度 280–560。默认只卡了下限，横屏 / 桌面上长文本
          // 弹窗（用户协议等）会一路撑到接近全屏。
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
        ),
        // 主要操作按钮 → label large 的强调版本（次要按钮保持基线）。
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            textStyle: WidgetStatePropertyAll<TextStyle?>(emph.labelLarge),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ButtonStyle(
            textStyle: WidgetStatePropertyAll<TextStyle?>(emph.labelLarge),
          ),
        ),
        // 导航栏：只有选中项用强调排版（选中状态是 M3E 点名的用法）。
        navigationBarTheme: theme.navigationBarTheme.copyWith(
          labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>(
            (states) => states.contains(WidgetState.selected)
                ? emph.labelMedium
                : base.labelMedium,
          ),
        ),
        navigationRailTheme: theme.navigationRailTheme.copyWith(
          selectedLabelTextStyle: emph.labelMedium,
          unselectedLabelTextStyle: base.labelMedium,
        ),
      ),
      child: child,
    );
  }
}

/// ────────────────────────────── 悬浮导航栏 ──────────────────────────────

/// 导航栏中的一项；悬浮态下只有当前项显示文字，原生态由 [NavigationBar]
/// 自己决定标签布局。
class M3eShellNavigationItem {
  const M3eShellNavigationItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.semanticsLabel,
  });

  final Widget icon;
  final Widget selectedIcon;
  final String label;

  /// 读屏使用的完整名称。未传时使用 [label]；传输角标等附加信息应合入这里。
  final String? semanticsLabel;
}

/// 外壳导航栏：关闭悬浮时保持原生 [NavigationBar]，开启时改用 M3E 悬浮栏。
class M3eShellNavigationBar extends StatelessWidget {
  const M3eShellNavigationBar({
    super.key,
    required this.floating,
    required this.items,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.springMotion = core.M3EMotion.expressiveSpatialFast,
  }) : assert(items.length > 0),
       assert(selectedIndex >= 0 && selectedIndex < items.length);

  final bool floating;
  final List<M3eShellNavigationItem> items;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final core.M3EMotion springMotion;

  @override
  Widget build(BuildContext context) {
    if (!floating) {
      return NavigationBar(
        selectedIndex: selectedIndex,
        maintainBottomViewPadding: true,
        onDestinationSelected: onDestinationSelected,
        destinations: [
          for (final item in items)
            NavigationDestination(
              icon: item.icon,
              selectedIcon: item.selectedIcon,
              label: item.label,
            ),
        ],
      );
    }
    return M3eFloatingNavigationBar(
      items: items,
      selectedIndex: selectedIndex,
      onDestinationSelected: onDestinationSelected,
      springMotion: springMotion,
    );
  }
}

/// M3E 横向悬浮导航栏。
///
/// 选中项在可用宽度内扩展为“图标 + 文字”，其余项收缩为图标。宽度按当前
/// 可用空间计算，避免 5 个导航项在窄屏上按示例固定尺寸溢出。
class M3eFloatingNavigationBar extends StatelessWidget {
  const M3eFloatingNavigationBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.collapsedWidth = 48,
    this.preferredSelectedWidth = 110,
    this.itemSpacing = 8,
    this.iconLabelGap = 4,
    this.springMotion = core.M3EMotion.expressiveSpatialFast,
  }) : assert(items.length > 0),
       assert(selectedIndex >= 0 && selectedIndex < items.length);

  static const double containerHeight = 64;

  static const double _tabHeight = 48;
  static const double _horizontalPadding = 8;
  static const double _minimumTabWidth = 48;

  final List<M3eShellNavigationItem> items;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final double collapsedWidth;
  final double preferredSelectedWidth;
  final double itemSpacing;
  final double iconLabelGap;
  final core.M3EMotion springMotion;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final localizations = MaterialLocalizations.of(context);
    final reduceMotion = reduceMotionOf(context);
    return Semantics(
      role: SemanticsRole.tabBar,
      container: true,
      explicitChildNodes: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints.hasBoundedWidth
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final contentWidth = math.max(
            0.0,
            availableWidth - _horizontalPadding * 2,
          );
          final widths = _resolveWidths(contentWidth);
          final otherCount = items.length - 1;
          final tabWidth =
              widths.selected +
              widths.collapsed * otherCount +
              itemSpacing * otherCount;
          // 导航区域保持中性表面色，避免与内容多选使用的 primaryContainer
          // 混成同一大片强调色；当前目的地只在内部用次级容器标出。
          return core.M3EHorizontalFloatingToolbar(
            expanded: true,
            decoration: core.M3EFloatingToolbarDecoration(
              colors: core.M3EFloatingToolbarDefaults.standardColors(context),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: _horizontalPadding,
              ),
              shape: const StadiumBorder(),
              containerSize: containerHeight,
              motion: springMotion,
              expandedShadowElevation: 0,
              collapsedShadowElevation: 0,
            ),
            content: SizedBox(
              width: tabWidth,
              height: _tabHeight,
              // 新旧选中项切换时会短暂同时处于中间宽度。稳定布局固定为
              // 一个选中项宽，若两个弹簧进度相差一帧，FittedBox 会整体
              // 微缩到可用宽度，避免 Row 产生亚像素溢出警告。
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) SizedBox(width: itemSpacing),
                      _M3eFloatingNavigationTab(
                        item: items[i],
                        slotIndex: i,
                        slotCount: items.length,
                        selected: i == selectedIndex,
                        collapsedWidth: widths.collapsed,
                        selectedWidth: widths.selected,
                        iconLabelGap: iconLabelGap,
                        springMotion: springMotion,
                        reduceMotion: reduceMotion,
                        selectedBackground: scheme.secondaryContainer,
                        selectedForeground: scheme.onSecondaryContainer,
                        unselectedForeground: scheme.onSurfaceVariant,
                        tabPositionLabel: localizations.tabLabel(
                          tabIndex: i + 1,
                          tabCount: items.length,
                        ),
                        onTap: () => onDestinationSelected(i),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  ({double collapsed, double selected}) _resolveWidths(double contentWidth) {
    final otherCount = items.length - 1;
    final spacing = itemSpacing * otherCount;
    final widthForTabs = math.max(0.0, contentWidth - spacing);
    if (otherCount == 0) {
      return (collapsed: widthForTabs, selected: widthForTabs);
    }

    final preferredCollapsed = math.min(
      collapsedWidth,
      widthForTabs / items.length,
    );
    final maximumSelected = math.max(
      _minimumTabWidth,
      widthForTabs - preferredCollapsed * otherCount,
    );
    final selected = math.min(preferredSelectedWidth, maximumSelected);
    final remainingForCollapsed = math.max(
      0.0,
      (widthForTabs - selected) / otherCount,
    );
    final collapsed = math.min(preferredCollapsed, remainingForCollapsed);
    return (collapsed: collapsed, selected: selected);
  }
}

class _M3eFloatingNavigationTab extends StatefulWidget {
  const _M3eFloatingNavigationTab({
    required this.item,
    required this.slotIndex,
    required this.slotCount,
    required this.selected,
    required this.collapsedWidth,
    required this.selectedWidth,
    required this.iconLabelGap,
    required this.springMotion,
    required this.reduceMotion,
    required this.selectedBackground,
    required this.selectedForeground,
    required this.unselectedForeground,
    required this.tabPositionLabel,
    required this.onTap,
  });

  final M3eShellNavigationItem item;
  final int slotIndex;
  final int slotCount;
  final bool selected;
  final double collapsedWidth;
  final double selectedWidth;
  final double iconLabelGap;
  final core.M3EMotion springMotion;
  final bool reduceMotion;
  final Color selectedBackground;
  final Color selectedForeground;
  final Color unselectedForeground;
  final String tabPositionLabel;
  final VoidCallback onTap;

  @override
  State<_M3eFloatingNavigationTab> createState() =>
      _M3eFloatingNavigationTabState();
}

class _M3eFloatingNavigationTabState extends State<_M3eFloatingNavigationTab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController.unbounded(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );

  @override
  void didUpdateWidget(covariant _M3eFloatingNavigationTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.selected ? 1.0 : 0.0;
    if (widget.reduceMotion) {
      _controller
        ..stop()
        ..value = target;
      return;
    }
    if (widget.selected == oldWidget.selected) return;
    _controller.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          ratio: widget.springMotion.damping,
          stiffness: widget.springMotion.stiffness,
          mass: 1,
        ),
        _controller.value,
        target,
        0,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.item.semanticsLabel ?? widget.item.label;
    return Semantics(
      key: ValueKey('m3e-nav-tab-${widget.slotIndex}-of-${widget.slotCount}'),
      container: true,
      role: SemanticsRole.tab,
      selected: widget.selected,
      enabled: true,
      button: true,
      label: '$label\n${widget.tabPositionLabel}',
      onTap: widget.onTap,
      child: ExcludeSemantics(
        child: Tooltip(
          message: widget.item.label,
          excludeFromSemantics: true,
          preferBelow: false,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final progress = _controller.value.clamp(0.0, 1.0).toDouble();
              final width =
                  widget.collapsedWidth +
                  (widget.selectedWidth - widget.collapsedWidth) * progress;
              final background = Color.lerp(
                widget.selectedBackground.withValues(alpha: 0),
                widget.selectedBackground,
                progress,
              )!;
              final foreground = Color.lerp(
                widget.unselectedForeground,
                widget.selectedForeground,
                progress,
              )!;
              final labelMaxWidth = math.max(
                0.0,
                width - 24 - widget.iconLabelGap,
              );
              return Ink(
                key: ValueKey(
                  'm3e-nav-visual-${widget.slotIndex}-of-${widget.slotCount}',
                ),
                width: width,
                height: M3eFloatingNavigationBar._tabHeight,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(
                    M3eFloatingNavigationBar._tabHeight / 2,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(
                    M3eFloatingNavigationBar._tabHeight / 2,
                  ),
                  onTap: widget.onTap,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconTheme.merge(
                          key: ValueKey(
                            'm3e-nav-icon-${widget.slotIndex}-of-${widget.slotCount}',
                          ),
                          data: IconThemeData(color: foreground, size: 24),
                          child: widget.selected
                              ? widget.item.selectedIcon
                              : widget.item.icon,
                        ),
                        if (progress > 0.01)
                          ClipRect(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress,
                              child: Opacity(
                                opacity: progress,
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    left: widget.iconLabelGap,
                                  ),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: labelMaxWidth,
                                    ),
                                    child: Text(
                                      widget.item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            color: foreground,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// ────────────────────────────── 进度 / 加载指示器 ──────────────────────────────
///
/// M3 的等待时间规则：< 200ms 不显示指示器；200ms–5s 用 Loading indicator；
/// > 5s 用 Progress indicator（确定进度优先）。
///
/// 系统要求少动效（含读屏接管）时，下面三个指示器统一退化成**静态**形态：
/// 还在转的环 / 走的条本身就是大面积重复运动，前庭敏感的用户会被它晃到；
/// 保留一个静止的进度图形，既不丢「正在处理」的提示，也不再有运动。
/// （确定进度本来就是静态的，不受影响。）
const double _kStaticProgressValue = 0.75;

/// 页面级加载指示器的统一直径。
///
/// M3 loading indicator 允许 24–240dp；应用页面级加载沿用标准的 48dp，
/// 组件内部的小型等待可显式传更小尺寸。
const double kM3ePageLoadingIndicatorSize = 48;

/// MD3E Loading indicator：形状形变的循环动画，替代绝大多数
/// `CircularProgressIndicator`（不确定进度的中短等待）。
class M3eLoadingIndicator extends StatelessWidget {
  const M3eLoadingIndicator({
    super.key,
    this.size = kM3ePageLoadingIndicatorSize,
    this.color,
    this.semanticsLabel,
    this.semanticsValue,
  });

  /// 边长（M3 允许 24–240dp；应用页面级默认 48dp）。
  final double size;
  final Color? color;
  final String? semanticsLabel;
  final String? semanticsValue;

  @override
  Widget build(BuildContext context) {
    if (reduceMotionOf(context)) {
      final ring = core.M3ECircularProgressIndicator(
        value: _kStaticProgressValue,
        size: size,
        strokeWidth: size / 12,
        color: color,
      );
      if (semanticsLabel == null && semanticsValue == null) return ring;
      // M3ECircularProgressIndicator 本身没有语义参数，这里补一层
      return Semantics(
        label: semanticsLabel,
        value: semanticsValue,
        child: ring,
      );
    }
    return core.M3ELoadingIndicator(
      color: color,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      semanticsLabel: semanticsLabel,
      semanticsValue: semanticsValue,
    );
  }
}

// 注：原先的 M3eContainedLoadingIndicator 一直没人用（下拉刷新小球用的是
// m3e_core 自带的那个），迁移时直接删掉；需要时用 core 的
// M3EContainedLoadingIndicator 即可。

/// MD3E 线性进度条。[wavy] 为真时使用波浪形态——适合「时间长、想少一点
/// 静态感」的过程（例如文件传输），否则用标准平直形态。
class M3eLinearProgressIndicator extends StatelessWidget {
  const M3eLinearProgressIndicator({
    super.key,
    this.value,
    this.width = double.infinity,
    this.height,
    this.color,
    this.backgroundColor,
    this.wavy = false,
    this.waveSpeed,
  });

  /// 0.0–1.0 的确定进度；为空表示不确定进度。
  final double? value;
  final double width;

  /// 平直形态下是轨道粗细，波浪形态下是「容器高度」（波浪会抬高整体高度）。
  ///
  /// 留空时用 m3e_core 的默认值：平直 4dp、波浪容器 10dp。
  final double? height;

  final Color? color;
  final Color? backgroundColor;
  final bool wavy;

  /// 波浪滚动速度；为空时沿用 m3e_core 默认值，0 表示保留波形但停止滚动。
  final double? waveSpeed;

  @override
  Widget build(BuildContext context) {
    // 不确定进度在少动效下换成静止的 75% 进度
    final effectiveValue =
        value ?? (reduceMotionOf(context) ? _kStaticProgressValue : null);
    if (!wavy) {
      return core.M3ELinearProgressIndicator(
        value: effectiveValue,
        width: width,
        minHeight: height ?? 4,
        color: color,
        backgroundColor: backgroundColor,
      );
    }
    return core.M3ELinearWavyProgressIndicator(
      value: effectiveValue,
      width: width,
      // m3e_core 的默认容器高度：10dp（波浪会抬高整体高度）。
      height: height ?? 10,
      color: color,
      backgroundColor: backgroundColor,
      waveSpeed: waveSpeed ?? core.M3EProgressIndicatorDefaults.linearWaveSpeed,
    );
  }
}

/// MD3E 环形进度条（确定进度；不确定进度请用 [M3eLoadingIndicator]）。
class M3eCircularProgressIndicator extends StatelessWidget {
  const M3eCircularProgressIndicator({
    super.key,
    this.value,
    this.size = 48,
    this.strokeWidth = 4,
    this.color,
    this.backgroundColor,
  });

  final double? value;
  final double size;
  final double strokeWidth;
  final Color? color;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) => core.M3ECircularProgressIndicator(
    value: value ?? (reduceMotionOf(context) ? _kStaticProgressValue : null),
    size: size,
    strokeWidth: strokeWidth,
    color: color,
    backgroundColor: backgroundColor,
  );
}

/// ────────────────────────────── 按钮组 ──────────────────────────────

/// 给 m3e_core 按钮组补一层干净的读屏语义。
///
/// m3e_core 的 [core.M3EToggleButton] 在每个按钮外面套了一层
/// `Semantics(checked:)`，里面又是 Material 按钮自己的 `Semantics(button:)`：
/// 每个按钮因此会产出两个语义节点——先念「复选框」（只有选中态，没有名称和
/// 动作），滑一下才念「按钮」（有名称、能点击），两个焦点框完全重合。
/// TalkBack 要滑两次才能把「名称 + 状态 + 点击」凑齐。
///
/// 这里不动组件本身（布局、按下动效、focus-ring 间距都保持 m3e_core 原样）：
/// 把真实按钮组的语义整体排除（[ExcludeSemantics]），在上面盖一层几何一致的
/// 语义节点——一个按钮 = 一个节点（名称 + 选中态 + 点击）。覆盖层经
/// [_PointerTransparent] 不接触摸，触摸仍然走真实按钮。
///
/// 名称来源：传入和视觉同一份的 label 组件，放在
/// [Opacity]（透明且 `alwaysIncludeSemantics: true`）里——不绘制但保留语义，
/// 文字会合并进本节点。这样读屏名称和屏幕文字永远同源，不会两边各写一份。
///
/// 已知边界：极窄窗口时真实组内部横向滚动，覆盖层不复刻滚动位置——固定在
/// 起点，保证节点顺序、名称和未滚动时的几何（读屏按顺序遍历，滚动之后触摸
/// 探索的命中框才可能偏移）。键盘焦点引起的 focus-ring 间隙变化同理。
class _M3eButtonGroupSemantics extends StatelessWidget {
  const _M3eButtonGroupSemantics({
    required this.count,
    required this.width,
    required this.spacing,
    required this.labelAt,
    required this.checkedAt,
    required this.mutuallyExclusive,
    required this.enabledAt,
    required this.onTapAt,
  });

  /// 按钮数量。
  final int count;

  /// 每个按钮的宽度（与传给按钮组的一致）。
  final double width;

  /// 按钮之间的间距（连接式 2dp、标准组按调用方给的 spacing）。
  final double spacing;

  /// 每个按钮的读屏名称源（和视觉同一份组件）。
  final Widget Function(int index) labelAt;

  /// 每项的选中态；null 表示动作按钮（读屏不报选中状态）。
  final bool? Function(int index) checkedAt;

  /// 是否互斥组（单选）：与列表选择（M3ePickTile）一致，单选用
  /// checked + 互斥组表达 radio 语义。
  final bool mutuallyExclusive;

  /// 每项是否可点。
  final bool Function(int index) enabledAt;

  /// 每项的点击回调（可选）。
  final VoidCallback? Function(int index) onTapAt;

  @override
  Widget build(BuildContext context) {
    return _PointerTransparent(
      child: OverflowBox(
        // 内容允许超出（极窄窗口的真实组会滚动），固定从起始边排布。
        alignment: AlignmentDirectional.centerStart,
        maxWidth: double.infinity,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < count; i++) ...[
              if (i > 0) SizedBox(width: spacing),
              Semantics(
                container: true,
                button: true,
                enabled: enabledAt(i),
                checked: checkedAt(i),
                inMutuallyExclusiveGroup:
                    mutuallyExclusive && checkedAt(i) != null ? true : null,
                onTap: onTapAt(i),
                child: SizedBox(
                  width: width,
                  child: Opacity(
                    opacity: 0,
                    alwaysIncludeSemantics: true,
                    child: labelAt(i),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 覆盖层用：指针穿透、语义不动。
///
/// 不用 [IgnorePointer]：它默认把子树的用户动作从语义里一并屏蔽
/// （`isBlockingUserActions`，读屏能聚焦但双击无效），关闭该行为的
/// `ignoringSemantics: false` 已弃用；[AbsorbPointer] 同理。这里只重写
/// 命中测试，语义完全保留。
class _PointerTransparent extends SingleChildRenderObjectWidget {
  const _PointerTransparent({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPointerTransparent();
}

class _RenderPointerTransparent extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;
}

/// MD3E 连接式切换按钮组（Connected button group）：
/// 把 [M3EToggleButtonGroup] 的索引选择映射回业务值。
///
/// 按钮是否带图标由调用方决定（[iconOf] 传空即纯文字），沿用原来的图标设置。
///
/// 默认用 `tonal` 配色：这是应用里切换条的统一观感——比 `filled` 低调，
/// 不与页面里的主要操作抢焦点（要更强调时显式传 [M3EButtonStyle.filled]）。
///
/// 读屏语义由 [_M3eButtonGroupSemantics] 合成（一个按钮一个节点）；
/// 实现原因和边界见该组件说明。
class M3eConnectedButtonGroup<T> extends StatelessWidget {
  const M3eConnectedButtonGroup({
    super.key,
    required this.values,
    required this.selected,
    required this.onSelected,
    this.labelOf,
    this.semanticLabelOf,
    this.iconOf,
    this.checkedIconOf,
    this.size = core.M3EButtonSize.sm,
    this.expand = true,
    this.style = core.M3EButtonStyle.tonal,
    this.semanticLabel,
  }) : assert(
         labelOf != null || semanticLabelOf != null,
         '纯图标连接组必须提供 semanticLabelOf',
       );

  /// 每个按钮对应的业务值，顺序即显示顺序。
  final List<T> values;

  /// 当前选中的业务值（必须在 [values] 里）。
  final T selected;

  /// 选中项变化时回调；重复点已选中项不会触发。
  final ValueChanged<T> onSelected;

  /// 按钮文字。
  final Widget Function(T value)? labelOf;

  /// 读屏名称；纯图标按钮没有可见文字时必须提供。
  final String Function(T value)? semanticLabelOf;

  /// 按钮图标；为 null 时是纯文字按钮（与原实现保持一致）。
  final Widget Function(T value)? iconOf;

  /// 选中态图标（显示在文字前面，例如对勾）。给了它就不要再给 [iconOf]：
  /// M3E 开关按钮选中时换成另一个图标，未选中态没有图标。
  final Widget Function(T value)? checkedIconOf;

  /// 尺寸（sm=40dp、md=56dp）。默认 sm。
  final core.M3EButtonSize size;

  /// 是否让按钮等分整行宽度（整行切换条、弹窗里的一行选项）。
  final bool expand;

  /// 按钮配色。
  final core.M3EButtonStyle style;

  /// 整组的读屏名称。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = values.indexOf(selected);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 连接式按钮组在相邻按钮之间固定留 2dp 间隙（m3e_core 的
        // ButtonGroupTokens.kConnectedGap），等分时要把它一起减掉，
        // 否则整行会超出可用宽度。
        final count = values.length;
        final width = expand && constraints.maxWidth.isFinite && count > 0
            ? (constraints.maxWidth - 2.0 * (count - 1)) / count
            : null;
        final group = core.M3EToggleButtonGroup(
          type: core.M3EButtonGroupType.connected,
          shape: core.M3EButtonShape.round,
          size: size,
          style: style,
          overflow: core.M3EButtonGroupOverflow.none,
          semanticLabel: semanticLabel,
          selectedIndex: selectedIndex < 0 ? null : selectedIndex,
          onSelectedIndexChanged: (index) {
            // 单选段不接受「再点一次取消选中」：忽略 null 即可保持原选中项。
            if (index == null) return;
            onSelected(values[index]);
          },
          actions: [
            for (final value in values)
              core.M3EToggleButtonGroupAction(
                icon: iconOf?.call(value),
                checkedIcon: checkedIconOf?.call(value),
                label: labelOf?.call(value),
                width: width,
              ),
          ],
        );
        // width == null（expand: false 或宽度无界）时算不出每段几何，
        // 覆盖层无从对齐，保持原样不合成。
        if (count == 0 || width == null) return group;
        return Stack(
          children: [
            ExcludeSemantics(child: group),
            Positioned.fill(
              child: _M3eButtonGroupSemantics(
                count: count,
                width: width,
                // 连接式按钮组相邻间隙固定 2dp（ButtonGroupTokens.kConnectedGap）
                spacing: 2,
                labelAt: (index) {
                  final value = values[index];
                  final semanticLabel = semanticLabelOf?.call(value);
                  return semanticLabel == null
                      ? labelOf!(value)
                      : Text(semanticLabel);
                },
                checkedAt: (index) => index == selectedIndex,
                mutuallyExclusive: true,
                enabledAt: (_) => true,
                onTapAt: (index) => () {
                  // 与原回调一致：再点已选中项不触发（单选段不能取消）。
                  if (index == selectedIndex) return;
                  onSelected(values[index]);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// ──────────────────── 标准（spaced）图标按钮组 ────────────────────

/// MD3E 选择列表里的一行（单选 / 多选共用），用 `SegmentedList` 组成列表组。
///
/// **参考 M3 规范**：
/// - 选择控件用 **radio button（单选）/ checkbox（多选）**——M3 列表明确
///   要求单选配 radio、多选配 checkbox，让人一眼看出能不能多选；
/// - 选中态由 radio / checkbox 表示；只有弹窗里的列表组会额外给选中行
///   铺 `primaryContainer` 容器和 MD3E 的 16dp 外轮廓，文字与前导图标用
///   配对的 `onPrimaryContainer`。页面正文里的选项列表保持连接式分组外观；
/// - 语义上单选是 radio（`checked` + 互斥组），多选是 checkbox；控件自身
///   的语义排除掉，整行只有一个节点。
class M3ePickTile extends StatelessWidget {
  const M3ePickTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.leading,
    this.titleColor,
    this.subtitleColor,
    this.singleSelect = false,
    this.showSelector = true,
    this.enabled = true,
  }) : assert(showSelector || !selected, '纯操作行（showSelector: false）不该有选中态');

  /// 纯操作行（添加账号 / 退出登录）：不画选择控件、也没有选中态。
  const M3ePickTile.action({
    super.key,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.leading,
    this.titleColor,
    this.subtitleColor,
  }) : selected = false,
       singleSelect = false,
       enabled = true,
       showSelector = false;

  final String label;
  final String? subtitle;
  final Widget? leading;
  final Color? titleColor;
  final Color? subtitleColor;

  /// 是否选中。弹窗里的列表组会据此强调整行；页面正文只改变选择控件。
  final bool selected;

  final VoidCallback onTap;

  /// 单选列表（true）还是多选列表（false）：只影响读屏的语义角色。
  final bool singleSelect;

  /// 是否画选择控件（radio / checkbox）。
  final bool showSelector;

  /// 置灰：不可点、文字与选择控件都降不透明度，读屏报「已停用」。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final highlighted = selected && M3ePickHighlight.of(context);
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: singleSelect,
      enabled: enabled,
      child: ListTile(
        enabled: enabled,
        selected: highlighted,
        textColor: scheme.onSurface,
        iconColor: scheme.onSurfaceVariant,
        selectedColor: scheme.onPrimaryContainer,
        leading: leading,
        title: Text(
          label,
          style: titleColor == null ? null : TextStyle(color: titleColor),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle!,
                style: subtitleColor == null
                    ? null
                    : TextStyle(color: subtitleColor),
              ),
        trailing: showSelector ? _selector() : null,
        onTap: enabled ? onTap : null,
      ),
    );
  }

  /// 选择控件：单选 radio、多选 checkbox。
  ///
  /// 用 M3 给这两个控件定的颜色角色（选中 primary / 未选中 on surface
  /// variant）：列表组底色是 surface container，这两个角色在它上面对比足够。
  Widget _selector() {
    final Widget selector = singleSelect
        ? RadioGroup<bool>(
            groupValue: selected,
            onChanged: (_) => onTap(),
            child: const Radio<bool>(value: true),
          )
        : Checkbox(value: selected, onChanged: (_) => onTap());
    return ExcludeSemantics(
      // 置灰：控件不响应点击、整体降到 M3 disabled 的 38% 不透明度
      child: enabled
          ? selector
          : IgnorePointer(child: Opacity(opacity: 0.38, child: selector)),
    );
  }
}

/// 通知 [M3ePickTile] 是否启用整行选中高亮。
///
/// 只有弹窗里的列表组会开启：选中行铺 `primaryContainer` 并展开到 16dp
/// 四角。页面正文中的选项列表只由 radio / checkbox 表示选中，行底色与
/// 连接式分组圆角保持不变。
class M3ePickHighlight extends InheritedWidget {
  const M3ePickHighlight({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<M3ePickHighlight>()?.enabled ??
      false;

  @override
  bool updateShouldNotify(M3ePickHighlight oldWidget) =>
      enabled != oldWidget.enabled;
}

/// 普通页面正文统一的可见留白。
///
/// 页面容器负责左右和底部；首个内容块自己负责与顶栏之间的 16dp。
/// 列表组不再隐式叠加外边距，因此这里的数值就是用户看到的卡片或内容边缘。
const double kPageContentHorizontalPadding = 16;

/// 同一页面内相邻内容块的统一垂直间距。
const double kPageContentBlockGap = 16;

const EdgeInsets kM3eSectionPagePadding = EdgeInsets.fromLTRB(
  kPageContentHorizontalPadding,
  0,
  kPageContentHorizontalPadding,
  kPageContentHorizontalPadding,
);

/// 并排列表-详情布局右窗格的正文最大宽度。
///
/// 窗格较窄时仍由普通页面的 16dp 留白收缩内容；超过该宽度后内容居中，
/// 左右留白随窗格变宽而同步增加。
const double kListDetailPaneContentMaxWidth = 1000;

/// 居中正文的水平留白：至少 [minPadding]，内容超过 [maxWidth] 后继续扩张。
double centeredContentHorizontalPadding(
  double availableWidth, {
  double maxWidth = kListDetailPaneContentMaxWidth,
  double minPadding = kPageContentHorizontalPadding,
}) {
  if (!availableWidth.isFinite) return minPadding;
  return math.max(minPadding, (availableWidth - maxWidth) / 2);
}

/// 居中正文的可见宽度，与 [centeredContentHorizontalPadding] 使用同一规则。
double centeredContentWidth(
  double availableWidth, {
  double maxWidth = kListDetailPaneContentMaxWidth,
  double minPadding = kPageContentHorizontalPadding,
}) {
  if (!availableWidth.isFinite) return maxWidth;
  return math.min(maxWidth, math.max(0, availableWidth - minPadding * 2));
}

/// 设置类独立整页的最大阅读宽度。
///
/// 这是应用级阅读宽度决定，不是 M3 固定 token。小于该宽度的窗口自然铺满；
/// 更宽的窗口通过增加左右边距居中，不改变页面自身的 16dp 内容外边距。
const double kM3eReadingMaxWidth = 680;

/// 独立整页使用的受限宽 SliverPadding。
///
/// 大屏右窗格可通过 [maxWidth] 使用列表-详情的 1000dp 上限，
/// 左右仍从这里传入的页面 gutter 起算。
class M3eReadingSliverPadding extends StatelessWidget {
  const M3eReadingSliverPadding({
    super.key,
    required this.sliver,
    this.padding = kM3eSectionPagePadding,
    this.maxWidth = kM3eReadingMaxWidth,
  });

  final Widget sliver;
  final EdgeInsetsGeometry padding;

  /// 正文列最大宽度；默认使用应用级整页阅读宽度，嵌入窗格时可传更窄的值。
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final resolved = padding.resolve(Directionality.of(context));
        final extra = math.max(
          0.0,
          (constraints.crossAxisExtent - resolved.horizontal - maxWidth) / 2,
        );
        return SliverPadding(
          padding: resolved.copyWith(
            left: resolved.left + extra,
            right: resolved.right + extra,
          ),
          sliver: sliver,
        );
      },
    );
  }
}

/// 设置类页面里列表组上方的小标题（分组名）。
///
/// **参考 M3 规范**：分区标题用 `title` 角色（typography 的角色分配里
/// 「Category header」→ title），这里取 small 档（列表密度下够用）；
/// 字重用 **emphasized**（同尺寸、更重）强化层级（M3E：强调排版解决的是
/// 层级，不是装饰）；上下间距默认 16 / 8dp——都在 8dp 栅格上，标题离它下面
/// 这一组更近（分组原则）；左右默认与页面容器给出的列表外沿对齐。
///
/// **本应用的设计决定（非 M3 规范）**：颜色沿用既有的 primary
/// （M3 没给分区标题指定颜色角色）。
class M3eSectionHeader extends StatelessWidget {
  const M3eSectionHeader(
    this.title, {
    super.key,
    this.horizontalInset = 0,
    this.topPadding = 16,
  });

  final String title;

  /// 左右缩进：默认与页面容器给出的列表组外沿对齐。
  final double horizontalInset;

  /// 上方留白。由页面容器统一承担顶部 gutter 时传 0，避免再次叠加。
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalInset,
        topPadding,
        horizontalInset,
        8,
      ),
      child: Text(
        title,
        style: context.m3eEmphasizedTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

/// MD3E 开关行（放进列表组里用）：整行可点，尾部标准 Switch。
///
/// **参考 M3 规范**：开关型设置保持 switch 控件本身（不用 radio / checkbox
/// ——那两个是「从一组里选」的控件）；行不随开关状态变底色，状态由控件表示。
/// 语义与 `SwitchListTile` 一致：合并成一个节点，读作
/// 「启用提取码，开关，已开启」。
class M3eSwitchTile extends StatelessWidget {
  const M3eSwitchTile({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
  });

  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: ListTile(
        enabled: enabled,
        title: Text(label),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: Switch(value: value, onChanged: enabled ? onChanged : null),
        onTap: enabled && onChanged != null ? () => onChanged!(!value) : null,
      ),
    );
  }
}

/// 标准图标按钮组的默认按钮间距。
const double kM3EIconButtonSpacing = 6;

/// 标准图标按钮组里单个按钮的宽度：按可用宽度均分，夹在 [minWidth] 与
/// [maxWidth] 之间。
///
/// 调用方要算按钮几何时（例如把弹出菜单对准被点的那一段）用同一个函数，
/// 保证和组件内部算出来的宽度一致。
double m3eIconButtonWidth(
  double available,
  int count, {
  double spacing = kM3EIconButtonSpacing,
  double minWidth = 48,
  double maxWidth = 80,
}) {
  assert(count > 0);
  return ((available - spacing * (count - 1)) / count)
      .clamp(minWidth, maxWidth)
      .toDouble();
}

/// [M3EIconButtonGroup] 里的一个纯图标按钮。
class M3EIconAction<T> {
  const M3EIconAction({
    required this.value,
    required this.icon,
    required this.checkedIcon,
    required this.tooltip,
    this.checked = false,
    this.isToggle = false,
    this.enabled = true,
    this.iconWidget,
    this.checkedIconWidget,
  });

  /// 业务值，点击时回传给组的回调。
  final T value;

  /// 未选中时的图标（通常用 outlined 线框版）。
  final IconData icon;

  /// 选中时的图标（通常用实心版）。
  final IconData checkedIcon;

  /// 图标按钮没有可见文字，tooltip 同时充当读屏名称。
  final String tooltip;

  /// 当前是否选中；只对开关型按钮有意义，由调用方持有。
  final bool checked;

  /// 是否开关型按钮：点一下切换选中态并走 [M3EIconButtonGroup.onToggled]；
  /// 否则是普通动作按钮，点一下走 [M3EIconButtonGroup.onPressed]。
  final bool isToggle;

  /// 是否可以点。选中态还没加载出来时（例如收藏态要等一次请求）先置灰，
  /// 免得状态未知时点出错误的结果。
  final bool enabled;

  /// 图标位的自定义控件（例如下载进度环）；给了就用它取代 [icon]。
  final Widget? iconWidget;

  /// 选中态图标位的自定义控件；给了就用它取代 [checkedIcon]。
  final Widget? checkedIconWidget;
}

/// MD3E 标准按钮组（standard / spaced）：一行纯图标按钮。
///
/// 与 [M3eConnectedButtonGroup]（连接式，用于单选切换）不同，标准组按 M3
/// 规范在按钮之间留间距、不改变相邻按钮宽度，可以混放动作按钮和开关按钮，
/// 适合「属性弹窗里一排常用操作」这种场景。
///
/// 宽度：每段按可用宽度均分，上限 [maxWidth]（默认 80dp）、下限 [minWidth]
/// （默认 48dp，M3 要求组里每个按钮都有 48dp 触控目标）。一行放不下时交给组
/// 自己横向滚动——按钮组不换行（M3）。
///
/// 读屏语义由 [_M3eButtonGroupSemantics] 合成（一个按钮一个节点）；
/// 实现原因和边界见该组件说明。
class M3EIconButtonGroup<T> extends StatelessWidget {
  const M3EIconButtonGroup({
    super.key,
    required this.items,
    this.onPressed,
    this.onToggled,
    this.size = core.M3EButtonSize.md,
    this.style = core.M3EButtonStyle.tonal,
    this.spacing = 6,
    this.maxWidth = 80,
    this.minWidth = 48,
    this.semanticLabel,
  });

  /// 从左到右的按钮项。
  final List<M3EIconAction<T>> items;

  /// 普通动作按钮的点击回调。
  final ValueChanged<T>? onPressed;

  /// 开关型按钮的切换回调，第二个参数是切换后的选中态。
  final void Function(T value, bool checked)? onToggled;

  /// 按钮尺寸：默认 md（56dp 高）。
  final core.M3EButtonSize size;

  /// 配色。M3 规定按钮组用 filled / tonal / outlined / elevated，
  /// 不要用 standard 图标按钮或文字按钮（它们没有容器）；默认 tonal。
  final core.M3EButtonStyle style;

  /// 按钮之间的间距。
  final double spacing;

  /// 单个按钮的最大宽度。
  final double maxWidth;

  /// 单个按钮的最小宽度（触控目标下限）。
  final double minWidth;

  /// 整组的读屏名称。
  final String? semanticLabel;

  Set<int> get _checkedIndices => <int>{
    for (int i = 0; i < items.length; i++)
      if (items[i].checked) i,
  };

  void _handleSelectionChanged(Set<int> next) {
    final current = _checkedIndices;
    for (int i = 0; i < items.length; i++) {
      if (next.contains(i) == current.contains(i)) continue;
      final item = items[i];
      // 置灰的按钮不回调（组内按钮自己也点不动，这里再挡一层）
      if (!item.enabled) return;
      if (item.isToggle) {
        onToggled?.call(item.value, next.contains(i));
      } else {
        // 动作按钮：组是受控的，这里不回写 selectedIndices，
        // 按钮点完仍然保持未选中（只是普通点击）。
        onPressed?.call(item.value);
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int count = items.length;
        if (count == 0) return const SizedBox.shrink();
        final double gap = spacing * (count - 1);
        final double available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : maxWidth * count + gap;
        final double width = m3eIconButtonWidth(
          available,
          count,
          spacing: spacing,
          minWidth: minWidth,
          maxWidth: maxWidth,
        );
        // 窄窗口一行放不下时不换行，交给组横向滚动
        final bool scroll = width * count + gap > available + 0.5;
        final group = core.M3EToggleButtonGroup(
          type: core.M3EButtonGroupType.standard,
          shape: core.M3EButtonShape.round,
          size: size,
          style: style,
          spacing: spacing,
          overflow: scroll
              ? core.M3EButtonGroupOverflow.scroll
              : core.M3EButtonGroupOverflow.none,
          semanticLabel: semanticLabel,
          selectedIndices: _checkedIndices,
          onSelectedIndicesChanged: _handleSelectionChanged,
          actions: [
            for (final item in items)
              core.M3EToggleButtonGroupAction(
                icon: item.iconWidget ?? Icon(item.icon),
                // Material Symbols 是可变字体：选中态默认切到 FILL=1 的实心版，
                // 否则「已收藏 / 已设密码」这类开关图标和未选中长得一模一样。
                checkedIcon:
                    item.checkedIconWidget ?? Icon(item.checkedIcon, fill: 1),
                tooltip: item.tooltip,
                semanticLabel: item.tooltip,
                width: width,
                enabled: item.enabled,
              ),
          ],
        );
        return Stack(
          children: [
            ExcludeSemantics(child: group),
            Positioned.fill(
              child: _M3eButtonGroupSemantics(
                count: count,
                width: width,
                spacing: spacing,
                // 图标按钮没有可见文字，tooltip 就是读屏名称
                //（与组内传给按钮的 semanticLabel 同一来源）。
                labelAt: (index) => Text(items[index].tooltip),
                checkedAt: (index) =>
                    items[index].isToggle ? items[index].checked : null,
                // 动作按钮与开关按钮混排：开关各自独立，不构成互斥组。
                mutuallyExclusive: false,
                enabledAt: (index) => items[index].enabled,
                onTapAt: (index) {
                  final item = items[index];
                  if (!item.enabled) return null;
                  // 与 _handleSelectionChanged 同一语义：开关报切换后的状态，
                  // 动作按钮只回调。
                  return () {
                    if (item.isToggle) {
                      onToggled?.call(item.value, !item.checked);
                    } else {
                      onPressed?.call(item.value);
                    }
                  };
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// ──────────────────── 列表行尾的标准图标按钮 ────────────────────

/// 给可交互表面统一加 M3E 按压弹簧。
///
/// [builder] 必须把 [onHighlightChanged] 接到自己的 [InkWell]，并用
/// [scaleChild] 只包可缩放的内容：
/// - 按下时内容缩到 [pressedScale]；
/// - 松开或手势取消时弹回 1；
/// - 长按被识别时 InkWell 结束高亮，表面同步回位；
/// - 系统要求少动效或“全局动画”关闭时直接跳变。
///
/// [scaleChild] 不能包住 [InkWell]、Material 或卡片容器。让波纹和卡片保持
/// 原始边界，才能铺满整张卡片；缩放只作用于图标、文字等内容层。
///
/// 缩放属于 spatial motion，默认使用 M3E 的 expressive fast spatial 弹簧。
/// 0.98 是应用自己的轻量反馈值，不是 M3 固定 token。
typedef M3ePressMotionBuilder = Widget Function(
  BuildContext context,
  ValueChanged<bool> onHighlightChanged,
  Widget Function(Widget child) scaleChild,
);

class M3ePressMotion extends StatefulWidget {
  const M3ePressMotion({
    super.key,
    required this.builder,
    this.pressedMotion = core.M3EMotion.expressiveSpatialFast,
    this.pressedScale = 0.98,
    this.alignment = Alignment.center,
  }) : assert(pressedScale > 0 && pressedScale <= 1);

  final M3ePressMotionBuilder builder;
  final core.M3EMotion pressedMotion;
  final double pressedScale;
  final AlignmentGeometry alignment;

  @override
  State<M3ePressMotion> createState() => _M3ePressMotionState();
}

class _M3ePressMotionState extends State<M3ePressMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController.unbounded(
    vsync: this,
  );
  bool _pressed = false;

  void _setPressed(bool pressed) {
    if (!mounted) return;
    _pressed = pressed;
    final target = pressed ? 1.0 : 0.0;
    final reduced = reduceMotionOf(context);
    if (reduced) {
      _controller.stop();
      _controller.value = target;
      return;
    }
    final motion = widget.pressedMotion;
    _controller.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: motion.stiffness,
          ratio: motion.damping,
        ),
        _controller.value,
        target,
        _controller.velocity,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!reduceMotionOf(context) || _controller.isAnimating == false) return;
    _controller.stop();
    _controller.value = _pressed ? 1 : 0;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _scaleChild(Widget child) {
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, child) {
        final scale = 1 + (widget.pressedScale - 1) * _controller.value;
        return Transform.scale(
          scale: scale,
          alignment: widget.alignment,
          transformHitTests: false,
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _setPressed, _scaleChild);
  }
}

/// 列表条目选中时使用的勾选标记。
///
/// 普通图标与勾选图标做交叉过渡：
/// - 缩放使用 [selectedMotion] 的 spatial 弹簧；
/// - 透明度使用 [effectsMotion] 的 effects 弹簧，不产生回弹；
/// - 少动效时两个控制器直接跳到目标值。
class M3eSelectionIcon extends StatefulWidget {
  const M3eSelectionIcon({
    super.key,
    required this.selected,
    required this.icon,
    required this.selectedIcon,
    required this.size,
    required this.color,
    required this.selectedColor,
    this.fill,
    this.selectedFill,
    this.selectedMotion = core.M3EMotion.expressiveSpatialFast,
    this.effectsMotion = core.M3EMotion.expressiveEffectsFast,
  });

  final bool selected;
  final IconData icon;
  final IconData selectedIcon;
  final double size;
  final Color color;
  final Color selectedColor;
  final double? fill;
  final double? selectedFill;
  final core.M3EMotion selectedMotion;
  final core.M3EMotion effectsMotion;

  @override
  State<M3eSelectionIcon> createState() => _M3eSelectionIconState();
}

class _M3eSelectionIconState extends State<M3eSelectionIcon>
    with TickerProviderStateMixin {
  late final AnimationController _spatial = AnimationController.unbounded(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );
  late final AnimationController _effects = AnimationController.unbounded(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );

  @override
  void didUpdateWidget(covariant M3eSelectionIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      _animate(widget.selected);
    }
  }

  void _animate(bool selected) {
    if (!mounted) return;
    if (reduceMotionOf(context)) {
      _snap(selected);
      return;
    }
    _animateController(_spatial, widget.selectedMotion, selected ? 1 : 0);
    _animateController(_effects, widget.effectsMotion, selected ? 1 : 0);
  }

  void _animateController(
    AnimationController controller,
    core.M3EMotion motion,
    double target,
  ) {
    controller.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: motion.stiffness,
          ratio: motion.damping,
        ),
        controller.value,
        target,
        controller.velocity,
      ),
    );
  }

  void _snap(bool selected) {
    final target = selected ? 1.0 : 0.0;
    _spatial.stop();
    _effects.stop();
    _spatial.value = target;
    _effects.value = target;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotionOf(context) &&
        (_spatial.isAnimating || _effects.isAnimating)) {
      _snap(widget.selected);
    }
  }

  @override
  void dispose() {
    _spatial.dispose();
    _effects.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([_spatial, _effects]),
          builder: (context, _) {
            final progress = _effects.value.clamp(0.0, 1.0).toDouble();
            final spatial = _spatial.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (progress < 0.999)
                  Center(
                    child: Opacity(
                      opacity: 1 - progress,
                      child: Transform.scale(
                        scale: 1 - 0.18 * spatial,
                        child: Icon(
                          widget.icon,
                          size: widget.size,
                          color: widget.color,
                          fill: widget.fill,
                        ),
                      ),
                    ),
                  ),
                if (progress > 0.001)
                  Center(
                    child: Opacity(
                      opacity: progress,
                      child: Transform.scale(
                        scale: 0.82 + 0.18 * spatial,
                        child: Icon(
                          widget.selectedIcon,
                          size: widget.size,
                          color: widget.selectedColor,
                          fill: widget.selectedFill,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// MD3E 按钮的形状过渡：进度 0 → 1（静止形状 → 目标形状）。
///
/// 形状类动效属于 spatial：用 expressive fast spatial 弹簧（和 M3E 图标
/// 按钮的按下形变同一套）；系统要求少动效时直接跳到终值。
///
/// 按下形变、选中形变各拿一个实例：插值时先按 [value] 算出当前静止形状，
/// 再叠按下那层——M3E 规定圆、方按钮的按下形状是同一个。
class M3eShapeMorph {
  M3eShapeMorph({required TickerProvider vsync, bool morphed = false})
    : controller = AnimationController.unbounded(
        vsync: vsync,
        value: morphed ? 1 : 0,
      );

  /// 状态变化进度（[AnimatedBuilder] 监听它重画形状）。
  final AnimationController controller;

  /// 0 = 静止形状，1 = 目标形状。
  double get value => controller.value.clamp(0.0, 1.0);

  void setMorphed(BuildContext context, bool morphed) {
    final double target = morphed ? 1 : 0;
    if (reduceMotionOf(context)) {
      controller.value = target;
      return;
    }
    final motion = core.M3EMotion.expressiveSpatialFast;
    controller.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: motion.stiffness,
          ratio: motion.damping,
        ),
        controller.value,
        target,
        controller.velocity,
      ),
    );
  }

  void dispose() => controller.dispose();
}

/// 按 [t]（0..1）在圆角 [from] → [to] 之间插值。
double m3eLerpRadius(double from, double to, double t) =>
    from + (to - from) * t.clamp(0.0, 1.0);

/// MD3E 标准（standard）图标按钮：列表行尾的 ⋯ / ✕、分区标题的展开 ⌄
/// 这类低强调操作统一用它。
///
/// 参数（M3E 图标按钮规格）：
/// - 尺寸 Small（默认档）：40dp 容器 + 24dp 图标，触控目标 48dp
///   （M3E 要求 ≥48dp，嵌套在列表项里也一样，且不要用密度压缩）；
/// - 形态：静止 = 圆（CornerFull）；[selected] 为真时换成方形档 12dp
///   ——M3E 开关型图标按钮「未选中圆 → 选中方」；按下统一 8dp（S 档）；
/// - 配色 standard：图标用 on surface variant，容器静止时不可见，只有状态层
///   （悬停 8%、聚焦 / 按下 10%）；需要可见容器时传 [containerColor]。
///
/// 按下 / 选中都是形状动画，用 expressive fast spatial 弹簧；系统要求少动效
/// 时直接跳到终值。
class M3eIconButton extends StatefulWidget {
  const M3eIconButton({
    super.key,
    this.icon,
    this.iconBuilder,
    required this.tooltip,
    this.onPressed,
    this.selected = false,
    this.containerColor,
    this.iconColor,
    this.borderSide = BorderSide.none,
    this.enablePressedMorph = true,
  }) : assert(icon != null || iconBuilder != null, 'icon 和 iconBuilder 至少给一个');

  /// 默认图标；用 [iconBuilder] 自定义时可以不传。
  final IconData? icon;

  /// 自定义图标：拿到按钮算好的颜色（含禁用态透明度）。用于需要额外动画的
  /// 图标，例如展开 / 收起的 ⌄（转 90°）。
  final Widget Function(BuildContext context, Color color)? iconBuilder;

  /// 悬停 / 长按提示，同时充当读屏名称（描述动作，不是图标名）。
  final String tooltip;

  /// null = 禁用：图标 38% 透明度，不响应点击。
  final VoidCallback? onPressed;

  /// 开关型按钮的选中态：静止形状从圆变方（M3E toggle icon button）。
  final bool selected;

  /// 容器底色；null = standard 风格（静止时容器不可见，只有状态层）。
  final Color? containerColor;

  /// 图标颜色；null = on surface variant（standard 风格）。给了可见容器时
  /// 一般传与容器配对 on 色（例如 secondaryContainer → onSecondaryContainer）。
  final Color? iconColor;

  /// 容器描边；默认无边框。描边跟随容器一起参与按下 / 选中形变。
  final BorderSide borderSide;

  /// 按下时是否执行 M3E“圆 → 8dp 方角”形状形变。
  ///
  /// 胶囊内按钮需要保持圆形波纹时关闭；其他标准图标按钮保持默认开启。
  final bool enablePressedMorph;

  @override
  State<M3eIconButton> createState() => _M3eIconButtonState();
}

class _M3eIconButtonState extends State<M3eIconButton>
    with TickerProviderStateMixin {
  /// Small 尺寸：40dp 容器 / 24dp 图标；触控目标 ≥48dp。
  static const double _container = 40;
  static const double _icon = 24;
  static const double _target = 48;

  /// 静止：圆 = CornerFull（半径取容器一半）；选中：方形档 12dp；
  /// 按下：两种形状统一 8dp（M3E 图标按钮尺寸表，S 档）。
  static const double _circleRadius = _container / 2;
  static const double _squareRadius = 12;
  static const double _pressedRadius = 8;

  /// 按下形变（0 = 静止，1 = 按下）与选中形变（0 = 圆，1 = 方）。
  late final M3eShapeMorph _press = M3eShapeMorph(vsync: this);
  late final M3eShapeMorph _selection = M3eShapeMorph(
    vsync: this,
    morphed: widget.selected,
  );
  late final Listenable _repaint = Listenable.merge([
    _press.controller,
    _selection.controller,
  ]);

  @override
  void didUpdateWidget(covariant M3eIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enablePressedMorph) {
      _press.controller.value = 0;
    }
    if (widget.selected != oldWidget.selected) {
      _selection.setMorphed(context, widget.selected);
    }
  }

  @override
  void dispose() {
    _press.dispose();
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    final iconColor = (widget.iconColor ?? scheme.onSurfaceVariant).withValues(
      alpha: enabled ? 1 : 0.38,
    );
    // 有可见容器时，禁用态容器也压暗（M3：禁用容器用 on surface 12%）
    final containerColor = widget.containerColor == null
        ? null
        : enabled
        ? widget.containerColor
        : scheme.onSurface.withValues(alpha: 0.12);
    final layer = scheme.onSurfaceVariant;
    return Semantics(
      label: widget.tooltip,
      button: true,
      enabled: enabled,
      onTap: widget.onPressed,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.tooltip,
        child: SizedBox.square(
          dimension: _target,
          child: Center(
            child: AnimatedBuilder(
              animation: _repaint,
              builder: (BuildContext context, _) {
                // 先算当前静止形状（圆 ↔ 方），再叠按下那层
                final double rest = m3eLerpRadius(
                  _circleRadius,
                  _squareRadius,
                  _selection.value,
                );
                final shape = RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    m3eLerpRadius(
                      rest,
                      _pressedRadius,
                      widget.enablePressedMorph ? _press.value : 0,
                    ),
                  ),
                  side: widget.borderSide,
                );
                return Material(
                  color: containerColor ?? Colors.transparent,
                  shape: shape,
                  clipBehavior: Clip.antiAlias,
                  child: InkResponse(
                    onTap: widget.onPressed,
                    onHighlightChanged: widget.enablePressedMorph
                        ? (pressed) => _press.setMorphed(context, pressed)
                        : null,
                    containedInkWell: true,
                    customBorder: shape,
                    hoverColor: layer.withValues(alpha: 0.08),
                    focusColor: layer.withValues(alpha: 0.1),
                    highlightColor: layer.withValues(alpha: 0.1),
                    splashColor: layer.withValues(alpha: 0.1),
                    child: SizedBox.square(
                      dimension: _container,
                      child: Center(
                        child:
                            widget.iconBuilder?.call(context, iconColor) ??
                            Icon(widget.icon!, size: _icon, color: iconColor),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// MD3E 文本按钮（Small 档，square 形态）：引导页的主要 / 次要操作统一使用它。
///
/// 尺寸与 [M3eIconButton] 同为 Small 档：40dp 可视容器 + 48dp 触控目标；
/// 形态统一使用 M3E square 档：
/// - 静止 = 方形圆角 12dp；
/// - 按下形变到 8dp 圆角，松开弹回 12dp；
/// - 形状动效用 expressive fast spatial 弹簧，系统要求少动效时直接跳变。
///
/// 配色按 [style] 取 M3E 按钮角色（filled / tonal / elevated / outlined /
/// text），禁用态统一压暗。默认宽度跟随父约束，通常铺满所在的按钮区域；
/// [expand] 为 false 时按文案与 [contentPadding] 收宽，并保证不小于
/// [minimumWidth]。
class M3eButton extends StatefulWidget {
  const M3eButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.style = core.M3EButtonStyle.filled,
    this.expand = true,
    this.minimumWidth = 0,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
  }) : assert(minimumWidth >= 0);

  /// 按钮文案；同时作为读屏名称。
  final String label;

  /// null = 禁用：不响应点击，按 M3E 禁用态压暗。
  final VoidCallback? onPressed;

  /// 配色与强调层级。
  final core.M3EButtonStyle style;

  /// 是否撑满父约束；为 false 时按钮宽度随文案变化。
  final bool expand;

  /// 按内容收宽时的最小可视宽度；[expand] 为 true 时不生效。
  final double minimumWidth;

  /// 文案与按钮可视边缘之间的留白。
  final EdgeInsetsGeometry contentPadding;

  @override
  State<M3eButton> createState() => _M3eButtonState();
}

class _M3eButtonState extends State<M3eButton> with TickerProviderStateMixin {
  /// Small 档：40dp 可视容器，触控目标补到 48dp（M3E 要求 ≥48dp）。
  static const double _containerHeight = 40;
  static const double _targetHeight = 48;

  /// 静止：方形档 12dp；按下：8dp（M3E 按钮尺寸表，S 档）。
  static const double _restingRadius = 12;
  static const double _pressedRadius = 8;

  /// 按下形变（0 = 静止方形，1 = 按下方形）。
  late final M3eShapeMorph _press = M3eShapeMorph(vsync: this);

  @override
  void didUpdateWidget(covariant M3eButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null) {
      _press.controller.value = 0;
    }
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    final palette = _paletteFor(scheme, enabled);
    final Widget button = AnimatedBuilder(
      animation: _press.controller,
      builder: (BuildContext context, _) {
        final shape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            m3eLerpRadius(_restingRadius, _pressedRadius, _press.value),
          ),
          side: palette.border ?? BorderSide.none,
        );
        return Material(
          color: palette.background,
          elevation: palette.elevation,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? widget.onPressed : null,
            onHighlightChanged: enabled
                ? (pressed) => _press.setMorphed(context, pressed)
                : null,
            excludeFromSemantics: true,
            customBorder: shape,
            hoverColor: palette.foreground.withValues(alpha: 0.08),
            focusColor: palette.foreground.withValues(alpha: 0.10),
            highlightColor: palette.foreground.withValues(alpha: 0.10),
            splashColor: palette.foreground.withValues(alpha: 0.10),
            child: SizedBox(
              height: _containerHeight,
              child: Center(
                child: Padding(
                  padding: widget.contentPadding,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: context.m3eEmphasizedTheme.labelLarge?.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return Semantics(
      label: widget.label,
      button: true,
      enabled: enabled,
      onTap: enabled ? widget.onPressed : null,
      excludeSemantics: true,
      child: SizedBox(
        height: _targetHeight,
        child: widget.expand
            ? Center(child: button)
            : Center(
                widthFactor: 1,
                child: IntrinsicWidth(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: widget.minimumWidth),
                    child: button,
                  ),
                ),
              ),
      ),
    );
  }

  _M3eButtonPalette _paletteFor(ColorScheme scheme, bool enabled) {
    final disabledForeground = scheme.onSurface.withValues(alpha: 0.38);
    final disabledBackground = scheme.onSurface.withValues(alpha: 0.12);
    if (!enabled) {
      final transparent =
          widget.style == core.M3EButtonStyle.outlined ||
          widget.style == core.M3EButtonStyle.text;
      return _M3eButtonPalette(
        background: transparent ? Colors.transparent : disabledBackground,
        foreground: disabledForeground,
        border: widget.style == core.M3EButtonStyle.outlined
            ? BorderSide(color: disabledBackground, width: 1)
            : null,
      );
    }
    return switch (widget.style) {
      core.M3EButtonStyle.filled => _M3eButtonPalette(
        background: scheme.primary,
        foreground: scheme.onPrimary,
      ),
      core.M3EButtonStyle.tonal => _M3eButtonPalette(
        background: scheme.secondaryContainer,
        foreground: scheme.onSecondaryContainer,
      ),
      core.M3EButtonStyle.elevated => _M3eButtonPalette(
        background: scheme.surfaceContainerLow,
        foreground: scheme.primary,
        elevation: 1,
      ),
      core.M3EButtonStyle.outlined => _M3eButtonPalette(
        background: Colors.transparent,
        foreground: scheme.primary,
        border: BorderSide(color: scheme.outline, width: 1),
      ),
      core.M3EButtonStyle.text => _M3eButtonPalette(
        background: Colors.transparent,
        foreground: scheme.primary,
      ),
    };
  }
}

class _M3eButtonPalette {
  const _M3eButtonPalette({
    required this.background,
    required this.foreground,
    this.border,
    this.elevation = 0,
  });

  final Color background;
  final Color foreground;
  final BorderSide? border;
  final double elevation;
}

/// ────────────────────────────── 弹出菜单 ──────────────────────────────

/// [showM3eMenu] 里的一项：可选图标 + 文案 + 选中后返回的值。
class M3eMenuItem<T> {
  const M3eMenuItem({
    required this.value,
    required this.label,
    required this.icon,
    this.iconFill = 0,
    this.enabled = true,
    this.selectionRole = M3eMenuSelectionRole.action,
  });

  /// 选中这一项时 [showM3eMenu] 返回的值。
  final T value;

  /// 菜单文案。
  final String label;

  /// 行首图标；为 null 时不显示图标，也不占据行首图标位。
  final IconData? icon;

  /// 行首图标的 FILL 轴（0 = 描边、1 = 实心）。
  ///
  /// Material Symbols 只有一套字形，实心 / 描边靠这条可变字体轴切：例如
  /// 「已收藏」用实心星、「收藏」用描边星。不支持的图标字体上无效果。
  final double iconFill;

  /// 是否可用：置灰的项仍显示（M3 规范：不可用的操作置灰而不是删掉），
  /// 但点不动。
  final bool enabled;

  /// 混合选择菜单里的选项角色；动作菜单和纯单选 / 纯多选菜单会忽略它。
  final M3eMenuSelectionRole selectionRole;
}

/// 菜单里的一个视觉分组。
///
/// 多个分组在大屏菜单里始终用 divider 分隔；Compact 底部面板则为每个分组
/// 绘制一个独立的弹窗列表组。
class M3eMenuSection<T> {
  const M3eMenuSection({required this.items});

  final List<M3eMenuItem<T>> items;
}

/// 锚定菜单的选项选择方式。
enum M3eMenuSelectionMode { single, multiple, mixed }

/// 混合选择菜单里的选项角色。
enum M3eMenuSelectionRole { action, radio, checkbox }

/// 混合选择菜单的当前状态。
class M3eMenuChoice<T> {
  const M3eMenuChoice({required this.radioValue, required this.checkedValues});

  final T? radioValue;
  final Set<T> checkedValues;
}

List<M3eMenuSection<T>> _resolveM3eMenuSections<T>({
  List<M3eMenuItem<T>>? items,
  List<M3eMenuSection<T>>? sections,
}) {
  if ((items != null) == (sections != null)) {
    throw ArgumentError('items 和 sections 必须且只能提供一个');
  }
  final List<M3eMenuSection<T>> resolved;
  if (items != null) {
    resolved = <M3eMenuSection<T>>[M3eMenuSection(items: items)];
  } else {
    resolved = sections!;
  }
  if (resolved.isEmpty || resolved.any((section) => section.items.isEmpty)) {
    throw ArgumentError('菜单至少需要一个非空分组');
  }
  return resolved;
}

/// 贴在被点控件下方弹出的 MD3E 菜单。
///
/// [anchor] 是被点控件的全局矩形：菜单贴它下方弹出（[items] 或 [sections]
/// 的顺序即显示顺序），
/// 默认左缘对齐；[alignEnd] 为真时右缘对齐——贴右侧的 ⋯ 按钮用这个，菜单不会
/// 被屏幕右上角夹歪。鼠标右键传入 [pointerPosition] 时，菜单改为从该全局坐标
/// 弹出，并忽略 [alignEnd]；上下 / 左右空间不够时自动翻到鼠标另一侧。
/// 选中返回那一项的 [M3eMenuItem.value]，点别处 / 按返回收起返回 null。
///
/// [requestFocus] 默认为真；文本右键菜单传 false 以保留文本框已有焦点，避免
/// 失焦隐藏选区高亮，并在菜单关闭重新获焦时触发桌面的聚焦全选。
///
/// 观感跟主题走：容器 surfaceContainerLow、16dp 圆角、项高 48dp、图标 24dp，
/// 颜色由 ambient `ColorScheme` 推出，所以深浅色切换跟着变。
///
/// 实现说明：没有继续用 material_3_expressive 的 `M3EMenu`——它一旦要滚动，就会
/// 把所有项并成**一张卡片**塞进 `ListView`：卡片跟着内容一起滚，圆角和阴影被视口
/// 裁掉；滚动条也是包里硬编码的常显 `RawScrollbar`（和应用里的 FastScrollbar 不是
/// 一套）。这里自绘弹层：卡片固定，超出高度只让里面的项目滚动，滚动条沿用应用同款
/// （6dp 圆角滑块、无轨道、滚动时出现）。
Future<T?> showM3eMenu<T>({
  required BuildContext context,
  required Rect anchor,
  Offset? pointerPosition,
  List<M3eMenuItem<T>>? items,
  List<M3eMenuSection<T>>? sections,
  bool alignEnd = false,
  Listenable? closeOn,
  bool Function()? closeWhen,
  bool requestFocus = true,
}) {
  final resolvedSections = _resolveM3eMenuSections(
    items: items,
    sections: sections,
  );
  // 少动效在这里就定下来：路由的时长是 getter，拿不到 context
  final bool reduceMotion = reduceMotionOf(context);
  // 读屏进入菜单路由时读的是 barrierLabel：用 Material 本地化的
  // 「弹出菜单」，别用写死的英文（TalkBack 会读成 "Popup menu"）
  final String barrierLabel = MaterialLocalizations.of(context).popupMenuLabel;
  return Navigator.of(context, rootNavigator: true).push<T>(
    _M3eMenuRoute<T, T>(
      anchor: anchor,
      pointerPosition: pointerPosition,
      sections: resolvedSections,
      alignEnd: alignEnd,
      reduceMotion: reduceMotion,
      requestFocus: requestFocus,
      barrierLabel: barrierLabel,
      closeOn: closeOn,
      closeWhen: closeWhen,
      onActivate: (NavigatorState navigator, T value) {
        navigator.pop(value);
      },
    ),
  );
}

/// [TextField] 与 [SelectableText] 的桌面右键菜单构建器。
///
/// 桌面平台把系统给出的剪切、复制、粘贴、全选等操作项映射到 [showM3eMenu]，
/// 标签继续使用 Flutter 的本地化文案，可用状态与平台原有的判断保持一致。
/// 移动端以及不支持的平台保持 Flutter 默认菜单；iOS 文本框仍走系统菜单。
Widget m3eEditableTextContextMenuBuilder(
  BuildContext context,
  EditableTextState editableTextState,
) {
  if (!_usesM3eTextContextMenu) {
    if (SystemContextMenu.isSupportedByField(editableTextState)) {
      return SystemContextMenu.editableText(
        editableTextState: editableTextState,
      );
    }
    return AdaptiveTextSelectionToolbar.editableText(
      editableTextState: editableTextState,
    );
  }
  final RenderEditable renderEditable = editableTextState.renderEditable;
  return _M3eTextContextMenuLauncher(
    items: editableTextState.contextMenuButtonItems,
    anchor: renderEditable.localToGlobal(Offset.zero) & renderEditable.size,
    // contextMenuAnchors 与本应用菜单都使用全局坐标，右键时为鼠标位置。
    pointerPosition: editableTextState.contextMenuAnchors.primaryAnchor,
    controller: editableTextState.widget.controller,
  );
}

/// [SelectionArea] 的桌面右键菜单构建器。
///
/// 与 [m3eEditableTextContextMenuBuilder] 使用同一套 MD3E 菜单与平台边界：
/// 桌面走 [showM3eMenu]，移动端继续使用 Flutter 默认的选择菜单。
Widget m3eSelectableRegionContextMenuBuilder(
  BuildContext context,
  SelectableRegionState selectableRegionState,
) {
  if (!_usesM3eTextContextMenu) {
    return AdaptiveTextSelectionToolbar.selectableRegion(
      selectableRegionState: selectableRegionState,
    );
  }
  final RenderBox renderBox =
      selectableRegionState.context.findRenderObject()! as RenderBox;
  return _M3eTextContextMenuLauncher(
    items: selectableRegionState.contextMenuButtonItems,
    anchor: renderBox.localToGlobal(Offset.zero) & renderBox.size,
    pointerPosition: selectableRegionState.contextMenuAnchors.primaryAnchor,
  );
}

bool get _usesM3eTextContextMenu =>
    PlatformCapabilities.current.inputStyle == PlatformInputStyle.pointerFirst;

/// 把系统操作项转换成 MD3E 菜单行。空标签不显示；无法确定对应图标的自定义
/// 操作保留文案、不显示图标。
List<M3eMenuItem<int>> _m3eTextContextMenuItems(
  BuildContext context,
  List<ContextMenuButtonItem> actions,
) {
  final List<M3eMenuItem<int>> items = <M3eMenuItem<int>>[];
  for (int index = 0; index < actions.length; index++) {
    final ContextMenuButtonItem action = actions[index];
    final String label = AdaptiveTextSelectionToolbar.getButtonLabel(
      context,
      action,
    );
    if (label.isEmpty) continue;
    final IconData? icon = switch (action.kind) {
      ContextMenuButtonKind.cut => Icons.cut,
      ContextMenuButtonKind.copy => Icons.copy,
      ContextMenuButtonKind.paste => Icons.paste,
      ContextMenuButtonKind.selectAll => Icons.select_all,
      ContextMenuButtonKind.delete => Icons.delete_outline,
      ContextMenuButtonKind.lookUp ||
      ContextMenuButtonKind.searchWeb => Icons.search,
      ContextMenuButtonKind.share => Icons.share_outlined,
      ContextMenuButtonKind.translate => Icons.translate,
      // 自定义动作只有运行时标签，未来版本也可能新增内置类型；没有可靠对应
      // 的 Material Symbols 时直接留空，不用通用图标代替。
      _ => null,
    };
    items.add(
      M3eMenuItem<int>(
        value: index,
        label: label,
        icon: icon,
        enabled: action.onPressed != null,
      ),
    );
  }
  return items;
}

/// 在系统上下文菜单的 Overlay 里占位，并在本帧结束后弹出 MD3E 菜单。
///
/// 弹层路由入栈后立即移除 Flutter 的占位菜单，避免它的点外部收起逻辑把点击
/// MD3E 菜单项误判为点击文本外部；文本框内容变化时由监听器主动收起菜单。
class _M3eTextContextMenuLauncher extends StatefulWidget {
  const _M3eTextContextMenuLauncher({
    required this.items,
    required this.anchor,
    required this.pointerPosition,
    this.controller,
  });

  final List<ContextMenuButtonItem> items;
  final Rect anchor;
  final Offset pointerPosition;
  final TextEditingController? controller;

  @override
  State<_M3eTextContextMenuLauncher> createState() =>
      _M3eTextContextMenuLauncherState();
}

class _M3eTextContextMenuLauncherState
    extends State<_M3eTextContextMenuLauncher> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      _openMenu();
    });
  }

  Future<void> _openMenu() async {
    if (!mounted) return;
    final List<ContextMenuButtonItem> actions = widget.items;
    final List<M3eMenuItem<int>> items = _m3eTextContextMenuItems(
      context,
      actions,
    );
    if (items.isEmpty) {
      ContextMenuController.removeAny();
      return;
    }
    final ValueNotifier<int> closeSignal = ValueNotifier<int>(0);
    void closeOnTextChange() => closeSignal.value += 1;
    widget.controller?.addListener(closeOnTextChange);
    final Future<int?> selection = showM3eMenu<int>(
      context: context,
      anchor: widget.anchor,
      pointerPosition: widget.pointerPosition,
      items: items,
      closeOn: closeSignal,
      requestFocus: false,
    );
    ContextMenuController.removeAny();
    int? selectedIndex;
    try {
      selectedIndex = await selection;
    } finally {
      widget.controller?.removeListener(closeOnTextChange);
      closeSignal.dispose();
    }
    if (selectedIndex != null) {
      actions[selectedIndex].onPressed?.call();
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 大屏锚定菜单里的单选菜单。
///
/// 选中一项后立即关闭并返回该项的值；[selected] 只控制打开时的初始选中态。
Future<T?> showM3eSingleSelectMenu<T>({
  required BuildContext context,
  required Rect anchor,
  Offset? pointerPosition,
  List<M3eMenuItem<T>>? items,
  List<M3eMenuSection<T>>? sections,
  T? selected,
  bool alignEnd = false,
  Listenable? closeOn,
  bool Function()? closeWhen,
}) {
  final resolvedSections = _resolveM3eMenuSections(
    items: items,
    sections: sections,
  );
  final bool reduceMotion = reduceMotionOf(context);
  final String barrierLabel = MaterialLocalizations.of(context).popupMenuLabel;
  return Navigator.of(context, rootNavigator: true).push<T>(
    _M3eMenuRoute<T, T>(
      anchor: anchor,
      pointerPosition: pointerPosition,
      sections: resolvedSections,
      alignEnd: alignEnd,
      reduceMotion: reduceMotion,
      barrierLabel: barrierLabel,
      closeOn: closeOn,
      closeWhen: closeWhen,
      selectionMode: M3eMenuSelectionMode.single,
      initialSelectedValue: selected,
      onActivate: (NavigatorState navigator, T value) {
        navigator.pop(value);
      },
    ),
  );
}

/// 大屏锚定菜单里的多选菜单。
///
/// 每次勾选都会立即通过 [onChanged] 返回新的不可变集合，菜单本身保持打开，
/// 直到用户点外部、按返回键或由 [closeOn] 触发关闭。
Future<void> showM3eMultiSelectMenu<T>({
  required BuildContext context,
  required Rect anchor,
  Offset? pointerPosition,
  List<M3eMenuItem<T>>? items,
  List<M3eMenuSection<T>>? sections,
  Set<T> selected = const {},
  required ValueChanged<Set<T>> onChanged,
  bool alignEnd = false,
  Listenable? closeOn,
  bool Function()? closeWhen,
}) async {
  final resolvedSections = _resolveM3eMenuSections(
    items: items,
    sections: sections,
  );
  final bool reduceMotion = reduceMotionOf(context);
  final String barrierLabel = MaterialLocalizations.of(context).popupMenuLabel;
  await Navigator.of(context, rootNavigator: true).push<void>(
    _M3eMenuRoute<T, void>(
      anchor: anchor,
      pointerPosition: pointerPosition,
      sections: resolvedSections,
      alignEnd: alignEnd,
      reduceMotion: reduceMotion,
      barrierLabel: barrierLabel,
      closeOn: closeOn,
      closeWhen: closeWhen,
      selectionMode: M3eMenuSelectionMode.multiple,
      initialSelectedValues: selected,
      onMultiSelectionChanged: onChanged,
      onActivate: null,
    ),
  );
}

/// 大屏锚定菜单里的混合选择菜单。
///
/// 每项按 [M3eMenuItem.selectionRole] 显示为单选、复选或普通动作。每次变化会
/// 立即通过 [onChanged] 返回完整状态。选择 radio 后菜单立即关闭；选择
/// checkbox 时保持打开，直到用户点外部、按返回键或由 [closeOn] 触发关闭。
Future<void> showM3eChoiceMenu<T>({
  required BuildContext context,
  required Rect anchor,
  Offset? pointerPosition,
  List<M3eMenuItem<T>>? items,
  List<M3eMenuSection<T>>? sections,
  T? radioValue,
  Set<T> checkedValues = const {},
  required ValueChanged<M3eMenuChoice<T>> onChanged,
  bool alignEnd = false,
  Listenable? closeOn,
  bool Function()? closeWhen,
}) async {
  final resolvedSections = _resolveM3eMenuSections(
    items: items,
    sections: sections,
  );
  final bool reduceMotion = reduceMotionOf(context);
  final String barrierLabel = MaterialLocalizations.of(context).popupMenuLabel;
  await Navigator.of(context, rootNavigator: true).push<void>(
    _M3eMenuRoute<T, void>(
      anchor: anchor,
      pointerPosition: pointerPosition,
      sections: resolvedSections,
      alignEnd: alignEnd,
      reduceMotion: reduceMotion,
      barrierLabel: barrierLabel,
      closeOn: closeOn,
      closeWhen: closeWhen,
      selectionMode: M3eMenuSelectionMode.mixed,
      initialSelectedValue: radioValue,
      initialSelectedValues: checkedValues,
      onChoiceChanged: onChanged,
      onActivate: null,
    ),
  );
}

/// 菜单里的一行：图标 + 文案。
///
/// 公开是为了让测试能断言「菜单里有哪些行」；业务代码不需要直接用。
class M3eMenuRow extends StatelessWidget {
  const M3eMenuRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconFill = 0,
    this.enabled = true,
    this.selected = false,
    this.showSelectionIndicator = false,
    this.mutuallyExclusive = false,
  });

  /// 行首图标；为 null 时不显示。
  final IconData? icon;

  /// 行首图标的 FILL 轴（0 = 描边、1 = 实心），见 [M3eMenuItem.iconFill]。
  final double iconFill;

  /// 行文案。
  final String label;

  /// 点这一行。
  final VoidCallback onTap;

  /// 置灰的项仍显示但点不动（M3 规范）。[MenuItemButton] 传 null 回调
  /// 即渲染成禁用态，颜色由主题负责。
  final bool enabled;

  /// 选择菜单里的选中态。
  final bool selected;

  /// 是否显示尾部对勾并暴露 selected 语义。
  final bool showSelectionIndicator;

  /// 单选择菜单的选项互斥；多选菜单为 false。
  final bool mutuallyExclusive;

  @override
  Widget build(BuildContext context) {
    // 用框架的 MenuItemButton 拿到它的默认度量（48dp 高、左右内边距 12dp、
    // 图标 24dp、labelLarge）和桌面端的悬停 / 焦点 / 键盘行为；圆角按 M3E 的
    // vertical menu 规格改：项目是卡片里的一块圆角块，圆角 12dp——卡片圆角 16、
    // 项目左右内缩 4dp，内圆角 = 16 − 4 = 12，符合嵌套规则。
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool emphasized = selected && enabled;
    final SemanticsRole role = !showSelectionIndicator
        ? SemanticsRole.menuItem
        : mutuallyExclusive
        ? SemanticsRole.menuItemRadio
        : SemanticsRole.menuItemCheckbox;
    // 行本身合成一个读屏节点，让名称、菜单项角色和选中态落在同一节点上。
    // 指针 / 键盘点击仍走 MenuItemButton；读屏点击由这里接管后必须显式调用
    // Flutter 的 Feedback.forTap，发送 Android 用于 TalkBack 点击音效的
    // TapSemanticEvent。普通 InkWell 会自动做这一步，自定义语义节点不会。
    return Semantics(
      container: true,
      excludeSemantics: true,
      role: role,
      label: label,
      button: true,
      enabled: enabled,
      focusable: true,
      checked: showSelectionIndicator ? selected : null,
      inMutuallyExclusiveGroup: showSelectionIndicator
          ? mutuallyExclusive
          : null,
      onTap: enabled
          ? () {
              Feedback.forTap(context);
              onTap();
            }
          : null,
      child: MenuItemButton(
        onPressed: enabled ? onTap : null,
        // 悬停只显示悬停态，不把焦点留在最后接触的选项上。
        requestFocusOnHover: false,
        // 菜单里的项目是竖排文案：必须显式指定 vertical，MenuItemButton 才会把
        // 文案放进 Expanded（+ClipRect）里约束住；默认的 horizontal 是给 MenuBar
        // 用的，文案会拿到无约束宽度、直接溢出卡片（长文案就是被卡片裁掉）。
        // 约束住之后，超出菜单最大宽度（280）的长文案按规范走省略号。
        overflowAxis: Axis.vertical,
        style: MenuItemButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
          backgroundColor: emphasized ? scheme.tertiaryContainer : null,
          foregroundColor: emphasized ? scheme.onTertiaryContainer : null,
          iconColor: emphasized ? scheme.onTertiaryContainer : null,
        ),
        leadingIcon: icon == null
            ? null
            : Icon(icon!, size: 24, fill: iconFill),
        trailingIcon: showSelectionIndicator
            ? SizedBox(
                width: 24,
                child: selected
                    ? Icon(
                        Icons.check,
                        size: 20,
                        color: scheme.onTertiaryContainer,
                        key: ValueKey('m3e-menu-selected-check-$label'),
                      )
                    : null,
              )
            : null,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

/// [showM3eMenu] 系列函数的弹层：固定卡片 + 内部滚动。
class _M3eMenuRoute<T, R> extends PopupRoute<R> {
  _M3eMenuRoute({
    required this.anchor,
    required this.pointerPosition,
    required this.sections,
    required this.alignEnd,
    required this.reduceMotion,
    bool requestFocus = true,
    required this.barrierLabel,
    required this.onActivate,
    this.selectionMode,
    this.initialSelectedValue,
    this.initialSelectedValues = const {},
    this.onMultiSelectionChanged,
    this.onChoiceChanged,
    this.closeOn,
    this.closeWhen,
  }) : _selectedValue = initialSelectedValue,
       _selectedValues = Set<T>.of(initialSelectedValues),
       super(requestFocus: requestFocus);

  final Rect anchor;
  final Offset? pointerPosition;
  final List<M3eMenuSection<T>> sections;
  final bool alignEnd;
  final bool reduceMotion;
  final void Function(NavigatorState navigator, T value)? onActivate;
  final M3eMenuSelectionMode? selectionMode;
  final T? initialSelectedValue;
  final Set<T> initialSelectedValues;
  final ValueChanged<Set<T>>? onMultiSelectionChanged;
  final ValueChanged<M3eMenuChoice<T>>? onChoiceChanged;
  T? _selectedValue;
  Set<T> _selectedValues;
  final ValueNotifier<int> _selectionRevision = ValueNotifier<int>(0);

  /// 读屏播报的路由标签（本地化的「弹出菜单」）。
  @override
  final String barrierLabel;

  /// 外部状态变化时自动收起菜单：监听 [closeOn]（应当是低频的通知源，
  /// 例如 [TransferManager.marksRevision]；别监听每次进度更新都会通知的对象），
  /// 且 [closeWhen] 为真（默认恒真）时收起。收起走正常 pop，返回 null。
  final Listenable? closeOn;
  final bool Function()? closeWhen;

  Iterable<M3eMenuItem<T>> get _allItems =>
      sections.expand((M3eMenuSection<T> section) => section.items);

  bool get _hasSelection => selectionMode != null;

  bool _isSelected(M3eMenuItem<T> item) => switch (selectionMode) {
    M3eMenuSelectionMode.single => item.value == initialSelectedValue,
    M3eMenuSelectionMode.multiple => _selectedValues.contains(item.value),
    M3eMenuSelectionMode.mixed => switch (item.selectionRole) {
      M3eMenuSelectionRole.radio => item.value == _selectedValue,
      M3eMenuSelectionRole.checkbox => _selectedValues.contains(item.value),
      M3eMenuSelectionRole.action => false,
    },
    null => false,
  };

  bool _showsSelection(M3eMenuItem<T> item) => switch (selectionMode) {
    M3eMenuSelectionMode.single || M3eMenuSelectionMode.multiple => true,
    M3eMenuSelectionMode.mixed =>
      item.selectionRole != M3eMenuSelectionRole.action,
    null => false,
  };

  bool _isMutuallyExclusive(M3eMenuItem<T> item) => switch (selectionMode) {
    M3eMenuSelectionMode.single => true,
    M3eMenuSelectionMode.mixed =>
      item.selectionRole == M3eMenuSelectionRole.radio,
    _ => false,
  };

  void _toggleSelected(T value) {
    final Set<T> next = Set<T>.of(_selectedValues);
    if (!next.add(value)) next.remove(value);
    _selectedValues = next;
    onMultiSelectionChanged?.call(Set<T>.unmodifiable(next));
    _notifyChoice();
    _selectionRevision.value += 1;
  }

  void _selectRadio(T value) {
    _selectedValue = value;
    _notifyChoice();
    _selectionRevision.value += 1;
  }

  void _notifyChoice() {
    onChoiceChanged?.call(
      M3eMenuChoice<T>(
        radioValue: _selectedValue,
        checkedValues: Set<T>.unmodifiable(_selectedValues),
      ),
    );
  }

  void _activate(BuildContext context, M3eMenuItem<T> item) {
    if (selectionMode == M3eMenuSelectionMode.multiple) {
      _toggleSelected(item.value);
      return;
    }
    if (selectionMode == M3eMenuSelectionMode.mixed) {
      switch (item.selectionRole) {
        case M3eMenuSelectionRole.radio:
          _selectRadio(item.value);
          if (isCurrent) navigator?.pop();
        case M3eMenuSelectionRole.checkbox:
          _toggleSelected(item.value);
        case M3eMenuSelectionRole.action:
          onActivate?.call(Navigator.of(context), item.value);
      }
      return;
    }
    onActivate?.call(Navigator.of(context), item.value);
  }

  void _handleCloseOn() {
    if (!isActive) return;
    if (closeWhen != null && !closeWhen!()) return;
    // 只有菜单还在最上层时才关它；否则请等它回到最上层（这种情况极少）
    if (isCurrent) navigator?.pop();
  }

  @override
  void install() {
    super.install();
    closeOn?.addListener(_handleCloseOn);
  }

  /// M3 菜单：宽度 180–280、项高 48、上下内边距 8、离屏幕边缘 12。
  static const double _minWidth = 180;
  static const double _maxWidth = 280;
  static const double _rowHeight = 48;

  /// 卡片上下内边距：和项目间隔一致，首 / 末项到卡片的距离 = 项目之间的距离。
  static const double _verticalPadding = _itemGap;

  /// 项目之间的间隔：M3E vertical menu 里每一项是各自独立的圆角块。
  static const double _itemGap = 4;

  /// M3 baseline 的 divider 上下留白为 8dp；选中项自身仍有约 4dp 视觉内缩，
  /// 若两侧都留 8dp 会显得偏松。这里按项目观感收紧为 4dp + 1dp 线 + 4dp。
  static const double _dividerExtent = 9;

  /// 项目相对卡片的左右内缩；同时决定项目自己的圆角（16 − 4 = 12dp）。
  static const double _itemInset = 4;

  static const double _screenPadding = 12;
  static const double _anchorGap = 4;
  static const double _radius = 16;

  final ScrollController _scroll = ScrollController();

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  /// M3E popup 弹簧需要在约 450ms 内展开到位；少动效时直接跳过。
  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : _popupDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : _dismissDuration;

  /// 与 m3e_core 的 `M3EMenuAnimationStyle.popup` 默认值一致：
  /// 空间弹簧 800 / 0.6（允许 overshoot），效果弹簧 3800 / 1.0（透明度不弹）。
  static const Duration _popupDuration = Duration(milliseconds: 450);

  /// 关闭直接跟随路由进度缩小并淡出，使用更短的时长保持收起利落。
  static const Duration _dismissDuration = Duration(milliseconds: 80);

  static final SpringSimulation _spatialSpring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 800, ratio: 0.6),
    0,
    1,
    0,
  );

  static final SpringSimulation _effectsSpring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 3800, ratio: 1),
    0,
    1,
    0,
  );

  double _springProgress(SpringSimulation spring, Animation<double> animation) {
    // 关闭时直接跟随路由进度缩小、淡出，不把弹簧的 overshoot 倒放出来；
    // 打开过程仍使用 M3E 弹簧，保留原有的轻微回弹。
    if (reduceMotion || animation.status == AnimationStatus.reverse) {
      return animation.value;
    }
    if (animation.value >= 1) return 1;
    final double seconds =
        animation.value *
        _popupDuration.inMicroseconds /
        Duration.microsecondsPerSecond;
    return spring.x(seconds);
  }

  /// 菜单宽度按内容算（M3：112–280dp），不跟锚点宽度绑定：
  /// 逐项量「左右内边距 + 可选图标 + 图标与文案的间距 + 文案宽度」，取最宽的一项。
  /// 文案样式与 [MenuItemButton] 的默认一致（labelLarge）；量出来的宽度超过
  /// 280dp / 屏幕可用宽度时由行内省略号截断（见 [M3eMenuRow]）。
  double _contentWidth(BuildContext context, Size screen) {
    final theme = Theme.of(context);
    final density = theme.visualDensity;
    // MenuItemButton（M3 默认）的左右内边距：max(8, 12 + 视觉密度)。
    // 字号放大时框架会把内边距收窄到 8，这里保守取基础值，只多不少。
    final double padding = math.max(8, 12 + density.baseSizeAdjustment.dx);
    // 图标与文案之间的间距：max(4, 12 + 密度)。
    final double gap = math.max(4, 12 + density.horizontal * 2);
    final TextStyle? labelStyle = theme.textTheme.labelLarge;
    final TextScaler textScaler = MediaQuery.textScalerOf(context);
    final TextDirection direction = Directionality.of(context);
    var widest = 0.0;
    for (final M3eMenuItem<T> item in _allItems) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: item.label, style: labelStyle),
        maxLines: 1,
        textDirection: direction,
        textScaler: textScaler,
      )..layout();
      final double selectionWidth = _hasSelection ? 24 + gap : 0;
      final double iconWidth = item.icon == null ? 0 : 24 + gap;
      final double row =
          padding * 2 + iconWidth + selectionWidth + painter.width;
      if (row > widest) widest = row;
    }
    return (widest + _itemInset * 2).clamp(
      _minWidth,
      math.min(_maxWidth, screen.width - _screenPadding * 2),
    );
  }

  @override
  void dispose() {
    closeOn?.removeListener(_handleCloseOn);
    _selectionRevision.dispose();
    _scroll.dispose();
    super.dispose();
  }

  double _menuContentHeight({
    required int itemCount,
    required int sectionCount,
    required double rowHeight,
  }) {
    final int itemGapCount = math.max(0, itemCount - sectionCount);
    final int dividerCount = math.max(0, sectionCount - 1);
    return itemCount * rowHeight +
        itemGapCount * _itemGap +
        dividerCount * _dividerExtent +
        _verticalPadding * 2;
  }

  Widget _buildSection(BuildContext context, int sectionIndex) {
    final List<M3eMenuItem<T>> items = sections[sectionIndex].items;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int itemIndex = 0; itemIndex < items.length; itemIndex++) ...[
          if (itemIndex > 0) const SizedBox(height: _itemGap),
          _buildRow(context, items[itemIndex]),
        ],
      ],
    );
  }

  Widget _buildRow(BuildContext context, M3eMenuItem<T> item) {
    return M3eMenuRow(
      icon: item.icon,
      iconFill: item.iconFill,
      label: item.label,
      enabled: item.enabled,
      selected: _isSelected(item),
      showSelectionIndicator: _showsSelection(item),
      mutuallyExclusive: _isMutuallyExclusive(item),
      onTap: () => _activate(context, item),
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final MediaQueryData media = MediaQuery.of(context);
    final Size screen = media.size;
    final EdgeInsets viewPadding = media.padding;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Offset? pointer = pointerPosition;
    final Rect effectiveAnchor = pointer == null
        ? anchor
        : Rect.fromLTWH(pointer.dx, pointer.dy, 0, 0);
    final double anchorGap = pointer == null ? _anchorGap : 0;

    final double topLimit = viewPadding.top + _screenPadding;
    final double bottomLimit =
        screen.height - viewPadding.bottom - _screenPadding;
    // 行高按平台的实际密度算：桌面端 ThemeData.visualDensity 默认 compact，
    // MenuItemButton 的 48dp 最小高度会被压到 40dp。这里只用来判断「该朝哪边
    // 开」；卡片高度本身交给内容决定（见下面的 ConstrainedBox + shrinkWrap）。
    final double rowHeight =
        _rowHeight + Theme.of(context).visualDensity.baseSizeAdjustment.dy;
    final int itemCount = _allItems.length;
    final double contentHeight = _menuContentHeight(
      itemCount: itemCount,
      sectionCount: sections.length,
      rowHeight: rowHeight,
    );
    final double below = bottomLimit - (effectiveAnchor.bottom + anchorGap);
    final double above = (effectiveAnchor.top - anchorGap) - topLimit;
    // 先试锚点下方；放不下且上方更宽敞时才翻到上方，避免菜单贴屏幕边
    final bool opensAbove = below < contentHeight && above > below;
    final double available = opensAbove ? above : below;
    // 卡片最高只能到锚点一侧的可用空间；长菜单在这个高度内滚动。
    final double maxHeight = math.max(0, available);
    // 具体多高由内容决定：放得下就贴着内容（不留多余空白），放不下才在里面滚。
    final double width = _contentWidth(context, screen);
    final bool opensLeft =
        pointer != null && pointer.dx + width + _screenPadding > screen.width;
    final double preferredLeft = pointer != null
        ? (opensLeft ? pointer.dx - width : pointer.dx)
        : (alignEnd ? effectiveAnchor.right - width : effectiveAnchor.left);
    final double left = preferredLeft.clamp(
      _screenPadding,
      screen.width - _screenPadding - width,
    );
    // 贴住锚点那一侧：向上开时钉住底边、向下开时钉住顶边，卡片高度变化也不会
    // 和锚点之间飘出空隙
    final double? top = opensAbove ? null : effectiveAnchor.bottom + anchorGap;
    final double? bottom = opensAbove
        ? screen.height - effectiveAnchor.top + anchorGap
        : null;

    // popup 从锚点 / 鼠标所在的那一角整体弹性放大，收起时直接缩回同一点。
    final bool anchorAtEnd = pointer == null ? alignEnd : opensLeft;
    final Alignment anchorCorner = opensAbove
        ? (anchorAtEnd ? Alignment.bottomRight : Alignment.bottomLeft)
        : (anchorAtEnd ? Alignment.topRight : Alignment.topLeft);
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          bottom: bottom,
          width: width,
          child: AnimatedBuilder(
            animation: animation,
            builder: (BuildContext context, Widget? child) {
              final double spatial = _springProgress(_spatialSpring, animation);
              final double effects = _springProgress(
                _effectsSpring,
                animation,
              ).clamp(0.0, 1.0);
              final double scale = reduceMotion
                  ? 1
                  : 0.8 + 0.2 * math.max(0, spatial);
              return Opacity(
                opacity: reduceMotion ? 1 : effects,
                child: Transform(
                  key: const ValueKey('m3e-menu-popup-surface'),
                  alignment: anchorCorner,
                  transform: Matrix4.diagonal3Values(scale, scale, 1),
                  child: child,
                ),
              );
            },
            child: Material(
              key: const ValueKey('m3e-menu-card'),
              color: scheme.surfaceContainerLow,
              // M3 给菜单的是 elevation level 2；这里按需求用 3
              elevation: 3,
              surfaceTintColor: Colors.transparent,
              borderRadius: BorderRadius.circular(_radius),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                // 卡片固定，超出高度的部分在卡片里面滚：滚动条沿用应用同款
                // （6dp 圆角滑块、无轨道、滚动时才出现）
                //
                // 轨道默认会让开状态栏 / 挖孔（读 MediaQuery.padding），菜单是
                // 浮在屏幕中间的小卡片，用不上这些安全区——清零后滑块才贴着
                // 卡片的上边和右边（列表页 FastScrollbar 是反着用的：那里要把
                // 顶栏 / 底栏让出来）。
                child: MediaQuery(
                  data: media.copyWith(padding: EdgeInsets.zero),
                  child: ScrollbarTheme(
                    data: const ScrollbarThemeData(
                      trackColor: WidgetStatePropertyAll(Colors.transparent),
                    ),
                    child: ClipRect(
                      child: Scrollbar(
                        controller: _scroll,
                        thickness: 6,
                        radius: const Radius.circular(3),
                        child: Semantics(
                          role: SemanticsRole.menu,
                          container: true,
                          explicitChildNodes: true,
                          child: ValueListenableBuilder<int>(
                            valueListenable: _selectionRevision,
                            builder: (BuildContext context, _, _) =>
                                // 菜单是一个整体，不是数据列表。ListView 会让
                                // Android 自动附加 collection 信息，TalkBack 因而
                                // 额外读「在列表中 / 第 N 个，共 N 个」。菜单项数量
                                // 有限，改用单列滚动容器即可保留滚动和全部子项
                                // 语义，同时不产生列表计数。
                                SingleChildScrollView(
                                  controller: _scroll,
                                  clipBehavior: Clip.hardEdge,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: _verticalPadding,
                                    horizontal: _itemInset,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (
                                        int sectionIndex = 0;
                                        sectionIndex < sections.length;
                                        sectionIndex++
                                      ) ...[
                                        if (sectionIndex > 0)
                                          Padding(
                                            key: ValueKey(
                                              'm3e-menu-divider-$sectionIndex',
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                            ),
                                            child: Divider(
                                              height: _dividerExtent,
                                              thickness: 1,
                                            ),
                                          ),
                                        _buildSection(context, sectionIndex),
                                      ],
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
            ),
          ),
        ),
      ],
    );
  }
}

/// 取 [context] 对应渲染对象的全局矩形，给 [showM3eMenu] 当锚点。
///
/// 渲染对象还没布局（或已经卸载）时返回 null，调用方直接放弃这次弹菜单即可。
Rect? m3eMenuAnchorOf(BuildContext context) {
  final RenderBox? box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}
