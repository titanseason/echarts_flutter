import 'dart:ui' show Offset, Paint, PaintingStyle, Path;

import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart' show ThemeModel, parseColor;
import 'axis_model.dart' show AxisType;
import 'single_axis.dart';
import 'tick.dart';

/// `SingleAxisCoord` + `ThemeModel` → a single-axis element tree (axis line / ticks / labels /
/// splitLine).
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/axis/SingleAxisView.ts` (single-axis line / ticks / labels)
/// - `src/component/axis/AxisBuilder.ts` (basic placement of axis lines, ticks, labels)
///
/// **Invariants**
/// - Only draws a horizontal axis; with `position: 'top'`, the axis line is at the top of the rectangle and labels above it, otherwise
///   at the bottom / below.
/// - Child order is fixed: splitLine → axisLine → axisTick → axisLabel; ids match the cartesian
///   axes (`splitLine` / `axisLine` / `axisTick` / `axisLabel`), so the widget layer's “axis elements do not participate in emphasis” check
///   needs no new branch.
/// - Colors come only from the theme; `singleAxis.axisLabel.*` styles (color / font size / rotation) and
///   `axisPointer` are outside this subset, as documented.
/// - The returned group has not had `update()` called; the caller refreshes it uniformly.
class SingleAxisGeometryBuilder {
  /// Creates the builder.
  const SingleAxisGeometryBuilder({
    required this.coord,
    required this.theme,
    required this.measurer,
  });

  /// Horizontal single-axis coordinate.
  final SingleAxisCoord coord;

  /// Source of colors.
  final ThemeModel theme;

  /// Text measurement entry point.
  final TextMeasurer measurer;

  /// Axis line / tick line width (px).
  static const double lineWidth = 1;

  /// Tick length (px).
  static const double tickLength = 5;

  /// Gap between labels and the axis line (px).
  static const double labelMargin = 8;

  /// Builds the axis element group.
  GroupElement build() {
    final group = GroupElement();
    final model = coord.model;
    if (!model.show) return group;

    final axisY = model.position == 'top' ? coord.rect.top : coord.rect.bottom;
    final splitLine = _map(model.raw['splitLine']);
    final showSplitLine = splitLine?['show'] as bool? ??
        (model.type == AxisType.value || model.type == AxisType.time);
    if (showSplitLine) _addSplitLines(group, splitLine, axisY);

    _addAxisLine(group, axisY);
    _addTicks(group, axisY);

    final axisLabel = _map(model.raw['axisLabel']);
    final showLabels = axisLabel?['show'] != false;
    if (showLabels) _addLabels(group, axisLabel, axisY);
    return group;
  }

  void _addSplitLines(
    GroupElement group,
    Map<String, dynamic>? splitLine,
    double axisY,
  ) {
    final style = _map(splitLine?['lineStyle']);
    final color = (parseColor(style?['color']) ?? theme.splitLineColor)
        .withOpacity(_opacity(style?['opacity']) ?? 1.0);
    final dashed = style?['type'] == 'dashed';
    for (final x in coord.tickCoords()) {
      final path = dashed
          ? _dashedVertical(x, coord.rect.top, coord.rect.bottom)
          : (Path()
            ..moveTo(_crisp(x), coord.rect.top)
            ..lineTo(_crisp(x), coord.rect.bottom));
      group.add(PathElement(
        id: 'splitLine',
        path: path,
        stroke: Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth,
        strokeWidth: lineWidth,
      ));
    }
  }

  void _addAxisLine(GroupElement group, double axisY) {
    final path = Path()
      ..moveTo(coord.rect.left, _crisp(axisY))
      ..lineTo(coord.rect.right, _crisp(axisY));
    group.add(PathElement(
      id: 'axisLine',
      path: path,
      stroke: Paint()
        ..color = theme.axisLineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineWidth,
      strokeWidth: lineWidth,
    ));
  }

  void _addTicks(GroupElement group, double axisY) {
    final axisTick = _map(coord.model.raw['axisTick']);
    if (axisTick?['show'] == false) return;
    final direction = coord.model.position == 'top' ? -1.0 : 1.0;
    for (final value in coord.tickCoords()) {
      final x = _crisp(value);
      final path = Path()
        ..moveTo(x, axisY)
        ..lineTo(x, axisY + direction * tickLength);
      group.add(PathElement(
        id: 'axisTick',
        path: path,
        stroke: Paint()
          ..color = theme.axisLineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth,
        strokeWidth: lineWidth,
      ));
    }
  }

  void _addLabels(
    GroupElement group,
    Map<String, dynamic>? axisLabel,
    double axisY,
  ) {
    final style = theme.textStyle.copyWith(color: theme.axisLabelColor);
    final formatter = axisLabel?['formatter'];
    final template =
        formatter is String && formatter.isNotEmpty ? formatter : null;
    final band = coord.bandWidth;
    final ticks = coord.ticks;
    for (final tick in ticks) {
      if (tick.label.isEmpty) continue;
      final text = template == null
          ? tick.label
          : template.replaceAll('{value}', tick.label);
      final spec = TextSpec(text: text, style: style);
      final size = measurer.measure(spec);
      // Band-axis labels land at category centers; continuous-axis labels land at tick-value pixels.
      final center =
          band == null ? coord.xToPixel(tick.value) : _bandCenter(tick);
      final top = coord.model.position == 'top'
          ? axisY - tickLength - labelMargin - size.height
          : axisY + tickLength + labelMargin;
      group.add(TextElement(
        id: 'axisLabel',
        measurer: measurer,
        spec: spec,
        offset: Offset(center - size.width / 2, top),
      ));
    }
  }

  double _bandCenter(Tick tick) {
    final index = tick.value.toDouble();
    final band = coord.bandWidth ?? 0;
    final anchor = coord.model.inverse ? coord.rect.right : coord.rect.left;
    final step = coord.model.inverse ? -band : band;
    return anchor + (index + 0.5) * step;
  }

  /// Dashed line: cut into independent segments of 4px solid / 4px gap (a minimal approximation of zrender dashed).
  static Path _dashedVertical(double x, double top, double bottom) {
    const dash = 4.0;
    const gap = 4.0;
    final path = Path();
    var y = top;
    while (y < bottom) {
      final end = (y + dash).clamp(top, bottom);
      path
        ..moveTo(_crisp(x), y)
        ..lineTo(_crisp(x), end);
      y = end + gap;
    }
    return path;
  }

  static double _crisp(double value) => value.floorToDouble() + 0.5;

  static Map<String, dynamic>? _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _opacity(Object? value) {
    final number = value is num
        ? value.toDouble()
        : (value is String ? double.tryParse(value.trim()) : null);
    if (number == null || !number.isFinite) return null;
    return number.clamp(0.0, 1.0).toDouble();
  }
}
