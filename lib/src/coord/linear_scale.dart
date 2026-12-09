import 'dart:math' as math;

import 'scale.dart';
import 'tick.dart';

/// Linear scale; the tick algorithm is aligned with ECharts' `IntervalScale`.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/util/number.ts#nice` / `#getPrecision` / `#quantityExponent` / `#round`
/// - `src/scale/helper.ts#intervalScaleNiceTicks` / `#getIntervalPrecision`
/// - `src/coord/axisNiceTicks.ts#intervalScaleCalcNiceTicks`
/// - `src/scale/Interval.ts#getTicks`
///
/// **Invariant**: [min] / [max] are the data domain used for mapping, **not expanded to nice boundaries**.
/// Whether to align to zero and whether to expand are decided by the option layer (SP3); this class only does two things at construction:
/// swapping `min > max`, and expanding a zero span following ECharts rules.
class LinearScale implements Scale {
  /// Creates a linear scale.
  ///
  /// - [min] / [max]: the data domain, defaulting to `0` / `1`. `min > max` is swapped.
  /// - [splitNumber]: the expected segment count, must be `>= 1`.
  /// - [interval]: an explicit step; once a valid value is given, [nice] no longer changes the step.
  ///   Non-positive / non-finite values are treated as “unspecified” (falling back to the nice path, consistent with the design doc).
  /// - [nice]: whether to snap `span / splitNumber` to `{1,2,3,5,10} × 10^n`.
  /// - [minInterval] / [maxInterval]: clamp the computed step (aligned with
  ///   `axisNiceTicks.ts#intervalScaleCalcNiceTicks`: `min` first, then `max`).
  ///   Only applies to the **computed** interval; ignored when [interval] is explicit.
  ///   Non-positive / non-finite values are treated as “unspecified”.
  /// - [autoMin] / [autoMax]: whether that end comes from the data range (rather than explicit user configuration).
  ///   When `true`, it expands outward to an integer multiple of
  ///   interval following ECharts `IntervalScale#calcNiceExtent`; when `false`, the passed value is kept (explicit `min` / `max`).
  ///   Defaults to `false`, leaving the existing semantics of directly constructing a `LinearScale` unchanged.
  LinearScale({
    num? min,
    num? max,
    int splitNumber = 5,
    num? interval,
    bool nice = true,
    num? minInterval,
    num? maxInterval,
    bool autoMin = false,
    bool autoMax = false,
  })  : _splitNumber = splitNumber,
        _nice = nice,
        _autoMin = autoMin,
        _autoMax = autoMax,
        _explicitInterval = _positiveOrNull(interval),
        _minInterval = _positiveOrNull(minInterval),
        _maxInterval = _positiveOrNull(maxInterval) {
    if (splitNumber < 1) {
      throw ArgumentError.value(splitNumber, 'splitNumber', 'must be >= 1');
    }

    var lo = (min ?? 0).toDouble();
    var hi = (max ?? 1).toDouble();
    if (!lo.isFinite || !hi.isFinite) {
      throw ArgumentError('min/max must be finite, got [$min, $max]');
    }
    if (lo > hi) {
      final tmp = lo;
      lo = hi;
      hi = tmp;
    }
    if (lo == hi) {
      // Zero span: ECharts expands to both sides by |v|/2; when v == 0 it degrades to [0, 1].
      if (lo != 0) {
        final half = lo.abs() / 2;
        hi = lo + half;
        lo = lo - half;
      } else {
        lo = 0;
        hi = 1;
      }
    }
    if (!(hi - lo).isFinite) {
      throw ArgumentError.value(
        hi,
        'max',
        'span (max - min) must be finite, got min=$lo, max=$hi',
      );
    }
    // No convergence is applied to min / max: they are the mapping domain, and converging them would only move them away from the caller-given values
    // (e.g. 1234567890123 converged to 10 significant digits becomes 1234567890000).
    // Endpoint precision is handled separately in `ticks()`.
    _rawMin = lo;
    _rawMax = hi;
    // ECharts `calcNiceExtent`: data ends (auto) expand outward to integer multiples of interval,
    // explicit ends keep their original values. The expanded result is used for both mapping and ticks.
    _defaultLayout = _layoutFor(_splitNumber);
    _min = _defaultLayout.min;
    _max = _defaultLayout.max;
  }

  /// Fail-safe upper bound of ECharts' `IntervalScale.getTicks`.
  static const int _safeTickLimit = 3000;

  /// Trims trailing 0s from labels; hoisted to a static field to avoid compiling the regex on every format.
  static final RegExp _trailingZeros = RegExp(r'0+$');

  final int _splitNumber;
  final bool _nice;
  final bool _autoMin;
  final bool _autoMax;
  final double? _explicitInterval;
  final double? _minInterval;
  final double? _maxInterval;

  /// The caller-provided original range (before expansion).
  late final double _rawMin;
  late final double _rawMax;

  late final double _min;
  late final double _max;

  /// The layout for the default `splitNumber`; the domain is fixed after construction, so it can be cached safely.
  late final _TicksLayout _defaultLayout;

  @override
  num get min => _min;

  @override
  num get max => _max;

  /// Tick step (the interval after `intervalScaleNiceTicks`), converged to interval precision.
  num get step => _roundTo(_defaultLayout.interval, _defaultLayout.precision);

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
    final interval = layout.interval;

    // Consistent with `IntervalScale.getTicks`: when the interval is 0, no ticks are produced.
    if (interval == 0) {
      return const <Tick>[];
    }

    final ticks = <Tick>[];

    // Consistent with `IntervalScale.getTicks`: only nice ticks accumulated by interval are
    // converged to interval precision; original endpoints use their original values (ECharts also pushes the
    // original `extent[0]` / `extent[1]`), otherwise magnitudes like 1.7e12 would collapse the
    // endpoints into equal values for lack of precision.
    void pushNice(double value) {
      final rounded = _roundTo(value, layout.precision);
      ticks.add(Tick(rounded, _labelFor(rounded, layout.precision)));
    }

    void pushRaw(double value) {
      ticks.add(Tick(value, _labelFor(value, layout.precision)));
    }

    // When the original min is smaller than the first nice tick after inward rounding, place the original endpoint first.
    if (_min < layout.niceMin) {
      pushRaw(_min);
    }

    var tick = layout.niceMin;
    // With an explicit interval, the first tick is the original min value (the `extent[0]` pushed by ECharts),
    // not converged to interval precision, or min’s own decimal places would be wiped out.
    final anchorRaw = _explicitInterval != null;
    var firstTick = true;
    if (tick.isFinite && layout.niceMax.isFinite) {
      while (tick <= layout.niceMax) {
        if (firstTick && anchorRaw) {
          pushRaw(tick);
        } else {
          pushNice(tick);
        }
        firstTick = false;
        // Accumulate with rounding to precision, eliminating floating-point tail errors.
        final next = _roundTo(tick + interval, layout.precision);
        if (next == tick) {
          break;
        }
        tick = next;
        if (ticks.length > _safeTickLimit) {
          return const <Tick>[];
        }
      }
    }

    // When the last nice tick is smaller than the original max, append the original endpoint.
    final lastNiceTick =
        ticks.isNotEmpty ? ticks.last.value.toDouble() : layout.niceMax;
    if (_max > lastNiceTick) {
      pushRaw(_max);
    }

    return ticks;
  }

  /// Labels must be produced from the same number as [Tick.value], or label and value will diverge.
  /// Endpoint values may carry decimal places beyond the interval precision, so the precision takes
  /// `max(intervalPrecision, getPrecision(value))`.
  static String _labelFor(double value, int intervalPrecision) {
    final precision = math.max(intervalPrecision, _getPrecision(value));
    final text = _formatLabel(value, precision);
    // `_formatLabel` clamps decimals to 20, so endpoints like `1e-30` would degrade to "0".
    // In that case fall back to Dart’s own string form (exponential notation), so the label can still be parsed back to the value.
    if (double.parse(text) != value) return value.toString();
    return _addCommas(text);
  }

  /// Inserts a comma every three digits in the integer part (ECharts' `IntervalScale.getLabel`
  /// `addCommas`); the decimal part and minus sign are kept as-is.
  static String _addCommas(String text) {
    if (text.contains('e') || text.contains('E')) return text;
    final dot = text.indexOf('.');
    final integer = dot < 0 ? text : text.substring(0, dot);
    final fraction = dot < 0 ? '' : text.substring(dot);
    final negative = integer.startsWith('-');
    final digits = negative ? integer.substring(1) : integer;
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return '${negative ? '-' : ''}$buffer$fraction';
  }

  // ---------------------------------------------------------------------------
  // Tick layout (intervalScaleNiceTicks + the interval clamping of axisNiceTicks)
  // ---------------------------------------------------------------------------

  _TicksLayout _layoutFor(int splitNumber) {
    final span = _rawMax - _rawMin;
    final explicit = _explicitInterval;

    final double interval;
    if (explicit != null) {
      // Design doc §5.1 step 7: an explicit interval skips nice and clamping.
      interval = explicit;
    } else {
      final raw = span / splitNumber;
      var computed = _nice ? _niceNumber(raw) : raw;
      final minInterval = _minInterval;
      if (minInterval != null && computed < minInterval) {
        computed = minInterval;
      }
      final maxInterval = _maxInterval;
      if (maxInterval != null && computed > maxInterval) {
        computed = maxInterval;
      }
      interval = computed;
    }

    final precision = _getIntervalPrecision(interval);
    // ECharts `IntervalScale#calcNiceExtent`: data ends expand outward to integer multiples of
    // interval, explicit ends keep their original values. `niceExtent` is then rounded inward and used to generate the inner
    // ticks; explicit endpoints outside the inner ticks are appended by `ticks()`.
    final double effectiveMin;
    final double effectiveMax;
    if (_autoMin) {
      effectiveMin =
          _roundTo((_rawMin / interval).floorToDouble() * interval, precision);
    } else {
      effectiveMin = _rawMin;
    }
    if (_autoMax) {
      effectiveMax =
          _roundTo((_rawMax / interval).ceilToDouble() * interval, precision);
    } else {
      effectiveMax = _rawMax;
    }

    final double niceMin;
    final double niceMax;
    // With an explicit interval, ECharts takes the `setConfig` branch where `niceExtent == null`:
    // `niceExtent = extent.slice()`, i.e. ticks are anchored on the original min rather than on interval multiples.
    // Example: min=3, max=97, interval=25 → [3, 28, 53, 78, 97].
    final bool anchorRaw = explicit != null;
    if (anchorRaw) {
      niceMin = effectiveMin;
      niceMax = effectiveMax;
    } else {
      // Round inward toward the valid interval.
      niceMin = _roundTo(
          (effectiveMin / interval).ceilToDouble() * interval, precision);
      niceMax = _roundTo(
          (effectiveMax / interval).floorToDouble() * interval, precision);
    }
    return _TicksLayout(
      min: effectiveMin,
      max: effectiveMax,
      interval: interval,
      precision: precision,
      niceMin: niceMin,
      niceMax: niceMax,
    );
  }

  // ---------------------------------------------------------------------------
  // ECharts number utilities (src/util/number.ts)
  // ---------------------------------------------------------------------------

  /// Normalizes an optional number into “a positive finite number, or null”.
  static double? _positiveOrNull(num? value) {
    if (value == null) {
      return null;
    }
    final v = value.toDouble();
    return v.isFinite && v > 0 ? v : null;
  }

  /// `nice(val, true)`: snaps to `{1,2,3,5,10} × 10^n`,
  /// with thresholds `1.5 / 2.5 / 4 / 7`. The argument is always positive (`span / splitNumber`).
  static double _niceNumber(double val) {
    if (val == 0) {
      // Consistent with ECharts `nice(0)`.
      return 1;
    }
    final exponent = _quantityExponent(val);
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

    // Fixes IEEE 754 tail errors: the JS version is `round(val, -exponent)`,
    // where `round` clamps precision to `[0, 20]`.
    return _roundTo(nf * exp10, -exponent);
  }

  /// Magnitude: `quantityExponent`.
  static int _quantityExponent(double val) {
    if (val == 0) {
      return 0;
    }
    final abs = val.abs();
    var exp = (math.log(abs) / math.ln10).floor();
    // Corrects the precision loss of Math.log: #11249
    if (abs / math.pow(10, exp) >= 10) {
      exp++;
    }
    return exp;
  }

  /// `getIntervalPrecision(niceInterval)`: keeps 2 extra digits for tick accumulation.
  static int _getIntervalPrecision(double interval) =>
      _getPrecision(interval) + 2;

  /// `getPrecision`: the fewest decimal places that can represent [val] exactly.
  static int _getPrecision(double val) {
    if (val.isNaN) {
      return 0;
    }
    if (val > 1e-14) {
      var e = 1.0;
      for (var i = 0; i < 15; i++, e *= 10) {
        if ((val * e).round() / e == val) {
          return i;
        }
      }
    }
    return _getPrecisionSafe(val);
  }

  /// `getPrecisionSafe`: the slow but stable version, counting decimal places from the decimal literal.
  static int _getPrecisionSafe(double val) {
    final str = val.toString().toLowerCase();
    final eIndex = str.indexOf('e');
    final exp = eIndex > 0 ? int.parse(str.substring(eIndex + 1)) : 0;
    final significandLen = eIndex > 0 ? eIndex : str.length;
    final dotIndex = str.indexOf('.');
    final decimalLen = dotIndex < 0 ? 0 : significandLen - 1 - dotIndex;
    return math.max(0, decimalLen - exp);
  }

  /// `round(x, precision)`: fixed-point rounding after clamping precision to `[0, 20]`.
  static double _roundTo(double value, int precision) {
    final p = precision.clamp(0, 20);
    return double.parse(value.toStringAsFixed(p));
  }

  /// Tick text: formatted to interval precision with excess 0s trimmed.
  static String _formatLabel(double value, int precision) {
    var text = value.toStringAsFixed(precision.clamp(0, 20));
    if (text.contains('.')) {
      text = text.replaceFirst(_trailingZeros, '');
      if (text.endsWith('.')) {
        text = text.substring(0, text.length - 1);
      }
    }
    if (text == '-0') {
      text = '0';
    }
    return text;
  }
}

/// Result of `intervalScaleNiceTicks`: step, rounding precision, and the inward-rounded interval.
class _TicksLayout {
  const _TicksLayout({
    required this.min,
    required this.max,
    required this.interval,
    required this.precision,
    required this.niceMin,
    required this.niceMax,
  });

  /// The expanded effective range (data ends expanded outward, explicit ends keep their original values).
  final double min;
  final double max;
  final double interval;
  final int precision;
  final double niceMin;
  final double niceMax;
}
