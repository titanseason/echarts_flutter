import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect;

import '../chart/series_context.dart';
import '../coord/single_axis.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'theme_river_data.dart';

/// The `themeRiver` series renderer (horizontal single axis + centered stacked band areas).
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/themeRiver/ThemeRiverSeries.ts` (`[x, value, category]` data,
///   grouping by category, filling missing x with 0)
/// - `src/chart/themeRiver/themeRiverLayout.ts#computeBaseline` (centered baseline:
///   `y0 = (maxTotal - totalAtX) / 2`)
/// - `src/chart/themeRiver/ThemeRiverView.ts` (smooth upper/lower boundaries, per-layer fill)
///
/// **Invariants**
/// - Data items must be triples `[x, value, category]` (or `{value: [...]}`);
///   non-finite / missing category / illegal shapes skip the whole item, without affecting other layers.
/// - Categories stack in first-appearance order; categories with `legend.selected: {name: false}` are removed
///   from stacking, and the remaining layers recompute totals and the centered baseline.
/// - River layers center vertically inside the `singleAxis` rectangle: when a given x's stacked total height fills up, it
///   exactly equals the rectangle height; with a smaller total height, the top/bottom whitespace splits evenly (ECharts `computeBaseline`).
/// - Upper/lower boundaries smooth by default (monotone cubic interpolation, no overshoot), polylines when `smooth: false`.
/// - Fill colors take the theme palette (by category first-appearance index), `itemStyle.opacity` defaults to
///   0.4, no stroke.
/// - Each sample registers one [SeriesPoint] (`dataName` = category, `value` = value,
///   `pixel` = that layer's center at that x), plus a transparent hit primitive; hovering any
///   sample hits the corresponding data item.
///
/// **Known deviations** (see `SUPPORT.md`)
/// - `boundaryGap` (orthogonal top/bottom whitespace) is unimplemented; an explicit config logs a debug line.
/// - `singleAxis.axisLabel` styles, animation / easing, axisPointer are unimplemented.
/// - `tooltip.trigger: 'axis'` degrades to a data item tooltip (axis triggering is outside the subset).
class ThemeRiverSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const ThemeRiverSeriesRenderer();

  /// The `itemStyle.opacity` default; ECharts officially defaults to opaque.
  static const double defaultOpacity = 1.0;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final coord = context.singleAxis;
    if (coord == null) return group;

    final data = ThemeRiverData.parse(
      context.model.data,
      categoryLabels: coord.isCategory ? coord.model.data : null,
    );
    if (data == null || data.xs.isEmpty || data.layers.isEmpty) return group;
    if (data.skippedX > 0) {
      debugWarn(
        '${data.skippedX} themeRiver data item(s) had an unparsable x value '
        '(unknown singleAxis category or invalid date) and were skipped.',
        key: 'themeRiver.xSkipped',
      );
    }

    // Rivers can overflow the single-axis rectangle from explicit min/max or out-of-category-range data; clip to 10px outside the axis rectangle
    // (leaving room for category labels), not to the whole canvas.
    group.clipRect = coord.rect.inflate(10);

    final hidden = hiddenCategories(context.option, context.model.raw);
    final layers = <ThemeRiverLayer>[
      for (final layer in data.layers)
        if (!hidden.contains(layer.name)) layer,
    ];
    if (layers.isEmpty) return group;

    // Each x's visible layer total; the centered baseline needs the global maximum total height first.
    final totals = <double>[
      for (final x in data.xs) data.totalAt(x, layers: layers),
    ];
    var maxTotal = 0.0;
    for (final total in totals) {
      if (total > maxTotal) maxTotal = total;
    }
    if (!maxTotal.isFinite || maxTotal <= 0) return group;
    if (coord.rect.height <= 0 || coord.rect.width <= 0) return group;

    // ECharts `ThemeRiverSeries.boundaryGap` defaults to `['10%','10%']`:
    // the river leaves 10% top and bottom inside the single-axis rectangle, then scales by the remaining height. Ignoring it makes the river
    // about 25% taller than official screenshots.
    final gaps = _boundaryGaps(
      context.model.raw['boundaryGap'],
      coord.rect.height,
    );
    final riverHeight = coord.rect.height - gaps.$1 - gaps.$2;
    if (!riverHeight.isFinite || riverHeight <= 0) return group;
    final riverTop = coord.rect.top + gaps.$1;
    final ky = riverHeight / maxTotal;
    final smooth = context.model.raw['smooth'] != false;
    final itemStyle = _asMap(context.model.raw['itemStyle']);
    final opacity = _opacity(itemStyle?['opacity']) ?? defaultOpacity;
    final overrideColor = parseColor(itemStyle?['color']);
    final emphasis = context.emphasis;
    final target = emphasis?.target;
    final targetIsThis =
        target != null && target.seriesIndex == context.seriesIndex;
    final targetCategory = targetIsThis && target.dataIndex != null
        ? data.categoryByDataIndex[target.dataIndex]
        : null;

    // Each layer's stacked accumulation start on global x (before multiplying by ky).
    var cumulative = List<double>.filled(data.xs.length, 0);
    final hitCells = <PathElement>[];
    for (final layer in layers) {
      final baseColor =
          overrideColor ?? context.resolved.colorAt(layer.categoryIndex);
      final emphasized = targetIsThis &&
          (target.scope != EmphasisScope.item || targetCategory == layer.name);
      final firstIndex =
          layer.samples.isEmpty ? null : layer.samples.first.dataIndex;
      final state = firstIndex == null
          ? EmphasisState.normal
          : context.emphasisStateFor(firstIndex);
      final blurred = !emphasized && state == EmphasisState.blur;

      var fill = baseColor;
      var fillOpacity = opacity;
      if (emphasized && emphasis != null) {
        fill = emphasis.config.fillAt(baseColor, emphasis.t);
        fillOpacity = emphasis.config.opacityAt(opacity, emphasis.t);
      } else if (blurred && emphasis != null) {
        fillOpacity = emphasis.config.blurOpacityAt(opacity, emphasis.t);
      }

      final points = <_BandPoint>[
        for (var i = 0; i < data.xs.length; i++)
          _bandPointAt(
            coord: coord,
            x: data.xs[i],
            originY: riverTop,
            top: (maxTotal - totals[i]) / 2 + cumulative[i],
            ky: ky,
            value: layer.valueAt(data.xs[i]),
            dataIndex: layer.dataIndexByX[data.xs[i]] ?? -1,
          ),
      ];
      group.add(PathElement(
        path: _bandPath(points, smooth: smooth),
        fill: Paint()
          ..color = fill.withOpacity(fillOpacity)
          ..style = PaintingStyle.fill,
      ));

      // Category labels: ECharts ThemeRiverView sticks category names to the left of each layer's first point
      // (`label.position: 'left'`, `margin: 4`, inheriting the layer fill color).
      _addLabel(
        group: group,
        context: context,
        layer: layer,
        points: points,
        opacity: blurred && emphasis != null
            ? emphasis.config.blurOpacityAt(1, emphasis.t)
            : 1.0,
      );

      // Transparent hit blocks: one per x interval, resolving on hit to that interval's real sample index.
      for (var i = 0; i < points.length; i++) {
        final point = points[i];
        if (point.dataIndex < 0) continue;
        final cell = i + 1 < points.length
            ? _cellPath(point, points[i + 1])
            : _singlePointPath(point);
        hitCells.add(PathElement(
          id: seriesItemId(context.seriesIndex, point.dataIndex),
          path: cell,
          fill: Paint()
            ..color = const Color(0x00000000)
            ..style = PaintingStyle.fill,
        ));
      }

      // Interaction points: one per layer per x; layers missing data at an x register none (no real sample).
      for (final sample in layer.samples) {
        final index = data.xIndex[sample.x];
        if (index == null) continue;
        final point = points[index];
        context.collector?.add(SeriesPoint(
          seriesIndex: context.seriesIndex,
          dataIndex: sample.dataIndex,
          seriesType: context.model.type,
          seriesName: context.model.name ?? '',
          dataName: sample.category,
          value: sample.value,
          pixel: Offset(
            coord.xToPixel(sample.x),
            (point.top + point.bottom) / 2,
          ),
          color: baseColor,
        ));
      }

      for (var i = 0; i < data.xs.length; i++) {
        cumulative[i] += layer.valueAt(data.xs[i]);
      }
    }

    // Hit blocks go after all bands: they do not change the drawn picture, but guarantee hover hits land above the bands.
    for (final cell in hitCells) {
      group.add(cell);
    }
    return group;
  }

  /// Category name: left-aligned against that layer's first **real sample**
  /// (ECharts `labelEl.x = textLayout.x - margin`, `verticalAlign: middle`).
  ///
  /// Sparse layers may have zero-filled placeholder points before the first real sample (`dataIndex < 0`), so labels
  /// must anchor on the first point with data, or they drift to the river's zero-height tail. Colors use the dark axis label color
  /// (ECharts' inheritColor has too little contrast on 0.4-opacity bands).
  /// Not drawn when `series.label.show: false`; `fontSize` / `margin` support numbers,
  /// while other label styles (background / shadow / rich) are outside this subset.
  static void _addLabel({
    required GroupElement group,
    required SeriesContext context,
    required ThemeRiverLayer layer,
    required List<_BandPoint> points,
    required double opacity,
  }) {
    final label = _asMap(context.model.raw['label']);
    if (label?['show'] == false || points.isEmpty) return;
    final margin = _number(label?['margin']) ?? 4.0;
    final fontSize = _number(label?['fontSize']) ?? 11.0;
    final spec = TextSpec(
      text: layer.name,
      style: context.theme.textStyle.copyWith(
        fontSize: fontSize,
        color: context.theme.axisLabelColor,
      ),
    );
    final size = context.measurer.measure(spec);
    _BandPoint? anchor;
    for (final point in points) {
      if (point.dataIndex >= 0) {
        anchor = point;
        break;
      }
    }
    anchor ??= points.first;
    group.add(TextElement(
      id: 'themeRiverLabel',
      measurer: context.measurer,
      spec: spec,
      offset: Offset(
        anchor.x - margin,
        (anchor.top + anchor.bottom) / 2 - size.height / 2,
      ),
    )..opacity = opacity);
  }

  /// Each x's visible layer total height centered baseline + accumulation start → that layer's upper/lower pixels.
  /// Parses `boundaryGap` (`['10%','10%']` / numbers), defaulting to 10% top and bottom.
  static (double, double) _boundaryGaps(Object? value, double extent) {
    final fallback = extent * 0.1;
    double parse(Object? raw, double fallbackValue) {
      if (raw is num) {
        final number = raw.toDouble();
        return number.isFinite && number >= 0 ? number : fallbackValue;
      }
      if (raw is String) {
        final text = raw.trim();
        if (text.endsWith('%')) {
          final percent =
              double.tryParse(text.substring(0, text.length - 1).trim());
          if (percent != null && percent.isFinite) {
            return math.max(0, percent / 100 * extent);
          }
          return fallbackValue;
        }
        final px = double.tryParse(text);
        if (px != null && px.isFinite) return math.max(0, px);
      }
      return fallbackValue;
    }

    if (value is List && value.length >= 2) {
      return (parse(value[0], fallback), parse(value[1], fallback));
    }
    return (fallback, fallback);
  }

  static _BandPoint _bandPointAt({
    required SingleAxisCoord coord,
    required double x,
    required double originY,
    required double top,
    required double ky,
    required double value,
    required int dataIndex,
  }) {
    final topPx = originY + top * ky;
    final bottomPx = topPx + value * ky;
    return _BandPoint(
      x: coord.xToPixel(x),
      top: topPx,
      bottom: bottomPx,
      dataIndex: dataIndex,
    );
  }

  /// Upper/lower boundary paths: upper boundary left to right, lower boundary right to left, closed.
  static Path _bandPath(List<_BandPoint> points, {required bool smooth}) {
    final path = Path();
    if (points.isEmpty) return path;
    final top = <Offset>[for (final p in points) Offset(p.x, p.top)];
    final bottom = <Offset>[for (final p in points) Offset(p.x, p.bottom)];
    path.moveTo(top.first.dx, top.first.dy);
    _appendBoundary(path, top, smooth: smooth);
    path.lineTo(bottom.last.dx, bottom.last.dy);
    _appendBoundary(path, bottom.reversed.toList(), smooth: smooth);
    path.close();
    return path;
  }

  /// Appends one boundary; `smooth` uses monotone cubic Bézier, otherwise polyline.
  static void _appendBoundary(
    Path path,
    List<Offset> points, {
    required bool smooth,
  }) {
    if (points.length < 2) return;
    if (!smooth) {
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      return;
    }
    final controls = _monotoneControls(points);
    for (var i = 0; i < points.length - 1; i++) {
      final c = controls[i];
      path.cubicTo(c.$1.dx, c.$1.dy, c.$2.dx, c.$2.dy, points[i + 1].dx,
          points[i + 1].dy);
    }
  }

  /// Monotone cubic interpolation control points (Fritsch–Carlson limiting), avoiding smooth boundary overshoot.
  static List<(Offset, Offset)> _monotoneControls(List<Offset> points) {
    final n = points.length;
    if (n < 2) return const <(Offset, Offset)>[];
    final slopes = List<double>.filled(n - 1, 0);
    for (var i = 0; i < n - 1; i++) {
      final dx = points[i + 1].dx - points[i].dx;
      slopes[i] = dx == 0 ? 0 : (points[i + 1].dy - points[i].dy) / dx;
    }
    final tangents = List<double>.filled(n, 0);
    tangents[0] = slopes.first;
    tangents[n - 1] = slopes.last;
    for (var i = 1; i < n - 1; i++) {
      final d0 = slopes[i - 1];
      final d1 = slopes[i];
      if (d0 * d1 <= 0) {
        tangents[i] = 0;
        continue;
      }
      final average = (d0 + d1) / 2;
      final limit = 3.0 * math.min(d0.abs(), d1.abs());
      tangents[i] = average.abs() > limit
          ? (average.isNegative ? -limit : limit)
          : average;
    }
    final controls = <(Offset, Offset)>[];
    for (var i = 0; i < n - 1; i++) {
      final dx = points[i + 1].dx - points[i].dx;
      controls.add((
        Offset(points[i].dx + dx / 3, points[i].dy + tangents[i] * dx / 3),
        Offset(
          points[i + 1].dx - dx / 3,
          points[i + 1].dy - tangents[i + 1] * dx / 3,
        ),
      ));
    }
    return controls;
  }

  /// The hit quadrilateral between adjacent points (upper/lower boundaries approximated with straight lines).
  static Path _cellPath(_BandPoint a, _BandPoint b) {
    return Path()
      ..moveTo(a.x, a.top)
      ..lineTo(b.x, b.top)
      ..lineTo(b.x, b.bottom)
      ..lineTo(a.x, a.bottom)
      ..close();
  }

  /// A degenerate hit strip for a single x (8px wide), so a lone sample stays hoverable.
  static Path _singlePointPath(_BandPoint point) {
    return Path()
      ..addRect(Rect.fromLTRB(
        point.x - 4,
        point.top,
        point.x + 4,
        point.bottom,
      ));
  }

  /// Reads explicitly switched-off category names from `legend.selected`.
  ///
  /// Only `false` counts: `true` / illegal values count as visible. Legend click toggling of categories is outside this subset
  /// (see docs); this is the static selected state.
  static Set<String> hiddenCategories(
    Map<String, dynamic>? option,
    Map<String, dynamic>? seriesRaw,
  ) {
    final legendRaw = option?['legend'] ?? seriesRaw?['legend'];
    final legend = legendRaw is List
        ? (legendRaw.isEmpty ? null : legendRaw.first)
        : legendRaw;
    if (legend is! Map) return const <String>{};
    final selected = legend['selected'];
    if (selected is! Map) return const <String>{};
    return <String>{
      for (final entry in selected.entries)
        if (entry.value == false) entry.key.toString(),
    };
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _opacity(Object? value) {
    final number = _number(value);
    if (number == null) return null;
    return number.clamp(0.0, 1.0).toDouble();
  }

  static double? _number(Object? value) {
    final number = value is num
        ? value.toDouble()
        : (value is String ? double.tryParse(value.trim()) : null);
    if (number == null || !number.isFinite) return null;
    return number;
  }
}

/// One layer's upper/lower pixels at one x, with the source sample.
class _BandPoint {
  const _BandPoint({
    required this.x,
    required this.top,
    required this.bottom,
    required this.dataIndex,
  });

  final double x;
  final double top;
  final double bottom;
  final int dataIndex;
}
