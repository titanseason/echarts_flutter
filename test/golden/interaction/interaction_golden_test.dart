@Tags(<String>['golden'])
library;

// The option is deliberately a runtime-built mutable Map (same as JSON decoding / user code),
// not const literals at every level for the sake of lint.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'dart:ui' show PointerDeviceKind, Rect, Size;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:echarts_flutter/src/interaction/legend_component.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP4 interaction visual baselines: one "after interaction" state per component.
///
/// The baseline only locks "interaction state -> Canvas"; component geometry / text / drag math are locked by
/// `test/interaction/*_test.dart` and `test/widgets/echarts_chart_interaction_test.dart`
/// respectively. All interaction targets are computed live by the same `ChartBuilder`, never hand-written as pixels in tests.
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/interaction/interaction_golden_test.dart`
/// and commit separately.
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

  /// Compute interaction targets with the same parse / layout pipeline as `EChartsChart`.
  ChartBuilder probe(
    Map<String, dynamic> option, {
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      grid: option['grid'],
      optionOverrides: option,
      interaction: interaction,
    );
    builder.buildInto(ChartScene(), chartSize);
    return builder;
  }

  Offset chartOrigin(WidgetTester tester) =>
      tester.getTopLeft(find.byType(EChartsChart));

  ChartScene sceneOf(WidgetTester tester) =>
      tester.widget<ChartView>(find.byType(ChartView)).scene;

  Element? elementById(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = elementById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<String> textsIn(Element? root) {
    final texts = <String>[];
    void visit(Element node) {
      if (node is TextElement) texts.add(node.spec.text);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return texts;
  }

  testWidgets('interaction golden: axis tooltip over a bar', (tester) async {
    const Key key = ValueKey<String>('interaction_tooltip');
    final option = <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 44,
        'right': 16,
        'top': 20,
        'bottom': 28,
      },
      'tooltip': <String, dynamic>{
        'trigger': 'axis',
        'axisPointer': <String, dynamic>{'type': 'shadow'},
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['一季度', '二季度', '三季度', '四季度'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': '线上',
          'type': 'bar',
          'data': <num>[120, 200, 150, 80],
        },
        <String, dynamic>{
          'name': '线下',
          'type': 'bar',
          'data': <num>[60, 90, 70, 40],
        },
      ],
    };

    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    final builder = probe(option);
    final point = builder.interaction!.itemAt(0, 1)!;
    final origin = chartOrigin(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 600));
    addTearDown(mouse.removePointer);
    await tester.pump();
    // The pointer lands inside the second bar, near its bottom: axis trigger snaps to the category center.
    await mouse
        .moveTo(origin + Offset(point.pixel.dx, builder.plotRect.bottom - 8));
    await tester.pumpAndSettle();

    final overlay = elementById(
      sceneOf(tester).layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    );
    expect(
      textsIn(overlay),
      containsAll(<String>['二季度', '线上: 200', '线下: 90']),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/interaction_tooltip.png'),
    );
  });

  testWidgets('interaction golden: legend item hidden', (tester) async {
    const Key key = ValueKey<String>('interaction_legend');
    final option = <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 40,
        'right': 16,
        'top': 24,
        'bottom': 30,
      },
      'legend': <String, dynamic>{},
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['1 月', '2 月', '3 月', '4 月', '5 月'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Web',
          'type': 'line',
          'smooth': true,
          'data': <num>[120, 180, 140, 220, 260],
        },
        <String, dynamic>{
          'name': 'App',
          'type': 'line',
          'smooth': true,
          'data': <num>[80, 110, 160, 150, 190],
        },
        <String, dynamic>{
          'name': 'Mini',
          'type': 'line',
          'smooth': true,
          'data': <num>[40, 60, 70, 90, 120],
        },
      ],
    };

    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    // The legend's top syncs with ChartBuilder's grid inset (the legend yields height),
    // so here the first item of the hit box recomputed with chartRect = chartSize is used.
    final layout = layoutLegend(
      model: ChartModel.parse(option),
      option: option,
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      chartRect: Rect.fromLTWH(0, 0, chartSize.width, chartSize.height),
      hiddenSeries: const <int>{},
    )!;

    await tester.tapAt(chartOrigin(tester) + layout.items.first.hitRect.center);
    await tester.pumpAndSettle();

    // The first series is hidden: only 2 groups remain in the series layer.
    expect(
      sceneOf(tester).layerRoot(ChartLayer.series)!.children,
      hasLength(2),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/interaction_legend_hidden.png'),
    );
  });

  testWidgets('interaction golden: dataZoom dragged to 30..80', (tester) async {
    const Key key = ValueKey<String>('interaction_datazoom');
    final option = <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 40,
        'right': 16,
        'top': 24,
        'bottom': 30,
      },
      'tooltip': <String, dynamic>{'trigger': 'axis'},
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>[
          for (var i = 0; i < 30; i++) 'D${i + 1}',
        ],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'start': 20, 'end': 80},
        <String, dynamic>{'type': 'slider', 'start': 20, 'end': 80},
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': '访问量',
          'type': 'line',
          'smooth': true,
          'symbol': 'none',
          'data': <num>[
            for (var i = 0; i < 30; i++) 40 + (i * 37) % 120,
          ],
        },
      ],
    };

    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    // EChartsChart reads 20..80 from the option; the probe must use the same initial values,
    // or handle positions will not match the picture.
    final builder = probe(
      option,
      interaction: const ChartInteractionState(zoomStart: 20, zoomEnd: 80),
    );
    final slider = builder.dataZoomLayout!;
    final origin = chartOrigin(tester);
    final start = origin + slider.startHandleRect.center;

    // The left handle moves right 10% -> 30..80.
    final dx = builder.plotRect.width * 0.10;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + Offset(dx, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    // Window left = 30% of the track, right stays 80%.
    final foreground = sceneOf(tester).layerRoot(ChartLayer.foreground);
    final track = (elementById(foreground, 'dataZoom:0:track')! as PathElement)
        .path
        .getBounds();
    final window = (elementById(foreground, 'dataZoom:0')! as PathElement)
        .path
        .getBounds();
    expect(window.left, closeTo(track.left + track.width * 0.30, 1));
    expect(window.right, closeTo(track.left + track.width * 0.80, 1));

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/interaction_datazoom.png'),
    );
  });

  testWidgets('interaction golden: visualMap range narrowed', (tester) async {
    const Key key = ValueKey<String>('interaction_visualmap');
    final option = <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 64,
        'right': 20,
        'top': 20,
        'bottom': 40,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['A', 'B', 'C', 'D', 'E'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['r1', 'r2', 'r3', 'r4', 'r5'],
      },
      'visualMap': <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'calculable': true,
        'itemWidth': 20,
        'itemHeight': 140,
        'inRange': <String, dynamic>{
          'color': <String>['#e0f3f8', '#4575b4'],
        },
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': '热度',
          'type': 'heatmap',
          'data': <List<num>>[
            for (var y = 0; y < 5; y++)
              for (var x = 0; x < 5; x++) <num>[x, y, (x + y * 3) * 8],
          ],
        },
      ],
    };

    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    final builder = probe(option);
    final layout = builder.visualMapLayout!;
    final origin = chartOrigin(tester);
    final start = origin + layout.minHandleRect.center;

    // The lower handle moves up 60% of the color band height -> the domain shrinks to about 60..100.
    final dy = -layout.barRect.height * 0.60;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + Offset(0, dy));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    // The lower handle follows the hand up 60% of the color band height; the upper handle stays put.
    final foreground = sceneOf(tester).layerRoot(ChartLayer.foreground);
    final minHandle =
        (elementById(foreground, 'visualMap:handle:min')! as PathElement)
            .path
            .getBounds();
    final maxHandle =
        (elementById(foreground, 'visualMap:handle:max')! as PathElement)
            .path
            .getBounds();
    expect(
      minHandle.center.dy,
      closeTo(layout.minHandleRect.center.dy + dy, 1),
    );
    expect(
      maxHandle.center.dy,
      closeTo(layout.maxHandleRect.center.dy, 1),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/interaction_visualmap.png'),
    );
  });

  Map<String, dynamic> scrollLegendOption() {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 40,
        'right': 16,
        'top': 24,
        'bottom': 80,
      },
      'legend': <String, dynamic>{'type': 'scroll'},
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['1 月', '2 月', '3 月'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < 7; i++)
          <String, dynamic>{
            'name': String.fromCharCode(65 + i),
            'type': 'line',
            'data': <num>[20 + i * 6, 36 + i * 4, 28 + i * 5],
          },
      ],
    };
  }

  testWidgets('interaction golden: scroll legend page 1', (tester) async {
    const Key key = ValueKey<String>('interaction_legend_scroll_page1');
    final option = scrollLegendOption();
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    final foreground = sceneOf(tester).layerRoot(ChartLayer.foreground);
    expect(textsIn(foreground), contains('1/2'));

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/interaction_legend_scroll_page1.png'),
    );
  });

  testWidgets('interaction golden: scroll legend page 2', (tester) async {
    const Key key = ValueKey<String>('interaction_legend_scroll_page2');
    final option = scrollLegendOption();
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    PathElement arrow(String id) => elementById(
          sceneOf(tester).layerRoot(ChartLayer.foreground),
          id,
        )! as PathElement;
    await tester.tapAt(
      chartOrigin(tester) + arrow('legend:pageNext').path.getBounds().center,
    );
    await tester.pumpAndSettle();

    final foreground = sceneOf(tester).layerRoot(ChartLayer.foreground);
    expect(textsIn(foreground), contains('2/2'));

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/interaction_legend_scroll_page2.png'),
    );
  });
}
