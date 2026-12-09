@Tags(<String>['golden'])
library;

// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP6-A1 multi-axis visual baseline: dual y (left/right) and multiple x (top/bottom).
///
/// Single-axis output is still locked by the existing `axis.png` / `series_*.png`; this only adds the "same grid,
/// multiple axes" combination, without rebuilding the single-axis baselines. After changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/multi_axis_golden_test.dart`
/// and commit separately.
void main() {
  const Size chartSize = Size(400, 300);

  Future<void> pumpChart(
    WidgetTester tester, {
    required Key key,
    required Widget child,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(size: chartSize, child: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('multi-axis golden: dual y left/right', (tester) async {
    const Key key = ValueKey<String>('multi-axis-dual-y');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'grid': <String, dynamic>{
            'left': 44,
            'right': 52,
            'top': 36,
            'bottom': 40,
          },
          'tooltip': <String, dynamic>{'trigger': 'axis'},
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
          },
          'yAxis': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'value', 'name': 'ml'},
            <String, dynamic>{
              'type': 'value',
              'name': '°C',
              'position': 'right',
            },
          ],
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'Rain',
              'type': 'bar',
              'data': <num>[120, 200, 150, 80, 70],
            },
            <String, dynamic>{
              'name': 'Temp',
              'type': 'line',
              'yAxisIndex': 1,
              'data': <num>[12, 18, 15, 9, 7],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/multi_axis_dual_y.png'),
    );
  });

  testWidgets('multi-axis golden: top and bottom x axes', (tester) async {
    const Key key = ValueKey<String>('multi-axis-multi-x');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'grid': <String, dynamic>{
            'left': 44,
            'right': 24,
            'top': 52,
            'bottom': 44,
          },
          'xAxis': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'category',
              'data': <String>['a', 'b', 'c', 'd', 'e'],
            },
            <String, dynamic>{
              'type': 'category',
              'data': <String>['A', 'B', 'C', 'D', 'E'],
            },
          ],
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'bottom',
              'type': 'line',
              'data': <num>[20, 36, 28, 44, 32],
            },
            <String, dynamic>{
              'name': 'top',
              'type': 'line',
              'xAxisIndex': 1,
              'data': <num>[52, 40, 48, 32, 44],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/multi_axis_multi_x.png'),
    );
  });
}
