import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path;

import 'package:flutter/painting.dart' show FontWeight, TextStyle;
import 'package:flutter/rendering.dart' show Matrix4;

import '../coord/calendar_coord.dart';
import '../coord/calendar_date.dart';
import '../coord/calendar_model.dart';
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';

/// Calendar background layer: day cells + month split lines + weekday /
/// month / year labels (SP6-B4).
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/component/calendar/CalendarView.ts#_renderDayRect`
/// - `src/component/calendar/CalendarView.ts#_renderLines`
/// - `src/component/calendar/CalendarView.ts#_renderMonthText` / `_renderWeekText`
/// - `src/component/calendar/CalendarView.ts#_renderYearText`
///
/// **Invariants**
/// - Stable primitive ids: `calendar-day` / `calendar-splitLine` /
///   `calendar-dayLabel` / `calendar-monthLabel` / `calendar-yearLabel`,
///   for easy testing and debugging.
/// - The whole group has `hitTestEnabled = false`: the calendar is a
///   background decoration and must not steal series hover / tooltip hits.
/// - All text goes through [TextMeasurer]; colors / font sizes merge as
///   `label > theme`.
/// - Only reads [CalendarCoord]; never modifies any input.
///
/// **Known deviations**
/// - `monthLabel.align` only affects horizontal placement; vertically it is
///   always centered on the month span.
/// - Year-label rotation / alignment follow the ECharts behavior, but the
///   label's `padding` / `backgroundColor` / `border*` are not implemented.
class CalendarComponentBuilder {
  /// Creates the builder.
  CalendarComponentBuilder({
    required this.coord,
    required this.theme,
    required this.measurer,
  });

  /// Calendar coordinates (provides the range, cells, and label spans).
  final CalendarCoord coord;

  /// Color / font fallback.
  final ThemeModel theme;

  /// Text measurement entry point.
  final TextMeasurer measurer;

  /// Builds the background layer; the caller mounts it on `ChartLayer.background` and calls `update()`.
  GroupElement build() {
    final group = GroupElement(id: 'calendar')..hitTestEnabled = false;
    _addDayRects(group);
    _addSplitLines(group);
    _addDayLabels(group);
    _addMonthLabels(group);
    _addYearLabel(group);
    return group;
  }

  /// Day cells: one rectangle per day in the range.
  void _addDayRects(GroupElement group) {
    if (coord.cellWidth <= 0 || coord.cellHeight <= 0) return;
    final fillColor = coord.model.itemColor ?? theme.backgroundColor;
    final borderColor = coord.model.itemBorderColor ?? _tokens.itemBorderColor;
    final borderWidth = coord.model.itemBorderWidth;
    final fill = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final stroke = borderWidth > 0
        ? (Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke)
        : null;
    for (final date in coord.days) {
      final rect = coord.cellRect(date);
      if (rect == null) continue;
      group.add(PathElement(
        id: 'calendar-day',
        path: Path()..addRect(rect),
        fill: fill,
        stroke: stroke,
        strokeWidth: borderWidth,
      ));
    }
  }

  /// Month split lines + outer border.
  ///
  /// Each term (the range start of the first month / the 1st of each later
  /// month) draws a polyline along that week's cells, aligned with ECharts
  /// `CalendarView#_renderLines`; the closing edge of the last term is
  /// drawn on the full-week boundary per [CalendarMonthSpan.endWeek]
  /// (`endWeek == weeks`).
  void _addSplitLines(GroupElement group) {
    final model = coord.model;
    if (!model.splitLineShow || model.splitLineWidth <= 0) return;
    if (coord.rect.width <= 0 || coord.rect.height <= 0) return;
    final color = model.splitLineColor ?? theme.axisLineColor;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = model.splitLineWidth;

    for (final span in coord.monthSpans) {
      final points = calendarMonthLinePoints(coord, span.firstDay);
      if (points.length < 2) continue;
      final line = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        line.lineTo(point.dx, point.dy);
      }
      group.add(PathElement(
        id: 'calendar-splitLine',
        path: line,
        stroke: paint,
        strokeWidth: model.splitLineWidth,
      ));
    }

    if (coord.monthSpans.isNotEmpty) {
      final closing = _weekBoundary(coord.monthSpans.last.endWeek);
      if (closing != null) {
        group.add(PathElement(
          id: 'calendar-splitLine',
          path: closing,
          stroke: paint,
          strokeWidth: model.splitLineWidth,
        ));
      }
    }

    // The top / bottom (horizontal) or left / right (vertical) closing edges drawn by ECharts `_getEdgesPoints`.
    final horizontal = model.orient == CalendarOrient.horizontal;
    final Path edge;
    if (horizontal) {
      edge = Path()
        ..moveTo(coord.rect.left, coord.rect.top)
        ..lineTo(coord.rect.right, coord.rect.top)
        ..moveTo(coord.rect.left, coord.rect.bottom)
        ..lineTo(coord.rect.right, coord.rect.bottom);
    } else {
      edge = Path()
        ..moveTo(coord.rect.left, coord.rect.top)
        ..lineTo(coord.rect.left, coord.rect.bottom)
        ..moveTo(coord.rect.right, coord.rect.top)
        ..lineTo(coord.rect.right, coord.rect.bottom);
    }
    group.add(PathElement(
      id: 'calendar-splitLine',
      path: edge,
      stroke: paint,
      strokeWidth: model.splitLineWidth,
    ));
  }

  /// The boundary line of week [week] (vertical when horizontal, horizontal when vertical).
  Path? _weekBoundary(int week) {
    final rect = coord.rect;
    if (coord.model.orient == CalendarOrient.horizontal) {
      final x = rect.left + week * coord.cellWidth;
      if (!x.isFinite || x < rect.left - 0.5 || x > rect.right + 0.5) {
        return null;
      }
      return Path()
        ..moveTo(x, rect.top)
        ..lineTo(x, rect.bottom);
    }
    final y = rect.top + week * coord.cellHeight;
    if (!y.isFinite || y < rect.top - 0.5 || y > rect.bottom + 0.5) {
      return null;
    }
    return Path()
      ..moveTo(rect.left, y)
      ..lineTo(rect.right, y);
  }

  /// Weekday labels: on the left / right when horizontal, on the top / bottom when vertical.
  void _addDayLabels(GroupElement group) {
    final label = coord.model.dayLabel;
    if (!label.show) return;
    final margin = label.margin.resolve(_minCell);
    final style = _labelStyle(
      label,
      fallbackColor: theme.axisLabelColor,
      fallbackSize: theme.textStyle.fontSize ?? 12,
    );
    final horizontal = coord.model.orient == CalendarOrient.horizontal;
    final atStart = label.position != 'end';
    final names = label.namesFor(coord.locale);
    for (var i = 0; i < 7; i++) {
      final name = names[(i + label.firstDay) % 7];
      final Offset anchor;
      final String align;
      final String verticalAlign;
      if (horizontal) {
        anchor = Offset(
          atStart ? coord.rect.left - margin : coord.rect.right + margin,
          coord.rect.top + (i + 0.5) * coord.cellHeight,
        );
        align = atStart ? 'right' : 'left';
        verticalAlign = 'middle';
      } else {
        anchor = Offset(
          coord.rect.left + (i + 0.5) * coord.cellWidth,
          atStart ? coord.rect.top - margin : coord.rect.bottom + margin,
        );
        align = 'center';
        verticalAlign = atStart ? 'bottom' : 'top';
      }
      _addText(
        group,
        id: 'calendar-dayLabel',
        text: name,
        style: style,
        anchor: anchor,
        align: align,
        verticalAlign: verticalAlign,
      );
    }
  }

  /// Month labels: on the top / bottom and centered on the month span when horizontal; on the left / right when vertical.
  void _addMonthLabels(GroupElement group) {
    final label = coord.model.monthLabel;
    if (!label.show) return;
    final margin = label.margin.resolve(_minCell);
    final style = _labelStyle(
      label,
      fallbackColor: theme.axisLabelColor,
      fallbackSize: theme.textStyle.fontSize ?? 12,
    );
    final horizontal = coord.model.orient == CalendarOrient.horizontal;
    final atStart = label.position != 'end';
    final names = label.namesFor(coord.locale);
    for (final span in coord.monthSpans) {
      final name = names[(span.month - 1) % 12];
      final Offset anchor;
      final String align;
      final String verticalAlign;
      if (horizontal) {
        final center = coord.rect.left + span.centerWeek * coord.cellWidth;
        final x = switch (label.align) {
          'left' => coord.rect.left + span.startWeek * coord.cellWidth,
          'right' => coord.rect.left + span.endWeek * coord.cellWidth,
          _ => center,
        };
        anchor = Offset(
          x.clamp(coord.rect.left, coord.rect.right).toDouble(),
          atStart ? coord.rect.top - margin : coord.rect.bottom + margin,
        );
        align = label.align ?? 'center';
        verticalAlign = atStart ? 'bottom' : 'top';
      } else {
        final y = (coord.rect.top + span.centerWeek * coord.cellHeight)
            .clamp(coord.rect.top, coord.rect.bottom)
            .toDouble();
        anchor = Offset(
          atStart ? coord.rect.left - margin : coord.rect.right + margin,
          y,
        );
        align = atStart ? 'right' : 'left';
        verticalAlign = 'middle';
      }
      _addText(
        group,
        id: 'calendar-monthLabel',
        text: name,
        style: style,
        anchor: anchor,
        align: align,
        verticalAlign: verticalAlign,
      );
    }
  }

  /// Year label: on the left by default when horizontal (rotated 90° counter-clockwise), on the top by default when vertical.
  void _addYearLabel(GroupElement group) {
    final label = coord.model.yearLabel;
    if (!label.show) return;
    final margin = label.margin.resolve(_minCell);
    final style = _labelStyle(
      label,
      fallbackColor: _tokens.yearLabelColor,
      fallbackSize: 20,
      fallbackWeight: FontWeight.w700,
      fallbackFamily: 'sans-serif',
    );
    final startYear = coord.model.start.year;
    final endYear = coord.model.end.year;
    final text = startYear == endYear ? '$startYear' : '$startYear-$endYear';
    final horizontal = coord.model.orient == CalendarOrient.horizontal;
    final position = label.position ?? (horizontal ? 'left' : 'top');

    switch (position) {
      case 'top':
        _addText(
          group,
          id: 'calendar-yearLabel',
          text: text,
          style: style,
          anchor: Offset(coord.rect.center.dx, coord.rect.top - margin),
          align: 'center',
          verticalAlign: 'bottom',
        );
      case 'bottom':
        _addText(
          group,
          id: 'calendar-yearLabel',
          text: text,
          style: style,
          anchor: Offset(coord.rect.center.dx, coord.rect.bottom + margin),
          align: 'center',
          verticalAlign: 'top',
        );
      case 'right':
        _addRotatedYearLabel(
          group,
          text: text,
          style: style,
          center: Offset(
            coord.rect.right + margin + _measureHeight(style, text) / 2,
            coord.rect.center.dy,
          ),
        );
      case 'left':
      default:
        _addRotatedYearLabel(
          group,
          text: text,
          style: style,
          center: Offset(
            coord.rect.left - margin - _measureHeight(style, text) / 2,
            coord.rect.center.dy,
          ),
        );
    }
  }

  /// Left / right year labels: rotated 90° counter-clockwise around the text center.
  ///
  /// Vertical text reads bottom-to-top (rotation -π/2); `+π/2` would make
  /// the year read bottom-to-top in reverse order.
  void _addRotatedYearLabel(
    GroupElement group, {
    required String text,
    required TextStyle style,
    required Offset center,
  }) {
    final spec = TextSpec(text: text, style: style);
    final size = measurer.measure(spec);
    final element = TextElement(
      id: 'calendar-yearLabel',
      measurer: measurer,
      spec: spec,
      offset: center - Offset(size.width / 2, size.height / 2),
    );
    element.transform = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..rotateZ(-math.pi / 2)
      ..translate(-center.dx, -center.dy);
    group.add(element);
  }

  double _measureHeight(TextStyle style, String text) =>
      measurer.measure(TextSpec(text: text, style: style)).height;

  /// Axis-aligned text: first place the bounding box at [anchor] using align / verticalAlign.
  void _addText(
    GroupElement group, {
    required String id,
    required String text,
    required TextStyle style,
    required Offset anchor,
    required String align,
    required String verticalAlign,
  }) {
    final spec = TextSpec(text: text, style: style);
    final size = measurer.measure(spec);
    final x = switch (align) {
      'center' => anchor.dx - size.width / 2,
      'right' => anchor.dx - size.width,
      _ => anchor.dx,
    };
    final y = switch (verticalAlign) {
      'middle' => anchor.dy - size.height / 2,
      'bottom' => anchor.dy - size.height,
      _ => anchor.dy,
    };
    group.add(TextElement(
      id: id,
      measurer: measurer,
      spec: spec,
      offset: Offset(x, y),
    ));
  }

  /// Label style: explicit fields > theme fallback.
  TextStyle _labelStyle(
    CalendarLabel label, {
    required Color fallbackColor,
    required double fallbackSize,
    FontWeight? fallbackWeight,
    String? fallbackFamily,
  }) {
    return theme.textStyle.copyWith(
      color: label.color ?? fallbackColor,
      fontSize: label.fontSize ?? fallbackSize,
      fontWeight: label.fontWeight ?? fallbackWeight,
      fontFamily: label.fontFamily ?? fallbackFamily,
    );
  }

  double get _minCell => math.min(coord.cellWidth, coord.cellHeight);

  CalendarThemeTokens get _tokens => CalendarThemeTokens.of(theme);
}

/// Polyline points of the week containing a month term (internal API, shared by rendering and unit tests).
///
/// Ported from ECharts `CalendarView#_getLinePointsOfOneWeek`: 7 consecutive
/// days starting at [term], each contributing two points, `tl` and `bl`
/// (horizontal) / `tr` (vertical), so the polyline steps week by week along
/// cell boundaries instead of running as one straight line through a whole
/// column / row.
///
/// The return order matches the ECharts `points[2 * day]` slots: emitted in
/// ascending weekday-slot order rather than the `term + i` time order. A
/// mid-month term therefore draws the first days of the next week first and
/// then the last days of the current week, forming a right-angle step at the
/// week boundary (instead of cutting diagonally across the calendar).
List<Offset> calendarMonthLinePoints(
  CalendarCoord coord,
  CalendarDateInfo term,
) {
  final horizontal = coord.model.orient == CalendarOrient.horizontal;
  final slots = List<Offset?>.filled(14, null);
  for (var i = 0; i < 7; i++) {
    final date = term.addDays(i);
    final rect = coord.cellRectAt(coord.weekOf(date), coord.weekdayOf(date));
    final slot = 2 * coord.weekdayOf(date);
    slots[slot] = rect.topLeft;
    slots[slot + 1] = horizontal ? rect.bottomLeft : rect.topRight;
  }
  return <Offset>[
    for (final point in slots)
      if (point != null) point,
  ];
}
