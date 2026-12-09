import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:echarts_flutter/src/chart/visual_map.dart';
import 'package:flutter_test/flutter_test.dart';

/// [VisualMapColorMapper] must be **bit-for-bit identical** to [VisualMap.visualColorAt].
///
/// Batch heatmap uses the mapper to fetch colors cell by cell; any quantization / rounding difference between the two makes large and
/// small images disagree in color. Random values + boundary values + in/out-of-`range` values cover every branch here.
void main() {
  const fallback = <Color>[Color(0xFFD4DCF7), Color(0xFF5070DD)];

  /// Boundary values: domain endpoints, range endpoints, just-out-of-range, non-finite values.
  final edgeValues = <num>[
    0,
    100,
    20,
    80,
    19.999999,
    80.000001,
    -1,
    101,
    -1e9,
    1e9,
    50,
    0.5,
    double.nan,
    double.infinity,
    double.negativeInfinity,
  ];

  /// 1,000 random values (fixed seed, failures reproducible), covering a range wider than the domain.
  final random = math.Random(20260709);
  final randomValues = <num>[
    for (var i = 0; i < 1000; i++) random.nextDouble() * 400 - 100,
  ];

  final values = <num>[...edgeValues, ...randomValues];

  void verify(
    VisualMap map, {
    required bool rounded,
    List<Color> fallbackColors = const <Color>[],
  }) {
    final mapper = VisualMapColorMapper(
      map,
      fallbackColors: fallbackColors,
      rounded: rounded,
    );
    for (final value in values) {
      final expected = map.visualColorAt(
        value,
        fallbackColors: fallbackColors,
        rounded: rounded,
      );
      final actual = mapper.at(value);
      final reason = 'value=$value rounded=$rounded';
      expect(actual, isNotNull, reason: reason);
      expect(actual!.color, expected.color, reason: '$reason color');
      expect(actual.outOfRange, expected.outOfRange, reason: '$reason state');
      expect(actual.opacity, expected.opacity, reason: '$reason opacity');
      // The allocation-free path (for batch heatmap) must match `at()` bit-for-bit: when a color is missing,
      // return the -1 sentinel; otherwise pack ARGB identically.
      final argb = mapper.argbAt(value);
      if (actual.color == null) {
        expect(argb, -1, reason: '$reason argb sentinel');
      } else {
        expect(argb, actual.color!.value, reason: '$reason argb');
      }
      // `hasOpacity` is only the "is there an opacity channel" switch: when on, it must return the same result as
      // `at()`.
      if (mapper.hasOpacity) {
        expect(mapper.opacityAt(value), expected.opacity,
            reason: '$reason opacityAt');
      }
    }
  }

  group('matches visualColorAt', () {
    test('range in/out, opacity range, explicit outOfRange color', () {
      const map = VisualMap(
        min: 0,
        max: 100,
        range: (min: 20.0, max: 80.0),
        inRangeColors: <Color>[
          Color(0xFF000000),
          Color(0xFFFF0000),
          Color(0xFF00FF00),
        ],
        inRangeOpacityRange: <double>[0.2, 1.0],
        outOfRangeSpecified: true,
        outOfRangeColor: Color(0x800000FF),
        outOfRangeOpacity: 0.4,
      );

      verify(map, rounded: false);
      verify(map, rounded: true);
    });

    test('unboundedRange:false strictly rejects out-of-extent values', () {
      const map = VisualMap(
        min: 0,
        max: 100,
        range: (min: 0.0, max: 60.0),
        unboundedRange: false,
        inRangeColors: <Color>[Color(0xFF102030), Color(0xFFA0B0C0)],
        inRangeOpacity: 0.7,
      );

      verify(map, rounded: false);
      verify(map, rounded: true);
    });

    test('opacity-only outOfRange keeps color null (no null crash)', () {
      const map = VisualMap(
        min: 0,
        max: 100,
        range: (min: 20.0, max: 80.0),
        inRangeColors: <Color>[Color(0xFF000000), Color(0xFFFF0000)],
        // Only opacity configured, no color: `outOfRangeSpecified` is true, but the color channel
        // is missing. The batch path's `argbAt` must return the -1 sentinel instead of crashing on an empty assertion.
        outOfRangeSpecified: true,
        outOfRangeOpacity: 0.25,
      );

      verify(map, rounded: false);
      verify(map, rounded: true);
      final mapper = VisualMapColorMapper(map);
      expect(mapper.argbAt(0), -1, reason: 'below range');
      expect(mapper.argbAt(100), -1, reason: 'above range');
      expect(mapper.opacityAt(0), 0.25);
    });

    test('default outOfRange is transparent with opacity 0', () {
      const map = VisualMap(
        min: 0,
        max: 100,
        range: (min: 25.0, max: 75.0),
        inRangeColors: <Color>[Color(0xFF000000), Color(0xFFFFFFFF)],
      );

      verify(map, rounded: false);
      verify(map, rounded: true);
    });

    test('missing inRange falls back to caller colors', () {
      const map = VisualMap(min: 0, max: 100, inRangeSpecified: false);

      verify(map, rounded: false, fallbackColors: fallback);
      verify(map, rounded: true, fallbackColors: fallback);
    });

    test('explicit inRange without color keeps color null', () {
      const map = VisualMap(
        min: 0,
        max: 100,
        inRangeOpacity: 0.5,
      );

      verify(map, rounded: false, fallbackColors: fallback);
      verify(map, rounded: true, fallbackColors: fallback);
    });

    test('zero span never produces NaN', () {
      const map = VisualMap(
        min: 50,
        max: 50,
        inRangeColors: <Color>[Color(0xFF111111), Color(0xFFEEEEEE)],
      );

      verify(map, rounded: false);
      verify(map, rounded: true);
    });

    test('reversed min/max is swapped like resolveExtent', () {
      const map = VisualMap(
        min: 100,
        max: 0,
        inRangeColors: <Color>[Color(0xFF000000), Color(0xFFFFFFFF)],
      );

      verify(map, rounded: false);
      verify(map, rounded: true);
    });

    test('option parsed map (fromOption) matches as well', () {
      final map = VisualMap.fromOption(
        <String, dynamic>{
          'type': 'continuous',
          'min': 5,
          'max': 95,
          'range': <num>[10, 90],
          'inRange': <String, dynamic>{
            'color': <String>['#313695', '#ffffbf', '#a50026'],
            'opacity': <num>[0.15, 1],
          },
          'outOfRange': <String, dynamic>{
            'color': '#cccccc',
            'opacity': <num>[0, 0.3],
          },
        },
        seriesIndex: 0,
      )!;

      verify(map, rounded: false);
      verify(map, rounded: true);
    });
  });
}
