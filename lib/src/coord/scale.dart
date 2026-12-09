import 'tick.dart';

/// Minimal contract for a one-dimensional scale: data domain → normalized `[0, 1]` → data domain.
///
/// Normalized values are not clipped (out-of-range data maps outside `[0, 1]`); whether to clip is decided by the render layer
/// (ECharts does the same: `scaleMapper` does not clamp; clipping happens at the axis / clip region).
///
/// The coordinate layer does not depend on the Flutter Widget layer: implementers only do pure numeric computation.
abstract class Scale {
  /// Lower bound of the data domain (used for mapping; **not** the “nice” boundary after expansion).
  num get min;

  /// Upper bound of the data domain (same as [min]).
  num get max;

  /// Maps a data value to `[0, 1]`; out-of-range values are not clipped.
  double normalize(num value);

  /// The inverse of [normalize]; [t] may be outside `[0, 1]`.
  num invert(double t);

  /// Generates ticks, in ascending order.
  ///
  /// [count] overrides the `splitNumber` from construction (equivalent to temporarily using a different segment count);
  /// if an `interval` was explicitly given at construction, [count] does not change the step.
  List<Tick> ticks({int? count});
}
