import 'dart:ui' show Offset, Paint, Rect, Size;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP1 hit-test benchmark: the same scenario as the hit-test part of
/// `example/integration_test/sp1_perf_test.dart` (5000 3x3 rect elements,
/// 400x400 @3.0), 500 queries.
///
/// Hit queries use the `HitIndex` uniform grid (enabled above 1000 elements)
/// + a same-position cache; the budget is a **strict** in-frame cost ceiling:
/// one query must finish within a single pointer-event handling pass and must
/// not eat a frame's 16.6ms. The observed value is the average of 500 queries.
void main() {
  const int hitCount = 5000;
  const int queryCount = 500;

  test('5000 elements: 500 hit queries under budget', () {
    // Budget calibrated from measurements: 22.3us on this machine, 12–16us
    // for SP1 hits on the box; 50us leaves about 2x headroom, and the
    // assertion itself is strict.
    const double avgBudgetUs = 50;
    // ignore: avoid_print
    print('[benchmark-budget] hitTest avg ($hitCount elements, '
        '$queryCount queries): ${avgBudgetUs.toStringAsFixed(0)}us');

    final scene = ChartScene();
    final root = GroupElement();
    for (var i = 0; i < hitCount; i++) {
      root.add(PathElement(
        path: (PathBuilder()
              ..addRect(Rect.fromLTWH((i % 100) * 4.0, (i ~/ 100) * 4.0, 3, 3)))
            .build(),
        fill: Paint(),
      ));
    }
    scene.setLayerRoot(ChartLayer.series, root);
    scene.resize(const Size(400, 400), 3);
    scene.hitTest(const Offset(1, 1));

    final watch = Stopwatch()..start();
    for (var i = 0; i < queryCount; i++) {
      scene.hitTest(Offset((i % 400).toDouble(), (i % 200).toDouble()));
    }
    watch.stop();
    final avgUs = watch.elapsedMicroseconds / queryCount;
    // ignore: avoid_print
    print('[benchmark] hitTest avg ($hitCount elements, $queryCount queries): '
        '${avgUs.toStringAsFixed(1)}us');
    expect(
      avgUs,
      lessThan(avgBudgetUs),
      reason: 'Average hit query over 5000 elements exceeded the ${avgBudgetUs}us budget',
    );

    scene.dispose();
  });
}
