@Tags(<String>['golden'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP6-B1 typed marks / markArea / piecewise visualMap visual baseline.
///
/// Uses the official option identical to `test/fixtures/line`, locking "typed mark +
/// piecewise coloring + area fill" on the full Canvas pipeline; the geometry contract is asserted by
/// `test/chart/mark_typed_test.dart` / `line_examples_sp6b1_test.dart`,
/// and this only guards against invisible regressions in color / layering / clipping.
void main() {
  const Size chartSize = Size(600, 400);

  Map<String, dynamic> loadOption(String id) =>
      jsonDecode(File('test/fixtures/line/$id.json').readAsStringSync())
          as Map<String, dynamic>;

  Future<void> pumpChart(
    WidgetTester tester, {
    required Key key,
    required Map<String, dynamic> option,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(
              size: chartSize,
              child: EChartsChart(option: option),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('golden: LINE-11 typed markPoint / markLine', (tester) async {
    const Key key = ValueKey<String>('line11_marks');
    await pumpChart(tester, key: key, option: loadOption('LINE-11'));
    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/marks_line11.png'),
    );
  });

  testWidgets('golden: LINE-19 markArea + piecewise segments', (tester) async {
    const Key key = ValueKey<String>('line19_pieces');
    await pumpChart(tester, key: key, option: loadOption('LINE-19'));
    await expectLater(
      find.byKey(key),
      matchesGoldenFile('goldens/pieces_line19.png'),
    );
  });
}
