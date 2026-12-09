import 'dart:ui' show Color, Size, TextAlign;

import 'package:echarts_flutter/src/text/rich_text_measurer.dart';
import 'package:echarts_flutter/src/text/rich_text_parser.dart';
import 'package:echarts_flutter/src/text/rich_text_spec.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/text/text_spec.dart';
import 'package:flutter/painting.dart' show EdgeInsets, TextStyle;
import 'package:flutter_test/flutter_test.dart';

const TextStyle _base = TextStyle(fontSize: 12, color: Color(0xFF000000));

void main() {
  final textMeasurer = TextMeasurer();
  const engine = RichTextMeasurer();

  RichTextLayout layout(
    String text, {
    Map<String, dynamic>? rich,
    double? maxWidth,
    String ellipsis = '...',
  }) {
    final spec = RichTextParser.parse(
      text: text,
      baseStyle: _base,
      rich: rich,
      maxWidth: maxWidth,
      ellipsis: ellipsis,
    );
    return engine.layout(spec, textMeasurer);
  }

  group('RichTextMeasurer', () {
    test('single span size is text size (no implicit padding)', () {
      final result = layout('abc');
      final textSize = textMeasurer.measure(
        const TextSpec(text: 'abc', style: _base),
      );

      expect(result.size.width, closeTo(textSize.width, 1e-9));
      expect(result.size.height, closeTo(textSize.height, 1e-9));
      expect(result.lines, hasLength(1));
      expect(result.lines.single.tokens, hasLength(1));
    });

    test('multi-line height is the sum of line heights', () {
      final result = layout('A\nB\nC');
      final one = textMeasurer.measure(
        const TextSpec(text: 'A', style: _base),
      );

      expect(result.lines, hasLength(3));
      expect(result.size.height, closeTo(one.height * 3, 1e-6));
      expect(result.size.width, closeTo(one.width, 1e-6));
    });

    test('adjacent rich spans share a line and add their widths', () {
      final result = layout(
        '{a|AA}{b|BB}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 12},
          'b': <String, dynamic>{'fontSize': 16},
        },
      );

      expect(result.lines, hasLength(1));
      expect(result.lines.single.tokens, hasLength(2));
      final first = result.lines.single.tokens[0];
      final second = result.lines.single.tokens[1];
      expect(first.box.left, closeTo(0, 1e-9));
      expect(second.box.left, closeTo(first.box.right, 1e-9));
      expect(
        result.size.width,
        closeTo(first.box.width + second.box.width, 1e-9),
      );
      // Line height takes the larger token lineHeight (default = token box height).
      expect(result.size.height, closeTo(second.box.height, 1e-9));
    });

    test('newline inside a rich segment breaks the line', () {
      final result = layout(
        '{a|A\nB}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'color': '#ff0000'},
        },
      );

      expect(result.lines, hasLength(2));
      expect(result.lines[0].tokens.single.text, 'A');
      expect(result.lines[1].tokens.single.text, 'B');
      expect(result.size.height, greaterThan(result.lines[0].height));
    });

    test('CRLF / CR line breaks are normalized per token', () {
      final result = layout(
        '{a|A\r\nB\rC}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 12},
        },
      );

      expect(result.lines, hasLength(3));
      expect(result.lines[0].tokens.single.text, 'A');
      expect(result.lines[1].tokens.single.text, 'B');
      expect(result.lines[2].tokens.single.text, 'C');
      final aWidth =
          textMeasurer.measure(const TextSpec(text: 'A', style: _base)).width;
      expect(result.lines[0].width, closeTo(aWidth, 1e-9));
    });

    test('empty styled segment keeps its explicit lineHeight', () {
      final result = layout(
        '{a|\nX}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'lineHeight': 40},
        },
      );

      expect(result.lines, hasLength(2));
      expect(result.lines[0].tokens.single.text, isEmpty);
      expect(result.lines[0].height, 40);
      expect(result.lines[1].height, 40);
    });

    test('paintBounds covers token boxes overflowing the line box', () {
      final spec = RichTextParser.parse(
        text: '{a|X}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{
            'lineHeight': 1,
            'padding': <num>[10, 4],
          },
        },
      );
      final result = engine.layout(spec, textMeasurer);

      expect(result.size.height, 1);
      expect(result.paintBounds.height, greaterThan(result.size.height));
      expect(result.paintBounds.top, lessThan(0));
    });

    test('lineHeight participates in line height and total size', () {
      final result = layout(
        '{a|A}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'lineHeight': 40},
        },
      );

      expect(result.lines.single.height, 40);
      expect(result.size.height, 40);
    });

    test('label padding enlarges the outer box but not the content', () {
      final spec = RichTextParser.parse(
        text: 'A',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{},
        },
        padding: const EdgeInsets.fromLTRB(3, 5, 7, 9),
      );
      final result = engine.layout(spec, textMeasurer);
      final content = layout('A');

      expect(result.contentWidth, closeTo(content.size.width, 1e-9));
      expect(result.contentHeight, closeTo(content.size.height, 1e-9));
      expect(result.size.width, closeTo(content.size.width + 10, 1e-9));
      expect(result.size.height, closeTo(content.size.height + 14, 1e-9));
      expect(result.lines.single.tokens.single.box.left, 3);
      expect(result.lines.single.tokens.single.box.top, 5);
    });

    test('span padding moves the text and enlarges its box', () {
      final result = layout(
        '{a|X}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{
            'padding': <num>[4, 6]
          },
        },
      );
      final token = result.lines.single.tokens.single;
      final textSize = textMeasurer.measure(
        const TextSpec(text: 'X', style: _base),
      );

      expect(token.box.width, closeTo(textSize.width + 12, 1e-9));
      expect(token.box.height, closeTo(textSize.height + 8, 1e-9));
      expect(token.textOffset.dx, closeTo(6, 1e-9));
      expect(token.textOffset.dy, closeTo(4, 1e-9));
    });

    test('right alignment pins the token to the content right edge', () {
      final result = layout(
        'AAAA\n{a|B}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'align': 'right'},
        },
      );

      final firstLine = result.lines[0];
      final secondToken = result.lines[1].tokens.single;
      expect(result.contentWidth, closeTo(firstLine.width, 1e-9));
      expect(secondToken.box.right, closeTo(result.contentWidth, 1e-9));
    });

    test('center alignment centers the token in the remaining space', () {
      final result = layout(
        'AAAA\n{a|B}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'align': 'center'},
        },
      );

      final token = result.lines[1].tokens.single;
      expect(
        token.box.center.dx,
        closeTo(result.contentWidth / 2, 1e-9),
      );
    });

    test('empty line keeps a font-derived line height', () {
      final result = layout('A\n\nB');

      expect(result.lines, hasLength(3));
      expect(result.lines[1].tokens, hasLength(1));
      expect(result.lines[1].tokens.single.text, isEmpty);
      expect(result.lines[1].height, greaterThan(0));
    });

    test('start / end alignment is normalized to left / right', () {
      final spec = RichTextSpec(
        baseStyle: _base,
        spans: <RichTextSpan>[
          const RichTextSpan(text: 'AAAA', style: _base),
          const RichTextSpan(text: '\n', style: _base),
          const RichTextSpan(text: 'B', style: _base, align: TextAlign.end),
        ],
      );
      final result = engine.layout(spec, textMeasurer);

      expect(result.lines, hasLength(2));
      expect(result.lines[1].tokens.single.box.right,
          closeTo(result.contentWidth, 1e-9));
    });

    test('empty text lays out to zero size', () {
      final spec = RichTextParser.parse(
        text: '',
        baseStyle: _base,
      );
      final result = engine.layout(spec, textMeasurer);

      expect(result.size, Size.zero);
      expect(spec.isEmpty, isTrue);
    });
  });

  group('RichTextMeasurer maxWidth truncation', () {
    test('long single-line token truncates with an ellipsis', () {
      final spec = RichTextParser.parse(
        text: '{a|a very long rich label}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 14},
        },
        maxWidth: 60,
      );
      final result = engine.layout(spec, textMeasurer);
      final token = result.lines.single.tokens.single;

      expect(spec.spans.single.text, 'a very long rich label');
      expect(token.text, isNot('a very long rich label'));
      expect(token.text, endsWith('...'));
      expect(result.size.width, lessThanOrEqualTo(60 + 1e-6));
      expect(result.paintBounds.width, lessThanOrEqualTo(60 + 1e-6));
    });

    test('short text under maxWidth keeps its full text', () {
      final result = layout(
        '{a|short}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 14},
        },
        maxWidth: 200,
      );
      final token = result.lines.single.tokens.single;

      expect(token.text, 'short');
      expect(result.size.width, lessThan(200));
    });

    test('multi-line rich truncates each line independently', () {
      final result = layout(
        '{a|first line is long}\n{b|also a long second line}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 12, 'lineHeight': 20},
          'b': <String, dynamic>{
            'fontSize': 12,
            'lineHeight': 20,
            'color': '#ff0000',
          },
        },
        maxWidth: 80,
      );

      expect(result.lines, hasLength(2));
      for (final line in result.lines) {
        final token = line.tokens.single;
        expect(token.text, endsWith('...'));
      }
      // Truncation does not change the rich lineHeight: both lines are still 20px each.
      expect(result.lines[1].top - result.lines[0].top, closeTo(20, 1e-9));
      expect(result.size.height, closeTo(40, 1e-9));
      // Segment styles are kept.
      expect(
        result.lines[1].tokens.single.span.style.color,
        const Color(0xFFFF0000),
      );
    });

    test('maxWidth is the outer box width and keeps padding', () {
      final spec = RichTextParser.parse(
        text: '{a|a very long padded label}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 12},
        },
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
        maxWidth: 100,
      );
      final result = engine.layout(spec, textMeasurer);
      final token = result.lines.single.tokens.single;

      expect(token.text, endsWith('...'));
      expect(result.padding.horizontal, 20);
      expect(token.box.width, lessThanOrEqualTo(80 + 1e-6));
      expect(result.size.width, lessThanOrEqualTo(100 + 1e-6));
      expect(result.size.height, closeTo(token.box.height + 8, 1e-6));
    });

    test('ellipsis is dropped when it alone exceeds maxWidth', () {
      final result = layout(
        '{a|abcdef}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 12},
        },
        maxWidth: 5,
      );

      expect(result.lines.single.tokens.single.text, isEmpty);
      expect(result.size.width, lessThanOrEqualTo(5 + 1e-6));
    });

    test('custom ellipsis is used verbatim', () {
      final result = layout(
        '{a|a very long rich label}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': 12},
        },
        maxWidth: 60,
        ellipsis: '…',
      );
      final token = result.lines.single.tokens.single;

      expect(token.text, endsWith('…'));
      expect(token.text, isNot(endsWith('...')));
      expect(result.size.width, lessThanOrEqualTo(60 + 1e-6));
    });

    test('tokens after the truncated token are dropped', () {
      const fontSize = 12.0;
      final firstWidth = textMeasurer
          .measure(const TextSpec(
            text: 'AB',
            style: TextStyle(fontSize: fontSize, color: Color(0xFF000000)),
          ))
          .width;
      final result = layout(
        '{a|AB}{b|CDEFGHIJK}{c|ZZ}',
        rich: <String, dynamic>{
          'a': <String, dynamic>{'fontSize': fontSize},
          'b': <String, dynamic>{'fontSize': fontSize},
          'c': <String, dynamic>{'fontSize': fontSize},
        },
        maxWidth: firstWidth + 70,
      );

      final tokens = result.lines.single.tokens;
      expect(tokens, hasLength(2));
      expect(tokens[0].text, 'AB');
      expect(tokens[1].text, endsWith('...'));
      expect(tokens.map((token) => token.text), isNot(contains('ZZ')));
    });
  });
}
