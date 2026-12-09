import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Candlestick wick / body geometry and up-down color rendering contract (SP3 Task 9).
///
/// **Where the expected values come from**: `grid` inset 0 on all sides, `400 x 300` canvas, 3 x-axis categories,
/// y axis fixed at `0..100`. Band `400 / 3`, category center `x = 400 / 6 ≈ 66.667`,
/// body width `400 / 3 / 2 ≈ 66.667`; `20 → y = 240`, `80 → y = 60`,
/// `10 → y = 270`, `90 → y = 30`, all hand-computed verifiable known pixels.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
  }

  Map<String, dynamic> candleOption(List<Map<String, dynamic>> series) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'series': series,
    };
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

  List<PathElement> pathsOf(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
  }) {
    final scene = ChartScene();
    builderFor(option).buildInto(scene, size);
    return pathsIn(seriesRoot(scene));
  }

  Map<String, dynamic> candleSeries(
    List<Object?> data, {
    Map<String, dynamic>? itemStyle,
    Object? barWidth,
  }) {
    return <String, dynamic>{
      'type': 'candlestick',
      if (itemStyle != null) 'itemStyle': itemStyle,
      if (barWidth != null) 'barWidth': barWidth,
      'data': data,
    };
  }

  group('candlestick geometry', () {
    test('wick spans low..high and body spans open..close', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(<List<num>>[
          <num>[20, 80, 10, 90],
        ]),
      ]));

      // Two elements per candlestick: wick first, then body.
      expect(paths, hasLength(2));
      final wick = paths[0].path.getBounds();
      final body = paths[1].path.getBounds();

      const centerX = 400 / 6;
      expect(wick.width, closeTo(0, 1e-3));
      expect(wick.left, closeTo(centerX, 1e-3));
      expect(wick.top, closeTo(30, 1e-3));
      expect(wick.bottom, closeTo(270, 1e-3));
      expect(wick.height, closeTo(240, 1e-3));

      expect(body.width, closeTo(400 / 3 / 2, 1e-3));
      expect(body.left, closeTo(centerX - 400 / 3 / 4, 1e-3));
      expect(body.top, closeTo(60, 1e-3));
      expect(body.bottom, closeTo(240, 1e-3));
      expect(body.height, closeTo(180, 1e-3));
    });

    test('second category is centered one band to the right', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(<List<num>>[
          <num>[20, 80, 10, 90],
          <num>[30, 70, 20, 80],
        ]),
      ]));

      expect(paths, hasLength(4));
      expect(paths[0].path.getBounds().center.dx, closeTo(400 / 6, 1e-3));
      expect(paths[2].path.getBounds().center.dx, closeTo(400 / 2, 1e-3));
    });

    test('barWidth overrides the default half-band width', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(
          <List<num>>[
            <num>[20, 80, 10, 90],
          ],
          barWidth: '50%',
        ),
      ]));

      expect(paths[1].path.getBounds().width, closeTo(400 / 3 / 2, 1e-3));
    });

    test('horizontal layout puts the wick on the category y axis', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a'],
        },
        'series': <Map<String, dynamic>>[
          candleSeries(<Object?>[
            <num>[20, 80, 10, 90],
          ]),
        ],
      };

      final paths = pathsOf(option);
      expect(paths, hasLength(2));
      final wick = paths[0].path.getBounds();
      final body = paths[1].path.getBounds();

      // The single category is centered at y = 150; the wick runs along x from low(10) to high(90).
      expect(wick.center.dy, closeTo(150, 1e-3));
      expect(wick.left, closeTo(40, 1e-3));
      expect(wick.right, closeTo(360, 1e-3));
      // Body thickness = 300 / 2, running along x from open(20) to close(80).
      expect(body.center.dy, closeTo(150, 1e-3));
      expect(body.height, closeTo(150, 1e-3));
      expect(body.left, closeTo(80, 1e-3));
      expect(body.right, closeTo(320, 1e-3));
    });
  });

  group('candlestick colors', () {
    test('rising candle uses itemStyle.color for fill and wick', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(
          <List<num>>[
            <num>[20, 80, 10, 90],
          ],
          itemStyle: <String, dynamic>{
            'color': '#ff0000',
            'color0': '#00ff00',
          },
        ),
      ]));

      expect(paths[0].stroke?.color, const Color(0xFFFF0000));
      expect(paths[1].fill?.color, const Color(0xFFFF0000));
      expect(paths[1].stroke?.color, const Color(0xFFFF0000));
    });

    test('falling candle uses itemStyle.color0', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(
          <List<num>>[
            <num>[80, 20, 10, 90],
          ],
          itemStyle: <String, dynamic>{
            'color': '#ff0000',
            'color0': '#00ff00',
          },
        ),
      ]));

      expect(paths[0].stroke?.color, const Color(0xFF00FF00));
      expect(paths[1].fill?.color, const Color(0xFF00FF00));
      expect(paths[1].stroke?.color, const Color(0xFF00FF00));
    });

    test('default colors are the ECharts red / green pair', () {
      final rising = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(<List<num>>[
          <num>[20, 80, 10, 90],
        ]),
      ]));
      expect(rising[1].fill?.color, const Color(0xFFEB5454));

      final falling = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(<List<num>>[
          <num>[80, 20, 10, 90],
        ]),
      ]));
      expect(falling[1].fill?.color, const Color(0xFF47B262));
    });

    test('option color list does not collapse rising and falling colors', () {
      final option = candleOption(<Map<String, dynamic>>[
        candleSeries(<List<num>>[
          <num>[20, 80, 10, 90], // rising
          <num>[80, 20, 10, 90], // falling
        ]),
      ])..['color'] = const <String>['#123456'];

      final paths = pathsOf(option);
      expect(paths, hasLength(4));
      final up = paths[1].fill!.color;
      final down = paths[3].fill!.color;
      expect(up, isNot(down));
      expect(up, const Color(0xFFEB5454));
      expect(down, const Color(0xFF47B262));
    });

    test('hollow style keeps a transparent fill with an explicit border', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(
          <List<num>>[
            <num>[20, 80, 10, 90],
          ],
          itemStyle: <String, dynamic>{
            'color': 'transparent',
            'borderColor': '#123456',
            'borderWidth': 2,
          },
        ),
      ]));

      expect(paths[1].fill?.color.alpha, 0);
      expect(paths[1].stroke?.color, const Color(0xFF123456));
      expect(paths[1].strokeWidth, 2);
      expect(paths[0].stroke?.color, const Color(0xFF123456));
    });
  });

  group('candlestick clipping', () {
    test('candles are clipped to plotRect while markPoint stays unclipped', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a'],
        },
        // Narrowed to 30..70: open=20 / low=10 fall outside the lower bound, high=100 outside the upper bound.
        'yAxis': <String, dynamic>{'type': 'value', 'min': 30, 'max': 70},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'candlestick',
            'data': <Object?>[
              <num>[20, 40, 10, 100],
            ],
            'markPoint': <String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'max'},
              ],
            },
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      List<GroupElement> groupsIn(Element? root) {
        if (root == null) return const <GroupElement>[];
        final groups = <GroupElement>[];
        if (root is GroupElement) groups.add(root);
        for (final child in root.children) {
          groups.addAll(groupsIn(child));
        }
        return groups;
      }

      bool contains(Element root, Element target) {
        if (identical(root, target)) return true;
        for (final child in root.children) {
          if (contains(child, target)) return true;
        }
        return false;
      }

      final root = seriesRoot(scene)!;
      final clipped = groupsIn(root).firstWhere(
        (group) => group.clipRect != null,
      );
      expect(clipped.clipRect, builder.plotRect);

      // The data geometry is still outside the plot; paint clips it away with clipRect.
      final wick = pathsIn(clipped).first.path.getBounds();
      expect(wick.top, lessThan(builder.plotRect.top));
      expect(wick.bottom, greaterThan(builder.plotRect.bottom));

      final markPoint = groupsIn(root).firstWhere(
        (group) => group.id == 'markPoint',
      );
      expect(markPoint.clipRect, isNull);
      expect(contains(clipped, markPoint), isFalse);
    });
  });

  group('candlestick data hygiene', () {
    test('malformed items are skipped and valid ones still render', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(<Object?>[
          <num>[20, 80, 10, 90],
          <num>[1, 2, 3],
          null,
          <Object?>['-', 2, 3, 4],
          <Object?>[1, 2, 3, '-'],
          42,
        ]),
      ]));

      expect(paths, hasLength(2));
      expect(paths[1].path.getBounds().height, closeTo(180, 1e-3));
    });

    test('empty data produces no paths and does not throw', () {
      final paths = pathsOf(candleOption(<Map<String, dynamic>>[
        candleSeries(<Object?>[]),
      ]));
      expect(paths, isEmpty);
    });

    test('candlestick is registered in the default registry', () {
      expect(
        ChartBuilder.defaultSeriesRegistry().resolve('candlestick'),
        isNotNull,
      );
    });
  });
}
