import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/series_label.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cross-series label color policy matrix.
///
/// Convention (ECharts):
/// - outside defaults to `#333333` (dark `#CCCCCC`, zrender `getOutsideFill`);
/// - attached inside auto-contrasts against the host fill color (`getInsideTextFill`);
/// - line labels attached to a symbol: inside contrast reads the symbol fill, and emptyCircle
///   's white fill contrasts to `#333`; `'inherit'` still takes the line / item color;
/// - funnel is standalone: dark labels (including `'inherit'`) keep the theme-global
///   `#CBCBCE`; light `'inherit'` takes the layer color outside and the fill contrast color inside;
/// - heatmap passes no `inheritColor`: `'inherit'` is equivalent to the default per-position policy;
/// - chord attached labels default to / `'inherit'` the node color;
/// - An explicit `label.color` wins.
void main() {
  const Size chartSize = Size(400, 300);

  List<T> collect<T extends Element>(Element? root) {
    final result = <T>[];
    if (root == null) return result;
    if (root is T) result.add(root);
    for (final child in root.children) {
      result.addAll(collect<T>(child));
    }
    return result;
  }

  List<TextElement> textsOf(Map<String, dynamic> option,
      {ThemeModel theme = ThemeModel.light}) {
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: theme,
      grid: option['grid'],
      optionOverrides: option,
    );
    final scene = ChartScene();
    builder.buildInto(scene, chartSize);
    return collect<TextElement>(scene.layerRoot(ChartLayer.series));
  }

  Map<String, dynamic> cartesianOption(
    String type,
    Map<String, dynamic> label,
  ) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 20,
        'right': 20,
        'top': 20,
        'bottom': 20,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['A', 'B'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': type,
          'data': const <num>[10, 20],
          'itemStyle': <String, dynamic>{'color': '#5070DD'},
          'label': label,
        },
      ],
    };
  }

  Map<String, dynamic> pieOption(Map<String, dynamic> label) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'itemStyle': <String, dynamic>{'color': '#5070DD'},
          'data': const <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 1},
            <String, dynamic>{'name': 'B', 'value': 1},
          ],
          'label': label,
        },
      ],
    };
  }

  Map<String, dynamic> funnelOption(Map<String, dynamic> label) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'funnel',
          'itemStyle': <String, dynamic>{'color': '#5070DD'},
          'data': const <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'value': 100},
            <String, dynamic>{'name': 'B', 'value': 60},
          ],
          'label': label,
        },
      ],
    };
  }

  Map<String, dynamic> heatmapOption(Map<String, dynamic> label) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 20,
        'right': 20,
        'top': 20,
        'bottom': 20,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['A'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['U'],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': const <List<num>>[
            <num>[0, 0, 10],
          ],
          'itemStyle': <String, dynamic>{'color': '#5070DD'},
          'label': label,
        },
      ],
    };
  }

  Map<String, dynamic> chordOption(Map<String, dynamic> label) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'chord',
          'data': const <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'A',
              'itemStyle': <String, dynamic>{'color': '#112233'},
            },
            <String, dynamic>{
              'name': 'B',
              'itemStyle': <String, dynamic>{'color': '#223344'},
            },
            <String, dynamic>{
              'name': 'C',
              'itemStyle': <String, dynamic>{'color': '#334455'},
            },
          ],
          'links': const <Map<String, dynamic>>[
            <String, dynamic>{'source': 'A', 'target': 'B', 'value': 10},
            <String, dynamic>{'source': 'B', 'target': 'C', 'value': 10},
          ],
          'label': label,
        },
      ],
    };
  }

  Map<String, dynamic> markPointOption(Map<String, dynamic> label) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 20,
        'right': 20,
        'top': 20,
        'bottom': 20,
      },
      'xAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 20},
      'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 20},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'scatter',
          'data': const <List<num>>[
            <num>[10, 10],
          ],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'coord': <num>[10, 10],
                'name': 'P',
                'value': 10,
                'itemStyle': <String, dynamic>{'color': '#5070DD'},
                'label': label,
              },
            ],
          },
        },
      ],
    };
  }

  /// Each series' outside / inside positions.
  final Map<String, ({String outside, String inside})> positions =
      <String, ({String outside, String inside})>{
    'bar': (outside: 'top', inside: 'inside'),
    'line': (outside: 'top', inside: 'inside'),
    'scatter': (outside: 'right', inside: 'inside'),
    'pie': (outside: 'outer', inside: 'inside'),
    'funnel': (outside: 'right', inside: 'inside'),
    'heatmap': (outside: 'right', inside: 'inside'),
    'markPoint': (outside: 'right', inside: 'inside'),
  };

  Map<String, dynamic> optionFor(
    String type,
    Map<String, dynamic> label,
  ) {
    return switch (type) {
      'bar' || 'line' || 'scatter' => cartesianOption(type, label),
      'pie' => pieOption(label),
      'funnel' => funnelOption(label),
      'heatmap' => heatmapOption(label),
      'markPoint' => markPointOption(label),
      _ => throw ArgumentError.value(type),
    };
  }

  group('outside label default color', () {
    for (final entry in positions.entries) {
      final type = entry.key;
      final outside = entry.value.outside;
      test('$type light outside is #333333', () {
        final texts = textsOf(optionFor(type, <String, dynamic>{
          'show': true,
          'position': outside,
        }));
        expect(texts, isNotEmpty);
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{const Color(0xFF333333)},
        );
      });

      test('$type dark outside is #CCCCCC (funnel keeps #CBCBCE)', () {
        final texts = textsOf(
          optionFor(type, <String, dynamic>{
            'show': true,
            'position': outside,
          }),
          theme: ThemeModel.dark,
        );
        expect(texts, isNotEmpty);
        final expected = type == 'funnel'
            ? const Color(0xFFCBCBCE)
            : const Color(0xFFCCCCCC);
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{expected},
        );
      });
    }
  });

  group('inside label auto contrast', () {
    for (final entry in positions.entries) {
      final type = entry.key;
      final inside = entry.value.inside;
      test('$type light inside follows the attached fill contrast', () {
        final texts = textsOf(optionFor(type, <String, dynamic>{
          'show': true,
          'position': inside,
        }));
        expect(texts, isNotEmpty);
        // A line label attached to a symbol: the default emptyCircle is filled white,
        // so the contrast color is #333, not the #EEE matching the line color #5070DD.
        final expected = type == 'line'
            ? const Color(0xFF333333)
            : const Color(0xFFEEEEEE);
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{expected},
        );
      });

      test('$type dark inside still contrasts (funnel keeps #CBCBCE)', () {
        final texts = textsOf(
          optionFor(type, <String, dynamic>{
            'show': true,
            'position': inside,
          }),
          theme: ThemeModel.dark,
        );
        expect(texts, isNotEmpty);
        final expected = type == 'funnel'
            ? const Color(0xFFCBCBCE)
            : SeriesLabel.insideLabelColor(const Color(0xFF5070DD));
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{expected},
        );
      });
    }
  });

  group('chord label default color', () {
    final Set<Color> nodeColors = <Color>{
      const Color(0xFF112233),
      const Color(0xFF223344),
      const Color(0xFF334455),
    };

    test('outside and inside default to the node color', () {
      for (final pos in <String>['outside', 'inside']) {
        final texts = textsOf(chordOption(<String, dynamic>{'position': pos}));
        expect(texts, hasLength(3));
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          nodeColors,
          reason: pos,
        );
      }
    });

    test('explicit label.color wins over the node color', () {
      final texts = textsOf(chordOption(<String, dynamic>{
        'position': 'inside',
        'color': '#ABCDEF',
      }));
      expect(
        texts.map((text) => text.spec.style.color).toSet(),
        <Color>{const Color(0xFFABCDEF)},
      );
    });
  });

  group('line inside contrast follows the symbol fill', () {
    test('default emptyCircle white fill contrasts to #333333', () {
      final texts = textsOf(cartesianOption('line', <String, dynamic>{
        'show': true,
        'position': 'inside',
      }));
      expect(texts, isNotEmpty);
      expect(
        texts.map((text) => text.spec.style.color).toSet(),
        <Color>{const Color(0xFF333333)},
      );
    });

    test("symbol:'circle' + itemStyle #5070DD contrasts to #EEEEEE", () {
      final option = cartesianOption('line', <String, dynamic>{
        'show': true,
        'position': 'inside',
      });
      ((option['series'] as List).single as Map<String, dynamic>)['symbol'] =
          'circle';
      final texts = textsOf(option);
      expect(texts, isNotEmpty);
      expect(
        texts.map((text) => text.spec.style.color).toSet(),
        <Color>{const Color(0xFFEEEEEE)},
      );
    });

    test("label.color:'inherit' keeps the line color on an emptyCircle", () {
      final texts = textsOf(cartesianOption('line', <String, dynamic>{
        'show': true,
        'position': 'inside',
        'color': 'inherit',
      }));
      expect(texts, isNotEmpty);
      expect(
        texts.map((text) => text.spec.style.color).toSet(),
        <Color>{const Color(0xFF5070DD)},
      );
    });
  });

  group('explicit label.color beats the position policy', () {
    for (final type in positions.keys) {
      final position = positions[type]!;
      test('$type explicit color wins outside and inside', () {
        for (final pos in <String>[position.outside, position.inside]) {
          for (final theme in <ThemeModel>[ThemeModel.light, ThemeModel.dark]) {
            final texts = textsOf(
              optionFor(type, <String, dynamic>{
                'show': true,
                'position': pos,
                'color': '#ABCDEF',
              }),
              theme: theme,
            );
            expect(texts, isNotEmpty, reason: '$type/$pos');
            expect(
              texts.map((text) => text.spec.style.color).toSet(),
              <Color>{const Color(0xFFABCDEF)},
              reason: '$type/$pos',
            );
          }
        }
      });
    }
  });

  group("label.color: 'inherit'", () {
    /// ECharts resolves `'inherit'` per series semantics:
    /// - bar / line / scatter / pie / markPoint: the attached host's color;
    /// - funnel (light): layer color outside, fill contrast color inside; for dark see the separate
    ///   #CBCBCE case below;
    /// - heatmap: no inheritance; theme color outside, fill contrast color inside.
    Color inheritColor(String type, {required bool inside}) {
      if (type == 'funnel') {
        return inside
            ? const Color(0xFFEEEEEE)
            : const Color(0xFF5070DD);
      }
      if (type == 'heatmap') {
        return inside
            ? const Color(0xFFEEEEEE)
            : const Color(0xFF333333);
      }
      return const Color(0xFF5070DD);
    }

    for (final type in positions.keys) {
      final position = positions[type]!;
      test('$type inherit follows the series policy outside and inside', () {
        for (final pos in <String>[position.outside, position.inside]) {
          final texts = textsOf(optionFor(type, <String, dynamic>{
            'show': true,
            'position': pos,
            'color': 'inherit',
          }));
          expect(texts, isNotEmpty, reason: '$type/$pos');
          expect(
            texts.map((text) => text.spec.style.color).toSet(),
            <Color>{inheritColor(type, inside: pos == position.inside)},
            reason: '$type/$pos',
          );
        }
      });
    }

    test('heatmap dark outside inherit uses the theme outside color', () {
      final texts = textsOf(
        optionFor('heatmap', <String, dynamic>{
          'show': true,
          'position': 'right',
          'color': 'inherit',
        }),
        theme: ThemeModel.dark,
      );
      expect(
        texts.map((text) => text.spec.style.color).toSet(),
        <Color>{const Color(0xFFCCCCCC)},
      );
    });

    test('funnel dark inherit uses #CBCBCE outside and inside', () {
      for (final pos in <String>['right', 'inside']) {
        final texts = textsOf(
          optionFor('funnel', <String, dynamic>{
            'show': true,
            'position': pos,
            'color': 'inherit',
          }),
          theme: ThemeModel.dark,
        );
        expect(texts, isNotEmpty, reason: pos);
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{const Color(0xFFCBCBCE)},
          reason: pos,
        );
      }
    });

    test('funnel dark explicit color still wins over inherit policy', () {
      for (final pos in <String>['right', 'inside']) {
        final texts = textsOf(
          optionFor('funnel', <String, dynamic>{
            'show': true,
            'position': pos,
            'color': '#ABCDEF',
          }),
          theme: ThemeModel.dark,
        );
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{const Color(0xFFABCDEF)},
          reason: pos,
        );
      }
    });

    test('chord inherit uses the node color outside and inside', () {
      for (final pos in <String>['outside', 'inside']) {
        final texts = textsOf(chordOption(<String, dynamic>{
          'position': pos,
          'color': 'inherit',
        }));
        expect(
          texts.map((text) => text.spec.style.color).toSet(),
          <Color>{
            const Color(0xFF112233),
            const Color(0xFF223344),
            const Color(0xFF334455),
          },
          reason: pos,
        );
      }
    });
  });

  group('label width / overflow', () {
    test('plain text truncates to width with an ellipsis', () {
      final texts = textsOf(cartesianOption('bar', <String, dynamic>{
        'show': true,
        'position': 'top',
        'width': 60,
        'overflow': 'truncate',
        'formatter': 'a very long label',
      }));
      final text = texts.first;
      expect(text.spec.text, isNot('a very long label'));
      expect(text.spec.text, endsWith('...'));
      expect(text.spec.maxWidth, 60);
      expect(text.boundingRect.width, lessThanOrEqualTo(60.01));
      // A single-line label must not wrap into multiple lines.
      final lineHeight = text.spec.style.fontSize ?? 12;
      expect(text.boundingRect.height, lessThan(lineHeight * 1.6));
    });

    test('rich text truncates to width with an ellipsis', () {
      final builder = ChartBuilder(
        model: ChartModel.parse(cartesianOption('bar', <String, dynamic>{
          'show': true,
          'position': 'top',
          'width': 60,
          'overflow': 'truncate',
          'formatter': '{name|a very long label}',
          'rich': <String, dynamic>{
            'name': <String, dynamic>{'color': '#ff0000'},
          },
        })),
        theme: ThemeModel.light,
      );
      final scene = ChartScene();
      builder.buildInto(scene, chartSize);
      final rich =
          collect<RichTextElement>(scene.layerRoot(ChartLayer.series)).first;
      // The spec keeps the original text; layout-phase tokens are the truncated result (background / style still follow the original segment).
      expect(rich.spec.spans.first.text, 'a very long label');
      final token = rich.layout.lines.single.tokens.single;
      expect(token.text, isNot('a very long label'));
      expect(token.text, endsWith('...'));
      expect(rich.boundingRect.width, lessThanOrEqualTo(60.01));
    });
  });

  group('markPoint rich label', () {
    test('rich text is preserved and colored by the rich token', () {
      final option = markPointOption(<String, dynamic>{
        'show': true,
        'formatter': '{name|{c}}',
        'rich': <String, dynamic>{
          'name': <String, dynamic>{'color': '#00FF00', 'fontSize': 16},
        },
      });
      final builder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
      );
      final scene = ChartScene();
      builder.buildInto(scene, chartSize);
      final rich =
          collect<RichTextElement>(scene.layerRoot(ChartLayer.series)).single;
      expect(rich.spec.spans, isNotEmpty);
      expect(rich.spec.spans.first.style.color, const Color(0xFF00FF00));
      expect(rich.spec.spans.first.style.fontSize, 16);
    });
  });
}
