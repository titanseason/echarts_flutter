import 'dart:ui' show Color;

import '../chart/series_context.dart';
import '../chart/visual_map.dart' show VisualColorResult, VisualMap;

/// The continuous visualMap color entry shared by series renderers.
///
/// Uniformly parses `option['visualMap']` (including `seriesIndex` / `seriesId`, interaction-state
/// range) and calls [VisualMap.visualColorAt], so each series does not parse
/// `min` / `max` / `range` itself. **Colors always map by the full value range**; range only decides
/// inRange / outOfRange.
class SeriesVisualMap {
  SeriesVisualMap._({
    required this.map,
    required this.fallbackColors,
    required this.rounded,
  });

  /// The parsed continuous mapping.
  final VisualMap map;

  /// The stops when `inRange.color` is missing as a whole (theme `gradientColor`).
  final List<Color> fallbackColors;

  /// Whether to round color channels per zrender `stringify`'s rule.
  final bool rounded;

  /// Parses the continuous visualMap acting on [context]; returns `null` with no hit.
  static SeriesVisualMap? parse(
    SeriesContext context, {
    bool rounded = false,
  }) {
    final map = VisualMap.fromOption(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      series: context.option?['series'],
    );
    if (map == null) return null;
    return SeriesVisualMap._(
      map: map,
      fallbackColors: context.resolved.gradientColor,
      rounded: rounded,
    );
  }

  /// Value → color / state / opacity; non-finite values return `null`.
  ///
  /// Keeps `range`'s inRange / outOfRange state (outOfRange defaults to a transparent color):
  /// line continuous gradients and symbol coloring both depend on this.
  VisualColorResult? colorAt(num? value) {
    if (value == null || !value.isFinite) return null;
    return map.visualColorAt(
      value,
      fallbackColors: fallbackColors,
      rounded: rounded,
    );
  }

  /// A data item's value on its `visualMap.dimension` → color-taking result.
  ///
  /// The value-taking rule matches ECharts `getDataDimensionIndex`: explicit dimensions win, default takes
  /// the last non-computed dimension ([SeriesModel.datasetValueAt] parses ordinary data rows by trailing
  /// component; scalars have only themselves). When no dimension value is available, returns `null`, and the caller falls back to the
  /// series color.
  VisualColorResult? colorAtDataIndex(SeriesContext context, int dataIndex) {
    final value = context.model.datasetValueAt(dataIndex, map.dimensionToken);
    return colorAt(value);
  }
}
