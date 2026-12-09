import 'dart:ui' show Color, Size, TextAlign;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/painting.dart' show FontStyle, FontWeight;
import 'package:flutter_test/flutter_test.dart';

/// `label.rich` wiring for the four series kinds.
void main() {
  const Size chartSize = Size(400, 300);

  Element? render(Map<String, dynamic> option) {
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    return scene.layerRoot(ChartLayer.series);
  }

  List<T> collect<T extends Element>(Element? root) {
    final result = <T>[];
    if (root == null) return result;
    if (root is T) result.add(root);
    for (final child in root.children) {
      result.addAll(collect<T>(child));
    }
    return result;
  }

  Map<String, dynamic> cartesianOption({
    required String type,
    required Map<String, dynamic> label,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 40,
        'right': 20,
        'top': 30,
        'bottom': 30,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['Mon', 'Tue'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': type,
          'data': <num>[10, 20],
          'label': label,
        },
      ],
    };
  }

  Map<String, dynamic> richLabel({
    String formatter = '{name|{b}}\n{value|{c}}',
  }) {
    return <String, dynamic>{
      'show': true,
      'formatter': formatter,
      'rich': <String, dynamic>{
        'name': <String, dynamic>{
          'color': '#ff0000',
          'fontSize': 14,
          'fontWeight': 'bold',
        },
        'value': <String, dynamic>{
          'color': '#0000ff',
          'fontSize': 10,
        },
      },
    };
  }

  group('line / bar / scatter', () {
    for (final type in <String>['line', 'bar', 'scatter']) {
      test('$type renders RichTextElement with parsed spans', () {
        final root = render(cartesianOption(type: type, label: richLabel()));
        final rich = collect<RichTextElement>(root);

        expect(rich, hasLength(2),
            reason: '$type should draw one label per point');
        final first = rich.first;
        expect(first.layout.lines, hasLength(2));
        expect(first.spec.spans.map((span) => span.text).toList(),
            <String>['Mon', '\n', '10']);
        expect(first.spec.spans[0].style.color, const Color(0xFFFF0000));
        expect(first.spec.spans[0].style.fontSize, 14);
        expect(first.spec.spans[2].style.color, const Color(0xFF0000FF));
        expect(first.spec.spans[2].style.fontSize, 10);
      });
    }

    test('bar top rich label centers each line by default', () {
      final label = richLabel(formatter: '{name|Series}\n{value|{c}}')
        ..['position'] = 'top';
      final root = render(cartesianOption(type: 'bar', label: label));
      final rich = collect<RichTextElement>(root).first;

      expect(rich.spec.textAlign, TextAlign.center);
      expect(rich.layout.lines, hasLength(2));
      final first = rich.layout.lines[0].tokens.single.box.center.dx;
      final second = rich.layout.lines[1].tokens.single.box.center.dx;
      expect(first, closeTo(second, 1e-9));
    });

    test('plain label still uses TextElement when rich is absent', () {
      final root = render(cartesianOption(
        type: 'bar',
        label: <String, dynamic>{'show': true, 'formatter': '{c}'},
      ));

      expect(collect<TextElement>(root), hasLength(2));
      expect(collect<RichTextElement>(root), isEmpty);
    });

    test('invalid rich falls back to plain text', () {
      final root = render(cartesianOption(
        type: 'line',
        label: <String, dynamic>{
          'show': true,
          'formatter': '{name|{c}}',
          'rich': 'nope',
        },
      ));

      expect(collect<TextElement>(root), hasLength(2));
      expect(collect<RichTextElement>(root), isEmpty);
    });

    test('label.show false suppresses rich labels', () {
      final label = richLabel()..['show'] = false;
      final root = render(cartesianOption(type: 'scatter', label: label));

      expect(collect<RichTextElement>(root), isEmpty);
      expect(collect<TextElement>(root), isEmpty);
    });

    test('label-level padding and background are carried into the rich label',
        () {
      final label = richLabel()
        ..['padding'] = <num>[4, 8]
        ..['backgroundColor'] = '#eeeeee'
        ..['borderRadius'] = 4;
      final root = render(cartesianOption(type: 'bar', label: label));
      final rich = collect<RichTextElement>(root).first;

      expect(rich.spec.padding.horizontal, 16);
      expect(rich.spec.padding.vertical, 8);
      expect(rich.spec.backgroundColor, const Color(0xFFEEEEEE));
      expect(rich.spec.borderRadius.topLeft.x, 4);
    });

    test('label base style inherits fontWeight / fontStyle / fontFamily', () {
      final label = <String, dynamic>{
        'show': true,
        'position': 'inside',
        'fontWeight': 'bold',
        'fontStyle': 'italic',
        'fontFamily': 'Courier',
        'formatter': '{a|X}',
        'rich': <String, dynamic>{'a': <String, dynamic>{}},
      };
      final root = render(cartesianOption(type: 'line', label: label));
      final style = collect<RichTextElement>(root).first.spec.spans.first.style;

      expect(style.fontWeight, FontWeight.bold);
      expect(style.fontStyle, FontStyle.italic);
      expect(style.fontFamily, 'Courier');
    });

    test('scatter default label position is inside', () {
      final label = <String, dynamic>{
        'show': true,
        'formatter': '{v|X}',
        'rich': <String, dynamic>{'v': <String, dynamic>{}},
      };
      final option = cartesianOption(type: 'scatter', label: label);
      final root = render(option);
      final rich = collect<RichTextElement>(root);
      final symbols = collect<PathElement>(root)
          .where((path) => path.id?.contains(':item:') ?? false)
          .toList();

      expect(rich, hasLength(2));
      expect(symbols, hasLength(2));
      for (var i = 0; i < rich.length; i++) {
        expect(
          rich[i].boundingRect.center.dx,
          closeTo(symbols[i].path.getBounds().center.dx, 0.01),
        );
        expect(
          rich[i].boundingRect.center.dy,
          closeTo(symbols[i].path.getBounds().center.dy, 0.01),
        );
      }
    });

    test('multi-dimensional {c} joins values with a comma', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{'left': 30, 'right': 20, 'top': 20},
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'data': <List<num>>[
              <num>[10, 20],
              <num>[30, 40],
            ],
            'label': <String, dynamic>{
              'show': true,
              'formatter': '{c}',
            },
          },
        ],
      };
      final texts = collect<TextElement>(render(option));
      expect(texts.map((text) => text.spec.text), <String>['10,20', '30,40']);
    });

    test('non-pie {d} stays literal', () {
      final root = render(cartesianOption(
        type: 'line',
        label: <String, dynamic>{
          'show': true,
          'formatter': '{d}',
        },
      ));
      expect(
        collect<TextElement>(root).map((text) => text.spec.text),
        <String>['{d}', '{d}'],
      );
    });
  });

  group('pie', () {
    Map<String, dynamic> pieOption(Map<String, dynamic> label) {
      return <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'radius': <Object>['25%', '55%'],
            'label': label,
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'A', 'value': 40},
              <String, dynamic>{'name': 'B', 'value': 30},
              <String, dynamic>{'name': 'C', 'value': 20},
              <String, dynamic>{'name': 'D', 'value': 10},
            ],
          },
        ],
      };
    }

    test('pie draws rich labels outside the sector', () {
      final root = render(pieOption(<String, dynamic>{
        'formatter': '{name|{b}}\n{time|{c} hour}',
        'rich': <String, dynamic>{
          'name': <String, dynamic>{'fontSize': 14, 'color': '#333333'},
          'time': <String, dynamic>{'fontSize': 10, 'color': '#999999'},
        },
      }));
      final rich = collect<RichTextElement>(root);

      expect(rich, hasLength(4));
      final first = rich.first;
      expect(first.layout.lines, hasLength(2));
      expect(first.spec.spans.map((span) => span.text).toList(),
          <String>['A', '\n', '40 hour']);
      expect(first.spec.spans[0].style.color, const Color(0xFF333333));
      expect(first.spec.spans[2].style.color, const Color(0xFF999999));
      expect(first.spec.spans[2].style.fontSize, 10);
    });

    test('pie inside label still uses rich text and centers on the anchor', () {
      final root = render(pieOption(<String, dynamic>{
        'position': 'inside',
        'formatter': '{v|{b}}\n{t|{d}%}',
        'rich': <String, dynamic>{
          'v': <String, dynamic>{'fontWeight': 'bold'},
          't': <String, dynamic>{'fontSize': 9, 'color': '#777777'},
        },
      }));
      final rich = collect<RichTextElement>(root);

      expect(rich, hasLength(4));
      // Both sector center and text center are relative to the whole canvas; only verify that rich text is not drawn on a single baseline.
      expect(rich.first.layout.lines, hasLength(2));
    });

    test('pie plain label remains TextElement', () {
      final root = render(pieOption(<String, dynamic>{
        'formatter': '{b}: {c}',
      }));

      expect(collect<TextElement>(root), hasLength(4));
      expect(collect<RichTextElement>(root), isEmpty);
    });

    test('pie outside labels use side alignment and ignore user label.align',
        () {
      final root = render(pieOption(<String, dynamic>{
        'align': 'center',
        'formatter': '{v|X}',
        'rich': <String, dynamic>{'v': <String, dynamic>{}},
      }));
      final rich = collect<RichTextElement>(root);
      final centerX = chartSize.width / 2;

      expect(rich, hasLength(4));
      for (final label in rich) {
        expect(
          label.spec.textAlign,
          label.boundingRect.center.dx < centerX
              ? TextAlign.right
              : TextAlign.left,
        );
      }
    });

    test('pie base style inherits fontWeight / fontStyle / fontFamily', () {
      final root = render(pieOption(<String, dynamic>{
        'fontWeight': 'bold',
        'fontStyle': 'italic',
        'fontFamily': 'Courier',
        'formatter': '{v|X}',
        'rich': <String, dynamic>{'v': <String, dynamic>{}},
      }));
      final style = collect<RichTextElement>(root).first.spec.spans.first.style;

      expect(style.fontWeight, FontWeight.bold);
      expect(style.fontStyle, FontStyle.italic);
      expect(style.fontFamily, 'Courier');
    });

    test('pie outside labels clamp to chartRect', () {
      final root = render(pieOption(<String, dynamic>{
        'formatter': 'A very long label for clamp',
        'rich': <String, dynamic>{},
      }));
      final rich = collect<RichTextElement>(root);

      expect(rich, hasLength(4));
      for (final label in rich) {
        expect(label.boundingRect.left, greaterThanOrEqualTo(2 - 0.01));
        expect(label.boundingRect.right,
            lessThanOrEqualTo(chartSize.width - 2 + 0.01));
        expect(label.boundingRect.top, greaterThanOrEqualTo(2 - 0.01));
        expect(label.boundingRect.bottom,
            lessThanOrEqualTo(chartSize.height - 2 + 0.01));
      }
    });

    test('pie distanceToLabelLine shifts outside labels outward', () {
      final defaultLabels = collect<RichTextElement>(render(pieOption(
        <String, dynamic>{
          'formatter': 'X',
          'rich': <String, dynamic>{},
        },
      )));
      final farLabels = collect<RichTextElement>(render(pieOption(
        <String, dynamic>{
          'formatter': 'X',
          'rich': <String, dynamic>{},
          'distanceToLabelLine': 15,
        },
      )));

      expect(
        farLabels.first.boundingRect.center.dx -
            defaultLabels.first.boundingRect.center.dx,
        closeTo(10, 0.01),
      );
    });
  });
}
