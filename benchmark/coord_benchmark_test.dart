import 'dart:ui' show Rect;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/painting.dart' show TextOverflow;
import 'package:flutter_test/flutter_test.dart';

/// SP2 coordinate-system benchmark.
///
/// Run with `flutter test benchmark/coord_benchmark_test.dart`
/// (`benchmark/` is outside the default `flutter test` scan, so it never
/// leaks into the daily unit tests).
///
/// All three assertions are strict frame-budget ceilings, matching the SP2
/// design §8 performance targets:
/// 1. 100k `CartesainCoord.toPixel` calls < 25ms;
/// 2. `AxisLabelLayout.layout` over 1000 labels < 15ms;
/// 3. one chart's `AxisGeometryBuilder.build` < 2ms.
///
/// Each benchmark first runs one equivalent warm path (JIT warm-up + filling
/// the `TextMeasurer` LRU cache) before timing starts: the main cost of label
/// layout and axis geometry is text measurement, and a cold cache would
/// measure `TextPainter`'s first layout instead of the coordinate algorithm.
/// A warm cache is the true steady state (label text is highly repetitive
/// and dashboards recompute the same axes repeatedly).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const double toPixelBudgetMs = 25;
  const double layoutBudgetMs = 15;
  const double buildBudgetMs = 2;

  test('100k toPixel calls under 25ms', () {
    // The benchmark prints the budget and tools/perf_baseline.sh parses it, so the script does not hard-code thresholds.
    // ignore: avoid_print
    print('[benchmark-budget] 100k toPixel: '
        '${toPixelBudgetMs.toStringAsFixed(0)}ms');
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(40, 20, 800, 500),
      xAxis: const AxisModel(type: AxisType.value),
      yAxis: const AxisModel(type: AxisType.value),
      xMin: 0,
      xMax: 1000,
      yMin: -50,
      yMax: 50,
    );
    // Inputs are pre-generated: `num` boxing stays outside the timing so only the mapping itself is measured.
    final xs = <double>[for (var i = 0; i < 100000; i++) i * 0.01];
    final ys = <double>[for (var i = 0; i < 100000; i++) (i % 100) - 50.0];

    double run() {
      var sum = 0.0;
      for (var i = 0; i < xs.length; i++) {
        final point = coord.toPixel(xs[i], ys[i]);
        sum += point.dx + point.dy;
      }
      return sum;
    }

    final warm = run();
    final stopwatch = Stopwatch()..start();
    final measured = run();
    stopwatch.stop();

    final elapsedMs = stopwatch.elapsedMicroseconds / 1000.0;
    // ignore: avoid_print
    print('[benchmark] 100k toPixel: ${elapsedMs.toStringAsFixed(2)}ms');
    // Both runs must agree, otherwise the timing would include dead computation.
    expect(measured, warm);
    expect(
      elapsedMs,
      lessThan(toPixelBudgetMs),
      reason: '100k toPixel calls exceeded the ${toPixelBudgetMs}ms budget',
    );
  });

  test('1000-label layout under 15ms', () {
    // ignore: avoid_print
    print('[benchmark-budget] 1000-label layout: '
        '${layoutBudgetMs.toStringAsFixed(0)}ms');
    final ticks = <Tick>[
      for (var i = 0; i < 1000; i++) Tick(i.toDouble(), 'l$i'),
    ];
    // y-axis convention: data values increase while pixels decrease, covering the layout's decreasing mirror path.
    final positions = <double>[for (var i = 0; i < 1000; i++) 1000.0 - i];
    // Scope locked to "all 1000 labels": this case measures the layout cost
    // of 1000 labels, not the auto-thinning density decision. `interval: 0` +
    // `hideOverlap: false` explicitly disable thinning and overlap hiding
    // (otherwise auto's first/last yielding would hide endpoints and the sample
    // size would drift with label width). Auto-thinning / hideOverlap behavior
    // is covered by `test/chart/axis_label_density_test.dart` and
    // `test/coord/axis_label_layout_test.dart`, not re-tested here.
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: ThemeModel.light.textStyle,
      interval: 0,
      hideOverlap: false,
      overflow: TextOverflow.clip,
    );

    List<AxisLabelPlacement> run() => layout.layout(
          ticks: ticks,
          axisLength: 1000,
          unitSpan: 1,
          direction: AxisDirection.down,
          positions: positions,
        );

    // Warm up: fill the measure cache with 1000 entries so timing reflects only the layout algorithm.
    expect(run().length, 1000);
    final stopwatch = Stopwatch()..start();
    final placements = run();
    stopwatch.stop();

    final elapsedMs = stopwatch.elapsedMicroseconds / 1000.0;
    // ignore: avoid_print
    print('[benchmark] 1000-label layout: ${elapsedMs.toStringAsFixed(2)}ms');
    expect(placements.length, 1000);
    expect(
      elapsedMs,
      lessThan(layoutBudgetMs),
      reason: 'Layout of 1000 labels exceeded the ${layoutBudgetMs}ms budget',
    );
  });

  test('one axis geometry build under 2ms', () {
    // ignore: avoid_print
    print('[benchmark-budget] one axis build: '
        '${buildBudgetMs.toStringAsFixed(0)}ms');
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(96, 24, 220, 170),
      xAxis: const AxisModel(
        type: AxisType.category,
        data: <String>['a', 'b', 'c', 'd', 'e', 'f', 'g'],
      ),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 100),
      xMin: 0,
      xMax: 6,
      yMin: 0,
      yMax: 100,
    );
    final builder = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'y',
    );

    GroupElement run() =>
        builder.build(showSplitLine: true, showSplitArea: true);

    // Warm up: one full build writes the axis-label / axis-name measurement results into the cache.
    final warm = run();
    expect(warm.children, isNotEmpty);

    final stopwatch = Stopwatch()..start();
    final group = run();
    stopwatch.stop();

    final elapsedMs = stopwatch.elapsedMicroseconds / 1000.0;
    // ignore: avoid_print
    print('[benchmark] one axis build: ${elapsedMs.toStringAsFixed(2)}ms');
    expect(group.children.length, warm.children.length);
    expect(
      elapsedMs,
      lessThan(buildBudgetMs),
      reason: 'One chart\'s axis geometry build exceeded the ${buildBudgetMs}ms budget',
    );
  });
}
