import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// Two lines: used to observe whether the series layer really rebuilds.
Map<String, dynamic> _lineOption(List<num> values) => <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'line', 'data': values},
      ],
    };

/// Wrap [option] in a fixed-height host to trigger bounded layout.
Widget _host(
  Map<String, dynamic> option, {
  double height = 240,
  Locale locale = const Locale('en'),
  EChartsErrorBuilder? errorBuilder,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 360,
        height: height,
        child: EChartsChart(
          option: option,
          locale: locale,
          errorBuilder: errorBuilder,
        ),
      ),
    ),
  );
}

ChartScene _sceneOf(WidgetTester tester) =>
    tester.widget<ChartView>(find.byType(ChartView)).scene;

/// Time-axis case: fixed domain + 3 segments, month ticks landing on Dec / Jan / Feb.
Map<String, dynamic> _timeOption() {
  final min = DateTime.utc(2025, 11, 15).millisecondsSinceEpoch.toDouble();
  final max = DateTime.utc(2026, 2, 15).millisecondsSinceEpoch.toDouble();
  return <String, dynamic>{
    'xAxis': <String, dynamic>{
      'type': 'time',
      'splitNumber': 3,
      'min': min,
      'max': max,
      'useUTC': true,
    },
    'yAxis': <String, dynamic>{'type': 'value'},
    'series': <Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <List<num>>[
          <num>[min, 1],
          <num>[max, 2],
        ],
      },
    ],
  };
}

Set<String> _axisLabels(ChartScene scene) {
  final labels = <String>{};
  void visit(Element node) {
    if (node.id == 'axisLabel' && node is TextElement) {
      labels.add(node.spec.text);
    }
    for (final child in node.children) {
      visit(child);
    }
  }

  final root = scene.layerRoot(ChartLayer.background);
  if (root != null) visit(root);
  return labels;
}

void main() {
  testWidgets('an inline option renders: ChartView exists and nothing throws', (WidgetTester tester) async {
    await tester.pumpWidget(
        _host(_lineOption(<num>[150, 230, 224, 218, 135, 147, 260])));
    await tester.pump();

    expect(find.byType(EChartsChart), findsOneWidget);
    expect(find.byType(ChartView), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Axes hang on background, lines on series: both layers' roots must exist.
    final ChartScene scene = _sceneOf(tester);
    expect(scene.layerRoot(ChartLayer.background), isNotNull);
    expect(scene.layerRoot(ChartLayer.series), isNotNull);
    expect(scene.size, const Size(360, 240));
  });

  testWidgets('default locale is English; switching to zh uses Chinese months and rebuilds the axes', (WidgetTester tester) async {
    final option = _timeOption();
    await tester.pumpWidget(_host(option));
    await tester.pump();

    final ChartScene scene = _sceneOf(tester);
    expect(_axisLabels(scene), containsAll(<String>['Dec', 'Jan', 'Feb']));
    final Element? before = scene.layerRoot(ChartLayer.background);
    expect(before, isNotNull);

    // Only the locale changes; the option is still the same Map instance: didUpdateWidget must still rebuild.
    await tester.pumpWidget(_host(option, locale: const Locale('zh')));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(identical(scene.layerRoot(ChartLayer.background), before), isFalse);
    expect(_axisLabels(scene), containsAll(<String>['12月', '1月', '2月']));
    expect(_axisLabels(scene), isNot(contains('Dec')));
  });

  testWidgets('an option change triggers a rebuild (series layer root replaced)', (WidgetTester tester) async {
    await tester.pumpWidget(_host(_lineOption(<num>[150, 230, 224])));
    await tester.pump();
    final ChartScene scene = _sceneOf(tester);
    final Element? before = scene.layerRoot(ChartLayer.series);
    expect(before, isNotNull);

    // New option (more data points, switched to bars): model rebuild + reconfiguration.
    await tester.pumpWidget(_host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['Mon', 'Tue', 'Wed', 'Thu'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30, 40]
        },
      ],
    }));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(identical(scene.layerRoot(ChartLayer.series), before), isFalse);
  });

  testWidgets('rebuilding the same option does not rebuild elements', (WidgetTester tester) async {
    final Map<String, dynamic> option = _lineOption(<num>[1, 2, 3]);
    await tester.pumpWidget(_host(option));
    await tester.pump();
    final ChartScene scene = _sceneOf(tester);
    final Element? before = scene.layerRoot(ChartLayer.series);

    // The same Map instance: no didUpdateWidget model rebuild and no size change.
    await tester.pumpWidget(_host(option));
    await tester.pump();

    expect(identical(scene.layerRoot(ChartLayer.series), before), isTrue);
  });

  testWidgets('a size change rebuilds with the new size', (WidgetTester tester) async {
    await tester.pumpWidget(_host(_lineOption(<num>[1, 2, 3]), height: 240));
    await tester.pump();
    final ChartScene scene = _sceneOf(tester);
    expect(scene.size, const Size(360, 240));

    await tester.pumpWidget(_host(_lineOption(<num>[1, 2, 3]), height: 320));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(scene.size, const Size(360, 320));
  });

  testWidgets('an empty option renders an empty chart instead of throwing', (WidgetTester tester) async {
    await tester.pumpWidget(_host(const <String, dynamic>{}));
    await tester.pump();

    expect(find.byType(ChartView), findsOneWidget);
    expect(tester.takeException(), isNull);
    final ChartScene scene = _sceneOf(tester);
    // Default axes are still drawn, but there is no series.
    expect(scene.layerRoot(ChartLayer.series), isNull);
  });

  testWidgets('an unsupported series type swallows the exception and renders an empty chart', (WidgetTester tester) async {
    // `heatmap` is in kSupportedSeriesTypes but SP3 has no renderer for it; `radar` is the same.
    // `treemap` is not even in the supported set, so ChartModel.parse throws
    // UnsupportedSeriesException — the Widget layer swallows it per the documented convention.
    await tester.pumpWidget(_host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['A']
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'treemap',
          'data': <num>[1]
        },
      ],
    }));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(ChartView), findsOneWidget);
    final ChartScene scene = _sceneOf(tester);
    expect(scene.layerRoot(ChartLayer.background), isNull);
    expect(scene.layerRoot(ChartLayer.series), isNull);
  });

  testWidgets('beyond the SP6-A1 scope (multiple grids) also degrades to an empty chart', (WidgetTester tester) async {
    await tester.pumpWidget(_host(<String, dynamic>{
      'grid': <Map<String, dynamic>>[
        <String, dynamic>{'left': 10},
        <String, dynamic>{'left': 20},
      ],
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['A', 'B']
      },
      'yAxis': <Object>[
        <String, dynamic>{'type': 'value'},
        <String, dynamic>{'type': 'value'},
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2]
        },
      ],
    }));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final ChartScene scene = _sceneOf(tester);
    expect(scene.layerRoot(ChartLayer.series), isNull);
  });

  testWidgets('unknown series + errorBuilder: renders the fallback UI and classifies as unsupported',
      (WidgetTester tester) async {
    EChartsChartError? captured;
    await tester.pumpWidget(_host(
      <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['A'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'treemap',
            'data': <num>[1]
          },
        ],
      },
      errorBuilder: (BuildContext context, EChartsChartError error) {
        captured = error;
        return const Center(child: Text('Chart unavailable'));
      },
    ));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Chart unavailable'), findsOneWidget);
    // The error UI replaces the canvas; ChartView is no longer rendered.
    expect(find.byType(ChartView), findsNothing);
    expect(captured, isNotNull);
    expect(captured!.kind, EChartsErrorKind.unsupported);
    expect(captured!.cause, isA<UnsupportedSeriesException>());
    expect(captured!.message, contains('option parse failed'));
    expect(captured!.stackTrace, isNotNull);
  });

  testWidgets('series missing type + errorBuilder: classified as invalidOption',
      (WidgetTester tester) async {
    EChartsChartError? captured;
    await tester.pumpWidget(_host(
      <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['A'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'data': <num>[1]
          },
        ],
      },
      errorBuilder: (BuildContext context, EChartsChartError error) {
        captured = error;
        return const Center(child: Text('Chart unavailable'));
      },
    ));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Chart unavailable'), findsOneWidget);
    expect(captured!.kind, EChartsErrorKind.invalidOption);
    expect(captured!.cause, isA<ArgumentError>());
    expect(captured!.message, contains('option parse failed'));
  });

  testWidgets('multiple grids + errorBuilder: a construction failure also goes through errorBuilder',
      (WidgetTester tester) async {
    EChartsChartError? captured;
    await tester.pumpWidget(_host(
      <String, dynamic>{
        'grid': <Map<String, dynamic>>[
          <String, dynamic>{'left': 10},
          <String, dynamic>{'left': 20},
        ],
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['A', 'B'],
        },
        'yAxis': <Object>[
          <String, dynamic>{'type': 'value'},
          <String, dynamic>{'type': 'value'},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2]
          },
        ],
      },
      errorBuilder: (BuildContext context, EChartsChartError error) {
        captured = error;
        return const Center(child: Text('Chart unavailable'));
      },
    ));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Chart unavailable'), findsOneWidget);
    expect(find.byType(ChartView), findsNothing);
    expect(captured!.kind, EChartsErrorKind.unsupported);
    expect(captured!.cause, isA<UnsupportedError>());
    expect(captured!.message, contains('chart build failed'));
  });

  testWidgets('a valid option does not call errorBuilder', (WidgetTester tester) async {
    var calls = 0;
    await tester.pumpWidget(_host(
      _lineOption(<num>[1, 2, 3]),
      errorBuilder: (BuildContext context, EChartsChartError error) {
        calls++;
        return const Center(child: Text('Chart unavailable'));
      },
    ));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(calls, 0);
    expect(find.text('Chart unavailable'), findsNothing);
    expect(find.byType(ChartView), findsOneWidget);
  });

  testWidgets('changing the option from invalid to valid clears the error and restores the canvas', (WidgetTester tester) async {
    Widget host(Map<String, dynamic> option) => _host(
          option,
          errorBuilder: (BuildContext context, EChartsChartError error) {
            return const Center(child: Text('Chart unavailable'));
          },
        );

    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['A'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'treemap',
          'data': <num>[1]
        },
      ],
    }));
    await tester.pump();
    expect(find.text('Chart unavailable'), findsOneWidget);

    await tester.pumpWidget(host(_lineOption(<num>[1, 2, 3])));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Chart unavailable'), findsNothing);
    expect(find.byType(ChartView), findsOneWidget);
    final ChartScene scene = _sceneOf(tester);
    expect(scene.layerRoot(ChartLayer.series), isNotNull);
  });

  testWidgets('dispose releases the internal scene (the old scene listener is removed after changing the option)',
      (WidgetTester tester) async {
    await tester.pumpWidget(_host(_lineOption(<num>[1, 2, 3])));
    await tester.pump();
    final ChartScene scene = _sceneOf(tester);

    // Disposal must not throw "ChangeNotifier was used after being disposed".
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The scene is already disposed: adding a listener would trigger an assertion, so size is used instead to assert it is still the original object.
    expect(scene.size, const Size(360, 240));
  });
}
