@Tags(<String>['golden'])
library;

// The option is deliberately a runtime-built mutable Map (same as JSON decoding / user code),
// not const literals at every level for the sake of lint.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// Two visual baselines for the SP6-B4 calendar coordinate system.
///
/// - Horizontal full-year heatmap: 53 weeks x 7 days of cells, month / weekday / year labels, continuous
///   visualMap color mapping (aligned with the official `calendar-horizontal` / `calendar-simple`).
/// - Vertical single month: `orient: 'vertical'`, Chinese labels, heatmap + scatter overlay
///   (aligned with the official `calendar-vertical` single-calendar form).
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/calendar_golden_test.dart`
/// and commit separately.
void main() {
  const Size chartSize = Size(900, 260);

  Future<void> pumpChart(
    WidgetTester tester, {
    required Key key,
    required Widget child,
    Size size = chartSize,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(size: size, child: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String dateText(DateTime date) {
    final month = date.month < 10 ? '0${date.month}' : '${date.month}';
    final day = date.day < 10 ? '0${date.day}' : '${date.day}';
    return '${date.year}-$month-$day';
  }

  List<List<Object>> yearData(int year) {
    final start = DateTime.utc(year, 1, 1);
    return <List<Object>>[
      for (var i = 0; i < 365; i++)
        <Object>[
          dateText(start.add(Duration(days: i))),
          (i * 37) % 1000,
        ],
    ];
  }

  testWidgets('calendar golden: horizontal full-year heatmap',
      (WidgetTester tester) async {
    const Key key = ValueKey<String>('calendar_year');
    await pumpChart(
      tester,
      key: key,
      size: const Size(420, 300),
      child: EChartsChart(
        option: <String, dynamic>{
          'visualMap': <String, dynamic>{
            'show': false,
            'min': 0,
            'max': 999,
            'calculable': false,
            'orient': 'horizontal',
            'left': 'center',
            'top': 8,
            'inRange': <String, dynamic>{
              'color': <String>['#e0f3f8', '#4575b4'],
            },
          },
          'calendar': <String, dynamic>{
            'top': 70,
            'left': 70,
            'right': 20,
            'cellSize': <Object>['auto', 12],
            'range': '2017',
            'itemStyle': <String, dynamic>{'borderWidth': 0.5},
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'steps',
              'type': 'heatmap',
              'coordinateSystem': 'calendar',
              'data': yearData(2017),
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/calendar_year_heatmap.png'),
    );
  });

  testWidgets('calendar golden: vertical month with scatter overlay',
      (WidgetTester tester) async {
    const Key key = ValueKey<String>('calendar_month');
    final february = <List<Object>>[
      for (var day = 1; day <= 28; day++)
        <Object>[
          '2017-02-${day < 10 ? '0$day' : '$day'}',
          (day * 29) % 100,
        ],
    ];
    await pumpChart(
      tester,
      key: key,
      size: const Size(420, 300),
      child: EChartsChart(
        option: <String, dynamic>{
          'visualMap': <String, dynamic>{
            'show': false,
            'min': 0,
            'max': 99,
            'inRange': <String, dynamic>{
              'color': <String>['#e0ffff', '#006edd'],
            },
          },
          'calendar': <String, dynamic>{
            'orient': 'vertical',
            'range': '2017-02',
            'cellSize': <num>[30, 30],
            'left': 'center',
            'top': 'middle',
            'dayLabel': <String, dynamic>{
              'firstDay': 1,
              'nameMap': 'cn',
            },
            'monthLabel': <String, dynamic>{
              'nameMap': 'cn',
            },
            'yearLabel': <String, dynamic>{'show': false},
            'itemStyle': <String, dynamic>{
              'borderWidth': 0.5,
              'borderColor': '#d0d0d0',
            },
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'count',
              'type': 'heatmap',
              'coordinateSystem': 'calendar',
              'data': february,
            },
            <String, dynamic>{
              'name': 'event',
              'type': 'scatter',
              'coordinateSystem': 'calendar',
              'symbolSize': 8,
              'data': <List<Object>>[
                <Object>['2017-02-03', 40],
                <Object>['2017-02-11', 70],
                <Object>['2017-02-21', 90],
              ],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/calendar_month_vertical.png'),
    );
  });
}
