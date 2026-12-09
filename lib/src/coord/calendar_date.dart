/// “Pure date” value object and parser used by the calendar coordinate system (SP6-B4).
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/coord/calendar/Calendar.ts#getDateInfo`
/// - `src/coord/calendar/Calendar.ts#_initRangeOption` / `#_getRangeInfo`
///
/// **Why not use `DateTime` directly as the key**
/// - The calendar only cares about year/month/day; time zones / DST make `DateTime.difference` produce 23h / 25h;
///   `epochDay` in this file is always computed from the UTC midnight, so day differences across DST are still whole days.
/// - `CalendarDateInfo` is an immutable value object, directly comparable / usable as a Map key.
library;

/// A date on the calendar (year/month/day, no time).
class CalendarDateInfo implements Comparable<CalendarDateInfo> {
  /// Creates a date; callers must guarantee [month] / [day] are legal calendar values
  /// (the parsing entry [tryParseCalendarDate] validates them).
  const CalendarDateInfo(this.year, this.month, this.day);

  /// Full year, e.g. `2017`.
  final int year;

  /// Month, `1..12`.
  final int month;

  /// Day, `1..31`.
  final int day;

  /// `yyyy-MM-dd` (month / day zero-padded, consistent with ECharts' `formatedDate`).
  String get formatted => '$year-${_twoDigits(month)}-${_twoDigits(day)}';

  /// Millisecond timestamp at UTC midnight; only for date arithmetic, not exposed to the render layer.
  int get milliseconds => DateTime.utc(year, month, day).millisecondsSinceEpoch;

  /// Days since 1970-01-01 (UTC, whole days).
  int get epochDay => milliseconds ~/ Duration.millisecondsPerDay;

  /// Day of the week: **Sunday = 0**, Saturday = 6 (consistent with ECharts' `Date#getDay`).
  ///
  /// `DateTime.weekday` is Monday = 1..Sunday = 7; after the modulo, Sunday naturally lands on 0.
  int get weekday => DateTime.utc(year, month, day).weekday % 7;

  /// Returns the date [days] days later; negative means backward.
  CalendarDateInfo addDays(int days) {
    final date = DateTime.utc(year, month, day).add(Duration(days: days));
    return CalendarDateInfo(date.year, date.month, date.day);
  }

  /// The midnight `DateTime` in the local time zone; only for callers that need a `DateTime`.
  DateTime get dateTime => DateTime(year, month, day);

  /// Whether it is before [other].
  bool isBefore(CalendarDateInfo other) => compareTo(other) < 0;

  /// Whether it is after [other].
  bool isAfter(CalendarDateInfo other) => compareTo(other) > 0;

  @override
  int compareTo(CalendarDateInfo other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) {
    return other is CalendarDateInfo &&
        other.year == year &&
        other.month == month &&
        other.day == day;
  }

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => formatted;

  static String _twoDigits(int value) =>
      value < 10 ? '0$value' : value.toString();
}

/// Parses date strings / `DateTime`; illegal values return `null`.
///
/// Supports `yyyy`, `yyyy-MM`, `yyyy-MM-dd`, `yyyy/M/d`, `yyyy-MM-ddTHH:mm:ss`
/// and [DateTime]. The year must be four digits; month / day may be one or two digits. The time part is only discarded and does not take part in
/// date computation. Illegal calendar values (e.g. `2017-02-30`) return `null` without silent normalization.
CalendarDateInfo? tryParseCalendarDate(Object? value) {
  if (value is DateTime) {
    return CalendarDateInfo(value.year, value.month, value.day);
  }
  if (value is! String) return null;
  final match = _datePattern.firstMatch(value.trim());
  if (match == null) return null;

  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2) ?? '1');
  final day = int.tryParse(match.group(3) ?? '1');
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;

  // DateTime would normalize 2017-02-30 into March 2; the read-back check rejects illegal dates.
  final probe = DateTime.utc(year, month, day);
  if (probe.year != year || probe.month != month || probe.day != day) {
    return null;
  }
  return CalendarDateInfo(year, month, day);
}

/// Whether only the year / year-month was written (no day): array endpoints need this when expanding by “period start”.
bool isPartialCalendarDate(Object? value) {
  if (value is! String) return false;
  final match = _datePattern.firstMatch(value.trim());
  return match != null && match.group(3) == null;
}

/// The last day of a given year/month.
int lastDayOfMonth(int year, int month) {
  return DateTime.utc(year, month + 1, 0).day;
}

/// The first day of a given month ([month] may be 13, automatically carrying over to the next year).
CalendarDateInfo firstDayOfNextMonth(CalendarDateInfo date) {
  final nextMonth = date.month == 12 ? 1 : date.month + 1;
  final nextYear = date.month == 12 ? date.year + 1 : date.year;
  return CalendarDateInfo(nextYear, nextMonth, 1);
}

/// `yyyy` / `yyyy-MM` / `yyyy-MM-dd` / `yyyy/M/d` / ISO date-time.
final RegExp _datePattern =
    RegExp(r'^(\d{4})(?:[-/](\d{1,2})(?:[-/](\d{1,2})(?:[ T].*)?)?)?$');
