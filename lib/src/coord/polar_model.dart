import 'dart:math' as math;

/// Polar layout configuration: center and radius.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/polar/PolarModel.ts` (`center: ['50%', '50%']`, 
///   `radius: '80%'`）
/// - `src/coord/polar/polarCreator.ts#resizePolar` (percentages relative to
///   `api.getWidth() / getHeight()`; radius percentages relative to
///   `min(width, height) / 2`）
///
/// **Invariants**
/// - [centerX] / [centerY] are relative to the whole canvas (not the `grid`’s `plotRect`);
/// - Percentages are interpreted as `0..100`, consistent with ECharts' `parsePercent`;
/// - [radius] is the outer circle, [innerRadius] is the inner circle; `radius` defaults to `'80%'`,
///   `innerRadius` defaults to 0;
/// - Numbers (non-percentages) are interpreted as pixels, same as ECharts.
class PolarModel {
  /// Creates a polar configuration.
  const PolarModel({
    this.centerX = const PolarLength.percent(50),
    this.centerY = const PolarLength.percent(50),
    this.radius = const PolarLength.percent(80),
    this.innerRadius = const PolarLength.pixels(0),
  });

  /// Center x (canvas width is the percentage base).
  final PolarLength centerX;

  /// Center y (canvas height is the percentage base).
  final PolarLength centerY;

  /// Outer radius (`min(width, height) / 2` is the percentage base).
  final PolarLength radius;

  /// Inner radius; defaults to 0 (a solid circle).
  final PolarLength innerRadius;

  /// Center pixel x coordinate.
  double centerXDx(double chartWidth) => centerX.resolve(chartWidth);

  /// Center pixel y coordinate.
  double centerYDy(double chartHeight) => centerY.resolve(chartHeight);

  /// Outer pixel radius.
  double radiusPixels(double chartWidth, double chartHeight) =>
      radius.resolve(math.min(chartWidth, chartHeight) / 2);

  /// Inner pixel radius.
  double innerRadiusPixels(double chartWidth, double chartHeight) =>
      innerRadius.resolve(math.min(chartWidth, chartHeight) / 2);
}

/// A length in polar coordinates: a percentage or pixels.
class PolarLength {
  /// Creates a length.
  const PolarLength(this.value, {required this.isPercent});

  /// Percentage length (`50` means `50%`).
  const PolarLength.percent(this.value) : isPercent = true;

  /// Pixel length.
  const PolarLength.pixels(this.value) : isPercent = false;

  /// The raw number.
  final double value;

  /// `true` means [value] is a percentage (`0..100`); otherwise it is pixels.
  final bool isPercent;

  /// Resolves to pixels by [extent]; percentages take `value / 100 * extent`.
  double resolve(double extent) => isPercent ? value / 100 * extent : value;

  @override
  bool operator ==(Object other) =>
      other is PolarLength &&
      other.value == value &&
      other.isPercent == isPercent;

  @override
  int get hashCode => Object.hash(value, isPercent);

  @override
  String toString() => isPercent ? '$value%' : '${value}px';
}
