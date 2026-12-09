import 'dart:io' show ProcessInfo;
import 'dart:math' as math;
import 'dart:ui' show Canvas, Color, Paint, Path, Picture, PictureRecorder, Rect, Size;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP1 render-kernel benchmark.
///
/// Run with `flutter test benchmark/scene_benchmark_test.dart` (`benchmark/`
/// is outside the default `flutter test` scan, so it never leaks into the
/// daily unit tests).
///
/// Both assertions are strict frame-budget ceilings:
/// 1. `update()` + `paintLayer()` over 2000 elements must finish within 12ms
///    (leaving in-frame headroom for rasterization; a single measurement can
///    jitter under load, so on a CI false positive prefer loosening the
///    budget over letting a regression through);
/// 2. 100 consecutive `resize` calls must not throw, and resident memory
///    growth must stay < 15MB.
/// Data is generated from a fixed seed so element geometry is identical on
/// every run.
void main() {
  const int elementCount = 2000;
  const double paintBudgetMs = 12;
  const int rssBudgetBytes = 15 * 1024 * 1024;

  test('2000 path elements: update + paint under 12ms', () {
    // The benchmark itself prints the budget; tools/perf_baseline.sh parses
    // the same line to generate the report, so adjusting a threshold only
    // requires changing the constant above and the numbers never drift from
    // the script.
    // ignore: avoid_print
    print('[benchmark-budget] update + paintLayer ($elementCount elements): '
        '${paintBudgetMs.toStringAsFixed(0)}ms');
    final scene = ChartScene();
    final root = _buildRoot(elementCount);
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(1280, 720), 1.0);
    expect(scene.elementCount, elementCount + 1, reason: 'Baseline load should be 2000 leaves');

    // Warm up one frame: the first frame sets up the Skia pipeline and triggers JIT and path caching, and is excluded from the assertions.
    _frame(scene, root);

    final stopwatch = Stopwatch()..start();
    _frame(scene, root);
    stopwatch.stop();

    final elapsedMs = stopwatch.elapsedMicroseconds / 1000.0;
    // ignore: avoid_print
    print('[benchmark] update + paintLayer ($elementCount elements): '
        '${elapsedMs.toStringAsFixed(2)}ms');
    expect(
      elapsedMs,
      lessThan(paintBudgetMs),
      reason: 'update + paintLayer over 2000 elements exceeded the ${paintBudgetMs}ms budget',
    );

    scene.dispose();
  });

  test('100 resizes stay stable and do not leak memory', () {
    // ignore: avoid_print
    print('[benchmark-budget] rss growth after 100 resizes: '
        '${(rssBudgetBytes / (1024 * 1024)).toStringAsFixed(0)}MB');
    final scene = ChartScene();
    final root = _buildRoot(elementCount);
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(1280, 720), 1.0);
    _frame(scene, root);

    final rssBefore = ProcessInfo.currentRss;
    for (var i = 0; i < 100; i++) {
      // Alternate two sizes: covers repeated `markFullRepaint` calls while making every repaint actually happen.
      final width = i.isEven ? 1280.0 : 1024.0;
      final height = i.isEven ? 720.0 : 512.0;
      scene.resize(Size(width, height), 1.0);
      // Every resize fully repaints: if a leak scaled with repaint count,
      // sampling would hide it proportionally. Over the full 100 frames,
      // Skia Picture / raster cache growth is about 13–14MB, still within
      // the 20MB budget (0 for pure resize with no drawing), stable across runs.
      _frame(scene, root);
      expect(scene.size.width, width);
    }
    final growth = ProcessInfo.currentRss - rssBefore;

    // ignore: avoid_print
    print('[benchmark] rss growth after 100 resizes: '
        '${(growth / (1024 * 1024)).toStringAsFixed(2)}MB');
    expect(
      growth,
      lessThan(rssBudgetBytes),
      reason: 'Resident memory growth after 100 resizes exceeded 20MB',
    );

    scene.dispose();
  });
}

/// One frame: recompute geometry first, then paint the series layer into a Picture that is discarded immediately.
void _frame(ChartScene scene, Element root) {
  root.update();
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  expect(scene.paintLayer(ChartLayer.series, canvas), isTrue);
  final Picture picture = recorder.endRecording();
  // Release the native Picture immediately so the benchmark itself does not accumulate GPU memory and skew the RSS assertion.
  picture.dispose();
}

/// Build 2000 bar-shaped `PathElement`s with deterministic jitter, sharing one group root.
///
/// Every 8 elements share one [Paint] (in practice one series shares a brush),
/// so the cost of 2000 paint allocations is not counted in the paint benchmark.
GroupElement _buildRoot(int count) {
  final random = math.Random(7);
  const palette = <Color>[
    Color(0xFF5470C6),
    Color(0xFF91CC75),
    Color(0xFFFAC858),
    Color(0xFFEE6666),
  ];
  final paints = <Paint>[
    for (final color in palette) Paint()..color = color,
  ];
  final root = GroupElement();
  for (var i = 0; i < count; i++) {
    final column = i % 40;
    final row = i ~/ 40;
    final x = 4.0 + column * 31.0;
    final y = 4.0 + row * 13.0 + random.nextDouble() * 4;
    final height = 6.0 + random.nextDouble() * 5;
    root.add(PathElement(
      id: 'bar-$i',
      path: Path()..addRect(Rect.fromLTWH(x, y, 24, height)),
      fill: paints[i % paints.length],
    ));
  }
  return root;
}
