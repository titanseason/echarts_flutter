import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui show Image, Picture;
import 'dart:ui' show Canvas, PictureRecorder, Size;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end benchmark over real fixtures: JSON parsing →
/// ChartModel.parse → ChartBuilder.buildInto → three-layer paint.
///
/// Difference from `scene_benchmark_test.dart`: that one measures only the
/// element kernel; this one covers the real data scale of each series /
/// coordinate, answering "how much more expensive is a real chart?".
///
/// Run:
///   flutter test benchmark/chart_benchmark_test.dart --reporter expanded
///
/// Output line format (for manual/scripted summaries):
///   [chart-benchmark] <id>: parse=<ms> build=<ms> paint=<ms> total=<ms>
///                      elements=<n> points=<n>
///
/// No hard thresholds in this file: absolute milliseconds are not directly
/// comparable across machines. The scene benchmarks' 2000-element /
/// 100k-coordinate ceilings are still guarded by `tools/perf_baseline.sh`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const List<String> ids = <String>[
    'LINE-01', // Simple line
    'LINE-13', // 100k-point line (expected to be rejected by the 10k category cap)
    'LINE-16', // 2000-point time axis
    'BAR-01', // Basic bar
    'BAR-03', // Stacked bar
    'SCATTER-01', // Scatter
    'HEATMAP-01', // Heatmap
    'CANDLE-01', // Candlestick
    'PIE-01', // Pie
    'RADAR-01', // Radar
    'GAUGE-01', // Gauge
    'FUNNEL-01', // Funnel
    'BOXPLOT-01', // Boxplot
    'PARALLEL-02', // Parallel coordinates (AQI)
    'MATRIX-01', // Matrix heatmap
    'CHORD-01', // Chord
    'THEMERIVER-01', // Theme river
  ];

  test('real fixtures: parse + build + paint', () async {
    final String root = _repoRoot();
    for (final String id in ids) {
      final File file = File('$root/example/assets/options/$id.json');
      expect(file.existsSync(), isTrue, reason: 'Missing fixture: $id');
      final Map<String, dynamic> option =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

      try {
        // Warm up: bring JIT, font metrics, and path caching to steady state.
        final _Measurement warm = await _measure(option, const Size(800, 520));
        expect(warm.points, greaterThan(0), reason: '$id has no interaction points');

        final List<_Measurement> runs = <_Measurement>[
          for (var i = 0; i < 3; i++)
            await _measure(option, const Size(800, 520)),
        ];
        runs.sort((a, b) => a.totalMs.compareTo(b.totalMs));
        final _Measurement best = runs.first;

        // ignore: avoid_print
        print('[chart-benchmark] $id: '
            'parse=${best.parseMs.toStringAsFixed(2)}ms '
            'build=${best.buildMs.toStringAsFixed(2)}ms '
            'paint=${best.paintMs.toStringAsFixed(2)}ms '
            'total=${best.totalMs.toStringAsFixed(2)}ms '
            'elements=${best.elements} points=${best.points}');
      } on ArgumentError catch (error) {
        // Record the capacity cap instead of disguising a "rejection" as "fast".
        // ignore: avoid_print
        print('[chart-benchmark] $id: REJECTED ${error.message}');
      }
    }
  });

  test('steady-state rebuild: 60 frames per representative chart', () async {
    const List<String> loopIds = <String>[
      'LINE-16',
      'PARALLEL-02',
      'THEMERIVER-01',
    ];
    final String root = _repoRoot();
    for (final String id in loopIds) {
      final Map<String, dynamic> option = jsonDecode(
        File('$root/example/assets/options/$id.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final ChartModel model = ChartModel.parse(option);

      // Warm up 3 frames.
      for (var i = 0; i < 3; i++) {
        await _buildPaint(model, option, const Size(800, 520));
      }
      final List<double> samples = <double>[];
      for (var i = 0; i < 60; i++) {
        samples.add(await _buildPaint(model, option, const Size(800, 520)));
      }
      samples.sort();
      final double avg = samples.reduce((a, b) => a + b) / samples.length;
      final double p95 = samples[(samples.length * 0.95).floor()];
      // ignore: avoid_print
      print('[chart-benchmark-loop] $id: frames=60 '
          'avg=${avg.toStringAsFixed(2)}ms '
          'p95=${p95.toStringAsFixed(2)}ms');
    }
  });
}

class _Measurement {
  const _Measurement({
    required this.parseMs,
    required this.buildMs,
    required this.paintMs,
    required this.totalMs,
    required this.elements,
    required this.points,
  });

  final double parseMs;
  final double buildMs;
  final double paintMs;
  final double totalMs;
  final int elements;
  final int points;
}

Future<double> _buildPaint(
  ChartModel model,
  Map<String, dynamic> option,
  Size size,
) async {
  final ChartScene scene = ChartScene();
  final ChartBuilder builder = ChartBuilder(
    model: model,
    theme: ThemeModel.light,
    measurer: TextMeasurer(),
    optionOverrides: option,
    grid: option['grid'],
  );
  final Stopwatch watch = Stopwatch()..start();
  builder.buildInto(scene, size);
  final PictureRecorder recorder = PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  for (final ChartLayer layer in ChartLayer.values) {
    if (scene.layerRoot(layer) != null) {
      scene.paintLayer(layer, canvas);
    }
  }
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  image.dispose();
  picture.dispose();
  watch.stop();
  scene.dispose();
  return watch.elapsedMicroseconds / 1000.0;
}

Future<_Measurement> _measure(Map<String, dynamic> option, Size size) async {
  final Stopwatch parseWatch = Stopwatch()..start();
  final ChartModel model = ChartModel.parse(option);
  parseWatch.stop();

  final ChartScene scene = ChartScene();
  final ChartBuilder builder = ChartBuilder(
    model: model,
    theme: ThemeModel.light,
    measurer: TextMeasurer(),
    optionOverrides: option,
    grid: option['grid'],
  );

  final Stopwatch buildWatch = Stopwatch()..start();
  builder.buildInto(scene, size);
  buildWatch.stop();

  final Stopwatch paintWatch = Stopwatch()..start();
  final PictureRecorder recorder = PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  for (final ChartLayer layer in ChartLayer.values) {
    if (scene.layerRoot(layer) != null) {
      scene.paintLayer(layer, canvas);
    }
  }
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  image.dispose();
  picture.dispose();
  paintWatch.stop();

  final int points = builder.interaction?.points.length ?? 0;
  final int elements = scene.elementCount;
  scene.dispose();

  return _Measurement(
    parseMs: parseWatch.elapsedMicroseconds / 1000.0,
    buildMs: buildWatch.elapsedMicroseconds / 1000.0,
    paintMs: paintWatch.elapsedMicroseconds / 1000.0,
    totalMs: (parseWatch.elapsedMicroseconds +
            buildWatch.elapsedMicroseconds +
            paintWatch.elapsedMicroseconds) /
        1000.0,
    elements: elements,
    points: points,
  );
}

String _repoRoot() {
  Directory current = Directory.current;
  for (var i = 0; i < 5; i++) {
    if (File('${current.path}/example/assets/options/LINE-01.json')
        .existsSync()) {
      return current.path;
    }
    final Directory parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }
  fail('Cannot find example/assets/options; please run from the repository root');
}
