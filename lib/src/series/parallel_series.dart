import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../coord/parallel_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';

/// The `parallel` series renderer: each data row is a polyline crossing all parallel axes.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/parallel/ParallelSeries.ts` (`[dim0, dim1, ...]` data rows)
/// - `src/chart/parallel/ParallelView.ts` (per-row polyline + lineStyle)
///
/// **Invariants**
/// - The axis-to-data-column mapping is decided by [SeriesContext.parallel]'s
///   `ParallelAxisModel.dim`, **not** by taking data components directly by `parallelAxis` array index:
///   `parallelAxis: [{dim: 2}, {dim: 0}]` draws the row's component 2 on the first
///   axis.
/// - Whenever any axis's value cannot be parsed (missing component, unknown category, non-finite number), skip the whole row,
///   never filling 0 or interpolating: a half polyline would mislead readers into thinking the row has only some dimensions.
/// - Polyline color: per-row `visualMap` color > `lineStyle.color > series.color >
///   theme palette[seriesIndex]`; `lineStyle.width` / `opacity` take effect. visualMap's
///   default `dimension` takes the last numeric dimension, an explicit `dimension` takes that component; the value range
///   uses visualMap `min/max` (missing items use that dimension's data extremes), and out-of-range values clamp to the endpoint color.
/// - Each data row registers one [SeriesPoint] (anchor = the point on the first axis, `dimensions`
///   empty, `dimensionTexts` giving display text in axis order), and item tooltips show
///   "axis name: value" per axis; `SeriesPoint.color` matches the polyline color.
/// - hover: polyline / transparent hit stroke share the `series:{i}:item:{j}` id; emphasis at least
///   thickens the stroke and brightens the color, blur lowers opacity.
/// - With empty data / missing coordinates, return an empty group without throwing.
///
/// **Known deviations** (see `SUPPORT.md`)
/// - Animation, `axisPointer`, brushing (`parallelAxis.activeIntervals` / brush),
///   `parallel.axisExpand*`, vertical layout (`layout: 'vertical'`) are unimplemented.
/// - `lineStyle.type: 'dashed'` and `smooth` are unimplemented (drawn as solid / straight lines with a
///   debug log).
class ParallelSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const ParallelSeriesRenderer();

  /// ECharts `ParallelSeries.defaultOption.lineStyle.width` (px).
  static const double defaultLineWidth = 1;

  /// ECharts `ParallelSeries.defaultOption.lineStyle.opacity`.
  static const double defaultLineOpacity = 0.45;

  /// ECharts `ParallelSeries.defaultOption.activeOpacity` (the hovered row).
  static const double defaultActiveOpacity = 1;

  /// ECharts `ParallelSeries.defaultOption.inactiveOpacity` (non-hovered rows).
  static const double defaultInactiveOpacity = 0.05;

  /// The transparent hit stroke's minimum width (px): thin lines must still be hoverable.
  static const double hitStrokeWidth = 12;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final coord = context.parallel;
    if (coord == null || coord.axisCount == 0) return group;
    final raw = context.model.raw;
    if (raw['smooth'] != null && raw['smooth'] != false) {
      debugWarn(
        'parallel series `smooth` is not implemented; rows are drawn as '
        'straight segments.',
        key: 'parallel.smooth',
      );
    }
    final lineStyle = _asMap(raw['lineStyle']);
    if (lineStyle?['type'] != null && lineStyle?['type'] != 'solid') {
      debugWarn(
        'parallel series `lineStyle.type` is not implemented; rows are drawn '
        'as solid lines.',
        key: 'parallel.lineStyleType',
      );
    }
    final baseWidth = _positiveOr(
      _asDouble(lineStyle?['width']),
      defaultLineWidth,
    );
    final baseOpacity = _opacity(lineStyle?['opacity']) ?? defaultLineOpacity;
    final baseColor = _seriesColor(context, lineStyle);
    final visualMap = VisualMap.fromOption(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      series: context.option?['series'],
    );
    final visualDimension = visualMap == null
        ? null
        : VisualMap.resolveDataDimension(
            context.model.data,
            visualMap.dimension,
          );
    final activeOpacity =
        _opacity(raw['activeOpacity']) ?? defaultActiveOpacity;
    final inactiveOpacity =
        _opacity(raw['inactiveOpacity']) ?? defaultInactiveOpacity;
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final target = emphasis?.target;
    final targetIsThisSeries =
        target != null && target.seriesIndex == context.seriesIndex;

    for (var dataIndex = 0;
        dataIndex < context.model.data.length;
        dataIndex++) {
      final row = _rowValues(context.model, dataIndex);
      if (row == null) continue;
      final points = <Offset>[];
      final texts = <String>[];
      var valid = true;
      for (final axis in coord.axes) {
        final value = axis.model.dim < row.length ? row[axis.model.dim] : null;
        final point = coord.toPixel(axis.index, value);
        if (point == null) {
          valid = false;
          break;
        }
        points.add(point);
        texts.add(_displayText(axis, value));
      }
      if (!valid || points.isEmpty) continue;

      final rowColor =
          visualMap != null && visualDimension != null
              ? _visualColorAt(
                    visualMap,
                    row,
                    visualDimension,
                    context.resolved.gradientColor,
                  ) ??
                  baseColor
              : baseColor;

      // Hover rule aligned with ECharts ParallelSeries: the target row takes activeOpacity, other rows
      // inactiveOpacity; an explicit `emphasis.lineStyle` width / color still takes effect.
      final state = context.emphasisStateFor(dataIndex);
      final isActive = targetIsThisSeries &&
          (target.scope != EmphasisScope.item || target.dataIndex == dataIndex);
      var color = rowColor;
      var opacity = baseOpacity;
      var width = baseWidth;
      if (config != null && isActive) {
        color = config.lineColorAt(rowColor, progress);
        opacity = _lerp(baseOpacity, activeOpacity, progress);
        width = config.lineWidthAt(baseWidth, progress);
      } else if (targetIsThisSeries) {
        // Non-target rows in the same series: ECharts ParallelSeries' inactiveOpacity (absolute value).
        opacity = _lerp(baseOpacity, inactiveOpacity, progress);
      } else if (state == EmphasisState.blur) {
        opacity = config?.blurOpacityAt(baseOpacity, progress) ?? baseOpacity;
      }
      final id = seriesItemId(context.seriesIndex, dataIndex);

      if (points.length > 1) {
        final path = _polyline(points);
        group.add(PathElement(
          id: id,
          path: path,
          strokeWidth: width,
          stroke: Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = width,
        )..opacity = opacity);
        if (width < hitStrokeWidth) {
          // Transparent widened stroke: changes nothing on screen, only expands the hit area to a touch-friendly size.
          group.add(PathElement(
            id: id,
            path: _polyline(points),
            strokeWidth: hitStrokeWidth,
            stroke: Paint()
              ..color = const Color(0x00000000)
              ..style = PaintingStyle.stroke
              ..strokeWidth = hitStrokeWidth,
          ));
        }
      }

      _registerPoint(
        context,
        dataIndex: dataIndex,
        anchor: points.first,
        color: rowColor,
        texts: texts,
      );
    }
    return group;
  }

  /// Data item → component list; `{value: [...]}` / scalars / illegal items normalize uniformly.
  ///
  /// Returning `null` means the row has no drawable components (skip the whole row).
  static List<Object?>? _rowValues(SeriesModel model, int dataIndex) {
    final item = model.data[dataIndex];
    if (item == null) return null;
    if (item is List) return item.isEmpty ? null : item;
    if (item is Map) {
      final value = item['value'];
      if (value is List) return value.isEmpty ? null : value;
      return <Object?>[value];
    }
    return <Object?>[item];
  }

  /// Display text on an axis (for tooltips): category axes take the category name, value axes format by number.
  static String _displayText(ParallelAxisInstance axis, Object? value) {
    if (axis.isCategory) {
      final label = axis.categoryLabel(value);
      if (label != null) return label;
    }
    if (value is num) return _formatNumber(value);
    if (value is String) {
      final text = value.trim();
      final number = num.tryParse(text);
      return number == null ? text : _formatNumber(number);
    }
    return value?.toString() ?? '';
  }

  /// Integer values without `.0`, others keep original precision (same as tooltip number formatting).
  static String _formatNumber(num value) {
    if (value is int) return value.toString();
    if (!value.isFinite) return value.toString();
    if (value == value.truncateToDouble()) return value.toStringAsFixed(0);
    return value.toString();
  }

  /// Polyline path (start → vertices on each axis).
  static Path _polyline(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    return path;
  }

  /// One column's (visualMap.dimension) values across all data rows, used to complete the default value range.
  /// One row's color on the visualMap dimension; returns `null` when the row has no parseable value.
  static Color? _visualColorAt(
    VisualMap map,
    List<Object?> row,
    int dimension,
    List<Color> fallbackColors,
  ) {
    final number = _asDouble(
      dimension < row.length ? row[dimension] : null,
    );
    if (number == null || !number.isFinite) return null;
    return map.visualColorAt(
      number,
      fallbackColors: fallbackColors,
      rounded: true,
    ).color;
  }

  /// Series line color: `lineStyle.color > series.color > theme palette[seriesIndex]`.
  static Color _seriesColor(
    SeriesContext context,
    Map<String, dynamic>? lineStyle,
  ) {
    final raw = context.model.raw;
    return parseColor(lineStyle?['color']) ??
        parseColor(raw['color']) ??
        context.resolved.colorAt(context.paletteSlot);
  }

  /// Registers one data row's interaction point; the anchor takes the pixel point on the first axis.
  static void _registerPoint(
    SeriesContext context, {
    required int dataIndex,
    required Offset anchor,
    required Color color,
    required List<String> texts,
  }) {
    final collector = context.collector;
    if (collector == null) return;
    if (!anchor.dx.isFinite || !anchor.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: context.model.dataNameAt(dataIndex),
      value: null,
      pixel: anchor,
      color: color,
      dimensionTexts: List<String>.unmodifiable(texts),
    ));
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static double _positiveOr(double? value, double fallback) =>
      value != null && value.isFinite && value > 0 ? value : fallback;

  static double? _opacity(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite) return null;
    return number.clamp(0.0, 1.0).toDouble();
  }

  static double _lerp(double from, double to, double t) =>
      from + (to - from) * t.clamp(0.0, 1.0);
}
