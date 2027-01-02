import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:material_ui/material_ui.dart' hide Icons;

import 'm3e.dart';
import 'reduce_motion.dart';

/// 首次启动页进入两栏布局的宽度断点。
///
/// 与「我的」页一致，只在可用宽度达到 M3 expanded 档时把导航区与主区域并排；
/// 手机、折叠屏小窗和窄分屏继续使用单栏。
const double kOnboardingWideBreakpoint = 840;

/// 引导与恢复流程正文单列的最大宽度（应用设计值，不是 M3 固定 token）。
const double kOnboardingContentMaxWidth = kListDetailPaneContentMaxWidth;

/// 引导流程操作按钮的统一最大宽度；窄于该宽度时随可用空间收缩。
const double kOnboardingButtonMaxWidth = 360;

/// 引导、恢复与列表-详情右窗格共用的水平留白。
///
/// 可用宽度较小时保持普通页的 16dp；正文达到 1000dp 后改为居中，
/// 两侧留白随窗格继续变宽而扩大。
double onboardingHorizontalPadding(double availableWidth) =>
    centeredContentHorizontalPadding(availableWidth);

bool _usesDesktopOnboardingMotion(BuildContext context) {
  final platform = Theme.of(context).platform;
  return platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;
}

Widget _sharedAxisTransition(
  Widget child,
  Animation<double> primaryAnimation,
  Animation<double> secondaryAnimation,
) {
  return SharedAxisTransition(
    animation: primaryAnimation,
    secondaryAnimation: secondaryAnimation,
    transitionType: SharedAxisTransitionType.horizontal,
    fillColor: Colors.transparent,
    child: child,
  );
}

Widget _cupertinoTransition(
  Widget child,
  Animation<double> primaryAnimation,
  Animation<double> secondaryAnimation,
) {
  return CupertinoPageTransition(
    primaryRouteAnimation: primaryAnimation,
    secondaryRouteAnimation: secondaryAnimation,
    linearTransition: false,
    child: child,
  );
}

/// 引导流程的页间转场宿主。
///
/// 与「我的」页一致：PC 或宽屏（含移动端）使用横向 Shared Axis，
/// 仅移动端紧凑单栏保留 Cupertino。
/// 切换器下面固定一层不透明背景，避免新旧页面同时淡出时露出黑色底层。
class OnboardingPageTransitionSwitcher extends StatelessWidget {
  const OnboardingPageTransitionSwitcher({
    super.key,
    required this.child,
    this.reverse = false,
    this.duration = const Duration(milliseconds: 300),
    this.backdropColor,
  });

  final Widget child;
  final bool reverse;
  final Duration duration;
  final Color? backdropColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= kOnboardingWideBreakpoint;
    final backgroundColor =
        backdropColor ??
        (wide ? scheme.surfaceContainer : theme.scaffoldBackgroundColor);
    final useSharedAxis = wide || _usesDesktopOnboardingMotion(context);
    return ColoredBox(
      color: backgroundColor,
      child: PageTransitionSwitcher(
        duration: reduceMotionOf(context) ? Duration.zero : duration,
        reverse: reverse,
        layoutBuilder: (entries) =>
            Stack(fit: StackFit.expand, children: entries),
        transitionBuilder: useSharedAxis
            ? _sharedAxisTransition
            : _cupertinoTransition,
        child: child,
      ),
    );
  }
}

/// 大屏引导页的共用画布：左侧品牌区使用 navigation area 背景，右侧交给页面
/// 自己排布顶栏、圆角主区域卡片与转场。
///
/// 右栏已让开系统导航栏与外侧 8dp 留白，并保留状态栏 padding，供 AppBar 使用。
class OnboardingWideCanvas extends StatelessWidget {
  const OnboardingWideCanvas({
    super.key,
    required this.brand,
    required this.child,
  });

  final Widget brand;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
                    right: systemInsets.right + OnboardingWideFrame.outerGap,
                    bottom: systemInsets.bottom + OnboardingWideFrame.outerGap,
                  ),
                  child: MediaQuery.removePadding(
                    context: context,
                    removeRight: true,
                    removeBottom: true,
                    child: child,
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

/// 大屏引导页的静态外框：右栏直接铺一张从状态栏下方开始的圆角主区域卡片。
///
/// 欢迎页使用它；需要让卡片本身参与左右转场或给顶栏单独留位的页面改用
/// [OnboardingWideCanvas] 自行组合 [OnboardingMainCard]。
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
    return OnboardingWideCanvas(
      brand: brand,
      child: Builder(
        builder: (context) {
          final topInset = MediaQuery.paddingOf(context).top;
          return Padding(
            padding: EdgeInsets.only(top: topInset + outerGap),
            child: OnboardingMainCard(child: child),
          );
        },
      ),
    );
  }
}

/// 右栏的圆角主区域卡片。所有大屏引导窗格共用同一视觉角色。
class OnboardingMainCard extends StatelessWidget {
  const OnboardingMainCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: const ValueKey('onboarding-main-card'),
      color: theme.scaffoldBackgroundColor,
      borderRadius: BorderRadius.circular(OnboardingWideFrame.cardRadius),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// 引导流程操作按钮的统一槽位：最大 360dp 居中，窄屏随可用宽度收缩。
class OnboardingButtonSlot extends StatelessWidget {
  const OnboardingButtonSlot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.center,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kOnboardingButtonMaxWidth),
        child: SizedBox(width: double.infinity, child: child),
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
