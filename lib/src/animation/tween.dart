import 'dart:ui' show Color, Offset, Path;

/// Tween interface: maps a normalized progress `t` (usually in `[0, 1]`) to a target value.
///
/// Pure computation only, holding no mutable state, so it can be shared across objects;
/// when and how far to advance is decided by [Animator].
abstract class Tween<T> {
  /// Returns the value at progress `t`.
  ///
  /// `t` may exceed `[0, 1]` (some easing curves overshoot); implementations must not clamp it.
  T lerp(double t);
}

/// Linear `double` tween.
class DoubleTween implements Tween<double> {
  const DoubleTween(this.begin, this.end);

  final double begin;
  final double end;

  @override
  double lerp(double t) => begin + (end - begin) * t;
}

/// Per-channel linear `Color` tween, delegating to `Color.lerp` for per-channel interpolation in sRGB space.
class ColorTween implements Tween<Color> {
  const ColorTween(this.begin, this.end);

  final Color begin;
  final Color end;

  @override
  Color lerp(double t) => Color.lerp(begin, end, t)!;
}

/// `Path` tween.
///
/// **Heuristic check (known limitation)**: `dart:ui`'s `Path` exposes neither its command sequence nor
/// a `Path.lerp`, so true structured morph interpolation is impossible. The check used here is:
/// both paths have exactly **1 contour**, and the difference in `computeMetrics().first.length`
/// (total contour length) is `< 0.5`. Once satisfied, points are sampled at equal arc-length intervals, linearly interpolated,
/// and rejoined into a polyline path with `lineTo`. Therefore:
///
/// * Curves (arcs, Beziers) are discretized into polylines, with the sample count taken from
///   `[12, 96]` by contour length: short paths are coarser, long paths finer, and corners may show at extreme zooms;
/// * paths with different shapes but similar contour lengths are still judged interpolable, which may produce morphing noise;
/// * when the contours run in opposite directions (one clockwise, one counter-clockwise), the point order mismatches and the morph crosses over;
/// * real morph animation needs (e.g. two polylines with very different lengths) are judged non-interpolable.
///
/// When any condition fails, or either side is `null`, [lerp] returns `null`,
/// and the caller falls back to a "fade out, fade in" instead of morphing.
///
/// The return value is independent of `t`: once the check passes, every `t` (including `0` / `1`) returns the morphed path,
/// and once it fails, every `t` returns `null`. Callers can therefore decide up front, when the animation starts,
/// whether to morph or fade, with no mid-animation jumps.
class PathTween implements Tween<Path?> {
  const PathTween(this.begin, this.end);

  final Path? begin;
  final Path? end;

  /// Threshold for the total-contour-length difference, in the same units as the path coordinates.
  static const double _lengthTolerance = 0.5;

  /// Lower / upper bound for the sample count.
  static const int _minSamples = 12;
  static const int _maxSamples = 96;

  @override
  Path? lerp(double t) {
    final start = begin;
    final finish = end;
    if (start == null || finish == null) return null;
    final startLength = _singleContourLength(start);
    final finishLength = _singleContourLength(finish);
    if (startLength == null || finishLength == null) return null;
    if ((startLength - finishLength).abs() >= _lengthTolerance) return null;

    // The check must run before the endpoint shortcut: otherwise a non-interpolable path would return
    // the real path at t=0 / t=1 and null in between, making one animation jump between "morph" and "fade".
    // When interpolable, the endpoints also go through sampling, avoiding a "precise curve → polyline" jump.
    final samples = _sampleCount((startLength + finishLength) / 2);
    final startPoints = _samplePoints(start, samples);
    final finishPoints = _samplePoints(finish, samples);
    final first = _mix(startPoints.first, finishPoints.first, t);
    final path = Path()..moveTo(first.dx, first.dy);
    for (var i = 1; i < samples; i++) {
      final point = _mix(startPoints[i], finishPoints[i], t);
      path.lineTo(point.dx, point.dy);
    }
    if (_isClosed(start) && _isClosed(finish)) path.close();
    return path;
  }

  /// Returns the total length of the single contour; returns `null` for 0 or more than 1 contour.
  static double? _singleContourLength(Path path) {
    double? length;
    for (final metric in path.computeMetrics()) {
      // A second contour means multiple contours; exit early.
      if (length != null) return null;
      length = metric.length;
    }
    return length;
  }

  static bool _isClosed(Path path) => path.computeMetrics().first.isClosed;

  static int _sampleCount(double length) {
    final estimated = (length / 3).ceil();
    if (estimated < _minSamples) return _minSamples;
    if (estimated > _maxSamples) return _maxSamples;
    return estimated;
  }

  /// Takes [count] points at equal arc-length intervals along the single contour (including both ends).
  static List<Offset> _samplePoints(Path path, int count) {
    final metric = path.computeMetrics().first;
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final u = i / (count - 1);
      final tangent = metric.getTangentForOffset(metric.length * u);
      points.add(tangent?.position ?? Offset.zero);
    }
    return points;
  }

  static Offset _mix(Offset a, Offset b, double t) =>
      Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t);
}
