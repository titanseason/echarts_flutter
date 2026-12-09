import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/parallel_series.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

/// Geometry / data-robustness contract for the `parallel` series + `parallelAxis`.
///
/// **Where the expected values come from**: `parallel` inset 0 on all sides, `400 x 300` canvas, 4 axes
/// (3 value axes `0..100` + 1 axis with 4 categories). Axis spacing `400 / 3 ≈ 133.333`;
/// a value `v` maps to pixel `y = 300 - v / 100 * 300`; categories are positioned by **band center**,
/// so index `i` maps to pixel `y = 300 - (i + 0.5) / 4 * 300` (`Excellent` at the bottom,
/// `Bad` at the top).
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    EmphasisTarget? emphasisTarget,
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      emphasisTarget: emphasisTarget,
    );
  }

  Map<String, dynamic> axes() => <String, dynamic>{
        'parallel': <String, dynamic>{
          'left': 0,
          'top': 0,
          'right': 0,
          'bottom': 0,
        },
        'parallelAxis': <Map<String, dynamic>>[
          <String, dynamic>{'dim': 0, 'name': 'Price', 'min': 0, 'max': 100},
          <String, dynamic>{
            'dim': 1,
            'name': 'Net Weight',
            'min': 0,
            'max': 100,
          },
          <String, dynamic>{'dim': 2, 'name': 'Amount', 'min': 0, 'max': 100},
          <String, dynamic>{
            'dim': 3,
            'name': 'Score',
            'type': 'category',
            'data': <String>['Excellent', 'Good', 'OK', 'Bad'],
          },
        ],
      };

  Map<String, dynamic> parallelOption(
    List<Map<String, dynamic>> series, {
    Map<String, dynamic>? parallel,
    List<Map<String, dynamic>>? parallelAxis,
  }) {
    final base = axes();
    return <String, dynamic>{
      ...base,
      if (parallel != null)
        'parallel': <String, dynamic>{
          ...(base['parallel'] as Map<String, dynamic>),
          ...parallel,
        },
      if (parallelAxis != null) 'parallelAxis': parallelAxis,
      'series': series,
    };
  }

  Map<String, dynamic> rowSeries(
    List<Object?> data, {
    String name = 'p',
    Map<String, dynamic>? lineStyle,
  }) {
    return <String, dynamic>{
      'type': 'parallel',
      'name': name,
      'data': data,
      if (lineStyle != null) 'lineStyle': lineStyle,
    };
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  GroupElement? backgroundRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.background) as GroupElement?;

  List<PathElement> pathsIn(Element? root) {
    if (root == null) return const <PathElement>[];
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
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

  /// Build and return (builder, scene).
  ({ChartBuilder builder, ChartScene scene}) build2(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
    EmphasisTarget? emphasisTarget,
  }) {
    final scene = ChartScene();
    final builder = builderFor(option, emphasisTarget: emphasisTarget)
      ..buildInto(scene, size);
    return (builder: builder, scene: scene);
  }

  /// A line with a `series:{i}:item:{j}` id (visible path + transparent hit stroke).
  List<PathElement> itemPaths(Element? root, int seriesIndex, int dataIndex) {
    final id = 'series:$seriesIndex:item:$dataIndex';
    return <PathElement>[
      for (final path in pathsIn(root))
        if (path.id == id) path,
    ];
  }

  group('layout', () {
    test('axes are laid out evenly and keep declaration order', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[0, 0, 0, 'Excellent'],
        ]),
      ]));
      final coord = result.builder.parallel;
      expect(coord, isNotNull);
      expect(coord!.axisCount, 4);
      expect(coord.rect, const Rect.fromLTWH(0, 0, 400, 300));
      for (var i = 0; i < 4; i++) {
        expect(coord.axisAt(i)!.x, closeTo(i * 400 / 3, 1e-9));
      }
      expect(
        <String?>[for (final axis in coord.axes) axis.model.name],
        <String>['Price', 'Net Weight', 'Amount', 'Score'],
      );
      expect(coord.axisAt(3)!.isCategory, isTrue);
      expect(coord.axisAt(0)!.isCategory, isFalse);
    });

    test('left / right / top / bottom insets move the axis rect', () {
      final result = build2(parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[0, 0, 0, 'Excellent'],
          ]),
        ],
        parallel: <String, dynamic>{
          'left': '10%',
          'right': 40,
          'top': 30,
          'bottom': '20%',
        },
      ));
      final rect = result.builder.parallel!.rect;
      expect(rect.left, closeTo(40, 1e-9));
      expect(rect.top, closeTo(30, 1e-9));
      expect(rect.right, closeTo(360, 1e-9));
      expect(rect.bottom, closeTo(240, 1e-9));
    });

    test('a single axis sits on the left edge instead of dividing by zero', () {
      final result = build2(<String, dynamic>{
        'parallel': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0
        },
        'parallelAxis': <Map<String, dynamic>>[
          <String, dynamic>{'dim': 0, 'name': 'only', 'min': 0, 'max': 10},
        ],
        'series': <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[5],
          ]),
        ],
      });
      final coord = result.builder.parallel!;
      expect(coord.axisCount, 1);
      expect(coord.axisAt(0)!.x, 0);
      expect(coord.toPixel(0, 5)!.dy, closeTo(150, 1e-9));
    });

    test('a single parallelAxis object is accepted', () {
      final model = ChartModel.parse(<String, dynamic>{
        'parallel': <String, dynamic>{'left': 0, 'right': 0},
        'parallelAxis': <String, dynamic>{'dim': 0, 'name': 'only'},
        'series': <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[5],
          ]),
        ],
      });
      expect(model.parallel!.axes, hasLength(1));
      expect(model.parallel!.axes.first.name, 'only');
    });

    test('parallelAxis missing infers one value axis per data dimension', () {
      final model = ChartModel.parse(<String, dynamic>{
        'parallel': <String, dynamic>{'left': 0, 'right': 0},
        'series': <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[1, 2, 3, 4, 5],
          ]),
        ],
      });
      expect(model.parallel!.axes, hasLength(5));
      expect(
          model.parallel!.axes.map((axis) => axis.dim), <int>[0, 1, 2, 3, 4]);
    });

    test('parallel-only option builds no cartesian axes', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[0, 0, 0, 'Excellent'],
        ]),
      ]));
      final background = backgroundRoot(result.scene);
      final paths = pathsIn(background);
      expect(paths, isNotEmpty);
      // Only parallel axis lines (vertical). Cartesian axes would introduce a horizontal axisLine (width > 0).
      final axisLines =
          paths.where((path) => path.id == 'axisLine').toList(growable: false);
      expect(axisLines, hasLength(4));
      for (final line in axisLines) {
        expect(line.path.getBounds().width, closeTo(0, 1e-9));
        expect(line.path.getBounds().height, closeTo(300, 1e-9));
      }
    });
  });

  group('axis mapping', () {
    test('value axes map 0..100 to bottom..top', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[0, 0, 0, 'Excellent'],
        ]),
      ]));
      final coord = result.builder.parallel!;
      expect(coord.toPixel(0, 0)!.dy, closeTo(300, 1e-9));
      expect(coord.toPixel(0, 50)!.dy, closeTo(150, 1e-9));
      expect(coord.toPixel(0, 100)!.dy, closeTo(0, 1e-9));
      // Numeric strings are parsed as numbers.
      expect(coord.toPixel(0, '25')!.dy, closeTo(225, 1e-9));
    });

    test('category axis maps labels to band centres', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[0, 0, 0, 'Excellent'],
        ]),
      ]));
      final coord = result.builder.parallel!;
      // 4 categories positioned by band center: t = (i + 0.5) / 4.
      expect(coord.toPixel(3, 'Excellent')!.dy, closeTo(262.5, 1e-9));
      expect(coord.toPixel(3, 'Good')!.dy, closeTo(187.5, 1e-9));
      expect(coord.toPixel(3, 'OK')!.dy, closeTo(112.5, 1e-9));
      expect(coord.toPixel(3, 'Bad')!.dy, closeTo(37.5, 1e-9));
      // Numeric indices work too; unknown categories / out-of-range / fractional indices return null (safely skipped).
      expect(coord.toPixel(3, 2)!.dy, closeTo(112.5, 1e-9));
      expect(coord.toPixel(3, 'Unknown'), isNull);
      expect(coord.toPixel(3, 9), isNull);
      expect(coord.toPixel(3, -1), isNull);
      expect(coord.toPixel(3, 1.5), isNull);
      expect(coord.toPixel(3, null), isNull);
      // Tick lines are drawn on band boundaries (count + 1).
      expect(
          coord.axisAt(3)!.categoryBoundaries, <double>[0, 0.25, 0.5, 0.75, 1]);
    });

    test('category axis without data falls back to numeric indexes', () {
      final result = build2(<String, dynamic>{
        'parallel': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0
        },
        'parallelAxis': <Map<String, dynamic>>[
          <String, dynamic>{'dim': 0, 'name': 'grade', 'type': 'category'},
        ],
        'series': <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[0],
            <Object?>[1],
          ]),
        ],
      });
      final coord = result.builder.parallel!;
      expect(coord.axisAt(0)!.categoryCount, 2);
      expect(coord.toPixel(0, 0)!.dy, closeTo(225, 1e-9));
      expect(coord.toPixel(0, 1)!.dy, closeTo(75, 1e-9));
      expect(coord.toPixel(0, 5), isNull);
    });

    test('category label match wins over a numeric index', () {
      // `data` holds numeric strings: value 1 must hit label `'1'` (index 0), not be treated as
      // index 1 and drawn on the second category.
      final result = build2(<String, dynamic>{
        'parallel': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'parallelAxis': <Map<String, dynamic>>[
          <String, dynamic>{
            'dim': 0,
            'type': 'category',
            'data': <String>['1', '2', '3'],
          },
        ],
        'series': <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[1],
            <Object?>[2],
            <Object?>[3],
          ]),
        ],
      });
      final coord = result.builder.parallel!;
      // 3 categories: the centers of indices 0/1/2 are 1/6, 3/6, 5/6 -> y = 250 / 150 / 50.
      expect(coord.toPixel(0, 1)!.dy, closeTo(250, 1e-9));
      expect(coord.toPixel(0, 2)!.dy, closeTo(150, 1e-9));
      expect(coord.toPixel(0, 3)!.dy, closeTo(50, 1e-9));
      // Only when no same-named label exists does it fall back to integer-index parsing: 0 hits no label, so it is positioned by index 0.
      expect(coord.toPixel(0, 0)!.dy, closeTo(250, 1e-9));
      // Out-of-range indices are still safely skipped.
      expect(coord.toPixel(0, 9), isNull);
    });

    test('inverse axis flips the direction', () {
      final result = build2(parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[0, 0, 0, 'Excellent'],
          ]),
        ],
        parallelAxis: <Map<String, dynamic>>[
          <String, dynamic>{
            'dim': 0,
            'name': 'Price',
            'min': 0,
            'max': 100,
            'inverse': true,
          },
          <String, dynamic>{'dim': 1, 'min': 0, 'max': 100},
          <String, dynamic>{'dim': 2, 'min': 0, 'max': 100},
          <String, dynamic>{
            'dim': 3,
            'type': 'category',
            'data': <String>['Excellent', 'Good', 'OK', 'Bad'],
          },
        ],
      ));
      final coord = result.builder.parallel!;
      expect(coord.toPixel(0, 0)!.dy, closeTo(0, 1e-9));
      expect(coord.toPixel(0, 100)!.dy, closeTo(300, 1e-9));
      // Non-inverse axes are unaffected.
      expect(coord.toPixel(1, 0)!.dy, closeTo(300, 1e-9));
    });

    test('axis names respect nameLocation and inverse', () {
      final option = parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[0, 0, 0, 'Excellent'],
          ]),
        ],
        parallelAxis: <Map<String, dynamic>>[
          <String, dynamic>{
            'dim': 0,
            'name': 'bottom',
            'min': 0,
            'max': 100,
            'nameLocation': 'start',
          },
          <String, dynamic>{
            'dim': 1,
            'name': 'top',
            'min': 0,
            'max': 100,
          },
          <String, dynamic>{'dim': 2, 'min': 0, 'max': 100},
          <String, dynamic>{
            'dim': 3,
            'name': 'inverseTop',
            'type': 'category',
            'data': <String>['Excellent', 'Good', 'OK', 'Bad'],
            'inverse': true,
            'nameLocation': 'start',
          },
        ],
      );
      final result = build2(option);
      final texts = textsIn(backgroundRoot(result.scene))
          .where((text) => text.id == 'parallelAxisName')
          .toList(growable: false);
      expect(texts, hasLength(3));
      // Non-inverse + start -> below the axis bottom.
      expect(texts[0].offset.dy, greaterThan(300));
      // Non-inverse + default end -> above the axis top.
      expect(texts[1].offset.dy, lessThan(0));
      // inverse + start -> the top (start and end swap).
      expect(texts[2].offset.dy, lessThan(0));
    });
  });

  group('lines', () {
    test('each row is a polyline through every axis point', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[0, 100, 50, 'OK'],
        ]),
      ]));
      final paths = itemPaths(seriesRoot(result.scene), 0, 0);
      expect(paths, isNotEmpty);
      final bounds = paths.first.path.getBounds();
      expect(bounds.left, closeTo(0, 1e-9));
      expect(bounds.right, closeTo(400, 1e-9));
      expect(bounds.top, closeTo(0, 1e-9));
      expect(bounds.bottom, closeTo(300, 1e-9));
    });

    test('lineStyle width / color / opacity are applied', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(
          <Object?>[
            <Object?>[0, 100, 50, 'OK'],
          ],
          lineStyle: <String, dynamic>{
            'width': 4,
            'color': '#ff0000',
            'opacity': 0.5,
          },
        ),
      ]));
      final paths = itemPaths(seriesRoot(result.scene), 0, 0);
      final visible = paths.firstWhere(
        (path) => path.strokeWidth == 4,
      );
      expect(visible.strokeWidth, 4);
      expect(visible.opacity, 0.5);
      expect(visible.stroke!.color, const Color(0xFFFF0000));
      // A transparent widened hit stroke: it changes nothing on screen, only expands the hot zone to hitStrokeWidth.
      final hit = paths.firstWhere(
        (path) => path.strokeWidth == ParallelSeriesRenderer.hitStrokeWidth,
      );
      expect(hit.stroke!.strokeWidth, ParallelSeriesRenderer.hitStrokeWidth);
      expect(hit.stroke!.color.alpha, 0);
    });

    test('itemStyle.color does not consume a palette slot for the next series',
        () {
      final option = parallelOption(<Map<String, dynamic>>[
        <String, dynamic>{
          ...rowSeries(<Object?>[
            <Object?>[0, 100, 50, 'OK'],
          ]),
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
        },
        <String, dynamic>{
          'type': 'line',
          'name': 'line',
          'data': <num>[10, 20, 30],
        },
      ]);
      option['xAxis'] = <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      };
      option['yAxis'] = <String, dynamic>{'type': 'value'};
      final result = build2(option);
      final paths = pathsIn(seriesRoot(result.scene));
      final palette = ThemeModel.light.colorPalette;
      // parallel strokes follow lineStyle / the palette; itemStyle.color takes no slot.
      expect(
        paths.any((path) => path.stroke?.color == palette[0]),
        isTrue,
      );
      // A later line gets palette[1], not palette[2].
      expect(
        paths.any((path) => path.stroke?.color == palette[1]),
        isTrue,
      );
      expect(
        paths.any((path) => path.stroke?.color == palette[2]),
        isFalse,
      );
    });

    test('multiple rows / series each get a stable item id', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(
          <Object?>[
            <Object?>[0, 0, 0, 'Excellent'],
            <Object?>[100, 100, 100, 'Bad'],
          ],
          name: 'A',
        ),
        rowSeries(
          <Object?>[
            <Object?>[50, 50, 50, 'Good'],
          ],
          name: 'B',
        ),
      ]));
      final root = seriesRoot(result.scene);
      expect(itemPaths(root, 0, 0), isNotEmpty);
      expect(itemPaths(root, 0, 1), isNotEmpty);
      expect(itemPaths(root, 1, 0), isNotEmpty);
      expect(result.builder.interaction!.points, hasLength(3));
      expect(
        <int>[
          for (final point in result.builder.interaction!.points)
            point.seriesIndex,
        ],
        <int>[0, 0, 1],
      );
    });

    test('malformed rows are skipped without failing the chart', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          null,
          <Object?>[],
          <Object?>[1],
          <Object?>[1, 'not-a-number', 3, 'Good'],
          <Object?>[1, 2, 3, 'Unknown'],
          <Object?>[10, 20, 30, 'Good'],
          <String, dynamic>{
            'value': <Object?>[40, 50, 60, 'OK'],
          },
        ]),
      ]));
      final root = seriesRoot(result.scene);
      expect(itemPaths(root, 0, 5), isNotEmpty);
      expect(itemPaths(root, 0, 6), isNotEmpty);
      for (final index in <int>[0, 1, 2, 3, 4]) {
        expect(itemPaths(root, 0, index), isEmpty, reason: 'row $index');
      }
      expect(result.builder.interaction!.points, hasLength(2));
    });

    test('empty data draws axes but no rows', () {
      final result = build2(parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[]),
      ]));
      expect(pathsIn(seriesRoot(result.scene)), isEmpty);
      expect(result.builder.interaction!.points, isEmpty);
      final axisLines = pathsIn(backgroundRoot(result.scene))
          .where((path) => path.id == 'axisLine');
      expect(axisLines, hasLength(4));
    });
  });

  group('category / extent', () {
    test('extent shrinks when a legend-hidden series is excluded', () {
      final option = parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[0, 0, 0, 'Excellent'],
          <Object?>[10, 10, 10, 'Good'],
        ]),
        rowSeries(<Object?>[
          <Object?>[1000, 1000, 1000, 'Bad'],
        ]),
      ]);
      final model = ChartModel.parse(option);
      final full = model.parallelExtents.first;
      expect(full.max, 1000);
      final shrunk = model.parallelExtentsExcluding(<int>{1}).first;
      expect(shrunk.max, 10);
    });

    test('explicit min / max beat the data extent', () {
      final model = ChartModel.parse(parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[10, 10, 10, 'Good'],
          ]),
        ],
        parallelAxis: <Map<String, dynamic>>[
          <String, dynamic>{'dim': 0, 'min': 0, 'max': 200},
          <String, dynamic>{'dim': 1},
          <String, dynamic>{'dim': 2},
          <String, dynamic>{
            'dim': 3,
            'type': 'category',
            'data': <String>['Excellent', 'Good', 'OK', 'Bad'],
          },
        ],
      ));
      final result = build2(parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[10, 10, 10, 'Good'],
          ]),
        ],
        parallelAxis: <Map<String, dynamic>>[
          <String, dynamic>{'dim': 0, 'min': 0, 'max': 200},
          <String, dynamic>{'dim': 1},
          <String, dynamic>{'dim': 2},
          <String, dynamic>{
            'dim': 3,
            'type': 'category',
            'data': <String>['Excellent', 'Good', 'OK', 'Bad'],
          },
        ],
      ));
      expect(model.parallelExtents.first.max, 10);
      final coord = result.builder.parallel!;
      expect(coord.axisAt(0)!.scale.max, 200);
      expect(coord.toPixel(0, 0)!.dy, closeTo(300, 1e-9));
    });
  });

  group('interaction', () {
    test('one point per row with axis names and formatted values', () {
      final option = parallelOption(<Map<String, dynamic>>[
        rowSeries(
          <Object?>[
            <Object?>[12.5, 100, 82, 'Good'],
          ],
          name: 'row',
        ),
      ]);
      final result = build2(option);
      final points = result.builder.interaction!.points;
      expect(points, hasLength(1));
      final point = points.first;
      expect(point.seriesType, 'parallel');
      expect(point.seriesName, 'row');
      expect(point.dimensionTexts, <String>['12.5', '100', '82', 'Good']);
      // The anchor is on the first axis.
      expect(point.pixel.dx, closeTo(0, 1e-9));

      final content = buildItemTooltip(
        model: result.builder.interaction!,
        point: point,
        option: option,
      );
      expect(content, isNotNull);
      expect(content!.title, 'row');
      expect(
        <String>[for (final row in content.rows) row.name],
        <String>['Price', 'Net Weight', 'Amount', 'Score'],
      );
      expect(
        <String>[for (final row in content.rows) row.value],
        <String>['12.5', '100', '82', 'Good'],
      );
    });

    test('emphasis activates the targeted row and dims the others', () {
      final option = parallelOption(<Map<String, dynamic>>[
        <String, dynamic>{
          ...rowSeries(
            <Object?>[
              <Object?>[0, 0, 0, 'Excellent'],
              <Object?>[100, 100, 100, 'Bad'],
            ],
            lineStyle: <String, dynamic>{'width': 2, 'opacity': 0.4},
          ),
          'emphasis': <String, dynamic>{
            'lineStyle': <String, dynamic>{'width': 6},
          },
        },
      ]);
      final result = build2(
        option,
        emphasisTarget: EmphasisTarget.item(seriesIndex: 0, dataIndex: 1),
      );
      final target = itemPaths(seriesRoot(result.scene), 0, 1)
          .firstWhere((path) => path.opacity > 0.1);
      final other = itemPaths(seriesRoot(result.scene), 0, 0)
          .firstWhere((path) => path.opacity <= 0.1);
      // Target row: bolded to emphasis.lineStyle.width and raised to activeOpacity.
      expect(target.strokeWidth, 6);
      expect(target.opacity, closeTo(1, 1e-9));
      // Other rows: keep their original width, lowered to inactiveOpacity (default 0.05).
      expect(other.strokeWidth, 2);
      expect(other.opacity, closeTo(0.05, 1e-9));
    });
  });

  group('unsupported / invalid', () {
    test('parallel series without a parallel component fails explicitly', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'series': <Map<String, dynamic>>[rowSeries(<Object?>[])],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('multiple parallel components fail explicitly', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'parallel': <Map<String, dynamic>>[
            <String, dynamic>{},
            <String, dynamic>{},
          ],
          'series': <Map<String, dynamic>>[rowSeries(<Object?>[])],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('vertical layout fails explicitly at build time', () {
      final option = parallelOption(
        <Map<String, dynamic>>[rowSeries(<Object?>[])],
        parallel: <String, dynamic>{'layout': 'vertical'},
      );
      final scene = ChartScene();
      expect(
        () => builderFor(option).buildInto(scene, const Size(400, 300)),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('parallelIndex != 0 fails explicitly', () {
      final option = parallelOption(<Map<String, dynamic>>[
        <String, dynamic>{
          ...rowSeries(<Object?>[]),
          'parallelIndex': 1,
        },
      ]);
      final scene = ChartScene();
      expect(
        () => builderFor(option).buildInto(scene, const Size(400, 300)),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('time / log parallel axes are rejected', () {
      for (final type in <String>['time', 'log']) {
        expect(
          () => ChartModel.parse(parallelOption(
            <Map<String, dynamic>>[rowSeries(<Object?>[])],
            parallelAxis: <Map<String, dynamic>>[
              <String, dynamic>{'dim': 0, 'type': type},
            ],
          )),
          throwsA(isA<UnsupportedError>()),
          reason: type,
        );
      }
    });

    test('parallel + dataset fails explicitly', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'parallel': <String, dynamic>{},
          'dataset': <String, dynamic>{
            'source': <List<Object?>>[
              <Object?>[1, 2],
              <Object?>[3, 4],
            ],
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'parallel'},
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('parallel + dataZoom warns instead of zooming', () {
      final messages = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
        originalDebugPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = originalDebugPrint);
      final option = parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[1, 2, 3, 'Good'],
        ]),
      ]);
      option['dataZoom'] = <Map<String, dynamic>>[
        <String, dynamic>{'type': 'inside'},
      ];
      final result = build2(option);
      expect(result.builder.parallel, isNotNull);
      expect(
        messages.any((message) => message.contains('parallel axes do not '
            'support dataZoom')),
        isTrue,
      );
    });

    test('axisLabel formatter callback warns and keeps raw labels', () {
      final messages = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
        originalDebugPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = originalDebugPrint);
      final option = parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[1, 2, 3, 'Good'],
          ]),
        ],
        parallelAxis: <Map<String, dynamic>>[
          <String, dynamic>{
            'dim': 0,
            'min': 0,
            'max': 10,
            'axisLabel': <String, dynamic>{
              'formatter': (Object? value) => 'v=$value',
            },
          },
          <String, dynamic>{'dim': 1, 'min': 0, 'max': 10},
          <String, dynamic>{'dim': 2, 'min': 0, 'max': 10},
          <String, dynamic>{
            'dim': 3,
            'type': 'category',
            'data': <String>['Excellent', 'Good', 'OK', 'Bad'],
          },
        ],
      );
      final result = build2(option);
      expect(
        messages.any((message) => message.contains(
            'parallel axisLabel.formatter only supports a string template')),
        isTrue,
      );
      // The callback was not called: labels are still the original tick text.
      final labels = textsIn(backgroundRoot(result.scene))
          .where((text) => text.id == 'axisLabel')
          .toList(growable: false);
      expect(labels, isNotEmpty);
      expect(labels.any((text) => text.spec.text == '10'), isTrue);
    });

    test('visualMap show:false does not warn about missing parallel coloring',
        () {
      final messages = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
        originalDebugPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = originalDebugPrint);
      final option = parallelOption(<Map<String, dynamic>>[
        rowSeries(<Object?>[
          <Object?>[1, 2, 3, 'Good'],
        ]),
      ]);
      option['visualMap'] = <String, dynamic>{
        'show': false,
        'min': 0,
        'max': 10,
        'dimension': 0,
      };
      build2(option);
      expect(
        messages.any((message) => message.contains(
            'visualMap coloring for parallel series is not implemented')),
        isFalse,
      );
    });
  });

  group('visualMap', () {
    Map<String, dynamic> fixture() => jsonDecode(
          File('example/assets/options/PARALLEL-02.json').readAsStringSync(),
        ) as Map<String, dynamic>;

    Color? lineColor(
      ChartScene scene,
      int seriesIndex,
      int dataIndex,
    ) {
      final visible = itemPaths(
        seriesRoot(scene),
        seriesIndex,
        dataIndex,
      ).where(
        (path) => path.strokeWidth != ParallelSeriesRenderer.hitStrokeWidth,
      );
      return visible.isEmpty ? null : visible.first.stroke?.color;
    }

    test('PARALLEL-02 colors rows by visualMap dimension 2', () {
      final result = build2(fixture(), size: const Size(800, 520));
      // PM2.5: Beijing day1 = 9 -> #62A7AA, day9 = 216 -> clamped to #D94E5D;
      // Shanghai day1 = 45 -> #ACB96B. Rows of the same series have different colors.
      expect(lineColor(result.scene, 0, 0), const Color(0xFF62A7AA));
      expect(lineColor(result.scene, 0, 8), const Color(0xFFD94E5D));
      expect(lineColor(result.scene, 1, 0), const Color(0xFFACB96B));
      expect(
        lineColor(result.scene, 0, 0),
        isNot(lineColor(result.scene, 0, 8)),
      );
      // SeriesPoint matches the line color (tooltip markers are no longer fixed to the series color).
      final point = result.builder.interaction!.points.firstWhere(
        (item) => item.seriesIndex == 0 && item.dataIndex == 0,
      );
      expect(point.color, const Color(0xFF62A7AA));
    });

    test('visualMap min/max drive the continuous controller geometry', () {
      final result = build2(fixture(), size: const Size(800, 520));
      final layout = result.builder.visualMapLayout;
      expect(layout, isNotNull);
      expect(layout!.extent, (min: 0, max: 150));
      expect(layout.barRect, const Rect.fromLTWH(15, 365, 20, 140));
    });

    test('dimension defaults to the last numeric component', () {
      final option = parallelOption(
        <Map<String, dynamic>>[
          rowSeries(<Object?>[
            <Object?>[0, 10, 90, 'Good'],
            <Object?>[100, 50, 20, 'OK'],
          ]),
        ],
      );
      option['visualMap'] = <String, dynamic>{
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': <String>['#000000', '#ffffff'],
        },
      };
      final result = build2(option);
      // Default dimension = 2 (the Kind text is skipped; the third numeric component).
      expect(lineColor(result.scene, 0, 0), const Color(0xFFE6E6E6));
      expect(lineColor(result.scene, 0, 1), const Color(0xFF333333));
    });
  });
}
