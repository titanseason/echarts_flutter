import 'package:echarts_flutter/src/coord/linear_scale.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comparison cases against the ECharts `IntervalScale` tick algorithm.
///
/// Reference: `.refs/echarts/src/util/number.ts#nice`,
/// `.refs/echarts/src/scale/helper.ts#intervalScaleNiceTicks`,
/// `.refs/echarts/src/scale/Interval.ts#getTicks`.
void main() {
  test('ticks match echarts interval scale', () {
    final s = LinearScale(min: 3, max: 97, splitNumber: 5);
    expect(s.step, 20);
    expect(s.min, 3);
    expect(s.max, 97);
    expect(s.ticks().map((t) => t.value), [3, 20, 40, 60, 80, 97]);
  });

  test('explicit interval wins over nice and keeps raw endpoints', () {
    final s = LinearScale(min: 0, max: 100, interval: 30);
    expect(s.step, 30);
    expect(s.ticks().map((t) => t.value), [0, 30, 60, 90, 100]);
  });

  test('explicit interval anchors ticks at raw min, not interval multiples',
      () {
    // ECharts 5.6.0 measured: when niceExtent is null, take extent.slice(),
    // so the first tick is the raw min(3), not ceil(3/25)*25 = 25.
    final s = LinearScale(min: 3, max: 97, interval: 25);
    expect(s.step, 25);
    expect(s.ticks().map((t) => t.value), [3, 28, 53, 78, 97]);
  });

  test('zero span expands like echarts', () {
    final s = LinearScale(min: 5, max: 5);
    expect(s.min, 2.5);
    expect(s.max, 7.5);
    expect(s.normalize(5), closeTo(0.5, 1e-9));
  });

  test('auto bounds expand outward to nice ticks like echarts', () {
    // line-simple: data 150..260, ECharts expands the auto axis to 0..300.
    final s = LinearScale(
      min: 0,
      max: 260,
      autoMin: true,
      autoMax: true,
    );
    expect(s.min, 0);
    expect(s.max, 300);
    expect(s.step, 50);
    expect(
      s.ticks().map((t) => t.value),
      [0, 50, 100, 150, 200, 250, 300],
    );
    // Data 260 lands at 86.7% height, not at the top.
    expect(s.normalize(260), closeTo(260 / 300, 1e-9));
  });

  test('one fixed end stays fixed while the auto end expands', () {
    final fixedMax = LinearScale(
      min: 0,
      max: 260,
      autoMin: true,
      autoMax: false,
    );
    expect(fixedMax.min, 0);
    expect(fixedMax.max, 260);
    expect(
      fixedMax.ticks().map((t) => t.value),
      [0, 50, 100, 150, 200, 250, 260],
    );

    final fixedMin = LinearScale(
      min: 20,
      max: 260,
      autoMin: false,
      autoMax: true,
    );
    expect(fixedMin.min, 20);
    expect(fixedMin.max, 300);
    expect(
      fixedMin.ticks().map((t) => t.value),
      [20, 50, 100, 150, 200, 250, 300],
    );
  });

  test('negative and crossing zero stay monotonic', () {
    final s = LinearScale(min: -30, max: 70, splitNumber: 5);
    final values = s.ticks().map((t) => t.value).toList();
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
  });

  test('normalize and invert round trip', () {
    final s = LinearScale(min: 0, max: 100);
    for (final v in [0, 12.5, 50, 99.9, 100]) {
      expect(s.invert(s.normalize(v)), closeTo(v, 1e-9));
    }
  });

  test('out of range values are not clamped', () {
    final s = LinearScale(min: 0, max: 100);
    expect(s.normalize(150), closeTo(1.5, 1e-9));
  });

  test('min greater than max is swapped', () {
    final s = LinearScale(min: 100, max: 0);
    expect(s.min, lessThan(s.max));
  });

  // ---------------------------------------------------------------------------
  // nice steps / precision accumulation / labels
  // ---------------------------------------------------------------------------

  test('nice tier 3 is used when f lands in [2.5, 4)', () {
    // 10 / 3 = 3.333..., f = 3.33 falls in [2.5, 4) -> step 3.
    final s = LinearScale(min: 0, max: 10, splitNumber: 3);
    expect(s.step, 3);
    expect(s.ticks().map((t) => t.value), [0, 3, 6, 9, 10]);
  });

  test('accumulation rounds to interval precision (no float tail)', () {
    final s = LinearScale(min: 0, max: 1, splitNumber: 5);
    expect(s.step, 0.2);
    expect(s.ticks().map((t) => t.value), [0, 0.2, 0.4, 0.6, 0.8, 1]);
  });

  test('labels trim trailing zeros for fractional intervals', () {
    final s = LinearScale(min: 0, max: 1, splitNumber: 5);
    expect(
      s.ticks().map((t) => t.label),
      ['0', '0.2', '0.4', '0.6', '0.8', '1'],
    );
  });

  test('large number labels add thousands separators', () {
    final s = LinearScale(min: 0, max: 1000000, splitNumber: 5);
    expect(s.step, 200000);
    expect(
      s.ticks().map((t) => t.label),
      ['0', '200,000', '400,000', '600,000', '800,000', '1,000,000'],
    );
  });

  // ---------------------------------------------------------------------------
  // minInterval / maxInterval (clamping in axisNiceTicks.ts)
  // ---------------------------------------------------------------------------

  test('minInterval wins when nice interval is smaller', () {
    // 100 / 5 = 20 -> nice 20, raised by minInterval 30.
    final s = LinearScale(min: 0, max: 100, splitNumber: 5, minInterval: 30);
    expect(s.step, 30);
    expect(s.ticks().map((t) => t.value), [0, 30, 60, 90, 100]);
  });

  test('maxInterval wins when nice interval is larger', () {
    // 100 / 5 = 20 -> nice 20, lowered by maxInterval 15.
    final s = LinearScale(min: 0, max: 100, splitNumber: 5, maxInterval: 15);
    expect(s.step, 15);
    expect(s.ticks().map((t) => t.value), [0, 15, 30, 45, 60, 75, 90, 100]);
  });

  // ---------------------------------------------------------------------------
  // Illegal interval fallback (design doc: ignore the config, go nice)
  // ---------------------------------------------------------------------------

  test('non-positive interval falls back to the nice path', () {
    final zero = LinearScale(min: 0, max: 100, interval: 0);
    final niceOnly = LinearScale(min: 0, max: 100);
    expect(zero.step, 20);
    expect(
      zero.ticks().map((t) => t.value),
      niceOnly.ticks().map((t) => t.value),
    );
    expect(zero.ticks().map((t) => t.value), [0, 20, 40, 60, 80, 100]);
  });

  // ---------------------------------------------------------------------------
  // Small magnitudes (converge by significant digits, not a fixed 10 decimal places)
  // ---------------------------------------------------------------------------

  test('tiny magnitudes stay ascending and non-zero', () {
    // [1e-12, 1e-9]: endpoints and ticks must keep their magnitude, not be flattened to 0.
    final s = LinearScale(min: 1e-12, max: 1e-9, splitNumber: 5);
    final values = s.ticks().map((t) => t.value.toDouble()).toList();
    // The old fixed-decimal convergence would flatten all these ticks to 0.
    expect(values.where((v) => v == 0), isEmpty);
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
    expect(values.first / 1e-12, closeTo(1, 1e-6));
    expect(values.last / 1e-9, closeTo(1, 1e-6));
    expect(s.invert(s.normalize(5e-10)) / 5e-10, closeTo(1, 1e-6));
  });

  test('tiny magnitudes from zero keep the lower endpoint exact', () {
    // [0, 1e-10]: interval 2e-11 -> precision 13, small values must not collapse to 0.
    final s = LinearScale(min: 0, max: 1e-10, splitNumber: 5);
    final values = s.ticks().map((t) => t.value.toDouble()).toList();
    expect(values.first, 0);
    expect(values.last / 1e-10, closeTo(1, 1e-6));
    expect(values.length, greaterThan(2));
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
  });

  // ---------------------------------------------------------------------------
  // Large numbers: min / max and ticks must not be threshold-converged
  // ---------------------------------------------------------------------------

  test('large offsets keep exact min/max and distinct ticks', () {
    // 1.7e12 has ULP 2.4e-4; converging by 10 significant digits would squeeze adjacent ticks into one value.
    final s = LinearScale(
      min: 1700000000000,
      max: 1700000001000,
      splitNumber: 5,
    );
    expect(s.min, 1700000000000);
    expect(s.max, 1700000001000);
    expect(s.step, 200);

    final values = s.ticks().map((t) => t.value.toDouble()).toList();
    expect(values.first, 1700000000000);
    expect(values.last, 1700000001000);
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
  });

  test('min and max are not rounded at construction', () {
    final s = LinearScale(min: 1234567890123, max: 1234567891123);
    expect(s.min, 1234567890123);
    expect(s.max, 1234567891123);
    final values = s.ticks().map((t) => t.value.toDouble()).toList();
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
  });

  test('labels round trip to their tick value', () {
    final scales = [
      LinearScale(min: 3, max: 97),
      LinearScale(min: 0, max: 1),
      LinearScale(min: 0.1, max: 0.30000000000000004),
      LinearScale(min: 1700000000000, max: 1700000001000),
      LinearScale(min: 0, max: 1e-10),
    ];
    for (final s in scales) {
      for (final tick in s.ticks()) {
        // A label must be produced from the same number as the value, not formatted at a different precision.
        expect(double.parse(tick.label.replaceAll(',', '')), tick.value);
      }
    }
  });
}
