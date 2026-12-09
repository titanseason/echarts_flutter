import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/visual_map.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// piecewise visualMap static subset: boundary parsing + heatmap / scatter / line / area coloring.
void main() {
  const green = Color(0xFF008000);
  const red = Color(0xFFFF0000);
  const blue = Color(0xFF0000FF);

  Map<String, dynamic> lineSections() => <String, dynamic>{
        'show': false,
        'dimension': 0,
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 6, 'color': 'green'},
          <String, dynamic>{'gt': 6, 'lte': 8, 'color': 'red'},
          <String, dynamic>{'gt': 8, 'lte': 14, 'color': 'green'},
          <String, dynamic>{'gt': 14, 'lte': 17, 'color': 'red'},
          <String, dynamic>{'gt': 17, 'color': 'green'},
        ],
      };

  group('PiecewiseVisualMap parser', () {
    test('infers piecewise when type is omitted (LINE-19 shape)', () {
      final map = PiecewiseVisualMap.fromOption(
        lineSections(),
        seriesIndex: 0,
      );
      expect(map, isNotNull);
      expect(map!.pieces, hasLength(5));
    });

    test('boundary inclusivity matches ECharts lte / gt', () {
      final map = PiecewiseVisualMap.fromOption(lineSections())!;
      // lte 6 -> 6 belongs to the first piece (green); gt 6 -> 6.0001 enters the second piece (red).
      expect(map.colorAt(6), green);
      expect(map.colorAt(6.0001), red);
      expect(map.colorAt(8), red);
      expect(map.colorAt(8.0001), green);
      expect(map.colorAt(14), green);
      expect(map.colorAt(14.0001), red);
      expect(map.colorAt(17), red);
      expect(map.colorAt(17.0001), green);
      // Open-interval outsides are covered by -Infinity / +Infinity.
      expect(map.colorAt(-1000), green);
      expect(map.colorAt(1000), green);
    });

    test('gte / lt / legacy min / max boundaries', () {
      final gteLt = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'gte': 0, 'lt': 10, 'color': 'red'},
        ],
      })!;
      expect(gteLt.colorAt(0), red);
      expect(gteLt.colorAt(9.999), red);
      expect(gteLt.colorAt(10), isNull);

      final minMax = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'min': 0, 'max': 10, 'color': 'red'},
        ],
      })!;
      expect(minMax.colorAt(0), red);
      expect(minMax.colorAt(10), red);

      // ECharts legacy: with only min / max, the corresponding end is an open interval.
      final onlyMin = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'min': 0, 'color': 'red'},
        ],
      })!;
      expect(onlyMin.colorAt(0), isNull);
      expect(onlyMin.colorAt(0.001), red);

      final onlyMax = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'max': 10, 'color': 'red'},
        ],
      })!;
      expect(onlyMax.colorAt(10), isNull);
      expect(onlyMax.colorAt(9.999), red);
    });

    test('single value piece maps exactly one value', () {
      final map = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'value': 5, 'color': 'blue'},
        ],
      })!;
      expect(map.colorAt(5), blue);
      expect(map.colorAt(4.999), isNull);
      expect(map.colorAt(5.001), isNull);
    });

    test('out-of-order pieces are sorted; overlaps are clipped', () {
      final map = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'gt': 10, 'color': 'green'},
          <String, dynamic>{'lte': 10, 'color': 'red'},
        ],
      })!;
      expect(map.colorAt(9), red);
      expect(map.colorAt(10), red);
      expect(map.colorAt(11), green);

      final overlap = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'min': 0, 'max': 10, 'color': 'red'},
          <String, dynamic>{'gt': 5, 'max': 15, 'color': 'green'},
        ],
      })!;
      expect(overlap.colorAt(7), red);
      expect(overlap.colorAt(11), green);
    });

    test('invalid piece is skipped field-by-field', () {
      final map = PiecewiseVisualMap.fromOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'gt': 10, 'lte': 5, 'color': 'red'},
          <String, dynamic>{'lte': 5, 'color': 'green'},
        ],
      });
      expect(map, isNotNull);
      expect(map!.pieces, hasLength(1));
      expect(map.colorAt(3), green);
      expect(map.colorAt(7), isNull);
    });

    test('categories / splitNumber / non-piecewise are rejected', () {
      expect(
        PiecewiseVisualMap.fromOption(<String, dynamic>{
          'type': 'piecewise',
          'categories': <String>['a', 'b'],
        }),
        isNull,
      );
      expect(
        PiecewiseVisualMap.fromOption(<String, dynamic>{
          'type': 'piecewise',
          'splitNumber': 5,
        }),
        isNull,
      );
      expect(
        PiecewiseVisualMap.fromOption(<String, dynamic>{
          'type': 'continuous',
          'pieces': <Object?>[
            <String, dynamic>{'lte': 5, 'color': 'red'},
          ],
        }),
        isNull,
      );
    });

    test('seriesIndex targets only the addressed series', () {
      final option = <String, dynamic>{
        'type': 'piecewise',
        'seriesIndex': 1,
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 5, 'color': 'red'},
        ],
      };
      expect(PiecewiseVisualMap.fromOption(option, seriesIndex: 0), isNull);
      expect(PiecewiseVisualMap.fromOption(option, seriesIndex: 1), isNotNull);
    });
  });

  ChartBuilder builderFor(Map<String, dynamic> option) => ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      );

  GroupElement seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series)! as GroupElement;

  List<PathElement> pathsIn(Element root) {
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  List<PathElement> cellsOf(ChartScene scene) => pathsIn(seriesRoot(scene));

  group('heatmap piecewise colors', () {
    Map<String, dynamic> heatmapOption(
      Object? visualMap,
    ) =>
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b', 'c'],
          },
          'yAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['u', 'v'],
          },
          'visualMap': visualMap,
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'heatmap',
              'itemStyle': <String, dynamic>{'color': '#123456'},
              'data': <List<num>>[
                <num>[0, 0, 5],
                <num>[1, 0, 7],
                <num>[2, 0, 15],
                <num>[0, 1, 10],
              ],
            },
          ],
        };

    test('maps the value dimension by default', () {
      final builder = builderFor(heatmapOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 6, 'color': 'red'},
          <String, dynamic>{'gt': 6, 'lte': 10, 'color': 'green'},
          <String, dynamic>{'gt': 10, 'color': 'blue'},
        ],
      }));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(
        cellsOf(scene).map((cell) => cell.fill!.color),
        <Color>[red, green, blue, green],
      );
    });

    test('dimension 0 colors by x and dimension 1 by y', () {
      final byX = builderFor(heatmapOption(<String, dynamic>{
        'type': 'piecewise',
        'dimension': 0,
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 0, 'color': 'red'},
          <String, dynamic>{'gt': 0, 'color': 'blue'},
        ],
      }));
      final sceneX = ChartScene();
      byX.buildInto(sceneX, const Size(400, 300));
      expect(
        cellsOf(sceneX).map((cell) => cell.fill!.color),
        <Color>[red, blue, blue, red],
      );

      final byY = builderFor(heatmapOption(<String, dynamic>{
        'type': 'piecewise',
        'dimension': 1,
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 0, 'color': 'red'},
          <String, dynamic>{'gt': 0, 'color': 'blue'},
        ],
      }));
      final sceneY = ChartScene();
      byY.buildInto(sceneY, const Size(400, 300));
      expect(
        cellsOf(sceneY).map((cell) => cell.fill!.color),
        <Color>[red, red, red, blue],
      );
    });

    test('pieces without color fall back to the series color', () {
      final builder = builderFor(heatmapOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 6},
          <String, dynamic>{'gt': 6},
        ],
      }));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(
        cellsOf(scene).map((cell) => cell.fill!.color),
        everyElement(const Color(0xFF123456)),
      );
    });

    test('multiple visualMaps: the first matching entry wins for heatmap', () {
      final builder = builderFor(heatmapOption(<Object?>[
        <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
          },
        },
        <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 100, 'color': 'red'},
          ],
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final colors = cellsOf(scene).map((cell) => cell.fill!.color).toList();
      // The first item is continuous -> values 5 / 7 / 15 / 10 gradient over 0..100, not all red.
      expect(colors, isNot(everyElement(red)));
      expect(colors.first, isNot(const Color(0xFFFF0000)));
      expect(colors.first, isNot(const Color(0xFF000000)));
    });

    test('values outside every piece are transparent (ECharts outOfRange)', () {
      final builder = builderFor(heatmapOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 6, 'color': 'red'},
        ],
      }));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(
        cellsOf(scene).map((cell) => cell.fill!.color),
        <Color>[
          red,
          const Color(0x00000000),
          const Color(0x00000000),
          const Color(0x00000000),
        ],
      );
    });

    test('explicit outOfRange.color wins over the transparent default', () {
      final builder = builderFor(heatmapOption(<String, dynamic>{
        'type': 'piecewise',
        'pieces': <Map<String, dynamic>>[
          <String, dynamic>{'lte': 6, 'color': 'red'},
        ],
        'outOfRange': <String, dynamic>{'color': 'blue'},
      }));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(
        cellsOf(scene).map((cell) => cell.fill!.color),
        <Color>[red, blue, blue, blue],
      );
    });
  });

  group('scatter piecewise colors', () {
    test('default dimension is the main numeric value', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'visualMap': <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 5, 'color': 'red'},
            <String, dynamic>{'gt': 5, 'color': 'green'},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbolSize': 10,
            'data': <num>[1, 5, 9],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final symbols = pathsIn(seriesRoot(scene)).toList();
      expect(
        symbols.map((symbol) => symbol.fill!.color),
        <Color>[red, red, green],
      );
    });

    test('dimension 0 uses the category index', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'visualMap': <String, dynamic>{
          'type': 'piecewise',
          'dimension': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 1, 'color': 'red'},
            <String, dynamic>{'gt': 1, 'color': 'green'},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbolSize': 10,
            'data': <num>[1, 1, 1],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final symbols = pathsIn(seriesRoot(scene)).toList();
      expect(
        symbols.map((symbol) => symbol.fill!.color),
        <Color>[red, red, green],
      );
    });
  });

  group('line / area piecewise colors', () {
    Map<String, dynamic> lineOption({
      required Map<String, dynamic> visualMap,
      List<num> data = const <num>[1, 3, 5, 7, 9],
      bool area = false,
    }) =>
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'boundaryGap': false,
            'data': <String>['a', 'b', 'c', 'd', 'e'],
          },
          'yAxis': <String, dynamic>{'type': 'value'},
          'visualMap': visualMap,
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'showSymbol': false,
              'data': data,
              if (area) 'areaStyle': <String, dynamic>{},
            },
          ],
        };

    test('dimension 0 splits the polyline into per-segment paths', () {
      final builder = builderFor(lineOption(
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'dimension': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 1, 'color': 'red'},
            <String, dynamic>{'gt': 1, 'color': 'green'},
          ],
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final strokes = pathsIn(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      // Same-colored adjacent segments merge into one path (performance), so there are 2, not 4.
      expect(strokes, hasLength(2));
      expect(
        strokes.map((path) => path.stroke!.color),
        <Color>[red, green],
      );
      expect(
        strokes.map((path) => path.path.getBounds().left).toList(),
        <double>[
          builder.cartesian!.xToPixel(0),
          builder.cartesian!.xToPixel(1),
        ],
      );
    });

    test('boundary at index 2 assigns the whole 1→2 segment to the lower piece',
        () {
      final builder = builderFor(lineOption(
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'dimension': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 2, 'color': 'red'},
            <String, dynamic>{'gt': 2, 'color': 'green'},
          ],
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final strokes = pathsIn(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      expect(
        strokes.map((path) => path.stroke!.color),
        <Color>[red, green],
      );
    });

    test('default dimension maps the numeric value', () {
      final builder = builderFor(lineOption(
        data: <num>[1, 5, 9],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 5, 'color': 'red'},
            <String, dynamic>{'gt': 5, 'color': 'green'},
          ],
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final strokes = pathsIn(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      expect(
        strokes.map((path) => path.stroke!.color),
        <Color>[red, green],
      );
    });

    test('area fill is split with the same segment colors', () {
      final builder = builderFor(lineOption(
        area: true,
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'dimension': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 2, 'color': 'red'},
            <String, dynamic>{'gt': 2, 'color': 'green'},
          ],
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final fills = pathsIn(seriesRoot(scene))
          .where((path) => path.fill != null && path.stroke == null)
          .toList();
      expect(fills, hasLength(4));
      expect(
        fills.map((path) => path.fill!.color),
        <Color>[
          red.withOpacity(0.7),
          red.withOpacity(0.7),
          green.withOpacity(0.7),
          green.withOpacity(0.7),
        ],
      );
    });

    test('pieces without color use inRange.color, not a disappearing line', () {
      final builder = builderFor(lineOption(
        data: <num>[1, 0, 3],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 1},
            <String, dynamic>{'gt': 1},
          ],
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#ffffff'],
          },
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final strokes = pathsIn(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      expect(strokes, hasLength(2));
      expect(strokes[0].stroke!.color, const Color(0xFF000000));
      expect(strokes[1].stroke!.color, const Color(0xFFFFFFFF));
    });

    test('pieces without color and no inRange fall back to the series color',
        () {
      final builder = builderFor(lineOption(
        data: <num>[1, 0, 3],
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 1},
            <String, dynamic>{'gt': 1},
          ],
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final strokes = pathsIn(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      // After same-color adjacent segments merge, only 1 remains, but the whole line must still exist.
      expect(strokes, hasLength(1));
      expect(strokes.single.stroke!.color, const Color(0xFF5070DD));
      expect(
        strokes.single.path.getBounds().right,
        closeTo(builder.cartesian!.xToPixel(2), 0.01),
      );
    });

    test('gaps in the pieces keep the line in series color (outOfRange)', () {
      final builder = builderFor(lineOption(
        visualMap: <String, dynamic>{
          'type': 'piecewise',
          'dimension': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 1, 'color': 'red'},
          ],
        },
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final strokes = pathsIn(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      // ECharts' outOfRange only affects color mapping; it does not delete whole line segments:
      // 0–1 uses piece colors, 1–end falls back to the series color.
      expect(strokes, hasLength(2));
      expect(strokes.first.stroke!.color, red);
      expect(strokes.last.stroke!.color, isNot(red));
    });
  });
}
