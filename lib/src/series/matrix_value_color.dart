import 'dart:ui' show Color;

import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../util/debug_warn.dart';

/// The continuous `visualMap` color mapping for matrix series (heatmap / scatter).
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/component/visualMap/ContinuousModel.ts` (color band)
/// - `src/chart/heatmap/HeatmapView.ts` (the matrix branch draws cells by `dataToLayout`)
///
/// **Invariants**
/// - A matrix's data shape is `[xLabel, yLabel, value]`: the only mappable numeric dimension is
///   `value` (component 2), so only `dimension` missing / `2` is accepted; `0` / `1` are label
///   text, explicitly skipped with a de-dupe debug log.
/// - Only continuous is supported: `piecewise` on a matrix would make readers think each cell colors by piece, while
///   this subset only implements the continuous band, so mapping is skipped (falling back to the series color) with a log.
/// - With no `inRange` configured, use the theme `gradientColor` (ECharts
///   `VisualMapModel.completeVisualOption`: `base.inRange = base.inRange ||
///   {color: ecModel.get('gradientColor')}`), not the category palette: matrix
///   heatmap official examples all depend on this low-saturation gradient. An explicit `inRange.color` wins;
///   an explicit `inRange` (even with only opacity / symbolSize) no longer gets a default color per ECharts, falling back to the series color.
/// - Out-of-range values clamp to the endpoint color ([VisualMap.colorAt]'s existing contract).
class MatrixValueColor {
  MatrixValueColor._({
    required this.map,
    required this.extent,
    required this.fallbackColors,
  });

  /// The parsed continuous mapping.
  final VisualMap map;

  /// The effective value range (explicit `min/max` win, missing items completed by [values] extremes).
  final ({double min, double max}) extent;

  /// The stops when `inRange.color` is missing.
  final List<Color> fallbackColors;

  /// `inRange.opacity`: matrix primitives' opacity.
  double? get inRangeOpacity => map.inRangeOpacity;

  /// The linear mapping of `inRange.symbolSize` over [extent]; returns `null` when unconfigured.
  ({double width, double height})? symbolSizeAt(num value) {
    final sizes = map.inRangeSymbolSize;
    if (sizes == null || sizes.length < 2) return null;
    final span = extent.max - extent.min;
    final t = span == 0 ? 0.0 : ((value - extent.min) / span).clamp(0.0, 1.0);
    final size = sizes[0] + (sizes[1] - sizes[0]) * t;
    return (width: size, height: size);
  }

  /// Parses `visualMap` for matrix series; returns `null` when unusable.
  ///
  /// [values] are this series' all cells' main values (used to complete the default range);
  /// [seriesLabel] is only for log text (`heatmap` / `scatter`).
  static MatrixValueColor? parse(
    SeriesContext context, {
    required List<num> values,
    required String seriesLabel,
  }) {
    final raw = firstVisualMapForSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );
    if (raw == null) return null;
    if (isPiecewiseVisualMapOption(raw)) {
      debugWarn(
        'matrix $seriesLabel piecewise visualMap is not implemented; cells '
        'keep the series / itemStyle color.',
        key: 'matrix.$seriesLabel.piecewise',
      );
      return null;
    }
    final map = VisualMap.fromOption(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      series: context.option?['series'],
    );
    if (map == null) return null;
    final dimension = map.dimension;
    if (dimension != null && dimension != 2) {
      debugWarn(
        'matrix $seriesLabel visualMap.dimension $dimension is not supported '
        '(matrix dimensions are 0 = x label / 1 = y label / 2 = value); the '
        'continuous color mapping was skipped.',
        key: 'matrix.$seriesLabel.visualDimension',
      );
      return null;
    }
    return MatrixValueColor._(
      map: map,
      extent: map.resolveExtent(values),
      // ECharts injects `gradientColor` only when `inRange` is missing; an explicit inRange
      // (even without color) respects the user config and does not color the cells.
      fallbackColors: raw['inRange'] == null
          ? context.resolved.gradientColor
          : const <Color>[],
    );
  }

  /// Value → color; returns `null` when both `inRange.color` and the default `gradientColor` are empty
  /// (the caller falls back to the series / itemStyle color). Outside `range`, transparent by default.
  Color? colorAt(num value) {
    return map.visualColorAt(
      value,
      fallbackColors: fallbackColors,
    ).color;
  }

  /// Value → opacity: `inRange.opacity` / intervals, plus the `outOfRange` default
  /// `0` (ECharts `visualDefault.opacity.inactive`).
  double opacityAt(num value) => map.opacityAt(value) ?? 1.0;
}
