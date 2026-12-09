import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// Boundary contract between chart dragging and page vertical scrolling.
///
/// Per ECharts: when a drag starts from a draggable target, the component calls `preventDefault` to own the gesture.
/// In Flutter this is implemented as "join the gesture arena by hit target":
/// - slider / visualMap and other explicit controls: pressing owns the gesture immediately, the page does not scroll;
/// - inside zoom: only grabs horizontally; vertical is still left to page scrolling (more usable on mobile; deviation already recorded).
void main() {
  Element? elementById(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final Element child in root.children) {
      final Element? found = elementById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<String> axisLabelTexts(ChartScene scene) {
    final labels = <String>[];
    void walk(Element element) {
      if (element is TextElement && element.id == 'axisLabel') {
        labels.add(element.spec.text);
      }
      for (final Element child in element.children) {
        walk(child);
      }
    }

    final Element? background = scene.layerRoot(ChartLayer.background);
    if (background != null) walk(background);
    labels.sort();
    return labels;
  }

  testWidgets('vertical drag on a visualMap handle does not scroll the page',
      (WidgetTester tester) async {
    final option = <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 64,
        'right': 20,
        'top': 24,
        'bottom': 44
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
          'color': <String>['#000000', '#ffffff'],
        },
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': <List<num>>[
            for (var y = 0; y < 5; y++)
              for (var x = 0; x < 5; x++) <num>[x, y, (x + y * 3) * 8],
          ],
        },
      ],
    };
    final ScrollController controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          controller: controller,
          children: <Widget>[
            SizedBox(height: 240, child: EChartsChart(option: option)),
            const SizedBox(height: 600),
          ],
        ),
      ),
    ));
    await tester.pump();

    final ChartScene scene =
        tester.widget<ChartView>(find.byType(ChartView)).scene;
    final Element handle = elementById(
      scene.layerRoot(ChartLayer.foreground),
      'visualMap:handle:min',
    )!;
    final Offset start = handle.boundingRect.center;

    final TestGesture gesture = await tester.startGesture(start);
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -7));
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();

    expect(controller.offset, 0);
    final PathElement cell = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement;
    expect(cell.fill!.color, const Color(0x00000000));
  });

  testWidgets('y inside zoom claims vertical drags so the page does not scroll',
      (WidgetTester tester) async {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>[for (var i = 0; i < 12; i++) 'D${i + 1}'],
      },
      'yAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'yAxisIndex': <int>[0],
          'start': 20,
          'end': 60,
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[for (var i = 0; i < 12; i++) i * 8],
        },
      ],
    };
    final ScrollController controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          controller: controller,
          children: <Widget>[
            SizedBox(height: 240, child: EChartsChart(option: option)),
            const SizedBox(height: 600),
          ],
        ),
      ),
    ));
    await tester.pump();

    final ChartScene scene =
        tester.widget<ChartView>(find.byType(ChartView)).scene;
    final List<String> before = axisLabelTexts(scene);
    const Offset start = Offset(180, 110);

    final TestGesture gesture = await tester.startGesture(start);
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -7));
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();

    // The y-axis inside grabs the vertical gesture: the page does not scroll, and the y window pans along.
    expect(controller.offset, 0);
    expect(axisLabelTexts(scene), isNot(before));
  });

  testWidgets('inside zoom claims horizontal drags but not vertical scroll',
      (WidgetTester tester) async {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>[for (var i = 0; i < 12; i++) 'D${i + 1}'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'start': 30, 'end': 80},
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[for (var i = 0; i < 12; i++) i],
        },
      ],
    };
    final ScrollController controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          controller: controller,
          children: <Widget>[
            SizedBox(height: 240, child: EChartsChart(option: option)),
            const SizedBox(height: 600),
          ],
        ),
      ),
    ));
    await tester.pump();

    final ChartScene scene =
        tester.widget<ChartView>(find.byType(ChartView)).scene;
    final List<String> before = axisLabelTexts(scene);
    const Offset start = Offset(180, 120);

    final TestGesture vertical = await tester.startGesture(start);
    for (var i = 0; i < 10; i++) {
      await vertical.moveBy(const Offset(0, -7));
      await tester.pump();
    }
    await vertical.up();
    await tester.pump();
    expect(controller.offset, greaterThan(40));

    controller.jumpTo(0);
    await tester.pump();
    final TestGesture horizontal = await tester.startGesture(start);
    for (var i = 0; i < 10; i++) {
      await horizontal.moveBy(const Offset(-7, 0));
      await tester.pump();
    }
    await horizontal.up();
    await tester.pump();
    debugPrint(
        'after labels ${axisLabelTexts(scene)} scroll ${controller.offset}');
    expect(controller.offset, 0);
    expect(axisLabelTexts(scene), isNot(before));
  });
}
