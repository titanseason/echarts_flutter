import 'dart:math' as math;

import 'package:echarts_flutter/src/coord/linear_scale.dart';
import 'package:echarts_flutter/src/coord/polar_coord.dart';
import 'package:echarts_flutter/src/coord/radar_coord.dart';
import 'package:echarts_flutter/src/coord/scale.dart';
import 'package:flutter_test/flutter_test.dart';

/// Polar / radar coordinate mapping: data -> `Scale` normalization -> pixels around the center.
///
/// Reference: `.refs/echarts/src/coord/polar/Polar.ts#coordToPoint`,
/// `.refs/echarts/src/coord/radar/Radar.ts#dataToPoint`.
///
/// **Invariants**
/// - Angle unit is **degrees**; 0° points right (+x), and the y pixel axis is inverted (`y = cy - r*sin(a)`).
/// - polar defaults (`inverse: false`) to angles growing **counterclockwise** (0° right, 90° up);
///   `inverse: true` flips to clockwise (equivalent to extent changing from `[0, 360]` to `[360, 0]`).
/// - radar defaults to starting from straight up (π/2), arranged **counterclockwise** (ECharts `clockwise: false`);
///   `clockwise: true` is clockwise.
void main() {
  PolarCoord buildPolar({
    Scale? angleScale,
    bool inverse = false,
  }) =>
      PolarCoord(
        center: const Offset(100, 100),
        radius: 50,
        angleScale: angleScale ?? LinearScale(min: 0, max: 360),
        radiusScale: LinearScale(min: 0, max: 10),
        inverse: inverse,
      );

  group('PolarCoord', () {
    test('polar maps angle and radius with flipped y', () {
      final p = buildPolar();
      final right = p.toPixel(0, 10);
      expect(right.dx, closeTo(150, 1e-6));
      expect(right.dy, closeTo(100, 1e-6));

      final top = p.toPixel(90, 10);
      expect(top.dx, closeTo(100, 1e-6));
      expect(top.dy, closeTo(50, 1e-6));
    });

    test('radius zero is the center', () {
      final p = buildPolar();
      final point = p.toPixel(123, 0);
      expect(point.dx, closeTo(100, 1e-6));
      expect(point.dy, closeTo(100, 1e-6));
    });

    test('inverse flips the angle direction', () {
      final p = buildPolar(inverse: true);
      // 90° lands at 270° after flipping: straight below.
      final bottom = p.toPixel(90, 10);
      expect(bottom.dx, closeTo(100, 1e-6));
      expect(bottom.dy, closeTo(150, 1e-6));
      // 0° flips to 360°, still pointing right.
      final right = p.toPixel(0, 10);
      expect(right.dx, closeTo(150, 1e-6));
      expect(right.dy, closeTo(100, 1e-6));
    });
    test('angleScale min..max spans one full turn', () {
      // 12 units make a full turn: 3 -> 90°, 6 -> 180°, 9 -> 270°.
      final p = buildPolar(angleScale: LinearScale(min: 0, max: 12));
      final right = p.toPixel(0, 10);
      expect(right.dx, closeTo(150, 1e-6));
      expect(right.dy, closeTo(100, 1e-6));

      final top = p.toPixel(3, 10);
      expect(top.dx, closeTo(100, 1e-6));
      expect(top.dy, closeTo(50, 1e-6));

      final left = p.toPixel(6, 10);
      expect(left.dx, closeTo(50, 1e-6));
      expect(left.dy, closeTo(100, 1e-6));

      final bottom = p.toPixel(9, 10);
      expect(bottom.dx, closeTo(100, 1e-6));
      expect(bottom.dy, closeTo(150, 1e-6));
    });
  });

  group('RadarCoord', () {
    test('radar places indicators counter-clockwise from top by default', () {
      final r = RadarCoord(center: const Offset(0, 0), radius: 10, indicatorCount: 4);
      final top = r.toPixel(0, 1);
      expect(top.dx, closeTo(0, 1e-6));
      expect(top.dy, closeTo(-10, 1e-6));
      // ECharts `clockwise: false` default: the 1st indicator is on the left.
      final left = r.toPixel(1, 1);
      expect(left.dx, closeTo(-10, 1e-6));
      expect(left.dy, closeTo(0, 1e-6));
    });

    test('clockwise true advances clockwise', () {
      final r = RadarCoord(
        center: const Offset(0, 0),
        radius: 10,
        indicatorCount: 4,
        clockwise: true,
      );
      final top = r.toPixel(0, 1);
      expect(top.dx, closeTo(0, 1e-6));
      expect(top.dy, closeTo(-10, 1e-6));
      // Opposite to counterclockwise: the 1st indicator lands on the right.
      final right = r.toPixel(1, 1);
      expect(right.dx, closeTo(10, 1e-6));
      expect(right.dy, closeTo(0, 1e-6));
    });

    test('non-default startAngle rotates the first indicator', () {
      final r = RadarCoord(
        center: const Offset(0, 0),
        radius: 10,
        indicatorCount: 4,
        startAngle: 0,
      );
      final first = r.toPixel(0, 1);
      expect(first.dx, closeTo(10, 1e-6));
      expect(first.dy, closeTo(0, 1e-6));
      // Counterclockwise (default) next step is straight up (math angle +90°).
      final second = r.toPixel(1, 1);
      expect(second.dx, closeTo(0, 1e-6));
      expect(second.dy, closeTo(-10, 1e-6));
      // Radius scales linearly by ratio.
      expect(r.toPixel(0, 0.5).dx, closeTo(5, 1e-6));
    });

    test('rejects non-positive indicatorCount', () {
      expect(
        () => RadarCoord(center: Offset.zero, radius: 10, indicatorCount: 0),
        throwsArgumentError,
      );
    });

    test('startAngle defaults to pi/2', () {
      final r = RadarCoord(center: Offset.zero, radius: 1, indicatorCount: 3);
      expect(r.startAngle, math.pi / 2);
      expect(r.clockwise, isFalse);
    });
  });
}
