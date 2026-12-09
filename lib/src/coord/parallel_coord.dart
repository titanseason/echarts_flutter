import 'dart:ui' show Offset, Rect;

import '../util/debug_warn.dart';
import 'axis_model.dart';
import 'category_scale.dart';
import 'scale.dart';

/// The configuration of a single parallel axis (`parallelAxis[i]`): dimension binding + axis style.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/parallel/AxisModel.ts`（`dim` / `parallelIndex` /
///   `areaSelectStyle`）
/// - `src/coord/parallel/Parallel.ts#_layoutAxes`（`step = width / (n - 1)`）
///
/// **Invariants**
/// [dim] is the component index within a data row; by default it is the `parallelAxis` array index. The array form of
/// `dim` (ECharts allows `number[]`) is outside this subset and fails explicitly at parse time.
/// [type] only supports `value` / `category`; `time` / `log` fail explicitly — time / log axes in parallel coordinates
/// need extra scale rules, and silently drawing them as value axes would desync labels from positions.
/// `min` / `max` support numbers and `'dataMin'` / `'dataMax'`; they are resolved against the data range in
/// [toAxisModel], so the same model can be reused by multiple data ranges.
/// [raw] is the **merged** option for this axis (`parallel.parallelAxisDefault` below,
/// `parallelAxis[i]` above); style fields (axisLine / axisTick / axisLabel /
/// splitLine / nameTextStyle) are consumed directly by the geometry layer.
class ParallelAxisModel {
  /// Creates an axis configuration; normally constructed via [ParallelModel.parse].
  const ParallelAxisModel({
    required this.dim,
    required this.type,
    this.name,
    this.min,
    this.max,
    this.interval,
    this.splitNumber = 5,
    this.inverse = false,
    this.nameLocation,
    this.data,
    this.raw = const <String, dynamic>{},
  });

  /// Data-row component index (0-based).
  final int dim;

  /// Axis type: `value` / `category`.
  final AxisType type;

  /// Axis name (drawn at the top / bottom end of the axis).
  final String? name;

  /// Raw lower-bound configuration (a number or `'dataMin'` / `'dataMax'`).
  final Object? min;

  /// Raw upper-bound configuration; same semantics as [min].
  final Object? max;

  /// Explicit tick step (value axes only).
  final num? interval;

  /// Expected segment count (value axes only).
  final int splitNumber;

  /// Whether to flip the direction (`true` means the minimum is at the top).
  final bool inverse;

  /// Axis name position: `start` / `middle` / `end`; `null` means falling back to `end`.
  ///
  /// On a vertical axis, `end` = top, `start` = bottom; the two swap when the axis has `inverse: true`.
  final String? nameLocation;

  /// Category list (category axes only; when missing, categories are built from numeric indices).
  final List<Object?>? data;

  /// The raw option after merging `parallelAxisDefault`.
  final Map<String, dynamic> raw;

  /// Whether it is a category axis.
  bool get isCategory => type == AxisType.category;

  /// Generates the coordinate layer's [AxisModel] combined with the data range.
  ///
  /// `min` / `max` keywords (`'dataMin'` / `'dataMax'`) are resolved to actual numbers here;
  /// explicit ends keep their values (no longer rounded outward), consistent with cartesian / single-axis conventions.
  AxisModel toAxisModel({required num dataMin, required num dataMax}) {
    return AxisModel(
      type: type,
      min: _resolveBound(min, dataMin, dataMax),
      max: _resolveBound(max, dataMin, dataMax),
      interval: interval,
      splitNumber: splitNumber,
      // Parallel-coordinate category axes have no half-step offset: the i-th category occupies the bandwidth center
      // `(i + 0.5) / count` (see `ParallelAxisInstance.normalize`).
      boundaryGap: false,
      inverse: inverse,
      name: name,
      // An empty array means the same as missing: both build placeholder categories from numeric indices (to avoid all
      // categories collapsing to the axis bottom when count = 0).
      data: data == null || data!.isEmpty ? null : data,
      nameLocation: nameLocation,
    );
  }

  /// Parses a single `parallelAxis` item; [defaults] is `parallel.parallelAxisDefault`.
  static ParallelAxisModel parse(
    Object? value, {
    required int index,
    Map<String, dynamic>? defaults,
  }) {
    final merged = <String, dynamic>{...?defaults};
    if (value is Map) {
      for (final entry in value.entries) {
        merged[entry.key.toString()] = entry.value;
      }
    } else if (value != null) {
      debugWarn(
        'parallelAxis[$index] must be an object; the value was ignored and '
        'defaults (if any) are used.',
        key: 'parallel.axis.$index',
      );
    }
    final dimRaw = merged['dim'];
    if (dimRaw is List) {
      throw UnsupportedError(
        'parallelAxis[$index].dim does not support an array of dimensions; '
        'declare one parallelAxis entry per dimension.',
      );
    }
    final dim = _asInt(dimRaw);
    if (dim != null && dim < 0) {
      throw ArgumentError.value(
        dim,
        'parallelAxis[$index].dim',
        'dim must be >= 0',
      );
    }
    final name = merged['name'];
    final data = merged['data'];
    final nameLocation = _nameLocation(merged['nameLocation']);
    final interval = _asNum(merged['interval']);
    final splitNumber = _asInt(merged['splitNumber']);
    return ParallelAxisModel(
      dim: dim ?? index,
      type: _axisType(merged['type'], index),
      name: name is String && name.trim().isNotEmpty ? name : null,
      min: merged['min'],
      max: merged['max'],
      interval: interval,
      splitNumber: splitNumber != null && splitNumber >= 1 ? splitNumber : 5,
      inverse: merged['inverse'] == true,
      nameLocation: nameLocation,
      data: data is List ? List<Object?>.unmodifiable(data) : null,
      raw: Map<String, dynamic>.unmodifiable(merged),
    );
  }

  static AxisType _axisType(Object? value, int index) {
    if (value == null) return AxisType.value;
    if (value is! String) {
      throw ArgumentError.value(
        value,
        'parallelAxis[$index].type',
        'axis type must be a String',
      );
    }
    switch (value.trim()) {
      case 'value':
        return AxisType.value;
      case 'category':
        return AxisType.category;
      case 'time':
      case 'log':
        throw UnsupportedError(
          'parallelAxis[$index].type "$value" is not supported: the parallel '
          'subset implements value / category axes only.',
        );
    }
    throw ArgumentError.value(
      value,
      'parallelAxis[$index].type',
      'unsupported axis type (value / category)',
    );
  }

  static String? _nameLocation(Object? value) {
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

  static num? _resolveBound(Object? raw, num dataMin, num dataMax) {
    if (raw == 'dataMin') return dataMin;
    if (raw == 'dataMax') return dataMax;
    return _asNum(raw);
  }

  static num? _asNum(Object? value) {
    if (value is num) return value.isFinite ? value : null;
    if (value is String) {
      final parsed = num.tryParse(value.trim());
      return parsed != null && parsed.isFinite ? parsed : null;
    }
    return null;
  }

  static int? _asInt(Object? value) {
    final number = _asNum(value);
    if (number == null) return null;
    final result = number.toInt();
    return result == number ? result : null;
  }
}

/// The `parallel` component configuration + axis list.
///
/// **Invariants**
/// - Only a single `parallel` component is supported: an array longer than 1 throws [UnsupportedError] instead of silently
///   taking the first item (which would draw a wrong chart with overlapping axes).
/// - Four-side insets default to `left: 80 / top: 60 / right: 80 / bottom: 60` (ECharts'
///   `ParallelModel.defaultOption`); px numbers and percentage strings are supported.
/// - `parallelAxis` defaults to empty: [ChartModel] infers the axis count from the maximum component count of the data rows
///   (see `ChartModel._inferParallelAxes`).
class ParallelModel {
  /// Creates a component configuration; normally constructed via [parse].
  const ParallelModel({
    required this.axes,
    this.left = defaultLeft,
    this.top = defaultTop,
    this.right = defaultRight,
    this.bottom = defaultBottom,
    this.raw = const <String, dynamic>{},
  });

  /// ECharts default left inset (px).
  static const num defaultLeft = 80;

  /// ECharts default top inset (px).
  static const num defaultTop = 60;

  /// ECharts default right inset (px).
  static const num defaultRight = 80;

  /// ECharts default bottom inset (px).
  static const num defaultBottom = 60;

  /// The axis list, in left-to-right display order.
  final List<ParallelAxisModel> axes;

  /// Four-side inset raw values (px or percentage).
  final Object? left;
  final Object? top;
  final Object? right;
  final Object? bottom;

  /// The raw `parallel` option (the form before `parallelAxisDefault` was merged).
  final Map<String, dynamic> raw;

  /// Parses `option['parallel']` + `option['parallelAxis']`.
  ///
  /// Returns `null` when both are missing (the option is not a parallel-coordinate chart). When `parallel` is missing but
  /// `parallelAxis` is declared, the model is still built: the axis configuration alone suffices to define the layout.
  static ParallelModel? parse(Object? parallel, Object? parallelAxis) {
    if (parallel == null && parallelAxis == null) return null;
    Object? first = parallel;
    if (parallel is List) {
      if (parallel.isEmpty) {
        first = null;
      } else {
        first = parallel.first;
        if (parallel.length > 1) {
          throw UnsupportedError(
            'ChartBuilder supports a single `parallel` component only: the '
            'option declares ${parallel.length} entries. Use one `parallel` '
            'object with multiple `parallelAxis` entries.',
          );
        }
      }
    }
    final raw = <String, dynamic>{};
    if (first is Map) {
      for (final entry in first.entries) {
        raw[entry.key.toString()] = entry.value;
      }
    } else if (first != null) {
      debugWarn(
        '`parallel` must be an object or an array with one object; the value '
        'was ignored and defaults are used.',
        key: 'parallel.invalid',
      );
    }
    final defaultsRaw = raw['parallelAxisDefault'];
    final defaults = defaultsRaw is Map
        ? <String, dynamic>{
            for (final entry in defaultsRaw.entries)
              entry.key.toString(): entry.value,
          }
        : null;
    final axisEntries = parallelAxis is List
        ? parallelAxis
        : parallelAxis == null
            ? const <Object?>[]
            : <Object?>[parallelAxis];
    final axes = <ParallelAxisModel>[
      for (var i = 0; i < axisEntries.length; i++)
        ParallelAxisModel.parse(
          axisEntries[i],
          index: i,
          defaults: defaults,
        ),
    ];
    return ParallelModel(
      axes: List<ParallelAxisModel>.unmodifiable(axes),
      left: raw['left'] ?? defaultLeft,
      top: raw['top'] ?? defaultTop,
      right: raw['right'] ?? defaultRight,
      bottom: raw['bottom'] ?? defaultBottom,
      raw: Map<String, dynamic>.unmodifiable(raw),
    );
  }
}

/// A laid-out parallel axis: pixel x coordinate + data scale.
class ParallelAxisInstance {
  /// Creates an instance; called by [ParallelCoord.layout].
  const ParallelAxisInstance({
    required this.index,
    required this.x,
    required this.model,
    required this.axis,
    required this.scale,
  });

  /// The axis's index within `parallelAxis` (also the left-to-right order).
  final int index;

  /// The axis line's pixel x coordinate.
  final double x;

  /// The axis configuration.
  final ParallelAxisModel model;

  /// The axis configuration with actual `min` / `max` resolved.
  final AxisModel axis;

  /// The data scale.
  final Scale scale;

  /// Whether it is a category axis.
  bool get isCategory => scale is CategoryScale;

  /// Category count; non-category axes return 0.
  int get categoryCount =>
      scale is CategoryScale ? (scale as CategoryScale).count : 0;

  /// Data value → axis ratio `0..1` (`0` = axis start, at the bottom when not inverse).
  ///
  /// Category axes accept a category name (compared item by item with `data`) or an integer category index; categories are positioned at
  /// **bandwidth centers** (`(index + 0.5) / count`, consistent with ECharts parallel-coordinate category axes’
  /// `boundaryGap: true`). Unknown categories, out-of-range / fractional indices, and non-finite values all
  /// return `null`; the caller skips the point instead of drawing it at a wrong position.
  double? normalize(Object? value) {
    if (value == null) return null;
    final scaleValue = scale;
    if (scaleValue is CategoryScale) {
      final index = _categoryIndex(scaleValue, value);
      if (index == null || index < 0 || index >= scaleValue.count) {
        return null;
      }
      final count = scaleValue.count;
      if (count <= 0) return null;
      return (index + 0.5) / count;
    }
    final number = _toDouble(value);
    if (number == null || !number.isFinite) return null;
    return scaleValue.normalize(number);
  }

  /// Category bandwidth boundary ratios (`0..1`, `count + 1` in total); non-category axes return an empty table.
  ///
  /// Tick lines are drawn on the boundaries and labels at bandwidth centers: consistent with ECharts vertical category axes’
  /// `boundaryGap: true` convention.
  List<double> get categoryBoundaries {
    final scaleValue = scale;
    if (scaleValue is! CategoryScale) return const <double>[];
    final count = scaleValue.count;
    if (count <= 0) return const <double>[];
    return <double>[for (var i = 0; i <= count; i++) i / count];
  }

  /// Category name (category axes); unknown values return `null`.
  String? categoryLabel(Object? value) {
    final scaleValue = scale;
    if (scaleValue is! CategoryScale) return null;
    final index = _categoryIndex(scaleValue, value);
    if (index == null || index < 0 || index >= scaleValue.count) return null;
    return scaleValue.valueAt(index)?.toString();
  }

  static int? _categoryIndex(CategoryScale scale, Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty) return null;
    // Match by category name first: numeric category names (e.g. `data: ['1', '2']`) must hit their
    // labels first, rather than being treated as indices 1 / 2 and drawn at wrong positions.
    for (var i = 0; i < scale.count; i++) {
      if ('${scale.valueAt(i)}' == text) return i;
    }
    final number = num.tryParse(text);
    if (number == null || !number.isFinite) return null;
    final index = number.toInt();
    return index == number ? index : null;
  }

  static double? _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) {
      final text = value.trim();
      if (text.isEmpty) return null;
      return double.tryParse(text);
    }
    return null;
  }
}

/// Parallel coordinate system: N vertical axes + each axis’s data scale.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/parallel/Parallel.ts#_layoutAxes`（`step = width / (count - 1)`）
/// - `src/coord/parallel/Parallel.ts#dataToPoint`
///
/// **Invariants**
/// - Axes spread left to right at equal spacing across [rect]: the `i`-th axis is at `x = rect.left + i * width / (n-1)`;
///   when `n == 1`, it hugs the left boundary (consistent with ECharts' `position = step * i` for a single axis).
/// - Data ratio `t = scale.normalize(value)`; pixel
///   `y = inverse ? rect.top + t * height : rect.bottom - t * height`.
///   ratios are **not clipped**: out-of-range values map outside the rectangle; `ChartBuilder` only clips by the whole canvas
///   (`chartRect`), never to the parallel-axis rectangle.
/// - Only `value` / `category` scales are consumed (see [ParallelAxisModel]).
class ParallelCoord {
  ParallelCoord._({
    required this.rect,
    required this.model,
    required this.axes,
  });

  /// The layout rectangle (with the `parallel` four-side insets deducted).
  final Rect rect;

  /// The component configuration.
  final ParallelModel model;

  /// The axes, arranged left to right.
  final List<ParallelAxisInstance> axes;

  /// Axis count.
  int get axisCount => axes.length;

  /// Takes the [index]-th axis; out of range returns `null`.
  ParallelAxisInstance? axisAt(int index) =>
      index >= 0 && index < axes.length ? axes[index] : null;

  /// The [index] axis's pixel x coordinate; out of range returns `null`.
  double? axisX(int index) => axisAt(index)?.x;

  /// Data value → pixel point; unknown categories / non-finite values return `null`.
  Offset? toPixel(int index, Object? value) {
    final axis = axisAt(index);
    if (axis == null) return null;
    final t = axis.normalize(value);
    if (t == null || !t.isFinite) return null;
    final y = axis.model.inverse
        ? rect.top + t * rect.height
        : rect.bottom - t * rect.height;
    if (!axis.x.isFinite || !y.isFinite) return null;
    return Offset(axis.x, y);
  }

  /// Builds the coordinate system from [model]'s four-side insets and each axis's data ranges.
  ///
  /// [extents] align with `model.axes` (missing items fall back to `0..1`). Returns `null` when the rectangle is invalid (non-positive /
  /// non-finite width or height) or there are no axes; the caller skips the whole parallel-coordinate pipeline accordingly.
  static ParallelCoord? layout({
    required ParallelModel model,
    required Rect chartRect,
    required List<({num min, num max})> extents,
  }) {
    if (model.axes.isEmpty) return null;
    if (!chartRect.width.isFinite || !chartRect.height.isFinite) return null;
    if (chartRect.width <= 0 || chartRect.height <= 0) return null;
    final rect = _rectOf(model, chartRect);
    if (rect.width <= 0 || rect.height <= 0) return null;

    final count = model.axes.length;
    final step = count > 1 ? rect.width / (count - 1) : 0.0;
    final instances = <ParallelAxisInstance>[];
    for (var i = 0; i < count; i++) {
      final axisModel = model.axes[i];
      final extent = i < extents.length ? extents[i] : (min: 0, max: 1);
      if (axisModel.isCategory &&
          (axisModel.data == null || axisModel.data!.isEmpty)) {
        debugWarn(
          'parallelAxis[$i] (dim ${axisModel.dim}) is a category axis without '
          '`data`; its values are treated as category indexes.',
          key: 'parallel.categoryWithoutData.$i',
        );
      }
      final axis = axisModel.toAxisModel(
        dataMin: extent.min,
        dataMax: extent.max,
      );
      instances.add(ParallelAxisInstance(
        index: i,
        x: rect.left + step * i,
        model: axisModel,
        axis: axis,
        scale: axis.createScale(extent.min, extent.max),
      ));
    }
    return ParallelCoord._(
      rect: rect,
      model: model,
      axes: List<ParallelAxisInstance>.unmodifiable(instances),
    );
  }

  /// Four-side insets → axis rectangle; illegal / negative values fall back to defaults and are clamped into the canvas.
  static Rect _rectOf(ParallelModel model, Rect chartRect) {
    final left = _inset(model.left, chartRect.width) ??
        ParallelModel.defaultLeft.toDouble();
    final right = _inset(model.right, chartRect.width) ??
        ParallelModel.defaultRight.toDouble();
    final top = _inset(model.top, chartRect.height) ??
        ParallelModel.defaultTop.toDouble();
    final bottom = _inset(model.bottom, chartRect.height) ??
        ParallelModel.defaultBottom.toDouble();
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
}
