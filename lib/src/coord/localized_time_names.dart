import 'dart:ui' show Locale;

/// Mapping convention of ECharts' `core/locale.ts#SYSTEM_LANG`:
/// locales starting with `zh` (`zh` / `zh-CN` / `zh-TW`) use the Chinese language pack; everything else uses English.
///
/// Consistent with ECharts, only the primary language tag is checked, not the country / script code.
bool isChineseLocale(Locale locale) =>
    locale.languageCode.toLowerCase() == 'zh';

/// Subset of time names from ECharts' `langEN` / `langZH`.
///
/// See `.refs/echarts/src/i18n/langEN.ts` and `langZH.ts`:
/// - Full / abbreviated month names: `January` / `Jan`, `一月` / `1月`;
/// - Full / abbreviated weekday names: `Sunday` / `Sun`, `星期日` / `日`.
///
/// Weekday indices follow JS `Date#getDay()`: 0 = Sunday … 6 = Saturday.
class LocalizedTimeNames {
  LocalizedTimeNames._();

  /// [month] takes `1..12`; returns the full name (`{MMMM}`).
  static String monthLong(Locale locale, int month) =>
      _pick(isChineseLocale(locale), _monthsLongZh, _monthsLongEn, month - 1);

  /// [month] takes `1..12`; returns the abbreviation (`{MMM}`).
  static String monthShort(Locale locale, int month) =>
      _pick(isChineseLocale(locale), _monthsShortZh, _monthsShortEn, month - 1);

  /// [weekday] takes the JS convention `0..6` (0 = Sunday); returns the full name (`{eeee}`).
  static String weekdayLong(Locale locale, int weekday) =>
      _pick(isChineseLocale(locale), _weekdaysLongZh, _weekdaysLongEn, weekday);

  /// [weekday] takes the JS convention `0..6` (0 = Sunday); returns the abbreviation (`{ee}`).
  static String weekdayShort(Locale locale, int weekday) => _pick(
        isChineseLocale(locale),
        _weekdaysShortZh,
        _weekdaysShortEn,
        weekday,
      );

  static String _pick(
    bool zh,
    List<String> zhNames,
    List<String> enNames,
    int index,
  ) =>
      (zh ? zhNames : enNames)[index];

  static const List<String> _monthsLongEn = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> _monthsShortEn = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static const List<String> _monthsLongZh = <String>[
    '一月',
    '二月',
    '三月',
    '四月',
    '五月',
    '六月',
    '七月',
    '八月',
    '九月',
    '十月',
    '十一月',
    '十二月',
  ];

  static const List<String> _monthsShortZh = <String>[
    '1月',
    '2月',
    '3月',
    '4月',
    '5月',
    '6月',
    '7月',
    '8月',
    '9月',
    '10月',
    '11月',
    '12月',
  ];

  static const List<String> _weekdaysLongEn = <String>[
    'Sunday',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];

  static const List<String> _weekdaysShortEn = <String>[
    'Sun',
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
  ];

  static const List<String> _weekdaysLongZh = <String>[
    '星期日',
    '星期一',
    '星期二',
    '星期三',
    '星期四',
    '星期五',
    '星期六',
  ];

  static const List<String> _weekdaysShortZh = <String>[
    '日',
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
  ];
}
