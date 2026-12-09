/// Millisecond timestamp → axis label text, ported from `.refs/echarts/src/util/time.ts`.
///
/// References:
/// - `time.ts#format`: template placeholder replacement (`{yyyy}` / `{MM}` / `{HH}` …).
/// - `time.ts#getUnitFromValue`: derives the display granularity from the timestamp’s **own precision**.
/// - `time.ts#fullLeveledFormatter`: the default templates.
///
/// **locale**: `{MMMM}` / `{MMM}` / `{eeee}` / `{ee}` expand by [Locale];
/// locales starting with `zh` use the Chinese language pack, the rest use English (aligned with ECharts `SYSTEM_LANG`). `{a}` /
/// `{A}` match ECharts `time.ts` and do not change with locale (always `am/pm`, `AM/PM`).
///
/// Differences from ECharts (SP2 scope):
/// - Granularity is judged only by second/minute/hour/day/month, not milliseconds: a non-zero millisecond still shows the second-level template,
///   unlike ECharts’ `fullLeveledFormatter.millisecond` (see [format]).
library;

import 'dart:ui' show Locale;

import 'localized_time_names.dart';

/// Default templates: five levels determined by timestamp precision, consistent with ECharts’
/// `fullLeveledFormatter` (with the millisecond level removed, see the library comment).
class TimeFormatter {
  TimeFormatter._();

  /// Second-level template.
  static const String secondsTemplate = '{HH}:{mm}:{ss}';

  /// Minute-level template.
  static const String minutesTemplate = '{HH}:{mm}';

  /// Day-level template.
  static const String dayTemplate = '{MM}-{dd}';

  /// Month-level template.
  static const String monthTemplate = '{yyyy}-{MM}';

  /// Year-level template.
  static const String yearTemplate = '{yyyy}';

  /// Single-scan placeholder matching: long tokens must come before short ones (`{yyyy}` before `{yy}`,
  /// `{MMMM}` before `{MMM}` / `{MM}`, `{eeee}` before `{ee}` / `{e}`).
  static final RegExp _placeholder = RegExp(
    r'\{(yyyy|yy|MMMM|MMM|MM|M|dd|d|HH|H|hh|h|mm|m|ss|s|SSS|S|Q|eeee|ee|e|a|A)\}',
  );

  /// Formats [millis] into a label.
  ///
  /// The default template is decided by the timestamp’s own precision (aligned with `time.ts#getUnitFromValue`):
  /// non-zero seconds → `{HH}:{mm}:{ss}`; non-zero minutes → `{HH}:{mm}`; non-zero hours → `{HH}:{mm}`;
  /// day is not the 1st → `{MM}-{dd}`; non-zero month → `{yyyy}-{MM}`; otherwise `{yyyy}`.
  ///
  /// [useUTC] aligns with the ECharts global option: `false` means local time, `true` means UTC.
  /// The two results cannot be converted into each other, because once past midnight even the “date” differs.
  ///
  /// [template] overrides the default template. Axis ticks must be given a template explicitly: tick values are aligned by granularity
  /// (e.g. a month-level tick lands on January 1), and deriving purely from precision would degrade January to `{yyyy}`.
  ///
  /// [locale] only affects name templates that need a language pack (`{MMMM}` / `{MMM}` / `{eeee}` /
  /// `{ee}`); it defaults to English, leaving direct callers’ output unchanged.
  static String format(
    num millis, {
    required bool useUTC,
    String? template,
    Locale locale = const Locale('en'),
  }) {
    final date = DateTime.fromMillisecondsSinceEpoch(
      millis.round(),
      isUtc: useUTC,
    );
    return _apply(date, template ?? _defaultTemplateFor(date), locale);
  }

  /// Selects the default template by timestamp precision.
  static String _defaultTemplateFor(DateTime date) {
    if (date.second != 0) {
      return secondsTemplate;
    }
    if (date.minute != 0) {
      return minutesTemplate;
    }
    if (date.hour != 0) {
      return minutesTemplate;
    }
    if (date.day != 1) {
      return dayTemplate;
    }
    if (date.month != 1) {
      return monthTemplate;
    }
    return yearTemplate;
  }

  /// Expands the placeholders in [template].
  static String _apply(DateTime date, String template, Locale locale) {
    final hour12 = (date.hour - 1) % 12 + 1;
    final isPm = date.hour >= 12;
    // Dart: Monday = 1 … Sunday = 7; JS: Sunday = 0 … Saturday = 6.
    final jsWeekday = date.weekday % 7;

    return template.replaceAllMapped(_placeholder, (match) {
      switch (match[1]!) {
        case 'yyyy':
          return date.year.toString();
        case 'yy':
          return _pad(date.year % 100, 2);
        case 'MMMM':
          return LocalizedTimeNames.monthLong(locale, date.month);
        case 'MMM':
          return LocalizedTimeNames.monthShort(locale, date.month);
        case 'MM':
          return _pad(date.month, 2);
        case 'M':
          return date.month.toString();
        case 'dd':
          return _pad(date.day, 2);
        case 'd':
          return date.day.toString();
        case 'HH':
          return _pad(date.hour, 2);
        case 'H':
          return date.hour.toString();
        case 'hh':
          return _pad(hour12, 2);
        case 'h':
          return hour12.toString();
        case 'mm':
          return _pad(date.minute, 2);
        case 'm':
          return date.minute.toString();
        case 'ss':
          return _pad(date.second, 2);
        case 's':
          return date.second.toString();
        case 'SSS':
          return _pad(date.millisecond, 3);
        case 'S':
          return date.millisecond.toString();
        case 'Q':
          return (((date.month - 1) ~/ 3) + 1).toString();
        case 'eeee':
          return LocalizedTimeNames.weekdayLong(locale, jsWeekday);
        case 'ee':
          return LocalizedTimeNames.weekdayShort(locale, jsWeekday);
        case 'e':
          return jsWeekday.toString();
        case 'a':
          return isPm ? 'pm' : 'am';
        case 'A':
          return isPm ? 'PM' : 'AM';
      }
      return match[0]!;
    });
  }

  /// `time.ts#pad`: left-pads with zeros to [len] digits (ECharts only supports up to 4 digits; no upper limit here).
  static String _pad(int value, int len) => value.toString().padLeft(len, '0');
}
