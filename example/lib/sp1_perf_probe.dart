import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Tween, ColorTween;
import 'package:flutter/scheduler.dart';

/// SP1 G1 performance scenario (hit latency + real frame time), shared by two places:
///
/// - `example/integration_test/sp1_perf_test.dart` (driven by `flutter drive`)
/// - `example/lib/sp1_perf_probe_page.dart` (the probe page used on real devices without a driver,
///   which prints the results to logcat for adb to capture after a run)
///
/// Both run the same scenario code so the numbers stay comparable. Don't change only one side.
///
/// [show] mounts the [ChartView] on screen: `tester.pumpWidget` in integration tests,
/// `setState` + waiting one frame on the probe page. Callers wrap it in a MaterialApp themselves (the probe page
/// is already inside ExampleApp's MaterialApp, so don't nest another one).
Future<Map<String, dynamic>> runSp1PerfScenario({
  required Future<void> Function(Widget widget) show,
  Duration measureDuration = const Duration(seconds: 5),
}) async {
  // ---------- Hit testing ----------
  const hitCount = 5000;
  const queryCount = 500;
  final hitScene = ChartScene();
  final hitRoot = GroupElement();
  for (var i = 0; i < hitCount; i++) {
    hitRoot.add(PathElement(
      path: (PathBuilder()
            ..addRect(Rect.fromLTWH((i % 100) * 4.0, (i ~/ 100) * 4.0, 3, 3)))
          .build(),
      fill: Paint(),
    ));
  }
  hitScene.setLayerRoot(ChartLayer.series, hitRoot);
  hitScene.resize(const Size(400, 400), 3);
  hitScene.hitTest(const Offset(1, 1));

  final hitWatch = Stopwatch()..start();
  for (var i = 0; i < queryCount; i++) {
    hitScene.hitTest(Offset((i % 400).toDouble(), (i % 200).toDouble()));
  }
  hitWatch.stop();
  final hitUs = hitWatch.elapsedMicroseconds / queryCount;

  // ---------- Real frame time ----------
  const elementCount = 2000;
  final scene = ChartScene();
  final root = GroupElement();
  final elements = <PathElement>[];
  for (var i = 0; i < elementCount; i++) {
    final element = PathElement(
      path: (PathBuilder()
            ..addRect(Rect.fromLTWH((i % 50) * 8.0, (i ~/ 50) * 4.0, 6, 3)))
          .build(),
      fill: Paint()..color = const Color(0xFF5470C6),
    );
    elements.add(element);
    root.add(element);
  }
  scene.setLayerRoot(ChartLayer.series, root);
  scene.resize(const Size(400, 800), 3);

  await show(ChartView(scene: scene));

  for (var i = 0; i < elementCount; i++) {
    final element = elements[i];
    final delay = i % 30 * 5.0;
    late Animator animator;
    animator = Animator(
      delayMs: delay,
      durationMs: 5000,
      tweens: const <Tween>[DoubleTween(0.35, 1.0)],
      onApply: () {
        element.opacity = animator.values.first! as double;
        element.markNeedsPaint();
      },
    );
    scene.addAnimation(animator);
  }

  final timings = <FrameTiming>[];
  void collect(List<FrameTiming> batch) => timings.addAll(batch);
  SchedulerBinding.instance.addTimingsCallback(collect);

  await Future<void>.delayed(measureDuration);

  SchedulerBinding.instance.removeTimingsCallback(collect);

  // Drop the first 5 frames (first frame and warm-up)
  final measured = timings.length > 5 ? timings.sublist(5) : timings;
  double avg(Iterable<int> values) =>
      values.isEmpty ? 0 : values.reduce((a, b) => a + b) / values.length;
  final buildUs = avg(measured.map((t) => t.buildDuration.inMicroseconds));
  final rasterUs = avg(measured.map((t) => t.rasterDuration.inMicroseconds));
  final buildMs = buildUs / 1000;
  final rasterMs = rasterUs / 1000;

  return <String, dynamic>{
    'hit_5000_us': double.parse(hitUs.toStringAsFixed(1)),
    'frame_count': measured.length,
    'build_ms': double.parse(buildMs.toStringAsFixed(2)),
    'raster_ms': double.parse(rasterMs.toStringAsFixed(2)),
    // Convert with milliseconds: inSeconds truncates toward zero, so non-integral durations (e.g. 2.5s) compute wrong,
    // and at 0.5s it even divides by 0 and yields Infinity.
    'fps': double.parse((measured.length / (measureDuration.inMilliseconds / 1000.0)).toStringAsFixed(1)),
  };
}
