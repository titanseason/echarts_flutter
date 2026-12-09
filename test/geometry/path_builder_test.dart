import 'dart:ui';

import 'package:echarts_flutter/src/geometry/path_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // ---------------------------------------------------------------------------
  // Absolute commands
  // ---------------------------------------------------------------------------

  test('builds polyline bounds', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..lineTo(10, 0)
          ..lineTo(10, 20))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 10, 20));
  });

  test('closes subpath', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..lineTo(10, 0)
          ..lineTo(0, 10)
          ..close())
        .build();
    expect(p.contains(const Offset(1, 1)), isTrue);
  });

  test('quadTo and cubicTo follow their control points', () {
    // Skia's getBounds for curves is a conservative bounding box including control points, so arc length decides whether it really bends.
    final quad = (PathBuilder()
          ..moveTo(0, 0)
          ..quadTo(5, 10, 10, 0))
        .build();
    expect(quad.getBounds().right, closeTo(10, 0.001));
    expect(quad.getBounds().bottom, closeTo(10, 0.001)); // control point y
    expect(quad.computeMetrics().first.length, greaterThan(11)); // chord length is only 10

    final cubic = (PathBuilder()
          ..moveTo(0, 0)
          ..cubicTo(5, 10, 15, 10, 20, 0))
        .build();
    expect(cubic.getBounds().right, closeTo(20, 0.001));
    expect(cubic.computeMetrics().first.length, greaterThan(21)); // chord length is only 20
  });

  // ---------------------------------------------------------------------------
  // SVG endpoint arcs (ECharts path data)
  // ---------------------------------------------------------------------------

  test('degenerate arc falls back to line', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..arcToSvg(0, 10, 0, false, true, 10, 0))
        .build();
    final metric = p.computeMetrics().first;
    expect(metric.length, closeTo(10, 0.001));
  });

  test('sweep flag changes arc side', () {
    Path arcWith(bool sweep) => (PathBuilder()
          ..moveTo(0, 0)
          ..arcToSvg(10, 10, 0, false, sweep, 20, 0)
          ..close())
        .build();
    const up = Offset(10, -10);
    expect(arcWith(true).contains(up), isNot(arcWith(false).contains(up)));

    // Each of the two flags is pinned to a specific side, so "both paths empty" cannot pass.
    // y axis points down: sweep=true arcs clockwise, passing above; sweep=false passes below.
    expect(arcWith(true).contains(const Offset(10, -5)), isTrue);
    expect(arcWith(true).contains(const Offset(10, 5)), isFalse);
    expect(arcWith(false).contains(const Offset(10, -5)), isFalse);
    expect(arcWith(false).contains(const Offset(10, 5)), isTrue);
  });

  test('radius too small is scaled up', () {
    // Endpoints are 20 apart; with radius 1, the SVG spec requires scaling up to connect the two endpoints
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..arcToSvg(1, 1, 0, false, true, 20, 0))
        .build();
    expect(p.getBounds().width, greaterThanOrEqualTo(19.9));
    // Radius scaled to 10 (a semicircle), so the height must be 10; a direct lineTo(20, 0) gives height 0.
    expect(p.getBounds().height, closeTo(10, 0.5));
  });

  test('rotation is applied in degrees', () {
    Path arcAt(double rotation) => (PathBuilder()
          ..moveTo(0, 0)
          ..arcToSvg(20, 2, rotation, false, true, 10, 0))
        .build();
    final upright = arcAt(0);
    final tilted = arcAt(45);

    // Unrotated: the major axis lies along x, and the arc almost hugs the endpoint line.
    expect(upright.getBounds().height, lessThan(1));
    // After a 45° rotation the major axis tilts and the bounding-box height grows significantly;
    // if radians were passed as degrees to arcToPoint, rotation would only take effect by about 0.8°, and the height would stay at the 0.1 scale.
    expect(tilted.getBounds().height, greaterThan(5));
    expect(tilted.getBounds(), isNot(equals(upright.getBounds())));
  });

  // ---------------------------------------------------------------------------
  // Android-model arcs
  // ---------------------------------------------------------------------------

  test('arcTo uses Android degrees-clockwise model', () {
    Path quadrant(double sweepAngle) => (PathBuilder()
          ..arcTo(
            const Rect.fromLTWH(0, 0, 20, 20),
            0,
            sweepAngle,
            forceMoveTo: true,
          )
          ..close())
        .build();

    // 0° is (20,10); +90° walks clockwise to (10,20): after closing, the bounding box is exactly the bottom-right quadrant.
    // The exact bounding box also pins "angles must be converted to radians": passing degrees as radians gives (5.5, 10, 20, 20) here.
    expect(
      quadrant(90).getBounds(),
      rectMoreOrLessEquals(const Rect.fromLTRB(10, 10, 20, 20), epsilon: 0.01),
    );
    expect(
      quadrant(-90).getBounds(),
      rectMoreOrLessEquals(const Rect.fromLTRB(10, 0, 20, 10), epsilon: 0.01),
    );

    // Direction: +90° covers bottom-right, -90° covers top-right
    expect(quadrant(90).contains(const Offset(15, 15)), isTrue);
    expect(quadrant(90).contains(const Offset(15, 5)), isFalse);
    expect(quadrant(-90).contains(const Offset(15, 5)), isTrue);
    expect(quadrant(-90).contains(const Offset(15, 15)), isFalse);
  });

  test('arcTo advances the current point', () {
    final p = (PathBuilder()
          ..arcTo(const Rect.fromLTWH(0, 0, 20, 20), 0, 45, forceMoveTo: true)
          ..rLineTo(10, 0))
        .build();
    // The arc ends at 45° on the circle, (17.071, 17.071), plus (10,0) -> 27.071
    expect(p.getBounds().right, closeTo(27.071, 0.01));
    expect(p.getBounds().bottom, closeTo(17.071, 0.01));
  });

  test('arcTo without forceMoveTo connects from the current point', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..arcTo(const Rect.fromLTWH(0, 0, 20, 20), 0, 90))
        .build();
    // The line (0,0)->(20,10) plus a bottom-right quarter arc exactly fills 20x20
    expect(
      p.getBounds(),
      rectMoreOrLessEquals(const Rect.fromLTRB(0, 0, 20, 20), epsilon: 0.01),
    );
  });

  // ---------------------------------------------------------------------------
  // Relative commands
  // ---------------------------------------------------------------------------

  test('relative commands base from the current point', () {
    final p = (PathBuilder()
          ..moveTo(10, 10)
          ..rLineTo(5, 0)
          ..rLineTo(0, 5))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(10, 10, 15, 15));
  });

  test('relative commands base from origin when there is no current point', () {
    final p = (PathBuilder()
          ..rMoveTo(5, 5)
          ..rLineTo(10, 0))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(5, 5, 15, 5));
  });

  test('relative curve commands offset by the current point', () {
    final p = (PathBuilder()
          ..moveTo(10, 10)
          ..rQuadTo(0, 10, 10, 0) // control point (10,20), endpoint (20,10)
          ..rCubicTo(0, 0, 10, 10, 10, 0)) // endpoint (30,10)
        .build();
    expect(p.getBounds().left, closeTo(10, 0.001));
    expect(p.getBounds().right, closeTo(30, 0.001));
    // The quadratic segment's control point lands at y=20 by offset (the curve bounding box includes control points)
    expect(p.getBounds().bottom, closeTo(20, 0.01));
  });

  // ---------------------------------------------------------------------------
  // Shapes
  // ---------------------------------------------------------------------------

  test('shape helpers delegate to Path', () {
    final p = (PathBuilder()
          ..addRect(const Rect.fromLTWH(0, 0, 10, 20))
          ..addOval(const Rect.fromLTWH(30, 0, 10, 10))
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(50, 0, 10, 10),
              const Radius.circular(3),
            ),
          )
          ..addArc(const Rect.fromLTWH(70, 0, 10, 10), 0, 180))
        .build();
    expect(
      p.getBounds(),
      rectMoreOrLessEquals(const Rect.fromLTRB(0, 0, 80, 20), epsilon: 0.01),
    );
  });

  test('shape helpers clear the current point', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..lineTo(5, 0) // cursor lands at (5,0)
          ..addRect(const Rect.fromLTWH(0, 10, 10, 10))
          ..rLineTo(20, 0)) // cursor cleared -> origin back to (0,0) -> endpoint (20,0)
        .build();
    // If the cursor were still (5,0), the endpoint would be (25,0) and bounds.right would become 25
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 20, 20));
  });

  test('addOval and addRRect are not axis-aligned rectangles', () {
    final rect = (PathBuilder()..addRect(const Rect.fromLTWH(0, 0, 20, 10)))
        .build();
    final oval = (PathBuilder()..addOval(const Rect.fromLTWH(0, 0, 20, 10)))
        .build();
    final rrect = (PathBuilder()
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(0, 0, 20, 10),
              const Radius.circular(3),
            ),
          ))
        .build();

    // Top-left (0.5,0.5): inside the rect, but outside the ellipse / rounded rect
    // (with corner radius 3, the 1-diameter corner is already cut off)
    expect(rect.contains(const Offset(0.5, 0.5)), isTrue);
    expect(oval.contains(const Offset(0.5, 0.5)), isFalse);
    expect(rrect.contains(const Offset(0.5, 0.5)), isFalse);

    // Perimeter: rect 60, ellipse ≈ 48.0, rounded rect ≈ 54.4
    expect(rect.computeMetrics().first.length, closeTo(60, 0.01));
    expect(oval.computeMetrics().first.length, lessThan(55));
    expect(rrect.computeMetrics().first.length, lessThan(59));
  });

  test('addArc converts degrees to radians', () {
    final p = (PathBuilder()..addArc(const Rect.fromLTWH(0, 0, 10, 10), 0, 180))
        .build();
    // A radius-5 semicircle: arc length = 5π ≈ 15.708.
    // Skia's PathMetrics approximates conic arcs with polylines, measuring about 2.5% low (15.31),
    // so tolerance is 0.5; if the degrees→radians conversion were missed, sweep 180 would be taken as 180 radians
    // (Skia converges to a full circle, arc length 31.4), and this assertion would red on that too.
    expect(p.computeMetrics().first.length, closeTo(15.708, 0.5));
    // 0° is at (10,5); +180° sweeps clockwise to (0,5), passing (5,10): the bottom semicircle
    expect(
      p.getBounds(),
      rectMoreOrLessEquals(const Rect.fromLTRB(0, 5, 10, 10), epsilon: 0.01),
    );
  });

  test('arcTo from a cleared cursor starts a new subpath (no stray connector)', () {
    final p = (PathBuilder()
          ..addRect(const Rect.fromLTWH(0, 0, 10, 10))
          ..arcTo(const Rect.fromLTWH(100, 100, 20, 20), 0, 90))
        .build();
    final contours = p.computeMetrics().toList();
    expect(contours.length, 2);

    // The arc must form its own contour starting at the arc start (120,110). Following dart:ui's
    // forceMoveTo:false, the second contour would pull a stray line from the rect's old endpoint (0,0),
    // making the start (0,0) and the length about 178 instead of 15.7.
    // (bounds.left cannot decide this: the rect itself is at x=0, so bounds match in both cases.)
    final arc = contours.last;
    final start = arc.getTangentForOffset(0)!.position;
    expect(start.dx, closeTo(120, 0.01));
    expect(start.dy, closeTo(110, 0.01));

    final end = arc.getTangentForOffset(arc.length)!.position;
    expect(end.dx, closeTo(110, 0.01));
    expect(end.dy, closeTo(120, 0.01));

    // A quarter arc (radius 10) has arc length = 5π ≈ 15.708
    expect(arc.length, closeTo(15.708, 0.5));
    expect(arc.length, lessThan(30));
  });

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  test('setLastPoint moves the cursor without drawing', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..setLastPoint(50, 50))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 0, 0));
  });

  test('relative commands use the setLastPoint cursor', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..setLastPoint(10, 10)
          ..rLineTo(-5, 0))
        .build();
    // Cursor (10,10) + (-5,0) = (5,10); ignoring the cursor gives (-5,0) and bounds.left goes negative
    expect(p.getBounds().left, 0);
    expect(p.getBounds().right, closeTo(5, 0.001));
  });

  test('setLastPoint moves the cursor for relative commands', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..setLastPoint(20, 0)
          ..rLineTo(10, 0))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 30, 0));
  });

  test('setLastPoint does not move dart:ui Path endpoint for absolute commands', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..setLastPoint(20, 0)
          ..lineTo(30, 0))
        .build();
    // Known difference from Android: absolute commands still start from the Path's own endpoint (0,0),
    // so this is the full 0..30 segment, not Android's 20..30.
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 30, 0));
  });

  test('reset clears path and state', () {
    final b = PathBuilder()
      ..moveTo(0, 0)
      ..lineTo(10, 10)
      ..reset();
    expect(b.build().getBounds(), Rect.zero);

    final p = (b..lineTo(5, 0)).build();
    // No current point -> start from the origin, leaving only (0,0)->(5,0)
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 5, 0));
  });

  test('reset also clears the broken flag', () {
    final p = (PathBuilder()
          ..moveTo(double.nan, 0) // corrupt
          ..reset() // restore
          ..lineTo(10, 0))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 10, 0));
  });

  // ---------------------------------------------------------------------------
  // Non-finite coordinates
  // ---------------------------------------------------------------------------

  test('non-finite coordinate breaks subpath', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..lineTo(10, 0)
          ..lineTo(double.nan, 5)
          ..lineTo(20, 0))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 10, 0));
  });

  test('next moveTo resumes drawing after a non-finite coordinate', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..lineTo(5, 0)
          ..moveTo(double.nan, 1) // corrupt subpath and clear the current point
          ..lineTo(50, 50) // ignored
          ..moveTo(0, 10) // restore
          ..lineTo(10, 10))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 10, 10));
  });

  test('non-finite cubic control point breaks subpath', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..cubicTo(double.infinity, 0, 5, 5, 10, 10) // non-finite control point, whole command dropped
          ..lineTo(20, 20)) // later points in the same subpath ignored
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 0, 0));
  });

  test('non-finite delta breaks subpath in relative commands', () {
    final p = (PathBuilder()
          ..moveTo(0, 0)
          ..rLineTo(10, 0)
          ..rLineTo(double.nan, 5)
          ..rLineTo(20, 0))
        .build();
    expect(p.getBounds(), const Rect.fromLTRB(0, 0, 10, 0));
  });
}
