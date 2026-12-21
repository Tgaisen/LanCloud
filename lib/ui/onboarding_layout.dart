import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Icons;

import 'm3e.dart';

/// 首次启动页进入两栏布局的宽度断点。
///
/// 与「我的」页一致，只在可用宽度达到 M3 expanded 档时把导航区与主区域并排；
/// 手机、折叠屏小窗和窄分屏继续使用单栏。
const double kOnboardingWideBreakpoint = 840;

/// 大屏引导页的共用外框：左侧是 navigation area 背景，右侧是圆角主区域卡片。
///
/// 欢迎页和「开始使用」页共用同一套几何与配色，恢复向导在右侧卡片内切换内容，
/// 左栏保持不动。小屏不经过本组件，沿用各页面原有的单栏结构。
class OnboardingWideFrame extends StatelessWidget {
  const OnboardingWideFrame({
    super.key,
    required this.brand,
    required this.child,
  });

  /// 左栏品牌内容；由外层决定垂直居中，并在高度不足时允许滚动。
  final Widget brand;

  /// 右栏主区域内容；外框只负责圆角、主区域底色和系统栏让位。
  final Widget child;

  static const double outerGap = 8;
  static const double cardRadius = 16;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final systemInsets = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: scheme.surfaceContainer,
      body: LayoutBuilder(
        builder: (context, constraints) {
          // 左栏承担品牌而非完整导航列表：窄大屏保持足够留白，超宽窗口也不再
          // 随比例无限扩张，把剩余宽度让给真正的操作卡片。
          final brandWidth = (constraints.maxWidth * 0.28)
              .clamp(280.0, 360.0)
              .toDouble();
          final horizontalBrandPadding = brandWidth >= 320 ? 40.0 : 32.0;
          final brandPadding = EdgeInsets.fromLTRB(
            systemInsets.left + horizontalBrandPadding,
            systemInsets.top + 24,
            32,
            systemInsets.bottom + 24,
          );
          final brandViewportHeight = math.max(
            0.0,
            constraints.maxHeight - brandPadding.vertical,
          );
          return Row(
            children: [
              SizedBox(
                key: const ValueKey('onboarding-brand-pane'),
                width: brandWidth,
                child: SingleChildScrollView(
                  padding: brandPadding,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: brandViewportHeight),
                    child: Align(alignment: Alignment.centerLeft, child: brand),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    top: systemInsets.top + outerGap,
                    right: systemInsets.right + outerGap,
                    bottom: systemInsets.bottom + outerGap,
                  ),
                  // 卡片已经统一让开系统栏；AppBar / 滚动视图不应再重复消费一次。
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    removeRight: true,
                    removeBottom: true,
                    child: Material(
                      key: const ValueKey('onboarding-main-card'),
                      color: theme.scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(cardRadius),
                      clipBehavior: Clip.antiAlias,
                      child: child,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 欢迎页与「开始使用」页共用的图标框、标题和说明。
class OnboardingBrand extends StatelessWidget {
  const OnboardingBrand({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.wide,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        M3eShapedIcon(
          icon: icon,
          size: 88,
          iconSize: 44,
          shape: Shapes.c4SidedCookie,
        ),
        const SizedBox(height: 20),
        Text(
          title,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: context.m3eEmphasizedTheme.headlineMedium,
        ),
        const SizedBox(height: 12),
        Text(
          subtitle,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.55,
          ),
        ),
      ],
    );
  }
}
