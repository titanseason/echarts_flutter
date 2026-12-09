import 'dart:math' as math;
import 'dart:ui'
    show
        Color,
        Gradient,
        Offset,
        Paint,
        PaintingStyle,
        Path,
        PathFillType,
        Rect;

import 'package:flutter/painting.dart' show TextStyle;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../geometry/path_builder.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'series_label.dart';

/// The `chord` series renderer: ring nodes + ribbons connecting nodes.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/chart/chord/chordLayout.ts` (node / edge angle allocation)
/// - `src/chart/chord/ChordPiece.ts` (node sectors, label positions)
/// - `src/chart/chord/ChordEdge.ts` (ribbon path and `lineStyle.color`)
/// - `src/chart/chord/ChordSeries.ts#defaultOption` (default values)
///
/// **Layout invariants**
/// - Non-cartesian coordinate system: center / radius are derived only from [SeriesContext.chartRect], exactly the same rule as pie (`radius` percentage base is `min(width, height) / 2`).
/// - Node angles are allocated by "sum of incoming link values" (ECharts also takes the larger of a node's explicit `value`); `padAngle` takes its place first, and the remaining angles are allocated by value. `minAngle` uses ECharts' sequential angle borrowing: after counting the shortfall, borrow in `data` order starting from the first surplus node, stopping when done, so node spans and `ratio` both depend on data order; every seed node (including zero-value isolated nodes) consumes one `padAngle` during positioning.
/// - Inside each node, sub-arcs are cut in link declaration order; sub-arc width = `ratio * unitAngle * link.value`, matching ECharts' `edgeAccAngle` **angle-borrowing path**. When a node's explicit `value` exceeds the incoming sum, an empty arc segment remains at the node's tail (ECharts does the same).
/// - Angle conventions match pie: `startAngle` is the option angle (default 90° = 12 o'clock), negated internally; with `clockwise: true` (default), the screen runs clockwise.
/// - Illegal center / radius, no valid link, or a ring thickness of 0 returns an empty layout and never produces NaN coordinates.
///
/// **Known deviations** (see `SUPPORT.md`)
/// - Animation, the exact semantics of `emphasis.focus: 'adjacency'`, `labelLayout`, rich labels, edge labels / edge tooltips are unimplemented; `coordinateSystem` only allows `none`.
/// - `borderRadius` approximates zrender's arc rounding with "corner cuts + quadratic Bézier": corner radius and corner order align with zrender (`[inner start, inner end, outer start, outer end]`), but the curve shape is an approximation. Full-circle nodes (360°) draw no rounded corners.
/// - When `radius` parses to an inner radius of 0, ribbons degrade to zero area; this subset skips ribbons and logs a de-dupe debug line (the node ring still draws).
/// - legend `selected` takes effect statically; clicking a chord node legend item does not toggle show/hide (widget legend clicks only toggle whole series, see the same limitation in themeRiver).
class ChordSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const ChordSeriesRenderer();

  /// ECharts `ChordSeries.defaultOption.startAngle` (option angle).
  static const double defaultStartAngle = 90;

  /// ECharts `ChordSeries.defaultOption.padAngle` (degrees).
  static const double defaultPadAngle = 3;

  /// ECharts `ChordSeries.defaultOption.minAngle` (degrees).
  static const double defaultMinAngle = 0;

  /// ECharts `ChordSeries.defaultOption.radius[0]` (`'70%'`).
  static const double defaultInnerRadiusPercent = 70;

  /// ECharts `ChordSeries.defaultOption.radius[1]` (`'80%'`).
  static const double defaultOuterRadiusPercent = 80;

  /// ECharts `ChordSeries.defaultOption.lineStyle.opacity`.
  static const double defaultLinkOpacity = 0.2;

  /// ECharts `ChordSeries.defaultOption.lineStyle.width` (0 = fill only).
  static const double defaultLinkWidth = 0;

  /// ECharts `ChordSeries.defaultOption.label.distance`.
  static const double defaultLabelDistance = 5;

  /// The ribbon Bézier control points' shrink ratio toward the center (ECharts `ChordEdge`'s 0.7).
  static const double ribbonCurveness = 0.7;

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final layout = ChordLayout.compute(context);
    if (layout.isEmpty) return group;

    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final target = emphasis?.target;
    final targetIsThisSeries =
        target != null && target.seriesIndex == context.seriesIndex;
    final targetNode = targetIsThisSeries && target.scope == EmphasisScope.item
        ? target.dataIndex
        : null;
    final adjacency = targetNode != null &&
        (config?.enabled ?? false) &&
        _adjacencyFocus(context.model);
    final seriesBlurred = context.emphasisStateFor(null) == EmphasisState.blur;

    // Draw order matches ECharts' z2: ribbons below, node sectors above, labels on top.
    for (final link in layout.links) {
      if ((link.sourceEndAngle - link.sourceStartAngle).abs() <=
              _epsilonAngle ||
          (link.targetEndAngle - link.targetStartAngle).abs() <=
              _epsilonAngle) {
        continue;
      }
      final incident = targetNode != null &&
          (link.sourceIndex == targetNode || link.targetIndex == targetNode);
      var opacity = link.opacity;
      if (seriesBlurred) {
        opacity = config?.blurOpacityAt(opacity, progress) ?? opacity;
      } else if (adjacency && !incident) {
        opacity = config?.blurOpacityAt(opacity, progress) ?? opacity;
      }
      final fill = Paint()..style = PaintingStyle.fill;
      if (link.isGradient) {
        final sMid = Offset(
          (link.s1.dx + link.s2.dx) / 2,
          (link.s1.dy + link.s2.dy) / 2,
        );
        final tMid = Offset(
          (link.t1.dx + link.t2.dx) / 2,
          (link.t1.dy + link.t2.dy) / 2,
        );
        fill.shader = Gradient.linear(
          sMid,
          tMid,
          <Color>[link.color, link.gradientTarget!],
        );
      } else {
        fill.color = link.color;
      }
      final stroke = link.strokeWidth <= 0
          ? null
          : (Paint()
            ..color = link.gradientTarget ?? link.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = link.strokeWidth);
      group.add(PathElement(
        id: 'series:${context.seriesIndex}:edge:${link.index}',
        path: _ribbonPath(link, layout.center, layout.innerRadius),
        fill: fill,
        stroke: stroke,
        strokeWidth: link.strokeWidth,
      )..opacity = opacity);
    }

    final seriesLabelOption = _asMap(context.model.raw['label']);
    final seriesItemStyle = _asMap(context.model.raw['itemStyle']);
    final outerRadius = layout.outerRadius;
    final innerRadius = layout.innerRadius;

    for (final node in layout.nodes) {
      if (node.spanAngle.abs() <= _epsilonAngle) continue;
      final state = context.emphasisStateFor(node.dataIndex);
      final emph = state == EmphasisState.emphasis ? config : null;
      final item = node.raw;
      final itemMap = _asMap(item);
      final itemStyle = <String, dynamic>{
        ...?seriesItemStyle,
        ...?_asMap(itemMap?['itemStyle']),
      };
      final baseColor = node.color;
      final drawColor = emph?.fillAt(baseColor, progress) ?? baseColor;
      final baseBorderColor = parseColor(itemStyle['borderColor']);
      final baseBorderWidth = _nonNegative(itemStyle['borderWidth']) ?? 0;
      final targetBorderColor = emph?.borderColor ?? baseBorderColor;
      final effectiveBaseWidth = emph?.borderColor != null
          ? math.max(baseBorderWidth, 1.0)
          : baseBorderWidth;
      final strokeWidth = targetBorderColor == null
          ? (baseBorderWidth > 0 ? baseBorderWidth : 0.0)
          : (emph == null
              ? effectiveBaseWidth
              : (config?.borderWidthAt(effectiveBaseWidth, progress) ??
                  effectiveBaseWidth));
      final strokeColor =
          targetBorderColor ?? (baseBorderWidth > 0 ? drawColor : null);
      final stroke = strokeColor == null || strokeWidth <= 0
          ? null
          : (Paint()
            ..color = Color.lerp(
              baseBorderColor ?? drawColor,
              strokeColor,
              progress,
            )!
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth);
      final baseOpacity = _opacity(itemStyle['opacity']) ?? 1;
      final nodeOpacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(baseOpacity, progress) ?? baseOpacity)
          : (emph?.opacityAt(baseOpacity, progress) ?? baseOpacity);

      group.add(PathElement(
        id: seriesItemId(context.seriesIndex, node.dataIndex),
        path: _sectorPath(
          center: layout.center,
          innerRadius: innerRadius,
          outerRadius: outerRadius,
          startAngle: node.startAngle,
          sweepAngle: node.spanAngle,
          cornerRadii: _cornerRadii(itemStyle, outerRadius - innerRadius),
        ),
        fill: Paint()
          ..color = drawColor
          ..style = PaintingStyle.fill,
        stroke: stroke,
        strokeWidth: strokeWidth,
      )..opacity = nodeOpacity);

      _registerPoint(context, node);

      final label = <String, dynamic>{
        ...?seriesLabelOption,
        ...?_asMap(itemMap?['label']),
      };
      if (label['show'] == false) continue;
      final placement = _labelPlacement(label);
      final labelDistance =
          _nonNegative(label['distance']) ?? defaultLabelDistance;
      // Rich labels are outside this subset: log one line, then degrade to plain text (never drawing at the wrong position).
      final rich = _asMap(label['rich']);
      if (rich != null) {
        debugWarn(
          'chord label.rich is not implemented; node labels are rendered as '
          'plain text.',
          key: 'chord.label.rich',
        );
      }
      final plainLabel = <String, dynamic>{
        for (final entry in label.entries)
          if (entry.key != 'rich') entry.key: entry.value,
      };
      final text = _labelText(context, node, plainLabel);
      if (text.isEmpty) continue;
      final style = _labelStyle(context, plainLabel);
      final labelOpacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : 1.0;
      final midRadians = node.midAngle * math.pi / 180;
      final dx = math.cos(midRadians);
      final dy = math.sin(midRadians);
      final Element textElement;
      if (placement == _ChordLabelPlacement.inside) {
        textElement = SeriesLabel.buildWithRich(
          label: plainLabel,
          text: text,
          anchor: layout.center +
              Offset(dx, dy) * ((innerRadius + outerRadius) / 2),
          position: 'center',
          style: style,
          measurer: context.measurer,
          hostColor: node.color,
          fallbackColor: node.color,
          isDark: context.theme.isDark,
        );
      } else {
        final anchor =
            layout.center + Offset(dx, dy) * (outerRadius + labelDistance);
        final side = dx >= 0 ? 'right' : 'left';
        textElement = SeriesLabel.buildWithRich(
          label: plainLabel,
          text: text,
          anchor: anchor,
          position: side,
          style: style,
          measurer: context.measurer,
          hostColor: node.color,
          fallbackColor: node.color,
          isDark: context.theme.isDark,
        );
        SeriesLabel.clampInto(textElement, context.chartRect, margin: 2);
      }
      group.add(textElement
        ..id = seriesItemId(context.seriesIndex, node.dataIndex)
        ..opacity = labelOpacity);
    }
    return group;
  }

  // ---------------------------------------------------------------------------
  // Labels
  // ---------------------------------------------------------------------------

  static String _labelText(
    SeriesContext context,
    ChordNodeLayout node,
    Map<String, dynamic>? label,
  ) {
    final formatter = label?['formatter'];
    if (formatter is String && formatter.isNotEmpty) {
      return SeriesLabel.format(
        formatter,
        seriesName: context.model.name,
        name: node.name,
        value: _displayValue(node.total),
      );
    }
    return node.name;
  }

  static TextStyle _labelStyle(
    SeriesContext context,
    Map<String, dynamic>? label,
  ) {
    // chord attached labels default to the node color (ECharts `inheritColor: style.fill`); fallbackColor is explicitly passed in buildWithRich, and inside keeps the node color instead of an automatic contrast color. An explicit label.color still wins by the unified rule.
    return SeriesLabel.applyLabelStyle(context.resolved.textStyle, label);
  }

  static _ChordLabelPlacement _labelPlacement(Map<String, dynamic>? label) {
    final position = label?['position'];
    if (position is! String) return _ChordLabelPlacement.outside;
    return position.trim().toLowerCase() == 'inside'
        ? _ChordLabelPlacement.inside
        : _ChordLabelPlacement.outside;
  }

  /// `emphasis.focus` defaults to `adjacency` (the ECharts chord default); `self` also keeps adjacent edges. `series` / `none` do not dim adjacent edges.
  static bool _adjacencyFocus(SeriesModel model) {
    final emphasis = _asMap(model.raw['emphasis']);
    final focus = emphasis?['focus'];
    if (focus == null ||
        focus == 'adjacency' ||
        focus == EmphasisConfig.focusSelf) {
      return true;
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // Interaction points
  // ---------------------------------------------------------------------------

  static void _registerPoint(SeriesContext context, ChordNodeLayout node) {
    final collector = context.collector;
    if (collector == null) return;
    if (!node.midPixel.dx.isFinite || !node.midPixel.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: node.dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: node.name,
      value: node.total,
      pixel: node.midPixel,
      color: node.color,
      dimensionTexts: <String>[
        SeriesLabel.formatNumber(_displayValue(node.total)),
        '${node.linkCount}',
      ],
    ));
  }

  // ---------------------------------------------------------------------------
  // Geometry: node sectors
  // ---------------------------------------------------------------------------

  /// Ring sector path; [cornerRadii] order matches zrender:
  /// `[inner start, inner end, outer start, outer end]`.
  static Path _sectorPath({
    required Offset center,
    required double innerRadius,
    required double outerRadius,
    required double startAngle,
    required double sweepAngle,
    required List<double> cornerRadii,
  }) {
    final span = sweepAngle.abs();
    if (span >= 359.999) {
      // Full circle: like pie, use two ellipses + even-odd to cut out the inner hole.
      final path = Path()
        ..addOval(Rect.fromCircle(center: center, radius: outerRadius));
      if (innerRadius > 0 && innerRadius < outerRadius) {
        path.addOval(Rect.fromCircle(center: center, radius: innerRadius));
      }
      path.fillType = PathFillType.evenOdd;
      return path;
    }

    final dir = sweepAngle < 0 ? -1.0 : 1.0;
    final a0 = startAngle;
    final a1 = startAngle + sweepAngle;
    final inner = innerRadius.clamp(0.0, outerRadius).toDouble();
    final outer = outerRadius;
    final thickness = outer - inner;
    final halfThickness = thickness / 2;
    final radii = <double>[
      for (final value in cornerRadii)
        value.isFinite ? value.clamp(0.0, halfThickness).toDouble() : 0.0,
    ];
    while (radii.length < 4) {
      radii.add(0);
    }

    if (inner <= 1e-9) {
      // Solid sector: the center has no corner to cut, so only approximate the two outer corners.
      final outerArcLength = outer * span * math.pi / 180;
      final dStart = math.min(radii[2], outerArcLength / 2);
      final dEnd = math.min(radii[3], outerArcLength / 2);
      return _solidSectorPath(
        center: center,
        outerRadius: outer,
        startAngle: a0,
        endAngle: a1,
        dir: dir,
        startCut: dStart,
        endCut: dEnd,
      );
    }

    // Adjacent edges share corner radii: when their sum exceeds the edge length, shrink both proportionally.
    final innerArcLength = inner * span * math.pi / 180;
    final outerArcLength = outer * span * math.pi / 180;
    // Each corner takes the minimum of the two adjacent edges' scale ratios, avoiding order dependence.
    final limits = <double>[
      math.min(1, innerArcLength / math.max(1e-9, radii[0] + radii[1])),
      math.min(1, thickness / math.max(1e-9, radii[1] + radii[2])),
      math.min(1, outerArcLength / math.max(1e-9, radii[2] + radii[3])),
      math.min(1, thickness / math.max(1e-9, radii[3] + radii[0])),
    ];
    final dInnerStart = radii[0] * math.min(limits[0], limits[3]);
    final dInnerEnd = radii[1] * math.min(limits[0], limits[1]);
    final dOuterStart = radii[2] * math.min(limits[1], limits[2]);
    final dOuterEnd = radii[3] * math.min(limits[2], limits[3]);

    final innerStartAngle = a0 + dir * _arcDelta(dInnerStart, inner);
    final innerEndAngle = a1 - dir * _arcDelta(dInnerEnd, inner);
    final outerStartAngle = a0 + dir * _arcDelta(dOuterStart, outer);
    final outerEndAngle = a1 - dir * _arcDelta(dOuterEnd, outer);

    final pInnerStart = _polar(center, inner, a0);
    final pInnerEnd = _polar(center, inner, a1);
    final pOuterStart = _polar(center, outer, a0);
    final pOuterEnd = _polar(center, outer, a1);

    final builder = PathBuilder();
    builder.moveTo(
      _polar(center, inner, innerStartAngle).dx,
      _polar(center, inner, innerStartAngle).dy,
    );
    builder.arcTo(
      Rect.fromCircle(center: center, radius: inner),
      innerStartAngle,
      innerEndAngle - innerStartAngle,
    );
    builder.quadTo(
      pInnerEnd.dx,
      pInnerEnd.dy,
      _polar(center, inner + dInnerEnd, a1).dx,
      _polar(center, inner + dInnerEnd, a1).dy,
    );
    builder.lineTo(
      _polar(center, outer - dOuterEnd, a1).dx,
      _polar(center, outer - dOuterEnd, a1).dy,
    );
    builder.quadTo(
      pOuterEnd.dx,
      pOuterEnd.dy,
      _polar(center, outer, outerEndAngle).dx,
      _polar(center, outer, outerEndAngle).dy,
    );
    builder.arcTo(
      Rect.fromCircle(center: center, radius: outer),
      outerEndAngle,
      outerStartAngle - outerEndAngle,
    );
    builder.quadTo(
      pOuterStart.dx,
      pOuterStart.dy,
      _polar(center, outer - dOuterStart, a0).dx,
      _polar(center, outer - dOuterStart, a0).dy,
    );
    builder.lineTo(
      _polar(center, inner + dInnerStart, a0).dx,
      _polar(center, inner + dInnerStart, a0).dy,
    );
    builder.quadTo(
      pInnerStart.dx,
      pInnerStart.dy,
      _polar(center, inner, innerStartAngle).dx,
      _polar(center, inner, innerStartAngle).dy,
    );
    builder.close();
    return builder.build();
  }

  /// The outer rounded-corner approximation of a solid sector (inner radius 0).
  static Path _solidSectorPath({
    required Offset center,
    required double outerRadius,
    required double startAngle,
    required double endAngle,
    required double dir,
    required double startCut,
    required double endCut,
  }) {
    final startArcAngle = startAngle + dir * _arcDelta(startCut, outerRadius);
    final endArcAngle = endAngle - dir * _arcDelta(endCut, outerRadius);
    final pStart = _polar(center, outerRadius, startAngle);
    final pEnd = _polar(center, outerRadius, endAngle);
    final path = Path()..moveTo(center.dx, center.dy);
    path.lineTo(_polar(center, outerRadius - startCut, startAngle).dx,
        _polar(center, outerRadius - startCut, startAngle).dy);
    final pArcStart = _polar(center, outerRadius, startArcAngle);
    path.quadraticBezierTo(pStart.dx, pStart.dy, pArcStart.dx, pArcStart.dy);
    path.arcTo(
      Rect.fromCircle(center: center, radius: outerRadius),
      startArcAngle * math.pi / 180,
      (endArcAngle - startArcAngle) * math.pi / 180,
      false,
    );
    final pEndCut = _polar(center, outerRadius - endCut, endAngle);
    path.quadraticBezierTo(pEnd.dx, pEnd.dy, pEndCut.dx, pEndCut.dy);
    path.lineTo(center.dx, center.dy);
    path.close();
    return path;
  }

  /// Arc length (px) → angle (degrees).
  static double _arcDelta(double length, double radius) =>
      radius <= 0 ? 0 : length / radius * 180 / math.pi;

  static Offset _polar(Offset center, double radius, double degrees) {
    final radians = degrees * math.pi / 180;
    return Offset(
      center.dx + radius * math.cos(radians),
      center.dy + radius * math.sin(radians),
    );
  }

  static List<double> _cornerRadii(
    Map<String, dynamic>? itemStyle,
    double thickness,
  ) {
    final raw = itemStyle?['borderRadius'];
    // ECharts `ChordSeries.defaultOption.itemStyle.borderRadius`.
    if (raw == null) return _expandCornerRadii(const <double>[0, 0, 5, 5]);
    if (raw is List) {
      final values = <double>[
        for (final value in raw) _cornerValue(value, thickness),
      ];
      if (values.isEmpty) return const <double>[0, 0, 0, 0];
      return _expandCornerRadii(values);
    }
    final value = _cornerValue(raw, thickness);
    return <double>[value, value, value, value];
  }

  static double _cornerValue(Object? value, double thickness) {
    if (value is num) {
      return value.isFinite && value > 0 ? value.toDouble() : 0;
    }
    if (value is String) {
      final text = value.trim();
      if (text.endsWith('%')) {
        final percent = double.tryParse(text.substring(0, text.length - 1));
        if (percent == null || !percent.isFinite || percent <= 0) return 0;
        return percent / 100 * thickness;
      }
      final parsed = double.tryParse(text);
      return parsed != null && parsed.isFinite && parsed > 0 ? parsed : 0;
    }
    return 0;
  }

  /// zrender's corner radius array expansion: `[a] → [a,a,0,0]`, `[a,b] → [a,a,b,b]`,
  /// `[a,b,c] → [a,b,c,c]`, more than 4 items take only the first 4.
  static List<double> _expandCornerRadii(List<double> values) {
    if (values.length >= 4) return values.sublist(0, 4);
    if (values.length == 3) {
      return <double>[values[0], values[1], values[2], values[2]];
    }
    if (values.length == 2) {
      return <double>[values[0], values[0], values[1], values[1]];
    }
    return <double>[values[0], values[0], 0, 0];
  }

  // ---------------------------------------------------------------------------
  // Geometry: ribbons
  // ---------------------------------------------------------------------------

  static Path _ribbonPath(
    ChordLinkLayout link,
    Offset center,
    double radius,
  ) {
    final path = Path()..moveTo(link.s1.dx, link.s1.dy);
    final oval = Rect.fromCircle(center: center, radius: radius);
    path.arcTo(
      oval,
      link.sourceStartAngle * math.pi / 180,
      (link.sourceEndAngle - link.sourceStartAngle) * math.pi / 180,
      false,
    );
    final cp1 = Offset.lerp(link.s2, center, ribbonCurveness)!;
    final cp2 = Offset.lerp(link.t1, center, ribbonCurveness)!;
    path.cubicTo(cp1.dx, cp1.dy, cp2.dx, cp2.dy, link.t1.dx, link.t1.dy);
    path.arcTo(
      oval,
      link.targetStartAngle * math.pi / 180,
      (link.targetEndAngle - link.targetStartAngle) * math.pi / 180,
      false,
    );
    final cp3 = Offset.lerp(link.t2, center, ribbonCurveness)!;
    final cp4 = Offset.lerp(link.s1, center, ribbonCurveness)!;
    path.cubicTo(cp3.dx, cp3.dy, cp4.dx, cp4.dy, link.s1.dx, link.s1.dy);
    path.close();
    return path;
  }

  // ---------------------------------------------------------------------------
  // Parsing utilities
  // ---------------------------------------------------------------------------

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

  static double? _nonNegative(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite || number < 0) return null;
    return number;
  }

  static double? _opacity(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite) return null;
    return number.clamp(0.0, 1.0).toDouble();
  }

  static num _displayValue(double value) =>
      value == value.roundToDouble() ? value.round() : value;
}

enum _ChordLabelPlacement { inside, outside }

const double _epsilonAngle = 1e-9;

/// The layout result of a single node (angles in degrees, sign decided by `clockwise`).
class ChordNodeLayout {
  /// Creates a node layout; produced by [ChordLayout.compute].
  const ChordNodeLayout({
    required this.dataIndex,
    required this.name,
    required this.total,
    required this.linkCount,
    required this.startAngle,
    required this.endAngle,
    required this.spanAngle,
    required this.ratio,
    required this.midPixel,
    required this.color,
    required this.raw,
  });

  /// The raw index in `series.data` (decides palette position and interaction id).
  final int dataIndex;

  /// The node name (`{name}` / string data text).
  final String name;

  /// The node angle weight: `max(explicit value, sum of incoming link values)`.
  final double total;

  /// The count of incoming (source + target) links.
  final int linkCount;

  /// The node start angle (degrees, including `startAngle` and direction).
  final double startAngle;

  /// The node end angle (degrees).
  final double endAngle;

  /// The signed angle span (degrees; negative when `clockwise: false`).
  final double spanAngle;

  /// The angle scale ratio: `final span / originally value-allocated span`.
  final double ratio;

  /// The pixel anchor of the node middle angle / middle radius (shared by tooltip / label).
  final Offset midPixel;

  /// The node sector fill color (itemStyle.color > series.color > palette).
  final Color color;

  /// The raw data item (`Map` / `String` / `num`).
  final Object? raw;

  /// The middle angle (degrees).
  double get midAngle => startAngle + spanAngle / 2;
}

/// The layout result of a single link (ribbon).
class ChordLinkLayout {
  /// Creates a link layout; produced by [ChordLayout.compute].
  const ChordLinkLayout({
    required this.index,
    required this.sourceIndex,
    required this.targetIndex,
    required this.sourceName,
    required this.targetName,
    required this.value,
    required this.sourceStartAngle,
    required this.sourceEndAngle,
    required this.targetStartAngle,
    required this.targetEndAngle,
    required this.s1,
    required this.s2,
    required this.t1,
    required this.t2,
    required this.color,
    required this.opacity,
    required this.strokeWidth,
    this.gradientTarget,
    this.raw,
  });

  /// The raw index in `series.links`.
  final int index;

  /// The indexes of the source / target nodes in [ChordLayout.nodes].
  final int sourceIndex;

  /// The target node index.
  final int targetIndex;

  /// The source node name.
  final String sourceName;

  /// The target node name.
  final String targetName;

  /// The link value (items with non-finite / <= 0 values already skipped).
  final double value;

  /// The sub-arc start angle inside the source node (degrees).
  final double sourceStartAngle;

  /// The sub-arc end angle inside the source node (degrees).
  final double sourceEndAngle;

  /// The sub-arc start angle inside the target node (degrees).
  final double targetStartAngle;

  /// The sub-arc end angle inside the target node (degrees).
  final double targetEndAngle;

  /// The pixel points at both ends of the source sub-arc (on the inner radius).
  final Offset s1;

  /// The source sub-arc end pixel.
  final Offset s2;

  /// The target sub-arc start pixel.
  final Offset t1;

  /// The target sub-arc end pixel.
  final Offset t2;

  /// The ribbon fill color; the gradient start color in gradient mode.
  final Color color;

  /// The gradient end color; `null` means solid fill.
  final Color? gradientTarget;

  /// `lineStyle.opacity` (clamped to 0..1, default 0.2).
  final double opacity;

  /// `lineStyle.width` (default 0 = no stroke).
  final double strokeWidth;

  /// The raw link data item.
  final Map<String, dynamic>? raw;

  /// Whether it is a two-color linear gradient for `lineStyle.color: 'gradient'`.
  bool get isGradient => gradientTarget != null;
}

/// chord's static layout result: center / radius / node angles / sub-arcs and ribbon endpoints.
///
/// `compute` is the only entry point for rendering and tests, guaranteeing that "measured angles" and "drawn primitives" use the same geometry.
class ChordLayout {
  const ChordLayout._({
    required this.center,
    required this.innerRadius,
    required this.outerRadius,
    required this.paddingAngle,
    required this.minAngle,
    required this.startAngle,
    required this.clockwise,
    required this.nodes,
    required this.links,
  });

  /// Empty layout (no center / radius).
  static const ChordLayout empty = ChordLayout._(
    center: Offset.zero,
    innerRadius: 0,
    outerRadius: 0,
    paddingAngle: 0,
    minAngle: 0,
    startAngle: 0,
    clockwise: true,
    nodes: <ChordNodeLayout>[],
    links: <ChordLinkLayout>[],
  );

  /// The center pixel.
  final Offset center;

  /// The inner radius (the ribbon attachment radius).
  final double innerRadius;

  /// The outer radius.
  final double outerRadius;

  /// The effective `padAngle` (degrees).
  final double paddingAngle;

  /// The effective `minAngle` (degrees).
  final double minAngle;

  /// The effective start angle (degrees, negated, `dart:ui` convention).
  final double startAngle;

  /// Whether clockwise.
  final bool clockwise;

  /// Drawable nodes (in `series.data` order).
  final List<ChordNodeLayout> nodes;

  /// Drawable links (in declaration order).
  final List<ChordLinkLayout> links;

  /// No drawable primitives at all.
  bool get isEmpty => nodes.isEmpty && links.isEmpty;

  static Offset _polar(Offset center, double radius, double degrees) =>
      ChordSeriesRenderer._polar(center, radius, degrees);

  /// Parses the option and computes the full layout; returns [empty] when not drawable.
  static ChordLayout compute(SeriesContext context) {
    final chart = context.chartRect;
    if (!chart.width.isFinite ||
        !chart.height.isFinite ||
        chart.width <= 0 ||
        chart.height <= 0) {
      return empty;
    }
    final model = context.model;
    final raw = model.raw;
    if (_asMap(raw['label'])?['rich'] != null) {
      debugWarn(
        'chord label.rich is not implemented; node labels are rendered as '
        'plain text.',
        key: 'chord.label.rich',
      );
    }
    if (raw['labelLayout'] != null) {
      debugWarn(
        'chord labelLayout is not implemented; labels are positioned by '
        'label.position only.',
        key: 'chord.labelLayout',
      );
    }
    final endAngle = raw['endAngle'];
    if (endAngle != null && endAngle != 'auto') {
      debugWarn(
        'chord endAngle is not implemented; the ring always spans 360°.',
        key: 'chord.endAngle',
      );
    }

    final radii = _radii(context);
    if (radii == null) return empty;
    final center = _center(context);

    // ---- Nodes ----
    final source = model.data.isNotEmpty
        ? model.data
        : (raw['nodes'] is List ? raw['nodes'] as List : const <Object?>[]);
    final hidden = _hiddenNodeNames(context);
    final seeds = <_NodeSeed>[];
    final byName = <String, _NodeSeed>{};
    final byIndex = <int, _NodeSeed>{};
    for (var i = 0; i < source.length; i++) {
      final item = source[i];
      final seed = _parseNode(context, item, i);
      if (seed == null) continue;
      if (hidden.contains(seed.name)) continue;
      if (byName.containsKey(seed.name)) {
        debugWarn(
          'chord node name "${seed.name}" is duplicated; the later data item '
          'is ignored.',
          key: 'chord.node.duplicate',
        );
        continue;
      }
      seeds.add(seed);
      byName[seed.name] = seed;
      byIndex[seed.dataIndex] = seed;
    }
    final rawLinks = raw['links'] ?? raw['edges'];
    // Official examples all write `data`; when only `links` is written, ECharts' graph helper builds nodes from edge endpoints, and this subset likewise synthesizes nodes from link source / target, avoiding a silent empty chart of "edges without nodes". When explicit nodes already exist, no more are added; unknown endpoints are still treated as bad data.
    if (seeds.isEmpty) {
      _synthesizeNodesFromLinks(
        context,
        rawLinks: rawLinks,
        hidden: hidden,
        seeds: seeds,
        byName: byName,
        byIndex: byIndex,
      );
    }
    if (seeds.isEmpty) return empty;

    // ---- link ----
    final links = <_LinkSeed>[];
    if (rawLinks is List) {
      for (var i = 0; i < rawLinks.length; i++) {
        final item = _asMap(rawLinks[i]);
        if (item == null) {
          debugWarn(
            'chord links[$i] is not a Map; the link is ignored.',
            key: 'chord.link.shape',
          );
          continue;
        }
        final value = _asDouble(item['value']);
        if (value == null || !value.isFinite || value <= 0) {
          debugWarn(
            'chord link value must be a finite positive number; links with '
            'missing / zero / negative values are ignored.',
            key: 'chord.link.value',
          );
          continue;
        }
        final sourceNode = _resolveEndpoint(item['source'], byName, byIndex);
        final targetNode = _resolveEndpoint(item['target'], byName, byIndex);
        if (sourceNode == null || targetNode == null) {
          debugWarn(
            'chord link references an unknown source / target node; the link '
            'is ignored.',
            key: 'chord.link.endpoint',
          );
          continue;
        }
        links.add(_LinkSeed(
          index: i,
          source: sourceNode,
          target: targetNode,
          value: value,
          raw: item,
        ));
      }
    }
    if (links.isEmpty) return empty;

    for (final link in links) {
      link.source.total += link.value;
      link.source.linkCount += 1;
      link.target.total += link.value;
      link.target.linkCount += 1;
    }
    for (final node in seeds) {
      if (node.explicitValue != null && node.explicitValue! > node.total) {
        node.total = node.explicitValue!;
      }
    }

    final padAngle =
        _nonNegative(raw['padAngle']) ?? ChordSeriesRenderer.defaultPadAngle;
    final minAngle =
        _nonNegative(raw['minAngle']) ?? ChordSeriesRenderer.defaultMinAngle;
    // ECharts' `renderedNodeCount`: zero-value isolated nodes also get one minimum arc when minAngle > 0 (otherwise isolated nodes are completely invisible in chord).
    for (final node in seeds) {
      node.renderable = node.total > 0 || minAngle > 0;
    }
    final clockwise = raw['clockwise'] != false;
    final startAngle = -(_asDouble(raw['startAngle']) ??
        ChordSeriesRenderer.defaultStartAngle);

    final alloc = _allocateAngles(
      nodes: seeds,
      padAngle: padAngle,
      minAngle: minAngle,
    );
    final effectivePad = alloc.padAngle;
    final effectiveMin = alloc.minAngle;
    var cursor = startAngle;
    final dir = clockwise ? 1.0 : -1.0;
    final nodeLayouts = <ChordNodeLayout>[];
    for (var i = 0; i < seeds.length; i++) {
      final node = seeds[i];
      final span = alloc.spans[i];
      node.startAngle = cursor;
      node.spanAngle = span * dir;
      node.endAngle = cursor + node.spanAngle;
      if (node.renderable) {
        final midAngle = node.startAngle + node.spanAngle / 2;
        nodeLayouts.add(ChordNodeLayout(
          dataIndex: node.dataIndex,
          name: node.name,
          total: node.total,
          linkCount: node.linkCount,
          startAngle: node.startAngle,
          endAngle: node.endAngle,
          spanAngle: node.spanAngle,
          ratio: node.ratio,
          midPixel: _polar(center, (radii.inner + radii.outer) / 2, midAngle),
          color: node.color,
          raw: node.raw,
        ));
      }
      // ECharts' node positioning iterates over all seed nodes: even zero-value isolated nodes that are not drawn still consume one padAngle.
      cursor = node.endAngle + dir * effectivePad;
    }
    if (nodeLayouts.isEmpty) return empty;

    // ---- Sub-arcs (link stubs) ----
    final stubs = <int, List<_Stub>>{};
    for (var i = 0; i < seeds.length; i++) {
      stubs[i] = <_Stub>[];
    }
    for (var i = 0; i < links.length; i++) {
      final link = links[i];
      final sourceIndex = seeds.indexOf(link.source);
      final targetIndex = seeds.indexOf(link.target);
      stubs[sourceIndex]!.add(_Stub(link, target: false));
      stubs[targetIndex]!.add(_Stub(link, target: true));
    }
    final unitAngle = alloc.unitAngle;
    for (var i = 0; i < seeds.length; i++) {
      final node = seeds[i];
      if (!node.renderable) continue;
      var acc = node.startAngle;
      for (final stub in stubs[i]!) {
        final span = node.ratio * unitAngle * stub.link.value * dir;
        if (stub.target) {
          stub.link.targetStartAngle = acc;
          stub.link.targetEndAngle = acc + span;
        } else {
          stub.link.sourceStartAngle = acc;
          stub.link.sourceEndAngle = acc + span;
        }
        acc += span;
      }
    }

    final linkLayouts = <ChordLinkLayout>[];
    if (radii.inner <= 0) {
      debugWarn(
        'chord ribbons need a positive inner radius; with radius resolving '
        'to 0 the ribbons collapse to zero area and are skipped.',
        key: 'chord.ribbon.innerRadius',
      );
    } else {
      for (var i = 0; i < links.length; i++) {
        final link = links[i];
        final s1 = _polar(center, radii.inner, link.sourceStartAngle);
        final s2 = _polar(center, radii.inner, link.sourceEndAngle);
        final t1 = _polar(center, radii.inner, link.targetStartAngle);
        final t2 = _polar(center, radii.inner, link.targetEndAngle);
        final style = <String, dynamic>{
          ...?_asMap(raw['lineStyle']),
          ...?_asMap(link.raw?['lineStyle']),
        };
        final mode = style['color'];
        Color color;
        Color? gradientTarget;
        if (mode == 'target') {
          color = link.target.color;
        } else if (mode == 'gradient') {
          color = link.source.color;
          gradientTarget = link.target.color;
        } else if (mode == 'source') {
          color = link.source.color;
        } else {
          color = parseColor(mode) ?? link.source.color;
        }
        final opacity = _opacity(style['opacity']) ??
            ChordSeriesRenderer.defaultLinkOpacity;
        final width = _nonNegative(style['width']) ??
            ChordSeriesRenderer.defaultLinkWidth;
        linkLayouts.add(ChordLinkLayout(
          index: link.index,
          sourceIndex: seeds.indexOf(link.source),
          targetIndex: seeds.indexOf(link.target),
          sourceName: link.source.name,
          targetName: link.target.name,
          value: link.value,
          sourceStartAngle: link.sourceStartAngle,
          sourceEndAngle: link.sourceEndAngle,
          targetStartAngle: link.targetStartAngle,
          targetEndAngle: link.targetEndAngle,
          s1: s1,
          s2: s2,
          t1: t1,
          t2: t2,
          color: color,
          gradientTarget: gradientTarget,
          opacity: opacity,
          strokeWidth: width,
          raw: link.raw,
        ));
      }
    }

    return ChordLayout._(
      center: center,
      innerRadius: radii.inner,
      outerRadius: radii.outer,
      paddingAngle: effectivePad,
      minAngle: effectiveMin,
      startAngle: startAngle,
      clockwise: clockwise,
      nodes: List<ChordNodeLayout>.unmodifiable(nodeLayouts),
      links: List<ChordLinkLayout>.unmodifiable(linkLayouts),
    );
  }

  // ---------------------------------------------------------------------------
  // Angle allocation
  // ---------------------------------------------------------------------------

  /// First allocate `360° - pad × n` by value proportion; `unitAngle` takes the original value before minAngle lifting. Then count the shortfall (deficit) below `minAngle` and the surplus, borrowing angles one by one in `series.data` order starting from the first surplus node (`borrow = min(span - min, rest)`), stopping when done.
  ///
  /// Matching ECharts 6.1 `chordLayout`: the shortfall is **not** spread proportionally, so which nodes get lifted to `minAngle`, their `ratio`, and their final spans all depend on data order. Only when a shortfall still remains upon visiting a shortfall node is `ratio` set to `min / raw`; when the shortfall has already been fully borrowed, that node's `ratio` stays 1, but its final span is still lifted to `minAngle`.
  static _AngleAllocation _allocateAngles({
    required List<_NodeSeed> nodes,
    required double padAngle,
    required double minAngle,
  }) {
    final renderable = <int>[
      for (var i = 0; i < nodes.length; i++)
        if (nodes[i].renderable) i,
    ];
    final count = renderable.length;
    var pad = padAngle.clamp(0.0, 720.0).toDouble();
    var min = minAngle.clamp(0.0, 720.0).toDouble();
    if (count == 0) {
      return const _AngleAllocation(
        spans: <double>[],
        padAngle: 0,
        minAngle: 0,
        unitAngle: 0,
      );
    }
    if (pad * count >= 360) {
      pad = math.max(0, (360 - min * count) / count);
    }
    if ((pad + min) * count >= 360) {
      min = math.max(0, (360 - pad * count) / count);
    }
    final available = math.max(0.0, 360 - pad * count);
    final spans = List<double>.filled(nodes.length, 0);
    var sum = 0.0;
    for (final i in renderable) {
      sum += nodes[i].total;
    }
    // The caller guarantees links are non-empty; any positive link adds a positive total to both ends, so a renderable node's sum is necessarily > 0 (only minAngle zero-value nodes also have at least a positive-valued link node as support).
    final unit = sum > 0 ? available / sum : 0.0;
    for (final i in renderable) {
      spans[i] = nodes[i].total * unit;
    }
    if (min > 0) {
      var deficit = 0.0;
      var surplus = 0.0;
      for (final i in renderable) {
        final span = spans[i];
        if (span < min) {
          deficit += min - span;
        } else {
          surplus += span - min;
        }
      }
      if (deficit > surplus) {
        // Surplus is not enough to lift all small nodes: ECharts scales up the surplus nodes as a whole, and shortfall nodes are lifted directly to minAngle.
        final scale = surplus > 0 ? deficit / surplus : 0.0;
        for (final i in renderable) {
          final span = spans[i];
          if (span >= min) {
            spans[i] = span * scale;
            nodes[i].ratio = scale;
          } else {
            spans[i] = min;
            nodes[i].ratio = min == 0 ? 1 : span / min;
          }
        }
      } else {
        var rest = deficit;
        for (final i in renderable) {
          if (rest <= 0) break;
          final span = spans[i];
          if (span > min) {
            final borrow = math.min(span - min, rest);
            rest -= borrow;
            spans[i] = span - borrow;
            nodes[i].ratio = span > 0 ? spans[i] / span : 1;
          } else if (min > 0) {
            spans[i] = min;
            nodes[i].ratio = span == 0 ? 1 : min / span;
          }
        }
      }
    }
    // Final span = max(angle, minAngle). When the shortfall has already been borrowed in advance, remaining small nodes are no longer visited and `ratio` stays 1 (sub-arcs are still drawn by the original proportion).
    for (final i in renderable) {
      if (spans[i] < min) spans[i] = min;
    }
    return _AngleAllocation(
      spans: spans,
      padAngle: pad,
      minAngle: min,
      unitAngle: unit,
    );
  }

  // ---------------------------------------------------------------------------
  // Parsing
  // ---------------------------------------------------------------------------

  /// When there is only `links` and no `data`, synthesize nodes from link endpoints.
  ///
  /// Order = link declaration order, source before target; duplicate endpoints are built once. Numeric endpoints map to synthesized nodes by `dataIndex`, string endpoints by name. Illegal / non-positive links do not participate in synthesis, and unknown names are still skipped by the original logic.
  static void _synthesizeNodesFromLinks(
    SeriesContext context, {
    required Object? rawLinks,
    required Set<String> hidden,
    required List<_NodeSeed> seeds,
    required Map<String, _NodeSeed> byName,
    required Map<int, _NodeSeed> byIndex,
  }) {
    if (rawLinks is! List) return;
    var synthesized = false;
    for (final rawLink in rawLinks) {
      final item = _asMap(rawLink);
      if (item == null) continue;
      final value = _asDouble(item['value']);
      if (value == null || !value.isFinite || value <= 0) continue;
      for (final endpoint in <Object?>[item['source'], item['target']]) {
        final name = _endpointName(endpoint);
        if (name == null || hidden.contains(name)) continue;
        if (byName.containsKey(name)) continue;
        final seed = _NodeSeed(
          dataIndex: seeds.length,
          name: name,
          explicitValue: null,
          raw: <String, dynamic>{'name': name},
          color: _nodeColor(context, seeds.length, null),
        );
        seeds.add(seed);
        byName[name] = seed;
        if (endpoint is num &&
            endpoint.isFinite &&
            endpoint == endpoint.roundToDouble()) {
          byIndex.putIfAbsent(endpoint.toInt(), () => seed);
        }
        synthesized = true;
      }
    }
    if (synthesized) {
      debugWarn(
        'chord series has no `data`; nodes were synthesized from link '
        'endpoints in declaration order.',
        key: 'chord.node.synthesized',
      );
    }
  }

  /// A link endpoint's node name: strings as-is (blank strings ignored), integers as decimal indexes.
  static String? _endpointName(Object? value) {
    if (value is String) {
      return value.trim().isEmpty ? null : value;
    }
    if (value is num) {
      if (!value.isFinite || value != value.roundToDouble()) return null;
      return '${value.toInt()}';
    }
    return null;
  }

  static _NodeSeed? _parseNode(
    SeriesContext context,
    Object? item,
    int dataIndex,
  ) {
    String? name;
    double? explicitValue;
    if (item is String) {
      final text = item.trim();
      name = text.isEmpty ? null : item;
    } else if (item is Map) {
      final rawName = item['name'];
      if (rawName is String && rawName.trim().isNotEmpty) {
        name = rawName;
      } else if (rawName is num && rawName.isFinite) {
        name = '$rawName';
      } else {
        name = '$dataIndex';
      }
      explicitValue = _asDouble(item['value']);
    } else if (item is num) {
      name = '$dataIndex';
      explicitValue = item.toDouble();
    } else if (item == null) {
      debugWarn(
        'chord node data[$dataIndex] is null; the node is ignored.',
        key: 'chord.node.shape',
      );
      return null;
    } else {
      debugWarn(
        'chord node data[$dataIndex] must be a String, number or Map with a '
        '`name`; the node is ignored.',
        key: 'chord.node.shape',
      );
      return null;
    }
    if (name == null) {
      debugWarn(
        'chord node data[$dataIndex] has no usable name; the node is ignored.',
        key: 'chord.node.name',
      );
      return null;
    }
    if (explicitValue != null && !explicitValue.isFinite) {
      explicitValue = null;
    }
    return _NodeSeed(
      dataIndex: dataIndex,
      name: name,
      explicitValue: explicitValue,
      raw: item,
      color: _nodeColor(context, dataIndex, item),
    );
  }

  /// Node colors: data item `itemStyle.color` > `series.color` > series `itemStyle.color` > palette (by dataIndex).
  static Color _nodeColor(
    SeriesContext context,
    int dataIndex,
    Object? item,
  ) {
    final itemStyle = item is Map ? _asMap(item['itemStyle']) : null;
    final raw = context.model.raw;
    final explicit = parseColor(itemStyle?['color']) ??
        parseColor(raw['color']) ??
        parseColor(_asMap(raw['itemStyle'])?['color']);
    if (explicit != null) return explicit;
    return context.dataColors?.colorForData(context.seriesIndex, dataIndex) ??
        context.resolved.colorAt(dataIndex);
  }

  static _NodeSeed? _resolveEndpoint(
    Object? value,
    Map<String, _NodeSeed> byName,
    Map<int, _NodeSeed> byIndex,
  ) {
    if (value is num) {
      // Numeric endpoints parse by dataIndex; non-integers / non-finite values have no corresponding node.
      if (!value.isFinite || value != value.roundToDouble()) return null;
      return byIndex[value.toInt()];
    }
    if (value is String) {
      return byName[value] ?? byName[value.trim()];
    }
    return null;
  }

  static Set<String> _hiddenNodeNames(SeriesContext context) {
    final legendRaw = context.option?['legend'];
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

  static Offset _center(SeriesContext context) {
    final chart = context.chartRect;
    final raw = context.model.raw['center'];
    if (raw is List && raw.length >= 2) {
      final x = _parsePercent(raw[0], chart.width);
      final y = _parsePercent(raw[1], chart.height);
      if (x != null && y != null) {
        return Offset(chart.left + x, chart.top + y);
      }
    }
    return chart.center;
  }

  static ({double inner, double outer})? _radii(SeriesContext context) {
    final chart = context.chartRect;
    final base = math.min(chart.width, chart.height) / 2;
    final raw = context.model.raw['radius'];
    double? inner;
    double? outer;
    if (raw is List) {
      if (raw.isEmpty) return null;
      inner = raw.length > 1 ? _parsePercent(raw[0], base) : 0;
      outer = _parsePercent(raw.length > 1 ? raw[1] : raw[0], base);
    } else if (raw != null) {
      inner = 0;
      outer = _parsePercent(raw, base);
    } else {
      inner = base * ChordSeriesRenderer.defaultInnerRadiusPercent / 100;
      outer = base * ChordSeriesRenderer.defaultOuterRadiusPercent / 100;
    }
    if (outer == null || !outer.isFinite || outer <= 0) return null;
    var innerRadius = inner ?? 0;
    if (!innerRadius.isFinite || innerRadius < 0) innerRadius = 0;
    if (innerRadius >= outer) return null;
    return (inner: innerRadius, outer: outer);
  }

  static double? _parsePercent(Object? value, double total) {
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

  static double? _nonNegative(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite || number < 0) return null;
    return number;
  }

  static double? _opacity(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite) return null;
    return number.clamp(0.0, 1.0).toDouble();
  }
}

class _NodeSeed {
  _NodeSeed({
    required this.dataIndex,
    required this.name,
    required this.explicitValue,
    required this.raw,
    required this.color,
  });

  final int dataIndex;
  final String name;
  final double? explicitValue;
  final Object? raw;
  final Color color;
  double total = 0;
  int linkCount = 0;
  double startAngle = 0;
  double endAngle = 0;
  double spanAngle = 0;
  double ratio = 1;
  bool renderable = false;
}

class _LinkSeed {
  _LinkSeed({
    required this.index,
    required this.source,
    required this.target,
    required this.value,
    required this.raw,
  });

  final int index;
  final _NodeSeed source;
  final _NodeSeed target;
  final double value;
  final Map<String, dynamic>? raw;
  double sourceStartAngle = 0;
  double sourceEndAngle = 0;
  double targetStartAngle = 0;
  double targetEndAngle = 0;
}

class _Stub {
  const _Stub(this.link, {required this.target});

  final _LinkSeed link;
  final bool target;
}

class _AngleAllocation {
  const _AngleAllocation({
    required this.spans,
    required this.padAngle,
    required this.minAngle,
    required this.unitAngle,
  });

  final List<double> spans;
  final double padAngle;
  final double minAngle;
  final double unitAngle;
}
