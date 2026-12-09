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

/// visualMap `seriesTargets` / `unboundedRange` / multi-map channel overlay.
///
/// Reference implementation (local gitignored copy):
/// - `.refs/echarts/src/component/visualMap/VisualMapModel.ts#getDimension`
///   / `#getTargetSeriesIndices` (seriesTargets win; seriesIndex/seriesId ignored)
/// - `.refs/echarts/src/component/visualMap/ContinuousModel.ts#getValueState`
///   (`unboundedRange` defaults to true)
/// - `.refs/echarts/src/component/visualMap/visualEncoding.ts#reset`
///   (`ecModel.eachComponent('visualMap')` applies item by item; later declarations override on the same channel)
void main() {
  Map<String, dynamic> option({
    required Object visualMap,
    required List<Map<String, dynamic>> series,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'yAxis': <String, dynamic>{'type': 'value', 'min': -20, 'max': 100},
      'visualMap': visualMap,
      'series': series,
    };
  }

  Map<String, dynamic> scatterData(List<List<num>> data, {String? id}) =>
      <String, dynamic>{
        'type': 'scatter',
        'symbolSize': 10,
        if (id != null) 'id': id,
        'data': data,
      };

  ({ChartBuilder builder, ChartScene scene}) render(
    Map<String, dynamic> option,
  ) {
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

  Element? item(ChartScene scene, int seriesIndex, int dataIndex) {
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

    return find(root);
  }

  PathElement symbol(ChartScene scene, int seriesIndex, int dataIndex) =>
      item(scene, seriesIndex, dataIndex)! as PathElement;

  Color colorOf(PathElement path) => path.fill!.color;

  void expectNear(Color actual, Color expected, {int tolerance = 1}) {
    expect((actual.red - expected.red).abs(), lessThanOrEqualTo(tolerance));
    expect((actual.green - expected.green).abs(), lessThanOrEqualTo(tolerance));
    expect((actual.blue - expected.blue).abs(), lessThanOrEqualTo(tolerance));
  }

  group('seriesTargets', () {
    test('per-target dimension overrides the top-level dimension', () {
      final opt = option(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'dimension': 2,
          'seriesTargets': <Map<String, dynamic>>[
            <String, dynamic>{'seriesIndex': 0, 'dimension': 1},
            <String, dynamic>{'seriesIndex': 1, 'dimension': 2},
          ],
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
          },
        },
        series: <Map<String, dynamic>>[
          // Dimension 1 (y) = 25 -> 25% gray; dimension 2 = 100 -> white.
          scatterData(<List<num>>[
            <num>[10, 25, 100],
          ]),
          scatterData(<List<num>>[
            <num>[10, 25, 100],
          ]),
        ],
      );
      final result = render(opt);
      final first = symbol(result.scene, 0, 0);
      final second = symbol(result.scene, 1, 0);
      expectNear(colorOf(first), const Color(0xFF404040));
      expectNear(colorOf(second), const Color(0xFFFFFFFF));
      result.scene.dispose();
    });

    test('seriesId target resolves to the declaration index', () {
      final map = <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'dimension': 0,
        'seriesTargets': <Map<String, dynamic>>[
          <String, dynamic>{'seriesId': 'dots', 'dimension': 1},
        ],
        'inRange': <String, dynamic>{
          'color': <String>['#000000', '#ffffff'],
        },
      };
      final series = <Object?>[
        <String, dynamic>{'type': 'scatter'},
        <String, dynamic>{'type': 'scatter', 'id': 'dots'},
      ];
      expect(
        VisualMap.targetSeriesIndexes(map, series: series),
        <int>{1},
      );
      // When seriesTargets exist, top-level seriesId / dimension are ignored.
      final parsed = VisualMap.fromOption(
        map,
        seriesIndex: 1,
        series: series,
      );
      expect(parsed, isNotNull);
      expect(parsed!.dimensionToken, 1);
      expect(
        VisualMap.targetForSeries(map, seriesIndex: 1, series: series),
        same(map['seriesTargets'][0]),
      );
    });

    test('top-level seriesIndex is ignored when seriesTargets exists', () {
      final map = <String, dynamic>{
        'type': 'continuous',
        'seriesIndex': 0,
        'seriesTargets': <Map<String, dynamic>>[
          <String, dynamic>{'seriesIndex': 1, 'dimension': 2},
        ],
      };
      expect(
        VisualMap.targetSeriesIndexes(map),
        <int>{1},
      );
      expect(
        VisualMap.fromOption(map, seriesIndex: 0),
        isNull,
      );
      expect(
        VisualMap.fromOption(map, seriesIndex: 1)?.dimensionToken,
        2,
      );
    });

    test('per-target inRange / min / max override the top-level values', () {
      final map = <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 200,
        'inRange': <String, dynamic>{
          'color': <String>['#000000', '#ffffff'],
          'opacity': 0.5,
        },
        'seriesTargets': <Map<String, dynamic>>[
          <String, dynamic>{
            'seriesIndex': 0,
            'dimension': 1,
            'min': 10,
            'max': 20,
            'inRange': <String, dynamic>{
              'color': <String>['#ff0000', '#00ff00']
            },
          },
        ],
      };
      final parsed = VisualMap.fromOption(map, seriesIndex: 0)!;
      expect(parsed.min, 10);
      expect(parsed.max, 20);
      expect(parsed.inRangeColors, <Color>[
        const Color(0xFFFF0000),
        const Color(0xFF00FF00),
      ]);
      // Shallow merge: when the target only overrides color, the top-level opacity is kept.
      expect(parsed.inRangeOpacity, 0.5);
      expect(parsed.dimensionToken, 1);
    });
  });

  group('unboundedRange', () {
    List<Color> colorsAt({required bool unboundedRange}) {
      final opt = option(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'range': <num>[0, 50],
          'unboundedRange': unboundedRange,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
          },
          'outOfRange': <String, dynamic>{'color': '#00ff00'},
        },
        series: <Map<String, dynamic>>[
          scatterData(<List<num>>[
            <num>[10, -10],
            <num>[20, 25],
            <num>[30, 75],
            <num>[40, 100],
          ]),
        ],
      );
      final result = render(opt);
      final colors = <Color>[
        for (var i = 0; i < 4; i++) colorOf(symbol(result.scene, 0, i)),
      ];
      result.scene.dispose();
      return colors;
    }

    test('default true treats the range endpoint as unbounded', () {
      final colors = colorsAt(unboundedRange: true);
      // -10 is still inRange (lower bound hugs min 0); the color clamps to the low-end black.
      expectNear(colors[0], const Color(0xFF000000));
      expectNear(colors[1], const Color(0xFF3F3F3F));
      // The upper bound 50 does not hug max 100, so 75 / 100 are both outOfRange.
      expectNear(colors[2], const Color(0xFF00FF00));
      expectNear(colors[3], const Color(0xFF00FF00));
    });

    test('false makes out-of-extent values outOfRange', () {
      final colors = colorsAt(unboundedRange: false);
      // -10 < min 0 -> outOfRange; values on the endpoints are still inRange.
      expectNear(colors[0], const Color(0xFF00FF00));
      expectNear(colors[1], const Color(0xFF3F3F3F));
      expectNear(colors[2], const Color(0xFF00FF00));
      expectNear(colors[3], const Color(0xFF00FF00));
    });

    test('endpoint values stay inRange with false', () {
      const parsed = VisualMap(
        min: 0,
        max: 100,
        range: (min: 0, max: 100),
        unboundedRange: false,
      );
      expect(parsed.stateAt(0), VisualMapState.inRange);
      expect(parsed.stateAt(100), VisualMapState.inRange);
      expect(parsed.stateAt(-1), VisualMapState.outOfRange);
      expect(parsed.stateAt(101), VisualMapState.outOfRange);
      expect(parsed.stateAt(0), VisualMapState.inRange);
    });
  });

  group('multiple visualMaps', () {
    test('color from one map + opacity from a later map are merged', () {
      final opt = option(
        visualMap: <Object>[
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#0000ff'],
              'opacity': 0.5,
            },
          },
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{'opacity': 1.0},
          },
        ],
        series: <Map<String, dynamic>>[
          scatterData(<List<num>>[
            <num>[10, 25],
          ]),
        ],
      );
      final result = render(opt);
      final path = symbol(result.scene, 0, 0);
      // The color comes from the first map (25% blue); opacity is overridden to 1.0 by the second.
      expectNear(colorOf(path), const Color(0xFF000040));
      expect(path.opacity, closeTo(0.8, 1e-9));
      result.scene.dispose();
    });

    test('a later color map wins over the earlier one', () {
      final opt = option(
        visualMap: <Object>[
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#0000ff'],
            },
          },
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': <String>['#00ff00', '#ff0000'],
            },
          },
        ],
        series: <Map<String, dynamic>>[
          scatterData(<List<num>>[
            <num>[10, 25],
          ]),
        ],
      );
      final result = render(opt);
      // The second map maps 25% onto the green -> red gradient: g=191, r=64.
      expectNear(colorOf(symbol(result.scene, 0, 0)), const Color(0xFF40BF00));
      result.scene.dispose();
    });

    test('heatmap applies color + opacity from multiple maps', () {
      final opt = <String, dynamic>{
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
        'visualMap': <Object>[
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#0000ff'],
            },
          },
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{'opacity': 0.25},
          },
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': const <List<num>>[
              <num>[0, 0, 25],
            ],
          },
        ],
      };
      final result = render(opt);
      final cell = symbol(result.scene, 0, 0);
      expectNear(colorOf(cell), const Color(0xFF000040));
      expect(cell.opacity, closeTo(0.25, 1e-9));
      result.scene.dispose();
    });

    test('resolver overlays color / opacity / symbolSize / colorLightness', () {
      final optionList = <Object?>[
        <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
            'symbolSize': <num>[10, 20],
          },
        },
        <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'opacity': <num>[0.2, 0.8],
            'colorLightness': <num>[0.3, 0.7],
          },
        },
      ];
      final resolver = VisualMapChannelResolver.forSeries(
        optionList,
        seriesIndex: 0,
      )!;
      final result = resolver.resolve((map) => 50);
      expect(result.color, const Color(0xFF7F7F7F));
      expect(result.opacity, closeTo(0.5, 1e-9));
      expect(result.symbolSize, closeTo(15, 1e-9));
      expect(result.colorLightness, closeTo(0.5, 1e-9));
    });

    test('controller is drawn when only the second map has a consumer', () {
      final opt = option(
        visualMap: <Object>[
          // The first map only applies to the nonexistent series 9: the controller gate must look at the second.
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'seriesIndex': 9,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#ffffff'],
            },
          },
          <String, dynamic>{
            'type': 'continuous',
            'min': 5,
            'max': 15,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#ffffff'],
            },
          },
        ],
        series: <Map<String, dynamic>>[
          scatterData(<List<num>>[
            <num>[10, 25],
          ]),
        ],
      );
      final result = render(opt);
      expect(result.builder.visualMapLayout, isNotNull);
      expect(result.builder.visualMapLayout!.extent.min, 5);
      expect(result.builder.visualMapLayout!.extent.max, 15);
      result.scene.dispose();
    });

    test('multiple maps on one series keep the first controller and warn', () {
      final opt = option(
        visualMap: <Object>[
          <String, dynamic>{
            'type': 'continuous',
            'min': 20,
            'max': 80,
            'inRange': <String, dynamic>{
              'color': <String>['#000000', '#ffffff'],
            },
          },
          <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{'opacity': 0.5},
          },
        ],
        series: <Map<String, dynamic>>[
          scatterData(<List<num>>[
            <num>[10, 25],
          ]),
        ],
      );
      final result = render(opt);
      // The controller still uses a single generic layout: it takes the first map's domain; the second map still joins the channel overlay.
      expect(result.builder.visualMapLayout!.extent.min, 20);
      expect(result.builder.visualMapLayout!.extent.max, 80);
      result.scene.dispose();
    });
  });
}
