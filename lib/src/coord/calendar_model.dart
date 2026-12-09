import 'dart:ui' show Color, FontWeight, Locale;

import '../theme/theme_model.dart' show parseColor;
import '../util/debug_warn.dart';
import 'calendar_date.dart';
import 'localized_time_names.dart';

/// Calendar direction: horizontal = weeks along the x axis, vertical = weeks along the y axis.
enum CalendarOrient {
  /// ECharts default: 7 days of a week stacked vertically, 53 weeks spread horizontally.
  horizontal,

  /// `orient: 'vertical'`: 7 days of a week laid out horizontally, weeks spread vertically.
  vertical,
}

/// The parsed calendar component option (SP6-B4, single-calendar subset).
///
/// Reference implementation: `.refs/echarts/src/coord/calendar/CalendarModel.ts`.
///
/// **Only fields consumed by rendering / coordinate mapping are kept**:
/// - `range` / `cellSize` / `orient` / four-side layout;
/// - basic styles and switches of `dayLabel` / `monthLabel` / `yearLabel`;
/// - colors / line widths of `splitLine` and `itemStyle`.
///
/// **Explicitly unsupported** (degraded with a debug log at parse time, never silently misdrawn):
/// - Multiple calendars: arrays longer than 1 throw [UnsupportedError];
/// - Custom formatters (functions / string templates): ignored, with default text used;
/// - `nameMap` only has built-in `en` / `cn` / explicit arrays; default names follow the `Locale`
///   (`zh*` means Chinese, everything else English), and other locale name strings fall back to English;
/// - Lunar calendar, `calendar + graph`, roam, and year/month switching are outside this class.
class CalendarModel {
  /// Creates the model; normally constructed via [parse].
  const CalendarModel._({
    required this.start,
    required this.end,
    required this.orient,
    required this.cellWidth,
    required this.cellHeight,
    required this.layout,
    required this.dayLabel,
    required this.monthLabel,
    required this.yearLabel,
    required this.splitLineShow,
    required this.splitLineColor,
    required this.splitLineWidth,
    required this.itemColor,
    required this.itemBorderColor,
    required this.itemBorderWidth,
    required this.raw,
  });

  /// Normalized start date (inclusive).
  final CalendarDateInfo start;

  /// Normalized end date (inclusive).
  final CalendarDateInfo end;

  /// Horizontal / vertical.
  final CalendarOrient orient;

  /// Cell width (px); `null` means `'auto'`, derived from layout width / week count.
  final double? cellWidth;

  /// Cell height (px); `null` means `'auto'`.
  final double? cellHeight;

  /// Four-side layout (left / right / top / bottom / width / height).
  final CalendarLayout layout;

  /// Weekday label configuration.
  final CalendarLabel dayLabel;

  /// Month label configuration.
  final CalendarLabel monthLabel;

  /// Year label configuration.
  final CalendarLabel yearLabel;

  /// Whether month divider lines are drawn.
  final bool splitLineShow;

  /// Month divider line color; `null` means falling back to the theme.
  final Color? splitLineColor;

  /// Month divider line width (px).
  final double splitLineWidth;

  /// Day-cell fill color; `null` means falling back to the theme background color.
  final Color? itemColor;

  /// Day-cell border color; `null` means falling back to the theme divider color.
  final Color? itemBorderColor;

  /// Day-cell border width (px).
  final double itemBorderWidth;

  /// The raw `calendar` option (single-object form), for debugging / reading unmodeled fields.
  final Map<String, dynamic> raw;

  /// Parses `option['calendar']`.
  ///
  /// - An object or an array of length 0 / 1 → a single calendar;
  /// - An array longer than 1 → [UnsupportedError] (multiple calendars are unimplemented);
  /// - Missing `range` / unsupported range form → [UnsupportedError].
  static CalendarModel parse(Object? value) {
    final raw = _singleCalendarMap(value);
    final range = _parseRange(raw['range']);
    final orient = _parseOrient(raw['orient']);
    final cellSize = _parseCellSize(raw['cellSize']);
    final layout = CalendarLayout.parse(raw);

    return CalendarModel._(
      start: range.start,
      end: range.end,
      orient: orient,
      cellWidth: cellSize.width,
      cellHeight: cellSize.height,
      layout: layout,
      dayLabel: CalendarLabel._parse(
        raw['dayLabel'],
        kind: _CalendarLabelKind.day,
      ),
      monthLabel: CalendarLabel._parse(
        raw['monthLabel'],
        kind: _CalendarLabelKind.month,
      ),
      yearLabel: CalendarLabel._parse(
        raw['yearLabel'],
        kind: _CalendarLabelKind.year,
      ),
      splitLineShow: _parseSplitLineShow(raw['splitLine']),
      splitLineColor: _parseSplitLineColor(raw['splitLine']),
      splitLineWidth: _parseSplitLineWidth(raw['splitLine']),
      itemColor: parseColor(_asMap(raw['itemStyle'])?['color']),
      itemBorderColor: parseColor(_asMap(raw['itemStyle'])?['borderColor']),
      itemBorderWidth: _nonNegative(
        _asDouble(_asMap(raw['itemStyle'])?['borderWidth']) ?? 1,
      ),
      raw: raw,
    );
  }

  /// A single calendar object: arrays allow only 0 / 1 items; multiple calendars fail explicitly.
  static Map<String, dynamic> _singleCalendarMap(Object? value) {
    if (value is List) {
      if (value.length > 1) {
        throw UnsupportedError(
          'calendar supports a single calendar only: `calendar` declares '
          '${value.length} entries; multi-calendar is not implemented by '
          'SP6-B4.',
        );
      }
      if (value.isEmpty) {
        throw UnsupportedError(
          'calendar array is empty; a calendar object with `range` is '
          'required.',
        );
      }
      value = value.first;
    }
    if (value is! Map) {
      throw UnsupportedError(
        'calendar must be a Map (or a single-element List of Maps); got '
        '${value.runtimeType}.',
      );
    }
    return <String, dynamic>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }

  static ({CalendarDateInfo start, CalendarDateInfo end}) _parseRange(
    Object? value,
  ) {
    final raw = value;
    if (raw == null) {
      throw UnsupportedError(
        'calendar.range is required; supported forms are a year string '
        '("2017"), a month string ("2017-02"), a date string '
        '("2017-02-01"), or a 1 / 2 element list of them.',
      );
    }
    final ({CalendarDateInfo start, CalendarDateInfo end}) range;
    if (raw is List) {
      if (raw.isEmpty || raw.length > 2) {
        throw UnsupportedError(
          'calendar.range list must contain 1 or 2 entries; got '
          '${raw.length}. Longer lists are not a supported range form.',
        );
      }
      if (raw.length == 1) {
        range = _expandSingleRange(raw.first);
      } else {
        range = (
          start: _expandRangeStart(raw[0]),
          end: _expandRangeStart(raw[1]),
        );
      }
    } else {
      range = _expandSingleRange(raw);
    }

    if (range.start.isAfter(range.end)) {
      return (start: range.end, end: range.start);
    }
    return range;
  }

  /// Single-value range: a year → the whole year, a year-month → the whole month, a full date → that day.
  static ({CalendarDateInfo start, CalendarDateInfo end}) _expandSingleRange(
    Object? value,
  ) {
    if (value is num) {
      final year = _yearOfNumber(value);
      return (
        start: CalendarDateInfo(year, 1, 1),
        end: CalendarDateInfo(year, 12, 31),
      );
    }
    if (value is String) {
      final parsed = tryParseCalendarDate(value);
      if (parsed == null) {
        throw UnsupportedError(
          'calendar.range "$value" is not a supported date; use yyyy, '
          'yyyy-MM, yyyy-MM-dd or yyyy/M/d.',
        );
      }
      if (isPartialCalendarDate(value)) {
        final separators = RegExp(r'[-/]');
        final parts = value.trim().split(separators);
        if (parts.length == 1) {
          return (
            start: CalendarDateInfo(parsed.year, 1, 1),
            end: CalendarDateInfo(parsed.year, 12, 31),
          );
        }
        return (
          start: CalendarDateInfo(parsed.year, parsed.month, 1),
          end: CalendarDateInfo(
            parsed.year,
            parsed.month,
            lastDayOfMonth(parsed.year, parsed.month),
          ),
        );
      }
      return (start: parsed, end: parsed);
    }
    if (value is DateTime) {
      final parsed = CalendarDateInfo(value.year, value.month, value.day);
      return (start: parsed, end: parsed);
    }
    throw UnsupportedError(
      'calendar.range form ${value.runtimeType} is not supported; use a year '
      'string, a month / date string, or a 1 / 2 element list.',
    );
  }

  /// Array endpoints: years / year-months expand to the **start** of the period (ECharts convention).
  static CalendarDateInfo _expandRangeStart(Object? value) {
    if (value is num) {
      return CalendarDateInfo(_yearOfNumber(value), 1, 1);
    }
    final parsed = tryParseCalendarDate(value);
    if (parsed == null) {
      throw UnsupportedError(
        'calendar.range endpoint "$value" is not a supported date; use yyyy, '
        'yyyy-MM or yyyy-MM-dd.',
      );
    }
    return parsed;
  }

  /// Numeric ranges only accept four-digit years; other numbers (timestamps, etc.) need to be explicitly converted to date strings.
  static int _yearOfNumber(num value) {
    final year = value.toInt();
    if (value is double && value != year.toDouble()) {
      throw UnsupportedError(
        'calendar.range numeric value $value is not a whole year.',
      );
    }
    if (year < 1000 || year > 9999) {
      throw UnsupportedError(
        'calendar.range numeric value $value is not a four-digit year; '
        'timestamps are not supported by SP6-B4.',
      );
    }
    return year;
  }

  static CalendarOrient _parseOrient(Object? value) {
    if (value == null) return CalendarOrient.horizontal;
    if (value is! String) {
      throw ArgumentError.value(value, 'calendar.orient', 'must be a String');
    }
    switch (value.trim()) {
      case 'horizontal':
        return CalendarOrient.horizontal;
      case 'vertical':
        return CalendarOrient.vertical;
    }
    throw ArgumentError.value(
      value,
      'calendar.orient',
      'supported values are "horizontal" / "vertical"',
    );
  }

  static ({double? width, double? height}) _parseCellSize(Object? value) {
    if (value == null) return (width: 20, height: 20);
    if (value is num) {
      final side = _positiveCellSize(value, 'cellSize');
      return (width: side, height: side);
    }
    if (value is String) {
      if (value.trim() == 'auto') return (width: null, height: null);
      throw UnsupportedError(
        'calendar.cellSize string "${value.trim()}" is not supported; use a '
        'number, "auto", or a 1 / 2 element list.',
      );
    }
    if (value is! List || value.isEmpty || value.length > 2) {
      throw UnsupportedError(
        'calendar.cellSize must be a number, "auto", or a 1 / 2 element '
        'list; got ${value.runtimeType}.',
      );
    }
    double? parse(Object? item) {
      if (item == null) return 20;
      if (item is num) return _positiveCellSize(item, 'cellSize');
      if (item is String && item.trim() == 'auto') return null;
      throw UnsupportedError(
        'calendar.cellSize entry "$item" is not supported; use a positive '
        'number or "auto".',
      );
    }

    final width = parse(value[0]);
    final height = value.length > 1 ? parse(value[1]) : width;
    return (width: width, height: height);
  }

  static double _positiveCellSize(num value, String name) {
    final result = value.toDouble();
    if (!result.isFinite || result <= 0) {
      throw ArgumentError.value(value, 'calendar.$name', 'must be > 0');
    }
    return result;
  }

  static bool _parseSplitLineShow(Object? value) {
    final show = _asMap(value)?['show'];
    return show is bool ? show : true;
  }

  static Color? _parseSplitLineColor(Object? value) =>
      parseColor(_asMap(_asMap(value)?['lineStyle'])?['color']);

  static double _parseSplitLineWidth(Object? value) {
    final width = _asDouble(_asMap(_asMap(value)?['lineStyle'])?['width']);
    return _nonNegative(width ?? 1);
  }

  static double _nonNegative(double value) {
    if (!value.isFinite || value < 0) return 0;
    return value;
  }
}

/// Calendar label kind: default text / position / font weight differ.
enum _CalendarLabelKind { day, month, year }

/// Calendar label configuration (shared by dayLabel / monthLabel / yearLabel).
class CalendarLabel {
  /// Creates a label configuration.
  const CalendarLabel({
    required this.show,
    required this.names,
    required this.margin,
    required this.position,
    required this.align,
    required this.firstDay,
    required this.color,
    required this.fontSize,
    required this.fontWeight,
    required this.fontFamily,
    List<String>? explicitNames,
    List<String>? chineseNames,
  })  : _explicitNames = explicitNames,
        _chineseNames = chineseNames ?? const <String>[];

  /// Whether to draw it.
  final bool show;

  /// English default text (7 weekday items / 12 month items; unused for years).
  ///
  /// With an explicit `nameMap`, this is the explicit array; otherwise it is the English default names. The render layer takes the current locale’s text via
  /// [namesFor]; this getter is kept for compatible callers.
  final List<String> names;

  /// The parsed result of an explicit `nameMap`; `null` means no explicit configuration, with default names taken by locale.
  final List<String>? _explicitNames;

  /// Chinese default text (7 weekday items / 12 month items; unused for years).
  final List<String> _chineseNames;

  /// Whether there is an explicit `nameMap` (including string locales and arrays).
  bool get hasExplicitNameMap => _explicitNames != null;

  /// The parsed result of an explicit `nameMap`; `null` means no explicit configuration.
  List<String>? get explicitNames => _explicitNames;

  /// Takes label text by [locale].
  ///
  /// An explicit `nameMap` has the highest priority; otherwise `zh*` means Chinese and the rest English (aligned with ECharts'
  /// `SYSTEM_LANG`). Year labels do not use text and return an empty list.
  List<String> namesFor(Locale locale) {
    final explicit = _explicitNames;
    if (explicit != null) return explicit;
    if (isChineseLocale(locale) && _chineseNames.isNotEmpty) {
      return _chineseNames;
    }
    return names;
  }

  /// Gap to the calendar grid; supports px and `%` (relative to min(cellWidth, cellHeight)).
  final CalendarLength margin;

  /// Position: `start` / `end` for day / month; `top` / `bottom` /
  /// `left` / `right` / `null` for year (defaults by direction).
  final String? position;

  /// Horizontal alignment of month labels (defaults to `center`).
  final String? align;

  /// First day of the week (Sunday = 0); only used by dayLabel.
  final int firstDay;

  /// Explicit text color; `null` means falling back to the theme.
  final Color? color;

  /// Explicit font size; `null` means falling back to the theme.
  final double? fontSize;

  /// Explicit font weight; `null` means falling back to the theme.
  final FontWeight? fontWeight;

  /// Explicit font family; `null` means falling back to the theme.
  final String? fontFamily;

  /// Parses a single label configuration.
  static CalendarLabel _parse(
    Object? value, {
    required _CalendarLabelKind kind,
  }) {
    final raw = _asMap(value) ?? const <String, dynamic>{};
    final isDay = kind == _CalendarLabelKind.day;
    final isMonth = kind == _CalendarLabelKind.month;
    final isYear = kind == _CalendarLabelKind.year;

    final count = isDay ? 7 : (isMonth ? 12 : 0);
    final defaults = _defaultNames(kind, const Locale('en'));
    final chinese = _defaultNames(kind, const Locale('zh'));
    final explicit = _resolveNames(
      raw['nameMap'],
      defaults: defaults,
      chinese: chinese,
      count: count,
      kind: kind,
    );

    if (raw['formatter'] != null) {
      debugWarn(
        'calendar.${isDay ? 'dayLabel' : isMonth ? 'monthLabel' : 'yearLabel'}'
        '.formatter is not supported; the default label text is used.',
        key: 'calendar.labelFormatter',
      );
    }

    final position = _parsePosition(raw['position'], kind);
    final align = isMonth ? _parseMonthAlign(raw['align']) : null;
    final firstDay = isDay ? _parseFirstDay(raw['firstDay']) : 0;
    final margin = _parseLength(
      raw['margin'],
      fallback: isYear ? 30 : 10,
      name: 'calendar.label.margin',
    );

    return CalendarLabel(
      show: raw['show'] is bool ? raw['show'] as bool : true,
      names: explicit ?? List<String>.unmodifiable(defaults),
      explicitNames: explicit,
      chineseNames: chinese,
      margin: margin,
      position: position,
      align: align,
      firstDay: firstDay,
      color: _parseColor(raw['color'], 'calendar.label.color'),
      fontSize: _parseFontSize(raw['fontSize']),
      fontWeight: _parseFontWeight(raw['fontWeight']),
      fontFamily: raw['fontFamily'] is String &&
              (raw['fontFamily'] as String).trim().isNotEmpty
          ? (raw['fontFamily'] as String).trim()
          : null,
    );
  }

  static String? _parsePosition(Object? value, _CalendarLabelKind kind) {
    if (value == null) return null;
    if (value is! String) {
      throw ArgumentError.value(value, 'calendar.label.position', 'String');
    }
    final position = value.trim();
    if (kind == _CalendarLabelKind.year) {
      if (const <String>{'top', 'bottom', 'left', 'right'}.contains(position)) {
        return position;
      }
      throw ArgumentError.value(
        value,
        'calendar.yearLabel.position',
        'supported values are top / bottom / left / right',
      );
    }
    if (position == 'start' || position == 'end') return position;
    throw ArgumentError.value(
      value,
      'calendar.label.position',
      'supported values are start / end',
    );
  }

  static String? _parseMonthAlign(Object? value) {
    if (value == null) return null;
    if (value is! String) {
      throw ArgumentError.value(value, 'calendar.monthLabel.align', 'String');
    }
    final align = value.trim();
    if (align == 'left' || align == 'center' || align == 'right') {
      return align;
    }
    throw ArgumentError.value(
      value,
      'calendar.monthLabel.align',
      'supported values are left / center / right',
    );
  }

  static int _parseFirstDay(Object? value) {
    if (value == null) return 0;
    final day = value is int ? value : (value is num ? value.toInt() : null);
    if (day == null || day < 0 || day > 6) {
      throw ArgumentError.value(
        value,
        'calendar.dayLabel.firstDay',
        'must be an integer in 0..6 (0 = Sunday)',
      );
    }
    return day;
  }

  /// Parses an explicit `nameMap`; `null` means no explicit configuration, with default names decided by locale.
  static List<String>? _resolveNames(
    Object? value, {
    required List<String> defaults,
    required List<String> chinese,
    required int count,
    required _CalendarLabelKind kind,
  }) {
    if (count == 0) return null;
    if (value is List) {
      final names = <String>[
        for (final item in value)
          if (item != null) item.toString(),
      ];
      if (names.length < count) {
        debugWarn(
          'calendar.${_kindName(kind)}.nameMap has ${names.length} entries; '
          'missing entries fall back to the built-in names.',
          key: 'calendar.nameMapLength.${_kindName(kind)}',
        );
        names.addAll(defaults.skip(names.length));
      }
      return List<String>.unmodifiable(names.take(count));
    }
    if (value is String) {
      final locale = value.trim().toLowerCase();
      if (locale == 'cn' || locale.startsWith('zh')) {
        return List<String>.unmodifiable(chinese);
      }
      if (locale == 'en' || locale.startsWith('en')) {
        return List<String>.unmodifiable(defaults);
      }
      debugWarn(
        'calendar.${_kindName(kind)}.nameMap "$value" is not a built-in '
        'locale; falling back to English names.',
        key: 'calendar.nameMapLocale.${_kindName(kind)}',
      );
      return List<String>.unmodifiable(defaults);
    }
    if (value != null) {
      debugWarn(
        'calendar.${_kindName(kind)}.nameMap must be a locale name or an '
        'array; the value was ignored.',
        key: 'calendar.nameMapType.${_kindName(kind)}',
      );
    }
    return null;
  }

  /// Built-in default text: `zh*` uses the Chinese language pack, the rest English (aligned with ECharts `SYSTEM_LANG`).
  static List<String> _defaultNames(_CalendarLabelKind kind, Locale locale) {
    switch (kind) {
      case _CalendarLabelKind.day:
        return List<String>.unmodifiable(<String>[
          for (var weekday = 0; weekday < 7; weekday++)
            LocalizedTimeNames.weekdayShort(locale, weekday),
        ]);
      case _CalendarLabelKind.month:
        return List<String>.unmodifiable(<String>[
          for (var month = 1; month <= 12; month++)
            LocalizedTimeNames.monthShort(locale, month),
        ]);
      case _CalendarLabelKind.year:
        return const <String>[];
    }
  }

  static String _kindName(_CalendarLabelKind kind) {
    switch (kind) {
      case _CalendarLabelKind.day:
        return 'dayLabel';
      case _CalendarLabelKind.month:
        return 'monthLabel';
      case _CalendarLabelKind.year:
        return 'yearLabel';
    }
  }

  static CalendarLength _parseLength(
    Object? value, {
    required double fallback,
    required String name,
  }) {
    if (value == null) return CalendarLength.pixels(fallback);
    if (value is num) {
      final pixels = value.toDouble();
      if (!pixels.isFinite || pixels < 0) {
        throw ArgumentError.value(value, name, 'must be a non-negative number');
      }
      return CalendarLength.pixels(pixels);
    }
    if (value is String) {
      final text = value.trim();
      if (text.endsWith('%')) {
        final percent = double.tryParse(text.substring(0, text.length - 1));
        if (percent != null && percent.isFinite && percent >= 0) {
          return CalendarLength.percent(percent);
        }
      } else {
        final pixels = double.tryParse(text);
        if (pixels != null && pixels.isFinite && pixels >= 0) {
          return CalendarLength.pixels(pixels);
        }
      }
    }
    throw ArgumentError.value(
      value,
      name,
      'must be a non-negative number or a percentage string',
    );
  }

  static Color? _parseColor(Object? value, String name) {
    if (value == null) return null;
    final color = parseColor(value);
    if (color == null) {
      debugWarn(
        '$name "$value" is not a supported color; the theme color is used.',
        key: 'calendar.color.$name',
      );
    }
    return color;
  }

  static double? _parseFontSize(Object? value) {
    if (value == null) return null;
    final size = value is num ? value.toDouble() : null;
    if (size == null || !size.isFinite || size <= 0) return null;
    return size;
  }

  static FontWeight? _parseFontWeight(Object? value) {
    if (value is num) {
      final index = (value.toInt() ~/ 100 - 1).clamp(0, 8);
      return FontWeight.values[index];
    }
    if (value is! String) return null;
    switch (value.trim()) {
      case 'normal':
        return FontWeight.normal;
      case 'bold':
        return FontWeight.bold;
      case 'bolder':
        return FontWeight.w700;
      case 'lighter':
        return FontWeight.w300;
    }
    return null;
  }
}

/// Calendar four-side layout.
///
/// Same convention as ECharts' `CalendarModel#mergeAndNormalizeLayoutParams`:
/// - When `cellSize` is explicit, prefer `cellWidth * week count` to fix the width;
/// - otherwise, when `width` / `left + right` are computable, use them;
/// - when neither is computable, degrade to `container width - left - (right ?? 0)`.
class CalendarLayout {
  /// Creates the layout.
  const CalendarLayout({
    this.left = const CalendarInset.pixels(80, explicit: false),
    this.top = const CalendarInset.pixels(60, explicit: false),
    this.right = const CalendarInset.unset(),
    this.bottom = const CalendarInset.unset(),
    this.width = const CalendarInset.unset(),
    this.height = const CalendarInset.unset(),
  });

  /// Left margin; defaults to 80px (ECharts `CalendarModel.defaultOption.left`).
  final CalendarInset left;

  /// Top margin; defaults to 60px (ECharts `CalendarModel.defaultOption.top`).
  final CalendarInset top;

  /// Right margin; decided by width when unspecified.
  final CalendarInset right;

  /// Bottom margin; decided by height when unspecified.
  final CalendarInset bottom;

  /// Explicit width.
  final CalendarInset width;

  /// Explicit height.
  final CalendarInset height;

  /// Whether the width can be computed directly from **user-explicit** layout parameters (`width` or `left + right`).
  ///
  /// Same convention as ECharts' `sizeCalculable(raw, hvIdx)`: only user options are considered, not the
  /// `left: 80 / top: 60` defaults; otherwise “only right + a fixed cellSize” would
  /// be misjudged as a computable width, silently degrading cellSize to auto.
  bool get widthFromBox =>
      width.isExplicit || (left.isExplicit && right.isExplicit);

  /// Whether the height can be computed directly from **user-explicit** layout parameters (`height` or `top + bottom`).
  bool get heightFromBox =>
      height.isExplicit || (top.isExplicit && bottom.isExplicit);

  /// Parses the `calendar` top-level four-side fields.
  static CalendarLayout parse(Map<String, dynamic> raw) {
    return CalendarLayout(
      left: _parseInset(raw['left'], horizontal: true, name: 'calendar.left') ??
          const CalendarInset.pixels(80, explicit: false),
      top: _parseInset(raw['top'], horizontal: false, name: 'calendar.top') ??
          const CalendarInset.pixels(60, explicit: false),
      right: _parseInset(
            raw['right'],
            horizontal: true,
            name: 'calendar.right',
          ) ??
          const CalendarInset.unset(),
      bottom: _parseInset(
            raw['bottom'],
            horizontal: false,
            name: 'calendar.bottom',
          ) ??
          const CalendarInset.unset(),
      width: _parseSize(raw['width'], 'calendar.width'),
      height: _parseSize(raw['height'], 'calendar.height'),
    );
  }

  static CalendarInset? _parseInset(
    Object? value, {
    required bool horizontal,
    required String name,
  }) {
    if (value == null) return null;
    if (value is num) {
      final pixels = value.toDouble();
      if (!pixels.isFinite) {
        throw ArgumentError.value(value, name, 'must be finite');
      }
      return CalendarInset.pixels(pixels);
    }
    if (value is! String) {
      throw ArgumentError.value(
        value,
        name,
        'must be a number, a percentage string, or an alignment keyword',
      );
    }
    final text = value.trim();
    if (horizontal) {
      if (text == 'center') return const CalendarInset.align('center');
      if (text == 'right') return const CalendarInset.align('right');
      if (text == 'left') return const CalendarInset.pixels(0);
    } else {
      if (text == 'middle' || text == 'center') {
        return const CalendarInset.align('middle');
      }
      if (text == 'bottom') return const CalendarInset.align('bottom');
      if (text == 'top') return const CalendarInset.pixels(0);
    }
    if (text.endsWith('%')) {
      final percent = double.tryParse(text.substring(0, text.length - 1));
      if (percent != null && percent.isFinite) {
        return CalendarInset.percent(percent);
      }
    } else {
      final pixels = double.tryParse(text);
      if (pixels != null && pixels.isFinite) {
        return CalendarInset.pixels(pixels);
      }
    }
    throw ArgumentError.value(value, name, 'unsupported position value');
  }

  static CalendarInset _parseSize(Object? value, String name) {
    if (value == null) return const CalendarInset.unset();
    if (value is num) {
      final pixels = value.toDouble();
      if (!pixels.isFinite || pixels < 0) {
        throw ArgumentError.value(value, name, 'must be a non-negative number');
      }
      return CalendarInset.pixels(pixels);
    }
    if (value is String) {
      final text = value.trim();
      if (text == 'auto') return const CalendarInset.unset();
      if (text.endsWith('%')) {
        final percent = double.tryParse(text.substring(0, text.length - 1));
        if (percent != null && percent.isFinite && percent >= 0) {
          return CalendarInset.percent(percent);
        }
      }
    }
    throw ArgumentError.value(
      value,
      name,
      'must be a non-negative number, a percentage string, or "auto"',
    );
  }
}

/// One edge / one size: px, a percentage, or an alignment keyword (left / top only).
class CalendarInset {
  /// Pixel value; [explicit] being `false` means this is a component default, not a user configuration.
  const CalendarInset.pixels(this.value, {bool explicit = true})
      : percent = null,
        align = null,
        isExplicit = explicit;

  /// Percentage relative to container width / height (`0..100`).
  const CalendarInset.percent(this.percent, {bool explicit = true})
      : value = null,
        align = null,
        isExplicit = explicit;

  /// Alignment keyword.
  const CalendarInset.align(this.align, {bool explicit = true})
      : value = null,
        percent = null,
        isExplicit = explicit;

  /// Unspecified.
  const CalendarInset.unset()
      : value = null,
        percent = null,
        align = null,
        isExplicit = false;

  /// Pixel value.
  final double? value;

  /// Percentage value.
  final double? percent;

  /// Alignment keyword: `center` / `middle` / `right` / `bottom`.
  final String? align;

  /// Whether it comes from a user option (the default left: 80 / top: 60 are `false`).
  final bool isExplicit;

  /// Whether it has a value (including component defaults and alignment keywords).
  bool get isSet => value != null || percent != null || align != null;

  /// Resolves to pixels; unspecified values or alignment keywords return `null`.
  double? resolve(double base) {
    final pixels = value;
    if (pixels != null) return pixels;
    final ratio = percent;
    if (ratio != null) return ratio / 100 * base;
    return null;
  }
}

/// A gap expressed in pixels or as a percentage.
class CalendarLength {
  /// Pixels.
  const CalendarLength.pixels(this.value) : isPercent = false;

  /// Percentage (relative to min(cellWidth, cellHeight)).
  const CalendarLength.percent(this.value) : isPercent = true;

  /// The raw number (px or percentage value).
  final double value;

  /// `true` means [value] is a percentage.
  final bool isPercent;

  /// Resolves to pixels.
  double resolve(double base) => isPercent ? value / 100 * base : value;
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }
  return null;
}

double? _asDouble(Object? value) {
  if (value is num) {
    final result = value.toDouble();
    return result.isFinite ? result : null;
  }
  if (value is String) return double.tryParse(value.trim());
  return null;
}
