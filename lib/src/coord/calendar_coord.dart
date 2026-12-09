import 'dart:ui' show Locale, Offset, Rect;

import 'calendar_date.dart';
import 'calendar_model.dart';

/// Calendar coordinate system: dates → calendar-cell pixels (SP6-B4).
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/calendar/Calendar.ts#dataToPoint`
/// - `src/coord/calendar/Calendar.ts#_update` (layout and cellSize = auto)
/// - `src/coord/calendar/Calendar.ts#_getRangeInfo` (week count / week indices)
///
/// **Invariants**
/// - Horizontal: `x = rect.left + (week + 0.5) * cellWidth`,
///   `y = rect.top + (weekday + 0.5) * cellHeight`; vertical swaps x / y.
/// - `week` starts at 0, beginning at the `firstDay` of the week containing the range start date; `weekday` is
///   the 0..6 index relative to `dayLabel.firstDay` (Sunday = 0).
/// - Dates outside `[start, end]` return `null`: ECharts returns NaN when clamping,
///   and both mean “do not draw”, but `null` does not pollute downstream rectangle / hit computations.
/// - Cell sizes derive from `cellSize` or the layout rectangle; layout only depends on the whole canvas rectangle and does not consume
///   the `grid` insets (the calendar is a standalone component).
///
/// **Layering**: only depends on `dart:ui`'s `Offset` / `Rect`, not on Widget.
class CalendarCoord {
  CalendarCoord._({
    required this.model,
    required this.locale,
    required this.rect,
    required this.cellWidth,
    required this.cellHeight,
    required this.weeks,
    required this.startDay,
    required this.dayCount,
  });

  /// Computes the pixel layout from [model], the whole-canvas [chartRect], and the label [locale].
  factory CalendarCoord.layout({
    required CalendarModel model,
    required Rect chartRect,
    Locale locale = const Locale('en'),
  }) {
    final startDay = _relativeWeekday(model.start, model.dayLabel.firstDay);
    final dayCount = model.end.epochDay - model.start.epochDay + 1;
    final weeks = ((startDay + dayCount + 6) ~/ 7).clamp(1, 1 << 30);
    final horizontal = model.orient == CalendarOrient.horizontal;
    final columns = horizontal ? weeks : 7;
    final rows = horizontal ? 7 : weeks;
    final layout = model.layout;
    final chartWidth = chartRect.width.isFinite ? chartRect.width : 0.0;
    final chartHeight = chartRect.height.isFinite ? chartRect.height : 0.0;

    // Consistent with ECharts: when width / (left + right) is computable, an explicit cellSize degrades to
    // auto; otherwise an explicit cellSize derives the layout width/height in reverse.
    final widthFromBox = layout.widthFromBox;
    final heightFromBox = layout.heightFromBox;

    final width = widthFromBox
        ? _resolveWidth(layout, chartWidth)
        : (model.cellWidth != null
            ? model.cellWidth! * columns
            : _resolveWidth(layout, chartWidth));
    final height = heightFromBox
        ? _resolveHeight(layout, chartHeight)
        : (model.cellHeight != null
            ? model.cellHeight! * rows
            : _resolveHeight(layout, chartHeight));

    final resolvedWidth = _finiteNonNegative(width);
    final resolvedHeight = _finiteNonNegative(height);
    final cellWidth = widthFromBox
        ? (columns == 0 ? 0.0 : resolvedWidth / columns)
        : (model.cellWidth ?? (columns == 0 ? 0.0 : resolvedWidth / columns));
    final cellHeight = heightFromBox
        ? (rows == 0 ? 0.0 : resolvedHeight / rows)
        : (model.cellHeight ?? (rows == 0 ? 0.0 : resolvedHeight / rows));

    final left = _resolveLeft(layout, chartWidth, resolvedWidth);
    final top = _resolveTop(layout, chartHeight, resolvedHeight);

    return CalendarCoord._(
      model: model,
      locale: locale,
      rect: Rect.fromLTWH(
        chartRect.left + left,
        chartRect.top + top,
        resolvedWidth,
        resolvedHeight,
      ),
      cellWidth: _finiteNonNegative(cellWidth),
      cellHeight: _finiteNonNegative(cellHeight),
      weeks: weeks,
      startDay: startDay,
      dayCount: dayCount,
    );
  }

  /// The parsed calendar option.
  final CalendarModel model;

  /// Language used for calendar labels (weekday / month default names).
  final Locale locale;

  /// Calendar grid rectangle (excluding labels).
  final Rect rect;

  /// Cell width (px).
  final double cellWidth;

  /// Cell height (px).
  final double cellHeight;

  /// Number of weeks covered by the calendar (`firstDay` affects the first week’s placeholder).
  final int weeks;

  /// The range start date's relative weekday index within the first week (0..6).
  final int startDay;

  /// Number of days covered by the range (including both ends).
  final int dayCount;

  /// Start date (inclusive).
  CalendarDateInfo get start => model.start;

  /// End date (inclusive).
  CalendarDateInfo get end => model.end;

  /// First day of the week (Sunday = 0).
  int get firstDayOfWeek => model.dayLabel.firstDay;

  /// Whether the date is within the range.
  bool contains(CalendarDateInfo date) =>
      !date.isBefore(start) && !date.isAfter(end);

  /// Parses a date and ensures it falls within the range; illegal / out-of-range values return `null`.
  ///
  /// An already-parsed [CalendarDateInfo] is range-checked directly (the render layer parses a date once,
  /// then reuses the same value object, avoiding repeated string parsing).
  CalendarDateInfo? dateInfo(Object? value) {
    final date =
        value is CalendarDateInfo ? value : tryParseCalendarDate(value);
    if (date == null || !contains(date)) return null;
    return date;
  }

  /// The week index of the date in the calendar (0-based).
  int weekOf(CalendarDateInfo date) =>
      (date.epochDay - start.epochDay + startDay) ~/ 7;

  /// The weekday index of the date relative to `firstDay` (0..6).
  int weekdayOf(CalendarDateInfo date) =>
      (date.weekday - firstDayOfWeek + 7) % 7;

  /// Week index + weekday index → cell rectangle; **no range check** (label layout needs to use
  /// virtual cells one week outside the range).
  Rect cellRectAt(int week, int weekday) {
    final horizontal = model.orient == CalendarOrient.horizontal;
    final left = horizontal
        ? rect.left + week * cellWidth
        : rect.left + weekday * cellWidth;
    final top = horizontal
        ? rect.top + weekday * cellHeight
        : rect.top + week * cellHeight;
    return Rect.fromLTWH(left, top, cellWidth, cellHeight);
  }

  /// Date → cell-center pixel; out of range returns `null`.
  Offset? toPixel(Object? value) {
    final date = dateInfo(value);
    if (date == null) return null;
    return cellRectAt(weekOf(date), weekdayOf(date)).center;
  }

  /// Date → cell rectangle; out of range returns `null`.
  Rect? cellRect(Object? value) {
    final date = dateInfo(value);
    if (date == null) return null;
    return cellRectAt(weekOf(date), weekdayOf(date));
  }

  /// Every day from [start] to [end] (including both ends).
  Iterable<CalendarDateInfo> get days sync* {
    var cursor = start;
    while (!cursor.isAfter(end)) {
      yield cursor;
      cursor = cursor.addDays(1);
    }
  }

  /// The week span of each month in the calendar, used to center month labels.
  ///
  /// Same convention as ECharts' `CalendarView#_renderLines`: the first term is the range start
  /// (not the 1st of the month), later terms are the 1st of each month, and end + 1 day is appended at the end.
  ///
  /// The end week is the week of **the first `firstDay` after the terminator**: the month label's
  /// center lands at the midpoint of `[startWeek, endWeek]`; using the terminator's week directly would, for a term starting mid-month,
  /// shift the whole label half a week to the left, and the month's closing line would also come one week early.
  late final List<CalendarMonthSpan> monthSpans = _monthSpans();

  List<CalendarMonthSpan> _monthSpans() {
    final spans = <CalendarMonthSpan>[];
    var cursor = start;
    while (!cursor.isAfter(end)) {
      final next = firstDayOfNextMonth(cursor);
      final terminator = next.isAfter(end) ? end.addDays(1) : next;
      spans.add(CalendarMonthSpan(
        firstDay: cursor,
        startWeek: weekOf(cursor),
        endWeek: _terminatorEndWeek(terminator),
      ));
      if (next.isAfter(end)) break;
      cursor = next;
    }
    return List<CalendarMonthSpan>.unmodifiable(spans);
  }

  /// The terminator's week; when the terminator is not a `firstDay`, it advances to the next week.
  ///
  /// ECharts' month spans close by whole weeks: a mid-month term like `Jan 31 -> Feb 1` would leave
  /// `weekOf(terminator)` in the old week, so +1 is needed to align with the next month's first week.
  int _terminatorEndWeek(CalendarDateInfo terminator) =>
      weekOf(terminator) + (weekdayOf(terminator) == 0 ? 0 : 1);

  static int _relativeWeekday(CalendarDateInfo date, int firstDay) =>
      (date.weekday - firstDay + 7) % 7;

  static double _resolveWidth(CalendarLayout layout, double chartWidth) {
    final width = layout.width.resolve(chartWidth);
    if (width != null) return width;
    final left = layout.left.resolve(chartWidth);
    final right = layout.right.resolve(chartWidth);
    if (left != null && right != null) return chartWidth - left - right;
    // Only left: ECharts' `getLayoutRect` ultimate fallback is `container - left`.
    if (left != null) return chartWidth - left;
    if (right != null) return chartWidth - right;
    return chartWidth;
  }

  static double _resolveHeight(CalendarLayout layout, double chartHeight) {
    final height = layout.height.resolve(chartHeight);
    if (height != null) return height;
    final top = layout.top.resolve(chartHeight);
    final bottom = layout.bottom.resolve(chartHeight);
    if (top != null && bottom != null) return chartHeight - top - bottom;
    if (top != null) return chartHeight - top;
    if (bottom != null) return chartHeight - bottom;
    return chartHeight;
  }

  static double _resolveLeft(
    CalendarLayout layout,
    double chartWidth,
    double width,
  ) {
    switch (layout.left.align) {
      case 'center':
        return (chartWidth - width) / 2;
      case 'right':
        return chartWidth - width;
    }
    final left = layout.left.resolve(chartWidth);
    if (left != null) return left;
    final right = layout.right.resolve(chartWidth);
    if (right != null) return chartWidth - right - width;
    return 0;
  }

  static double _resolveTop(
    CalendarLayout layout,
    double chartHeight,
    double height,
  ) {
    switch (layout.top.align) {
      case 'middle':
        return (chartHeight - height) / 2;
      case 'bottom':
        return chartHeight - height;
    }
    final top = layout.top.resolve(chartHeight);
    if (top != null) return top;
    final bottom = layout.bottom.resolve(chartHeight);
    if (bottom != null) return chartHeight - bottom - height;
    return 0;
  }

  static double _finiteNonNegative(double value) {
    if (!value.isFinite) return 0;
    if (value < 0) return 0;
    return value;
  }
}

/// One month's week span in the calendar.
class CalendarMonthSpan {
  /// Creates a month span.
  const CalendarMonthSpan({
    required this.firstDay,
    required this.startWeek,
    required this.endWeek,
  });

  /// The representative date of this term: the range start for the first month, the 1st of the month for the rest.
  final CalendarDateInfo firstDay;

  /// Start week index (inclusive).
  final int startWeek;

  /// End week index (**exclusive**): the week of the first `firstDay` after the terminator.
  ///
  /// Month labels take `(startWeek + endWeek) / 2`; the last span's `endWeek`
  /// equals [CalendarCoord.weeks], so the closing line lands on the calendar's right / bottom boundary.
  final int endWeek;

  /// The month label's week center.
  double get centerWeek => (startWeek + endWeek) / 2;

  /// Month (1..12).
  int get month => firstDay.month;

  /// The term's horizontal / vertical pixel center (horizontal uses [cellWidth], vertical uses [cellHeight], with the
  /// caller passing in the coordinate object's cell sizes).
  double centerAlong(CalendarCoord coord) {
    final horizontal = coord.model.orient == CalendarOrient.horizontal;
    final cell = horizontal ? coord.cellWidth : coord.cellHeight;
    final origin = horizontal ? coord.rect.left : coord.rect.top;
    return origin + centerWeek * cell;
  }
}
