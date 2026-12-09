import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'category_scale.dart';
import 'scale.dart';

/// Polar coordinate system: data values → `Scale` normalization `[0, 1]` → pixel points around the center.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/polar/Polar.ts#coordToPoint` (angles in **degrees**, y pixel axis inverted)
/// - `src/coord/polar/AngleAxis.ts` (angle-axis extent is `[startAngle, endAngle]`)
/// - `src/coord/polar/polarCreator.ts#setAxis` (`endAngle` defaults to start ± 360)
///
/// **Invariants**
/// - Angle 0° points right (+x), 90° points up: `x = cx + r*cos(a)`,
///   `y = cy - r*sin(a)`, consistent with `CartesainCoord`'s inverted y axis.
/// - The angle-axis scale is normalized first, then mapped linearly onto `[startAngle, endAngle]`; so
///   [angleScale]'s domain does not have to be `[0, 360]` (e.g. `[0, 12]` meaning “months” also works).
/// - Radius is `r = innerRadius + radiusScale.normalize(v) * (radius - innerRadius)`,
///   with out-of-range values unclipped (consistent with the `Scale.normalize` contract; clipping is the render layer's job).
/// - By default `startAngle == 0` and [endAngle] is not given:
///   `inverse == false` → `endAngle = 360` (growing counterclockwise);
///   `inverse == true` → `endAngle = -360` (growing clockwise), fully consistent with the old contract.
///   ECharts polar coordinates default to `startAngle: 90` and `clockwise: true`, converted by
///   `PolarCoord`'s caller into `[90, -270]` from the axis configuration.
/// - Category-axis `boundaryGap` follows the same convention as `CartesainCoord`: `(i + 0.5) / count`,
///   so when `angleBoundaryGap` / `radiusBoundaryGap` are `true`, the first/last categories do not
///   hug the two ends of the coordinate system.
///
/// **Layering**: only depends on `dart:ui`'s `Offset`, not on Widget / BuildContext.
class PolarCoord {
  /// Creates a polar coordinate system.
  ///
  /// When [endAngle] is not given, it is derived from [inverse] (see the class comment); when given explicitly,
  /// `[startAngle, endAngle]` is used directly and [inverse] no longer participates in angle mapping.
  /// [innerRadius] defaults to `0` (a solid circle); when greater than 0, the radius axis’s start maps to the inner circle,
  /// forming a ring-shaped polar coordinate system.
  PolarCoord({
    required this.center,
    required this.radius,
    required this.angleScale,
    required this.radiusScale,
    this.innerRadius = 0,
    this.startAngle = 0,
    double? endAngle,
    this.inverse = false,
    this.radiusInverse = false,
    this.angleBoundaryGap = false,
    this.radiusBoundaryGap = false,
    this.angleAxisIndex = 0,
    this.radiusAxisIndex = 0,
  })  : endAngle = endAngle ?? startAngle + (inverse ? -360 : 360),
        assert(radius >= 0, 'radius must be >= 0'),
        assert(innerRadius >= 0, 'innerRadius must be >= 0');

  /// Center pixel coordinates.
  final Offset center;

  /// Outer pixel radius of the radius axis (the radius when `radiusScale`'s normalized value is 1).
  final double radius;

  /// Inner pixel radius of the radius axis (the radius when the normalized value is 0); defaults to 0.
  final double innerRadius;

  /// Angle-axis scale; its `min..max` represents **one whole angle-axis range** (usually a full circle).
  ///
  /// Data values are [Scale.normalize]d first, then mapped linearly onto `[startAngle, endAngle]`.
  /// Must be a non-zero span (or `normalize` degrades to 0).
  final Scale angleScale;

  /// Radius-axis scale.
  final Scale radiusScale;

  /// Angle-axis start (degrees); ECharts defaults to 90°.
  final double startAngle;

  /// Angle-axis end (degrees); defaults to `startAngle ± 360` derived from [inverse].
  final double endAngle;

  /// Whether to flip the angle direction (old contract: `t → 1 - t`).
  ///
  /// Only participates in derivation when [endAngle] is not explicitly given; an explicit `[startAngle, endAngle]`
  /// already encodes the direction.
  final bool inverse;

  /// Whether to flip the radius direction (ECharts `radiusAxis.inverse`).
  final bool radiusInverse;

  /// Whether the angle-axis category axis uses `boundaryGap` (half-step offset).
  final bool angleBoundaryGap;

  /// Whether the radius-axis category axis uses `boundaryGap`.
  final bool radiusBoundaryGap;

  /// Angle-axis index (always 0 for a single polar coordinate, used for interaction attribution).
  final int angleAxisIndex;

  /// Radius-axis index (always 0 for a single polar coordinate).
  final int radiusAxisIndex;

  /// Signed span of the angle axis from start to end (degrees).
  double get angleSpan => endAngle - startAngle;

  /// Angle value + radius value → pixel point.
  Offset toPixel(num angleValue, num radiusValue) {
    final radian = angleDegrees(angleValue) * math.pi / 180;
    final r = radiusPixels(radiusValue);
    return Offset(
      center.dx + r * math.cos(radian),
      // The pixel y axis points downward, opposite to the math direction.
      center.dy - r * math.sin(radian),
    );
  }

  /// Angle-axis data value → angle (degrees), with category half-step offset and `[startAngle, endAngle]`
  /// direction handled. Exposed to consumers that need “angles, not just pixels”, such as axis geometry / bar sectors.
  double angleDegrees(num value) {
    var t = angleScale.normalize(value);
    if (angleScale is CategoryScale) {
      final count = (angleScale as CategoryScale).count;
      if (count > 0) {
        // ECharts `polarCreator.updatePolarScale`: when a category angle axis's `boundaryGap`
        // is false, the extent end is pulled back by one bandwidth, so data indices map to
        // `i / count` rather than `i / (count - 1)`.
        t = angleBoundaryGap
            ? (t * (count - 1) + 0.5) / count
            : t * (count - 1) / count;
      }
    }
    return angleDegreesAt(t);
  }

  /// Angle-axis normalized position `t` (`0..1`) → angle (degrees).
  double angleDegreesAt(double t) => startAngle + angleSpan * t;

  /// Angle-axis normalized position `t` (`0..1`) → pixel point (radius taken as the outer circle).
  Offset pointAtFraction(double t) => pointAt(t, 1);

  /// Normalized positions `(angleT, radiusT)` → pixel point.
  Offset pointAt(double angleT, double radiusT) {
    final radian = angleDegreesAt(angleT) * math.pi / 180;
    final r = radiusPixelsAt(radiusT);
    return Offset(
      center.dx + r * math.cos(radian),
      center.dy - r * math.sin(radian),
    );
  }

  /// Radius value → pixel radius.
  double radiusPixels(num value) {
    final t = _normalize(radiusScale, value, radiusBoundaryGap);
    return radiusPixelsAt(t);
  }

  /// Normalized radius `t` (`0..1`) → pixel radius.
  double radiusPixelsAt(double t) {
    final flipped = radiusInverse ? 1 - t : t;
    return innerRadius + flipped * (radius - innerRadius);
  }

  /// Angle-axis category bandwidth (degrees); non-null **only** for category + `boundaryGap`.
  ///
  /// Same dimension as ECharts' `Axis#getBandWidth`: `|angleSpan| / count`.
  double? get angleBandWidth {
    if (!angleBoundaryGap || angleScale is! CategoryScale) return null;
    final count = (angleScale as CategoryScale).count;
    if (count <= 0) return null;
    return angleSpan.abs() / count;
  }

  /// Radius-axis category bandwidth (px); non-null **only** for category + `boundaryGap`.
  double? get radiusBandWidth {
    if (!radiusBoundaryGap || radiusScale is! CategoryScale) return null;
    final count = (radiusScale as CategoryScale).count;
    if (count <= 0) return null;
    return (radius - innerRadius) / count;
  }

  /// Whether the point falls inside the ring (including boundaries). Used by tooltip to select the coordinate system.
  bool contains(Offset point) {
    final dx = point.dx - center.dx;
    final dy = point.dy - center.dy;
    final distance = math.sqrt(dx * dx + dy * dy);
    return distance <= radius + 1e-6 && distance >= innerRadius - 1e-6;
  }

  /// Whether the point falls inside the ring and its angle falls within `[startAngle, endAngle]`.
  ///
  /// Equivalent to [contains] for a full circle; for a partial circle (explicit `endAngle`), additionally cuts off points outside the arc,
  /// preventing line / scatter from drawing outside the arc segment.
  bool containsPoint(Offset point) =>
      contains(point) && containsAngle(angleOfPixel(point));

  /// Whether an angle (degrees, `0..360`) falls within the angle-axis interval.
  bool containsAngle(double degrees) {
    final span = angleSpan.abs();
    if (span >= 359.999) return true;
    final lo = math.min(startAngle, endAngle);
    final hi = math.max(startAngle, endAngle);
    var angle = degrees % 360;
    for (var turn = -2; turn <= 2; turn++) {
      final value = angle + turn * 360;
      if (value >= lo - 1e-6 && value <= hi + 1e-6) return true;
    }
    return false;
  }

  /// Pixel point → angle (degrees, `0..360`, with 0° pointing right and counterclockwise positive).
  double angleOfPixel(Offset point) {
    final degrees =
        math.atan2(center.dy - point.dy, point.dx - center.dx) * 180 / math.pi;
    return degrees < 0 ? degrees + 360 : degrees;
  }

  /// Pixel point → angle-axis data value (approximate inverse).
  ///
  /// Only used when the angle axis is a continuous scale; category axes return the nearest index (rounded by the caller).
  /// When the pixel falls exactly on the center, the angle is undefined and [startAngle] is returned.
  num angleValueOfPixel(Offset point) {
    if (point == center) return _invertAt(angleScale, 0.0);
    var degrees = angleOfPixel(point);
    // Fold a `[0, 360)` angle into the `[startAngle, endAngle]` interval.
    final lo = math.min(startAngle, endAngle);
    final hi = math.max(startAngle, endAngle);
    while (degrees < lo) {
      degrees += 360;
    }
    while (degrees > hi && degrees - 360 >= lo) {
      degrees -= 360;
    }
    final t = angleSpan == 0 ? 0.0 : (degrees - startAngle) / angleSpan;
    if (angleScale is CategoryScale) {
      final count = (angleScale as CategoryScale).count;
      if (count <= 0) return 0;
      // Category angle axis: with boundaryGap, category centers are at `(i + 0.5) / count`, so the inverse uses
      // floor; without a gap, categories sit at `i / count`, so rounding suffices.
      final scaled = t * count;
      final index = angleBoundaryGap ? scaled.floor() : scaled.round();
      return index.clamp(0, count - 1);
    }
    return _invertAt(angleScale, t);
  }

  /// Normalization + category half-step offset + radius flipping.
  static double _normalize(Scale scale, num value, bool boundaryGap) {
    var t = scale.normalize(value);
    if (boundaryGap && scale is CategoryScale) {
      final count = scale.count;
      if (count > 0) {
        t = (t * (count - 1) + 0.5) / count;
      }
    }
    return t;
  }

  /// Inverse of the normalized value; category axes are clamped to the legal index range.
  static num _invertAt(Scale scale, double t) {
    final clamped = t.clamp(0.0, 1.0);
    final value = scale.invert(clamped);
    if (scale is CategoryScale) {
      return (value.round()).clamp(0, math.max(0, scale.count - 1));
    }
    return value;
  }
}
