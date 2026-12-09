import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// `EChartsChart` hover emphasis wiring contract (SP5 Task 3–7).
///
/// **Invariants**
/// - A target change only rebuilds the series layer; background / components / overlay do not move;
/// - Pointer movement within the same target does not rebuild series;
/// - Blank plot area / leaving the chart restores the normal state;
/// - tooltip and emphasis coexist: a series rebuild does not clear the tooltip in the overlay;
/// - focus / blur and animation switches connect to real primitives.
void main() {
  const Size chartSize = Size(360, 240);

  Widget host(
    Map<String, dynamic> option, {
    Size size = chartSize,
    ThemeModel theme = ThemeModel.light,
  }) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: EChartsChart(option: option, theme: theme),
        ),
      ),
    );
  }

  ChartScene sceneOf(WidgetTester tester) =>
      tester.widget<ChartView>(find.byType(ChartView)).scene;

  Element? byId(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = byId(child, id);
      if (found != null) return found;
    }
    return null;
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

  TextElement? textElementIn(Element? root, String text) {
    if (root == null) return null;
    if (root is TextElement && root.spec.text == text) return root;
    for (final child in root.children) {
      final found = textElementIn(child, text);
      if (found != null) return found;
    }
    return null;
  }

  Map<String, dynamic> barOption({
    bool tooltip = true,
    int seriesCount = 1,
    Map<String, dynamic>? emphasis,
    Map<String, dynamic>? optionExtra,
    Map<String, dynamic>? label,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['Mon', 'Tue', 'Wed'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      if (tooltip) 'tooltip': <String, dynamic>{},
      ...?optionExtra,
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < seriesCount; i++)
          <String, dynamic>{
            'type': 'bar',
            'name': i == 0 ? 'Sales' : 'Profit',
            'data': <num>[10 + i * 10, 20 + i * 10, 30 + i * 10],
            if (emphasis != null) 'emphasis': emphasis,
            if (label != null) 'label': label,
          },
      ],
    };
  }

  Map<String, dynamic> pieOption() => <String, dynamic>{
        'tooltip': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'name': 'Share',
            'radius': <Object>['25%', '50%'],
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'A', 'value': 40},
              <String, dynamic>{'name': 'B', 'value': 60},
            ],
          },
        ],
      };

  Map<String, dynamic> heatmapOption() => <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['r'],
        },
        'visualMap': <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'calculable': true,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <List<num>>[
              <num>[0, 0, 0],
              <num>[1, 0, 100],
            ],
          },
        ],
      };

  Future<TestGesture> mouseOutside(WidgetTester tester) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(600, 600));
    addTearDown(gesture.removePointer);
    await tester.pump();
    return gesture;
  }

  PathElement barOf(ChartScene scene, {int series = 0, int item = 0}) =>
      byId(
        scene.layerRoot(ChartLayer.series),
        'series:$series:item:$item',
      )! as PathElement;

  testWidgets('hover lifts the bar and keeps the tooltip visible',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normalFill = barOf(scene, item: 1).fill!.color;
    final background = scene.layerRoot(ChartLayer.background);
    final seriesRoot = scene.layerRoot(ChartLayer.series);
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();

    // The series layer only swaps content, not the background / foreground roots.
    expect(identical(scene.layerRoot(ChartLayer.background), background), isTrue);
    expect(identical(scene.layerRoot(ChartLayer.series), seriesRoot), isFalse);
    expect(
      identical(
        byId(scene.layerRoot(ChartLayer.foreground), 'interaction-overlay'),
        overlay,
      ),
      isTrue,
    );
    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));
    expect(barOf(scene, item: 1).fill!.color, liftColor(normalFill));
    // Non-target bars are unchanged.
    expect(barOf(scene, item: 0).fill!.color, isNot(liftColor(normalFill)));
  });

  testWidgets('moving inside the same bar does not rebuild the series layer',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    final center = barOf(scene, item: 1).path.getBounds().center;
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    final emphasizedRoot = scene.layerRoot(ChartLayer.series);
    final emphasizedFill = barOf(scene, item: 1).fill!.color;

    // Moving 1px within the same bar: the target is unchanged, so the series root must not change.
    await mouse.moveTo(center + const Offset(1, 0));
    await tester.pump();
    expect(identical(scene.layerRoot(ChartLayer.series), emphasizedRoot), isTrue);
    expect(barOf(scene, item: 1).fill!.color, emphasizedFill);
  });

  testWidgets('leaving the plot restores normal styles', (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normalFill = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, isNot(normalFill));

    // Moving outside the chart: MouseRegion re-emits isExit, restoring the normal state.
    await mouse.moveTo(const Offset(600, 600));
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, normalFill);
  });

  testWidgets('tooltip keeps following the pointer while emphasis stays',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    final center = barOf(scene, item: 1).path.getBounds().center;
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    expect(textsIn(overlay), contains('Tue: 20'));

    // Moving to the adjacent bar: the emphasis target changes (series rebuild) and the tooltip swaps content in sync.
    await mouse.moveTo(barOf(scene, item: 2).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(textsIn(overlay), contains('Wed: 30'));
    expect(barOf(scene, item: 2).fill!.color, liftColor(barOf(scene, item: 0).fill!.color));
  });

  testWidgets('focus series blurs the other series (animated)',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      emphasis: <String, dynamic>{'focus': 'series'},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final firstFill = barOf(scene, series: 0, item: 0).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pump();

    // Default stateAnimation 300ms / cubicOut: the animation is registered.
    expect(scene.animations.activeCount, greaterThan(0));
    await tester.pumpAndSettle();
    expect(
      barOf(scene, series: 1, item: 0).opacity,
      moreOrLessEquals(0.1, epsilon: 1e-9),
    );
    expect(barOf(scene, series: 0, item: 0).opacity, 1.0);
    expect(barOf(scene, series: 0, item: 0).fill!.color, liftColor(firstFill));
  });

  testWidgets('animation:false applies the final opacity immediately',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      emphasis: <String, dynamic>{'focus': 'series'},
      optionExtra: <String, dynamic>{'animation': false},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pump();
    expect(scene.animations.activeCount, 0);
    expect(
      barOf(scene, series: 1, item: 0).opacity,
      moreOrLessEquals(0.1, epsilon: 1e-9),
    );
  });

  testWidgets('emphasis.disabled:true never rebuilds the series layer',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      emphasis: <String, dynamic>{'disabled': true},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final root = scene.layerRoot(ChartLayer.series);
    final background = scene.layerRoot(ChartLayer.background);
    final foreground = scene.layerRoot(ChartLayer.foreground);
    final fill = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    // With emphasis off, back to SP4's "tooltip-only hover" contract: none of the three roots change.
    expect(identical(scene.layerRoot(ChartLayer.series), root), isTrue);
    expect(identical(scene.layerRoot(ChartLayer.background), background), isTrue);
    expect(identical(scene.layerRoot(ChartLayer.foreground), foreground), isTrue);
    expect(barOf(scene, item: 1).fill!.color, fill);
    // The tooltip still appears normally; it just does not rebuild series.
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));
  });

  testWidgets('emphasis works even when the option has no tooltip key',
      (tester) async {
    await tester.pumpWidget(host(barOption(tooltip: false)));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));
    expect(overlay.children, isEmpty);
  });

  testWidgets('axis trigger disables emphasis for the whole batch',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      optionExtra: <String, dynamic>{
        'tooltip': <String, dynamic>{'trigger': 'axis'},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final root = scene.layerRoot(ChartLayer.series);
    final first = barOf(scene, series: 0, item: 0).fill!.color;
    final second = barOf(scene, series: 1, item: 0).fill!.color;
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(identical(scene.layerRoot(ChartLayer.series), root), isTrue);
    expect(barOf(scene, series: 0, item: 0).fill!.color, first);
    expect(barOf(scene, series: 1, item: 0).fill!.color, second);
    expect(textsIn(overlay), isNotEmpty);
  });

  testWidgets('hovering a legend item clears the emphasised series',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      optionExtra: <String, dynamic>{'legend': <String, dynamic>{}},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    final legendIcon = byId(
      scene.layerRoot(ChartLayer.foreground),
      'legend:0',
    )!.children.first;
    await mouse.moveTo(legendIcon.boundingRect.center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, normal);
  });

  testWidgets('touch pointer down clears emphasis', (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    final center = barOf(scene, item: 1).path.getBounds().center;
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    final gesture = await tester.startGesture(center);
    await tester.pump();
    expect(barOf(scene, item: 1).fill!.color, normal);
    await gesture.up();
    await tester.pump();
  });

  testWidgets('mouse button down keeps emphasis (desktop)', (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    final center = barOf(scene, item: 1).path.getBounds().center;
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    final gesture = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));
    await gesture.up();
    await tester.pump();
  });

  testWidgets('hiding the target series clears and keeps other series normal',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      optionExtra: <String, dynamic>{'legend': <String, dynamic>{}},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final otherNormal = barOf(scene, series: 1, item: 0).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pumpAndSettle();

    final legendIcon = byId(
      scene.layerRoot(ChartLayer.foreground),
      'legend:0',
    )!.children.first;
    await tester.tapAt(legendIcon.boundingRect.center);
    await tester.pumpAndSettle();
    expect(barOf(scene, series: 1, item: 0).fill!.color, otherNormal);
    expect(byId(scene.layerRoot(ChartLayer.series), 'series:0:item:0'), isNull);
  });

  testWidgets('tap shows a tooltip but does not keep emphasis (touch deviation)',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    await tester.tapAt(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    expect(textsIn(overlay), contains('Tue: 20'));
    expect(barOf(scene, item: 1).fill!.color, normal);
  });

  testWidgets('option change clears the stale emphasis target',
      (tester) async {
    final firstOption = barOption();
    await tester.pumpWidget(host(firstOption));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    // A content change counts as a new chart definition: emphasis targets must be cleared.
    final next = barOption();
    ((next['series'] as List).first as Map)['data'] = <num>[5, 6, 7];
    await tester.pumpWidget(host(next));
    await tester.pump();
    expect(barOf(scene, item: 1).fill!.color, normal);
  });

  testWidgets('decorative bar backgrounds stay non-hittable',
      (tester) async {
    final option = barOption();
    ((option['series'] as List).first as Map)['showBackground'] = true;
    await tester.pumpWidget(host(option));
    await tester.pump();
    final scene = sceneOf(tester);
    PathElement? background;
    void visit(Element node) {
      if (background == null &&
          node is PathElement &&
          node.id == null &&
          node.fill != null) {
        background = node;
      }
      for (final child in node.children) {
        visit(child);
      }
    }

    visit(scene.layerRoot(ChartLayer.series)!);
    expect(background, isNotNull);
    expect(background!.hitTestEnabled, isFalse);
    final probe = Offset(
      background!.boundingRect.center.dx,
      background!.boundingRect.top + 2,
    );
    // Decorative primitives do not join hit testing / onElementTap even when they geometrically cover the pointer.
    expect(background!.hitTest(probe), isFalse);
  });

  testWidgets('hovering an in-bar label keeps the bar emphasised',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      label: <String, dynamic>{'show': true},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final label = textElementIn(scene.layerRoot(ChartLayer.series), '20');
    expect(label, isNotNull);
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(label!.boundingRect.center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));
  });

  testWidgets('stateAnimation.duration controls the transition length',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      emphasis: <String, dynamic>{'focus': 'series'},
      optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 40},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 80));
    // Override with 40ms: if the default 300ms were wrongly used, the animation would still be running now.
    expect(scene.animations.activeCount, 0);
    expect(
      barOf(scene, series: 1, item: 0).opacity,
      moreOrLessEquals(0.1, epsilon: 1e-9),
    );
  });

  testWidgets('line path hover maps to graphic scope, not symbol scaling',
      (tester) async {
    final option = <String, dynamic>{
      'tooltip': <String, dynamic>{},
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'symbol': 'circle',
          'symbolSize': 10,
          'data': <num>[10, 20, 30],
        },
      ],
    };
    await tester.pumpWidget(host(option));
    await tester.pump();
    final scene = sceneOf(tester);
    final symbolBefore = byId(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    final baseWidth = symbolBefore.path.getBounds().width;
    final line = pathsIn(scene.layerRoot(ChartLayer.series))
        .firstWhere((path) => path.id == 'series:0' && path.stroke != null);
    final point = line.path
        .computeMetrics()
        .first
        .getTangentForOffset(line.path.computeMetrics().first.length * 0.25)!
        .position;

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(point);
    await tester.pumpAndSettle();
    final symbolAfter = byId(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:1',
    )! as PathElement;
    expect(
      symbolAfter.path.getBounds().width,
      moreOrLessEquals(baseWidth, epsilon: 0.01),
    );
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    expect(overlay.children, isNotEmpty);
  });

  testWidgets('bar top label keeps the bar emphasised and shows a tooltip',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      label: <String, dynamic>{'show': true, 'position': 'top'},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final label = textElementIn(scene.layerRoot(ChartLayer.series), '20')!;
    final center = label.boundingRect.center;
    expect(nearestInteractionId(scene.hitTest(center)), 'series:0:item:1');

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    expect(textsIn(overlay), containsAll(<String>['Sales', 'Tue: 20']));
  });

  testWidgets('pie outside label keeps the sector emphasised and shows a tooltip',
      (tester) async {
    await tester.pumpWidget(host(pieOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = (byId(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement)
        .fill!
        .color;
    final label = textElementIn(scene.layerRoot(ChartLayer.series), 'A')!;
    final center = label.boundingRect.center;
    expect(nearestInteractionId(scene.hitTest(center)), 'series:0:item:0');

    final mouse = await mouseOutside(tester);
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    final sector = byId(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement;
    expect(sector.fill!.color, liftColor(normal));
    final overlay = byId(
      scene.layerRoot(ChartLayer.foreground),
      'interaction-overlay',
    )!;
    expect(textsIn(overlay), containsAll(<String>['Share', 'A: 40 (40.00%)']));
  });

  testWidgets('resize cancels the animator and re-hits the last hover point',
      (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    final oldPoint = barOf(scene, item: 1).path.getBounds().center;
    await mouse.moveTo(oldPoint);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    await tester.pumpWidget(host(barOption(), size: const Size(420, 280)));
    await tester.pumpAndSettle();
    final id = nearestInteractionId(scene.hitTest(oldPoint));
    final item = parseSeriesItem(id);
    if (item != null && item.seriesIndex == 0) {
      final target = byId(
        scene.layerRoot(ChartLayer.series),
        'series:${item.seriesIndex}:item:${item.dataIndex}',
      )! as PathElement;
      expect(target.fill!.color, liftColor(normal));
    } else {
      expect(barOf(scene, item: 1).fill!.color, normal);
    }
  });

  testWidgets('resize during animation cancels it and re-hits exactly',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 600},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 0).fill!.color;
    final mouse = await mouseOutside(tester);
    final oldPoint = barOf(scene, item: 0).path.getBounds().center;
    await mouse.moveTo(oldPoint);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 80));
    expect(scene.animations.activeCount, greaterThan(0));

    await tester.pumpWidget(host(
      barOption(optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 600},
      }),
      size: const Size(420, 280),
    ));
    await tester.pumpAndSettle();
    expect(scene.animations.activeCount, 0);

    final expected = nearestInteractionId(scene.hitTest(oldPoint));
    final item = parseSeriesItem(expected);
    if (item != null && item.seriesIndex == 0) {
      final target = byId(
        scene.layerRoot(ChartLayer.series),
        'series:${item.seriesIndex}:item:${item.dataIndex}',
      )! as PathElement;
      expect(target.fill!.color, liftColor(normal));
    } else {
      expect(barOf(scene, item: 0).fill!.color, normal);
    }
  });

  testWidgets('theme change clears the emphasis target', (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    await tester.pumpWidget(host(barOption(), theme: ThemeModel.dark));
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, normal);
  });

  testWidgets('dataZoom drag clears emphasis', (tester) async {
    await tester.pumpWidget(host(barOption(
      optionExtra: <String, dynamic>{
        'dataZoom': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'slider'},
        ],
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 1).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));

    final handle = byId(
      scene.layerRoot(ChartLayer.foreground),
      'dataZoom:handle:start',
    )!;
    final gesture = await tester.startGesture(handle.boundingRect.center);
    await tester.pump();
    expect(barOf(scene, item: 1).fill!.color, normal);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('visualMap drag clears emphasis', (tester) async {
    await tester.pumpWidget(host(heatmapOption()));
    await tester.pump();
    final scene = sceneOf(tester);
    final cell = byId(
      scene.layerRoot(ChartLayer.series),
      'series:0:item:0',
    )! as PathElement;
    final normal = cell.fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(cell.path.getBounds().center);
    await tester.pumpAndSettle();
    expect(
      (byId(scene.layerRoot(ChartLayer.series), 'series:0:item:0')!
              as PathElement)
          .fill!
          .color,
      isNot(normal),
    );

    final handle = byId(
      scene.layerRoot(ChartLayer.foreground),
      'visualMap:handle:min',
    )!;
    final gesture = await tester.startGesture(handle.boundingRect.center);
    await tester.pump();
    expect(
      (byId(scene.layerRoot(ChartLayer.series), 'series:0:item:0')!
              as PathElement)
          .fill!
          .color,
      normal,
    );
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('switching targets mid-animation does not snap the old target',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 600},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 0).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 0).path.getBounds().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 100));
    expect(barOf(scene, item: 0).fill!.color, isNot(normal));

    // Switching to another bar: the old target first fades out from its current progress, not instantly back to the normal color.
    await mouse.moveTo(barOf(scene, item: 1).path.getBounds().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
    expect(barOf(scene, item: 0).fill!.color, isNot(normal));

    await tester.pumpAndSettle();
    expect(barOf(scene, item: 0).fill!.color, normal);
    expect(barOf(scene, item: 1).fill!.color, liftColor(normal));
  });

  testWidgets('exiting mid-entry fades from the actual progress', (tester) async {
    await tester.pumpWidget(host(barOption(
      optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 600},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 0).fill!.color;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, item: 0).path.getBounds().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 100));
    expect(barOf(scene, item: 0).fill!.color, isNot(normal));

    await mouse.moveTo(const Offset(600, 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
    expect(barOf(scene, item: 0).fill!.color, isNot(normal));

    await tester.pumpAndSettle();
    expect(barOf(scene, item: 0).fill!.color, normal);
  });

  testWidgets('reactivating the same target resumes from current progress',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 600},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final normal = barOf(scene, item: 0).fill!.color;
    final mouse = await mouseOutside(tester);
    final center = barOf(scene, item: 0).path.getBounds().center;
    await mouse.moveTo(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 100));
    expect(barOf(scene, item: 0).fill!.color, isNot(normal));

    // Start exiting, then return to the same target: continue from the current progress, not back to the normal color.
    await mouse.moveTo(const Offset(600, 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await mouse.moveTo(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(barOf(scene, item: 0).fill!.color, isNot(normal));
    await tester.pumpAndSettle();
    expect(barOf(scene, item: 0).fill!.color, liftColor(normal));
  });

  testWidgets('animationThreshold:0 disables per-frame animation',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      emphasis: <String, dynamic>{'focus': 'series'},
      optionExtra: <String, dynamic>{'animationThreshold': 0},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pump();
    expect(scene.animations.activeCount, 0);
    expect(
      barOf(scene, series: 1, item: 0).opacity,
      moreOrLessEquals(0.1, epsilon: 1e-9),
    );
  });

  testWidgets('dispose during an emphasis animation is safe', (tester) async {
    await tester.pumpWidget(host(barOption()));
    await tester.pump();
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(sceneOf(tester), item: 1).path.getBounds().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('AnimationDriver.maxAnimatedElements caps emphasis animation',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      emphasis: <String, dynamic>{'focus': 'series'},
      // animationThreshold defaults to 2000, but the driver cap wins: the effective threshold is 0.
      optionExtra: <String, dynamic>{'animationThreshold': 10000},
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    scene.animations.maxAnimatedElements = 0;
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pump();
    expect(scene.animations.activeCount, 0);
    expect(
      barOf(scene, series: 1, item: 0).opacity,
      moreOrLessEquals(0.1, epsilon: 1e-9),
    );
  });

  testWidgets('driver clear mid-animation lands on the terminal frame',
      (tester) async {
    await tester.pumpWidget(host(barOption(
      seriesCount: 2,
      emphasis: <String, dynamic>{'focus': 'series'},
      optionExtra: <String, dynamic>{
        'stateAnimation': <String, dynamic>{'duration': 600},
      },
    )));
    await tester.pump();
    final scene = sceneOf(tester);
    final mouse = await mouseOutside(tester);
    await mouse.moveTo(barOf(scene, series: 0, item: 0).path.getBounds().center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 80));
    expect(scene.animations.activeCount, greaterThan(0));

    // While animating, drive the driver cap to 0: driver.clear() -> onCleared -> final state.
    scene.animations.maxAnimatedElements = 0;
    await tester.pump(const Duration(milliseconds: 16));
    expect(scene.animations.activeCount, 0);
    expect(
      barOf(scene, series: 1, item: 0).opacity,
      moreOrLessEquals(0.1, epsilon: 1e-9),
    );
  });
}
