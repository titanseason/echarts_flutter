import 'dart:ui' show Offset, Rect;

import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/cartesian_coord.dart';
import 'package:echarts_flutter/src/coord/category_scale.dart';
import 'package:echarts_flutter/src/coord/time_scale.dart';
import 'package:flutter_test/flutter_test.dart';

/// Coordinate-layer mapping: data value -> normalized `[0, 1]` -> plotRect pixels.
///
/// Reference: `.refs/echarts/src/coord/cartesian/Cartesian2D.ts#dataToPoint`,
/// `.refs/echarts/src/coord/Axis.ts#dataToCoord` (`makeExtentWithBands`).
///
/// **Invariants**: the y pixel direction is opposite to the math direction (`Rect.bottom` is the y lower bound),
/// `inverse` only flips that axis's direction, and `boundaryGap`'s half category band only applies to category axes.
void main() {
  test('maps corners to plot rect', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 20, 100, 50),
      xAxis: const AxisModel(type: AxisType.value),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 100,
      yMin: 0,
      yMax: 50,
    );
    expect(c.toPixel(0, 0), const Offset(10, 70));
    expect(c.toPixel(100, 50), const Offset(110, 20));
  });

  test('inverse flips axis direction', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 100, 100),
      xAxis: const AxisModel(type: AxisType.value, inverse: true),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 10,
      yMin: 0,
      yMax: 10,
    );
    expect(c.toPixel(0, 5).dx, 100);
    expect(c.toPixel(10, 5).dx, 0);
  });

  test('category boundaryGap offsets by half a band', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 300, 100),
      xAxis: const AxisModel(type: AxisType.category, data: ['a', 'b', 'c']),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 2,
      yMin: 0,
      yMax: 10,
    );
    expect(c.toPixelByIndex(0, 5).dx, closeTo(50, 1e-9));
    expect(c.toPixelByIndex(2, 5).dx, closeTo(250, 1e-9));
  });

  test('category boundaryGap false pins first and last category to edges', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 300, 100),
      xAxis: const AxisModel(
        type: AxisType.category,
        boundaryGap: false,
        data: ['a', 'b', 'c'],
      ),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 2,
      yMin: 0,
      yMax: 10,
    );
    expect(c.toPixelByIndex(0, 5).dx, closeTo(0, 1e-9));
    expect(c.toPixelByIndex(2, 5).dx, closeTo(300, 1e-9));
    // A category axis's data values are indices; both entry points must agree.
    expect(c.toPixel(1, 5).dx, closeTo(150, 1e-9));
  });

  test('log axis maps by logarithm', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 100, 100),
      xAxis: const AxisModel(type: AxisType.log),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 1,
      xMax: 1000,
      yMin: 0,
      yMax: 10,
    );
    expect(c.toPixel(10, 0).dx, closeTo(100 / 3, 1e-6));
  });

  test('time axis propagates useUTC to TimeScale', () {
    // One day from 2024-01-01T00:00:00Z.
    //
    // Only assert that "the switch reached the scale", not label text: whether local/UTC labels differ depends on
    // the host machine's timezone (on a UTC machine they are identical), and such an assertion would false-red on CI.
    const start = 1704067200000;
    const day = 24 * 60 * 60 * 1000;
    final local = const AxisModel(type: AxisType.time, useUTC: false)
        .createScale(start, start + day);
    final utc = const AxisModel(type: AxisType.time, useUTC: true)
        .createScale(start, start + day);

    expect((local as TimeScale).useUTC, isFalse);
    expect((utc as TimeScale).useUTC, isTrue);
  });

  test('inverse flips y axis direction', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(0, 0, 100, 100),
      xAxis: const AxisModel(type: AxisType.value),
      yAxis: const AxisModel(type: AxisType.value, inverse: true),
      xMin: 0,
      xMax: 10,
      yMin: 0,
      yMax: 10,
    );
    // Normal y axis: y=0 is at the bottom (100). After flipping, y=0 goes to the top and y=10 below.
    expect(c.toPixel(5, 0).dy, 0);
    expect(c.toPixel(5, 10).dy, 100);
    expect(c.toPixel(5, 5).dy, 50);
  });

  test('maps out-of-domain values outside the plot without clamping', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 20, 100, 50),
      xAxis: const AxisModel(type: AxisType.value),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 10,
      yMin: 0,
      yMax: 10,
    );
    // Below the lower bound: x lands left of the plot, y below the plot (bottom = 70).
    expect(c.toPixel(-10, 5).dx, closeTo(-90, 1e-9));
    expect(c.toPixel(-10, 5).dx, lessThan(c.plotRect.left));
    expect(c.toPixel(5, -10).dy, greaterThan(c.plotRect.bottom));
    // Above the upper bound: x lands right, y above.
    expect(c.toPixel(20, 5).dx, closeTo(210, 1e-9));
    expect(c.toPixel(5, 20).dy, lessThan(c.plotRect.top));
  });

  test('category band axis exposes band edges for grid lines', () {
    // 3 categories, plot width 100: band width 33.33…, 4 boundaries exactly fill both plot ends.
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 10, 100, 100),
      xAxis: const AxisModel(type: AxisType.category, data: ['a', 'b', 'c']),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 2,
      yMin: 0,
      yMax: 10,
    );

    expect(c.xBandWidth, closeTo(100 / 3, 1e-9));
    // The y axis is a value axis: no band concept, so the grid uses tick pixels.
    expect(c.yBandWidth, isNull);

    final coords = c.xTickCoords();
    expect(coords, hasLength(4));
    expect(coords[0], closeTo(10, 1e-9));
    expect(coords[1], closeTo(10 + 100 / 3, 1e-9));
    expect(coords[2], closeTo(10 + 200 / 3, 1e-9));
    expect(coords[3], closeTo(110, 1e-9));
    // Band center = the average of adjacent boundaries, so label positions never contradict boundaries.
    expect(
        c.toPixelByIndex(0, 0).dx, closeTo((coords[0] + coords[1]) / 2, 1e-9));
    expect(
        c.toPixelByIndex(2, 0).dx, closeTo((coords[2] + coords[3]) / 2, 1e-9));

    // Non-band axes have one coordinate per tick.
    expect(c.yTickCoords(), hasLength(c.yScale.ticks().length));
  });

  test('band edges follow inverse and boundaryGap: false', () {
    Rect rect() => const Rect.fromLTWH(0, 0, 100, 50);

    final inverted = CartesainCoord(
      plotRect: rect(),
      xAxis: const AxisModel(
        type: AxisType.category,
        inverse: true,
        data: ['a', 'b'],
      ),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 1,
      yMin: 0,
      yMax: 1,
    );
    // Reversed axis: boundaries run right to left and still cover both plot ends.
    expect(inverted.xTickCoords(), <double>[100, 50, 0]);

    final pinned = CartesainCoord(
      plotRect: rect(),
      xAxis: const AxisModel(
        type: AxisType.category,
        boundaryGap: false,
        data: ['a', 'b', 'c'],
      ),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 2,
      yMin: 0,
      yMax: 1,
    );
    // boundaryGap: false has no "band boundary" concept; it falls back to per-tick pixels.
    expect(pinned.xBandWidth, isNull);
    expect(pinned.xTickCoords(), <double>[0, 50, 100]);
  });

  test('scalar converters match the point mapping', () {
    final c = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 20, 100, 50),
      xAxis: const AxisModel(type: AxisType.category, data: ['a', 'b', 'c']),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 50),
      xMin: 0,
      xMax: 2,
      yMin: 0,
      yMax: 50,
    );
    for (var i = 0; i < 3; i++) {
      expect(c.xToPixel(i), c.toPixel(i, 0).dx);
    }
    for (final y in <num>[0, 12.5, 50, -10]) {
      expect(c.yToPixel(y), c.toPixel(0, y).dy);
    }
    // The no-clipping-on-overflow semantics match toPixel.
    expect(c.yToPixel(-10), greaterThan(c.plotRect.bottom));
  });

  test('category axis without data rejects non-finite bounds', () {
    expect(
      () =>
          const AxisModel(type: AxisType.category).createScale(double.nan, 10),
      throwsArgumentError,
    );
    expect(
      () => const AxisModel(type: AxisType.category)
          .createScale(0, double.infinity),
      throwsArgumentError,
    );
  });

  test('category axis without data rejects oversized extents', () {
    // An epoch-millisecond range wrongly hung on a category axis: categories must not be laid out by range (would OOM).
    expect(
      () => const AxisModel(type: AxisType.category)
          .createScale(0, 1704067200000),
      throwsArgumentError,
    );
    // The cap itself is still usable; the gate is not too tight.
    final atLimit = const AxisModel(type: AxisType.category)
        .createScale(0, AxisModel.maxIndexCategories - 1);
    expect((atLimit as CategoryScale).count, AxisModel.maxIndexCategories);
  });
}
