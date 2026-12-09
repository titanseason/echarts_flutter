@Tags(<String>['golden'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// `parallel` visual baseline: the official `parallel-simple` (basic parallel coordinates).
///
/// The option is **byte-for-byte the same source** as `example/assets/options/PARALLEL-01.json`: it reads the same
/// fixture, so golden and the example page do not silently drift after each writing their own data. Covers "4 vertical
/// parallel axes (3 value + 1 category) + 3 line rows + axis names / ticks / category labels" across the whole
/// pipeline.
///
/// **Known differences** (see `SUPPORT.md`): axis ticks follow SP2
/// `LinearScale`'s nice rules approximately (may differ from ECharts' tick rounding by 1 step);
/// rotated / rich-text axis labels, animation, and brush are not implemented; `lineStyle` defaults to
/// `width: 1 / opacity: 0.45`, matching the ECharts `ParallelSeries` defaults.
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/parallel_golden_test.dart` and
/// commit separately.
void main() {
  const Size chartSize = Size(800, 520);

  Future<void> pumpChart(
    WidgetTester tester, {
    required Key key,
    required Widget child,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(size: chartSize, child: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('parallel golden: basic parallel coordinates', (tester) async {
    final Map<String, dynamic> option = jsonDecode(
      File('example/assets/options/PARALLEL-01.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    const Key key = ValueKey<String>('parallel_simple');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/parallel_simple.png'),
    );
  });
}
