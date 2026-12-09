@Tags(<String>['golden'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// `chord` visual baseline: the official `chord-simple` (basic chord diagram).
///
/// The option is **byte-for-byte the same source** as `example/assets/options/CHORD-01.json`: it reads the same
/// fixture, so golden and the example page do not silently drift after each writing their own data. Covers "4 nodes /
/// 3 links / clockwise: false / lineStyle.color: 'target' / default labels".
///
/// **Known differences** (see `SUPPORT.md`): `itemStyle.borderRadius`
/// is an approximate rounded corner; animation, the exact emphasis adjacency range, edge labels / tooltips are not implemented.
///
/// The baseline depends on `flutter_test`'s deterministic test font; after changing Flutter version / host, rerun
/// `flutter test --update-goldens test/golden/chord_golden_test.dart` and commit separately.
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

  testWidgets('chord golden: basic chord diagram', (tester) async {
    final Map<String, dynamic> option = jsonDecode(
      File('example/assets/options/CHORD-01.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    const Key key = ValueKey<String>('chord_simple');
    await pumpChart(
      tester,
      key: key,
      child: EChartsChart(option: option),
    );

    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/chord_simple.png'),
    );
  });
}
