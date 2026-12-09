import 'dart:math';
import 'dart:ui' show Size;

import 'package:echarts_flutter/src/coord/axis_label_layout.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/tick.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/text/text_spec.dart';
import 'package:flutter/painting.dart' show TextStyle;
import 'package:flutter_test/flutter_test.dart';

/// Axis label layout: thinning / first-last retention / overlap avoidance.
///
/// Reference: `.refs/echarts/src/coord/axisTickLabelBuilder.ts#calculateCategoryInterval`
/// (1.3 factor, 7px floor, `max(0, floor(min(maxW/unitW, maxH/unitH)))`),
/// `src/scale/helper.ts#ordinalScaleCreateTicks` (align to multiples of 0 + first/last forced in) and
/// `.refs/echarts/src/component/axis/AxisBuilder.ts#dealShowMinMaxLabel`
/// (when first/last overlap adjacent labels, keep the outer one).
///
/// **Test font basis**: `flutter_test`'s default font is `fontSize` wide per character (at 12px size,
/// `label0` is 72px wide) — twice as wide as a real font, so the same numbers usually do not overlap on a real device.
void main() {
  test('category auto interval follows echarts formula', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 100; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 40,
      unitSpan: 0.4,
      direction: AxisDirection.right,
    );
    expect(placements.length, lessThan(100));
    // The axis is only 40px long and labels 72px wide: ECharts computes interval 99 (step 100),
    // leaving only the first tick; the last value 99 is an off-interval filler, hidden by the auto rule.
    expect(placements.length, 1);
    expect(placements.single.tick.value, 0);
  });

  test('auto interval pins the 1.3 factor and the floor', () {
    // maxW = 72 × 1.3 = 93.6, unitSpan = 80 -> floor(93.6 / 80) = 1 -> step 2:
    // 0,2,4,6,8. The last value 9 is an OFF-interval extent filler; ECharts
    // `fixMinMaxLabelShow`'s auto rule hides it (showMaxLabel defaults to null).
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 800,
      unitSpan: 80,
      direction: AxisDirection.right,
    );
    expect(placements.map((p) => p.tick.value).toList(), [0, 2, 4, 6, 8]);
    expect(placements.length, 5);
  });

  test('interval 1 hides the off-interval extent label by default', () {
    // unitSpan 50, 10 categories: interval 1 -> step 2 -> 0,2,4,6,8;
    // the last value 9 is off the grid and hidden directly under auto semantics (the official ECharts heatmap's
    // last category `11p` behaves the same). showMaxLabel: true keeps the last value and squeezes out 8.
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.right,
    );
    expect(placements.map((p) => p.tick.value).toList(), [0, 2, 4, 6, 8]);

    final forced = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      showMaxLabel: true,
    ).layout(
      ticks: ticks,
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.right,
    );
    // The box gap between 9 and 8 is 50 < the half-width sum 72: explicit true keeps the outer one and hides the inner 8.
    expect(forced.map((p) => p.tick.value).toList(), [0, 2, 4, 6, 9]);
  });

  test('rotate 90 thins on height and reports the rotation', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      rotate: 90,
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.right,
    );
    // After rotation, unitH = 50 decides thinning: 15.6 / 50 < 1 -> interval 0, all 10 shown;
    // completely different from the 5 at 0°, proving rotation really feeds into the unitW / unitH computation.
    expect(placements.first.rotation, 90);
    expect(placements.length, 10);
    // The bounding box rotates along: 72 × 12 text becomes 12 × 72 after a 90° rotation.
    expect(placements.first.width, closeTo(12, 1e-6));
    expect(placements.first.height, closeTo(72, 1e-6));
  });

  test('vertical axes thin on height and keep ascending offsets', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.down,
    );
    // A vertical axis judges density by label height (12px): 15.6 / 50 < 1 -> all shown.
    expect(placements.length, 10);
    // offset is the anchor: it increases along tick order in the vertical direction (0, 50, …, 450).
    expect(
      placements.map((p) => p.offset).toList(),
      [for (var i = 0; i < 10; i++) i * 50.0],
    );
  });

  test('positions supply real tick pixels instead of equal spacing', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      interval: 0,
    );
    final ticks = [for (var i = 0; i < 4; i++) Tick(i, 'label$i')];
    const positions = <double>[0, 10, 40, 100];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 100,
      // When positions are passed, unitSpan takes part in no computation (deliberately 0 here).
      unitSpan: 0,
      direction: AxisDirection.right,
      positions: positions,
    );
    expect(placements.map((p) => p.offset).toList(), positions);
    expect(placements.length, 4);
  });

  test('bad positions are rejected', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 4; i++) Tick(i, 'label$i')];
    List<AxisLabelPlacement> run(List<double> positions) => layout.layout(
          ticks: ticks,
          axisLength: 100,
          unitSpan: 1,
          direction: AxisDirection.right,
          positions: positions,
        );
    // Lengths differ
    expect(() => run(<double>[0, 10, 40]), throwsArgumentError);
    // Equal (not strictly monotonic)
    expect(() => run(<double>[0, 40, 40, 100]), throwsArgumentError);
    // Reverses midway (rises then falls)
    expect(() => run(<double>[0, 100, 40, 10]), throwsArgumentError);
    // NaN
    expect(() => run(<double>[0, 10, double.nan, 100]), throwsArgumentError);
  });

  test('descending positions are accepted and keep tick order', () {
    // y-axis pixels: `py = plotRect.bottom - normalize(v) * height` — as data values increase,
    // pixels decrease. This "decreasing" is normal input and must not be treated as an illegal ordering.
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      interval: 0,
    );
    final ticks = [for (var i = 0; i < 4; i++) Tick(i, 'label$i')];
    const positions = <double>[300, 200, 100, 0];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 300,
      unitSpan: 100,
      direction: AxisDirection.up,
      positions: positions,
    );
    // offset equals positions as-is; direction is not flipped
    expect(placements.map((p) => p.offset).toList(), positions);
    // Label order is not reversed: tick 0 still lands on 300
    expect(placements.map((p) => p.tick.value).toList(), [0, 1, 2, 3]);
    expect(placements.first.offset, 300);
    expect(placements.last.offset, 0);
  });

  test('auto interval derives unitSpan from the first positions delta', () {
    // Positions are non-uniform, and unitSpan is deliberately passed as 1000: only truly deriving from positions
    // (|200 - 0| = 200… the first gap here is 80) yields 6; wrongly using the unitSpan parameter
    // gives interval 0 -> 10.
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, 'label$i')];
    const positions = <double>[0, 80, 200, 260, 400, 520, 600, 700, 800, 900];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 900,
      unitSpan: 1000,
      direction: AxisDirection.right,
      positions: positions,
    );
    // maxW 93.6 / first gap 80 -> interval 1 -> step 2 -> 0,2,4,6,8;
    // the last value 9 is an off-interval filler, hidden by the auto rule.
    expect(placements.map((p) => p.tick.value).toList(), [0, 2, 4, 6, 8]);
    expect(placements.map((p) => p.offset).toList(),
        [0.0, 200.0, 400.0, 600.0, 800.0]);
  });

  test('value axis does not thin by default', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.value,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 100; i++) Tick(i, '$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 40,
      unitSpan: 0.4,
      direction: AxisDirection.right,
    );
    // Continuous axes do no interval thinning; but ECharts `fixMinMaxLabelShow` applies to first/last just the same:
    // 0 and 1, 98 and 99 overlap at this density, and the auto rule hides one outer label on each side,
    // leaving 1..98 (98 labels). This is not interval thinning.
    expect(placements.length, 98);
    expect(placements.first.tick.value, 1);
    expect(placements.last.tick.value, 98);
  });

  test('hideOverlap removes overlapping value labels', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.value,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      hideOverlap: true,
    );
    final ticks = [for (var i = 0; i < 100; i++) Tick(i, '$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 40,
      unitSpan: 0.4,
      direction: AxisDirection.right,
    );
    expect(placements.length, lessThan(100));
    // First/last auto-yield first (0 and 99 hidden), then hideOverlap in order:
    // after #1 (12 wide), the first position that fits is #46 (anchor 18).
    expect(placements.map((p) => p.tick.value).toList(), [1, 46]);

    // Key point: overlapping #2 is dropped and the earlier #1 stays — "keep the first to appear", not the later one.
    final values = placements.map((p) => p.tick.value).toList();
    expect(values, contains(1));
    expect(values, isNot(contains(2)));
    expect(values, isNot(contains(45)));
  });

  test('explicit interval wins over auto', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      interval: 2,
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, '$i')];
    expect(
      layout
          .layout(
            ticks: ticks,
            axisLength: 500,
            unitSpan: 50,
            direction: AxisDirection.right,
          )
          .length,
      4,
    );
  });

  test('interval 0 places every label even on a dense axis', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      interval: 0,
    );
    final ticks = [for (var i = 0; i < 50; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 20,
      unitSpan: 0.4,
      direction: AxisDirection.right,
    );
    // `interval: 0` means "show all": no thinning, and first/last yield must not eat inner labels.
    expect(placements.length, 50);
    expect(placements.first.tick.value, 0);
    expect(placements.last.tick.value, 49);
  });

  test('min and max labels can be hidden', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      showMinLabel: false,
      showMaxLabel: false,
    );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, '$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.right,
    );
    expect(placements.map((p) => p.tick.value), isNot(contains(0)));
    expect(placements.map((p) => p.tick.value), isNot(contains(9)));
  });

  test('sampling scans the last tick so a wide tail label is not missed', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
      // The end label itself is not shown, but it **still joins the density estimate** (ECharts also measures before deciding what to show).
      // This keeps assertions from being distorted by "first/last yield" folding the result back to [0, 100].
      showMaxLabel: false,
    );
    // 101 ticks: sampling step ceil(101 / 40) = 3, sampled indices 0, 3, …, 99 — the last
    // value 100 is off the step grid (100 % 3 == 1); only "measure the last value after the loop" measures it.
    final ticks = <Tick>[
      for (var i = 0; i < 100; i++) Tick(i, 'a'),
      // 60 characters = 720px: only the last label is wide.
      Tick(100, 'w' * 60),
    ];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 200,
      unitSpan: 1,
      direction: AxisDirection.right,
    );
    // Sampling includes the last value: maxW = 720 × 1.3 = 936 -> interval clamped to 100 -> only the first tick remains;
    // Sampling misses the last value: maxW = 15.6 -> interval 15 -> step 16 -> 7 (0,16,…,96).
    expect(placements.map((p) => p.tick.value).toList(), [0]);
  });

  test('non-positive unitSpan without positions is rejected', () {
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 4; i++) Tick(i, 'label$i')];
    expect(
      () => layout.layout(
        ticks: ticks,
        axisLength: 100,
        unitSpan: 0,
        direction: AxisDirection.right,
      ),
      throwsArgumentError,
    );
  });

  test('invalid interval is rejected at construction time', () {
    AxisLabelLayout build(Object interval) => AxisLabelLayout(
          axisType: AxisType.category,
          measurer: TextMeasurer(),
          style: const TextStyle(fontSize: 12),
          interval: interval,
        );
    expect(() => build(-2), throwsArgumentError);
    expect(() => build(1.5), throwsArgumentError);
    expect(() => build('bogus'), throwsArgumentError);
  });

  test('interval -1 is the auto alias', () {
    AxisLabelLayout build(Object interval) => AxisLabelLayout(
          axisType: AxisType.category,
          measurer: TextMeasurer(),
          style: const TextStyle(fontSize: 12),
          interval: interval,
        );
    final ticks = [for (var i = 0; i < 10; i++) Tick(i, 'label$i')];
    List<num> run(AxisLabelLayout layout) => layout
        .layout(
          ticks: ticks,
          axisLength: 500,
          unitSpan: 50,
          direction: AxisDirection.right,
        )
        .map((p) => p.tick.value)
        .toList();
    // Auto-computed interval 1 -> exactly the same as explicit 'auto'.
    expect(run(build(-1)), run(build('auto')));
    final autoLayout = build(-1);
    run(autoLayout);
    expect(autoLayout.effectiveCategoryStep, 2);
  });

  test('overlap rate under 1 percent for category axes', () {
    final random = Random(42);
    var overlapPairs = 0;
    var totalPairs = 0;

    // 1000 random configs: 200 groups only cover the sparse range "band width ≥ 40px",
    // and boundary combos near the thinning threshold (where interval just jumps) are missed.
    for (var c = 0; c < 1000; c++) {
      final count = 5 + random.nextInt(80);
      // Every tick gets at least 40px of band width: deliberately excluding degenerate configs where "one label is wider than the whole axis".
      // In that case ECharts also keeps the two first/last labels that must overlap (see the
      // `placements.length > 1` case above); counting it in the overlap rate would only measure geometry's own limits.
      final axisLength = count * (40 + random.nextInt(80));
      final ticks = [for (var i = 0; i < count; i++) Tick(i, 'label$i')];
      final layout = AxisLabelLayout(
        axisType: AxisType.category,
        measurer: TextMeasurer(),
        style: const TextStyle(fontSize: 12),
      );
      final placements = layout.layout(
        ticks: ticks,
        axisLength: axisLength.toDouble(),
        unitSpan: axisLength / count,
        direction: AxisDirection.right,
      );
      for (var i = 1; i < placements.length; i++) {
        totalPairs++;
        final prev = placements[i - 1];
        final curr = placements[i];
        if (prev.offset + prev.width > curr.offset) overlapPairs++;
      }
    }

    expect(totalPairs, greaterThan(0));
    expect(overlapPairs / totalPairs, lessThan(0.01));
  });

  test('dense but non-degenerate category axis still avoids overlap', () {
    // 20 labels, 30px per tick: labels (~42px) are clearly wider than the band, but each tick
    // still gets at least one label-width of band — thinning must take over; "degenerate fallback" is not allowed.
    const count = 20;
    const unitSpan = 30.0;
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: const TextStyle(fontSize: 12),
    );
    final placements = layout.layout(
      ticks: [for (var i = 0; i < count; i++) Tick(i, 'label$i')],
      axisLength: count * unitSpan,
      unitSpan: unitSpan,
      direction: AxisDirection.right,
    );

    expect(placements.length, greaterThan(1));
    var overlaps = 0;
    for (var i = 1; i < placements.length; i++) {
      if (placements[i - 1].offset + placements[i - 1].width >
          placements[i].offset) {
        overlaps++;
      }
    }
    expect(
      overlaps / (placements.length - 1),
      lessThan(0.01),
      reason: 'a dense but non-degenerate category axis should have no overlapping labels ($overlaps overlapping pairs found)',
    );
  });

  test('auto interval measures only sampled and visible labels', () {
    // Two-phase measurement: 10,000 ticks only measure "40 sampled + the last + finally visible",
    // while the old full-measurement implementation called it 10000 times.
    final measurer = _CountingMeasurer();
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: measurer,
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 10000; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 360,
      unitSpan: 0.036,
      direction: AxisDirection.right,
    );
    expect(placements, isNotEmpty);
    expect(measurer.calls, lessThanOrEqualTo(100));
  });

  test('interval 0 still measures every tick', () {
    // `interval: 0` means show all; every label enters placement, so the measure count equals the tick count.
    final measurer = _CountingMeasurer();
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: measurer,
      style: const TextStyle(fontSize: 12),
      interval: 0,
    );
    final ticks = [for (var i = 0; i < 1000; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 200,
      unitSpan: 0.2,
      direction: AxisDirection.right,
    );
    expect(placements.length, 1000);
    expect(measurer.calls, 1000);
  });

  test('lazy measurement keeps the thinned tick sequence identical', () {
    // Fixed 10px width: maxW = 13, unitW = 8 -> interval 1 -> step 2,
    // the last value 499 is an off-interval filler, hidden by the auto rule.
    final measurer = _FixedSizeMeasurer(const Size(10, 10));
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: measurer,
      style: const TextStyle(fontSize: 12),
    );
    final ticks = [for (var i = 0; i < 500; i++) Tick(i, 'label$i')];
    final placements = layout.layout(
      ticks: ticks,
      axisLength: 800,
      unitSpan: 8,
      direction: AxisDirection.right,
    );
    expect(
      placements.map((p) => p.tick.value).toList(),
      [for (var i = 0; i < 500; i += 2) i],
    );
    // Only "sampled + visible" is measured: the 250 visible ones are already far fewer than the full 500, and none is measured twice.
    expect(measurer.calls, lessThan(500));
  });

  test('lazy measurement preserves showMinLabel / showMaxLabel semantics', () {
    final firstShowMin = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: _CountingMeasurer(),
      style: const TextStyle(fontSize: 12),
      showMinLabel: true,
    ).layout(
      ticks: [for (var i = 0; i < 10; i++) Tick(i, 'label$i')],
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.right,
    );
    // The first label is force-kept.
    expect(firstShowMin.first.tick.value, 0);

    final lastHidden = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: _CountingMeasurer(),
      style: const TextStyle(fontSize: 12),
      interval: 1,
      showMaxLabel: false,
    ).layout(
      // 9 ticks: the last value 8 is on the interval grid (shown by default) and must be hidden when false.
      ticks: [for (var i = 0; i < 9; i++) Tick(i, '$i')],
      axisLength: 500,
      unitSpan: 50,
      direction: AxisDirection.right,
    );
    expect(lastHidden.map((p) => p.tick.value).toList(), [0, 2, 4, 6]);
  });
}

/// A measurer that counts [measure] calls, used to assert two-phase measurement never touches all ticks.
class _CountingMeasurer extends TextMeasurer {
  int calls = 0;

  @override
  Size measure(TextSpec spec) {
    calls++;
    return super.measure(spec);
  }
}

/// A measurer returning a fixed size for every label, used to pin the interval formula to predictable constants.
class _FixedSizeMeasurer extends TextMeasurer {
  _FixedSizeMeasurer(this.size);

  final Size size;
  int calls = 0;

  @override
  Size measure(TextSpec spec) {
    calls++;
    return size;
  }
}
