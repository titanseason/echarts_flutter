@Tags(<String>['golden'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// `matrix` coordinates + heatmap visual baseline: the official `matrix-simple` (simple matrix chart).
///
/// The option is **byte-for-byte the same source** as `example/assets/options/MATRIX-01.json`: it reads the same
/// fixture, so golden and the example page do not silently drift after each writing their own data. Covers "x two-level tree
/// (A → A1/A2/A3 → A31/A32) + y two rows + continuous visualMap + header labels + cell
/// value labels" end to end.
///
/// **Known differences** (see `SUPPORT.md`): `matrix.levels` /
/// cell `size` / `body` merging and clip are not implemented (equal-split fallback); header styles only support
/// color / font size / string formatters — rotation and rich text are not implemented; the visualMap controller draws per
/// the generic layout (the official one is a horizontal top color band). Animation is not implemented.
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/matrix_golden_test.dart` and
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

  testWidgets('matrix golden: hierarchy + heatmap', (tester) async {
    final Map<String, dynamic> option = jsonDecode(
      File('example/assets/options/MATRIX-01.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    const Key key = ValueKey<String>('matrix_simple');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/matrix_simple.png'),
    );
  });
}
