import 'dart:ui'
    show Canvas, PictureRecorder, Size;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP5 hover emphasis benchmark.
///
/// `benchmark/` is outside the default `flutter test` scan; run it alone:
/// `flutter test benchmark/emphasis_benchmark_test.dart`.
///
/// Large scenes land directly in the final state because of
/// `animationThreshold`, so this measures the **final-state cost per target
/// switch**: series rebuild, series single-layer paint, and three-layer full
/// paint are timed separately over 20 frames, reporting median / p95.
/// Structural assertions guarantee large scenes really take the degraded
/// path; the time ceiling only catches obvious regressions, not a 60fps
/// promise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('small scene: 60 target switches keep the series layer', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c', 'd'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        for (var i = 0; i < 3; i++)
          <String, dynamic>{
            'type': 'bar',
            'name': 'S$i',
            'data': <num>[10 + i, 20 + i, 30 + i, 40 + i],
            'emphasis': <String, dynamic>{'focus': 'series'},
          },
      ],
    };
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
    );
    final scene = ChartScene();
    builder.buildInto(scene, const Size(600, 360));
    final background = scene.layerRoot(ChartLayer.background);

    builder.rebuildSeries(
      EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
      progress: 1,
    );

    final stopwatch = Stopwatch()..start();
    for (var i = 0; i < 60; i++) {
      builder.rebuildSeries(
        EmphasisTarget.item(seriesIndex: i % 3, dataIndex: i % 4),
        progress: (i % 10) / 10,
      );
    }
    stopwatch.stop();
    final elapsedMs = stopwatch.elapsedMicroseconds / 1000.0;
    // ignore: avoid_print
    print('[benchmark] small scene: 60 rebuilds = '
        '${elapsedMs.toStringAsFixed(2)}ms');
    expect(identical(scene.layerRoot(ChartLayer.background), background), isTrue);
  });

  test('large bars: 1000 bars with labels, rebuild + paint per frame', () async {
    const count = 1000;
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>[for (var i = 0; i < count; i++) 'c$i'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[for (var i = 0; i < count; i++) (i % 100) + 1],
          'label': <String, dynamic>{'show': true},
          'emphasis': <String, dynamic>{'focus': 'series'},
        },
      ],
    };
    await _measure(
      label: '1000 bars + labels',
      option: option,
      size: const Size(800, 500),
      medianCeilingMs: 80,
    );
  });

  test('large line: 2000 points with labels, rebuild + paint per frame',
      () async {
    const count = 2000;
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>[for (var i = 0; i < count; i++) 'c$i'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[for (var i = 0; i < count; i++) (i % 100) + 1],
          'label': <String, dynamic>{'show': true},
          'emphasis': <String, dynamic>{'focus': 'series'},
        },
      ],
    };
    await _measure(
      label: '2000-point line + labels',
      option: option,
      size: const Size(800, 500),
      medianCeilingMs: 80,
    );
  });
}

Future<void> _measure({
  required String label,
  required Map<String, dynamic> option,
  required Size size,
  required double medianCeilingMs,
}) async {
  const frames = 20;
  final builder = ChartBuilder(
    model: ChartModel.parse(option),
    theme: ThemeModel.light,
    optionOverrides: option,
  );
  final scene = ChartScene()..resize(size, 1);
  builder.buildInto(scene, size);
  final series = (option['series'] as List).first as Map<String, dynamic>;
  final config = EmphasisConfig.fromSeries(series, option: option);
  final effectiveThreshold =
      config.animationThreshold < scene.animations.maxAnimatedElements
          ? config.animationThreshold
          : scene.animations.maxAnimatedElements;
  final animated = scene.elementCount <= effectiveThreshold;

  // Warm up: first element build / text measurement / rasterization.
  builder.rebuildSeries(
    EmphasisTarget.item(seriesIndex: 0, dataIndex: 0),
    progress: 1,
  );
  await _paintSeries(scene);
  await _paintAll(scene);

  final rebuildTimes = <double>[];
  final seriesPaintTimes = <double>[];
  final allPaintTimes = <double>[];
  for (var i = 0; i < frames; i++) {
    final target = EmphasisTarget.item(
      seriesIndex: 0,
      dataIndex: i % 10,
    );
    var watch = Stopwatch()..start();
    builder.rebuildSeries(target, progress: 1);
    watch.stop();
    rebuildTimes.add(watch.elapsedMicroseconds / 1000.0);

    watch = Stopwatch()..start();
    await _paintSeries(scene);
    watch.stop();
    seriesPaintTimes.add(watch.elapsedMicroseconds / 1000.0);

    watch = Stopwatch()..start();
    await _paintAll(scene);
    watch.stop();
    allPaintTimes.add(watch.elapsedMicroseconds / 1000.0);
  }

  final rebuildMedian = _median(rebuildTimes);
  final rebuildP95 = _p95(rebuildTimes);
  final seriesPaintMedian = _median(seriesPaintTimes);
  final seriesPaintP95 = _p95(seriesPaintTimes);
  final allPaintMedian = _median(allPaintTimes);
  final allPaintP95 = _p95(allPaintTimes);
  final totalMedian = rebuildMedian + seriesPaintMedian;
  final totalP95 = rebuildP95 + seriesPaintP95;

  // ignore: avoid_print
  print('[benchmark] $label: elements=${scene.elementCount}, '
      'animationThreshold=${config.animationThreshold}, '
      'driverCap=${scene.animations.maxAnimatedElements}, '
      'effectiveThreshold=$effectiveThreshold, animated=$animated, '
      'rebuild=${rebuildMedian.toStringAsFixed(2)}ms/'
      '${rebuildP95.toStringAsFixed(2)}ms(p95), '
      'seriesPaint=${seriesPaintMedian.toStringAsFixed(2)}ms/'
      '${seriesPaintP95.toStringAsFixed(2)}ms(p95), '
      'allPaint=${allPaintMedian.toStringAsFixed(2)}ms/'
      '${allPaintP95.toStringAsFixed(2)}ms(p95), '
      'total=${totalMedian.toStringAsFixed(2)}ms/'
      '${totalP95.toStringAsFixed(2)}ms(p95)');

  // Structure: large scenes must take the animationThreshold final-state path.
  expect(scene.elementCount, greaterThan(config.animationThreshold));
  expect(animated, isFalse);
  // Timing: catch obvious regressions (e.g. falling back to full buildInto / rebuilding axes every frame).
  expect(
    totalMedian,
    lessThan(medianCeilingMs),
    reason: '$label series rebuild + single-layer paint median exceeded '
        '${medianCeilingMs}ms, possibly fell back to full rebuild',
  );
  expect(
    allPaintMedian,
    lessThan(medianCeilingMs),
    reason: '$label three-layer full paint median exceeded ${medianCeilingMs}ms',
  );
}

Future<void> _paintSeries(ChartScene scene) async {
  final size = scene.size;
  final width = (size.width * scene.devicePixelRatio).round();
  final height = (size.height * scene.devicePixelRatio).round();
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  if (scene.devicePixelRatio != 1.0) {
    canvas.scale(scene.devicePixelRatio);
  }
  scene.paintLayer(ChartLayer.series, canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  image.dispose();
  picture.dispose();
}

Future<void> _paintAll(ChartScene scene) async {
  final image = await scene.toImage();
  image.dispose();
}

double _median(List<double> values) {
  final sorted = List<double>.of(values)..sort();
  return sorted[sorted.length ~/ 2];
}

double _p95(List<double> values) {
  final sorted = List<double>.of(values)..sort();
  final index = (sorted.length * 0.95).ceil() - 1;
  return sorted[index.clamp(0, sorted.length - 1)];
}
