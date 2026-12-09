import 'dart:ui' show Color, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// How bars consume colors from a continuous `visualMap`.
///
/// **Where the expected values come from**: official ECharts 6.1.0 `dataset-encode0` under
/// `visualMap: {min: 10, max: 100, dimension: 0,
/// inRange: {color: ['#65B581', '#FFCE34', '#FD665F']}}` colors each bar in turn;
/// color channels are rounded per zrender `stringify` (`VisualMap.colorAt(...
/// rounded: true)`).
void main() {
  /// The full data shape of the official `dataset-encode0` (including visualMap).
  Map<String, dynamic> encode0Option({Map<String, dynamic>? seriesOverrides}) {
    return <String, dynamic>{
      'dataset': <String, dynamic>{
        'source': <Object?>[
          <Object?>['score', 'amount', 'product'],
          <Object?>[89.3, 58212, 'Matcha Latte'],
          <Object?>[57.1, 78254, 'Milk Tea'],
          <Object?>[74.4, 41032, 'Cheese Cocoa'],
          <Object?>[50.1, 12755, 'Cheese Brownie'],
          <Object?>[89.7, 20145, 'Matcha Cocoa'],
          <Object?>[68.1, 79146, 'Tea'],
          <Object?>[19.6, 91852, 'Orange Juice'],
          <Object?>[10.6, 101852, 'Lemon Juice'],
          <Object?>[32.7, 20112, 'Walnut Brownie'],
        ],
      },
      'xAxis': <String, dynamic>{'name': 'amount'},
      'yAxis': <String, dynamic>{'type': 'category'},
      'visualMap': <String, dynamic>{
        'min': 10,
        'max': 100,
        'dimension': 0,
        'inRange': <String, dynamic>{
          'color': <String>['#65B581', '#FFCE34', '#FD665F'],
        },
      },
      'series': <Object?>[
        <String, dynamic>{
          'type': 'bar',
          'encode': <String, dynamic>{'x': 'amount', 'y': 'product'},
          ...?seriesOverrides,
        },
      ],
    };
  }

  List<PathElement> barPaths(ChartScene scene, {int seriesIndex = 0}) {
    final root = scene.layerRoot(ChartLayer.series) as GroupElement?;
    expect(root, isNotNull);
    final group = root!.children[seriesIndex] as GroupElement;
    final paths = <PathElement>[];
    void visit(Element node) {
      if (node is PathElement) paths.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    visit(group);
    return paths;
  }

  List<Color> buildColors(
    Map<String, dynamic> option, {
    double zoomStart = 0,
    double zoomEnd = 100,
  }) {
    final scene = ChartScene();
    ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
      grid: option['grid'],
      interaction: ChartInteractionState(
        zoomStart: zoomStart,
        zoomEnd: zoomEnd,
      ),
    ).buildInto(scene, const Size(800, 520));
    final colors = <Color>[
      for (final path in barPaths(scene)) path.fill!.color,
    ];
    scene.dispose();
    return colors;
  }

  void expectColor(Color actual, String hex) {
    final int value = int.parse(hex.substring(1), radix: 16);
    final expected = Color(0xFF000000 | value);
    expect(actual.alpha, 0xFF, reason: hex);
    expect((actual.red - expected.red).abs(), lessThanOrEqualTo(1),
        reason: '$hex red channel of $actual');
    expect((actual.green - expected.green).abs(), lessThanOrEqualTo(1),
        reason: '$hex green channel of $actual');
    expect((actual.blue - expected.blue).abs(), lessThanOrEqualTo(1),
        reason: '$hex blue channel of $actual');
  }

  test('dataset-encode0: 9 bars colored by a continuous visualMap on the score column', () {
    final colors = buildColors(encode0Option());
    expect(colors, hasLength(9));
    const expected = <String>[
      '#FD7F55',
      '#FFC936',
      '#FEA147',
      '#EECB3C',
      '#FD7E55',
      '#FEB041',
      '#86BA71',
      '#67B580',
      '#B3C25A',
    ];
    for (var i = 0; i < expected.length; i++) {
      expectColor(colors[i], expected[i]);
    }
  });

  test('visualMap overrides itemStyle.color (priority measured in ECharts)', () {
    final option = encode0Option(
      seriesOverrides: <String, dynamic>{
        'itemStyle': <String, dynamic>{'color': '#000000'},
      },
    );
    final colors = buildColors(option);
    expect(colors, hasLength(9));
    // Pure-black itemStyle must not appear on any bar.
    expect(colors.where((color) => color == const Color(0xFF000000)), isEmpty);
    expectColor(colors.first, '#FD7F55');
  });

  test('falls back to the palette when there is no visualMap', () {
    final option = encode0Option()..remove('visualMap');
    final colors = buildColors(option);
    expect(colors, hasLength(9));
    for (final color in colors) {
      expect(color, ThemeModel.light.colorPalette[0]);
    }
  });

  test('string dimension names also match the dataset source column', () {
    final option = encode0Option();
    (option['visualMap'] as Map<String, dynamic>)['dimension'] = 'score';
    final colors = buildColors(option);
    expectColor(colors.first, '#FD7F55');
    expectColor(colors.last, '#B3C25A');
  });

  test('an out-of-range dimension does not throw, falls back to the palette', () {
    final option = encode0Option();
    (option['visualMap'] as Map<String, dynamic>)['dimension'] = 99;
    final colors = buildColors(option);
    expect(colors, hasLength(9));
    for (final color in colors) {
      expect(color, ThemeModel.light.colorPalette[0]);
    }
  });

  test('visualMap source column is sliced together when dataZoom slices by category', () {
    final option = <String, dynamic>{
      'dataset': <String, dynamic>{
        'source': <Object?>[
          <Object?>['cat', 'val', 'score'],
          <Object?>['a', 10, 0],
          <Object?>['b', 20, 10],
          <Object?>['c', 30, 5],
          <Object?>['d', 40, 3],
        ],
      },
      'xAxis': <String, dynamic>{'type': 'category'},
      'yAxis': <String, dynamic>{'type': 'value'},
      'dataZoom': <Object?>[
        <String, dynamic>{'type': 'inside', 'start': 50, 'end': 100},
      ],
      'visualMap': <String, dynamic>{
        'min': 0,
        'max': 10,
        'dimension': 2,
        'inRange': <String, dynamic>{
          'color': <String>['#0000FF', '#FF0000'],
        },
      },
      'series': <Object?>[
        <String, dynamic>{
          'type': 'bar',
          'encode': <String, dynamic>{'x': 'cat', 'y': 'val'},
        },
      ],
    };

    final colors = buildColors(option, zoomStart: 50, zoomEnd: 100);
    // Visible categories c / d -> scores 5 / 3; if metadata is not sliced in sync, a / b would be misread.
    expect(colors, hasLength(2));
    expectColor(colors[0], '#800080');
    expectColor(colors[1], '#4D00B3');
  });

  test('seriesIndex targeting: only the matched series are colored', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'visualMap': <String, dynamic>{
        'min': 0,
        'max': 10,
        'dimension': 0,
        'seriesIndex': 1,
        'inRange': <String, dynamic>{
          'color': <String>['#0000FF', '#FF0000'],
        },
      },
      'series': <Object?>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[2, 5, 8],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[2, 5, 8],
        },
      ],
    };

    final scene = ChartScene();
    ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
    ).buildInto(scene, const Size(600, 400));
    final first = <Color>[
      for (final path in barPaths(scene, seriesIndex: 0)) path.fill!.color,
    ];
    final second = <Color>[
      for (final path in barPaths(scene, seriesIndex: 1)) path.fill!.color,
    ];
    scene.dispose();

    // Missed series fall back to the palette (seriesIndex 0).
    for (final color in first) {
      expect(color, ThemeModel.light.colorPalette[0]);
    }
    // Hit series map item by item 2 / 5 / 8 to blue->red.
    expectColor(second[0], '#3300CC');
    expectColor(second[1], '#800080');
    expectColor(second[2], '#CC0033');
  });
}
