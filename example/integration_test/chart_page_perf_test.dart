import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide ColorTween, Tween;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Page-level (whole page) performance test: `line 10k` and `heatmap 20k`.
///
/// Run (must be profile; debug is JIT and cannot produce numbers):
///
/// ```bash
/// cd example
/// flutter drive --profile -d <device-id> \
///   --driver=test_driver/integration_test.dart \
///   --target=integration_test/chart_page_perf_test.dart
/// ```
///
/// Methodology:
/// - Page = `MaterialApp > Scaffold > SizedBox.expand > EChartsChart`, filling
///   the whole logical screen (bounded height, so it never hits the `LayoutBuilder` unbounded-constraint fallback).
/// - Warm-up: render 1 round first, then switch themes every 5 frames for 2 seconds; then idle for 2 seconds to let the engine
///   flush the warm-up `FrameTiming` reports (`addTimingsCallback` only receives new frames).
/// - Sampling: switch `ThemeModel.light` / `ThemeModel.dark` every 5 frames for 4 seconds;
///   theme changes go through `EChartsChart.didUpdateWidget` → `ChartBuilder.buildInto`,
///   forcing a full chart rebuild + full layer repaint.
/// - Drain: keep the same load for 2 seconds after sampling so the last frame's `FrameTiming` has
///   been reported, instead of only capturing "steady-state empty frames".
/// - `ChartModel.parse` / `ChartBuilder.buildInto` are timed separately with a `Stopwatch`
///   (Dart CPU, excluding raster; run 3 times, drop the 1st, average the last 2).
/// - Statistics drop the first 5 collected frames (first frame / warm-up tail).
///
/// Note: `sampling: 'lttb'` is wired into line rendering (`lib/src/series/point_sampling.dart`);
/// 10k points are downsampled at "2 points per logical pixel" before entering the path; explicit
/// full-label configs such as `interval: 0` still fall back to full rendering. This file only reports measured numbers and sets no business thresholds.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('page perf: line 10k', (tester) async {
    final result = await _measureChartPage(
      tester,
      binding,
      scenario: 'line_10k',
      option: _line10kOption(),
    );
    _report(binding, 'line_10k', result);
  });

  testWidgets('page perf: heatmap 20k', (tester) async {
    final option = await _loadOption('assets/options/EX-heatmap-large.json');
    final result = await _measureChartPage(
      tester,
      binding,
      scenario: 'heatmap_20k',
      option: option,
    );
    _report(binding, 'heatmap_20k', result);
  });

  tearDownAll(() {
    // The driver writes reportData to build/integration_response_data.json;
    // print one more full JSON line here so logcat / the console can grab it directly.
    debugPrint(
      'CHART_PAGE_PERF_ALL '
      '${jsonEncode(binding.reportData ?? const <String, dynamic>{})}',
    );
  });
}

/// Sampling window (theme toggling + full chart rebuild).
const Duration _warmUp = Duration(seconds: 2);
const Duration _sample = Duration(seconds: 4);
const Duration _drain = Duration(seconds: 2);

/// How often (in frames) the theme switches.
const int _themeSwitchEveryFrames = 5;

/// Run one scenario on the page and return the statistics; the page is destroyed when the test replaces it via `pumpWidget`.
Future<Map<String, dynamic>> _measureChartPage(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding, {
  required String scenario,
  required Map<String, dynamic> option,
}) async {
  // Every case guarantees fullyLive; the previous case may have temporarily switched back to another strategy while draining.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  var theme = ThemeModel.light;
  await tester.pumpWidget(_page(option, theme));

  // ---------- Warm-up: run the full rebuild path once to fill TextMeasurer / picture cache ----------
  final warmUpClock = Stopwatch()..start();
  var warmUpFrames = 0;
  while (warmUpClock.elapsed < _warmUp) {
    if (warmUpFrames % _themeSwitchEveryFrames == 0) {
      theme = _toggleTheme(theme);
      await tester.pumpWidget(_page(option, theme));
    } else {
      await tester.pump(const Duration(milliseconds: 16));
    }
    warmUpFrames++;
  }
  // Let the engine flush the warm-up FrameTiming batches so they don't leak into the sampling window.
  await Future<void>.delayed(const Duration(seconds: 2));

  // ---------- Sampling: keep toggling themes and collect frame times ----------
  final timings = <FrameTiming>[];
  void collect(List<FrameTiming> batch) => timings.addAll(batch);
  SchedulerBinding.instance.addTimingsCallback(collect);

  final sampleClock = Stopwatch()..start();
  var sampleFrames = 0;
  var themeSwitches = 0;
  while (sampleClock.elapsed < _sample + _drain) {
    if (sampleFrames % _themeSwitchEveryFrames == 0) {
      theme = _toggleTheme(theme);
      themeSwitches++;
      await tester.pumpWidget(_page(option, theme));
    } else {
      await tester.pump(const Duration(milliseconds: 16));
    }
    sampleFrames++;
  }
  sampleClock.stop();

  // During sampling, always-live keeps producing frames; stop continuous frame production here and keep only the batches already reported
  // (the sampling tail is guaranteed to be inside a batch by [_drain]'s identical load).
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fadePointers;
  await Future<void>.delayed(const Duration(milliseconds: 200));
  SchedulerBinding.instance.removeTimingsCallback(collect);
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  // Drop the first 5 frames: first frame / warm-up tail are not steady-state samples.
  final measured =
      timings.length > 5 ? timings.sublist(5) : List<FrameTiming>.of(timings);

  final builds = <int>[
    for (final timing in measured) timing.buildDuration.inMicroseconds,
  ];
  final rasters = <int>[
    for (final timing in measured) timing.rasterDuration.inMicroseconds,
  ];

  // ---------- Time parse / buildInto directly (Dart CPU, excluding raster) ----------
  final chartSize = tester.getSize(find.byType(EChartsChart));
  final direct = _measureDirectCost(
    option,
    size: chartSize,
    devicePixelRatio: tester.view.devicePixelRatio,
    theme: ThemeModel.light,
  );

  final measuredSeconds = sampleClock.elapsedMicroseconds / 1000000.0;
  final result = <String, dynamic>{
    'scenario': scenario,
    'data_points': _dataPointCount(option),
    'frame_count': measured.length,
    'build_ms': _round(_avgMs(builds)),
    'raster_ms': _round(_avgMs(rasters)),
    'p90_build_ms': _round(_percentileMs(builds, 0.90)),
    'p90_raster_ms': _round(_percentileMs(rasters, 0.90)),
    'worst_build_ms': _round(_maxMs(builds)),
    'worst_raster_ms': _round(_maxMs(rasters)),
    'fps': _round(
      measuredSeconds <= 0 ? 0 : measured.length / measuredSeconds,
    ),
    'measure_ms': sampleClock.elapsedMilliseconds,
    'theme_switches': themeSwitches,
    'parse_ms': _round(direct.parseMs),
    'build_into_ms': _round(direct.buildIntoMs),
    'build_into_warm_ms': _round(direct.buildIntoWarmMs),
    'paint_record_ms': _round(direct.paintMs),
    'chart_width': _round(chartSize.width),
    'chart_height': _round(chartSize.height),
    'device_pixel_ratio': _round(tester.view.devicePixelRatio),
  };

  // The page is replaced by the next pumpWidget; don't dispose here, leave it to the widget lifecycle.
  return result;
}

/// Measure the Dart CPU cost of `ChartModel.parse` and `ChartBuilder.buildInto` directly.
///
/// Run each 3 times, drop the 1st (cold cache / first-JIT tail effects), average the last 2.
/// `buildInto` runs on a standalone `ChartScene` without painting, so it doesn't affect the page's frame statistics.
///
/// Report both measurements, otherwise the real cost is underestimated:
/// - **cold** (`buildIntoMs`): a freshly parsed model + new builder every time, equal to the page's
///   first build; cross-theme geometry caches can't hit.
/// - **warm** (`buildIntoWarmMs`): rebuild the same model with a new theme (the page's theme-switch
///   path); geometry can be reused across builds.
///
/// The old version reused one builder for 3 runs, so runs 2 / 3 were almost all cache hits (measured
/// 9.27ms vs a real 20ms+); that only counts as "steady state", not rebuild cost.
({double parseMs, double buildIntoMs, double buildIntoWarmMs, double paintMs})
    _measureDirectCost(
  Map<String, dynamic> option, {
  required Size size,
  required double devicePixelRatio,
  required ThemeModel theme,
}) {
  final parseRuns = <double>[];
  ChartModel? model;
  for (var i = 0; i < 3; i++) {
    final stopwatch = Stopwatch()..start();
    model = ChartModel.parse(option);
    stopwatch.stop();
    parseRuns.add(stopwatch.elapsedMicroseconds / 1000.0);
  }

  final measurer = TextMeasurer();

  ChartBuilder builderFor(ChartModel model) => ChartBuilder(
        model: model,
        theme: theme,
        measurer: measurer,
        optionOverrides: option,
        grid: option['grid'],
      );

  // cold: new model + new scene + new builder, simulating the first build.
  final buildRuns = <double>[];
  ChartScene? lastScene;
  for (var i = 0; i < 3; i++) {
    final coldModel = ChartModel.parse(option);
    final coldBuilder = builderFor(coldModel);
    final scene = ChartScene(theme: theme);
    scene.resize(size, devicePixelRatio);
    final stopwatch = Stopwatch()..start();
    coldBuilder.buildInto(scene, size);
    stopwatch.stop();
    buildRuns.add(stopwatch.elapsedMicroseconds / 1000.0);
    lastScene?.dispose();
    lastScene = scene;
  }

  // warm: the same model, with a new builder each time (= each theme switch).
  final warmRuns = <double>[];
  final warmScene = ChartScene(theme: theme);
  warmScene.resize(size, devicePixelRatio);
  for (var i = 0; i < 3; i++) {
    final builder = builderFor(model!);
    final stopwatch = Stopwatch()..start();
    builder.buildInto(warmScene, size);
    stopwatch.stop();
    warmRuns.add(stopwatch.elapsedMicroseconds / 1000.0);
  }
  lastScene?.dispose();

  // UI-thread recording cost: painting the three layers into a Picture, excluding rasterization (raster runs on another thread).
  final paintRuns = <double>[];
  for (var i = 0; i < 3; i++) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final stopwatch = Stopwatch()..start();
    for (final layer in ChartLayer.values) {
      warmScene.paintLayer(layer, canvas);
    }
    stopwatch.stop();
    paintRuns.add(stopwatch.elapsedMicroseconds / 1000.0);
    recorder.endRecording().dispose();
  }
  warmScene.dispose();

  double average(List<double> runs) {
    final kept = runs.length > 2 ? runs.sublist(1) : runs;
    if (kept.isEmpty) return 0;
    return kept.reduce((a, b) => a + b) / kept.length;
  }

  return (
    parseMs: average(parseRuns),
    buildIntoMs: average(buildRuns),
    buildIntoWarmMs: average(warmRuns),
    paintMs: average(paintRuns),
  );
}

void _report(
  IntegrationTestWidgetsFlutterBinding binding,
  String key,
  Map<String, dynamic> result,
) {
  binding.reportData ??= <String, dynamic>{};
  binding.reportData![key] = result;
  debugPrint('CHART_PAGE_PERF $key ${jsonEncode(result)}');
}

ThemeModel _toggleTheme(ThemeModel current) {
  return identical(current, ThemeModel.light)
      ? ThemeModel.dark
      : ThemeModel.light;
}

/// Whole page: fills the bounded screen; the chart is the only child.
Widget _page(Map<String, dynamic> option, ThemeModel theme) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox.expand(
        child: EChartsChart(option: option, theme: theme),
      ),
    ),
  );
}

Future<Map<String, dynamic>> _loadOption(String assetKey) async {
  final raw = await rootBundle.loadString(assetKey);
  return jsonDecode(raw) as Map<String, dynamic>;
}

/// line 10k: x = 0..9999, y generated with sin / cos for a stable curve.
Map<String, dynamic> _line10kOption() {
  const count = 10000;
  final data = <double>[
    for (var i = 0; i < count; i++)
      50 + 30 * math.sin(i / 37) + 10 * math.cos(i / 17),
  ];
  return <String, dynamic>{
    'animation': false,
    'grid': <String, dynamic>{
      'left': 48,
      'right': 16,
      'top': 24,
      'bottom': 40,
      'containLabel': true,
    },
    'tooltip': <String, dynamic>{'trigger': 'axis'},
    'xAxis': <String, dynamic>{
      'type': 'category',
      'data': <String>[for (var i = 0; i < count; i++) '$i'],
    },
    'yAxis': <String, dynamic>{'type': 'value'},
    'series': <Map<String, dynamic>>[
      <String, dynamic>{
        'name': 'line-10k',
        'type': 'line',
        'showSymbol': false,
        'sampling': 'lttb',
        'symbol': 'none',
        'data': data,
      },
    ],
  };
}

int _dataPointCount(Map<String, dynamic> option) {
  final series = option['series'];
  if (series is! List) return 0;
  var total = 0;
  for (final item in series) {
    if (item is Map && item['data'] is List) {
      total += (item['data'] as List).length;
    }
  }
  if (total == 0 && option['dataset'] is Map) {
    final source = (option['dataset'] as Map)['source'];
    if (source is List) total = source.length;
  }
  return total;
}

double _avgMs(List<int> values) {
  if (values.isEmpty) return 0;
  return values.reduce((a, b) => a + b) / values.length / 1000.0;
}

double _maxMs(List<int> values) {
  if (values.isEmpty) return 0;
  return values.reduce(math.max) / 1000.0;
}

/// Nearest-rank percentile (insensitive to sample size, and never out of range even for single-frame scenarios).
double _percentileMs(List<int> values, double percentile) {
  if (values.isEmpty) return 0;
  final sorted = List<int>.of(values)..sort();
  final index = ((sorted.length - 1) * percentile).round();
  return sorted[index] / 1000.0;
}

double _round(double value) {
  if (!value.isFinite) return 0;
  return double.parse(value.toStringAsFixed(2));
}
