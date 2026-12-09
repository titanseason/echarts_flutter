import 'dart:ui' show Offset, Paint, PaintingStyle, Path;

import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show ThemeModel, parseColor;
import '../util/debug_warn.dart';
import 'category_scale.dart';
import 'parallel_coord.dart';
import 'tick.dart';

/// `ParallelCoord` + `ThemeModel` → the element tree of parallel-coordinate axes.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/axis/ParallelAxisView.ts` (one AxisBuilder per axis, the whole group
///   rotated π/2 and translated to pixel positions)
/// - `src/component/axis/AxisBuilder.ts` (axis line / tick / label placement)
///
/// **Invariants**
/// - Each axis has a fixed child order: splitLine → axisLine → axisTick → axisLabel →
///   axisName; ids match the cartesian axes (`splitLine` / `axisLine` / `axisTick` /
///   `axisLabel`), with an additional `parallelAxisName`.
/// - Axis lines hug `rect.top..rect.bottom`; ticks point **left**; labels sit on the
///   left side (right-aligned, vertically centered) except on the last axis, where they sit on the right — consistent with the rendering of ECharts' official
///   `parallel-simple` / `parallel-aqi` examples (ECharts flips the label direction
///   for the last axis).
/// - splitLine defaults to **off** (ECharts’ official parallel-coordinate examples draw no horizontal grid); with an explicit
///   `splitLine.show: true`, full-width horizontal lines are drawn per axis tick, deduplicated by pixel.
/// - Axis-name position is decided by `nameLocation` + `inverse`: `end` (default) at the top,
///   `start` at the bottom, swapped when `inverse: true`; `middle` sits at the axis midpoint.
/// - Colors only consume `axisLine.lineStyle.color` / `axisLabel.color` /
///   `splitLine.lineStyle.color` and `nameTextStyle.color`; unconfigured styles all
///   fall back to theme colors (rotation / rich text / shadows are outside the subset; see docs).
/// - The returned group has not had `update()` called; the caller refreshes it uniformly.
class ParallelAxisGeometryBuilder {
  /// Creates the builder.
  const ParallelAxisGeometryBuilder({
    required this.coord,
    required this.theme,
    required this.measurer,
  });

  /// Parallel coordinate system.
  final ParallelCoord coord;

  /// Source of colors.
  final ThemeModel theme;

  /// Text measurement entry point.
  final TextMeasurer measurer;

  /// Default axis line / tick line width (px).
  static const double lineWidth = 1;

  /// Default tick length (px).
  static const double tickLength = 5;

  /// Default gap between labels and the axis line (px).
  static const double labelMargin = 6;

  /// Default gap between the axis name and the axis endpoint (px).
  static const double nameGap = 15;

  /// Builds all parallel-axis elements.
  GroupElement build() {
    final group = GroupElement();
    final splitLineYs = <double>{};
    for (final axis in coord.axes) {
      if (axis.model.raw['show'] == false) continue;
      _addSplitLines(group, axis, splitLineYs);
    }
    for (final axis in coord.axes) {
      if (axis.model.raw['show'] == false) continue;
      _addAxisLine(group, axis);
      _addTicks(group, axis);
      _addLabels(group, axis);
      _addName(group, axis);
    }
    return group;
  }

  /// Horizontal grid lines: full-width straight lines per tick when `splitLine.show: true`.
  ///
  /// Each pixel height is drawn only once (ticks from several axes may coincide), avoiding deeper overlapping lines.
  void _addSplitLines(
    GroupElement group,
    ParallelAxisInstance axis,
    Set<double> seen,
  ) {
    final splitLine = _map(axis.model.raw['splitLine']);
    if (splitLine?['show'] != true) return;
    final style = _map(splitLine?['lineStyle']);
    final color = (parseColor(style?['color']) ?? theme.splitLineColor)
        .withOpacity(_opacity(style?['opacity']) ?? 1.0);
    final width = _positive(_asDouble(style?['width'])) ?? lineWidth;
    final dashed = style?['type'] == 'dashed';
    for (final tick in _ticks(axis)) {
      final y = _crisp(_yFor(axis, tick.value));
      if (!y.isFinite || !seen.add(y)) continue;
      final path = dashed
          ? _dashedHorizontal(y, coord.rect.left, coord.rect.right)
          : (Path()
            ..moveTo(coord.rect.left, y)
            ..lineTo(coord.rect.right, y));
      group.add(PathElement(
        id: 'splitLine',
        path: path,
        stroke: Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
        strokeWidth: width,
      ));
    }
  }

  void _addAxisLine(GroupElement group, ParallelAxisInstance axis) {
    final axisLine = _map(axis.model.raw['axisLine']);
    if (axisLine?['show'] == false) return;
    final style = _map(axisLine?['lineStyle']);
    final color = (parseColor(style?['color']) ?? theme.axisLineColor)
        .withOpacity(_opacity(style?['opacity']) ?? 1.0);
    final width = _positive(_asDouble(style?['width'])) ?? lineWidth;
    final x = _crisp(axis.x);
    group.add(PathElement(
      id: 'axisLine',
      path: Path()
        ..moveTo(x, coord.rect.top)
        ..lineTo(x, coord.rect.bottom),
      stroke: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
      strokeWidth: width,
    ));
  }

  void _addTicks(GroupElement group, ParallelAxisInstance axis) {
    final axisTick = _map(axis.model.raw['axisTick']);
    if (axisTick?['show'] == false) return;
    final style = _map(axisTick?['lineStyle']);
    final color = (parseColor(style?['color']) ?? theme.axisLineColor)
        .withOpacity(_opacity(style?['opacity']) ?? 1.0);
    final width = _positive(_asDouble(style?['width'])) ?? lineWidth;
    final length = _positive(_asDouble(axisTick?['length'])) ?? tickLength;
    final x = _crisp(axis.x);
    // Category-axis ticks are drawn on band boundaries (offset from labels); value-axis ticks are drawn on each tick value.
    final fractions = axis.isCategory
        ? axis.categoryBoundaries
        : <double>[
            for (final tick in axis.scale.ticks())
              if (axis.normalize(tick.value) case final double t) t,
          ];
    for (final t in fractions) {
      final y = _crisp(_yForFraction(axis, t));
      if (!y.isFinite) continue;
      group.add(PathElement(
        id: 'axisTick',
        path: Path()
          ..moveTo(x - length, y)
          ..lineTo(x, y),
        stroke: Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
        strokeWidth: width,
      ));
    }
  }

  /// Tick labels: on the left side of the axis line except for the last axis, which uses the right side.
  void _addLabels(GroupElement group, ParallelAxisInstance axis) {
    final axisLabel = _map(axis.model.raw['axisLabel']);
    if (axisLabel?['show'] == false) return;
    final base = theme.textStyle;
    final style = base.copyWith(
      color: parseColor(axisLabel?['color']) ?? theme.axisLabelColor,
      fontSize: _asDouble(axisLabel?['fontSize']) ?? base.fontSize,
    );
    final formatter = axisLabel?['formatter'];
    final template =
        formatter is String && formatter.isNotEmpty ? formatter : null;
    if (formatter != null && formatter is! String) {
      debugWarn(
        'parallel axisLabel.formatter only supports a string template; the '
        'callback was ignored and raw tick labels are used.',
        key: 'parallel.axisLabel.formatter',
      );
    }
    final margin = _asDouble(axisLabel?['margin']) ?? labelMargin;
    final onRight = axis.index == coord.axes.length - 1;
    for (final tick in _ticks(axis)) {
      if (tick.label.isEmpty) continue;
      final text = template == null
          ? tick.label
          : template.replaceAll('{value}', tick.label);
      final spec = TextSpec(text: text, style: style);
      final size = measurer.measure(spec);
      final y = _yFor(axis, tick.value);
      if (!y.isFinite) continue;
      final left = onRight
          ? axis.x + tickLength + margin
          : axis.x - tickLength - margin - size.width;
      group.add(TextElement(
        id: 'axisLabel',
        measurer: measurer,
        spec: spec,
        offset: Offset(left, y - size.height / 2),
      ));
    }
  }

  /// Axis names: `nameLocation` decides top / bottom / midpoint, horizontally centered on the axis line.
  void _addName(GroupElement group, ParallelAxisInstance axis) {
    final name = axis.model.name;
    if (name == null || name.isEmpty) return;
    final nameStyle = _map(axis.model.raw['nameTextStyle']);
    final base = theme.textStyle;
    final style = base.copyWith(
      // ECharts parallel-coordinate axis names reuse the axis labels' neutral color, not the global text color.
      color: parseColor(nameStyle?['color']) ?? theme.axisLabelColor,
      fontSize: _asDouble(nameStyle?['fontSize']) ?? base.fontSize,
    );
    final spec = TextSpec(text: name, style: style);
    final size = measurer.measure(spec);
    final gapRaw = _asDouble(axis.model.raw['nameGap']);
    final gap = gapRaw != null && gapRaw >= 0 ? gapRaw : nameGap;
    final location = _resolvedNameLocation(axis);
    final double top;
    switch (location) {
      case 'start':
        top = coord.rect.bottom + gap;
      case 'middle':
        top = coord.rect.center.dy - size.height / 2;
      case 'end':
      default:
        top = coord.rect.top - gap - size.height;
    }
    group.add(TextElement(
      id: 'parallelAxisName',
      measurer: measurer,
      spec: spec,
      offset: Offset(axis.x - size.width / 2, top),
    ));
  }

  /// Axis-name position: with `inverse`, `start` / `end` swap (`start` = the axis start).
  static String _resolvedNameLocation(ParallelAxisInstance axis) {
    final declared = axis.model.nameLocation;
    if (declared == 'middle') return 'middle';
    final end = declared != 'start';
    if (!axis.model.inverse) return end ? 'end' : 'start';
    return end ? 'start' : 'end';
  }

  /// This axis's ticks: one per category for category axes; scale ticks for value axes.
  List<Tick> _ticks(ParallelAxisInstance axis) => axis.isCategory
      ? (axis.scale as CategoryScale).ticks()
      : axis.scale.ticks();

  /// Tick value → pixel y coordinate; out-of-range / non-finite values return `NaN` (skipped by callers).
  double _yFor(ParallelAxisInstance axis, num value) {
    final t = axis.normalize(value);
    if (t == null || !t.isFinite) return double.nan;
    return _yForFraction(axis, t);
  }

  /// Axis ratio `0..1` → pixel y coordinate (`inverse` flips the direction).
  double _yForFraction(ParallelAxisInstance axis, double t) {
    if (!t.isFinite) return double.nan;
    return axis.model.inverse
        ? coord.rect.top + t * coord.rect.height
        : coord.rect.bottom - t * coord.rect.height;
  }

  /// Dashed line: cut into independent segments of 4px solid / 4px gap (same approximation as single-axis).
  static Path _dashedHorizontal(double y, double left, double right) {
    const dash = 4.0;
    const gap = 4.0;
    final path = Path();
    var x = left;
    while (x < right) {
      final end = (x + dash).clamp(left, right);
      path
        ..moveTo(x, y)
        ..lineTo(end, y);
      x = end + gap;
    }
    return path;
  }

  static double _crisp(double value) => value.floorToDouble() + 0.5;

  static Map<String, dynamic>? _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static double? _positive(double? value) =>
      value != null && value.isFinite && value > 0 ? value : null;

  static double? _opacity(Object? value) {
    final number = _asDouble(value);
    if (number == null || !number.isFinite) return null;
    return number.clamp(0.0, 1.0).toDouble();
  }
}
