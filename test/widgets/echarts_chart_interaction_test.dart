import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:echarts_flutter/src/interaction/legend_component.dart'
    show kLegendPageIconInactiveColor;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// `EChartsChart` interaction wiring contract (SP4 Task 9).
///
/// **Invariants**
/// - tooltip-only hover only changes the foreground overlay; with the default emphasis on,
///   data-item hover only rebuilds the series layer (background / components / overlay do not move);
/// - Without a `tooltip` key there is no tooltip component, and hitting a data item shows no tooltip;
/// - A legend click toggles visibility; clicking again restores it;
/// - dataZoom slider drag / inside wheel zoom change axis ranges (axis labels change along);
/// - visualMap handle drag changes heatmap coloring;
/// - A new option resets zoom / domain / visibility.
void main() {
  const Size chartSize = Size(360, 240);

  Widget host(Map<String, dynamic> option, {Size size = chartSize}) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: EChartsChart(option: option),
        ),
      ),
    );
  }

  ChartScene sceneOf(WidgetTester tester) =>
      tester.widget<ChartView>(find.byType(ChartView)).scene;

  Map<String, dynamic> barOption({
    bool withTooltip = true,
    bool withLegend = false,
    Map<String, dynamic>? tooltip,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['Mon', 'Tue', 'Wed'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      if (withTooltip) 'tooltip': tooltip ?? <String, dynamic>{},
      if (withLegend) 'legend': <String, dynamic>{},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'name': 'Sales',
          'data': <num>[10, 20, 30],
        },
        if (withLegend)
          <String, dynamic>{
            'type': 'bar',
            'name': 'Profit',
            'data': <num>[30, 20, 10],
          },
      ],
    };
  }

  /// scroll legend: 10 short-named series, 2 pages at 360px wide.
  Map<String, dynamic> scrollOption({
    bool withTooltip = false,
    List<num> data = const <num>[10, 20, 30],
    Map<String, dynamic>? legend,
  }) {
    return <String, dynamic>{
      if (withTooltip) 'tooltip': <String, dynamic>{},
      'legend': <String, dynamic>{
        'type': 'scroll',
        ...?legend,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['Mon', 'Tue', 'Wed'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < 10; i++)
          <String, dynamic>{
            'type': 'line',
            'name': String.fromCharCode(65 + i),
            'data': data,
          },
      ],
    };
  }

  Map<String, dynamic> categoryLineOption({
    Object? dataZoom,
    int seriesCount = 1,
    List<num> data = const <num>[10, 20, 30, 40, 50],
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c', 'd', 'e'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      if (dataZoom != null) 'dataZoom': dataZoom,
      if (seriesCount > 1) 'legend': <String, dynamic>{},
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < seriesCount; i++)
          <String, dynamic>{
            'type': 'line',
            'name': String.fromCharCode(65 + i),
            'data': data,
          },
      ],
    };
  }

  /// Heatmap: default 3×1, values 0 / 50 / 100, colors linearly mapped from black to white.
  Map<String, dynamic> heatmapOption({
    num min = 0,
    num max = 100,
    List<num>? range,
    List<String> categories = const <String>['a', 'b', 'c'],
    List<List<num>> data = const <List<num>>[
      <num>[0, 0, 0],
      <num>[1, 0, 50],
      <num>[2, 0, 100],
    ],
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': categories,
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r0'],
      },
      'visualMap': <String, dynamic>{
        'type': 'continuous',
        'min': min,
        'max': max,
        if (range != null) 'range': range,
        'inRange': <String, dynamic>{
          'color': const <String>['#000000', '#ffffff'],
        },
        'calculable': true,
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': data,
        },
      ],
    };
  }

  Element? elementById(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = elementById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<Element> elementsById(Element? root, String id) {
    final found = <Element>[];
    void visit(Element node) {
      if (node.id == id) found.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return found;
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

  TextElement? textElementWith(Element? root, String text) {
    if (root == null) return null;
    if (root is TextElement && root.spec.text == text) return root;
    for (final child in root.children) {
      final found = textElementWith(child, text);
      if (found != null) return found;
    }
    return null;
  }

  /// All axis label text on the background layer (x / y share the `axisLabel` id).
  Set<String> axisLabels(ChartScene scene) {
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

  /// Background-layer y-axis labels: x-axis labels sit below the plot, y-axis labels land inside the plot.
  ///
  /// [plotBottom] is the grid bottom edge in pixels; the default grid bottom is 32, the official EX option bottom is 50.
  Set<String> yAxisLabels(ChartScene scene, {double plotBottom = 208}) {
    final labels = <String>{};
    void visit(Element node) {
      if (node.id == 'axisLabel' &&
          node is TextElement &&
          node.offset.dy < plotBottom) {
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

  /// Background-layer x-axis labels: land below the plot. The default grid bottom is 32.
  Set<String> xAxisLabels(ChartScene scene, {double plotBottom = 208}) {
    final labels = <String>{};
    void visit(Element node) {
      if (node.id == 'axisLabel' &&
          node is TextElement &&
          node.offset.dy >= plotBottom) {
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

  List<PathElement> pathsIn(Element? root) {
    final paths = <PathElement>[];
    void visit(Element node) {
      if (node is PathElement) paths.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return paths;
  }

  GroupElement foregroundOf(ChartScene scene) =>
      scene.layerRoot(ChartLayer.foreground)! as GroupElement;

  Element overlayOf(ChartScene scene) =>
      elementById(foregroundOf(scene), 'interaction-overlay')!;

  /// The mouse rests outside the chart first, so enter events do not leak into assertions.
  Future<TestGesture> mouseOutside(WidgetTester tester) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(600, 600));
    addTearDown(gesture.removePointer);
    await tester.pump();
    return gesture;
  }

  testWidgets('hover over a bar shows a tooltip; leaving clears it',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Element? seriesRoot = scene.layerRoot(ChartLayer.series);
    final Element? backgroundRoot = scene.layerRoot(ChartLayer.background);
    final PathElement bar =
        elementById(seriesRoot, 'series:0:item:1')! as PathElement;
    final Element overlay = overlayOf(scene);

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(bar.path.getBounds().center);
    await tester.pump();

    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));
    // SP5: a target change only rebuilds the series layer; background / axes / components are not rebuilt.
    expect(identical(scene.layerRoot(ChartLayer.series), seriesRoot), isFalse);
    expect(
      identical(scene.layerRoot(ChartLayer.background), backgroundRoot),
      isTrue,
    );

    // Moving out of the chart: MouseRegion re-emits isExit hover, and the tooltip hides.
    await mouse.moveTo(const Offset(600, 600));
    await tester.pump();
    expect(overlay.children, isEmpty);
  });

  testWidgets('calendar heatmap hover shows the date and value',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'tooltip': <String, dynamic>{},
      'calendar': <String, dynamic>{
        'range': <String>['2017-01-01', '2017-01-31'],
        'cellSize': 20,
        'left': 0,
        'top': 0,
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'steps',
          'type': 'heatmap',
          'coordinateSystem': 'calendar',
          'data': <List<Object>>[
            <Object>['2017-01-01', 10],
            <Object>['2017-01-02', 50],
          ],
        },
      ],
    }));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement cell = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Element overlay = overlayOf(scene);

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(cell.path.getBounds().center);
    await tester.pump();

    expect(
      textsIn(overlay),
      containsAll(<String>['steps', '2017-01-02: 50']),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('no tooltip key means no tooltip even over a bar',
      (tester) async {
    await tester.pumpWidget(host(barOption(withTooltip: false)));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement bar = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Element overlay = overlayOf(scene);

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(bar.path.getBounds().center);
    await tester.pump();

    expect(overlay.children, isEmpty);
  });

  testWidgets('axis tooltip still works over blank plot area', (tester) async {
    await tester.pumpWidget(host(barOption(
      tooltip: <String, dynamic>{'trigger': 'axis'},
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Element overlay = overlayOf(scene);

    final mouse = await mouseOutside(tester);
    // Blank space inside the plot, above a bar: no hit id, but the axis trigger should still snap to the category.
    await mouse.moveTo(const Offset(200, 100));
    await tester.pump();

    expect(textsIn(overlay), contains('Tue'));
    expect(overlay.children, isNotEmpty);
  });

  testWidgets('hover over legend hides an existing tooltip', (tester) async {
    await tester.pumpWidget(host(barOption(withLegend: true)));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement bar = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Element overlay = overlayOf(scene);
    final Element legendIcon =
        elementById(foregroundOf(scene), 'legend:1')!.children.first;

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(bar.path.getBounds().center);
    await tester.pump();
    expect(overlay.children, isNotEmpty);

    await mouse.moveTo(legendIcon.boundingRect.center);
    await tester.pump();
    expect(overlay.children, isEmpty);
  });

  testWidgets('tap on a bar shows an item tooltip; tapping blank clears it',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement bar = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Element overlay = overlayOf(scene);

    await tester.tapAt(bar.path.getBounds().center);
    await tester.pump();
    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));

    // Blank space inside the chart but outside the plot: no hit id, and the item tooltip hides.
    await tester.tapAt(const Offset(350, 235));
    await tester.pump();
    expect(overlay.children, isEmpty);
  });

  testWidgets('value-axis hover ignores points clipped outside the window',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'yAxis': <String, dynamic>{'type': 'value'},
      'tooltip': <String, dynamic>{'trigger': 'axis'},
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'start': 50, 'end': 100},
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'data': <List<num>>[
            <num>[47, 5],
            <num>[60, 5],
          ],
        },
      ],
    }));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Element overlay = overlayOf(scene);

    // Plot left edge: the x=47 point is outside the 50..100 window, about 20px from the left edge in pixels. The old implementation
    // wrongly treated it as a candidate point and popped a tooltip.
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(const Offset(48, 100));
    await tester.pump();
    expect(overlay.children, isEmpty);

    // Points inside the window still hit normally (x=60 -> about 115px inside the plot).
    final point = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )!;
    await mouse.moveTo(point.boundingRect.center);
    await tester.pump();
    expect(overlay.children, isNotEmpty);
  });

  testWidgets('tapping a component without dragging hides a stale tooltip',
      (tester) async {
    final option = barOption()
      ..['dataZoom'] = <Map<String, dynamic>>[
        <String, dynamic>{'type': 'slider'},
      ];
    await tester.pumpWidget(host(option));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement bar = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Element overlay = overlayOf(scene);

    // First show an item tooltip for the bar.
    await tester.tapAt(bar.path.getBounds().center);
    await tester.pump();
    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));

    // Then tap a slider handle without dragging: the old tooltip must hide.
    final PathElement handle = elementById(
      foregroundOf(scene),
      'dataZoom:handle:start',
    )! as PathElement;
    await tester.tapAt(handle.path.getBounds().center);
    await tester.pump();
    expect(overlay.children, isEmpty);
  });

  testWidgets('tap on blank plot with trigger:axis shows an axis tooltip',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      tooltip: <String, dynamic>{'trigger': 'axis'},
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Element overlay = overlayOf(scene);

    await tester.tapAt(const Offset(200, 100));
    await tester.pump();

    expect(textsIn(overlay), contains('Tue'));
    expect(overlay.children, isNotEmpty);

    // The point is outside the plot (inside the chart): the axis trigger requires plotRect.contains, so it hides directly.
    await tester.tapAt(const Offset(350, 235));
    await tester.pump();
    expect(overlay.children, isEmpty);
  });

  testWidgets('small inside-pan jitter still counts as a tap', (tester) async {
    final Map<String, dynamic> option = barOption()
      ..['dataZoom'] = <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside'},
      ];
    await tester.pumpWidget(host(option));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement bar = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Element overlay = overlayOf(scene);
    final Offset start = bar.path.getBounds().center;

    // A 3px finger wobble is within the 4px tolerance: no pan, and lifting still shows a tooltip as a tap.
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(3, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));
  });

  testWidgets('inside pan starts after the 4px slop', (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'start': 20, 'end': 60},
        <String, dynamic>{'type': 'slider'},
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    Rect windowRect() =>
        (elementById(foregroundOf(scene), 'dataZoom:0')! as PathElement)
            .path
            .getBounds();

    final Rect before = windowRect();
    final gesture = await tester.startGesture(const Offset(196, 92));
    await gesture.moveTo(const Offset(204, 92));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 8px > 4px tolerance: the window shifts left as a whole by span conversion (dragging right shows an earlier range).
    expect(windowRect().left, lessThan(before.left));
  });

  testWidgets('axis tooltip still works when hovering a splitLine',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      tooltip: <String, dynamic>{'trigger': 'axis'},
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Element overlay = overlayOf(scene);
    final List<Element> lines = elementsById(
      scene.layerRoot(ChartLayer.background),
      'splitLine',
    ).where((Element element) => element.boundingRect.width > 100).toList();
    // Take a middle horizontal grid line: the first may hug the bottom axis and overlap the x-axis ticks.
    final Element splitLine = lines[lines.length ~/ 2];
    final Rect bounds = splitLine.boundingRect;

    final mouse = await mouseOutside(tester);
    // A category boundary (between two bars) lands vertically on a splitLine: the hit is the axis component.
    final point = Offset(bounds.left + bounds.width / 3, bounds.center.dy);
    expect(nearestInteractionId(scene.hitTest(point)), 'splitLine');

    await mouse.moveTo(point);
    await tester.pump();

    expect(overlay.children, isNotEmpty);
    expect(textsIn(overlay), isNotEmpty);
  });

  testWidgets('public barrel exports resolveInteractionId for tap callbacks',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement bar = elementById(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final Offset point = bar.path.getBounds().center;

    // Referenced only through package:echarts_flutter/echarts_flutter.dart, proving the public entry point
    // exports the parse function the onElementTapAt docs require.
    expect(resolveInteractionId(bar, point), 'series:0:item:1');
    expect(resolveInteractionId(null, point), isNull);
  });

  testWidgets('tapping a legend item toggles series visibility',
      (tester) async {
    await tester.pumpWidget(host(barOption(withLegend: true)));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(2));

    Offset legendCenter() {
      final Element icon =
          elementById(foregroundOf(scene), 'legend:1')!.children.first;
      return icon.boundingRect.center;
    }

    await tester.tapAt(legendCenter());
    await tester.pump();
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(1));

    await tester.tapAt(legendCenter());
    await tester.pump();
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(2));
  });

  testWidgets('dragging the slider start handle changes the x axis labels',
      (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'slider'},
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    expect(axisLabels(scene), containsAll(<String>['a', 'b', 'c', 'd', 'e']));

    final PathElement handle = elementById(
      foregroundOf(scene),
      'dataZoom:handle:start',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;

    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final labels = axisLabels(scene);
    expect(labels, isNot(contains('a')));
    expect(labels, containsAll(<String>['b', 'c', 'd', 'e']));
  });

  testWidgets('mouse-kind drag works the same as touch', (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'slider'},
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final PathElement handle = elementById(
      foregroundOf(scene),
      'dataZoom:handle:start',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;

    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(gesture.removePointer);
    await gesture.moveTo(start + const Offset(100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(axisLabels(scene), isNot(contains('a')));
  });

  testWidgets('multi-move drag stays baseline-based', (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'slider'},
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    Rect windowRect() =>
        (elementById(foregroundOf(scene), 'dataZoom:0')! as PathElement)
            .path
            .getBounds();
    Rect trackRect() =>
        (elementById(foregroundOf(scene), 'dataZoom:0:track')! as PathElement)
            .path
            .getBounds();

    final Rect track = trackRect();
    final Offset start =
        (elementById(foregroundOf(scene), 'dataZoom:handle:start')!
                as PathElement)
            .path
            .getBounds()
            .center;

    // Both moves (+50, +100) convert "relative to the press point": total displacement = 100px;
    // accumulating incrementally would give 150px.
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(50, 0));
    await tester.pump();
    await gesture.moveTo(start + const Offset(100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(
        windowRect().left, moreOrLessEquals(track.left + 100, epsilon: 0.01));
    expect(
      windowRect().left,
      isNot(moreOrLessEquals(track.left + 150, epsilon: 0.01)),
    );
  });

  testWidgets('inside pan drag moves the zoom window', (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'start': 20,
          'end': 60,
        },
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    expect(axisLabels(scene), containsAll(<String>['b', 'c']));
    expect(axisLabels(scene), isNot(contains('d')));

    final gesture = await tester.startGesture(const Offset(196, 120));
    await gesture.moveTo(const Offset(96, 120));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // span 40, dragging left 100px (plot 296px) -> the window moves right about 13.5 points.
    final labels = axisLabels(scene);
    expect(labels, contains('d'));
    expect(labels, containsAll(<String>['b', 'c']));
  });

  testWidgets('slider window drag and track click move the window',
      (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'slider',
          'start': 20,
          'end': 60,
        },
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    Rect windowRect() =>
        (elementById(foregroundOf(scene), 'dataZoom:0')! as PathElement)
            .path
            .getBounds();
    Rect trackRect() =>
        (elementById(foregroundOf(scene), 'dataZoom:0:track')! as PathElement)
            .path
            .getBounds();

    final Rect before = windowRect();
    expect(
        before.width, moreOrLessEquals(trackRect().width * 0.4, epsilon: 0.01));

    // Dragging the window translates it as a whole: width unchanged, left edge moves right.
    final gesture = await tester.startGesture(before.center);
    await gesture.moveTo(before.center + const Offset(30, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final Rect dragged = windowRect();
    expect(dragged.left, greaterThan(before.left));
    expect(dragged.width, moreOrLessEquals(before.width, epsilon: 0.01));

    // Tapping the track: the window center moves to the tap, width unchanged.
    final Rect track = trackRect();
    await tester.tapAt(Offset(
      track.left + track.width * 0.85,
      track.center.dy,
    ));
    await tester.pump();

    final Rect clicked = windowRect();
    expect(clicked.left, greaterThan(dragged.left));
    expect(clicked.width, moreOrLessEquals(dragged.width, epsilon: 0.01));
  });

  testWidgets('wheel over the plot zooms an inside dataZoom', (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside'},
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    expect(axisLabels(scene), containsAll(<String>['a', 'b', 'c', 'd', 'e']));

    final mouse = await mouseOutside(tester);
    // Plot center (6.1 default grid: left 15% / right 10% / top 65 / bottom 80).
    const center = Offset(196, 120);
    await mouse.moveTo(center);
    await tester.pump();

    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();

    // Span shrinks to 100/1.1^10 ≈ 38.6%, anchored at 50%: only the middle three categories remain.
    final labels = axisLabels(scene);
    expect(labels, containsAll(<String>['b', 'c', 'd']));
    expect(labels, isNot(contains('a')));
    expect(labels, isNot(contains('e')));
  });

  testWidgets('wheel over the plot zooms a y-value inside dataZoom only',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c', 'd', 'e'],
      },
      'yAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'yAxisIndex': <int>[0]
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[10, 20, 30, 40, 50],
        },
      ],
    }));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    expect(
      xAxisLabels(scene, plotBottom: 160),
      containsAll(<String>['a', 'b', 'c', 'd', 'e']),
    );

    final mouse = await mouseOutside(tester);
    const center = Offset(180, 112);
    await mouse.moveTo(center);
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();

    // The y window shrinks to about 30..69: 0 / 100 disappear, x categories do not change along.
    final yLabels = yAxisLabels(scene, plotBottom: 160);
    expect(yLabels, isNot(contains('0')));
    expect(yLabels, isNot(contains('100')));
    expect(
      xAxisLabels(scene, plotBottom: 160),
      containsAll(<String>['a', 'b', 'c', 'd', 'e']),
    );
  });

  testWidgets('y-only inside drag pans the y window', (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c', 'd', 'e'],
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
          'data': <num>[10, 20, 30, 40, 50],
        },
      ],
    }));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Set<String> beforeY = yAxisLabels(scene, plotBottom: 160);
    final Set<String> beforeX = xAxisLabels(scene, plotBottom: 160);
    expect(beforeY, containsAll(<String>['20', '40', '60']));

    const start = Offset(180, 100);
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(0, 24));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // A non-inverse y axis dragged down: the window moves toward a later (larger) range; x is unchanged.
    expect(yAxisLabels(scene, plotBottom: 160), isNot(beforeY));
    expect(xAxisLabels(scene, plotBottom: 160), beforeX);
  });

  testWidgets('x + y inside dataZooms both react to one wheel event',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'yAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'xAxisIndex': <int>[0]
        },
        <String, dynamic>{
          'type': 'inside',
          'yAxisIndex': <int>[0]
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': const <List<num>>[
            <num>[10, 10],
            <num>[50, 50],
            <num>[90, 90],
          ],
        },
      ],
    }));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    final mouse = await mouseOutside(tester);
    const center = Offset(180, 112);
    await mouse.moveTo(center);
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();

    // ECharts' two insides share one roam controller: one wheel zooms x / y together.
    final xLabels = xAxisLabels(scene, plotBottom: 160);
    final yLabels = yAxisLabels(scene, plotBottom: 160);
    for (final labels in <Set<String>>[xLabels, yLabels]) {
      expect(labels, isNot(contains('0')));
      expect(labels, isNot(contains('100')));
      expect(labels, contains('50'));
    }
  });

  testWidgets('y category inside wheel filters the category window',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r0', 'r1', 'r2', 'r3', 'r4'],
      },
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'yAxisIndex': <int>[0]
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30, 40, 50],
        },
      ],
    }));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    expect(
      yAxisLabels(scene, plotBottom: 160),
      containsAll(<String>['r0', 'r1', 'r2', 'r3', 'r4']),
    );
    final Set<String> beforeX = xAxisLabels(scene, plotBottom: 160);

    final mouse = await mouseOutside(tester);
    const center = Offset(180, 112);
    await mouse.moveTo(center);
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();

    final yLabels = yAxisLabels(scene, plotBottom: 160);
    expect(yLabels, containsAll(<String>['r1', 'r2', 'r3']));
    expect(yLabels, isNot(contains('r0')));
    expect(yLabels, isNot(contains('r4')));
    expect(xAxisLabels(scene, plotBottom: 160), beforeX);
  });

  testWidgets('y category startValue seeds a filtered category window',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'value'},
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r0', 'r1', 'r2', 'r3', 'r4'],
      },
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'yAxisIndex': <int>[0],
          'startValue': 'r1',
          'endValue': 'r3',
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30, 40, 50],
        },
      ],
    }));
    await tester.pump();

    final yLabels = yAxisLabels(sceneOf(tester), plotBottom: 160);
    expect(yLabels, containsAll(<String>['r1', 'r2', 'r3']));
    expect(yLabels, isNot(contains('r0')));
    expect(yLabels, isNot(contains('r4')));
  });

  testWidgets('initial dataZoom start / end from option seed the window',
      (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside', 'start': 50, 'end': 100},
      ],
    )));
    await tester.pump();

    final labels = axisLabels(sceneOf(tester));
    expect(labels, containsAll(<String>['c', 'd', 'e']));
    expect(labels, isNot(contains('a')));
    expect(labels, isNot(contains('b')));
  });

  testWidgets('EX-line-function dataZoom startValue seeds x / y -20..20 window',
      (tester) async {
    final Map<String, dynamic> option = jsonDecode(
      File('example/assets/options/EX-line-function.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    await tester.pumpWidget(host(option, size: const Size(800, 520)));
    await tester.pump();

    final ChartScene scene = sceneOf(tester);
    final labels = axisLabels(scene);
    // x-axis window -20..20 -> ticks include ±10.
    expect(labels, containsAll(<String>['-10', '0', '10']));
    expect(labels, isNot(contains('-200')));
    expect(labels, isNot(contains('200')));
    // y-axis window -20..20 (grid.bottom 50 -> plotBottom 470), no longer the full range
    // -100..100.
    final yLabels = yAxisLabels(scene, plotBottom: 470);
    expect(yLabels, containsAll(<String>['-10', '0', '10']));
    expect(yLabels, isNot(contains('-100')));
    expect(yLabels, isNot(contains('100')));
  });

  testWidgets('option change re-seeds the y dataZoom window', (tester) async {
    Map<String, dynamic> option(num startValue, num endValue) =>
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b', 'c'],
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
              'startValue': startValue,
              'endValue': endValue,
            },
          ],
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <num>[10, 50, 90],
            },
          ],
        };

    await tester.pumpWidget(host(option(20, 40)));
    await tester.pump();
    expect(
      yAxisLabels(sceneOf(tester)),
      containsAll(<String>['20', '30', '40']),
    );

    await tester.pumpWidget(host(option(60, 80)));
    await tester.pump();
    final labels = yAxisLabels(sceneOf(tester));
    expect(labels, containsAll(<String>['60', '70', '80']));
    expect(labels, isNot(contains('20')));
  });

  testWidgets('reversed y dataZoom percent window seeds ascending 40..60',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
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
          'start': 60,
          'end': 40,
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[10, 50, 90],
        },
      ],
    }));
    await tester.pump();

    // ECharts `asc(percentWindow)` / `_normalizeYRange`: reverse writing is a legal
    // input; it is sorted before seeding and must not fall back to 0..100.
    expect(
      yAxisLabels(sceneOf(tester)),
      containsAll(<String>['40', '50', '60']),
    );
  });

  testWidgets('reversed x dataZoom percent window seeds ascending 40..60',
      (tester) async {
    await tester.pumpWidget(host(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'yAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
      },
      'grid': <String, dynamic>{'bottom': 32},
      'dataZoom': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'start': 60,
          'end': 40,
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': const <List<num>>[
            <num>[10, 10],
            <num>[50, 50],
            <num>[90, 90],
          ],
        },
      ],
    }));
    await tester.pump();

    // ECharts `asc(percentWindow)`: reversed x percentages are likewise sorted ascending when the option is seeded,
    // and must not fall back to 0..100 (the lower `zoomedChartModel` passing a reversed x directly
    // is still assert / fall back to full range, see SUPPORT.md).
    expect(
      xAxisLabels(sceneOf(tester)),
      containsAll(<String>['40', '50', '60']),
    );
  });

  testWidgets('same-end start + startValue keeps percent without rangeMode',
      (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'inside',
          'start': 0,
          'end': 100,
          'startValue': 2,
          'endValue': 3,
        },
      ],
    )));
    await tester.pump();

    // ECharts `_updateRangeUse`: both written on the same end with no rangeMode -> percent wins.
    final labels = axisLabels(sceneOf(tester));
    expect(labels, containsAll(<String>['a', 'b', 'c', 'd', 'e']));
  });

  testWidgets('option change re-seeds from the new dataZoom startValue',
      (tester) async {
    Future<void> pumpChart(Object? dataZoom) async {
      await tester.pumpWidget(host(categoryLineOption(dataZoom: dataZoom)));
      await tester.pump();
    }

    await pumpChart(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'inside',
        'startValue': 'b',
        'endValue': 'd',
      },
    ]);
    expect(axisLabels(sceneOf(tester)), containsAll(<String>['b', 'c', 'd']));

    await pumpChart(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'inside',
        'startValue': 'a',
        'endValue': 'b',
      },
    ]);
    final labels = axisLabels(sceneOf(tester));
    expect(labels, containsAll(<String>['a', 'b']));
    expect(labels, isNot(contains('c')));
    expect(labels, isNot(contains('d')));
  });

  testWidgets('initial dataZoom span is widened to the 1% minimum',
      (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'slider',
          'start': 50,
          'end': 50.2,
        },
      ],
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    final Rect track =
        (elementById(foregroundOf(scene), 'dataZoom:0:track')! as PathElement)
            .path
            .getBounds();
    final Rect window =
        (elementById(foregroundOf(scene), 'dataZoom:0')! as PathElement)
            .path
            .getBounds();

    expect(
      window.width,
      moreOrLessEquals(track.width * 0.01, epsilon: 0.01),
    );
  });

  testWidgets('show:false dataZoom still seeds the initial range',
      (tester) async {
    await tester.pumpWidget(host(categoryLineOption(
      dataZoom: <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'slider',
          'show': false,
          'start': 50,
          'end': 60,
        },
      ],
    )));
    await tester.pump();

    // 5 categories, 50..60% -> only the middle c remains; hiding the slider does not affect filtering.
    final labels = axisLabels(sceneOf(tester));
    expect(labels, contains('c'));
    expect(labels, isNot(contains('a')));
    expect(labels, isNot(contains('b')));
    expect(labels, isNot(contains('d')));
    expect(labels, isNot(contains('e')));
  });

  testWidgets('option visualMap.range drives initial outOfRange and handles',
      (tester) async {
    await tester.pumpWidget(host(heatmapOption(range: const <num>[50, 100])));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    final List<Color> colors = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    // 0 is outside the range -> transparent; 50 / 100 still color by the full 0..100 domain
    // (50 -> mid-gray), without re-normalizing the selected range to 0..1.
    expect(colors[0], const Color(0x00000000));
    expect(colors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));
    expect(colors[2], const Color(0xFFFFFFFF));

    final Rect bar = (elementById(
      foregroundOf(scene),
      'visualMap:0',
    )! as PathElement)
        .path
        .getBounds();
    final PathElement minHandle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final PathElement maxHandle = elementById(
      foregroundOf(scene),
      'visualMap:handle:max',
    )! as PathElement;
    // Handle positions follow the option range: min=50 lands at the band midpoint, max=100 hugs the top;
    // not the full domain's ends.
    expect(minHandle.path.getBounds().center.dy, closeTo(bar.center.dy, 1.5));
    expect(maxHandle.path.getBounds().center.dy, closeTo(bar.top, 1.5));
  });

  testWidgets('reversed visualMap.range [80,20] seeds a sorted selection',
      (tester) async {
    await tester.pumpWidget(host(heatmapOption(range: const <num>[80, 20])));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    final Rect bar = (elementById(
      foregroundOf(scene),
      'visualMap:0',
    )! as PathElement)
        .path
        .getBounds();
    final PathElement minHandle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final PathElement maxHandle = elementById(
      foregroundOf(scene),
      'visualMap:handle:max',
    )! as PathElement;
    // ECharts `getSelected` sorts first: 20 below, 80 above; the two ends must not be seeded so that
    // min >= max makes the whole thing fall back to the full domain.
    expect(
      minHandle.path.getBounds().center.dy,
      closeTo(bar.bottom - 0.2 * bar.height, 1.5),
    );
    expect(
      maxHandle.path.getBounds().center.dy,
      closeTo(bar.bottom - 0.8 * bar.height, 1.5),
    );

    final List<Color> colors = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    // 0 / 100 fall outside 20..80 -> transparent; 50 still takes mid-gray by the full 0..100 domain.
    expect(colors[0], const Color(0x00000000));
    expect(colors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));
    expect(colors[2], const Color(0x00000000));
  });

  testWidgets('out-of-range visualMap.range is sorted then clamped',
      (tester) async {
    await tester.pumpWidget(host(heatmapOption(range: const <num>[150, 20])));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    final Rect bar = (elementById(
      foregroundOf(scene),
      'visualMap:0',
    )! as PathElement)
        .path
        .getBounds();
    final PathElement minHandle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final PathElement maxHandle = elementById(
      foregroundOf(scene),
      'visualMap:handle:max',
    )! as PathElement;
    // [150, 20] -> sorted [20, 150] -> clamped into 0..100 = 20..100.
    expect(
      minHandle.path.getBounds().center.dy,
      closeTo(bar.bottom - 0.2 * bar.height, 1.5),
    );
    expect(maxHandle.path.getBounds().center.dy, closeTo(bar.top, 1.5));

    final List<Color> colors = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(colors[0], const Color(0x00000000));
    expect(colors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));
    expect(colors[2], const Color(0xFFFFFFFF));
  });

  testWidgets('dragging the visualMap min handle recolors heatmap cells',
      (tester) async {
    await tester.pumpWidget(host(heatmapOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    final List<Color> before = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(before, hasLength(3));

    final PathElement handle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;

    // The band is 140 high: moving up 70px drags the lower bound from 0 to 50 exactly.
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start - const Offset(0, 70));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final after = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(after, hasLength(3));
    // range 50..100: 0 falls in outOfRange (default transparent); 50 / 100 still color by the full
    // 0..100 domain (50 -> mid-gray), no longer re-normalized by the selected range.
    expect(after[0], const Color(0x00000000));
    expect(after[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));
    expect(after[2], const Color(0xFFFFFFFF));
    expect(after[0], isNot(before[0]));
  });

  testWidgets('dragging the visualMap bar itself drags the nearest handle',
      (tester) async {
    await tester.pumpWidget(host(heatmapOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    final PathElement bar = elementById(
      foregroundOf(scene),
      'visualMap:0',
    )! as PathElement;
    final Offset start = bar.path.getBounds().center;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start - const Offset(0, 35));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final after = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    // The center is equidistant from the top/bottom handles, so it is handled as the min handle; moving up 35px pushes the lower bound to 25.
    // 0 falls outside the range -> transparent; 100 is still the full domain's upper-bound color.
    expect(after[0], const Color(0x00000000));
    expect(after[2], const Color(0xFFFFFFFF));
  });

  testWidgets('dragging one visualMap only changes its own series range',
      (tester) async {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'value'},
      'yAxis': <String, dynamic>{'type': 'value'},
      'visualMap': <Map<String, dynamic>>[
        <String, dynamic>{
          'seriesIndex': 0,
          'dimension': 1,
          'min': 0,
          'max': 100,
          'calculable': true,
          'left': 0,
          'bottom': 0,
          'inRange': <String, dynamic>{
            'color': const <String>['#000000', '#ffffff'],
          },
        },
        <String, dynamic>{
          'seriesIndex': 1,
          'dimension': 1,
          'min': 0,
          'max': 100,
          'left': 'right',
          'top': 0,
          'inRange': <String, dynamic>{
            'color': const <String>['#cf1322', '#cf1322'],
          },
        },
      ],
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'data': const <List<num>>[
            <num>[10, 25],
          ],
        },
        <String, dynamic>{
          'type': 'scatter',
          'data': const <List<num>>[
            <num>[10, 25],
          ],
        },
      ],
    };
    await tester.pumpWidget(host(option));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    Color seriesColor(ChartScene target, int index) {
      final root = elementById(
        target.layerRoot(ChartLayer.series),
        'series-root:$index',
      )!;
      return pathsIn(root).first.fill!.color;
    }

    final Color firstBefore = seriesColor(scene, 0);
    final Color secondBefore = seriesColor(scene, 1);
    final PathElement handle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start - const Offset(0, 70));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // The first map's range narrows -> series 0's 25 falls in outOfRange; series 1 is unchanged.
    expect(seriesColor(scene, 0), isNot(firstBefore));
    expect(seriesColor(scene, 1), secondBefore);

    // The second map's calculable is defaulted: the band hit layer exists, but dragging does not enter drag mode.
    final second = elementById(
      foregroundOf(scene),
      'visualMap:1',
    )! as GroupElement;
    final PathElement secondBar = second.children
        .whereType<PathElement>()
        .firstWhere((PathElement item) => item.id == 'visualMap:1');
    final Color firstAfter = seriesColor(scene, 0);
    final Offset barCenter = secondBar.path.getBounds().center;
    final inert = await tester.startGesture(barCenter);
    await inert.moveTo(
      barCenter + const Offset(0, 40),
    );
    await tester.pump();
    await inert.up();
    await tester.pump();

    expect(seriesColor(scene, 0), firstAfter);
    expect(seriesColor(scene, 1), secondBefore);
  });

  testWidgets('equal-content option keeps zoom and legend state',
      (tester) async {
    Future<void> pumpChart() async {
      await tester.pumpWidget(host(categoryLineOption(
        dataZoom: <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside'},
        ],
        seriesCount: 2,
      )));
      await tester.pump();
    }

    await pumpChart();
    final ChartScene scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    const center = Offset(196, 120);
    await mouse.moveTo(center);
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    final Element legendIcon =
        elementById(foregroundOf(scene), 'legend:1')!.children.first;
    await tester.tapAt(legendIcon.boundingRect.center);
    await tester.pump();

    expect(axisLabels(scene), isNot(contains('a')));
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(1));

    // A new Map instance with exactly equal content: treated as the same chart, state kept.
    await pumpChart();
    expect(axisLabels(scene), isNot(contains('a')));
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(1));
  });

  testWidgets('equal-content option keeps the visualMap range', (tester) async {
    Future<void> pumpChart() async {
      await tester.pumpWidget(host(heatmapOption()));
      await tester.pump();
    }

    await pumpChart();
    final ChartScene scene = sceneOf(tester);
    final PathElement handle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start - const Offset(0, 70));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final List<Color> narrowed = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(narrowed[0], const Color(0x00000000));
    expect(narrowed[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));

    // A new Map instance with exactly equal content: the domain is kept, colors unchanged.
    await pumpChart();
    final List<Color> kept = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(kept, narrowed);
  });

  testWidgets(
      'option change with different content resets zoom and hidden series',
      (tester) async {
    Future<void> pumpChart(List<num> data) async {
      await tester.pumpWidget(host(categoryLineOption(
        dataZoom: <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside'},
        ],
        seriesCount: 2,
        data: data,
      )));
      await tester.pump();
    }

    await pumpChart(const <num>[10, 20, 30, 40, 50]);
    final ChartScene scene = sceneOf(tester);

    // Wheel-zoom first, then click the legend to hide B.
    final mouse = await mouseOutside(tester);
    const center = Offset(196, 120);
    await mouse.moveTo(center);
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    final Element legendIcon =
        elementById(foregroundOf(scene), 'legend:1')!.children.first;
    await tester.tapAt(legendIcon.boundingRect.center);
    await tester.pump();

    expect(axisLabels(scene), isNot(contains('a')));
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(1));

    // Content changed (different series data): zoom / visibility state is fully reset.
    await pumpChart(const <num>[5, 4, 3, 2, 1]);
    expect(
      axisLabels(scene),
      containsAll(<String>['a', 'b', 'c', 'd', 'e']),
    );
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(2));
  });

  testWidgets('option change resets the visualMap range', (tester) async {
    Future<void> pumpChart({bool changed = false}) async {
      await tester.pumpWidget(host(heatmapOption(
        categories: changed
            ? const <String>['a', 'b', 'c', 'd']
            : const <String>['a', 'b', 'c'],
      )));
      await tester.pump();
    }

    await pumpChart();
    final ChartScene scene = sceneOf(tester);
    final List<Color> before = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];

    final PathElement handle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start - const Offset(0, 70));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final List<Color> narrowed = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(narrowed[0], const Color(0x00000000));
    expect(narrowed[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));
    expect(narrowed[0], isNot(before[0]));

    await pumpChart(changed: true);
    final restored = <Color>[
      for (final PathElement cell
          in pathsIn(scene.layerRoot(ChartLayer.series)))
        cell.fill!.color,
    ];
    expect(restored, before);
  });

  testWidgets('option change re-seeds from the new dataZoom start / end',
      (tester) async {
    Future<void> pumpChart(Object? dataZoom) async {
      await tester.pumpWidget(host(categoryLineOption(dataZoom: dataZoom)));
      await tester.pump();
    }

    await pumpChart(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'inside'},
    ]);
    final ChartScene scene = sceneOf(tester);

    // Wheel-zoom first; the new option's start/end must then override it.
    final mouse = await mouseOutside(tester);
    const center = Offset(196, 120);
    await mouse.moveTo(center);
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: center,
        scrollDelta: Offset(0, -1000),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await tester.pump();
    expect(axisLabels(scene), isNot(contains('a')));

    await pumpChart(<Map<String, dynamic>>[
      <String, dynamic>{'type': 'inside', 'start': 50, 'end': 100},
    ]);
    final labels = axisLabels(scene);
    expect(labels, containsAll(<String>['c', 'd', 'e']));
    expect(labels, isNot(contains('a')));
    expect(labels, isNot(contains('b')));
  });

  testWidgets('option change re-seeds the visualMap extent', (tester) async {
    const List<String> categories = <String>['a', 'b', 'c', 'd', 'e'];
    const List<List<num>> data = <List<num>>[
      <num>[0, 0, 0],
      <num>[1, 0, 25],
      <num>[2, 0, 50],
      <num>[3, 0, 75],
      <num>[4, 0, 100],
    ];
    Future<void> pumpChart(num min, num max) async {
      await tester.pumpWidget(host(heatmapOption(
        min: min,
        max: max,
        categories: categories,
        data: data,
      )));
      await tester.pump();
    }

    List<Color> cellColors(ChartScene scene) => <Color>[
          for (final PathElement cell
              in pathsIn(scene.layerRoot(ChartLayer.series)))
            cell.fill!.color,
        ];

    await pumpChart(0, 100);
    final ChartScene scene = sceneOf(tester);
    final PathElement handle = elementById(
      foregroundOf(scene),
      'visualMap:handle:min',
    )! as PathElement;
    final Offset start = handle.path.getBounds().center;
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start - const Offset(0, 70));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // After dragging to 50, 25 falls in outOfRange (default transparent), and 50 is still the full domain's mid-gray.
    expect(cellColors(scene)[1], const Color(0x00000000));

    // The new option's domain is 25..75: 25 is the lower-bound color, 75 the upper-bound color — wrongly resetting it to
    // the constant 0..100 would put both cells on a middle color.
    await pumpChart(25, 75);
    final colors = cellColors(scene);
    expect(colors[0], const Color(0xFF000000));
    expect(colors[1], const Color(0xFF000000));
    expect(colors[2],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5));
    expect(colors[3], const Color(0xFFFFFFFF));
    expect(colors[4], const Color(0xFFFFFFFF));
  });

  testWidgets('scroll legend arrows page with clamping at both ends',
      (tester) async {
    await tester.pumpWidget(host(scrollOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    Element fg() => foregroundOf(scene);

    expect(textsIn(fg()), contains('1/2'));
    expect(elementById(fg(), 'legend:0'), isNotNull);
    expect(elementById(fg(), 'legend:5'), isNull);

    PathElement arrow(String id) => elementById(fg(), id)! as PathElement;
    // Prev on the first page is a no-op: its color is also inactive.
    expect(
      arrow('legend:pagePrev').fill!.color,
      kLegendPageIconInactiveColor,
    );
    await tester.tapAt(arrow('legend:pagePrev').path.getBounds().center);
    await tester.pump();
    expect(textsIn(fg()), contains('1/2'));

    // 32×32 hit area: 11px up-left from the triangle icon's center (already outside the triangle,
    // but still inside the transparent hit area) must also turn the page.
    final nextArrow = arrow('legend:pageNext');
    final nextTapPoint =
        nextArrow.path.getBounds().center + const Offset(-11, -11);
    expect(nextArrow.hitRect, isNotNull);
    expect(nextArrow.hitTest(nextTapPoint), isTrue);
    expect(
      nearestInteractionId(scene.hitTest(nextTapPoint)),
      'legend:pageNext',
    );
    await tester.tapAt(nextTapPoint);
    await tester.pump();
    expect(textsIn(fg()), contains('2/2'));
    expect(elementById(fg(), 'legend:0'), isNull);
    expect(elementById(fg(), 'legend:5'), isNotNull);
    expect(
      (elementById(fg(), 'legend:pageNext')! as PathElement).fill!.color,
      kLegendPageIconInactiveColor,
    );

    // Next on the last page is a no-op.
    await tester.tapAt(
      (elementById(fg(), 'legend:pageNext')! as PathElement)
          .path
          .getBounds()
          .center,
    );
    await tester.pump();
    expect(textsIn(fg()), contains('2/2'));

    await tester.tapAt(
      (elementById(fg(), 'legend:pagePrev')! as PathElement)
          .path
          .getBounds()
          .center,
    );
    await tester.pump();
    expect(textsIn(fg()), contains('1/2'));
  });

  testWidgets('option change resets the scroll legend page', (tester) async {
    Future<void> pumpChart(List<num> data) async {
      await tester.pumpWidget(host(scrollOption(data: data)));
      await tester.pump();
    }

    await pumpChart(const <num>[10, 20, 30]);
    final ChartScene scene = sceneOf(tester);
    await tester.tapAt(
      (elementById(foregroundOf(scene), 'legend:pageNext')! as PathElement)
          .path
          .getBounds()
          .center,
    );
    await tester.pump();
    expect(textsIn(foregroundOf(scene)), contains('2/2'));

    // A new option with different content: back to page 1.
    await pumpChart(const <num>[30, 20, 10]);
    expect(textsIn(foregroundOf(scene)), contains('1/2'));
  });

  testWidgets('tooltip overlay does not block arrow taps; arrow tap clears it',
      (tester) async {
    await tester.pumpWidget(host(scrollOption(withTooltip: true)));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);

    // Show a tooltip on a data item first; the overlay sits above components but does not join hit testing.
    final PathElement line =
        elementById(scene.layerRoot(ChartLayer.series), 'series:0:item:1')!
            as PathElement;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(line.path.getBounds().center);
    await tester.pump();
    expect(textsIn(overlayOf(scene)), isNotEmpty);

    await tester.tapAt(
      (elementById(foregroundOf(scene), 'legend:pageNext')! as PathElement)
          .path
          .getBounds()
          .center,
    );
    await tester.pump();
    expect(textsIn(foregroundOf(scene)), contains('2/2'));
    // Clicking the arrow also clears the tooltip from before the press.
    expect(textsIn(overlayOf(scene)), isEmpty);
  });

  testWidgets('pageButtonPosition start keeps arrows tappable', (tester) async {
    await tester.pumpWidget(host(scrollOption(
      legend: <String, dynamic>{'pageButtonPosition': 'start'},
    )));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    Element fg() => foregroundOf(scene);

    final prev = elementById(fg(), 'legend:pagePrev')! as PathElement;
    final next = elementById(fg(), 'legend:pageNext')! as PathElement;
    expect(prev.path.getBounds().left, lessThan(next.path.getBounds().left));
    expect(
      elementById(fg(), 'legend:0')!.children.first.boundingRect.left,
      greaterThan(next.path.getBounds().right),
    );

    await tester.tapAt(next.path.getBounds().center);
    await tester.pump();
    expect(textsIn(fg()), contains('2/2'));
  });

  testWidgets('tapping the page text does not change page or series',
      (tester) async {
    await tester.pumpWidget(host(scrollOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    Element fg() => foregroundOf(scene);

    final pageText = textElementWith(fg(), '1/2')!;
    expect(pageText.hitTestEnabled, isFalse);
    await tester.tapAt(
      tester.getTopLeft(find.byType(EChartsChart)) +
          pageText.boundingRect.center,
    );
    await tester.pump();

    expect(textsIn(fg()), contains('1/2'));
    expect(elementById(fg(), 'legend:0'), isNotNull);
    expect(scene.layerRoot(ChartLayer.series)!.children, hasLength(10));
  });

  testWidgets('resize then prev uses the clamped page in one tap',
      (tester) async {
    Future<void> pumpChart(Size size) async {
      await tester.pumpWidget(host(scrollOption(), size: size));
      await tester.pump();
    }

    // 200px wide: 5 pages (2 / 2 / 2 / 2 / 2).
    await pumpChart(const Size(200, 240));
    final ChartScene scene = sceneOf(tester);
    Element fg() => foregroundOf(scene);
    expect(textsIn(fg()), contains('1/5'));
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(
        (elementById(fg(), 'legend:pageNext')! as PathElement)
            .path
            .getBounds()
            .center,
      );
      await tester.pump();
    }
    expect(textsIn(fg()), contains('5/5'));

    // Enlarged to 480px: page count drops to 2, the current page clamps to 2/2, and the persistent state syncs.
    await pumpChart(const Size(480, 240));
    expect(textsIn(fg()), contains('2/2'));

    // Shrunk back to 200px: page count returns to 5, and the persistent state must stay at 2/5.
    // If _layout did not write the clamped pageIndex back to state, this would wrongly show 5/5.
    await pumpChart(const Size(200, 240));
    expect(textsIn(fg()), contains('2/5'));

    // One prev returns to 1/5 directly, instead of first consuming a stale page.
    await tester.tapAt(
      (elementById(fg(), 'legend:pagePrev')! as PathElement)
          .path
          .getBounds()
          .center,
    );
    await tester.pump();
    expect(textsIn(fg()), contains('1/5'));
  });

  testWidgets('hidden series on a scroll page stays a hittable legend item',
      (tester) async {
    await tester.pumpWidget(host(scrollOption()));
    await tester.pump();
    final ChartScene scene = sceneOf(tester);
    Element fg() => foregroundOf(scene);
    await tester.tapAt(
      (elementById(fg(), 'legend:pageNext')! as PathElement)
          .path
          .getBounds()
          .center,
    );
    await tester.pump();

    // Hiding the current page's first item: the hidden item stays on the current page (restorable via #CCCCCC), page number unchanged.
    final Element item = elementById(fg(), 'legend:5')!;
    await tester.tapAt(item.children.first.boundingRect.center);
    await tester.pump();
    expect(textsIn(fg()), contains('2/2'));
    final hidden = elementById(fg(), 'legend:5')!;
    expect(
      pathsIn(hidden).first.fill?.color ?? pathsIn(hidden).first.stroke?.color,
      const Color(0xFFCCCCCC),
    );

    // Clicking again restores it.
    await tester.tapAt(hidden.children.first.boundingRect.center);
    await tester.pump();
    expect(
      pathsIn(elementById(fg(), 'legend:5')!).first.stroke?.color,
      ThemeModel.light.colorPalette[5],
    );
  });
}
