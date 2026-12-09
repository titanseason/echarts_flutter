import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/visual_map.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Continuous visualMap series consumption + capability gates.
///
/// Expected values come from ECharts 6.1 SSR probes (`.refs/echarts`):
/// - gauge pointer = visualMap color (overriding itemStyle); an explicit `progress.itemStyle.color`
///   value overrides the visualMap;
/// - funnel layer fill = visualMap color (overriding itemStyle);
/// - boxplot `visualDrawType: 'stroke'`: stroke = visualMap color, fill stays white;
/// - candlestick: fill = visualMap color, rise/fall border colors unchanged (`borderColor` /
///   `borderColor0` remain itemStyle / the default red-green).
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
      interaction: interaction,
    );
  }

  ChartScene build(ChartBuilder builder, {Size size = const Size(600, 400)}) {
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return scene;
  }

  Element? byId(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = byId(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<Element> allById(Element? root, String id) {
    final result = <Element>[];
    void visit(Element node) {
      if (node.id == id) result.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return result;
  }

  Map<String, dynamic> continuous({
    int? seriesIndex,
    num min = 0,
    num max = 100,
    List<num>? range,
    bool calculable = false,
  }) =>
      <String, dynamic>{
        'type': 'continuous',
        'show': true,
        'min': min,
        'max': max,
        'calculable': calculable,
        if (range != null) 'range': range,
        if (seriesIndex != null) 'seriesIndex': seriesIndex,
        'inRange': <String, dynamic>{
          'color': const <String>['#0000ff', '#ff0000'],
        },
      };

  Color blueToRed(double t) =>
      Color.lerp(const Color(0xFF0000FF), const Color(0xFFFF0000), t)!;

  group('VisualMapCapabilities', () {
    test('registers the implemented channels truthfully', () {
      expect(
        VisualMapCapabilities.of('bar').continuousColor,
        isTrue,
      );
      // bar piecewise colors are not implemented (bar_series.dart debugWarns).
      expect(VisualMapCapabilities.of('bar').piecewiseColor, isFalse);
      expect(VisualMapCapabilities.of('heatmap').piecewiseColor, isTrue);
      expect(VisualMapCapabilities.of('heatmap').opacity, isTrue);
      expect(VisualMapCapabilities.of('line').piecewiseColor, isTrue);
      expect(VisualMapCapabilities.of('line').continuousColor, isTrue);
      expect(VisualMapCapabilities.of('scatter').symbolSize, isTrue);
      expect(VisualMapCapabilities.of('radar').continuousColor, isTrue);
      expect(VisualMapCapabilities.of('parallel').continuousColor, isTrue);
      // pie piecewise colors are likewise not implemented.
      expect(VisualMapCapabilities.of('pie').piecewiseColor, isFalse);
      expect(VisualMapCapabilities.of('pie').continuousColor, isFalse);
      for (final String type in <String>[
        'gauge',
        'funnel',
        'boxplot',
        'candlestick',
      ]) {
        expect(
          VisualMapCapabilities.of(type).continuousColor,
          isTrue,
          reason: type,
        );
      }
      expect(VisualMapCapabilities.of('chord').continuousColor, isFalse);
    });

    test('channel inference covers color / opacity / symbolSize / lightness',
        () {
      expect(
        visualMapChannels(<String, dynamic>{'min': 0, 'max': 1}),
        <VisualMapChannel>{VisualMapChannel.continuousColor},
      );
      expect(
        visualMapChannels(<String, dynamic>{
          'inRange': <String, dynamic>{
            'symbolSize': <int>[1, 2]
          },
        }),
        <VisualMapChannel>{VisualMapChannel.symbolSize},
      );
      expect(
        visualMapChannels(<String, dynamic>{
          'type': 'piecewise',
          'pieces': <Object?>[],
        }),
        <VisualMapChannel>{VisualMapChannel.piecewiseColor},
      );
    });
  });

  group('range / outOfRange semantics', () {
    test('outOfRange defaults to transparent + opacity 0', () {
      final map = VisualMap.fromOption(<String, dynamic>{
        'min': 0,
        'max': 100,
        'range': const <num>[40, 60],
        'inRange': <String, dynamic>{
          'color': const <String>['#000000', '#ffffff'],
        },
      })!;
      expect(map.range, (min: 40, max: 60));

      final outside = map.visualColorAt(10);
      expect(outside.outOfRange, isTrue);
      expect(outside.color, const Color(0x00000000));
      expect(outside.opacity, 0);

      final inside = map.visualColorAt(50);
      expect(inside.outOfRange, isFalse);
      expect(
        inside.color,
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5),
      );
      expect(inside.opacity, isNull);
    });

    test('explicit outOfRange color / opacity are honoured', () {
      final map = VisualMap.fromOption(<String, dynamic>{
        'min': 0,
        'max': 100,
        'range': const <num>[40, 60],
        'inRange': <String, dynamic>{
          'color': const <String>['#000000', '#ffffff'],
          'opacity': 0.5,
        },
        'outOfRange': <String, dynamic>{
          'color': '#00ff00',
          'opacity': 0.25,
        },
      })!;

      final outside = map.visualColorAt(10);
      expect(outside.outOfRange, isTrue);
      expect(outside.color, const Color(0xFF00FF00));
      expect(outside.opacity, 0.25);

      final inside = map.visualColorAt(50);
      expect(inside.outOfRange, isFalse);
      expect(inside.opacity, 0.5);
    });

    test('auto range treats values beyond min/max as inRange (clamped)', () {
      final map = VisualMap.fromOption(<String, dynamic>{
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': const <String>['#000000', '#ffffff'],
        },
      })!;
      expect(map.range, isNull);
      expect(map.stateAt(-5), VisualMapState.inRange);
      expect(map.colorAt(-5), const Color(0xFF000000));
      expect(map.stateAt(200), VisualMapState.inRange);
      expect(map.colorAt(200), const Color(0xFFFFFFFF));
    });
  });

  group('controller gate', () {
    test('continuous gauge draws the controller', () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 25, 'name': 'a'},
            ],
          },
        ],
      };
      final builder = builderFor(option);
      build(builder);
      expect(builder.visualMapLayout, isNotNull);
    });

    test('continuous pie has no consumer and no controller', () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 25, 'name': 'a'},
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = build(builder);
      expect(builder.visualMapLayout, isNull);
      final foreground =
          scene.layerRoot(ChartLayer.foreground)! as GroupElement;
      expect(byId(foreground, 'visualMap'), isNull);
    });

    test('continuous line draws the controller; piecewise line is supported',
        () {
      Map<String, dynamic> chart(Map<String, dynamic> visualMap) =>
          <String, dynamic>{
            'visualMap': visualMap,
            'xAxis': <String, dynamic>{'type': 'category'},
            'yAxis': <String, dynamic>{'type': 'value'},
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'line',
                'data': const <num>[1, 2, 3],
              },
            ],
          };

      final continuousBuilder = builderFor(chart(continuous()));
      build(continuousBuilder);
      // Cartesian line already consumes continuous visualMap (gradient along y), and the controller draws normally.
      expect(continuousBuilder.visualMapLayout, isNotNull);

      final piecewiseBuilder = builderFor(chart(<String, dynamic>{
        'type': 'piecewise',
        'pieces': const <Object?>[
          <String, dynamic>{'lte': 1, 'color': 'green'},
          <String, dynamic>{'gt': 1, 'color': 'red'},
        ],
      }));
      build(piecewiseBuilder);
      expect(piecewiseBuilder.piecewiseVisualMapLayout, isNotNull);
    });

    test('polar line skips the continuous controller (no consumer)', () {
      final builder = builderFor(<String, dynamic>{
        'visualMap': continuous(),
        'polar': <String, dynamic>{'radius': '60%'},
        'angleAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 10},
        'radiusAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 10},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[1, 2],
              <num>[3, 4],
            ],
          },
        ],
      });
      build(builder);
      // The renderer explicitly skips polar continuous mapping (debug log), and the controller does not draw either.
      expect(builder.visualMapLayout, isNull);
    });

    test('piecewise bar stays a gap (no phantom legend)', () {
      final builder = builderFor(<String, dynamic>{
        'visualMap': <String, dynamic>{
          'type': 'piecewise',
          'pieces': const <Object?>[
            <String, dynamic>{'lte': 1, 'color': 'green'},
            <String, dynamic>{'gt': 1, 'color': 'red'},
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': const <num>[1, 2],
          },
        ],
      });
      final scene = build(builder);
      expect(builder.piecewiseVisualMapLayout, isNull);
      final foreground =
          scene.layerRoot(ChartLayer.foreground)! as GroupElement;
      expect(byId(foreground, 'visualMap'), isNull);
    });
  });

  group('continuous color consumers', () {
    test('gauge pointer and progress follow visualMap; itemStyle is overridden',
        () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'itemStyle': <String, dynamic>{'color': '#111111'},
            'progress': <String, dynamic>{'show': true},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 25, 'name': 'a'},
              <String, dynamic>{'value': 75, 'name': 'b'},
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final pointer0 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as GroupElement;
      final pointer1 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as GroupElement;
      final fill0 = (pointer0.children.first as PathElement).fill!.color;
      final fill1 = (pointer1.children.first as PathElement).fill!.color;
      expect((fill0.red - blueToRed(0.25).red).abs(), lessThanOrEqualTo(1));
      expect((fill0.blue - blueToRed(0.25).blue).abs(), lessThanOrEqualTo(1));
      expect((fill1.red - blueToRed(0.75).red).abs(), lessThanOrEqualTo(1));
      expect(fill0, isNot(const Color(0xFF111111)));

      // progress defaults to the same visualMap color.
      final progressPaths = allById(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      ).whereType<PathElement>().toList();
      expect(
        progressPaths.any((path) =>
            path.fill != null &&
            (path.fill!.color.red - blueToRed(0.75).red).abs() <= 1),
        isTrue,
      );
    });

    test('gauge progress.itemStyle.color overrides visualMap', () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'progress': <String, dynamic>{
              'show': true,
              'itemStyle': <String, dynamic>{'color': '#00ff00'},
            },
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 25, 'name': 'a'},
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final paths = allById(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      ).whereType<PathElement>();
      expect(paths.any((path) => path.fill?.color == const Color(0xFF00FF00)),
          isTrue);
    });

    test('gauge outOfRange defaults to transparent', () {
      final option = <String, dynamic>{
        'visualMap': continuous(range: const <num>[0, 40]),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 75, 'name': 'b'},
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final pointer = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as GroupElement;
      final path = pointer.children.first as PathElement;
      expect(path.fill!.color.alpha, 0);
      expect(path.opacity, 0);
    });

    test('funnel layers follow visualMap and override itemStyle', () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'funnel',
            'itemStyle': <String, dynamic>{'color': '#111111'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 25, 'name': 'a'},
              <String, dynamic>{'value': 75, 'name': 'b'},
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final item0 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as PathElement;
      final item1 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect((item0.fill!.color.red - blueToRed(0.25).red).abs(),
          lessThanOrEqualTo(1));
      expect((item1.fill!.color.red - blueToRed(0.75).red).abs(),
          lessThanOrEqualTo(1));
    });

    test('boxplot stroke follows visualMap; fill stays white', () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'boxplot',
            'itemStyle': <String, dynamic>{
              'color': '#ffffff',
              'borderColor': '#111111',
            },
            'data': const <List<num>>[
              <num>[10, 20, 25, 30, 40],
              <num>[50, 60, 75, 80, 90],
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final box0 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as GroupElement;
      final box1 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as GroupElement;
      final body0 = box0.children[1] as PathElement;
      final body1 = box1.children[1] as PathElement;
      expect(body0.fill!.color, const Color(0xFFFFFFFF));
      expect((body0.stroke!.color.red - blueToRed(0.4).red).abs(),
          lessThanOrEqualTo(1));
      expect((body1.stroke!.color.red - blueToRed(0.9).red).abs(),
          lessThanOrEqualTo(1));
    });

    test('candlestick fill follows visualMap but keeps rise/fall borders', () {
      final option = <String, dynamic>{
        'visualMap': continuous(),
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'candlestick',
            'data': const <List<num>>[
              <num>[10, 20, 5, 25],
              <num>[20, 10, 5, 90],
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final candle0 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as GroupElement;
      final candle1 = byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as GroupElement;
      final body0 = candle0.children[1] as PathElement;
      final body1 = candle1.children[1] as PathElement;
      // Default dimension = the last component (highest): 25 / 90.
      expect((body0.fill!.color.red - blueToRed(0.25).red).abs(),
          lessThanOrEqualTo(1));
      expect((body1.fill!.color.red - blueToRed(0.9).red).abs(),
          lessThanOrEqualTo(1));
      // Rise/fall border colors are not rewritten by visualMap.
      expect(body0.stroke!.color, const Color(0xFFEB5454));
      expect(body1.stroke!.color, const Color(0xFF47B262));
    });

    test('candlestick outOfRange is fully invisible', () {
      final option = <String, dynamic>{
        'visualMap': continuous(range: const <num>[0, 40]),
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'candlestick',
            'data': const <List<num>>[
              <num>[10, 20, 5, 25],
              <num>[20, 10, 5, 90],
            ],
          },
        ],
      };
      final scene = build(builderFor(option));
      final body = (byId(
        scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as GroupElement)
          .children[1] as PathElement;
      expect(body.fill!.color.alpha, 0);
      expect(body.opacity, 0);
    });
  });
}
