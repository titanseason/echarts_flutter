import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/interaction/legend_component.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/chord_series.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:echarts_flutter/src/theme/theme_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// Layout / ribbon / label / interaction contract for the `chord` series.
///
/// **Expected-value basis**: `400 x 300` canvas, default `center: ['50%','50%']`
/// (center `(200, 150)`), default `radius: ['70%','80%']`
/// (base `min(400,300)/2 = 150` -> inner radius 105 / outer radius 120).
/// Default `padAngle: 3`, `startAngle: 90` (internally -90°), `clockwise: true`.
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

  Map<String, dynamic> chordOption({
    required List<Object?> data,
    required List<Map<String, dynamic>> links,
    Map<String, dynamic>? series,
  }) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'chord',
          'data': data,
          'links': links,
          ...?series,
        },
      ],
    };
  }

  SeriesContext contextFor(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
    int seriesIndex = 0,
  }) {
    final model = ChartModel.parse(option);
    final series = model.series[seriesIndex];
    final resolved = resolveTheme(
      theme: ThemeModel.light,
      optionOverrides: option,
      seriesOverrides: series.raw,
    );
    return SeriesContext(
      model: series,
      theme: ThemeModel.light,
      resolved: resolved,
      measurer: TextMeasurer(),
      plotRect: Offset.zero & size,
      chartRect: Offset.zero & size,
      seriesIndex: seriesIndex,
      option: option,
    );
  }

  ChordLayout layoutOf(Map<String, dynamic> option) =>
      ChordLayout.compute(contextFor(option));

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

  List<Map<String, dynamic>> simpleLinks() => <Map<String, dynamic>>[
        <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
        <String, dynamic>{'source': 'A', 'target': 'C', 'value': 20},
        <String, dynamic>{'source': 'B', 'target': 'D', 'value': 20},
      ];

  List<Object?> simpleNodes() => <Object?>[
        <String, dynamic>{'name': 'A'},
        <String, dynamic>{'name': 'B'},
        <String, dynamic>{'name': 'C'},
        <String, dynamic>{'name': 'D'},
      ];

  group('layout', () {
    test('default center / radius and incident totals', () {
      final layout = layoutOf(chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
      ));
      expect(layout.center, const Offset(200, 150));
      expect(layout.innerRadius, closeTo(105, 1e-9));
      expect(layout.outerRadius, closeTo(120, 1e-9));
      expect(layout.nodes, hasLength(4));
      expect(
        <String>[for (final node in layout.nodes) node.name],
        <String>['A', 'B', 'C', 'D'],
      );
      expect(
        <double>[for (final node in layout.nodes) node.total],
        <double>[60, 60, 20, 20],
      );
      expect(
        <int>[for (final node in layout.nodes) node.linkCount],
        <int>[2, 2, 1, 1],
      );
    });

    test('angles are proportional and padAngle is subtracted first', () {
      final layout = layoutOf(chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
      ));
      // 360 - 4 * 3 = 348; the ratio of 60 / 160 to 20 / 160.
      expect(layout.paddingAngle, 3);
      expect(layout.minAngle, 0);
      expect(layout.startAngle, -90);
      expect(layout.nodes[0].spanAngle, closeTo(130.5, 1e-9));
      expect(layout.nodes[1].spanAngle, closeTo(130.5, 1e-9));
      expect(layout.nodes[2].spanAngle, closeTo(43.5, 1e-9));
      expect(layout.nodes[3].spanAngle, closeTo(43.5, 1e-9));
      // Exactly back at the start after the last node (including 4 pads).
      final sum = layout.nodes.fold<double>(
        0,
        (value, node) => value + node.spanAngle.abs(),
      );
      expect(
          sum + layout.paddingAngle * layout.nodes.length, closeTo(360, 1e-9));
      expect(layout.nodes[1].startAngle, closeTo(-90 + 130.5 + 3, 1e-9));
    });

    test('clockwise: false flips the sweep direction but keeps the order', () {
      final layout = layoutOf(chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{'clockwise': false},
      ));
      expect(layout.clockwise, isFalse);
      expect(layout.nodes[0].startAngle, closeTo(-90, 1e-9));
      expect(layout.nodes[0].spanAngle, closeTo(-130.5, 1e-9));
      expect(layout.nodes[0].endAngle, closeTo(-220.5, 1e-9));
      expect(layout.nodes[1].startAngle, closeTo(-223.5, 1e-9));
    });

    test('minAngle borrows sequentially from the first surplus node (CHORD-02)',
        () {
      final layout = layoutOf(chordOption(
        data: <Object?>[
          <String, dynamic>{'name': 'A'},
          <String, dynamic>{'name': 'B'},
          <String, dynamic>{'name': 'C'},
          <String, dynamic>{'name': 'D'},
          <String, dynamic>{'name': 'E'},
          <String, dynamic>{'name': 'F'},
        ],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
          <String, dynamic>{'source': 'B', 'target': 'C', 'value': 20},
          <String, dynamic>{'source': 'E', 'target': 'A', 'value': 5},
        ],
        series: <String, dynamic>{'minAngle': 30},
      ));
      expect(layout.nodes, hasLength(6));
      // Unit angle 342 / 130; A's original span is 1539/13, and the gap of 999/13 is lent entirely by A
      // in data order; B / C keep their original spans, D / E / F are raised to 30.
      expect(layout.nodes[0].spanAngle, closeTo(540 / 13, 1e-9));
      expect(layout.nodes[1].spanAngle, closeTo(2052 / 13, 1e-9));
      expect(layout.nodes[2].spanAngle, closeTo(684 / 13, 1e-9));
      for (var i = 3; i < 6; i++) {
        expect(layout.nodes[i].spanAngle, closeTo(30, 1e-9));
      }
      // Only A's ratio is rewritten by the borrowed angle; D / E / F are visited only after the gap is fully lent,
      // so their ratio stays 1 (sub-arcs still drawn at the original ratio).
      expect(layout.nodes[0].ratio, closeTo(20 / 57, 1e-9));
      for (var i = 1; i < 6; i++) {
        expect(layout.nodes[i].ratio, 1);
      }
      expect(layout.nodes[0].startAngle, closeTo(-90, 1e-9));
      expect(
        layout.nodes[1].startAngle,
        closeTo(-90 + 540 / 13 + 3, 1e-9),
      );
      expect(layout.nodes[3].linkCount, 0);
      expect(layout.nodes[4].linkCount, 1);
      expect(layout.nodes[5].linkCount, 0);
      // Ribbon sub-arcs: A→B source / target, and E→A source / target.
      final ab = layout.links.firstWhere(
        (link) => link.sourceName == 'A' && link.targetName == 'B',
      );
      expect(ab.sourceEndAngle - ab.sourceStartAngle, closeTo(480 / 13, 1e-9));
      expect(ab.targetEndAngle - ab.targetStartAngle, closeTo(1368 / 13, 1e-9));
      final ea = layout.links.firstWhere(
        (link) => link.sourceName == 'E' && link.targetName == 'A',
      );
      expect(ea.sourceEndAngle - ea.sourceStartAngle, closeTo(171 / 13, 1e-9));
      expect(ea.targetEndAngle - ea.targetStartAngle, closeTo(60 / 13, 1e-9));
    });

    test('minAngle deficit borrowing depends on data order', () {
      final layout = layoutOf(chordOption(
        data: <Object?>[
          <String, dynamic>{'name': 'E'},
          <String, dynamic>{'name': 'A'},
          <String, dynamic>{'name': 'B'},
          <String, dynamic>{'name': 'C'},
          <String, dynamic>{'name': 'D'},
          <String, dynamic>{'name': 'F'},
        ],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
          <String, dynamic>{'source': 'B', 'target': 'C', 'value': 20},
          <String, dynamic>{'source': 'E', 'target': 'A', 'value': 5},
        ],
        series: <String, dynamic>{'minAngle': 30},
      ));
      // E comes first, so the gap is still there when it is visited: ratio = 30 / (5 * 342 / 130).
      expect(layout.nodes[0].name, 'E');
      expect(layout.nodes[0].ratio, closeTo(130 / 57, 1e-9));
      final ea = layout.links.firstWhere(
        (link) => link.sourceName == 'E' && link.targetName == 'A',
      );
      expect(ea.sourceEndAngle - ea.sourceStartAngle, closeTo(30, 1e-9));
      // A is still the only node that really lends angle; D / F keep ratio 1.
      final a = layout.nodes.firstWhere((node) => node.name == 'A');
      expect(a.spanAngle, closeTo(540 / 13, 1e-9));
      expect(a.ratio, closeTo(20 / 57, 1e-9));
      final d = layout.nodes.firstWhere((node) => node.name == 'D');
      final f = layout.nodes.firstWhere((node) => node.name == 'F');
      expect(d.ratio, 1);
      expect(f.ratio, 1);
    });

    test('CHORD-01 fixture keeps proportional spans (non-regression)', () {
      final layout = layoutOf(chordOption(
        data: <Object?>[
          <String, dynamic>{'name': 'A'},
          <String, dynamic>{'name': 'B'},
          <String, dynamic>{'name': 'C'},
          <String, dynamic>{'name': 'D'},
        ],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
          <String, dynamic>{'source': 'A', 'target': 'C', 'value': 20},
          <String, dynamic>{'source': 'B', 'target': 'D', 'value': 20},
        ],
        series: <String, dynamic>{
          'clockwise': false,
          'lineStyle': <String, dynamic>{'color': 'target'},
        },
      ));
      expect(
        <double>[for (final node in layout.nodes) node.spanAngle.abs()],
        <double>[130.5, 130.5, 43.5, 43.5],
      );
      expect(<double>[for (final node in layout.nodes) node.ratio],
          <double>[1, 1, 1, 1]);
      expect(layout.nodes[0].startAngle, closeTo(-90, 1e-9));
      expect(layout.nodes[0].endAngle, closeTo(-220.5, 1e-9));
      expect(layout.nodes[1].startAngle, closeTo(-223.5, 1e-9));
    });

    test('zero-value isolated node consumes a padAngle slot', () {
      final layout = layoutOf(chordOption(
        data: <Object?>[
          <String, dynamic>{'name': 'A'},
          <String, dynamic>{'name': 'B'},
          <String, dynamic>{'name': 'Z'},
          <String, dynamic>{'name': 'C'},
        ],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
          <String, dynamic>{'source': 'B', 'target': 'C', 'value': 20},
        ],
      ));
      expect(
        <String>[for (final node in layout.nodes) node.name],
        <String>['A', 'B', 'C'],
      );
      // Only 3 nodes are drawable: 342 -> 351 / 120; Z is not drawn but still advances the pad when positioned.
      expect(layout.nodes[0].spanAngle, closeTo(117, 1e-9));
      expect(layout.nodes[1].spanAngle, closeTo(175.5, 1e-9));
      expect(layout.nodes[2].spanAngle, closeTo(58.5, 1e-9));
      expect(layout.nodes[1].startAngle, closeTo(30, 1e-9));
      expect(layout.nodes[2].startAngle, closeTo(211.5, 1e-9));
      expect(layout.nodes[2].endAngle, closeTo(270, 1e-9));
    });

    test('a too-large padAngle is clamped so the ring still closes', () {
      final layout = layoutOf(chordOption(
        data: simpleNodes(),
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
          <String, dynamic>{'source': 'B', 'target': 'C', 'value': 10},
          <String, dynamic>{'source': 'C', 'target': 'D', 'value': 10},
          <String, dynamic>{'source': 'D', 'target': 'A', 'value': 10},
        ],
        series: <String, dynamic>{'padAngle': 100, 'minAngle': 0},
      ));
      expect(layout.paddingAngle, closeTo(90, 1e-9));
      expect(layout.nodes, hasLength(4));
      for (final node in layout.nodes) {
        expect(node.spanAngle, closeTo(0, 1e-9));
      }
    });

    test(
        'explicit node value can enlarge a node but links only fill their stubs',
        () {
      final layout = layoutOf(chordOption(
        data: <Object?>[
          <String, dynamic>{'name': 'A', 'value': 100},
          <String, dynamic>{'name': 'B'},
        ],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
        ],
      ));
      expect(layout.nodes[0].total, 100);
      expect(layout.nodes[1].total, 10);
      // An empty arc is left at the tail of A's node: sub-arcs only take the width assigned by link value.
      final link = layout.links.single;
      expect(
        (link.sourceEndAngle - link.sourceStartAngle).abs(),
        lessThan(layout.nodes[0].spanAngle.abs()),
      );
    });

    test('empty data / no valid links / degenerate radius produce empty layout',
        () {
      expect(
          layoutOf(chordOption(data: const <Object?>[], links: const []))
              .isEmpty,
          isTrue);
      expect(
        layoutOf(chordOption(
          data: simpleNodes(),
          links: <Map<String, dynamic>>[
            <String, dynamic>{'source': 'A', 'target': 'B', 'value': 0},
            <String, dynamic>{'source': 'A', 'target': 'B', 'value': -5},
          ],
        )).isEmpty,
        isTrue,
      );
      expect(
        layoutOf(chordOption(
          data: simpleNodes(),
          links: simpleLinks(),
          series: <String, dynamic>{
            'radius': <String>['80%', '70%']
          },
        )).isEmpty,
        isTrue,
      );
    });

    test('unknown endpoints and invalid values are skipped independently', () {
      final layout = layoutOf(chordOption(
        data: simpleNodes(),
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
          <String, dynamic>{'source': 'A', 'target': 'X', 'value': 50},
          <String, dynamic>{'source': 'A', 'target': 'B'},
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 0},
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': -1},
        ],
      ));
      expect(layout.links, hasLength(1));
      expect(layout.links.single.value, 10);
      final a = layout.nodes.firstWhere((node) => node.name == 'A');
      final b = layout.nodes.firstWhere((node) => node.name == 'B');
      expect(a.total, 10);
      expect(b.total, 10);
      expect(a.linkCount, 1);
    });

    test('links accept numeric node indexes as well as names', () {
      final layout = layoutOf(chordOption(
        data: simpleNodes(),
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 0, 'target': 1, 'value': 5},
        ],
      ));
      expect(layout.links.single.sourceName, 'A');
      expect(layout.links.single.targetName, 'B');
      expect(layout.links.single.value, 5);
    });

    test('string node data uses the string itself as the node name', () {
      final layout = layoutOf(chordOption(
        data: <Object?>['A', 'B'],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 7},
        ],
      ));
      expect(<String>[for (final node in layout.nodes) node.name],
          <String>['A', 'B']);
      expect(layout.nodes[0].total, 7);
    });

    test('links without data synthesize nodes from endpoints', () {
      final option = chordOption(
        data: const <Object?>[],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
          <String, dynamic>{'source': 'B', 'target': 'C', 'value': 5},
        ],
      );
      final layout = layoutOf(option);
      expect(
        <String>[for (final node in layout.nodes) node.name],
        <String>['A', 'B', 'C'],
      );
      expect(
        <double>[for (final node in layout.nodes) node.total],
        <double>[10, 15, 5],
      );
      expect(layout.links, hasLength(2));
      final result = build2(option);
      final root = seriesRoot(result.scene);
      expect(
        pathsIn(root).where((path) => path.id?.contains(':item:') ?? false),
        hasLength(3),
      );
      expect(
        pathsIn(root).where((path) => path.id?.contains(':edge:') ?? false),
        hasLength(2),
      );
    });

    test('links with numeric endpoints synthesize nodes as well', () {
      final layout = layoutOf(chordOption(
        data: const <Object?>[],
        links: <Map<String, dynamic>>[
          <String, dynamic>{'source': 0, 'target': 1, 'value': 4},
        ],
      ));
      expect(
        <String>[for (final node in layout.nodes) node.name],
        <String>['0', '1'],
      );
      expect(layout.links.single.sourceName, '0');
      expect(layout.links.single.targetName, '1');
    });

    test('a Map node without a name is rendered by dataIndex but not in legend',
        () {
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'data': <Object?>[
              <String, dynamic>{'value': 3},
              <String, dynamic>{'name': 'B'},
            ],
            'links': <Map<String, dynamic>>[
              <String, dynamic>{'source': 0, 'target': 'B', 'value': 5},
            ],
          },
        ],
      };
      final layout = layoutOf(option);
      expect(<String>[for (final node in layout.nodes) node.name],
          <String>['0', 'B']);
      expect(layout.nodes.first.total, 5);

      final legend = layoutLegend(
        model: ChartModel.parse(option),
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
        hiddenSeries: const <int>{},
      );
      // Placeholder name "0" does not enter the legend; only B, with an explicit name, appears.
      expect(<String>[for (final item in legend!.items) item.label],
          <String>['B']);
    });

    test('legend.selected removes a node and its incident ribbons', () {
      final layout = layoutOf(<String, dynamic>{
        'legend': <String, dynamic>{
          'selected': <String, dynamic>{'A': false},
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'data': simpleNodes(),
            'links': <Map<String, dynamic>>[
              <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
              <String, dynamic>{'source': 'B', 'target': 'C', 'value': 20},
            ],
          },
        ],
      });
      expect(<String>[for (final node in layout.nodes) node.name],
          <String>['B', 'C']);
      expect(layout.links, hasLength(1));
      expect(layout.links.single.sourceName, 'B');
      final b = layout.nodes.firstWhere((node) => node.name == 'B');
      expect(b.total, 20);
      expect(b.linkCount, 1);
    });
  });

  group('ribbon geometry', () {
    test('ribbon starts and ends at the source / target stub endpoints', () {
      final option = chordOption(data: simpleNodes(), links: simpleLinks());
      final layout = layoutOf(option);
      final result = build2(option);
      final ribbons = <PathElement>[
        for (final path in pathsIn(seriesRoot(result.scene)))
          if (path.id == 'series:0:edge:0') path,
      ];
      expect(ribbons, hasLength(1));
      final metric = ribbons.single.path.computeMetrics().first;
      final start = metric.getTangentForOffset(0)!.position;
      final link = layout.links.first;
      expect((start - link.s1).distance, lessThan(1e-6));
      // The end returns to s1 (path closed).
      final end = metric.getTangentForOffset(metric.length)!.position;
      expect((end - link.s1).distance, lessThan(1e-6));
    });

    test('lineStyle.color source / target / gradient resolves as documented',
        () {
      Map<String, dynamic> make(Object? color) => chordOption(
            data: simpleNodes(),
            links: simpleLinks(),
            series: <String, dynamic>{
              'lineStyle': <String, dynamic>{'color': color},
            },
          );
      final source = layoutOf(make('source')).links.first;
      final target = layoutOf(make('target')).links.first;
      final gradient = layoutOf(make('gradient')).links.first;

      expect(source.color, isNot(target.color));
      expect(source.isGradient, isFalse);
      expect(target.isGradient, isFalse);
      expect(gradient.isGradient, isTrue);
      expect(gradient.color, source.color);
      expect(gradient.gradientTarget, target.color);

      final result = build2(make('gradient'));
      final ribbon = pathsIn(seriesRoot(result.scene))
          .firstWhere((path) => path.id == 'series:0:edge:0');
      expect(ribbon.fill!.shader, isNotNull);
    });

    test('lineStyle.opacity / width and per-link overrides are applied', () {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'data': simpleNodes(),
            'lineStyle': <String, dynamic>{'opacity': 0.5, 'width': 2},
            'links': <Map<String, dynamic>>[
              <String, dynamic>{'source': 'A', 'target': 'B', 'value': 40},
              <String, dynamic>{
                'source': 'A',
                'target': 'C',
                'value': 20,
                'lineStyle': <String, dynamic>{'opacity': 0.1, 'width': 4},
              },
            ],
          },
        ],
      };
      final layout = layoutOf(option);
      expect(layout.links[0].opacity, 0.5);
      expect(layout.links[0].strokeWidth, 2);
      expect(layout.links[1].opacity, 0.1);
      expect(layout.links[1].strokeWidth, 4);

      final result = build2(option);
      final ribbons = <PathElement>[
        for (final path in pathsIn(seriesRoot(result.scene)))
          if (path.id?.startsWith('series:0:edge:') ?? false) path,
      ];
      expect(ribbons, hasLength(2));
      expect(ribbons[0].opacity, 0.5);
      expect(ribbons[1].opacity, 0.1);
      expect(ribbons[1].stroke, isNotNull);
    });

    test('a zero inner radius renders nodes but skips ribbons', () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{'radius': '80%'},
      );
      final layout = layoutOf(option);
      expect(layout.innerRadius, 0);
      expect(layout.links, isEmpty);
      expect(layout.nodes, hasLength(4));
      final result = build2(option);
      final paths = pathsIn(seriesRoot(result.scene));
      expect(
        paths.where((path) => path.id?.contains(':edge:') ?? false),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id?.contains(':item:') ?? false),
        hasLength(4),
      );
    });
  });

  group('nodes and labels', () {
    test('node fill / border / opacity follow itemStyle and palette', () {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'data': <Object?>[
              <String, dynamic>{
                'name': 'A',
                'itemStyle': <String, dynamic>{
                  'color': const Color(0xFF112233)
                },
              },
              <String, dynamic>{'name': 'B'},
            ],
            'itemStyle': <String, dynamic>{
              'borderColor': const Color(0xFFFFFFFF),
              'borderWidth': 2,
              'opacity': 0.8,
            },
            'links': <Map<String, dynamic>>[
              <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
            ],
          },
        ],
      };
      final layout = layoutOf(option);
      expect(layout.nodes[0].color, const Color(0xFF112233));
      final result = build2(option);
      final arcs = <PathElement>[
        for (final path in pathsIn(seriesRoot(result.scene)))
          if (path.id?.contains(':item:') ?? false) path,
      ];
      expect(arcs, hasLength(2));
      expect(arcs[0].fill!.color, const Color(0xFF112233));
      expect(arcs[0].strokeWidth, 2);
      expect(arcs[0].stroke!.color, const Color(0xFFFFFFFF));
      expect(arcs[0].opacity, 0.8);
    });

    test('borderRadius produces a path that stays inside the ring bounds', () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'itemStyle': <String, dynamic>{
            'borderRadius': <int>[0, 15],
          },
        },
      );
      final layout = layoutOf(option);
      final result = build2(option);
      final arc = pathsIn(seriesRoot(result.scene))
          .firstWhere((path) => path.id?.contains(':item:') ?? false);
      // `Path.getBounds()` is a conservative estimate for arcs (it exceeds the true outline); judge by sampled points.
      final outer = Rect.fromCircle(
        center: layout.center,
        radius: layout.outerRadius,
      ).inflate(1);
      final metric = arc.path.computeMetrics().first;
      for (var d = 0.0; d <= metric.length; d += 1) {
        final point = metric.getTangentForOffset(d)!.position;
        expect(outer.contains(point), isTrue, reason: 'point=$point');
      }
    });

    test('outside labels default to the node color', () {
      final option = chordOption(data: simpleNodes(), links: simpleLinks());
      final layout = layoutOf(option);
      final result = build2(option);
      final texts = textsIn(seriesRoot(result.scene));
      expect(texts, hasLength(4));
      expect(<String>[for (final text in texts) text.spec.text],
          <String>['A', 'B', 'C', 'D']);
      for (var i = 0; i < texts.length; i++) {
        // ECharts ChordPiece attached labels default to `style.fill`:
        // The official CHORD-02 also uses the node color, not the outside #333.
        expect(texts[i].spec.style.color, layout.nodes[i].color);
        expect(texts[i].spec.style.color, isNot(const Color(0xFF333333)));
        // Default outside: the distance from the text center to the center exceeds the outer radius.
        final distance =
            (texts[i].boundingRect.center - layout.center).distance;
        expect(distance, greaterThan(layout.outerRadius));
      }
    });

    test('inside labels also default to the node color', () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'label': <String, dynamic>{'position': 'inside'},
        },
      );
      final layout = layoutOf(option);
      final texts = textsIn(seriesRoot(build2(option).scene));
      expect(texts, hasLength(4));
      for (var i = 0; i < texts.length; i++) {
        expect(texts[i].spec.style.color, layout.nodes[i].color);
      }
    });

    test("label.color: 'inherit' keeps the node color outside and inside", () {
      for (final position in <String>['outside', 'inside']) {
        final option = chordOption(
          data: simpleNodes(),
          links: simpleLinks(),
          series: <String, dynamic>{
            'label': <String, dynamic>{
              'position': position,
              'color': 'inherit',
            },
          },
        );
        final layout = layoutOf(option);
        final texts = textsIn(seriesRoot(build2(option).scene));
        expect(texts, hasLength(4));
        for (var i = 0; i < texts.length; i++) {
          expect(texts[i].spec.style.color, layout.nodes[i].color,
              reason: position);
        }
      }
    });

    test('explicit label.color wins over the node color', () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'label': <String, dynamic>{
            'position': 'inside',
            'color': '#ABCDEF',
          },
        },
      );
      final texts = textsIn(seriesRoot(build2(option).scene));
      expect(texts, hasLength(4));
      expect(
        texts.map((text) => text.spec.style.color).toSet(),
        <Color>{const Color(0xFFABCDEF)},
      );
    });

    test('label.position: inside puts the text at the mid radius', () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'label': <String, dynamic>{'position': 'inside'},
        },
      );
      final layout = layoutOf(option);
      final result = build2(option);
      final texts = textsIn(seriesRoot(result.scene));
      final midRadius = (layout.innerRadius + layout.outerRadius) / 2;
      for (var i = 0; i < texts.length; i++) {
        final distance =
            (texts[i].boundingRect.center - layout.center).distance;
        expect(distance, closeTo(midRadius, 2));
      }
    });

    test('label.show: false and label.formatter are honoured', () {
      final hidden = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'label': <String, dynamic>{'show': false},
        },
      );
      expect(textsIn(seriesRoot(build2(hidden).scene)), isEmpty);

      final formatted = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'label': <String, dynamic>{'formatter': '{b}: {c}'},
        },
      );
      final texts = textsIn(seriesRoot(build2(formatted).scene));
      expect(texts.first.spec.text, 'A: 60');
    });
  });

  group('interaction', () {
    test('one SeriesPoint per node at the arc midpoint', () {
      final option = chordOption(data: simpleNodes(), links: simpleLinks());
      final result = build2(option);
      final points = result.builder.interaction!.points
          .where((point) => point.seriesType == 'chord')
          .toList();
      expect(points, hasLength(4));
      final layout = layoutOf(option);
      for (var i = 0; i < points.length; i++) {
        expect(points[i].dataIndex, layout.nodes[i].dataIndex);
        expect(points[i].dataName, layout.nodes[i].name);
        expect(points[i].value, layout.nodes[i].total);
        expect(points[i].pixel, layout.nodes[i].midPixel);
        expect(points[i].dimensionTexts![1], '${layout.nodes[i].linkCount}');
      }
    });

    test('item tooltip shows node name + total / links', () {
      final option = chordOption(data: simpleNodes(), links: simpleLinks());
      final result = build2(option);
      final point = result.builder.interaction!.points
          .firstWhere((point) => point.dataName == 'A');
      final content = buildItemTooltip(
        model: result.builder.interaction!,
        point: point,
        option: option,
      );
      expect(content, isNotNull);
      expect(content!.title, 'A');
      expect(content.rows, hasLength(2));
      expect(content.rows[0].name, 'total');
      expect(content.rows[0].value, '60');
      expect(content.rows[1].name, 'links');
      expect(content.rows[1].value, '2');
    });

    test('a named chord series keeps only the node name in the tooltip title',
        () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{'name': 'Relations'},
      );
      final result = build2(option);
      final point = result.builder.interaction!.points
          .firstWhere((point) => point.dataName == 'A');
      final content = buildItemTooltip(
        model: result.builder.interaction!,
        point: point,
        option: option,
      );
      expect(content, isNotNull);
      expect(content!.title, 'A');
    });

    test('chord-only visualMap draws no controller; mixed heatmap keeps it',
        () {
      final chordOnly = chordOption(data: simpleNodes(), links: simpleLinks());
      chordOnly['visualMap'] = <String, dynamic>{
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'color': <String>['#eeeeee', '#ff0000'],
        },
      };
      final chordResult = build2(chordOnly);
      expect(chordResult.builder.visualMapLayout, isNull);

      final mixed = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['b'],
        },
        'visualMap': <String, dynamic>{
          'min': 0,
          'max': 100,
          'inRange': <String, dynamic>{
            'color': <String>['#eeeeee', '#ff0000'],
          },
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'data': simpleNodes(),
            'links': simpleLinks(),
          },
          <String, dynamic>{
            'type': 'heatmap',
            'data': <Object?>[
              <Object?>['a', 'b', 50],
            ],
          },
        ],
      };
      final mixedResult = build2(mixed);
      expect(mixedResult.builder.visualMapLayout, isNotNull);
    });

    test('emphasis keeps the target node and dims others on focus: self', () {
      final option = chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
        series: <String, dynamic>{
          'emphasis': <String, dynamic>{'focus': 'self'},
        },
      );
      final result = build2(
        option,
        emphasisTarget: EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      );
      final root = seriesRoot(result.scene);
      final arcs = <PathElement>[
        for (final path in pathsIn(root))
          if (path.id?.contains(':item:') ?? false) path,
      ];
      final a = arcs.firstWhere((path) => path.id == 'series:0:item:0');
      final b = arcs.firstWhere((path) => path.id == 'series:0:item:1');
      expect(a.opacity, closeTo(1, 1e-9));
      expect(b.opacity, closeTo(0.1, 1e-9));
      // A's incoming ribbons keep their original brightness; B-D ribbons are dimmed.
      final ribbons = <PathElement>[
        for (final path in pathsIn(root))
          if (path.id?.startsWith('series:0:edge:') ?? false) path,
      ];
      final ab = ribbons.firstWhere((path) => path.id == 'series:0:edge:0');
      final bd = ribbons.firstWhere((path) => path.id == 'series:0:edge:2');
      expect(ab.opacity, closeTo(0.2, 1e-9));
      expect(bd.opacity, closeTo(0.02, 1e-9));
    });

    test('legend items are node names, including string node data', () {
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'data': <Object?>['A', 'B', 'C'],
            'links': <Map<String, dynamic>>[
              <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
              <String, dynamic>{'source': 'B', 'target': 'C', 'value': 5},
            ],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final layout = layoutLegend(
        model: model,
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
        hiddenSeries: const <int>{},
      );
      expect(layout, isNotNull);
      expect(
        <String>[for (final item in layout!.items) item.label],
        <String>['A', 'B', 'C'],
      );
      expect(
        <int?>[for (final item in layout.items) item.dataIndex],
        <int?>[0, 1, 2],
      );
    });

    test('no cartesian axes are built for a chord-only option', () {
      final result = build2(chordOption(
        data: simpleNodes(),
        links: simpleLinks(),
      ));
      final axisLines = pathsIn(backgroundRoot(result.scene))
          .where((path) => path.id == 'axisLine');
      expect(axisLines, isEmpty);
    });
  });

  group('option validation', () {
    test('dataset and non-none coordinate systems are rejected', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'dataset': <String, dynamic>{
            'source': <List<Object?>>[
              <Object?>['A', 'B', 1],
            ],
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'chord'},
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
      for (final system in <String>['matrix', 'parallel', 'cartesian2d']) {
        expect(
          () => ChartModel.parse(<String, dynamic>{
            'matrix': <String, dynamic>{
              'x': <String, dynamic>{
                'data': <String>['x']
              },
              'y': <String, dynamic>{
                'data': <String>['y']
              },
            },
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'chord',
                'coordinateSystem': system,
                'data': simpleNodes(),
                'links': simpleLinks(),
              },
            ],
          }),
          throwsA(isA<UnsupportedError>()),
          reason: system,
        );
      }
    });

    test('coordinateSystem: none is accepted', () {
      final model = ChartModel.parse(<String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'chord',
            'coordinateSystem': 'none',
            'data': simpleNodes(),
            'links': simpleLinks(),
          },
        ],
      });
      expect(model.series.single.type, 'chord');
      expect(model.series.single.effectiveCoordinateSystem, 'none');
    });
  });

  test('angles in the layout stay finite for tiny / large values', () {
    final layout = layoutOf(chordOption(
      data: simpleNodes(),
      links: <Map<String, dynamic>>[
        <String, dynamic>{
          'source': 'A',
          'target': 'B',
          'value': 1e-9,
        },
        <String, dynamic>{
          'source': 'C',
          'target': 'D',
          'value': 1e12,
        },
      ],
    ));
    for (final node in layout.nodes) {
      expect(node.startAngle.isFinite, isTrue);
      expect(node.endAngle.isFinite, isTrue);
      expect(node.midPixel.dx.isFinite, isTrue);
      expect(node.midPixel.dy.isFinite, isTrue);
    }
    for (final link in layout.links) {
      expect(link.s1.dx.isFinite, isTrue);
      expect(link.t2.dy.isFinite, isTrue);
    }
  });
}
