import 'dart:ui' show Locale;

import 'package:echarts_flutter/src/coord/time_formatter.dart';
import 'package:echarts_flutter/src/coord/time_scale.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comparison cases against ECharts `TimeScale` / `util/time.ts`.
///
/// Reference: `.refs/echarts/src/scale/Time.ts#calcNiceForTimeScale` /
/// `#createIntervalTicks`, `.refs/echarts/src/util/time.ts#format` /
/// `#roundTime` / `#getUnitFromValue`.
void main() {
  test('formats by step granularity', () {
    final t =
        DateTime.utc(2026, 3, 4, 5, 6, 7).millisecondsSinceEpoch.toDouble();
    expect(TimeFormatter.format(t, useUTC: true), '05:06:07');
    expect(
      TimeFormatter.format(
        DateTime.utc(2026, 3, 4, 5, 6).millisecondsSinceEpoch.toDouble(),
        useUTC: true,
      ),
      '05:06',
    );
    expect(
      TimeFormatter.format(
        DateTime.utc(2026, 3, 4).millisecondsSinceEpoch.toDouble(),
        useUTC: true,
      ),
      '03-04',
    );
    expect(
      TimeFormatter.format(
        DateTime.utc(2026, 3).millisecondsSinceEpoch.toDouble(),
        useUTC: true,
      ),
      '2026-03',
    );
    expect(
      TimeFormatter.format(DateTime.utc(2026).millisecondsSinceEpoch.toDouble(),
          useUTC: true),
      '2026',
    );
  });

  test('utc and local differ by offset', () {
    // Take a moment at "hour/minute" granularity to avoid landing on a year boundary and downgrading the template to `{yyyy}`.
    final t = DateTime.utc(2026, 3, 4, 5, 6).millisecondsSinceEpoch.toDouble();
    final utc = TimeFormatter.format(t, useUTC: true);
    final local = TimeFormatter.format(t, useUTC: false);
    expect(utc, '05:06');
    if (DateTime.now().timeZoneOffset.inMinutes != 0) {
      expect(local, isNot(utc));
    }
  });

  test('ticks are monotonic and inside range', () {
    final min = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch.toDouble();
    final max = DateTime.utc(2026, 1, 8).millisecondsSinceEpoch.toDouble();
    final s = TimeScale(min: min, max: max, splitNumber: 7);
    final values = s.ticks().map((t) => t.value).toList();
    expect(values.length, greaterThan(2));
    for (var i = 1; i < values.length; i++) {
      expect(values[i], greaterThan(values[i - 1]));
    }
    expect(values.first, greaterThanOrEqualTo(min));
    expect(values.last, lessThanOrEqualTo(max));
  });

  test('normalize round trips', () {
    final min = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch.toDouble();
    final max = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch.toDouble();
    final s = TimeScale(min: min, max: max);
    expect(s.invert(s.normalize(min + 3600 * 1000)),
        closeTo(min + 3600 * 1000, 1));
  });

  test('month labels follow locale (en default, zh Chinese, other falls back)',
      () {
    final min = DateTime.utc(2025, 11, 15).millisecondsSinceEpoch.toDouble();
    final max = DateTime.utc(2026, 2, 15).millisecondsSinceEpoch.toDouble();

    List<String> labels(Locale locale) => TimeScale(
          min: min,
          max: max,
          splitNumber: 3,
          useUTC: true,
          locale: locale,
        ).ticks().map((t) => t.label).toList();

    expect(labels(const Locale('en')), <String>['Dec', 'Jan', 'Feb']);
    expect(
      labels(const Locale('zh')),
      <String>['12月', '1月', '2月'],
    );
    // ECharts `SYSTEM_LANG`: only the primary language tag `zh` is recognized; region suffixes have no effect;
    // other languages fall back to English.
    expect(
      labels(const Locale('zh', 'TW')),
      <String>['12月', '1月', '2月'],
    );
    expect(
      labels(const Locale('fr')),
      <String>['Dec', 'Jan', 'Feb'],
    );
  });

  test('formats localized month and weekday tokens', () {
    // 2026-03-04 is a Wednesday; 13:05 confirms `{a}` / `{A}` do not change with locale.
    final millis =
        DateTime.utc(2026, 3, 4, 13, 5).millisecondsSinceEpoch.toDouble();
    const zh = Locale('zh');

    String format(String template, {Locale locale = const Locale('en')}) =>
        TimeFormatter.format(
          millis,
          useUTC: true,
          template: template,
          locale: locale,
        );

    expect(format('{MMMM} {MMM}'), 'March Mar');
    expect(format('{MMMM} {MMM}', locale: zh), '三月 3月');
    expect(format('{eeee} {ee} {e}'), 'Wednesday Wed 3');
    expect(format('{eeee} {ee} {e}', locale: zh), '星期三 三 3');
    // ECharts `time.ts` am/pm is not localized.
    expect(format('{a} {A}', locale: zh), 'pm PM');
    // Unknown tokens are kept as-is, and long tokens are not preempted by short ones.
    expect(format('{unknown} {MMM}', locale: zh), '{unknown} 3月');
    expect(format('{MMMM}', locale: zh), '三月');
  });

  test('month ticks advance by calendar across a year boundary', () {
    final min = DateTime.utc(2025, 11, 15).millisecondsSinceEpoch.toDouble();
    final max = DateTime.utc(2026, 2, 15).millisecondsSinceEpoch.toDouble();
    final s = TimeScale(min: min, max: max, splitNumber: 3, useUTC: true);
    final ticks = s.ticks();
    final dates = ticks
        .map((t) =>
            DateTime.fromMillisecondsSinceEpoch(t.value.toInt(), isUtc: true))
        .toList();

    // A fixed 30-day millisecond step gives values like 12-31 / 03-03; calendar stepping must land on the 1st of each month.
    expect(dates.map((d) => d.day).toSet(), {1});
    expect(
      dates.map((d) => '${d.year}-${d.month}').toList(),
      ['2025-12', '2026-1', '2026-2'],
    );
    // Labels follow 6.1's English locale short format (`{MMM}`).
    expect(ticks.map((t) => t.label).toList(), ['Dec', 'Jan', 'Feb']);
  });

  // The threshold tables (`_getDateInterval` / `_getMonthInterval` / `_getHourInterval` /
  // `_getMinutesAndSecondsInterval` / `_getYearInterval`) must be locked tier by tier: asserting only
  // "tick count > 2" would still pass if any threshold were moved one tier (e.g. 6h -> 4h, 1M -> 2M).
  // Every case below explicitly states the **expected step** and **expected tick count**; a change in either fails.
  test('ported interval thresholds decide step and tick count', () {
    const cases = <_TimeCase>[
      // approx = 2d / 5 = 9.6h -> `getHourInterval` lands on `hours > 6 → 6`.
      // 6h step: 01-01 00:00 … 01-03 00:00 -> 9 ticks.
      _TimeCase(
        label: '2 days / split 5 → 6-hour steps, 9 ticks',
        min: '2026-01-01T00:00',
        max: '2026-01-03T00:00',
        splitNumber: 5,
        expectedTickCount: 9,
        expectedStepMs: 6 * 3600 * 1000,
      ),
      // approx = 92d / 3 = 30.67d -> `getMonthInterval` lands on the tier after `months > 2`
      // (1M); 2M would leave only 2 ticks. Month steps must land on the 1st by calendar.
      _TimeCase(
        label: '92 days / split 3 → 1-month calendar steps, 3 ticks',
        min: '2025-11-15T00:00',
        max: '2026-02-15T00:00',
        splitNumber: 3,
        expectedTickCount: 3,
        expectedMonthStep: 1,
      ),
      // approx = 10y / 5 = 2y -> `getYearInterval` = round(2) = 2;
      // 1y gives 11 ticks, 3y only 4. Year steps must land on Jan 1 by calendar.
      _TimeCase(
        label: '10 years / split 5 → 2-year calendar steps, 6 ticks',
        min: '2016-01-01T00:00',
        max: '2026-01-01T00:00',
        splitNumber: 5,
        expectedTickCount: 6,
        expectedYearStep: 2,
      ),
      // approx = 1.5s / 5 = 300ms -> the tier table's first tier is second, and `getMinutesAndSecondsInterval`
      // falls back to 1s (not the millisecond tier).
      //
      // Known limitation: this sketch does not backfill the extent's raw endpoints and keeps only one level, so when the start is not on a whole second,
      // a 1.5s span yields only 1 whole-second tick (ECharts adds two extra endpoints).
      // The current behavior is explicitly pinned here: a 2s step would yield 0 whole-second ticks and drill down to the millisecond tier,
      // `.{SSS}` would appear in labels and the assertion would fail.
      _TimeCase(
        label: '1.5 seconds / split 5 → 1-second step, 1 tick',
        min: '2026-01-01T00:00:00.200',
        max: '2026-01-01T00:00:01.700',
        splitNumber: 5,
        expectedTickCount: 1,
        expectedStepMs: 1000,
        expectedSingleLabel: '00:00:01',
      ),
      // approx = 50d / 5 = 10d -> `getDateInterval` lands on `days > 7.5 → 7`;
      // the 4-day tier would have 13 ticks, the 16-day tier only 4.
      _TimeCase(
        label: '50 days / split 5 → 7-day steps, 8 ticks',
        min: '2026-01-01T00:00',
        max: '2026-02-20T00:00',
        splitNumber: 5,
        expectedTickCount: 8,
        expectedStepMs: 7 * 24 * 3600 * 1000,
      ),
      // approx = 1h / 5 = 12min -> `getMinutesAndSecondsInterval` lands on
      // `units > 10 → 10`, i.e. a 10-minute step -> 7 ticks (with 1h / 6 the approx is exactly
      // 10min, and ECharts uses strictly-greater, landing on the 5-minute tier — see the next case).
      _TimeCase(
        label: '1 hour / split 5 → 10-minute steps, 7 ticks',
        min: '2026-01-01T00:00',
        max: '2026-01-01T01:00',
        splitNumber: 5,
        expectedTickCount: 7,
        expectedStepMs: 10 * 60 * 1000,
      ),
      // approx is exactly 10min: `> 10` does not hold -> 5-minute tier. This locks the "strictly greater" boundary
      // semantics (changing to `>=` would give 7 ticks).
      _TimeCase(
        label: '1 hour / split 6 → 5-minute steps at the exact 10min boundary',
        min: '2026-01-01T00:00',
        max: '2026-01-01T01:00',
        splitNumber: 6,
        expectedTickCount: 13,
        expectedStepMs: 5 * 60 * 1000,
      ),
      // approx = 5min / 5 = 1min -> `units > 2` does not hold -> 1-minute tier;
      // the 2-minute tier would only have 3 ticks.
      _TimeCase(
        label: '5 minutes / split 5 → 1-minute steps, 6 ticks',
        min: '2026-01-01T00:00',
        max: '2026-01-01T00:05',
        splitNumber: 5,
        expectedTickCount: 6,
        expectedStepMs: 60 * 1000,
      ),
    ];

    for (final c in cases) {
      final scale = TimeScale(
        min: _parse(c.min),
        max: _parse(c.max),
        splitNumber: c.splitNumber,
        useUTC: true,
      );
      final ticks = scale.ticks();
      final dates = ticks
          .map((t) =>
              DateTime.fromMillisecondsSinceEpoch(t.value.toInt(), isUtc: true))
          .toList();

      expect(ticks, hasLength(c.expectedTickCount), reason: c.label);

      final stepMs = c.expectedStepMs;
      final monthStep = c.expectedMonthStep;
      final yearStep = c.expectedYearStep;
      if (stepMs != null) {
        for (var i = 1; i < ticks.length; i++) {
          expect(ticks[i].value - ticks[i - 1].value, stepMs,
              reason: '${c.label} (tick $i)');
        }
      } else if (monthStep != null) {
        expect(dates.map((d) => d.day).toSet(), {1}, reason: c.label);
        for (var i = 1; i < dates.length; i++) {
          expect(_monthIndex(dates[i]) - _monthIndex(dates[i - 1]), monthStep,
              reason: '${c.label} (tick $i)');
        }
      } else if (yearStep != null) {
        expect(dates.map((d) => d.month).toSet(), {1}, reason: c.label);
        for (var i = 1; i < dates.length; i++) {
          expect(dates[i].year - dates[i - 1].year, yearStep,
              reason: '${c.label} (tick $i)');
        }
      }

      final singleLabel = c.expectedSingleLabel;
      if (singleLabel != null) {
        expect(ticks.single.label, singleLabel, reason: c.label);
      }
    }
  });
}

/// Table-driven cases: steps expressed as fixed milliseconds / calendar months / calendar years.
class _TimeCase {
  const _TimeCase({
    required this.label,
    required this.min,
    required this.max,
    required this.splitNumber,
    required this.expectedTickCount,
    this.expectedStepMs,
    this.expectedMonthStep,
    this.expectedYearStep,
    this.expectedSingleLabel,
  });

  final String label;

  /// A UTC moment parseable by `DateTime.parse` (avoids piling `DateTime.utc` in test files).
  final String min;
  final String max;
  final int splitNumber;
  final int expectedTickCount;

  /// Fixed millisecond steps (second / minute / hour / day tiers).
  final int? expectedStepMs;

  /// Calendar steps (month / year tiers), in months / years.
  final int? expectedMonthStep;
  final int? expectedYearStep;

  /// With a single tick, also lock the label to prevent silently drilling down to the millisecond tier.
  final String? expectedSingleLabel;
}

double _parse(String iso) =>
    DateTime.parse('${iso}Z').millisecondsSinceEpoch.toDouble();

int _monthIndex(DateTime d) => d.year * 12 + d.month;
