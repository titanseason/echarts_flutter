import 'package:echarts_flutter/src/coord/log_scale.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comparison cases against the ECharts `LogScale` tick algorithm.
///
/// Reference: `.refs/echarts/src/scale/Log.ts#getTicks`,
/// `.refs/echarts/src/scale/helper.ts#logScaleLogTick` / `#logScalePowTick`.
/// Key point: ticks are first generated in log space with the `IntervalScale` algorithm, then `pow(base, t)` item by item;
/// not simply `base^k`.
void main() {
  test('normalizes by logarithm', () {
    final s = LogScale(min: 1, max: 1000);
    expect(s.normalize(10), closeTo(1 / 3, 1e-9));
    expect(s.normalize(100), closeTo(2 / 3, 1e-9));
  });

  test('invert round trips', () {
    final s = LogScale(min: 1, max: 10000);
    for (final v in [1, 10, 250, 10000]) {
      expect(s.invert(s.normalize(v)), closeTo(v, 1e-6));
    }
  });

  test('non-positive min throws', () {
    expect(() => LogScale(min: 0, max: 100), throwsArgumentError);
    expect(() => LogScale(min: -1, max: 100), throwsArgumentError);
  });

  test('non-positive max throws', () {
    expect(() => LogScale(min: 1, max: 0), throwsArgumentError);
    expect(() => LogScale(min: 1, max: -5), throwsArgumentError);
    expect(() => LogScale(min: 100, max: -1), throwsArgumentError);
  });

  test('logBase <= 1 throws', () {
    expect(() => LogScale(min: 1, max: 100, logBase: 1), throwsArgumentError);
    expect(() => LogScale(min: 1, max: 100, logBase: 0.5), throwsArgumentError);
  });

  test('normalize does not clamp below the domain', () {
    final s = LogScale(min: 1, max: 1000);
    expect(s.normalize(0.1), lessThan(0));
  });

  test('explicit log bounds tick at base powers and raw endpoints', () {
    // ECharts 5.6 / 6.1 measured: fixed 1..1000 -> [1, 10, 100, 1000].
    final s = LogScale(min: 1, max: 1000);
    expect(s.ticks().map((t) => t.value), [1, 10, 100, 1000]);
  });

  test('custom base 2', () {
    final s = LogScale(min: 1, max: 16, logBase: 2);
    expect(s.ticks().map((t) => t.value), [1, 2, 4, 8, 16]);
  });

  test('auto log ends expand outward to base powers', () {
    // ECharts 5.6 / 6.1 measured: 1..26 -> extent 1..100, ticks 1/10/100.
    final auto = LogScale(
      min: 1,
      max: 26,
      autoMin: true,
      autoMax: true,
    );
    expect(auto.min, 1);
    expect(auto.max, 100);
    expect(auto.ticks().map((t) => t.value), [1, 10, 100]);
  });

  test('fixed log ends keep raw endpoints around base-power ticks', () {
    // ECharts measured: fixed 3..97 -> [3, 10, 97].
    final fixed = LogScale(min: 3, max: 97);
    expect(fixed.ticks().map((t) => t.value), [3, 10, 97]);
  });

  test('zero span expands and stays ascending', () {
    final s = LogScale(min: 5, max: 5);
    expect(s.min, 2.5);
    expect(s.max, 7.5);
    expect(s.normalize(2.5), closeTo(0, 1e-9));
    expect(s.normalize(7.5), closeTo(1, 1e-9));
    final values = s.ticks().map((t) => t.value).toList();
    expect(values.length, greaterThan(1));
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
  });

  test('raw max endpoint is snapped back, not pow-rounded', () {
    // log10(500) = 2.6989700043...; direct exponentiation gives 499.999999961, so endpoints need the raw value backfilled.
    final s = LogScale(min: 1, max: 500);
    expect(s.ticks().last.value, 500);
  });

  test('tiny magnitudes keep strictly ascending, non-zero ticks', () {
    final s = LogScale(min: 1e-12, max: 1e-9);
    final values = s.ticks().map((t) => t.value.toDouble()).toList();
    expect(values, isNotEmpty);
    // Must not be rounded to 0 (the old fixed-decimal convergence produced several 0s).
    expect(values.where((v) => v == 0), isEmpty);
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
    expect(values.first / 1e-12, closeTo(1, 1e-6));
    expect(values.last / 1e-9, closeTo(1, 1e-6));
    // invert still round-trips at this magnitude.
    expect(s.invert(s.normalize(1e-10)) / 1e-10, closeTo(1, 1e-6));
  });
}
