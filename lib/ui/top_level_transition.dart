import 'package:material_ui/material_ui.dart';

/// Top level 视图之间距离较短：旧内容先淡出，再让新内容独立淡入。
const Duration kTopLevelTransitionDuration = Duration(milliseconds: 200);
const Duration kTopLevelExitDuration = Duration(milliseconds: 70);
const Duration kTopLevelEnterDuration = Duration(milliseconds: 130);

/// 旧内容占完整时间轴的前 35%，新内容在剩余 65% 内淡入。
const double kTopLevelExitFraction = 0.35;

const Cubic _topLevelExitCurve = Cubic(0.4, 0.0, 1.0, 1.0);
const Cubic _topLevelEnterCurve = Cubic(0.0, 0.0, 0.2, 1.0);

/// Top level 视图没有直接的空间关系，也不使用缩放。
///
/// Flutter 官方 [FadeThroughTransition] 固定使用 30/70 的时间分配，并在
/// 进入阶段从 0.92 放大。这里只保留淡入淡出，时间分配改为 35/65。
class TopLevelTransition extends StatelessWidget {
  const TopLevelTransition({
    super.key,
    required this.animation,
    required this.secondaryAnimation,
    this.child,
  });

  /// 当前内容的进入动画。
  final Animation<double> animation;

  /// 旧内容的退出动画。
  final Animation<double> secondaryAnimation;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: child,
      builder: (context, child) {
        final enterProgress =
            ((animation.value - kTopLevelExitFraction) /
                    (1 - kTopLevelExitFraction))
                .clamp(0.0, 1.0);
        final exitProgress = (secondaryAnimation.value / kTopLevelExitFraction)
            .clamp(0.0, 1.0);
        final enterOpacity = _topLevelEnterCurve.transform(enterProgress);
        final exitOpacity = 1 - _topLevelExitCurve.transform(exitProgress);
        return Opacity(opacity: enterOpacity * exitOpacity, child: child);
      },
    );
  }
}

Widget topLevelTransitionBuilder(
  Widget child,
  Animation<double> primaryAnimation,
  Animation<double> secondaryAnimation,
) {
  return TopLevelTransition(
    animation: primaryAnimation,
    secondaryAnimation: secondaryAnimation,
    child: child,
  );
}
