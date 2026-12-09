@Tags(<String>['golden'])
library;

// The option is deliberately a runtime-built mutable Map (same as JSON decoding / user code),
// not const literals at every level for the sake of lint.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// boxplot visual baseline: vertical fixture (aligned with the official `boxplot-light-velocity`).
///
/// Data matches `example/assets/options/BOXPLOT-01.json`: the official example uses
/// `dataset.transform: boxplot`, which this subset does not support, so the fixture precomputes
/// the five-number summary and outliers. Covers "category axis + five-number box + outlier scatter overlay + axis name"
/// end to end.
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/boxplot_golden_test.dart` and commit separately.
void main() {
  const Size chartSize = Size(800, 520);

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

  testWidgets('boxplot golden: vertical light velocity', (tester) async {
    const Key key = ValueKey<String>('boxplot_light_velocity');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'boundaryGap': true,
            'data': <String>['expr 0', 'expr 1', 'expr 2', 'expr 3', 'expr 4'],
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            'name': 'km/s minus 299,000',
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'boxplot',
              'type': 'boxplot',
              'data': <List<num>>[
                <num>[655, 850, 940, 980, 1070],
                <num>[760, 800, 845, 885, 960],
                <num>[780, 840, 855, 880, 940],
                <num>[720, 767.5, 815, 865, 920],
                <num>[740, 807.5, 810, 870, 950],
              ],
            },
            <String, dynamic>{
              'name': 'outlier',
              'type': 'scatter',
              'data': <List<num>>[
                <num>[0, 650],
                <num>[2, 620],
                <num>[2, 720],
                <num>[2, 720],
                <num>[2, 950],
                <num>[2, 970],
              ],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/boxplot_light_velocity.png'),
    );
  });
}
