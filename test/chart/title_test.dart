import 'dart:ui' show Size;

import 'package:echarts_flutter/src/chart/title.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default title centers text and subtext independently', () {
    final group = buildTitle(
      option: <String, dynamic>{
        'title': <String, dynamic>{
          'text': 'Referer of a Website',
          'subtext': 'Fake Data',
        },
      },
      chartSize: const Size(400, 260),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
    )..update();

    final texts = group.children.whereType<TextElement>().toList();
    expect(texts, hasLength(2));
    for (final text in texts) {
      expect(text.boundingRect.center.dx, closeTo(200, 0.01));
    }
  });

  test('title.left right aligns each line to the right edge', () {
    final group = buildTitle(
      option: <String, dynamic>{
        'title': <String, dynamic>{
          'left': 'right',
          'text': 'Short',
          'subtext': 'A much longer subtitle',
        },
      },
      chartSize: const Size(400, 260),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
    )..update();
    final texts = group.children.whereType<TextElement>().toList();
    expect(texts, hasLength(2));
    final right = texts.map((t) => t.boundingRect.right).reduce(
          (a, b) => a > b ? a : b,
        );
    for (final text in texts) {
      expect(text.boundingRect.right, closeTo(right, 0.01));
    }
  });
}
