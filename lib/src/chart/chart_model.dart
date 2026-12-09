import '../coord/axis_model.dart';
import '../coord/calendar_model.dart';
import '../coord/matrix_coord.dart';
import '../coord/parallel_coord.dart';
import '../coord/polar_model.dart';
import '../coord/single_axis.dart';
import '../util/debug_warn.dart';
import 'dataset_resolver.dart';

/// Series types supported by SP3 (boundaries W1 + W2).
///
/// A new type must also register a renderer, or it is rejected at parse
/// time — an unknown type silently degrading to an empty chart is one of the
/// hardest problems to debug in production (see `SUPPORT.md`).
const Set<String> kSupportedSeriesTypes = <String>{
  'line',
  'bar',
  'pie',
  'scatter',
  'heatmap',
  'candlestick',
  'radar',
  'gauge',
  'funnel',
  'boxplot',
  'pictorialBar',
  'themeRiver',
  'parallel',
  'chord',
};

/// Series types that do not consume cartesian axes: they do not affect the x / y axis data ranges.
const Set<String> kNonCartesianSeriesTypes = <String>{
  'pie',
  'radar',
  'gauge',
  'funnel',
  'themeRiver',
  'parallel',
  'chord',
};

/// Thrown when a series `type` is not in [kSupportedSeriesTypes].
///
/// Failing at parse time is safer than rendering wrong graphics: callers can
/// immediately pinpoint which series type is unsupported.
class UnsupportedSeriesException implements Exception {
  /// Creates the exception.
  const UnsupportedSeriesException(this.type);

  /// The `type` string from the raw option.
  final String type;

  @override
  String toString() =>
      'UnsupportedSeriesException: series type "$type" is not supported '
      '(supported: ${kSupportedSeriesTypes.join(', ')})';
}

/// Series types that support the polar coordinate system (SP6-B3).
///
/// `line` / `bar` / `scatter` may declare `coordinateSystem: 'polar'`; the
/// polar semantics of other series (heatmap / candlestick / pie / radar /
/// gauge / funnel) are not in this subset and are explicitly rejected at
/// parse time.
const Set<String> kPolarSeriesTypes = <String>{
  'line',
  'bar',
  'scatter',
};

/// Series types that support `coordinateSystem`.
const Set<String> kCoordinateSystemSeriesTypes = <String>{
  'line',
  'bar',
  'scatter',
  'heatmap',
  'candlestick',
  'boxplot',
};

/// The data model of a single series: it only describes "which data to draw
/// and which axis to bind", with no graphic information.
///
/// Reference implementation: `.refs/echarts/src/model/Series.ts`
/// (`getInitialData` / `getRawValue`) and
/// `src/data/helper/sourceHelper.ts` (data shape normalization).
///
/// **Invariant**: `data` stays exactly as in the option (never flattened in
/// advance); flattening only happens on demand in derived getters such as
/// [numericValues] / [xValues], so the same model serves both line point
/// lookup and candlestick four-tuples.
class SeriesModel {
  /// Creates a series model; normally constructed indirectly via [ChartModel.parse].
  const SeriesModel({
    required this.type,
    required this.raw,
    this.name,
    this.xAxisIndex = 0,
    this.yAxisIndex = 0,
    this.gridIndex = 0,
    this.polarIndex = 0,
    this.angleAxisIndex = 0,
    this.radiusAxisIndex = 0,
    this.calendarIndex = 0,
    this.parallelIndex = 0,
    this.matrixIndex = 0,
    this.coordinateSystem,
    this.data = const <Object?>[],
    this.stack,
    this.datasetMeta,
  });

  /// Series type, taken from [kSupportedSeriesTypes].
  final String type;

  /// Series name (used by legend / tooltip).
  final String? name;

  /// The bound x axis index, default `0` (ECharts default behavior).
  final int xAxisIndex;

  /// The bound y axis index, default `0`.
  final int yAxisIndex;

  /// The grid index the series belongs to (SP6-A1 only supports 0).
  ///
  /// Non-zero values are explicitly rejected by `ChartBuilder` before
  /// construction; the parse layer keeps the original value to avoid
  /// "multi-grid configs silently drawn on grid 0".
  final int gridIndex;

  /// The polar index the series belongs to (SP6-B3 only supports 0).
  ///
  /// Non-zero values are explicitly rejected by `ChartBuilder`, never
  /// silently falling back to polar 0.
  final int polarIndex;

  /// The angle axis index (SP6-B3 only supports 0).
  final int angleAxisIndex;

  /// The radius axis index (SP6-B3 only supports 0).
  final int radiusAxisIndex;

  /// The raw `coordinateSystem` value: `null` / `'cartesian2d'` / `'polar'` / `'calendar'`.
  ///
  /// `null` keeps the historical default semantics: cartesian series are
  /// treated as `cartesian2d`.
  final String? coordinateSystem;

  /// The bound calendar index (SP6-B4 only supports 0).
  final int calendarIndex;

  /// The bound `parallel` component index (the parallel-coordinates subset only supports 0).
  ///
  /// Non-zero values are explicitly rejected by `ChartBuilder`, never
  /// silently falling back to parallel 0.
  final int parallelIndex;

  /// The bound `matrix` component index (the matrix subset only supports 0).
  ///
  /// Non-zero values are explicitly rejected at parse time, never silently
  /// falling back to matrix 0.
  final int matrixIndex;

  /// Whether it is bound to the calendar coordinate system.
  bool get isCalendar => coordinateSystem == 'calendar';

  /// Whether it uses the polar coordinate system (`coordinateSystem: 'polar'`).
  bool get isPolar => coordinateSystem == 'polar';

  /// Whether it uses the matrix coordinate system (`coordinateSystem: 'matrix'`).
  ///
  /// Matrix series only consume the `matrix` component, do not participate
  /// in cartesian axis range computation, and never make `ChartBuilder` draw
  /// meaningless x / y axes.
  bool get isMatrix => coordinateSystem == 'matrix';

  /// Whether it is a parallel-coordinates series (`type: 'parallel'`).
  ///
  /// In ECharts, `coordinateSystem` defaults to `'parallel'` for parallel
  /// series, so the decision is made by `type` only: an explicit
  /// `coordinateSystem: 'parallel'` also goes through here.
  bool get isParallel => type == 'parallel';

  /// The raw data list; elements may be `num` / `List` / `Map` / `null` / `'-'`.
  final List<Object?> data;

  /// Original dimension columns kept when a dataset is materialized; `null`
  /// for series without a configured dataset / not hit by a visualMap.
  ///
  /// The materialized [data] keeps only "category + value" pairs (compatible
  /// with existing axis-range / stacking / `valueIndex` rules), so the third
  /// column (e.g. the `score` of `dataset-encode0`) can only be read through
  /// this metadata, see [datasetValueAt].
  final DatasetSeriesMeta? datasetMeta;

  /// Stack group name; `null` means no stacking.
  final String? stack;

  /// The raw series option, for renderers to read unmodeled fields such as styles.
  final Map<String, dynamic> raw;

  /// The index of the "main value" inside a data item list.
  ///
  /// Matches the ECharts value-taking rules: `[[x, y], ...]` takes `y`
  /// (index 1), heatmap `[x, y, value]` takes `value` (index 2), candlestick
  /// takes the close price (index 1), and boxplot takes the median (index 2,
  /// aligned with the ECharts `BoxplotSeries` five dimensions `[min, Q1,
  /// median, Q3, max]`).
  ///
  /// **Calendar heatmap is the exception**: with
  /// `coordinateSystem: 'calendar'`, data has the `[date, value]` shape and
  /// value is at index 1 (aligned with ECharts `Calendar.dimensions =
  /// ['time', 'value']`). Missing components always return `null`, **never
  /// falling back** to an adjacent component.
  int get valueIndex {
    if (type == 'heatmap' && !isCalendar) return 2;
    if (type == 'boxplot') return 2;
    return 1;
  }

  /// The "main value" of each datum: `num` as-is, lists by component
  /// [valueIndex], `Map` by `value`; `null` / `'-'` / illegal values /
  /// missing components all return `null`.
  ///
  /// Used by "one point, one value" consumers such as labels and tooltips;
  /// axis ranges must pick components by axis role, see
  /// [ChartModel.xExtents] / [ChartModel.yExtents].
  List<num?> get numericValues => <num?>[
        for (final item in data) _componentAt(item, valueIndex),
      ];

  /// The main value of datum [index]; returns `null` when out of range (for label rendering).
  num? valueAt(int index) {
    if (index < 0 || index >= data.length) return null;
    return numericValues[index];
  }

  /// The column index for the dataset's original dimension [dimension];
  /// returns `null` when it cannot be resolved.
  ///
  /// - Numbers: used directly as column indexes (must fall inside the
  ///   original dimension range when dataset metadata exists);
  /// - Strings: first matched exactly against dataset dimension names, then
  ///   tried as numeric strings;
  /// - Missing (`null`): takes the **last non-calculated dimension** per
  ///   ECharts `VisualMapModel#getDataDimensionIndex` — the last column when
  ///   metadata exists; otherwise handled by [datasetValueAt] as the
  ///   row-trailing component.
  ///
  /// Without dataset metadata (plain `series.data`), string dimension names
  /// cannot be resolved and only numeric indexes work. Out-of-range / illegal
  /// tokens always return `null` and never throw.
  int? datasetDimensionIndex(Object? dimension) {
    final meta = datasetMeta;
    if (dimension == null) {
      if (meta == null) return null;
      return meta.dimensionNames.isEmpty
          ? null
          : meta.dimensionNames.length - 1;
    }
    if (dimension is num) {
      if (!dimension.isFinite) return null;
      final index = dimension.toInt();
      if (index < 0) return null;
      if (meta != null && index >= meta.dimensionNames.length) return null;
      return index;
    }
    if (dimension is String) {
      if (meta != null) {
        for (var dim = 0; dim < meta.dimensionNames.length; dim++) {
          if (meta.dimensionNames[dim] == dimension) return dim;
        }
      }
      final index = int.tryParse(dimension.trim());
      if (index == null || index < 0) return null;
      if (meta != null && index >= meta.dimensionNames.length) return null;
      return index;
    }
    return null;
  }

  /// The value of datum [dataIndex] on the dataset's original dimension
  /// [dimension].
  ///
  /// Exclusively for consumers that take values by source column, such as
  /// `visualMap.dimension`: after `dataset` materialization, [data] keeps
  /// only pairs, and source columns (e.g. the `score` of `dataset-encode0`)
  /// are read from [datasetMeta]. A missing [dimension] takes the last
  /// non-calculated dimension per ECharts; without metadata it degrades to
  /// the row-trailing component (`[x, y]` → `y`, scalar → itself).
  /// Out-of-range / non-numeric / missing values always return `null` and
  /// never throw.
  num? datasetValueAt(int dataIndex, Object? dimension) {
    if (dataIndex < 0 || dataIndex >= data.length) return null;
    final meta = datasetMeta;
    if (meta == null && dimension == null) {
      final count = componentCountAt(dataIndex);
      if (count <= 0) return null;
      return _componentAt(data[dataIndex], count - 1);
    }
    final index = datasetDimensionIndex(dimension);
    if (index == null) return null;
    if (meta != null) {
      final column = meta.columns[index];
      if (column == null || dataIndex >= column.length) return null;
      return _datasetNumber(column[dataIndex]);
    }
    // Without metadata, parse by row components: the dimension must really
    // exist (a scalar only has dimension 0); an out-of-range dimension
    // returns null instead of treating the scalar as any dimension.
    final count = componentCountAt(dataIndex);
    if (index >= count) return null;
    return _componentAt(data[dataIndex], index);
  }

  /// Converts a dataset cell to a number: `num` as-is, numeric strings via
  /// `num.tryParse`, everything else (including `NaN` / `Infinity`) as `null`.
  static num? _datasetNumber(Object? value) {
    if (value is num) return value.isFinite ? value : null;
    if (value is String) {
      final number = num.tryParse(value.trim());
      return number != null && number.isFinite ? number : null;
    }
    return null;
  }

  /// The polar "main value" column.
  ///
  /// ECharts `polarDimensions = ['radius', 'angle']`: for list data,
  /// component 0 is the radius. Under the `[radius, angle]` shape the main
  /// value takes **component 0**, not the cartesian default component 1 —
  /// otherwise `[[5, 'Mon']]` would take the category name as the value and
  /// `[[5, 0]]` would take the angle as the tooltip / label / stack value.
  ///
  /// When the radius axis is a category axis (circumferential bars), the
  /// numeric axis rotates to the angle: lists take component 1, scalars still
  /// take themselves. With two category axes (punch card), prefer the third
  /// dimension and fall back to component 0 when missing.
  List<num?> polarValues({
    required bool angleCategory,
    required bool radiusCategory,
  }) {
    if (radiusCategory && !angleCategory) {
      return <num?>[
        for (final item in data) _componentAt(item, 1) ?? _componentAt(item, 0),
      ];
    }
    if (angleCategory && radiusCategory) {
      return <num?>[
        for (final item in data) _componentAt(item, 2) ?? _componentAt(item, 0),
      ];
    }
    return componentValues(0);
  }

  /// The raw component count of datum [index] (`List` / `Map.value`; 1 for scalars).
  ///
  /// Polar value-taking must distinguish "scalar = value-axis number" from
  /// "list = [radius, angle]": a scalar's component 1 falls back to itself,
  /// which must not be used to conclude that a second component exists.
  int componentCountAt(int index) {
    if (index < 0 || index >= data.length) return 0;
    final item = data[index];
    if (item is List) return item.length;
    if (item is Map) {
      final value = item['value'];
      if (value is List) return value.length;
      return 1;
    }
    return 1;
  }

  /// The data item name of datum [index]: returns `Map['name']` when present,
  /// otherwise an empty string.
  ///
  /// Unlike the series `name`: data item names come from
  /// `data: [{name: 'x', value: ...}]`, and tooltip `{b}` / per-item legend
  /// names use them. Out-of-range / illegal shapes always return an empty
  /// string and **never throw** (the render path must not fail entirely
  /// because of one dirty datum).
  String dataNameAt(int index) {
    if (index < 0 || index >= data.length) return '';
    final item = data[index];
    if (item is! Map) return '';
    final name = item['name'];
    if (name == null) return '';
    return name is String ? name : name.toString();
  }

  /// The candlestick low price (index 2); non-list items degrade to their main value.
  ///
  /// Only meaningful for the `candlestick` `[open, close, low, high]` shape:
  /// the axis range must be `min(low)..max(high)`; using the "last number"
  /// would drop the whole `low` segment.
  List<num?> get lowValues => <num?>[
        for (final item in data) _componentAt(item, 2),
      ];

  /// The candlestick high price (index 3); non-list items degrade to their main value.
  List<num?> get highValues => <num?>[
        for (final item in data) _componentAt(item, 3),
      ];

  /// All numeric components of the boxplot five-number summary: dimensions
  /// 0..4 of `[low, Q1, median, Q3, high]` expanded by column (5 numbers per
  /// data item).
  ///
  /// The axis range must cover all five numbers: taking only the median
  /// ([valueIndex]) would push the box edges and whiskers out of the plot
  /// area. Illegal / missing components stay `null` and are skipped by range
  /// computation; renderers separately skip incomplete data items entirely
  /// (see `BoxplotSeriesRenderer`).
  List<num?> get boxValues => <num?>[
        for (var index = 0; index < 5; index++) ...componentValues(index),
      ];

  /// Horizontal-axis values: `[x, y]` takes `x`, other shapes take the item index.
  ///
  /// Category axes do not consume this getter (the index is the category
  /// position); only "both x / y are numeric axes" (scatter, paired lines)
  /// treats it as the x component, see [ChartModel.xExtents].
  List<num> get xValues => <num>[
        for (var i = 0; i < data.length; i++) _unwrapX(data[i]) ?? i,
      ];

  /// The time-axis-only x component: date strings (`2016-10-4` /
  /// `2016-10-04 12:00`) are converted to millisecond timestamps, numbers
  /// as-is.
  ///
  /// Kept separate from [xValues]: strings on a numeric axis are still "no x
  /// component" and must not be silently interpreted as timestamps; only
  /// `AxisType.time` consumers (axis ranges / line point lookup) use it.
  ///
  /// [useUTC] passes the axis model (or top-level) `useUTC`: loose date
  /// strings without a timezone suffix are interpreted as UTC when true and
  /// as local time when false; ISO strings with `Z` / an offset are unaffected.
  List<num?> timeValues({bool useUTC = false}) => <num?>[
        for (final item in data) _timeComponentAt(item, useUTC: useUTC),
      ];

  static num? _timeComponentAt(Object? item, {required bool useUTC}) {
    if (item is Map) return _timeComponentAt(item['value'], useUTC: useUTC);
    if (item is List) {
      return item.isEmpty
          ? null
          : parseSingleAxisTime(item.first, useUTC: useUTC);
    }
    return parseSingleAxisTime(item, useUTC: useUTC);
  }

  /// Component [index] of a data item (for axis-role value-taking; illegal /
  /// missing values return `null`).
  ///
  /// Difference from [numericValues]: this method takes components by
  /// **position** without going through [valueIndex], so heatmap `x` / `y`
  /// axis ranges can take only components 0 / 1 without mistaking the color
  /// value (component 2) for a coordinate.
  List<num?> componentValues(int index) => <num?>[
        for (final item in data) _componentAt(item, index),
      ];

  /// Stack key: takes the `stack` group name directly; returns `null` without
  /// [stack].
  ///
  /// Aligned with ECharts `dataStack.ts`: stack groups aggregate **globally**
  /// by name, not split per axis pair. Series with the same stack name
  /// participate in the same samesign accumulation in series declaration
  /// order even when bound to different y axes; axis ranges then only count
  /// the series bound to each axis.
  ///
  /// **`pictorialBar` exception**: the key gets a `pictorialBar\0` prefix.
  /// ECharts 5.5 `PictorialBarSeries.getInitialData` clears `stack`
  /// (pictorial bars do not stack); this subset scopes same-name stacks to
  /// inside `pictorialBar` (a subset enhancement), keeping "multiple
  /// pictorialBar stacking" without cross-type accumulation with same-name
  /// `bar`. Bar grids are already grouped by series type (`BarGrid`), and a
  /// cross-type shared stack key would misalign both axis ranges and baselines
  /// — e.g. `bar{stack:'s', data:[10]}` + `pictorialBar{stack:'s', data:[20]}`
  /// would draw the pictorial bar above 10 and compute the axis max as 30.
  String? get stackKey {
    final value = stack;
    if (value == null) return null;
    return type == 'pictorialBar' ? 'pictorialBar\u0000$value' : value;
  }

  /// The **trustworthy** category index of data item [item] on a category
  /// axis; returns `null` when there is none.
  ///
  /// Only **list-shaped** data items can carry an explicit category component
  /// (`[...]` or `{value: [...]}`, with at least "index + value" two
  /// components). Numbers must fall in `[0, labels.length)`; strings are
  /// first looked up in [labels] by category name, then accepted as numeric
  /// strings within range; otherwise returns `null`.
  ///
  /// Scalars (`2`, `{value: 2}`) and single-element lists have no explicit
  /// category component: returns `null` and the caller falls back to
  /// dataIndex. Otherwise a category-axis scatter's y value would be taken
  /// as a category index (the first point of `data: [2, 0, 3, 1]` would fly
  /// to the 3rd category).
  ///
  /// Returns `null` as well when [labels] is empty (the category axis has no
  /// explicit category names).
  static int? categoryIndexIn(
    Object? item, {
    required int component,
    required List<Object?> labels,
  }) {
    if (labels.isEmpty) return null;
    final values = _componentList(item);
    // At least two components count as an "explicit index inside the data item": single-element lists and scalars are single-dimensional data.
    if (values == null || values.length < 2) return null;
    if (component < 0 || component >= values.length) return null;
    final raw = values[component];
    if (raw is num) {
      if (!raw.isFinite) return null;
      final index = raw.toInt();
      return index >= 0 && index < labels.length ? index : null;
    }
    if (raw is String) {
      final text = raw.trim();
      for (var i = 0; i < labels.length; i++) {
        if ('${labels[i]}' == text) return i;
      }
      final index = num.tryParse(text);
      if (index != null && index.isFinite) {
        final value = index.toInt();
        return value >= 0 && value < labels.length ? value : null;
      }
    }
    return null;
  }

  /// The number of category slots this series occupies: the maximum trustworthy
  /// category index of the [component] component + 1.
  ///
  /// For category-axis scatter: the point count usually exceeds the category
  /// count, and counting by `data.length` would invent empty category bands.
  /// Falls back to `data.length` when any data item lacks a trustworthy
  /// explicit index (positioned by dataIndex) or [labels] is empty, matching
  /// the rendering rules.
  int categorySpan({
    required int component,
    required List<Object?> labels,
  }) {
    if (labels.isEmpty) return data.length;
    var highest = -1;
    for (final item in data) {
      final index = categoryIndexIn(item, component: component, labels: labels);
      if (index == null) return data.length;
      if (index > highest) highest = index;
    }
    return highest < 0 ? data.length : highest + 1;
  }

  /// The component list of a data item: `[...]` or `{value: [...]}`; scalars
  /// return `null`.
  ///
  /// Scalars (including `{value: 42}`) are **single-dimensional** data; there
  /// is no such thing as a "component 0". Treating one as `[42]` would make
  /// a category axis's y value be mistaken for a category index.
  static List<Object?>? _componentList(Object? item) {
    if (item is List) return item;
    if (item is Map) {
      final value = item['value'];
      if (value is List) return value;
      return null;
    }
    return null;
  }

  /// Whether it participates in cartesian axis range computation.
  bool get isCartesian =>
      !kNonCartesianSeriesTypes.contains(type) &&
      !isPolar &&
      !isCalendar &&
      !isMatrix;

  /// The effective coordinate system: when undeclared, `'none'` for non-cartesian series and `'cartesian2d'` for the rest.
  String get effectiveCoordinateSystem {
    if (coordinateSystem != null) return coordinateSystem!;
    if (type == 'themeRiver') return 'singleAxis';
    if (type == 'parallel') return 'parallel';
    return kNonCartesianSeriesTypes.contains(type) ? 'none' : 'cartesian2d';
  }

  /// Takes the numeric value of component [index] of a data item.
  ///
  /// - `num` / numeric strings are scalars: every component equals itself;
  /// - Out-of-range `List` or a non-numeric component → `null` (`[x, null]`
  ///   never falls back to `x`);
  /// - `Map` recurses into `value`;
  /// - `null` / `'-'` / others → `null`.
  static num? _componentAt(Object? item, int index) {
    if (item is num) return item;
    if (item is String) return num.tryParse(item.trim());
    if (item is List) {
      if (index < 0 || index >= item.length) return null;
      final value = item[index];
      if (value is num) return value;
      if (value is String) return num.tryParse(value.trim());
      return null;
    }
    if (item is Map) return _componentAt(item['value'], index);
    return null;
  }

  /// The x component of `[x, y]`; scalars / short lists have no explicit x.
  static num? _unwrapX(Object? item) {
    if (item is List) {
      if (item.length < 2) return null;
      final x = item.first;
      return x is num ? x : num.tryParse('$x');
    }
    if (item is Map) return _unwrapX(item['value']);
    return null;
  }
}

/// The samesign accumulator of one stack group ([SeriesModel.stackKey]).
///
/// Reference implementation: `.refs/echarts/src/processor/dataStack.ts`
/// (`calculateStack`). ECharts defaults to `stackStrategy: 'samesign'`: a new
/// value only stacks onto the nearest earlier accumulated value with the
/// **same sign** (or 0); when no same-sign predecessor exists, a new segment
/// starts from 0. Positive and negative values each maintain their own
/// accumulation chain, and adjacent same-sign values are each other's
/// "nearest predecessor", so each chain's accumulated value is the sum of all
/// values in that sign segment — `positive[i]` / `negative[i]` are the
/// group's positive / negative stack heights at dataIndex i.
///
/// **Single implementation**: [ChartModel.yExtents] (axis ranges) and
/// `ChartBuilder` (render baselines) share this class, avoiding silent
/// mismatches like "ranges computed with stacking, rendering without".
class StackAccumulator {
  /// Creates an accumulator; [key] is only for debugging.
  StackAccumulator([this.key]);

  /// Stack group key ([SeriesModel.stackKey]), debugging only.
  final String? key;

  final List<num?> _positive = <num?>[];
  final List<num?> _negative = <num?>[];

  /// Accumulated values of the positive segment per dataIndex; indexes that did not participate are `null`.
  List<num?> get positive => List<num?>.unmodifiable(_positive);

  /// Accumulated values of the negative segment per dataIndex; indexes that did not participate are `null`.
  List<num?> get negative => List<num?>.unmodifiable(_negative);

  /// The baseline this series should stack on: the "nearest same-sign
  /// predecessor" accumulated value at each dataIndex.
  ///
  /// Same length as [values]; missing / gap positions are `null` (= draw
  /// from 0). The return value is an immutable copy, so renderers cannot
  /// pollute the accumulator in return.
  List<num?> baseFor(List<num?> values) {
    return List<num?>.unmodifiable(<num?>[
      for (var i = 0; i < values.length; i++) _baseFor(values[i], i),
    ]);
  }

  /// Merges this series' [values] into the accumulation chain; `null` gaps and non-finite values are skipped as-is.
  void push(List<num?> values) {
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      if (value == null || !value.isFinite) continue;
      final chain = _chainFor(value, i);
      while (chain.length <= i) {
        chain.add(null);
      }
      chain[i] = (chain[i] ?? 0) + value;
    }
  }

  /// The baseline a value should stack on (the same-sign predecessor's accumulated value).
  num? _baseFor(num? value, int index) {
    if (value == null) {
      // A gap's own baseline does not participate in drawing, but the "earlier accumulated value at the same dataIndex" rule is kept.
      return _at(_positive, index) ?? _at(_negative, index);
    }
    if (value > 0) return _at(_positive, index);
    if (value < 0) return _at(_negative, index);
    // 0 has the same sign as both chains: prefer continuing an existing segment, so zero values do not drag primitives back to the 0 baseline.
    return _at(_positive, index) ?? _at(_negative, index);
  }

  /// The accumulation chain a value should merge into; 0 prefers continuing an **existing** positive / negative segment.
  List<num?> _chainFor(num value, int index) {
    if (value > 0) return _positive;
    if (value < 0) return _negative;
    if (_at(_positive, index) != null) return _positive;
    if (_at(_negative, index) != null) return _negative;
    return _positive;
  }

  static num? _at(List<num?> chain, int index) =>
      index >= 0 && index < chain.length ? chain[index] : null;
}

/// The data model of one option: axis configs + series list + data ranges.
///
/// The **only** entry point for series / axis at parse time (`ChartBuilder`
/// only consumes this class and no longer reads the option's series / axis
/// fields); layout fields such as `grid` are still read directly from the
/// option by the layout layer. Parsing builds no `Scale` and touches no
/// pixels, so it can be tested independently of the widget layer.
class ChartModel {
  /// Creates a model; normally constructed via [parse].
  ///
  /// Cannot be `const`: ranges are `late final` caches (see [xExtents]), and
  /// a `const` constructor does not allow lazily initialized fields.
  ChartModel({
    required this.xAxes,
    required this.yAxes,
    required this.series,
    this.polars = const <PolarModel>[],
    this.angleAxes = const <AxisModel>[],
    this.radiusAxes = const <AxisModel>[],
    this.calendar,
    this.singleAxis,
    this.parallel,
    this.matrix,
  });

  /// Normalized x axis configs, at least one.
  final List<AxisModel> xAxes;

  /// Normalized y axis configs, at least one.
  final List<AxisModel> yAxes;

  /// The series list, in the same order as the option.
  final List<SeriesModel> series;

  /// Polar configs; SP6-B3 only supports 0 or 1 item.
  final List<PolarModel> polars;

  /// Angle axis configs; SP6-B3 only supports 0 or 1 item.
  final List<AxisModel> angleAxes;

  /// Radius axis configs; SP6-B3 only supports 0 or 1 item.
  final List<AxisModel> radiusAxes;

  /// The single calendar component config; `null` means the option declares no `calendar`.
  ///
  /// Multiple calendars / illegal ranges fail explicitly at the [parse]
  /// stage, leaving no half-parsed state.
  final CalendarModel? calendar;

  /// The horizontal single-axis component config; `null` means the option declares no `singleAxis`.
  ///
  /// Only consumed by `themeRiver`; other series do not become single-axis
  /// charts because of it.
  final SingleAxisModel? singleAxis;

  /// The parallel-coordinates component config + axis list; `null` means the option is not a parallel-coordinates chart.
  ///
  /// Coordinates are only built when a `parallel` series exists (see
  /// `ChartBuilder._createParallel`); when `parallelAxis` is missing, the
  /// axis count is inferred from the maximum component count of data rows.
  final ParallelModel? parallel;

  /// The `matrix` component config; `null` means the option declares no `matrix`.
  ///
  /// Only heatmap / scatter with `coordinateSystem: 'matrix'` consume it; the
  /// parse result is still kept when there is no matrix series, for tests /
  /// debugging to read.
  final MatrixModel? matrix;

  /// Parses an ECharts option.
  ///
  /// - `xAxis` / `yAxis` may be a single object or an array; when missing
  ///   they degrade to a category x axis + value y axis (the ECharts
  ///   single-axis default).
  /// - When an axis object is declared, the axis type is inferred per ECharts
  ///   `getAxisType`: an explicit `type` wins, otherwise "has `data` →
  ///   category, no `data` → value"; the polar `angleAxis` / `radiusAxis`
  ///   follow the same rule.
  /// - `series` must be an array, empty by default; each item must have a
  ///   supported `type`.
  /// - Series types are validated first, then the `dataset` is parsed
  ///   ([resolveDatasetOption]): the `data` / category axis labels
  ///   materialized from the dataset do not change the semantics of existing
  ///   `series.data`; without a dataset this method behaves exactly as before.
  /// - An unknown `type` throws [UnsupportedSeriesException], a missing `type`
  ///   throws `ArgumentError`.
  static ChartModel parse(Map<String, dynamic> option) {
    // Normalize a single-object `series` first, or `resolveDatasetOption`
    // would treat a "non-array" as "no series" and return it unchanged,
    // silently skipping the dataset.
    final normalized = _normalizeSeriesOption(option);
    _validateSeriesTypes(normalized['series']);
    // The boxplot dataset check must run **before** `resolveDatasetOption`:
    // after materialization the series carries two-column `series.data`, and
    // a later check could no longer tell it was dataset-generated.
    _validateBoxplotDataset(normalized['series'], normalized);
    _validateThemeRiverDataset(normalized['series'], normalized);
    _validateParallelDataset(normalized['series'], normalized);
    _validateMatrixDataset(normalized['series'], normalized);
    _validateChordDataset(normalized['series'], normalized);
    final resolved = resolveDatasetOption(normalized);
    final series = _parseSeries(resolved['series']);
    _validateChordSeries(series);
    final polars = _parsePolars(resolved['polar']);
    // Polar series must explicitly declare a `polar` component; when missing,
    // fail directly and never silently fall back to cartesian coordinates
    // (that would draw [radius, angle] as [x, y], a completely wrong chart).
    if (series.any((item) => item.isPolar) && polars.isEmpty) {
      throw UnsupportedError(
        'series declares coordinateSystem: "polar" but the option has no '
        '`polar` component. Add `polar: {}` (SP6-B3 requires an explicit '
        'polar component; it does not fall back to cartesian2d).',
      );
    }
    // Dataset encode channels are only modeled on cartesian x / y and cannot
    // express `[radius, angle]` with axisIndex bindings; silently reusing
    // them would draw the columns in the wrong order.
    if (polars.isNotEmpty && option['dataset'] != null) {
      throw UnsupportedError(
        'dataset + polar is not supported: dataset encodes x / y columns, '
        'while polar needs `[radius, angle]` columns and angleAxis / '
        'radiusAxis bindings. Materialize `series.data` instead.',
      );
    }
    final calendar = resolved['calendar'] == null
        ? null
        : CalendarModel.parse(resolved['calendar']);
    _validateCalendarSeries(series, calendar);
    _validateCalendarDataset(series, resolved);
    // ECharts themeRiver depends on singleAxis: when undeclared, add one with
    // the single-axis default `value`, or renderers get no x coordinate. Only
    // parse `singleAxis` when a themeRiver exists, so unrelated charts do not
    // fail entirely because of one illegal single-axis config (ignored for
    // non-themeRiver).
    // ECharts top-level `useUTC` defaults to false: time axis labels / loose
    // date strings are interpreted in local time; axis-level `useUTC` can
    // still override (an extension of this implementation; ECharts only has
    // the top level).
    final useUTC = _asBool(resolved['useUTC']) ?? false;
    final hasThemeRiver = series.any((item) => item.type == 'themeRiver');
    final parsedSingleAxis = hasThemeRiver
        ? SingleAxisModel.parse(resolved['singleAxis'], useUTC: useUTC)
        : null;
    final singleAxis = hasThemeRiver
        ? (parsedSingleAxis ?? const SingleAxisModel(type: AxisType.value))
        : null;
    // Axis type rules align with ECharts `axisModelCreator.getAxisType`:
    // `option.type || (option.data ? 'category' : 'value')`. `fallbackType`
    // only applies when the axis is **missing as a whole** (the option has no
    // such axis) — then the classic single-axis default "x category / y
    // value" is kept, preserving the renderability of pure `series.data`
    // charts.
    final xAxes = _parseAxes(
      resolved['xAxis'],
      fallbackType: AxisType.category,
      allowedPositions: const <String>{'top', 'bottom'},
      defaultUseUTC: useUTC,
    );
    final yAxes = _parseAxes(
      resolved['yAxis'],
      fallbackType: AxisType.value,
      allowedPositions: const <String>{'left', 'right'},
      defaultUseUTC: useUTC,
    );
    final xAxesWithData = _inferCategoryData(xAxes, series, xAxis: true);
    final yAxesWithData = _inferCategoryData(yAxes, series, xAxis: false);
    _validateDatasetHorizontalSeries(
      series,
      normalized,
      xAxesWithData,
      yAxesWithData,
    );
    final parallel = _parseParallel(resolved, series);
    final matrix = MatrixModel.parse(resolved['matrix']);
    _validateMatrixSeries(series, matrix);
    return ChartModel(
      xAxes: xAxesWithData,
      yAxes: yAxesWithData,
      series: series,
      polars: polars,
      angleAxes: polars.isEmpty
          ? const <AxisModel>[]
          : _parseAxes(
              resolved['angleAxis'],
              fallbackType: AxisType.value,
              allowedPositions: const <String>{},
              // ECharts component/polar/install.ts: angleAxis splitNumber 12.
              defaultSplitNumber: 12,
              defaultUseUTC: useUTC,
            ),
      radiusAxes: polars.isEmpty
          ? const <AxisModel>[]
          : _parseAxes(
              resolved['radiusAxis'],
              fallbackType: AxisType.value,
              allowedPositions: const <String>{},
              // ECharts component/polar/install.ts: radiusAxis splitNumber 5.
              defaultSplitNumber: 5,
              defaultUseUTC: useUTC,
            ),
      calendar: calendar,
      singleAxis: singleAxis,
      parallel: parallel,
      matrix: matrix,
    );
  }

  /// Wraps a single-object `series` into a one-element list; other shapes are
  /// returned as-is.
  ///
  /// Only does one shallow copy at the parse entry point and never mutates
  /// the caller's Map; dataset / axis parsing then always sees the uniform
  /// "series is definitely a List" shape.
  static Map<String, dynamic> _normalizeSeriesOption(
    Map<String, dynamic> option,
  ) {
    final raw = option['series'];
    if (raw is! Map) return option;
    return <String, dynamic>{
      ...option,
      'series': <Object?>[raw],
    };
  }

  /// Validates the single-calendar subset for `coordinateSystem: 'calendar'`.
  ///
  /// Fails explicitly instead of falling back to cartesian coordinates: date
  /// strings treated as numeric axis data usually parse to `null` / indexes,
  /// and the picture would "look like a chart but every point is misplaced".
  static void _validateCalendarSeries(
    List<SeriesModel> series,
    CalendarModel? calendar,
  ) {
    for (var i = 0; i < series.length; i++) {
      final item = series[i];
      if (!item.isCalendar) continue;
      if (calendar == null) {
        throw UnsupportedError(
          'series[$i] (${item.type}) declares coordinateSystem "calendar" '
          'but option.calendar is missing; a calendar component is required.',
        );
      }
      if (item.type != 'heatmap' && item.type != 'scatter') {
        throw UnsupportedError(
          'coordinateSystem "calendar" supports heatmap and scatter only; '
          'series[$i] is "${item.type}".',
        );
      }
      if (item.calendarIndex != 0) {
        throw UnsupportedError(
          'calendarIndex ${item.calendarIndex} is not supported: SP6-B4 '
          'implements a single calendar (index 0) only.',
        );
      }
    }
  }

  /// `calendar` series cannot consume a `dataset`.
  ///
  /// The dataset resolver would materialize rows / columns into numeric or
  /// category `series.data`, and the date dimension would either be dropped
  /// or treated as a category index; calendar heatmap / scatter parsing by
  /// `[date, value]` would then silently take the wrong columns. ECharts
  /// calendar encode is not implemented in this subset either, so fail
  /// explicitly and require writing `series.data` directly.
  static void _validateCalendarDataset(
    List<SeriesModel> series,
    Map<String, dynamic> option,
  ) {
    if (option['dataset'] == null) return;
    for (var i = 0; i < series.length; i++) {
      if (!series[i].isCalendar) continue;
      throw UnsupportedError(
        'calendar series cannot consume dataset: series[$i] '
        '(${series[i].type}) uses coordinateSystem "calendar", which reads '
        '[date, value] directly. Put the date/value pairs in series.data '
        'instead of option.dataset (calendar encode is not implemented).',
      );
    }
  }

  /// boxplot cannot use dataset-materialized data.
  ///
  /// The dataset resolver only models cartesian x / y columns and cannot
  /// produce the five numeric dimensions the five-number summary needs;
  /// `dataset.transform: boxplot` is not in this subset either. Silently
  /// materializing two columns would make renderers judge every item as
  /// incomplete data and end up with an empty chart — harder to debug than an
  /// explicit failure. Series that already carry their own `series.data` never
  /// consume a dataset anyway, so they are not blocked.
  static void _validateBoxplotDataset(
    Object? rawSeries,
    Map<String, dynamic> option,
  ) {
    if (option['dataset'] == null) return;
    final raw = rawSeries is List ? rawSeries : <Object?>[rawSeries];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      if (item['type'] != 'boxplot') continue;
      // Same rule as `resolveDatasetOption`: `series.data` wins, and the dataset is ignored.
      if (item['data'] is List) continue;
      throw UnsupportedError(
        'boxplot cannot consume dataset: series[$i] needs five-value rows '
        '([low, Q1, median, Q3, high]) and the dataset resolver only maps '
        'x / y columns. Precompute the five-number summary into series.data '
        '(dataset.transform: boxplot is not implemented).',
      );
    }
  }

  /// themeRiver cannot use dataset-materialized data.
  ///
  /// themeRiver data is the `[x, value, category]` triple, while the dataset
  /// resolver only models cartesian x / y columns, so the category column
  /// would be dropped or misplaced; silently materializing would draw a
  /// completely wrong river. Requires writing `series.data` directly.
  static void _validateThemeRiverDataset(
    Object? rawSeries,
    Map<String, dynamic> option,
  ) {
    if (option['dataset'] == null) return;
    final raw = rawSeries is List ? rawSeries : <Object?>[rawSeries];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      if (item['type'] != 'themeRiver') continue;
      if (item['data'] is List) continue;
      throw UnsupportedError(
        'themeRiver cannot consume dataset: series[$i] needs '
        '[x, value, category] triples while the dataset resolver only maps '
        'x / y columns. Put the triples in series.data instead.',
      );
    }
  }

  /// Validates the single-matrix subset for `coordinateSystem: 'matrix'`.
  ///
  /// Fails explicitly instead of falling back to cartesian coordinates: a
  /// matrix series' x / y components are **labels**, not numbers, and falling
  /// back to cartesian coordinates would draw category names as indexes at
  /// completely wrong positions.
  static void _validateMatrixSeries(
    List<SeriesModel> series,
    MatrixModel? matrix,
  ) {
    for (var i = 0; i < series.length; i++) {
      final item = series[i];
      if (!item.isMatrix) continue;
      if (matrix == null) {
        throw UnsupportedError(
          'series[$i] (${item.type}) declares coordinateSystem "matrix" but '
          'option.matrix is missing; a matrix component is required.',
        );
      }
      if (item.type != 'heatmap' && item.type != 'scatter') {
        throw UnsupportedError(
          'coordinateSystem "matrix" supports heatmap and scatter only; '
          'series[$i] is "${item.type}".',
        );
      }
      if (item.matrixIndex != 0) {
        throw UnsupportedError(
          'matrixIndex ${item.matrixIndex} is not supported: C3b implements a '
          'single matrix component (index 0) only.',
        );
      }
    }
  }

  /// `matrix` series cannot consume a `dataset`.
  ///
  /// The dataset resolver only models cartesian numeric / category x / y
  /// columns, but matrix series need the `[xLabel, yLabel, value]` **label**
  /// triple; after materialization the label columns would become numeric
  /// indexes and every matrix lookup would miss (showing as an empty chart).
  /// Requires writing `series.data` directly.
  static void _validateMatrixDataset(
    Object? rawSeries,
    Map<String, dynamic> option,
  ) {
    if (option['dataset'] == null) return;
    final raw = rawSeries is List ? rawSeries : <Object?>[rawSeries];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      if (item['coordinateSystem'] != 'matrix') continue;
      if (item['data'] is List) continue;
      throw UnsupportedError(
        'matrix series cannot consume dataset: series[$i] needs '
        '[xLabel, yLabel, value] rows while the dataset resolver maps numeric '
        'x / y columns. Put the rows in series.data instead.',
      );
    }
  }

  /// `chord` cannot use dataset-materialized data.
  ///
  /// chord needs two data sets: node `series.data` and edge `series.links`;
  /// the dataset resolver only materializes one "rows × columns" table and
  /// cannot also produce the edge table, so silently materializing would
  /// produce an empty ring chart with no ribbons. Requires writing
  /// `series.data` + `series.links` directly.
  static void _validateChordDataset(
    Object? rawSeries,
    Map<String, dynamic> option,
  ) {
    if (option['dataset'] == null) return;
    final raw = rawSeries is List ? rawSeries : <Object?>[rawSeries];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      if (item['type'] != 'chord') continue;
      if (item['data'] is List) continue;
      throw UnsupportedError(
        'chord cannot consume dataset: series[$i] needs both node data and '
        'a `links` array, while the dataset resolver only materializes one '
        'table. Put nodes in series.data and edges in series.links instead.',
      );
    }
  }

  /// chord only supports `coordinateSystem: 'none'` (the default).
  ///
  /// chord is a standalone circular layout that consumes no cartesian /
  /// polar / calendar / matrix / parallel coordinates. Explicitly declaring
  /// another coordinate system does not change its layout in ECharts either,
  /// so this fails explicitly here to avoid readers thinking "chord + matrix"
  /// would be drawn into matrix cells.
  static void _validateChordSeries(List<SeriesModel> series) {
    for (var i = 0; i < series.length; i++) {
      final item = series[i];
      if (item.type != 'chord') continue;
      final system = item.coordinateSystem;
      if (system != null && system != 'none') {
        throw UnsupportedError(
          'chord series[$i] only supports coordinateSystem "none" '
          '(the chord layout is independent of cartesian / polar / calendar / '
          'matrix / parallel coordinates); got "$system".',
        );
      }
    }
  }

  /// parallel cannot use dataset-materialized data.
  ///
  /// Parallel-coordinates data rows are `[dim0, dim1, ...]`, with the
  /// dimension count decided by `parallelAxis`; the dataset resolver only
  /// models cartesian x / y columns, so extra dimensions would be dropped.
  /// Silently materializing would draw polylines with missing / misplaced
  /// dimensions, so writing `series.data` directly is required.
  static void _validateParallelDataset(
    Object? rawSeries,
    Map<String, dynamic> option,
  ) {
    if (option['dataset'] == null) return;
    final raw = rawSeries is List ? rawSeries : <Object?>[rawSeries];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      if (item['type'] != 'parallel') continue;
      if (item['data'] is List) continue;
      throw UnsupportedError(
        'parallel cannot consume dataset: series[$i] needs rows of '
        '[dim0, dim1, ...] while the dataset resolver only maps x / y columns. '
        'Put the rows in series.data instead.',
      );
    }
  }

  /// dataset + horizontal (y category) line / scatter fails explicitly.
  ///
  /// The dataset resolver's cartesian rows are fixed as "category first,
  /// value second": vertical `[x category, y value]`, horizontal `[y category,
  /// x value]`. But line / scatter read rows by the ECharts `[x, y]`
  /// dimensions (horizontally, x takes component 0 and y takes component 1),
  /// so they take the category name as the x value and the number as the
  /// category index — misaligned in both directions. This is a **pre-existing**
  /// gap of the dataset subset (unrelated to boxplot); it fails explicitly
  /// here instead of rendering a wrong chart: write `[value, category]`
  /// directly into `series.data`, or use bar instead.
  static void _validateDatasetHorizontalSeries(
    List<SeriesModel> series,
    Map<String, dynamic> normalized,
    List<AxisModel> xAxes,
    List<AxisModel> yAxes,
  ) {
    if (normalized['dataset'] == null) return;
    final rawSeries = normalized['series'];
    if (rawSeries is! List) return;
    for (var i = 0; i < series.length; i++) {
      final item = series[i];
      if (item.type != 'line' && item.type != 'scatter') continue;
      if (!item.isCartesian) continue;
      // Series carrying their own `series.data` never consume a dataset (same rule as the resolver).
      final raw = i < rawSeries.length ? rawSeries[i] : null;
      if (raw is Map && raw['data'] != null) continue;
      // The dataset materialized no rows: just draw nothing, no need to report an error.
      if (item.data.isEmpty) continue;
      final xAxis = xAxes[_clampIndex(item.xAxisIndex, xAxes.length)];
      final yAxis = yAxes[_clampIndex(item.yAxisIndex, yAxes.length)];
      if (yAxis.type != AxisType.category) continue;
      if (xAxis.type == AxisType.category) continue;
      throw UnsupportedError(
        'dataset + horizontal (y category) ${item.type} is not supported: '
        'dataset rows are [category, value] (category first), while '
        '${item.type} reads the [x, y] dimensions, so the category label '
        'would be plotted as the x value and the value as the category '
        'index. Put the pairs in series.data as [value, category] (or use a '
        'bar series).',
      );
    }
  }

  /// The data range of each y axis, indexed to match [yAxes]; cached after
  /// first access.
  ///
  /// The axis role is decided by the bound x / y axis types: category axes
  /// use indexes, numeric axes use the **axis-role components** (see
  /// [_roleValues]: heatmap takes `y`, candlestick takes `low..high`, boxplot
  /// takes the five-number summary, the rest take the main value).
  /// Stack groups accumulate per `dataIndex` with samesign semantics
  /// (positive and negative values separately) and always cover the 0
  /// baseline. Numeric axes ([AxisType.value]) always force-include 0
  /// (ECharts `scale: false`); log and time axes do not participate. Empty
  /// data returns `(0, 1)` so downstream never gets a zero span.
  late final List<({num min, num max})> yExtents = <({num min, num max})>[
    for (var i = 0; i < yAxes.length; i++) _yExtent(i),
  ];

  /// The data range of each x axis, indexed to match [xAxes]; cached after
  /// first access.
  ///
  /// - x category + y numeric (vertical bars / lines): x uses the index range
  ///   `[0, count - 1]`, with `count` the larger of the axis category count
  ///   and the data length;
  /// - x numeric + y category (horizontal bars): x uses the main value
  ///   component, and **also sums stacks** (otherwise the second stack
  ///   segment's vertex would fall outside the plot area);
  /// - Both x / y numeric (scatter, paired lines): x uses component 0, y
  ///   uses component 1.
  ///
  /// Numeric axes likewise force-include 0. Empty data returns `(0, 1)`.
  late final List<({num min, num max})> xExtents = <({num min, num max})>[
    for (var i = 0; i < xAxes.length; i++) _xExtent(i),
  ];

  /// Same rules as [xExtents], but excluding the series indexes in [excluded].
  ///
  /// After legend hides series, axis ranges must shrink accordingly (design
  /// §5.2: hidden series do not participate in axis range computation). An
  /// empty set directly returns the cached [xExtents] without recomputing.
  /// Out-of-range indexes are naturally ignored.
  List<({num min, num max})> xExtentsExcluding(Set<int> excluded) {
    if (excluded.isEmpty) return xExtents;
    return List<({num min, num max})>.unmodifiable(
      <({num min, num max})>[
        for (var i = 0; i < xAxes.length; i++) _xExtent(i, excluded),
      ],
    );
  }

  /// Same rules as [yExtents], but excluding the series indexes in [excluded].
  ///
  /// See [xExtentsExcluding] for the semantics.
  List<({num min, num max})> yExtentsExcluding(Set<int> excluded) {
    if (excluded.isEmpty) return yExtents;
    return List<({num min, num max})>.unmodifiable(
      <({num min, num max})>[
        for (var i = 0; i < yAxes.length; i++) _yExtent(i, excluded),
      ],
    );
  }

  /// The data range of each angle axis; aligned with [angleAxes] (SP6-B3 single polar has only one item).
  late final List<({num min, num max})> angleExtents = <({num min, num max})>[
    for (var i = 0; i < angleAxes.length; i++) _polarExtent(i, angle: true),
  ];

  /// The data range of each radius axis; aligned with [radiusAxes].
  late final List<({num min, num max})> radiusExtents = <({num min, num max})>[
    for (var i = 0; i < radiusAxes.length; i++) _polarExtent(i, angle: false),
  ];

  /// Same rules as [angleExtents], but excluding the series indexes in [excluded].
  List<({num min, num max})> angleExtentsExcluding(Set<int> excluded) {
    if (excluded.isEmpty) return angleExtents;
    return List<({num min, num max})>.unmodifiable(
      <({num min, num max})>[
        for (var i = 0; i < angleAxes.length; i++)
          _polarExtent(i, angle: true, excluded: excluded),
      ],
    );
  }

  /// Same rules as [radiusExtents], but excluding the series indexes in [excluded].
  List<({num min, num max})> radiusExtentsExcluding(Set<int> excluded) {
    if (excluded.isEmpty) return radiusExtents;
    return List<({num min, num max})>.unmodifiable(
      <({num min, num max})>[
        for (var i = 0; i < radiusAxes.length; i++)
          _polarExtent(i, angle: false, excluded: excluded),
      ],
    );
  }

  /// The data range of each parallel axis; aligned with `parallel.axes` (empty without parallel coordinates).
  ///
  /// Value-taking follows the axis `dim`: value axes count the finite numbers
  /// of all visible `parallel` series on that component; category axes have
  /// the category-index range `0..count-1` (the category count takes the
  /// `data` length, inferred from the largest numeric index in the data when
  /// missing).
  late final List<({num min, num max})> parallelExtents =
      <({num min, num max})>[
    for (var i = 0; i < (parallel?.axes.length ?? 0); i++) _parallelExtent(i),
  ];

  /// Same rules as [parallelExtents], but excluding the series indexes in [excluded].
  List<({num min, num max})> parallelExtentsExcluding(Set<int> excluded) {
    if (excluded.isEmpty) return parallelExtents;
    return List<({num min, num max})>.unmodifiable(
      <({num min, num max})>[
        for (var i = 0; i < (parallel?.axes.length ?? 0); i++)
          _parallelExtent(i, excluded),
      ],
    );
  }

  /// The data range of a single parallel axis.
  ({num min, num max}) _parallelExtent(
    int axisIndex, [
    Set<int> excluded = const <int>{},
  ]) {
    final model = parallel;
    if (model == null || axisIndex < 0 || axisIndex >= model.axes.length) {
      return (min: 0, max: 1);
    }
    final axis = model.axes[axisIndex];
    final bound = <SeriesModel>[
      for (var i = 0; i < series.length; i++)
        if (!excluded.contains(i) && series[i].isParallel) series[i],
    ];
    if (axis.isCategory) {
      final labels = axis.data;
      if (labels != null && labels.isNotEmpty) {
        return (min: 0, max: labels.length <= 1 ? 1 : labels.length - 1);
      }
      // A category axis without `data`: the axis parse layer builds placeholder
      // categories as "index is the category", and the range takes the largest
      // numeric index in the data + 1, so categories are not squeezed into 0..1.
      var highest = -1;
      for (final item in bound) {
        for (final value in item.componentValues(axis.dim)) {
          if (value == null || !value.isFinite) continue;
          final index = value.toInt();
          if (index > highest) highest = index;
        }
      }
      if (highest < 0) return (min: 0, max: 1);
      final count = highest + 1;
      return (min: 0, max: count <= 1 ? 1 : count - 1);
    }
    num? lo;
    num? hi;
    for (final item in bound) {
      for (final value in item.componentValues(axis.dim)) {
        if (value == null || !value.isFinite) continue;
        if (lo == null || value < lo) lo = value;
        if (hi == null || value > hi) hi = value;
      }
    }
    if (lo == null || hi == null) return (min: 0, max: 1);
    // ECharts numeric axes default to `scale: false`: the range must include
    // the 0 baseline (the official `parallel-simple` Net Weight data 80..120
    // is still drawn as 0..120).
    if (axis.raw['scale'] != true) {
      if (lo > 0) lo = 0;
      if (hi < 0) hi = 0;
    }
    return (min: lo, max: hi);
  }

  /// Polar axis ranges.
  ///
  /// Value-taking aligns with ECharts:
  /// - `line` / `scatter`: data is `[radius, angle]` (with two value axes,
  ///   radius takes component 0 and angle takes component 1); with only one
  ///   category axis, the category axis takes dataIndex and the numeric axis
  ///   takes the main value;
  /// - `bar`: `polar.getBaseAxis()` prefers ordinal, so with a category axis
  ///   it is the base axis and the other is the numeric axis; values come from
  ///   the main value and accumulate by `stack`;
  /// - Two value axes for `line` / `scatter` also stack the radius component
  ///   with samesign (ECharts `pointsLayout` stacks the first dimension);
  ///   `bar` two-value-axis / two-numeric-axis stacking fails explicitly in
  ///   `ChartBuilder`; here only range computation is guaranteed not to crash.
  ({num min, num max}) _polarExtent(
    int index, {
    required bool angle,
    Set<int> excluded = const <int>{},
  }) {
    if (polars.isEmpty || angleAxes.isEmpty || radiusAxes.isEmpty) {
      return (min: 0, max: 1);
    }
    final angleAxis = angleAxes[_clampIndex(index, angleAxes.length)];
    final radiusAxis = radiusAxes[_clampIndex(index, radiusAxes.length)];
    final angleCategory = angleAxis.type == AxisType.category;
    final radiusCategory = radiusAxis.type == AxisType.category;

    final bound = <SeriesModel>[
      for (var i = 0; i < series.length; i++)
        if (!excluded.contains(i) &&
            series[i].isPolar &&
            _clampIndex(series[i].polarIndex, polars.length) == index)
          series[i],
    ];

    if (bound.isEmpty) return (min: 0, max: 1);

    final angleValues = <num>[];
    final radiusValues = <num>[];
    final stacks = <String, StackAccumulator>{};

    for (final item in bound) {
      final values = item.polarValues(
        angleCategory: angleCategory,
        radiusCategory: radiusCategory,
      );
      final key = item.stackKey;
      final stack = key == null
          ? null
          : stacks.putIfAbsent(key, () => StackAccumulator(key));
      final base = stack?.baseFor(values);
      final stacked = <num>[
        for (var i = 0; i < values.length; i++)
          if (values[i] != null) values[i]! + (base?[i] ?? 0),
      ];

      if (item.type == 'bar') {
        if (angleCategory) {
          radiusValues.addAll(stacked);
        } else if (radiusCategory) {
          angleValues.addAll(stacked);
        } else {
          // bar two value axes fail explicitly in BarSeriesRenderer; ranges
          // here keep the line/scatter dim0/dim1 rule to avoid crashing at
          // parse time first.
          radiusValues.addAll(_nonNull(item.componentValues(0)));
          angleValues.addAll(_nonNull(item.componentValues(1)));
        }
      } else if (angleCategory && !radiusCategory) {
        radiusValues.addAll(stacked);
      } else if (radiusCategory && !angleCategory) {
        angleValues.addAll(stacked);
      } else if (!angleCategory && !radiusCategory) {
        // Two value axes: radius is the main dimension (ECharts stacking also
        // accumulates on the first dimension), and angle only participates in
        // its own axis range.
        radiusValues.addAll(stacked);
        angleValues.addAll(_nonNull(item.componentValues(1)));
      } else {
        // Two category axes: the index itself is the position; there is no numeric stacking.
        radiusValues.addAll(_nonNull(item.componentValues(0)));
        angleValues.addAll(_nonNull(item.componentValues(1)));
      }
      stack?.push(values);
    }

    if (angle) {
      return angleCategory
          ? _categoryExtent(angleAxis, bound)
          : _valueExtent(angleAxis, angleValues);
    }
    return radiusCategory
        ? _categoryExtent(radiusAxis, bound)
        : _valueExtent(radiusAxis, radiusValues);
  }

  static Iterable<num> _nonNull(List<num?> values) sync* {
    for (final value in values) {
      if (value != null) yield value;
    }
  }

  ({num min, num max}) _yExtent(
    int axisIndex, [
    Set<int> excluded = const <int>{},
  ]) {
    final axis = yAxes[axisIndex];
    final bound = _boundSeries(
      axisIndex,
      excluded,
      yAxes.length,
      (item) => item.yAxisIndex,
    );

    // y is a category axis (horizontal bars): the range is category indexes, not numbers.
    if (axis.type == AxisType.category) {
      return _categoryExtent(axis, bound, scatterIndexComponent: 1);
    }

    return _valueExtent(
      axis,
      _extentValues(
        _visibleCartesianSeries(excluded),
        bound,
        (item) => _roleValues(item, _AxisRole.y),
      ),
    );
  }

  ({num min, num max}) _xExtent(
    int axisIndex, [
    Set<int> excluded = const <int>{},
  ]) {
    final axis = xAxes[axisIndex];
    final bound = _boundSeries(
      axisIndex,
      excluded,
      xAxes.length,
      (item) => item.xAxisIndex,
    );

    // x is a category axis: the horizontal axis of vertical bars / lines is just category indexes.
    if (axis.type == AxisType.category) {
      return _categoryExtent(axis, bound, scatterIndexComponent: 0);
    }

    // time axis: x is date strings / milliseconds, so ranges must be taken by
    // timestamp; using xValues would fall back date strings to dataIndex and
    // the whole line would only occupy half the plot area (LINE-tooltip-touch).
    if (axis.type == AxisType.time) {
      // Stacking only applies to the numeric dimension (y); two series'
      // timestamps must not be added together; the time axis directly takes
      // the union of the raw time points of all visible series.
      final collected = <num>[];
      for (final item in bound) {
        for (final value in item.timeValues(useUTC: axis.useUTC)) {
          if (value == null || !value.isFinite) continue;
          collected.add(value);
        }
      }
      return _valueExtent(axis, collected);
    }

    // Horizontal bars (x numeric + y category) and two-numeric-axes share the
    // **same** stack accumulation: axis ranges must cover every stack vertex,
    // or the second bar segment would be drawn outside the plot area (and
    // then clipped by clipRect).
    return _valueExtent(
      axis,
      _extentValues(
        _visibleCartesianSeries(excluded),
        bound,
        (item) =>
            _roleValues(item, _AxisRole.x, horizontal: _isHorizontal(item)),
      ),
    );
  }

  /// Unhidden cartesian series, in declaration order; global stacking accumulates in this order.
  List<SeriesModel> _visibleCartesianSeries(Set<int> excluded) {
    return <SeriesModel>[
      for (var i = 0; i < series.length; i++)
        if (!excluded.contains(i) && series[i].isCartesian) series[i],
    ];
  }

  /// Cartesian series bound to [axisIndex] and unhidden.
  ///
  /// Series indexes in [excluded] are skipped entirely: legend-hidden series
  /// do not participate in axis ranges, matching the render layer's "no
  /// render, no stack" rule.
  List<SeriesModel> _boundSeries(
    int axisIndex,
    Set<int> excluded,
    int axisCount,
    int Function(SeriesModel item) axisIndexOf,
  ) {
    final bound = <SeriesModel>[];
    for (var i = 0; i < series.length; i++) {
      if (excluded.contains(i)) continue;
      final item = series[i];
      if (!item.isCartesian) continue;
      if (_clampIndex(axisIndexOf(item), axisCount) != axisIndex) continue;
      bound.add(item);
    }
    return bound;
  }

  /// Whether this series is "x numeric + y category" (horizontal bars): x then carries the main value.
  bool _isHorizontal(SeriesModel item) {
    final yAxis = yAxes[_clampIndex(item.yAxisIndex, yAxes.length)];
    return yAxis.type == AxisType.category;
  }

  /// Axis-role value-taking: the numeric components participating in **this
  /// axis range** at each dataIndex.
  ///
  /// This is the only dividing line between "axis coordinates" and "color /
  /// label values":
  /// - heatmap `[x, y, value]`: the x axis takes component 0, the y axis
  ///   takes component 1; component 2 is only a color / label value and
  ///   **never participates in range computation** (otherwise the numeric axis
  ///   would get a wrong extent and all real coordinates would be filtered
  ///   into an empty chart);
  /// - Candlestick: the y axis takes the `low` / `high` components; taking
  ///   only the close price would draw the shadows outside the plot area;
  /// - boxplot: all 5 components of the five-number summary (numeric axes on
  ///   x or y must cover them);
  /// - Horizontal series (y category + x numeric): the component rule follows
  ///   how renderers take values, see the `horizontal` branch below (scatter
  ///   / line read component 0, bar etc. read the main value);
  /// - Two numeric axes / others: the x axis takes component 0, the y axis
  ///   takes the main value.
  static List<num?> _roleValues(
    SeriesModel item,
    _AxisRole role, {
    bool horizontal = false,
  }) {
    // A boxplot's numeric axis covers all five components of the five-number
    // summary (low..high); either axis role may carry it (vertical on y,
    // horizontal on x), regardless of role.
    if (item.type == 'boxplot') return item.boxValues;
    if (role == _AxisRole.x) {
      if (item.type == 'heatmap') return item.componentValues(0);
      // A horizontal candlestick's numeric axis is on x and must also cover low..high.
      if (item.type == 'candlestick') {
        return <num?>[...item.lowValues, ...item.highValues];
      }
      if (horizontal) {
        // A horizontal series' x value is the dimension **drawn there by the
        // renderer**; take it by the rendering rule:
        // - scatter / line: the ECharts data shape is `[value, categoryIndex]`,
        //   and renderers use `xValues` (component 0, falling back to dataIndex
        //   when missing) as x;
        // - bar: after dataset materialization it is `[categoryLabel, value]`,
        //   and renderers uniformly read `numericValues` (component 1). Taking
        //   component 0 would treat the category name / category index as a
        //   number, collapsing the range to 0..1 and clipping whole horizontal
        //   bars out of the plot area.
        if (item.type == 'scatter' || item.type == 'line') {
          // Scalar data is the x value in horizontal layout (the category axis
          // takes dataIndex); `xValues` falls back to the index for
          // single-dimensional data and cannot be used for axis ranges.
          return item.componentValues(0);
        }
        return item.numericValues;
      }
      return <num?>[for (final value in item.xValues) value];
    }
    if (item.type == 'heatmap') return item.componentValues(1);
    if (item.type == 'candlestick') {
      return <num?>[...item.lowValues, ...item.highValues];
    }
    return item.numericValues;
  }

  /// The numeric values of a group of series for one axis role; stack groups
  /// accumulate globally with samesign.
  ///
  /// [all] is all visible cartesian series (in declaration order), [bound] is
  /// the subset bound to the current axis. The stack chain advances globally
  /// by [all] (aligned with ECharts `dataStack.ts`), but only collects the
  /// stack vertices of [bound] series themselves; later series of a
  /// cross-axis same-name stack use earlier series as their baseline. This is
  /// the **only** stack range implementation: x / y extents share this method.
  /// Stacks grow from the 0 baseline, and the range must cover the baseline
  /// itself.
  static List<num> _extentValues(
    List<SeriesModel> all,
    List<SeriesModel> bound,
    List<num?> Function(SeriesModel item) roleValues,
  ) {
    final collected = <num>[];
    final boundSet = Set<SeriesModel>.identity()..addAll(bound);
    final stacks = <String, StackAccumulator>{};
    for (final item in all) {
      final values = roleValues(item);
      final key = item.stackKey;
      if (key == null) {
        if (!boundSet.contains(item)) continue;
        for (final value in values) {
          if (value == null || !value.isFinite) continue;
          collected.add(value);
        }
        continue;
      }
      final stack = stacks.putIfAbsent(key, () => StackAccumulator(key));
      final base = stack.baseFor(values);
      if (boundSet.contains(item)) {
        collected.add(0);
        for (var i = 0; i < values.length; i++) {
          final value = values[i];
          if (value == null || !value.isFinite) continue;
          collected.add((base[i] ?? 0) + value);
        }
      }
      // Compute this series' vertices first, then merge into the global chain: later cross-axis series use this series as their baseline.
      stack.push(values);
    }
    return collected;
  }

  /// Category axis range: `[0, count - 1]`, with `count` the larger of the
  /// axis category count and the data length.
  ///
  /// Category-axis `scatter` is the exception: the component carrying the
  /// category is a **category index** (vertical `[categoryIndex, value]` takes
  /// component 0, horizontal `[value, categoryIndex]` takes component 1 — the
  /// official boxplot outlier overlay has this shape), and the point count
  /// usually exceeds the category count. Then count by
  /// [SeriesModel.categorySpan] (the maximum trustworthy index + 1), or empty
  /// category bands would be invented and all categories squeezed; with no
  /// explicit index (scalars / dataIndex positioning) or a polar axis
  /// ([scatterIndexComponent] is `null`), the data length is still used.
  static ({num min, num max}) _categoryExtent(
    AxisModel axis,
    List<SeriesModel> bound, {
    int? scatterIndexComponent,
  }) {
    final labels = axis.data ?? const <Object?>[];
    var count = labels.length;
    for (final item in bound) {
      final seriesCount =
          item.type == 'scatter' && scatterIndexComponent != null
              ? item.categorySpan(
                  component: scatterIndexComponent,
                  labels: labels,
                )
              : item.data.length;
      if (seriesCount > count) count = seriesCount;
    }
    if (count == 0) return (min: 0, max: 1);
    return (min: 0, max: count - 1);
  }

  /// Numeric axis range: data extremes + the ECharts `scale: false` 0 baseline.
  ///
  /// Only [AxisType.value] gets 0 added: log axes have no 0 (`log(0)` is
  /// meaningless), and time axis 0 is the year 1970, which would flatten the
  /// whole chart if added. With no data at all, keeps the `(0, 1)` empty-set
  /// convention, so adding 0 does not squeeze an empty chart into a zero span.
  static ({num min, num max}) _valueExtent(
    AxisModel axis,
    List<num> values,
  ) {
    if (values.isEmpty) return (min: 0, max: 1);
    if (axis.type != AxisType.value) return _extentOf(values);

    // ECharts 6.1: `boundaryGap` first expands the **raw data** extremes,
    // then adds the 0 baseline. Example: data 158..250 + [0,'100%'] →
    // 158..342 → 0..342 with 0 → nice ticks 0..400, matching the official
    // line-16.
    var extent = _extentOf(values);
    final gap = axis.valueBoundaryGap;
    if (gap != null && gap.length >= 2) {
      final span = extent.max - extent.min;
      if (span > 0) {
        extent = (
          min: extent.min - span * gap[0],
          max: extent.max + span * gap[1],
        );
      }
    }
    // `min: 'dataMin'` is an explicit lower bound; 0 must not be added again
    // (an intraday time-sharing chart 1650..1830 would be stretched to
    // 0..2100).
    final includeZero = !axis.scale && !axis.minFromData;
    return _extentOf(includeZero
        ? <num>[extent.min, extent.max, 0]
        : <num>[extent.min, extent.max]);
  }

  /// The min / max of a group of numbers; an empty set degrades to `(0, 1)`
  /// (a zero span would destroy the scale).
  ///
  /// `NaN` / `Infinity` are always skipped: one dirty value in the data must
  /// not turn a whole axis range non-finite (downstream `Scale` /
  /// `ChartBuilder` would throw directly and fail the whole chart). All
  /// non-finite values likewise degrade to `(0, 1)`.
  static ({num min, num max}) _extentOf(Iterable<num> values) {
    num? lo;
    num? hi;
    for (final value in values) {
      if (!value.isFinite) continue;
      if (lo == null || value < lo) lo = value;
      if (hi == null || value > hi) hi = value;
    }
    if (lo == null || hi == null) return (min: 0, max: 1);
    return (min: lo, max: hi);
  }

  /// Clamps an out-of-range axis index back into the valid range: when a
  /// series binds to a nonexistent axis, the last one is used — same intent
  /// as the `SUPPORT.md` "fall back to axis 0" rule, avoiding silent data
  /// loss in range computation.
  static int _clampIndex(int index, int length) {
    if (length <= 1) return 0;
    if (index < 0) return 0;
    if (index >= length) return length - 1;
    return index;
  }

  /// ECharts allows a category axis to omit `data`, in which case category
  /// names come from series data: vertical data `[name, value]` takes
  /// component 0, horizontal data `[value, name]` takes component 1, and
  /// `{name, value}` prefers `name`. Stays `null` when no parsable
  /// string / numeric label exists, leaving it to the existing index path
  /// (e.g. pure-scalar bar charts).
  ///
  /// Only applies to cartesian series; no inference is done beyond 10,000
  /// categories, keeping the existing category-limit error so a 100k-scalar
  /// line is not mistaken for 100k categories.
  static List<AxisModel> _inferCategoryData(
    List<AxisModel> axes,
    List<SeriesModel> series, {
    required bool xAxis,
  }) {
    return <AxisModel>[
      for (var axisIndex = 0; axisIndex < axes.length; axisIndex++)
        if (axes[axisIndex].type == AxisType.category &&
            axes[axisIndex].data == null)
          _inferAxisData(axes[axisIndex], series, axisIndex, xAxis: xAxis)
        else
          axes[axisIndex],
    ];
  }

  static AxisModel _inferAxisData(
    AxisModel axis,
    List<SeriesModel> series,
    int axisIndex, {
    required bool xAxis,
  }) {
    final labels = <Object?>[];
    final seen = <String>{};
    for (final item in series) {
      if (item.isPolar || item.isCalendar) continue;
      if (item.coordinateSystem != null &&
          item.coordinateSystem != 'cartesian2d') {
        continue;
      }
      if ((xAxis ? item.xAxisIndex : item.yAxisIndex) != axisIndex) continue;
      for (final Object? row in item.data) {
        Object? label;
        if (row is List) {
          final int index = xAxis ? 0 : 1;
          if (index < row.length) label = row[index];
        } else if (row is Map) {
          label = row['name'];
          final Object? value = row['value'];
          if (label == null && value is List) {
            final int index = xAxis ? 0 : 1;
            if (index < value.length) label = value[index];
          }
        }
        if (label is! String) continue;
        final text = label;
        if (text.isEmpty || !seen.add(text)) continue;
        labels.add(label);
        if (labels.length > 10000) return axis;
      }
    }
    return labels.isEmpty
        ? axis
        : axis.withData(List<Object?>.unmodifiable(labels));
  }

  /// The time axis default split count comes from ECharts
  /// `axisDefault.timeAxis.splitNumber = 6` (`coord/axisDefault.js`); other
  /// axes keep the caller default (cartesian 5 / polar 12 / 5).
  static int _defaultSplitNumber(AxisType type, int fallback) =>
      type == AxisType.time ? 6 : fallback;

  /// ECharts `ensureValidSplitNumber`: non-positive / illegal values fall back to the default (time 6, others 5).
  static int _validSplitNumber(int? value, int fallback) =>
      value != null && value >= 1 ? value : fallback;

  static List<AxisModel> _parseAxes(
    Object? value, {
    required AxisType fallbackType,
    required Set<String> allowedPositions,
    int defaultSplitNumber = 5,
    bool defaultUseUTC = false,
  }) {
    final raw = value is List ? value : <Object?>[value];
    if (raw.isEmpty) {
      return <AxisModel>[
        AxisModel(
          type: fallbackType,
          splitNumber: _defaultSplitNumber(fallbackType, defaultSplitNumber),
          useUTC: defaultUseUTC,
        ),
      ];
    }
    return <AxisModel>[
      for (final item in raw)
        _parseAxis(
          item,
          fallbackType,
          allowedPositions,
          defaultSplitNumber: defaultSplitNumber,
          defaultUseUTC: defaultUseUTC,
        ),
    ];
  }

  static AxisModel _parseAxis(
    Object? value,
    AxisType fallbackType,
    Set<String> allowedPositions, {
    int defaultSplitNumber = 5,
    bool defaultUseUTC = false,
  }) {
    if (value is! Map) {
      return AxisModel(
        type: fallbackType,
        splitNumber: _defaultSplitNumber(fallbackType, defaultSplitNumber),
        useUTC: defaultUseUTC,
      );
    }
    final data = value['data'];
    final declaredType = value['type'];
    // ECharts `axisModelCreator.getAxisType`:
    // `option.type || (option.data ? 'category' : 'value')`.
    // An explicit type always wins; without a type, **declaring data
    // (including an empty array — empty arrays are truthy in JS) means a
    // category axis, otherwise a numeric axis**. This rule is exactly the same
    // for cartesian and polar coordinates, so the per-axis
    // `inferCategoryFromData` switch is no longer needed, nor is a special
    // case for scatter `xAxis: {}` (no data naturally falls to value).
    final effectiveFallback = data is List ? AxisType.category : AxisType.value;
    final type = _parseAxisType(declaredType, effectiveFallback);
    final axisUseUTC = _asBool(value['useUTC']) ?? defaultUseUTC;
    return AxisModel(
      type: type,
      min: _parseAxisBound(value['min'], type, axisUseUTC),
      max: _parseAxisBound(value['max'], type, axisUseUTC),
      minFromData: value['min'] == 'dataMin',
      interval: _asNum(value['interval']),
      minInterval: _asNum(value['minInterval']),
      maxInterval: _asNum(value['maxInterval']),
      // ECharts `axisDefault.timeAxis.splitNumber` is 6; other axes are 5.
      splitNumber: _validSplitNumber(
        _asInt(value['splitNumber']),
        _defaultSplitNumber(type, defaultSplitNumber),
      ),
      boundaryGap: _asBool(value['boundaryGap']) ?? true,
      valueBoundaryGap: _parseValueBoundaryGap(value['boundaryGap']),
      scale: _asBool(value['scale']) ?? false,
      inverse: _asBool(value['inverse']) ?? false,
      name: value['name'] is String ? value['name'] as String : null,
      data: data is List ? List<Object?>.unmodifiable(data) : null,
      // ECharts top-level `useUTC` defaults to false; the axis-level field is this implementation's extension override.
      useUTC: axisUseUTC,
      position: _parseAxisPosition(value['position'], allowedPositions),
      offset: _asDouble(value['offset']) ?? 0,
      jitter: _asDouble(value['jitter']) ?? 0,
      gridIndex: _asInt(value['gridIndex']) ?? 0,
      nameLocation: _parseAxisNameLocation(value['nameLocation']),
      nameGap: _asDouble(value['nameGap']) ?? 15,
      startAngle: _asDouble(value['startAngle']) ?? 90,
      endAngle: _asDouble(value['endAngle']),
      clockwise: _asBool(value['clockwise']) ?? true,
      polarIndex: _asInt(value['polarIndex']) ?? 0,
    );
  }

  /// Parses the `parallel` component + `parallelAxis`, and adds default axes
  /// for parallel-coordinates series.
  ///
  /// - Without a `parallel` series, returns the parse result as-is (axis
  ///   configs can still be read by tests / debugging, but `ChartBuilder`
  ///   builds no coordinates);
  /// - With a `parallel` series but no `parallel` component, fails
  ///   explicitly: ECharts also needs a coordinate-system host, and silently
  ///   degrading would only produce an empty chart with no axes;
  /// - When `parallel` exists but `parallelAxis` is missing, the axis count
  ///   is inferred from the maximum component count of data rows (capped by
  ///   [maxInferredParallelAxes]), with the same intent as the ECharts
  ///   `dimensions` inference.
  static ParallelModel? _parseParallel(
    Map<String, dynamic> resolved,
    List<SeriesModel> series,
  ) {
    final model = ParallelModel.parse(
      resolved['parallel'],
      resolved['parallelAxis'],
    );
    if (!series.any((item) => item.isParallel)) return model;
    if (model == null) {
      throw UnsupportedError(
        'series type "parallel" requires a `parallel` component: the option '
        'declares parallel series without `parallel: {...}`.',
      );
    }
    if (model.axes.isNotEmpty) return model;
    return _inferParallelAxes(model, series);
  }

  /// The cap on inferring the axis count from the maximum component count of data rows when there is no `parallelAxis`.
  static const int maxInferredParallelAxes = 32;

  /// Infers default parallel axes: one value axis per dimension, `dim = i`.
  static ParallelModel _inferParallelAxes(
    ParallelModel model,
    List<SeriesModel> series,
  ) {
    var count = 0;
    for (final item in series) {
      if (!item.isParallel) continue;
      for (final row in item.data) {
        final width = row is List
            ? row.length
            : row is Map && row['value'] is List
                ? (row['value'] as List).length
                : 1;
        if (width > count) count = width;
      }
    }
    if (count <= 0) return model;
    if (count > maxInferredParallelAxes) {
      debugWarn(
        'parallel data rows have more than $maxInferredParallelAxes '
        'dimensions; only the first $maxInferredParallelAxes were turned '
        'into axes. Declare `parallelAxis` explicitly for wider rows.',
        key: 'parallel.inferAxes',
      );
      count = maxInferredParallelAxes;
    }
    return ParallelModel(
      axes: List<ParallelAxisModel>.unmodifiable(<ParallelAxisModel>[
        for (var i = 0; i < count; i++)
          ParallelAxisModel(dim: i, type: AxisType.value),
      ]),
      left: model.left,
      top: model.top,
      right: model.right,
      bottom: model.bottom,
      raw: model.raw,
    );
  }

  /// Parses `polar`: a single object or missing; the array form is left for
  /// `ChartBuilder` to explicitly reject multiple polars (the parse layer
  /// never silently takes the first item).
  static List<PolarModel> _parsePolars(Object? value) {
    if (value == null) return const <PolarModel>[];
    final raw = value is List ? value : <Object?>[value];
    if (raw.isEmpty) return const <PolarModel>[];
    return List<PolarModel>.unmodifiable(<PolarModel>[
      for (final item in raw) _parsePolar(item),
    ]);
  }

  static PolarModel _parsePolar(Object? value) {
    if (value is! Map) return const PolarModel();
    final center = value['center'];
    final radius = value['radius'];
    final centerList = center is List ? center : const <Object?>[];
    return PolarModel(
      centerX: _parsePolarLength(
        centerList.isNotEmpty ? centerList[0] : null,
        fallback: const PolarLength.percent(50),
      ),
      centerY: _parsePolarLength(
        centerList.length > 1 ? centerList[1] : null,
        fallback: const PolarLength.percent(50),
      ),
      radius: _parsePolarLength(
        radius is List && radius.isNotEmpty ? radius.last : radius,
        fallback: const PolarLength.percent(80),
      ),
      innerRadius: _parsePolarLength(
        radius is List && radius.length > 1 ? radius.first : null,
        fallback: const PolarLength.pixels(0),
      ),
    );
  }

  /// Polar length: numbers are pixels, `'50%'` is a percentage; illegal
  /// values fall back to [fallback].
  ///
  /// Negative numbers clamp to 0: ECharts radius / inner circle forbid
  /// negative values, and `Rect.fromCircle` with a negative radius throws
  /// `ArgumentError` directly at render time. Clamping is closer to the
  /// "empty ring" semantics than crashing.
  static PolarLength _parsePolarLength(
    Object? value, {
    required PolarLength fallback,
  }) {
    if (value is num) {
      return value.isFinite
          ? PolarLength.pixels(value < 0 ? 0 : value.toDouble())
          : fallback;
    }
    if (value is String) {
      final text = value.trim();
      if (text.endsWith('%')) {
        final percent =
            double.tryParse(text.substring(0, text.length - 1).trim());
        if (percent != null && percent.isFinite) {
          return PolarLength.percent(percent < 0 ? 0 : percent);
        }
      }
      final px = double.tryParse(text);
      if (px != null && px.isFinite) {
        return PolarLength.pixels(px < 0 ? 0 : px);
      }
    }
    return fallback;
  }

  /// Axis name positions keep only the three ECharts options; `center` is normalized to `middle`.
  static String? _parseAxisNameLocation(Object? value) {
    if (value is! String) return null;
    switch (value.trim()) {
      case 'start':
        return 'start';
      case 'middle':
      case 'center':
        return 'middle';
      case 'end':
        return 'end';
    }
    return null;
  }

  /// Axis positions keep only values matching the axis direction (x →
  /// top/bottom, y → left/right); other values are treated as "unspecified"
  /// and left to the layout layer to pick a side automatically (matching the
  /// ECharts `Grid.ts` `axisPosition !== 'left' && !== 'right'` fallback).
  static String? _parseAxisPosition(
    Object? value,
    Set<String> allowedPositions,
  ) {
    if (value is! String) return null;
    final position = value.trim();
    return allowedPositions.contains(position) ? position : null;
  }

  /// Numeric axis `boundaryGap`: `[0, '100%']` → `[0.0, 1.0]`; booleans count as 0.
  static List<double>? _parseValueBoundaryGap(Object? raw) {
    if (raw is! List || raw.length < 2) return null;
    double parse(Object? item) {
      if (item is num) {
        if (!item.isFinite) return 0;
        return item.toDouble();
      }
      if (item is String) {
        final text = item.trim();
        if (text.endsWith('%')) {
          final pct = double.tryParse(text.substring(0, text.length - 1));
          if (pct != null && pct.isFinite) return pct / 100;
        }
        final number = double.tryParse(text);
        if (number != null && number.isFinite) return number;
      }
      return 0;
    }

    return <double>[parse(raw[0]), parse(raw[1])];
  }

  static AxisType _parseAxisType(Object? value, AxisType fallbackType) {
    if (value == null) return fallbackType;
    if (value is! String) {
      throw ArgumentError.value(value, 'type', 'axis type must be a String');
    }
    switch (value) {
      case 'value':
        return AxisType.value;
      case 'category':
        return AxisType.category;
      case 'time':
        return AxisType.time;
      case 'log':
        return AxisType.log;
    }
    throw ArgumentError.value(value, 'type', 'unsupported axis type');
  }

  static List<SeriesModel> _parseSeries(Object? value) {
    if (value == null) return const <SeriesModel>[];
    // ECharts allows `series` to be a single object or an array; the official
    // calendar-simple / calendar-heatmap examples both use a single object.
    // Wrap uniformly into a one-element list so later logic only handles lists.
    final raw = value is Map ? <Object?>[value] : value;
    if (raw is! List) {
      throw ArgumentError.value(
          value, 'series', 'series must be a List or Map');
    }
    return List<SeriesModel>.unmodifiable(<SeriesModel>[
      for (final item in raw) _parseSeriesItem(item),
    ]);
  }

  /// Type pre-check before dataset parsing.
  ///
  /// A `dataset.transform` unsupported error must not mask "the series type
  /// itself is unsupported": the boxplot example contains both a `boxplot`
  /// transform and a `boxplot` series, and callers should see
  /// [UnsupportedSeriesException] first, consistent with the existing SP3 rule.
  static void _validateSeriesTypes(Object? value) {
    if (value == null) return;
    final raw = value is Map ? <Object?>[value] : value;
    if (raw is! List) {
      throw ArgumentError.value(
          value, 'series', 'series must be a List or Map');
    }
    for (final item in raw) {
      if (item is! Map) {
        throw ArgumentError.value(item, 'series', 'each series must be a Map');
      }
      final type = item['type'];
      if (type is! String || type.isEmpty) {
        throw ArgumentError.value(
          item,
          'series',
          'each series needs a non-empty "type"',
        );
      }
      if (!kSupportedSeriesTypes.contains(type)) {
        throw UnsupportedSeriesException(type);
      }
    }
  }

  static SeriesModel _parseSeriesItem(Object? item) {
    if (item is! Map) {
      throw ArgumentError.value(item, 'series', 'each series must be a Map');
    }
    final raw =
        item is Map<String, dynamic> ? item : Map<String, dynamic>.from(item);
    final type = raw['type'];
    if (type is! String || type.isEmpty) {
      throw ArgumentError.value(
        item,
        'series',
        'each series needs a non-empty "type"',
      );
    }
    if (!kSupportedSeriesTypes.contains(type)) {
      throw UnsupportedSeriesException(type);
    }
    final coordinateSystem =
        _parseCoordinateSystem(type, raw['coordinateSystem']);
    if (coordinateSystem == 'polar' && !kPolarSeriesTypes.contains(type)) {
      throw UnsupportedError(
        'series type "$type" does not support coordinateSystem: "polar" '
        'in SP6-B3 (supported polar series: '
        '${kPolarSeriesTypes.join(', ')}).',
      );
    }
    final data = raw['data'];
    final datasetMeta = raw[DatasetSeriesMeta.optionKey];
    return SeriesModel(
      type: type,
      name: raw['name'] is String ? raw['name'] as String : null,
      xAxisIndex: _asInt(raw['xAxisIndex']) ?? 0,
      yAxisIndex: _asInt(raw['yAxisIndex']) ?? 0,
      gridIndex: _asInt(raw['gridIndex']) ?? 0,
      polarIndex: _asInt(raw['polarIndex']) ?? 0,
      angleAxisIndex: _asInt(raw['angleAxisIndex']) ?? 0,
      radiusAxisIndex: _asInt(raw['radiusAxisIndex']) ?? 0,
      calendarIndex: _asInt(raw['calendarIndex']) ?? 0,
      parallelIndex: _asInt(raw['parallelIndex']) ?? 0,
      matrixIndex: _asInt(raw['matrixIndex']) ?? 0,
      coordinateSystem: coordinateSystem,
      data: data is List ? List<Object?>.unmodifiable(data) : const <Object?>[],
      stack: raw['stack'] is String ? raw['stack'] as String : null,
      datasetMeta: datasetMeta is DatasetSeriesMeta ? datasetMeta : null,
      raw: raw,
    );
  }

  /// `coordinateSystem` only accepts missing / `cartesian2d` / `polar` /
  /// `calendar` / `matrix` / `none`; `parallel` series only accept missing
  /// or an explicit `'parallel'`.
  ///
  /// Other values (`geo` / `singleAxis` ...) fail explicitly: silently
  /// drawing as cartesian coordinates would place data at completely wrong
  /// positions.
  static String? _parseCoordinateSystem(String type, Object? value) {
    if (value == null) return null;
    if (value is! String || value.trim().isEmpty) {
      throw ArgumentError.value(
        value,
        'series.coordinateSystem',
        'coordinateSystem must be a non-empty String',
      );
    }
    final system = value.trim();
    if (system == 'parallel') {
      if (type != 'parallel') {
        throw UnsupportedError(
          'coordinateSystem "parallel" is only supported by the `parallel` '
          'series type; got "$type".',
        );
      }
      return system;
    }
    if (system == 'none') {
      // ECharts `coordinateSystem: 'none'` is only meaningful for pie / gauge
      // / funnel / chord and other series with their own layout; a cartesian
      // series explicitly declaring none would cause a silent misalignment of
      // "declared not to draw coordinates, actually still drawing by x / y".
      if (kNonCartesianSeriesTypes.contains(type)) return system;
      throw UnsupportedError(
        'coordinateSystem "none" is only supported by series with their own '
        'layout (${kNonCartesianSeriesTypes.join(', ')}); got "$type".',
      );
    }
    if (system == 'cartesian2d' ||
        system == 'polar' ||
        system == 'calendar' ||
        system == 'matrix') {
      if (type == 'parallel') {
        throw UnsupportedError(
          'parallel series does not support coordinateSystem "$system": '
          'its data rows are [dim0, dim1, ...] on parallel axes. Remove the '
          'coordinateSystem field or set it to "parallel".',
        );
      }
      if (system == 'cartesian2d' && kNonCartesianSeriesTypes.contains(type)) {
        // pie / radar / gauge / funnel / themeRiver do not consume cartesian
        // coordinates; an explicit declaration is just noise, so keep the
        // original value (renderers still draw with their own coordinates).
        return system;
      }
      return system;
    }
    if ((system == 'singleAxis' || system == 'single') &&
        type == 'themeRiver') {
      return system;
    }
    throw UnsupportedError(
      'series coordinateSystem "$system" is not supported '
      '(supported: cartesian2d, polar, calendar, matrix, parallel for parallel '
      'series; themeRiver also accepts singleAxis).',
    );
  }

  /// Axis endpoints: for time axes, strings are first parsed by
  /// [parseSingleAxisTime] (`'2015'` / `'2015-01'` are dates, not
  /// milliseconds); other axes keep the numeric-string rule.
  static num? _parseAxisBound(Object? value, AxisType type, bool useUTC) {
    if (value is DateTime) return value.millisecondsSinceEpoch;
    if (value is String && type == AxisType.time) {
      final parsed = parseSingleAxisTime(value, useUTC: useUTC);
      if (parsed != null) return parsed;
    }
    return _asNum(value);
  }

  static num? _asNum(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value.trim());
    return null;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  /// Parses a numeric config; non-finite values (`NaN` / `Infinity`) count as missing.
  static double? _asDouble(Object? value) {
    final number = _asNum(value);
    if (number == null) return null;
    final result = number.toDouble();
    return result.isFinite ? result : null;
  }

  static bool? _asBool(Object? value) => value is bool ? value : null;
}

/// Axis role: the same data item may take different components on the x / y axes (heatmap `[x, y, value]`).
enum _AxisRole { x, y }
