import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/coord/radar_coord.dart';
import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/interaction/interaction_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/series/candlestick_series.dart';
import 'package:echarts_flutter/src/series/radar_series.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Interaction model contract (SP4 Task 2).
///
/// **Invariants**
/// - All nine series register data points in `ChartBuilder.interaction`; empty / null /
///   non-finite data items are not registered, and never produce NaN anchors;
/// - Anchor conventions per the tech spec §3.3: bar-top center, sector mid-angle mid-radius, candlestick body center,
///   radar polygon centroid, pointer tip, funnel layer center;
/// - Interactive primitives carry stable ids: data items `series:{si}:item:{di}`, whole series
///   `series:{si}`;
/// - `pointsNearX` has at most one point per series; `nearestByX` takes the one with the nearest x.
void main() {
  const Size defaultSize = Size(400, 300);

  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      interaction: interaction,
    );
  }

  ({ChartBuilder builder, ChartScene scene}) buildChart(
    Map<String, dynamic> option, {
    Size size = defaultSize,
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    final builder = builderFor(option, interaction: interaction);
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return (builder: builder, scene: scene);
  }

  /// Recursively collect all non-empty ids in the primitive tree.
  Set<String> idsIn(Element? root) {
    final ids = <String>{};
    void visit(Element node) {
      final id = node.id;
      if (id != null && id.isNotEmpty) ids.add(id);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return ids;
  }

  Set<String> sceneIds(ChartScene scene) =>
      idsIn(scene.layerRoot(ChartLayer.series));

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

  Map<String, dynamic> cartesianOption(
    List<Map<String, dynamic>> series, {
    List<Object?>? categories,
    Map<String, dynamic>? xAxis,
    Map<String, dynamic>? yAxis,
  }) {
    return <String, dynamic>{
      'xAxis': xAxis ??
          <String, dynamic>{
            'type': 'category',
            'data': categories ?? const <String>['a', 'b', 'c'],
          },
      'yAxis': yAxis ?? <String, dynamic>{'type': 'value'},
      'series': series,
    };
  }

  group('nine series register interaction points', () {
    test('line: one point per non-null vertex, id on path and symbols', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'name': 'L',
          'data': <Object?>[1, null, 3],
        },
      ]));
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(2));
      expect(model.points.map((point) => point.dataIndex), <int>[0, 2]);
      expect(model.points.first.seriesType, 'line');
      expect(model.points.first.seriesName, 'L');
      expect(model.points.first.dataName, '');
      expect(model.points.first.value, 1);
      expect(model.points.last.pixel.dx, moreOrLessEquals(coord.xToPixel(2)));
      expect(model.points.last.pixel.dy, moreOrLessEquals(coord.yToPixel(3)));

      final ids = sceneIds(chart.scene);
      expect(ids, contains('series:0'));
      expect(ids, contains('series:0:item:0'));
      expect(ids, contains('series:0:item:2'));
      expect(ids, isNot(contains('series:0:item:1')));
    });

    test('line: area fill and line path share the series id', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <Object?>[1, 2, 3],
          'showSymbol': false,
          'areaStyle': <String, dynamic>{},
        },
      ]));

      final paths = elementsById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0',
      );
      expect(paths, hasLength(2));
      expect(paths.every((element) => element is PathElement), isTrue);
      expect(chart.builder.interaction!.points, hasLength(3));
    });

    test('bar: anchor sits at the value end centre', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'name': 'B',
          'data': <Object?>[10, 20, 30],
        },
      ]));
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(3));
      final point = model.points[2];
      expect(point.value, 30);
      expect(point.pixel.dx, moreOrLessEquals(coord.xToPixel(2)));
      expect(point.pixel.dy, moreOrLessEquals(coord.yToPixel(30)));

      final rect = elementById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0:item:2',
      )! as PathElement;
      expect(point.color, rect.fill!.color);
      expect(point.pixel.dy, moreOrLessEquals(rect.path.getBounds().top));
      expect(point.pixel.dx, moreOrLessEquals(rect.path.getBounds().center.dx));
    });

    test('bar: horizontal anchor follows the value direction', () {
      final chart = buildChart(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <Object?>[10, -20],
          },
        ],
      });
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(2));
      expect(model.points.first.pixel.dx, moreOrLessEquals(coord.xToPixel(10)));
      expect(model.points.first.pixel.dy, moreOrLessEquals(coord.yToPixel(0)));
      expect(model.points.last.pixel.dx, moreOrLessEquals(coord.xToPixel(-20)));
      expect(chart.builder.interaction!.points.last.value, -20);
    });

    test('bar: negative vertical anchor sits at the value tip', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[10, -20],
        },
      ], categories: const <String>[
        'a',
        'b'
      ]));
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(2));
      final negative = model.points.last;
      expect(negative.value, -20);
      expect(negative.pixel.dx, moreOrLessEquals(coord.xToPixel(1)));
      expect(negative.pixel.dy, moreOrLessEquals(coord.yToPixel(-20)));

      final rect = elementById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(negative.pixel.dy, moreOrLessEquals(rect.path.getBounds().bottom));
    });

    test('pie: anchor at mid-angle / mid-radius with percent', () {
      final chart = buildChart(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'name': 'P',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'a', 'value': 25},
              <String, dynamic>{'name': 'b', 'value': 75},
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;

      expect(model.points, hasLength(2));
      final first = model.points.first;
      expect(first.dataName, 'a');
      expect(first.value, 25);
      expect(first.percent, moreOrLessEquals(25));
      // 400x300 canvas: center (200,150), outer radius 75; the first sector sweeps 90° clockwise from 12 o'clock,
      // mid-angle -45°, mid-radius 37.5.
      const midAngle = -math.pi / 4;
      expect(first.pixel.dx, moreOrLessEquals(200 + math.cos(midAngle) * 37.5));
      expect(first.pixel.dy, moreOrLessEquals(150 + math.sin(midAngle) * 37.5));
      expect(model.points.last.percent, moreOrLessEquals(75));

      expect(sceneIds(chart.scene), contains('series:0:item:1'));
      // Non-cartesian series do not join the nearest-x lookup.
      expect(model.pointsNearX(200), isEmpty);
    });

    test('scatter: anchor at the symbol centre', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'name': 'S',
          'data': <Object?>[4, 5, 6],
        },
      ]));
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(model.points[i].pixel.dx, moreOrLessEquals(coord.xToPixel(i)));
        expect(model.points[i].pixel.dy,
            moreOrLessEquals(coord.yToPixel(4.0 + i)));
      }

      final symbol = elementById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(model.points[1].color, symbol.fill!.color);
      final bounds = symbol.path.getBounds();
      expect(bounds.center.dx,
          moreOrLessEquals(model.points[1].pixel.dx, epsilon: 1e-3));
      expect(bounds.center.dy,
          moreOrLessEquals(model.points[1].pixel.dy, epsilon: 1e-3));
    });

    test('heatmap: anchor at the cell centre, value is the cell value', () {
      final chart = buildChart(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['low', 'high'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <Object?>[
              <Object?>[0, 0, 5],
              <Object?>[1, 1, 9],
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(2));
      expect(model.points.first.pixel, coord.toPixel(0, 0));
      expect(model.points.first.value, 5);
      expect(model.points.last.pixel, coord.toPixel(1, 1));
      expect(model.points.last.value, 9);
      expect(model.points.first.dataName, '');

      final cell = elementById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0:item:1',
      )! as PathElement;
      expect(cell.path.getBounds().center, model.points.last.pixel);
      expect(model.points.last.color, cell.fill!.color);
    });

    test('candlestick: four-value payload, anchor at body centre', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'candlestick',
          'name': 'K',
          'data': <Object?>[
            <num>[1, 2, 0, 3],
            <num>[2, 1, 0, 3],
          ],
        },
      ]));
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;

      expect(model.points, hasLength(2));
      final first = model.points.first;
      expect(first.value, isA<List<num>>());
      expect(first.value, <num>[1, 2, 0, 3]);
      expect(first.pixel.dx, moreOrLessEquals(coord.xToPixel(0)));
      expect(
        first.pixel.dy,
        moreOrLessEquals((coord.yToPixel(1) + coord.yToPixel(2)) / 2),
      );
      expect(first.color, CandlestickSeriesRenderer.defaultUpColor);
      expect(
          model.points.last.color, CandlestickSeriesRenderer.defaultDownColor);

      final candle = elementById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      );
      expect(candle, isA<GroupElement>());
    });

    test('radar: centroid anchor plus per-dimension values', () {
      final chart = buildChart(<String, dynamic>{
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'a', 'max': 10},
            <String, dynamic>{'name': 'b', 'max': 10},
            <String, dynamic>{'name': 'c', 'max': 10},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'name': 'R',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'row',
                'value': <num>[1, 2, 3],
              },
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;

      expect(model.points, hasLength(1));
      final point = model.points.single;
      expect(point.value, isNull);
      expect(point.dimensions, <num>[1, 2, 3]);
      expect(point.dataName, 'row');

      final coord = RadarCoord(
        center: const Offset(200, 150),
        radius: 75,
        indicatorCount: 3,
        startAngle: math.pi / 2,
      );
      final vertices = RadarSeriesRenderer.vertices(
        coord: coord,
        values: const <num>[1, 2, 3],
        maxes: const <num>[10, 10, 10],
      );
      final centroid = Offset(
        vertices.map((vertex) => vertex.dx).reduce((a, b) => a + b) /
            vertices.length,
        vertices.map((vertex) => vertex.dy).reduce((a, b) => a + b) /
            vertices.length,
      );
      expect(point.pixel.dx, moreOrLessEquals(centroid.dx));
      expect(point.pixel.dy, moreOrLessEquals(centroid.dy));

      expect(sceneIds(chart.scene), contains('series:0:item:0'));
    });

    test('gauge: pointer tip anchor for every valid item', () {
      final chart = buildChart(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'name': 'G',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'speed', 'value': 50},
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;

      expect(model.points, hasLength(1));
      final point = model.points.single;
      expect(point.value, 50);
      expect(point.dataName, 'speed');
      // Radius = min(400,300)/2*75% = 112.5; pointer length 60% = 67.5; 50% points straight up.
      expect(point.pixel.dx, moreOrLessEquals(200));
      expect(point.pixel.dy, moreOrLessEquals(150 - 67.5));

      expect(
        elementById(
          chart.scene.layerRoot(ChartLayer.series),
          'series:0:item:0',
        ),
        isA<GroupElement>(),
      );
    });

    test('funnel: null and non-positive items register no points', () {
      final chart = buildChart(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'funnel',
            'data': <Object?>[
              null,
              <String, dynamic>{'name': 'five', 'value': 5},
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;

      expect(model.points, hasLength(1));
      expect(model.points.single.dataIndex, 1);
      expect(model.points.single.value, 5);
      expect(model.points.single.dataName, 'five');

      final skipped = buildChart(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'funnel',
            'data': <Object?>[0, -2, '-', 5],
          },
        ],
      }).builder.interaction!;
      expect(skipped.points, hasLength(1));
      expect(skipped.points.single.dataIndex, 3);
    });

    test('funnel: layer centre anchor plus share percent', () {
      final chart = buildChart(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'funnel',
            'name': 'F',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'a', 'value': 1},
              <String, dynamic>{'name': 'b', 'value': 3},
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;

      expect(model.points, hasLength(2));
      final byIndex = <int, SeriesPoint>{
        for (final point in model.points) point.dataIndex: point,
      };
      final first = byIndex[0]!;
      final second = byIndex[1]!;
      expect(first.dataName, 'a');
      expect(first.value, 1);
      expect(first.percent, moreOrLessEquals(25));
      expect(second.percent, moreOrLessEquals(75));
      // Draw area (80,60)-(320,235), each of the two layers 87.5 high, centered by default.
      expect(first.pixel.dx, moreOrLessEquals(200));
      expect(first.pixel.dy, moreOrLessEquals(147.5 + 87.5 / 2));
      expect(second.pixel.dy, moreOrLessEquals(60 + 87.5 / 2));

      final layer = elementById(
        chart.scene.layerRoot(ChartLayer.series),
        'series:0:item:0',
      )! as PathElement;
      expect(first.color, layer.fill!.color);
    });
  });

  group('InteractionModel lookup', () {
    late ChartBuilder builder;

    setUp(() {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[10, 20, 30],
        },
      ]));
      builder = chart.builder;
    });

    test('itemAt hit and miss', () {
      final model = builder.interaction!;
      expect(model.itemAt(0, 1)!.dataIndex, 1);
      expect(model.itemAt(0, 1)!.value, 20);
      expect(model.itemAt(0, 99), isNull);
      expect(model.itemAt(4, 0), isNull);
      expect(model.itemAt(-1, 0), isNull);
    });

    test('small point sets build the item index eagerly', () {
      expect(builder.interaction!.hasItemIndex, isTrue);
    });

    test('large point sets defer the item index until first itemAt', () {
      const points = 5000;
      final model = InteractionModel(
        points: <SeriesPoint>[
          for (var i = 0; i < points; i++)
            SeriesPoint(
              seriesIndex: 0,
              dataIndex: i,
              seriesType: 'line',
              seriesName: 'L',
              dataName: '',
              value: i,
              pixel: Offset(i.toDouble(), 0),
              color: const Color(0xFF0000FF),
            ),
        ],
        cartesian: null,
        plotRect: Rect.zero,
        chartRect: Rect.zero,
        series: <SeriesModel>[],
      );

      expect(model.points, hasLength(points));
      expect(model.hasItemIndex, isFalse);

      final point = model.itemAt(0, 4999)!;
      expect(point.dataIndex, 4999);
      expect(point.value, 4999);
      expect(model.hasItemIndex, isTrue);

      // The second call reuses the same cache; semantics unchanged.
      expect(model.itemAt(0, 4999), same(point));
      expect(model.itemAt(0, 5000), isNull);
      expect(model.itemAt(-1, 0), isNull);
    });

    test('scene hit test resolves the interactive id through parents', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[10, 20, 30],
        },
      ]));
      final point = chart.builder.interaction!.itemAt(0, 1)!;
      final hit = chart.scene.hitTest(point.pixel + const Offset(0, 8));

      expect(hit, isNotNull);
      expect(nearestInteractionId(hit), 'series:0:item:1');
    });

    test('nearestByX picks the nearest series within tolerance', () {
      final chart = buildChart(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 3,
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <Object?>[
              <num>[2.9, 5],
            ],
          },
          <String, dynamic>{
            'type': 'line',
            'data': <Object?>[
              <num>[2.95, 5],
              <num>[3, 6],
            ],
          },
        ],
      });
      final model = chart.builder.interaction!;
      final coord = chart.builder.cartesian!;
      final pixelX = coord.xToPixel(3);

      final near = model.pointsNearX(pixelX);
      expect(near, hasLength(2));
      expect(near.map((point) => point.seriesIndex).toSet(), <int>{0, 1});
      expect(model.nearestByX(pixelX)!.seriesIndex, 1);
      expect(model.nearestByX(pixelX)!.dataIndex, 1);

      expect(model.nearestByX(pixelX + 50, tolerance: 24), isNull);
      expect(model.nearestByX(pixelX + 50, tolerance: 60)!.seriesIndex, 1);
      expect(model.nearestByX(pixelX - 20, tolerance: 1), isNull);
    });

    test('pointsNearX ignores points clipped outside the plot rect', () {
      final chart = buildChart(
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'value',
            'min': 0,
            'max': 100,
          },
          'yAxis': <String, dynamic>{'type': 'value'},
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
        },
        interaction: const ChartInteractionState(zoomStart: 50, zoomEnd: 100),
      );
      final model = chart.builder.interaction!;
      final plot = chart.builder.plotRect;

      expect(model.points, hasLength(2));
      // x=47 is outside the 50..100 window but only about 20px from the plot's left edge: the old implementation treated it
      // as a "near the left edge" point and returned it; now it must be filtered out by plotRect.
      final clipped = model.points.first;
      expect(clipped.pixel.dx, lessThan(plot.left));
      expect((clipped.pixel.dx - plot.left).abs(), lessThan(24));
      expect(model.pointsNearX(plot.left), isEmpty);

      // Points inside the window can still hit.
      final inside = model.points.last;
      expect(inside.pixel.dx, greaterThan(plot.left));
      expect(model.pointsNearX(inside.pixel.dx).single.dataIndex, 1);
    });
  });

  group('InteractionCollector', () {
    SeriesPoint pointAt(Offset pixel) => SeriesPoint(
          seriesIndex: 0,
          dataIndex: 0,
          seriesType: 'line',
          seriesName: 'L',
          dataName: '',
          value: 1,
          pixel: pixel,
          color: const Color(0xFF0000FF),
        );

    test('drops non-finite anchors and exposes an unmodifiable list', () {
      final collector = InteractionCollector()..add(pointAt(Offset.zero));
      expect(collector.points, hasLength(1));

      collector.add(pointAt(const Offset(double.nan, 0)));
      collector.add(pointAt(const Offset(0, double.infinity)));
      expect(collector.points, hasLength(1));
      expect(
        () => collector.points.add(pointAt(Offset.zero)),
        throwsUnsupportedError,
      );
    });
  });

  group('interaction id parsing', () {
    test('parseSeriesItem accepts item ids only', () {
      final parsed = parseSeriesItem('series:2:item:15')!;
      expect(parsed.seriesIndex, 2);
      expect(parsed.dataIndex, 15);

      expect(parseSeriesItem(null), isNull);
      expect(parseSeriesItem(''), isNull);
      expect(parseSeriesItem('series:2'), isNull);
      expect(parseSeriesItem('legend:0'), isNull);
      expect(parseSeriesItem('series:x:item:1'), isNull);
      expect(parseSeriesItem('series:2:item:'), isNull);
      expect(parseSeriesItem('series:2:item:1:extra'), isNull);
      expect(parseSeriesItem('series:-1:item:0'), isNull);
    });

    test('parseSeries accepts whole-series ids only', () {
      expect(parseSeries('series:0'), 0);
      expect(parseSeries('series:42'), 42);

      expect(parseSeries(null), isNull);
      expect(parseSeries(''), isNull);
      expect(parseSeries('series:'), isNull);
      expect(parseSeries('series:2:item:1'), isNull);
      expect(parseSeries('legend:0'), isNull);
      expect(parseSeries('series:-1'), isNull);
    });

    test('generated ids round-trip through the parsers', () {
      final parsed = parseSeriesItem(seriesItemId(3, 7))!;
      expect(parsed.seriesIndex, 3);
      expect(parsed.dataIndex, 7);
      expect(parseSeries(seriesId(3)), 3);
    });
  });
}
