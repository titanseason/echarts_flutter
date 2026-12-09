import 'dart:math' as math;
import 'dart:ui' show Rect;

/// Shared policy decisions for large-data rendering.
///
/// Pure static functions + constants with no dependency on Widget /
/// BuildContext, shared by consumers such as line sampling (Task 6),
/// heatmap batch drawing (Task 7), and the lazy interaction index (Task 4).
///
/// Thresholds are only initial values: calibrate them with real-device
/// data after implementation, and never "pass" by lowering the acceptance
/// targets.
class LargeDataPolicy {
  /// Minimum primitive count for batch drawing: batch drawing is enabled once this count is reached.
  static const int batchPrimitiveThreshold = 2048;

  /// Lazy-build threshold for the interaction index: the index is built
  /// immediately when the primitive count does not exceed this value, and
  /// deferred until the first interaction otherwise.
  static const int interactionIndexThreshold = 4096;

  /// Progressive-rendering threshold: consider frame-by-frame rendering once the primitive count reaches this value.
  static const int progressivePrimitiveThreshold = 50000;

  /// Whether ordered point sampling is enabled.
  ///
  /// Enabled only when the user explicitly sets `sampling` to `'lttb'` /
  /// `'average'` and the point count exceeds [targetCount]; `null` /
  /// `'max'` / other modes never sample, so the default visuals stay
  /// unchanged.
  static bool shouldSamplePoints(
    String? sampling,
    int pointCount, {
    required int targetCount,
  }) {
    if (sampling != 'lttb' && sampling != 'average') {
      return false;
    }
    return pointCount > targetCount;
  }

  /// Whether 2D grid aggregation is enabled.
  ///
  /// Aggregates only when the cell edge is smaller than 1 logical pixel
  /// (the smaller of [cellWidth] / [cellHeight]) and the total cell count
  /// exceeds the plot-area pixel count; otherwise draws as-is, so cells
  /// that are visible to the naked eye are never merged away.
  static bool shouldAggregateGrid({
    required int cellCount,
    required double cellWidth,
    required double cellHeight,
    required Rect plotRect,
  }) {
    if (math.min(cellWidth, cellHeight) >= 1.0) {
      return false;
    }
    return cellCount > plotRect.width * plotRect.height;
  }

  /// Whether batch primitive drawing is enabled.
  ///
  /// Enabled only when the primitive count reaches
  /// [batchPrimitiveThreshold], drawing is simple enough (solid colors
  /// etc.), and the primitives are grid-hittable; otherwise falls back to
  /// the per-primitive drawing path, so complex primitives such as
  /// gradients / images keep their visuals unchanged.
  static bool shouldBatch({
    required int primitiveCount,
    required bool simplePaint,
    required bool gridHittable,
  }) {
    if (!simplePaint || !gridHittable) {
      return false;
    }
    return primitiveCount >= batchPrimitiveThreshold;
  }

  /// Whether to cull primitives that fall entirely outside the viewport.
  ///
  /// Only primitives fully disjoint from [viewport] are culled; anything
  /// intersecting it is kept, so primitives at the viewport edge are never
  /// culled by mistake.
  static bool shouldCull(Rect primitiveBounds, Rect viewport) {
    return !primitiveBounds.overlaps(viewport);
  }
}
