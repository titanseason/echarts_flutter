import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EChartsOptionParser.parse', () {
    test('parses pure JSON object and keeps nested types', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse('''
        {
          "tooltip": {"trigger": "axis"},
          "xAxis": {"type": "category", "data": ["Mon", "Tue"]},
          "series": [
            {"type": "line", "data": [120, 200], "smooth": true}
          ]
        }
      ''');

      expect(option['tooltip'], isA<Map<String, dynamic>>());
      expect((option['tooltip'] as Map<String, dynamic>)['trigger'], 'axis');
      final List<dynamic> series = option['series'] as List<dynamic>;
      expect(series, hasLength(1));
      expect(series.single, isA<Map<String, dynamic>>());
      expect((series.single as Map<String, dynamic>)['smooth'], isTrue);
      expect(
        ((series.single as Map<String, dynamic>)['data'] as List<dynamic>),
        <dynamic>[120, 200],
      );
    });

    test('accepts var / let / const / bare assignment wrappers', () {
      for (final String wrapper in <String>['var', 'let', 'const']) {
        final Map<String, dynamic> option = EChartsOptionParser.parse(
          '$wrapper option = {"title": {"text": "wrapped"}};',
        );
        expect(
          (option['title'] as Map<String, dynamic>)['text'],
          'wrapped',
          reason: wrapper,
        );
      }

      final Map<String, dynamic> assigned = EChartsOptionParser.parse(
        'option = {"title": {"text": "assigned"}};',
      );
      expect((assigned['title'] as Map<String, dynamic>)['text'], 'assigned');
    });

    test('accepts myChart.setOption({...}) wrappers', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse(
        'myChart.setOption({"series": []});',
      );
      expect(option['series'], isEmpty);

      final Map<String, dynamic> multiline = EChartsOptionParser.parse('''
        chart.setOption(
          {
            "legend": {},
            "series": [{"type": "bar"}]
          }
        );
      ''');
      expect(multiline['legend'], isEmpty);
    });

    test('ignores braces and escaped quotes inside strings', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse(
        r'''
        {
          "title": {"text": "a { b } c"},
          "tooltip": {"formatter": "quoted \" } still string"},
          "series": [{"name": "left}right", "type": "pie"}]
        }
        ''',
      );

      expect((option['title'] as Map<String, dynamic>)['text'], 'a { b } c');
      expect(
        (option['tooltip'] as Map<String, dynamic>)['formatter'],
        'quoted " } still string',
      );
      expect(
        ((option['series'] as List<dynamic>).single
            as Map<String, dynamic>)['name'],
        'left}right',
      );
    });

    test('strips BOM, surrounding whitespace and trailing semicolon', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse(
        '\uFEFF\n  {"title": {"text": "bom"}} ;  \n',
      );
      expect((option['title'] as Map<String, dynamic>)['text'], 'bom');
    });

    test('parses README-style JS option smoke', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse('''
option = {
  tooltip: { trigger: 'axis' },
  xAxis: { type: 'category', data: ['Mon', 'Tue'] },
  series: [{ type: 'bar', data: [120, 200] }],
};
''');

      expect(
        (option['tooltip'] as Map<String, dynamic>)['trigger'],
        'axis',
      );
      expect(
        (option['xAxis'] as Map<String, dynamic>)['data'],
        <dynamic>['Mon', 'Tue'],
      );
      final Map<String, dynamic> series =
          (option['series'] as List<dynamic>).single as Map<String, dynamic>;
      expect(series['type'], 'bar');
      expect(series['data'], <dynamic>[120, 200]);
    });

    test('supports single quotes and JavaScript string escapes', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse(r'''
        {
          single: 'it\'s "fine"',
          double: "line\nbreak\t\\end\u0041",
          template: `plain {text}`,
          quotedKey: `it\`s`,
        }
      ''');

      expect(option['single'], 'it\'s "fine"');
      expect(option['double'], 'line\nbreak\t\\endA');
      expect(option['template'], 'plain {text}');
      expect(option['quotedKey'], 'it`s');
    });

    test('supports unquoted, quoted and numeric object keys', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse(r'''
        {
          $schema: 'schema',
          _hidden: 1,
          plainKey: 2,
          2: 'two',
          1.5: 'one and a half',
          true: 'keyword key',
          'quoted-key': 3,
          "double-key": 4,
        }
      ''');

      expect(option[r'$schema'], 'schema');
      expect(option['_hidden'], 1);
      expect(option['plainKey'], 2);
      expect(option['2'], 'two');
      expect(option['1.5'], 'one and a half');
      expect(option['true'], 'keyword key');
      expect(option['quoted-key'], 3);
      expect(option['double-key'], 4);
    });

    test('skips line and block comments and accepts trailing commas', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse('''
        {
          // line comment with { and ,
          series: [
            { type: 'bar', data: [1, 2, 3,], },
          ],
          /* block comment with } and , */
          xAxis: { type: 'category', },
        }
      ''');

      final Map<String, dynamic> series =
          (option['series'] as List<dynamic>).single as Map<String, dynamic>;
      expect(series['data'], <dynamic>[1, 2, 3]);
      expect(
        (option['xAxis'] as Map<String, dynamic>)['type'],
        'category',
      );
    });

    test('parses integer, decimal, negative, exponent and hex numbers', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse('''
        {
          integer: 42,
          negative: -7,
          decimal: -1.25,
          exponent: 1.5e3,
          negativeExponent: 2E-2,
          hex: 0x1F,
          leadingDot: .5,
          trailingDot: 1.,
        }
      ''');

      expect(option['integer'], 42);
      expect(option['negative'], -7);
      expect(option['decimal'], -1.25);
      expect(option['exponent'], 1500.0);
      expect(option['negativeExponent'], 0.02);
      expect(option['hex'], 31);
      expect(option['leadingDot'], 0.5);
      expect(option['trailingDot'], 1.0);
    });

    test('maps undefined to null and supports boolean / null literals', () {
      final Map<String, dynamic> option = EChartsOptionParser.parse('''
        { a: undefined, b: null, c: true, d: false }
      ''');

      expect(option.containsKey('a'), isTrue);
      expect(option['a'], isNull);
      expect(option['b'], isNull);
      expect(option['c'], isTrue);
      expect(option['d'], isFalse);
    });

    test('supports JS literals inside var / const / setOption wrappers', () {
      final Map<String, dynamic> assigned = EChartsOptionParser.parse('''
        const option = {
          // JS wrapper
          series: [{ type: 'line', data: [1, 2,] }],
        };
      ''');
      expect(
        ((assigned['series'] as List<dynamic>).single
            as Map<String, dynamic>)['type'],
        'line',
      );

      final Map<String, dynamic> setOption = EChartsOptionParser.parse('''
        window.myChart.setOption({
          tooltip: { trigger: 'axis' },
        });
      ''');
      expect(
        (setOption['tooltip'] as Map<String, dynamic>)['trigger'],
        'axis',
      );
    });

    test('rejects non-object input', () {
      for (final String source in <String>[
        '[{"type": "line"}]',
        '42',
        '"option"',
        'null',
        '',
        '   ',
      ]) {
        expect(
          () => EChartsOptionParser.parse(source),
          throwsA(
            isA<FormatException>().having(
              (FormatException error) => error.message,
              'message',
              contains('Only static object literals are supported'),
            ),
          ),
          reason: source,
        );
      }
    });

    test('rejects malformed literals', () {
      for (final String source in <String>[
        '{"series": [}',
        '{"title": {"text": "unterminated}}',
        '{ series: [1, 2 }',
        '{ key 1 }',
        '/* unclosed { series: [] }',
      ]) {
        expect(
          () => EChartsOptionParser.parse(source),
          throwsA(
            isA<FormatException>().having(
              (FormatException error) => error.message,
              'message',
              contains('Only static object literals are supported'),
            ),
          ),
          reason: source,
        );
      }
    });

    test('rejects functions and JavaScript expressions', () {
      for (final String source in <String>[
        '{"tooltip": {"formatter": function (p) { return p.name; }}}',
        '{"series": [{"data": [1, 2].map(function (v) { return v * 2; })}]}',
        'const option = () => ({"series": []});',
        '{ formatter: (value) => value }',
        '{ date: new Date() }',
        '{ data: someVar }',
        '{ sum: 1 + 2 }',
        r'{ text: `hello ${name}` }',
        '{ value: NaN }',
      ]) {
        expect(
          () => EChartsOptionParser.parse(source),
          throwsA(
            isA<FormatException>().having(
              (FormatException error) => error.message,
              'message',
              contains('functions / JS expressions are not supported'),
            ),
          ),
          reason: source,
        );
      }
    });

    test('rejects characters after the object', () {
      expect(
        () => EChartsOptionParser.parse('{"series": []} + 1'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => EChartsOptionParser.parse(
            'myChart.setOption({"series": []}, true)'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('EChartsOptionParser.tryParse', () {
    test('returns the parsed map for valid input', () {
      final Map<String, dynamic>? option =
          EChartsOptionParser.tryParse('option = {"series": []};');
      expect(option, isNotNull);
      expect(option!['series'], isEmpty);
    });

    test('returns parsed map for JS object literals', () {
      final Map<String, dynamic>? option = EChartsOptionParser.tryParse('''
        const option = {
          xAxis: { type: 'category', data: ['A', 'B'], },
          series: [{ type: 'bar', data: [1, 2,] }],
        };
      ''');
      expect(option, isNotNull);
      expect(
        (option!['xAxis'] as Map<String, dynamic>)['data'],
        <dynamic>['A', 'B'],
      );
    });

    test('returns null instead of throwing for invalid input', () {
      expect(EChartsOptionParser.tryParse('[{"series": []}]'), isNull);
      expect(
        EChartsOptionParser.tryParse(
          '{"tooltip": {"formatter": function (p) { return p.name; }}}',
        ),
        isNull,
      );
      expect(
        EChartsOptionParser.tryParse('{ text: `hello \${name}` }'),
        isNull,
      );
      expect(EChartsOptionParser.tryParse(''), isNull);
    });
  });
}
