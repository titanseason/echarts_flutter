import '../chart/chart_model.dart';
import '../chart/dataset_resolver.dart' show DatasetSeriesMeta;
import '../coord/axis_model.dart';
import '../coord/single_axis.dart' show parseSingleAxisTime;
import '../util/debug_warn.dart' show debugWarn;
import 'data_zoom_target.dart'
    show dataZoomFilterModeOf, dataZoomTargetsX0, dataZoomTargetsY0;

/// Generates a zoomed [ChartModel] from a dataZoom percentage range.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/dataZoom/helper.ts#retrieveAxisSetting`
/// - `src/processor/dataSample.ts` / `SeriesData#filterSelf` (category-range filtering)
/// - `src/coord/axisHelper.ts#calculateCategoryInterval`
///
/// **Responsibility boundary**: this function is a pure function that only produces a new model, touching no option / Widget / elements.
/// `ChartBuilder` calls it **before building coordinates**, so axis ranges, stacking, series elements, and
/// tooltips all come from the same filtered data (technical design §6.2).
///
/// **Conventions**
/// - No-op: x / y each with `start <= 0 && end >= 100`. Illegal ranges (`start >=
///   end`) or non-finite values `assert` in debug and fall back to the full range in release; y ranges are
///   sorted first (`yStart > yEnd` is treated as a reversed window, not an error); NaN is never
///   produced under any circumstances.
/// - `category` x: `count = max(xAxis.data.length, the data lengths of all bound series)`,
///   take the closed-range indices by `count - 1` and filter `xAxis.data` and each bound series’
///   `data`; keep at least 1 category.
/// - `value` / `time` / `log` x: data is not clipped, only the current x range is linearly interpolated into
///   `xAxis.min/max`, with out-of-range values clamped back to the original range; series-layer `clipRect` covers the rest.
/// - `value` / `time` / `log` y: data is **not clipped**, only the current y range is linearly interpolated by the full y
/// extent (explicit `yAxis.min/max` first, otherwise [ChartModel.yExtents]) into axis 0's `yAxis.min/max`;
/// other y axes are kept as-is.
/// - `category` y: with `filterMode: 'filter'` (default) / `'weakFilter'`, filter `yAxis.data` and the series data bound to y axis 0 by the index
/// window; `'none'` / `'empty'` need “only change the axis window, not delete data”, and the current model has no category window offset,
/// so keep the original model and emit one de-duplicated debug warning,
/// never pretending to support it.
/// - Non-cartesian series (pie / radar / gauge / funnel) and series bound to other axes are
///   returned as-is (the same instance), with series order / indices unchanged.
///
/// Under value-axis zooming, [ChartModel.xExtents] / [ChartModel.yExtents] are still computed from the full data,
/// so two consecutive zooms do not accumulate error — each interpolates from the original data range.
ChartModel zoomedChartModel(
  ChartModel model, {
  required double start,
  required double end,
  double yStart = 0,
  double yEnd = 100,
  String yCategoryFilterMode = 'filter',
}) {
  var result = model;

  final xRange = _normalizeRange(start, end);
  if (xRange != null && model.xAxes.isNotEmpty) {
    final axis = model.xAxes.first;
    result = axis.type == AxisType.category
        ? _zoomCategoryAxis(result, axis, xRange.start, xRange.end)
        : _zoomContinuousXAxis(result, axis, xRange.start, xRange.end);
  }

  final yRange = _normalizeYRange(yStart, yEnd);
  if (yRange == null || model.yAxes.isEmpty) return result;

  final yAxis = result.yAxes.first;
  if (yAxis.type == AxisType.category) {
    if (yCategoryFilterMode == 'none' || yCategoryFilterMode == 'empty') {
      // ECharts' `AxisProxy#filterData` returns directly for 'none': only change the axis window, do not delete
      // data. A category-axis window needs an axis-level offset, and this implementation's category axis only has a data list,
      // so the window cannot be moved without deleting data; warn explicitly instead of silently filtering.
      debugWarn(
        "dataZoom y-axis category window is not implemented under filterMode '$yCategoryFilterMode'"
        '(Keeping the full category axis and all series data).',
        key: 'dataZoom-y-category-none',
      );
      return result;
    }
    return _zoomCategoryYAxis(result, yAxis, yRange.start, yRange.end);
  }
  // The y extent must take the full range before x filtering: the initial y percentage is seeded by the full extent, and
  // if `result.yExtents` (already shrunk by x category filtering) were used here, the same percentage would
  // map to different axis values, and the window would drift on re-seeding.
  return _zoomContinuousYAxis(
    result,
    yAxis,
    yRange.start,
    yRange.end,
    dataExtent: model.yExtents.first,
  );
}

/// Parses a dataZoom entry into a percentage window for x axis 0.
///
/// Refer to ECharts' `DataZoomModel#_updateRangeUse`
/// (`.refs/echarts/src/component/dataZoom/DataZoomModel.ts:394-415`) and
/// `AxisProxy#calculateDataWindow`
/// （`.refs/echarts/src/component/dataZoom/AxisProxy.ts`）：
/// - Decide **per end** whether `start` / `end` use percentages or axis values, not “any value field present means the whole window uses values”:
///   * Only `start` (or only `startValue`) written → that end follows its corresponding mode;
///   * Same end writes both `start` + `startValue` with no `rangeMode` → **percent
///   * Same end writes both `start` + `startValue` with no `rangeMode` → **percent
///     wins** (ECharts `_rangePropMode` defaults to `['percent', 'percent']`);
///   * Neither written for an end → that end takes the default endpoint (0% / 100%);
///   * `rangeMode: ['value' | 'percent', ...]` only takes effect when both fields of the same end exist
///     (or neither exists), overriding the default rule per end;
/// - value / time axes: axis values are linearly mapped to percentages by the full extent (explicit `axis.min/max` first, otherwise
///   `ChartModel.xExtents`); timestamps / date strings go through
///   [parseSingleAxisTime], consistent with the time-axis value convention;
/// - category axes: numbers are rounded to category indices, strings look up indices by category name in `xAxis.data`; out-of-range indices are clamped to `0..count-1`, and unfound / illegal values fall back to that end’s default;
/// - When one side is missing: the start defaults to 0%, the end to 100% (ECharts `percentExtent`);
/// - When one side is missing: the start defaults to 0%, the end to 100% (ECharts `percentExtent`);
/// - Reversed ranges are sorted first; the minimum window span is 1% (consistent with the interactive drag lower bound).
///
/// Returns `null` when the current x axis cannot provide a mappable extent (empty categories / zero-span numeric
/// range); the caller should fall back to `start` / `end` percentages. When no window fields are configured at all, returns
/// the full range `0..100` (consistent with the fallback result).
({double start, double end})? dataZoomValuePercentWindow(
  ChartModel model,
  Map<Object?, Object?> entry,
) {
  if (!dataZoomTargetsX0(entry)) return null;
  if (model.xAxes.isEmpty) return null;

  final axis = model.xAxes.first;
  final modes = _rangeModes(entry);
  if (axis.type == AxisType.category) {
    return _categoryPercentWindow(axis, entry, _categoryCount(model), modes);
  }

  final extent = _continuousZoomExtent(model.xExtents.first, axis);
  if (extent == null) return null;
  double? mapValue(Object? raw, double fallback) =>
      _valuePercent(axis, raw, extent, fallback: fallback);
  return _percentWindow(
    _resolveWindowEnd(
      modes.start,
      percent: entry['start'],
      value: entry['startValue'],
      fallback: 0,
      mapValue: mapValue,
    ),
    _resolveWindowEnd(
      modes.end,
      percent: entry['end'],
      value: entry['endValue'],
      fallback: 100,
      mapValue: mapValue,
    ),
  );
}

/// Parses a dataZoom entry into a percentage window for y axis 0.
///
/// Symmetric with [dataZoomValuePercentWindow] (per-end percent / value + `rangeMode`),
/// used for y axis 0's initial and interaction windows:
/// - Only entries with an explicit `yAxisIndex` containing 0 are recognized (the default horizontal rule binds x, not y);
/// - value / time / log: axis values are linearly mapped to percentages by the full extent (explicit `yAxis.min/max` first, otherwise
///   [ChartModel.yExtents]); timestamps / date strings go through
///   [parseSingleAxisTime]；
/// - category y: with `filterMode: 'filter'` / `'weakFilter'`, map by category index /
///   category name (same convention as x); with `'none'` / `'empty'`, the axis window is unimplemented,
///   returns `null` with an explicit warning (the caller falls back to percentages, and [zoomedChartModel] ultimately
///   keeps it as-is);
/// - One-side missing, reversed, out-of-range, and minimum 1% follow the same convention as x. Reversed input in percentage mode
///   (`start: 60, end: 40`) is likewise sorted to `40..60` first, consistent with [zoomedChartModel]'s
///   `_normalizeYRange`.
///
/// Returns `null` when the axis cannot provide a mappable extent, the target is not y axis 0, or
/// the y category axis uses an unimplemented `filterMode`; the caller should fall back to `start` / `end`
/// percentages.
({double start, double end})? dataZoomYValuePercentWindow(
  ChartModel model,
  Map<Object?, Object?> entry,
) {
  if (!dataZoomTargetsY0(entry)) return null;
  if (model.yAxes.isEmpty) return null;

  final axis = model.yAxes.first;
  final modes = _rangeModes(entry);
  if (axis.type == AxisType.category) {
    final filterMode = dataZoomFilterModeOf(entry);
    if (filterMode == 'none' || filterMode == 'empty') {
      debugWarn(
        "dataZoom y-axis category window is not implemented under filterMode '$filterMode'"
        '(Keeping the full category axis and all series data).',
        key: 'dataZoom-y-category-none',
      );
      return null;
    }
    return _categoryPercentWindow(axis, entry, _categoryCountY(model), modes);
  }

  final extent = _continuousZoomExtent(model.yExtents.first, axis);
  if (extent == null) return null;
  double? mapValue(Object? raw, double fallback) =>
      _valuePercent(axis, raw, extent, fallback: fallback);
  return _percentWindow(
    _resolveWindowEnd(
      modes.start,
      percent: entry['start'],
      value: entry['startValue'],
      fallback: 0,
      mapValue: mapValue,
    ),
    _resolveWindowEnd(
      modes.end,
      percent: entry['end'],
      value: entry['endValue'],
      fallback: 100,
      mapValue: mapValue,
    ),
  );
}

/// A category axis’ percentage window: indices / category names → `0..100`; a single category returns `null`.
///
/// x / y share the same convention (`count - 1` as denominator, rounding to indices), ensuring both directions'
/// `startValue` / `endValue` behave consistently with `start` / `end`.
({double start, double end})? _categoryPercentWindow(
  AxisModel axis,
  Map<Object?, Object?> entry,
  int count,
  ({_RangeMode start, _RangeMode end}) modes,
) {
  // A single category has no scalable index range; `zoomedChartModel` likewise keeps the full range.
  if (count <= 1) return null;
  double? mapValue(Object? raw, double fallback) =>
      _categoryPercent(axis, raw, count) ?? fallback;
  return _percentWindow(
    _resolveWindowEnd(
      modes.start,
      percent: entry['start'],
      value: entry['startValue'],
      fallback: 0,
      mapValue: mapValue,
    ),
    _resolveWindowEnd(
      modes.end,
      percent: entry['end'],
      value: entry['endValue'],
      fallback: 100,
      mapValue: mapValue,
    ),
  );
}

/// A dataZoom single-end window source mode: percentage or axis value.
enum _RangeMode { percent, value }

/// Parses `start` / `end` modes per end, corresponding to ECharts' `_updateRangeUse`.
///
/// ECharts' `_rangePropMode` persists across `setOption`; this implementation re-seeds on every option
/// change, with no “previous mode”, and defaults to
/// `DataZoomModel`'s `['percent', 'percent']`.
({_RangeMode start, _RangeMode end}) _rangeModes(
  Map<Object?, Object?> entry,
) {
  final raw = entry['rangeMode'];
  final explicit = <_RangeMode?>[null, null];
  if (raw is List) {
    for (var index = 0; index < 2 && index < raw.length; index++) {
      final value = raw[index];
      if (value == 'percent') {
        explicit[index] = _RangeMode.percent;
      } else if (value == 'value') {
        explicit[index] = _RangeMode.value;
      }
    }
  }

  _RangeMode resolve(Object? percent, Object? value, int index) {
    final hasPercent = percent != null;
    final hasValue = value != null;
    if (hasPercent && !hasValue) return _RangeMode.percent;
    if (!hasPercent && hasValue) return _RangeMode.value;
    // When both are written or neither is: rangeMode takes priority, otherwise percent (ECharts default).
    return explicit[index] ?? _RangeMode.percent;
  }

  return (
    start: resolve(entry['start'], entry['startValue'], 0),
    end: resolve(entry['end'], entry['endValue'], 1),
  );
}

/// Parses a single end’s percentage by mode; percent mode takes `start` / `end` directly (default endpoints),
/// value mode delegates to [mapValue] (falling back to [fallback] when unmappable).
double? _resolveWindowEnd(
  _RangeMode mode, {
  required Object? percent,
  required Object? value,
  required double fallback,
  required double? Function(Object? raw, double fallback) mapValue,
}) {
  if (mode == _RangeMode.percent) return _finite(percent) ?? fallback;
  return mapValue(value, fallback) ?? fallback;
}

/// Finite numbers (numbers / numeric strings); illegal values return `null`.
double? _finite(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : null;
  if (value is String) {
    final number = num.tryParse(value.trim());
    return number == null || !number.isFinite ? null : number.toDouble();
  }
  return null;
}

/// Percentage window normalization: sort, clamp to `0..100`, minimum span 1%.
///
/// ECharts `asc(percentWindow)`: reversed ranges are handled in ascending order rather than falling back to the full range.
({double start, double end}) _percentWindow(double? start, double? end) {
  var lo = (start ?? 0).clamp(0.0, 100.0).toDouble();
  var hi = (end ?? 100).clamp(0.0, 100.0).toDouble();
  if (lo > hi) {
    final swap = lo;
    lo = hi;
    hi = swap;
  }
  if (hi - lo < 1) {
    // Minimum window 1% (consistent with the dragDataZoomHandle / inside zoom lower bounds).
    final middle = (lo + hi) / 2;
    lo = middle - 0.5;
    hi = middle + 0.5;
    if (lo < 0) {
      lo = 0;
      hi = 1;
    } else if (hi > 100) {
      lo = 99;
      hi = 100;
    }
  }
  return (start: lo, end: hi);
}

/// A value / time / log axis' scalable extent: explicit `axis.min/max` first.
///
/// Same convention as [_zoomContinuousXAxis] / [_zoomContinuousYAxis], ensuring a percentage mapped from a value window
/// and handed to [zoomedChartModel] can return to the original axis values.
({double min, double max})? _continuousZoomExtent(
  ({num min, num max}) dataExtent,
  AxisModel axis,
) {
  final min = (axis.min ?? dataExtent.min).toDouble();
  final max = (axis.max ?? dataExtent.max).toDouble();
  if (!min.isFinite || !max.isFinite || max <= min) return null;
  return (min: min, max: max);
}

/// Axis value → percentage; `null` / non-finite / unparsable values fall back to [fallback].
double? _valuePercent(
  AxisModel axis,
  Object? raw,
  ({double min, double max}) extent, {
  required double fallback,
}) {
  if (raw == null) return fallback;
  final value = _axisValue(axis, raw);
  if (value == null || !value.isFinite) return fallback;
  final percent = (value - extent.min) / (extent.max - extent.min) * 100;
  return percent.clamp(0.0, 100.0).toDouble();
}

/// Parses a value / time axis' window endpoint.
///
/// Time axes first go through [parseSingleAxisTime] (`'2014-06-01'` is a date, not a number);
/// value / log axes only accept numbers / numeric strings / `DateTime` millisecond stamps.
double? _axisValue(AxisModel axis, Object? raw) {
  if (axis.type == AxisType.time) {
    return parseSingleAxisTime(raw, useUTC: axis.useUTC);
  }
  if (raw is DateTime) return raw.millisecondsSinceEpoch.toDouble();
  if (raw is num) return raw.isFinite ? raw.toDouble() : null;
  if (raw is String) {
    final number = num.tryParse(raw.trim());
    return number == null || !number.isFinite ? null : number.toDouble();
  }
  return null;
}

/// A category axis endpoint → percentage; illegal / unfound values return `null` (the caller takes the default endpoint).
double? _categoryPercent(AxisModel axis, Object? raw, int count) {
  if (raw == null) return null;
  int? index;
  if (raw is num) {
    if (raw.isFinite) index = raw.round();
  } else if (raw is String) {
    index = _categoryIndexOf(axis.data, raw);
  }
  if (index == null) return null;
  final clamped = index.clamp(0, count - 1);
  return clamped / (count - 1) * 100;
}

/// Category name → index; object categories like `{'value': 'Mon'}` are compared by `value`.
int? _categoryIndexOf(List<Object?>? data, String name) {
  if (data == null) return null;
  for (var i = 0; i < data.length; i++) {
    final item = data[i];
    final label =
        item is Map && item.containsKey('value') ? item['value'] : item;
    if (label == name) return i;
  }
  return null;
}

/// A percentage range with `start < end` and both in `0..100`; illegal values return `null` (= full range).
///
/// Illegal ranges `assert` in debug to expose configuration errors (technical design §6.2 / §8);
/// release builds keep falling back to the full range, so bad state never turns the whole chart blank.
({double start, double end})? _normalizeRange(double start, double end) {
  assert(
    start.isFinite && end.isFinite,
    'dataZoom range must be finite, got $start..$end',
  );
  if (!start.isFinite || !end.isFinite) return null;

  final s = start.clamp(0.0, 100.0).toDouble();
  final e = end.clamp(0.0, 100.0).toDouble();
  if (s <= 0 && e >= 100) return null;

  assert(
    s < e,
    'dataZoom range must satisfy start < end, got $start..$end',
  );
  if (s >= e) return null;
  return (start: s, end: e);
}

/// A y-window percentage range: reversed ranges are sorted first, then clamped / minimum-1% checked.
///
/// Unlike x's [_normalizeRange], a reversed range is legal input (`yStart: 60,
/// yEnd: 40` is equivalent to `40..60`), because the initial state may come from a reversed y-axis configuration; after sorting,
/// it is processed by exactly the same rules as x. Non-finite values `assert` in debug and
/// fall back to the full range in release.
({double start, double end})? _normalizeYRange(double start, double end) {
  assert(
    start.isFinite && end.isFinite,
    'dataZoom y range must be finite, got $start..$end',
  );
  if (!start.isFinite || !end.isFinite) return null;

  var s = start;
  var e = end;
  if (s > e) {
    final swap = s;
    s = e;
    e = swap;
  }
  s = s.clamp(0.0, 100.0).toDouble();
  e = e.clamp(0.0, 100.0).toDouble();
  if (s <= 0 && e >= 100) return null;
  if (s >= e) return null;
  return (start: s, end: e);
}

ChartModel _zoomCategoryAxis(
  ChartModel model,
  AxisModel axis,
  double start,
  double end,
) {
  final count = _categoryCount(model);
  if (count <= 1) return model;

  final startIndex = _categoryStartIndex(start, count);
  final endIndex = _categoryEndIndex(end, count, startIndex);

  final axisData = axis.data;
  final filteredAxisData =
      axisData == null ? null : _sliceAxisData(axisData, startIndex, endIndex);

  final series = <SeriesModel>[
    for (var i = 0; i < model.series.length; i++)
      _filterSeries(model.series[i], startIndex, endIndex),
  ];

  return ChartModel(
    xAxes: <AxisModel>[
      _copyAxis(axis, data: filteredAxisData),
      ...model.xAxes.skip(1),
    ],
    yAxes: model.yAxes,
    series: List<SeriesModel>.unmodifiable(series),
    calendar: model.calendar,
    singleAxis: model.singleAxis,
  );
}

/// A category y window: filters `yAxis.data` and series bound to y axis 0, and remaps
/// explicit category indices inside series, keeping `yAxis.data[i]` aligned with `series.data[i]`.
///
/// Only called under `filterMode: 'filter'` / `'weakFilter'` (see
/// [zoomedChartModel]); the “only change the axis window” semantics of `'none'` / `'empty'` need
/// an axis-level offset, which this implementation does not support.
ChartModel _zoomCategoryYAxis(
  ChartModel model,
  AxisModel axis,
  double start,
  double end,
) {
  final count = _categoryCountY(model);
  if (count <= 1) return model;

  final startIndex = _categoryStartIndex(start, count);
  final endIndex = _categoryEndIndex(end, count, startIndex);

  final labels = axis.data ?? const <Object?>[];
  final filteredAxisData = axis.data == null
      ? null
      : _sliceAxisData(axis.data!, startIndex, endIndex);

  final series = <SeriesModel>[
    for (var i = 0; i < model.series.length; i++)
      _filterSeriesY(model.series[i], labels, startIndex, endIndex),
  ];

  return ChartModel(
    xAxes: model.xAxes,
    yAxes: <AxisModel>[
      _copyAxis(axis, data: filteredAxisData),
      ...model.yAxes.skip(1),
    ],
    series: List<SeriesModel>.unmodifiable(series),
    calendar: model.calendar,
    singleAxis: model.singleAxis,
  );
}

int _categoryStartIndex(double start, int count) =>
    (start / 100 * (count - 1)).round().clamp(0, count - 1);

int _categoryEndIndex(double end, int count, int startIndex) {
  final index = (end / 100 * (count - 1)).round().clamp(0, count - 1);
  return index < startIndex ? startIndex : index;
}

/// Category count: the maximum of the axis category count and all bound cartesian series' category spans.
///
/// An ordinary series' category span is just `data.length` (one data item per category); heatmap
/// and category-axis scatter are exceptions — their first component is a **category index**:
/// heatmap `[x, y, value]`: a 5×5 heatmap has 25 data items but only 5 categories;
/// scatter `[categoryIndex, value]`: a boxplot's outlier overlay layer usually has more points than
///   categories (5 categories + 6 outliers).
/// Both count by “the largest trusted index + 1” ([SeriesModel.categorySpan]), or the percentage
/// range would convert by the wrong category count, cropping the whole chart empty / squeezing it narrow.
int _categoryCount(ChartModel model) {
  final labels = model.xAxes.first.data ?? const <Object?>[];
  var count = labels.length;
  for (final item in model.series) {
    if (!_boundToFirstXAxis(item)) continue;
    final int seriesCount;
    if (item.type == 'heatmap') {
      seriesCount = _heatmapCategoryCount(item, component: 0);
    } else if (item.type == 'scatter') {
      seriesCount = item.categorySpan(component: 0, labels: labels);
    } else {
      seriesCount = item.data.length;
    }
    if (seriesCount > count) count = seriesCount;
  }
  return count;
}

/// Category y count: the maximum of the axis category count and all series bound to y axis 0’s category spans.
///
/// Symmetric with [_categoryCount]:
/// heatmap's y is the second component of `[x, y, value]`;
/// horizontal scatter / line's y categories are explicit indices (or dataIndex when there is no explicit index),
///   taking the trusted span by [SeriesModel.categorySpan];
/// bar / pictorialBar renderers always use dataIndex as the category position, by data.length;
/// other series by data.length.
int _categoryCountY(ChartModel model) {
  final labels = model.yAxes.first.data ?? const <Object?>[];
  var count = labels.length;
  for (final item in model.series) {
    if (!_boundToFirstYAxis(item)) continue;
    final int seriesCount;
    if (item.type == 'heatmap') {
      seriesCount = _heatmapCategoryCount(item, component: 1);
    } else if (item.type == 'scatter' || item.type == 'line') {
      seriesCount = item.categorySpan(component: 1, labels: labels);
    } else {
      seriesCount = item.data.length;
    }
    if (seriesCount > count) count = seriesCount;
  }
  return count;
}

/// A heatmap's [component] category count: `max(component) + 1`, ignoring `null` /
/// non-finite / items without a numeric component.
///
/// Explicit indices are independent of the data items’ order in the array; gaps (e.g. 0, 2, 4) also keep the full span by the largest index,
/// ensuring percentage ranges line up with axis labels.
int _heatmapCategoryCount(SeriesModel series, {required int component}) {
  num? maxIndex;
  for (final item in series.data) {
    // Component 0 follows the existing x convention (at least two components count as an explicit index); component 1 takes
    // the heatmap's `[x, y, value]` second item.
    final index =
        component == 0 ? _explicitX(item) : _explicitComponent(item, component);
    if (index == null || !index.isFinite) continue;
    if (maxIndex == null || index > maxIndex) maxIndex = index;
  }
  if (maxIndex == null || maxIndex < 0) return 0;
  return maxIndex.ceil() + 1;
}

bool _boundToFirstXAxis(SeriesModel item) =>
    item.isCartesian && item.xAxisIndex == 0;

bool _boundToFirstYAxis(SeriesModel item) =>
    item.isCartesian && item.yAxisIndex == 0;

/// Axis category slicing: indices are first clamped back to `axisData`'s own length, avoiding slicing categories
/// into an empty list when series are longer than categories (an empty category axis would break tick / label layout).
List<Object?> _sliceAxisData(
  List<Object?> axisData,
  int startIndex,
  int endIndex,
) {
  if (axisData.isEmpty) return axisData;
  final last = axisData.length - 1;
  final from = startIndex.clamp(0, last);
  final to = endIndex.clamp(from, last);
  return List<Object?>.unmodifiable(axisData.sublist(from, to + 1));
}

/// Cartesian series bound to x axis 0 are sliced by the dataIndex closed range; other series are returned as-is.
///
/// When data items carry an explicit x component (heatmap's `[x, y, value]`, line / scatter's
/// `[x, y]`), they cannot be sliced by array position: data order is independent of x order. Such series are filtered by
/// x and have x remapped to local indices within the visible range (`x - startIndex`), or stale x pointing at hidden categories
/// would remain after zooming.
SeriesModel _filterSeries(SeriesModel series, int startIndex, int endIndex) {
  if (!_boundToFirstXAxis(series)) return series;
  if (_usesExplicitX(series)) {
    final filtered = _filterExplicitX(series, startIndex, endIndex);
    return _copySeries(series, filtered.data, rows: filtered.rows);
  }
  final data = series.data;
  if (data.isEmpty || startIndex >= data.length) {
    // When data is shorter than categories: there are no points in the visible range, so keep an empty list instead of falling back to the full range (falling back would
    // disguise “this category really has no data” as having data).
    return _copySeries(series, const <Object?>[], rows: const <int>[]);
  }
  final last = data.length - 1;
  final from = startIndex.clamp(0, last);
  final to = endIndex.clamp(from, last);
  return _copySeries(
    series,
    List<Object?>.unmodifiable(data.sublist(from, to + 1)),
    rows: <int>[for (var index = from; index <= to; index++) index],
  );
}

/// Cartesian series bound to y axis 0 are filtered by the category-index window.
///
/// Symmetric with [_filterSeries], but horizontal series’ category components sit in different positions by type:
/// - bar / pictorialBar renderers always use **dataIndex** as the category position, slicing by position;
/// - heatmap's y is the second component of `[x, y, value]`, filtered by explicit y and remapped;
/// - line / scatter only filter by explicit y when all non-null items carry a trusted y category component (index or category name),
///   otherwise slicing by position (consistent with the renderer’s `?? i` fallback).
///
/// After filtering, `yAxis.data[i]` and `series.data[i]` are re-aligned; stack / palette /
/// tooltip all build on the same filtered result, leaving no stale indices pointing at hidden categories.
SeriesModel _filterSeriesY(
  SeriesModel series,
  List<Object?> labels,
  int startIndex,
  int endIndex,
) {
  if (!_boundToFirstYAxis(series)) return series;
  if (_usesExplicitY(series, labels)) {
    final filtered = _filterExplicitY(series, labels, startIndex, endIndex);
    return _copySeries(series, filtered.data, rows: filtered.rows);
  }
  final data = series.data;
  if (data.isEmpty || startIndex >= data.length) {
    return _copySeries(series, const <Object?>[], rows: const <int>[]);
  }
  final last = data.length - 1;
  final from = startIndex.clamp(0, last);
  final to = endIndex.clamp(from, last);
  return _copySeries(
    series,
    List<Object?>.unmodifiable(data.sublist(from, to + 1)),
    rows: <int>[for (var index = from; index <= to; index++) index],
  );
}

/// Whether a series' data items carry an explicit y category component.
///
/// Only effective for line / scatter / heatmap: bar renderers do not read an explicit y component,
/// and candlestick / boxplot's second component is the close price / median (not a category index),
/// so they all slice by position. line / scatter are verified item by item — mixed forms (scalars + pairs)
/// slice by position, with semantics closest to ECharts' dataIndex fallback.
bool _usesExplicitY(SeriesModel series, List<Object?> labels) {
  if (series.type == 'heatmap') return true;
  if (series.type != 'line' && series.type != 'scatter') return false;
  if (labels.isEmpty) return false;
  var sawExplicit = false;
  for (final item in series.data) {
    if (item == null) continue;
    final index = SeriesModel.categoryIndexIn(
      item,
      component: 1,
      labels: labels,
    );
    if (index == null) return false;
    sawExplicit = true;
  }
  return sawExplicit;
}

/// A data item's y category index.
///
/// A heatmap's y is always a numeric index (`[x, y, value]`), allowed without `yAxis.data`
/// labels; line / scatter use [SeriesModel.categoryIndexIn] with the same convention as the renderer,
/// accepting both indices and category names.
int? _explicitYIndex(
  SeriesModel series,
  Object? item,
  List<Object?> labels,
) {
  if (series.type == 'heatmap') {
    final raw = _explicitComponent(item, 1);
    if (raw == null || !raw.isFinite) return null;
    final index = raw.toInt();
    return index < 0 ? null : index;
  }
  return SeriesModel.categoryIndexIn(item, component: 1, labels: labels);
}

/// Filters by explicit y categories and remaps to visible local indices; `null` / illegal entries are skipped directly.
({List<Object?> data, List<int> rows}) _filterExplicitY(
  SeriesModel series,
  List<Object?> labels,
  int startIndex,
  int endIndex,
) {
  final filtered = <Object?>[];
  final rows = <int>[];
  for (var index = 0; index < series.data.length; index++) {
    final item = series.data[index];
    final category = _explicitYIndex(series, item, labels);
    if (category == null) continue;
    if (category < startIndex || category > endIndex) continue;
    filtered.add(_rebaseYItem(item, startIndex));
    rows.add(index);
  }
  return (
    data: List<Object?>.unmodifiable(filtered),
    rows: List<int>.unmodifiable(rows),
  );
}

/// Remaps a data item's y category component, keeping the list / Map's original form and other fields.
///
/// String category names are kept as-is: the filtered `yAxis.data` still contains them, and the renderer
/// looks them up again via [SeriesModel.categoryIndexIn] to find local indices; only numeric indices are rebased,
/// numeric strings stay as category names.
Object? _rebaseYItem(Object? item, int offset) {
  if (item is List) {
    if (item.length < 2) return item;
    final copy = List<Object?>.from(item);
    copy[1] = _rebaseY(copy[1], offset);
    return copy;
  }
  if (item is Map) {
    final value = item['value'];
    if (value is! List || value.length < 2) return item;
    final copy = item is Map<String, dynamic>
        ? Map<String, dynamic>.from(item)
        : Map<Object?, Object?>.from(item);
    final rebased = List<Object?>.from(value);
    rebased[1] = _rebaseY(rebased[1], offset);
    copy['value'] = rebased;
    return copy;
  }
  return item;
}

Object? _rebaseY(Object? y, int offset) {
  // Only real num indices need to subtract the window start; numeric strings are category names, and the filtered
  // `yAxis.data` still contains them, so the renderer looks them up again by name to find local indices and they must not be rewritten.
  if (y is! num || !y.isFinite) return y;
  return y - offset;
}

/// Whether a series' data items carry an explicit x component.
///
/// - `heatmap` is always `[x, y, value]`, filtering by x even when individual items are illegal;
/// - `candlestick`'s `[open, close, low, high]` and `boxplot`'s
///   `[low, Q1, median, Q3, high]` first components are not x and must slice by position —
///   otherwise a boxplot would filter by its `low` values, cropping the whole series into a few random bars;
/// - Other cartesian series only filter by x when **all non-null items** carry numeric x;
///   mixed forms (scalars + pairs) still slice by dataIndex, with semantics closest to ECharts.
bool _usesExplicitX(SeriesModel series) {
  if (series.type == 'candlestick' || series.type == 'boxplot') return false;
  if (series.type == 'heatmap') return true;
  var sawExplicit = false;
  for (final item in series.data) {
    if (item == null) continue;
    if (_explicitX(item) == null) return false;
    sawExplicit = true;
  }
  return sawExplicit;
}

/// Filters by explicit x and remaps to visible local indices; `null` / illegal entries are skipped directly
/// (these entries would not draw elements anyway).
///
/// Also returns the retained rows' indices in the original data: dataset metadata (visualMap source columns)
/// must be sliced by the same rows, or colors would misalign.
({List<Object?> data, List<int> rows}) _filterExplicitX(
  SeriesModel series,
  int startIndex,
  int endIndex,
) {
  final filtered = <Object?>[];
  final rows = <int>[];
  for (var index = 0; index < series.data.length; index++) {
    final item = series.data[index];
    final x = _explicitX(item);
    if (x == null) continue;
    if (x < startIndex || x > endIndex) continue;
    filtered.add(_rebaseXItem(item, startIndex));
    rows.add(index);
  }
  return (
    data: List<Object?>.unmodifiable(filtered),
    rows: List<int>.unmodifiable(rows),
  );
}

/// A list-form x component: `[x, ...]` takes the first item, `Map` recurses into `value`.
///
/// Only numbers or numeric strings are accepted; non-numeric x like category names cannot be compared with the index range, returning
/// `null` (the caller falls back to position slicing).
num? _explicitX(Object? item) {
  if (item is List) {
    if (item.length < 2) return null;
    return _asNum(item.first);
  }
  if (item is Map) return _explicitX(item['value']);
  return null;
}

/// The [component]-th numeric component of a list form; `Map` recurses into `value`, and out-of-range /
/// non-numeric / non-list values return `null`.
num? _explicitComponent(Object? item, int component) {
  if (item is List) {
    if (component < 0 || component >= item.length) return null;
    return _asNum(item[component]);
  }
  if (item is Map) return _explicitComponent(item['value'], component);
  return null;
}

/// Remaps a data item's x component, keeping the list / Map's original form and other fields.
Object? _rebaseXItem(Object? item, int offset) {
  if (item is List) {
    if (item.isEmpty) return item;
    final copy = List<Object?>.from(item);
    copy[0] = _rebaseX(copy[0], offset);
    return copy;
  }
  if (item is Map) {
    final value = item['value'];
    if (value is! List || value.isEmpty) return item;
    final copy = item is Map<String, dynamic>
        ? Map<String, dynamic>.from(item)
        : Map<Object?, Object?>.from(item);
    final rebased = List<Object?>.from(value);
    rebased[0] = _rebaseX(rebased[0], offset);
    copy['value'] = rebased;
    return copy;
  }
  return item;
}

Object? _rebaseX(Object? x, int offset) {
  final number = _asNum(x);
  return number == null ? x : number - offset;
}

num? _asNum(Object? value) {
  if (value is num) return value;
  if (value is String) return num.tryParse(value.trim());
  return null;
}

ChartModel _zoomContinuousXAxis(
  ChartModel model,
  AxisModel axis,
  double start,
  double end,
) {
  final dataExtent = model.xExtents.first;
  // Percentages act on the “configured axis range”: explicit `xAxis.min/max` take priority over data extremes
  // (consistent with ECharts' axis extent convention). Otherwise, with data of `min: 0, max: 100` reaching only 30,
  // 50% would be wrongly interpolated to 15 instead of 50.
  final min = (axis.min ?? dataExtent.min).toDouble();
  final max = (axis.max ?? dataExtent.max).toDouble();
  final span = max - min;
  // A zero span has no range to interpolate; continuing to overwrite min/max would only produce an illegal scale.
  if (!span.isFinite || span <= 0) return model;

  final zoomMin = min + span * start / 100;
  final zoomMax = min + span * end / 100;
  return ChartModel(
    xAxes: <AxisModel>[
      _copyAxis(axis, min: zoomMin, max: zoomMax),
      ...model.xAxes.skip(1),
    ],
    yAxes: model.yAxes,
    series: model.series,
    calendar: model.calendar,
    singleAxis: model.singleAxis,
  );
}

/// y value-axis zooming: only overwrites axis 0's `yAxis.min/max`; series data stays in full.
///
/// The y extent takes the **full** data range (explicit `yAxis.min/max` first, otherwise
/// [ChartModel.yExtents]), not recomputed from x-filtered series, avoiding drift of “initial y window
/// percentage → axis value” after x category filtering. x / y windows can both be active at once.
ChartModel _zoomContinuousYAxis(
  ChartModel model,
  AxisModel axis,
  double start,
  double end, {
  required ({num min, num max}) dataExtent,
}) {
  final min = (axis.min ?? dataExtent.min).toDouble();
  final max = (axis.max ?? dataExtent.max).toDouble();
  final span = max - min;
  if (!span.isFinite || span <= 0) return model;

  final zoomMin = min + span * start / 100;
  final zoomMax = min + span * end / 100;
  return ChartModel(
    xAxes: model.xAxes,
    yAxes: <AxisModel>[
      _copyAxis(axis, min: zoomMin, max: zoomMax),
      ...model.yAxes.skip(1),
    ],
    series: model.series,
    calendar: model.calendar,
    singleAxis: model.singleAxis,
  );
}

/// Copies an axis configuration, only overriding [data] / [min] / [max].
///
/// [AxisModel] has no `copyWith`: explicit field-by-field copying ensures the compiler
/// will not silently miss a field when new ones are added (a compile error beats semantic drift).
AxisModel _copyAxis(
  AxisModel axis, {
  List<Object?>? data,
  num? min,
  num? max,
}) {
  return AxisModel(
    type: axis.type,
    min: min ?? axis.min,
    max: max ?? axis.max,
    interval: axis.interval,
    splitNumber: axis.splitNumber,
    boundaryGap: axis.boundaryGap,
    valueBoundaryGap: axis.valueBoundaryGap,
    scale: axis.scale,
    inverse: axis.inverse,
    name: axis.name,
    data: data ?? axis.data,
    useUTC: axis.useUTC,
    position: axis.position,
    offset: axis.offset,
    gridIndex: axis.gridIndex,
    nameLocation: axis.nameLocation,
    nameGap: axis.nameGap,
  );
}

/// Copies a series, only replacing `data` (`raw['data']` is replaced in sync, keeping both copies consistent).
SeriesModel _copySeries(
  SeriesModel series,
  List<Object?> data, {
  List<int>? rows,
}) {
  final raw = Map<String, dynamic>.from(series.raw)..['data'] = data;
  final meta = series.datasetMeta;
  final slicedMeta =
      meta == null || rows == null ? null : _sliceDatasetMeta(meta, rows);
  if (slicedMeta == null) {
    // When there is no metadata, do not leave the original `_datasetMeta` in raw either: it aligns by the old dataIndex
    // and no longer matches the filtered data (colors would silently misalign).
    raw.remove(DatasetSeriesMeta.optionKey);
  } else {
    raw[DatasetSeriesMeta.optionKey] = slicedMeta;
  }
  return SeriesModel(
    type: series.type,
    name: series.name,
    xAxisIndex: series.xAxisIndex,
    yAxisIndex: series.yAxisIndex,
    gridIndex: series.gridIndex,
    calendarIndex: series.calendarIndex,
    coordinateSystem: series.coordinateSystem,
    data: data,
    stack: series.stack,
    datasetMeta: slicedMeta,
    raw: raw,
  );
}

/// Dataset metadata is sliced by data-row indices (dataZoom only changes `series.data`).
DatasetSeriesMeta _sliceDatasetMeta(DatasetSeriesMeta meta, List<int> rows) {
  return DatasetSeriesMeta(
    dimensionNames: meta.dimensionNames,
    columns: Map<int, List<Object?>>.unmodifiable(<int, List<Object?>>{
      for (final entry in meta.columns.entries)
        entry.key: List<Object?>.unmodifiable(<Object?>[
          for (final row in rows)
            if (row >= 0 && row < entry.value.length) entry.value[row],
        ]),
    }),
    xDim: meta.xDim,
    yDim: meta.yDim,
    itemNameDim: meta.itemNameDim,
    horizontal: meta.horizontal,
  );
}
