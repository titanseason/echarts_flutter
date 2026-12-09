import 'dart:math' as math;
import 'dart:ui' show Offset, Path, PathFillType, Rect;

/// Polar-coordinate geometry paths: arcs / annular sectors.
///
/// Angles uniformly use **math angles** (degrees, 0° points right, counter-clockwise positive), converted internally to
/// canvas angles (y axis down, positive angles visually clockwise): `canvas = -math`.
///
/// Shared by polar axis geometry and the sector elements of `bar` / `line`, so the angle conversion is not written twice.
/// Does not depend on Widget / BuildContext.
class PolarPath {
  const PolarPath._();

  /// Stroke path for a full circle / an arc segment.
  ///
  /// [startDeg] / [endDeg] only need the same sign; when `|end - start| >= 360` it degenerates to a full circle.
  static Path arc({
    required Offset center,
    required double radius,
    required double startDeg,
    required double endDeg,
  }) {
    final path = Path();
    if (radius <= 0) return path;
    final span = endDeg - startDeg;
    if (span.abs() >= 359.999) {
      path.addOval(Rect.fromCircle(center: center, radius: radius));
      return path;
    }
    path.addArc(
      Rect.fromCircle(center: center, radius: radius),
      _canvas(startDeg),
      _canvas(span),
    );
    return path;
  }

  /// Annular sector (`bar` / splitArea).
  ///
  /// When [innerRadius] is 0 it is a solid sector; for a full circle, even-odd combined inner/outer circles are used
  /// to avoid the seam `arcTo` produces at 360°.
  static Path sector({
    required Offset center,
    required double innerRadius,
    required double radius,
    required double startDeg,
    required double endDeg,
  }) {
    final path = Path();
    if (radius <= 0) return path;
    final inner = innerRadius.clamp(0.0, radius).toDouble();
    final span = endDeg - startDeg;
    if (span.abs() < 1e-9) return path;
    if (span.abs() >= 359.999 && inner <= 0) {
      path.addOval(Rect.fromCircle(center: center, radius: radius));
      return path;
    }
    if (span.abs() >= 359.999) {
      path.fillType = PathFillType.evenOdd;
      path.addOval(Rect.fromCircle(center: center, radius: radius));
      path.addOval(Rect.fromCircle(center: center, radius: inner));
      return path;
    }

    final outerRect = Rect.fromCircle(center: center, radius: radius);
    final innerRect = Rect.fromCircle(center: center, radius: inner);
    path.moveTo(
      center.dx + radius * math.cos(_rad(startDeg)),
      center.dy - radius * math.sin(_rad(startDeg)),
    );
    path.arcTo(outerRect, _canvas(startDeg), _canvas(span), false);
    if (inner > 0) {
      path.lineTo(
        center.dx + inner * math.cos(_rad(endDeg)),
        center.dy - inner * math.sin(_rad(endDeg)),
      );
      path.arcTo(innerRect, _canvas(endDeg), -_canvas(span), false);
    } else {
      path.lineTo(center.dx, center.dy);
    }
    path.close();
    return path;
  }

  /// Math angle (degrees) → canvas radians.
  static double _canvas(double degrees) => -degrees * math.pi / 180;

  /// Math angle (degrees) → radians (for hand-computed endpoints).
  static double _rad(double degrees) => degrees * math.pi / 180;
}
