import 'dart:math' as math;

import 'package:echarts_flutter/src/series/point_sampling.dart';
import 'package:flutter_test/flutter_test.dart';

/// Contract of the ordered point-list sampler.
///
/// **Invariants**
/// - Every mode keeps the first and last points;
/// - Output points all come from the input, with `sourceIndex` pointing at input list indices;
/// - Output `dx` is strictly increasing, or it falls back to the original list;
/// - `targetCount` is clamped internally to `[2, points.length]`.
void main() {
  /// Generate `count` points with strictly increasing x.
  List<Offset> orderedPoints(int count) {
    return List<Offset>.generate(
      count,
      (int i) => Offset(i.toDouble(), math.sin(i / 7) * 10 + i % 13),
    );
  }

  group('samplePoints / lttb', () {
    test('1,000 points sampled to 100 points: keep the first and last, dx increasing, points from the input', () {
      final List<Offset> points = orderedPoints(1000);

      final List<SampledPoint> sampled = samplePoints(
        points,
        mode: PointSamplingMode.lttb,
        targetCount: 100,
      );

      expect(sampled, hasLength(100));
      expect(sampled.first.point, points.first);
      expect(sampled.first.sourceIndex, 0);
      expect(sampled.last.point, points.last);
      expect(sampled.last.sourceIndex, points.length - 1);

      for (int i = 1; i < sampled.length; i++) {
        expect(
          sampled[i].point.dx,
          greaterThan(sampled[i - 1].point.dx),
          reason: 'sampled point $i must have x strictly greater than the previous one',
        );
      }

      for (final SampledPoint point in sampled) {
        expect(point.sourceIndex, inInclusiveRange(0, points.length - 1));
        expect(point.point, points[point.sourceIndex]);
      }
    });

    test('LTTB keeps spikes instead of simple equal-interval sampling', () {
      final List<Offset> points = List<Offset>.generate(
        120,
        (int i) => Offset(i.toDouble(), i == 77 ? 1000 : 0),
      );

      final List<SampledPoint> sampled = samplePoints(
        points,
        mode: PointSamplingMode.lttb,
        targetCount: 20,
      );

      expect(sampled, hasLength(20));
      expect(
        sampled.map((SampledPoint p) => p.sourceIndex),
        contains(77),
      );
    });
  });

  group('samplePoints / average', () {
    test('4 points sampled to 3 points: first + last + middle-bucket mean, x takes the last point in the bucket', () {
      final List<Offset> points = <Offset>[
        const Offset(0, 0),
        const Offset(1, 10),
        const Offset(2, 20),
        const Offset(3, 30),
      ];

      final List<SampledPoint> sampled = samplePoints(
        points,
        mode: PointSamplingMode.average,
        targetCount: 3,
      );

      expect(sampled, hasLength(3));
      expect(sampled[0].point, const Offset(0, 0));
      expect(sampled[0].sourceIndex, 0);
      expect(sampled[1].point, const Offset(2, 15));
      expect(sampled[1].sourceIndex, 2);
      expect(sampled[2].point, const Offset(3, 30));
      expect(sampled[2].sourceIndex, 3);
    });

    test('10 points sampled to 4 points: the two middle buckets take the mean y', () {
      final List<Offset> points = List<Offset>.generate(
        10,
        (int i) => Offset(i.toDouble(), i.toDouble() * 10),
      );

      final List<SampledPoint> sampled = samplePoints(
        points,
        mode: PointSamplingMode.average,
        targetCount: 4,
      );

      expect(sampled, hasLength(4));
      // Middle points 1..8 split into two buckets: [1,2,3,4] and [5,6,7,8].
      expect(sampled[1].point, const Offset(4, 25));
      expect(sampled[1].sourceIndex, 4);
      expect(sampled[2].point, const Offset(8, 65));
      expect(sampled[2].sourceIndex, 8);
      expect(sampled.last.point, points.last);
    });
  });

  group('samplePoints / boundaries', () {
    test('targetCount < 3 returns only the first and last', () {
      final List<Offset> points = orderedPoints(5);

      for (final int target in <int>[-1, 0, 1, 2]) {
        final List<SampledPoint> sampled = samplePoints(
          points,
          mode: PointSamplingMode.lttb,
          targetCount: target,
        );
        expect(sampled, hasLength(2), reason: 'targetCount=$target should clamp to 2');
        expect(sampled.first.point, points.first);
        expect(sampled.last.point, points.last);
      }
    });

    test('non-strictly-increasing x input returns as-is and keeps sourceIndex', () {
      final List<Offset> points = <Offset>[
        const Offset(0, 0),
        const Offset(2, 10),
        const Offset(1, 20),
        const Offset(3, 30),
      ];

      for (final PointSamplingMode mode in PointSamplingMode.values) {
        final List<SampledPoint> sampled = samplePoints(
          points,
          mode: mode,
          targetCount: 2,
        );
        expect(sampled, hasLength(points.length));
        for (int i = 0; i < points.length; i++) {
          expect(sampled[i].point, points[i]);
          expect(sampled[i].sourceIndex, i);
        }
      }
    });

    test('duplicate x values also fall back to the original list', () {
      final List<Offset> points = <Offset>[
        const Offset(0, 0),
        const Offset(1, 10),
        const Offset(1, 20),
      ];

      final List<SampledPoint> sampled = samplePoints(
        points,
        mode: PointSamplingMode.average,
        targetCount: 2,
      );

      expect(sampled.map((SampledPoint p) => p.point), points);
    });

    test('points.length <= targetCount returns as-is', () {
      final List<Offset> points = orderedPoints(6);

      for (final PointSamplingMode mode in PointSamplingMode.values) {
        final List<SampledPoint> sampled = samplePoints(
          points,
          mode: mode,
          targetCount: 6,
        );
        expect(sampled, hasLength(6));
        for (int i = 0; i < points.length; i++) {
          expect(sampled[i].point, points[i]);
          expect(sampled[i].sourceIndex, i);
        }
      }
    });

    test('empty and single-point inputs do not crash', () {
      expect(
        samplePoints(
          const <Offset>[],
          mode: PointSamplingMode.lttb,
          targetCount: 10,
        ),
        isEmpty,
      );

      final List<SampledPoint> single = samplePoints(
        const <Offset>[Offset(1, 2)],
        mode: PointSamplingMode.average,
        targetCount: 10,
      );
      expect(single, hasLength(1));
      expect(single.single.point, const Offset(1, 2));
      expect(single.single.sourceIndex, 0);
    });
  });
}
