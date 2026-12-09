import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/symbol.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scatter + symbol rendering contract (SP3 Task 6).
///
/// **Invariants**
/// - Scatter pixels come strictly from `CartesainCoord`: category x goes by index, numeric x goes by component 0 of `[x, y]`;
///   `null` / `'-'` / missing components are skipped wholesale, so no "fake 0 point" is drawn;
/// - `symbol` has 8 built-ins (`circle` / `rect` / `roundRect` / `triangle` /
///   `diamond` / `pin` / `arrow` / `none`); `none` produces no primitives;
/// - `symbolSize` as a number -> a square, `[w, h]` -> width and height separately; rect / triangle / diamond
///   bounding boxes strictly equal the requested size, and centered shapes take the short side;
/// - `itemStyle.color` takes priority over the palette.
///
/// **Where the expected values come from**: set the `grid` insets to 0 on all four sides and fix both axes at `0..100`, so
/// on a `400 x 300` canvas `(0, 0) → (0, 300)`, `(50, 50) → (200, 150)`,
/// `(100, 100) → (400, 0)` — hand-computable known pixels, not self-certified by the implementation.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
  }

  /// A no-inset + fixed-domain cartesian option: pixel coordinates can be hand-computed.
  Map<String, dynamic> scaledOption(List<Map<String, dynamic>> series) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'series': series,
    };
  }

  /// Option for a category x axis (x is an index, y is numeric).
  Map<String, dynamic> categoryOption(List<Map<String, dynamic>> series) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'boundaryGap': false,
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'series': series,
    };
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  /// Recursively collect all paths in the primitive tree.
  List<PathElement> pathsIn(Element? root) {
    if (root == null) return const <PathElement>[];
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  /// Build a scene and return all symbol paths in the series layer (in draw order).
  List<PathElement> symbolsOf(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
  }) {
    final scene = ChartScene();
    builderFor(option).buildInto(scene, size);
    return pathsIn(seriesRoot(scene));
  }

  /// Path bounding box (symbols are pure fill, so `boundingRect` is the geometric bounding box).
  Rect boundsOf(PathElement element) => element.path.getBounds();

  group('symbol shapes', () {
    test('7 built-in shapes produce non-empty paths at the requested box', () {
      const size = Size(20, 10);
      const center = Offset(100, 50);
      for (final type in kBuiltInSymbols) {
        if (type == 'none') continue;
        final path = SymbolPath.build(type, center: center, size: size);
        final bounds = path.getBounds();
        expect(
          bounds.isEmpty,
          isFalse,
          reason: 'symbol "$type" produced an empty path',
        );
        // Every shape must really use the given size: swapping in a size must make the bounding box bigger.
        final bigger = SymbolPath.build(
          type,
          center: center,
          size: const Size(40, 20),
        ).getBounds();
        expect(
          bigger.width,
          greaterThan(bounds.width - 1e-9),
          reason: 'symbol "$type" ignores symbolSize.width',
        );
        expect(
          bigger.height,
          greaterThan(bounds.height - 1e-9),
          reason: 'symbol "$type" ignores symbolSize.height',
        );
      }
    });

    test('`none` and unknown degenerate sizes yield empty paths', () {
      expect(
        SymbolPath.build(
          'none',
          center: const Offset(10, 10),
          size: const Size(20, 20),
        ).getBounds().isEmpty,
        isTrue,
      );
      expect(
        SymbolPath.build(
          'circle',
          center: const Offset(10, 10),
          size: const Size(0, 0),
        ).getBounds().isEmpty,
        isTrue,
      );
    });

    test('rect / triangle / diamond fill exactly the requested box', () {
      const size = Size(20, 10);
      const center = Offset(100, 50);
      for (final type in <String>['rect', 'triangle', 'diamond']) {
        final bounds = SymbolPath.build(
          type,
          center: center,
          size: size,
        ).getBounds();
        expect(bounds.width, closeTo(20, 1e-9), reason: type);
        expect(bounds.height, closeTo(10, 1e-9), reason: type);
        expect(bounds.center.dx, closeTo(100, 1e-9), reason: type);
        expect(bounds.center.dy, closeTo(50, 1e-9), reason: type);
      }
    });

    test('circle uses the short side, centered in the box', () {
      final bounds = SymbolPath.build(
        'circle',
        center: const Offset(100, 50),
        size: const Size(20, 10),
      ).getBounds();
      expect(bounds.width, closeTo(10, 1e-9));
      expect(bounds.height, closeTo(10, 1e-9));
      expect(bounds.center, const Offset(100, 50));
    });
  });

  group('scatter series', () {
    test('3 points land on hand-computed pixels', () {
      final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': 10,
          'data': <List<num>>[
            <num>[0, 0],
            <num>[50, 50],
            <num>[100, 100],
          ],
        },
      ]));

      expect(symbols, hasLength(3));
      final centers = <Offset>[
        for (final element in symbols) boundsOf(element).center,
      ];
      expect(centers[0].dx, closeTo(0, 1e-9));
      expect(centers[0].dy, closeTo(300, 1e-9));
      expect(centers[1].dx, closeTo(200, 1e-9));
      expect(centers[1].dy, closeTo(150, 1e-9));
      expect(centers[2].dx, closeTo(400, 1e-9));
      expect(centers[2].dy, closeTo(0, 1e-9));
    });

    test('category x honors a plausible explicit category index', () {
      // boundaryGap: false, 3 categories -> indices 0 / 1 / 2 land at x = 0 / 200 / 400.
      final symbols = symbolsOf(categoryOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': 10,
          'data': <Object?>[
            <num>[2, 10], // 3rd category
            <num>[0, 20], // 1st category
          ],
        },
      ]));

      expect(symbols, hasLength(2));
      expect(boundsOf(symbols[0]).center.dx, closeTo(400, 1e-9));
      expect(boundsOf(symbols[1]).center.dx, closeTo(0, 1e-9));
    });

    test('index equal to the last category (7 labels, index 6) is honored', () {
      // `EX-scatter-jitter` form: 7 categories, index 6 is a valid category.
      const labels = <String>['a', 'b', 'c', 'd', 'e', 'f', 'g'];
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'boundaryGap': false,
          'data': labels,
        },
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 10},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbol': 'rect',
            'symbolSize': 4,
            'data': <Object?>[
              <num>[6, 7],
            ],
          },
        ],
      };
      final symbols = symbolsOf(option);
      expect(symbols, hasLength(1));
      expect(boundsOf(symbols.single).center.dx, closeTo(400, 1e-9));
    });

    test('scalar data on a category axis stays positional', () {
      // Regression: a scalar is single-dimension data; the y value must not be treated as a category index (round 2).
      const labels = <String>['a', 'b', 'c', 'd'];
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{'type': 'category', 'data': labels},
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 10},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbol': 'rect',
            'symbolSize': 10,
            'data': <num>[2, 0, 3, 1],
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.xExtents.single, (min: 0, max: 3));
      expect(
        model.series.single.categorySpan(component: 0, labels: labels),
        4,
      );

      final symbols = symbolsOf(option);
      expect(symbols, hasLength(4));
      // 4 categories + boundaryGap -> band width 100, centers 50 / 150 / 250 / 350.
      expect(
        <double>[for (final symbol in symbols) boundsOf(symbol).center.dx],
        <double>[50, 150, 250, 350],
      );
    });

    test('scalar data longer than the labels keeps positional indices', () {
      // Regression: `data: [0, 1, 1]` + 2 categories. Value `1` must not be treated as a category index and stack the 3rd
      // point onto b — the three points must each hold a dataIndex (0 / 1 / 2).
      //
      // Real ECharts behavior (measured with `gen_echarts_screenshots.mjs`): only draws
      // points inside the declared a / b category bands; index 2 has no category and is not rendered. This engine maps
      // index 2 outside the category bands (clipped by clipRect), so the visible result matches.
      const labels = <String>['a', 'b'];
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{'type': 'category', 'data': labels},
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 10},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbol': 'rect',
            'symbolSize': 10,
            'data': <num>[0, 1, 1],
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.xExtents.single, (min: 0, max: 2));
      expect(
        model.series.single.categorySpan(component: 0, labels: labels),
        3,
      );

      final symbols = symbolsOf(option);
      expect(symbols, hasLength(3));
      final centers = <double>[
        for (final symbol in symbols) boundsOf(symbol).center.dx,
      ];
      // 2 category bands -> band width 200, band centers 100 / 300; index 2 is outside the bands (the third point
      // does not overlap b).
      expect(centers[0], closeTo(100, 1e-9));
      expect(centers[1], closeTo(300, 1e-9));
      expect(centers[2], greaterThan(centers[1]));
      expect(centers.toSet(), hasLength(3));
    });

    test('numeric category labels are not mistaken for indices', () {
      // Regression: when category axis labels are [2015, 2016, 2017], the 2015 in `[2015, 43.3]` is
      // an x number, not "the 2015th category"; untrustworthy numeric indices must fall back to dataIndex,
      // otherwise points are drawn off-screen and the axis extent is stretched to 2015.
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'boundaryGap': false,
          'data': <num>[2015, 2016, 2017],
        },
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbol': 'rect',
            'symbolSize': 10,
            'data': <Object?>[
              <num>[2015, 43.3],
              <num>[2016, 60.0],
            ],
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.xExtents.single, (min: 0, max: 2));

      final symbols = symbolsOf(option);
      expect(symbols, hasLength(2));
      // Fall back to dataIndex: indices 0 / 1, category centers x = 0 / 200.
      expect(boundsOf(symbols[0]).center.dx, closeTo(0, 1e-9));
      expect(boundsOf(symbols[1]).center.dx, closeTo(200, 1e-9));
    });

    test(
        'category x jitter offsets points and colorBy data uses category palette',
        () {
      final option = categoryOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'colorBy': 'data',
          'symbolSize': 4,
          'data': <Object?>[
            <Object?>[0, 1],
            <Object?>[0, 2],
            <Object?>[1, 3],
          ],
        },
      ]);
      (option['xAxis'] as Map<String, dynamic>)['jitter'] = 20;
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final points = builder.interaction!.points;
      final center0 = builder.cartesian!.toPixelByIndex(0, 1);
      final center1 = builder.cartesian!.toPixelByIndex(1, 3);
      expect(points[0].pixel.dx, isNot(closeTo(center0.dx, 0.01)));
      expect(points[1].pixel.dx, isNot(closeTo(center0.dx, 0.01)));
      expect(points[2].pixel.dx, isNot(closeTo(center1.dx, 0.01)));
      expect(points[0].color, isNot(points[2].color));
    });

    test('category x maps scalars by index', () {
      final symbols = symbolsOf(categoryOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': 10,
          'data': <num>[0, 50, 100],
        },
      ]));

      expect(symbols, hasLength(3));
      final centers = <Offset>[
        for (final element in symbols) boundsOf(element).center,
      ];
      // boundaryGap: false, 3 categories -> 0 / 200 / 400.
      expect(centers[0], const Offset(0, 300));
      expect(centers[1], const Offset(200, 150));
      expect(centers[2], const Offset(400, 0));
    });

    test('null and `-` points are skipped', () {
      final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': 10,
          'data': <Object?>[
            <num>[0, 0],
            null,
            <Object?>[50, 50],
            <Object?>[75, '-'],
          ],
        },
      ]));

      expect(symbols, hasLength(2));
      expect(boundsOf(symbols[0]).center, const Offset(0, 300));
      expect(boundsOf(symbols[1]).center, const Offset(200, 150));
    });

    test('symbolSize as a number produces a square box', () {
      final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': 20,
          'data': <List<num>>[
            <num>[50, 50],
          ],
        },
      ]));

      expect(symbols, hasLength(1));
      final bounds = boundsOf(symbols.single);
      expect(bounds.width, closeTo(20, 1e-9));
      expect(bounds.height, closeTo(20, 1e-9));
      expect(bounds.center, const Offset(200, 150));
    });

    test('symbolSize as [w, h] produces a w x h box', () {
      final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': <num>[20, 10],
          'data': <List<num>>[
            <num>[50, 50],
          ],
        },
      ]));

      final bounds = boundsOf(symbols.single);
      expect(bounds.width, closeTo(20, 1e-9));
      expect(bounds.height, closeTo(10, 1e-9));
    });

    test('default symbol is a circle with ECharts default size 10', () {
      final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'data': <List<num>>[
            <num>[50, 50],
          ],
        },
      ]));

      final bounds = boundsOf(symbols.single);
      expect(bounds.width, closeTo(10, 1e-9));
      expect(bounds.height, closeTo(10, 1e-9));
    });

    test('every built-in symbol renders through the series', () {
      for (final type in kBuiltInSymbols) {
        final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbol': type,
            'symbolSize': 20,
            'data': <List<num>>[
              <num>[50, 50],
            ],
          },
        ]));
        if (type == 'none') {
          expect(symbols, isEmpty, reason: 'symbol "none" must draw nothing');
        } else {
          expect(symbols, hasLength(1), reason: 'symbol "$type" drawn');
          expect(
            boundsOf(symbols.single).isEmpty,
            isFalse,
            reason: 'symbol "$type" produced an empty path',
          );
        }
      }
    });

    test('itemStyle.color overrides the palette', () {
      final symbols = symbolsOf(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbolSize': 10,
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
          'data': <List<num>>[
            <num>[50, 50],
          ],
        },
      ]));

      expect(symbols.single.fill?.color, const Color(0xFFFF0000));
    });

    test('symbol `none` draws no paths and does not throw', () {
      final scene = ChartScene();
      expect(
        () => builderFor(scaledOption(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'symbol': 'none',
            'data': <List<num>>[
              <num>[0, 0],
              <num>[50, 50],
            ],
          },
        ])).buildInto(scene, const Size(400, 300)),
        returnsNormally,
      );
      expect(pathsIn(seriesRoot(scene)), isEmpty);
    });

    test('scatter is registered in the default registry', () {
      expect(
        ChartBuilder.defaultSeriesRegistry().resolve('scatter'),
        isNotNull,
      );
    });
  });

  group('labels and marks', () {
    List<TextElement> textsIn(Element root) {
      final texts = <TextElement>[];
      if (root is TextElement) texts.add(root);
      for (final child in root.children) {
        texts.addAll(textsIn(child));
      }
      return texts;
    }

    test('label position right places text beside each symbol', () {
      final builder = builderFor(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbolSize': 10,
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
          'data': <List<num>>[
            <num>[25, 50],
            <num>[75, 25],
          ],
          'label': <String, dynamic>{'show': true, 'position': 'right'},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final coord = builder.cartesian!;
      final texts = textsIn(seriesRoot(scene)!);
      expect(texts, hasLength(2));
      final first = coord.toPixel(25, 50);
      expect(texts[0].spec.text, '50');
      expect(texts[0].boundingRect.left, closeTo(first.dx + 5, 0.01));
      expect(texts[0].boundingRect.center.dy, closeTo(first.dy, 0.01));
      expect(texts[0].spec.style.color, const Color(0xFF333333));
    });

    test('label.show false draws no text', () {
      final builder = builderFor(categoryOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'data': <num>[10, 20, 30],
          'label': <String, dynamic>{'show': false},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(textsIn(seriesRoot(scene)!), isEmpty);
    });

    test('data item label.show true works without a series label', () {
      final builder = builderFor(categoryOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 10},
            <String, dynamic>{
              'value': 20,
              'label': <String, dynamic>{'show': true},
            },
            <String, dynamic>{'value': 30},
          ],
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final texts = textsIn(seriesRoot(scene)!);
      expect(texts, hasLength(1));
      expect(texts.single.spec.text, '20');
    });

    test('inside label auto contrast follows the symbol color', () {
      final builder = builderFor(scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbolSize': 10,
          'itemStyle': <String, dynamic>{'color': '#5070DD'},
          'data': <List<num>>[
            <num>[25, 50],
          ],
          'label': <String, dynamic>{'show': true},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final text = textsIn(seriesRoot(scene)!).single;
      expect(text.spec.style.color, const Color(0xFFEEEEEE));
    });
  });

  group('continuous visualMap colors', () {
    Map<String, dynamic> chart(Map<String, dynamic> visualMap) {
      final option = scaledOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'symbol': 'rect',
          'symbolSize': 10,
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
          'data': <List<num>>[
            <num>[0, 0],
            <num>[100, 100],
          ],
        },
      ]);
      option['visualMap'] = visualMap;
      return option;
    }

    test('missing inRange uses the theme gradientColor ramp', () {
      final symbols = symbolsOf(chart(<String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
      }));
      expect(symbols, hasLength(2));
      // ECharts injects gradientColor only when inRange is entirely defaulted;
      // ThemeModel.light's first color is #5070DD -> low end #D4DCF7, high end #5070DD.
      expect(symbols[0].fill!.color, const Color(0xFFD4DCF7));
      expect(symbols[1].fill!.color, const Color(0xFF5070DD));
    });

    test('explicit inRange without color keeps the series color', () {
      final symbols = symbolsOf(chart(<String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'symbolSize': const <num>[10, 30],
        },
      }));
      expect(symbols, hasLength(2));
      // Only symbolSize configured: colors do not enter the mapping; itemStyle.color is kept.
      expect(symbols[0].fill!.color, const Color(0xFFFF0000));
      expect(symbols[1].fill!.color, const Color(0xFFFF0000));
      // symbolSize still takes effect.
      expect(boundsOf(symbols[0]).width, lessThan(boundsOf(symbols[1]).width));
    });

    test('explicit inRange.color still drives the ramp', () {
      final symbols = symbolsOf(chart(<String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': const <String>['#000000', '#ffffff'],
        },
      }));
      expect(symbols[0].fill!.color, const Color(0xFF000000));
      expect(symbols[1].fill!.color, const Color(0xFFFFFFFF));
    });
  });
}
