import 'dart:ui' show Rect;

import 'package:echarts_flutter/src/chart/large_data_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// Decision conventions for large-data rendering policies.
///
/// Coverage:
/// - Sampling only when the user explicitly picks `lttb` / `average` and the point count exceeds the target;
/// - Grid aggregation requires cells smaller than 1 logical pixel and more cells than plot pixels;
/// - Batch elements require the element count to reach the threshold, simple drawing, and mesh hittability;
/// - Viewport culling only applies to elements fully outside the viewport.
void main() {
  group('constant thresholds', () {
    test('matches the spec', () {
      expect(LargeDataPolicy.batchPrimitiveThreshold, 2048);
      expect(LargeDataPolicy.interactionIndexThreshold, 4096);
      expect(LargeDataPolicy.progressivePrimitiveThreshold, 50000);
    });
  });

  group('shouldSamplePoints', () {
    test('lttb / average enabled when the point count exceeds the target', () {
      expect(
        LargeDataPolicy.shouldSamplePoints('lttb', 10000, targetCount: 1000),
        isTrue,
      );
      expect(
        LargeDataPolicy.shouldSamplePoints('average', 10000, targetCount: 1000),
        isTrue,
      );
    });

    test('not enabled when sampling is null or max', () {
      expect(
        LargeDataPolicy.shouldSamplePoints(null, 10000, targetCount: 1000),
        isFalse,
      );
      expect(
        LargeDataPolicy.shouldSamplePoints('max', 10000, targetCount: 1000),
        isFalse,
      );
    });

    test('an unknown sampling mode is not enabled', () {
      expect(
        LargeDataPolicy.shouldSamplePoints('foo', 10000, targetCount: 1000),
        isFalse,
      );
    });

    test('not enabled when the point count does not exceed the target', () {
      expect(
        LargeDataPolicy.shouldSamplePoints('lttb', 1000, targetCount: 1000),
        isFalse,
      );
      expect(
        LargeDataPolicy.shouldSamplePoints('lttb', 999, targetCount: 1000),
        isFalse,
      );
    });
  });

  group('shouldAggregateGrid', () {
    // A 100 x 100 plot = 10000 pixels.
    const Rect plotRect = Rect.fromLTWH(0, 0, 100, 100);

    test('aggregates when cells are smaller than 1 pixel and the cell count exceeds the pixel count', () {
      expect(
        LargeDataPolicy.shouldAggregateGrid(
          cellCount: 20000,
          cellWidth: 0.8,
          cellHeight: 0.8,
          plotRect: plotRect,
        ),
        isTrue,
      );
    });

    test('judges cell size by the smaller of width and height', () {
      expect(
        LargeDataPolicy.shouldAggregateGrid(
          cellCount: 20000,
          cellWidth: 0.8,
          cellHeight: 2.0,
          plotRect: plotRect,
        ),
        isTrue,
      );
    });

    test('no aggregation when the cell count does not exceed the pixel count', () {
      expect(
        LargeDataPolicy.shouldAggregateGrid(
          cellCount: 10000,
          cellWidth: 0.8,
          cellHeight: 0.8,
          plotRect: plotRect,
        ),
        isFalse,
      );
    });

    test('no aggregation when cells are not smaller than 1 pixel', () {
      expect(
        LargeDataPolicy.shouldAggregateGrid(
          cellCount: 20000,
          cellWidth: 1.0,
          cellHeight: 1.0,
          plotRect: plotRect,
        ),
        isFalse,
      );
      expect(
        LargeDataPolicy.shouldAggregateGrid(
          cellCount: 20000,
          cellWidth: 2.0,
          cellHeight: 3.0,
          plotRect: plotRect,
        ),
        isFalse,
      );
    });
  });

  group('shouldBatch', () {
    test('2048 threshold boundary: reaching the threshold enables it', () {
      expect(
        LargeDataPolicy.shouldBatch(
          primitiveCount: 2047,
          simplePaint: true,
          gridHittable: true,
        ),
        isFalse,
      );
      expect(
        LargeDataPolicy.shouldBatch(
          primitiveCount: 2048,
          simplePaint: true,
          gridHittable: true,
        ),
        isTrue,
      );
      expect(
        LargeDataPolicy.shouldBatch(
          primitiveCount: 10000,
          simplePaint: true,
          gridHittable: true,
        ),
        isTrue,
      );
    });

    test('non-simple drawing is not batched', () {
      expect(
        LargeDataPolicy.shouldBatch(
          primitiveCount: 10000,
          simplePaint: false,
          gridHittable: true,
        ),
        isFalse,
      );
    });

    test('a non-hittable grid is not batched', () {
      expect(
        LargeDataPolicy.shouldBatch(
          primitiveCount: 10000,
          simplePaint: true,
          gridHittable: false,
        ),
        isFalse,
      );
    });
  });

  group('shouldCull', () {
    const Rect viewport = Rect.fromLTWH(0, 0, 100, 100);

    test('rectangles fully outside the viewport are culled', () {
      expect(
        LargeDataPolicy.shouldCull(
          const Rect.fromLTWH(200, 200, 10, 10),
          viewport,
        ),
        isTrue,
      );
      expect(
        LargeDataPolicy.shouldCull(
          const Rect.fromLTWH(-50, 10, 20, 20),
          viewport,
        ),
        isTrue,
      );
      expect(
        LargeDataPolicy.shouldCull(
          const Rect.fromLTWH(10, 150, 20, 20),
          viewport,
        ),
        isTrue,
      );
    });

    test('rectangles intersecting or fully covering the viewport are kept', () {
      expect(
        LargeDataPolicy.shouldCull(
          const Rect.fromLTWH(50, 50, 20, 20),
          viewport,
        ),
        isFalse,
      );
      expect(
        LargeDataPolicy.shouldCull(
          const Rect.fromLTWH(-10, -10, 200, 200),
          viewport,
        ),
        isFalse,
      );
    });
  });
}
