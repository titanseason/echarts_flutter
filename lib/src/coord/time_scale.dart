import 'dart:math' as math;
import 'dart:ui' show Locale;

import 'localized_time_names.dart';
import 'scale.dart';
import 'tick.dart';

/// Time scale; unit/step selection is ported from ECharts' `TimeScale`.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/scale/Time.ts#calcNiceForTimeScale`: `approxInterval` → step level
/// - `src/scale/Time.ts#createIntervalTicks`: drill down by level, calendar stepping, `safeLimit`
/// - `src/scale/Time.ts#getDateInterval` / `#getMonthInterval` / `#getHourInterval`
///   / `#getMinutesAndSecondsInterval` / `#getMillisecondsInterval`
/// - `src/util/time.ts#roundTime`
///
/// **Invariant**: [min] / [max] are the data domain used for mapping, not expanded to “nice” boundaries;
/// ticks only land within `[min, max]`, strictly ascending. ECharts additionally appends the two non-round
/// `extent[0]` / `extent[1]` ticks, which this class does not: raw endpoints of a time axis usually land on arbitrary
/// milliseconds, and adding them would detach labels from the axis granularity.
///
/// **Simplification**: ECharts' `createIntervalTicks` merges several levels and extracts `tick.time` per level;
/// this class only keeps the “pick one level” semantics (see the drill-down rule in [ticks]),
/// leaving level information to the SP3 label layout.
class TimeScale implements Scale {
  /// Creates a time scale; internal values are uniformly millisecond timestamps.
  ///
  /// - [min] / [max]: the data domain, must be finite. `min > max` is swapped.
  /// - A zero span expands one day to each side, following ECharts’ `calcNiceForTimeScale`.
  /// - [splitNumber]: the expected segment count, must be `>= 1` (ECharts’
  ///   `axisDefault.timeAxis.splitNumber` defaults to 6).
  /// - [useUTC]: aligned with the ECharts top-level `useUTC`: `false` (default) means local, `true` means UTC.
  /// - [locale]: the language of month names; `zh`-prefixed locales use `1月`, the rest use `Jan`. Defaults to English,
  ///   leaving direct callers' output unchanged.
  TimeScale({
    required num min,
    required num max,
    int splitNumber = 6,
    this.useUTC = false,
    this.locale = const Locale('en'),
  }) : _splitNumber = splitNumber {
    if (splitNumber < 1) {
      throw ArgumentError.value(splitNumber, 'splitNumber', 'must be >= 1');
    }

    var lo = min.toDouble();
    var hi = max.toDouble();
    if (!lo.isFinite || !hi.isFinite) {
      throw ArgumentError('min/max must be finite, got [$min, $max]');
    }
    if (lo > hi) {
      final tmp = lo;
      lo = hi;
      hi = tmp;
    }
    if (lo == hi) {
      // `calcNiceForTimeScale`: `extent[0] -= ONE_DAY; extent[1] += ONE_DAY`.
      lo -= _oneDay;
      hi += _oneDay;
    }
    _min = lo;
    _max = hi;
  }

  /// Fail-safe upper bound of ECharts' `createIntervalTicks`.
  static const int safeTickLimit = 3000;

  static const int _oneSecond = 1000;
  static const int _oneMinute = _oneSecond * 60;
  static const int _oneHour = _oneMinute * 60;
  static const int _oneDay = _oneHour * 24;
  static const int _oneYear = _oneDay * 365;

  /// Coarse → fine, one-to-one with the label levels.
  static const List<_PrimaryUnit> _primaryDescending = [
    _PrimaryUnit.year,
    _PrimaryUnit.month,
    _PrimaryUnit.day,
    _PrimaryUnit.hour,
    _PrimaryUnit.minute,
    _PrimaryUnit.second,
    _PrimaryUnit.millisecond,
  ];

  final int _splitNumber;

  /// Aligned with the ECharts global option: `false` means local time, `true` means UTC.
  final bool useUTC;

  /// Language of month names (`zh`-prefixed means Chinese, otherwise English).
  final Locale locale;

  late final double _min;
  late final double _max;

  /// The selection result for the default `splitNumber`; the domain is fixed after construction, so it can be cached safely.
  late final _TimeLayout _defaultLayout = _layoutFor(_splitNumber);

  @override
  num get min => _min;

  @override
  num get max => _max;

  @override
  double normalize(num value) {
    final span = _max - _min;
    if (span == 0) {
      return 0;
    }
    return (value.toDouble() - _min) / span;
  }

  @override
  num invert(double t) => _min + t * (_max - _min);

  @override
  List<Tick> ticks({int? count}) {
    if (count != null && count < 1) {
      throw ArgumentError.value(count, 'count', 'must be >= 1');
    }
    final layout = count == null || count == _splitNumber
        ? _defaultLayout
        : _layoutFor(count);

    // Consistent with `createIntervalTicks`: drill down from the coarsest year level,
    // and stop at the last successful level once the count exceeds the target.
    var previous = const <int>[];
    var previousUnit = _primaryDescending.first;

    for (final unit in _primaryDescending) {
      final values = _generate(unit, _stepFor(unit, layout.approxInterval));
      if (values == null) {
        // Beyond safeLimit: degenerate input, return empty ticks (same fail-safe as LinearScale).
        return const <Tick>[];
      }

      if (values.length > layout.targetTickCount) {
        // ECharts' “don't drill down when the previous level is already not too sparse” rule:
        // `tickCount > target * 1.5 && lastLevelTickCount > target / 1.5`.
        if (previous.length > layout.targetTickCount / 1.5) {
          return _labelsFor(previous, previousUnit);
        }
        return _labelsFor(values, unit);
      }

      // Don’t keep drilling down when the previous level is already “not too sparse” (see the ECharts rule above);
      // an empty result does not overwrite previous, so sparse drills can still fall back to a coarser level.
      if (values.isNotEmpty) {
        previous = values;
        previousUnit = unit;
      }

      // `bottomUnitName === unitNames[i]`: stop refining once this level is reached.
      // Exception: when this level lands no tick at all inside the interval (e.g. a 500ms span falling between two
      // whole seconds), keep refining one level finer to borrow millisecond ticks, avoiding an empty axis.
      if (unit == layout.bottomUnit && values.isNotEmpty) {
        break;
      }
    }

    return _labelsFor(previous, previousUnit);
  }

  // ---------------------------------------------------------------------------
  // Unit selection (Time.ts#calcNiceForTimeScale)
  // ---------------------------------------------------------------------------

  _TimeLayout _layoutFor(int splitNumber) {
    final span = _max - _min;
    final approxInterval = span / splitNumber;
    final idx = math.min(
      _bisectScaleIntervals(approxInterval),
      _scaleIntervals.length - 1,
    );
    // `minLevelUnit = scaleIntervals[max(idx - 1, 0)]`: the finest level allowed to drill down to.
    final bottom = _scaleIntervals[math.max(idx - 1, 0)].unit.primary;

    return _TimeLayout(
      approxInterval: approxInterval,
      // `targetTickNum = innermostSpan / approxInterval`
      targetTickCount: span / approxInterval,
      bottomUnit: bottom,
    );
  }

  /// `bisect(scaleIntervals, approxInterval)`: the index of the first `interval >= approx`.
  static int _bisectScaleIntervals(double approxInterval) {
    var lo = 0;
    var hi = _scaleIntervals.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_scaleIntervals[mid].interval < approxInterval) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Step for each level (the switch in `createIntervalTicks`).
  ///
  /// Note the key is the **primary unit**: `quarter` / `half-year` go through `getMonthInterval`,
  /// `half-week` goes through `getDateInterval`, and `quarter-day` goes through `getHourInterval`.
  static int _stepFor(_PrimaryUnit unit, double approxInterval) {
    switch (unit) {
      case _PrimaryUnit.year:
        // `Math.max(1, Math.round(approxInterval / ONE_DAY / 365))`
        return math.max(1, (approxInterval / _oneYear).round());
      case _PrimaryUnit.month:
        return _getMonthInterval(approxInterval);
      case _PrimaryUnit.day:
        return _getDateInterval(approxInterval);
      case _PrimaryUnit.hour:
        return _getHourInterval(approxInterval);
      case _PrimaryUnit.minute:
        return _getMinutesAndSecondsInterval(approxInterval, isMinutes: true);
      case _PrimaryUnit.second:
        return _getMinutesAndSecondsInterval(approxInterval, isMinutes: false);
      case _PrimaryUnit.millisecond:
        return _getMillisecondsInterval(approxInterval);
    }
  }

  /// `getDateInterval`: the `daysInMonth` parameter is unused in ECharts (kept as 31).
  static int _getDateInterval(double approxInterval) {
    final days = approxInterval / _oneDay;
    if (days > 16) {
      return 16;
    }
    if (days > 7.5) {
      return 7;
    }
    if (days > 3.5) {
      return 4;
    }
    return days > 1.5 ? 2 : 1;
  }

  /// `getMonthInterval`: approximates one month as 30 days.
  static int _getMonthInterval(double approxInterval) {
    final months = approxInterval / (30 * _oneDay);
    if (months > 6) {
      return 6;
    }
    if (months > 3) {
      return 3;
    }
    return months > 2 ? 2 : 1;
  }

  static int _getHourInterval(double approxInterval) {
    final hours = approxInterval / _oneHour;
    if (hours > 12) {
      return 12;
    }
    if (hours > 6) {
      return 6;
    }
    if (hours > 3.5) {
      return 4;
    }
    return hours > 2 ? 2 : 1;
  }

  static int _getMinutesAndSecondsInterval(
    double approxInterval, {
    required bool isMinutes,
  }) {
    final units = approxInterval / (isMinutes ? _oneMinute : _oneSecond);
    if (units > 30) {
      return 30;
    }
    if (units > 20) {
      return 20;
    }
    if (units > 15) {
      return 15;
    }
    if (units > 10) {
      return 10;
    }
    if (units > 5) {
      return 5;
    }
    return units > 2 ? 2 : 1;
  }

  /// `getMillisecondsInterval`: `Math.max(nice(approx, true), 1)`.
  ///
  /// ECharts' `scaleIntervals` starts at `second`, so a normal span never selects the
  /// millisecond level; this branch is kept to mirror the `Time.ts` level table entry by entry.
  static int _getMillisecondsInterval(double approxInterval) {
    return math.max(_niceNumber(approxInterval), 1);
  }

  /// `nice(val, true)`: snaps to `{1,2,3,5,10} × 10^n`.
  static int _niceNumber(double val) {
    if (val <= 0) {
      return 1;
    }
    final exponent = (math.log(val) / math.ln10).floor();
    final exp10 = math.pow(10, exponent).toDouble();
    final f = val / exp10;
    final double nf;
    if (f < 1.5) {
      nf = 1;
    } else if (f < 2.5) {
      nf = 2;
    } else if (f < 4) {
      nf = 3;
    } else if (f < 7) {
      nf = 5;
    } else {
      nf = 10;
    }
    return (nf * exp10).round();
  }

  // ---------------------------------------------------------------------------
  // Tick generation (Time.ts#createIntervalTicks / util/time.ts#roundTime)
  // ---------------------------------------------------------------------------

  /// Generates tick values for one level; `null` means the [safeTickLimit] was exceeded.
  ///
  /// The start aligns to the upper boundary of the level (`getFirstTimestampOfUnit`): days are counted from the 1st of the month
  /// and months from January of the year — that is what makes ticks “round”.
  List<int>? _generate(_PrimaryUnit unit, int step) {
    final out = <int>[];
    var date = _fromMillis(_firstTimestampOfUnit(unit));
    var iterations = 0;

    while (true) {
      final value = date.millisecondsSinceEpoch;
      if (value > _max) {
        break;
      }
      if (value >= _min) {
        out.add(value);
      }
      if (++iterations > safeTickLimit) {
        return null;
      }
      date = _advance(date, unit, step);
    }
    return out;
  }

  /// `getFirstTimestampOfUnit`: `roundTime` to the upper primary unit.
  int _firstTimestampOfUnit(_PrimaryUnit unit) {
    final parentIdx = math.max(0, unit.index - 1);
    return _roundTo(_primaryDescending[parentIdx]);
  }

  /// `util/time.ts#roundTime`: zeroes the lower fields.
  int _roundTo(_PrimaryUnit unit) {
    final d = _fromMillis(_min.floor());
    final DateTime rounded;
    switch (unit) {
      case _PrimaryUnit.year:
        rounded = _build(d.year);
      case _PrimaryUnit.month:
        rounded = _build(d.year, d.month);
      case _PrimaryUnit.day:
        rounded = _build(d.year, d.month, d.day);
      case _PrimaryUnit.hour:
        rounded = _build(d.year, d.month, d.day, d.hour);
      case _PrimaryUnit.minute:
        rounded = _build(d.year, d.month, d.day, d.hour, d.minute);
      case _PrimaryUnit.second:
        rounded = _build(d.year, d.month, d.day, d.hour, d.minute, d.second);
      case _PrimaryUnit.millisecond:
        rounded = d;
    }
    return rounded.millisecondsSinceEpoch;
  }

  /// Advances one step: year / month by calendar fields, the rest by fixed milliseconds.
  DateTime _advance(DateTime date, _PrimaryUnit unit, int step) {
    switch (unit) {
      case _PrimaryUnit.year:
        return _build(date.year + step, date.month, date.day, date.hour,
            date.minute, date.second, date.millisecond);
      case _PrimaryUnit.month:
        // DateTime carries correctly (month = 13 → January of the next year).
        return _build(date.year, date.month + step, date.day, date.hour,
            date.minute, date.second, date.millisecond);
      case _PrimaryUnit.day:
      case _PrimaryUnit.hour:
      case _PrimaryUnit.minute:
      case _PrimaryUnit.second:
      case _PrimaryUnit.millisecond:
        return date.add(Duration(milliseconds: step * _millisOf(unit)));
    }
  }

  static int _millisOf(_PrimaryUnit unit) {
    switch (unit) {
      case _PrimaryUnit.day:
        return _oneDay;
      case _PrimaryUnit.hour:
        return _oneHour;
      case _PrimaryUnit.minute:
        return _oneMinute;
      case _PrimaryUnit.second:
        return _oneSecond;
      case _PrimaryUnit.millisecond:
        return 1;
      case _PrimaryUnit.year:
      case _PrimaryUnit.month:
        // Handled by the calendar branch of [_advance]; never reaches here.
        throw StateError('calendar unit has no fixed millisecond length');
    }
  }

  DateTime _fromMillis(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: useUTC);

  DateTime _build(
    int year, [
    int month = 1,
    int day = 1,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
  ]) =>
      useUTC
          ? DateTime.utc(year, month, day, hour, minute, second, millisecond)
          : DateTime(year, month, day, hour, minute, second, millisecond);

  /// Labels take their template from the generating level, not from each value’s precision: a month-level tick lands on
  /// January 1, and deriving from precision would only give `2026`, inconsistent with `2026-03` on the same axis.
  List<Tick> _labelsFor(List<int> values, _PrimaryUnit unit) {
    // Months use `{MMM}` (English `Nov` / Chinese `11月`), days use `{d}` (day number only);
    // whole-year boundaries show the year when the span exceeds one year.
    final spansYears = _max - _min > _oneYear;
    return <Tick>[
      for (final value in values)
        Tick(value, _labelForValue(value, unit, spansYears)),
    ];
  }

  String _labelForValue(int millis, _PrimaryUnit unit, bool spansYears) {
    final date = _fromMillis(millis);
    switch (unit) {
      case _PrimaryUnit.year:
        return date.year.toString();
      case _PrimaryUnit.month:
        if (spansYears && date.month == 1 && date.day == 1) {
          return date.year.toString();
        }
        return LocalizedTimeNames.monthShort(locale, date.month);
      case _PrimaryUnit.day:
        return date.day.toString();
      case _PrimaryUnit.hour:
      case _PrimaryUnit.minute:
        return '${_two(date.hour)}:${_two(date.minute)}';
      case _PrimaryUnit.second:
        return '${_two(date.hour)}:${_two(date.minute)}:${_two(date.second)}';
      case _PrimaryUnit.millisecond:
        return '${_two(date.hour)}:${_two(date.minute)}:${_two(date.second)}.'
            '${date.millisecond.toString().padLeft(3, '0')}';
    }
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

/// Primary time units, in coarse-to-fine order (aligned with `util/time.ts#primaryTimeUnits`).
enum _PrimaryUnit { year, month, day, hour, minute, second, millisecond }

/// ECharts' `Time.ts#scaleIntervals`: level thresholds and step bases, which **must** stay ascending.
const List<_ScaleInterval> _scaleIntervals = [
  _ScaleInterval(_TimeUnit.second, 1000), // 1s
  _ScaleInterval(_TimeUnit.minute, 60 * 1000), // 1m
  _ScaleInterval(_TimeUnit.hour, 60 * 60 * 1000), // 1h
  _ScaleInterval(_TimeUnit.quarterDay, 6 * 60 * 60 * 1000), // 6h
  _ScaleInterval(_TimeUnit.halfDay, 12 * 60 * 60 * 1000), // 12h
  // `ONE_DAY * 1.2` (ECharts writes it as a float; it must land as an integer in a const list).
  _ScaleInterval(_TimeUnit.day, 103680000), // 1.2d
  _ScaleInterval(_TimeUnit.halfWeek, 302400000), // 3.5d
  _ScaleInterval(_TimeUnit.week, 604800000), // 7d
  _ScaleInterval(_TimeUnit.month, 2678400000), // 31d
  _ScaleInterval(_TimeUnit.quarter, 8208000000), // 95d
  _ScaleInterval(_TimeUnit.halfYear, 15768000000), // 182.5d
  _ScaleInterval(_TimeUnit.year, 31536000000), // 365d
];

/// Sub-levels (aligned with `util/time.ts#timeUnits`), used to fold the threshold table into primary units.
enum _TimeUnit {
  year,
  halfYear,
  quarter,
  month,
  week,
  halfWeek,
  day,
  halfDay,
  quarterDay,
  hour,
  minute,
  second,
  millisecond;

  /// `util/time.ts#getPrimaryTimeUnit`.
  _PrimaryUnit get primary {
    switch (this) {
      case _TimeUnit.halfYear:
      case _TimeUnit.quarter:
        return _PrimaryUnit.month;
      case _TimeUnit.week:
      case _TimeUnit.halfWeek:
        return _PrimaryUnit.day;
      case _TimeUnit.halfDay:
      case _TimeUnit.quarterDay:
        return _PrimaryUnit.hour;
      case _TimeUnit.year:
        return _PrimaryUnit.year;
      case _TimeUnit.month:
        return _PrimaryUnit.month;
      case _TimeUnit.day:
        return _PrimaryUnit.day;
      case _TimeUnit.hour:
        return _PrimaryUnit.hour;
      case _TimeUnit.minute:
        return _PrimaryUnit.minute;
      case _TimeUnit.second:
        return _PrimaryUnit.second;
      case _TimeUnit.millisecond:
        return _PrimaryUnit.millisecond;
    }
  }
}

/// One row of `scaleIntervals`: level + representative interval (milliseconds).
class _ScaleInterval {
  const _ScaleInterval(this.unit, this.interval);

  final _TimeUnit unit;
  final int interval;
}

/// Result of one `calcNiceForTimeScale`.
class _TimeLayout {
  const _TimeLayout({
    required this.approxInterval,
    required this.targetTickCount,
    required this.bottomUnit,
  });

  final double approxInterval;
  final double targetTickCount;
  final _PrimaryUnit bottomUnit;
}
