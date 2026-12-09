import 'dart:ui' show Locale, Rect;

import '../util/debug_warn.dart';
import 'axis_model.dart';
import 'category_scale.dart';
import 'scale.dart';
import 'tick.dart';

/// Horizontal subset of the `singleAxis` component configuration.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/single/AxisModel.ts#defaultOption`（`left/top/right/bottom:
///   '5%'`, `type: 'value'`, `position: 'bottom'`, `orient: 'horizontal'`)
/// - `src/coord/single/singleCreator.ts` (the `singleAxis` component → the internal `single`
///   coordinate system)
/// - `src/chart/themeRiver/themeRiverLayout.ts` (uses `single.getRect()` as the
///   theme-river plot area, with x mapped by the single axis)
///
/// **Invariants**
/// - Only the **horizontal** direction is supported: `orient: 'vertical'` and `position: 'left'/'right'`
///   explicitly throw [UnsupportedError] instead of silently drawing as a horizontal axis.
/// - `type` only allows `value` / `time` / `category`; `log` is outside this subset.
/// - When `singleAxis` is an array, only the first item is taken, with a debug log (multiple single axes are unsupported).
/// - `min` / `max` support numbers, `'dataMin'` / `'dataMax'`; time axes additionally accept parseable
///   date strings. Other strings count as unconfigured.
/// - Layout insets `left/top/right/bottom` support px numbers and percentage strings; illegal values
///   fall back to the ECharts default `'5%'`.
class SingleAxisModel {
  /// Creates the model; normally constructed via [parse].
  const SingleAxisModel({
    required this.type,
    this.min,
    this.max,
    this.data,
    this.splitNumber = 5,
    this.useUTC = false,
    this.inverse = false,
    this.boundaryGap,
    this.left = '5%',
    this.top = '5%',
    this.right = '5%',
    this.bottom = '5%',
    this.position = 'bottom',
    this.show = true,
    this.raw = const <String, dynamic>{},
  });

  /// Axis type (the horizontal single axis only supports these three).
  final AxisType type;

  /// Raw lower-bound configuration (number / `'dataMin'` / `'dataMax'` / date string).
  final Object? min;

  /// Raw upper-bound configuration; same semantics as [min].
  final Object? max;

  /// Category-axis category list.
  final List<Object?>? data;

  /// Expected segment count (value / time axes).
  final int splitNumber;

  /// Whether the time axis is interpreted in UTC (defaults to false, aligned with the ECharts top-level `useUTC`).
  final bool useUTC;

  /// Whether to flip the axis direction.
  final bool inverse;

  /// Category-axis half-step offset; `null` means follow `category ? true : false`.
  final bool? boundaryGap;

  /// Raw four-side inset values (px or percentages).
  final Object? left;
  final Object? top;
  final Object? right;
  final Object? bottom;

  /// Axis-line position: `bottom` (default) / `top`.
  final String position;

  /// Whether the axis component is visible.
  final bool show;

  /// The raw `singleAxis` option.
  final Map<String, dynamic> raw;

  /// Whether it is a category axis.
  bool get isCategory => type == AxisType.category;

  /// The effective `boundaryGap`: category axes default to `true`, others to `false`.
  bool get boundaryGapValue => boundaryGap ?? isCategory;

  /// Parses `option['singleAxis']`.
  ///
  /// Missing / empty-array / non-Map values return `null` (treated as unconfigured); multiple single axes take only the first item and
  /// log a debug message; the vertical direction fails explicitly.
  static SingleAxisModel? parse(Object? value, {bool useUTC = false}) {
    if (value == null) return null;
    Object? first = value;
    if (value is List) {
      if (value.isEmpty) return null;
      first = value.first;
      if (value.length > 1) {
        debugWarn(
          'multiple singleAxis components are not supported; only '
          'singleAxis[0] is used.',
          key: 'singleAxis.multiple',
        );
      }
    }
    if (first is! Map) {
      debugWarn(
        'singleAxis must be an object or an array of objects; the value was '
        'ignored.',
        key: 'singleAxis.invalid',
      );
      return null;
    }
    final raw = <String, dynamic>{
      for (final entry in first.entries) entry.key.toString(): entry.value,
    };

    final orient = raw['orient'];
    if (orient == 'vertical') {
      throw UnsupportedError(
        'singleAxis supports horizontal orientation only; '
        '`orient: "vertical"` is not implemented.',
      );
    }
    final position = raw['position'];
    if (position == 'left' || position == 'right') {
      throw UnsupportedError(
        'singleAxis supports horizontal orientation only; position '
        '"$position" implies a vertical axis and is not implemented.',
      );
    }

    final data = raw['data'];
    final type = _axisType(raw['type']);
    if (type == AxisType.category && (data is! List || data.isEmpty)) {
      debugWarn(
        'singleAxis type "category" has no data; themeRiver x values will be '
        'treated as numeric category indexes. Add singleAxis.data for string '
        'categories.',
        key: 'singleAxis.categoryWithoutData',
      );
    }
    return SingleAxisModel(
      type: type,
      min: raw['min'],
      max: raw['max'],
      data: data is List ? List<Object?>.unmodifiable(data) : null,
      // ECharts' `axisDefault.timeAxis.splitNumber` is 6 (5 for value axes).
      splitNumber:
          _positiveInt(raw['splitNumber']) ?? (type == AxisType.time ? 6 : 5),
      useUTC: raw['useUTC'] is bool ? raw['useUTC'] as bool : useUTC,
      inverse: raw['inverse'] == true,
      boundaryGap:
          raw['boundaryGap'] is bool ? raw['boundaryGap'] as bool : null,
      left: raw['left'] ?? '5%',
      top: raw['top'] ?? '5%',
      right: raw['right'] ?? '5%',
      bottom: raw['bottom'] ?? '5%',
      position: position == 'top' ? 'top' : 'bottom',
      show: raw['show'] != false,
      raw: raw,
    );
  }

  static AxisType _axisType(Object? value) {
    switch (value) {
      case 'time':
        return AxisType.time;
      case 'category':
        return AxisType.category;
      case 'log':
        throw UnsupportedError(
          'singleAxis does not implement a log axis; use value / time / '
          'category.',
        );
      case 'value':
      case null:
        return AxisType.value;
      default:
        debugWarn(
          'singleAxis.type "$value" is not supported; falling back to value.',
          key: 'singleAxis.type',
        );
        return AxisType.value;
    }
  }

  static int? _positiveInt(Object? value) {
    if (value is num) {
      if (!value.isFinite) return null;
      final rounded = value.round();
      return rounded >= 1 ? rounded : null;
    }
    if (value is String) {
      final parsed = int.tryParse(value.trim());
      return parsed != null && parsed >= 1 ? parsed : null;
    }
    return null;
  }
}

/// Horizontal single-axis coordinate system: data values → pixels + ticks + category bandwidth.
///
/// Only handles one-dimensional x mapping; y is decided by the consumer (themeRiver). `rect` is
/// the four-side inset rectangle of `singleAxis`, with the same convention as ECharts' `Single#getRect()`.
class SingleAxisCoord {
  SingleAxisCoord._({
    required this.rect,
    required this.model,
    required this.axis,
    required this.scale,
  });

  /// The axis plot area (after subtracting the `singleAxis` four-side insets).
  final Rect rect;

  /// The raw configuration.
  final SingleAxisModel model;

  /// The axis configuration derived from [model], reused by geometry / tooltip / ticks.
  final AxisModel axis;

  /// The data scale (category / value / time).
  final Scale scale;

  /// Whether it is a category axis.
  bool get isCategory => scale is CategoryScale;

  /// Category bandwidth (px); `null` except for `category + boundaryGap`.
  double? get bandWidth {
    final value = scale;
    if (value is! CategoryScale) return null;
    if (!model.boundaryGapValue) return null;
    if (value.count <= 0) return null;
    return rect.width / value.count;
  }

  /// Data value → pixel x coordinate.
  ///
  /// Category axes place category centers at `(i + 0.5) / count` under `boundaryGap`; consistent with
  /// [SingleAxisCoord]'s cartesian-coordinate convention.
  double xToPixel(num value) {
    final scaleValue = scale;
    if (scaleValue is CategoryScale && model.boundaryGapValue) {
      final count = scaleValue.count;
      if (count > 0) {
        final index = scaleValue.normalize(value);
        final t = (index * (count - 1) + 0.5) / count;
        return rect.left + (model.inverse ? 1 - t : t) * rect.width;
      }
    }
    final t = scaleValue.normalize(value);
    return rect.left + (model.inverse ? 1 - t : t) * rect.width;
  }

  /// x coordinates of tick lines / splitLines.
  ///
  /// Category band axes return `count + 1` boundaries (including both ends); other axes return the pixel
  /// position of each tick; consistent with the cartesian-axis convention of “lines on boundaries, labels at centers”.
  List<double> tickCoords() {
    final band = bandWidth;
    if (band == null) {
      return <double>[for (final tick in scale.ticks()) xToPixel(tick.value)];
    }
    final count = (scale as CategoryScale).count;
    final anchor = model.inverse ? rect.right : rect.left;
    final step = model.inverse ? -band : band;
    return <double>[for (var i = 0; i <= count; i++) anchor + i * step];
  }

  /// Tick labels; directly from [Scale.ticks].
  List<Tick> get ticks => scale.ticks();

  /// Builds the coordinate from [SingleAxisModel]'s four-side insets and data range.
  ///
  /// [dataMin] / [dataMax] are the caller-computed data ranges (milliseconds for time axes), only participating in the scale when
  /// `min` / `max` are not explicitly configured. The `dataMin` / `dataMax` keywords resolve
  /// to these two values and act as **fixed ends** (no longer rounded outward).
  static SingleAxisCoord layout({
    required SingleAxisModel model,
    required Rect chartRect,
    required num dataMin,
    required num dataMax,
    Locale locale = const Locale('en'),
  }) {
    final rect = _rectOf(model, chartRect);
    final explicitMin =
        _resolveBound(model.min, model.type, dataMin, dataMax, model.useUTC);
    final explicitMax =
        _resolveBound(model.max, model.type, dataMin, dataMax, model.useUTC);
    final axis = AxisModel(
      type: model.type,
      min: explicitMin,
      max: explicitMax,
      splitNumber: model.splitNumber,
      boundaryGap: model.boundaryGapValue,
      useUTC: model.useUTC,
      inverse: model.inverse,
      data: model.data,
    );
    return SingleAxisCoord._(
      rect: rect,
      model: model,
      axis: axis,
      scale: axis.createScale(dataMin, dataMax, locale: locale),
    );
  }

  /// Four-side insets → axis rectangle; illegal / negative values are clamped to the legal range.
  static Rect _rectOf(SingleAxisModel model, Rect chartRect) {
    if (!chartRect.width.isFinite || !chartRect.height.isFinite) {
      return Rect.zero;
    }
    if (chartRect.width <= 0 || chartRect.height <= 0) return Rect.zero;
    final left = _inset(model.left, chartRect.width) ?? chartRect.width * 0.05;
    final right =
        _inset(model.right, chartRect.width) ?? chartRect.width * 0.05;
    final top = _inset(model.top, chartRect.height) ?? chartRect.height * 0.05;
    final bottom =
        _inset(model.bottom, chartRect.height) ?? chartRect.height * 0.05;
    final l = left.clamp(0.0, chartRect.width);
    final t = top.clamp(0.0, chartRect.height);
    final r = (chartRect.width - right).clamp(l, chartRect.width);
    final b = (chartRect.height - bottom).clamp(t, chartRect.height);
    return Rect.fromLTRB(
      chartRect.left + l,
      chartRect.top + t,
      chartRect.left + r,
      chartRect.top + b,
    );
  }

  static double? _inset(Object? value, double extent) {
    final parsed = _length(value, extent);
    if (parsed == null || !parsed.isFinite) return null;
    return parsed < 0 ? 0 : parsed;
  }

  static double? _length(Object? value, double extent) {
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
      return percent / 100 * extent;
    }
    final px = double.tryParse(text);
    return px == null || !px.isFinite ? null : px;
  }

  /// `min` / `max` → fixed data-domain endpoints; unconfigured values return `null`.
  static num? _resolveBound(
    Object? raw,
    AxisType type,
    num dataMin,
    num dataMax,
    bool useUTC,
  ) {
    if (raw == null) return null;
    if (raw == 'dataMin') return dataMin;
    if (raw == 'dataMax') return dataMax;
    if (raw is num) return raw.isFinite ? raw : null;
    if (raw is DateTime) return raw.millisecondsSinceEpoch;
    if (raw is String) {
      final text = raw.trim();
      // Time axes first try date parsing; `'2015'` is a year, not 2015ms (ECharts `TIME_REG`).
      if (type == AxisType.time) {
        final parsed = parseSingleAxisTime(text, useUTC: useUTC);
        if (parsed != null) return parsed;
      }
      final number = num.tryParse(text);
      if (number != null) return number.isFinite ? number : null;
      // Any string on a non-time axis counts as unconfigured (e.g. '20%').
      return null;
    }
    return null;
  }
}

/// Parses the x component of data into a number.
///
/// - `num` as-is (non-finite values return `null`);
/// - numeric strings;
/// - date strings (`2015` / `2015-01` / `2015/11/08` / `2015-11-08 12:00:00`)
///   converted to millisecond timestamps; only consumed by time axes.
///
/// [useUTC] aligns with the ECharts top-level `useUTC`: loose strings without time-zone info are interpreted as UTC when true,
/// and as local time when false (the ECharts default). ISO strings with `Z` / offsets are unaffected.
///
/// A parse failure returns `null`, and the caller skips that data item (without throwing).
double? parseSingleAxisTime(Object? value, {bool useUTC = false}) {
  if (value is DateTime) return value.millisecondsSinceEpoch.toDouble();
  if (value is num) {
    final number = value.toDouble();
    return number.isFinite ? number : null;
  }
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty) return null;
  // A 4-digit pure number is a year (the `2015` of ECharts `TIME_REG`), not a timestamp 2 seconds later.
  final isYear = text.length == 4 && int.tryParse(text) != null;
  if (!isYear) {
    final number = double.tryParse(text);
    if (number != null) return number.isFinite ? number : null;
  }
  final normalized = text.replaceAll('/', '-').replaceFirst(' ', 'T');
  final date = _parseLooseDateTime(normalized, useUTC: useUTC);
  return date?.millisecondsSinceEpoch.toDouble();
}

/// Parses loose date-times: month / day / hour / minute / second may be one or two digits.
///
/// `DateTime.parse` requires two-digit ISO 8601 months / days, while ECharts examples commonly write
/// `2016-10-4`; handing it directly would return `null` and drop the point into a dataIndex.
/// Complete ISO strings with time zones / milliseconds still fall back to [DateTime.tryParse].
///
/// [useUTC] aligns with the ECharts top-level `useUTC`: loose strings without a time-zone suffix are constructed as UTC when true,
/// and as local time when false. ISO strings with `Z` / `+08:00` are parsed by
/// [DateTime.tryParse] and are unaffected by the switch.
DateTime? _parseLooseDateTime(String text, {required bool useUTC}) {
  final match = _looseDateTime.firstMatch(text);
  if (match == null) return DateTime.tryParse(text);
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2) ?? '1');
  final day = int.parse(match.group(3) ?? '1');
  final hour = int.parse(match.group(4) ?? '0');
  final minute = int.parse(match.group(5) ?? '0');
  final second = int.parse(match.group(6) ?? '0');
  final fraction = match.group(7);
  final micros = fraction == null
      ? 0
      : int.parse(fraction.padRight(6, '0').substring(0, 6));
  final date = useUTC
      ? DateTime.utc(year, month, day, hour, minute, second, 0, micros)
      : DateTime(year, month, day, hour, minute, second, 0, micros);
  // Rejects illegal dates such as February 30, without silent normalization.
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}

/// Loose date-time: `2015` / `2015-01` / `2015-1-2` / `2015-01-02 12:30[:45]`.
///
/// Month / day default to 1 when omitted, hour / minute / second default to 0 (ECharts `TIME_REG` convention).
final RegExp _looseDateTime = RegExp(
  r'^(\d{4})'
  r'(?:-(\d{1,2})'
  r'(?:-(\d{1,2})'
  r'(?:[T ](\d{1,2}):(\d{1,2})(?::(\d{1,2})(?:\.(\d{1,9}))?)?)?'
  r')?'
  r')?$',
);

/// Data value → number; `num` / numeric strings / date strings all go through here.
///
/// Time-axis callers need to check the axis type first; this function does not distinguish, and date strings are always treated as timestamps.
double? parseSingleAxisValue(Object? value) {
  if (value is num) {
    final number = value.toDouble();
    return number.isFinite ? number : null;
  }
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty) return null;
  final number = double.tryParse(text);
  if (number != null) return number.isFinite ? number : null;
  return parseSingleAxisTime(text);
}
