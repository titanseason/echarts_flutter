import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect, Size;

import 'package:flutter/rendering.dart' show Matrix4;

import '../geometry/polar_path.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';
import 'axis_model.dart' show AxisModel;
import 'category_scale.dart';
import 'polar_coord.dart';

/// `PolarCoord` + angle axis / radius axis → the polar-axis element tree (SP6-B3).
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/axis/AngleAxisView.ts` (angle-axis axisLine / tick / label /
///   splitLine / splitArea）
/// - `src/component/axis/RadiusAxisView.ts` (radius axis laid out along the angle axis's start)
/// - `src/coord/polar/polarCreator.ts` (category angle-axis band boundaries)
///
/// **Invariants**
/// - Paint order is fixed: splitArea → splitLine → axisLine → axisTick → axisLabel →
///   axisName; each element carries an `id` (`'splitArea'` / `'splitLine'` / `'axisLine'` /
///   `'axisTick'` / `'axisLabel'` / `'axisName'`).
/// - With `boundaryGap: true` on a category axis, splitLine / axisTick are drawn on the **bandwidth boundaries**
///   (`count + 1` lines), and labels at band centers; same convention as `CartesainCoord`.
/// - The angle-axis line is drawn on the outer circle; the radius-axis line runs from the inner to the outer circle along `coord.startAngle`.
/// - Radius-axis labels are placed horizontally on one side of the axis line (not rotating with the axis); this is a known deviation of this subset,
///   see `SUPPORT.md`.
/// - Only reads [PolarCoord] / [AxisModel] / [ThemeModel]; modifies no input.
class PolarAxisGeometryBuilder {
  /// Creates the polar-axis geometry builder.
  PolarAxisGeometryBuilder({
    required this.coord,
    required this.angleAxis,
    required this.radiusAxis,
    required this.theme,
    this.angleLabelFormatter,
    this.radiusLabelFormatter,
    Rect? chartRect,
    TextMeasurer? measurer,
    this.showAngleAxis = true,
    this.showRadiusAxis = true,
    this.showAngleAxisLine = true,
    this.showAngleAxisTick = true,
    this.showAngleLabel = true,
    this.showAngleSplitLine = true,
    this.showAngleSplitArea = false,
    this.showRadiusAxisLine = true,
    this.showRadiusAxisTick = true,
    this.showRadiusLabel = true,
    this.showRadiusSplitLine = true,
    this.showRadiusSplitArea = false,
  })  : _chartRect = chartRect,
        measurer = measurer ?? TextMeasurer();

  /// Polar mapping.
  final PolarCoord coord;

  /// Angle-axis configuration.
  final AxisModel angleAxis;

  /// Radius-axis configuration.
  final AxisModel radiusAxis;

  /// Source of colors.
  final ThemeModel theme;

  /// Angle-axis label template; only `{value}` is replaced.
  final String? angleLabelFormatter;

  /// Radius-axis label template.
  final String? radiusLabelFormatter;

  /// Text measurement entry point.
  final TextMeasurer measurer;

  /// Master switch for the angle / radius axes (`angleAxis.show` / `radiusAxis.show`).
  final bool showAngleAxis;
  final bool showRadiusAxis;

  /// Switches for the angle-axis line / ticks / labels / grid.
  final bool showAngleAxisLine;
  final bool showAngleAxisTick;
  final bool showAngleLabel;
  final bool showAngleSplitLine;
  final bool showAngleSplitArea;

  /// Switches for the radius-axis line / ticks / labels / grid.
  final bool showRadiusAxisLine;
  final bool showRadiusAxisTick;
  final bool showRadiusLabel;
  final bool showRadiusSplitLine;
  final bool showRadiusSplitArea;

  final Rect? _chartRect;

  /// Axis line / tick line width (px).
  static const double lineWidth = 1;

  /// Tick length (px, aligned with the ECharts `axisTick.length` default of 5).
  static const double tickLength = 5;

  /// Gap between labels and the axis line (px, aligned with the ECharts `axisLabel.margin` default of 8).
  static const double labelMargin = 8;

  /// splitArea zebra-stripe opacity (the theme has no standalone color; derived with the same convention as cartesian coordinates).
  static const double splitAreaOpacity = 0.15;

  /// Builds the axis element tree; the caller mounts it onto `ChartLayer.background`.
  GroupElement build() {
    final group = GroupElement();
    final angleTicks = showAngleAxis ? _angleTicks() : const <_PolarTick>[];
    final radiusTicks = showRadiusAxis ? _radiusTicks() : const <_PolarTick>[];
    final angleBoundaries = _angleBoundaries(angleTicks);
    final radiusBoundaries = _radiusBoundaries(radiusTicks);

    if (showRadiusAxis && showRadiusSplitArea) {
      _addRadiusSplitAreas(group, radiusBoundaries);
    }
    if (showAngleAxis && showAngleSplitArea) {
      _addAngleSplitAreas(group, angleBoundaries);
    }
    if (showRadiusAxis && showRadiusSplitLine) {
      _addRadiusSplitLines(group, radiusBoundaries);
    }
    if (showAngleAxis && showAngleSplitLine) {
      _addAngleSplitLines(group, angleBoundaries);
    }
    if (showAngleAxis && showAngleAxisLine) _addAngleAxisLine(group);
    if (showRadiusAxis && showRadiusAxisLine) _addRadiusAxisLine(group);
    if (showAngleAxis && showAngleAxisTick) {
      _addAngleTicks(group, angleBoundaries);
    }
    if (showRadiusAxis && showRadiusAxisTick) {
      _addRadiusTicks(group, radiusBoundaries);
    }
    if (showAngleAxis && showAngleLabel) {
      _addAngleLabels(group, angleTicks);
    }
    if (showRadiusAxis && showRadiusLabel) {
      _addRadiusLabels(group, radiusTicks);
    }
    _addNames(group);
    return group;
  }

  // ---------------------------------------------------------------- ticks

  /// Angle-axis ticks: category band axes return boundary values + center labels; continuous axes return scale ticks.
  List<_PolarTick> _angleTicks() {
    final scale = coord.angleScale;
    if (scale is CategoryScale && coord.angleBoundaryGap) {
      final count = scale.count;
      return <_PolarTick>[
        for (var i = 0; i < count; i++)
          _PolarTick(
            fraction: (i + 0.5) / count,
            label: _formatLabel(
                scale.valueAt(i)?.toString() ?? '', angleLabelFormatter),
          ),
      ];
    }
    return <_PolarTick>[
      for (final tick in scale.ticks())
        _PolarTick(
          fraction: _angleFraction(tick.value),
          label: _formatLabel(tick.label, angleLabelFormatter),
        ),
    ];
  }

  /// Radius-axis ticks: category band axes return center labels + boundaries for grid use.
  List<_PolarTick> _radiusTicks() {
    final scale = coord.radiusScale;
    if (scale is CategoryScale && coord.radiusBoundaryGap) {
      final count = scale.count;
      return <_PolarTick>[
        for (var i = 0; i < count; i++)
          _PolarTick(
            fraction: (i + 0.5) / count,
            label: _formatLabel(
                scale.valueAt(i)?.toString() ?? '', radiusLabelFormatter),
          ),
      ];
    }
    return <_PolarTick>[
      for (final tick in scale.ticks())
        _PolarTick(
          fraction: _radiusFraction(tick.value),
          label: _formatLabel(tick.label, radiusLabelFormatter),
        ),
    ];
  }

  /// Angle-axis splitLine / splitArea boundaries (category band axes = count + 1 boundaries).
  List<double> _angleBoundaries(List<_PolarTick> ticks) {
    final scale = coord.angleScale;
    if (scale is CategoryScale && coord.angleBoundaryGap) {
      final count = scale.count;
      return <double>[for (var i = 0; i <= count; i++) i / count];
    }
    return <double>[for (final tick in ticks) tick.fraction];
  }

  /// Radius-axis splitLine / splitArea boundaries.
  List<double> _radiusBoundaries(List<_PolarTick> ticks) {
    final scale = coord.radiusScale;
    if (scale is CategoryScale && coord.radiusBoundaryGap) {
      final count = scale.count;
      return <double>[for (var i = 0; i <= count; i++) i / count];
    }
    return <double>[for (final tick in ticks) tick.fraction];
  }

  double _angleFraction(num value) {
    final scale = coord.angleScale;
    var t = scale.normalize(value);
    if (scale is CategoryScale) {
      final count = scale.count;
      if (count > 0) {
        t = coord.angleBoundaryGap
            ? (t * (count - 1) + 0.5) / count
            : t * (count - 1) / count;
      }
    }
    return t;
  }

  double _radiusFraction(num value) {
    final scale = coord.radiusScale;
    var t = scale.normalize(value);
    if (coord.radiusBoundaryGap && scale is CategoryScale) {
      final count = scale.count;
      if (count > 0) t = (t * (count - 1) + 0.5) / count;
    }
    return t;
  }

  double _angleOfFraction(double fraction) => coord.angleDegreesAt(fraction);

  double _radiusOfFraction(double fraction) => coord.radiusPixelsAt(fraction);

  // ----------------------------------------------------------- split areas

  void _addAngleSplitAreas(GroupElement group, List<double> boundaries) {
    final color = theme.splitLineColor.withOpacity(splitAreaOpacity);
    for (var i = 0; i + 1 < boundaries.length; i += 2) {
      final start = _angleOfFraction(boundaries[i]);
      final end = _angleOfFraction(boundaries[i + 1]);
      final path = PolarPath.sector(
        center: coord.center,
        innerRadius: coord.innerRadius,
        radius: coord.radius,
        startDeg: start,
        endDeg: end,
      );
      if (path.getBounds().isEmpty) continue;
      group.add(_filled(path, color, 'splitArea'));
    }
  }

  void _addRadiusSplitAreas(GroupElement group, List<double> boundaries) {
    final color = theme.splitLineColor.withOpacity(splitAreaOpacity);
    for (var i = 0; i + 1 < boundaries.length; i += 2) {
      final inner = _radiusOfFraction(boundaries[i]);
      final outer = _radiusOfFraction(boundaries[i + 1]);
      final path = PolarPath.sector(
        center: coord.center,
        innerRadius: math.min(inner, outer),
        radius: math.max(inner, outer),
        startDeg: coord.startAngle,
        endDeg: coord.endAngle,
      );
      if (path.getBounds().isEmpty) continue;
      group.add(_filled(path, color, 'splitArea'));
    }
  }

  // ------------------------------------------------------------ split lines

  void _addAngleSplitLines(GroupElement group, List<double> boundaries) {
    final color = theme.splitLineColor;
    for (final fraction in boundaries) {
      final angle = _angleOfFraction(fraction);
      group.add(_line(
        _pointAt(angle, coord.innerRadius),
        _pointAt(angle, coord.radius),
        color,
        'splitLine',
      ));
    }
  }

  void _addRadiusSplitLines(GroupElement group, List<double> boundaries) {
    final color = theme.splitLineColor;
    for (final fraction in boundaries) {
      final radius = _radiusOfFraction(fraction);
      if (radius <= 0) continue;
      group.add(PathElement(
        id: 'splitLine',
        path: PolarPath.arc(
          center: coord.center,
          radius: radius,
          startDeg: coord.startAngle,
          endDeg: coord.endAngle,
        ),
        stroke: Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth,
        strokeWidth: lineWidth,
      ));
    }
  }

  // ------------------------------------------------------------- axis lines

  void _addAngleAxisLine(GroupElement group) {
    final color = theme.axisLineColor;
    group.add(PathElement(
      id: 'axisLine',
      path: PolarPath.arc(
        center: coord.center,
        radius: coord.radius,
        startDeg: coord.startAngle,
        endDeg: coord.endAngle,
      ),
      stroke: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineWidth,
      strokeWidth: lineWidth,
    ));
    if (coord.innerRadius > 0) {
      group.add(PathElement(
        id: 'axisLine',
        path: PolarPath.arc(
          center: coord.center,
          radius: coord.innerRadius,
          startDeg: coord.startAngle,
          endDeg: coord.endAngle,
        ),
        stroke: Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth,
        strokeWidth: lineWidth,
      ));
    }
  }

  void _addRadiusAxisLine(GroupElement group) {
    group.add(_line(
      _pointAt(coord.startAngle, coord.innerRadius),
      _pointAt(coord.startAngle, coord.radius),
      theme.axisLineColor,
      'axisLine',
    ));
  }

  // ----------------------------------------------------------------- ticks

  void _addAngleTicks(GroupElement group, List<double> boundaries) {
    final color = theme.axisLineColor;
    for (final fraction in boundaries) {
      final angle = _angleOfFraction(fraction);
      group.add(_line(
        _pointAt(angle, coord.radius),
        _pointAt(angle, coord.radius + tickLength),
        color,
        'axisTick',
      ));
    }
  }

  void _addRadiusTicks(GroupElement group, List<double> boundaries) {
    final color = theme.axisLineColor;
    final angle = coord.startAngle;
    final radian = angle * math.pi / 180;
    // Direction perpendicular to the radius axis (tangential direction).
    final dx = -math.sin(radian) * tickLength;
    final dy = -math.cos(radian) * tickLength;
    for (final fraction in boundaries) {
      final base = _pointAt(angle, _radiusOfFraction(fraction));
      group.add(_line(
        base,
        Offset(base.dx + dx, base.dy + dy),
        color,
        'axisTick',
      ));
    }
  }

  // ---------------------------------------------------------------- labels

  void _addAngleLabels(GroupElement group, List<_PolarTick> ticks) {
    final outer = coord.radius;
    if (outer <= 0) return;
    double? firstAngle;
    for (final tick in ticks) {
      if (tick.label.isEmpty) continue;
      final angle = _angleOfFraction(tick.fraction);
      // ECharts `AngleAxisView#fixedAngleOverlap`: when the circle is complete, the first and last ticks coincide,
      // so only one label is drawn, avoiding overlapping 0° / 360° text.
      if (firstAngle == null) {
        firstAngle = angle;
      } else if (_angleDistance(angle, firstAngle) < 1e-4) {
        continue;
      }
      final spec = _labelSpec(tick.label);
      final size = measurer.measure(spec);
      // ECharts angle-axis labels: `r + axisLabel.margin` (excluding tick length), with alignment
      // decided by quadrant: centered near the center axis line, otherwise aligned outward.
      final center = _pointAt(angle, outer + labelMargin);
      group.add(TextElement(
        id: 'axisLabel',
        measurer: measurer,
        spec: spec,
        offset: _clampTopLeft(
          _alignedTopLeft(center, size, outer),
          size,
        ),
      ));
    }
  }

  void _addRadiusLabels(GroupElement group, List<_PolarTick> ticks) {
    final angle = coord.startAngle;
    final radian = angle * math.pi / 180;
    // Labels sit on the left side of the axis line (the negative normal along the radius direction).
    final normal = Offset(-math.sin(radian), -math.cos(radian));
    for (final tick in ticks) {
      if (tick.label.isEmpty) continue;
      final spec = _labelSpec(tick.label);
      final size = measurer.measure(spec);
      final base = _pointAt(angle, _radiusOfFraction(tick.fraction));
      final anchor = base +
          normal * (tickLength + labelMargin) +
          Offset(-size.width / 2, -size.height / 2);
      group.add(TextElement(
        id: 'axisLabel',
        measurer: measurer,
        spec: spec,
        offset: _clampTopLeft(anchor, size),
      ));
    }
  }

  // ----------------------------------------------------------------- names

  void _addNames(GroupElement group) {
    final angleName = angleAxis.name;
    if (showAngleAxis && angleName != null && angleName.isNotEmpty) {
      final spec = _nameSpec(angleName);
      final size = measurer.measure(spec);
      // The angle-axis name lands at the **end of the axis**; when the circle is complete, the end points the same way as the start, so it is moved outward by one
      // text height to avoid overlapping the rotated radius-axis name.
      final angle = coord.endAngle;
      var radius = coord.radius + angleAxis.nameGap;
      if (_angleDistance(angle, coord.startAngle) < 15) {
        radius += size.height + 4;
      }
      final center = _pointAt(angle, radius);
      group.add(TextElement(
        id: 'axisName',
        measurer: measurer,
        spec: spec,
        offset:
            _clampTopLeft(_alignedTopLeft(center, size, coord.radius), size),
      ));
    }
    final radiusName = radiusAxis.name;
    if (showRadiusAxis && radiusName != null && radiusName.isNotEmpty) {
      final spec = _nameSpec(radiusName);
      final size = measurer.measure(spec);
      // The radius-axis name is placed along the `startAngle` ray and rotated with the axis line (ECharts'
      // `RadiusAxisView.layoutAxis` rotates the whole axis group by `startAngle`).
      final anchor = _pointAt(
        coord.startAngle,
        coord.radius + radiusAxis.nameGap,
      );
      final element = TextElement(
        id: 'axisName',
        measurer: measurer,
        spec: spec,
        offset: _clampTopLeft(
          Offset(
            anchor.dx - size.width / 2,
            anchor.dy - size.height / 2,
          ),
          size,
        ),
      );
      _rotateAround(element, anchor, coord.startAngle);
      group.add(element);
    }
  }

  // ---------------------------------------------------------------- helpers

  /// Math angle + pixel radius → point.
  Offset _pointAt(double angleDegrees, double radius) {
    final radian = angleDegrees * math.pi / 180;
    return Offset(
      coord.center.dx + radius * math.cos(radian),
      coord.center.dy - radius * math.sin(radian),
    );
  }

  /// Quadrant alignment of angle-axis labels / axis names (ECharts `AngleAxisView`):
  /// when the offset from the center axis line is less than 30% of the radius, center it; otherwise align away from the center.
  Offset _alignedTopLeft(Offset point, Size size, double radius) {
    if (radius <= 0) {
      return Offset(point.dx - size.width / 2, point.dy - size.height / 2);
    }
    final rx = (point.dx - coord.center.dx).abs() / radius;
    final ry = (point.dy - coord.center.dy).abs() / radius;
    final align = rx < 0.3
        ? 0
        : (point.dx > coord.center.dx ? 1 : -1); // 1: left, -1: right
    final verticalAlign = ry < 0.3
        ? 0
        : (point.dy > coord.center.dy ? 1 : -1); // 1: top, -1: bottom
    final dx = align == 0
        ? point.dx - size.width / 2
        : (align > 0 ? point.dx : point.dx - size.width);
    final dy = verticalAlign == 0
        ? point.dy - size.height / 2
        : (verticalAlign > 0 ? point.dy : point.dy - size.height);
    return Offset(dx, dy);
  }

  /// Shortest distance between two angles (degrees, `0..180`).
  static double _angleDistance(double a, double b) {
    var delta = (a - b).abs() % 360;
    if (delta > 180) delta = 360 - delta;
    return delta;
  }

  /// Rotates text around [center] (zrender positive angles are counterclockwise; the Flutter canvas y axis points down).
  static void _rotateAround(
    TextElement element,
    Offset center,
    double angleDegrees,
  ) {
    if (!angleDegrees.isFinite || angleDegrees.abs() < 1e-9) return;
    element.transform = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..rotateZ(-angleDegrees * math.pi / 180)
      ..translate(-center.dx, -center.dy);
  }

  Rect get _clampRect =>
      _chartRect ??
      Rect.fromCircle(
        center: coord.center,
        radius: coord.radius + tickLength + labelMargin + 24,
      );

  Offset _clampTopLeft(Offset topLeft, Size size) {
    final rect = _clampRect;
    if (!rect.width.isFinite ||
        !rect.height.isFinite ||
        rect.width <= 0 ||
        rect.height <= 0) {
      return topLeft;
    }
    final maxX = math.max(rect.left, rect.right - size.width);
    final maxY = math.max(rect.top, rect.bottom - size.height);
    return Offset(
      topLeft.dx.clamp(rect.left, maxX),
      topLeft.dy.clamp(rect.top, maxY),
    );
  }

  TextSpec _labelSpec(String text) => TextSpec(
        text: text,
        style: theme.textStyle.copyWith(color: theme.axisLabelColor),
      );

  TextSpec _nameSpec(String text) =>
      TextSpec(text: text, style: theme.textStyle);

  static String _formatLabel(String label, String? formatter) {
    if (formatter == null || formatter.isEmpty) return label;
    return formatter.replaceAll('{value}', label);
  }

  static PathElement _line(
    Offset from,
    Offset to,
    Color color,
    String id,
  ) {
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
    return PathElement(
      id: id,
      path: path,
      stroke: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineWidth,
      strokeWidth: lineWidth,
    );
  }

  static PathElement _filled(Path path, Color color, String id) {
    return PathElement(
      id: id,
      path: path,
      fill: Paint()
        ..color = color
        ..style = PaintingStyle.fill,
      strokeWidth: lineWidth,
    );
  }
}

/// Polar-axis tick: normalized position + display text.
class _PolarTick {
  const _PolarTick({required this.fraction, required this.label});

  final double fraction;
  final String label;
}
