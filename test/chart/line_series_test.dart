import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Path, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/chart/series_registry.dart';
import 'package:echarts_flutter/src/coord/cartesian_coord.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/line_visual_gradient.dart';
import 'package:echarts_flutter/src/series/series_label.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:echarts_flutter/src/theme/theme_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// Line rendering contract (SP3 Task 3).
///
/// **Invariants**
/// - Line vertices land strictly on `CartesainCoord` mapped pixels (no extra rounding / offset);
/// - `null` / `'-'` breaks split the line into multiple sub-paths; only `connectNulls` joins them;
/// - `stack` adds the previous series with the same stackKey by dataIndex before mapping;
/// - `smooth` follows cubic Bezier curves, with geometry clearly different from straight lines;
/// - `areaStyle` closes the line to the baseline and fills it.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    SeriesRegistry? registry,
    ThemeModel theme = ThemeModel.light,
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: theme,
      grid: option['grid'],
      optionOverrides: option,
      seriesRegistry: registry,
    );
  }

  Map<String, dynamic> optionWith(
    List<Map<String, dynamic>> series, {
    List<String> categories = const <String>['a', 'b', 'c', 'd'],
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'boundaryGap': false,
        'data': categories,
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': series,
    };
  }

  GroupElement seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series)! as GroupElement;

  /// Recursively collect all paths in the element tree (series layer root -> one group per series -> elements).
  List<PathElement> pathsIn(Element root) {
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  List<TextElement> textsIn(Element root) {
    final texts = <TextElement>[];
    if (root is TextElement) texts.add(root);
    for (final child in root.children) {
      texts.addAll(textsIn(child));
    }
    return texts;
  }

  /// Line stroke paths; symbol dots are fill-only and area paths are filled, so both are excluded.
  List<PathElement> lineStrokes(GroupElement root) =>
      pathsIn(root).where((p) => p.stroke != null && p.fill == null).toList();

  /// All points sampled on a path (in sub-path order).
  List<Offset> sample(Path path, {double step = 1}) {
    final points = <Offset>[];
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d <= metric.length; d += step) {
        final tangent = metric.getTangentForOffset(d);
        if (tangent != null) points.add(tangent.position);
      }
    }
    return points;
  }

  /// The nearest y sampled on a path near a given x (used to compare curves against straight lines).
  double yAtX(Path path, double x) {
    var best = double.nan;
    var bestDistance = double.infinity;
    for (final point in sample(path, step: 0.25)) {
      final distance = (point.dx - x).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        best = point.dy;
      }
    }
    expect(bestDistance, lessThan(1), reason: 'path never reaches x=$x');
    return best;
  }

  /// Whether a path passes through [target] (sample step 0.1px, tolerance 0.05px).
  bool passesThrough(Path path, Offset target) =>
      sample(path, step: 0.05).any((point) => (point - target).distance <= 0.2);

  group('polyline', () {
    test('4-point line vertices land on the mapped pixels', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[1, 3, 2, 4],
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final coord = builder.cartesian!;
      final expected = <Offset>[
        for (var i = 0; i < 4; i++)
          coord.toPixelByIndex(i, <num>[1, 3, 2, 4][i]),
      ];

      final paths = lineStrokes(seriesRoot(scene));
      expect(paths, hasLength(1));
      final bounds = paths.single.path.getBounds();
      final expectedBounds = Rect.fromLTRB(
        expected.map((p) => p.dx).reduce(math.min),
        expected.map((p) => p.dy).reduce(math.min),
        expected.map((p) => p.dx).reduce(math.max),
        expected.map((p) => p.dy).reduce(math.max),
      );
      expect(bounds.left, closeTo(expectedBounds.left, 0.01));
      expect(bounds.top, closeTo(expectedBounds.top, 0.01));
      expect(bounds.right, closeTo(expectedBounds.right, 0.01));
      expect(bounds.bottom, closeTo(expectedBounds.bottom, 0.01));

      // Every vertex must appear among the sampled points (shortest point-to-point distance ≈ 0).
      final sampled = sample(paths.single.path, step: 0.5);
      for (final point in expected) {
        final nearest = sampled
            .map((s) => (s - point).distance)
            .reduce((a, b) => a < b ? a : b);
        expect(nearest, lessThan(0.5), reason: 'vertex $point missed');
      }
    });

    test('symbols follow showSymbol and are drawn as filled circles', () {
      final withSymbols = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
        },
      ]));
      final scene = ChartScene();
      withSymbols.buildInto(scene, const Size(400, 300));
      // In 6.1 the line's default symbol is emptyCircle: white fill + series-color stroke.
      final circles = pathsIn(seriesRoot(scene))
          .where((p) => p.fill != null && p.stroke != null)
          .toList();
      expect(circles, hasLength(4));
      expect(circles.every((p) => p.path.getBounds().width == 6), isTrue);

      final noSymbols = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[1, 2, 3, 4],
        },
      ]));
      final scene2 = ChartScene();
      noSymbols.buildInto(scene2, const Size(400, 300));
      expect(
        pathsIn(seriesRoot(scene2))
            .where((p) => p.fill != null && p.stroke != null),
        isEmpty,
      );
    });
  });

  group('smooth', () {
    test('smooth line is a curve that differs from the straight polyline', () {
      final option = optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[0, 10, 0, 10],
        },
      ]);
      final straightBuilder = builderFor(option);
      final straightScene = ChartScene();
      straightBuilder.buildInto(straightScene, const Size(400, 300));
      final straight = lineStrokes(seriesRoot(straightScene)).single.path;

      final smoothBuilder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'smooth': true,
          'data': <num>[0, 10, 0, 10],
        },
      ]));
      final smoothScene = ChartScene();
      smoothBuilder.buildInto(smoothScene, const Size(400, 300));
      final smooth = lineStrokes(seriesRoot(smoothScene)).single.path;

      expect(smooth.getBounds().isEmpty, isFalse);
      final coord = smoothBuilder.cartesian!;
      // Compare at the first segment's midpoint: a straight segment's y at that x is exactly the endpoint average, while a curve clearly deviates.
      final from = coord.toPixelByIndex(0, 0);
      final to = coord.toPixelByIndex(1, 10);
      final midX = (from.dx + to.dx) / 2;
      final straightY = yAtX(straight, midX);
      final smoothY = yAtX(smooth, midX);
      expect((from.dy + to.dy) / 2, closeTo(straightY, 0.5));
      expect((smoothY - straightY).abs(), greaterThan(1));
    });

    test('numeric smooth is a 0..1 factor, not a boolean flag', () {
      Path pathOf(Object? smooth) {
        final option = optionWith(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            if (smooth != null) 'smooth': smooth,
            'data': <num>[0, 10, 20, 0],
          },
        ]);
        final builder = builderFor(option);
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));
        return lineStrokes(seriesRoot(scene)).single.path;
      }

      final straight = pathOf(null);
      final zero = pathOf(0);
      final low = pathOf(0.1);
      final half = pathOf(0.5);
      final high = pathOf(0.9);

      final coordBuilder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[0, 10, 20, 0],
        },
      ]));
      final coordScene = ChartScene();
      coordBuilder.buildInto(coordScene, const Size(400, 300));
      final coord = coordBuilder.cartesian!;
      final first = coord.toPixelByIndex(0, 0);
      final second = coord.toPixelByIndex(1, 10);
      final third = coord.toPixelByIndex(2, 20);
      // The 75% point of the middle segment (points 2 -> 3) is most sensitive to the smooth factor: the first segment starts from
      // cp0 = the start point, and near the start, factor differences are shrunk by the cubic term.
      final probeX = second.dx + (third.dx - second.dx) * 0.75;

      // smooth: 0 must degrade pixel-by-pixel to a straight line.
      for (var t = 0.1; t < 0.9; t += 0.1) {
        final x = first.dx + (second.dx - first.dx) * t;
        expect(yAtX(zero, x), closeTo(yAtX(straight, x), 1e-6));
      }

      // Control handles of 0.1 / 0.5 / 0.9 have different lengths -> the curve height at the same x must differ.
      final straightY = yAtX(straight, probeX);
      final lowY = yAtX(low, probeX);
      final halfY = yAtX(half, probeX);
      final highY = yAtX(high, probeX);
      expect((lowY - halfY).abs(), greaterThan(1));
      expect((halfY - highY).abs(), greaterThan(1));
      // The larger the factor, the further the curve strays from the straight line.
      expect((lowY - straightY).abs(), lessThan((highY - straightY).abs()));
    });

    test('step creates axis-aligned segments', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'step': 'middle',
          'data': <num>[1, 4],
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final path = lineStrokes(seriesRoot(scene)).single.path;
      final coord = builder.cartesian!;
      final from = coord.toPixelByIndex(0, 1);
      final to = coord.toPixelByIndex(1, 4);
      final midX = (from.dx + to.dx) / 2;

      // middle: horizontal -> vertical -> horizontal, with the turning point exactly between the two points.
      final points = sample(path, step: 0.1);
      expect(
        points.any(
            (p) => (p.dx - midX).abs() < 0.2 && (p.dy - from.dy).abs() < 0.2),
        isTrue,
      );
      expect(
        points.any(
            (p) => (p.dx - midX).abs() < 0.2 && (p.dy - to.dy).abs() < 0.2),
        isTrue,
      );
    });
  });

  group('step', () {
    ({Offset from, Offset to, Path path}) geometry(Object? step) {
      final builder = builderFor(optionWith(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'step': step,
            'data': <num>[1, 4],
          },
        ],
        categories: const <String>['a', 'b'],
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      return (
        from: coord.toPixelByIndex(0, 1),
        to: coord.toPixelByIndex(1, 4),
        path: lineStrokes(seriesRoot(scene)).single.path,
      );
    }

    // ECharts `LineView.turnPointsIntoStep`: with x as the base axis, `start` is vertical-first,
    // `end` is horizontal-first, and `true` equals `end`.
    test("'start' turns vertically at the current x", () {
      final line = geometry('start');
      expect(
          passesThrough(line.path, Offset(line.from.dx, line.to.dy)), isTrue);
      expect(
          passesThrough(line.path, Offset(line.to.dx, line.from.dy)), isFalse);
    });

    test("'end' turns horizontally at the next x", () {
      final line = geometry('end');
      expect(
          passesThrough(line.path, Offset(line.to.dx, line.from.dy)), isTrue);
      expect(
          passesThrough(line.path, Offset(line.from.dx, line.to.dy)), isFalse);
    });

    test('step: true is the end variant', () {
      final line = geometry(true);
      expect(
          passesThrough(line.path, Offset(line.to.dx, line.from.dy)), isTrue);
      expect(
          passesThrough(line.path, Offset(line.from.dx, line.to.dy)), isFalse);
    });
  });

  group('value x axis', () {
    test('[x, y] data maps through toPixel, not the data index', () {
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'data': <List<num>>[
              <num>[1, 10],
              <num>[3, 30],
            ],
          },
        ],
      });
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final expected = <Offset>[
        coord.toPixel(1, 10),
        coord.toPixel(3, 30),
      ];

      // Value mapping (x = 1 / 3) differs from index mapping (0 / 1); make sure the former is taken.
      expect(
        expected.first.dx,
        isNot(closeTo(coord.toPixelByIndex(0, 10).dx, 1)),
      );

      final path = lineStrokes(seriesRoot(scene)).single.path;
      final bounds = path.getBounds();
      expect(bounds.left, closeTo(expected.first.dx, 0.01));
      expect(bounds.right, closeTo(expected.last.dx, 0.01));
      expect(bounds.bottom, closeTo(expected.first.dy, 0.01));
      expect(bounds.top, closeTo(expected.last.dy, 0.01));
      for (final point in expected) {
        expect(passesThrough(path, point), isTrue,
            reason: 'vertex $point missed');
      }
    });
  });

  group('colors', () {
    Map<String, dynamic> multiSeries() => optionWith(
          <Map<String, dynamic>>[
            for (var i = 0; i < 3; i++)
              <String, dynamic>{
                'type': 'line',
                'showSymbol': false,
                'data': <num>[i.toDouble(), (i + 1).toDouble()],
              },
          ],
          categories: const <String>['a', 'b'],
        );

    test('palette color is taken by seriesIndex, not reused for every line',
        () {
      final builder = builderFor(multiSeries());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes, hasLength(3));
      expect(
        <Color>[for (final stroke in strokes) stroke.stroke!.color],
        ThemeModel.light.colorPalette.take(3),
      );
      // Regression: all three series once took palette[0] and were drawn in the same color.
      expect(
          strokes.map((stroke) => stroke.stroke!.color).toSet(), hasLength(3));
    });

    test('two series with the same explicit color stay the same color', () {
      final builder = builderFor(optionWith(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <num>[1, 2],
          },
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <num>[2, 1],
          },
        ],
        categories: const <String>['a', 'b'],
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes, hasLength(2));
      for (final stroke in strokes) {
        expect(stroke.stroke!.color, const Color(0xFFFF0000));
      }
    });

    test('lineStyle.color does not consume a palette slot', () {
      // The ECharts line's visualStyleAccessPath is itemStyle: lineStyle.color
      // only changes the stroke; the series still takes its fill color from the palette. The second line must be palette[1].
      final builder = builderFor(optionWith(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'lineStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <num>[1, 2],
          },
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'data': <num>[2, 1],
          },
        ],
        categories: const <String>['a', 'b'],
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes, hasLength(2));
      expect(strokes[0].stroke!.color, const Color(0xFFFF0000));
      expect(
        strokes[1].stroke!.color,
        ThemeModel.light.colorPalette[1],
        reason: 'lineStyle.color should not stop the first line from consuming palette[0]',
      );
      expect(ThemeModel.light.colorPalette[1], const Color(0xFFB6D634));
    });
  });

  group('area', () {
    test('area path closes to the zero baseline', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[2, 4],
          'areaStyle': <String, dynamic>{},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;

      final fills =
          pathsIn(seriesRoot(scene)).where((p) => p.fill != null).toList();
      expect(fills, hasLength(1));
      final path = fills.single.path;

      final p0 = coord.toPixelByIndex(0, 2);
      final p1 = coord.toPixelByIndex(1, 4);
      final baselineY = coord.yToPixel(0);
      // A point between the line and the 0 baseline: it must be inside the filled area.
      final inside =
          Offset((p0.dx + p1.dx) / 2, ((p0.dy + p1.dy) / 2 + baselineY) / 2);
      expect(path.contains(inside), isTrue);

      // Above the baseline (outside the line) is not in the filled area.
      final outside = Offset((p0.dx + p1.dx) / 2, math.min(p0.dy, p1.dy) - 5);
      expect(path.contains(outside), isFalse);

      // The closed path's bottom edge is exactly the 0 baseline.
      expect(path.getBounds().bottom, closeTo(baselineY, 0.01));
    });

    test('area origin start uses the axis minimum as baseline', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[2, 4],
          'areaStyle': <String, dynamic>{'origin': 'start'},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final path =
          pathsIn(seriesRoot(scene)).firstWhere((p) => p.fill != null).path;
      // The y axis is forced to include 0, so start is still the data minimum 0 -> the plot bottom.
      expect(path.getBounds().bottom, closeTo(builder.plotRect.bottom, 0.01));
    });
  });

  group('stack', () {
    test('stacked series y = earlier value + own value', () {
      final builder = builderFor(optionWith(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'stack': 'total',
            'showSymbol': false,
            'data': <num>[1, 2],
          },
          <String, dynamic>{
            'type': 'line',
            'stack': 'total',
            'showSymbol': false,
            'data': <num>[3, 4],
          },
        ],
        categories: const <String>['a', 'b'],
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;

      final paths = lineStrokes(seriesRoot(scene));
      expect(paths, hasLength(2));
      final stacked = paths[1].path.getBounds();
      final stackedPixels = <double>[
        coord.toPixelByIndex(0, 4).dy,
        coord.toPixelByIndex(1, 6).dy,
      ];
      expect(stacked.top, closeTo(stackedPixels.reduce(math.min), 0.01));
      expect(stacked.bottom, closeTo(stackedPixels.reduce(math.max), 0.01));

      // Without stacking, the second line only lands between 3..4 (further down).
      expect(
        stacked.top,
        lessThan(coord.toPixelByIndex(1, 4).dy - 1),
      );
    });

    test('builder accumulates stackBase per stackKey, in series order', () {
      final captured = <String, List<num?>>{};
      final registry = SeriesRegistry()
        ..register('line', _StackProbe(captured));
      final builder = builderFor(
        optionWith(
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'name': 'a',
              'stack': 's',
              'data': <num>[1, 2],
            },
            <String, dynamic>{
              'type': 'line',
              'name': 'b',
              'stack': 's',
              'data': <Object>[3, '-'],
            },
            <String, dynamic>{
              'type': 'line',
              'name': 'c',
              'data': <num>[5, 6],
            },
          ],
          categories: const <String>['a', 'b'],
        ),
        registry: registry,
      );
      builder.buildInto(ChartScene(), const Size(400, 300));

      // The first series has no predecessor -> an empty table; the second gets the first one's accumulated values;
      // Different stackKeys (no stack) do not join the accumulation.
      expect(captured['a'], <num?>[null, null]);
      expect(captured['b'], <num?>[1, 2]);
      expect(captured['c'], isEmpty);
    });

    test('every stacked vertex stays inside plotRect', () {
      final builder = builderFor(optionWith(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'stack': 'total',
            'showSymbol': false,
            'data': <num>[1, 2],
          },
          <String, dynamic>{
            'type': 'line',
            'stack': 'total',
            'showSymbol': false,
            'data': <num>[3, 4],
          },
        ],
        categories: const <String>['a', 'b'],
      ));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final plot = builder.plotRect;

      // The axis range must cover the stacked total of 6: taking only the single-series extreme (4) would push the second segment out of the plot.
      expect(builder.model.yExtents.single.max, 6);
      expect(coord.toPixelByIndex(1, 6).dy, closeTo(plot.top, 0.01));

      // Safety net: the data geometry group is clipped to plotRect, while labels / marks stay in unclipped sibling nodes.
      final root = seriesRoot(scene);
      final seriesGroup = root.children.first as GroupElement;
      expect(root.clipRect, isNull);
      expect(seriesGroup.children.first.clipRect, plot);

      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes, hasLength(2));
      for (final stroke in strokes) {
        for (final point in sample(stroke.path, step: 0.5)) {
          expect(
            plot.inflate(0.01).contains(point),
            isTrue,
            reason: 'stacked vertex $point outside plotRect $plot',
          );
        }
      }
    });

    test('samesign ignores a preceding series with the opposite sign', () {
      final captured = <String, List<num?>>{};
      final registry = SeriesRegistry()
        ..register('line', _StackProbe(captured));
      final builder = builderFor(
        optionWith(
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'name': 'positive',
              'stack': 's',
              'data': <num>[10],
            },
            <String, dynamic>{
              'type': 'line',
              'name': 'negative',
              'stack': 's',
              'data': <num>[-5],
            },
            <String, dynamic>{
              'type': 'line',
              'name': 'positive2',
              'stack': 's',
              'data': <num>[20],
            },
          ],
          categories: const <String>['a'],
        ),
        registry: registry,
      );
      builder.buildInto(ChartScene(), const Size(400, 300));

      // samesign: -5 cannot stack onto +10 (it starts a new segment from 0), while +20 can stack onto +10.
      expect(captured['positive'], <num?>[null]);
      expect(captured['negative'], <num?>[null]);
      expect(captured['positive2'], <num?>[10]);
    });
  });

  group('null break', () {
    Map<String, dynamic> gapOption({bool connectNulls = false}) =>
        optionWith(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'showSymbol': false,
            'connectNulls': connectNulls,
            'data': <Object>[1, 2, '-', 4, 5],
          },
        ], categories: const <String>[
          'a',
          'b',
          'c',
          'd',
          'e'
        ]);

    test('null / "-" splits the line into subpaths', () {
      final builder = builderFor(gapOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final path = lineStrokes(seriesRoot(scene)).single.path;
      expect(path.computeMetrics().length, 2);
    });

    test('connectNulls bridges the gap into one subpath', () {
      final builder = builderFor(gapOption(connectNulls: true));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final path = lineStrokes(seriesRoot(scene)).single.path;
      expect(path.computeMetrics().length, 1);
    });
  });
  group('symbols', () {
    /// ECharts `symbolShapeMakers.circle`: the radius is `min(w, h) / 2`,
    /// so a `[8, 4]` circle is a 4x4 circle, not an 8x4 ellipse.
    test('symbolSize array keeps circle on the short side', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'symbolSize': <num>[8, 4],
          'data': <num>[1, 2],
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final symbols = pathsIn(seriesRoot(scene))
          .where((path) => path.fill != null)
          .map((path) => path.path.getBounds())
          .toList();
      expect(symbols, hasLength(2));
      expect(symbols.first.width, closeTo(4, 0.01));
      expect(symbols.first.height, closeTo(4, 0.01));
    });

    /// The bounding boxes of rect / triangle / diamond are strictly equal to `symbolSize`.
    test('symbolSize array fills the box for rect symbols', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'symbol': 'rect',
          'symbolSize': <num>[8, 4],
          'data': <num>[1, 2],
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final symbols = pathsIn(seriesRoot(scene))
          .where((path) => path.fill != null)
          .map((path) => path.path.getBounds())
          .toList();
      expect(symbols, hasLength(2));
      expect(symbols.first.width, closeTo(8, 0.01));
      expect(symbols.first.height, closeTo(4, 0.01));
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

    test('label.show draws one text per point above the vertex', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[10, 20, 30, 40],
          'label': <String, dynamic>{'show': true, 'position': 'top'},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final coord = builder.cartesian!;
      final texts = textsIn(seriesRoot(scene));
      expect(texts, hasLength(4));
      expect(
        texts.map((element) => element.spec.text).toList(),
        <String>['10', '20', '30', '40'],
      );
      for (var i = 0; i < 4; i++) {
        final point = coord.toPixelByIndex(i, <num>[10, 20, 30, 40][i]);
        expect(texts[i].boundingRect.center.dx, closeTo(point.dx, 0.01));
        // `top`: text bottom edge = vertex - distance(5).
        expect(texts[i].boundingRect.bottom, closeTo(point.dy - 5, 0.01));
      }
    });

    test('outside label color ignores itemStyle and uses #333', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'name': 'Sales',
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
          'data': <num>[10, 20],
          'label': <String, dynamic>{
            'show': true,
            'position': 'bottom',
            'formatter': '{b}: {c}',
          },
        },
      ], categories: const <String>[
        'a',
        'b'
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final texts = textsIn(seriesRoot(scene));
      expect(
        texts.map((element) => element.spec.text).toList(),
        <String>['a: 10', 'b: 20'],
      );
      for (final text in texts) {
        expect(text.spec.style.color, SeriesLabel.darkLabelColor);
      }
    });

    test('label.show false draws no text at all', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[10, 20],
          'label': <String, dynamic>{'show': false},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(textsIn(seriesRoot(scene)), isEmpty);
    });

    test('showSymbol:false drops attached labels (ECharts SymbolDraw)', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': <num>[10, 20, 30, 40],
          'label': <String, dynamic>{'show': true, 'position': 'top'},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(
        textsIn(seriesRoot(scene)),
        isEmpty,
        reason: 'labels attach to the symbol; with showSymbol:false there is no element to attach to',
      );
    });

    test("symbol:'none' drops attached labels", () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'symbol': 'none',
          'data': <num>[10, 20, 30],
          'label': <String, dynamic>{'show': true, 'position': 'top'},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(textsIn(seriesRoot(scene)), isEmpty);
    });

    test('showSymbol:true keeps one label per data point', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': true,
          'data': <num>[10, 20, 30],
          'label': <String, dynamic>{'show': true, 'position': 'top'},
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(textsIn(seriesRoot(scene)), hasLength(3));
    });

    test('data item label.show true works without a series label', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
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
      final texts = textsIn(seriesRoot(scene));
      expect(texts, hasLength(1));
      expect(texts.single.spec.text, '20');
    });

    test('markLine yAxis draws a full-width horizontal line', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'yAxis': 25},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final coord = builder.cartesian!;
      final plot = builder.plotRect;
      final marks = lineStrokes(seriesRoot(scene))
          .where((path) => path.path.getBounds().height < 0.01)
          .toList();
      expect(marks, hasLength(1));
      final bounds = marks.single.path.getBounds();
      expect(bounds.left, closeTo(plot.left, 0.01));
      expect(bounds.right, closeTo(plot.right, 0.01));
      expect(bounds.center.dy, closeTo(coord.yToPixel(25), 0.01));
      // Annotation labels default to that axis's values.
      expect(
        textsIn(seriesRoot(scene)).map((element) => element.spec.text),
        contains('25'),
      );
    });
  });

  test('piecewise out-of-range keeps line segments and multiplies area alpha',
      () {
    final Map<String, dynamic> option = optionWith(
      <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'A',
          'type': 'line',
          'smooth': 0.6,
          'symbol': 'none',
          'lineStyle': <String, dynamic>{'color': '#5470C6', 'width': 5},
          'areaStyle': <String, dynamic>{},
          'data': <num>[200, 560, 750, 580, 250, 300, 450, 300, 100],
        },
      ],
      categories: <String>[
        '2019-10-10',
        '2019-10-11',
        '2019-10-12',
        '2019-10-13',
        '2019-10-14',
        '2019-10-15',
        '2019-10-16',
        '2019-10-17',
        '2019-10-18',
      ],
    );
    option['visualMap'] = <String, dynamic>{
      'type': 'piecewise',
      'show': false,
      'dimension': 0,
      'seriesIndex': 0,
      'pieces': <Map<String, dynamic>>[
        <String, dynamic>{'gt': 1, 'lt': 3, 'color': 'rgba(0,0,180,0.4)'},
        <String, dynamic>{'gt': 5, 'lt': 7, 'color': 'rgba(0,0,180,0.4)'},
      ],
    };

    final ChartScene scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(600, 300));
    final GroupElement root = seriesRoot(scene);
    final List<PathElement> strokes = lineStrokes(root);

    // With an explicit lineStyle.color the line is one single-color path: outOfRange segments are part of it,
    // so it does not keep only the two highlighted segments.
    expect(strokes, hasLength(1));
    final bounds = strokes.single.path.getBounds();
    expect(bounds.left, lessThan(150));
    expect(bounds.right, greaterThan(450));

    final List<PathElement> fills = pathsIn(root)
        .where((PathElement path) => path.fill != null && path.stroke == null)
        .toList();
    expect(
      fills.any((PathElement path) =>
          path.fill!.color.opacity > 0.27 && path.fill!.color.opacity < 0.29),
      isTrue,
      reason: 'piecewise 0.4 alpha times areaStyle 0.7 should multiply to 0.28',
    );
  });

  group('EX-area-pieces explicit lineStyle.color', () {
    /// EX-area-pieces equivalent option: the piecewise visualMap only colors area segments,
    /// while the line is overridden to a single color by `lineStyle.color`.
    Map<String, dynamic> areaPiecesOption({
      bool withLineColor = true,
      String? seriesColor,
    }) {
      return <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'boundaryGap': false,
          'data': <String>[
            '2019-10-10',
            '2019-10-11',
            '2019-10-12',
            '2019-10-13',
            '2019-10-14',
            '2019-10-15',
            '2019-10-16',
            '2019-10-17',
            '2019-10-18',
          ],
        },
        'yAxis': <String, dynamic>{
          'type': 'value',
          'boundaryGap': <Object>[0, '30%'],
        },
        'visualMap': <String, dynamic>{
          'type': 'piecewise',
          'show': false,
          'dimension': 0,
          'seriesIndex': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'gt': 1, 'lt': 3, 'color': 'rgba(0,0,180,0.4)'},
            <String, dynamic>{'gt': 5, 'lt': 7, 'color': 'rgba(0,0,180,0.4)'},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'smooth': 0.6,
            'symbol': 'none',
            if (seriesColor != null) 'color': seriesColor,
            if (withLineColor)
              'lineStyle': <String, dynamic>{'color': '#5470C6', 'width': 5},
            'areaStyle': <String, dynamic>{},
            'data': <num>[200, 560, 750, 580, 250, 300, 450, 300, 100],
          },
        ],
      };
    }

    List<PathElement> areaFills(GroupElement root) => pathsIn(root)
        .where((PathElement path) => path.fill != null && path.stroke == null)
        .toList();

    void expectUniformLineColor(ChartScene scene, Color expected) {
      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes, isNotEmpty);
      // With an explicit line color the line is one single-color path (no longer the visualMap's 5 segments),
      // and all strokes are lineStyle.color, not rgba(0,0,180,0.4).
      expect(strokes, hasLength(1));
      expect(strokes.single.path.getBounds().width, greaterThan(590));
      for (final stroke in strokes) {
        expect(stroke.stroke!.color, expected);
      }
    }

    void expectPiecewiseArea(ChartScene scene) {
      final fills = areaFills(seriesRoot(scene));
      // Of the 8 adjacent point pairs, only segments 1-3 / 5-7 fall inside the pieces (4 pairs total),
      // and the rest stay transparent — the area is still piecewise.
      expect(fills, hasLength(4));
      for (final fill in fills) {
        expect(fill.fill!.color.opacity, closeTo(0.28, 0.005));
      }
      expect(fills.length, lessThan(8));
    }

    test('light theme: line stroke is uniformly #5470C6', () {
      final scene = ChartScene();
      builderFor(areaPiecesOption()).buildInto(scene, const Size(800, 520));
      expectUniformLineColor(scene, const Color(0xFF5470C6));
      expectPiecewiseArea(scene);
    });

    test('dark theme: line stroke is still uniformly #5470C6', () {
      final scene = ChartScene();
      builderFor(areaPiecesOption(), theme: ThemeModel.dark)
          .buildInto(scene, const Size(800, 520));
      expectUniformLineColor(scene, const Color(0xFF5470C6));
      expectPiecewiseArea(scene);
    });

    test('without lineStyle.color the line follows piecewise colors', () {
      final scene = ChartScene();
      builderFor(areaPiecesOption(
        withLineColor: false,
        seriesColor: '#FF8800',
      )).buildInto(scene, const Size(800, 520));
      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes, hasLength(5));
      final colors =
          strokes.map((PathElement stroke) => stroke.stroke!.color).toSet();
      // Segments inside pieces use piece colors; outOfRange segments fall back to the series color.
      expect(colors, contains(const Color(0x660000B4)));
      expect(colors, contains(const Color(0xFFFF8800)));
      expect(colors, isNot(contains(const Color(0xFF5470C6))));
      expectPiecewiseArea(scene);
    });
  });

  group('continuous visualMap gradient', () {
    Map<String, dynamic> gradientOption({
      int dimension = 1,
      List<num> values = const <num>[10, 50, 90],
    }) {
      return <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'boundaryGap': false,
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'dimension': dimension,
          'show': false,
          'inRange': <String, dynamic>{
            'color': <String>['#00ff00', '#ff0000'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': values,
            'areaStyle': <String, dynamic>{},
          },
        ],
      };
    }

    void nearColor(Color actual, int r, int g, int b, {String? reason}) {
      expect(actual.red, closeTo(r, 1), reason: reason);
      expect(actual.green, closeTo(g, 1), reason: reason);
      expect(actual.blue, closeTo(b, 1), reason: reason);
    }

    /// Parse a continuous gradient; `points` no longer take part in value lookup (ECharts stops are determined only by
    /// the visualMap value range and axis mapping).
    ({LineVisualGradient gradient, CartesainCoord coord}) resolveGradient(
      Map<String, dynamic> option, {
      Size size = const Size(600, 400),
    }) {
      final builder = builderFor(option);
      builder.buildInto(ChartScene(), size);
      final coord = builder.cartesian!;
      final model = ChartModel.parse(option);
      final resolved = resolveTheme(
        theme: ThemeModel.light,
        optionOverrides: option,
      );
      final context = SeriesContext(
        model: model.series.first,
        theme: ThemeModel.light,
        resolved: resolved,
        measurer: TextMeasurer(),
        plotRect: builder.plotRect,
        chartRect: Offset.zero & size,
        cartesian: coord,
        seriesIndex: 0,
        option: option,
      );
      return (
        gradient: resolveLineVisualGradient(
          context,
          coord,
          const <Offset?>[],
        )!,
        coord: coord,
      );
    }

    test('symbols use visualMap colors and line/area share one gradient', () {
      final option = gradientOption();
      final scene = ChartScene();
      builderFor(option).buildInto(scene, const Size(400, 300));
      final root = seriesRoot(scene);

      // ECharts SSR: 10 -> rgb(26,230,0), 50 -> rgb(128,128,0),
      // 90 -> rgb(230,26,0) (Flutter Color.lerp allows ±1).
      final symbols = pathsIn(root)
          .where((path) =>
              path.fill != null &&
              path.stroke != null &&
              path.path.getBounds().width < 10)
          .toList();
      expect(symbols, hasLength(3));
      nearColor(symbols[0].stroke!.color, 26, 230, 0, reason: '10');
      nearColor(symbols[1].stroke!.color, 128, 128, 0, reason: '50');
      nearColor(symbols[2].stroke!.color, 230, 26, 0, reason: '90');
      // emptyCircle keeps its white fill.
      expect(
          symbols.every((path) => path.fill!.color == const Color(0xFFFFFFFF)),
          isTrue);

      final strokes = lineStrokes(root);
      expect(strokes, hasLength(1));
      expect(strokes.single.stroke!.shader, isNotNull,
          reason: 'the line stroke must be the visualMap gradient');
      final areaFills = pathsIn(root)
          .where((path) => path.fill != null && path.fill!.shader != null)
          .toList();
      expect(areaFills, hasLength(1), reason: 'the area and the line share the same gradient color');
    });

    test('visualMap overrides explicit itemStyle.color', () {
      final option = gradientOption();
      (option['series'] as List<Map<String, dynamic>>).first['itemStyle'] =
          <String, dynamic>{'color': '#0000ff'};
      final scene = ChartScene();
      builderFor(option).buildInto(scene, const Size(400, 300));
      final root = seriesRoot(scene);

      // The line still follows the visualMap gradient (ECharts visual encoding comes after itemStyle).
      expect(lineStrokes(root).single.stroke!.shader, isNotNull);
      final symbols = pathsIn(root)
          .where((path) =>
              path.fill != null &&
              path.stroke != null &&
              path.path.getBounds().width < 10)
          .toList();
      expect(symbols, hasLength(3));
      nearColor(symbols[0].stroke!.color, 26, 230, 0);
      nearColor(symbols[2].stroke!.color, 230, 26, 0);
    });

    test('dimension 1 maps to a vertical gradient, dimension 0 to horizontal',
        () {
      LineVisualGradient? specFor(int dimension) {
        final option = gradientOption(dimension: dimension);
        final model = ChartModel.parse(option);
        final builder = builderFor(option);
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));
        final coord = builder.cartesian!;
        final resolved = resolveTheme(
          theme: ThemeModel.light,
          optionOverrides: option,
        );
        final context = SeriesContext(
          model: model.series.first,
          theme: ThemeModel.light,
          resolved: resolved,
          measurer: TextMeasurer(),
          plotRect: builder.plotRect,
          cartesian: coord,
          seriesIndex: 0,
          option: option,
        );
        final points = <Offset?>[
          for (var i = 0; i < 3; i++)
            coord.toPixelByIndex(i, <num>[10, 50, 90][i]),
        ];
        return resolveLineVisualGradient(context, coord, points);
      }

      final vertical = specFor(1)!;
      expect(vertical.axis, LineVisualAxis.y);
      expect(vertical.start.dx, 0);
      expect(vertical.end.dx, 0);
      expect(vertical.start.dy, lessThan(vertical.end.dy));
      // ECharts `getVisualGradient`: both ends expand outward by tinyExtent = 10px,
      // then the pixel interval between the endpoints is normalized.
      final verticalSpan = vertical.end.dy - vertical.start.dy;
      expect(vertical.stops.first, closeTo(10 / verticalSpan, 1e-9));
      expect(vertical.stops.last, closeTo(1 - 10 / verticalSpan, 1e-9));
      for (var i = 1; i < vertical.stops.length; i++) {
        expect(vertical.stops[i], greaterThan(vertical.stops[i - 1]));
      }
      expect(vertical.colors, hasLength(vertical.stops.length));
      // The first/last stops are still the data endpoint colors, with a color difference of 0 (ECharts outerColors equal the endpoint colors
      // under a full range). Y-axis pixels go downward: top is the max 90 (red),
      // bottom is the min 10 (green).
      nearColor(vertical.colors.first, 230, 26, 0, reason: 'first stop');
      nearColor(vertical.colors.last, 26, 230, 0, reason: 'last stop');

      final horizontal = specFor(0)!;
      expect(horizontal.axis, LineVisualAxis.x);
      expect(horizontal.start.dy, 0);
      expect(horizontal.end.dy, 0);
      expect(horizontal.start.dx, lessThan(horizontal.end.dx));
      final horizontalSpan = horizontal.end.dx - horizontal.start.dx;
      expect(horizontal.stops.first, closeTo(10 / horizontalSpan, 1e-9));
      expect(horizontal.stops.last, closeTo(1 - 10 / horizontalSpan, 1e-9));
    });

    test('narrowed visualMap.range adds hard outOfRange boundary stops', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'yAxis': <String, dynamic>{'type': 'value'},
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'dimension': 0,
          'show': false,
          'range': <num>[30, 70],
          'inRange': <String, dynamic>{
            'color': <String>['#00ff00', '#ff0000'],
          },
          'outOfRange': <String, dynamic>{'color': '#0000ff'},
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[0, 0],
              <num>[50, 50],
              <num>[100, 100],
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final model = ChartModel.parse(option);
      final resolved = resolveTheme(
        theme: ThemeModel.light,
        optionOverrides: option,
      );
      final context = SeriesContext(
        model: model.series.first,
        theme: ThemeModel.light,
        resolved: resolved,
        measurer: TextMeasurer(),
        plotRect: builder.plotRect,
        cartesian: coord,
        seriesIndex: 0,
        option: option,
      );
      final points = <Offset?>[
        for (final pair in const <List<num>>[
          <num>[0, 0],
          <num>[50, 50],
          <num>[100, 100],
        ])
          coord.toPixel(pair[0], pair[1]),
      ];
      final gradient = resolveLineVisualGradient(context, coord, points)!;

      const outOfRange = Color(0xFF0000FF);
      // ECharts `getVisualMeta`: out-of-range segments use outOfRange (blue here);
      // each end of the range has a pair of hard-switch stops at the same offset. Stops are no longer sampled by data point:
      // full value range / range have 200 points each -> 60 + 1 + 201 + 1 + 60 = 323.
      expect(gradient.stops, hasLength(323));
      expect(gradient.colors.first, outOfRange);
      expect(gradient.colors.last, outOfRange);
      var outToIn = 0;
      var inToOut = 0;
      for (var i = 1; i < gradient.stops.length; i++) {
        if ((gradient.stops[i] - gradient.stops[i - 1]).abs() >= 1e-9) {
          continue;
        }
        if (gradient.colors[i - 1] == outOfRange &&
            gradient.colors[i] != outOfRange) {
          outToIn++;
        } else if (gradient.colors[i - 1] != outOfRange &&
            gradient.colors[i] == outOfRange) {
          inToOut++;
        }
      }
      // 30 -> out-of-range blue -> inRange; 70 -> inRange -> out-of-range blue.
      expect(outToIn, 1, reason: 'at range.min outOfRange -> inRange');
      expect(inToOut, 1, reason: 'at range.max inRange -> outOfRange');

      // Line stroke / area fill still share the same gradient.
      final strokes = lineStrokes(seriesRoot(scene));
      expect(strokes.single.stroke!.shader, isNotNull);
    });

    test('samples 200 points across the full visualMap extent', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'dimension': 0,
          'show': false,
          'inRange': <String, dynamic>{
            'color': <String>['#00ff00', '#ff0000'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[0, 0],
              <num>[100, 100],
            ],
          },
        ],
      };
      final gradient = resolveGradient(option).gradient;
      expect(gradient.axis, LineVisualAxis.x);
      // ECharts `getColorStopValues`: count = 200 + the trailing max.
      expect(gradient.stops, hasLength(201));
      expect(gradient.colors, hasLength(201));
      for (var i = 1; i < gradient.stops.length; i++) {
        expect(gradient.stops[i], greaterThan(gradient.stops[i - 1]));
      }
      final span = gradient.end.dx - gradient.start.dx;
      expect(gradient.stops.first, closeTo(10 / span, 1e-9));
      expect(gradient.stops.last, closeTo(1 - 10 / span, 1e-9));
      // Even sampling: adjacent stops have equal pixel spacing.
      final step = (gradient.stops.last - gradient.stops.first) / 200;
      for (var i = 1; i < gradient.stops.length; i++) {
        expect(gradient.stops[i] - gradient.stops[i - 1], closeTo(step, 1e-9));
      }
      // ECharts `visualMap` linearly maps the endpoint colors (tolerance 1%).
      nearColor(gradient.colors.first, 0, 255, 0, reason: 'extent.min');
      nearColor(gradient.colors[100], 128, 128, 0, reason: 'extent midpoint');
      nearColor(gradient.colors.last, 255, 0, 0, reason: 'extent.max');
    });

    test('clips full-domain stops to the canvas when data exceeds the plot',
        () {
      final resolved = resolveGradient(
        <String, dynamic>{
          'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
          'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
          'visualMap': <String, dynamic>{
            // The value range is far larger than the axis: sampled stops land outside the canvas.
            'min': -200,
            'max': 200,
            'dimension': 0,
            'show': false,
            'inRange': <String, dynamic>{
              'color': <String>['#00ff00', '#ff0000'],
            },
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <List<num>>[
                <num>[-20, 0],
                <num>[120, 0],
              ],
            },
          ],
        },
      );
      final gradient = resolved.gradient;
      final coord = resolved.coord;
      // Canvas width 600: the data range exceeds the canvas on both sides; after clipping to [0, 600]
      // both ends expand outward by 10px.
      expect(gradient.start.dx, closeTo(-10, 1e-9));
      expect(gradient.end.dx, closeTo(610, 1e-9));
      expect(gradient.stops.length, lessThan(201));
      final span = gradient.end.dx - gradient.start.dx;
      expect(gradient.stops.first, closeTo(10 / span, 1e-9));
      expect(gradient.stops.last, closeTo(1 - 10 / span, 1e-9));

      // Colors at the canvas edges are linearly interpolated from neighboring sampled stops (ECharts
      // `clipColorStops`' lerpStop), with value range -200..200.
      double colorValueAt(double pixel) {
        final zero = coord.xToPixel(0);
        final hundred = coord.xToPixel(100);
        return (pixel - zero) / (hundred - zero) * 100;
      }

      final first = Color.lerp(
        const Color(0xFF00FF00),
        const Color(0xFFFF0000),
        ((colorValueAt(0) + 200) / 400).clamp(0.0, 1.0),
      )!;
      final last = Color.lerp(
        const Color(0xFF00FF00),
        const Color(0xFFFF0000),
        ((colorValueAt(600) + 200) / 400).clamp(0.0, 1.0),
      )!;
      nearColor(gradient.colors.first, first.red, first.green, first.blue,
          reason: 'canvas left edge');
      nearColor(gradient.colors.last, last.red, last.green, last.blue,
          reason: 'canvas right edge');
    });

    test('category axis steps per category and aligns range edges to centers',
        () {
      Map<String, dynamic> optionFor({required bool categoriesOnY}) {
        return <String, dynamic>{
          'xAxis': categoriesOnY
              ? <String, dynamic>{'type': 'value', 'min': 0, 'max': 10}
              : <String, dynamic>{
                  'type': 'category',
                  'boundaryGap': false,
                  'data': <String>['a', 'b', 'c', 'd'],
                },
          'yAxis': categoriesOnY
              ? <String, dynamic>{
                  'type': 'category',
                  'boundaryGap': false,
                  'data': <String>['a', 'b', 'c', 'd'],
                }
              : <String, dynamic>{'type': 'value', 'min': 0, 'max': 10},
          'visualMap': <String, dynamic>{
            'min': 0,
            'max': 3,
            'dimension': categoriesOnY ? 1 : 0,
            'show': false,
            'range': <num>[1, 2],
            'inRange': <String, dynamic>{
              'color': <String>['#00ff00', '#ff0000'],
            },
            'outOfRange': <String, dynamic>{'color': '#0000ff'},
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <num>[1, 2, 3, 4],
            },
          ],
        };
      }

      const outOfRange = Color(0xFF0000FF);
      final horizontal = resolveGradient(optionFor(categoriesOnY: false));
      final horizontalGradient = horizontal.gradient;
      expect(horizontalGradient.axis, LineVisualAxis.x);
      // 4 categories + one pair of same-offset hard switches at each bound; after deduping same pixel + same color
      // there are 6 stops (categories 1 / 2 each contribute one hard-edge pair).
      expect(horizontalGradient.stops, hasLength(6));
      final horizontalSwitches = <int>[
        for (var i = 1; i < horizontalGradient.stops.length; i++)
          if ((horizontalGradient.stops[i] - horizontalGradient.stops[i - 1])
                  .abs() <
              1e-9)
            i,
      ];
      expect(horizontalSwitches, hasLength(2));
      final horizontalSpan =
          horizontalGradient.end.dx - horizontalGradient.start.dx;
      double centerOffset(int index) =>
          (horizontal.coord.xToPixel(index) - horizontalGradient.start.dx) /
          horizontalSpan;
      // Lower bound (category 1 center): outOfRange -> inRange.
      expect(horizontalGradient.stops[horizontalSwitches.first],
          closeTo(centerOffset(1), 1e-9));
      expect(
          horizontalGradient.colors[horizontalSwitches.first - 1], outOfRange);
      expect(horizontalGradient.colors[horizontalSwitches.first],
          isNot(outOfRange));
      // Upper bound (category 2 center): inRange -> outOfRange. ECharts' out hard switch
      // has the same value as the last inRange value, so it lands on the category center rather than the gap.
      expect(horizontalGradient.stops[horizontalSwitches.last],
          closeTo(centerOffset(2), 1e-9));
      expect(horizontalGradient.colors[horizontalSwitches.last - 1],
          isNot(outOfRange));
      expect(horizontalGradient.colors[horizontalSwitches.last], outOfRange);
      // The first/last stops land on the centers of categories 0 / 3.
      expect(
          horizontalGradient.stops.first, closeTo(10 / horizontalSpan, 1e-9));
      expect(horizontalGradient.stops.last,
          closeTo(1 - 10 / horizontalSpan, 1e-9));
      expect(horizontalGradient.colors.first, outOfRange);
      expect(horizontalGradient.colors.last, outOfRange);

      final vertical = resolveGradient(optionFor(categoriesOnY: true));
      final verticalGradient = vertical.gradient;
      expect(verticalGradient.axis, LineVisualAxis.y);
      expect(verticalGradient.stops, hasLength(6));
      final verticalSwitches = <int>[
        for (var i = 1; i < verticalGradient.stops.length; i++)
          if ((verticalGradient.stops[i] - verticalGradient.stops[i - 1])
                  .abs() <
              1e-9)
            i,
      ];
      expect(verticalSwitches, hasLength(2));
      // The y category axis has downward pixels: after inversion the smaller-pixel side is categories 3 -> 2; at category 2 it is
      // outOfRange -> inRange; at category 1 it is inRange -> outOfRange.
      expect(verticalGradient.colors[verticalSwitches.first - 1], outOfRange);
      expect(
          verticalGradient.colors[verticalSwitches.first], isNot(outOfRange));
      expect(verticalGradient.colors[verticalSwitches.last - 1],
          isNot(outOfRange));
      expect(verticalGradient.colors[verticalSwitches.last], outOfRange);
      expect(verticalGradient.start.dx, 0);
      expect(verticalGradient.end.dx, 0);
      expect(verticalGradient.start.dy, lessThan(verticalGradient.end.dy));
    });

    test('data exactly on range.min / range.max adds no extra stops', () {
      final resolved = resolveGradient(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'dimension': 0,
          'show': false,
          'range': <num>[30, 70],
          'inRange': <String, dynamic>{
            'color': <String>['#00ff00', '#ff0000'],
          },
          'outOfRange': <String, dynamic>{'color': '#0000ff'},
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[30, 0],
              <num>[70, 0],
            ],
          },
        ],
      });
      final gradient = resolved.gradient;
      final coord = resolved.coord;
      const outOfRange = Color(0xFF0000FF);
      final switches = <int>[
        for (var i = 1; i < gradient.stops.length; i++)
          if ((gradient.stops[i] - gradient.stops[i - 1]).abs() < 1e-9) i,
      ];
      // One hard-switch group at each end of the range; no extra group appears when a data point lands exactly on a boundary.
      expect(switches, hasLength(2));
      expect(gradient.colors.first, outOfRange);
      expect(gradient.colors.last, outOfRange);
      final span = gradient.end.dx - gradient.start.dx;
      double offsetOf(num value) =>
          (coord.xToPixel(value) - gradient.start.dx) / span;
      expect(gradient.stops[switches.first], closeTo(offsetOf(30), 1e-9));
      expect(gradient.stops[switches.last], closeTo(offsetOf(70), 1e-9));
      // Same-offset boundary stops keep only the out->in / in->out pair.
      for (final index in switches) {
        var group = 1;
        while (index - group >= 0 &&
            (gradient.stops[index - group] - gradient.stops[index]).abs() <
                1e-9) {
          group++;
        }
        expect(group, lessThanOrEqualTo(2));
      }
    });

    test('range boundary order follows axis direction (inverse x / y)', () {
      ({
        LineVisualGradient gradient,
        CartesainCoord coord,
      }) resolveGradient({
        required int dimension,
        required bool xInverse,
        required bool yInverse,
      }) {
        final option = <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'value',
            'min': 0,
            'max': 100,
            if (xInverse) 'inverse': true,
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            'min': 0,
            'max': 100,
            if (yInverse) 'inverse': true,
          },
          'visualMap': <String, dynamic>{
            'min': 0,
            'max': 100,
            'dimension': dimension,
            'show': false,
            'range': <num>[30, 70],
            'inRange': <String, dynamic>{
              'color': <String>['#00ff00', '#ff0000'],
            },
            'outOfRange': <String, dynamic>{'color': '#0000ff'},
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': const <List<num>>[
                <num>[0, 0],
                <num>[50, 50],
                <num>[100, 100],
              ],
            },
          ],
        };
        final builder = builderFor(option);
        builder.buildInto(ChartScene(), const Size(400, 300));
        final coord = builder.cartesian!;
        final model = ChartModel.parse(option);
        final resolved = resolveTheme(
          theme: ThemeModel.light,
          optionOverrides: option,
        );
        final context = SeriesContext(
          model: model.series.first,
          theme: ThemeModel.light,
          resolved: resolved,
          measurer: TextMeasurer(),
          plotRect: builder.plotRect,
          cartesian: coord,
          seriesIndex: 0,
          option: option,
        );
        final points = <Offset?>[
          for (final pair in const <List<num>>[
            <num>[0, 0],
            <num>[50, 50],
            <num>[100, 100],
          ])
            coord.toPixel(pair[0], pair[1]),
        ];
        return (
          gradient: resolveLineVisualGradient(context, coord, points)!,
          coord: coord,
        );
      }

      const outOfRange = Color(0xFF0000FF);
      // ECharts `LineView.getVisualGradient` maps stops to pixels and sorts them ascending
      // (reversing the whole list when values ascend in reverse), so regardless of whether the axis is inverse, the first boundary in ascending
      // pixel order is outOfRange -> inRange and the second is inRange ->
      // outOfRange. x inverse / y default direction / y inverse must all hold.
      final cases = <({int dimension, bool xInverse, bool yInverse})>[
        (dimension: 0, xInverse: true, yInverse: false),
        (dimension: 1, xInverse: false, yInverse: false),
        (dimension: 1, xInverse: false, yInverse: true),
      ];
      for (final config in cases) {
        final resolved = resolveGradient(
          dimension: config.dimension,
          xInverse: config.xInverse,
          yInverse: config.yInverse,
        );
        final gradient = resolved.gradient;
        final coord = resolved.coord;
        final horizontal = config.dimension == 0;

        final pixels = <double>[
          for (final value in const <num>[0, 50, 100])
            horizontal ? coord.xToPixel(value) : coord.yToPixel(value),
        ];
        final minPixel = pixels.reduce(math.min) - 10;
        final maxPixel = pixels.reduce(math.max) + 10;
        double offsetOf(num value) =>
            ((horizontal ? coord.xToPixel(value) : coord.yToPixel(value)) -
                minPixel) /
            (maxPixel - minPixel);

        final switches = <int>[
          for (var i = 1; i < gradient.stops.length; i++)
            if ((gradient.stops[i] - gradient.stops[i - 1]).abs() < 1e-9) i,
        ];
        expect(switches, hasLength(2), reason: 'one hard switch pair at each end of the range');
        // Boundary stops still land on the pixels of their range values; an inverted axis changes direction only, not position.
        expect(
          gradient.stops[switches.first],
          closeTo(math.min(offsetOf(30), offsetOf(70)), 1e-9),
        );
        expect(
          gradient.stops[switches.last],
          closeTo(math.max(offsetOf(30), offsetOf(70)), 1e-9),
        );
        expect(
          gradient.colors[switches.first - 1],
          outOfRange,
          reason: 'range.min boundary: the smaller-pixel side is the out-of-range segment ($config)',
        );
        expect(gradient.colors[switches.first], isNot(outOfRange));
        expect(gradient.colors[switches.last - 1], isNot(outOfRange));
        expect(
          gradient.colors[switches.last],
          outOfRange,
          reason: 'range.max boundary: the larger-pixel side is the out-of-range segment ($config)',
        );
      }
    });

    test('dataset non-coordinate dimension falls back to the series line color',
        () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <List<Object?>>[
            <Object?>['score', 'x', 'y'],
            <Object?>[10, 1, 10],
            <Object?>[50, 2, 50],
            <Object?>[90, 3, 90],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'dimension': 0, // score: an extra dataset source column, not x / y
          'show': false,
          'inRange': <String, dynamic>{
            'color': <String>['#00ff00', '#ff0000'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'encode': <String, dynamic>{'x': 'x', 'y': 'y'},
            'areaStyle': <String, dynamic>{},
          },
        ],
      };
      final scene = ChartScene();
      builderFor(option).buildInto(scene, const Size(400, 300));
      final root = seriesRoot(scene);
      final palette = ThemeModel.light.colorPalette;

      final strokes = lineStrokes(root);
      expect(strokes, hasLength(1));
      expect(strokes.single.stroke!.shader, isNull, reason: 'non-coordinate dimensions do not produce a line gradient');
      expect(strokes.single.stroke!.color, palette[0]);
      final area = pathsIn(root).firstWhere((path) =>
          path.fill != null &&
          path.stroke == null &&
          path.fill!.shader == null);
      expect(area.fill!.color.opacity, closeTo(0.7, 0.01));
      expect(area.fill!.color.red, palette[0].red);

      final symbols = pathsIn(root)
          .where((path) =>
              path.fill != null &&
              path.stroke != null &&
              path.path.getBounds().width < 10)
          .toList();
      expect(symbols, hasLength(3));
      nearColor(symbols[0].stroke!.color, 26, 230, 0, reason: 'score 10');
      nearColor(symbols[1].stroke!.color, 128, 128, 0, reason: 'score 50');
      nearColor(symbols[2].stroke!.color, 230, 26, 0, reason: 'score 90');
    });

    test('piecewise still wins over a continuous gradient', () {
      final option = gradientOption();
      option['visualMap'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'piecewise',
          'dimension': 0,
          'show': false,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'gte': 0, 'lt': 1, 'color': '#0000ff'},
            <String, dynamic>{'gte': 1, 'lt': 2, 'color': '#00ffff'},
            <String, dynamic>{'gte': 2, 'lte': 3, 'color': '#00ff00'},
          ],
        },
      ];
      final scene = ChartScene();
      builderFor(option).buildInto(scene, const Size(400, 300));
      final strokes = lineStrokes(seriesRoot(scene));
      // Segmented paths are all solid-color strokes, never mixed with the visualMap gradient.
      expect(strokes, isNotEmpty);
      expect(strokes.every((path) => path.stroke!.shader == null), isTrue);
    });
  });

  test('endLabel renders series name to the right of the last point', () {
    final Map<String, dynamic> option = optionWith(
      <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Series A',
          'type': 'line',
          'data': <num>[1, 3, 2, 4],
          'endLabel': <String, dynamic>{
            'show': true,
            'formatter': '{a} ({c})',
            'distance': 12,
          },
        },
      ],
    );
    final ChartScene scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(600, 300));
    final List<TextElement> texts = textsIn(seriesRoot(scene));
    expect(texts.map((TextElement text) => text.spec.text),
        contains('Series A (4)'));
    final TextElement label = texts
        .firstWhere((TextElement text) => text.spec.text == 'Series A (4)');
    final PathElement line = lineStrokes(seriesRoot(scene)).first;
    expect(label.offset.dx, greaterThan(line.path.getBounds().right));
  });
}

/// Record each series' [SeriesContext.stackBase], to verify the accumulation convention.
class _StackProbe extends SeriesRenderer {
  _StackProbe(this.captured);

  final Map<String, List<num?>> captured;

  @override
  GroupElement build(SeriesContext context) {
    final name = context.model.name;
    if (name != null) captured[name] = List<num?>.of(context.stackBase);
    return GroupElement();
  }
}
