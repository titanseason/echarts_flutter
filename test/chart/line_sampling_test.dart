import 'dart:math' as math;
import 'dart:ui' show Path, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Line sampling (Task 6) contract.
///
/// **Invariants**
/// - Sampling only with an explicit `sampling: 'lttb' | 'average'` and more points than the target;
/// - Sampling only affects line / area paths; symbols / labels / tooltips still use the raw data;
/// - Stacking / piecewise visualMap / `smooth` / `step` are not sampled (geometry matches the unconfigured case);
/// - Unimplemented modes (`max` / `min` / `sum` / unknown values) degrade to full drawing without throwing.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
  }

  ChartScene buildScene(Map<String, dynamic> option) {
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));
    return scene;
  }

  GroupElement seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series)! as GroupElement;

  List<PathElement> pathsIn(Element root) {
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  /// Line stroke path: symbols are fill-only and area paths are filled, so both are excluded.
  List<PathElement> lineStrokes(GroupElement root) =>
      pathsIn(root).where((p) => p.stroke != null && p.fill == null).toList();

  List<Rect> strokeBounds(ChartScene scene) => <Rect>[
        for (final PathElement path in lineStrokes(seriesRoot(scene)))
          path.path.getBounds(),
      ];

  double pathLength(Path path) {
    var total = 0.0;
    for (final metric in path.computeMetrics()) {
      total += metric.length;
    }
    return total;
  }

  /// 10,000-point zigzag: the full path is far longer than the sampled pixel-scale path.
  List<num?> zigzag(int count) =>
      <num?>[for (var i = 0; i < count; i++) i.isEven ? 0 : 1];

  List<num?> wave(int count) => <num?>[
        for (var i = 0; i < count; i++) math.sin(i / 20) * 10 + 20,
      ];

  Map<String, dynamic> lineOption(
    List<Object?> data, {
    Map<String, dynamic> series = const <String, dynamic>{},
    Map<String, dynamic>? visualMap,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'category', 'boundaryGap': false},
      'yAxis': <String, dynamic>{'type': 'value'},
      if (visualMap != null) 'visualMap': visualMap,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'showSymbol': false,
          'data': data,
          ...series,
        },
      ],
    };
  }

  test('10k points + sampling lttb: a single line with actual downsampling', () {
    final sampled = buildScene(lineOption(
      zigzag(10000),
      series: <String, dynamic>{'sampling': 'lttb'},
    ));
    final sampledStrokes = lineStrokes(seriesRoot(sampled));
    expect(sampledStrokes, hasLength(1), reason: 'still one line path after sampling');
    final sampledPath = sampledStrokes.single.path;
    expect(sampledPath.getBounds().isEmpty, isFalse);
    expect(sampledPath.computeMetrics(), hasLength(1));

    final plain = buildScene(lineOption(zigzag(10000)));
    final plainPath = lineStrokes(seriesRoot(plain)).single.path;

    // Full 10k vertices -> sampled to ~2 x plot width points; the path should get much shorter.
    expect(
      pathLength(sampledPath),
      lessThan(pathLength(plainPath) / 2),
      reason: 'sampling: lttb should reduce 10k points to pixel scale',
    );
  });

  test('sampling: max not implemented: degrades to full drawing without throwing', () {
    late final ChartScene scene;
    expect(
      () => scene = buildScene(lineOption(
        zigzag(10000),
        series: <String, dynamic>{'sampling': 'max'},
      )),
      returnsNormally,
    );
    final strokes = lineStrokes(seriesRoot(scene));
    expect(strokes, hasLength(1));
    expect(strokes.single.path.getBounds().isEmpty, isFalse);
  });

  test('stack is not sampled: path bounds match the no-sampling case', () {
    Map<String, dynamic> stackOption({required bool sampling}) {
      return <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'category', 'boundaryGap': false},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'stack': 'total',
            'showSymbol': false,
            'data': wave(2000),
          },
          <String, dynamic>{
            'type': 'line',
            'stack': 'total',
            'showSymbol': false,
            'data': wave(2000),
            if (sampling) 'sampling': 'lttb',
          },
        ],
      };
    }

    final withSampling = strokeBounds(buildScene(stackOption(sampling: true)));
    final without = strokeBounds(buildScene(stackOption(sampling: false)));
    expect(withSampling, hasLength(2));
    expect(withSampling, without);
  });

  test('piecewise visualMap is not sampled: path bounds match the no-sampling case', () {
    final visualMap = <String, dynamic>{
      'type': 'piecewise',
      'show': false,
      'dimension': 0,
      'seriesIndex': 0,
      'pieces': <Map<String, dynamic>>[
        <String, dynamic>{'lt': 1000, 'color': '#5470C6'},
        <String, dynamic>{'gte': 1000, 'color': '#91CC75'},
      ],
    };

    final withSampling = strokeBounds(buildScene(lineOption(
      wave(2000),
      series: <String, dynamic>{'sampling': 'lttb'},
      visualMap: visualMap,
    )));
    final without = strokeBounds(buildScene(lineOption(
      wave(2000),
      visualMap: visualMap,
    )));
    expect(withSampling, isNotEmpty);
    expect(withSampling, without);
  });

  test('null breaks + sampling lttb: breaks kept, at least one visible sub-path', () {
    final data = <Object?>[
      ...wave(1000),
      null,
      ...wave(1000),
      null,
      ...wave(1000),
    ];
    late final ChartScene scene;
    expect(
      () => scene = buildScene(lineOption(
        data,
        series: <String, dynamic>{'sampling': 'lttb'},
      )),
      returnsNormally,
    );
    final path = lineStrokes(seriesRoot(scene)).single.path;
    final metrics = path.computeMetrics().toList();
    expect(metrics, hasLength(3), reason: 'each null break cuts one segment, sampled independently per segment');
    for (final metric in metrics) {
      expect(metric.length, greaterThan(0));
    }
  });

  test('2 points + sampling lttb: path matches the no-sampling case', () {
    final withSampling = buildScene(lineOption(
      <num?>[3, 7],
      series: <String, dynamic>{'sampling': 'lttb'},
    ));
    final without = buildScene(lineOption(<num?>[3, 7]));
    final sampledPath = lineStrokes(seriesRoot(withSampling)).single.path;
    final plainPath = lineStrokes(seriesRoot(without)).single.path;
    expect(sampledPath.getBounds(), plainPath.getBounds());
    expect(pathLength(sampledPath), closeTo(pathLength(plainPath), 1e-9));
  });

  test('smooth / step are not sampled: path bounds match the no-sampling case', () {
    for (final Map<String, dynamic> geometry in <Map<String, dynamic>>[
      <String, dynamic>{'smooth': 0.5},
      <String, dynamic>{'step': 'start'},
    ]) {
      final label = geometry.keys.first;
      final withSampling = strokeBounds(buildScene(lineOption(
        wave(2000),
        series: <String, dynamic>{...geometry, 'sampling': 'lttb'},
      )));
      final without = strokeBounds(buildScene(lineOption(
        wave(2000),
        series: geometry,
      )));
      expect(withSampling, hasLength(1), reason: label);
      expect(withSampling, without, reason: label);
    }
  });
}
