import 'dart:math' as math;
import 'dart:ui' show Color, Paint, PaintingStyle, Path, Rect;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'visual_map_color.dart';

/// The `boxplot` series renderer: box + median line + whiskers, in vertical / horizontal orientations.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/boxplot/boxplotLayout.ts` (`calculateBase` / `layEndLine`: box width, whisker caps, and the median line all use the `boxWidth / 2` half-width)
/// - `src/chart/boxplot/BoxplotView.ts` (box fill + stroke, median line and whiskers in the same color)
/// - `src/chart/boxplot/BoxplotSeries.ts` (`itemStyle.color` is the box fill)
///
/// **Invariants**
/// - Data item shape `[low, Q1, median, Q3, high]` (or `{value: [...]}`); fewer than five elements, or any missing / non-finite / non-numeric component, skips the whole item — no "fake box" is drawn, and one dirty datum never drops the whole series.
/// - The category base axis decides the orientation: x is category → vertical (category center `xToPixel(index)`, values along y); y is category → horizontal (category center `yToPixel(index)`, values along x). When neither axis is category, throws [UnsupportedError] (same as bar: without category bandwidth the box width cannot be derived, and a silent empty chart is the hardest to debug).
/// - The box spans `Q1..Q3` along the numeric axis, with width from ECharts `calculateBase`'s `availableWidth = bandWidth * 0.8 - 2`, then clamped by `boxWidth` (default `[7, 50]` pixels, see [boxWidthOf]); `series.boxWidth` supports numbers / percentages. The median line spans the whole box width; whiskers run from `low` to `high`, with a whisker cap as wide as the box at each end (ECharts `layEndLine` uses the same `halfWidth`).
/// - Multiple series side by side: boxplots on the same base axis split into columns in declaration order (ECharts `boxplotLayout.calculateBase`'s `boxOffsetList` / `boxWidthList`); a single series has offset 0 and unchanged geometry.
/// - Styles: `itemStyle.color` fills (default white), `itemStyle.borderColor` strokes (default falls back to the palette series color, aligned with ECharts `visualDrawType: 'stroke'`), `itemStyle.borderWidth` (default 1, explicit 0 fills without stroking); the median line / whiskers / whisker caps all use the stroke color. An explicit `itemStyle.color` only changes the fill, not the stroke's palette fallback; to change the stroke, explicitly configure `itemStyle.borderColor`. Data-item-level `itemStyle` overrides per key by "data item > series" and takes no extra palette slot.
/// - One box = one interaction target: the three primitives go into a group with id `series:{si}:item:{di}`, and hitting any part of it resolves to that data item.
///
/// **Known deviations**
/// - Animation and `dataset.transform: boxplot` are unsupported (transform is explicitly rejected in `ChartModel.parse`).
/// - `emphasis.scale` does not change geometry: ECharts 6.1 `BoxplotView` only calls `setStatesStylesFromModel` and never consumes that field in source (the default `true` is also a no-op); this implementation matches.
/// - Data-item-level `emphasis.itemStyle` only goes through the series-level emphasis channel (the existing boundary shared with other series).
class BoxplotSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const BoxplotSeriesRenderer();

  /// The box fill default color (ECharts `itemStyle.color: tokens.color.neutral00`).
  static const Color defaultFillColor = Color(0xFFFFFFFF);

  /// The whisker cap width as a fraction of box width: 1 = as wide as the box (ECharts `layEndLine`).
  static const double capWidthRatio = 1;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final coord = context.cartesian;
    if (coord == null) return group;

    final horizontal = coord.yAxis.type == AxisType.category &&
        coord.xAxis.type != AxisType.category;
    // boxplot needs a category base axis: two numeric axes have no category center to place the box. Fail explicitly with the same rule as bar — release builds strip asserts, and a silent empty chart is the hardest to debug.
    if (!horizontal && coord.xAxis.type != AxisType.category) {
      throw UnsupportedError(
        'BoxplotSeriesRenderer needs one category base axis; both value axes '
        '(x=${coord.xAxis.type}, y=${coord.yAxis.type}) are not supported '
        '(there is no category band to place the box).',
      );
    }

    final bandWidth = _bandWidth(context, coord, horizontal);
    if (bandWidth == null || bandWidth <= 0) return group;
    // ECharts `boxplotLayout.calculateBase`: all boxplot series on the same base axis share one category band and split into side-by-side columns in declaration order; a single series has offset = 0 and width still `min(max(band * 0.8 - 2, 7), 50)`, with geometry matching the old implementation.
    final column = columnLayout(context, horizontal, bandWidth);
    final boxWidth = column.width;
    if (boxWidth <= 0) {
      // ECharts also treats `boxWidth: 0` as a zero-width box (invisible). Do not throw here, but never stay silent: otherwise users would only see a chart "with axes but no boxes".
      debugWarn(
        'boxplot boxWidth resolves to ${boxWidth}px, boxes are invisible; '
        'configure a positive boxWidth (px or percent of the category band).',
        key: 'boxplot.zeroWidth',
      );
      return group;
    }

    final seriesStyle = _asMap(context.model.raw['itemStyle']);
    final seriesFill = parseColor(seriesStyle?['color']) ?? defaultFillColor;
    // ECharts `visualDrawType: 'stroke'`: when `borderColor` is missing, do not take black — fall back to the palette series color (`visual/style.ts` writes the palette into stroke). Note that even with an explicit `itemStyle.color` (fill), stroke still takes this fallback; only an explicit `itemStyle.borderColor` (stroke) overrides it. Data-item-level itemStyle overrides per key by "data item > series", with fill / stroke / width each falling back independently.
    final seriesBorder = parseColor(seriesStyle?['borderColor']) ??
        context.resolved.colorAt(context.paletteSlot);
    final seriesBorderWidth = _borderWidthOrNull(seriesStyle) ?? 1;
    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;
    final halfWidth = boxWidth / 2;
    final visual = SeriesVisualMap.parse(context);

    for (var i = 0; i < context.model.data.length; i++) {
      final box = _boxOf(context.model.data[i]);
      if (box == null) continue;

      final itemStyle = _itemStyle(context.model.data[i]);
      final fillColor = parseColor(itemStyle?['color']) ?? seriesFill;
      final borderColor = parseColor(itemStyle?['borderColor']) ?? seriesBorder;
      final borderWidth = _borderWidthOrNull(itemStyle) ?? seriesBorderWidth;

      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final fill = emph?.fillAt(fillColor, progress) ?? fillColor;
      final visualColor = visual?.colorAtDataIndex(context, i);
      final strokeBase = visualColor?.color ?? borderColor;
      // Stroke target: an explicit `emphasis.itemStyle.borderColor` wins, otherwise keep the normal state.
      final strokeTarget = emph?.borderColor ?? strokeBase;
      final strokeColor = emph == null
          ? strokeBase
          : Color.lerp(strokeBase, strokeTarget, progress)!;
      final drawBorderWidth = emph == null
          ? borderWidth
          : emph.borderWidthAt(borderWidth, progress);
      final strokePaint = drawBorderWidth > 0
          ? (Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke)
          : null;
      final opacity = (state == EmphasisState.blur
              ? (config?.blurOpacityAt(1, progress) ?? 1.0)
              : (emph?.opacityAt(1, progress) ?? 1.0)) *
          (visualColor?.opacity ?? 1.0);

      final boxRect = _boxRect(
        coord,
        horizontal,
        i,
        box,
        boxWidth,
        column.centerOffset,
      );
      // One box is one whole interaction target: whiskers / box / median line go into a group with the same id.
      final boxplotGroup = GroupElement(
        id: seriesItemId(context.seriesIndex, i),
      );
      final whisker = PathElement(
        path: _whiskerPath(
          coord,
          horizontal,
          i,
          box,
          halfWidth * capWidthRatio,
          column.centerOffset,
        ),
        stroke: strokePaint,
        strokeWidth: drawBorderWidth,
      )..opacity = opacity;
      final body = PathElement(
        path: Path()..addRect(boxRect),
        fill: Paint()
          ..color = fill
          ..style = PaintingStyle.fill,
        stroke: strokePaint,
        strokeWidth: drawBorderWidth,
      )..opacity = opacity;
      final median = PathElement(
        path: _medianPath(coord, horizontal, i, box, boxRect),
        stroke: strokePaint,
        strokeWidth: drawBorderWidth,
      )..opacity = opacity;
      boxplotGroup
        ..add(whisker)
        ..add(body)
        ..add(median);
      group.add(boxplotGroup);

      context.collector?.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: i,
        seriesType: context.model.type,
        seriesName: context.model.name ?? '',
        dataName: context.model.dataNameAt(i),
        value: box.values,
        pixel: boxRect.center,
        color: strokeBase,
      ));
    }
    return group;
  }

  /// This series' box width and offset relative to the category center within the category band.
  ///
  /// Line by line aligned with ECharts `boxplotLayout.ts#calculateBase`:
  /// - the boxplot series count `n` on the same base axis (x for vertical, y for horizontal);
  /// - `available = bandWidth * 0.8 - 2`;
  /// - `boxGap = available / n * 0.3`;
  /// - `boxWidth = (available - boxGap * (n - 1)) / n`;
  /// - the k-th series (declaration order) `offset = boxWidth / 2 - available / 2 + k * (boxGap + boxWidth)`;
  /// - each series' width is then clamped to its own `boxWidth` bounds.
  ///
  /// With a single series, `boxGap = 0`, `boxWidth = available`, `offset = 0`, exactly matching [boxWidthOf].
  static BoxColumn columnLayout(
    SeriesContext context,
    bool horizontal,
    double bandWidth,
  ) {
    final siblings = _siblings(context, horizontal);
    final count = siblings.isEmpty ? 1 : siblings.length;
    final available = bandWidth * 0.8 - 2;
    final boxGap = available / count * 0.3;
    final baseWidth = (available - boxGap * (count - 1)) / count;
    var offset = baseWidth / 2 - available / 2;
    for (final series in siblings) {
      final bounds = boxWidthBounds(bandWidth, series.raw['boxWidth']);
      final width = math.min(math.max(baseWidth, bounds.lo), bounds.hi);
      if (identical(series, context.model)) {
        return BoxColumn(
          width: width.isFinite && width > 0 ? width : 0,
          centerOffset: offset,
        );
      }
      offset += boxGap + baseWidth;
    }
    return BoxColumn(
      width: boxWidthOf(bandWidth, option: context.model.raw['boxWidth']),
      centerOffset: 0,
    );
  }

  /// All boxplot series on the same base axis (in declaration order, including itself).
  ///
  /// ECharts `eachSeriesOnAxisOnKey(axis, key)` only counts boxplots on the same base axis; series with `coordinateSystem` explicitly set to non-`cartesian2d` do not participate. [SeriesContext.allSeries] only holds visible series: legend-hidden items take no column, and visible boxes re-spread across the category band (same side-by-side rule as bar).
  static List<SeriesModel> _siblings(
    SeriesContext context,
    bool horizontal,
  ) {
    final all = context.allSeries;
    final own = context.model;
    if (all.isEmpty) return <SeriesModel>[own];
    final siblings = <SeriesModel>[];
    for (final series in all) {
      if (series.type != 'boxplot') continue;
      final system = series.raw['coordinateSystem'];
      if (system != null && system != 'cartesian2d') continue;
      final sameBase = horizontal
          ? series.yAxisIndex == own.yAxisIndex
          : series.xAxisIndex == own.xAxisIndex;
      if (sameBase) siblings.add(series);
    }
    if (!siblings.any((series) => identical(series, own))) {
      siblings.add(own);
    }
    return siblings;
  }

  /// Box width: ECharts `calculateBase`'s `availableWidth` + `boxWidth` clamping.
  ///
  /// - `available = bandWidth * 0.8 - 2` (`calculateBase`'s available width);
  /// - then clamped to the `boxWidth` bounds: default `BoxplotSeries.defaultOption.boxWidth = [7, 50]`, both numbers are **pixels** (zrender `parsePercent` returns numbers as-is), i.e. `min(max(available, 7), 50)`;
  /// - `series.boxWidth` supports a single value or `[min, max]`: numbers are pixels, `'30%'` is a percentage of bandwidth; illegal values fall back to the default bounds (never silently dropping the config).
  static double boxWidthOf(double bandWidth, {Object? option}) {
    final bounds = boxWidthBounds(bandWidth, option);
    final available = bandWidth * 0.8 - 2;
    final width = math.min(math.max(available, bounds.lo), bounds.hi);
    return width.isFinite && width > 0 ? width : 0;
  }

  /// The `boxWidth` bounds `(lo, hi)`; default `[7, 50]` pixels.
  ///
  /// A single value `v` equals `[v, v]` (ECharts expands non-arrays into both ends the same way); arrays only take the first two items, and a missing second item falls back to the first. Percentages convert by [bandWidth].
  static ({double lo, double hi}) boxWidthBounds(
    double bandWidth,
    Object? option,
  ) {
    const double defaultLo = 7;
    const double defaultHi = 50;
    if (option == null) return (lo: defaultLo, hi: defaultHi);
    if (option is List) {
      final lo = _length(option.isNotEmpty ? option.first : null, bandWidth);
      final hi = _length(
        option.length > 1
            ? option[1]
            : (option.isNotEmpty ? option.first : null),
        bandWidth,
      );
      if (lo == null || hi == null) return (lo: defaultLo, hi: defaultHi);
      return (lo: lo, hi: hi);
    }
    final both = _length(option, bandWidth);
    if (both == null) return (lo: defaultLo, hi: defaultHi);
    return (lo: both, hi: both);
  }

  /// Numbers are pixels, `'30%'` converts by [bandWidth]; illegal / non-finite values return `null`.
  static double? _length(Object? value, double bandWidth) {
    if (value is num) return value.isFinite ? value.toDouble() : null;
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.endsWith('%')) {
      final percent =
          double.tryParse(text.substring(0, text.length - 1).trim());
      if (percent == null || !percent.isFinite) return null;
      return percent / 100 * bandWidth;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }

  /// Whiskers + whisker caps on both sides: the whole whisker line along the numeric axis, plus one end cap as wide as the box.
  ///
  /// [centerOffset] shifts the box along the category axis (the multi-series side-by-side `boxOffsetList`).
  static Path _whiskerPath(
    CartesainCoord coord,
    bool horizontal,
    int dataIndex,
    _Box box,
    double halfCap,
    double centerOffset,
  ) {
    final path = Path();
    if (horizontal) {
      final centerY = coord.yToPixel(dataIndex) + centerOffset;
      final lowX = coord.xToPixel(box.low);
      final highX = coord.xToPixel(box.high);
      path
        ..moveTo(lowX, centerY)
        ..lineTo(highX, centerY);
      for (final x in <double>[lowX, highX]) {
        path
          ..moveTo(x, centerY - halfCap)
          ..lineTo(x, centerY + halfCap);
      }
      return path;
    }
    final centerX = coord.xToPixel(dataIndex) + centerOffset;
    final lowY = coord.yToPixel(box.low);
    final highY = coord.yToPixel(box.high);
    path
      ..moveTo(centerX, lowY)
      ..lineTo(centerX, highY);
    for (final y in <double>[lowY, highY]) {
      path
        ..moveTo(centerX - halfCap, y)
        ..lineTo(centerX + halfCap, y);
    }
    return path;
  }

  /// Box rectangle: the numeric axis spans `Q1..Q3`, the category axis centers on the category center + [centerOffset], with width / height [width].
  static Rect _boxRect(
    CartesainCoord coord,
    bool horizontal,
    int dataIndex,
    _Box box,
    double width,
    double centerOffset,
  ) {
    if (horizontal) {
      final centerY = coord.yToPixel(dataIndex) + centerOffset;
      final q1X = coord.xToPixel(box.q1);
      final q3X = coord.xToPixel(box.q3);
      return Rect.fromLTRB(
        math.min(q1X, q3X),
        centerY - width / 2,
        math.max(q1X, q3X),
        centerY + width / 2,
      );
    }
    final centerX = coord.xToPixel(dataIndex) + centerOffset;
    final q1Y = coord.yToPixel(box.q1);
    final q3Y = coord.yToPixel(box.q3);
    return Rect.fromLTRB(
      centerX - width / 2,
      math.min(q1Y, q3Y),
      centerX + width / 2,
      math.max(q1Y, q3Y),
    );
  }

  /// Median line: one whole edge across the box (horizontal for vertical, vertical for horizontal).
  static Path _medianPath(
    CartesainCoord coord,
    bool horizontal,
    int dataIndex,
    _Box box,
    Rect boxRect,
  ) {
    final path = Path();
    if (horizontal) {
      final x = coord.xToPixel(box.median);
      path
        ..moveTo(x, boxRect.top)
        ..lineTo(x, boxRect.bottom);
      return path;
    }
    final y = coord.yToPixel(box.median);
    path
      ..moveTo(boxRect.left, y)
      ..lineTo(boxRect.right, y);
    return path;
  }

  /// Category bandwidth: prefer the coordinate object, degrade to adjacent category point spacing (same rule as bar / candlestick).
  static double? _bandWidth(
    SeriesContext context,
    CartesainCoord coord,
    bool horizontal,
  ) {
    final band = horizontal ? coord.yBandWidth : coord.xBandWidth;
    if (band != null) return band > 0 ? band : null;

    final axis = horizontal ? coord.yAxis : coord.xAxis;
    var count = axis.data?.length ?? 0;
    if (context.model.data.length > count) count = context.model.data.length;
    if (count <= 0) return null;

    if (count == 1) {
      final extent =
          horizontal ? context.plotRect.height : context.plotRect.width;
      return extent > 0 ? extent : null;
    }
    final step = horizontal
        ? (coord.yToPixel(1) - coord.yToPixel(0)).abs()
        : (coord.xToPixel(1) - coord.xToPixel(0)).abs();
    return step > 0 ? step : null;
  }

  /// Data-item-level `itemStyle`; list-shaped boxplot data has no such key.
  static Map<String, dynamic>? _itemStyle(Object? item) {
    if (item is! Map) return null;
    return _asMap(item['itemStyle']);
  }

  /// Stroke width: only explicit non-negative numbers are returned, otherwise `null` lets the caller fall back to series-level / default 1. An explicit 0 turns stroking off.
  static double? _borderWidthOrNull(Map<String, dynamic>? itemStyle) {
    final width = _asDouble(itemStyle?['borderWidth']);
    if (width == null || !width.isFinite || width < 0) return null;
    return width;
  }

  /// `[low, Q1, median, Q3, high]` (or `{value: [...]}`); illegal values return `null`.
  static _Box? _boxOf(Object? item) {
    final list = item is List
        ? item
        : item is Map && item['value'] is List
            ? item['value'] as List
            : null;
    if (list == null || list.length < 5) return null;
    final low = _asDouble(list[0]);
    final q1 = _asDouble(list[1]);
    final median = _asDouble(list[2]);
    final q3 = _asDouble(list[3]);
    final high = _asDouble(list[4]);
    if (low == null ||
        q1 == null ||
        median == null ||
        q3 == null ||
        high == null) {
      return null;
    }
    if (!low.isFinite ||
        !q1.isFinite ||
        !median.isFinite ||
        !q3.isFinite ||
        !high.isFinite) {
      return null;
    }
    return _Box(low: low, q1: q1, median: median, q3: q3, high: high);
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
}

/// The column layout of a single boxplot series within the category band (ECharts `boxOffsetList` / `boxWidthList` single-series slice).
class BoxColumn {
  const BoxColumn({required this.width, required this.centerOffset});

  /// Box width (pixels along the category axis).
  final double width;

  /// The offset from the category center to the box center (px); always 0 for a single series.
  final double centerOffset;
}

/// A normalized five-number summary.
class _Box {
  const _Box({
    required this.low,
    required this.q1,
    required this.median,
    required this.q3,
    required this.high,
  });

  final double low;
  final double q1;
  final double median;
  final double q3;
  final double high;

  /// The raw five-tuple for interaction / tooltip (in `[low, Q1, median, Q3, high]` order).
  List<num> get values => <num>[low, q1, median, q3, high];
}
