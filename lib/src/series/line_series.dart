import 'dart:math' as math;
import 'dart:ui'
    show
        Color,
        FontStyle,
        FontWeight,
        Gradient,
        Offset,
        Paint,
        PaintingStyle,
        Path,
        Rect,
        Size,
        StrokeCap,
        StrokeJoin;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/large_data_policy.dart';
import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/cartesian_coord.dart';
import '../coord/polar_coord.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'line_visual_gradient.dart';
import 'mark.dart';
import 'point_sampling.dart';
import 'polar_data.dart';
import 'series_label.dart';
import 'symbol.dart';

/// The `line` series renderer: polyline / area / smooth / step / stacked.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/line/LineView.ts` (`_getClipPath` / area points / symbol drawing)
/// - `src/layout/points.ts` (`dataToPoint` + stack accumulation)
///
/// **Invariants**
/// - Vertex pixels come only from [CartesainCoord]: category axes go through `toPixelByIndex`, value axes through `toPixel(xValues[i], y)`; this class does no extra rounding / dodging / shifting, or vertices would misalign with axis ticks.
/// - Stacked value = this series' value + [SeriesContext.stackBase]'s accumulated value at the same dataIndex (`null` counts as 0); accumulation itself is ChartBuilder's job, this class only reads.
/// - `null` / `'-'` are breakpoints: split into multiple sub-paths by default, joined only with `connectNulls: true`.
/// - Area is an **independent** fill primitive (drawn first), the polyline stroke drawn after, so the stroke sits over the fill edge; the baseline follows `areaStyle.origin`: `start` → axis lower bound, `end` → axis upper bound, missing / `auto` → the value axis's 0.
/// - With no cartesian coordinate system (a non-cartesian series) or no valid points, return an empty group without throwing.
///
/// **Known deviations** (differences from ECharts, all pending items)
/// - Stacked area always fills to the **axis baseline** (decided by [areaStyle].origin), not to the next stacked line (ECharts `LineView`'s `stackedOnPoints`). Stacked areas therefore cover each other, and visually only the part outside the last layer's gradient is correct.
/// - `areaStyle.origin` only supports the `'start'` / `'end'` / `'auto'` semantics; **numeric origin is unsupported** (a number is treated as the default, i.e. the value axis's 0 baseline).
/// - Area / polyline / symbols go into a data subgroup clipped to `plotRect`; labels and marks are sibling unclipped nodes. This renderer does not clip labels additionally.
/// - Symbols only draw circles / ellipses: non-`none` `symbol` values are not parsed into built-in shapes (SP3's built-in symbol geometry lives in `SymbolPath`, line is not wired yet); `symbolSize` supports numbers and `[w, h]`.
/// - Labels support the main value / `label.formatter` single-line templates; with `label.rich` configured, the rich-text subset (`SUPPORT.md`) applies, still without rotation, `labelLine`, dodging, or overflow truncation (see `SUPPORT.md` §7.6).
/// - `sampling` only supports `lttb` / `average`; `max` / `min` / `sum` and unknown values degrade to full drawing with one debug log. Stacked / piecewise visualMap / `smooth` / `step` are not sampled, and the path matches the no-`sampling` case. Sampling only affects polyline / area path geometry; symbols / labels / tooltips still use the original data points.
class LineSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const LineSeriesRenderer();

  /// ECharts polyline default line width (px).
  static const double defaultLineWidth = 2;

  /// ECharts polyline default symbol size (px, diameter).
  static const double defaultSymbolSize = 6;

  /// ECharts default area fill opacity (`LineView`'s `opacity: 0.7`).
  static const double defaultAreaOpacity = 0.7;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final polar = context.polar;
    if (polar != null) return _buildPolar(context, polar);

    final coord = context.cartesian;
    if (coord == null) return group;
    // Data geometry clips to the plot area; labels / marks are sibling unclipped nodes.
    final dataGroup = GroupElement()..clipRect = coord.plotRect;

    final color = _resolveColor(context);
    final piecewise = PiecewiseVisualMap.fromOption(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      series: context.option?['series'],
    );
    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final graphicTarget = emphasis?.target?.seriesIndex == context.seriesIndex;

    final areas = MarkBuilder.buildSeriesAreas(
      context: context,
      coord: coord,
      color: color,
    );
    if (areas != null) {
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          areas,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(areas);
    }
    // markArea draws before the data geometry; dataGroup attaches after it, preserving layer order.
    group.add(dataGroup);

    final points = _points(context, coord);
    if (points.isEmpty) return group;

    // Breakpoint splitting: with connectNulls, join all valid points into one segment.
    final connectNulls = context.model.raw['connectNulls'] == true;
    final indexSegments = connectNulls
        ? <List<int>>[
            <int>[
              for (var i = 0; i < points.length; i++)
                if (points[i] != null) i
            ],
          ].where((segment) => segment.isNotEmpty).toList()
        : _splitIndicesByGap(points);
    final segments = <List<Offset>>[
      for (final indices in indexSegments)
        <Offset>[for (final i in indices) points[i]!],
    ];
    if (segments.isEmpty) return group;

    // Large-data sampling: only affects polyline / area paths; symbols / labels / tooltips still use
    // the original `points`. Each breakpoint segment is sampled independently, and `SampledPoint.sourceIndex` is the in-segment
    // index, with the area baseline returning to the original data item via `indices[sourceIndex]`.
    final samplingMode = _samplingMode(
      context,
      hasPiecewise: piecewise != null,
    );
    final targetCount = _samplingTargetCount(coord);
    final List<List<SampledPoint>>? sampledSegments = samplingMode == null
        ? null
        : <List<SampledPoint>>[
            for (final segment in segments)
              _sampleSegment(
                segment,
                context.model.raw['sampling'],
                samplingMode,
                targetCount,
              ),
          ];
    final lineSegments = sampledSegments == null
        ? segments
        : <List<Offset>>[
            for (final segment in sampledSegments)
              <Offset>[for (final point in segment) point.point],
          ];

    // ECharts line series: hovering a data item emphasizes the symbol and the whole polyline / area
    // (`_changePolyState`); the path part consumes `emphasis.lineStyle` /
    // `emphasis.areaStyle`; path / area's own hover uses the `graphic` target to avoid
    // enlarging the symbol in return.
    final pathState = context.emphasisStateFor(null);
    final elementOpacity = pathState == EmphasisState.blur && config != null
        ? config.blurOpacityAt(1, progress)
        : 1.0;
    final lineElementOpacity = pathState == EmphasisState.blur && config != null
        ? config.blurOpacityAt(1, progress)
        : (graphicTarget && config != null
            ? config.lineOpacityAt(1, progress)
            : 1.0);
    Color? pieceColorAt(int index) => piecewise == null
        ? null
        : _pieceColorAt(context, coord, piecewise, index, color);
    Color? segmentColor(int from, int to) => piecewise == null
        ? null
        : _pieceSegmentColor(
            context,
            coord,
            piecewise,
            from,
            to,
            color,
          );
    // Continuous visualMap: polyline / area gradient along x / y + per-item symbol coloring.
    // When piecewise and continuous colors are both configured, keep the piecewise behavior (existing rule), continuous only as a fallback.
    final gradient =
        piecewise == null ? resolveLineVisualGradient(context, coord, points) : null;
    Color? continuousColorAt(int index) {
      final colors = gradient?.symbolColors;
      if (colors == null || index < 0 || index >= colors.length) return null;
      return colors[index];
    }

    Color? Function(int index)? itemColorAt;
    if (piecewise != null) {
      itemColorAt = pieceColorAt;
    } else if (gradient != null) {
      itemColorAt = continuousColorAt;
    }
    _registerPoints(
      context,
      points,
      color,
      itemColor: itemColorAt,
    );
    final areaStyle = _asMap(context.model.raw['areaStyle']);
    final explicitArea = areaStyle?['color'] != null;
    final areaGradient = gradient != null &&
        gradient.hasGradient &&
        !explicitArea &&
        !graphicTarget;
    if (areaStyle != null) {
      final basePoints = _basePoints(context, coord, points.length, areaStyle);
      if (piecewise != null && !explicitArea) {
        final areaPaths = _buildPiecewiseAreaPaths(
          context,
          points,
          basePoints,
          indexSegments,
          segmentColor,
        );
        for (final entry in areaPaths) {
          dataGroup.add(
            PathElement(
              id: seriesId(context.seriesIndex),
              path: entry.path,
              fill: _pieceAreaPaint(
                entry.color,
                areaStyle,
                config: graphicTarget ? config : null,
                progress: progress,
              ),
            )..opacity = elementOpacity,
          );
        }
      } else {
        final areaPath = _buildAreaPath(
          context,
          points,
          basePoints,
          indexSegments,
          areaStyle,
          sampledSegments: sampledSegments,
        );
        dataGroup.add(
          PathElement(
            id: seriesId(context.seriesIndex),
            path: areaPath,
            fill: areaGradient
                ? _gradientAreaPaint(gradient, areaStyle)
                : _resolveAreaPaint(
                    areaStyle,
                    color,
                    areaPath.getBounds(),
                    config: graphicTarget ? config : null,
                    progress: progress,
                  ),
          )..opacity = elementOpacity,
        );
      }
    }

    final lineStyle = _asMap(context.model.raw['lineStyle']);
    final baseWidth = _asDouble(lineStyle?['width']) ?? defaultLineWidth;
    final width = graphicTarget && config != null
        ? config.lineWidthAt(baseWidth, progress)
        : baseWidth;
    final dashPattern = _dashPattern(lineStyle?['type'], width);
    // ECharts `LineView`: an explicit `lineStyle.color` wins over the piecewise visualMap,
    // the polyline is one single-color path (outOfRange segments too); area still draws by piecewise color / transparency.
    final explicitLineColor = parseColor(lineStyle?['color']);
    if (piecewise != null && explicitLineColor == null) {
      for (final entry in _buildPiecewiseLinePaths(
        context,
        points,
        indexSegments,
        segmentColor,
        fallbackColor: color,
      )) {
        final strokeColor = graphicTarget && config != null
            ? config.lineColorAt(entry.color, progress)
            : entry.color;
        dataGroup.add(
          PathElement(
            id: seriesId(context.seriesIndex),
            path: entry.path,
            strokeWidth: width,
            dashPattern: dashPattern,
            stroke: Paint()
              ..color = strokeColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = width
              ..strokeJoin = StrokeJoin.round
              ..strokeCap = StrokeCap.round,
          )..opacity = lineElementOpacity,
        );
      }
    } else {
      // ECharts `LineView`: with an explicit `lineStyle.color`, it wins over the visualMap gradient;
      // the gradient only covers paths "without an explicit line color".
      final useGradient = gradient != null &&
          gradient.hasGradient &&
          parseColor(lineStyle?['color']) == null &&
          !(graphicTarget && config != null);
      final pathColor = graphicTarget && config != null
          ? config.lineColorAt(color, progress)
          : color;
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      if (useGradient) {
        stroke.shader = gradient.shader;
      } else {
        stroke.color = pathColor;
      }
      dataGroup.add(
        PathElement(
          id: seriesId(context.seriesIndex),
          path: _buildLinePath(context, lineSegments),
          strokeWidth: width,
          dashPattern: dashPattern,
          stroke: stroke,
        )..opacity = lineElementOpacity,
      );
    }

    // ECharts symbols draw in an unclipped symbolGroup: when the first/last point lands on the plot area boundary,
    // the whole symbol stays visible. Putting it in dataGroup would clip it into a half circle with clipRect.
    group.add(_buildSymbols(
      context,
      points,
      color,
      itemColor: itemColorAt,
    ));
    _addLabels(
      group,
      context,
      points,
      color: color,
      symbolFill: (index) => _symbolFillForLabel(
        context,
        color,
        mappedColor: itemColorAt?.call(index),
      ),
    );
    final endLabel = _asMap(context.model.raw['endLabel']);
    if (endLabel != null && endLabel['show'] != false) {
      final element = _buildEndLabel(context, points, color, endLabel);
      if (element != null) group.add(element);
    }
    final marks = MarkBuilder.buildSeriesMarks(
      context: context,
      coord: coord,
      color: color,
    );
    if (marks != null) {
      // markLine / markPoint have no item id; hit testing goes to the underlying primitive; blur follows the series.
      marks.hitTestEnabled = false;
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          marks,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(marks);
    }
    return group;
  }

  /// Series end label (ECharts `line.endLabel`).
  ///
  /// Only cartesian coordinates are implemented: take the last valid point, offset right by `distance` (default 8),
  /// text supports `{a}` series name / `{b}` data name / `{c}` value. The label draws on the unclipped
  /// `group`, so plotRect does not clip it.
  static TextElement? _buildEndLabel(
    SeriesContext context,
    List<Offset?> points,
    Color color,
    Map<String, dynamic> endLabel,
  ) {
    var lastIndex = -1;
    for (var i = points.length - 1; i >= 0; i--) {
      if (points[i] != null) {
        lastIndex = i;
        break;
      }
    }
    if (lastIndex < 0) return null;
    final anchor = points[lastIndex]!;
    final formatter = endLabel['formatter'];
    final value = SeriesLabel.labelValueAt(context, lastIndex);
    final dataName = SeriesLabel.nameAt(context, lastIndex) ?? '';
    if (formatter is Function) {
      debugWarn(
        'line endLabel.formatter callback is not supported; endLabel skipped.',
        key: 'line.endLabel.function',
      );
      return null;
    }
    final valueText = value == null ? '' : SeriesLabel.formatValue(value);
    var text =
        formatter is String && formatter.isNotEmpty ? formatter : valueText;
    text = text
        .replaceAll('{a}', context.model.name ?? '')
        .replaceAll('{b}', dataName)
        .replaceAll('{c}', valueText);
    if (text.isEmpty) return null;

    final base = context.resolved.textStyle;
    final fontSize = _asDouble(endLabel['fontSize']);
    final weight = _fontWeight(endLabel['fontWeight']);
    final rawColor = endLabel['color'];
    final style = base.copyWith(
      color:
          rawColor == 'inherit' ? color : (parseColor(rawColor) ?? base.color),
      fontSize: fontSize ?? base.fontSize,
      fontWeight: weight ?? base.fontWeight,
      fontStyle: _fontStyle(endLabel['fontStyle']) ?? base.fontStyle,
      fontFamily: endLabel['fontFamily'] is String
          ? endLabel['fontFamily'] as String
          : base.fontFamily,
    );
    final distance = _asDouble(endLabel['distance']) ?? 8;
    return SeriesLabel.build(
      text: text,
      anchor: anchor,
      position: 'right',
      gap: distance,
      style: style,
      measurer: context.measurer,
    );
  }

  static FontWeight? _fontWeight(Object? value) {
    if (value is num) {
      if (value >= 900) return FontWeight.w900;
      if (value >= 800) return FontWeight.w800;
      if (value >= 700) return FontWeight.w700;
      if (value >= 600) return FontWeight.w600;
      if (value >= 500) return FontWeight.w500;
      if (value >= 400) return FontWeight.w400;
      if (value >= 300) return FontWeight.w300;
      if (value >= 200) return FontWeight.w200;
      return FontWeight.w100;
    }
    if (value is String) {
      switch (value.toLowerCase()) {
        case 'bold':
          return FontWeight.bold;
        case 'bolder':
          return FontWeight.w900;
        case 'lighter':
          return FontWeight.w300;
        case 'normal':
          return FontWeight.normal;
      }
      final numeric = int.tryParse(value);
      if (numeric != null) return _fontWeight(numeric);
    }
    return null;
  }

  static FontStyle? _fontStyle(Object? value) {
    if (value == 'italic') return FontStyle.italic;
    if (value == 'normal') return FontStyle.normal;
    return null;
  }

  /// Polar polyline (SP6-B3).
  ///
  /// Only straight polylines are supported: ECharts `LineView` itself explicitly does not support polar `step`;
  /// this implementation's `smooth` tangents are a cartesian algorithm assuming monotonic x, which would produce wrong
  /// curves on polar coordinates, so both `smooth` / `step` degrade to straight lines with a debug log.
  /// Area fills to the inner circle (or the `stackBase` preceding cumulative line).
  GroupElement _buildPolar(SeriesContext context, PolarCoord polar) {
    final group = GroupElement();
    if (PiecewiseVisualMap.fromOption(
          context.option?['visualMap'],
          seriesIndex: context.seriesIndex,
          series: context.option?['series'],
        ) !=
        null) {
      debugWarn(
        'line piecewise visualMap is not implemented on polar; the line and '
        'area keep the series color.',
        key: 'line.polarPiecewise',
      );
    }
    if (VisualMap.fromOption(
          context.option?['visualMap'],
          seriesIndex: context.seriesIndex,
          series: context.option?['series'],
        ) !=
        null) {
      debugWarn(
        'line continuous visualMap is not implemented on polar; the line, '
        'area and symbols keep the series color.',
        key: 'line.polarVisualMap',
      );
    }
    if (_smoothFactor(context.model.raw['smooth']) > 0 ||
        _stepMode(context.model.raw['step']) != null) {
      debugWarn(
        'line smooth / step are not supported on polar; the line is drawn as '
        'straight segments.',
        key: 'line.polarSmoothStep',
      );
    }
    final raw = context.model.raw;
    if (raw.containsKey('markPoint') ||
        raw.containsKey('markLine') ||
        raw.containsKey('markArea')) {
      debugWarn(
        'markPoint / markLine / markArea are not implemented on polar lines; '
        'the marks were skipped.',
        key: 'line.polarMarks',
      );
    }

    final color = _resolveColor(context);
    final reader = PolarDataReader(
      context,
      polarAxisRoleOf(polar),
      coord: polar,
    );
    final points = _polarPoints(reader, polar);
    if (points.isEmpty) return group;
    final polarValues = <num?>[
      for (var i = 0; i < reader.length; i++) reader.valueAt(i),
    ];
    final connectNulls = context.model.raw['connectNulls'] == true;
    final indexSegments = connectNulls
        ? <List<int>>[
            <int>[
              for (var i = 0; i < points.length; i++)
                if (points[i] != null) i,
            ],
          ].where((segment) => segment.isNotEmpty).toList()
        : _splitIndicesByGap(points);
    final segments = <List<Offset>>[
      for (final indices in indexSegments)
        <Offset>[for (final i in indices) points[i]!],
    ];
    if (segments.isEmpty) return group;

    _registerPoints(context, points, color, values: polarValues);

    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final graphicTarget = emphasis?.target?.seriesIndex == context.seriesIndex;
    final pathState = context.emphasisStateFor(null);
    final elementOpacity = pathState == EmphasisState.blur && config != null
        ? config.blurOpacityAt(1, progress)
        : 1.0;
    final lineElementOpacity = pathState == EmphasisState.blur && config != null
        ? config.blurOpacityAt(1, progress)
        : (graphicTarget && config != null
            ? config.lineOpacityAt(1, progress)
            : 1.0);

    final areaStyle = _asMap(context.model.raw['areaStyle']);
    if (areaStyle != null) {
      final areaPath = _buildPolarAreaPath(
        polar,
        reader,
        points,
        indexSegments,
      );
      if (!areaPath.getBounds().isEmpty) {
        group.add(
          PathElement(
            id: seriesId(context.seriesIndex),
            path: areaPath,
            fill: _resolveAreaPaint(
              areaStyle,
              color,
              areaPath.getBounds(),
              config: graphicTarget ? config : null,
              progress: progress,
            ),
          )..opacity = elementOpacity,
        );
      }
    }

    final lineStyle = _asMap(context.model.raw['lineStyle']);
    final baseWidth = _asDouble(lineStyle?['width']) ?? defaultLineWidth;
    final width = graphicTarget && config != null
        ? config.lineWidthAt(baseWidth, progress)
        : baseWidth;
    final dashPattern = _dashPattern(lineStyle?['type'], width);
    final pathColor = graphicTarget && config != null
        ? config.lineColorAt(color, progress)
        : color;
    final linePath = Path();
    for (final segment in segments) {
      _appendStraight(linePath, segment);
    }
    group.add(
      PathElement(
        id: seriesId(context.seriesIndex),
        path: linePath,
        strokeWidth: width,
        dashPattern: dashPattern,
        stroke: Paint()
          ..color = pathColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      )..opacity = lineElementOpacity,
    );

    group.add(_buildSymbols(context, points, color));
    _addLabels(
      group,
      context,
      points,
      values: polarValues,
      color: color,
      symbolFill: (index) => _symbolFillForLabel(context, color),
    );
    return group;
  }

  /// Each dataIndex's pixel point in polar coordinates; missing / out-of-ring / out-of-arc points are `null`.
  List<Offset?> _polarPoints(PolarDataReader reader, PolarCoord polar) {
    final points = <Offset?>[];
    for (var i = 0; i < reader.length; i++) {
      final data = reader.at(i);
      if (data == null) {
        points.add(null);
        continue;
      }
      final point = polar.toPixel(data.angle, data.radius);
      if (!point.dx.isFinite ||
          !point.dy.isFinite ||
          !polar.containsPoint(point)) {
        points.add(null);
        continue;
      }
      points.add(point);
    }
    return points;
  }

  /// Polar area: the current line + inner circle (or stack baseline) closed.
  Path _buildPolarAreaPath(
    PolarCoord polar,
    PolarDataReader reader,
    List<Offset?> points,
    List<List<int>> indexSegments,
  ) {
    final path = Path();
    for (final indices in indexSegments) {
      final current = <Offset>[for (final i in indices) points[i]!];
      _appendStraight(path, current);
      final bases = <Offset>[
        for (final i in indices) _polarBasePoint(polar, reader, i),
      ];
      final last = bases.last;
      path.lineTo(last.dx, last.dy);
      _appendStraight(
        path,
        bases.reversed.toList(growable: false),
        moveToStart: false,
      );
      path.close();
    }
    return path;
  }

  /// Area baseline: with a preceding stack value, take the cumulative radius at the same angle, otherwise the inner circle.
  Offset _polarBasePoint(
    PolarCoord polar,
    PolarDataReader reader,
    int index,
  ) {
    final data = reader.at(index);
    if (data == null) return Offset(polar.center.dx, polar.center.dy);
    final base = reader.stackBaseAt(index);
    if (base == null) {
      // On the inner circle, at the same angle as the data point; with an inverse radius, the lower bound maps to the outer circle, so take the upper bound.
      final innerValue =
          polar.radiusInverse ? polar.radiusScale.max : polar.radiusScale.min;
      return polar.toPixel(data.angle, innerValue);
    }
    return polar.toPixel(data.angle, base);
  }

  /// Data labels: only drawn with an explicit `label.show: true`, anchored at polyline vertices.
  ///
  /// ECharts line labels attach to symbols: with `showSymbol: false` or `symbol: 'none'`, SymbolDraw creates no primitive, so there is no label text to attach to;
  /// therefore this reuses the same check as [_buildSymbols] and skips all labels outright.
  ///
  /// [color] is the series line color: used as the label color when `label.color: 'inherit'` (ECharts attached semantics); inside auto-contrast takes [symbolFill] (the symbol fill color) instead,
  /// because line labels attach to symbols rather than to the polyline path.
  static void _addLabels(
    GroupElement group,
    SeriesContext context,
    List<Offset?> points, {
    required Color color,
    Color? Function(int index)? symbolFill,
    List<num?>? values,
  }) {
    if (!_showsSymbols(context)) return;
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      if (point == null) continue;
      final value = values != null && i < values.length ? values[i] : null;
      final label = SeriesLabel.buildForDataPoint(
        context: context,
        dataIndex: i,
        anchor: point,
        value: value,
        hostColor: color,
        contrastHostColor: symbolFill?.call(i) ?? color,
      );
      if (label == null) continue;
      if (context.emphasisStateFor(i) == EmphasisState.blur) {
        final emphasis = context.emphasis;
        label.opacity =
            emphasis == null ? 1 : emphasis.config.blurOpacityAt(1, emphasis.t);
      }
      // Data labels belong to data items: hover labels also stay emphasized and produce a tooltip.
      label.id = seriesItemId(context.seriesIndex, i);
      group.add(label);
    }
  }

  /// Each dataIndex's pixel point; `null` at breakpoints (same length as data).
  List<Offset?> _points(SeriesContext context, CartesainCoord coord) {
    final model = context.model;
    final categoryX = coord.xAxis.type == AxisType.category;
    // ECharts `createSeriesData`: on a category axis the value is always dataIndex, and a scalar lands on the other
    // value axis (`LINE-15`'s x value axis + y category axis). Horizontal polylines read component 0,
    // symmetric with vertical polylines reading the main value (component 1).
    final horizontal = _isHorizontal(coord);
    final timeX = coord.xAxis.type == AxisType.time;
    final values = horizontal ? model.componentValues(0) : model.numericValues;
    final xValues =
        timeX ? model.timeValues(useUTC: coord.xAxis.useUTC) : model.xValues;
    final yLabels = coord.yAxis.data ?? const <Object?>[];
    final base = context.stackBase;

    final points = <Offset?>[];
    for (var i = 0; i < values.length; i++) {
      final raw = values[i];
      if (raw == null) {
        points.add(null);
        continue;
      }
      final stacked = i < base.length && base[i] != null ? raw + base[i]! : raw;
      if (categoryX) {
        points.add(coord.toPixelByIndex(i, stacked));
      } else if (horizontal) {
        final categoryIndex = SeriesModel.categoryIndexIn(
              model.data[i],
              component: 1,
              labels: yLabels,
            ) ??
            i;
        points.add(coord.toPixel(stacked, categoryIndex));
      } else {
        final x = xValues[i];
        if (x == null) {
          points.add(null);
          continue;
        }
        points.add(coord.toPixel(x, stacked));
      }
    }
    return points;
  }

  /// Horizontal polyline: x value axis + y category axis (the other half of ECharts' default value-taking rule).
  static bool _isHorizontal(CartesainCoord coord) =>
      coord.xAxis.type != AxisType.category &&
      coord.yAxis.type == AxisType.category;

  /// Splits the point list into contiguous index segments by breakpoints; single-point segments are kept (only the symbol is visible).
  static List<List<int>> _splitIndicesByGap(List<Offset?> points) {
    final segments = <List<int>>[];
    var current = <int>[];
    for (var i = 0; i < points.length; i++) {
      if (points[i] == null) {
        if (current.isNotEmpty) segments.add(current);
        current = <int>[];
      } else {
        current.add(i);
      }
    }
    if (current.isNotEmpty) segments.add(current);
    return segments;
  }

  /// Stacked area baseline points: the previous layer's cumulative values; without stacking / preceding values, fall back to the axis baseline.
  List<Offset> _basePoints(
    SeriesContext context,
    CartesainCoord coord,
    int count,
    Map<String, dynamic> areaStyle,
  ) {
    final model = context.model;
    final categoryX = coord.xAxis.type == AxisType.category;
    final horizontal = _isHorizontal(coord);
    final timeX = coord.xAxis.type == AxisType.time;
    final xValues =
        timeX ? model.timeValues(useUTC: coord.xAxis.useUTC) : model.xValues;
    final yLabels = coord.yAxis.data ?? const <Object?>[];
    final base = context.stackBase;
    final baselineY = _baselineY(context, coord, areaStyle);
    final baselineX = _baselineX(coord, areaStyle);
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      if (horizontal) {
        final categoryIndex = SeriesModel.categoryIndexIn(
              model.data[i],
              component: 1,
              labels: yLabels,
            ) ??
            i;
        points.add(
          Offset(
            i < base.length && base[i] != null
                ? coord.xToPixel(base[i]!)
                : baselineX,
            coord.yToPixel(categoryIndex),
          ),
        );
        continue;
      }
      if (categoryX) {
        points.add(
          i < base.length && base[i] != null
              ? coord.toPixelByIndex(i, base[i]!)
              : Offset(coord.xToPixel(i), baselineY),
        );
        continue;
      }
      final value = i < xValues.length ? xValues[i] : null;
      final x = value == null ? 0.0 : coord.xToPixel(value);
      points.add(
        i < base.length && base[i] != null
            ? Offset(x, coord.yToPixel(base[i]!))
            : Offset(x, baselineY),
      );
    }
    return points;
  }

  /// Polyline path: one sub-path per segment, smooth / step / straight.
  Path _buildLinePath(
    SeriesContext context,
    List<List<Offset>> segments,
  ) {
    final smooth = _smoothFactor(context.model.raw['smooth']);
    final step = _stepMode(context.model.raw['step']);
    final path = Path();
    for (final segment in segments) {
      if (smooth > 0) {
        _appendSmooth(path, segment, smooth: smooth);
      } else if (step != null) {
        _appendStep(path, segment, step);
      } else {
        _appendStraight(path, segment);
      }
    }
    return path;
  }

  /// Parses `series.sampling`: sample only when it is `lttb` / `average` and conflicts with no other geometry feature,
  /// returning `null` for full drawing.
  ///
  /// Conflicts: stacking (the baseline depends on the preceding cumulative line), piecewise visualMap (per-segment coloring),
  /// `smooth` / `step` (shape is decided by neighboring points, sampling would change the curve). `max` / `min` /
  /// `sum` and unknown values explicitly degrade with one log.
  static PointSamplingMode? _samplingMode(
    SeriesContext context, {
    required bool hasPiecewise,
  }) {
    final raw = context.model.raw;
    final value = raw['sampling'];
    if (value == null) return null;
    final PointSamplingMode? mode;
    switch (value) {
      case 'lttb':
        mode = PointSamplingMode.lttb;
      case 'average':
        mode = PointSamplingMode.average;
      default:
        mode = null;
    }
    if (mode == null) {
      debugWarn(
        'line sampling "$value" is not implemented (only lttb / average); '
        'the line keeps all points.',
        key: 'line.samplingUnsupported',
      );
      return null;
    }
    if (raw['stack'] != null ||
        hasPiecewise ||
        _smoothFactor(raw['smooth']) > 0 ||
        _stepMode(raw['step']) != null) {
      return null;
    }
    return mode;
  }

  /// Sampling target point count: at most 2 points per logical pixel (ECharts `sampling`'s pixel-level target).
  static int _samplingTargetCount(CartesainCoord coord) =>
      math.max(2, (coord.plotRect.width * 2).round());

  /// Single-segment sampling; when the point count does not exceed the target, return the original wrapped (keeping the `sourceIndex` semantics).
  static List<SampledPoint> _sampleSegment(
    List<Offset> segment,
    Object? sampling,
    PointSamplingMode mode,
    int targetCount,
  ) {
    if (!LargeDataPolicy.shouldSamplePoints(
      sampling is String ? sampling : null,
      segment.length,
      targetCount: targetCount,
    )) {
      return <SampledPoint>[
        for (var i = 0; i < segment.length; i++) SampledPoint(segment[i], i),
      ];
    }
    return samplePoints(segment, mode: mode, targetCount: targetCount);
  }

  /// Area path: the current line + the previous stacked line (or axis baseline) closed, each segment closed separately.
  ///
  /// ECharts stacked area fills to `stackedOnPoints` (the previous layer's cumulative line), not to the axis baseline;
  /// only the first layer / non-stacked series fall back to [baselineY].
  ///
  /// When [sampledSegments] is non-empty (the polyline was sampled), the current line uses the sampled coordinates, while the baseline still takes the original baseline's y / x by `indices[sourceIndex]`, keeping the upper edge exactly coincident with the polyline.
  Path _buildAreaPath(
    SeriesContext context,
    List<Offset?> points,
    List<Offset> basePoints,
    List<List<int>> indexSegments,
    Map<String, dynamic> areaStyle, {
    List<List<SampledPoint>>? sampledSegments,
  }) {
    final smooth = _smoothFactor(context.model.raw['smooth']);
    final step = _stepMode(context.model.raw['step']);
    final path = Path();
    for (var s = 0; s < indexSegments.length; s++) {
      final indices = indexSegments[s];
      final sampled = sampledSegments?[s];
      final current = sampled != null
          ? <Offset>[for (final point in sampled) point.point]
          : <Offset>[for (final i in indices) points[i]!];
      final base = sampled != null
          ? <Offset>[
              for (final point in sampled)
                basePoints[indices[point.sourceIndex]],
            ]
          : <Offset>[for (final i in indices) basePoints[i]];
      _appendSegment(path, current, smooth: smooth, step: step);
      final last = base.last;
      path.lineTo(last.dx, last.dy);
      _appendSegment(
        path,
        base.reversed.toList(),
        smooth: smooth,
        step: step,
        moveToStart: false,
      );
      path.close();
    }
    return path;
  }

  /// Appends one polyline segment; with [moveToStart] false, continue from the current path end (used for the area return trip).
  ///
  /// [smooth] is ECharts `smooth`'s 0..1 factor (0 = straight line, true = 0.5).
  static void _appendSegment(
    Path path,
    List<Offset> segment, {
    required double smooth,
    required String? step,
    bool moveToStart = true,
  }) {
    if (segment.isEmpty) return;
    if (smooth > 0) {
      _appendSmooth(path, segment, smooth: smooth, moveToStart: moveToStart);
    } else if (step != null) {
      _appendStep(path, segment, step, moveToStart: moveToStart);
    } else {
      _appendStraight(path, segment, moveToStart: moveToStart);
    }
  }

  /// Segmented polyline path: one independent path per adjacent point pair + that segment's color.
  ///
  /// `smooth` / `step` use the same tangent / turn algorithm as the whole path, so segmented coloring
  /// does not change the curve shape. `segmentColor` returning `null` means that segment falls
  /// in visualMap's piecewise gap (ECharts' outOfRange is transparent), so the whole segment is skipped.
  static List<({Path path, Color color})> _buildPiecewiseLinePaths(
    SeriesContext context,
    List<Offset?> points,
    List<List<int>> indexSegments,
    Color? Function(int from, int to) segmentColor, {
    required Color fallbackColor,
  }) {
    final smooth = _smoothFactor(context.model.raw['smooth']);
    final step = _stepMode(context.model.raw['step']);
    final result = <({Path path, Color color})>[];
    for (final indices in indexSegments) {
      if (indices.length < 2) continue;
      final pts = <Offset>[for (final i in indices) points[i]!];
      final controls = smooth > 0 ? _smoothControlPoints(pts, smooth) : null;
      Path? current;
      Color? currentColor;

      void flush() {
        if (current != null && currentColor != null) {
          result.add((path: current!, color: currentColor!));
        }
        current = null;
        currentColor = null;
      }

      for (var k = 1; k < pts.length; k++) {
        // visualMap's outOfRange segments still draw the polyline, just without filling the area; ECharts' 
        // line segments keep the series color — the whole segment must not be dropped.
        final color = segmentColor(indices[k - 1], indices[k]) ?? fallbackColor;
        final from = pts[k - 1];
        final to = pts[k];
        if (current == null || color != currentColor) {
          flush();
          current = Path()..moveTo(from.dx, from.dy);
          currentColor = color;
        }
        if (smooth > 0) {
          _appendSmoothCubic(
            current!,
            from,
            to,
            controls!.outgoing[k - 1],
            controls.incoming[k],
          );
        } else if (step != null) {
          _appendStepPair(current!, from, to, step);
        } else {
          current!.lineTo(to.dx, to.dy);
        }
      }
      flush();
    }
    return result;
  }

  /// Segmented area path: one closed quadrilateral per adjacent point pair, upper edge following the polyline shape.
  static List<({Path path, Color color})> _buildPiecewiseAreaPaths(
    SeriesContext context,
    List<Offset?> points,
    List<Offset> basePoints,
    List<List<int>> indexSegments,
    Color? Function(int from, int to) segmentColor,
  ) {
    final smooth = _smoothFactor(context.model.raw['smooth']);
    final step = _stepMode(context.model.raw['step']);
    final result = <({Path path, Color color})>[];
    for (final indices in indexSegments) {
      if (indices.length < 2) continue;
      final pts = <Offset>[for (final i in indices) points[i]!];
      final bases = <Offset>[for (final i in indices) basePoints[i]];
      final controls = smooth > 0 ? _smoothControlPoints(pts, smooth) : null;
      for (var k = 1; k < pts.length; k++) {
        final color = segmentColor(indices[k - 1], indices[k]);
        if (color == null) continue;
        final from = pts[k - 1];
        final to = pts[k];
        final baseFrom = bases[k - 1];
        final baseTo = bases[k];
        final path = Path()..moveTo(from.dx, from.dy);
        if (smooth > 0) {
          _appendSmoothCubic(
            path,
            from,
            to,
            controls!.outgoing[k - 1],
            controls.incoming[k],
          );
        } else if (step != null) {
          _appendStepPair(path, from, to, step);
        } else {
          path.lineTo(to.dx, to.dy);
        }
        path
          ..lineTo(baseTo.dx, baseTo.dy)
          ..lineTo(baseFrom.dx, baseFrom.dy)
          ..close();
        result.add((path: path, color: color));
      }
    }
    return result;
  }

  /// Continuous visualMap gradient area fill: shares the same stop set as the polyline, only multiplying
  /// `areaStyle.opacity` (default 0.7) into each stop's alpha.
  ///
  /// ECharts `LineView`'s polygon `useStyle` overlays `fill: visualColor` with `opacity: 0.7`; Flutter's [Paint] has no whole-paint opacity, so bake it per stop here — visually equivalent.
  static Paint _gradientAreaPaint(
    LineVisualGradient gradient,
    Map<String, dynamic> areaStyle,
  ) {
    final opacity = (_asDouble(areaStyle['opacity']) ?? defaultAreaOpacity)
        .clamp(0.0, 1.0)
        .toDouble();
    final colors = <Color>[
      for (final color in gradient.colors)
        color.withOpacity(color.opacity * opacity),
    ];
    return Paint()
      ..shader = Gradient.linear(
        gradient.start,
        gradient.end,
        colors,
        gradient.stops,
      )
      ..style = PaintingStyle.fill;
  }

  /// Segmented area fill: an explicit `areaStyle.opacity` wins, default 0.7.
  static Paint _pieceAreaPaint(
    Color color,
    Map<String, dynamic> areaStyle, {
    EmphasisConfig? config,
    double progress = 1,
  }) {
    final baseOpacity = _asDouble(areaStyle['opacity']) ?? defaultAreaOpacity;
    final targetColor =
        config == null ? color : config.areaColorAt(color, progress);
    final targetOpacity = config == null
        ? baseOpacity
        : config.areaOpacityAt(baseOpacity, progress);
    return Paint()
      ..color = targetColor.withOpacity(targetColor.opacity * targetOpacity)
      ..style = PaintingStyle.fill;
  }

  /// A data item's value on the piecewise visualMap mapping dimension.
  ///
  /// `dimension: 0` is x (a category axis takes the index), anything else (default / 1) is the main value y.
  /// Configs outside these two dimensions are explicitly skipped (with a log) instead of guessing a dimension.
  static double? _pieceValueAt(
    SeriesContext context,
    CartesainCoord coord,
    PiecewiseVisualMap map,
    int index,
  ) {
    final dimension = map.dimension;
    if (dimension != null && dimension != 0 && dimension != 1) {
      debugWarn(
        'line visualMap.dimension $dimension is not supported '
        '(only 0 = x / 1 = y); piecewise color skipped.',
        key: 'line.visualDimension',
      );
      return null;
    }
    // A horizontal polyline's value axis is on x: whether dimension is written 0 or 1, the x component is taken.
    if (_isHorizontal(coord)) {
      final components = context.model.componentValues(0);
      return index >= 0 && index < components.length
          ? components[index]?.toDouble()
          : null;
    }
    final values = context.model.numericValues;
    if (dimension == 0) {
      if (coord.xAxis.type == AxisType.category) return index.toDouble();
      final xValues = coord.xAxis.type == AxisType.time
          ? context.model.timeValues(useUTC: coord.xAxis.useUTC)
          : context.model.xValues;
      final value = index < xValues.length ? xValues[index] : null;
      return value?.toDouble();
    }
    if (index < 0 || index >= values.length) return null;
    return values[index]?.toDouble();
  }

  static Color? _pieceColorAt(
    SeriesContext context,
    CartesainCoord coord,
    PiecewiseVisualMap map,
    int index,
    Color seriesColor,
  ) {
    final value = _pieceValueAt(context, coord, map, index);
    if (value == null || map.pieceAt(value) == null) return null;
    final mapped = map.colorAt(value) ?? map.inRangeColorAt(value);
    if (mapped != null) return mapped;
    debugWarn(
      'line piecewise piece has no color and inRange.color is empty; '
      'symbol falls back to the series color.',
      key: 'line.pieceNoColor',
    );
    return seriesColor;
  }

  /// Segment colors take the **midpoint** of the two endpoints' dimension values: when a category axis boundary falls on an integer index, this matches
  /// ECharts' hard-edged gradient exactly (the 5→6 segment takes the earlier segment's color, the 6→7 segment the new segment's color).
  static Color? _pieceSegmentColor(
    SeriesContext context,
    CartesainCoord coord,
    PiecewiseVisualMap map,
    int from,
    int to,
    Color seriesColor,
  ) {
    final dimension = map.dimension;
    if (dimension != null && dimension != 0 && dimension != 1) {
      return null;
    }
    double? a;
    double? b;
    if (dimension == 0) {
      if (coord.xAxis.type == AxisType.category) {
        a = from.toDouble();
        b = to.toDouble();
      } else {
        final xValues = context.model.xValues;
        if (from >= xValues.length || to >= xValues.length) return null;
        a = xValues[from].toDouble();
        b = xValues[to].toDouble();
      }
    } else {
      final values = context.model.numericValues;
      if (from >= values.length || to >= values.length) return null;
      a = values[from]?.toDouble();
      b = values[to]?.toDouble();
    }
    if (a == null || b == null) return null;
    final key = (a + b) / 2;
    if (map.pieceAt(key) == null) return null;
    final mapped = map.colorAt(key) ?? map.inRangeColorAt(key);
    if (mapped != null) return mapped;
    debugWarn(
      'line piecewise piece has no color and inRange.color is empty; '
      'segment falls back to the series color.',
      key: 'line.pieceNoColor',
    );
    return seriesColor;
  }

  /// The symbol fill color for label inside contrast (same rule as [_buildSymbols]):
  ///
  /// - `emptyCircle` (light default): white fill, `itemStyle.color` only changes the stroke,
  ///   so inside labels contrast to `#333`;
  /// - solid symbols (`circle` / dark theme default, etc.): data item mapped color > explicit
  ///   `itemStyle.color` > series line color.
  static Color _symbolFillForLabel(
    SeriesContext context,
    Color lineColor, {
    Color? mappedColor,
  }) {
    final raw = context.model.raw;
    final symbol = raw['symbol'];
    final dark = context.theme.backgroundColor.computeLuminance() < 0.5;
    final effectiveSymbol =
        symbol is String ? symbol : (dark ? 'circle' : 'emptyCircle');
    if (effectiveSymbol != 'emptyCircle') {
      return mappedColor ??
          parseColor(_asMap(raw['itemStyle'])?['color']) ??
          lineColor;
    }
    // zrender `SymbolPath.setColor`: an empty brush's fill is fixed white,
    // `itemStyle.color` only lands on the stroke.
    return const Color(0xFFFFFFFF);
  }

  /// Whether ECharts draws line symbols (decides whether attached data labels are visible).
  ///
  /// With `showSymbol: false` / `symbol: 'none'`, SymbolDraw creates no symbol,
  /// and labels attached to symbols disappear with it; other values (including the default) draw per the existing logic.
  static bool _showsSymbols(SeriesContext context) {
    final raw = context.model.raw;
    return raw['showSymbol'] != false && raw['symbol'] != 'none';
  }

  /// Symbol dots: not drawn when `symbol: 'none'` / `showSymbol: false`.
  ///
  /// ECharts 6.1 line default `symbol: 'emptyCircle'`: white (dark theme takes the canvas background color)
  /// fill + series color 1px stroke. `circle` is solid; `rect` / `roundRect` / `triangle`
  /// / `diamond` / `pin` / `arrow` go through [SymbolPath]. `symbolSize` supports numbers and `[w, h]`.
  GroupElement _buildSymbols(
    SeriesContext context,
    List<Offset?> points,
    Color color, {
    Color? Function(int index)? itemColor,
  }) {
    final group = GroupElement();
    final raw = context.model.raw;
    if (!_showsSymbols(context)) return group;
    if (raw['symbolSize'] is Function) {
      // Cartesian series keep the existing behavior (callback does not run → no symbol drawn); polar examples
      // (scatter punch card) control size with a callback, so falling back to the default size is closer to the official effect.
      if (context.polar != null) {
        debugWarn(
          'line symbolSize callback is not supported on polar; using the '
          'default symbol size.',
          key: 'line.symbolSize',
        );
      }
    }
    final callback = raw['symbolSize'] is Function;
    final size = callback
        ? (context.polar == null ? null : const Size.square(defaultSymbolSize))
        : _symbolSize(raw['symbolSize']);
    if (size == null) return group;
    final symbol = raw['symbol'];
    // 6.1 dark theme overrides line.symbol to a solid circle; light default is emptyCircle.
    final dark = context.theme.backgroundColor.computeLuminance() < 0.5;
    final effectiveSymbol =
        symbol is String ? symbol : (dark ? 'circle' : 'emptyCircle');
    final empty = effectiveSymbol == 'emptyCircle';
    final itemStyle = _asMap(raw['itemStyle']);
    final explicitFill = parseColor(itemStyle?['color']);
    final explicitBorder = parseColor(itemStyle?['borderColor']);
    // ECharts `SymbolPath.setColor`: an emptySymbol's stroke is fixed at 2px.
    final borderWidth =
        _asDouble(itemStyle?['borderWidth']) ?? (empty ? 2.0 : 0.0);
    final config = context.emphasis?.config;
    final progress = context.emphasis?.t ?? 0;
    final radius = symbolRadius(size.width, size.height);
    // ECharts `showAllSymbol: 'auto'`: when category axis points are too dense, follow the axis label thinning,
    // no longer drawing a symbol for every point (200-point data like area-rainfall would become a field of dots).
    var symbolStride = 1;
    final showAllSymbol = raw['showAllSymbol'];
    if (showAllSymbol != true) {
      final cartesian = context.cartesian;
      if (cartesian != null && cartesian.xAxis.type == AxisType.category) {
        double? spacing;
        for (var i = 1; i < points.length; i++) {
          final previous = points[i - 1];
          final current = points[i];
          if (previous == null || current == null) continue;
          spacing = (current.dx - previous.dx).abs();
          break;
        }
        if (spacing != null && spacing > 0) {
          // First judge by the symbol's own size whether all can be drawn; only when they do not fit, follow the category axis label thinning.
          if (math.max(size.width, size.height) * 1.5 <= spacing) {
            symbolStride = 1;
          } else {
            var labelWidth = 0.0;
            final labels = cartesian.xAxis.data;
            if (labels != null) {
              final style = context.theme.textStyle.copyWith(fontSize: 12);
              for (var i = 0; i < labels.length && i < 12; i++) {
                final label = labels[i];
                if (label == null) continue;
                final measured = context.measurer.measure(
                  TextSpec(text: '$label', style: style),
                );
                if (measured.width > labelWidth) labelWidth = measured.width;
              }
            }
            final minimum = math.max(
              math.max(size.width, size.height) * 1.5,
              labelWidth * 2 + size.width,
            );
            if (minimum > spacing) symbolStride = (minimum / spacing).ceil();
          }
        }
      }
    }
    for (var i = 0; i < points.length; i++) {
      if (symbolStride > 1 && i % symbolStride != 0) continue;
      final point = points[i];
      if (point == null) continue;
      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final scale = emph == null
          ? 1.0
          : emph.symbolScaleAt(
              radius: radius,
              seriesDefault: true,
              t: progress,
            );
      final drawSize = Size(size.width * scale, size.height * scale);
      // visualMap (piecewise / continuous) overrides itemStyle.color (ECharts visual encoding runs
      // after data item styles); emptyCircle's white fill stays unchanged, the mapped color lands on
      // the stroke. An explicit borderColor still wins over the mapped color (the stroke is not a visualMap target).
      final mappedColor = itemColor?.call(i);
      // zrender `SymbolPath.setColor`: an empty brush's fill is fixed white,
      // itemStyle.color only affects the stroke.
      final fillColor = empty
          ? const Color(0xFFFFFFFF)
          : (mappedColor ?? explicitFill ?? color);
      final borderColor = empty
          ? (mappedColor ?? explicitBorder ?? color)
          : explicitBorder;
      final itemFill =
          emph == null ? fillColor : emph.fillAt(fillColor, progress);
      final itemBorder = emph == null
          ? borderColor
          : (emph.borderColor != null
              ? Color.lerp(borderColor, emph.borderColor!, progress)
              : (empty && borderColor != null
                  ? Color.lerp(borderColor, liftColor(borderColor), progress)
                  : borderColor));
      final itemBorderWidth = emph == null
          ? borderWidth
          : emph.borderWidthAt(borderWidth, progress);
      final fill = Paint()
        ..color = itemFill
        ..style = PaintingStyle.fill;
      final stroke = itemBorder == null
          ? null
          : (Paint()
            ..color = itemBorder
            ..style = PaintingStyle.stroke
            ..strokeWidth = itemBorderWidth);
      final symbolType = empty ? 'circle' : effectiveSymbol;
      final symbolPath = SymbolPath.build(
        symbolType,
        center: point,
        size: drawSize,
      );
      if (symbolPath.getBounds().isEmpty) continue;
      final element = PathElement(
        id: seriesItemId(context.seriesIndex, i),
        path: symbolPath,
        fill: fill,
        stroke: stroke,
        strokeWidth: itemBorderWidth,
      );
      element.opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(1, progress) ?? 1.0);
      group.add(element);
    }
    return group;
  }

  /// Each non-empty vertex registers one interaction point; `value` keeps the **original value** (stacking does not swap in the cumulative value).
  static void _registerPoints(
    SeriesContext context,
    List<Offset?> points,
    Color color, {
    Color? Function(int index)? itemColor,
    List<num?>? values,
  }) {
    final collector = context.collector;
    if (collector == null) return;
    final model = context.model;
    final fallback = values == null ? model.numericValues : null;
    for (var i = 0; i < points.length; i++) {
      final pixel = points[i];
      final value = values != null && i < values.length
          ? values[i]
          : (fallback != null && i < fallback.length ? fallback[i] : null);
      if (pixel == null || value == null) continue;
      if (!pixel.dx.isFinite || !pixel.dy.isFinite) continue;
      collector.add(SeriesPoint(
        seriesIndex: context.seriesIndex,
        dataIndex: i,
        seriesType: model.type,
        seriesName: model.name ?? '',
        dataName: model.dataNameAt(i),
        value: value,
        pixel: pixel,
        color: itemColor?.call(i) ?? color,
      ));
    }
  }

  /// Area baseline pixels: `origin` defaults to the value axis 0, other axes degrade to the axis lower bound.
  static double _baselineY(
    SeriesContext context,
    CartesainCoord coord,
    Map<String, dynamic> areaStyle,
  ) {
    switch (areaStyle['origin']) {
      case 'start':
        return coord.yToPixel(coord.yScale.min);
      case 'end':
        return coord.yToPixel(coord.yScale.max);
      default:
        if (coord.yAxis.type == AxisType.value) return coord.yToPixel(0);
        return coord.yToPixel(coord.yScale.min);
    }
  }

  /// The horizontal area / stack baseline x: symmetric with [_baselineY], landing on the x value axis.
  static double _baselineX(
    CartesainCoord coord,
    Map<String, dynamic> areaStyle,
  ) {
    switch (areaStyle['origin']) {
      case 'start':
        return coord.xToPixel(coord.xScale.min);
      case 'end':
        return coord.xToPixel(coord.xScale.max);
      default:
        if (coord.xAxis.type == AxisType.value) return coord.xToPixel(0);
        return coord.xToPixel(coord.xScale.min);
    }
  }

  /// Straight line: first point `moveTo` (or `lineTo` to continue) + `lineTo` per point.
  static void _appendStraight(
    Path path,
    List<Offset> segment, {
    bool moveToStart = true,
  }) {
    if (segment.isEmpty) return;
    if (moveToStart) {
      path.moveTo(segment.first.dx, segment.first.dy);
    } else {
      path.lineTo(segment.first.dx, segment.first.dy);
    }
    for (var i = 1; i < segment.length; i++) {
      path.lineTo(segment[i].dx, segment[i].dy);
    }
  }

  /// Steps: `start` vertical then horizontal, `end` horizontal then vertical, `middle` turns in the middle.
  ///
  /// Same as ECharts `LineView.turnPointsIntoStep` (with x as the base axis, `baseIndex = 0`):
  /// `start` turns at the **current** x (vertical first), `end` turns at the **next point's** x
  /// (horizontal first, also the alias of `step: true`). Step lines have only horizontal / vertical segments.
  static void _appendStep(
    Path path,
    List<Offset> segment,
    String step, {
    bool moveToStart = true,
  }) {
    if (segment.isEmpty) return;
    if (moveToStart) {
      path.moveTo(segment.first.dx, segment.first.dy);
    } else {
      path.lineTo(segment.first.dx, segment.first.dy);
    }
    for (var i = 1; i < segment.length; i++) {
      _appendStepPair(path, segment[i - 1], segment[i], step);
    }
  }

  /// Appends one pair of points' step turn (shared by whole / segmented polylines).
  static void _appendStepPair(
    Path path,
    Offset from,
    Offset to,
    String step,
  ) {
    switch (step) {
      case 'start':
        // Vertical first: first drop to the next point's y at this point's x, then walk horizontally to the next point.
        path
          ..lineTo(from.dx, to.dy)
          ..lineTo(to.dx, to.dy);
        break;
      case 'middle':
        final midX = (from.dx + to.dx) / 2;
        path
          ..lineTo(midX, from.dy)
          ..lineTo(midX, to.dy)
          ..lineTo(to.dx, to.dy);
        break;
      // 'end' / unknown values: horizontal first, first walk along the current y to the next point's x, then drop vertically.
      default:
        path
          ..lineTo(to.dx, from.dy)
          ..lineTo(to.dx, to.dy);
    }
  }

  /// Appends one smooth cubic Bézier segment.
  ///
  /// Control points come from [_smoothControlPoints] by ECharts `poly.js#drawSegment`'s
  /// non-monotone algorithm; [smooth] is a 0..1 factor (`smoothMonotone` not yet supported).
  static void _appendSmooth(
    Path path,
    List<Offset> segment, {
    required double smooth,
    bool moveToStart = true,
  }) {
    if (segment.isEmpty) return;
    if (moveToStart) {
      path.moveTo(segment.first.dx, segment.first.dy);
    } else {
      path.lineTo(segment.first.dx, segment.first.dy);
    }
    if (segment.length < 2) return;
    final controls = _smoothControlPoints(segment, smooth);
    for (var i = 0; i < segment.length - 1; i++) {
      _appendSmoothCubic(
        path,
        segment[i],
        segment[i + 1],
        controls.outgoing[i],
        controls.incoming[i + 1],
      );
    }
  }

  /// ECharts `poly.js#drawSegment` (non-monotone) smoothing: per-point in/out control points.
  ///
  /// [smooth] is a 0..1 smoothing factor (`LineView#getSmooth`: a number used as-is, `true` →
  /// 0.5, `false` → 0). The factor directly scales the `next - prev` control-handle length: 0.1's
  /// curve nearly hugs the straight line, 0.9 approaches a whole-segment arc; 0 never enters this function (straight line).
  ///
  /// Unlike monotone cubic, ECharts does not force extremum tangents to 0, but distributes control handles by adjacent segment length ratio, then clamps control points into the "current point ↔ neighbor point" bounding box. The former would flatten
  /// peaks / troughs, looking visibly sharper than upstream.
  static ({List<Offset> incoming, List<Offset> outgoing}) _smoothControlPoints(
    List<Offset> points,
    double smooth,
  ) {
    final n = points.length;
    if (n <= 1) {
      return (
        incoming: <Offset>[for (final p in points) p],
        outgoing: <Offset>[for (final p in points) p],
      );
    }
    final incoming = List<Offset>.filled(n, points.first);
    final outgoing = List<Offset>.filled(n, points.first);
    outgoing[0] = points.first;
    incoming[n - 1] = points.last;
    for (var i = 1; i < n - 1; i++) {
      final previous = points[i - 1];
      final point = points[i];
      final next = points[i + 1];
      final vx = next.dx - previous.dx;
      final vy = next.dy - previous.dy;
      final dx0 = point.dx - previous.dx;
      final dy0 = point.dy - previous.dy;
      final dx1 = next.dx - point.dx;
      final dy1 = next.dy - point.dy;
      final lenPrevious = math.sqrt(dx0 * dx0 + dy0 * dy0);
      final lenNext = math.sqrt(dx1 * dx1 + dy1 * dy1);
      if (lenPrevious + lenNext == 0) {
        incoming[i] = point;
        outgoing[i] = point;
        continue;
      }
      final ratio = lenNext / (lenNext + lenPrevious);
      var cpIn = Offset(
        point.dx - vx * smooth * (1 - ratio),
        point.dy - vy * smooth * (1 - ratio),
      );
      var cpOut = Offset(
        point.dx + vx * smooth * ratio,
        point.dy + vy * smooth * ratio,
      );
      cpOut = Offset(
        math.min(cpOut.dx, math.max(next.dx, point.dx)),
        math.min(cpOut.dy, math.max(next.dy, point.dy)),
      );
      cpOut = Offset(
        math.max(cpOut.dx, math.min(next.dx, point.dx)),
        math.max(cpOut.dy, math.min(next.dy, point.dy)),
      );
      if (lenNext > 0) {
        cpIn = Offset(
          point.dx - (cpOut.dx - point.dx) * lenPrevious / lenNext,
          point.dy - (cpOut.dy - point.dy) * lenPrevious / lenNext,
        );
      }
      cpIn = Offset(
        math.min(cpIn.dx, math.max(previous.dx, point.dx)),
        math.min(cpIn.dy, math.max(previous.dy, point.dy)),
      );
      cpIn = Offset(
        math.max(cpIn.dx, math.min(previous.dx, point.dx)),
        math.max(cpIn.dy, math.min(previous.dy, point.dy)),
      );
      if (lenPrevious > 0) {
        cpOut = Offset(
          point.dx + (point.dx - cpIn.dx) * lenNext / lenPrevious,
          point.dy + (point.dy - cpIn.dy) * lenNext / lenPrevious,
        );
      }
      incoming[i] = cpIn;
      outgoing[i] = cpOut;
    }
    return (incoming: incoming, outgoing: outgoing);
  }

  /// Appends one cubic Bézier segment; control points come from [_smoothControlPoints].
  static void _appendSmoothCubic(
    Path path,
    Offset from,
    Offset to,
    Offset controlFrom,
    Offset controlTo,
  ) {
    path.cubicTo(
      controlFrom.dx,
      controlFrom.dy,
      controlTo.dx,
      controlTo.dy,
      to.dx,
      to.dy,
    );
  }

  /// Series line color: `lineStyle.color > itemStyle.color > series.color > theme palette`.
  static Color _resolveColor(SeriesContext context) {
    final raw = context.model.raw;
    return parseColor(_asMap(raw['lineStyle'])?['color']) ??
        parseColor(_asMap(raw['itemStyle'])?['color']) ??
        parseColor(raw['color']) ??
        context.resolved.colorAt(context.paletteSlot);
  }

  /// Area fill: supports ECharts' `linear` gradient object (`colorStops` + 0..1 coordinates).
  ///
  /// Gradient coordinates are based on the area path's bounding box, same as ECharts / zrender's
  /// `LinearGradient`; unparseable input falls back to a solid color.
  ///
  /// Under the graphic target:
  /// - solid colors are overridden by `emphasis.areaStyle.color` or brightened by `liftColor`;
  /// - gradients brighten stop by stop; an explicit `emphasis.areaStyle.color` degrades to a solid color,
  ///   with no emphasis gradient override supported (see docs).
  static Paint _resolveAreaPaint(
    Map<String, dynamic> areaStyle,
    Color lineColor,
    Rect bounds, {
    EmphasisConfig? config,
    double progress = 1,
  }) {
    final raw = areaStyle['color'];
    final opacity = _asDouble(areaStyle['opacity']);
    final explicit = parseColor(raw);
    final isGradient = raw is Map && raw['colorStops'] is List;
    if (isGradient && config?.areaColor == null) {
      final stops = <double>[];
      final colors = <Color>[];
      // A stop carries its own alpha: with no explicit areaStyle.opacity configured, keep it untouched;
      // only a configured opacity overrides it (same as ECharts' gradient stop rule).
      final targetOpacity = config?.areaOpacity != null
          ? config!.areaOpacityAt(opacity ?? defaultAreaOpacity, progress)
          : (opacity ?? defaultAreaOpacity);
      for (final item in raw['colorStops'] as List) {
        if (item is! Map) continue;
        final offset = _asDouble(item['offset']);
        final stopColor = parseColor(item['color']);
        if (offset == null || stopColor == null) continue;
        stops.add(offset.clamp(0.0, 1.0).toDouble());
        final target = config == null
            ? stopColor
            : config.areaColorAt(stopColor, progress);
        colors.add(
          target.withOpacity(target.opacity * targetOpacity),
        );
      }
      if (colors.length >= 2 && bounds.width > 0 && bounds.height > 0) {
        Offset point(Object? x, Object? y, Offset fallback) => Offset(
              bounds.left +
                  _gradientCoord(x, fallback.dx - bounds.left, bounds.width),
              bounds.top +
                  _gradientCoord(y, fallback.dy - bounds.top, bounds.height),
            );
        final from = point(raw['x'], raw['y'], Offset.zero);
        final to = point(
          raw['x2'],
          raw['y2'],
          Offset(bounds.width, 0),
        );
        return Paint()
          ..shader = Gradient.linear(from, to, colors, stops)
          ..style = PaintingStyle.fill;
      }
    }
    final baseOpacity = opacity ?? defaultAreaOpacity;
    final sourceAlpha = explicit?.opacity ?? lineColor.opacity;
    final baseColor =
        (explicit ?? lineColor).withOpacity(sourceAlpha * baseOpacity);
    final finalColor = config == null
        ? baseColor
        : config.areaColorAt(explicit ?? lineColor, progress).withOpacity(
            sourceAlpha * config.areaOpacityAt(baseOpacity, progress));
    return Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;
  }

  /// Gradient coordinates: numbers as 0..1 ratios, `'50%'` as percentages; missing values use [fallback].
  static double _gradientCoord(Object? value, double fallback, double extent) {
    if (value is num) return value.toDouble() * extent;
    if (value is String) {
      final text = value.trim();
      if (text.endsWith('%')) {
        final pct = double.tryParse(text.substring(0, text.length - 1));
        if (pct != null) return pct / 100 * extent;
      }
      final number = double.tryParse(text);
      if (number != null) return number * extent;
    }
    return fallback;
  }

  /// `symbolSize` normalization: a number → square, `[w, h]` → width and height separately, default 6
  /// (ECharts 6.1 `LineSeries.defaultOption.symbolSize = 6`).
  ///
  /// Returns `null` for undrawable input (non-finite / non-positive / illegal shape).
  static Size? _symbolSize(Object? value) {
    if (value == null) {
      return const Size.square(defaultSymbolSize);
    }
    if (value is num) return _box(value.toDouble(), value.toDouble());
    if (value is String) {
      final number = double.tryParse(value.trim());
      return number == null ? null : _box(number, number);
    }
    if (value is List && value.isNotEmpty) {
      final width = _asDouble(value.first);
      if (width == null) return null;
      final height = value.length > 1 ? _asDouble(value[1]) : width;
      return height == null ? null : _box(width, height);
    }
    return null;
  }

  static Size? _box(double width, double height) {
    if (!width.isFinite || !height.isFinite) return null;
    if (width <= 0 || height <= 0) return null;
    return Size(width, height);
  }

  /// `lineStyle.type` → dash rhythm (zrender `normalizeLineDash` rule).
  static List<double>? _dashPattern(Object? type, double width) {
    if (width <= 0) return null;
    if (type is num) {
      return type > 0 ? <double>[type.toDouble()] : null;
    }
    if (type is List) {
      final values = <double>[
        for (final item in type)
          if (item is num && item.isFinite && item > 0) item.toDouble(),
      ];
      return values.isEmpty ? null : values;
    }
    if (type is! String) return null;
    switch (type) {
      case 'dashed':
        return <double>[4 * width, 2 * width];
      case 'dotted':
        return <double>[width];
      case 'solid':
        return null;
    }
    return null;
  }

  /// `smooth` can be a boolean or a 0..1 smoothing factor.
  ///
  /// ECharts `LineView#getSmooth`: numbers used as-is (0 = polyline), `true` equals
  /// 0.5, `false` / illegal values = 0. Inputs outside 0..1 clamp to the endpoints, so control points never throw the whole
  /// curve outside the data range.
  static double _smoothFactor(Object? value) {
    if (value is bool) return value ? 0.5 : 0;
    if (value is num) {
      if (!value.isFinite) return 0;
      return value.clamp(0.0, 1.0).toDouble();
    }
    return 0;
  }

  /// `step` normalization: `true` equals `end`; illegal values return `null` (straight line).
  static String? _stepMode(Object? value) {
    if (value == true) return 'end';
    if (value is! String) return null;
    switch (value) {
      case 'start':
      case 'middle':
      case 'end':
        return value;
    }
    return null;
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
