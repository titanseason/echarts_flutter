import 'dart:ui' show Offset, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/interaction/interaction_overlay.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP6-A1 interaction contract: item uses the series' own coord, and axis tooltip uses the coord the pointer hits
/// and only includes series bound to that coord.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) => ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        grid: option['grid'],
        optionOverrides: option,
      );

  ({ChartBuilder builder, ChartScene scene}) buildChart(
    Map<String, dynamic> option,
  ) {
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    return (builder: builder, scene: scene);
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

  Element? elementById(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = elementById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  Map<String, dynamic> multiXOption({required String trigger}) =>
      <String, dynamic>{
        'xAxis': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b', 'c'],
          },
          <String, dynamic>{
            'type': 'category',
            'data': <String>['A', 'B', 'C'],
          },
        ],
        'yAxis': <String, dynamic>{'type': 'value'},
        'tooltip': <String, dynamic>{'trigger': trigger},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'bottom',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'top',
            'xAxisIndex': 1,
            'data': <num>[10, 20, 30],
          },
        ],
      };

  group('item tooltip', () {
    test('uses the series coord for category labels', () {
      final option = multiXOption(trigger: 'item');
      final chart = buildChart(option);
      final model = chart.builder.interaction!;
      final point = model.itemAt(1, 1)!;

      final content = buildItemTooltip(
        model: model,
        point: point,
        option: option,
      )!;
      expect(content.title, 'top');
      expect(content.rows.single.name, 'B');
      expect(content.rows.single.value, '20');
    });

    test('overlay anchors a right-axis item on its own point', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value'},
          <String, dynamic>{'type': 'value', 'position': 'right'},
        ],
        'tooltip': <String, dynamic>{'trigger': 'item'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'L',
            'data': <num>[1, 2, 3]
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'R',
            'yAxisIndex': 1,
            'data': <num>[100, 200, 300],
          },
        ],
      };
      final chart = buildChart(option);
      final point = chart.builder.interaction!.itemAt(1, 2)!;
      InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      ).update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: seriesItemId(1, 2),
      );

      final texts = textsIn(chart.builder.overlay);
      expect(texts, containsAll(<String>['R', 'c: 300']));
      expect(texts, isNot(contains('c: 3')));
    });
  });

  group('axis tooltip', () {
    test('only includes series bound to the hovered right-side coord', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value'},
          <String, dynamic>{'type': 'value', 'position': 'right'},
        ],
        'tooltip': <String, dynamic>{'trigger': 'axis'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'L',
            'data': <num>[1, 2, 3]
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'R',
            'yAxisIndex': 1,
            'data': <num>[100, 200, 300],
          },
        ],
      };
      final chart = buildChart(option);
      final plot = chart.builder.plotRect;
      InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      ).update(
        builder: chart.builder,
        position: Offset(plot.right - 2, plot.center.dy),
        interactionId: null,
      );

      final texts = textsIn(chart.builder.overlay);
      expect(texts, contains('R: 300'));
      expect(texts, isNot(contains('L: 3')));
      expect(elementById(chart.builder.overlay, 'axisPointer'), isNotNull);
    });

    test('top x axis snaps with its own categories and only its series', () {
      final option = multiXOption(trigger: 'axis');
      final chart = buildChart(option);
      final top = chart.builder.cartesianFor(1)!;
      final plot = chart.builder.plotRect;

      InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      ).update(
        builder: chart.builder,
        position: Offset(top.xToPixel(1), plot.top + 2),
        interactionId: null,
      );

      final texts = textsIn(chart.builder.overlay);
      expect(texts, containsAll(<String>['B', 'top: 20']));
      expect(texts, isNot(contains('bottom: 2')));

      final label = elementById(chart.builder.overlay, 'axisPointer-label')!;
      expect(
        label.children.whereType<TextElement>().first.offset.dy,
        lessThan(plot.top),
        reason: 'the top x axis axisPointer label should sit above the plot area',
      );
    });

    test('bottom x axis still uses the primary coord', () {
      final option = multiXOption(trigger: 'axis');
      final chart = buildChart(option);
      final bottom = chart.builder.cartesianFor(0)!;
      final plot = chart.builder.plotRect;

      InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      ).update(
        builder: chart.builder,
        position: Offset(bottom.xToPixel(1), plot.bottom - 2),
        interactionId: null,
      );

      final texts = textsIn(chart.builder.overlay);
      expect(texts, containsAll(<String>['b', 'bottom: 2']));
      expect(texts, isNot(contains('top: 20')));
    });

    test('value-axis tooltip only returns points from the selected coord', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
          <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        ],
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
          <String, dynamic>{
            'type': 'value',
            'min': 0,
            'max': 100,
            'position': 'right',
          },
        ],
        'tooltip': <String, dynamic>{'trigger': 'axis'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'L',
            'data': <Object?>[
              <num>[30, 20],
            ],
          },
          <String, dynamic>{
            'type': 'scatter',
            'name': 'R',
            'yAxisIndex': 1,
            'data': <Object?>[
              <num>[95, 80],
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final plot = chart.builder.plotRect;
      InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      ).update(
        builder: chart.builder,
        position: Offset(plot.right - 10, plot.center.dy),
        interactionId: null,
      );

      final texts = textsIn(chart.builder.overlay);
      expect(texts, contains('R: 80'));
      expect(texts, isNot(contains('L: 20')));
      expect(elementById(chart.builder.overlay, 'axisPointer-line'), isNotNull);
    });
  });

  test('pointsNearX can be scoped to one coord', () {
    final option = multiXOption(trigger: 'axis');
    final chart = buildChart(option);
    final model = chart.builder.interaction!;
    final top = chart.builder.cartesianFor(1)!;

    final points = model.pointsNearX(
      top.xToPixel(1),
      tolerance: 1000,
      coord: top,
    );
    expect(points, hasLength(1));
    expect(points.single.seriesIndex, 1);
    expect(
      model.pointsNearX(top.xToPixel(1), tolerance: 1000),
      hasLength(2),
    );
  });
}
