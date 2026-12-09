import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/series/boxplot_series.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

/// Boxplot geometry / style / data-robustness contract.
///
/// **Where the expected values come from**: `grid` inset 0 on all sides, `400 x 300` canvas, 3 categories, value axis
/// fixed at `0..100`. Category band `400 / 3`, category center `x = 400 / 6 ≈ 66.667`;
/// box width = `min(max(band * 0.8 - 2, 7), band / 2) = 400 / 3 / 2 ≈ 66.667`,
/// half width `33.333`. `20 → y = 240`, `40 → 180`, `50 → 150`, `60 → 120`,
/// `80 → 60`, all hand-computed verifiable known pixels.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    EmphasisTarget? emphasisTarget,
    ThemeModel theme = ThemeModel.light,
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: theme,
      grid: option['grid'],
      optionOverrides: option,
      emphasisTarget: emphasisTarget,
    );
  }

  Map<String, dynamic> boxOption(
    List<Map<String, dynamic>> series, {
    Map<String, dynamic>? xAxis,
    Map<String, dynamic>? yAxis,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': xAxis ??
          <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b', 'c'],
          },
      'yAxis':
          yAxis ?? <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'series': series,
    };
  }

  Map<String, dynamic> boxSeries(
    List<Object?> data, {
    Map<String, dynamic>? itemStyle,
    String name = 'boxplot',
  }) {
    return <String, dynamic>{
      'type': 'boxplot',
      'name': name,
      if (itemStyle != null) 'itemStyle': itemStyle,
      'data': data,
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
    EmphasisTarget? emphasisTarget,
    ThemeModel theme = ThemeModel.light,
  }) {
    final scene = ChartScene();
    builderFor(
      option,
      emphasisTarget: emphasisTarget,
      theme: theme,
    ).buildInto(scene, size);
    return pathsIn(seriesRoot(scene));
  }

  // ECharts `boxWidth` defaults to `[7, 50]` in **pixels**: with a category band of 400 / 3 ≈ 133.33
  // available = band * 0.8 - 2 ≈ 104.67 is clamped by 50, so the box width is always 50.
  const double boxWidth = 50;
  const double centerX = 400 / 6;

  group('boxplot vertical geometry', () {
    test('whisker spans low..high with caps as wide as the box', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ]),
      ]));

      // Three elements per box: whiskers first (with end caps), then the box, then the median line.
      expect(paths, hasLength(3));
      final whisker = paths[0].path.getBounds();
      expect(whisker.left, closeTo(centerX - boxWidth / 2, 1e-3));
      expect(whisker.right, closeTo(centerX + boxWidth / 2, 1e-3));
      expect(whisker.top, closeTo(60, 1e-3)); // high = 80
      expect(whisker.bottom, closeTo(240, 1e-3)); // low = 20
      expect(whisker.height, closeTo(180, 1e-3));
    });

    test('box spans Q1..Q3 and is centered on the category', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ]),
      ]));

      final box = paths[1].path.getBounds();
      expect(box.left, closeTo(centerX - boxWidth / 2, 1e-3));
      expect(box.right, closeTo(centerX + boxWidth / 2, 1e-3));
      expect(box.width, closeTo(boxWidth, 1e-3));
      expect(box.top, closeTo(120, 1e-3)); // Q3 = 60
      expect(box.bottom, closeTo(180, 1e-3)); // Q1 = 40
      expect(box.height, closeTo(60, 1e-3));
    });

    test('median line is horizontal across the full box width', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ]),
      ]));

      final median = paths[2].path.getBounds();
      expect(median.height, closeTo(0, 1e-3));
      expect(median.center.dy, closeTo(150, 1e-3)); // median = 50
      expect(median.left, closeTo(centerX - boxWidth / 2, 1e-3));
      expect(median.right, closeTo(centerX + boxWidth / 2, 1e-3));
    });

    test('second category is one band to the right', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
          <num>[10, 30, 45, 55, 90],
        ]),
      ]));

      expect(paths, hasLength(6));
      expect(paths[0].path.getBounds().center.dx, closeTo(centerX, 1e-3));
      expect(paths[3].path.getBounds().center.dx, closeTo(400 / 2, 1e-3));
    });
  });

  group('boxplot multi-series layout', () {
    test('two boxplot series split the band like ECharts boxOffsetList', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ], name: 'a'),
        boxSeries(<Object?>[
          <num>[10, 30, 45, 55, 90],
        ], name: 'b'),
      ]));
      expect(paths, hasLength(6));
      // band = 400/3, available = band*0.8-2, boxGap = available/2*0.3,
      // boxWidth = (available - boxGap)/2, the two series centers at ±(boxGap+boxWidth)/2.
      const double band = 400 / 3;
      const double available = band * 0.8 - 2;
      const double gap = available / 2 * 0.3;
      const double width = (available - gap) / 2;
      const double offset = (gap + width) / 2;
      expect(width, lessThan(50)); // With two series, narrower than the single-series 50.
      expect(
        paths[1].path.getBounds().center.dx,
        closeTo(centerX - offset, 1e-3),
      );
      expect(
        paths[4].path.getBounds().center.dx,
        closeTo(centerX + offset, 1e-3),
      );
      expect(paths[1].path.getBounds().width, closeTo(width, 1e-3));
      expect(paths[4].path.getBounds().width, closeTo(width, 1e-3));
      // Whiskers / median line translate together with the box.
      expect(
        paths[0].path.getBounds().center.dx,
        closeTo(centerX - offset, 1e-3),
      );
      expect(
        paths[5].path.getBounds().center.dx,
        closeTo(centerX + offset, 1e-3),
      );
    });

    test('horizontal multi-series offsets along y', () {
      final option = boxOption(
        <Map<String, dynamic>>[
          boxSeries(<Object?>[
            <num>[20, 40, 50, 60, 80],
          ], name: 'a'),
          boxSeries(<Object?>[
            <num>[10, 30, 45, 55, 90],
          ], name: 'b'),
        ],
        xAxis: <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        yAxis: <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
      );
      final paths = pathsOf(option);
      expect(paths, hasLength(6));
      const double band = 300 / 3;
      const double available = band * 0.8 - 2;
      const double gap = available / 2 * 0.3;
      const double width = (available - gap) / 2;
      const double offset = (gap + width) / 2;
      const double centerY = 250;
      expect(
        paths[1].path.getBounds().center.dy,
        closeTo(centerY - offset, 1e-3),
      );
      expect(
        paths[4].path.getBounds().center.dy,
        closeTo(centerY + offset, 1e-3),
      );
    });
  });

  group('boxplot horizontal geometry', () {
    test('box geometry rotates with the category axis on y', () {
      final option = boxOption(
        <Map<String, dynamic>>[
          boxSeries(<Object?>[
            <num>[20, 40, 50, 60, 80],
          ]),
        ],
        xAxis: <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        yAxis: <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
      );
      final paths = pathsOf(option);

      expect(paths, hasLength(3));
      // Category band 300 / 3 = 100 -> box width 50; category 0's center y = 250.
      const centerY = 250.0;
      final whisker = paths[0].path.getBounds();
      expect(whisker.center.dy, closeTo(centerY, 1e-3));
      expect(whisker.left, closeTo(80, 1e-3)); // low = 20
      expect(whisker.right, closeTo(320, 1e-3)); // high = 80
      expect(whisker.height, closeTo(50, 1e-3)); // End caps as wide as the box

      final box = paths[1].path.getBounds();
      expect(box.center.dy, closeTo(centerY, 1e-3));
      expect(box.top, closeTo(centerY - 25, 1e-3));
      expect(box.bottom, closeTo(centerY + 25, 1e-3));
      expect(box.left, closeTo(160, 1e-3)); // Q1 = 40
      expect(box.right, closeTo(240, 1e-3)); // Q3 = 60

      final median = paths[2].path.getBounds();
      expect(median.width, closeTo(0, 1e-3));
      expect(median.center.dx, closeTo(200, 1e-3)); // median = 50
      expect(median.top, closeTo(centerY - 25, 1e-3));
      expect(median.bottom, closeTo(centerY + 25, 1e-3));
    });
  });

  group('boxplot styles', () {
    // ECharts `visualDrawType: 'stroke'`: borderColor falls back to the palette series color by default.
    final Color paletteStroke = ThemeModel.light.colorPalette.first;

    test('defaults are white fill, palette stroke, width 1', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ]),
      ]));

      expect(paths[1].fill?.color, const Color(0xFFFFFFFF));
      expect(paths[1].stroke?.color, paletteStroke);
      expect(paths[1].strokeWidth, 1);
      // Whiskers and median line are stroke-only, colored like the box stroke.
      expect(paths[0].fill, isNull);
      expect(paths[0].stroke?.color, paletteStroke);
      expect(paths[2].fill, isNull);
      expect(paths[2].stroke?.color, paletteStroke);
    });

    test('itemStyle.color only changes the fill, not the palette stroke', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <num>[20, 40, 50, 60, 80],
          ],
          itemStyle: <String, dynamic>{'color': '#ff0000'},
        ),
      ]));

      expect(paths[1].fill?.color, const Color(0xFFFF0000));
      // An explicit fill does not change the stroke: ECharts still writes the palette into the stroke.
      expect(paths[1].stroke?.color, paletteStroke);
      expect(paths[0].stroke?.color, paletteStroke);
      expect(paths[2].stroke?.color, paletteStroke);
    });

    test('dark theme also falls back to the palette stroke', () {
      final paths = pathsOf(
        boxOption(<Map<String, dynamic>>[
          boxSeries(<Object?>[
            <num>[20, 40, 50, 60, 80],
          ]),
        ]),
        theme: ThemeModel.dark,
      );

      expect(paths[1].fill?.color, const Color(0xFFFFFFFF));
      expect(paths[1].stroke?.color, ThemeModel.dark.colorPalette.first);
      expect(paths[0].stroke?.color, ThemeModel.dark.colorPalette.first);
      expect(paths[2].stroke?.color, ThemeModel.dark.colorPalette.first);
    });

    test('itemStyle color / borderColor / borderWidth are honored', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <num>[20, 40, 50, 60, 80],
          ],
          itemStyle: <String, dynamic>{
            'color': '#ff0000',
            'borderColor': '#123456',
            'borderWidth': 2,
          },
        ),
      ]));

      expect(paths[1].fill?.color, const Color(0xFFFF0000));
      expect(paths[1].stroke?.color, const Color(0xFF123456));
      expect(paths[1].strokeWidth, 2);
      expect(paths[0].stroke?.color, const Color(0xFF123456));
      expect(paths[2].stroke?.color, const Color(0xFF123456));
    });

    test('itemStyle.color does not consume a palette slot for the next series',
        () {
      final palette = ThemeModel.light.colorPalette;
      final paths = pathsIn(
        () {
          final scene = ChartScene();
          builderFor(boxOption(<Map<String, dynamic>>[
            boxSeries(
              <Object?>[
                <num>[20, 40, 50, 60, 80],
              ],
              itemStyle: <String, dynamic>{'color': '#ff0000'},
            ),
            <String, dynamic>{
              'type': 'line',
              'name': 'line',
              'data': <num>[10, 20, 30],
            },
          ])).buildInto(scene, const Size(400, 300));
          return seriesRoot(scene);
        }(),
      );
      // The boxplot stroke is still palette[0] (only the fill is overridden with explicit red).
      expect(
        paths.where((path) => path.stroke?.color == palette[0]),
        hasLength(3),
      );
      // A later line gets palette[1], instead of being pushed to 2 by the boxplot's itemStyle.color.
      expect(
        paths.any((path) => path.stroke?.color == palette[1]),
        isTrue,
      );
      expect(
        paths.any((path) => path.stroke?.color == palette[2]),
        isFalse,
      );
    });

    test('explicit borderColor does consume a palette slot', () {
      final palette = ThemeModel.light.colorPalette;
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <num>[20, 40, 50, 60, 80],
          ],
          itemStyle: <String, dynamic>{'borderColor': '#123456'},
        ),
        <String, dynamic>{
          'type': 'line',
          'name': 'line',
          'data': <num>[10, 20, 30],
        },
      ]));
      expect(
        paths.any((path) => path.stroke?.color == palette[0]),
        isTrue,
      );
      expect(
        paths.any((path) => path.stroke?.color == palette[1]),
        isFalse,
      );
    });

    test('borderWidth 0 keeps the fill and drops the stroke', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <num>[20, 40, 50, 60, 80],
          ],
          itemStyle: <String, dynamic>{'borderWidth': 0},
        ),
      ]));

      expect(paths[1].fill?.color, const Color(0xFFFFFFFF));
      expect(paths[1].stroke, isNull);
      expect(paths[0].stroke, isNull);
    });

    test('data item itemStyle overrides series style per key', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <String, dynamic>{
              'value': <num>[20, 40, 50, 60, 80],
              'itemStyle': <String, dynamic>{
                'color': '#ff0000',
                'borderColor': '#123456',
                'borderWidth': 3,
              },
            },
            <String, dynamic>{
              'value': <num>[10, 30, 45, 55, 90],
              'itemStyle': <String, dynamic>{'color': '#00ff00'},
            },
          ],
          itemStyle: <String, dynamic>{
            'color': '#0000ff',
            'borderColor': '#abcdef',
            'borderWidth': 2,
          },
        ),
      ]));
      expect(paths, hasLength(6));
      // First box: all three items overridden by the data item.
      expect(paths[1].fill?.color, const Color(0xFFFF0000));
      expect(paths[1].stroke?.color, const Color(0xFF123456));
      expect(paths[1].strokeWidth, 3);
      expect(paths[0].stroke?.color, const Color(0xFF123456));
      expect(paths[2].stroke?.color, const Color(0xFF123456));
      // Second box: only the fill is overridden; stroke / line width keep the series level.
      expect(paths[4].fill?.color, const Color(0xFF00FF00));
      expect(paths[4].stroke?.color, const Color(0xFFABCDEF));
      expect(paths[4].strokeWidth, 2);
    });

    test('data item itemStyle.color does not consume a palette slot', () {
      final palette = ThemeModel.light.colorPalette;
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <String, dynamic>{
            'value': <num>[20, 40, 50, 60, 80],
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
          },
        ]),
        <String, dynamic>{
          'type': 'line',
          'name': 'line',
          'data': <num>[10, 20, 30],
        },
      ]));
      expect(
        paths.where((path) => path.stroke?.color == palette[0]),
        hasLength(3),
      );
      expect(paths.any((path) => path.stroke?.color == palette[1]), isTrue);
      expect(paths.any((path) => path.stroke?.color == palette[2]), isFalse);
    });

    test('boxWidth number / percent / range are honored and clamped', () {
      double widthFor(Object boxWidth) {
        final series = boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ]);
        series['boxWidth'] = boxWidth;
        final paths = pathsOf(boxOption(<Map<String, dynamic>>[series]));
        return paths[1].path.getBounds().width;
      }

      // Default [7, 50] pixels: available ≈ 104.67 is clamped by 50.
      expect(BoxplotSeriesRenderer.boxWidthOf(400 / 3), 50);
      // Single value 30 -> [30, 30].
      expect(widthFor(30), closeTo(30, 1e-3));
      // '10%' converted by band: 400 / 3 * 0.1.
      expect(widthFor('10%'), closeTo(400 / 3 * 0.1, 1e-3));
      // [10, 20] -> clamped to the upper bound 20.
      expect(widthFor(<num>[10, 20]), closeTo(20, 1e-3));
      // Invalid values fall back to the default bounds instead of silently becoming 0.
      expect(widthFor('nonsense'), closeTo(50, 1e-3));
    });

    test('boxWidth bottom clamp is 7px on a narrow band', () {
      // band 10 -> available = 10 * 0.8 - 2 = 6 -> clamped to the lower bound 7.
      expect(BoxplotSeriesRenderer.boxWidthOf(10), 7);
      // band 5 -> available = 2 -> also clamped to 7.
      expect(BoxplotSeriesRenderer.boxWidthOf(5), 7);
      expect(
        BoxplotSeriesRenderer.boxWidthBounds(10, null),
        (lo: 7.0, hi: 50.0),
      );
    });

    test('boxWidth 0 draws nothing and warns once instead of failing silently',
        () {
      final messages = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
      };
      final List<PathElement> paths;
      try {
        final series = boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
        ]);
        series['boxWidth'] = 0;
        paths = pathsOf(boxOption(<Map<String, dynamic>>[series]));
        // Build again: the same key warns only once.
        pathsOf(boxOption(<Map<String, dynamic>>[series]));
      } finally {
        debugPrint = original;
      }

      expect(paths, isEmpty);
      expect(
        messages.where((message) => message.contains('boxWidth')),
        hasLength(1),
      );
    });

    test('dual value axes fail explicitly instead of drawing nothing', () {
      final option = boxOption(
        <Map<String, dynamic>>[
          boxSeries(<Object?>[
            <num>[20, 40, 50, 60, 80],
          ]),
        ],
        xAxis: <String, dynamic>{'type': 'value'},
        yAxis: <String, dynamic>{'type': 'value'},
      );

      expect(
        () => pathsOf(option),
        throwsA(
          isA<UnsupportedError>().having(
            (UnsupportedError error) => error.message,
            'message',
            contains('category base axis'),
          ),
        ),
      );
    });

    test('emphasis keeps every primitive and follows the existing color path',
        () {
      final option = boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <num>[20, 40, 50, 60, 80],
          ],
          itemStyle: <String, dynamic>{'color': '#808080'},
        ),
      ]);
      final series = option['series']! as List<Map<String, dynamic>>;
      series.first['emphasis'] = <String, dynamic>{
        'itemStyle': <String, dynamic>{'color': '#ff0000'},
      };

      final paths = pathsOf(
        option,
        emphasisTarget: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );

      expect(paths, hasLength(3));
      expect(paths[1].fill?.color, const Color(0xFFFF0000));
    });
  });

  group('boxplot data hygiene', () {
    test('malformed items are skipped and valid ones still render', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
          <num>[1, 2, 3], // Too short
          null,
          <Object?>['-', 40, 50, 60, 80], // Non-numeric component
          <num>[10, 20, 30, 40, double.nan], // Non-finite value
          42, // Not a five-tuple
        ]),
      ]));

      expect(paths, hasLength(3));
      expect(paths[1].path.getBounds().top, closeTo(120, 1e-3));
    });

    test('{value: [...]} objects are supported', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <String, dynamic>{
            'value': <num>[20, 40, 50, 60, 80],
          },
        ]),
      ]));

      expect(paths, hasLength(3));
      expect(paths[1].path.getBounds().top, closeTo(120, 1e-3));
    });

    test('empty data produces no primitives and does not throw', () {
      final paths = pathsOf(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[]),
      ]));
      expect(paths, isEmpty);
    });

    test('a non-finite first item keeps the extent finite and the build green',
        () {
      for (final Object? bad in <Object?>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        final option = boxOption(<Map<String, dynamic>>[
          boxSeries(<Object?>[
            <Object?>[bad, 850, 940, 980, 1070],
            <num>[760, 800, 845, 885, 960],
          ]),
        ]);
        final model = ChartModel.parse(option);
        final extent = model.yExtents.single;
        expect(extent.min.isFinite, isTrue);
        expect(extent.max.isFinite, isTrue);
        // Non-finite components are dropped; the row's remaining finite components still count toward the range (the axis only gets wider, never
        // clips valid data). The max comes from the first row's high = 1070, and the value axis adds a 0 baseline.
        expect(extent.min, 0);
        expect(extent.max, 1070);

        final scene = ChartScene();
        builderFor(option).buildInto(scene, const Size(400, 300));
        // Only the valid box is drawn (3 elements); dirty rows are skipped entirely.
        expect(pathsIn(seriesRoot(scene)), hasLength(3));
      }
    });

    test('boxplot is registered in the default registry', () {
      expect(
        ChartBuilder.defaultSeriesRegistry().resolve('boxplot'),
        isNotNull,
      );
    });
  });

  group('boxplot axis extents', () {
    final List<Object?> boxes = <Object?>[
      <num>[655, 850, 940, 980, 1070],
      <num>[760, 800, 845, 885, 960],
      <num>[780, 840, 855, 880, 940],
      <num>[720, 767.5, 815, 865, 920],
      <num>[740, 807.5, 810, 870, 950],
    ];
    final List<Object?> outliers = <Object?>[
      <num>[0, 650],
      <num>[2, 620],
      <num>[2, 720],
      <num>[2, 720],
      <num>[2, 950],
      <num>[2, 970],
    ];
    const List<String> categories = <String>[
      'expr 0',
      'expr 1',
      'expr 2',
      'expr 3',
      'expr 4',
    ];

    test('vertical value axis covers low..high and the outlier scatter', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': categories,
          'boundaryGap': true,
        },
        'yAxis': <String, dynamic>{'type': 'value', 'scale': true},
        'series': <Map<String, dynamic>>[
          boxSeries(boxes),
          <String, dynamic>{
            'type': 'scatter',
            'name': 'outlier',
            'data': outliers,
          },
        ],
      });

      // low min = 655, lowest outlier 620; high max = 1070.
      expect(model.yExtents.single, (min: 620, max: 1070));
      expect(model.xExtents.single, (min: 0, max: 4));
    });

    test('horizontal value axis covers low..high and the outlier scatter', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'scale': true},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': categories,
          'boundaryGap': true,
        },
        'series': <Map<String, dynamic>>[
          boxSeries(boxes),
          <String, dynamic>{
            'type': 'scatter',
            'name': 'outlier',
            'data': <Object?>[
              <num>[650, 0],
              <num>[620, 2],
              <num>[970, 2],
            ],
          },
        ],
      });

      expect(model.xExtents.single, (min: 620, max: 1070));
      expect(model.yExtents.single, (min: 0, max: 4));
    });

    test('boxplot rejects dataset materialization', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'dataset': <String, dynamic>{
            'source': <List<num>>[
              <num>[1, 2, 3, 4, 5],
            ],
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'boxplot'},
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('boxplot interaction', () {
    test('one SeriesPoint per box with all five values', () {
      final scene = ChartScene();
      final builder = builderFor(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
          <num>[10, 30, 45, 55, 90],
        ]),
      ]));
      builder.buildInto(scene, const Size(400, 300));
      final points = builder.interaction!.points
          .where((point) => point.seriesType == 'boxplot')
          .toList();

      expect(points, hasLength(2));
      expect(points[0].value, <num>[20, 40, 50, 60, 80]);
      expect(points[0].pixel.dx, closeTo(centerX, 1e-6));
      expect(points[0].pixel.dy, closeTo(150, 1e-6));
      expect(points[1].value, <num>[10, 30, 45, 55, 90]);
    });

    test('tooltip lists low / Q1 / median / Q3 / high', () {
      final option = boxOption(<Map<String, dynamic>>[
        boxSeries(
          <Object?>[
            <num>[655, 850, 940, 980, 1070],
          ],
          name: 'boxplot',
        ),
      ]);
      final scene = ChartScene();
      final builder = builderFor(option);
      builder.buildInto(scene, const Size(400, 300));
      final model = builder.interaction!;

      final content = buildItemTooltip(
        model: model,
        point: model.points.firstWhere((p) => p.seriesType == 'boxplot'),
        option: option,
      )!;

      expect(content.title, 'boxplot');
      expect(
        content.rows.map((TooltipRow row) => row.name),
        <String>['low', 'Q1', 'median', 'Q3', 'high'],
      );
      expect(
        content.rows.map((TooltipRow row) => row.value),
        <String>['655', '850', '940', '980', '1070'],
      );
    });

    test('every box carries a stable item id', () {
      final scene = ChartScene();
      builderFor(boxOption(<Map<String, dynamic>>[
        boxSeries(<Object?>[
          <num>[20, 40, 50, 60, 80],
          <num>[10, 30, 45, 55, 90],
        ]),
      ])).buildInto(scene, const Size(400, 300));

      final root = seriesRoot(scene)!;
      final ids = <String>[];
      void visit(Element element) {
        final id = element.id;
        if (id != null && id.isNotEmpty) ids.add(id);
        for (final child in element.children) {
          visit(child);
        }
      }

      visit(root);
      expect(ids, containsAll(<String>['series:0:item:0', 'series:0:item:1']));
    });
  });
}
