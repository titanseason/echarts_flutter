import 'dart:ui' show Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cartesian axis label density: `axisLabel.interval` / `hideOverlap` / first-last toggles / nice tick.
///
/// Reference implementation (local gitignored copy):
/// - `.refs/echarts/src/coord/axisTickLabelBuilder.ts#makeCategoryLabelsActually`
///   / `#makeCategoryTicks` (category-axis axisTick reuses axisLabel's interval)
/// - `.refs/echarts/src/component/axis/AxisBuilder.ts#fixMinMaxLabelShow`
///   (showMinLabel / showMaxLabel default to auto: off-interval endpoints are hidden)
/// - `.refs/echarts/src/coord/axisNiceTicks.ts#intervalScaleCalcNiceTicks`
void main() {
  Map<String, dynamic> baseOption({
    Map<String, dynamic>? xAxis,
    Map<String, dynamic>? yAxis,
    List<Map<String, dynamic>>? series,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': xAxis ??
          <String, dynamic>{
            'type': 'category',
            'data': <String>[for (var i = 0; i < 10; i++) 'c$i'],
          },
      'yAxis':
          yAxis ?? <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      'series': series ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'data': const <num>[50],
            },
          ],
    };
  }

  ({List<String> labels, int ticks}) build(
    Map<String, dynamic> option, {
    Size size = const Size(500, 300),
  }) {
    final scene = ChartScene();
    ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      optionOverrides: option,
      grid: option['grid'],
    ).buildInto(scene, size);
    final root = scene.layerRoot(ChartLayer.background)!;
    final labels = <String>[];
    var ticks = 0;
    void visit(Element node) {
      if (node is TextElement && node.id == 'axisLabel') {
        labels.add(node.spec.text);
      }
      if (node is PathElement && node.id == 'axisTick') ticks++;
      for (final child in node.children) {
        visit(child);
      }
    }

    visit(root);
    scene.dispose();
    return (labels: labels, ticks: ticks);
  }

  /// Keep x-axis and y-axis labels separate: y-axis label text is numeric / single letters.
  List<String> xLabelsOf(
    Map<String, dynamic> option, {
    Size size = const Size(500, 300),
  }) {
    final all = build(option, size: size).labels;
    final xCategories = <String>{
      for (final item in (option['xAxis'] as Map)['data'] as List) '$item',
    };
    return all.where(xCategories.contains).toList();
  }

  test('heatmap category labels follow ECharts interval + off-interval rule',
      () {
    // Official `heatmap-cartesian`: 24 hours x 7 days, 800x520.
    final hours = <String>[
      '12a',
      '1a',
      '2a',
      '3a',
      '4a',
      '5a',
      '6a',
      '7a',
      '8a',
      '9a',
      '10a',
      '11a',
      '12p',
      '1p',
      '2p',
      '3p',
      '4p',
      '5p',
      '6p',
      '7p',
      '8p',
      '9p',
      '10p',
      '11p',
    ];
    final days = <String>[
      'Saturday',
      'Friday',
      'Thursday',
      'Wednesday',
      'Tuesday',
      'Monday',
      'Sunday',
    ];
    final option = <String, dynamic>{
      'grid': <String, dynamic>{'height': '50%', 'top': '10%'},
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': hours,
        'splitArea': <String, dynamic>{'show': true},
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': days,
        'splitArea': <String, dynamic>{'show': true},
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': const <List<num>>[
            <num>[0, 0, 5],
            <num>[23, 6, 3],
          ],
        },
      ],
    };
    final result = build(option, size: const Size(800, 520));
    final xLabels = result.labels.where(hours.contains).toList();
    final yLabels = result.labels.where(days.contains).toList();
    // ECharts computes interval 1 -> 0,2,...,22 at 800px width with 24 categories;
    // The trailing 23 is an off-interval extent filler; with the default showMaxLabel: null
    // it is hidden (the official screenshot has no 11p). All 7 y-axis categories are shown.
    expect(xLabels, <String>[
      '12a',
      '2a',
      '4a',
      '6a',
      '8a',
      '10a',
      '12p',
      '2p',
      '4p',
      '6p',
      '8p',
      '10p',
    ]);
    expect(yLabels, days);
    // axisTick reuses the same interval: 0,2,...,22 + trailing boundary 24 = 13 x ticks;
    // y axis has 7 categories = 8 boundaries. 21 in total.
    expect(result.ticks, 13 + 8);
  });

  test('interval 0 shows every category label and every boundary tick', () {
    final option = baseOption(
      xAxis: <String, dynamic>{
        'type': 'category',
        'data': <String>[for (var i = 0; i < 10; i++) 'c$i'],
        'axisLabel': <String, dynamic>{'interval': 0},
      },
    );
    final result = build(option);
    expect(xLabelsOf(option), <String>[for (var i = 0; i < 10; i++) 'c$i']);
    // 10 categories -> 11 band boundaries (axisTick does not yield to first/last labels).
    expect(result.ticks, 11 + 6);
  });

  test('interval 1 shows every other category label (off-interval max hidden)',
      () {
    final option = baseOption(
      xAxis: <String, dynamic>{
        'type': 'category',
        'data': <String>[for (var i = 0; i < 10; i++) 'c$i'],
        'axisLabel': <String, dynamic>{'interval': 1},
      },
    );
    final result = build(option);
    expect(xLabelsOf(option), <String>['c0', 'c2', 'c4', 'c6', 'c8']);
    // 0,2,4,6,8,10 -> 6 boundary ticks.
    expect(result.ticks, 6 + 6);
  });

  test('interval -1 behaves like auto', () {
    // A narrow axis forces auto decimation to tell -1 apart from 0.
    Map<String, dynamic> optionWith(Object interval) => baseOption(
          xAxis: <String, dynamic>{
            'type': 'category',
            'data': <String>[for (var i = 0; i < 20; i++) 'c$i'],
            'axisLabel': <String, dynamic>{'interval': interval},
          },
        );
    final auto = xLabelsOf(optionWith('auto'), size: const Size(200, 200));
    final minusOne = xLabelsOf(optionWith(-1), size: const Size(200, 200));
    final zero = xLabelsOf(optionWith(0), size: const Size(200, 200));
    expect(minusOne, auto);
    expect(auto.length, lessThan(zero.length));
  });

  test('hideOverlap removes overlapping value labels', () {
    Map<String, dynamic> optionWith({required bool hideOverlap}) => baseOption(
          xAxis: <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b'],
          },
          yAxis: <String, dynamic>{
            'type': 'value',
            'min': 0,
            'max': 100,
            'splitNumber': 20,
            'axisLabel': <String, dynamic>{'hideOverlap': hideOverlap},
          },
          series: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'data': const <num>[50],
            },
          ],
        );
    final withFlag =
        build(optionWith(hideOverlap: true), size: const Size(200, 160));
    final without =
        build(optionWith(hideOverlap: false), size: const Size(200, 160));
    expect(withFlag.labels.length, lessThan(without.labels.length));
    expect(withFlag.labels.length, greaterThan(0));
  });

  test('showMinLabel / showMaxLabel false drop the boundary labels', () {
    final option = baseOption(
      xAxis: <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b'],
      },
      yAxis: <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
        'axisLabel': <String, dynamic>{
          'showMinLabel': false,
          'showMaxLabel': false,
        },
      },
    );
    final labels = build(option).labels.where((t) => t != 'a' && t != 'b');
    expect(labels, isNot(contains('0')));
    expect(labels, isNot(contains('100')));
    expect(labels, contains('20'));
  });

  test('value axis nice ticks / minInterval / maxInterval match ECharts', () {
    Map<String, dynamic> optionWith(Map<String, dynamic> yAxis) => baseOption(
          xAxis: <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b'],
          },
          yAxis: yAxis,
          series: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': const <num>[1, 2],
            },
          ],
        );

    List<String> yLabels(Map<String, dynamic> yAxis) => build(optionWith(yAxis))
        .labels
        .where((t) => t != 'a' && t != 'b')
        .toList();

    expect(
      yLabels(<String, dynamic>{'type': 'value', 'min': 3, 'max': 97}),
      <String>['3', '20', '40', '60', '80', '97'],
    );
    expect(
      yLabels(<String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
        'minInterval': 30,
      }),
      <String>['0', '30', '60', '90', '100'],
    );
    expect(
      yLabels(<String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
        'maxInterval': 15,
      }),
      <String>['0', '15', '30', '45', '60', '75', '90', '100'],
    );
    // splitNumber: 0 falls back to 5 per ECharts `ensureValidSplitNumber`.
    expect(
      yLabels(<String, dynamic>{
        'type': 'value',
        'min': 3,
        'max': 97,
        'splitNumber': 0,
      }),
      <String>['3', '20', '40', '60', '80', '97'],
    );
  });
}
