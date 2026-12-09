import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rect_batch_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Rendering contract for heatmap + continuous visualMap (SP3 Task 8).
///
/// **Invariants**
/// - One rectangle per `[x, y, value]` item, its center strictly equal to `CartesainCoord.toPixel`;
/// - Cell size = category band; `boundaryGap: false` degrades to plot side length / cell count;
/// - `visualMap.inRange.color` linearly interpolates between two colors; out-of-range values clamp to the endpoint colors;
/// - Without a visualMap the series color is used.
///
/// **Where the expected values come from**: `grid` inset 0 on all sides, `400 x 300` canvas, 2 categories per axis:
/// band `200 x 150`, category centers `x = 100 / 300`, `y = 225 / 75`, hand-computable.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
  }

  /// Two category axes + no inset: pixel coordinates are hand-computable.
  Map<String, dynamic> heatmapOption(
    List<Map<String, dynamic>> series, {
    Map<String, dynamic>? visualMap,
    bool boundaryGap = true,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'boundaryGap': boundaryGap,
        'data': const <String>['c0', 'c1'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'boundaryGap': boundaryGap,
        'data': const <String>['r0', 'r1'],
      },
      if (visualMap != null) 'visualMap': visualMap,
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

  List<PathElement> rectsOf(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
  }) {
    final scene = ChartScene();
    builderFor(option).buildInto(scene, size);
    return pathsIn(seriesRoot(scene));
  }

  Map<String, dynamic> seriesWith(List<Object?> data) =>
      <String, dynamic>{'type': 'heatmap', 'data': data};

  group('heatmap cells', () {
    test('2x2 grid produces 4 rects at hand-computed band centers', () {
      final rects = rectsOf(
        heatmapOption(<Map<String, dynamic>>[
          seriesWith(<List<num>>[
            <num>[0, 0, 1],
            <num>[1, 0, 2],
            <num>[0, 1, 3],
            <num>[1, 1, 4],
          ]),
        ]),
      );

      expect(rects, hasLength(4));
      for (final rect in rects) {
        final bounds = rect.path.getBounds();
        // ECharts `HeatmapView` adds a +0.5px seam fix to the width and height of a cartesian heatmap.
        expect(bounds.width, closeTo(200.5, 1e-9));
        expect(bounds.height, closeTo(150.5, 1e-9));
      }
      final centers = <Offset>[
        for (final rect in rects) rect.path.getBounds().center,
      ];
      expect(centers[0], const Offset(100, 225));
      expect(centers[1], const Offset(300, 225));
      expect(centers[2], const Offset(100, 75));
      expect(centers[3], const Offset(300, 75));
    });

    test('boundaryGap:false falls back to plot extent / cell count', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 1],
              <num>[1, 0, 2],
              <num>[0, 1, 3],
              <num>[1, 1, 4],
            ]),
          ],
          boundaryGap: false,
        ),
      );

      expect(rects, hasLength(4));
      for (final rect in rects) {
        final bounds = rect.path.getBounds();
        expect(bounds.width, closeTo(200.5, 1e-9));
        expect(bounds.height, closeTo(150.5, 1e-9));
      }
    });

    test('value axes derive cell size from distinct coordinates', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'series': <Map<String, dynamic>>[
          seriesWith(<List<num>>[
            <num>[0, 0, 1],
            <num>[100, 0, 2],
            <num>[0, 100, 3],
            <num>[100, 100, 4],
          ]),
        ],
      };

      final rects = rectsOf(option);
      expect(rects, hasLength(4));
      // 2 distinct x / y values -> 400/2 x 300/2, each plus a +0.5px seam fix.
      for (final rect in rects) {
        final bounds = rect.path.getBounds();
        expect(bounds.width, closeTo(200.5, 1e-9));
        expect(bounds.height, closeTo(150.5, 1e-9));
      }
    });

    test('malformed items are skipped without throwing', () {
      final rects = rectsOf(
        heatmapOption(<Map<String, dynamic>>[
          seriesWith(<Object?>[
            <num>[0, 0, 1],
            null,
            <Object?>[0, 1],
            <Object?>[1, '-', 2],
            <Object?>[1, 1, '-'],
            <Object?>['x', 1, 2],
          ]),
        ]),
      );

      expect(rects, hasLength(1));
    });

    test('heatmap is registered in the default registry', () {
      expect(
        ChartBuilder.defaultSeriesRegistry().resolve('heatmap'),
        isNotNull,
      );
    });
  });

  test('small 2x2 heatmap never uses the batch primitive', () {
    final scene = ChartScene();
    builderFor(
      heatmapOption(<Map<String, dynamic>>[
        seriesWith(<List<num>>[
          <num>[0, 0, 1],
          <num>[1, 0, 2],
          <num>[0, 1, 3],
          <num>[1, 1, 4],
        ]),
      ]),
    ).buildInto(scene, const Size(400, 300));

    final batches = <RectBatchElement>[];
    void walk(Element? element) {
      if (element == null) return;
      if (element is RectBatchElement) batches.add(element);
      for (final child in element.children) {
        walk(child);
      }
    }

    walk(seriesRoot(scene));
    expect(batches, isEmpty);
    expect(pathsIn(seriesRoot(scene)), hasLength(4));
  });

  group('visualMap colors', () {
    Map<String, dynamic> rampVisualMap() => <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': const <String>['#000000', '#ffffff'],
          },
        };

    test('color changes with value on a two-color ramp', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 0],
              <num>[1, 0, 50],
              <num>[0, 1, 100],
            ]),
          ],
          visualMap: rampVisualMap(),
        ),
      );

      final colors = <Color>[for (final rect in rects) rect.fill!.color];
      expect(colors[0], const Color(0xFF000000));
      expect(colors[2], const Color(0xFFFFFFFF));
      expect(
        colors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5),
      );
      // All three must really differ, to rule out a fake implementation where "value changes but color does not".
      expect(colors[0], isNot(colors[1]));
      expect(colors[1], isNot(colors[2]));
    });

    test('seriesIndex targets only the addressed series', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'heatmap',
              'itemStyle': <String, dynamic>{'color': '#ff0000'},
              'data': <List<num>>[
                <num>[0, 0, 0],
                <num>[1, 0, 100],
              ],
            },
            <String, dynamic>{
              'type': 'heatmap',
              'itemStyle': <String, dynamic>{'color': '#00ff00'},
              'data': <List<num>>[
                <num>[0, 0, 0],
                <num>[1, 0, 100],
              ],
            },
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'seriesIndex': 1,
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
            },
          },
        ),
      );

      // The first two belong to series 0, are not visualMap hits, and keep the series color.
      expect(rects, hasLength(4));
      expect(rects[0].fill!.color, const Color(0xFFFF0000));
      expect(rects[1].fill!.color, const Color(0xFFFF0000));
      // The last two belong to series 1 and are colored by the visualMap gradient.
      expect(rects[2].fill!.color, const Color(0xFF000000));
      expect(rects[3].fill!.color, const Color(0xFFFFFFFF));
    });

    test('values outside [min, max] clamp to endpoint colors', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, -50],
              <num>[1, 0, 150],
            ]),
          ],
          visualMap: rampVisualMap(),
        ),
      );

      expect(rects[0].fill!.color, const Color(0xFF000000));
      expect(rects[1].fill!.color, const Color(0xFFFFFFFF));
    });

    test('visualMap min/max default to 0 / 200, not the data extent', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 10],
              <num>[1, 0, 30],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
            },
          },
        ),
      );

      // ECharts `VisualMapModel.defaultOption` is fixed at 0..200; both 10 / 30 sit near
      // the low end (10/200, 30/200), no longer the old "data extremes -> black / white".
      expect(
        rects[0].fill!.color,
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 10 / 200),
      );
      expect(
        rects[1].fill!.color,
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 30 / 200),
      );
      expect(rects[0].fill!.color, isNot(const Color(0xFF000000)));
      expect(rects[1].fill!.color, isNot(const Color(0xFFFFFFFF)));
    });

    test('missing inRange uses gradientColor; explicit inRange keeps color',
        () {
      final missing = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 0],
              <num>[1, 0, 100],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
          },
        ),
      );
      // ECharts injects the theme gradientColor only when inRange is entirely defaulted.
      expect(missing[0].fill!.color, const Color(0xFFD4DCF7));
      expect(missing[1].fill!.color, const Color(0xFF5070DD));

      final explicit = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'heatmap',
              'itemStyle': <String, dynamic>{'color': '#ff0000'},
              'data': <List<num>>[
                <num>[0, 0, 0],
                <num>[1, 0, 100],
              ],
            },
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'opacity': const <num>[0.3, 1],
            },
          },
        ),
      );
      // Opacity only: no color mapping, the series color is kept.
      expect(explicit[0].fill!.color, const Color(0xFFFF0000));
      expect(explicit[1].fill!.color, const Color(0xFFFF0000));
    });

    test('inRange.opacity interval maps over the full extent', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 0],
              <num>[1, 0, 100],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
              'opacity': const <num>[0.2, 1],
            },
          },
        ),
      );

      expect(rects[0].opacity, closeTo(0.2, 1e-9));
      expect(rects[1].opacity, closeTo(1.0, 1e-9));
    });

    test('constant inRange.opacity applies to every cell', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 10],
              <num>[1, 0, 90],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
              'opacity': 0.4,
            },
          },
        ),
      );

      expect(
        <double>[for (final rect in rects) rect.opacity],
        everyElement(closeTo(0.4, 1e-9)),
      );
    });

    test('out-of-range cells default to alpha 0', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 10],
              <num>[1, 0, 90],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'range': const <num>[20, 80],
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
              'opacity': const <num>[0.2, 1],
            },
          },
        ),
      );

      // ECharts `completeInactive`: when outOfRange is unconfigured, inactive is filled in
      // color + opacity [0, 0].
      expect(
        <double>[for (final rect in rects) rect.opacity],
        everyElement(0.0),
      );
    });

    test('explicit outOfRange.opacity wins over the inactive default', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 10],
              <num>[1, 0, 90],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'continuous',
            'min': 0,
            'max': 100,
            'range': const <num>[20, 80],
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
            },
            'outOfRange': <String, dynamic>{
              'color': '#cccccc',
              'opacity': 0.45,
            },
          },
        ),
      );

      expect(
        <double>[for (final rect in rects) rect.opacity],
        everyElement(closeTo(0.45, 1e-9)),
      );
      expect(
        <Color>[for (final rect in rects) rect.fill!.color],
        everyElement(const Color(0xFFCCCCCC)),
      );
    });

    test('piecewise opacity maps by piece index and gaps default to 0', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            seriesWith(<List<num>>[
              <num>[0, 0, 0],
              <num>[1, 0, 2],
              <num>[0, 1, 5],
            ]),
          ],
          visualMap: <String, dynamic>{
            'type': 'piecewise',
            'pieces': <Object?>[
              <String, dynamic>{'min': 0, 'max': 1, 'color': 'green'},
              <String, dynamic>{'gt': 1, 'max': 2, 'color': 'red'},
            ],
            'inRange': <String, dynamic>{
              'opacity': const <num>[0.2, 1],
            },
          },
        ),
      );

      expect(rects[0].opacity, closeTo(0.2, 1e-9));
      expect(rects[1].opacity, closeTo(1.0, 1e-9));
      // 5 falls outside all pieces: transparent color + inactive alpha 0.
      expect(rects[2].fill!.color, const Color(0x00000000));
      expect(rects[2].opacity, 0.0);
    });

    test('piecewise visualMap colors cells by piece', () {
      final rects = rectsOf(
        heatmapOption(
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'heatmap',
              'itemStyle': <String, dynamic>{'color': '#ff0000'},
              'data': <List<num>>[
                <num>[0, 0, 1],
                <num>[1, 0, 2],
              ],
            },
          ],
          visualMap: <String, dynamic>{
            'type': 'piecewise',
            'pieces': <Object?>[
              <String, dynamic>{'min': 0, 'max': 1, 'color': 'green'},
              <String, dynamic>{'gt': 1, 'max': 2, 'color': 'red'},
            ],
          },
        ),
      );

      expect(
        <Color>[for (final rect in rects) rect.fill!.color],
        <Color>[const Color(0xFF008000), const Color(0xFFFF0000)],
      );
    });

    test('without visualMap the series color wins', () {
      final rects = rectsOf(
        heatmapOption(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <List<num>>[
              <num>[0, 0, 1],
              <num>[1, 0, 2],
            ],
          },
        ]),
      );

      expect(
        <Color>[for (final rect in rects) rect.fill!.color],
        everyElement(const Color(0xFFFF0000)),
      );
    });

    test('series color string also feeds the fallback', () {
      final rects = rectsOf(
        heatmapOption(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'color': '#00ff00',
            'data': <List<num>>[
              <num>[0, 0, 1],
            ],
          },
        ]),
      );

      expect(rects.single.fill!.color, const Color(0xFF00FF00));
    });
  });

  test('cell rects stay inside the plot with clipping disabled data', () {
    final rects = rectsOf(
      heatmapOption(<Map<String, dynamic>>[
        seriesWith(<List<num>>[
          <num>[0, 0, 1],
        ]),
      ]),
    );
    final bounds = rects.single.path.getBounds();
    // The cell center is at (100, 225); ECharts' +0.5px seam fix expands each side outward by 0.25px.
    expect(bounds.left, greaterThanOrEqualTo(-0.25));
    expect(bounds.top, greaterThanOrEqualTo(-0.25));
    expect(bounds.right, lessThanOrEqualTo(400.25));
    expect(bounds.bottom, lessThanOrEqualTo(300.25));
    expect(bounds, isNot(Rect.zero));
  });

  group('numeric axes', () {
    /// Numeric y axis + category x axis: the y range can only come from coordinate components (index 1).
    Map<String, dynamic> numericYOption(List<Object?> data) {
      return <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['c0', 'c1'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'heatmap', 'data': data},
        ],
      };
    }

    test('numeric y axis uses the y component so both cells are drawable', () {
      final option = numericYOption(<Object?>[
        <num>[0, 10, 5],
        <num>[1, 20, 7],
      ]);
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      // The range covers coordinates 10..20 (color values 5 / 7 do not join), not 0..7.
      expect(builder.model.yExtents.single, (min: 0, max: 20));

      final rects = pathsIn(seriesRoot(scene));
      expect(rects, hasLength(2));
      final plot = builder.plotRect;
      for (final rect in rects) {
        expect(
          plot.contains(rect.path.getBounds().center),
          isTrue,
          reason: 'cell centers must land inside the plot area, otherwise they are filtered out leaving a blank chart',
        );
      }
      // Larger values sit higher: 10 is below 20.
      expect(
        rects[0].path.getBounds().center.dy,
        greaterThan(rects[1].path.getBounds().center.dy),
      );
    });
  });
  test('piecewise splitNumber builds equal buckets without explicit pieces',
      () {
    final option = heatmapOption(
      <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': <Object?>[
            <Object?>[0, 0, 0],
            <Object?>[1, 0, 1],
            <Object?>[0, 1, 2],
            <Object?>[1, 1, 3],
          ],
        },
      ],
      visualMap: <String, dynamic>{
        'type': 'piecewise',
        'splitNumber': 4,
        'inRange': <String, dynamic>{
          'color': <String>['#313695', '#ffffbf', '#a50026'],
        },
      },
    );
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final colors = pathsIn(seriesRoot(scene))
        .where((path) => path.fill != null)
        .map((path) => path.fill!.color)
        .toSet();
    expect(colors.length, greaterThan(1));
  });

  test('EX-heatmap-large-piecewise: out-of-range cells are transparent', () async {
    final option = jsonDecode(
      File('example/assets/options/EX-heatmap-large-piecewise.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(800, 520));

    final data = ((option['series'] as List).first
        as Map<String, dynamic>)['data'] as List<dynamic>;
    int indexOf(num x, num y) => data.indexWhere(
          (Object? row) =>
              row is List && row.length >= 2 && row[0] == x && row[1] == y,
        );
    Color colorAt(num x, num y) {
      final index = indexOf(x, y);
      expect(index, greaterThanOrEqualTo(0), reason: '[$x, $y] missing');
      // After large data switches to batch elements there are no per-cell PathElements; colors follow the interaction-collected
      // SeriesPoint (same source as the element fill).
      final point = builder.interaction!.points.firstWhere(
        (point) => point.dataIndex == index,
      );
      return point.color;
    }

    // [58,46] = 1.00064 exceeds all pieces in 0..1 -> transparent (official white background).
    expect(colorAt(58, 46), const Color(0x00000000));
    // [100,50] = 0.25 lands in the second piece; [0,0] = 0.5 in the fourth.
    expect(colorAt(100, 50), const Color(0xFF598DC0));
    expect(colorAt(0, 0), const Color(0xFFE9F6E8));
    // The 265 negative values are likewise transparent, no longer drawn as series blue.
    final negatives = <Object?>[
      for (final Object? row in data)
        if (row is List && row.length >= 3 && (row[2] as num) < 0) row,
    ];
    expect(negatives, hasLength(265));
    for (final Object? row in negatives.take(5)) {
      final values = row! as List;
      expect(
          colorAt(values[0] as num, values[1] as num), const Color(0x00000000));
    }

    // Above, the interaction-collected SeriesPoint colors were read; here the **actually painted** pixels are verified:
    // 20k cells take batch elements, and per-cell fills must match the piecewise mapping (the I4 test gap).
    final recorder = ui.PictureRecorder();
    seriesRoot(scene)!.paint(ui.Canvas(recorder));
    final image = await recorder.endRecording().toImage(800, 520);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    List<int> painted(num x, num y) {
      final point = builder.interaction!.points
          .firstWhere((point) => point.dataIndex == indexOf(x, y));
      final px = point.pixel.dx.round().clamp(0, 799);
      final py = point.pixel.dy.round().clamp(0, 519);
      final start = (py * 800 + px) * 4;
      return bytes.sublist(start, start + 4);
    }

    // Out-of-range cells: transparent (no pixels on the canvas).
    expect(painted(58, 46), <int>[0, 0, 0, 0]);
    expect(painted(100, 50).sublist(0, 3), <int>[0x59, 0x8d, 0xc0]);
    expect(painted(0, 0).sublist(0, 3), <int>[0xe9, 0xf6, 0xe8]);
    expect(painted(0, 0)[3], 255);
  });
}
