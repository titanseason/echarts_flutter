import 'dart:ui' show Color;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:echarts_flutter/src/text/rich_text_parser.dart';
import 'package:flutter/painting.dart' show TextStyle;
import 'package:flutter_test/flutter_test.dart';

/// SP6-B2 rich-text label benchmark.
///
/// Run with `flutter test benchmark/rich_text_benchmark_test.dart`
/// (`benchmark/` is outside the default unit-test scan).
///
/// Scope: 1000 two-segment labels with distinct text; warm up the
/// `TextMeasurer` cache first, then measure pure layout. The budget is set
/// to the strict frame-budget ceiling; a single measurement can jitter under
/// load, so on a CI false positive prefer loosening the budget over letting
/// a regression through.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const double layoutBudgetMs = 60;
  const int labelCount = 1000;

  test('1000 rich labels layout under 60ms', () {
    // ignore: avoid_print
    print('[benchmark-budget] 1000 rich labels layout: '
        '${layoutBudgetMs.toStringAsFixed(0)}ms');

    const base = TextStyle(fontSize: 12, color: Color(0xFF333333));
    final specs = <RichTextSpec>[
      for (var i = 0; i < labelCount; i++)
        RichTextParser.parse(
          text: '{name|Series $i}\n{value|${i * 3} items}',
          baseStyle: base,
          rich: <String, dynamic>{
            'name': <String, dynamic>{
              'color': '#64748b',
              'fontSize': 10,
              'lineHeight': 14,
            },
            'value': <String, dynamic>{
              'color': '#2563eb',
              'fontSize': 14,
              'fontWeight': 'bold',
              'lineHeight': 18,
            },
          },
        ),
    ];

    final measurer = TextMeasurer();
    const engine = RichTextMeasurer();

    double run() {
      var sum = 0.0;
      for (final spec in specs) {
        final layout = engine.layout(spec, measurer);
        sum += layout.size.width + layout.size.height;
      }
      return sum;
    }

    // Warm up: fill the LRU cache of token text so timing reflects only the layout algorithm.
    final warm = run();
    final stopwatch = Stopwatch()..start();
    final measured = run();
    stopwatch.stop();

    final elapsedMs = stopwatch.elapsedMicroseconds / 1000.0;
    // ignore: avoid_print
    print('[benchmark] 1000 rich labels layout: '
        '${elapsedMs.toStringAsFixed(2)}ms');
    expect(measured, warm);
    expect(
      elapsedMs,
      lessThan(layoutBudgetMs),
      reason: 'Laying out 1000 rich-text labels exceeded the ${layoutBudgetMs}ms budget',
    );
  });
}
