@Tags(<String>['golden'])
library;

// The option uses a runtime-built mutable Map, simulating JSON decoding results.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP6-B3 polar visual baseline.
///
/// The two baselines lock respectively:
/// - `polar_line`: `line`'s `[radius, angle]` value lookup, `startAngle` direction,
///   axis labels / grid / area;
/// - `polar_bar`: `bar`'s radial stacked sectors, category angle bands, legend, and axis geometry.
///
/// Depends on `flutter_test`'s deterministic test font; after changing host / Flutter version, rerun
/// `flutter test --update-goldens test/golden/polar_golden_test.dart` and commit separately.
void main() {
  const Size chartSize = Size(400, 300);

  Future<void> pumpChart(
    WidgetTester tester, {
    required Key key,
    required Map<String, dynamic> option,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(
              size: chartSize,
              child: EChartsChart(option: option),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('polar golden: line on polar', (WidgetTester tester) async {
    const Key key = ValueKey<String>('polar_line');
    await pumpChart(
      tester,
      key: key,
      option: <String, dynamic>{
        'title': <String, dynamic>{'text': 'Polar Line', 'left': 8, 'top': 6},
        'polar': <String, dynamic>{
          'center': <String>['50%', '56%'],
          'radius': '68%',
        },
        'angleAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 360,
          'startAngle': 0,
          'splitNumber': 8,
          'axisLabel': <String, dynamic>{'formatter': '{value}°'},
        },
        'radiusAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 10,
          'splitNumber': 5,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'rose',
            'coordinateSystem': 'polar',
            'symbol': 'circle',
            'symbolSize': 5,
            'lineStyle': <String, dynamic>{'width': 2},
            'areaStyle': <String, dynamic>{'opacity': 0.18},
            'data': <List<num>>[
              <num>[5, 0],
              <num>[8, 45],
              <num>[4, 90],
              <num>[9, 135],
              <num>[5, 180],
              <num>[8, 225],
              <num>[4, 270],
              <num>[9, 315],
              <num>[5, 360],
            ],
          },
        ],
      },
    );
    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/polar_line.png'),
    );
  });

  testWidgets('polar golden: stacked bars on polar',
      (WidgetTester tester) async {
    const Key key = ValueKey<String>('polar_bar');
    await pumpChart(
      tester,
      key: key,
      option: <String, dynamic>{
        'title': <String, dynamic>{'text': 'Polar Bars', 'left': 8, 'top': 6},
        'polar': <String, dynamic>{
          'center': <String>['50%', '56%'],
          'radius': '68%',
        },
        'angleAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
        },
        'radiusAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'splitNumber': 5,
        },
        'legend': <String, dynamic>{
          'show': true,
          'data': <String>['A', 'B'],
          'top': 4,
          'right': 8,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'coordinateSystem': 'polar',
            'stack': 'total',
            'data': <num>[2, 3, 4, 3, 2],
          },
          <String, dynamic>{
            'type': 'bar',
            'name': 'B',
            'coordinateSystem': 'polar',
            'stack': 'total',
            'data': <num>[3, 2, 1, 2, 3],
          },
        ],
      },
    );
    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/polar_bar.png'),
    );
  });
}
