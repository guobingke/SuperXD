import 'package:flutter/widgets.dart';

import 'package:superxd/theme/campus_motion.dart';
import 'package:superxd/theme/campus_palette.dart';

// 系统启动窗口沿用同一底色。图标和三个等待点只入场一次，启动慢时不持续占用帧。
class GenchSplash extends StatelessWidget {
  const GenchSplash({super.key, required this.colors});

  final CampusPalette colors;
  static const _size = 88.0;

  @override
  Widget build(BuildContext context) {
    final icon = ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Image.asset(
        'assets/app_icon.png',
        width: _size,
        height: _size,
        scale: 1,
        cacheWidth: (_size * MediaQuery.devicePixelRatioOf(context)).round(),
        excludeFromSemantics: true,
      ),
    );
    return ColoredBox(
      color: colors.backgroundTop,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Semantics(
          label: '正在启动',
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: CampusMotion.allowed(context)
                  ? TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 680),
                      builder: (_, t, child) => _frame(t, child!),
                      child: icon,
                    )
                  : _frame(1, icon),
            ),
          ),
        ),
      ),
    );
  }

  Widget _frame(double t, Widget icon) {
    final entrance = const Interval(0, .55, curve: Curves.easeOutCubic).transform(t);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Opacity(
        opacity: entrance,
        child: Transform.scale(scale: .92 + .08 * entrance, child: icon),
      ),
      const SizedBox(height: 20),
      Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.primary.withValues(
                  alpha: .55 * Interval(.38 + .14 * i, .72 + .14 * i, curve: Curves.easeOut).transform(t),
                ),
              ),
              child: const SizedBox.square(dimension: 5),
            ),
          ),
      ]),
    ]);
  }
}
