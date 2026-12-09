@Tags(<String>['golden'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// themeRiver visual baseline: the official `themeRiver-basic`.
///
/// The option is **byte-for-byte the same source** as `example/assets/options/THEMERIVER-01.json`: it reads
/// the same fixture, so golden and the example page do not silently drift after each writing their own data. Covers "horizontal
/// time single axis + six-category centered stacking + smooth edges + category legend" end to end.
///
/// **Known differences** (see `SUPPORT.md`): `boundaryGap` is not implemented (the river
/// sits slightly higher than the official one); time-axis label layout is approximate; emphasis shadows are not implemented; the default
/// `itemStyle.opacity` is 0.4 (the official ECharts screenshot is an opaque fill, so this baseline is overall
/// lighter).
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/theme_river_golden_test.dart`
/// and commit separately.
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

  testWidgets('themeRiver golden: basic river', (tester) async {
    final Map<String, dynamic> option = jsonDecode(
      File('example/assets/options/THEMERIVER-01.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    const Key key = ValueKey<String>('theme_river_basic');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/theme_river_basic.png'),
    );
  });
}
