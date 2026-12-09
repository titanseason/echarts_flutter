@Tags(<String>['golden'])
library;

// The option is built with a mutable Map, simulating JSON decoding results.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP6-B2 rich-text label visual baseline.
///
/// Covers two paths:
/// 1. bar's series-level `label.rich` + multi-line formatter + segment styles;
/// 2. pie's series-level `label.rich` + outside labels + in-segment font size / color differences.
///
/// The baseline depends on `flutter_test`'s deterministic test font; regenerate:
/// `flutter test --update-goldens test/golden/rich_text_golden_test.dart`.
void main() {
  const Size chartSize = Size(360, 260);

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

  testWidgets('rich text golden: bar label', (tester) async {
    const key = ValueKey<String>('rich_bar');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'animation': false,
          'grid': <String, dynamic>{
            'left': 32,
            'right': 20,
            'top': 48,
            'bottom': 34,
          },
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['Mon', 'Tue', 'Wed'],
          },
          'yAxis': <String, dynamic>{'type': 'value', 'max': 260},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'barWidth': 42,
              'data': <num>[120, 220, 160],
              'label': <String, dynamic>{
                'show': true,
                'position': 'top',
                'formatter': '{name|{b}}\n{value|{c} 件}',
                'backgroundColor': '#f8fafc',
                'borderRadius': 4,
                'padding': <num>[4, 6],
                'rich': <String, dynamic>{
                  'name': <String, dynamic>{
                    'color': '#64748b',
                    'fontSize': 10,
                    'lineHeight': 14,
                  },
                  'value': <String, dynamic>{
                    'color': '#2563eb',
                    'fontSize': 14,
                    'fontWeight': 'bold',
                    'lineHeight': 18,
                    'align': 'center',
                  },
                },
              },
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/rich_text_bar.png'),
    );
  });

  testWidgets('rich text golden: pie label', (tester) async {
    const key = ValueKey<String>('rich_pie');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(
        option: <String, dynamic>{
          'animation': false,
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'pie',
              'radius': <Object>['26%', '52%'],
              'center': <Object>['50%', '50%'],
              'label': <String, dynamic>{
                'formatter': '{name|{b}}\n{value|{c} 小时}',
                'lineHeight': 16,
                'rich': <String, dynamic>{
                  'name': <String, dynamic>{
                    'color': '#334155',
                    'fontSize': 12,
                    'fontWeight': 'bold',
                  },
                  'value': <String, dynamic>{
                    'color': '#94a3b8',
                    'fontSize': 10,
                  },
                },
              },
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'name': 'A', 'value': 40},
                <String, dynamic>{'name': 'B', 'value': 30},
                <String, dynamic>{'name': 'C', 'value': 20},
                <String, dynamic>{'name': 'D', 'value': 10},
              ],
            },
          ],
        },
      ),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/rich_text_pie.png'),
    );
  });
}
