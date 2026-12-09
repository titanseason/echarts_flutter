import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Radar coordinate system: maps indicator index + value ratio to pixel points around the center.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/radar/Radar.ts#dataToPoint` (by default starting from `π/2`, arranged counterclockwise)
///
/// **Invariants**
/// - The angle of the `i`-th indicator is
///   `startAngle + (clockwise ? -1 : 1) * i * 2π / indicatorCount`.
///   increasing when `clockwise == false` (the ECharts default), advancing counterclockwise from straight up;
///   decreasing when `clockwise == true`, advancing clockwise.
/// - Pixels are `x = cx + r*cos(angle)`, `y = cy - r*sin(angle)` (y axis inverted).
/// - Radius is `r = innerRadius + ratio * (radius - innerRadius)`: data polygons and
///   the grid share this mapping, with `ratio = 0` landing on the inner radius and `ratio = 1` on the full radius
///   (ECharts `IndicatorAxis.setExtent(r0, r)`); `ratio` is not clipped, and out-of-range values
///   map outside the outer circle.
/// - [startAngle] is in **radians**, defaulting to `π/2` (pointing straight up).
///
/// **Layering**: only depends on `dart:ui`'s `Offset`, not on Widget / BuildContext.
class RadarCoord {
  /// Creates a radar coordinate system; [indicatorCount] must be positive (or the angle step is undefined).
  RadarCoord({
    required this.center,
    required this.radius,
    required this.indicatorCount,
    this.innerRadius = 0,
    this.startAngle = math.pi / 2,
    this.clockwise = false,
  }) {
    if (indicatorCount < 1) {
      throw ArgumentError.value(
        indicatorCount,
        'indicatorCount',
        'must be >= 1',
      );
    }
  }

  /// Center pixel coordinates.
  final Offset center;

  /// Pixel radius at full value (`ratio == 1`).
  final double radius;

  /// Grid inner radius (px, the `r0` of ECharts `radar.radius: [r0, r]`).
  ///
  /// Grid rings / ring bands / axes are drawn from the inner radius; data polygons are also mapped by
  /// `[innerRadius, radius]` (ECharts `IndicatorAxis.setExtent(r0, r)`),
  /// so a vertex with `value = min` lands on the inner circle rather than the center. Defaults to `0`.
  final double innerRadius;

  /// Number of indicators (axes).
  final int indicatorCount;

  /// Angle (radians) of the 0th indicator, defaulting to `π/2`, i.e. straight up.
  final double startAngle;

  /// Whether indicators are arranged clockwise; defaults to `false` (counterclockwise), consistent with ECharts’
  /// `RadarModel` default of `clockwise: false`.
  final bool clockwise;

  /// Indicator index + value ratio (0 = inner radius, 1 = full radius) → pixel point.
  Offset toPixel(int indicatorIndex, double ratio) {
    return toPixelAtRadius(indicatorIndex, gridRadiusAt(ratio));
  }

  /// Indicator index + **pixel radius** → pixel point.
  ///
  /// Data polygons, grid rings / ring bands / axes first map the ratio to
  /// `[innerRadius, radius]` via [gridRadiusAt], then call this method.
  Offset toPixelAtRadius(int indicatorIndex, double pixelRadius) {
    final angle = _angleRadians(indicatorIndex);
    return Offset(
      center.dx + pixelRadius * math.cos(angle),
      // The pixel y axis points downward, opposite to the math direction.
      center.dy - pixelRadius * math.sin(angle),
    );
  }

  /// Grid ratio (0 = inner radius, 1 = outer radius) → pixel radius.
  double gridRadiusAt(double ratio) {
    return innerRadius + (radius - innerRadius) * ratio;
  }

  /// Indicator index → angle (radians).
  double _angleRadians(int indicatorIndex) {
    final sign = clockwise ? -1 : 1;
    return startAngle + sign * indicatorIndex * 2 * math.pi / indicatorCount;
  }
}
