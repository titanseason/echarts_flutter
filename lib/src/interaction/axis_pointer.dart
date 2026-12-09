import 'dart:ui' show Color, Offset, Paint, Path, Radius, Rect, RRect;

import '../chart/chart_builder.dart';
import '../coord/cartesian_coord.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';
import 'tooltip_content.dart' show tooltipOptionOf;

/// The three forms of axisPointer (technical design §4.1).
enum _AxisPointerType { line, shadow, none }

/// Builds the axisPointer element tree; returns `null` when nothing needs to be drawn.
///
/// There are two position sources, choose one:
/// - [categoryIndex]: category-axis snapping, with the pointer at the category center and `shadow` taking the category bandwidth;
/// - [pixelX]: value / time / log axes follow the pointer’s x (no snapping), no bandwidth,
///   and `shadow` degrades to `line`.
///
/// Type resolution order: `tooltip.axisPointer.type` → top-level `axisPointer.type` →
/// default `line`; `none` returns `null`, and unknown values degrade to `line` (§8).
///
/// - `line`: a 1px vertical line through `plotRect`, colored at 60% opacity of `axisLineColor`;
/// - `shadow`: the current category’s bandwidth rectangle; when a category axis has no bandwidth (`boundaryGap: false`), it
///   degrades to `line`;
/// - Axis label: a `#6E7079` rounded background + white 12px text, centered under the x axis.
///
/// The returned group **does not participate in hit testing** (it does not cover series), and `update()` is not called;
/// after being attached to the overlay, the overlay refreshes it uniformly.
GroupElement? buildAxisPointer({
  required ChartBuilder builder,
  int? categoryIndex,
  double? pixelX,
  required String label,
  required TextMeasurer measurer,
  required ThemeModel theme,
  CartesainCoord? coord,
  bool xAxisOnTop = false,
}) {
  final target = coord ?? builder.cartesian;
  if (target == null) return null;

  final double centerX;
  final double? bandWidth;
  if (categoryIndex != null) {
    centerX = target.xToPixel(categoryIndex);
    bandWidth = target.xBandWidth;
  } else if (pixelX != null && pixelX.isFinite) {
    centerX = pixelX;
    bandWidth = null;
  } else {
    return null;
  }

  final type = _resolveType(builder.option);
  if (type == _AxisPointerType.none) return null;

  final group = GroupElement(id: 'axisPointer')..hitTestEnabled = false;
  if (type == _AxisPointerType.shadow && bandWidth != null && bandWidth > 0) {
    group.add(PathElement(
      id: 'axisPointer-shadow',
      path: Path()
        ..addRect(Rect.fromLTWH(
          centerX - bandWidth / 2,
          target.plotRect.top,
          bandWidth,
          target.plotRect.height,
        )),
      fill: Paint()..color = theme.axisLineColor.withOpacity(0.2),
    ));
  } else {
    group.add(PathElement(
      id: 'axisPointer-line',
      path: Path()
        ..moveTo(centerX, target.plotRect.top)
        ..lineTo(centerX, target.plotRect.bottom),
      stroke: Paint()..color = theme.axisLineColor.withOpacity(0.6),
      strokeWidth: 1,
    ));
  }

  final labelGroup = _buildAxisLabel(
    coord: target,
    chartRect: builder.chartRect,
    centerX: centerX,
    label: label,
    measurer: measurer,
    theme: theme,
    xAxisOnTop: xAxisOnTop,
  );
  if (labelGroup != null) group.add(labelGroup);

  return group;
}

/// Type resolution: tooltip level takes priority, top level is the fallback, unknown values become `line`.
_AxisPointerType _resolveType(Map<String, dynamic>? option) {
  final tooltip = tooltipOptionOf(option);
  final candidate =
      _rawType(tooltip['axisPointer']) ?? _rawType(option?['axisPointer']);
  switch (candidate) {
    case 'none':
      return _AxisPointerType.none;
    case 'shadow':
      return _AxisPointerType.shadow;
    case 'line':
    default:
      return _AxisPointerType.line;
  }
}

String? _rawType(Object? raw) {
  if (raw is! Map) return null;
  final type = raw['type'];
  return type is String ? type : null;
}

/// The value label on the axis: a dark-gray rounded background + white text, horizontally centered on the category center, below the plot area.
GroupElement? _buildAxisLabel({
  required CartesainCoord coord,
  required Rect chartRect,
  required double centerX,
  required String label,
  required TextMeasurer measurer,
  required ThemeModel theme,
  bool xAxisOnTop = false,
}) {
  if (label.isEmpty) return null;

  final style = theme.textStyle.copyWith(
    color: const Color(0xFFFFFFFF),
    fontSize: 12,
  );
  final textSize = measurer.measure(TextSpec(text: label, style: style));
  if (textSize.isEmpty) return null;

  const paddingX = 5.0;
  const paddingY = 3.0;
  final width = textSize.width + paddingX * 2;
  final height = textSize.height + paddingY * 2;

  var left = centerX - width / 2;
  if (chartRect.width > 0 && width <= chartRect.width) {
    left = left.clamp(chartRect.left, chartRect.right - width);
  }
  var top =
      xAxisOnTop ? coord.plotRect.top - height - 4 : coord.plotRect.bottom + 4;
  if (chartRect.height > 0 && height <= chartRect.height) {
    top = top.clamp(chartRect.top, chartRect.bottom - height);
  }

  final group = GroupElement(id: 'axisPointer-label');
  group.add(PathElement(
    id: 'axisPointer-label-bg',
    path: Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, width, height),
        const Radius.circular(2),
      )),
    fill: Paint()..color = const Color(0xFF6E7079),
  ));
  group.add(TextElement(
    id: 'axisPointer-label-text',
    measurer: measurer,
    spec: TextSpec(text: label, style: style),
    offset: Offset(left + paddingX, top + paddingY),
  ));
  return group;
}
