@Tags(<String>['golden'])
library;

// The option is deliberately a runtime-built mutable Map (same as JSON decoding / user code),
// not const literals at every level for the sake of lint.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP3 series visual baseline (W2 wrap-up).
///
/// Baselines are built for only two **representative combinations**, not one per each of the 9 series: a single series'
/// geometry contract is locked by the primitive assertions in `test/chart/*_series_test.dart`; this only locks
/// the full pipeline of "one chart, multiple series + option parsing + theme colors -> Canvas".
///
/// - Combination 1: bar + line in one chart (shared category axis, different primitive layers).
/// - Combination 2: heatmap + candlestick side by side (cartesian coordinates + visualMap color mapping).
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/series_golden_test.dart` and commit separately.
void main() {
  const Size chartSize = Size(320, 240);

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

  testWidgets('series golden: bar + line combo', (WidgetTester tester) async {
    const Key key = ValueKey<String>('bar_line');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'grid': <String, dynamic>{
            'left': 40,
            'right': 16,
            'top': 20,
            'bottom': 28,
          },
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['一季度', '二季度', '三季度', '四季度'],
          },
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': '销量',
              'type': 'bar',
              'data': <num>[320, 302, 341, 374],
            },
            <String, dynamic>{
              'name': '趋势',
              'type': 'line',
              'smooth': true,
              'symbol': 'circle',
              'symbolSize': 8,
              'lineStyle': <String, dynamic>{'width': 2},
              'data': <num>[250, 280, 300, 350],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/series_bar_line.png'),
    );
  });

  testWidgets('series golden: heatmap + candlestick side by side',
      (WidgetTester tester) async {
    const Key key = ValueKey<String>('heatmap_candlestick');
    await pumpChart(
      tester,
      key: key,
      child: Row(
        children: <Widget>[
          SizedBox.fromSize(
            size: const Size(160, 240),
            child: EChartsChart(
              option: <String, dynamic>{
                'grid': <String, dynamic>{
                  'left': 32,
                  'right': 8,
                  'top': 12,
                  'bottom': 28,
                },
                'xAxis': <String, dynamic>{
                  'type': 'category',
                  'data': <String>['a', 'b', 'c', 'd'],
                },
                'yAxis': <String, dynamic>{
                  'type': 'category',
                  'data': <String>['x', 'y', 'z'],
                },
                'visualMap': <String, dynamic>{
                  'min': 0,
                  'max': 100,
                  'inRange': <String, dynamic>{
                    'color': <String>['#e0f3f8', '#4575b4'],
                  },
                },
                'series': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'heatmap',
                    'data': <List<num>>[
                      <num>[0, 0, 10],
                      <num>[1, 0, 40],
                      <num>[2, 0, 70],
                      <num>[3, 0, 100],
                      <num>[0, 1, 30],
                      <num>[1, 1, 60],
                      <num>[2, 1, 90],
                      <num>[3, 1, 50],
                      <num>[0, 2, 80],
                      <num>[1, 2, 20],
                      <num>[2, 2, 45],
                      <num>[3, 2, 65],
                    ],
                  },
                ],
              },
            ),
          ),
          SizedBox.fromSize(
            size: const Size(160, 240),
            child: EChartsChart(
              option: <String, dynamic>{
                'grid': <String, dynamic>{
                  'left': 36,
                  'right': 8,
                  'top': 12,
                  'bottom': 28,
                },
                'xAxis': <String, dynamic>{
                  'type': 'category',
                  'data': <String>['1', '2', '3', '4', '5'],
                },
                'yAxis': <String, dynamic>{'type': 'value'},
                'series': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'candlestick',
                    'data': <List<num>>[
                      <num>[20, 34, 10, 38],
                      <num>[40, 35, 30, 50],
                      <num>[31, 38, 33, 44],
                      <num>[38, 15, 5, 42],
                      <num>[25, 30, 22, 36],
                    ],
                  },
                ],
              },
            ),
          ),
        ],
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/series_heatmap_candlestick.png'),
    );
  });

  testWidgets('series golden: line + bar combo', (WidgetTester tester) async {
    const Key key = ValueKey<String>('line_bar');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'grid': <String, dynamic>{
            'left': 40,
            'right': 16,
            'top': 20,
            'bottom': 28,
          },
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
          },
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'base',
              'type': 'bar',
              'itemStyle': <String, dynamic>{
                'borderRadius': <num>[4, 4, 0, 0],
              },
              'data': <num>[120, 200, 150, 80, 70],
            },
            <String, dynamic>{
              'name': 'trend',
              'type': 'line',
              'smooth': true,
              'symbolSize': 6,
              'areaStyle': <String, dynamic>{'opacity': 0.25},
              'data': <num>[110, 190, 160, 90, 60],
            },
            <String, dynamic>{
              'name': 'comparison',
              'type': 'line',
              'step': 'end',
              'showSymbol': false,
              'lineStyle': <String, dynamic>{'width': 1},
              'data': <num>[80, 150, 180, 120, 100],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/series_line_bar.png'),
    );
  });

  testWidgets('series golden: pie', (WidgetTester tester) async {
    const Key key = ValueKey<String>('pie');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'pie',
              'radius': <Object>['35%', '60%'],
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'name': 'A', 'value': 40},
                <String, dynamic>{'name': 'B', 'value': 30},
                <String, dynamic>{'name': 'C', 'value': 20},
                <String, dynamic>{'name': 'D', 'value': 10},
              ],
              'label': <String, dynamic>{'show': true, 'formatter': '{b}: {c}'},
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/series_pie.png'),
    );
  });

  testWidgets('series golden: gauge', (WidgetTester tester) async {
    const Key key = ValueKey<String>('gauge');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'gauge',
              'min': 0,
              'max': 100,
              'splitNumber': 5,
              'axisLine': <String, dynamic>{
                'lineStyle': <String, dynamic>{
                  'width': 10,
                  'color': <List<Object>>[
                    <Object>[0.3, '#67e0e3'],
                    <Object>[0.7, '#37a2da'],
                    <Object>[1, '#fd666d'],
                  ],
                },
              },
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'value': 62, 'name': '完成率'},
              ],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/series_gauge.png'),
    );
  });
}
