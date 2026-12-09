import 'dart:math' as math;

import 'rounding.dart';
import 'scale.dart';
import 'tick.dart';

/// Log scale; the tick algorithm is aligned with ECharts' `LogScale`.
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/scale/Log.ts#getTicks` / `mapperMethods.normalize` / `scale`
/// - `src/scale/helper.ts#logScaleLogTick` / `#logScalePowTick`
///
/// **Invariant**: the log transform only affects mapping and tick generation; [min] / [max] are always the original data domain
/// (values after exponentiation), **not** values in log space.
///
/// Tick generation matches ECharts: first compute the interval and tick positions in log space with [LinearScale]
/// (i.e. `IntervalScale`), then exponentiate each with `pow(base, tick)`.
/// So `min = 1, max = 1000, splitNumber = 5` yields 7 ticks,
/// including `10^0.5 ≈ 3.16227766` — not simply `base^k`.
///
/// The coordinate layer does not depend on the Flutter Widget layer: this class only does pure numeric computation.
class LogScale implements Scale {
  /// Creates a log scale.
  ///
  /// - [min] / [max]: the data domain (original values after exponentiation), must be `> 0` and finite;
  ///   non-positive values throw [ArgumentError] (undefined in log space). `min > max` is swapped.
  /// - [logBase]: the base, must be `> 1`, defaulting to `10`. `<= 1` would yield non-ascending ticks
  ///   (the logarithm is undefined for base `1`), so it is rejected outright.
  /// - [splitNumber]: the expected segment count (in log space), must be `>= 1`.
  /// - [autoMin] / [autoMax]: whether that end comes from the data range. When `true`, it is expanded outward to an integer power of `base` following ECharts
  ///   `logScaleCalcNiceTicks`; an explicit end keeps its original value.
  LogScale({
    required num min,
    required num max,
    num logBase = 10,
    int splitNumber = 5,
    bool autoMin = false,
    bool autoMax = false,
  })  : _splitNumber = splitNumber,
        _autoMin = autoMin,
        _autoMax = autoMax {
    final base = logBase.toDouble();
    if (!base.isFinite || base <= 1) {
      throw ArgumentError.value(
          logBase, 'logBase', 'must be a finite number > 1');
    }
    if (splitNumber < 1) {
      throw ArgumentError.value(splitNumber, 'splitNumber', 'must be >= 1');
    }

    _logBase = base;
    _lnBase = math.log(base);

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
    // Consistent with ECharts' `setExtent2` `noNegative` check: the log domain does not accept non-positive numbers.
    if (lo <= 0) {
      throw ArgumentError.value(min, 'min', 'must be > 0 for a log scale');
    }
    if (hi <= 0) {
      throw ArgumentError.value(max, 'max', 'must be > 0 for a log scale');
    }
    if (lo == hi) {
      // Zero span: consistent with `LinearScale` / `intervalScaleEnsureValidExtent`,
      // expand to both sides by |v|/2, ensuring the log-space interval is non-degenerate and ticks are strictly ascending.
      final half = lo.abs() / 2;
      lo -= half;
      hi += half;
    }

    // The log-space endpoints are derived values (log10(1e-9) actually gives -8.999999999999998),
    // so converge by significant digits first, then compute interval / expansion.
    final logLo = roundSignificant(_log(lo));
    final logHi = roundSignificant(_log(hi));
    final span = logHi - logLo;

    // ECharts `logScaleCalcNiceTicks`: the interval is an integer power of base, minimum 1;
    // when `err <= 0.5`, enlarge it by one step so the tick count approaches splitNumber.
    var interval =
        math.pow(10, (math.log(span) / math.ln10).floor()).toDouble();
    if (interval < 1 || !interval.isFinite) interval = 1;
    final err = _splitNumber / span * interval;
    if (err <= 0.5) interval *= 10;

    final logMin = _autoMin
        ? _roundTo((logLo / interval).floorToDouble() * interval)
        : logLo;
    final logMax = _autoMax
        ? _roundTo((logHi / interval).ceilToDouble() * interval)
        : logHi;
    _logMin = logMin;
    _logMax = logMax;
    _interval = interval;
    _min = _autoMin ? _roundResult(math.pow(_logBase, logMin).toDouble()) : lo;
    _max = _autoMax ? _roundResult(math.pow(_logBase, logMax).toDouble()) : hi;
  }

  /// Threshold for allowing scientific notation only for extreme values: outside `[1e-6, 1e15)` uses exponential form.
  static const double _sciLower = 1e-6;
  static const double _sciUpper = 1e15;

  /// Significant digits for labels (within the ordinary decimal range).
  static const int _labelSignificantDigits = 6;

  final int _splitNumber;
  final bool _autoMin;
  final bool _autoMax;

  late final double _logBase;
  late final double _lnBase;
  late final double _logMin;
  late final double _logMax;
  late final double _interval;
  late final double _min;
  late final double _max;

  /// The log base.
  num get logBase => _logBase;

  @override
  num get min => _min;

  @override
  num get max => _max;

  /// `(log_b(v) - log_b(min)) / (log_b(max) - log_b(min))`.
  ///
  /// No clipping: out-of-range values map outside `[0, 1]`. For `v <= 0` the logarithm is undefined,
  /// and the result is `-Infinity` / `NaN` (the render layer decides how to discard it).
  @override
  double normalize(num value) {
    final span = _logMax - _logMin;
    if (span == 0) return 0;
    return (_log(value.toDouble()) - _logMin) / span;
  }

  /// `pow(base, t * (log_b(max) - log_b(min)) + log_b(min))`.
  @override
  num invert(double t) {
    final logValue = _logMin + t * (_logMax - _logMin);
    return _roundResult(math.pow(_logBase, logValue).toDouble());
  }

  @override
  List<Tick> ticks({int? count}) {
    // `count` does not participate: in ECharts LogScale, the interval is jointly determined by span and splitNumber,
    // so a temporary count does not re-expand the axis.
    final ticks = <Tick>[];
    final firstNice = (_logMin / _interval).ceilToDouble() * _interval;
    final lastNice = (_logMax / _interval).floorToDouble() * _interval;

    // When a fixed end falls outside the first nice tick, place the original endpoint first.
    if (!_autoMin && _log(_min) < firstNice - 1e-9) {
      ticks.add(Tick(_min, _formatLabel(_min)));
    }

    for (var logValue = firstNice;
        logValue <= lastNice + 1e-9;
        logValue += _interval) {
      final rounded = _roundTo(logValue);
      final value = _roundResult(math.pow(_logBase, rounded).toDouble());
      ticks.add(Tick(value, _formatLabel(value)));
    }

    // When a fixed end falls outside the last nice tick, append the original endpoint.
    if (!_autoMax && _log(_max) > lastNice + 1e-9) {
      ticks.add(Tick(_max, _formatLabel(_max)));
    }
    return ticks;
  }

  /// Rounds to 10 significant digits, avoiding `pow(base, log(x))` tail errors entering the endpoints.
  static double _roundTo(double value) => roundSignificant(value);

  /// `logScaleLogTick`: the change-of-base formula; `log10` is not used so any base is supported.
  double _log(double value) => math.log(value) / _lnBase;

  /// Results are converged to 10 significant digits, eliminating floating-point tail errors (see [roundSignificant]).
  static double _roundResult(double value) => roundSignificant(value);

  /// Tick text: decimals within the ordinary range (at most 6 significant digits); extreme values degrade to scientific notation.
  static String _formatLabel(double value) {
    if (!value.isFinite) {
      return value.toString();
    }
    final abs = value.abs();
    if (abs == 0) {
      return '0';
    }
    if (abs < _sciLower || abs >= _sciUpper) {
      return _trimExponential(value.toString());
    }
    final exponent = (math.log(abs) / math.ln10).floor();
    final decimals = (_labelSignificantDigits - 1 - exponent).clamp(0, 20);
    var text = value.toStringAsFixed(decimals);
    if (text.contains('.')) {
      text = text.replaceFirst(_trailingZeros, '');
      if (text.endsWith('.')) {
        text = text.substring(0, text.length - 1);
      }
    }
    return text == '-0' ? '0' : text;
  }

  static final RegExp _trailingZeros = RegExp(r'0+$');

  /// Like `1e+16` / `1.5e-7`: strip trailing zeros from the mantissa and pad the exponent with a `+` sign.
  static String _trimExponential(String text) {
    final eIndex = text.indexOf('e');
    if (eIndex < 0) {
      return text;
    }
    var mantissa = text.substring(0, eIndex);
    var exponent = text.substring(eIndex + 1);
    if (mantissa.contains('.')) {
      mantissa = mantissa.replaceFirst(_trailingZeros, '');
      if (mantissa.endsWith('.')) {
        mantissa = mantissa.substring(0, mantissa.length - 1);
      }
    }
    if (!exponent.startsWith('+') && !exponent.startsWith('-')) {
      exponent = '+$exponent';
    }
    return '${mantissa}e$exponent';
  }
}
