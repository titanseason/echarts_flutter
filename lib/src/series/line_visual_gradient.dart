import 'dart:math' as math;
import 'dart:ui' show Color, Gradient, Offset;

import '../chart/series_context.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';
import '../coord/category_scale.dart';
import '../util/debug_warn.dart';
import 'visual_map_color.dart';

/// The dimension a continuous visualMap acts on for line.
enum LineVisualAxis {
  /// Maps to the x axis (horizontal gradient).
  x,

  /// Maps to the y axis (vertical gradient).
  y,

  /// A non-coordinate dimension (an extra dataset source column, etc.): polyline / area fall back to the series color, while symbols
  /// are still colored per item.
  other,
}

/// The parse result of a line continuous visualMap.
///
/// [symbolColors] aligns with data indexes; `null` means that point has no visualMap color (keep the series color / piecewise color). A [shader] is only generated
/// when [axis] is x / y and there are at least two valid points; [other] only affects symbols.
class LineVisualGradient {
  /// Creates the result; normally built by [resolveLineVisualGradient].
  const LineVisualGradient({
    required this.axis,
    required this.symbolColors,
    required this.stops,
    required this.colors,
    required this.shader,
    required this.start,
    required this.end,
  });

  /// The mapping dimension role.
  final LineVisualAxis axis;

  /// Each dataIndex's symbol color; `null` keeps the series color.
  final List<Color?> symbolColors;

  /// Gradient stops normalized to `[0, 1]` (ascending).
  ///
  /// Stops cover the visualMap's full value range (200-point sampling) and clip to "data coordinate range ∩ canvas"; afterwards the ends expand by another 10px per ECharts `tinyExtent` and normalize. So usually
  /// `stops.first > 0`, `stops.last < 1`; the expanded intervals' colors come from clamping the end colors.
  final List<double> stops;

  /// Colors one-to-one with [stops].
  final List<Color> colors;

  /// The shader shared by polyline / area; `null` for non-axial dimensions or too few points.
  final Gradient? shader;

  /// The shader's start point (canvas coordinates, including the 10px expansion at the start).
  final Offset start;

  /// The shader's end point (canvas coordinates, including the 10px expansion at the end).
  final Offset end;

  /// Whether a drawable axial gradient exists.
  bool get hasGradient => shader != null && stops.length >= 2;
}

/// One "value → color" stop.
typedef _ValueStop = ({double value, Color color});

/// One stop already mapped to pixels.
typedef _PixelStop = ({double coord, Color color});

/// Parses the continuous visualMap acting on [context] and generates the gradient along the x / y axis.
///
/// ECharts basis:
/// - `chart/line/LineView.ts#getVisualGradient`: maps `visualMeta.stops` values to coordinate pixels, sorts by pixel ascending (reverses as a whole when decreasing), clips to the canvas with `clipColorStops`, expands each end by `tinyExtent = 10px`, then normalizes.
/// - `component/visualMap/ContinuousModel.ts#getVisualMeta`: samples 200 points each on `outOfRange` over the full value range and `inRange` over `range`, merging by value into outOfRange → inRange → outOfRange stops, with `outerColors` at both ends.
/// - `ContinuousModel.ts#getColorStopValues`: `count = 200`, step `(max - min) / count`, with `max` appended as the last value.
///
/// **Clipping rule**: ECharts clips to the canvas `[0, width]` / `[0, height]`; here first take "data pixel range ∩ `chartRect`", then expand by `tinyExtent`. Polyline / area themselves only exist within the data range, so stops outside the data range are invisible; explicitly clipping avoids huge gradients and float noise. Canvas clipping strictly replicates `clipColorStops` (linear color interpolation at boundaries).
///
/// **Category axis**: do not sample arbitrary values at 200 points (a category axis's values are indexes, and arbitrary values would interpolate across categories); instead generate stops per category index; range boundaries align to category centers by `Math.round(value)`, inserting outOfRange / inRange hard-switch stops at the same pixel.
///
/// [points] is kept for existing callers; ECharts' `visualMeta` is generated only from the value range and axis mapping, independent of vertex pixels (breakpoints / connectNulls do not change the gradient), and is likewise not read here.
LineVisualGradient? resolveLineVisualGradient(
  SeriesContext context,
  CartesainCoord coord,
  List<Offset?> points,
) {
  final visual = SeriesVisualMap.parse(context);
  if (visual == null) return null;
  final map = visual.map;
  final role = _dimensionRole(context, map.dimensionToken);
  final count = context.model.data.length;
  final symbolColors = List<Color?>.filled(count, null);

  // The data's pixel range on the mapping dimension; the gradient finally clips to its intersection with the canvas.
  double? dataLow;
  double? dataHigh;
  for (var i = 0; i < count; i++) {
    final value = _dimensionValue(context, coord, map.dimensionToken, role, i);
    if (value == null || !value.isFinite) continue;
    final color = visual.colorAt(value)?.color;
    if (color == null) continue;
    symbolColors[i] = color;
    if (role == LineVisualAxis.other) continue;
    final position = _valueToPixel(coord, role, value);
    if (position == null || !position.isFinite) continue;
    dataLow = dataLow == null ? position : math.min(dataLow, position);
    dataHigh = dataHigh == null ? position : math.max(dataHigh, position);
  }

  if (role == LineVisualAxis.other) {
    debugWarn(
      'line visualMap.dimension does not map to x or y; the polyline and '
      'area keep the series color, while symbols are colored per item.',
      key: 'line.visualDimension',
    );
    return _symbolOnly(role, symbolColors);
  }

  final valueStops = _categoryAxisFor(coord, role) != null
      ? _categoryValueStops(context, visual, coord, role)
      : _continuousValueStops(context, visual);
  var pixelStops = <_PixelStop>[];
  for (final stop in valueStops) {
    final position = _valueToPixel(coord, role, stop.value);
    if (position == null || !position.isFinite) continue;
    pixelStops.add((coord: position, color: stop.color));
  }
  if (pixelStops.isEmpty || dataLow == null || dataHigh == null) {
    return _symbolOnly(role, symbolColors);
  }

  // ECharts `LineView.getVisualGradient`: when pixel coordinates decrease, reverse as a whole (colors and
  // stops together), so later processing always goes in pixel-ascending order.
  if (pixelStops.length > 1 && pixelStops.first.coord > pixelStops.last.coord) {
    pixelStops = pixelStops.reversed.toList();
  }

  const double tinyExtent = 10;
  final rect = context.chartRect;
  final double clipLow;
  final double clipHigh;
  if (role == LineVisualAxis.x) {
    clipLow = math.max(dataLow, rect.left);
    clipHigh = math.min(dataHigh, rect.right);
  } else {
    clipLow = math.max(dataLow, rect.top);
    clipHigh = math.min(dataHigh, rect.bottom);
  }
  var clipped = _clipColorStops(pixelStops, clipLow, clipHigh);
  if (clipped.isEmpty) {
    // ECharts falls back to a solid color when all stops land outside the canvas: all out of range on the left take the last
    // stop's color, all out of range on the right take the first stop's color.
    final solid = pixelStops.first.coord < clipLow
        ? pixelStops.last.color
        : pixelStops.first.color;
    return _solidGradient(role, symbolColors, solid, dataLow, dataHigh);
  }

  final minCoord = clipped.first.coord - tinyExtent;
  final maxCoord = clipped.last.coord + tinyExtent;
  final coordSpan = maxCoord - minCoord;
  if (!coordSpan.isFinite || coordSpan < 1e-3) {
    // ECharts `LineView.getVisualGradient` returns `'transparent'` when `coordSpan < 1e-3`: polyline / area are not drawn, while symbols still color by visualMap.
    return _transparentGradient(role, symbolColors, clipped.first.coord);
  }

  final stops = <double>[];
  final colors = <Color>[];
  for (final entry in clipped) {
    final offset = ((entry.coord - minCoord) / coordSpan).clamp(0.0, 1.0);
    if (stops.isNotEmpty) {
      // Differently colored stops at the same offset are a range boundary hard switch and must be kept;
      // same-color duplicates keep only one.
      if (offset < stops.last - 1e-9) continue;
      if ((offset - stops.last).abs() <= 1e-9 && colors.last == entry.color) {
        continue;
      }
    }
    stops.add(offset);
    colors.add(entry.color);
  }
  if (stops.length < 2) {
    // With only one stop, ECharts still uses outerColors to complete a solid-color gradient.
    return _solidGradient(
      role,
      symbolColors,
      colors.isEmpty ? clipped.first.color : colors.first,
      clipped.first.coord - tinyExtent,
      clipped.last.coord + tinyExtent,
    );
  }

  final start =
      role == LineVisualAxis.x ? Offset(minCoord, 0) : Offset(0, minCoord);
  final end =
      role == LineVisualAxis.x ? Offset(maxCoord, 0) : Offset(0, maxCoord);
  return LineVisualGradient(
    axis: role,
    symbolColors: symbolColors,
    stops: List<double>.unmodifiable(stops),
    colors: List<Color>.unmodifiable(colors),
    shader: Gradient.linear(start, end, colors, stops),
    start: start,
    end: end,
  );
}

/// Continuous numeric / time axis: sample 200 points each on the visualMap full value range and `range`,
/// then merge per ECharts `getVisualMeta` into outOfRange → inRange → outOfRange.
List<_ValueStop> _continuousValueStops(
  SeriesContext context,
  SeriesVisualMap visual,
) {
  final map = visual.map;
  final extent = map.resolveExtent();
  final selected = map.range;
  final outValues = _colorStopValues(extent.min, extent.max);
  final inValues = selected == null
      ? outValues
      : _colorStopValues(selected.min, selected.max);
  final outColor =
      _outOfRangeLineColor(visual, context) ?? const Color(0x00000000);
  final result = <_ValueStop>[];

  void addOut(double value) {
    result.add((value: value, color: outColor));
  }

  void addIn(double value) {
    final color = visual.colorAt(value)?.color;
    if (color != null) result.add((value: value, color: color));
  }

  final iLen = inValues.length;
  final oLen = outValues.length;
  var iIdx = 0;
  var oIdx = 0;
  // 1. outOfRange values before the range lower bound.
  while (oIdx < oLen && (iLen == 0 || outValues[oIdx] <= inValues[0])) {
    if (iLen == 0 || outValues[oIdx] < inValues[iIdx]) {
      addOut(outValues[oIdx]);
    }
    oIdx++;
  }
  // 2. inRange values; insert a same-value outOfRange hard switch before the first inRange value (with a full
  //    range, stops is empty, so nothing is inserted).
  var first = true;
  for (; iIdx < iLen; iIdx++, first = false) {
    if (first && result.isNotEmpty) addOut(inValues[iIdx]);
    addIn(inValues[iIdx]);
  }
  // 3. outOfRange values after the range upper bound; first insert a same-value
  //    outOfRange hard switch at the last inRange value.
  first = true;
  for (; oIdx < oLen; oIdx++) {
    if (iLen == 0 || inValues[iLen - 1] < outValues[oIdx]) {
      if (first) {
        if (result.isNotEmpty) addOut(result.last.value);
        first = false;
      }
      addOut(outValues[oIdx]);
    }
  }
  return result;
}

/// Category axis: generate stops per category index; range boundaries round to category centers and insert
/// outOfRange / inRange hard switches.
///
/// The sort key is "value → phase → category ordinal": the lower-bound pair takes phases -2 / -1, category stops phase 0,
/// the upper-bound pair phases 1 / 2. At equal values the lower-bound pair sorts before category stops and the upper-bound pair after, matching
/// ECharts `getVisualMeta`'s merge order (upper bound 2.4 → category 2's stop before the out stop; 2.5 → category 3's stop after the out stop).
List<_ValueStop> _categoryValueStops(
  SeriesContext context,
  SeriesVisualMap visual,
  CartesainCoord coord,
  LineVisualAxis role,
) {
  final scale = _categoryAxisFor(coord, role);
  if (scale == null || scale.count <= 0) return const <_ValueStop>[];
  final map = visual.map;
  final outColor =
      _outOfRangeLineColor(visual, context) ?? const Color(0x00000000);
  final events = <({double value, int phase, int rank, Color color})>[];
  for (var i = 0; i < scale.count; i++) {
    final color = visual.colorAt(i)?.color;
    if (color == null) continue;
    events.add((value: i.toDouble(), phase: 0, rank: i, color: color));
  }
  final selected = map.range;
  if (selected != null) {
    final extent = map.resolveExtent();
    if (selected.min > extent.min) {
      final inColor = visual.colorAt(selected.min)?.color;
      events.add((value: selected.min, phase: -2, rank: 0, color: outColor));
      if (inColor != null) {
        events.add((value: selected.min, phase: -1, rank: 0, color: inColor));
      }
    }
    if (selected.max < extent.max) {
      final inColor = visual.colorAt(selected.max)?.color;
      if (inColor != null) {
        events.add((value: selected.max, phase: 1, rank: 0, color: inColor));
      }
      events.add((value: selected.max, phase: 2, rank: 0, color: outColor));
    }
  }
  events.sort((a, b) {
    final byValue = a.value.compareTo(b.value);
    if (byValue != 0) return byValue;
    final byPhase = a.phase.compareTo(b.phase);
    if (byPhase != 0) return byPhase;
    return a.rank.compareTo(b.rank);
  });
  return <_ValueStop>[
    for (final event in events) (value: event.value, color: event.color),
  ];
}

/// The category scale for [role]; non-category axes return `null`.
CategoryScale? _categoryAxisFor(CartesainCoord coord, LineVisualAxis role) {
  final axis = role == LineVisualAxis.x ? coord.xAxis : coord.yAxis;
  if (axis.type != AxisType.category) return null;
  final scale = role == LineVisualAxis.x ? coord.xScale : coord.yScale;
  return scale is CategoryScale ? scale : null;
}

/// ECharts `ContinuousModel#getColorStopValues`: `count = 200` equally spaced samples,
/// with `max` appended at the end (201 values total).
List<double> _colorStopValues(double min, double max) {
  if (min == max) return <double>[min, max];
  const count = 200;
  final step = (max - min) / count;
  final values = <double>[];
  var value = min;
  for (var i = 0; i <= count && value < max; i++) {
    values.add(value);
    value += step;
  }
  values.add(max);
  return values;
}

/// Value → pixel. Category axes round to an index per ECharts `OrdinalScale.parse`:
/// arbitrary values never interpolate across categories, so boundary stops land on category centers.
double? _valueToPixel(CartesainCoord coord, LineVisualAxis role, num value) {
  if (!value.isFinite) return null;
  if (role == LineVisualAxis.x) {
    final categorical = coord.xAxis.type == AxisType.category;
    return coord.xToPixel(categorical ? value.round() : value);
  }
  if (role == LineVisualAxis.y) {
    final categorical = coord.yAxis.type == AxisType.category;
    return coord.yToPixel(categorical ? value.round() : value);
  }
  return null;
}

/// A port of ECharts `LineView.ts#clipColorStops`: clips pixel-ascending stops to
/// `[low, high]`, linearly interpolating colors at boundaries, returning an empty table when all are out of range.
List<_PixelStop> _clipColorStops(
  List<_PixelStop> stops,
  double low,
  double high,
) {
  if (stops.isEmpty) return const <_PixelStop>[];
  final result = <_PixelStop>[];
  _PixelStop? prevOutOfRange;
  _PixelStop? prevInRange;
  for (final stop in stops) {
    final coord = stop.coord;
    if (coord < low) {
      prevOutOfRange = stop;
    } else if (coord > high) {
      if (prevInRange != null) {
        result.add(_lerpStop(prevInRange, stop, high));
      } else if (prevOutOfRange != null) {
        // Two stops bracket the whole clip interval (the data range is narrower than the sampling step).
        result.add(_lerpStop(prevOutOfRange, stop, low));
        result.add(_lerpStop(prevOutOfRange, stop, high));
      }
      // Later stops are all to the right; ignore them all.
      break;
    } else {
      if (prevOutOfRange != null) {
        result.add(_lerpStop(prevOutOfRange, stop, low));
        prevOutOfRange = null;
      }
      result.add(stop);
      prevInRange = stop;
    }
  }
  return result;
}

/// Linearly interpolates the color at [clippedCoord] between [a] and [b] (ECharts `lerpStop`).
_PixelStop _lerpStop(_PixelStop a, _PixelStop b, double clippedCoord) {
  final span = b.coord - a.coord;
  final t = span == 0
      ? 0.0
      : ((clippedCoord - a.coord) / span).clamp(0.0, 1.0).toDouble();
  return (
    coord: clippedCoord,
    color: Color.lerp(a.color, b.color, t) ?? a.color,
  );
}

/// ECharts' solid-color fallback when "all stops are clipped away" (both gradient ends the same color).
LineVisualGradient _solidGradient(
  LineVisualAxis role,
  List<Color?> symbolColors,
  Color color,
  double low,
  double high,
) {
  final span = high - low;
  if (!span.isFinite || span.abs() < 1e-3) {
    return _symbolOnly(role, symbolColors);
  }
  final start = role == LineVisualAxis.x ? Offset(low, 0) : Offset(0, low);
  final end = role == LineVisualAxis.x ? Offset(high, 0) : Offset(0, high);
  return LineVisualGradient(
    axis: role,
    symbolColors: symbolColors,
    stops: const <double>[0, 1],
    colors: <Color>[color, color],
    shader: Gradient.linear(start, end, <Color>[color, color]),
    start: start,
    end: end,
  );
}

/// Keeps only symbol colors; no polyline / area gradient is generated.
LineVisualGradient _symbolOnly(
  LineVisualAxis role,
  List<Color?> symbolColors,
) {
  return LineVisualGradient(
    axis: role,
    symbolColors: symbolColors,
    stops: const <double>[],
    colors: const <Color>[],
    shader: null,
    start: Offset.zero,
    end: Offset.zero,
  );
}

/// The transparent gradient for a degenerate span (`coordSpan < 1e-3`).
///
/// ECharts then gives polyline / area a `'transparent'` brush, with symbol colors unaffected. To keep `hasGradient == true`, give a 1px-long fully transparent shader.
LineVisualGradient _transparentGradient(
  LineVisualAxis role,
  List<Color?> symbolColors,
  double coord,
) {
  const transparent = Color(0x00000000);
  final start = role == LineVisualAxis.x ? Offset(coord, 0) : Offset(0, coord);
  final end =
      role == LineVisualAxis.x ? Offset(coord + 1, 0) : Offset(0, coord + 1);
  return LineVisualGradient(
    axis: role,
    symbolColors: symbolColors,
    stops: const <double>[0, 1],
    colors: const <Color>[transparent, transparent],
    shader: Gradient.linear(start, end, const <Color>[
      transparent,
      transparent,
    ]),
    start: start,
    end: end,
  );
}

/// The `outOfRange` segment color in a line gradient (ECharts `visualDefault.color.inactive`
/// defaults to transparent; with an explicit `outOfRange` lacking `color`, keep the series color).
Color? _outOfRangeLineColor(SeriesVisualMap visual, SeriesContext context) {
  if (!visual.map.outOfRangeSpecified) return const Color(0x00000000);
  return visual.map.outOfRangeColor ??
      context.dataColors?.colorForSeries(context.seriesIndex);
}

/// `visualMap.dimension`'s coordinate role in the current line data.
///
/// - non-dataset: line's data dimensions are fixed `[x, y]`, and the default dimension takes the last non-computed dimension (y);
/// - dataset: source dimension indexes compare against `meta.xDim` / `meta.yDim`, all other dimensions are [LineVisualAxis.other] (e.g. dataset-encode0's `score`).
LineVisualAxis _dimensionRole(SeriesContext context, Object? dimensionToken) {
  final meta = context.model.datasetMeta;
  final index = context.model.datasetDimensionIndex(dimensionToken);
  if (meta != null) {
    if (index != null && index == meta.xDim) return LineVisualAxis.x;
    if (index != null && index == meta.yDim) return LineVisualAxis.y;
    return LineVisualAxis.other;
  }
  // Plain series.data has no dataset dimension names, but ECharts' coordinate dimensions are still called x / y.
  if (dimensionToken == 'x') return LineVisualAxis.x;
  if (dimensionToken == 'y') return LineVisualAxis.y;
  if (index == null) return LineVisualAxis.y;
  if (index == 0) return LineVisualAxis.x;
  if (index == 1) return LineVisualAxis.y;
  return LineVisualAxis.other;
}

/// A data item's value on the visualMap dimension.
///
/// Category axes take dataIndex (an ECharts category dimension's value is just the ordinal); a dataset's extra source column goes through [SeriesModel.datasetValueAt]; plain lines read by x / y axis role.
num? _dimensionValue(
  SeriesContext context,
  CartesainCoord coord,
  Object? dimensionToken,
  LineVisualAxis role,
  int index,
) {
  final model = context.model;
  if (role == LineVisualAxis.other) {
    return model.datasetValueAt(index, dimensionToken);
  }
  final horizontal = _isHorizontal(coord);
  if (role == LineVisualAxis.x) {
    if (coord.xAxis.type == AxisType.category) return index;
    if (model.datasetMeta != null) {
      final value = model.datasetValueAt(index, dimensionToken);
      if (value != null) return value;
    }
    if (coord.xAxis.type == AxisType.time) {
      final values = model.timeValues(useUTC: coord.xAxis.useUTC);
      return index < values.length ? values[index] : null;
    }
    final values = horizontal ? model.componentValues(0) : model.xValues;
    return index < values.length ? values[index] : null;
  }
  // y axis.
  if (horizontal) return index; // y category axis
  if (model.datasetMeta != null) {
    final value = model.datasetValueAt(index, dimensionToken);
    if (value != null) return value;
  }
  final values = model.numericValues;
  return index < values.length ? values[index] : null;
}

bool _isHorizontal(CartesainCoord coord) =>
    coord.xAxis.type != AxisType.category &&
    coord.yAxis.type == AxisType.category;
