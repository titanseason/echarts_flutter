import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Ordered point list sampling modes.
enum PointSamplingMode {
  /// Largest-Triangle-Three-Buckets: picks representative points by triangle area, keeping peaks.
  lttb,

  /// Takes the y mean per x bucket; good for showing trends rather than details.
  average,
}

/// The sampling result: coordinates + that coordinate's index in the input list.
///
/// [sourceIndex] always points at the input `points` index, letting the caller map back to the original data
/// (e.g. data item indexes before/after a coordinate transform).
class SampledPoint {
  const SampledPoint(this.point, this.sourceIndex);

  /// The sampled coordinates.
  final Offset point;

  /// The index in the input point list.
  final int sourceIndex;

  @override
  String toString() => 'SampledPoint($point, $sourceIndex)';
}

/// Samples the ordered point list [points] down to at most [targetCount] points.
///
/// Contract:
/// - every mode keeps the first and last points;
/// - [targetCount] is internally clamped to `[2, points.length]`;
/// - output points' x must be strictly increasing; if the input x is not strictly increasing, or the sampling result
///   cannot stay strictly increasing, return the whole input list as-is to avoid producing illegal geometry;
/// - when `points.length <= targetCount`, return as-is.
List<SampledPoint> samplePoints(
  List<Offset> points, {
  required PointSamplingMode mode,
  required int targetCount,
}) {
  final int count = points.length;
  if (count == 0) {
    return const <SampledPoint>[];
  }
  if (count <= 2 || count <= targetCount) {
    return _identity(points);
  }
  // When the input x is not strictly increasing, any sampling could produce folded segments; give up sampling directly.
  if (!_isStrictlyIncreasingX(points)) {
    return _identity(points);
  }

  final int clamped = targetCount < 2
      ? 2
      : (targetCount > count ? count : targetCount);
  final List<SampledPoint> sampled = mode == PointSamplingMode.lttb
      ? _sampleLttb(points, clamped)
      : _sampleAverage(points, clamped);

  if (!_isResultStrictlyIncreasingX(sampled)) {
    return _identity(points);
  }
  return sampled;
}

/// Wraps the input point list as-is, with `sourceIndex` being the input index.
List<SampledPoint> _identity(List<Offset> points) {
  return List<SampledPoint>.generate(
    points.length,
    (int i) => SampledPoint(points[i], i),
  );
}

/// Whether the input point list's x is strictly increasing.
bool _isStrictlyIncreasingX(List<Offset> points) {
  for (int i = 1; i < points.length; i++) {
    if (points[i].dx <= points[i - 1].dx) {
      return false;
    }
  }
  return true;
}

/// Whether the sampling result's x is strictly increasing.
bool _isResultStrictlyIncreasingX(List<SampledPoint> points) {
  for (int i = 1; i < points.length; i++) {
    if (points[i].point.dx <= points[i - 1].point.dx) {
      return false;
    }
  }
  return true;
}

/// Standard LTTB: besides the first and last points, split into `targetCount - 2` buckets,
/// picking per bucket the point forming the largest triangle area with "the previous picked point + the next bucket's mean point".
List<SampledPoint> _sampleLttb(List<Offset> points, int targetCount) {
  final int count = points.length;
  final int middleCount = targetCount - 2;
  if (middleCount <= 0) {
    return <SampledPoint>[
      SampledPoint(points.first, 0),
      SampledPoint(points.last, count - 1),
    ];
  }

  final double every = (count - 2) / middleCount;
  final List<SampledPoint> result = <SampledPoint>[
    SampledPoint(points.first, 0),
  ];
  int anchorIndex = 0;

  for (int bucket = 0; bucket < middleCount; bucket++) {
    // The next bucket's mean point, used as one vertex of the triangle.
    final int avgStart = math.min(count - 1, (every * (bucket + 1)).floor() + 1);
    final int avgEnd = math.min(count, (every * (bucket + 2)).floor() + 1);
    double avgX;
    double avgY;
    if (avgEnd > avgStart) {
      double sumX = 0;
      double sumY = 0;
      for (int i = avgStart; i < avgEnd; i++) {
        sumX += points[i].dx;
        sumY += points[i].dy;
      }
      final double length = (avgEnd - avgStart).toDouble();
      avgX = sumX / length;
      avgY = sumY / length;
    } else {
      avgX = points.last.dx;
      avgY = points.last.dy;
    }

    // The current bucket's candidate point range [rangeStart, rangeEnd).
    final int rangeStart = math.min(count - 1, (every * bucket).floor() + 1);
    final int rangeEnd = math.min(count - 1, (every * (bucket + 1)).floor() + 1);
    final Offset anchor = points[anchorIndex];

    double maxArea = -1;
    int selectedIndex = rangeStart;
    for (int i = rangeStart; i < rangeEnd; i++) {
      final double area =
          ((anchor.dx - avgX) * (points[i].dy - anchor.dy) -
                  (anchor.dx - points[i].dx) * (avgY - anchor.dy))
              .abs();
      if (area > maxArea) {
        maxArea = area;
        selectedIndex = i;
      }
    }
    anchorIndex = selectedIndex;
    result.add(SampledPoint(points[selectedIndex], selectedIndex));
  }

  result.add(SampledPoint(points.last, count - 1));
  return result;
}

/// Mean sampling: besides the first and last points, bucket by x, take the bucket's y mean, take the bucket's last point for x,
/// with `sourceIndex` pointing at the bucket's last point.
List<SampledPoint> _sampleAverage(List<Offset> points, int targetCount) {
  final int count = points.length;
  final int middleCount = targetCount - 2;
  if (middleCount <= 0) {
    return <SampledPoint>[
      SampledPoint(points.first, 0),
      SampledPoint(points.last, count - 1),
    ];
  }

  final double every = (count - 2) / middleCount;
  final List<SampledPoint> result = <SampledPoint>[
    SampledPoint(points.first, 0),
  ];

  for (int bucket = 0; bucket < middleCount; bucket++) {
    final int start = math.min(count - 2, (every * bucket).floor() + 1);
    final int end = math.min(count - 1, (every * (bucket + 1)).floor() + 1);
    // When float error leaves a bucket empty, swallow at least one point so the output point count matches the target.
    final int bucketEnd = math.max(end, start + 1);
    double sumY = 0;
    for (int i = start; i < bucketEnd; i++) {
      sumY += points[i].dy;
    }
    final int lastIndex = bucketEnd - 1;
    result.add(SampledPoint(
      Offset(points[lastIndex].dx, sumY / (bucketEnd - start)),
      lastIndex,
    ));
  }

  result.add(SampledPoint(points.last, count - 1));
  return result;
}
