import 'dart:math' as math;
import 'dart:ui'
    show
        BlurStyle,
        Color,
        MaskFilter,
        Offset,
        Paint,
        PaintingStyle,
        Path,
        Radius,
        Rect,
        RRect,
        Size;

import 'package:flutter/rendering.dart' show Matrix4;

import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';
import 'tooltip_content.dart';

/// The tooltip box's fixed geometry (technical design §4.4).
///
/// Constants only describe the parts that “do not change with the option”: corner radius, shadow blur radius, marker size,
/// marker-to-text gap, pointer offset. Colors / font size / padding / borders can be overridden by the option,
/// see [buildTooltip].
class TooltipRenderer {
  TooltipRenderer._();

  /// Box corner radius.
  static const double cornerRadius = 4;

  /// Shadow blur radius.
  static const double shadowBlur = 10;

  /// Shadow color (black at 20%).
  static const Color shadowColor = Color(0x33000000);

  /// Marker side length (dot diameter).
  static const double markerSize = 8;

  /// Horizontal gap between marker and text.
  static const double markerGap = 6;

  /// The box's default offset relative to the pointer; the opposite direction is taken when flipped.
  static const Offset offset = Offset(10, 10);
}

/// Builds the tooltip element tree; the returned group has not had `update()` called.
///
/// Structure (draw order): shadow → background / border → title → marker + text per row.
/// The box is first placed at the pointer's bottom-right `(10, 10)`; when it overflows right / bottom, it flips to left / top;
/// `tooltip.confine` (defaults to `true`) then clamps the whole box into [chartRect].
///
/// All text sizes go through [measurer]; colors / font size / borders / padding are overridden by the option,
/// with defaults aligned to the ECharts default theme. The `tooltip.formatter` result is already carried by
/// [TooltipContent.title]; this function does no string replacement.
GroupElement buildTooltip({
  required TooltipContent content,
  required Offset anchor,
  required Rect chartRect,
  required TextMeasurer measurer,
  required ThemeModel theme,
  required Map<String, dynamic> option,
}) {
  final tooltip = tooltipOptionOf(option);
  final textStyleOption = tooltip['textStyle'];
  final textStyleMap =
      textStyleOption is Map ? textStyleOption : const <Object?, Object?>{};
  final fontSize = _toDouble(textStyleMap['fontSize']) ?? 14;
  final textColor = parseColor(textStyleMap['color']) ?? theme.tooltipTextColor;
  final style = theme.textStyle.copyWith(color: textColor, fontSize: fontSize);

  // ECharts 6.1 default padding is 5, with a 1px border; the 8px padding of 5.x is no longer the default.
  final padding = _toDouble(tooltip['padding']) ?? 8;
  final borderWidth = _toDouble(tooltip['borderWidth']) ?? 1;
  final borderColor =
      parseColor(tooltip['borderColor']) ?? theme.tooltipBorderColor;
  final backgroundColor =
      parseColor(tooltip['backgroundColor']) ?? theme.tooltipBackground;
  final confine =
      tooltip['confine'] is bool ? tooltip['confine'] as bool : true;

  final titleText = content.title;
  final titleSpec = titleText != null && titleText.isNotEmpty
      ? TextSpec(text: titleText, style: style)
      : null;
  final titleSize = titleSpec == null ? Size.zero : measurer.measure(titleSpec);

  final rowTexts = <String>[
    for (final row in content.rows)
      row.name.isEmpty ? row.value : '${row.name}: ${row.value}',
  ];
  final rowSpecs = <TextSpec>[
    for (final text in rowTexts) TextSpec(text: text, style: style),
  ];
  final rowSizes = <Size>[
    for (final spec in rowSpecs) measurer.measure(spec),
  ];

  var textWidth = titleSize.width;
  for (final size in rowSizes) {
    final width =
        TooltipRenderer.markerSize + TooltipRenderer.markerGap + size.width;
    if (width > textWidth) textWidth = width;
  }
  final boxWidth = padding * 2 + textWidth;

  var contentHeight = titleSize.height;
  for (final size in rowSizes) {
    contentHeight += math.max(TooltipRenderer.markerSize, size.height);
  }
  final boxHeight = padding * 2 + contentHeight;

  var left = anchor.dx + TooltipRenderer.offset.dx;
  var top = anchor.dy + TooltipRenderer.offset.dy;
  if (left + boxWidth > chartRect.right) {
    left = anchor.dx - TooltipRenderer.offset.dx - boxWidth;
  }
  if (top + boxHeight > chartRect.bottom) {
    top = anchor.dy - TooltipRenderer.offset.dy - boxHeight;
  }
  if (confine) {
    left = _clampInside(left, boxWidth, chartRect.left, chartRect.right);
    top = _clampInside(top, boxHeight, chartRect.top, chartRect.bottom);
  }

  final group = GroupElement(id: 'tooltip')
    ..hitTestEnabled = false
    ..transform = Matrix4.translationValues(left, top, 0);

  final roundedRect = RRect.fromRectAndRadius(
    Rect.fromLTWH(0, 2, boxWidth, boxHeight),
    const Radius.circular(TooltipRenderer.cornerRadius),
  );
  group.add(PathElement(
    id: 'tooltip-shadow',
    path: Path()..addRRect(roundedRect),
    fill: Paint()
      ..color = TooltipRenderer.shadowColor
      ..maskFilter =
          const MaskFilter.blur(BlurStyle.normal, TooltipRenderer.shadowBlur),
  ));

  group.add(PathElement(
    id: 'tooltip-box',
    path: Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, boxWidth, boxHeight),
        const Radius.circular(TooltipRenderer.cornerRadius),
      )),
    fill: Paint()..color = backgroundColor,
    stroke: borderWidth > 0
        ? (Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke)
        : null,
    strokeWidth: borderWidth,
  ));

  if (titleSpec != null) {
    group.add(TextElement(
      id: 'tooltip-title',
      measurer: measurer,
      spec: titleSpec,
      offset: Offset(padding, padding),
    ));
  }

  var y = padding + titleSize.height;
  for (var i = 0; i < content.rows.length; i++) {
    final row = content.rows[i];
    final rowHeight = math.max(TooltipRenderer.markerSize, rowSizes[i].height);
    final markerTop = y + (rowHeight - TooltipRenderer.markerSize) / 2;
    group.add(PathElement(
      id: 'tooltip-row-marker',
      path: Path()
        ..addOval(Rect.fromLTWH(
          padding,
          markerTop,
          TooltipRenderer.markerSize,
          TooltipRenderer.markerSize,
        )),
      fill: Paint()
        ..color = row.color
        ..isAntiAlias = true,
    ));
    group.add(TextElement(
      id: 'tooltip-row-text',
      measurer: measurer,
      spec: rowSpecs[i],
      offset: Offset(
        padding + TooltipRenderer.markerSize + TooltipRenderer.markerGap,
        y + (rowHeight - rowSizes[i].height) / 2,
      ),
    ));
    y += rowHeight;
  }

  return group;
}

/// Clamps [value] into `[min, max - size]`; when the box is bigger than the range, it sticks to [min].
double _clampInside(double value, double size, double min, double max) {
  final upper = max - size;
  if (upper < min) return min;
  if (value < min) return min;
  if (value > upper) return upper;
  return value;
}

double? _toDouble(Object? value) {
  if (value is num && value.isFinite) return value.toDouble();
  return null;
}
