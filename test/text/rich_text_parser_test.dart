import 'dart:ui' show Color, TextAlign;

import 'package:echarts_flutter/src/text/rich_text_parser.dart';
import 'package:echarts_flutter/src/text/rich_text_spec.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart'
    show BorderRadius, EdgeInsets, FontStyle, FontWeight, Radius, TextStyle;
import 'package:flutter_test/flutter_test.dart';

const TextStyle _base = TextStyle(fontSize: 12, color: Color(0xFF111111));

void main() {
  group('RichTextParser.parse', () {
    test('splits formatter into plain and styled spans', () {
      final spec = RichTextParser.parse(
        text: '{a|Hello} {b|World}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{
            'color': '#ff0000',
            'fontSize': 16,
            'fontWeight': 'bold',
          },
          'b': <String, dynamic>{
            'color': '#0000ff',
            'fontStyle': 'italic',
          },
        },
      );

      expect(spec.spans, hasLength(3));
      expect(spec.spans[0].text, 'Hello');
      expect(spec.spans[0].style.color, const Color(0xFFFF0000));
      expect(spec.spans[0].style.fontSize, 16);
      expect(spec.spans[0].style.fontWeight, FontWeight.bold);
      expect(spec.spans[1].text, ' ');
      expect(spec.spans[1].style, _base);
      expect(spec.spans[2].text, 'World');
      expect(spec.spans[2].style.color, const Color(0xFF0000FF));
      expect(spec.spans[2].style.fontStyle, FontStyle.italic);
      // Undeclared fields inherit the base style.
      expect(spec.spans[2].style.fontSize, 12);
    });

    test(
        'unknown style name falls back to the base style without dropping text',
        () {
      final spec = RichTextParser.parse(
        text: '{missing|keep me}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'other': <String, dynamic>{'color': '#ff0000'},
        },
      );

      expect(spec.spans, hasLength(1));
      expect(spec.spans.single.text, 'keep me');
      expect(spec.spans.single.style, _base);
    });

    test('keeps newlines across and inside rich segments', () {
      final spec = RichTextParser.parse(
        text: '{a|A}\n{b|B\nC}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{'color': '#ff0000'},
          'b': <String, dynamic>{'color': '#0000ff'},
        },
      );

      expect(spec.spans.map((span) => span.text).toList(),
          <String>['A', '\n', 'B\nC']);
    });

    test('parses lineHeight, padding, background, radius and align', () {
      final spec = RichTextParser.parse(
        text: '{tag|X}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'tag': <String, dynamic>{
            'lineHeight': 20,
            'padding': <num>[2, 4],
            'backgroundColor': '#eeeeee',
            'borderRadius': <num>[3, 1, 0, 2],
            'align': 'right',
          },
        },
      );

      final span = spec.spans.single;
      expect(span.lineHeight, 20);
      expect(
          span.padding, const EdgeInsets.symmetric(vertical: 2, horizontal: 4));
      expect(span.backgroundColor, const Color(0xFFEEEEEE));
      expect(
          span.borderRadius,
          const BorderRadius.only(
            topLeft: Radius.circular(3),
            topRight: Radius.circular(1),
            bottomRight: Radius.circular(0),
            bottomLeft: Radius.circular(2),
          ));
      expect(span.align, TextAlign.right);
    });

    test('top-level label decorations are carried on the spec', () {
      final spec = RichTextParser.parse(
        text: '{a|X}',
        baseStyle: _base,
        rich: <String, dynamic>{
          'a': <String, dynamic>{},
        },
        lineHeight: 18,
        textAlign: TextAlign.center,
        padding: const EdgeInsets.all(6),
        backgroundColor: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(4),
      );

      expect(spec.lineHeight, 18);
      expect(spec.textAlign, TextAlign.center);
      expect(spec.padding, const EdgeInsets.all(6));
      expect(spec.backgroundColor, const Color(0xFFFFFFFF));
      expect(spec.borderRadius, BorderRadius.circular(4));
    });
  });

  group('RichTextParser helpers', () {
    test('padding accepts 1 / 2 / 3 / 4 element arrays', () {
      expect(RichTextParser.parsePadding(5), const EdgeInsets.all(5));
      expect(RichTextParser.parsePadding(<num>[2, 4]),
          const EdgeInsets.symmetric(vertical: 2, horizontal: 4));
      expect(RichTextParser.parsePadding(<num>[1, 2, 3]),
          const EdgeInsets.fromLTRB(1, 2, 3, 2));
      expect(RichTextParser.parsePadding(<num>[1, 2, 3, 4]),
          const EdgeInsets.fromLTRB(1, 2, 3, 4));
      expect(RichTextParser.parsePadding(null), EdgeInsets.zero);
    });

    test('padding clamps negative values to zero', () {
      expect(RichTextParser.parsePadding(<num>[-2, 4]),
          const EdgeInsets.symmetric(vertical: 0, horizontal: 4));
    });

    test('borderRadius accepts number and 1 / 2 / 3 / 4 element arrays', () {
      expect(RichTextParser.parseBorderRadius(4), BorderRadius.circular(4));
      expect(
          RichTextParser.parseBorderRadius(<num>[4]), BorderRadius.circular(4));
      expect(
        RichTextParser.parseBorderRadius(<num>[4, 2]),
        const BorderRadius.only(
          topLeft: Radius.circular(4),
          topRight: Radius.circular(2),
          bottomRight: Radius.circular(4),
          bottomLeft: Radius.circular(2),
        ),
      );
      expect(
        RichTextParser.parseBorderRadius(<num>[4, 4, 0, 0]),
        const BorderRadius.only(
          topLeft: Radius.circular(4),
          topRight: Radius.circular(4),
        ),
      );
    });

    test('fontWeight / fontStyle / align parse strings and numbers', () {
      expect(RichTextParser.parseFontWeight('bold'), FontWeight.bold);
      expect(RichTextParser.parseFontWeight('bolder'), FontWeight.w700);
      expect(RichTextParser.parseFontWeight(800), FontWeight.w800);
      expect(RichTextParser.parseFontWeight('700'), FontWeight.w700);
      expect(RichTextParser.parseFontStyle('italic'), FontStyle.italic);
      expect(RichTextParser.parseFontStyle('normal'), FontStyle.normal);
      expect(RichTextParser.parseTextAlign('center'), TextAlign.center);
      expect(RichTextParser.parseTextAlign('start'), TextAlign.left);
      expect(RichTextParser.parseTextAlign('end'), TextAlign.right);
      expect(RichTextParser.parseTextAlign('nope'), isNull);
    });

    test('fontSize accepts px / rem units and fontFamily trims', () {
      expect(RichTextParser.parseFontSize(14), 14);
      expect(RichTextParser.parseFontSize('14px'), 14);
      expect(RichTextParser.parseFontSize('1rem'), 16);
      expect(RichTextParser.parseFontSize('1.5rem'), 24);
      expect(RichTextParser.parseFontSize('nope'), isNull);
      expect(RichTextParser.parseFontFamily('  Arial  '), 'Arial');
      expect(RichTextParser.parseFontFamily('   '), isNull);
    });

    test('non-finite padding / radius / weight are rejected safely', () {
      expect(RichTextParser.parsePadding(double.nan), EdgeInsets.zero);
      expect(RichTextParser.parsePadding(double.infinity), EdgeInsets.zero);
      expect(
        RichTextParser.parseBorderRadius(double.nan).topLeft.x,
        0,
      );
      expect(RichTextParser.parseFontWeight(double.nan), isNull);
      expect(RichTextParser.parseFontWeight(double.infinity), isNull);
    });
  });

  group('RichTextSpec invariants', () {
    test('spans are copied and become unmodifiable', () {
      const span = RichTextSpan(text: 'A', style: _base);
      final source = <RichTextSpan>[span];
      final spec = RichTextSpec(spans: source, baseStyle: _base);

      source.add(const RichTextSpan(text: 'B', style: _base));
      expect(spec.spans, hasLength(1));
      expect(() => spec.spans.add(span), throwsUnsupportedError);
    });

    test('unsupported rich keys and object backgrounds warn once', () {
      final messages = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
      };
      try {
        RichTextParser.parse(
          text: '{a|X}',
          baseStyle: _base,
          rich: <String, dynamic>{
            'a': <String, dynamic>{
              'width': 10,
              'textShadowBlur': 2,
              'backgroundColor': <String, dynamic>{'image': 'x.png'},
            },
          },
        );
        RichTextParser.parse(
          text: '{a|X}',
          baseStyle: _base,
          rich: <String, dynamic>{
            'a': <String, dynamic>{'width': 10},
          },
        );
      } finally {
        debugPrint = original;
      }

      expect(
        messages.where((message) => message.contains('"width"')),
        hasLength(1),
        reason: 'the same unsupported key should only warn once',
      );
      expect(
        messages.where((message) => message.contains('textShadowBlur')),
        hasLength(1),
      );
      expect(
        messages.where((message) => message.contains('background image')),
        hasLength(1),
      );
    });
  });
}
