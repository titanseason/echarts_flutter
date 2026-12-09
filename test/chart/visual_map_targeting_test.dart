import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/visual_map.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// visualMap target series semantics (ECharts `VisualMapModel#getTargetSeriesIndices`).
///
/// Covers `seriesId` (single / array / no hit), `seriesIndex: 'all'`, array indices,
/// and the controller and heatmap sharing the same parsed result. Assertions go through real ChartBuilder rendering,
/// not an example-layer helper.
void main() {
  const List<Color> ramp = <Color>[Color(0xFF000000), Color(0xFFFFFFFF)];

  Map<String, dynamic> optionWithVisualMap(Map<String, dynamic> visualMap) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r0'],
      },
      'visualMap': visualMap,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'id': 'bars',
          'color': '#ff0000',
          'data': const <List<num>>[
            <num>[0, 0, 0],
            <num>[1, 0, 100],
          ],
        },
        <String, dynamic>{
          'type': 'heatmap',
          'id': 'grid',
          'color': '#00ff00',
          'data': const <List<num>>[
            <num>[0, 0, 0],
            <num>[1, 0, 100],
          ],
        },
      ],
    };
  }

  Map<String, dynamic> visualMap({Object? seriesIndex, Object? seriesId}) {
    return <String, dynamic>{
      'type': 'continuous',
      'min': 0,
      'max': 100,
      if (seriesIndex != null) 'seriesIndex': seriesIndex,
      if (seriesId != null) 'seriesId': seriesId,
      'inRange': <String, dynamic>{'color': ramp},
    };
  }

  PathElement cell(ChartScene scene, int seriesIndex, int dataIndex) {
    final root = scene.layerRoot(ChartLayer.series);
    Element? find(Element? node) {
      if (node == null) return null;
      if (node.id == 'series:$seriesIndex:item:$dataIndex') return node;
      for (final child in node.children) {
        final found = find(child);
        if (found != null) return found;
      }
      return null;
    }

    return find(root)! as PathElement;
  }

  ({ChartBuilder builder, ChartScene scene}) render(
    Map<String, dynamic> visualMap,
  ) {
    final option = optionWithVisualMap(visualMap);
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      optionOverrides: option,
      grid: option['grid'],
    );
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    return (builder: builder, scene: scene);
  }

  group('targetSeriesIndexes', () {
    final series = <Object?>[
      <String, dynamic>{'type': 'bar', 'id': 'bars'},
      <String, dynamic>{'type': 'heatmap'},
      <String, dynamic>{'type': 'scatter', 'id': 'dots'},
    ];

    test('seriesId resolves to declaration indexes', () {
      expect(
        VisualMap.targetSeriesIndexes(
          <String, dynamic>{'seriesId': 'dots'},
          series: series,
        ),
        <int>{2},
      );
      expect(
        VisualMap.targetSeriesIndexes(
          <String, dynamic>{
            'seriesId': const <String>['dots', 'bars']
          },
          series: series,
        ),
        <int>{0, 2},
      );
      expect(
        VisualMap.targetSeriesIndexes(
          <String, dynamic>{'seriesId': 'missing'},
          series: series,
        ),
        isEmpty,
      );
    });

    test("seriesIndex 'all' means every series", () {
      expect(
        VisualMap.targetSeriesIndexes(
          <String, dynamic>{'seriesIndex': 'all'},
          series: series,
        ),
        isNull,
      );
    });

    test('seriesIndex arrays are normalized; seriesIndex wins over seriesId',
        () {
      expect(
        VisualMap.targetSeriesIndexes(
          <String, dynamic>{
            'seriesIndex': const <Object>[0, '2'],
          },
          series: series,
        ),
        <int>{0, 2},
      );
      // ECharts `queryComponents` prefers the index branch; id is ignored.
      expect(
        VisualMap.targetSeriesIndexes(
          <String, dynamic>{'seriesIndex': 1, 'seriesId': 'bars'},
          series: series,
        ),
        <int>{1},
      );
    });
  });

  group('rendering', () {
    final palette = ThemeModel.light.colorPalette;

    test('seriesId colors only the named series', () {
      final result = render(visualMap(seriesId: 'grid'));
      expect(cell(result.scene, 1, 0).fill!.color, ramp.first);
      expect(cell(result.scene, 1, 1).fill!.color, ramp.last);
      // series 0 was not hit and keeps its own explicit color.
      expect(
        cell(result.scene, 0, 0).fill!.color,
        const Color(0xFFFF0000),
      );
      expect(
        cell(result.scene, 0, 1).fill!.color,
        const Color(0xFFFF0000),
      );
    });

    test('seriesId miss colors no series', () {
      final result = render(visualMap(seriesId: 'nope'));
      expect(
        cell(result.scene, 0, 0).fill!.color,
        const Color(0xFFFF0000),
      );
      expect(
        cell(result.scene, 0, 1).fill!.color,
        const Color(0xFFFF0000),
      );
      expect(
        cell(result.scene, 1, 0).fill!.color,
        const Color(0xFF00FF00),
      );
      expect(
        cell(result.scene, 1, 1).fill!.color,
        const Color(0xFF00FF00),
      );
      // No controller is drawn when no series is hit.
      expect(result.builder.visualMapLayout, isNull);
    });

    test("seriesIndex 'all' colors every series", () {
      final result = render(visualMap(seriesIndex: 'all'));
      expect(cell(result.scene, 0, 0).fill!.color, ramp.first);
      expect(cell(result.scene, 0, 1).fill!.color, ramp.last);
      expect(cell(result.scene, 1, 0).fill!.color, ramp.first);
      expect(cell(result.scene, 1, 1).fill!.color, ramp.last);
      expect(result.builder.visualMapLayout, isNotNull);
    });

    test('seriesIndex array colors the listed series only', () {
      final result = render(
        visualMap(seriesIndex: const <Object>[0, 2]),
      );
      expect(cell(result.scene, 0, 0).fill!.color, ramp.first);
      expect(cell(result.scene, 0, 1).fill!.color, ramp.last);
      // 1 is not listed: keeps #00ff00.
      expect(cell(result.scene, 1, 0).fill!.color, const Color(0xFF00FF00));
      expect(cell(result.scene, 1, 1).fill!.color, const Color(0xFF00FF00));
    });

    test('seriesId targeting also drives the controller', () {
      final result = render(visualMap(seriesId: 'grid'));
      final layout = result.builder.visualMapLayout;
      expect(layout, isNotNull);
      expect(layout!.extent, (min: 0, max: 100));
      // The controller and heatmap use the same config; both series are explicitly colored, so the palette does not participate.
      expect(palette, isNotEmpty);
    });
  });
}
