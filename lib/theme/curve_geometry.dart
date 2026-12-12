import 'dart:math' as math;
import 'dart:ui';

// 保留现有入口名，按钮、网络加载与下拉刷新共用同一个圆环。
enum CampusCurve { infinity, rose, lissajous }

class CurveGeometry {
  CurveGeometry._();

  static const _radius = .9;
  static const _steps = 64;
  static final _ring = CurveGeometry._();

  static CurveGeometry of(CampusCurve _) => _ring;

  final Path path = Path()
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: _radius));

  // 下拉刷新按进度逐段显示圆弧，首尾是同一点。
  late final List<Offset> points = List.unmodifiable(
    List.generate(_steps + 1, (i) => at(i / _steps)),
  );

  // 屏幕 y 轴向下：从正上方开始，顺时针一周。负进度用于拖尾。
  Offset at(double progress) =>
      Offset.fromDirection((progress % 1 - .25) * 2 * math.pi, _radius);
}
