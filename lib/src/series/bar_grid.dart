import 'dart:math' as math;
import 'dart:ui' show Rect;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';

/// The **shared implementation** of cartesian bar grids (ECharts `src/layout/barGrid.ts`).
///
/// Both `bar` and `pictorialBar` need the same computation: category bandwidth → per-column width / offset, stack baselines, bar rectangles. Keeping the algorithm in one place avoids two renderers each writing their own copy and then silently misaligning "side-by-side bar widths".
///
/// **ECharts rule: lay out per series type**. `barGrid.layout(seriesType, ...)` only counts series of the same `type` each time (`installBar.ts` / `installPictorialBar.ts` respectively `curry(layout, 'bar')` / `curry(layout, 'pictorialBar')`), so `seriesTypes` is an explicit parameter: `bar` only shares columns with `bar`, `pictorialBar` only with `pictorialBar`.
///
/// **Invariants**
/// - Bar width is derived only from category bandwidth: `xBandWidth` (vertical) / `yBandWidth` (horizontal); when both are empty (`boundaryGap: false`) it degrades to the **adjacent category pixel spacing** `|xToPixel(1) - xToPixel(0)|` (y for horizontal), i.e. the `plotRect` side length / `(category count - 1)`. Point spacing must be used, not `side length / category count`: the latter is a different quantity from category point geometry and makes bandwidth smaller by `(count - 1) / count`.
/// - Series of the same type on the same base axis are grouped by `stack` into "columns": same-`stack` series share one column and stack upward, different `stack`s (including no stack) each get their own side-by-side column. Column count and neighbor info come from [SeriesContext.allSeries] (**visible series only**, legend-hidden items take no column); empty degrades to a single column.
/// - "Same base axis" aligns with ECharts `barGrid.ts#eachSeriesOnAxisOnKey(baseAxis)`: vertical bars only require the same `xAxisIndex`, horizontal bars only the same `yAxisIndex`; `coordinateSystem` (default `cartesian2d`) must also match. Vertical bars on multiple y axes therefore share the same x base axis and split into side-by-side columns instead of covering each other over the whole bandwidth.
/// - The within-category side-by-side rule matches the ECharts default: `barGap` takes the caller's `gapDefault` (`bar` is `'10%'`, `pictorialBar` is `'-100%'`), `barCategoryGap` defaults to `max(35 - column count * 4, 15)%` (of bandwidth); an explicit `barWidth` wins, and `barMaxWidth` clamps both automatic and explicit widths.
abstract final class BarGrid {
  const BarGrid._();

  /// The default column count for `bar`: used to group layout by type.
  static const Set<String> barTypes = <String>{'bar'};

  /// The default column count for `pictorialBar`: laid out separately from `bar`.
  static const Set<String> pictorialBarTypes = <String>{'pictorialBar'};

  /// The ECharts default bar gap: `BaseBarSeries.defaultOption.defaultBarGap = '10%'`
  /// (`barGrid.ts` uses it to initialize `barGapOption`), as a fraction of bar width.
  static const double defaultBarGapRatio = 0.1;

  /// `pictorialBar` default `barGap: '-100%'` (`PictorialBarSeries.defaultOption`
  /// comment: most scenarios need overlap), likewise as a fraction of bar width.
  static const double defaultPictorialBarGapRatio = -1.0;

  /// The ECharts default `barCategoryGap` index: `max(35 - column count * 4, 15)%`.
  static const double defaultBarCategoryGapBase = 35;

  /// The percentage points the default `barCategoryGap` narrows by per extra column.
  static const double defaultBarCategoryGapStep = 4;

  /// The lower bound of the default `barCategoryGap` (percentage points).
  static const double defaultBarCategoryGapMin = 15;

  /// The polar bar default `barGap`: `barPolar.ts`'s `'30%'` (of bar width).
  static const double defaultPolarBarGapRatio = 0.30;

  /// The polar bar default `barCategoryGap`: `barPolar.ts`'s `'20%'` (of bandwidth).
  static const double defaultPolarBarCategoryGapRatio = 0.20;

  /// Numeric axis on y, category axis on x → vertical bars; the reverse (y category + x numeric) → horizontal bars.
  static bool isHorizontal(CartesainCoord coord) =>
      coord.yAxis.type == AxisType.category &&
      coord.xAxis.type != AxisType.category;

  /// Category bandwidth: prefer the coordinate object, degrade to **adjacent category point spacing**.
  ///
  /// With `boundaryGap: false`, category points land on both ends of the plot (`t = i / (count - 1)`), so bandwidth must be the same quantity as point spacing: `|xToPixel(1) - xToPixel(0)|`. Using `side length / category count` makes it smaller by `(count - 1) / count` (with 3 categories, only 2/3 of the real point spacing). First/last bars still stick out half a bar width each, which is unavoidable under `boundaryGap: false` and is clipped by the series layer's `clipRect`. With only one category there is no point spacing to measure, so it degrades to the whole side length.
  static double? bandWidth(
    SeriesContext context,
    CartesainCoord coord,
    bool horizontal, {
    Set<String> seriesTypes = barTypes,
  }) {
    final band = horizontal ? coord.yBandWidth : coord.xBandWidth;
    if (band != null) return band > 0 ? band : null;
    final count = _categoryCount(context, coord, horizontal, seriesTypes);
    if (count <= 0) return null;
    final extent =
        horizontal ? context.plotRect.height : context.plotRect.width;
    if (count == 1) return extent > 0 ? extent : null;
    final step = horizontal
        ? (coord.yToPixel(1) - coord.yToPixel(0)).abs()
        : (coord.xToPixel(1) - coord.xToPixel(0)).abs();
    return step > 0 ? step : null;
  }

  /// This series' bar width and offset relative to the category center.
  ///
  /// Aligned with `barGrid.ts#calcBarWidthAndOffset`: group columns by `stack`, explicit `barWidth` takes place first; columns hit by `barMaxWidth` are removed from automatic widths (giving up their gap along with their own share of the remaining amount), then automatic widths are recomputed from the remaining amount; the whole thing is centered on the category center.
  ///
  /// Two passes are necessary: the first pass's automatic width decides whether `barMaxWidth` hits, and only the second pass recomputes from the remaining amount "after removing fixed-width columns".
  static BarColumn columnLayout(
    SeriesContext context,
    double bandWidth,
    bool horizontal, {
    Set<String> seriesTypes = barTypes,
    double gapDefault = defaultBarGapRatio,
  }) {
    final bars = siblings(context, horizontal, seriesTypes);
    return columnLayoutForBars(
      context,
      bars,
      bandWidth,
      gapDefault: gapDefault,
    );
  }

  /// Polar bar column layout: default `barGap: '30%'`, `barCategoryGap: '20%'`
  /// (`barPolar.ts#calcRadialBar`).
  static BarColumn polarColumnLayout(
    SeriesContext context,
    List<SeriesModel> bars,
    double bandWidth,
  ) {
    return columnLayoutForBars(
      context,
      bars,
      bandWidth,
      gapDefault: defaultPolarBarGapRatio,
      categoryGapDefault: defaultPolarBarCategoryGapRatio,
    );
  }

  /// Computes this series' bar width and offset from [bars] (visible bar series on the same base axis).
  static BarColumn columnLayoutForBars(
    SeriesContext context,
    List<SeriesModel> bars,
    double bandWidth, {
    required double gapDefault,
    double? categoryGapDefault,
  }) {
    final keys = <String>[];
    final explicitWidths = <String, double>{};
    final maxWidths = <String, double>{};
    var gapRatio = gapDefault;
    double? explicitCategoryGap;
    var ownKey = '';
    var separateCount = 0;

    for (final series in bars) {
      final stack = series.stack;
      // Series without stack each form their own column; the key only needs to be unique within this layout.
      final key = stack ?? '__bar_${separateCount++}';
      if (!keys.contains(key)) keys.add(key);
      if (identical(series, context.model)) ownKey = key;

      final width = parsePercent(series.raw['barWidth'], bandWidth);
      if (width != null && width > 0) {
        explicitWidths.putIfAbsent(key, () => width);
      }
      final max = parsePercent(series.raw['barMaxWidth'], bandWidth);
      if (max != null && max > 0) maxWidths[key] = max;
      final gap = parseBarGap(series.raw['barGap']);
      if (gap != null) gapRatio = gap;
      final category = parsePercent(series.raw['barCategoryGap'], bandWidth);
      if (category != null) explicitCategoryGap = category;
    }

    if (keys.isEmpty) return const BarColumn(width: 0, centerOffset: 0);

    // The default gap narrows by **column count**: more columns, smaller inter-group gap (the `barGrid.ts` default formula).
    final categoryGap = explicitCategoryGap ??
        bandWidth *
            (categoryGapDefault ?? _defaultCategoryGapRatio(keys.length));

    // First pass: explicit widths take bandwidth first; ECharts does not limit a single bar to exceed bandwidth (`#6312`),
    // only clamps the remaining amount.
    var remained = bandWidth;
    for (final key in keys) {
      final width = explicitWidths[key];
      if (width == null) continue;
      remained -= math.min(remained, width);
    }

    // The first pass's automatic width is computed by **column count** (ECharts' `autoWidthCount` still includes fixed-width columns at this point),
    // it is only used to judge whether `barMaxWidth` hits.
    var autoCount = keys.length;
    var autoWidth = _autoWidth(remained, categoryGap, autoCount, gapRatio);

    // Second pass: fixed-width columns (explicit width or clamped by `barMaxWidth`) give up
    // "width + one barGap" and are removed from the automatic width denominator.
    final widths = <String, double>{};
    for (final key in keys) {
      final explicit = explicitWidths[key];
      if (explicit != null) {
        final width = _clampMaxWidth(explicit, maxWidths[key]);
        widths[key] = width;
        remained -= width + gapRatio * width;
        autoCount--;
        continue;
      }
      final maxWidth = maxWidths[key];
      if (maxWidth == null || maxWidth >= autoWidth) continue;
      final width = math.min(maxWidth, math.max(remained, 0.0));
      widths[key] = width;
      remained -= width + gapRatio * width;
      autoCount--;
    }

    autoWidth = autoCount <= 0
        ? 0.0
        : _autoWidth(remained, categoryGap, autoCount, gapRatio);
    for (final key in keys) {
      widths.putIfAbsent(key, () => autoWidth);
    }

    var widthSum = 0.0;
    for (final key in keys) {
      widthSum += widths[key]! * (1 + gapRatio);
    }
    widthSum -= widths[keys.last]! * gapRatio;

    var offset = -widthSum / 2;
    for (final key in keys) {
      final width = widths[key]!;
      if (key == ownKey) {
        return BarColumn(width: width, centerOffset: offset + width / 2);
      }
      offset += width * (1 + gapRatio);
    }
    return const BarColumn(width: 0, centerOffset: 0);
  }

  /// Vertical bar rectangle: category center + column offset → left/right bounds, stack baseline → vertex → top/bottom bounds.
  static Rect verticalRect(
    CartesainCoord coord,
    BarColumn column,
    int dataIndex,
    double start,
    double end,
  ) {
    final center = coord.xToPixel(dataIndex) + column.centerOffset;
    final top = coord.yToPixel(end);
    final bottom = coord.yToPixel(start);
    return Rect.fromLTRB(
      center - column.width / 2,
      math.min(top, bottom),
      center + column.width / 2,
      math.max(top, bottom),
    );
  }

  /// Horizontal bar rectangle: y is the category band (thickness), x is the numeric value (0 → accumulated value).
  static Rect horizontalRect(
    CartesainCoord coord,
    BarColumn column,
    int dataIndex,
    double start,
    double end,
  ) {
    final center = coord.yToPixel(dataIndex) + column.centerOffset;
    final from = coord.xToPixel(start);
    final to = coord.xToPixel(end);
    return Rect.fromLTRB(
      math.min(from, to),
      center - column.width / 2,
      math.max(from, to),
      center + column.width / 2,
    );
  }

  /// Stack start: the accumulated value of earlier series at the same dataIndex; missing / gap positions draw from 0.
  static double stackStart(SeriesContext context, int dataIndex) {
    final base = context.stackBase;
    if (dataIndex >= base.length) return 0;
    return base[dataIndex]?.toDouble() ?? 0;
  }

  /// Percentages like `'30%'` convert by [total]; numbers are used directly as px.
  static double? parsePercent(Object? value, double total) {
    if (value is num) {
      final number = value.toDouble();
      return number.isFinite ? number : null;
    }
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.endsWith('%')) {
      final percent =
          double.tryParse(text.substring(0, text.length - 1).trim());
      if (percent == null || !percent.isFinite) return null;
      return percent / 100 * total;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }

  /// `barGap` normalized to "a fraction of bar width": percentage strings by proportion, numbers directly as proportions
  /// (matching ECharts `parsePercent(barGap, 1)`).
  static double? parseBarGap(Object? value) {
    if (value is num) {
      final number = value.toDouble();
      return number.isFinite ? number : null;
    }
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.endsWith('%')) {
      final percent =
          double.tryParse(text.substring(0, text.length - 1).trim());
      if (percent == null || !percent.isFinite) return null;
      return percent / 100;
    }
    final number = double.tryParse(text);
    return number == null || !number.isFinite ? null : number;
  }

  /// Category count: the larger of the axis `data` length and the data lengths of same-type series participating in drawing.
  static int _categoryCount(
    SeriesContext context,
    CartesainCoord coord,
    bool horizontal,
    Set<String> seriesTypes,
  ) {
    final axis = horizontal ? coord.yAxis : coord.xAxis;
    var count = axis.data?.length ?? 0;
    for (final series in siblings(context, horizontal, seriesTypes)) {
      if (series.data.length > count) count = series.data.length;
    }
    return count;
  }

  /// All [seriesTypes] series on the same base axis (in declaration order, including itself).
  ///
  /// Only counts same-type series on the **same base axis**: vertical bars look at `xAxisIndex`, horizontal bars at `yAxisIndex` (ECharts `barGrid.ts` groups by baseAxis); `coordinateSystem` defaults to `'cartesian2d'` (`BaseBarSeries.defaultOption`). Bars hung on another base axis have their own bandwidth — mixing them in would only narrow this axis's bars for nothing.
  static List<SeriesModel> siblings(
    SeriesContext context,
    bool horizontal,
    Set<String> seriesTypes,
  ) {
    final all = context.allSeries;
    if (all.isEmpty) return <SeriesModel>[context.model];
    final own = context.model;
    final bars = <SeriesModel>[
      for (final series in all)
        if (_sharesBaseAxis(series, own, horizontal, seriesTypes)) series,
    ];
    if (!bars.any((series) => identical(series, own))) {
      bars.add(own);
    }
    return bars;
  }

  /// Whether [series] shares the base axis with this series and belongs to the same layout group.
  ///
  /// ECharts `barGrid.ts`'s `eachSeriesOnAxisOnKey(baseAxis)`: a vertical bar's base axis is the x axis (grouped by `xAxisIndex`), a horizontal bar's base axis is the y axis (grouped by `yAxisIndex`). The other axis's index does not affect column splitting.
  static bool _sharesBaseAxis(
    SeriesModel series,
    SeriesModel own,
    bool horizontal,
    Set<String> seriesTypes,
  ) {
    if (!seriesTypes.contains(series.type)) return false;
    // ECharts default `coordinateSystem: 'cartesian2d'`; explicitly giving another coordinate system means not a sibling.
    final system = series.raw['coordinateSystem'];
    if (system != null && system != 'cartesian2d') return false;
    return horizontal
        ? series.yAxisIndex == own.yAxisIndex
        : series.xAxisIndex == own.xAxisIndex;
  }

  /// Automatic column width: `(remaining amount - category gap) / (column count + (column count - 1) * barGap)`.
  static double _autoWidth(
    double remained,
    double categoryGap,
    int autoCount,
    double gapRatio,
  ) {
    return math.max(
      0.0,
      (remained - categoryGap) / (autoCount + (autoCount - 1) * gapRatio),
    );
  }

  /// The default `barCategoryGap` fraction: `max(35 - column count * 4, 15)%` (`barGrid.ts`).
  static double _defaultCategoryGapRatio(int columns) {
    final percent = math.max(
      defaultBarCategoryGapBase - columns * defaultBarCategoryGapStep,
      defaultBarCategoryGapMin,
    );
    return percent / 100;
  }

  static double _clampMaxWidth(double width, double? maxWidth) {
    if (maxWidth == null || maxWidth >= width) return width;
    return maxWidth;
  }
}

/// A single column's layout within the category band (ECharts `barGrid`'s `size` / `offset + size / 2`).
class BarColumn {
  const BarColumn({required this.width, required this.centerOffset});

  /// Bar width (width for vertical bars, thickness for horizontal bars).
  final double width;

  /// The offset from the category center to this column's center (px).
  final double centerOffset;
}
