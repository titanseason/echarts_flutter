import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/echarts_flutter.dart'
    show ChartView, EChartsChart;
import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/interaction/legend_component.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/text/text_spec.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/widgets.dart'
    show Align, Alignment, Directionality, SizedBox, TextDirection;
import 'package:flutter_test/flutter_test.dart';

/// legend layout and build contract (SP4 Task 5).
///
/// **Invariants**
/// - With no legend / `show: false`, returns null and default output is unchanged;
/// - Each item = a 25×14 rounded icon + 5px gap + 12px text, colored from the series palette;
/// - Wraps automatically by `chartRect.width - padding * 2`, growing in height with the row count;
/// - Hidden items use `#CCCCCC` for both icon and text, but are still hittable (id `legend:{seriesIndex}`);
/// - The builder skips rendering and stack accumulation for hidden series, and axis ranges exclude them too;
/// - With a legend present, the grid top moves down by `top + height + 4`.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    Set<int> hiddenSeries = const <int>{},
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      grid: option['grid'],
      optionOverrides: option,
      interaction: ChartInteractionState(hiddenSeries: hiddenSeries),
    );
  }

  ChartScene buildChart(
    ChartBuilder builder, {
    Size size = const Size(400, 300),
  }) {
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return scene;
  }

  Map<String, dynamic> legendOption({
    Map<String, dynamic>? legend,
    List<Map<String, dynamic>>? series,
  }) {
    return <String, dynamic>{
      'legend': legend ?? <String, dynamic>{},
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': series ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'name': 'Alpha',
              'data': <num>[1, 2, 3],
            },
            <String, dynamic>{
              'type': 'line',
              'name': 'Beta',
              'data': <num>[3, 2, 1],
            },
          ],
    };
  }

  LegendLayout layoutFor(
    Map<String, dynamic> option, {
    Rect chartRect = const Rect.fromLTWH(0, 0, 400, 300),
    Set<int> hiddenSeries = const <int>{},
    int page = 0,
  }) {
    final layout = layoutLegend(
      model: ChartModel.parse(option),
      option: option,
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      chartRect: chartRect,
      hiddenSeries: hiddenSeries,
      page: page,
    );
    expect(layout, isNotNull);
    return layout!;
  }

  Map<String, dynamic> manySeriesOption({
    int count = 10,
    Map<String, dynamic>? legend,
    String orient = 'horizontal',
  }) {
    return legendOption(
      legend: <String, dynamic>{
        'type': 'scroll',
        'orient': orient,
        ...?legend,
      },
      series: <Map<String, dynamic>>[
        for (var i = 0; i < count; i++)
          <String, dynamic>{
            'type': 'line',
            'name': String.fromCharCode(65 + i),
            'data': <num>[i + 1, i + 2, i + 3],
          },
      ],
    );
  }

  Element? elementById(Element? root, String id) {
    if (root == null) return null;
    if (root.id == id) return root;
    for (final child in root.children) {
      final found = elementById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  List<String> topLevelIds(Element? root) => root == null
      ? const <String>[]
      : <String>[
          for (final child in root.children) child.id ?? '',
        ];

  List<String> idsIn(Element? root) {
    final ids = <String>[];
    void visit(Element node) {
      final id = node.id;
      if (id != null && id.isNotEmpty) ids.add(id);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return ids;
  }

  List<TextElement> textsIn(Element? root) {
    final texts = <TextElement>[];
    void visit(Element node) {
      if (node is TextElement) texts.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return texts;
  }

  List<PathElement> pathsIn(Element? root) {
    final paths = <PathElement>[];
    void visit(Element node) {
      if (node is PathElement) paths.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return paths;
  }

  group('layout', () {
    test('two series produce two centered items with palette colors', () {
      final option = legendOption();
      final layout = layoutFor(option);
      final measurer = TextMeasurer();
      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: measurer,
        hiddenSeries: const <int>{},
      )..update();

      expect(layout.items, hasLength(2));
      expect(
        layout.items.map((LegendItem item) => item.label),
        <String>['Alpha', 'Beta'],
      );
      expect(
        layout.items.map((LegendItem item) => item.seriesIndex),
        <int>[0, 1],
      );
      expect(layout.items[0].color, ThemeModel.light.colorPalette[0]);
      expect(layout.items[1].color, ThemeModel.light.colorPalette[1]);

      // A single row is centered as a whole inside the chartRect.
      final first = layout.items[0].hitRect;
      final second = layout.items[1].hitRect;
      expect(second.left, moreOrLessEquals(first.right + 8));
      expect(
        (first.left + second.right) / 2,
        moreOrLessEquals(200),
      );

      // Each item is one hittable group with a stable id; child primitives carry no id.
      expect(topLevelIds(group), <String>['legend:0', 'legend:1']);
      final item0 = elementById(group, 'legend:0')!;
      // 6.1 line legend = horizontal line + circle center + text.
      expect(item0.children, hasLength(3));
      expect(item0.children.every((Element child) => child.id == null), isTrue);

      final icon = item0.children[0] as PathElement;
      expect(icon.stroke!.color, ThemeModel.light.colorPalette[0]);
      final dot = item0.children[1] as PathElement;
      expect(dot.stroke!.color, ThemeModel.light.colorPalette[0]);
      expect(dot.fill!.color, ThemeModel.light.backgroundColor);

      final text = item0.children[2] as TextElement;
      expect(text.spec.text, 'Alpha');
      expect(text.offset, first.topLeft + const Offset(30, 0));
      expect(text.spec.style.fontSize, 12);
      expect(text.spec.style.color, ThemeModel.light.axisLabelColor);
    });

    test('legend.data selects series by name in data order', () {
      Map<String, dynamic> namedOption(List<String> data) => legendOption(
            legend: <String, dynamic>{'data': data},
            series: <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'line',
                'name': 'A',
                'data': <num>[1, 2, 3],
              },
              <String, dynamic>{
                'type': 'line',
                'name': 'B',
                'data': <num>[3, 2, 1],
              },
            ],
          );

      final onlyB = layoutFor(namedOption(<String>['B']));
      expect(onlyB.items, hasLength(1));
      expect(onlyB.items.single.label, 'B');
      expect(onlyB.items.single.seriesIndex, 1);

      final group = buildLegend(
        layout: onlyB,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      expect(topLevelIds(group), <String>['legend:1']);

      // Unlisted series are not shown; unmatched entries are skipped outright; order follows data.
      final reordered = layoutFor(namedOption(<String>['B', 'Missing', 'A']));
      expect(
        reordered.items.map((LegendItem item) => item.label),
        <String>['B', 'A'],
      );
      expect(
        reordered.items.map((LegendItem item) => item.seriesIndex),
        <int>[1, 0],
      );
    });

    test('empty legend.data draws nothing and has zero height', () {
      final option = legendOption(
        legend: <String, dynamic>{
          'data': <String>[],
        },
      );
      final layout = layoutFor(option);
      expect(layout.items, isEmpty);
      expect(layout.height, 0);

      final builder = builderFor(option);
      buildChart(builder);
      expect(builder.plotRect.top, 65);

      // With no series, likewise no space is taken.
      final noSeries = legendOption(series: <Map<String, dynamic>>[]);
      expect(layoutFor(noSeries).items, isEmpty);
      expect(layoutFor(noSeries).height, 0);
      final emptyBuilder = builderFor(noSeries);
      buildChart(emptyBuilder);
      expect(emptyBuilder.plotRect.top, 65);
    });

    test('DATASET-03: 4 pies deduplicated by data item name leave only 4 items', () {
      // Official dataset-default: 4 pies share one dataset, and each pie's data items
      // are all named after the same 4 products. ECharts' candidate set dedupes by name, keeping the first occurrence,
      // so there are only 4 items (not 16), colored in the first pie's palette order.
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['product', '2012', '2013', '2014', '2015'],
            <Object?>['Milk Tea', 86.5, 92.1, 85.7, 83.1],
            <Object?>['Matcha Latte', 41.1, 30.4, 65.1, 53.3],
            <Object?>['Cheese Cocoa', 24.1, 67.2, 79.5, 86.4],
            <Object?>['Walnut Brownie', 55.2, 67.1, 69.2, 72.4],
          ],
        },
        'series': <Object?>[
          <String, dynamic>{'type': 'pie'},
          <String, dynamic>{
            'type': 'pie',
            'encode': <String, dynamic>{
              'itemName': 'product',
              'value': '2013',
            },
          },
          <String, dynamic>{
            'type': 'pie',
            'encode': <String, dynamic>{
              'itemName': 'product',
              'value': '2014',
            },
          },
          <String, dynamic>{
            'type': 'pie',
            'encode': <String, dynamic>{
              'itemName': 'product',
              'value': '2015',
            },
          },
        ],
      };

      final layout = layoutFor(option);
      expect(
        layout.items.map((LegendItem item) => item.label),
        <String>['Milk Tea', 'Matcha Latte', 'Cheese Cocoa', 'Walnut Brownie'],
      );
      expect(
        layout.items.map((LegendItem item) => item.seriesIndex),
        <int>[0, 0, 0, 0],
      );
      expect(
        layout.items.map((LegendItem item) => item.dataIndex),
        <int>[0, 1, 2, 3],
      );
      expect(
        layout.items.map((LegendItem item) => item.color),
        ThemeModel.light.colorPalette.sublist(0, 4),
      );
    });

    test('DATASET-01: 3 bar series still generate 3 items by series name', () {
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['product', '2015', '2016', '2017'],
            <Object?>['Matcha Latte', 43.3, 85.8, 93.7],
            <Object?>['Milk Tea', 83.1, 73.4, 55.1],
            <Object?>['Cheese Cocoa', 86.4, 65.2, 82.5],
            <Object?>['Walnut Brownie', 72.4, 53.9, 39.1],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{'type': 'bar'},
          <String, dynamic>{'type': 'bar'},
          <String, dynamic>{'type': 'bar'},
        ],
      };

      final layout = layoutFor(option);
      expect(
        layout.items.map((LegendItem item) => item.label),
        <String>['2015', '2016', '2017'],
      );
      expect(
        layout.items.map((LegendItem item) => item.seriesIndex),
        <int>[0, 1, 2],
      );
      expect(
        layout.items.map((LegendItem item) => item.dataIndex),
        <int?>[null, null, null],
      );
    });

    test('unnamed series do not generate a series\$i fallback legend item', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Named',
            'data': <num>[3, 2, 1],
          },
        ],
      );

      final layout = layoutFor(option);
      expect(
        layout.items.map((LegendItem item) => item.label),
        <String>['Named'],
      );
      expect(
        layout.items.map((LegendItem item) => item.seriesIndex),
        <int>[1],
      );
    });

    test('the legend.data whitelist deduplicates itself by name', () {
      final option = legendOption(
        legend: <String, dynamic>{
          'data': <String>['B', 'B', 'A', 'A'],
        },
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'A',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'B',
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      expect(
        layout.items.map((LegendItem item) => item.label),
        <String>['B', 'A'],
      );
      expect(
        layout.items.map((LegendItem item) => item.seriesIndex),
        <int>[1, 0],
      );
    });

    test('legend may be given as a list; the first entry wins', () {
      final option = legendOption()
        ..['legend'] = <Object?>[
          <String, dynamic>{'show': true},
          <String, dynamic>{'show': false},
        ];
      expect(layoutFor(option).items, hasLength(2));

      final hidden = legendOption()
        ..['legend'] = <Object?>[
          <String, dynamic>{'show': false},
        ];
      expect(
        layoutLegend(
          model: ChartModel.parse(hidden),
          option: hidden,
          theme: ThemeModel.light,
          measurer: TextMeasurer(),
          chartRect: const Rect.fromLTWH(0, 0, 400, 300),
          hiddenSeries: const <int>{},
        ),
        isNull,
      );
    });

    test('item sizes, gap, padding and textStyle come from the option', () {
      final option = legendOption(
        legend: <String, dynamic>{
          'itemWidth': 40,
          'itemHeight': 20,
          'itemGap': 16,
          'padding': 12,
          'textStyle': <String, dynamic>{'color': '#112233', 'fontSize': 16},
        },
      );
      final layout = layoutFor(option);
      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();

      // Single row: 20 + 16 line height + 12*2 padding - 16 line gap = 44.
      expect(layout.config.itemWidth, 40);
      expect(layout.config.itemHeight, 20);
      expect(layout.config.itemGap, 16);
      expect(layout.config.padding, 12);
      expect(layout.config.fontSize, 16);
      expect(layout.height, 44);

      // Alpha = 5 * 16px; Beta = 4 * 16px; item width = icon 40 + 5 + text.
      final first = layout.items[0].hitRect;
      final second = layout.items[1].hitRect;
      expect(first, const Rect.fromLTWH(75, 253, 125, 20));
      expect(second.left, first.right + 16);
      expect(second.height, 20);
      expect((first.left + second.right) / 2, moreOrLessEquals(200));

      final item0 = elementById(group, 'legend:0')!;
      final icon = item0.children[0] as PathElement;
      expect(icon.stroke!.color, ThemeModel.light.colorPalette[0]);
      final text = item0.children[2] as TextElement;
      expect(text.offset, first.topLeft + const Offset(45, 0));
      expect(text.spec.style.fontSize, 16);
      expect(text.spec.style.color, const Color(0xFF112233));

      // The 6.1 legend no longer stretches the grid.
      final builder = builderFor(option);
      buildChart(builder);
      expect(builder.plotRect.top, 65);
    });

    test('invalid legend sizes fall back to the documented defaults', () {
      final layout = layoutFor(legendOption(
        legend: <String, dynamic>{
          'itemWidth': 0,
          'itemHeight': -1,
          'itemGap': -2,
          'padding': double.nan,
          'textStyle': <String, dynamic>{'fontSize': 0, 'color': 'not-a-color'},
        },
      ));

      expect(layout.config.itemWidth, kLegendItemWidth);
      expect(layout.config.itemHeight, kLegendItemHeight);
      expect(layout.config.itemGap, kLegendItemGap);
      expect(layout.config.padding, kLegendPadding);
      expect(layout.config.fontSize, kLegendFontSize);
      expect(layout.config.textColor, isNull);
      expect(layout.height, 24);
    });

    test('narrow charts wrap and the height follows the row count', () {
      final wide = layoutFor(legendOption());
      expect(wide.height, 24);

      final narrow = layoutFor(
        legendOption(),
        chartRect: const Rect.fromLTWH(0, 0, 60, 300),
      );
      expect(narrow.items, hasLength(2));
      expect(narrow.height, 46);
      expect(
        narrow.items[1].hitRect.top - narrow.items[0].hitRect.top,
        22,
      );
    });

    test('left / right alignment and top offset move the rows', () {
      final left = layoutFor(
        legendOption(legend: <String, dynamic>{'left': 'left', 'top': 10}),
      );
      expect(left.items[0].hitRect.left, 5);
      expect(left.items[0].hitRect.top, 15);

      final right = layoutFor(
        legendOption(legend: <String, dynamic>{'left': 'right'}),
      );
      expect(
        right.items.last.hitRect.right,
        moreOrLessEquals(400 - 5),
      );
    });

    test('top: bottom pins the legend block to the canvas bottom', () {
      final layout = layoutFor(
        legendOption(legend: <String, dynamic>{'top': 'bottom'}),
      );
      expect(layout.height, 24);
      // The block's bottom edge hugs the canvas bottom; items' content area keeps 5px padding.
      expect(layout.items.first.hitRect.bottom, moreOrLessEquals(300 - 5));
      expect(layout.items.first.hitRect.top, greaterThan(250));
    });

    test('top: middle / center centers the legend block vertically', () {
      for (final value in <String>['middle', 'center']) {
        final layout = layoutFor(
          legendOption(legend: <String, dynamic>{'top': value}),
        );
        expect(
          layout.items.first.hitRect.center.dy,
          moreOrLessEquals(150, epsilon: 0.001),
          reason: 'top: $value should center the legend',
        );
      }
    });

    test('numeric / percentage top and bottom keep their old anchors', () {
      final top = layoutFor(
        legendOption(legend: <String, dynamic>{'top': 10}),
      );
      expect(top.items.first.hitRect.top, 15);

      final bottom = layoutFor(
        legendOption(legend: <String, dynamic>{'bottom': 20}),
      );
      // Block height includes padding; the content area's bottom edge = canvas bottom - bottom - padding.
      expect(
        bottom.items.first.hitRect.bottom,
        moreOrLessEquals(300 - 20 - 5),
      );
    });
  });

  group('build', () {
    test('icon color follows the series resolved color, not palette only', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'Alpha',
            'color': '#00ff00',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Beta',
            'itemStyle': <String, dynamic>{'color': '#0000ff'},
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();

      expect(layout.items[0].color, const Color(0xFF00FF00));
      expect(layout.items[1].color, const Color(0xFF0000FF));
      expect(
        (elementById(group, 'legend:0')!.children[1] as PathElement)
            .stroke!
            .color,
        const Color(0xFF00FF00),
      );
    });

    test('icon color falls back to lineStyle.color for line series', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'Alpha',
            'lineStyle': <String, dynamic>{'color': '#ff8800'},
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Beta',
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();

      expect(layout.items[0].color, const Color(0xFFFF8800));
      expect(
        (elementById(group, 'legend:0')!.children[1] as PathElement)
            .stroke!
            .color,
        const Color(0xFFFF8800),
      );
      // Series without lineStyle still take colors from the palette.
      expect(layout.items[1].color, ThemeModel.light.colorPalette[1]);
    });

    test('line series prefers lineStyle.color over itemStyle.color', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'Alpha',
            'lineStyle': <String, dynamic>{'color': '#ff8800'},
            'itemStyle': <String, dynamic>{'color': '#112233'},
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Beta',
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();

      // A line's legend must match the actually drawn line color: lineStyle wins.
      expect(layout.items[0].color, const Color(0xFFFF8800));
      expect(
        (elementById(group, 'legend:0')!.children[1] as PathElement)
            .stroke!
            .color,
        const Color(0xFFFF8800),
      );
    });

    test('gradient itemStyle.color paints the legend icon with a shader', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'Gradient',
            'itemStyle': <String, dynamic>{
              'color': <String, dynamic>{
                'type': 'linear',
                'x': 0,
                'y': 0,
                'x2': 0,
                'y2': 1,
                'colorStops': <Map<String, dynamic>>[
                  <String, dynamic>{'offset': 0, 'color': '#14c8d4'},
                  <String, dynamic>{'offset': 1, 'color': '#43eec6'},
                ],
              },
            },
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'bar',
            'name': 'Plain',
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      // A gradient is an explicit color: the first item keeps the gradient and takes no slot; the second takes palette[0].
      expect(layout.items[0].fill, isNotNull);
      expect(layout.items[0].fill!.isGradient, isTrue);
      expect(layout.items[1].fill, isNull);
      expect(layout.items[1].color, ThemeModel.light.colorPalette.first);

      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      final icon =
          elementById(group, 'legend:0')!.children.first as PathElement;
      expect(icon.fill!.shader, isNotNull);
    });

    test('boxplot legend uses itemStyle.borderColor (visualDrawType stroke)',
        () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'boxplot',
            'name': 'Box',
            'itemStyle': <String, dynamic>{
              'color': '#ffffff',
              'borderColor': '#ff8800',
            },
            'data': <List<num>>[
              <num>[20, 40, 50, 60, 80],
            ],
          },
          <String, dynamic>{
            'type': 'boxplot',
            'name': 'Plain',
            'data': <List<num>>[
              <num>[10, 30, 40, 50, 70],
            ],
          },
        ],
      );
      final layout = layoutFor(option);
      // ECharts `LegendView` uses itemVisualStyle.stroke as the icon fill for boxplot;
      // itemStyle.color is the box fill and does not join the legend.
      expect(layout.items[0].color, const Color(0xFFFF8800));
      // Without borderColor the palette is still used (an explicit borderColor takes no slot, so the second item takes palette[0]).
      expect(layout.items[1].color, ThemeModel.light.colorPalette.first);
    });

    test('boxplot data-level borderColor does not affect the legend', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'boxplot',
            'name': 'Box',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': <num>[20, 40, 50, 60, 80],
                'itemStyle': <String, dynamic>{'borderColor': '#123456'},
              },
            ],
          },
        ],
      );
      final layout = layoutFor(option);
      // The ECharts legend only reads series-level `itemStyle.borderColor`; data-item stroke colors
      // only affect the box stroke, and the legend falls back to the palette.
      expect(layout.items.single.color, ThemeModel.light.colorPalette.first);
    });

    test('hidden items use #CCCCCC for both icon and label', () {
      final option = legendOption();
      final layout = layoutFor(option, hiddenSeries: <int>{1});
      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: <int>{1},
      )..update();

      final visible = elementById(group, 'legend:0')!;
      final hidden = elementById(group, 'legend:1')!;

      expect(
        (visible.children[1] as PathElement).stroke!.color,
        ThemeModel.light.colorPalette[0],
      );
      expect(
        (visible.children[2] as TextElement).spec.style.color,
        ThemeModel.light.axisLabelColor,
      );

      expect(
        (hidden.children[1] as PathElement).stroke!.color,
        const Color(0xFFCCCCCC),
      );
      final hiddenText = hidden.children[2] as TextElement;
      expect(hiddenText.spec.style.color, const Color(0xFFCCCCCC));
      expect(hiddenText.spec.text, 'Beta');
    });
  });

  group('builder', () {
    test('hidden series is excluded from extents and the series layer', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'A',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'B',
            'data': <num>[100, 200, 300],
          },
        ],
      );
      final model = ChartModel.parse(option);

      expect(model.yExtents.single, (min: 0, max: 300));
      expect(model.yExtentsExcluding(<int>{1}).single, (min: 0, max: 3));
      // Nonexistent indices do not affect the range (equivalent to excluding nothing).
      expect(model.yExtentsExcluding(<int>{99}).single, (min: 0, max: 300));
      expect(
          identical(model.yExtentsExcluding(<int>{}), model.yExtents), isTrue);

      final scene = buildChart(builderFor(option, hiddenSeries: <int>{1}));
      final seriesRoot = scene.layerRoot(ChartLayer.series)!;
      final hiddenIds = idsIn(seriesRoot);
      expect(hiddenIds, contains('series:0'));
      expect(hiddenIds, isNot(contains('series:1')));
      expect(
        hiddenIds.where((String id) => id.startsWith('series:1:')),
        isEmpty,
      );
      // With nothing excluded, both series are present.
      final fullScene = buildChart(builderFor(option));
      final fullIds = idsIn(fullScene.layerRoot(ChartLayer.series));
      expect(fullIds, containsAll(<String>['series:0', 'series:1']));
    });

    test('hidden series is excluded from the coordinate scale', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'A',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'B',
            'data': <num>[100, 200, 300],
          },
        ],
      );
      final builder = builderFor(option, hiddenSeries: <int>{1});
      buildChart(builder);

      expect(builder.cartesian!.yScale.max, 3);
    });

    test('hidden stacked series does not lift the visible baseline', () {
      final option = legendOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'stack': 'total',
            'data': <num>[5, 5, 5],
          },
          <String, dynamic>{
            'type': 'bar',
            'name': 'B',
            'stack': 'total',
            'data': <num>[2, 2, 2],
          },
        ],
      );
      final model = ChartModel.parse(option);
      expect(model.yExtents.single, (min: 0, max: 7));
      expect(model.yExtentsExcluding(<int>{0}).single, (min: 0, max: 2));

      final full = builderFor(option);
      final fullScene = buildChart(full);
      expect(full.cartesian!.yScale.max, 7);
      final fullBar = elementById(
        fullScene.layerRoot(ChartLayer.series),
        'series:1:item:0',
      )! as PathElement;
      expect(
        fullBar.path.getBounds().top,
        moreOrLessEquals(full.cartesian!.yToPixel(7), epsilon: 1e-3),
      );
      expect(
        fullBar.path.getBounds().bottom,
        moreOrLessEquals(full.cartesian!.yToPixel(5), epsilon: 1e-3),
      );

      final hidden = builderFor(option, hiddenSeries: <int>{0});
      final hiddenScene = buildChart(hidden);
      expect(hidden.cartesian!.yScale.max, 2);
      expect(
        elementById(
          hiddenScene.layerRoot(ChartLayer.series),
          'series:0:item:0',
        ),
        isNull,
      );
      final bar = elementById(
        hiddenScene.layerRoot(ChartLayer.series),
        'series:1:item:0',
      )! as PathElement;
      // After hiding A, B is drawn from the 0 baseline instead of stacking on A's accumulated value.
      expect(
        bar.path.getBounds().bottom,
        moreOrLessEquals(hidden.plotRect.bottom, epsilon: 1e-3),
      );
      expect(
        bar.path.getBounds().top,
        moreOrLessEquals(hidden.cartesian!.yToPixel(2), epsilon: 1e-3),
      );
    });

    test('legend no longer shifts plotRect.top (6.1 bottom layout)', () {
      final withoutLegend = legendOption()..remove('legend');
      final plain = builderFor(withoutLegend);
      buildChart(plain);
      expect(plain.plotRect.top, 65);

      final shown = builderFor(legendOption());
      final scene = buildChart(shown);
      expect(shown.plotRect.top, 65);

      final withTop = builderFor(
        legendOption(legend: <String, dynamic>{'top': 10}),
      );
      buildChart(withTop);
      expect(withTop.plotRect.top, 65);

      final hiddenLegend = builderFor(
        legendOption(legend: <String, dynamic>{'show': false}),
      );
      buildChart(hiddenLegend);
      expect(hiddenLegend.plotRect.top, 65);

      // The legend hangs under the foreground component group, not the overlay.
      final foreground =
          scene.layerRoot(ChartLayer.foreground)! as GroupElement;
      final components = foreground.children.first as GroupElement;
      expect(components.id, 'interaction-components');
      expect(topLevelIds(components), <String>['legend']);
      expect(components.children.single, isA<GroupElement>());
    });

    test('custom grid top is not expanded by the legend', () {
      final option = legendOption()..['grid'] = <String, dynamic>{'top': 30};
      final builder = builderFor(option);
      buildChart(builder);

      expect(builder.plotRect.top, 30);
    });

    test('selectedMode single without legend.data selects the first series',
        () {
      final option = legendOption(
        legend: <String, dynamic>{'selectedMode': 'single'},
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'Alpha',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Beta',
            'data': <num>[3, 2, 1],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Gamma',
            'data': <num>[2, 3, 1],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final selection = legendSingleSeriesSelection(model, option);
      expect(selection.single, isTrue);
      expect(selection.selectedSeries, 0);
      expect(selection.coveredSeries, <int>{0, 1, 2});

      final builder = builderFor(option);
      final scene = buildChart(builder);
      expect(builder.hiddenSeries, <int>{1, 2});
      expect(
        builder.legendLayout!.items.map((item) => item.selected).toList(),
        <bool>[true, false, false],
      );
      final strokes = pathsIn(scene.layerRoot(ChartLayer.series))
          .map((path) => path.stroke?.color)
          .whereType<Color>()
          .toSet();
      expect(strokes, contains(ThemeModel.light.colorPalette[0]));
      expect(strokes, isNot(contains(ThemeModel.light.colorPalette[1])));
    });

    test('single selection without data honors explicit legend.selected', () {
      final option = legendOption(
        legend: <String, dynamic>{
          'selectedMode': 'single',
          'selected': <String, dynamic>{
            'Alpha': false,
            'Beta': true,
          },
        },
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'Alpha',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Beta',
            'data': <num>[3, 2, 1],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Gamma',
            'data': <num>[2, 3, 1],
          },
        ],
      );
      final selection =
          legendSingleSeriesSelection(ChartModel.parse(option), option);
      expect(selection.selectedSeries, 1);
      final builder = builderFor(option);
      buildChart(builder);
      expect(builder.hiddenSeries, <int>{0, 2});
      expect(
        builder.legendLayout!.items.map((item) => item.selected).toList(),
        <bool>[false, true, false],
      );
    });

    testWidgets('single without legend.data switches on legend tap',
        (tester) async {
      final option = legendOption(
        legend: <String, dynamic>{'selectedMode': 'single'},
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'Alpha',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'Beta',
            'data': <num>[3, 2, 1],
          },
        ],
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 300,
              child: EChartsChart(option: option),
            ),
          ),
        ),
      );
      await tester.pump();

      final scene = tester.widget<ChartView>(find.byType(ChartView)).scene;
      final betaIcon = elementById(
        scene.layerRoot(ChartLayer.foreground),
        'legend:1',
      )!
          .children
          .first;
      await tester.tapAt(betaIcon.boundingRect.center);
      await tester.pump();

      final palette = ThemeModel.light.colorPalette;
      final strokes = pathsIn(scene.layerRoot(ChartLayer.series))
          .map((path) => path.stroke?.color)
          .whereType<Color>()
          .toSet();
      expect(strokes, contains(palette[1]));
      expect(strokes, isNot(contains(palette[0])));
    });
  });

  group('scroll', () {
    test('horizontal overflow splits 10 series at 400px into two pages', () {
      final option = manySeriesOption();
      final first = layoutFor(option);

      expect(first.config.isScroll, isTrue);
      expect(first.config.orient, 'horizontal');
      expect(first.pageCount, 2);
      expect(first.pages, hasLength(2));
      expect(first.pageIndex, 0);
      expect(first.pageText, '1/2');
      expect(first.showPageController, isTrue);
      expect(first.canGoPrev, isFalse);
      expect(first.canGoNext, isTrue);
      expect(
        first.pages[0].length + first.pages[1].length,
        10,
      );
      expect(first.items, hasLength(first.pages[0].length));
      expect(
        first.items.map((LegendItem item) => item.seriesIndex),
        first.pages[0],
      );
      // The control bar defaults to end: content starts at the left padding, arrows hug the right.
      expect(first.items.first.hitRect.left, kLegendPadding);
      expect(first.pagePrevRect, isNotNull);
      expect(first.pageNextRect, isNotNull);
      expect(first.pagePrevIconRect, isNotNull);
      expect(first.pageNextIconRect, isNotNull);
      expect(
        first.pagePrevIconRect!.left,
        lessThan(first.pageNextIconRect!.left),
      );
      expect(
        first.pageNextIconRect!.right,
        lessThanOrEqualTo(400 - kLegendPadding),
      );
      expect(first.pageTextRect, isNotNull);
      expect(
        first.pageTextRect!.left,
        greaterThan(first.pagePrevIconRect!.right),
      );
      // Drawing is still a horizontal aspect-fit 9×15; the hit area expands to 32×32.
      expect(first.pagePrevIconRect!.width, moreOrLessEquals(9));
      expect(first.pagePrevIconRect!.height, moreOrLessEquals(15));
      expect(first.pageNextIconRect!.width, moreOrLessEquals(9));
      expect(first.pagePrevRect!.width, moreOrLessEquals(32));
      expect(first.pagePrevRect!.height, moreOrLessEquals(32));
      expect(first.pagePrevRect!.center, first.pagePrevIconRect!.center);
      expect(first.pageNextRect!.center, first.pageNextIconRect!.center);
      expect(first.pageContentRect, isNotNull);
      expect(
        first.items.first.hitRect.left,
        moreOrLessEquals(first.pageContentRect!.left),
      );

      final second = layoutFor(option, page: 1);
      expect(second.pageIndex, 1);
      expect(second.pageText, '2/2');
      expect(second.canGoPrev, isTrue);
      expect(second.canGoNext, isFalse);
      expect(
        second.items.map((LegendItem item) => item.seriesIndex),
        second.pages[1],
      );
      expect(second.height, first.height);
      expect(first.items.first.hitRect.top, second.items.first.hitRect.top);
      // Page starts are stable: both pages' first items start at the content window's left edge.
      expect(second.items.first.hitRect.left, first.items.first.hitRect.left);
      // Out-of-range pages clamp to the last page.
      expect(layoutFor(option, page: 99).pageIndex, 1);
    });

    test('pageButtonPosition start puts the controller before the items', () {
      final option = manySeriesOption(
        legend: <String, dynamic>{'pageButtonPosition': 'start'},
      );
      final layout = layoutFor(option);
      expect(layout.showPageController, isTrue);
      expect(layout.pagePrevIconRect!.left, kLegendPadding);
      expect(
        layout.items.first.hitRect.left,
        greaterThan(layout.pageNextIconRect!.right),
      );
      expect(
          layout.pagePrevIconRect!.top,
          moreOrLessEquals(
            layout.items.first.hitRect.top + (14 - 15) / 2,
          ));
    });

    test('vertical overflow pages by height in a single column', () {
      final option = manySeriesOption(orient: 'vertical');
      final layout = layoutFor(
        option,
        chartRect: const Rect.fromLTWH(0, 0, 120, 100),
      );
      expect(layout.config.orient, 'vertical');
      expect(layout.pageCount, greaterThan(1));
      expect(layout.showPageController, isTrue);
      expect(layout.pageText, '1/${layout.pageCount}');
      expect(layout.items, hasLength(layout.pages[0].length));
      for (var i = 1; i < layout.items.length; i++) {
        expect(layout.items[i].hitRect.left, layout.items.first.hitRect.left);
        expect(
          layout.items[i].hitRect.top,
          greaterThan(layout.items[i - 1].hitRect.top),
        );
      }
      // The control bar defaults to end: below the last page's items.
      expect(
        layout.pageNextIconRect!.top,
        greaterThan(layout.items.last.hitRect.bottom),
      );
      expect(layout.height, lessThanOrEqualTo(100));
      // bottom:15 is already counted in the vertical window; the first row is not placed outside the canvas.
      expect(
        layout.items.first.hitRect.top,
        greaterThanOrEqualTo(kLegendPadding),
      );

      final last = layoutFor(
        option,
        chartRect: const Rect.fromLTWH(0, 0, 120, 100),
        page: layout.pageCount - 1,
      );
      expect(last.pageIndex, layout.pageCount - 1);
      expect(last.pageText, '${layout.pageCount}/${layout.pageCount}');
      expect(last.items, isNotEmpty);
    });

    test('build draws page arrows and a non-hittable page text', () {
      final option = manySeriesOption();
      final first = layoutFor(option);
      final group = buildLegend(
        layout: first,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();

      final prev = elementById(group, 'legend:pagePrev')! as PathElement;
      final next = elementById(group, 'legend:pageNext')! as PathElement;
      expect(prev.fill!.color, kLegendPageIconInactiveColor);
      expect(next.fill!.color, kLegendPageIconColor);
      expect(prev.path.getBounds().width, greaterThan(0));
      expect(next.path.getBounds().width, greaterThan(0));
      // Hit area 32×32; points outside the triangle still hit.
      expect(prev.hitRect, first.pagePrevRect);
      expect(
        prev.hitTest(first.pagePrevRect!.topLeft + const Offset(1, 1)),
        isTrue,
      );

      final pageText = textsIn(group)
          .firstWhere((TextElement text) => text.spec.text == '1/2');
      expect(pageText.spec.style.color, kLegendPageTextColor);
      expect(pageText.spec.style.fontSize, 12);
      expect(pageText.hitTestEnabled, isFalse);
      expect(
          pageText.boundingRect.center.dx,
          moreOrLessEquals(
            first.pageTextRect!.center.dx,
            epsilon: 0.01,
          ));

      // Only the current page's legend items are drawn: page 2 does not include page 1's items.
      final second = layoutFor(option, page: 1);
      final secondGroup = buildLegend(
        layout: second,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      expect(
        idsIn(secondGroup).where((String id) =>
            id.startsWith('legend:0') || id.startsWith('legend:1')),
        isEmpty,
      );
    });

    test('empty scroll legend reports 0/0 and draws no controller', () {
      final option = manySeriesOption(count: 0);
      final layout = layoutFor(option);
      expect(layout.pageCount, 0);
      expect(layout.pages, isEmpty);
      expect(layout.pageIndex, 0);
      expect(layout.pageText, '0/0');
      expect(layout.showPageController, isFalse);
      expect(layout.items, isEmpty);
      expect(layout.height, 0);
      expect(layout.pageContentRect, isNull);
    });

    test('a single item wider than the window still shows 1/1 controller', () {
      final option = legendOption(
        legend: <String, dynamic>{'type': 'scroll'},
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'L' * 80,
            'data': <num>[1, 2, 3],
          },
        ],
      );
      final layout = layoutFor(option);
      expect(layout.pageCount, 1);
      expect(layout.pageText, '1/1');
      expect(layout.showPageController, isTrue);
      expect(layout.canGoPrev, isFalse);
      expect(layout.canGoNext, isFalse);
      expect(layout.pagePrevRect, isNotNull);
      expect(layout.pageNextRect, isNotNull);
      expect(layout.pageContentRect, isNotNull);
      // Over-wide items start at the content window's left edge and are cut off by the clip window.
      expect(layout.items.single.hitRect.left, layout.pageContentRect!.left);
      expect(
        layout.items.single.hitRect.right,
        greaterThan(layout.pageContentRect!.right),
      );
      expect(
        layout.pageContentRect!.right,
        lessThan(layout.pagePrevIconRect!.left),
      );

      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      final item = elementById(group, 'legend:0')!;
      expect(item.parent, isA<GroupElement>());
      expect(item.parent!.clipRect, layout.pageContentRect);
    });

    test('three or more pages keep a stable content start', () {
      final option = manySeriesOption();
      final layouts = <LegendLayout>[
        for (var page = 0; page < 3; page++)
          layoutFor(
            option,
            chartRect: const Rect.fromLTWH(0, 0, 150, 300),
            page: page,
          ),
      ];
      expect(layouts.first.pageCount, greaterThanOrEqualTo(3));
      expect(layouts[0].pageText, '1/${layouts.first.pageCount}');
      expect(
        layouts[1].pageText,
        '2/${layouts.first.pageCount}',
      );
      final left = layouts.first.items.first.hitRect.left;
      final top = layouts.first.items.first.hitRect.top;
      for (final layout in layouts) {
        expect(layout.showPageController, isTrue);
        expect(layout.items, isNotEmpty);
        expect(layout.items.first.hitRect.left, moreOrLessEquals(left));
        expect(layout.items.first.hitRect.top, moreOrLessEquals(top));
      }
      final last = layoutFor(
        option,
        chartRect: const Rect.fromLTWH(0, 0, 150, 300),
        page: layouts.first.pageCount - 1,
      );
      expect(last.pageText, '${last.pageCount}/${last.pageCount}');
    });

    test('horizontal controller width uses the 9px arrow slot', () {
      final layout = layoutFor(manySeriesOption());
      final textSize = TextMeasurer().measure(TextSpec(
        text: layout.pageText,
        style: ThemeModel.light.textStyle.copyWith(
          fontSize: layout.config.pageTextFontSize,
          color: layout.config.pageTextColor,
        ),
      ));
      final expectedWidth =
          9.0 * 2 + kLegendPageButtonItemGap * 2 + textSize.width;
      expect(
        layout.pageNextIconRect!.right - layout.pagePrevIconRect!.left,
        moreOrLessEquals(expectedWidth),
      );
      expect(
        layout.pageNextIconRect!.right,
        moreOrLessEquals(400 - kLegendPadding),
      );
    });

    test('vertical arrows point up / down, horizontal arrows left / right', () {
      final vertical = layoutFor(
        manySeriesOption(orient: 'vertical'),
        chartRect: const Rect.fromLTWH(0, 0, 120, 100),
      );
      final verticalGroup = buildLegend(
        layout: vertical,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      final up = elementById(verticalGroup, 'legend:pagePrev')! as PathElement;
      final down =
          elementById(verticalGroup, 'legend:pageNext')! as PathElement;
      final upRect = vertical.pagePrevIconRect!;
      final downRect = vertical.pageNextIconRect!;
      expect(upRect.width, 15);
      expect(upRect.height, 15);
      expect(vertical.pagePrevRect!.width, kLegendPageHitSize);
      expect(vertical.pagePrevRect!.center, upRect.center);
      expect(
        up.path.contains(Offset(upRect.left + 0.5, upRect.top + 0.5)),
        isFalse,
      );
      expect(
        up.path.contains(Offset(upRect.center.dx, upRect.top + 0.5)),
        isTrue,
      );
      expect(
        down.path.contains(Offset(downRect.left + 0.5, downRect.top + 0.5)),
        isTrue,
      );
      expect(
        down.path.contains(Offset(downRect.center.dx, downRect.bottom - 0.5)),
        isTrue,
      );

      final horizontal = layoutFor(manySeriesOption());
      final horizontalGroup = buildLegend(
        layout: horizontal,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      final leftArrow =
          elementById(horizontalGroup, 'legend:pagePrev')! as PathElement;
      final rightArrow =
          elementById(horizontalGroup, 'legend:pageNext')! as PathElement;
      final leftRect = horizontal.pagePrevIconRect!;
      final rightRect = horizontal.pageNextIconRect!;
      expect(
        leftArrow.path.contains(
          Offset(leftRect.left + 0.5, leftRect.top + 0.5),
        ),
        isFalse,
      );
      expect(
        leftArrow.path.contains(
          Offset(leftRect.left + 0.5, leftRect.center.dy),
        ),
        isTrue,
      );
      expect(
        rightArrow.path.contains(
          Offset(rightRect.right - 0.5, rightRect.top + 0.5),
        ),
        isFalse,
      );
      expect(
        rightArrow.path.contains(
          Offset(rightRect.right - 0.5, rightRect.center.dy),
        ),
        isTrue,
      );
    });

    test(
        'last page disables the next arrow; custom colors and text style apply',
        () {
      final option = manySeriesOption(
        legend: <String, dynamic>{
          'pageIconColor': '#112233',
          'pageIconInactiveColor': '#445566',
          'pageTextStyle': <String, dynamic>{
            'color': '#778899',
            'fontSize': 16,
          },
        },
      );
      final last = layoutFor(option, page: 1);
      final group = buildLegend(
        layout: last,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();

      expect(
        (elementById(group, 'legend:pagePrev')! as PathElement).fill!.color,
        const Color(0xFF112233),
      );
      expect(
        (elementById(group, 'legend:pageNext')! as PathElement).fill!.color,
        const Color(0xFF445566),
      );
      final pageText = textsIn(group)
          .firstWhere((TextElement text) => text.spec.text == '2/2');
      expect(pageText.spec.style.color, const Color(0xFF778899));
      expect(pageText.spec.style.fontSize, 16);
    });

    test('invalid scroll values fall back item by item', () {
      final layout = layoutFor(manySeriesOption(
        legend: <String, dynamic>{
          'type': 'not-scroll',
          'pageButtonPosition': 'middle',
          'pageIconSize': 0,
          'pageIconColor': 'not-a-color',
          'pageIconInactiveColor': 'not-a-color',
          'pageTextStyle': <String, dynamic>{
            'color': 'not-a-color',
            'fontSize': 0,
          },
        },
      ));
      expect(layout.config.type, 'plain');
      expect(layout.config.pageButtonPosition, 'end');
      expect(layout.config.pageIconSize, kLegendPageIconSize);
      expect(layout.config.pageIconColor, kLegendPageIconColor);
      expect(
        layout.config.pageIconInactiveColor,
        kLegendPageIconInactiveColor,
      );
      expect(layout.config.pageTextColor, kLegendPageTextColor);
      expect(layout.config.pageTextFontSize, kLegendPageTextFontSize);
      expect(layout.showPageController, isFalse);
      expect(layout.pagePrevRect, isNull);
      expect(layout.pageNextRect, isNull);
    });

    test('plain legend keeps the SP4 layout and draws no page chrome', () {
      final layout = layoutFor(legendOption());
      expect(layout.config.type, 'plain');
      expect(layout.pageCount, 1);
      expect(layout.pages, isEmpty);
      expect(layout.pageText, isEmpty);
      expect(layout.pagePrevRect, isNull);
      expect(layout.pageNextRect, isNull);
      expect(layout.showPageController, isFalse);

      final group = buildLegend(
        layout: layout,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        hiddenSeries: const <int>{},
      )..update();
      expect(topLevelIds(group), <String>['legend:0', 'legend:1']);
      expect(idsIn(group), isNot(contains('legend:pagePrev')));
      expect(idsIn(group), isNot(contains('legend:pageNext')));
    });

    test('scroll legend without overflow shows all items and no controller',
        () {
      final option = manySeriesOption(count: 2);
      final layout = layoutFor(option);
      expect(layout.pageCount, 1);
      expect(layout.pages, <List<int>>[
        <int>[0, 1],
      ]);
      expect(layout.items, hasLength(2));
      expect(layout.showPageController, isFalse);
      expect(layout.pagePrevRect, isNull);
      expect(layout.pageNextRect, isNull);
    });

    test('hidden series changes clamp an out-of-range page defensively', () {
      final option = manySeriesOption();
      final layout = layoutFor(
        option,
        hiddenSeries: <int>{0, 1, 2, 3, 4},
        page: 99,
      );
      // Hidden items still occupy legend items (ECharts), page count unchanged; out-of-range pages still clamp to the last page.
      expect(layout.pageIndex, layout.pageCount - 1);
      expect(layout.pageIndex, greaterThanOrEqualTo(0));
      expect(layout.items, isNotEmpty);

      final builder = builderFor(option, hiddenSeries: <int>{0, 1, 2, 3, 4});
      buildChart(builder);
      expect(builder.legendLayout!.pageCount, layout.pageCount);
      expect(builder.legendLayout!.pageIndex, 0);
    });
  });

  group('shared palette', () {
    final palette = ThemeModel.light.colorPalette;

    List<PathElement> lineStrokesIn(Element? root) => pathsIn(root)
        .where((path) => path.stroke != null && path.fill == null)
        .toList();

    test('lineStyle.color keeps the next line and legend on palette[1]', () {
      // ECharts probe: a line's palette decision uses itemStyle.fill; lineStyle.color
      // only changes the stroke, so it does not count as an explicit color.
      final option = legendOption(
        legend: <String, dynamic>{},
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'A',
            'showSymbol': false,
            'lineStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'B',
            'showSymbol': false,
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      expect(layout.items[0].color, const Color(0xFFFF0000));
      expect(layout.items[1].color, palette[1]);

      final scene = buildChart(builderFor(option));
      final seriesRoot = scene.layerRoot(ChartLayer.series);
      final second = elementById(seriesRoot, 'series-root:1')!;
      final stroke = lineStrokesIn(second).single;
      expect(stroke.stroke!.color, palette[1]);
    });

    test('same series name shares one palette color', () {
      final option = legendOption(
        legend: <String, dynamic>{},
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'D',
            'showSymbol': false,
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'D',
            'showSymbol': false,
            'data': <num>[3, 2, 1],
          },
        ],
      );
      final layout = layoutFor(option);
      expect(layout.items, hasLength(1));
      expect(layout.items.single.color, palette[0]);

      final scene = buildChart(builderFor(option));
      final seriesRoot = scene.layerRoot(ChartLayer.series);
      for (var i = 0; i < 2; i++) {
        final root = elementById(seriesRoot, 'series-root:$i')!;
        expect(lineStrokesIn(root).single.stroke!.color, palette[0]);
      }
    });

    test('pie data items share one scope between legend and drawing', () {
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'label': <String, dynamic>{'show': false},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'Shared', 'value': 1},
              <String, dynamic>{'name': 'A', 'value': 1},
            ],
          },
          <String, dynamic>{
            'type': 'pie',
            'label': <String, dynamic>{'show': false},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'Shared', 'value': 1},
              <String, dynamic>{'name': 'B', 'value': 1},
            ],
          },
        ],
      };
      final layout = layoutFor(option);
      // The candidate set dedupes by name: "Shared" / A / B.
      expect(
        layout.items.map((item) => item.label),
        <String>['Shared', 'A', 'B'],
      );
      expect(layout.items[0].color, palette[0]);
      expect(layout.items[1].color, palette[1]);
      // The second pie's "Shared" reuses palette[0]; B takes the next slot, palette[2].
      expect(layout.items[2].color, palette[2]);
    });

    test('radar colorBy series color matches legend after an explicit series',
        () {
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'max': 100},
            <String, dynamic>{'max': 100},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'name': 'explicit',
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'A',
                'value': <num>[10, 20],
              },
            ],
          },
          <String, dynamic>{
            'type': 'radar',
            'name': 'series-color',
            'colorBy': 'series',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'C',
                'value': <num>[30, 40],
              },
            ],
          },
        ],
      };
      final layout = layoutFor(option);
      final byLabel = <String, Color>{
        for (final item in layout.items) item.label: item.color,
      };
      // Explicit-color series take no slot; colorBy:'series' radar takes its color from palette[0],
      // and all data items of the same series share one color.
      expect(byLabel['A'], const Color(0xFFFF0000));
      expect(byLabel['C'], palette[0]);

      final scene = buildChart(builderFor(option));
      final seriesRoot = scene.layerRoot(ChartLayer.series);
      final radarRoot = elementById(seriesRoot, 'series-root:1')!;
      final strokes = pathsIn(radarRoot)
          .where((path) => path.stroke != null && path.path.getBounds().height > 20)
          .toList();
      expect(strokes, isNotEmpty);
      expect(strokes.first.stroke!.color, palette[0]);
    });

    test('gauge colorBy series color matches legend after an explicit series',
        () {
      final option = <String, dynamic>{
        'legend': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'gauge',
            'name': 'explicit',
            'itemStyle': <String, dynamic>{'color': '#ff0000'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 10},
            ],
          },
          <String, dynamic>{
            'type': 'gauge',
            'name': 'series-color',
            'colorBy': 'series',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 20},
              <String, dynamic>{'value': 40},
            ],
          },
        ],
      };
      final layout = layoutFor(option);
      final byLabel = <String, Color>{
        for (final item in layout.items) item.label: item.color,
      };
      expect(byLabel['explicit'], const Color(0xFFFF0000));
      expect(byLabel['series-color'], palette[0]);

      final scene = buildChart(builderFor(option));
      final seriesRoot = scene.layerRoot(ChartLayer.series);
      final gaugeRoot = elementById(seriesRoot, 'series-root:1')!;
      final fills = pathsIn(gaugeRoot)
          .where((path) => path.fill != null)
          .toList();
      // Arc band + two pointers; the pointers share colorBy:'series' palette colors.
      expect(fills.length, greaterThanOrEqualTo(3));
      for (final pointer in fills.skip(1)) {
        expect(pointer.fill!.color, palette[0]);
      }
    });
  });
}
