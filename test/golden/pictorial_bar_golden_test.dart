@Tags(<String>['golden'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// pictorialBar visual baseline: the official `pictorialBar-dotted` (dotted bar effect).
///
/// The option is **byte-for-byte the same source** as `example/assets/options/PICTO-01.json`: it reads the same
/// fixture, so golden and the example page do not silently drift after each writing their own data. Covers "category axis + line +
/// two bars + repeated rect glyphs" end to end.
///
/// **Known differences** (see `SUPPORT.md`): the line's
/// `symbol: 'emptyCircle'` falls back to the built-in `rect`; `bar`'s `itemStyle.color`
/// linear gradient is generated per bar's own bounding box, matching ECharts.
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/pictorial_bar_golden_test.dart`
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

  testWidgets('pictorialBar golden: dotted bars', (tester) async {
    final Map<String, dynamic> option = jsonDecode(
      File('example/assets/options/PICTO-01.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    const Key key = ValueKey<String>('pictorial_bar_dotted');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/pictorial_bar_dotted.png'),
    );
  });
}
