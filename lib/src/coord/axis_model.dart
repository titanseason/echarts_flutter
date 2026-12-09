import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart' show debugPrint;

import 'category_scale.dart';
import 'linear_scale.dart';
import 'log_scale.dart';
import 'scale.dart';
import 'time_scale.dart';

/// Axis type, aligned with the four-value subset of ECharts' `xAxis.type`.
enum AxisType { value, category, time, log }

/// Configuration of a single axis: it only describes how “data domain → scale” is built, with no layout / pixel information.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/axisDefault.ts` (defaults for `boundaryGap` / `inverse` / `min` / `max`)
/// - `src/coord/axisModelCreator.ts` (the `type` → `Scale` factory)
///
/// **Invariant**: this class only holds configuration, not a `Scale`; the same configuration can be reused by several axes
/// (each `CartesainCoord` holds its own `Scale`; see SP2 design §4.3).
/// `boundaryGap` / `inverse` are coordinate-layer semantics; `createScale` does **not** consume them.
class AxisModel {
  /// Creates an axis configuration.
  ///
  /// - [min] / [max]: explicit data domain; `null` means fall back to the caller-provided data range.
  /// - [interval]: only takes effect for value axes (aligned with ECharts: only `IntervalScale` has a step).
  /// - [splitNumber]: expected segment count, must be `>= 1` (validated by each `Scale`).
  /// - [boundaryGap]: the category-axis half-step offset switch, consumed by the coordinate layer.
  /// - [inverse]: flips the axis direction, consumed by the coordinate layer.
  /// - [data]: the category list, only takes effect for category axes.
  /// - [useUTC]: only takes effect for time axes, passed to `TimeScale`.
  const AxisModel({
    required this.type,
    this.min,
    this.max,
    this.minFromData = false,
    this.interval,
    this.minInterval,
    this.maxInterval,
    this.splitNumber = 5,
    this.boundaryGap = true,
    this.valueBoundaryGap,
    this.scale = false,
    this.inverse = false,
    this.name,
    this.data,
    this.useUTC = false,
    this.position,
    this.offset = 0,
    this.jitter = 0,
    this.gridIndex = 0,
    this.nameLocation,
    this.nameGap = 15,
    this.startAngle = 90,
    this.endAngle,
    this.clockwise = true,
    this.polarIndex = 0,
  });

  /// Returns a copy with only the category `data` replaced; all other fields are unchanged.
  AxisModel withData(List<Object?>? data) => AxisModel(
        type: type,
        min: min,
        max: max,
        minFromData: minFromData,
        interval: interval,
        minInterval: minInterval,
        maxInterval: maxInterval,
        splitNumber: splitNumber,
        boundaryGap: boundaryGap,
        valueBoundaryGap: valueBoundaryGap,
        scale: scale,
        inverse: inverse,
        name: name,
        data: data,
        useUTC: useUTC,
        position: position,
        offset: offset,
        jitter: jitter,
        gridIndex: gridIndex,
        nameLocation: nameLocation,
        nameGap: nameGap,
        startAngle: startAngle,
        endAngle: endAngle,
        clockwise: clockwise,
        polarIndex: polarIndex,
      );

  /// Axis type.
  final AxisType type;

  /// Explicit lower bound of the data domain; `null` means use the data range.
  final num? min;

  /// `min: 'dataMin'`: the lower bound takes the data minimum **without adding a 0 baseline** (ECharts keyword).
  final bool minFromData;

  /// Explicit upper bound of the data domain; `null` means use the data range.
  final num? max;

  /// Explicit tick step (value axes).
  final num? interval;

  /// Minimum tick step (value axes, ECharts `minInterval`); non-positive / non-finite values are ignored.
  final num? minInterval;

  /// Maximum tick step (value axes, ECharts `maxInterval`); non-positive / non-finite values are ignored.
  final num? maxInterval;

  /// Expected segment count (value / time / log axes).
  final int splitNumber;

  /// Whether a category axis leaves half a category bandwidth at both ends (the ECharts `boundaryGap` default).
  final bool boundaryGap;

  /// The ratio (0..1) of a value axis's `boundaryGap: [lower, upper]`, corresponding to ECharts 6.1's
  /// `'100%'` semantics; `null` means no expansion.
  final List<double>? valueBoundaryGap;

  /// When a value axis has `scale: true`, **0 is not forced into the domain** (the ECharts candlestick default).
  final bool scale;

  /// Whether to flip this axis’s direction.
  final bool inverse;

  /// Axis name, used for the axis title.
  final String? name;

  /// Category list (category axes).
  final List<Object?>? data;

  /// Whether a time axis parses and formats in UTC (the ECharts top-level `useUTC`, default false).
  final bool useUTC;

  /// ECharts `position`: x axes take `top` / `bottom`, y axes take `left` / `right`.
  ///
  /// `null` means not explicitly specified; the layout layer resolves it by ECharts `Grid.ts`’s “if one side is already
  /// taken, use the other side” rule: the 0th x axis defaults to `bottom`, later axes to `top`;
  /// the 0th y axis defaults to `left`, later axes to `right`. Illegal values are treated the same as unspecified.
  final String? position;

  /// ECharts `offset`: pixel displacement of the axis line / ticks / labels along the **outward** direction of the axis.
  ///
  /// A negative value on a right / bottom axis pulls inward toward the plot area, and vice versa on left / top axes; this implementation
  /// computes it directly with the `posBound` convention of ECharts `layout.ts` (positive values always point outward).
  final double offset;

  /// Category-axis jitter in pixels (ECharts `axis.jitter`); 0 means no jitter.
  final double jitter;

  /// The grid index this axis belongs to (SP6-A1 only supports 0).
  ///
  /// Non-0 values throw [UnsupportedError] before `ChartBuilder` configures; the original value is kept at parse time
  /// so the failure message can name the specific axis instead of silently clamping to grid 0.
  final int gridIndex;

  /// Axis-name position: `start` / `middle` / `end`; `null` means not explicitly specified.
  ///
  /// ECharts 6.1 defaults to `nameLocation: 'end'`: the x-axis name is at the right end, the y-axis name at the top.
  final String? nameLocation;

  /// Gap between the axis name and the axis line / labels (px; ECharts `nameGap` defaults to 15).
  final double nameGap;

  /// Polar angle-axis start (degrees; ECharts `angleAxis.startAngle` defaults to 90).
  ///
  /// Ignored by cartesian axes; `radiusAxis` ignores it too.
  final double startAngle;

  /// Polar angle-axis end (degrees); `null` means derive it from `startAngle ± 360`.
  final double? endAngle;

  /// Whether the polar angle axis grows clockwise (ECharts `angleAxis.clockwise` defaults to `true`).
  final bool clockwise;

  /// The polar index this axis belongs to (SP6-B3 only supports 0; non-0 is explicitly rejected by `ChartBuilder`).
  final int polarIndex;

  /// Dispatches to a concrete `Scale` by [type].
  ///
  /// [dataMin] / [dataMax] are the caller-computed data ranges, used only when [min] / [max]
  /// are not explicitly given. Category axes ignore both: their data domain is determined by the [data] indices.
  /// [locale] is only consumed by time axes (month-name language); defaults to English, leaving direct callers' behavior unchanged.
  Scale createScale(
    num dataMin,
    num dataMax, {
    Locale locale = const Locale('en'),
  }) {
    switch (type) {
      case AxisType.value:
        return LinearScale(
          min: min ?? dataMin,
          max: max ?? dataMax,
          // A user-explicit min / max is a “fixed end” and does not participate in outward rounding;
          // an end filled in from the data range expands outward following ECharts calcNiceExtent.
          autoMin: min == null,
          autoMax: max == null,
          splitNumber: splitNumber,
          interval: interval,
          minInterval: minInterval,
          maxInterval: maxInterval,
        );
      case AxisType.category:
        return CategoryScale(data: data ?? _indexCategories(dataMin, dataMax));
      case AxisType.time:
        return TimeScale(
          min: min ?? dataMin,
          max: max ?? dataMax,
          splitNumber: splitNumber,
          useUTC: useUTC,
          locale: locale,
        );
      case AxisType.log:
        return LogScale(
          min: _positiveForLog(min ?? dataMin),
          max: _positiveForLog(max ?? dataMax),
          autoMin: min == null,
          autoMax: max == null,
          splitNumber: splitNumber,
        );
    }
  }

  /// Upper limit on the number of index-placeholder categories.
  ///
  /// A category axis without explicit [data] should have its categories filled in by the caller; once omitted (typically by hanging a wide
  /// range such as epoch milliseconds on a category axis), generating the full list from the interval would OOM directly.
  /// The limit is 10000: far beyond normal category counts, yet not enough to eat all memory at construction time.
  static const int maxIndexCategories = 10000;

  /// A category axis without explicit [data] degrades to “index as category”.
  ///
  /// In ECharts, a category axis without `data` gets its categories from the series' data column (SP3's job);
  /// here index placeholders are used, keeping `count` consistent with the data range and avoiding division by zero in mapping.
  ///
  /// Throws [ArgumentError] when the bounds are illegal or the placeholder count exceeds [maxIndexCategories]:
  /// both are caller configuration errors, and silent degradation would let the problem drift into render time.
  static List<Object?> _indexCategories(num dataMin, num dataMax) {
    if (!dataMin.isFinite || !dataMax.isFinite) {
      throw ArgumentError(
        'category axis without data needs finite bounds, '
        'got [$dataMin, $dataMax]',
      );
    }
    final lo = dataMin.floor();
    final hi = dataMax.ceil();
    if (hi < lo) {
      return const <Object?>[];
    }
    final count = hi - lo + 1;
    if (count > maxIndexCategories) {
      throw ArgumentError.value(
        count,
        'data',
        'category axis without data would create $count categories '
            '(limit $maxIndexCategories); pass AxisModel.data explicitly',
      );
    }
    return List<Object?>.generate(count, (i) => lo + i, growable: false);
  }

  /// The log domain has no non-positive values: consistent with ECharts' `LogScale.setExtent` ignoring non-positive intervals,
  /// this degrades to starting from `1` (`log(1) = 0` is an available natural lower bound), avoiding a completely broken axis.
  ///
  /// The clamping is **fault tolerance**, not **correctness**: debug builds log a warning reminding the caller to clean the
  /// data, or the data domain is silently rewritten (`[0, 1000]` degrades to `[1, 1000]`).
  /// Release builds stay silent, with behavior fully consistent with before.
  static num _positiveForLog(num value) {
    if (value > 0) return value;
    assert(() {
      debugPrint(
        '[echarts_flutter] AxisModel.createScale: log axis bound $value <= 0 '
        'was clamped to 1; clean the data to keep the intended domain.',
      );
      return true;
    }());
    return 1;
  }
}
