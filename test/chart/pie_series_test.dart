import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Path, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pie rendering contract (SP3 Task 5).
///
/// **Invariants**
/// - Angles start from `startAngle` (option angle, default 90° = 12 o'clock) and internally take
///   `-startAngle` (ECharts `pieLayout.ts`), growing clockwise when `clockwise: true`;
///   the last sector fills the remaining angle, totaling exactly 360°;
/// - `radius` defaults to `[0, '50%']`, with percentages based on `min(chartRect width, height) / 2`;
///   the array form `[inner radius, outer radius]` is a ring;
/// - `center` defaults to `['50%', '50%']`, with percentages based on the `chartRect` width / height,
///   and numbers in px relative to the canvas top-left (ECharts `getCircleLayout`'s viewRect is the whole
///   canvas, not the plot with the grid inset removed);
/// - With `roseType: 'radius'` / `'area'`, sector radii vary linearly with value;
/// - All-zero / empty data outputs an empty group (`ChartBuilder` mounts no series layer root) and produces no NaN;
/// - `label.show` (default `true`) produces one [TextElement] per valid sector;
///   `labelLine.show` (default `true`) produces a straight line from the outer arc midpoint to the text.
///
/// **Where the expected values come from**: `.refs/echarts/src/chart/pie/pieLayout.ts` and
/// `src/chart/pie/PieSeries.ts#defaultOption` (`startAngle: 90`,
/// `clockwise: true`, `radius: [0, '50%']`, `center: ['50%', '50%']`).
/// angles normalized to `[0, 360)`.
double _normalizeDegrees(double degrees) {
  final wrapped = degrees % 360;
  return wrapped < 0 ? wrapped + 360 : wrapped;
}

void main() {
  const Size chartSize = Size(400, 300);

  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
  }

  ({ChartBuilder builder, ChartScene scene}) render(
    Map<String, dynamic> series,
  ) {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[series],
    };
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    return (builder: builder, scene: scene);
  }

  ({ChartBuilder builder, ChartScene scene}) renderMany(
    List<Map<String, dynamic>> series,
  ) {
    final option = <String, dynamic>{'series': series};
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    return (builder: builder, scene: scene);
  }

  /// Series layer root (for an empty chart `ChartBuilder` mounts no root and returns null).
  Element? seriesRoot(ChartScene scene) => scene.layerRoot(ChartLayer.series);

  List<PathElement> pathsIn(Element? root) {
    final paths = <PathElement>[];
    if (root == null) return paths;
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  /// Sector paths (filled), in dataIndex order.
  List<PathElement> sectorsIn(ChartScene scene) => <PathElement>[
        for (final path in pathsIn(seriesRoot(scene)))
          if (path.fill != null) path,
      ];

  /// Guide line paths (stroke only).
  List<PathElement> labelLinesIn(ChartScene scene) => <PathElement>[
        for (final path in pathsIn(seriesRoot(scene)))
          if (path.stroke != null) path,
      ];

  List<TextElement> textsIn(Element? root) {
    final texts = <TextElement>[];
    if (root == null) return texts;
    if (root is TextElement) texts.add(root);
    for (final child in root.children) {
      texts.addAll(textsIn(child));
    }
    return texts;
  }

  List<RichTextElement> richTextsIn(Element? root) {
    final texts = <RichTextElement>[];
    if (root == null) return texts;
    if (root is RichTextElement) texts.add(root);
    for (final child in root.children) {
      texts.addAll(richTextsIn(child));
    }
    return texts;
  }

  /// Sample points along a path (each contour split evenly by length, at most about [samples]).
  List<Offset> samplePath(Path path, {int samples = 360}) {
    final points = <Offset>[];
    for (final metric in path.computeMetrics()) {
      final length = metric.length;
      if (length <= 0) continue;
      final step = math.max(length / samples, 0.25);
      for (var d = 0.0; d <= length; d += step) {
        final tangent = metric.getTangentForOffset(d);
        if (tangent != null) points.add(tangent.position);
      }
    }
    return points;
  }

  /// The angle (degrees, [0, 360)) of a sampled point on the path far enough from [center], relative to the center.
  ///
  /// Filter near-center points: a sector's two radial edges pass through the center, and their angles are set by float noise.
  List<double> arcAngles(Path path, Offset center, {double minDistance = 1.5}) {
    return <double>[
      for (final point in samplePath(path))
        if ((point - center).distance >= minDistance)
          _normalizeDegrees(math.atan2(
                point.dy - center.dy,
                point.dx - center.dx,
              ) *
              180 /
              math.pi),
    ];
  }

  double maxRadius(Path path, Offset center) {
    var maxDistance = 0.0;
    for (final point in samplePath(path)) {
      final distance = (point - center).distance;
      if (distance > maxDistance) maxDistance = distance;
    }
    return maxDistance;
  }

  /// Assert a path is a sector "starting at [start] and sweeping [span] degrees along [direction] (1 clockwise / -1 counterclockwise)":
  /// sampled points' angular offsets from the start fall in `[0, span]`.
  void expectSectorSpan(
    Path path,
    Offset center, {
    required double start,
    required double span,
    double direction = 1,
  }) {
    final angles = arcAngles(path, center);
    final deltas = <double>[
      for (final angle in angles)
        // Float noise near the start may land at 359.999… (equivalent to 0); snap it back to 0 first.
        _normalizeDegrees((angle - start) * direction) >= 360 - 1e-3
            ? 0
            : _normalizeDegrees((angle - start) * direction),
    ];
    expect(angles, isNotEmpty);
    expect(
      deltas.reduce(math.min),
      closeTo(0, 1.0),
      reason: 'sector should start at $start°',
    );
    expect(
      deltas.reduce(math.max),
      closeTo(span, 1.0),
      reason: 'sector should span $span° from $start°',
    );
  }

  Rect unionBounds(List<PathElement> paths) {
    var union = paths.first.path.getBounds();
    for (final path in paths.skip(1)) {
      union = union.expandToInclude(path.path.getBounds());
    }
    return union;
  }

  group('angles', () {
    test('4 equal values span exactly 90° each from 12 o\'clock clockwise', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));

      // Internal angles are -90 + 90i → normalized 270, 0, 90, 180.
      for (var i = 0; i < 4; i++) {
        expectSectorSpan(
          sectors[i].path,
          center,
          start: 270.0 + 90.0 * i,
          span: 90,
        );
      }
    });

    test('startAngle 90 / clockwise: true starts at 12 o\'clock (y-up)', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'startAngle': 90,
        'clockwise': true,
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));

      // Sector 0 spans 12 o'clock → 3 o'clock: every arc point is at or above
      // the centre and never left of it (a 180°-rotated pie would be below).
      final arc = <Offset>[
        for (final point in samplePath(sectors[0].path))
          if ((point - center).distance >= 1.5) point,
      ];
      expect(arc, isNotEmpty);
      for (final point in arc) {
        expect(point.dy, lessThanOrEqualTo(center.dy + 0.5),
            reason: 'default pie sector 0 must sit above the centre');
        expect(point.dx, greaterThanOrEqualTo(center.dx - 0.5),
            reason: 'default pie sector 0 must sit right of the centre');
      }
    });

    test('clockwise: false sweeps counter-clockwise from startAngle', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'clockwise': false,
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));

      expectSectorSpan(
        sectors[0].path,
        center,
        start: 270,
        span: 90,
        direction: -1,
      );
      expectSectorSpan(
        sectors[1].path,
        center,
        start: 180,
        span: 90,
        direction: -1,
      );
    });

    test('minAngle lifts tiny sectors and the rest still closes at 360°', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[98, 1, 1],
        'minAngle': 10,
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(3));

      // A 1% sector is under 10° -> each is padded to 10°; the 98 sector takes the remaining 340°.
      // Internal angles start at -90: sector 1 starts at -90+340 = 250, sector 2 at 260.
      expectSectorSpan(sectors[1].path, center, start: 250, span: 10);
      expectSectorSpan(sectors[2].path, center, start: 260, span: 10);
      expectSectorSpan(sectors[0].path, center, start: 270, span: 340);
    });

    test('a single value closes the full 360° circle', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[5],
        'label': <String, dynamic>{'show': false},
      });
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(1));
      final bounds = sectors.single.path.getBounds();
      final center = r.builder.chartRect.center;
      final radius =
          math.min(r.builder.chartRect.width, r.builder.chartRect.height) /
              2 *
              0.5;
      expect(bounds.center.dx, closeTo(center.dx, 0.5));
      expect(bounds.center.dy, closeTo(center.dy, 0.5));
      expect(bounds.width, closeTo(radius * 2, 1.0));
      expect(bounds.height, closeTo(radius * 2, 1.0));
    });
  });

  group('radius', () {
    test('center and radius are honoured (numbers are chart-relative px)', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'center': <num>[100, 150],
        'radius': 40,
        'label': <String, dynamic>{'show': false},
      });
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));
      final bounds = unionBounds(sectors);
      final chart = r.builder.chartRect;
      final cx = chart.left + 100;
      final cy = chart.top + 150;
      expect(bounds.left, closeTo(cx - 40, 0.5));
      expect(bounds.top, closeTo(cy - 40, 0.5));
      expect(bounds.right, closeTo(cx + 40, 0.5));
      expect(bounds.bottom, closeTo(cy + 40, 0.5));
    });

    test('donut [inner, outer] leaves a hole at the center', () {
      final donut = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'radius': <Object>['40%', '60%'],
        'label': <String, dynamic>{'show': false},
      });
      final center = donut.builder.chartRect.center;
      final chart = donut.builder.chartRect;
      final base = math.min(chart.width, chart.height) / 2;
      final inner = base * 0.4;
      final outer = base * 0.6;

      final sectors = sectorsIn(donut.scene);
      expect(sectors, hasLength(4));
      expect(maxRadius(sectors[0].path, center), closeTo(outer, 1.0));

      // The first sector spans 270°..360° (12 o'clock -> 3 o'clock); take the polar angle in that quadrant (315°) to check the ring.
      const midAngle = 315 * math.pi / 180;
      final onRing = center +
          Offset(math.cos(midAngle), math.sin(midAngle)) *
              ((inner + outer) / 2);
      final inHole =
          center + Offset(math.cos(midAngle), math.sin(midAngle)) * (inner / 2);
      expect(sectors[0].path.contains(center), isFalse,
          reason: 'donut center must not be painted');
      expect(sectors[0].path.contains(inHole), isFalse,
          reason: 'inner radius hole must stay empty');
      expect(sectors[0].path.contains(onRing), isTrue,
          reason: 'ring body must be painted');
    });

    test('single-item donut keeps its hole (full-circle even-odd branch)', () {
      final donut = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[5],
        'radius': <Object>['40%', '60%'],
        'label': <String, dynamic>{'show': false},
      });
      final center = donut.builder.chartRect.center;
      final chart = donut.builder.chartRect;
      final base = math.min(chart.width, chart.height) / 2;
      final inner = base * 0.4;
      final outer = base * 0.6;

      final sectors = sectorsIn(donut.scene);
      expect(sectors, hasLength(1));
      final path = sectors.single.path;
      expect(maxRadius(path, center), closeTo(outer, 1.0));
      expect(path.contains(center), isFalse,
          reason: 'donut center must not be painted');
      // Inner-hole points in all four cardinal directions must be empty, and the ring must be colored.
      for (var quarter = 0; quarter < 4; quarter++) {
        final radians = quarter * math.pi / 2;
        final direction = Offset(math.cos(radians), math.sin(radians));
        expect(path.contains(center + direction * (inner / 2)), isFalse,
            reason: 'hole must stay empty at quarter $quarter');
        expect(
            path.contains(center + direction * ((inner + outer) / 2)), isTrue,
            reason: 'ring must be painted at quarter $quarter');
      }
    });

    test('default radius uses the chart rect, not the grid plot rect', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'label': <String, dynamic>{'show': false},
      });
      final chart = r.builder.chartRect;
      final plot = r.builder.plotRect;
      expect(plot, isNot(chart),
          reason: 'grid insets must make plotRect smaller than chartRect');
      final outer = math.min(chart.width, chart.height) / 2 * 0.5;
      // A 400x300 canvas -> 75 px; only 62 px remain after the grid inset.
      expect(outer, closeTo(75, 0.01));
      final bounds = unionBounds(sectorsIn(r.scene));
      expect(bounds.center.dx, closeTo(chart.center.dx, 0.5));
      expect(bounds.center.dy, closeTo(chart.center.dy, 0.5));
      expect(bounds.width, closeTo(outer * 2, 1.0));
      expect(bounds.height, closeTo(outer * 2, 1.0));
    });

    test('a plain pie sector contains the center (contrast for donut)', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'radius': <Object>['60%'],
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));
      expect(sectors[0].path.contains(center), isTrue);
    });
  });

  group('rose', () {
    test('roseType radius scales sector radii with the value', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 2, 3, 4],
        'roseType': 'radius',
        'radius': <Object>['10%', '50%'],
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final chart = r.builder.chartRect;
      final base = math.min(chart.width, chart.height) / 2;
      final inner = base * 0.1;
      final outer = base * 0.5;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));

      final radii = <double>[
        for (final sector in sectors) maxRadius(sector.path, center),
      ];
      for (var i = 0; i < 4; i++) {
        final expected = inner + (i + 1) / 4 * (outer - inner);
        expect(radii[i], closeTo(expected, 1.0),
            reason: 'rose radius #$i follows linearMap(value, [0, max])');
      }
      expect(radii[0], lessThan(radii[1]));
      expect(radii[1], lessThan(radii[2]));
      expect(radii[2], lessThan(radii[3]));
    });

    test('roseType area keeps equal angles but scales radii', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 2, 3, 4],
        'roseType': 'area',
        'radius': <Object>['0%', '50%'],
        'label': <String, dynamic>{'show': false},
      });
      final center = r.builder.chartRect.center;
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(4));
      for (var i = 0; i < 4; i++) {
        expectSectorSpan(
          sectors[i].path,
          center,
          start: 270.0 + 90.0 * i,
          span: 90,
        );
      }
      expect(
        maxRadius(sectors[0].path, center),
        lessThan(maxRadius(sectors[3].path, center)),
      );
    });
  });

  group('degenerate data', () {
    test('all-zero data produces an empty group without NaN', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[0, 0, 0, 0],
      });
      expect(pathsIn(seriesRoot(r.scene)), isEmpty);
      expect(textsIn(seriesRoot(r.scene)), isEmpty);
    });

    test('empty data produces an empty group', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <Object>[],
      });
      expect(pathsIn(seriesRoot(r.scene)), isEmpty);
      expect(textsIn(seriesRoot(r.scene)), isEmpty);
    });

    test('radius 0 produces an empty group', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 2, 3],
        'radius': 0,
      });
      expect(pathsIn(seriesRoot(r.scene)), isEmpty);
    });
  });

  group('colors', () {
    /// Sector fill colors under the [seriesIndex]-th series root group (declaration order).
    List<Color> fillsOf(ChartScene scene, int seriesIndex) {
      final root = seriesRoot(scene)!.children.firstWhere(
            (child) => child.id == 'series-root:$seriesIndex',
          );
      return <Color>[
        for (final path in pathsIn(root))
          if (path.fill != null) path.fill!.color,
      ];
    }

    test('palette follows dataIndex; itemStyle.color overrides every sector',
        () {
      final palette = ThemeModel.light.colorPalette;
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 2, 3],
        'label': <String, dynamic>{'show': false},
      });
      final sectors = sectorsIn(r.scene);
      expect(sectors, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(sectors[i].fill!.color, palette[i]);
      }

      final override = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 2, 3],
        'itemStyle': <String, dynamic>{'color': '#ff0000'},
        'label': <String, dynamic>{'show': false},
      });
      for (final sector in sectorsIn(override.scene)) {
        expect(sector.fill!.color, const Color(0xFFFF0000));
      }
    });

    test('EX-pie-labelLine-adjust shares one palette scope across three pies',
        () {
      // ECharts `dataColorPaletteTask`: all colorBy:'data' pies share one
      // scope and consume the 9-color theme palette in declaration order; the 2nd / 3rd pies do not reset to palette[0].
      final palette = ThemeModel.light.colorPalette;
      final r = renderMany(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A Visitor from Saint Petersburg', 'value': 5.6},
            <String, dynamic>{'name': 'The Complete Works of Dostoevsky', 'value': 1},
            <String, dynamic>{'name': 'Records of the Grand Historian: Annotated Complete Translation (all 6 volumes)', 'value': 0.8},
            <String, dynamic>{'name': 'Gardner\'s Art Through the Ages', 'value': 0.5},
            <String, dynamic>{'name': 'Surfaces and Essences', 'value': 0.5},
            <String, dynamic>{'name': 'Other', 'value': 3.8},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Galactic Empire 5: Toward the Foundation', 'value': 3.8},
            <String, dynamic>{'name': 'Yu Jun\'s Product Methodology', 'value': 2.3},
            <String, dynamic>{'name': 'Art\'s Escape', 'value': 2.2},
            <String, dynamic>{'name': 'Memoirs of the First World War (all five volumes)', 'value': 1.3},
            <String, dynamic>{'name': 'The Essence of Scrum', 'value': 1.2},
            <String, dynamic>{'name': 'Other', 'value': 5.7},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Klein Bottle', 'value': 3.5},
            <String, dynamic>{'name': 'The Most Important Thing in Investing', 'value': 2.8},
            <String, dynamic>{'name': 'A Brief History of China', 'value': 1.7},
            <String, dynamic>{'name': 'You Should Fly to Your Mountain Like a Bird', 'value': 1.4},
            <String, dynamic>{'name': 'Surfaces and Essences', 'value': 0.5},
            <String, dynamic>{'name': 'Other', 'value': 3.8},
          ],
        },
      ]);

      expect(fillsOf(r.scene, 0), <Color>[
        palette[0],
        palette[1],
        palette[2],
        palette[3],
        palette[4],
        palette[5],
      ]);
      // The second pie continues from palette[6]; "Other" shares series0's name -> reuses palette[5].
      expect(fillsOf(r.scene, 1), <Color>[
        palette[6],
        palette[7],
        palette[8],
        palette[0],
        palette[1],
        palette[5],
      ]);
      // The third pie keeps advancing; "Surfaces and Essences" reuses palette[4], "Other" reuses palette[5].
      expect(fillsOf(r.scene, 2), <Color>[
        palette[2],
        palette[3],
        palette[4],
        palette[5],
        palette[4],
        palette[5],
      ]);
    });

    test('same name reuses the first assigned color across pies', () {
      final palette = ThemeModel.light.colorPalette;
      final r = renderMany(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Shared', 'value': 1},
            <String, dynamic>{'name': 'A', 'value': 1},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Shared', 'value': 1},
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
        },
      ]);

      expect(fillsOf(r.scene, 0), <Color>[palette[0], palette[1]]);
      // "Shared" reuses palette[0] and takes no new slot; B takes the next slot, palette[2].
      expect(fillsOf(r.scene, 1), <Color>[palette[0], palette[2]]);
    });

    test('explicit itemStyle.color does not consume a palette slot', () {
      final palette = ThemeModel.light.colorPalette;
      final r = renderMany(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'A',
              'value': 1,
              'itemStyle': <String, dynamic>{'color': '#ff0000'},
            },
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'C', 'value': 1},
          ],
        },
      ]);

      expect(fillsOf(r.scene, 0), <Color>[const Color(0xFFFF0000), palette[0]]);
      // A's explicit color takes no slot, so C still takes its color from palette[1].
      expect(fillsOf(r.scene, 1), <Color>[palette[1]]);
    });

    test('a single pie keeps palette[dataIndex] colors', () {
      final palette = ThemeModel.light.colorPalette;
      final r = render(<String, dynamic>{
        'type': 'pie',
        'label': <String, dynamic>{'show': false},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'A', 'value': 1},
          <String, dynamic>{'name': 'B', 'value': 1},
          <String, dynamic>{'name': 'C', 'value': 1},
        ],
      });
      expect(fillsOf(r.scene, 0), <Color>[palette[0], palette[1], palette[2]]);
    });

    test('colorBy series uses one palette color for every sector', () {
      final palette = ThemeModel.light.colorPalette;
      final r = renderMany(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 1},
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
        },
        <String, dynamic>{
          'type': 'pie',
          'colorBy': 'series',
          'label': <String, dynamic>{'show': false},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'C', 'value': 1},
            <String, dynamic>{'name': 'D', 'value': 1},
          ],
        },
      ]);
      expect(fillsOf(r.scene, 0), <Color>[palette[0], palette[1]]);
      // colorBy:'series' does not enter the per-item scope; all use seriesIndex colors.
      expect(fillsOf(r.scene, 1), <Color>[palette[1], palette[1]]);
    });
  });

  group('labels', () {
    test('one label text per sector when label.show is true', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'label': <String, dynamic>{'show': true},
      });
      expect(textsIn(seriesRoot(r.scene)), hasLength(4));
    });

    test('label.show false skips texts and label lines', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'label': <String, dynamic>{'show': false},
      });
      expect(textsIn(seriesRoot(r.scene)), isEmpty);
      expect(labelLinesIn(r.scene), isEmpty);
      expect(sectorsIn(r.scene), hasLength(4));
    });

    test('labelLine.show false keeps texts but skips guide lines', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'labelLine': <String, dynamic>{'show': false},
      });
      expect(textsIn(seriesRoot(r.scene)), hasLength(4));
      expect(labelLinesIn(r.scene), isEmpty);
    });

    test('label.position inside anchors at the sector mid-radius', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'radius': <Object>['40%', '60%'],
        'label': <String, dynamic>{'position': 'inside'},
      });
      final chart = r.builder.chartRect;
      final center = chart.center;
      final base = math.min(chart.width, chart.height) / 2;
      final midRadius = base * 0.5;
      final texts = textsIn(seriesRoot(r.scene));
      expect(texts, hasLength(4));
      // The first sector spans 270°..360°, midpoint 315°.
      const midAngle = 315 * math.pi / 180;
      final expected =
          center + Offset(math.cos(midAngle), math.sin(midAngle)) * midRadius;
      expect(texts[0].boundingRect.center.dx, closeTo(expected.dx, 1.0),
          reason: 'inside label must sit at the mid-radius');
      expect(texts[0].boundingRect.center.dy, closeTo(expected.dy, 1.0),
          reason: 'inside label must sit at the mid-radius');
      expect(labelLinesIn(r.scene), isEmpty,
          reason: 'inside labels need no guide line');
    });

    test('inside labels auto-pick contrast color from the sector fill', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'label': <String, dynamic>{'position': 'inside'},
      });
      final texts = textsIn(seriesRoot(r.scene));
      expect(texts, hasLength(4));
      // The first sector is palette blue #5070DD (lum 0.45) -> #eee.
      expect(texts[0].spec.style.color, const Color(0xFFEEEEEE));
    });

    test('label.position center anchors at the pie center', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'radius': <Object>['40%', '60%'],
        'label': <String, dynamic>{'position': 'center'},
      });
      final center = r.builder.chartRect.center;
      final texts = textsIn(seriesRoot(r.scene));
      expect(texts, hasLength(4));
      for (final text in texts) {
        expect(text.boundingRect.center.dx, closeTo(center.dx, 1.0));
        expect(text.boundingRect.center.dy, closeTo(center.dy, 1.0));
        // center is the pie's overall center label and must not take the sector inside contrast color.
        expect(text.spec.style.color, const Color(0xFF333333));
      }
      expect(labelLinesIn(r.scene), isEmpty,
          reason: 'center labels need no guide line');
    });

    test('default label position stays outside the outer arc', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'data': <num>[1, 1, 1, 1],
        'radius': <Object>['40%', '60%'],
      });
      final center = r.builder.chartRect.center;
      final chart = r.builder.chartRect;
      final outer = math.min(chart.width, chart.height) / 2 * 0.6;
      final texts = textsIn(seriesRoot(r.scene));
      expect(texts, hasLength(4));
      expect(
          (texts[0].boundingRect.center - center).distance, greaterThan(outer));
    });

    test('label.text uses the data name and formatter placeholders', () {
      final r = render(<String, dynamic>{
        'type': 'pie',
        'name': 'Visit Source',
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'A', 'value': 1},
          <String, dynamic>{'name': 'B', 'value': 3},
          <String, dynamic>{'name': 'C', 'value': 1},
          <String, dynamic>{'name': 'D', 'value': 1},
        ],
        'label': <String, dynamic>{'formatter': '{b}: {d}%'},
      });
      final texts = textsIn(seriesRoot(r.scene));
      expect(texts, hasLength(4));
      expect(texts.map((text) => text.spec.text).toList(),
          <String>['A: 16.67%', 'B: 50%', 'C: 16.67%', 'D: 16.67%']);
    });
  });
  group('series viewRect layout', () {
    ({ChartBuilder builder, ChartScene scene}) renderAt(
      Map<String, dynamic> option,
      Size size,
    ) {
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, size);
      return (builder: builder, scene: scene);
    }

    List<List<PathElement>> sectorsBySeries(ChartScene scene) {
      final root = seriesRoot(scene);
      if (root == null) return <List<PathElement>>[];
      return <List<PathElement>>[
        for (final child in root.children)
          <PathElement>[
            for (final path in pathsIn(child))
              if (path.fill != null) path,
          ],
      ];
    }

    test('three side-by-side pies use their own left/right viewRect', () {
      Map<String, dynamic> pie(String left, Object right) => <String, dynamic>{
            'type': 'pie',
            'radius': '25%',
            'center': <String>['50%', '50%'],
            'left': left,
            'right': right,
            'top': 0,
            'bottom': 0,
            'label': <String, dynamic>{'show': false},
            'data': <num>[1, 1, 1, 1],
          };
      final result = renderAt(
        <String, dynamic>{
          'series': <Map<String, dynamic>>[
            pie('0', '66.6667%'),
            pie('33.3333%', '33.3333%'),
            pie('66.6667%', 0),
          ],
        },
        const Size(800, 520),
      );
      final groups = sectorsBySeries(result.scene);
      expect(groups, hasLength(3));
      const width = 800 / 3;
      const radius = width / 2 * 0.25;
      for (var i = 0; i < 3; i++) {
        expect(groups[i], hasLength(4));
        final bounds = unionBounds(groups[i]);
        expect(bounds.center.dx, closeTo(width * (i + 0.5), 0.6));
        expect(bounds.center.dy, closeTo(260, 0.6));
        expect(bounds.width, closeTo(radius * 2, 1.0));
        expect(bounds.height, closeTo(radius * 2, 1.0));
      }
      // The three pies' sector bboxes must not overlap (at least their centers differ).
      final first = unionBounds(groups[0]);
      final second = unionBounds(groups[1]);
      final third = unionBounds(groups[2]);
      expect(first.right, lessThan(second.left));
      expect(second.right, lessThan(third.left));
    });

    test('three stacked pies honour top/height percentages', () {
      final result = renderAt(
        <String, dynamic>{
          'series': <Map<String, dynamic>>[
            for (final top in <String>['0%', '33.3%', '66.6%'])
              <String, dynamic>{
                'type': 'pie',
                'radius': <num>[20, 60],
                'left': 'center',
                'width': 400,
                'top': top,
                'height': '33.33%',
                'label': <String, dynamic>{'show': false},
                // 4 equal parts -> 90° each, so Path.getBounds does not expand from Bezier control points.
                'data': <num>[1, 1, 1, 1],
              },
          ],
        },
        const Size(800, 520),
      );
      final groups = sectorsBySeries(result.scene);
      expect(groups, hasLength(3));
      for (var i = 0; i < 3; i++) {
        final bounds = unionBounds(groups[i]);
        expect(bounds.center.dx, closeTo(400, 0.6));
        expect(bounds.center.dy, closeTo(520 * (i * 0.333 + 0.1665), 1.0));
        expect(bounds.width, closeTo(120, 1.0));
        expect(bounds.height, closeTo(120, 1.0));
      }
    });
  });

  group('label alignTo', () {
    const size = Size(400, 300);
    const center = Offset(200, 150);
    const outer = 50.0;
    const line1 = 10.0;
    const line2 = 20.0;

    ({ChartBuilder builder, ChartScene scene}) renderAligned(
      String alignTo, {
      double length2 = line2,
      Object? edgeDistance,
      Object? bleedMargin,
      List<Map<String, dynamic>>? data,
    }) {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'radius': outer,
            'center': <num>[center.dx, center.dy],
            'startAngle': 90,
            'label': <String, dynamic>{
              'position': 'outer',
              'alignTo': alignTo,
              'distanceToLabelLine': 5,
              if (edgeDistance != null) 'edgeDistance': edgeDistance,
              if (bleedMargin != null) 'bleedMargin': bleedMargin,
            },
            'labelLine': <String, dynamic>{
              'length': line1,
              'length2': length2,
            },
            'data': data ??
                <Map<String, dynamic>>[
                  <String, dynamic>{'name': 'R1', 'value': 1},
                  <String, dynamic>{'name': 'R2', 'value': 1},
                  <String, dynamic>{'name': 'L1', 'value': 1},
                  <String, dynamic>{'name': 'L2', 'value': 1},
                ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, size);
      return (builder: builder, scene: scene);
    }

    /// 4-equal-part pie: 0/1 on the right (315° / 45°), 2/3 on the left (135° / 225°).
    double elbowX(int sector) {
      final cos = switch (sector) {
        0 || 1 => math.sqrt2 / 2,
        _ => -math.sqrt2 / 2,
      };
      return center.dx + (outer + line1) * cos;
    }

    test('alignTo none anchors text outside the second segment', () {
      final result = renderAligned('none');
      final texts = textsIn(seriesRoot(result.scene));
      final lines = labelLinesIn(result.scene);
      expect(texts, hasLength(4));
      expect(lines, hasLength(4));

      final rightX3 = elbowX(0) + line2;
      final leftX3 = elbowX(2) - line2;
      expect(texts[0].boundingRect.left, closeTo(rightX3 + 5, 0.5));
      expect(texts[1].boundingRect.left, closeTo(rightX3 + 5, 0.5));
      expect(texts[2].boundingRect.right, closeTo(leftX3 - 5, 0.5));
      expect(texts[3].boundingRect.right, closeTo(leftX3 - 5, 0.5));

      // The guide line ends at the second segment's horizontal endpoint.
      expect(lines[0].path.getBounds().right, closeTo(rightX3, 0.5));
      expect(lines[1].path.getBounds().right, closeTo(rightX3, 0.5));
      expect(lines[2].path.getBounds().left, closeTo(leftX3, 0.5));
      expect(lines[3].path.getBounds().left, closeTo(leftX3, 0.5));
    });

    test('alignTo labelLine aligns inner text edges on each side', () {
      final result = renderAligned('labelLine');
      final texts = textsIn(seriesRoot(result.scene));
      final lines = labelLinesIn(result.scene);
      final rightAnchor = elbowX(0) + line2 + 5;
      final leftAnchor = elbowX(2) - line2 - 5;
      for (final index in <int>[0, 1]) {
        expect(texts[index].boundingRect.left, closeTo(rightAnchor, 0.5));
        expect(
          lines[index].path.getBounds().right,
          closeTo(texts[index].boundingRect.left - 5, 0.5),
        );
      }
      for (final index in <int>[2, 3]) {
        expect(texts[index].boundingRect.right, closeTo(leftAnchor, 0.5));
        expect(
          lines[index].path.getBounds().left,
          closeTo(texts[index].boundingRect.right + 5, 0.5),
        );
      }
    });

    test('alignTo edge pins text to viewRect edges with edgeDistance', () {
      final result = renderAligned('edge', edgeDistance: 20);
      final texts = textsIn(seriesRoot(result.scene));
      final lines = labelLinesIn(result.scene);
      for (final index in <int>[0, 1]) {
        expect(texts[index].boundingRect.right, closeTo(400 - 20, 0.5));
        expect(
          lines[index].path.getBounds().right,
          closeTo(texts[index].boundingRect.left - 5, 0.5),
        );
      }
      for (final index in <int>[2, 3]) {
        expect(texts[index].boundingRect.left, closeTo(20, 0.5));
        expect(
          lines[index].path.getBounds().left,
          closeTo(texts[index].boundingRect.right + 5, 0.5),
        );
      }
    });

    test('alignTo edge falls back to the deprecated label.margin alias', () {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'radius': outer,
            'center': <num>[center.dx, center.dy],
            'label': <String, dynamic>{
              'position': 'outer',
              'alignTo': 'edge',
              'margin': 20
            },
            'data': <num>[1, 1, 1, 1],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, size);
      final texts = textsIn(seriesRoot(scene));
      expect(texts[0].boundingRect.right, closeTo(400 - 20, 0.5));
    });

    test('labelLine length2 = 0 has no horizontal second segment', () {
      final result = renderAligned('none', length2: 0);
      final texts = textsIn(seriesRoot(result.scene));
      final lines = labelLinesIn(result.scene);
      final elbow = elbowX(0);
      expect(texts[0].boundingRect.left, closeTo(elbow + 5, 0.5));
      expect(lines[0].path.getBounds().right, closeTo(elbow, 0.5));
    });

    test('bleedMargin truncates long plain labels inside the viewRect', () {
      final result = renderAligned(
        'none',
        bleedMargin: 5,
        data: <Map<String, dynamic>>[
          <String, dynamic>{'name': 'A-very-long-label-name', 'value': 1},
          <String, dynamic>{'name': 'B', 'value': 1},
          <String, dynamic>{'name': 'C', 'value': 1},
          <String, dynamic>{'name': 'D', 'value': 1},
        ],
      );
      final texts = textsIn(seriesRoot(result.scene));
      final first = texts[0];
      expect(first.spec.text, endsWith('...'));
      expect(first.boundingRect.left, greaterThanOrEqualTo(5 - 0.5));
      expect(first.boundingRect.right, lessThanOrEqualTo(400 - 5 + 0.5));
    });

    test('alignTo edge truncates rich labels per line to the available width',
        () {
      const longName = 'Memoirs of the First World War (all five volumes)';
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'radius': outer,
            'center': <num>[center.dx, center.dy],
            'startAngle': 90,
            'label': <String, dynamic>{
              'position': 'outer',
              'alignTo': 'edge',
              'edgeDistance': 10,
              'distanceToLabelLine': 5,
              'lineHeight': 15,
              'formatter': '{name|{b}}\n{time|{c} hour}',
              'rich': <String, dynamic>{
                'time': <String, dynamic>{
                  'fontSize': 10,
                  'color': '#999999',
                },
              },
            },
            'labelLine': <String, dynamic>{'length': line1, 'length2': line2},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': longName, 'value': 1},
              <String, dynamic>{'name': 'B', 'value': 1},
              <String, dynamic>{'name': 'C', 'value': 1},
              <String, dynamic>{'name': 'D', 'value': 1},
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, size);
      final rich = richTextsIn(seriesRoot(scene));

      expect(rich, hasLength(4));
      final first = rich.first;
      expect(first.layout.lines, hasLength(2));
      final nameToken = first.layout.lines[0].tokens.single;
      expect(nameToken.text, isNot(longName));
      expect(nameToken.text, endsWith('...'));
      // The short second line stays intact, keeping its rich font size / color.
      final timeToken = first.layout.lines[1].tokens.single;
      expect(timeToken.text, '1 hour');
      expect(timeToken.span.style.fontSize, 10);
      expect(timeToken.span.style.color, const Color(0xFF999999));

      // Right edge: the text's right edge hugs viewRect.right - edgeDistance.
      final available =
          400 - 10 - (center.dx + (outer + line1) * math.sqrt2 / 2 + line2) - 5;
      expect(first.spec.maxWidth, closeTo(available, 1e-6));
      expect(first.boundingRect.right, closeTo(390, 0.5));
      expect(first.boundingRect.width, lessThanOrEqualTo(available + 0.01));
      // Other short labels are not truncated.
      for (final label in rich.skip(1)) {
        expect(label.layout.lines[0].tokens.single.text, isNot(endsWith('...')));
      }
    });

    test('explicit overflow:truncate enables rich truncation without alignTo',
        () {
      final result = render(<String, dynamic>{
        'type': 'pie',
        'radius': outer,
        'center': <num>[center.dx, center.dy],
        'startAngle': 90,
        'label': <String, dynamic>{
          'position': 'outer',
          'overflow': 'truncate',
          'formatter': '{name|a very long rich label name}',
          'rich': <String, dynamic>{
            'name': <String, dynamic>{'fontSize': 12},
          },
        },
        'labelLine': <String, dynamic>{'length': line1, 'length2': line2},
        'data': <num>[1, 1, 1, 1],
      });
      final rich = richTextsIn(seriesRoot(result.scene));

      expect(rich, hasLength(4));
      for (final label in rich) {
        expect(label.layout.lines.single.tokens.single.text, endsWith('...'));
        expect(label.boundingRect.left, greaterThanOrEqualTo(10 - 0.5));
        expect(label.boundingRect.right, lessThanOrEqualTo(400 - 10 + 0.5));
      }
    });

    test('explicit label.width wins over pie available width for rich labels',
        () {
      const longName = 'Memoirs of the First World War (all five volumes)';
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'radius': outer,
            'center': <num>[center.dx, center.dy],
            'startAngle': 90,
            'label': <String, dynamic>{
              'position': 'outer',
              'alignTo': 'edge',
              'edgeDistance': 10,
              'width': 40,
              'overflow': 'truncate',
              'formatter': '{name|{b}}',
              'rich': <String, dynamic>{
                'name': <String, dynamic>{'fontSize': 12},
              },
            },
            'labelLine': <String, dynamic>{'length': line1, 'length2': line2},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': longName, 'value': 1},
              <String, dynamic>{'name': 'B', 'value': 1},
              <String, dynamic>{'name': 'C', 'value': 1},
              <String, dynamic>{'name': 'D', 'value': 1},
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, size);
      final first = richTextsIn(seriesRoot(scene)).first;

      expect(first.spec.maxWidth, 40);
      expect(first.layout.lines.single.tokens.single.text, endsWith('...'));
      expect(first.boundingRect.width, lessThanOrEqualTo(40.01));
    });
  });

  test('endAngle limits the sweep to the configured half circle', () {
    final result = render(<String, dynamic>{
      'type': 'pie',
      'startAngle': 180,
      'endAngle': 360,
      'label': <String, dynamic>{'show': false},
      'data': <Map<String, dynamic>>[
        <String, dynamic>{'name': 'A', 'value': 1},
        <String, dynamic>{'name': 'B', 'value': 1},
      ],
    });
    final sectors = sectorsIn(result.scene);
    expect(sectors, hasLength(2));
    final center = Offset(chartSize.width / 2, chartSize.height / 2);
    for (final sector in sectors) {
      // 180°->360° covers only the upper semicircle; no sector may appear below the center.
      expect(
          sector.path.getBounds().bottom, lessThanOrEqualTo(center.dy + 0.5));
    }
  });
}
