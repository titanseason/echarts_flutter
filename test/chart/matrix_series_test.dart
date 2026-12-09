import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

/// Rendering contract for heatmap / scatter on `matrix` coordinates.
///
/// See `test/coord/matrix_coord_test.dart` for the expected geometry: `800 x 520` canvas +
/// `matrix-simple` inset -> column width 128 / row height 44 / data area
/// `(208, 282) - (720, 370)`, with leaf `A1/U` centered at `(272, 304)`.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    Size size = const Size(800, 520),
    EmphasisTarget? emphasisTarget,
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      emphasisTarget: emphasisTarget,
      interaction: interaction,
    );
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return builder;
  }

  Map<String, dynamic> matrixOption({
    Object? matrix,
    Object? visualMap,
    required List<Map<String, dynamic>> series,
  }) {
    return <String, dynamic>{
      'matrix': matrix ??
          <String, dynamic>{
            'x': <String, dynamic>{
              'data': <Object?>[
                <String, dynamic>{
                  'value': 'A',
                  'children': <Object?>[
                    'A1',
                    'A2',
                    <String, dynamic>{
                      'value': 'A3',
                      'children': <Object?>['A31', 'A32'],
                    },
                  ],
                },
              ],
            },
            'y': <String, dynamic>{
              'data': <Object?>['U', 'V'],
            },
            'top': 150,
            'bottom': 150,
          },
      if (visualMap != null) 'visualMap': visualMap,
      'series': series,
    };
  }

  Map<String, dynamic> heatmap(
    List<Object?> data, {
    Map<String, dynamic>? label,
    Map<String, dynamic>? itemStyle,
  }) {
    return <String, dynamic>{
      'type': 'heatmap',
      'coordinateSystem': 'matrix',
      'data': data,
      if (label != null) 'label': label,
      if (itemStyle != null) 'itemStyle': itemStyle,
    };
  }

  Map<String, dynamic> scatter(
    List<Object?> data, {
    Object? symbolSize,
    Map<String, dynamic>? label,
  }) {
    return <String, dynamic>{
      'type': 'scatter',
      'coordinateSystem': 'matrix',
      'data': data,
      if (symbolSize != null) 'symbolSize': symbolSize,
      if (label != null) 'label': label,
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

  List<String> idsIn(Element? root) {
    if (root == null) return const <String>[];
    final ids = <String>[];
    if (root.id != null) ids.add(root.id!);
    for (final child in root.children) {
      ids.addAll(idsIn(child));
    }
    return ids;
  }

  /// Data-area rectangle (the renderer root group's clip rectangle; the series layer's outer group is not clipped).
  Rect bodyOf(ChartBuilder builder, ChartScene scene) {
    final rendered = seriesRoot(scene)!.children.single as GroupElement;
    final clip = rendered.clipRect;
    expect(clip, isNotNull);
    expect(clip, builder.matrix!.bodyRect);
    return clip!;
  }

  group('visualMap controller suppression', () {
    test('empty visualMap list does not warn', () {
      final messages = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
        originalDebugPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      final option = matrixOption(
        visualMap: <Object?>[],
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(builder.visualMapLayout, isNull);
      expect(
        messages.any((message) => message.contains('matrix series')),
        isFalse,
      );
    });

    test('visualMap show:false does not warn', () {
      final messages = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
        originalDebugPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      final option = matrixOption(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'show': false,
          'min': 0,
          'max': 10,
        },
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(builder.visualMapLayout, isNull);
      expect(
        messages.any((message) => message.contains('matrix series')),
        isFalse,
      );
    });
  });

  group('matrix component geometry', () {
    test('dividerLineStyle reads `width` from the line style', () {
      final option = matrixOption(
        matrix: <String, dynamic>{
          'x': <String, dynamic>{
            'data': <Object?>['A1', 'A2'],
            'dividerLineStyle': <String, dynamic>{
              'width': 5,
              'color': '#FF0000',
            },
          },
          'y': <String, dynamic>{
            'data': <Object?>['U'],
          },
          'left': 0,
          'top': 0,
          'right': 0,
          'bottom': 0,
        },
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final dividers = [
        for (final path in pathsIn(backgroundRoot(scene)))
          if (path.stroke?.color == const Color(0xFFFF0000)) path,
      ];
      expect(dividers, hasLength(1));
      expect(dividers.single.strokeWidth, 5);
      // Horizontal divider lines land on the data area's top edge.
      expect(dividers.single.path.getBounds().center.dy,
          closeTo(builder.matrix!.bodyRect.top, 1e-9));
    });
  });

  group('chart builder integration', () {
    test('builds matrix coord and no cartesian axes for a matrix-only option',
        () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));

      expect(builder.matrix, isNotNull);
      expect(builder.matrix!.columnCount, 4);
      expect(builder.cartesianFor(0), isNull);
      // The background is the matrix component: no cartesian axis elements.
      final background = backgroundRoot(scene);
      expect(background, isNotNull);
      expect(idsIn(background), isNot(contains('axisLine')));
      expect(idsIn(background), isNot(contains('splitLine')));
      // Header labels: x's A / A1 / A2 / A3 / A31 / A32 + y's U / V.
      final labels = <String>[
        for (final text in textsIn(background)) text.spec.text,
      ];
      expect(labels, containsAll(<String>['A', 'A1', 'A31', 'U', 'V']));
    });

    test('item emphasis lifts the cell fill and reports changed', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
            <Object?>['A2', 'U', 20],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final base = pathsIn(seriesRoot(scene)).first.fill!.color;

      final result = builder.rebuildSeries(
        EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
        progress: 1,
      );
      expect(result.changed, isTrue);
      final lifted = pathsIn(seriesRoot(scene)).first.fill!.color;
      expect(lifted, isNot(base));
    });

    test('hiding the matrix series keeps the matrix background', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(
        option,
        interaction: const ChartInteractionState(hiddenSeries: <int>{0}),
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(seriesRoot(scene), isNull);
      final background = backgroundRoot(scene);
      expect(background, isNotNull);
      // Headers / grid lines remain: the matrix background is not part of the hidden series.
      expect(pathsIn(background), isNotEmpty);
      expect(
        textsIn(background).map((text) => text.spec.text),
        contains('A1'),
      );
    });

    test('non-zero matrixIndex is rejected', () {
      final matrix = <String, dynamic>{
        'x': <String, dynamic>{
          'data': <Object?>['A'],
        },
        'y': <String, dynamic>{
          'data': <Object?>['U'],
        },
      };
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'matrix': matrix,
          'series': <Object?>[
            <String, dynamic>{
              'type': 'heatmap',
              'coordinateSystem': 'matrix',
              'matrixIndex': 1,
              'data': <Object?>[],
            },
          ],
        }),
        throwsUnsupportedError,
      );
    });

    test('matrix series is clipped to the body rect, not the canvas', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(
        bodyOf(builder, scene),
        const Rect.fromLTRB(208, 282, 720, 370),
      );
    });

    test('declaring matrix without a matrix component fails', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'series': <Object?>[
            <String, dynamic>{
              'type': 'heatmap',
              'coordinateSystem': 'matrix',
              'data': <Object?>[],
            },
          ],
        }),
        throwsUnsupportedError,
      );
    });

    test('only heatmap / scatter are supported on matrix', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'matrix': <String, dynamic>{
            'x': <String, dynamic>{
              'data': <Object?>['A'],
            },
            'y': <String, dynamic>{
              'data': <Object?>['U'],
            },
          },
          'series': <Object?>[
            <String, dynamic>{
              'type': 'line',
              'coordinateSystem': 'matrix',
              'data': <Object?>[],
            },
          ],
        }),
        throwsUnsupportedError,
      );
    });

    test('mixing matrix with cartesian series is rejected', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[]),
        ],
      )..addAll(<String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b'],
          },
          'yAxis': <String, dynamic>{},
          'series': <Object?>[
            <String, dynamic>{
              'type': 'line',
              'data': <Object?>[1, 2],
            },
            heatmap(<Object?>[]),
          ],
        });
      expect(
        () => builderFor(option),
        throwsUnsupportedError,
      );
    });
  });

  group('heatmap on matrix', () {
    test('draws one rect per cell at the matrix cell geometry', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
            <Object?>['A1', 'V', 20],
            <Object?>['A2', 'U', 30],
            <Object?>['A31', 'V', 40],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final rects = [
        for (final path in pathsIn(seriesRoot(scene))) path.path.getBounds(),
      ];

      expect(rects, hasLength(4));
      expect(rects[0], const Rect.fromLTRB(208, 282, 336, 326));
      expect(rects[1], const Rect.fromLTRB(208, 326, 336, 370));
      expect(rects[2], const Rect.fromLTRB(336, 282, 464, 326));
      expect(rects[3], const Rect.fromLTRB(464, 326, 592, 370));
      expect(rects[1].center, const Offset(272, 348));
    });

    test('non-leaf x label merges the descendant columns', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A3', 'V', 60],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final rect = pathsIn(seriesRoot(scene)).single.path.getBounds();
      expect(rect, const Rect.fromLTRB(464, 326, 720, 370));
      expect(rect.center, const Offset(592, 348));
    });

    test('continuous visualMap colors the cells (explicit inRange.color)', () {
      final option = matrixOption(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 80,
          'dimension': 2,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#FFFFFF'],
          },
        },
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 0],
            <Object?>['A2', 'U', 80],
            <Object?>['A31', 'U', 40],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final colors = [
        for (final path in pathsIn(seriesRoot(scene))) path.fill!.color,
      ];
      expect(colors[0], const Color(0xFF000000));
      expect(colors[1], const Color(0xFFFFFFFF));
      // 40 / 80 = 0.5 -> mid-gray.
      expect(colors[2].red, closeTo(128, 1));
      expect(colors[2].green, closeTo(128, 1));
      expect(colors[2].blue, closeTo(128, 1));
    });

    test('continuous visualMap opacity maps intervals on matrix cells', () {
      final option = matrixOption(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 80,
          'dimension': 2,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#FFFFFF'],
            'opacity': const <num>[0.25, 1],
          },
        },
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 0],
            <Object?>['A2', 'U', 80],
            <Object?>['A31', 'U', 40],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final opacities = [
        for (final path in pathsIn(seriesRoot(scene))) path.opacity,
      ];
      expect(opacities[0], closeTo(0.25, 1e-9));
      expect(opacities[1], closeTo(1.0, 1e-9));
      expect(opacities[2], closeTo(0.625, 1e-9));
    });

    test('omitted inRange uses the default gradientColor ramp', () {
      final option = matrixOption(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 80,
          'dimension': 2,
        },
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 0],
            <Object?>['A2', 'U', 80],
            <Object?>['A31', 'U', 40],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final colors = [
        for (final path in pathsIn(seriesRoot(scene))) path.fill!.color,
      ];
      // ECharts `VisualMapModel.completeVisualOption` injects `gradientColor` when `inRange` is unconfigured
      // (default [#D4DCF7, #5070DD]); it must not fall back to the series color.
      const low = Color(0xFFD4DCF7);
      const high = Color(0xFF5070DD);
      expect(colors[0], low);
      expect(colors[1], high);
      expect(colors[2], Color.lerp(low, high, 0.5));
    });

    test('labels show the value centred in each cell', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(
            <Object?>[
              <Object?>['A1', 'U', 10],
              <Object?>['A2', 'U', 20.5],
            ],
            label: <String, dynamic>{'show': true},
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final labels = textsIn(seriesRoot(scene));
      expect(labels.map((text) => text.spec.text), <String>['10', '20.5']);
      // Labels anchor on cell centers (inside).
      final box = labels.first.boundingRect;
      expect(box.center.dx, closeTo(272, 0.5));
      expect(box.center.dy, closeTo(304, 0.5));
    });

    test('label.formatter string template supports {b} and {c}', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(
            <Object?>[
              <Object?>['A1', 'U', 10],
            ],
            label: <String, dynamic>{
              'show': true,
              'formatter': '{b}: {c}',
            },
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final labels = textsIn(seriesRoot(scene));
      expect(labels.single.spec.text, 'A1, U: 10');
    });

    test('itemStyle borderColor / borderWidth reach the cell strokes', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(
            <Object?>[
              <Object?>['A1', 'U', 10],
            ],
            itemStyle: <String, dynamic>{
              'borderColor': '#FF0000',
              'borderWidth': 2,
            },
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final path = pathsIn(seriesRoot(scene)).single;
      expect(path.stroke!.color, const Color(0xFFFF0000));
      expect(path.strokeWidth, 2);
    });

    test('registers a SeriesPoint per cell with pixel / name / value', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
            <Object?>['A3', 'V', 60],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final points = builder.interaction!.points;
      expect(points, hasLength(2));
      expect(points[0].pixel, const Offset(272, 304));
      expect(points[0].dataName, 'A1, U');
      expect(points[0].value, 10);
      expect(points[1].pixel, const Offset(592, 348));
      expect(points[1].value, 60);
    });

    test('item tooltip shows the matrix label and value', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final point = builder.interaction!.points.single;
      final content = buildItemTooltip(
        model: builder.interaction!,
        point: point,
        option: option,
      );
      expect(content, isNotNull);
      expect(content!.rows.single.name, 'A1, U');
      expect(content.rows.single.value, '10');
    });

    test('malformed / unknown data is skipped without throwing', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            <Object?>['A1'],
            <Object?>['A1', 'U'],
            <Object?>[null, 'U', 1],
            <Object?>['A1', null, 1],
            <Object?>['ZZ', 'U', 1],
            <Object?>['A1', 'U', 'oops'],
            <Object?>[double.nan, 'U', 1],
            <Object?>[double.infinity, 'U', 1],
            <Object?>['A1', 'U', 1],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(pathsIn(seriesRoot(scene)), hasLength(1));
      expect(builder.interaction!.points, hasLength(1));
    });

    test('numeric ordinals resolve to leaves and non-leaves', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(<Object?>[
            // 2 = A31 (leaf index), 4 = A (non-leaf, covering all four columns).
            <Object?>[2, 0, 10],
            <Object?>[4, 1, 20],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final rects = [
        for (final path in pathsIn(seriesRoot(scene))) path.path.getBounds(),
      ];
      expect(rects[0], const Rect.fromLTRB(464, 282, 592, 326));
      expect(rects[1], const Rect.fromLTRB(208, 326, 720, 370));
    });

    test('scatter-only matrix draws the horizontal visualMap controller', () {
      final option = matrixOption(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 10,
          'orient': 'horizontal',
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#FFFFFF'],
          },
        },
        series: <Map<String, dynamic>>[
          scatter(<Object?>[
            <Object?>['A1', 'U', 0],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(builder.visualMapLayout, isNotNull);
      expect(builder.visualMapLayout!.horizontal, isTrue);
    });

    test('itemStyle.color is used when there is no visualMap', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          heatmap(
            <Object?>[
              <Object?>['A1', 'U', 10],
            ],
            itemStyle: <String, dynamic>{'color': '#123456'},
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(
        pathsIn(seriesRoot(scene)).single.fill!.color,
        const Color(0xFF123456),
      );
    });
  });

  group('scatter on matrix', () {
    test('centres one symbol per point in its cell', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          scatter(<Object?>[
            <Object?>['A1', 'U', 10],
            <Object?>['A3', 'V', 60],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final symbols = pathsIn(seriesRoot(scene));
      expect(symbols, hasLength(2));
      expect(symbols[0].path.getBounds().center, const Offset(272, 304));
      expect(symbols[1].path.getBounds().center, const Offset(592, 348));
      // Default symbolSize 10 -> a 10 x 10 circle.
      expect(symbols[0].path.getBounds().width, closeTo(10, 1e-6));
      expect(symbols[0].path.getBounds().height, closeTo(10, 1e-6));
    });

    test('symbolSize list controls width / height', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': 'matrix',
            'symbol': 'rect',
            'symbolSize': <int>[20, 8],
            'data': <Object?>[
              <Object?>['A1', 'U', 10],
            ],
          },
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final bounds = pathsIn(seriesRoot(scene)).single.path.getBounds();
      expect(bounds.width, closeTo(20, 1e-6));
      expect(bounds.height, closeTo(8, 1e-6));
    });

    test('continuous visualMap colors the symbols by value', () {
      final option = matrixOption(
        visualMap: <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 10,
          'dimension': 2,
          'inRange': <String, dynamic>{
            'color': <String>['#000000', '#FFFFFF'],
          },
        },
        series: <Map<String, dynamic>>[
          scatter(<Object?>[
            <Object?>['A1', 'U', 0],
            <Object?>['A2', 'U', 10],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final colors = [
        for (final symbol in pathsIn(seriesRoot(scene))) symbol.fill!.color,
      ];
      expect(colors[0], const Color(0xFF000000));
      expect(colors[1], const Color(0xFFFFFFFF));
    });

    test('registers SeriesPoints and draws labels inside the cells', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          scatter(
            <Object?>[
              <Object?>['A1', 'U', 10],
            ],
            label: <String, dynamic>{
              'show': true,
              'formatter': '{c}',
            },
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final point = builder.interaction!.points.single;
      expect(point.pixel, const Offset(272, 304));
      expect(point.dataName, 'A1, U');
      expect(point.value, 10);
      final label = textsIn(seriesRoot(scene)).single;
      expect(label.spec.text, '10');
      expect(label.boundingRect.center.dx, closeTo(272, 0.5));
    });

    test('label.formatter string template supports {b} and {c}', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          scatter(
            <Object?>[
              <Object?>['A1', 'U', 10],
            ],
            label: <String, dynamic>{
              'show': true,
              'formatter': '{b}: {c}',
            },
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(textsIn(seriesRoot(scene)).single.spec.text, 'A1, U: 10');
    });

    test('data item label overrides the series label', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          scatter(
            <Object?>[
              <String, dynamic>{
                'value': <Object?>['A1', 'U', 10],
                'label': <String, dynamic>{
                  'show': true,
                  'formatter': '{b}: {c}',
                  'position': 'right',
                  'color': '#ABCDEF',
                },
              },
            ],
            label: <String, dynamic>{
              'show': true,
              'formatter': '{c}',
              'position': 'inside',
            },
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final label = textsIn(seriesRoot(scene)).single;
      expect(label.spec.text, 'A1, U: 10');
      expect(label.spec.style.color, const Color(0xFFABCDEF));
      // right: the text's left edge lands right of the anchor, vertically centered.
      expect(label.offset.dx, greaterThan(272));
      expect(label.boundingRect.center.dy, closeTo(304, 0.5));
    });

    test('data item label show:false hides the series label', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          scatter(
            <Object?>[
              <String, dynamic>{
                'value': <Object?>['A1', 'U', 10],
                'label': <String, dynamic>{'show': false},
              },
            ],
            label: <String, dynamic>{
              'show': true,
              'formatter': '{c}',
            },
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(textsIn(seriesRoot(scene)), isEmpty);
    });

    test('unknown labels / missing components are skipped', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          scatter(<Object?>[
            <Object?>['A1', 'U'],
            <Object?>['ZZ', 'U', 1],
            <Object?>['A1', 'U', null],
            <Object?>['A1', 'U', 2],
          ]),
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(pathsIn(seriesRoot(scene)), hasLength(1));
      expect(builder.interaction!.points, hasLength(1));
    });

    test('symbol: none draws no geometry', () {
      final option = matrixOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'coordinateSystem': 'matrix',
            'symbol': 'none',
            'data': <Object?>[
              <Object?>['A1', 'U', 10],
            ],
          },
        ],
      );
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      expect(pathsIn(seriesRoot(scene)), isEmpty);
    });
  });

  group('official fixtures', () {
    test('MATRIX-01 fixture draws six labelled cells', () {
      final option = jsonDecode(
        File('example/assets/options/MATRIX-01.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final rects = [
        for (final path in pathsIn(seriesRoot(scene))) path.path.getBounds(),
      ];
      expect(rects, hasLength(6));
      // The value 60 of A3 / V covers the two columns A31+A32.
      expect(
        rects.last,
        const Rect.fromLTRB(464, 326, 720, 370),
      );
      final labels = [
        for (final text in textsIn(seriesRoot(scene))) text.spec.text,
      ];
      expect(
        labels,
        <String>['10', '20', '30', '40', '50', '60'],
      );
      expect(builder.interaction!.points, hasLength(6));
    });

    test('MATRIX-02 fixture draws the 36-cell lower triangle', () {
      final option = jsonDecode(
        File('example/assets/options/MATRIX-02.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(800, 520));
      final rects = [
        for (final path in pathsIn(seriesRoot(scene))) path.path.getBounds(),
      ];
      expect(rects, hasLength(36));
      expect(builder.matrix!.columnCount, 8);
      expect(builder.matrix!.rowCount, 8);
      // The first cell X1/Y1 sits at the data area's top-left corner.
      final body = builder.matrix!.bodyRect;
      // Element path coordinates are float32; comparisons use 1e-3.
      expect(rects.first.left, closeTo(body.left, 1e-3));
      expect(rects.first.top, closeTo(body.top, 1e-3));
      expect(builder.interaction!.points, hasLength(36));
      expect(builder.interaction!.points[1].value, closeTo(-0.896, 1e-3));
    });
  });
}
