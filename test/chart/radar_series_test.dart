import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:echarts_flutter/echarts_flutter.dart'
    show ChartView, EChartsChart;
import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/coord/radar_coord.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/interaction/legend_component.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/radar_series.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/widgets.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// radar series rendering contract (SP3 Task 10 + 6.1 radar alignment).
///
/// **Invariants**
/// - Indicator count = `radar.indicator.length`; one closed polygon per data item,
///   with the vertex count strictly equal to the indicator count (3 indicators -> 3 vertices);
/// - Vertex pixels come from `RadarCoord` (default `startAngle = 90°`, counterclockwise), with radii scaled by
///   percentages of `min(chartRect.width, chartRect.height) / 2`;
/// - When `areaStyle` exists, fill is drawn; `lineStyle` draws the closed stroke, with one symbol per vertex;
/// - Base map: `splitNumber` defaults to 5 rings (ratios 0.2 / 0.4 / 0.6 / 0.8 / 1.0),
///   `splitArea` is shown by default and fills alternate per ring; spokes and rings are controlled by
///   `axisLine.show` / `splitLine.show` respectively;
/// - Colors: radar data items share the option-level palette (same names reuse); `lineStyle.color`
///   only affects the stroke; visualMap maps by the last indicator by default;
/// - Multiple radars: `radarIndex` picks the component, and one radar's base map is drawn only once.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    Set<int> hiddenSeries = const <int>{},
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
      interaction: ChartInteractionState(hiddenSeries: hiddenSeries),
    );
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  List<PathElement> pathsIn(Element? root) {
    if (root == null) return const <PathElement>[];
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  (GroupElement?, ChartBuilder) buildWith(
    Map<String, dynamic> option,
    Size size, {
    Set<int> hiddenSeries = const <int>{},
  }) {
    final scene = ChartScene();
    final builder = builderFor(option, hiddenSeries: hiddenSeries);
    builder.buildInto(scene, size);
    return (seriesRoot(scene), builder);
  }

  List<PathElement> pathsOf(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
  }) {
    return pathsIn(buildWith(option, size).$1);
  }

  /// Base-map ring color (ECharts `axisSplitLine`).
  final Color ringColor = ThemeModel.light.splitLineColor;

  /// Base-map axis line color (ECharts radar `axisLine` = neutral20).
  final Color spokeColor = ThemeModel.light.radarAxisLineColor;

  List<PathElement> ringsIn(List<PathElement> paths) => paths
      .where((path) =>
          path.stroke != null &&
          path.stroke!.color == ringColor &&
          path.fill == null)
      .toList();

  List<PathElement> spokesIn(List<PathElement> paths) => paths
      .where((path) =>
          path.stroke != null &&
          path.stroke!.color == spokeColor &&
          path.fill == null)
      .toList();

  /// Data polygon stroke (excluding base-map axis lines / rings).
  List<PathElement> dataStrokes(List<PathElement> paths) => paths
      .where((path) =>
          path.stroke != null &&
          path.fill == null &&
          path.stroke!.color != ringColor &&
          path.stroke!.color != spokeColor)
      .toList();

  bool isSplitAreaFill(PathElement path) {
    final color = path.fill?.color;
    if (color == null) return false;
    return ThemeModel.light.radarSplitAreaColors.contains(color);
  }

  List<PathElement> splitAreaFills(List<PathElement> paths) =>
      paths.where(isSplitAreaFill).toList();

  Element? elementById(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = elementById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<TextElement> textsIn(Element? root) {
    if (root == null) return const <TextElement>[];
    final texts = <TextElement>[];
    if (root is TextElement) texts.add(root);
    for (final child in root.children) {
      texts.addAll(textsIn(child));
    }
    return texts;
  }

  List<TextElement> textsOf(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
  }) {
    final scene = ChartScene();
    builderFor(option).buildInto(scene, size);
    return textsIn(seriesRoot(scene));
  }

  /// Whether a path starts at [point] (axis lines start at the center, rings at a vertex).
  bool startsAt(Path path, Offset point) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return false;
    final tangent = metrics.first.getTangentForOffset(0);
    return tangent != null && (tangent.position - point).distance < 1e-6;
  }

  double pathLength(Path path) => path
      .computeMetrics()
      .fold<double>(0, (sum, metric) => sum + metric.length);

  /// Vertex symbol centers: filled with a tiny bounding box (excluding splitArea ring bands).
  List<Offset> vertexCenters(Map<String, dynamic> option) {
    return pathsOf(option)
        .where((path) => path.fill != null && path.path.getBounds().width <= 10)
        .map((path) => path.path.getBounds().center)
        .toList();
  }

  Map<String, dynamic> radarOption({
    List<Map<String, dynamic>>? indicators,
    List<Map<String, dynamic>>? series,
    Map<String, dynamic>? radar,
    Map<String, dynamic>? legend,
  }) {
    return <String, dynamic>{
      'radar': <String, dynamic>{
        'indicator': indicators ??
            <Map<String, dynamic>>[
              <String, dynamic>{'name': 'a', 'max': 100},
              <String, dynamic>{'name': 'b', 'max': 100},
              <String, dynamic>{'name': 'c', 'max': 100},
            ],
        ...?radar,
      },
      if (legend != null) 'legend': legend,
      'series': series ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'radar',
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'value': <num>[100, 100, 100],
                  'name': 'all',
                },
              ],
            },
          ],
    };
  }

  group('vertices', () {
    test('3 indicators produce 3 vertices at 120° apart', () {
      final coord = RadarCoord(
        center: const Offset(200, 150),
        radius: 100,
        indicatorCount: 3,
      );
      final points = RadarSeriesRenderer.vertices(
        coord: coord,
        values: const <num>[100, 100, 100],
        maxes: const <num>[100, 100, 100],
      );
      expect(points, hasLength(3));
      expect(points[0].dx, closeTo(200, 1e-9));
      expect(points[0].dy, closeTo(50, 1e-9));
      final half = 100 * math.cos(math.pi / 6);
      expect(points[1].dx, closeTo(200 - half, 1e-9));
      expect(points[1].dy, closeTo(150 + 50, 1e-9));
      expect(points[2].dx, closeTo(200 + half, 1e-9));
      expect(points[2].dy, closeTo(150 + 50, 1e-9));
    });

    test('values are normalized by each indicator max', () {
      final coord = RadarCoord(
        center: const Offset(0, 0),
        radius: 100,
        indicatorCount: 2,
      );
      final points = RadarSeriesRenderer.vertices(
        coord: coord,
        values: const <num>[50, 25],
        maxes: const <num>[100, 50],
      );
      expect(points[0].dy, closeTo(-50, 1e-9));
      expect(points[1].dy, closeTo(50, 1e-9));
    });
  });

  group('rendering', () {
    test('one polygon per data item with symbols at each vertex', () {
      final paths = pathsOf(radarOption());
      final strokes = dataStrokes(paths);
      final symbolFills = paths
          .where(
              (path) => path.fill != null && path.path.getBounds().width <= 10)
          .toList();
      expect(strokes, hasLength(1));
      expect(symbolFills, hasLength(3));

      final bounds = strokes.single.path.getBounds();
      final half = 75 * math.cos(math.pi / 6);
      expect(bounds.left, closeTo(200 - half, 1e-6));
      expect(bounds.right, closeTo(200 + half, 1e-6));
      expect(bounds.top, closeTo(75, 1e-6));
      expect(bounds.bottom, closeTo(187.5, 1e-6));
    });

    test('areaStyle adds a fill and keeps the line closed', () {
      final paths = pathsOf(radarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'areaStyle': <String, dynamic>{'opacity': 0.5},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[100, 80, 60],
              },
            ],
          },
        ],
      ));
      final areaFills = paths
          .where((path) =>
              path.fill != null &&
              path.path.getBounds().width > 20 &&
              (path.fill!.color.value & 0x00FFFFFF) ==
                  (ThemeModel.light.colorPalette[0].value & 0x00FFFFFF))
          .toList();
      expect(areaFills, hasLength(1));
      expect(dataStrokes(paths), hasLength(1));
      expect(areaFills.single.path.getBounds().isEmpty, isFalse);
    });

    test('two series with different values get different radii', () {
      final paths = pathsOf(radarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'lineStyle': <String, dynamic>{'color': '#5470c6'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[100, 100, 100],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'lineStyle': <String, dynamic>{'color': '#91cc75'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[50, 50, 50],
              },
            ],
          },
        ],
      ));
      final strokes = dataStrokes(paths);
      expect(strokes, hasLength(2));
      final outer = strokes[0].path.getBounds();
      final inner = strokes[1].path.getBounds();
      expect(outer.width, greaterThan(inner.width));
      expect(outer.height, greaterThan(inner.height));
      expect(inner.width, closeTo(outer.width / 2, 1e-6));
    });

    test('missing indicator config yields an empty group', () {
      final scene = ChartScene();
      builderFor(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[1, 2, 3],
              },
            ],
          },
        ],
      }).buildInto(scene, const Size(400, 300));
      expect(pathsIn(seriesRoot(scene)), isEmpty);
    });

    test('clockwise and startAngle are forwarded to RadarCoord', () {
      final coord = RadarCoord(
        center: const Offset(100, 100),
        radius: 50,
        indicatorCount: 4,
        startAngle: 0,
        clockwise: true,
      );
      final points = RadarSeriesRenderer.vertices(
        coord: coord,
        values: const <num>[100, 100, 100, 100],
        maxes: const <num>[100, 100, 100, 100],
      );
      expect(points[0].dx, closeTo(150, 1e-9));
      expect(points[0].dy, closeTo(100, 1e-9));
      expect(points[1].dx, closeTo(100, 1e-9));
      expect(points[1].dy, closeTo(150, 1e-9));
    });

    test('option startAngle reaches the renderer (first vertex)', () {
      final defaults = vertexCenters(radarOption());
      expect(defaults, hasLength(3));
      expect(defaults[0].dx, closeTo(200, 1e-6));
      expect(defaults[0].dy, closeTo(75, 1e-6));

      final atZero = vertexCenters(
        radarOption(radar: <String, dynamic>{'startAngle': 0}),
      );
      expect(atZero[0].dx, closeTo(275, 1e-6));
      expect(atZero[0].dy, closeTo(150, 1e-6));
    });

    test('option clockwise reaches the renderer (sweep direction)', () {
      final half = 75 * math.cos(math.pi / 6);
      final ccw = vertexCenters(
        radarOption(radar: <String, dynamic>{'startAngle': 0}),
      );
      expect(ccw[1].dx, closeTo(200 - 75 / 2, 1e-6));
      expect(ccw[1].dy, closeTo(150 - half, 1e-6));

      final cw = vertexCenters(radarOption(radar: <String, dynamic>{
        'startAngle': 0,
        'clockwise': true,
      }));
      expect(cw[1].dx, closeTo(200 - 75 / 2, 1e-6));
      expect(cw[1].dy, closeTo(150 + half, 1e-6));
    });

    test('default indicator max aligns to splitNumber like ECharts', () {
      final centers = vertexCenters(radarOption(
        indicators: <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a'},
          <String, dynamic>{'name': 'b'},
          <String, dynamic>{'name': 'c'},
        ],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[37, 37, 37],
              },
            ],
          },
        ],
      ));
      expect(centers[0].dx, closeTo(200, 1e-6));
      expect(centers[0].dy, closeTo(150 - 75 * 37 / 50, 1e-6));
    });

    test('auto max uses scaleCalcAlign ticks (37/97/1234)', () {
      for (final entry in <int, int>{37: 50, 97: 100, 1234: 1500}.entries) {
        final value = entry.key;
        final expectedMax = entry.value;
        final centers = vertexCenters(radarOption(
          indicators: <Map<String, dynamic>>[
            <String, dynamic>{'name': 'a'},
            <String, dynamic>{'name': 'b'},
            <String, dynamic>{'name': 'c'},
          ],
          series: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'radar',
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'value': <num>[value, value, value],
                },
              ],
            },
          ],
        ));
        expect(
          centers[0].dy,
          closeTo(150 - 75 * value / expectedMax, 1e-3),
          reason: 'rawMax $value should align to $expectedMax',
        );
      }
    });

    test('auto max respects radar.splitNumber', () {
      final centers = vertexCenters(radarOption(
        radar: <String, dynamic>{'splitNumber': 3},
        indicators: <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a'},
          <String, dynamic>{'name': 'b'},
          <String, dynamic>{'name': 'c'},
        ],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[37, 37, 37],
              },
            ],
          },
        ],
      ));
      // With splitNumber = 3, the interval grows from 10 to 20 and max = 60.
      expect(centers[0].dy, closeTo(150 - 75 * 37 / 60, 1e-6));
    });

    test('auto max starts from an explicit indicator.min', () {
      final centers = vertexCenters(radarOption(
        indicators: <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'min': 40},
          <String, dynamic>{'name': 'b', 'max': 100},
          <String, dynamic>{'name': 'c', 'max': 100},
        ],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[42, 10, 10],
              },
            ],
          },
        ],
      ));
      // ECharts: counting from min=40, interval 0.1 -> 0.2 -> 0.3 -> 0.5,
      // max = 40 + 0.5 * 5 = 42.5.
      expect(centers[0].dy, closeTo(150 - 75 * (42 - 40) / 2.5, 1e-6));
    });

    test('explicit indicator.max still wins over the auto extent', () {
      final centers = vertexCenters(radarOption(
        indicators: <Map<String, dynamic>>[
          <String, dynamic>{'name': 'a', 'max': 40},
          <String, dynamic>{'name': 'b'},
          <String, dynamic>{'name': 'c'},
        ],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[37, 10, 10],
              },
            ],
          },
        ],
      ));
      expect(centers[0].dy, closeTo(150 - 75 * 37 / 40, 1e-6));
    });

    test('skipping invalid items keeps the original color index', () {
      final strokes = dataStrokes(pathsOf(radarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Object?>[
              <String, dynamic>{
                'value': <num>[1, 2],
              },
              <String, dynamic>{
                'value': <num>[100, 100, 100],
                'itemStyle': <String, dynamic>{'color': '#ff0000'},
              },
            ],
          },
        ],
      )));
      expect(strokes, hasLength(1));
      expect(strokes.single.stroke!.color, parseColor('#ff0000'));
    });

    test('palette index is shared data order unless colorBy is series', () {
      List<Color> strokeColors(Map<String, dynamic> series) => <Color>[
            for (final path in dataStrokes(pathsOf(radarOption(
              series: <Map<String, dynamic>>[series],
            ))))
              path.stroke!.color
          ];

      expect(
        strokeColors(<String, dynamic>{
          'type': 'radar',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[100, 100, 100]
            },
            <String, dynamic>{
              'value': <num>[50, 50, 50]
            },
          ],
        }),
        <Color>[
          ThemeModel.light.colorPalette[0],
          ThemeModel.light.colorPalette[1],
        ],
      );

      expect(
        strokeColors(<String, dynamic>{
          'type': 'radar',
          'colorBy': 'series',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': <num>[100, 100, 100]
            },
            <String, dynamic>{
              'value': <num>[50, 50, 50]
            },
          ],
        }),
        <Color>[
          ThemeModel.light.colorPalette[0],
          ThemeModel.light.colorPalette[0],
        ],
      );
    });

    test('explicit item / series colors do not consume palette slots', () {
      List<Color> areaColors(Map<String, dynamic> option) {
        return pathsOf(option)
            .where((path) =>
                path.fill != null &&
                path.fill!.color.opacity == 1.0 &&
                path.path.getBounds().width > 20)
            .map((path) => path.fill!.color)
            .toList();
      }

      final expected = <Color>[
        parseColor('#ff0000')!,
        ThemeModel.light.colorPalette[0],
        ThemeModel.light.colorPalette[1],
        ThemeModel.light.colorPalette[2],
      ];
      final itemMixed = areaColors(radarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'areaStyle': <String, dynamic>{'opacity': 1},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'explicit',
                'value': <num>[100, 100, 100],
                'itemStyle': <String, dynamic>{'color': '#ff0000'},
              },
              <String, dynamic>{
                'name': 'a',
                'value': <num>[80, 80, 80]
              },
              <String, dynamic>{
                'name': 'b',
                'value': <num>[60, 60, 60]
              },
              <String, dynamic>{
                'name': 'c',
                'value': <num>[40, 40, 40]
              },
            ],
          },
        ],
      ));
      expect(
        itemMixed.map((color) => color.value & 0x00FFFFFF).toList(),
        expected.map((color) => color.value & 0x00FFFFFF).toList(),
      );

      final seriesMixed = areaColors(radarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'itemStyle': <String, dynamic>{'color': '#00ff00'},
            'areaStyle': <String, dynamic>{'opacity': 1},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'explicit',
                'value': <num>[100, 100, 100],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'areaStyle': <String, dynamic>{'opacity': 1},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'palette',
                'value': <num>[100, 100, 100],
              },
            ],
          },
        ],
      ));
      expect(
        seriesMixed.map((color) => color.value & 0x00FFFFFF).toList(),
        <int>[
          parseColor('#00ff00')!.value & 0x00FFFFFF,
          ThemeModel.light.colorPalette[0].value & 0x00FFFFFF,
        ],
      );
    });

    test('visualMap items do not consume shared palette slots', () {
      final paths = pathsOf(<String, dynamic>{
        'visualMap': <String, dynamic>{
          'seriesIndex': 0,
          'inRange': <String, dynamic>{
            'color': <String>['red', 'yellow'],
          },
        },
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'a', 'max': 400},
            <String, dynamic>{'name': 'b', 'max': 400},
            <String, dynamic>{'name': 'c', 'max': 400},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'mapped',
                'value': <num>[100, 100, 200],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'palette',
                'value': <num>[50, 50, 50],
              },
            ],
          },
        ],
      });
      final strokes = dataStrokes(paths);
      expect(strokes, hasLength(2));
      // The first line is visualMap-encoded and takes no slot; the second is still palette[0].
      expect(strokes[1].stroke!.color, ThemeModel.light.colorPalette[0]);
    });

    test('lineStyle.color only changes the stroke (RADAR-02)', () {
      final paths = pathsOf(radarOption(
        radar: <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'a', 'max': 100},
            <String, dynamic>{'name': 'b', 'max': 100},
            <String, dynamic>{'name': 'c', 'max': 100},
          ],
        },
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'areaStyle': <String, dynamic>{},
            'lineStyle': <String, dynamic>{'color': '#FAC858'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[80, 70, 90],
                'name': 'Current Period',
              },
            ],
          },
        ],
      ));
      final stroke = dataStrokes(paths).single;
      expect(stroke.stroke!.color, parseColor('#FAC858'));
      // Area fill and symbols are still the shared palette's first color, not tinted yellow by lineStyle.
      final areaFills = paths
          .where((path) =>
              path.fill != null &&
              path.path.getBounds().width > 20 &&
              path.fill!.color.opacity > 0.5 &&
              (path.fill!.color.value & 0x00FFFFFF) ==
                  (ThemeModel.light.colorPalette[0].value & 0x00FFFFFF))
          .toList();
      expect(areaFills, hasLength(1));
      expect(areaFills.single.fill!.color.value & 0x00FFFFFF,
          ThemeModel.light.colorPalette[0].value & 0x00FFFFFF);
      final symbols = paths
          .where(
              (path) => path.fill != null && path.path.getBounds().width <= 10)
          .toList();
      expect(symbols, hasLength(3));
      for (final symbol in symbols) {
        expect(symbol.fill!.color.value & 0x00FFFFFF,
            ThemeModel.light.colorPalette[0].value & 0x00FFFFFF);
      }
    });

    test('series itemStyle.color wins over the shared palette', () {
      final paths = pathsOf(radarOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'itemStyle': <String, dynamic>{'color': '#F9713C'},
            'lineStyle': <String, dynamic>{'width': 1, 'opacity': 0.5},
            'areaStyle': <String, dynamic>{'opacity': 0.1},
            'symbol': 'none',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[55, 9, 56]
              },
            ],
          },
        ],
      ));
      final area = paths
          .where((path) =>
              path.fill != null &&
              path.path.getBounds().width > 20 &&
              path.fill!.color.opacity < 0.2 &&
              (path.fill!.color.value & 0x00FFFFFF) ==
                  (parseColor('#F9713C')!.value & 0x00FFFFFF))
          .single;
      expect(area.fill!.color.value & 0x00FFFFFF,
          parseColor('#F9713C')!.value & 0x00FFFFFF);
      final stroke = dataStrokes(paths).single;
      expect(stroke.stroke!.color, parseColor('#F9713C'));
      expect(stroke.opacity, closeTo(0.5, 1e-9));
    });
  });

  group('grid', () {
    const center = Offset(200, 150);

    test('defaults: 3 spokes, 5 rings, 5 splitArea bands and 3 names', () {
      final (root, _) = buildWith(radarOption(), const Size(400, 300));
      final paths = pathsIn(root);
      final spokes = spokesIn(paths);
      final rings = ringsIn(paths);
      final areas = splitAreaFills(paths);

      expect(spokes, hasLength(3));
      expect(rings, hasLength(5));
      expect(areas, hasLength(5));

      for (final spoke in spokes) {
        expect(pathLength(spoke.path), closeTo(75, 1e-6));
        expect(spoke.strokeWidth, 1);
      }

      // 5 rings from inside out: 0.2 / 0.4 / 0.6 / 0.8 / 1.0.
      for (var i = 0; i < rings.length; i++) {
        final radius = 75 * (i + 1) / 5;
        expect(rings[i].path.getBounds().top, closeTo(150 - radius, 1e-6));
        expect(rings[i].fill, isNull);
      }

      // splitArea alternates per ring: band 0 -> color 0, band 1 -> color 1.
      for (var i = 0; i < areas.length; i++) {
        expect(
          areas[i].fill!.color,
          ThemeModel.light.radarSplitAreaColors[i % 2],
        );
      }
      // The outermost ring band's top edge = full radius.
      expect(areas.last.path.getBounds().top, closeTo(75, 1e-6));

      final texts = textsIn(root);
      expect(texts.map((text) => text.spec.text), <String>['a', 'b', 'c']);
      for (var i = 0; i < texts.length; i++) {
        final vertex = RadarCoord(
          center: center,
          radius: 75,
          indicatorCount: 3,
        ).toPixel(i, 1.0);
        expect((texts[i].boundingRect.center - vertex).distance,
            closeTo(RadarSeriesRenderer.defaultNameGap, 1e-6));
      }

      final dataPath = dataStrokes(paths).single;
      for (final gridPath in <PathElement>[...spokes, ...rings, ...areas]) {
        expect(paths.indexOf(dataPath), greaterThan(paths.indexOf(gridPath)));
      }
    });

    test('splitLine.show: false only suppresses rings', () {
      final option = radarOption(
        radar: <String, dynamic>{
          'splitLine': <String, dynamic>{'show': false},
        },
      );
      final paths = pathsOf(option);
      expect(ringsIn(paths), isEmpty);
      expect(spokesIn(paths), hasLength(3));
      expect(splitAreaFills(paths), hasLength(5));
      expect(dataStrokes(paths), hasLength(1));
      expect(textsOf(option), hasLength(3));
    });

    test('axisLine.show: false only suppresses spokes', () {
      final option = radarOption(
        radar: <String, dynamic>{
          'axisLine': <String, dynamic>{'show': false},
        },
      );
      final paths = pathsOf(option);
      expect(spokesIn(paths), isEmpty);
      expect(ringsIn(paths), hasLength(5));
      expect(splitAreaFills(paths), hasLength(5));
      expect(dataStrokes(paths), hasLength(1));
    });

    test('splitArea.show: false disables the default bands', () {
      final option = radarOption(
        radar: <String, dynamic>{
          'splitArea': <String, dynamic>{'show': false},
        },
      );
      expect(splitAreaFills(pathsOf(option)), isEmpty);
    });

    test('splitArea.areaStyle.color array overrides defaults', () {
      final paths = pathsOf(radarOption(
        radar: <String, dynamic>{
          'splitArea': <String, dynamic>{
            'areaStyle': <String, dynamic>{
              'color': <String>['#ff0000', '#00ff00', '#0000ff'],
            },
          },
        },
      ));
      final areas = paths
          .where((path) =>
              path.fill != null &&
              path.stroke == null &&
              path.path.getBounds().width > 20)
          .toList();
      expect(areas, hasLength(5));
      expect(areas.map((path) => path.fill!.color).toList(), <Color>[
        parseColor('#ff0000')!,
        parseColor('#00ff00')!,
        parseColor('#0000ff')!,
        parseColor('#ff0000')!,
        parseColor('#00ff00')!,
      ]);
    });

    test('splitLine.lineStyle.color array is applied per ring', () {
      final colors = <String>['#ff0000', '#00ff00', '#0000ff'];
      final paths = pathsOf(radarOption(
        radar: <String, dynamic>{
          'splitNumber': 6,
          'splitLine': <String, dynamic>{
            'lineStyle': <String, dynamic>{'color': colors},
          },
        },
      ));
      final rings = paths
          .where((path) =>
              path.stroke != null &&
              path.fill == null &&
              colors.map(parseColor).contains(path.stroke!.color))
          .toList();
      expect(rings, hasLength(6));
      // Ring i (1..6) takes colors[i % len]: colors[0] is skipped.
      expect(
        rings.map((path) => path.stroke!.color).toList(),
        <Color>[
          parseColor('#00ff00')!,
          parseColor('#0000ff')!,
          parseColor('#ff0000')!,
          parseColor('#00ff00')!,
          parseColor('#0000ff')!,
          parseColor('#ff0000')!,
        ],
      );
    });

    test('shape: circle uses concentric circles for rings and bands', () {
      final paths = pathsOf(radarOption(
        radar: <String, dynamic>{'shape': 'circle'},
      ));
      final rings = ringsIn(paths);
      expect(rings, hasLength(5));
      // A ring's bounding box is square (a polygon's is not).
      for (final ring in rings) {
        final bounds = ring.path.getBounds();
        expect(bounds.width, closeTo(bounds.height, 1e-6));
      }
      final bands = splitAreaFills(paths);
      expect(bands, hasLength(5));
      for (final band in bands) {
        final bounds = band.path.getBounds();
        expect(bounds.width, closeTo(bounds.height, 1e-6));
      }
    });

    /// Every band must be filled in **all** sectors (RADAR-01 missed the top-right sector).
    ///
    /// Probes take sector midlines: in that direction a polygon's edge is `cos(π/n)` times the circumradius,
    /// so after scaling by the same factor, the ratios 0.2 / 0.5 / 0.8 land strictly inside the ring bands, and
    /// `contains` only reflects whether the path is closed, unaffected by boundary jitter near vertices.
    void expectBandsCoverEverySector({
      required int indicatorCount,
      required int splitNumber,
      required num startAngle,
      required bool clockwise,
      required bool circle,
      required bool innerRadius,
    }) {
      final label = 'n=$indicatorCount split=$splitNumber '
          'start=$startAngle clockwise=$clockwise '
          'shape=${circle ? 'circle' : 'polygon'} '
          'radius=${innerRadius ? '[20,80]' : 'default'}';

      // 400x300 -> center (200,150); default radius = 50% x 150 = 75.
      const center = Offset(200, 150);
      final radius = innerRadius ? 80.0 : 75.0;
      final inner = innerRadius ? 20.0 : 0.0;

      final option = radarOption(
        indicators: <Map<String, dynamic>>[
          for (var i = 0; i < indicatorCount; i++)
            <String, dynamic>{'name': 'i$i', 'max': 100},
        ],
        radar: <String, dynamic>{
          'splitNumber': splitNumber,
          'startAngle': startAngle,
          'clockwise': clockwise,
          if (circle) 'shape': 'circle',
          if (innerRadius) 'radius': <num>[inner, radius],
        },
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'symbol': 'none',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[for (var i = 0; i < indicatorCount; i++) 100],
              },
            ],
          },
        ],
      );

      final bands = splitAreaFills(pathsOf(option));
      expect(bands, hasLength(splitNumber), reason: label);

      final coord = RadarCoord(
        center: center,
        radius: radius,
        innerRadius: inner,
        indicatorCount: indicatorCount,
        startAngle: startAngle * math.pi / 180,
        clockwise: clockwise,
      );
      final sign = clockwise ? -1.0 : 1.0;
      final step = 2 * math.pi / indicatorCount;
      // Polygon radius factor along sector midlines; circles stay uniform.
      final midFactor =
          circle ? 1.0 : math.cos(math.pi / indicatorCount);
      final start = coord.startAngle;

      for (var band = 1; band <= splitNumber; band++) {
        final bandInner = coord.gridRadiusAt((band - 1) / splitNumber);
        final bandOuter = coord.gridRadiusAt(band / splitNumber);
        for (var sector = 0; sector < indicatorCount; sector++) {
          final angle = start + sign * (sector + 0.5) * step;
          for (final t in <double>[0.2, 0.5, 0.8]) {
            final distance =
                (bandInner + (bandOuter - bandInner) * t) * midFactor;
            final point = Offset(
              center.dx + distance * math.cos(angle),
              center.dy - distance * math.sin(angle),
            );
            expect(
              bands[band - 1].path.contains(point),
              isTrue,
              reason: '$label band=$band sector=$sector t=$t',
            );
          }
        }
      }
    }

    test('every band covers every sector (polygon grids)', () {
      for (final indicatorCount in <int>[3, 4, 5, 6, 12]) {
        for (final splitNumber in <int>[3, 4, 5, 6]) {
          for (final startAngle in <num>[0, 90]) {
            for (final clockwise in <bool>[false, true]) {
              for (final innerRadius in <bool>[false, true]) {
                expectBandsCoverEverySector(
                  indicatorCount: indicatorCount,
                  splitNumber: splitNumber,
                  startAngle: startAngle,
                  clockwise: clockwise,
                  circle: false,
                  innerRadius: innerRadius,
                );
              }
            }
          }
        }
      }
    });

    test('every band covers every sector (circle grids)', () {
      for (final indicatorCount in <int>[3, 4, 5, 6, 12]) {
        for (final splitNumber in <int>[3, 4, 5, 6]) {
          for (final startAngle in <num>[0, 90]) {
            for (final clockwise in <bool>[false, true]) {
              for (final innerRadius in <bool>[false, true]) {
                expectBandsCoverEverySector(
                  indicatorCount: indicatorCount,
                  splitNumber: splitNumber,
                  startAngle: startAngle,
                  clockwise: clockwise,
                  circle: true,
                  innerRadius: innerRadius,
                );
              }
            }
          }
        }
      }
    });

    test('splitNumber controls ring count', () {
      final paths = pathsOf(radarOption(
        radar: <String, dynamic>{'splitNumber': 3},
      ));
      expect(ringsIn(paths), hasLength(3));
      expect(splitAreaFills(paths), hasLength(3));
      final rings = ringsIn(paths);
      for (var i = 0; i < rings.length; i++) {
        final radius = 75 * (i + 1) / 3;
        expect(rings[i].path.getBounds().top, closeTo(150 - radius, 1e-6));
      }
    });

    test('radius array maps rings and bands into [inner, outer]', () {
      final (root, _) = buildWith(
        radarOption(
          radar: <String, dynamic>{
            'radius': <num>[20, 80],
            'axisName': <String, dynamic>{'show': false},
          },
        ),
        const Size(400, 300),
      );
      final paths = pathsIn(root);
      final rings = ringsIn(paths);
      final bands = splitAreaFills(paths);
      expect(rings, hasLength(5));
      expect(bands, hasLength(5));
      // base = min(400, 300) / 2 = 150; inner = 20, outer = 80.
      const inner = 20.0;
      const outer = 80.0;
      for (var i = 0; i < rings.length; i++) {
        final radius = inner + (outer - inner) * (i + 1) / 5;
        expect(rings[i].path.getBounds().top, closeTo(150 - radius, 1e-6));
      }
      expect(bands.last.path.getBounds().top, closeTo(150 - outer, 1e-6));
      // Axis lines start at the inner radius (ECharts `setExtent(r0, r)`).
      final spokes = spokesIn(paths);
      expect(spokes, hasLength(3));
      expect(
        startsAt(spokes.first.path, const Offset(200, 150 - inner)),
        isTrue,
      );
      // Data polygons map by [inner, outer]: the maximum is at full radius.
      final dataMax = dataStrokes(paths).single;
      expect(dataMax.path.getBounds().top, closeTo(150 - outer, 1e-6));

      // A data value of 0 lands on the inner radius, not the center (ECharts
      // `IndicatorAxis.setExtent(r0, r)`; with 400x300 and radius ['20','80'], a probe
      // with value=0 is at y=150-20=130 and value=100 at y=150-80=70).
      final (zeroRoot, _) = buildWith(
        radarOption(
          radar: <String, dynamic>{
            'radius': <num>[20, 80],
            'axisName': <String, dynamic>{'show': false},
          },
          series: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'radar',
              'symbol': 'none',
              'lineStyle': <String, dynamic>{'width': 1},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'value': <num>[0, 0, 0],
                  'name': 'zero',
                },
              ],
            },
          ],
        ),
        const Size(400, 300),
      );
      final zeroData = dataStrokes(pathsIn(zeroRoot)).single;
      expect(
        zeroData.path.getBounds().top,
        closeTo(150 - inner, 1e-6),
        reason: 'value=min must land on the inner radius',
      );
      expect(
        zeroData.path.getBounds().top,
        isNot(closeTo(150, 1e-6)),
        reason: 'value=0 should not land on the center',
      );
    });
  });

  group('visualMap', () {
    Map<String, dynamic> visualOption() => <String, dynamic>{
          'visualMap': <String, dynamic>{
            'inRange': <String, dynamic>{
              'color': <String>['red', 'yellow'],
            },
          },
          'radar': <String, dynamic>{
            'indicator': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'A', 'max': 400},
              <String, dynamic>{'name': 'B', 'max': 400},
              <String, dynamic>{'name': 'Chrome', 'max': 400},
            ],
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'radar',
              'symbol': 'none',
              'lineStyle': <String, dynamic>{'width': 1},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': '2001',
                  'value': <num>[390, 208, 0.5],
                },
              ],
            },
            <String, dynamic>{
              'type': 'radar',
              'symbol': 'none',
              'lineStyle': <String, dynamic>{'width': 1},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': '2020',
                  'value': <num>[200, 132, 200],
                },
              ],
            },
          ],
        };

    test('colors use the last indicator and clamp to [0, 200]', () {
      final (root, builder) = buildWith(visualOption(), const Size(400, 300));
      expect(root, isNotNull);
      final strokes = dataStrokes(pathsIn(root));
      expect(strokes, hasLength(2));
      expect(strokes[0].stroke!.color, const Color(0xFFFF0100));
      expect(strokes[1].stroke!.color, const Color(0xFFFFFF00));
      expect(builder.visualMapLayout!.extent.min, 0);
      expect(builder.visualMapLayout!.extent.max, 200);
    });

    test('values above max clamp to yellow', () {
      final option = visualOption();
      (option['series'] as List<Map<String, dynamic>>)[1]
          ['data'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'name': '2028',
          'value': <num>[120, 100, 392],
        },
      ];
      final strokes = dataStrokes(pathsOf(option));
      expect(strokes[1].stroke!.color, const Color(0xFFFFFF00));
    });

    test('explicit inRange without color keeps the series colors', () {
      final option = visualOption();
      (option['visualMap'] as Map<String, dynamic>)['inRange'] =
          <String, dynamic>{
        'opacity': const <num>[0.3, 1],
      };
      final strokes = dataStrokes(pathsOf(option));
      // ECharts injects gradientColor only when inRange is entirely defaulted; configuring only opacity
      // does not color data items.
      expect(strokes[0].stroke!.color, ThemeModel.light.colorPalette[0]);
      expect(strokes[1].stroke!.color, ThemeModel.light.colorPalette[1]);
      // Still not the red -> yellow visualMap gradient.
      expect(strokes[0].stroke!.color, isNot(const Color(0xFFFF0100)));
    });

    test('missing inRange uses the theme gradientColor ramp', () {
      final option = visualOption();
      (option['visualMap'] as Map<String, dynamic>).remove('inRange');
      final strokes = dataStrokes(pathsOf(option));
      // The last indicator, 0.5 / 200, hugs the low end; 200 hits the high end #5070DD.
      expect(strokes[0].stroke!.color, const Color(0xFFD4DCF7));
      expect(strokes[1].stroke!.color, const Color(0xFF5070DD));
    });
  });

  group('multi radar', () {
    Map<String, dynamic> option() => <String, dynamic>{
          'legend': <String, dynamic>{
            'data': <String>[
              'A Software',
              'A Phone',
              'Another Phone',
              'Precipitation',
              'Evaporation',
            ],
          },
          'radar': <Map<String, dynamic>>[
            <String, dynamic>{
              'indicator': <Map<String, dynamic>>[
                for (final name in <String>['Brand', 'Content', 'Usability'])
                  <String, dynamic>{'name': name, 'max': 100},
              ],
              'center': <String>['25%', '40%'],
              'radius': 80,
            },
            <String, dynamic>{
              'indicator': <Map<String, dynamic>>[
                for (final name in <String>['Look', 'Photo', 'System'])
                  <String, dynamic>{'name': name, 'max': 100},
              ],
              'center': <String>['50%', '60%'],
              'radius': 80,
            },
            <String, dynamic>{
              'indicator': <Map<String, dynamic>>[
                for (var i = 1; i <= 12; i++)
                  <String, dynamic>{'name': 'M$i', 'max': 100},
              ],
              'center': <String>['75%', '40%'],
              'radius': 80,
            },
          ],
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'radar',
              'areaStyle': <String, dynamic>{},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'A Software',
                  'value': <num>[60, 73, 85],
                },
              ],
            },
            <String, dynamic>{
              'type': 'radar',
              'radarIndex': 1,
              'areaStyle': <String, dynamic>{},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'A Phone',
                  'value': <num>[85, 90, 90],
                },
                <String, dynamic>{
                  'name': 'Another Phone',
                  'value': <num>[95, 80, 95],
                },
              ],
            },
            <String, dynamic>{
              'type': 'radar',
              'radarIndex': 2,
              'areaStyle': <String, dynamic>{},
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'Precipitation',
                  'value': <num>[
                    2.6,
                    5.9,
                    9,
                    26.4,
                    28.7,
                    70.7,
                    75.6,
                    82.2,
                    48.7,
                    18.8,
                    6,
                    2.3
                  ],
                },
                <String, dynamic>{
                  'name': 'Evaporation',
                  'value': <num>[
                    2,
                    4.9,
                    7,
                    23.2,
                    25.6,
                    76.7,
                    35.6,
                    62.2,
                    32.6,
                    20,
                    6.4,
                    3.3
                  ],
                },
              ],
            },
          ],
        };

    test('radarIndex binds center / radius and draws each grid once', () {
      final (root, _) = buildWith(option(), const Size(400, 300));
      final paths = pathsIn(root);
      final rings = ringsIn(paths);
      final spokes = spokesIn(paths);
      expect(rings, hasLength(15)); // 3 radars x 5 rings, drawn only once
      expect(spokes, hasLength(18)); // 3 + 3 + 12 indicators

      final centers = <Offset>[
        const Offset(100, 120),
        const Offset(200, 180),
        const Offset(300, 120),
      ];
      for (final center in centers) {
        // A polygon ring's bounding-box center is biased vertically (3 / 12 sides are not symmetric top-bottom); group by the center
        // x (these indicator counts are all left-right symmetric).
        final group = rings
            .where((ring) =>
                (ring.path.getBounds().center.dx - center.dx).abs() < 1e-4)
            .toList();
        expect(group, hasLength(5));
        expect(group.first.path.getBounds().top, closeTo(center.dy - 16, 1e-6));
        expect(group.last.path.getBounds().top, closeTo(center.dy - 80, 1e-6));
        final centerSpokes =
            spokes.where((spoke) => startsAt(spoke.path, center)).toList();
        expect(centerSpokes, isNotEmpty);
        for (final spoke in centerSpokes) {
          expect(pathLength(spoke.path), closeTo(80, 1e-4));
        }
      }
    });

    test('shared palette advances across series in option order', () {
      final strokes = dataStrokes(pathsOf(option()));
      expect(strokes.map((path) => path.stroke!.color).toList(), <Color>[
        ThemeModel.light.colorPalette[0],
        ThemeModel.light.colorPalette[1],
        ThemeModel.light.colorPalette[2],
        ThemeModel.light.colorPalette[3],
        ThemeModel.light.colorPalette[4],
      ]);
      // radarIndex really decides which center a polygon lands on (not just the base map).
      // Polygon bounding-box centers shift with each dimension's values but must land near their radar's center;
      // the three centers are 100 apart, so ±40 distinguishes them without overlap.
      final centers = <double>[100, 200, 200, 300, 300];
      for (var i = 0; i < strokes.length; i++) {
        expect(
          strokes[i].path.getBounds().center.dx,
          closeTo(centers[i], 40),
        );
      }

      // After hiding the first item the palette must not restart from 0: A Phone is still palette[1].
      final (hiddenRoot, _) = buildWith(
        option(),
        const Size(400, 300),
        hiddenSeries: <int>{0},
      );
      expect(
        dataStrokes(pathsIn(hiddenRoot)).map((path) => path.stroke!.color),
        <Color>[
          ThemeModel.light.colorPalette[1],
          ThemeModel.light.colorPalette[2],
          ThemeModel.light.colorPalette[3],
          ThemeModel.light.colorPalette[4],
        ],
      );
    });
  });

  group('legend', () {
    Map<String, dynamic> legendOption({
      required List<String> data,
      List<Map<String, dynamic>>? series,
      String? selectedMode,
      Object? visualMap,
    }) {
      return <String, dynamic>{
        'legend': <String, dynamic>{
          'data': data,
          if (selectedMode != null) 'selectedMode': selectedMode,
        },
        if (visualMap != null) 'visualMap': visualMap,
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'max': 400},
            <String, dynamic>{'name': 'B', 'max': 400},
            <String, dynamic>{'name': 'Chrome', 'max': 400},
          ],
        },
        'series': series ?? <Map<String, dynamic>>[],
      };
    }

    LegendLayout layoutFor(Map<String, dynamic> option) {
      return layoutLegend(
        model: ChartModel.parse(option),
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        chartRect: const Rect.fromLTWH(0, 0, 4000, 600),
        hiddenSeries: const <int>{},
      )!;
    }

    test('RADAR-01 has two data item entries with shared palette colors', () {
      final option = legendOption(
        data: <String>['Allocated Budget', 'Actual Spending'],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'Budget vs spending',
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'Allocated Budget',
                'value': <num>[4200, 3000, 20000],
              },
              <String, dynamic>{
                'name': 'Actual Spending',
                'value': <num>[5000, 14000, 28000],
              },
            ],
          },
        ],
      );
      final layout = layoutFor(option);
      expect(layout.items, hasLength(2));
      expect(layout.items.map((item) => item.label).toList(),
          <String>['Allocated Budget', 'Actual Spending']);
      expect(layout.items[0].color, ThemeModel.light.colorPalette[0]);
      expect(layout.items[1].color, ThemeModel.light.colorPalette[1]);
      expect(layout.items[0].dataIndex, 0);
      expect(layout.items[1].dataIndex, 1);
    });

    test('EX-radar2 has 28 data item entries colored by visualMap', () {
      final series = <Map<String, dynamic>>[
        for (var i = 1; i <= 28; i++)
          <String, dynamic>{
            'type': 'radar',
            'symbol': 'none',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': '${2000 + i}',
                'value': <num>[
                  40 - i * 2,
                  100,
                  i == 1 ? 0.5 : (i == 20 ? 200 : 392)
                ],
              },
            ],
          },
      ];
      final option = legendOption(
        data: <String>[for (var i = 1; i <= 28; i++) '${2000 + i}'],
        series: series,
        visualMap: <String, dynamic>{
          'inRange': <String, dynamic>{
            'color': <String>['red', 'yellow'],
          },
        },
      );
      final layout = layoutFor(option);
      final allItems = layout.pages.isEmpty
          ? layout.items
          : <LegendItem>[
              for (final page in layout.pages)
                for (final index in page) layout.items[index],
            ];
      // A plain legend does not paginate on a wide canvas; with scroll pagination, pages still expand the full 28 items.
      expect(allItems, hasLength(28));
      expect(layout.items.first.color, const Color(0xFFFF0100));
      expect(layout.items[19].color, const Color(0xFFFFFF00));
      expect(layout.items.last.color, const Color(0xFFFFFF00));
    });

    test('EX-radar-multiple has five entries in shared palette order', () {
      final option = legendOption(
        data: <String>[
          'A Software',
          'A Phone',
          'Another Phone',
          'Precipitation',
          'Evaporation',
        ],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'A Software',
                'value': <num>[60, 73, 85],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'radarIndex': 1,
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'A Phone',
                'value': <num>[85, 90, 90],
              },
              <String, dynamic>{
                'name': 'Another Phone',
                'value': <num>[95, 80, 95],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'radarIndex': 2,
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'Precipitation',
                'value': <num>[2.6, 5.9, 9],
              },
              <String, dynamic>{
                'name': 'Evaporation',
                'value': <num>[2, 4.9, 7],
              },
            ],
          },
        ],
      );
      // This case's three radar components exist in the real option; the legend layout does not consume them.
      (option['radar'] as Map<String, dynamic>)['indicator'] =
          <Map<String, dynamic>>[
        <String, dynamic>{'name': 'A', 'max': 100},
        <String, dynamic>{'name': 'B', 'max': 100},
        <String, dynamic>{'name': 'C', 'max': 100},
      ];
      (option['radar'] as Map<String, dynamic>)['center'] = <String>[
        '50%',
        '50%'
      ];
      (option['radar'] as Map<String, dynamic>)['radius'] = '50%';
      final layout = layoutFor(option);
      expect(layout.items, hasLength(5));
      expect(layout.items.map((item) => item.color).toList(), <Color>[
        ThemeModel.light.colorPalette[0],
        ThemeModel.light.colorPalette[1],
        ThemeModel.light.colorPalette[2],
        ThemeModel.light.colorPalette[3],
        ThemeModel.light.colorPalette[4],
      ]);
    });

    test('selectedMode single initially keeps only the first series', () {
      final option = legendOption(
        data: <String>['Beijing', 'Shanghai', 'Guangzhou'],
        selectedMode: 'single',
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'Beijing',
            'type': 'radar',
            'itemStyle': <String, dynamic>{'color': '#F9713C'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[55, 9, 56]
              },
            ],
          },
          <String, dynamic>{
            'name': 'Shanghai',
            'type': 'radar',
            'itemStyle': <String, dynamic>{'color': '#B3E4A1'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[91, 45, 125]
              },
            ],
          },
          <String, dynamic>{
            'name': 'Guangzhou',
            'type': 'radar',
            'itemStyle': <String, dynamic>{'color': 'rgb(238,197,102)'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[26, 37, 27]
              },
            ],
          },
        ],
      );
      final scene = ChartScene();
      final builder = builderFor(option);
      builder.buildInto(scene, const Size(400, 300));
      expect(builder.hiddenSeries, <int>{1, 2});
      final strokes = dataStrokes(pathsIn(seriesRoot(scene)));
      expect(strokes, hasLength(1));
      expect(strokes.single.stroke!.color, parseColor('#F9713C'));
      expect(builder.legendLayout!.items, hasLength(3));
      expect(builder.legendLayout!.items.map((item) => item.selected).toList(),
          <bool>[true, false, false]);

      final selection =
          legendSingleSeriesSelection(builder.model, builder.option);
      expect(selection.single, isTrue);
      expect(selection.selectedSeries, 0);
      expect(selection.coveredSeries, <int>{0, 1, 2});

      // Clicking Shanghai: hiddenSeries becomes {0, 2}, and only Shanghai displays normally,
      // Legend dim state follows runtime state (it must not be frozen to the option's initial first item).
      final switched = ChartScene();
      final switchedBuilder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        interaction: const ChartInteractionState(
          hiddenSeries: <int>{0, 2},
        ),
      );
      switchedBuilder.buildInto(switched, const Size(400, 300));
      expect(
        switchedBuilder.legendLayout!.items
            .map((item) => item.selected)
            .toList(),
        <bool>[false, true, false],
      );
      final switchedStrokes = dataStrokes(pathsIn(seriesRoot(switched)));
      expect(switchedStrokes, hasLength(1));
      expect(switchedStrokes.single.stroke!.color, parseColor('#B3E4A1'));
    });
  });

  group('performance', () {
    test('radar color resolver is shared across series and hover rebuilds', () {
      final contexts = <SeriesContext>[];
      final registry = ChartBuilder.defaultSeriesRegistry()
        ..register('radar', _CapturingRadarRenderer(contexts));
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'max': 100},
            <String, dynamic>{'name': 'B', 'max': 100},
            <String, dynamic>{'name': 'C', 'max': 100},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[10, 20, 30],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[30, 20, 10],
              },
            ],
          },
        ],
      };
      final builder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        seriesRegistry: registry,
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(contexts, hasLength(2));
      final resolver = contexts.first.radarColors;
      expect(resolver, isNotNull);
      expect(identical(contexts[1].radarColors, resolver), isTrue);
      Color paletteColorOf(SeriesContext context) =>
          context.radarColors!.paletteColor(
            seriesIndex: context.seriesIndex,
            dataIndex: 0,
          );
      final firstColors = contexts.map(paletteColorOf).toList();

      final result = builder.rebuildSeries(
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
        progress: 1,
      );
      expect(result.failed, isFalse);
      expect(result.changed, isTrue);
      expect(contexts, hasLength(4));
      final rebuilt = contexts.skip(2).toList();
      // A hover rebuild of the series layer reuses the same resolver without a fresh full scan; colors are unchanged.
      expect(
        rebuilt.every((context) => identical(context.radarColors, resolver)),
        isTrue,
      );
      expect(rebuilt.map(paletteColorOf).toList(), firstColors);
    });
  });

  group('official assets', () {
    Map<String, dynamic> load(String id) => jsonDecode(
          File('example/assets/options/$id.json').readAsStringSync(),
        ) as Map<String, dynamic>;

    test('RADAR-01: 5 rings and two legend entries', () {
      final option = load('RADAR-01');
      final (root, builder) = buildWith(option, const Size(600, 400));
      expect(ringsIn(pathsIn(root)), hasLength(5));
      expect(textsIn(root), hasLength(6));
      expect(builder.legendLayout!.items, hasLength(2));
      expect(
        dataStrokes(pathsIn(root)).map((path) => path.stroke!.color).toList(),
        <Color>[
          ThemeModel.light.colorPalette[0],
          ThemeModel.light.colorPalette[1],
        ],
      );
    });

    test('RADAR-01: splitArea fills the 30°–90° wedge (top right)', () {
      final option = load('RADAR-01');
      final paths = pathsOf(option, size: const Size(600, 400));
      final rings = ringsIn(paths);
      final bands = splitAreaFills(paths);
      expect(rings, hasLength(5));
      expect(bands, hasLength(5));

      // 6 indicators, startAngle 90: the last sector covers 30°–90°. A polygon ring's
      // bounding box is exactly centered on the circle center for 6 sides, so the center and full radius can be solved back directly.
      final outerBounds = rings.last.path.getBounds();
      final center = outerBounds.center;
      final radius = outerBounds.height / 2;
      final midFactor = math.cos(math.pi / 6);
      const angle = math.pi / 3;

      for (var band = 0; band < bands.length; band++) {
        final bandInner = radius * band / 5;
        final bandOuter = radius * (band + 1) / 5;
        for (final t in <double>[0.2, 0.5, 0.8]) {
          final distance =
              (bandInner + (bandOuter - bandInner) * t) * midFactor;
          final point = Offset(
            center.dx + distance * math.cos(angle),
            center.dy - distance * math.sin(angle),
          );
          expect(
            bands[band].path.contains(point),
            isTrue,
            reason: 'band $band t=$t lands in the upper-right 30°–90° sector',
          );
        }
      }
    });

    test('EX-radar-aqi: single mode shows only Beijing on a circle grid', () {
      final option = load('EX-radar-aqi');
      final (root, builder) = buildWith(option, const Size(600, 400));
      expect(builder.hiddenSeries, <int>{1, 2});
      final beijing = parseColor('#F9713C')!;
      final polygons =
          pathsIn(root).where((path) => path.stroke?.color == beijing).toList();
      expect(polygons, hasLength(31));
      // 5 rings + 6 axis lines; ring bounding boxes are square.
      final circularGrid = pathsIn(root).where((path) {
        final bounds = path.path.getBounds();
        return path.fill == null &&
            path.stroke != null &&
            (bounds.width - bounds.height).abs() < 1e-4;
      });
      expect(circularGrid.length, greaterThanOrEqualTo(5));
      expect(
          builder.legendLayout!.items.map((item) => item.color).toList(),
          <Color>[
            beijing,
            parseColor('#B3E4A1')!,
            parseColor('rgb(238,197,102)')!,
          ]);
      expect(builder.legendLayout!.items.map((item) => item.selected).toList(),
          <bool>[true, false, false]);
    });

    testWidgets('EX-radar-aqi: tapping Shanghai switches single selection',
        (tester) async {
      final option = load('EX-radar-aqi');
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 600,
              height: 400,
              child: EChartsChart(option: option),
            ),
          ),
        ),
      );
      await tester.pump();

      final scene = tester.widget<ChartView>(find.byType(ChartView)).scene;
      final shanghaiIcon = elementById(
        scene.layerRoot(ChartLayer.foreground),
        'legend:1',
      )!
          .children
          .first;
      await tester.tapAt(shanghaiIcon.boundingRect.center);
      await tester.pump();

      final paths = pathsIn(
        scene.layerRoot(ChartLayer.series) as GroupElement?,
      );
      final shanghai = parseColor('#B3E4A1')!;
      final beijing = parseColor('#F9713C')!;
      expect(
          paths.where((path) => path.stroke?.color == shanghai), hasLength(31));
      expect(paths.where((path) => path.stroke?.color == beijing), isEmpty);
    });

    test('EX-radar2: 28 polygons, visualMap red → yellow, extent 0..200', () {
      final option = load('EX-radar2');
      final (root, builder) = buildWith(option, const Size(900, 600));
      final strokes = dataStrokes(pathsIn(root));
      expect(strokes, hasLength(28));
      expect(strokes.first.stroke!.color, const Color(0xFFFF0100));
      expect(strokes[19].stroke!.color, const Color(0xFFFFFF00));
      expect(strokes.last.stroke!.color, const Color(0xFFFFFF00));
      expect(builder.visualMapLayout!.extent.min, 0);
      expect(builder.visualMapLayout!.extent.max, 200);
      // A scroll legend's current page may only fit some items, but the total page count covers all 28 items.
      expect(builder.legendLayout!.pageCount, greaterThan(1));
    });

    test('EX-radar-multiple: three grids, five shared palette colors', () {
      final option = load('EX-radar-multiple');
      final (root, builder) = buildWith(option, const Size(600, 400));
      final paths = pathsIn(root);
      expect(ringsIn(paths), hasLength(15));
      expect(spokesIn(paths), hasLength(21));
      final strokes = dataStrokes(paths);
      expect(strokes, hasLength(5));
      expect(strokes.map((path) => path.stroke!.color).toList(), <Color>[
        ThemeModel.light.colorPalette[0],
        ThemeModel.light.colorPalette[1],
        ThemeModel.light.colorPalette[2],
        ThemeModel.light.colorPalette[3],
        ThemeModel.light.colorPalette[4],
      ]);
      expect(builder.legendLayout!.items, hasLength(5));
    });
  });
}

/// A radar renderer that captures `SeriesContext` and draws no primitives (test-only).
class _CapturingRadarRenderer extends SeriesRenderer {
  _CapturingRadarRenderer(this.contexts);

  final List<SeriesContext> contexts;

  @override
  GroupElement build(SeriesContext context) {
    contexts.add(context);
    return GroupElement();
  }
}
