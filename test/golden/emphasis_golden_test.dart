@Tags(<String>['golden'])
library;

// The option is deliberately a runtime-built mutable Map (same as JSON decoding / user code).
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP5 emphasis visual baselines (one each for bar / pie).
///
/// `animation: false` makes hover land directly on the final state, so goldens do not depend on animation timing.
/// Regenerate: `flutter test --update-goldens test/golden/emphasis_golden_test.dart`.
void main() {
  const Size chartSize = Size(360, 240);

  Future<TestGesture> mouseOutside(WidgetTester tester) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(600, 600));
    addTearDown(gesture.removePointer);
    await tester.pump();
    return gesture;
  }

  testWidgets('emphasis golden: bar', (tester) async {
    const key = ValueKey<String>('emphasis_bar');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(
              size: chartSize,
              child: EChartsChart(
                option: <String, dynamic>{
                  'animation': false,
                  'grid': <String, dynamic>{
                    'left': 40,
                    'right': 16,
                    'top': 20,
                    'bottom': 28,
                  },
                  'xAxis': <String, dynamic>{
                    'type': 'category',
                    'data': <String>['Mon', 'Tue', 'Wed'],
                  },
                  'yAxis': <String, dynamic>{'type': 'value'},
                  'series': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'type': 'bar',
                      'data': <num>[10, 20, 30],
                    },
                  ],
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scene = tester.widget<ChartView>(find.byType(ChartView)).scene;
    final series = scene.layerRoot(ChartLayer.series)!;
    final bar = _findById(series, 'series:0:item:1')! as PathElement;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(bar.path.getBounds().center);
    await tester.pumpAndSettle();

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/emphasis_bar.png'),
    );
  });

  testWidgets('emphasis golden: pie', (tester) async {
    const key = ValueKey<String>('emphasis_pie');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(
              size: chartSize,
              child: EChartsChart(
                option: <String, dynamic>{
                  'animation': false,
                  'series': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'type': 'pie',
                      'radius': <Object>['25%', '55%'],
                      'label': <String, dynamic>{'show': false},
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
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The first sector expands clockwise from 12 o'clock; (180, 75) lands inside it.
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(const Offset(180, 75));
    await tester.pumpAndSettle();

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/emphasis_pie.png'),
    );
  });
}

Element? _findById(Element? root, String id) {
  if (root == null) return null;
  if (root.id == id) return root;
  for (final child in root.children) {
    final found = _findById(child, id);
    if (found != null) return found;
  }
  return null;
}
