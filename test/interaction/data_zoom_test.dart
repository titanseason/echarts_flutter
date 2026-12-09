import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/coord/category_scale.dart';
import 'package:echarts_flutter/src/interaction/data_zoom_inside.dart';
import 'package:echarts_flutter/src/interaction/data_zoom_model.dart';
import 'package:echarts_flutter/src/interaction/data_zoom_slider.dart';
import 'package:echarts_flutter/src/interaction/data_zoom_target.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// dataZoom range model, slider geometry, and drag math contract (SP4 Task 6).
///
/// **Invariants**
/// - category x: take the index range by percentage (`count - 1` as denominator, closed interval), filtering
///   `xAxis.data` and each cartesian series' data; keep at least 1 point;
/// - value / time / log x: only overwrite the x axis min/max; data is not clipped;
/// - Illegal ranges (`start >= end`, non-finite values) assert in debug and fall back to full range in release;
/// - The slider is as wide as the plotRect, 30 high, bottom 10; window / handle ids are stable;
/// - With a slider, the grid bottom yields `height + bottom + 4`; inside-only does not yield;
/// - After dragging, handles do not cross (minimum window 1%); translating the whole window keeps its width and clamps to 0..100.
void main() {
  const Size defaultSize = Size(400, 300);
  const Rect defaultChartRect = Rect.fromLTWH(0, 0, 400, 300);
  // Default grid: left 48 / right 16 / top 20 / bottom 32.
  const Rect defaultPlotRect = Rect.fromLTWH(48, 20, 336, 248);

  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      grid: option['grid'],
      optionOverrides: option,
      interaction: interaction,
    );
  }

  ChartScene buildChart(
    ChartBuilder builder, {
    Size size = defaultSize,
  }) {
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return scene;
  }

  Map<String, dynamic> categoryOption({
    List<Object?>? categories = const <String>['a', 'b', 'c', 'd', 'e'],
    List<Map<String, dynamic>>? series,
    Object? dataZoom,
  }) {
    return <String, dynamic>{
      if (categories != null)
        'xAxis': <String, dynamic>{'type': 'category', 'data': categories},
      if (categories == null) 'xAxis': <String, dynamic>{'type': 'category'},
      'yAxis': <String, dynamic>{'type': 'value'},
      if (dataZoom != null) 'dataZoom': dataZoom,
      'series': series ??
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'name': 'A',
              'data': <num>[10, 20, 30, 40, 50],
            },
          ],
    };
  }

  Map<String, dynamic> valueOption() => <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[10, 1],
              <num>[20, 2],
              <num>[30, 3],
            ],
          },
        ],
      };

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

  GroupElement componentsOf(ChartScene scene) {
    final foreground = scene.layerRoot(ChartLayer.foreground)! as GroupElement;
    return foreground.children.first as GroupElement;
  }

  group('ChartInteractionState', () {
    test('defaults and copyWith preserve untouched fields', () {
      const state = ChartInteractionState();
      expect(state.hiddenSeries, isEmpty);
      expect(state.legendPage, 0);
      expect(state.zoomStart, 0);
      expect(state.zoomEnd, 100);
      expect(state.zoomYStart, 0);
      expect(state.zoomYEnd, 100);
      expect(state.visualMin, isNull);
      expect(state.visualMax, isNull);

      final zoomed = state.copyWith(
        hiddenSeries: <int>{1},
        legendPage: 2,
        zoomStart: 25,
        zoomEnd: 75,
        zoomYStart: 10,
        zoomYEnd: 30,
      );
      expect(zoomed.hiddenSeries, <int>{1});
      expect(zoomed.legendPage, 2);
      expect(zoomed.zoomStart, 25);
      expect(zoomed.zoomEnd, 75);
      expect(zoomed.zoomYStart, 10);
      expect(zoomed.zoomYEnd, 30);
      expect(zoomed.visualMin, isNull);
      // copyWith keeps the original value when legendPage is not passed.
      expect(zoomed.copyWith(zoomStart: 10).legendPage, 2);
      // Not passing y fields likewise keeps the original values.
      expect(zoomed.copyWith(zoomStart: 10).zoomYStart, 10);
      expect(zoomed.toString(), contains('zoomYStart: 10'));

      final visual = zoomed.copyWith(visualMin: 2, visualMax: 8);
      expect(visual.visualMin, 2);
      expect(visual.visualMax, 8);
      expect(visual.zoomStart, 25);
      // An explicit null clears the domain instead of being read as "keep the original value".
      expect(visual.copyWith(visualMin: null).visualMin, isNull);

      // equality / hashCode cover the y window fields.
      expect(
        state.copyWith(zoomYStart: 10, zoomYEnd: 30),
        zoomed.copyWith(
          hiddenSeries: const <int>{},
          legendPage: 0,
          zoomStart: 0,
          zoomEnd: 100,
        ),
      );
      expect(
        state.copyWith(zoomYStart: 10).hashCode,
        isNot(state.hashCode),
      );
    });
  });

  group('dataZoom x target detection', () {
    test('empty / y-only / explicit axis-0 entries are not rejected', () {
      Map<String, dynamic> multiXOption(Object? dataZoom) => <String, dynamic>{
            'xAxis': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'category',
                'data': <String>['a', 'b'],
              },
              <String, dynamic>{
                'type': 'category',
                'data': <String>['A', 'B'],
              },
            ],
            'yAxis': <String, dynamic>{'type': 'value'},
            if (dataZoom != null) 'dataZoom': dataZoom,
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'line',
                'data': <num>[1, 2]
              },
              <String, dynamic>{
                'type': 'line',
                'xAxisIndex': 1,
                'data': <num>[3, 4],
              },
            ],
          };

      for (final dataZoom in <Object?>[
        <Object?>[],
        <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside', 'yAxisIndex': 0},
        ],
        <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside', 'xAxisIndex': 0},
        ],
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'slider',
            'xAxisIndex': <int>[0]
          },
        ],
        <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside', 'orient': 'vertical'},
        ],
      ]) {
        final builder = builderFor(multiXOption(dataZoom));
        builder.buildInto(ChartScene(), defaultSize);
      }
    });

    test('non-zero / implicit-all x targets are rejected on multi-x', () {
      Map<String, dynamic> option(Object? dataZoom) => <String, dynamic>{
            'xAxis': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'category',
                'data': <String>['a', 'b']
              },
              <String, dynamic>{
                'type': 'category',
                'data': <String>['A', 'B']
              },
            ],
            'yAxis': <String, dynamic>{'type': 'value'},
            'dataZoom': dataZoom,
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'line',
                'data': <num>[1, 2]
              },
            ],
          };

      for (final dataZoom in <Object?>[
        <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside', 'xAxisIndex': 1},
        ],
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'inside',
            'xAxisIndex': <int>[0, 1],
          },
        ],
        <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside'},
        ],
      ]) {
        final builder = builderFor(option(dataZoom));
        expect(
          () => builder.buildInto(ChartScene(), defaultSize),
          throwsA(isA<UnsupportedError>()),
        );
      }
    });

    test('y-only / empty dataZoom do not draw a horizontal slider', () {
      expect(
        parseDataZoomSlider(<String, dynamic>{
          'dataZoom': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'slider', 'yAxisIndex': 0},
          ],
        }),
        isNull,
      );
      expect(
        parseDataZoomSlider(<String, dynamic>{
          'dataZoom': <Object?>[],
        }),
        isNull,
      );
      expect(
        parseDataZoomSlider(<String, dynamic>{
          'dataZoom': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'slider', 'xAxisIndex': 0},
          ],
        }),
        isNotNull,
      );
    });

    test('target helper distinguishes y-only and x0', () {
      expect(
        dataZoomTargetsX0(<String, dynamic>{'yAxisIndex': 0}),
        isFalse,
      );
      expect(
        dataZoomTargetsX0(<String, dynamic>{'xAxisIndex': 0}),
        isTrue,
      );
      expect(
        dataZoomTargetsX0(<String, dynamic>{
          'xAxisIndex': <int>[1]
        }),
        isFalse,
      );
      expect(dataZoomTargetsX0(<String, dynamic>{}), isTrue);
    });

    test('target helper detects explicit y0 only', () {
      expect(
        dataZoomTargetsY0(<String, dynamic>{'yAxisIndex': 0}),
        isTrue,
      );
      expect(
        dataZoomTargetsY0(<String, dynamic>{
          'yAxisIndex': <int>[1, 0]
        }),
        isTrue,
      );
      expect(
        dataZoomTargetsY0(<String, dynamic>{
          'yAxisIndex': <int>[1]
        }),
        isFalse,
      );
      expect(
        dataZoomTargetsY0(<String, dynamic>{'yAxisIndex': <Object?>[]}),
        isFalse,
      );
      // The default horizontal rule binds x; axis-less entries must not be mistaken for y targets.
      expect(dataZoomTargetsY0(<String, dynamic>{}), isFalse);
      expect(
        dataZoomTargetsY0(<String, dynamic>{'xAxisIndex': 0}),
        isFalse,
      );
    });

    test('orient vertical binds y0 only when no axis index is supplied', () {
      const vertical = <String, dynamic>{'orient': 'vertical'};
      expect(dataZoomTargetsX0(vertical), isFalse);
      expect(dataZoomTargetsY0(vertical), isTrue);
      expect(
        dataZoomTargetsY0(<String, dynamic>{
          'orient': 'horizontal',
        }),
        isFalse,
      );
      // After xAxisIndex is written, ECharts no longer auto-fills y by orient.
      expect(
        dataZoomTargetsY0(<String, dynamic>{
          'orient': 'vertical',
          'xAxisIndex': 0,
        }),
        isFalse,
      );
    });
  });

  group('zoomedChartModel · category', () {
    test('50%..100% keeps the last three of five categories', () {
      final model = ChartModel.parse(categoryOption());
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.xAxes.single.data, <String>['c', 'd', 'e']);
      expect(zoomed.series.single.data, <num>[30, 40, 50]);
      // Axis ranges are recomputed from the filtered data (value axes force-include 0).
      expect(zoomed.yExtents.single, (min: 0, max: 50));
      // The original model is not modified.
      expect(model.xAxes.single.data, hasLength(5));
      expect(model.series.single.data, hasLength(5));
    });

    test('all bound cartesian series are filtered, order and indices kept', () {
      final option = categoryOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'A',
            'data': <num>[10, 20, 30, 40, 50],
          },
          <String, dynamic>{
            'type': 'bar',
            'name': 'B',
            'data': <num>[1, 2, 3, 4, 5],
          },
          // Non-cartesian series are kept as-is (the same instance).
          <String, dynamic>{
            'type': 'pie',
            'name': 'P',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 1},
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 0, end: 50);

      expect(zoomed.series, hasLength(3));
      expect(zoomed.series[0].name, 'A');
      expect(zoomed.series[1].name, 'B');
      expect(zoomed.series[0].data, <num>[10, 20, 30]);
      expect(zoomed.series[1].data, <num>[1, 2, 3]);
      expect(identical(zoomed.series[2], model.series[2]), isTrue);
      expect(zoomed.xAxes.single.data, <String>['a', 'b', 'c']);
      // The y-axis range is recomputed from the visible range: A / B only reach 30 / 3.
      expect(zoomed.yExtents.single, (min: 0, max: 30));
    });

    test('category count falls back to series data without axis data', () {
      final option = categoryOption(
        categories: null,
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2, 3, 4, 5],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.xAxes.single.data, isNull);
      expect(zoomed.series.single.data, <num>[3, 4, 5]);
    });

    test('a tiny range still keeps at least one category', () {
      final model = ChartModel.parse(categoryOption());
      final zoomed = zoomedChartModel(model, start: 50, end: 50.5);

      expect(zoomed.xAxes.single.data, <String>['c']);
      expect(zoomed.series.single.data, <num>[30]);
    });

    test('filters axis data independently when series are longer', () {
      final option = categoryOption(
        categories: const <String>['a', 'b'],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2, 3, 4, 5],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      // Categories must not be clipped to an empty list, nor produce NaN.
      expect(zoomed.xAxes.single.data, isNotEmpty);
      expect(zoomed.xAxes.single.data, <String>['b']);
      expect(zoomed.series.single.data, <num>[3, 4, 5]);
    });

    test('full ranges are no-ops; invalid ranges assert in debug', () {
      final model = ChartModel.parse(categoryOption());
      expect(
        identical(zoomedChartModel(model, start: 0, end: 100), model),
        isTrue,
      );
      expect(
        identical(zoomedChartModel(model, start: -10, end: 120), model),
        isTrue,
      );
      // Illegal ranges must assert in debug (only release silently falls back to full range).
      expect(
        () => zoomedChartModel(model, start: 70, end: 30),
        throwsAssertionError,
      );
      expect(
        () => zoomedChartModel(model, start: 50, end: 50),
        throwsAssertionError,
      );
      expect(
        () => zoomedChartModel(model, start: double.nan, end: 100),
        throwsAssertionError,
      );
      expect(
        () => zoomedChartModel(model, start: 25, end: double.infinity),
        throwsAssertionError,
      );
    });

    test('heatmap explicit x cells are filtered and rebased', () {
      final option = categoryOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <Object?>[
              <num>[0, 0, 1],
              <num>[1, 0, 2],
              <String, dynamic>{
                'name': 'c',
                'value': <num>[2, 0, 3],
              },
              <num>[3, 0, 4],
              <num>[4, 0, 5],
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.xAxes.single.data, <String>['c', 'd', 'e']);
      final data = zoomed.series.single.data;
      expect(data, hasLength(3));
      expect((data[0] as Map)['value'], <num>[0, 0, 3]);
      expect(data[1], <num>[1, 0, 4]);
      expect(data[2], <num>[2, 0, 5]);

      // Map form keeps the name + value structure, with x inside value remapped in sync.
      final mapped = data[0] as Map<String, dynamic>;
      expect(mapped['name'], 'c');
      expect(mapped['value'], <num>[0, 0, 3]);

      // No leftover x points at hidden categories (all < the 3 visible categories).
      for (final item in data) {
        final value = item is Map ? item['value'] as List : item as List;
        expect((value.first as num) < 3, isTrue);
      }
    });

    test('5x5 heatmap uses x categories, not the 25 cell count', () {
      final cells = <Object?>[
        for (var y = 0; y < 5; y++)
          for (var x = 0; x < 5; x++) <num>[x, y, x + y],
      ];
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd', 'e'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['r0', 'r1', 'r2', 'r3', 'r4'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'heatmap', 'data': cells},
        ],
      };
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.xAxes.single.data, <String>['c', 'd', 'e']);
      final data = zoomed.series.single.data;
      // 5 y × 3 visible x = 15 cells, not the 0 cells computed from 25 data items.
      expect(data, hasLength(15));

      var x0 = 0;
      var x1 = 0;
      var x2 = 0;
      for (final item in data) {
        final cell = item as List;
        final x = cell[0] as num;
        expect(x, inInclusiveRange(0, 2));
        expect(cell, hasLength(3));
        if (x == 0) x0++;
        if (x == 1) x1++;
        if (x == 2) x2++;
      }
      expect(<int>[x0, x1, x2], <int>[5, 5, 5]);

      final rendered = <String>{
        for (final item in data) (item as List).join(','),
      };
      // Raw [2, 0, 2] -> [0, 0, 2]; raw [4, 4, 8] -> [2, 4, 8].
      expect(rendered, contains('0,0,2'));
      expect(rendered, contains('2,4,8'));
      expect(rendered, contains('1,3,6'));
    });

    test('explicit x pairs are filtered by x order, not array position', () {
      final option = categoryOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            // Data order differs from x order: slicing by array position would keep the wrong points.
            'data': <List<num>>[
              <num>[4, 5],
              <num>[0, 1],
              <num>[2, 3],
              <num>[3, 4],
              <num>[1, 2],
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.series.single.data, <List<num>>[
        <num>[2, 5],
        <num>[0, 3],
        <num>[1, 4],
      ]);
    });

    test('candlestick OHLC lists keep positional slicing', () {
      final option = categoryOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'candlestick',
            'data': <List<num>>[
              <num>[10, 20, 5, 25],
              <num>[11, 21, 6, 26],
              <num>[12, 22, 7, 27],
              <num>[13, 23, 8, 28],
              <num>[14, 24, 9, 29],
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      // The first component is open, not x: it cannot be filtered by x or remapped.
      expect(zoomed.series.single.data, <List<num>>[
        <num>[12, 22, 7, 27],
        <num>[13, 23, 8, 28],
        <num>[14, 24, 9, 29],
      ]);
    });

    test('boxplot five-number lists keep positional slicing', () {
      final option = categoryOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'boxplot',
            'data': <List<num>>[
              <num>[655, 850, 940, 980, 1070],
              <num>[760, 800, 845, 885, 960],
              <num>[780, 840, 855, 880, 940],
              <num>[720, 767.5, 815, 865, 920],
              <num>[740, 807.5, 810, 870, 950],
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      // The first component is low, not x: slice by position; 655 must not be used as a category index for filtering.
      expect(zoomed.series.single.data, <List<num>>[
        <num>[780, 840, 855, 880, 940],
        <num>[720, 767.5, 815, 865, 920],
        <num>[740, 807.5, 810, 870, 950],
      ]);
    });

    test('boxplot + outlier scatter counts categories, not outlier points', () {
      // 5 categories + 6 outliers: the category count must be 5. Counting 6 by data length would put the 50% start
      // after the 3rd category, shifting boxes and outliers by one cell.
      final option = categoryOption(
        categories: const <String>[
          'expr 0',
          'expr 1',
          'expr 2',
          'expr 3',
          'expr 4',
        ],
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'boxplot',
            'data': <List<num>>[
              <num>[655, 850, 940, 980, 1070],
              <num>[760, 800, 845, 885, 960],
              <num>[780, 840, 855, 880, 940],
              <num>[720, 767.5, 815, 865, 920],
              <num>[740, 807.5, 810, 870, 950],
            ],
          },
          <String, dynamic>{
            'type': 'scatter',
            'data': <List<num>>[
              <num>[0, 650],
              <num>[2, 620],
              <num>[2, 720],
              <num>[2, 720],
              <num>[2, 950],
              <num>[2, 970],
            ],
          },
        ],
      );
      final model = ChartModel.parse(option);
      // The full range is a no-op; 50%..100% keeps the last 3 categories (5 -> indices 2..4).
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.xAxes.single.data, <String>['expr 2', 'expr 3', 'expr 4']);
      expect(zoomed.series[0].data, hasLength(3));
    });

    test('numeric category labels are not treated as category indices', () {
      // When category labels are numbers, the 2015 in `[2015, 43.3]` is an x number; counting by index would stretch
      // the category count to 2016, and the 50% range would clip all data away.
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <num>[2015, 2016, 2017],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[10, 20, 30],
          },
          <String, dynamic>{
            'type': 'scatter',
            'data': <List<num>>[
              <num>[2015, 15],
              <num>[2016, 25],
            ],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(model, start: 50, end: 100);

      expect(zoomed.xAxes.single.data, <num>[2016, 2017]);
      expect(zoomed.series[0].data, <num>[20, 30]);
    });
  });

  group('zoomedChartModel · multiple x axes', () {
    test('only xAxisIndex 0 is filtered; other axes keep their data', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b', 'c', 'd'],
          },
          <String, dynamic>{
            'type': 'category',
            'data': <String>['A', 'B', 'C', 'D'],
          },
        ],
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2, 3, 4]
          },
          <String, dynamic>{
            'type': 'line',
            'xAxisIndex': 1,
            'data': <num>[10, 20, 30, 40],
          },
        ],
      });

      final zoomed = zoomedChartModel(model, start: 0, end: 50);

      expect(zoomed.xAxes[0].data, <String>['a', 'b', 'c']);
      expect(zoomed.series[0].data, <num>[1, 2, 3]);
      // Axes / series not bound to x axis 0 are kept as-is (the same instance).
      expect(zoomed.xAxes[1], same(model.xAxes[1]));
      expect(zoomed.series[1], same(model.series[1]));
    });

    test('builder rejects dataZoom when multiple x axes are declared', () {
      final option = <String, dynamic>{
        'xAxis': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b']
          },
          <String, dynamic>{
            'type': 'category',
            'data': <String>['A', 'B']
          },
        ],
        'yAxis': <String, dynamic>{'type': 'value'},
        'dataZoom': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside'},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2]
          },
        ],
      };
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), defaultSize),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message ?? '',
            'message',
            contains('dataZoom'),
          ),
        ),
      );
    });
  });

  group('zoomedChartModel · value axis', () {
    test('overwrites x min/max from the current extents, keeps data', () {
      final model = ChartModel.parse(valueOption());
      expect(model.xExtents.single, (min: 0, max: 30));

      final zoomed = zoomedChartModel(model, start: 25, end: 75);
      expect(zoomed.xAxes.single.min, 7.5);
      expect(zoomed.xAxes.single.max, 22.5);
      expect(identical(zoomed.series, model.series), isTrue);
      expect(zoomed.series.single.data, hasLength(3));
      expect(zoomed.yExtents.single, (min: 0, max: 3));
    });

    test('clamps to the current extent', () {
      final model = ChartModel.parse(valueOption());
      final left = zoomedChartModel(model, start: -50, end: 50);
      expect(left.xAxes.single.min, 0);
      expect(left.xAxes.single.max, 15);

      final right = zoomedChartModel(model, start: 50, end: 500);
      expect(right.xAxes.single.min, 15);
      expect(right.xAxes.single.max, 30);

      // Non-finite values assert in debug; silently producing NaN is not allowed.
      expect(
        () => zoomedChartModel(model, start: double.nan, end: 50),
        throwsAssertionError,
      );
      expect(
        () => zoomedChartModel(model, start: 25, end: double.infinity),
        throwsAssertionError,
      );
    });

    test('configured xAxis min/max define the zoom extent', () {
      final option = valueOption()
        ..['xAxis'] = <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 100,
        };
      final model = ChartModel.parse(option);
      expect(model.xExtents.single, (min: 0, max: 30));

      final zoomed = zoomedChartModel(model, start: 50, end: 100);
      // Percentages apply to the configured range 0..100, not the data range 0..30.
      expect(zoomed.xAxes.single.min, 50);
      expect(zoomed.xAxes.single.max, 100);
    });

    test('builder applies the zoom before creating the coordinate', () {
      final builder = builderFor(
        valueOption(),
        interaction: const ChartInteractionState(zoomStart: 25, zoomEnd: 75),
      );
      buildChart(builder);
      expect(builder.cartesian!.xScale.min, 7.5);
      expect(builder.cartesian!.xScale.max, 22.5);
    });
  });

  group('zoomedChartModel · y value axis', () {
    test('overwrites y min/max from the full extent, keeps series data', () {
      final model = ChartModel.parse(valueOption());
      expect(model.yExtents.single, (min: 0, max: 3));

      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: 50,
        yEnd: 100,
      );
      expect(zoomed.yAxes.single.min, 1.5);
      expect(zoomed.yAxes.single.max, 3);
      // x full range: axis config unchanged, series instances and data unclipped.
      expect(zoomed.xAxes.single.min, isNull);
      expect(identical(zoomed.series, model.series), isTrue);
      expect(identical(zoomed.series.single.data, model.series.single.data),
          isTrue);
    });

    test('x and y windows apply together', () {
      final model = ChartModel.parse(valueOption());
      final zoomed = zoomedChartModel(
        model,
        start: 50,
        end: 100,
        yStart: 50,
        yEnd: 100,
      );
      expect(zoomed.xAxes.single.min, 15);
      expect(zoomed.xAxes.single.max, 30);
      expect(zoomed.yAxes.single.min, 1.5);
      expect(zoomed.yAxes.single.max, 3);
    });

    test('explicit yAxis.min/max define the y window extent', () {
      final option = valueOption()
        ..['yAxis'] = <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 100,
        };
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: 20,
        yEnd: 80,
      );
      // Percentages apply to the configured range 0..100, not the data range 0..3.
      expect(zoomed.yAxes.single.min, 20);
      expect(zoomed.yAxes.single.max, 80);
    });

    test('reversed y windows are sorted; full / invalid ranges are no-ops', () {
      final model = ChartModel.parse(valueOption());
      final reversed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: 75,
        yEnd: 25,
      );
      expect(reversed.yAxes.single.min, 0.75);
      expect(reversed.yAxes.single.max, 2.25);

      // Full range / out-of-range clamped to full range both keep the original model.
      expect(
        identical(
          zoomedChartModel(model, start: 0, end: 100, yStart: 0, yEnd: 100),
          model,
        ),
        isTrue,
      );
      expect(
        identical(
          zoomedChartModel(model, start: 0, end: 100, yStart: -50, yEnd: 500),
          model,
        ),
        isTrue,
      );
      // start >= end (equal after sorting) falls back to full range.
      expect(
        identical(
          zoomedChartModel(model, start: 0, end: 100, yStart: 40, yEnd: 40),
          model,
        ),
        isTrue,
      );
      // Non-finite values: debug assert, release falls back to full range.
      expect(
        () => zoomedChartModel(
          model,
          start: 0,
          end: 100,
          yStart: double.nan,
          yEnd: 50,
        ),
        throwsAssertionError,
      );
    });

    test('zero-span y extent is a no-op', () {
      final option = valueOption()
        ..['yAxis'] = <String, dynamic>{
          'type': 'value',
          'min': 5,
          'max': 5,
        };
      final model = ChartModel.parse(option);
      expect(
        identical(
          zoomedChartModel(
            model,
            start: 0,
            end: 100,
            yStart: 20,
            yEnd: 80,
          ),
          model,
        ),
        isTrue,
      );
    });

    test('time y axis maps date strings and timestamps', () {
      final option = <String, dynamic>{
        'useUTC': true,
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'time',
          'min': DateTime.utc(2014, 6, 1).millisecondsSinceEpoch,
          'max': DateTime.utc(2014, 6, 5).millisecondsSinceEpoch,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[0, DateTime.utc(2014, 6, 1).millisecondsSinceEpoch],
              <num>[1, DateTime.utc(2014, 6, 5).millisecondsSinceEpoch],
            ],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final byDate = dataZoomYValuePercentWindow(
        model,
        <Object?, Object?>{
          'type': 'inside',
          'yAxisIndex': <int>[0],
          'startValue': '2014-06-02',
          'endValue': '2014-06-04',
        },
      )!;
      expect(byDate.start, moreOrLessEquals(25));
      expect(byDate.end, moreOrLessEquals(75));

      final byTimestamp = dataZoomYValuePercentWindow(
        model,
        <Object?, Object?>{
          'yAxisIndex': <int>[0],
          'startValue': DateTime.utc(2014, 6, 3).millisecondsSinceEpoch,
          'endValue': DateTime.utc(2014, 6, 4).millisecondsSinceEpoch,
        },
      )!;
      expect(byTimestamp.start, moreOrLessEquals(50));
      expect(byTimestamp.end, moreOrLessEquals(75));
    });

    test('log y axis maps values over the configured extent', () {
      final option = valueOption()
        ..['yAxis'] = <String, dynamic>{
          'type': 'log',
          'min': 1,
          'max': 1000,
        };
      final model = ChartModel.parse(option);
      final window = dataZoomYValuePercentWindow(
        model,
        <Object?, Object?>{
          'yAxisIndex': 0,
          'startValue': 10,
          'endValue': 100,
        },
      )!;
      expect(window.start, moreOrLessEquals((10 - 1) / 999 * 100));
      expect(window.end, moreOrLessEquals((100 - 1) / 999 * 100));
      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: window.start,
        yEnd: window.end,
      );
      expect(zoomed.yAxes.single.min, moreOrLessEquals(10));
      expect(zoomed.yAxes.single.max, moreOrLessEquals(100));
    });

    test('category y filters the axis, series and rebases explicit indices',
        () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[10, 20, 30, 40],
          },
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[1, 2, 3, 4],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: 25,
        yEnd: 75,
      );
      // count 4 -> start = round(0.25 * 3) = 1, end = round(0.75 * 3) = 2.
      expect(zoomed.yAxes.single.data, <String>['b', 'c']);
      expect(zoomed.series[0].data, <num>[20, 30]);
      expect(zoomed.series[1].data, <num>[2, 3]);
      // Two stack series are clipped together, indices still one-to-one (the first has no stack).
      expect(zoomed.series[0].stack, isNull);
      expect(zoomed.series[1].stack, 'total');
    });

    test('category y rebases explicit line / heatmap indices', () {
      final lineOption = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd', 'e'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[10, 0],
              <num>[20, 1],
              <num>[30, 2],
              <num>[40, 3],
              <num>[50, 4],
            ],
          },
        ],
      };
      final line = zoomedChartModel(
        ChartModel.parse(lineOption),
        start: 0,
        end: 100,
        yStart: 20,
        yEnd: 60,
      );
      expect(line.yAxes.single.data, <String>['b', 'c']);
      final data = line.series.single.data;
      expect(data, hasLength(2));
      expect(data[0], <num>[20, 0]);
      expect(data[1], <num>[30, 1]);

      final heatmapOption = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['r0', 'r1', 'r2'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <List<num>>[
              for (var y = 0; y < 3; y++)
                for (var x = 0; x < 3; x++) <num>[x, y, x + y * 3],
            ],
          },
        ],
      };
      final heatmap = zoomedChartModel(
        ChartModel.parse(heatmapOption),
        start: 33,
        end: 100,
        yStart: 33,
        yEnd: 100,
      );
      // x / y are both clipped to indices 1..2, both dimensions remapped to 0..1.
      expect(heatmap.xAxes.single.data, <String>['b', 'c']);
      expect(heatmap.yAxes.single.data, <String>['r1', 'r2']);
      final heatmapData = heatmap.series.single.data;
      expect(heatmapData, hasLength(4));
      expect(heatmapData[0], <num>[0, 0, 4]);
      expect(heatmapData[1], <num>[1, 0, 5]);
      expect(heatmapData[2], <num>[0, 1, 7]);
      expect(heatmapData[3], <num>[1, 1, 8]);
      for (final item in heatmapData) {
        expect((item as List).every((value) => !(value as num).isNaN), isTrue);
      }
    });

    test('category y keeps string y labels without rebasing them', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd', 'e'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<Object>>[
              <Object>[10, 'a'],
              <Object>[20, 'b'],
              <Object>[30, 'c'],
              <Object>[40, 'd'],
            ],
          },
        ],
      };
      final zoomed = zoomedChartModel(
        ChartModel.parse(option),
        start: 0,
        end: 100,
        yStart: 20,
        yEnd: 40,
      );
      expect(zoomed.yAxes.single.data, <String>['b', 'c']);
      final data = zoomed.series.single.data;
      expect(data, hasLength(2));
      // String category names need no remapping: the filtered yAxis.data can still find them.
      expect(data[0], <Object>[20, 'b']);
      expect(data[1], <Object>[30, 'c']);
    });

    test('category y keeps numeric-string labels without rebasing them', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['5', '6', '7', '8'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<Object>>[
              <Object>[10, '5'],
              <Object>[20, '6'],
              <Object>[30, '7'],
              <Object>[40, '8'],
            ],
          },
        ],
      };
      final zoomed = zoomedChartModel(
        ChartModel.parse(option),
        start: 0,
        end: 100,
        yStart: 25,
        yEnd: 75,
      );
      expect(zoomed.yAxes.single.data, <String>['6', '7']);
      final data = zoomed.series.single.data;
      expect(data, hasLength(2));
      // '6' / '7' are category names, not indices; keeping the raw values lets the renderer find local indices 0 / 1 in the filtered
      // yAxis.data.
      expect(data[0], <Object>[20, '6']);
      expect(data[1], <Object>[30, '7']);
    });

    test('category y without labels still filters heatmap indices', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'category'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <List<num>>[
              for (var y = 0; y < 4; y++)
                for (var x = 0; x < 2; x++) <num>[x, y, x + y * 2],
            ],
          },
        ],
      };
      final zoomed = zoomedChartModel(
        ChartModel.parse(option),
        start: 0,
        end: 100,
        yStart: 25,
        yEnd: 75,
      );
      // count = max(y)+1 = 4 -> indices 1..2; the y axis has no labels, only data is remapped.
      expect(zoomed.yAxes.single.data, isNull);
      final data = zoomed.series.single.data;
      expect(data, hasLength(4));
      expect(data[0], <num>[0, 0, 2]);
      expect(data[1], <num>[1, 0, 3]);
      expect(data[2], <num>[0, 1, 4]);
      expect(data[3], <num>[1, 1, 5]);
    });

    test('category y filterMode none keeps the full model', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2, 3],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: 20,
        yEnd: 80,
        yCategoryFilterMode: 'none',
      );
      expect(identical(zoomed.yAxes, model.yAxes), isTrue);
      expect(identical(zoomed.series, model.series), isTrue);
      expect(zoomed.yAxes.single.data, <String>['a', 'b', 'c']);
    });

    test('category y value window maps indices and category names', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2, 3, 4],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final byIndex = dataZoomYValuePercentWindow(
        model,
        <Object?, Object?>{
          'yAxisIndex': 0,
          'startValue': 1,
          'endValue': 2,
        },
      )!;
      expect(byIndex.start, moreOrLessEquals(100 / 3));
      expect(byIndex.end, moreOrLessEquals(200 / 3));

      final byName = dataZoomYValuePercentWindow(
        model,
        <Object?, Object?>{
          'yAxisIndex': 0,
          'startValue': 'b',
          'endValue': 'c',
        },
      )!;
      expect(byName.start, moreOrLessEquals(100 / 3));
      expect(byName.end, moreOrLessEquals(200 / 3));

      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: byName.start,
        yEnd: byName.end,
      );
      expect(zoomed.yAxes.single.data, <String>['b', 'c']);
      expect(zoomed.series.single.data, <num>[2, 3]);
    });

    test('category y filterMode none is not mapped by the seed window', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2, 3],
          },
        ],
      };
      expect(
        dataZoomYValuePercentWindow(
          ChartModel.parse(option),
          <Object?, Object?>{
            'yAxisIndex': 0,
            'filterMode': 'none',
            'startValue': 1,
            'endValue': 2,
          },
        ),
        isNull,
      );
    });

    test('builder applies the y window before creating the coordinate', () {
      final builder = builderFor(
        valueOption(),
        interaction: const ChartInteractionState(
          zoomYStart: 50,
          zoomYEnd: 100,
        ),
      );
      buildChart(builder);
      expect(builder.cartesian!.yScale.min, 1.5);
      expect(builder.cartesian!.yScale.max, 3);
      // x is still the full range.
      expect(builder.cartesian!.xScale.min, 0);
      expect(builder.cartesian!.xScale.max, 30);
    });

    test('y extent stays full when category x filters the series', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[100, 10, 20],
          },
        ],
      };
      final model = ChartModel.parse(option);
      expect(model.yExtents.single, (min: 0, max: 100));
      final zoomed = zoomedChartModel(
        model,
        start: 33,
        end: 100,
        yStart: 50,
        yEnd: 100,
      );
      // After x filtering only [10, 20] remain, but y still maps by the full 0..100 extent.
      expect(zoomed.series.single.data, <num>[10, 20]);
      expect(zoomed.yAxes.single.min, 50);
      expect(zoomed.yAxes.single.max, 100);
    });

    test('only the first y axis is zoomed', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
          <String, dynamic>{'type': 'value', 'min': 0, 'max': 200},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[1, 10],
              <num>[2, 20],
            ],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: 20,
        yEnd: 80,
      );
      expect(zoomed.yAxes[0].min, 20);
      expect(zoomed.yAxes[0].max, 80);
      expect(identical(zoomed.yAxes[1], model.yAxes[1]), isTrue);
    });
  });

  group('dataZoom value window', () {
    Map<Object?, Object?> zoom(Map<String, Object?> values) =>
        <Object?, Object?>{
          'type': 'inside',
          ...values,
        };

    Map<Object?, Object?> zoomY(Map<String, Object?> values) =>
        <Object?, Object?>{
          'type': 'inside',
          'yAxisIndex': <int>[0],
          ...values,
        };

    test('EX-line-function startValue/endValue seeds the x window -20..20', () {
      final option = jsonDecode(
        File('example/assets/options/EX-line-function.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final model = ChartModel.parse(option);
      expect(model.xExtents.single.min, moreOrLessEquals(-200));
      expect(model.xExtents.single.max, moreOrLessEquals(200));

      final dataZoom =
          (option['dataZoom'] as List<dynamic>).cast<Map<Object?, Object?>>();
      // The first is an x window; the second is y-only and can only be parsed by the y window.
      final xEntry = dataZoom.firstWhere(dataZoomTargetsX0);
      final yEntry = dataZoom.firstWhere(dataZoomTargetsY0);
      expect(dataZoomValuePercentWindow(model, yEntry), isNull);
      expect(dataZoomYValuePercentWindow(model, xEntry), isNull);

      final window = dataZoomValuePercentWindow(model, xEntry)!;
      expect(window.start, moreOrLessEquals(45));
      expect(window.end, moreOrLessEquals(55));

      final yWindow = dataZoomYValuePercentWindow(model, yEntry)!;
      expect(yWindow.start, moreOrLessEquals(40));
      expect(yWindow.end, moreOrLessEquals(60));

      final zoomed = zoomedChartModel(
        model,
        start: window.start,
        end: window.end,
        yStart: yWindow.start,
        yEnd: yWindow.end,
      );
      expect(zoomed.xAxes.single.min, moreOrLessEquals(-20));
      expect(zoomed.xAxes.single.max, moreOrLessEquals(20));
      expect(zoomed.yAxes.single.min, moreOrLessEquals(-20));
      expect(zoomed.yAxes.single.max, moreOrLessEquals(20));
    });

    test('value axis maps startValue/endValue over the full extent', () {
      final model = ChartModel.parse(valueOption());
      final window = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': 15, 'endValue': 25}),
      )!;

      expect(window.start, moreOrLessEquals(50));
      expect(window.end, moreOrLessEquals(25 / 30 * 100));
      final zoomed =
          zoomedChartModel(model, start: window.start, end: window.end);
      expect(zoomed.xAxes.single.min, moreOrLessEquals(15));
      expect(zoomed.xAxes.single.max, moreOrLessEquals(25));
    });

    test('explicit xAxis.min/max define the value window extent', () {
      final option = valueOption()
        ..['xAxis'] = <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 100,
        };
      final model = ChartModel.parse(option);
      final window = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': 25, 'endValue': 75}),
      )!;

      expect(window.start, moreOrLessEquals(25));
      expect(window.end, moreOrLessEquals(75));
      final zoomed =
          zoomedChartModel(model, start: window.start, end: window.end);
      expect(zoomed.xAxes.single.min, moreOrLessEquals(25));
      expect(zoomed.xAxes.single.max, moreOrLessEquals(75));
    });

    test('time axis accepts date strings and timestamps', () {
      final option = <String, dynamic>{
        'useUTC': true,
        'xAxis': <String, dynamic>{'type': 'time'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<Object?>>[
              <Object?>['2014-06-01', 1],
              <Object?>['2014-06-02', 2],
              <Object?>['2014-06-03', 3],
              <Object?>['2014-06-04', 4],
              <Object?>['2014-06-05', 5],
            ],
          },
        ],
      };
      final model = ChartModel.parse(option);
      final byDate = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{
          'startValue': '2014-06-02',
          'endValue': '2014-06-04',
        }),
      )!;
      expect(byDate.start, moreOrLessEquals(25));
      expect(byDate.end, moreOrLessEquals(75));

      final start = DateTime.utc(2014, 6, 3).millisecondsSinceEpoch;
      final end = DateTime.utc(2014, 6, 4).millisecondsSinceEpoch;
      final byTimestamp = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': start, 'endValue': end}),
      )!;
      expect(byTimestamp.start, moreOrLessEquals(50));
      expect(byTimestamp.end, moreOrLessEquals(75));
    });

    test('category axis accepts indices and category names', () {
      final model = ChartModel.parse(categoryOption());
      final byIndex = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': 1, 'endValue': 3}),
      )!;
      expect(byIndex.start, moreOrLessEquals(25));
      expect(byIndex.end, moreOrLessEquals(75));
      final indexZoom =
          zoomedChartModel(model, start: byIndex.start, end: byIndex.end);
      expect(indexZoom.xAxes.single.data, <String>['b', 'c', 'd']);
      expect(indexZoom.series.single.data, <num>[20, 30, 40]);

      final byName = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': 'b', 'endValue': 'd'}),
      )!;
      expect(byName, byIndex);

      final mapped = ChartModel.parse(categoryOption(
        categories: const <Object?>[
          <String, Object?>{'value': 'a'},
          <String, Object?>{'value': 'b'},
          <String, Object?>{'value': 'c'},
          <String, Object?>{'value': 'd'},
          <String, Object?>{'value': 'e'},
        ],
      ));
      expect(
        dataZoomValuePercentWindow(
          mapped,
          zoom(<String, Object?>{'startValue': 'b', 'endValue': 'd'}),
        ),
        byIndex,
      );
    });

    test('reversed windows are sorted instead of falling back to full', () {
      final model = ChartModel.parse(valueOption());
      final window = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': 25, 'endValue': 15}),
      )!;
      expect(window.start, moreOrLessEquals(50));
      expect(window.end, moreOrLessEquals(25 / 30 * 100));

      final category = ChartModel.parse(categoryOption());
      final categoryWindow = dataZoomValuePercentWindow(
        category,
        zoom(<String, Object?>{'startValue': 3, 'endValue': 1}),
      )!;
      expect(categoryWindow.start, moreOrLessEquals(25));
      expect(categoryWindow.end, moreOrLessEquals(75));
    });

    test('out-of-range values clamp to the full extent', () {
      final value = ChartModel.parse(valueOption());
      expect(
        dataZoomValuePercentWindow(
          value,
          zoom(<String, Object?>{'startValue': -100, 'endValue': 1000}),
        ),
        (start: 0.0, end: 100.0),
      );

      final category = ChartModel.parse(categoryOption());
      expect(
        dataZoomValuePercentWindow(
          category,
          zoom(<String, Object?>{'startValue': -5, 'endValue': 99}),
        ),
        (start: 0.0, end: 100.0),
      );
    });

    test('single missing side uses the 0% / 100% default', () {
      final value = ChartModel.parse(valueOption());
      expect(
        dataZoomValuePercentWindow(
          value,
          zoom(<String, Object?>{'startValue': 15}),
        ),
        (start: 50.0, end: 100.0),
      );
      expect(
        dataZoomValuePercentWindow(
          value,
          zoom(<String, Object?>{'endValue': 15}),
        ),
        (start: 0.0, end: 50.0),
      );

      final category = ChartModel.parse(categoryOption());
      expect(
        dataZoomValuePercentWindow(
          category,
          zoom(<String, Object?>{'startValue': 2}),
        ),
        (start: 50.0, end: 100.0),
      );
      expect(
        dataZoomValuePercentWindow(
          category,
          zoom(<String, Object?>{'endValue': 2}),
        ),
        (start: 0.0, end: 50.0),
      );
    });

    test('per end: a lone percent / value field only drives its own end', () {
      final model = ChartModel.parse(valueOption());

      // Both written on the same end with no rangeMode: percent wins (ECharts `_rangePropMode`
      // defaults to `['percent', 'percent']`), not "any value means the whole window is by value".
      final both = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{
          'start': 90,
          'end': 100,
          'startValue': 15,
          'endValue': 25,
        }),
      )!;
      expect(both.start, moreOrLessEquals(90));
      expect(both.end, moreOrLessEquals(100));

      // `start` percentage + `endValue` axis value: each end is parsed by its own mode.
      final mixedEnd = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'start': 10, 'endValue': 25}),
      )!;
      expect(mixedEnd.start, moreOrLessEquals(10));
      expect(mixedEnd.end, moreOrLessEquals(25 / 30 * 100));

      // `startValue` axis value + `end` percentage.
      final mixedStart = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{'startValue': 15, 'end': 90}),
      )!;
      expect(mixedStart.start, moreOrLessEquals(50));
      expect(mixedStart.end, moreOrLessEquals(90));

      // Pure percentages also return a window (null no longer means "the caller parses it").
      expect(
        dataZoomValuePercentWindow(
          model,
          zoom(<String, Object?>{'start': 10, 'end': 20}),
        ),
        (start: 10.0, end: 20.0),
      );
      // No window fields at all = full range.
      expect(
        dataZoomValuePercentWindow(model, zoom(<String, Object?>{})),
        (start: 0.0, end: 100.0),
      );
    });

    test('rangeMode overrides the both-specified default per end', () {
      final model = ChartModel.parse(valueOption());
      Map<Object?, Object?> both(List<String> modes) => zoom(<String, Object?>{
            'start': 90,
            'end': 100,
            'startValue': 15,
            'endValue': 25,
            'rangeMode': modes,
          });

      final value = dataZoomValuePercentWindow(
          model,
          both(<String>[
            'value',
            'value',
          ]))!;
      expect(value.start, moreOrLessEquals(50));
      expect(value.end, moreOrLessEquals(25 / 30 * 100));

      // Mixed mode: start percentage 90 + end axis value 25% (83.33), sorted ascending to 83.33..90.
      final percentValue = dataZoomValuePercentWindow(
          model,
          both(<String>[
            'percent',
            'value',
          ]))!;
      expect(percentValue.start, moreOrLessEquals(25 / 30 * 100));
      expect(percentValue.end, moreOrLessEquals(90));

      // start axis value 15 (50%) + end percentage 100.
      final valuePercent = dataZoomValuePercentWindow(
          model,
          both(<String>[
            'value',
            'percent',
          ]))!;
      expect(valuePercent.start, moreOrLessEquals(50));
      expect(valuePercent.end, moreOrLessEquals(100));

      // When only one kind of field is written, that end's mode is decided by the field; rangeMode does not participate.
      final loneValue = dataZoomValuePercentWindow(
        model,
        zoom(<String, Object?>{
          'startValue': 15,
          'end': 100,
          'rangeMode': <String>['percent', 'percent'],
        }),
      )!;
      expect(loneValue.start, moreOrLessEquals(50));
      expect(loneValue.end, moreOrLessEquals(100));
    });

    test('invalid endpoints fall back per side; tiny spans widen to 1%', () {
      final category = ChartModel.parse(categoryOption());
      final partial = dataZoomValuePercentWindow(
        category,
        zoom(<String, Object?>{'startValue': 'unknown', 'endValue': 'd'}),
      )!;
      expect(partial.start, 0);
      expect(partial.end, moreOrLessEquals(75));

      // In ECharts' ordinal convention, numeric strings are category names, not indices.
      final numericName = dataZoomValuePercentWindow(
        category,
        zoom(<String, Object?>{'startValue': '2', 'endValue': 3}),
      )!;
      expect(numericName.start, 0);
      expect(numericName.end, moreOrLessEquals(75));

      final equalValues = dataZoomValuePercentWindow(
        category,
        zoom(<String, Object?>{'startValue': 2, 'endValue': 2}),
      )!;
      expect(equalValues.start, moreOrLessEquals(49.5));
      expect(equalValues.end, moreOrLessEquals(50.5));

      final value = ChartModel.parse(valueOption());
      final equalNumber = dataZoomValuePercentWindow(
        value,
        zoom(<String, Object?>{'startValue': 15, 'endValue': 15}),
      )!;
      expect(equalNumber.start, moreOrLessEquals(49.5));
      expect(equalNumber.end, moreOrLessEquals(50.5));
    });

    test('y-only entries and non-x targets are ignored', () {
      final model = ChartModel.parse(categoryOption());
      expect(
        dataZoomValuePercentWindow(
          model,
          zoom(<String, Object?>{
            'yAxisIndex': 0,
            'startValue': 1,
            'endValue': 3,
          }),
        ),
        isNull,
      );
      expect(
        dataZoomValuePercentWindow(
          model,
          zoom(<String, Object?>{
            'xAxisIndex': 1,
            'startValue': 1,
            'endValue': 3,
          }),
        ),
        isNull,
      );
    });

    test('y value window maps values over the full y extent', () {
      final model = ChartModel.parse(valueOption());
      final window = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{'startValue': 1, 'endValue': 2}),
      )!;
      expect(window.start, moreOrLessEquals(1 / 3 * 100));
      expect(window.end, moreOrLessEquals(2 / 3 * 100));

      final zoomed = zoomedChartModel(
        model,
        start: 0,
        end: 100,
        yStart: window.start,
        yEnd: window.end,
      );
      expect(zoomed.yAxes.single.min, moreOrLessEquals(1));
      expect(zoomed.yAxes.single.max, moreOrLessEquals(2));
    });

    test('y window: reversed sorts, out-of-range clamps, single side defaults',
        () {
      final model = ChartModel.parse(valueOption());
      final reversed = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{'startValue': 2, 'endValue': 1}),
      )!;
      expect(reversed.start, moreOrLessEquals(1 / 3 * 100));
      expect(reversed.end, moreOrLessEquals(2 / 3 * 100));

      expect(
        dataZoomYValuePercentWindow(
          model,
          zoomY(<String, Object?>{'startValue': -10, 'endValue': 10}),
        ),
        (start: 0.0, end: 100.0),
      );

      final startOnly = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{'startValue': 1}),
      )!;
      expect(startOnly.start, moreOrLessEquals(1 / 3 * 100));
      expect(startOnly.end, 100);

      final endOnly = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{'endValue': 1}),
      )!;
      expect(endOnly.start, 0);
      expect(endOnly.end, moreOrLessEquals(1 / 3 * 100));
    });

    test('y window resolves percent / value per end', () {
      final model = ChartModel.parse(valueOption());

      // Both written on the same end with no rangeMode: percent wins.
      final both = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{
          'start': 30,
          'end': 80,
          'startValue': 1,
          'endValue': 2,
        }),
      )!;
      expect(both.start, moreOrLessEquals(30));
      expect(both.end, moreOrLessEquals(80));

      // start axis value 1 (33.33%) + end percentage 80.
      final mixed = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{'startValue': 1, 'end': 80}),
      )!;
      expect(mixed.start, moreOrLessEquals(1 / 3 * 100));
      expect(mixed.end, moreOrLessEquals(80));

      // rangeMode overrides per end.
      final value = dataZoomYValuePercentWindow(
        model,
        zoomY(<String, Object?>{
          'start': 30,
          'end': 80,
          'startValue': 1,
          'endValue': 2,
          'rangeMode': <String>['value', 'value'],
        }),
      )!;
      expect(value.start, moreOrLessEquals(1 / 3 * 100));
      expect(value.end, moreOrLessEquals(2 / 3 * 100));

      // Pure percentages also return a window; reverse writing is sorted first (consistent with zoomedChartModel).
      expect(
        dataZoomYValuePercentWindow(
          model,
          zoomY(<String, Object?>{'start': 10, 'end': 20}),
        ),
        (start: 10.0, end: 20.0),
      );
      expect(
        dataZoomYValuePercentWindow(
          model,
          zoomY(<String, Object?>{'start': 60, 'end': 40}),
        ),
        (start: 40.0, end: 60.0),
      );
    });

    test('y window ignores x-only / non-zero y targets', () {
      final model = ChartModel.parse(valueOption());
      expect(
        dataZoomYValuePercentWindow(
          model,
          zoom(<String, Object?>{'startValue': 1, 'endValue': 2}),
        ),
        isNull,
      );
      expect(
        dataZoomYValuePercentWindow(
          model,
          zoomY(<String, Object?>{
            'yAxisIndex': <int>[1],
            'startValue': 1
          }),
        ),
        isNull,
      );
    });
  });

  group('slider layout', () {
    DataZoomLayout layout({
      double start = 0,
      double end = 100,
      double height = 30,
      double bottom = 10,
      Rect plotRect = defaultPlotRect,
      Rect chartRect = defaultChartRect,
    }) {
      return layoutDataZoomSlider(
        plotRect: plotRect,
        chartRect: chartRect,
        height: height,
        bottom: bottom,
        start: start,
        end: end,
      );
    }

    test('track / window / handles sit below the plot', () {
      final result = layout(start: 25, end: 75);
      // 300 - 10 - 30 = 260; the track is as wide as the plot.
      expect(result.trackRect, const Rect.fromLTWH(48, 260, 336, 30));
      // 25% -> 48 + 84 = 132; 75% -> 48 + 252 = 300.
      expect(result.windowRect, const Rect.fromLTWH(132, 260, 168, 30));
      // 8px handles are centered on the window edges.
      expect(result.startHandleRect, const Rect.fromLTWH(128, 260, 8, 30));
      expect(result.endHandleRect, const Rect.fromLTWH(296, 260, 8, 30));
    });

    test('full range fills the track; invalid ranges fall back to full', () {
      expect(layout().windowRect, const Rect.fromLTWH(48, 260, 336, 30));

      final reversed = layout(start: 80, end: 20);
      expect(reversed.windowRect, const Rect.fromLTWH(48, 260, 336, 30));

      final clamped = layout(start: -20, end: 140);
      expect(clamped.windowRect, const Rect.fromLTWH(48, 260, 336, 30));

      final tiny = layout(start: 50, end: 50.2);
      // Minimum window 1% -> 3.36px; handles must not exceed the window width, to avoid covering each other.
      expect(tiny.windowRect.width, moreOrLessEquals(3.36));
      expect(tiny.startHandleRect.width, moreOrLessEquals(3.36));
      expect(tiny.endHandleRect.width, moreOrLessEquals(3.36));
      // Ordinary windows still use 8px handles.
      expect(layout(start: 25, end: 75).startHandleRect.width, 8);
    });

    test('degenerate chart rect yields zero rects without NaN', () {
      final result = layout(
        plotRect: Rect.zero,
        chartRect: Rect.zero,
      );
      expect(result.trackRect, Rect.zero);
      expect(result.windowRect, Rect.zero);
      expect(result.startHandleRect, Rect.zero);
      expect(result.endHandleRect, Rect.zero);
    });

    test('build draws track, window and handles with stable ids / colors', () {
      final result = layout(start: 25, end: 75);
      final group = buildDataZoomSlider(layout: result)..update();

      expect(group.id, 'dataZoom');
      expect(idsIn(group), <String>[
        'dataZoom',
        'dataZoom:0:track',
        'dataZoom:0',
        'dataZoom:handle:start',
        'dataZoom:handle:end',
        // Transparent touch hit layer (after the visual handles, hit priority)
        'dataZoom:handle:start',
        'dataZoom:handle:end',
      ]);

      final track = group.children[0] as PathElement;
      expect(track.id, 'dataZoom:0:track');
      expect(track.path.getBounds(), result.trackRect);
      expect(track.fill!.color, const Color(0xFFFFFFFF));
      expect(track.stroke!.color, const Color(0xFFCCCCCC));

      final window = elementById(group, 'dataZoom:0')! as PathElement;
      expect(window.path.getBounds(), result.windowRect);
      expect(window.fill!.color, kDataZoomWindowColor);

      final start = elementById(group, 'dataZoom:handle:start')! as PathElement;
      expect(start.path.getBounds(), result.startHandleRect);
      expect(start.fill!.color, const Color(0xFFFFFFFF));
      expect(start.stroke!.color, const Color(0xFFCCCCCC));

      final end = elementById(group, 'dataZoom:handle:end')! as PathElement;
      expect(end.path.getBounds(), result.endHandleRect);
    });
  });

  group('slider in ChartBuilder', () {
    test('no dataZoom / inside-only / show:false reserve nothing', () {
      final plain = builderFor(categoryOption());
      buildChart(plain);
      expect(plain.plotRect.bottom, 220);
      expect(topLevelIds(componentsOf(buildChart(plain))), isEmpty);

      final inside = builderFor(
        categoryOption(
          dataZoom: <Map<String, dynamic>>[
            <String, dynamic>{'type': 'inside'},
          ],
        ),
      );
      buildChart(inside);
      expect(inside.plotRect.bottom, 220);
      expect(topLevelIds(componentsOf(buildChart(inside))), isEmpty);

      final hiddenSlider = builderFor(
        categoryOption(
          dataZoom: <Map<String, dynamic>>[
            <String, dynamic>{'type': 'slider', 'show': false},
          ],
        ),
      );
      buildChart(hiddenSlider);
      expect(hiddenSlider.plotRect.bottom, 220);
      expect(topLevelIds(componentsOf(buildChart(hiddenSlider))), isEmpty);

      // Unknown types must not be wrongly drawn as the default slider.
      final unknown = builderFor(
        categoryOption(
          dataZoom: <Map<String, dynamic>>[
            <String, dynamic>{'type': 'select'},
            <String, dynamic>{'type': 42},
          ],
        ),
      );
      buildChart(unknown);
      expect(unknown.plotRect.bottom, 220);
      expect(topLevelIds(componentsOf(buildChart(unknown))), isEmpty);

      // Unknown items are skipped; later valid sliders still take effect.
      final mixed = builderFor(
        categoryOption(
          dataZoom: <Map<String, dynamic>>[
            <String, dynamic>{'type': 'select'},
            <String, dynamic>{'type': 'slider'},
          ],
        ),
      );
      buildChart(mixed);
      expect(mixed.plotRect.bottom, 220);
      expect(
          topLevelIds(componentsOf(buildChart(mixed))), <String>['dataZoom']);
    });

    test('slider mounts in components without shrinking the 6.1 grid', () {
      final option = categoryOption(
        dataZoom: <Map<String, dynamic>>[
          <String, dynamic>{'type': 'inside'},
          <String, dynamic>{'type': 'slider'},
        ],
      );
      final builder = builderFor(option);
      final scene = buildChart(builder);
      expect(builder.plotRect.bottom, 300 - 80);

      final components = componentsOf(scene);
      expect(components.id, 'interaction-components');
      expect(components.children.single.id, 'dataZoom');

      final layout = layoutDataZoomSlider(
        plotRect: builder.plotRect,
        chartRect: builder.chartRect,
        start: 0,
        end: 100,
      );
      final window = elementById(components, 'dataZoom:0')! as PathElement;
      expect(window.path.getBounds(), layout.windowRect);
      expect(layout.trackRect, const Rect.fromLTWH(60, 260, 300, 30));
    });

    test('Map form and missing type default to a slider', () {
      final mapForm = builderFor(
        categoryOption(
          dataZoom: <String, dynamic>{'height': 24, 'bottom': 8},
        ),
      );
      buildChart(mapForm);
      expect(mapForm.plotRect.bottom, 300 - 80);

      final track = elementById(
        buildChart(mapForm).layerRoot(ChartLayer.foreground),
        'dataZoom:0',
      );
      expect(track, isNotNull);
    });

    test('custom height / bottom move both the grid and the track', () {
      final builder = builderFor(
        categoryOption(
          dataZoom: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'slider',
              'height': 20,
              'bottom': 5,
            },
          ],
        ),
      );
      final scene = buildChart(builder);
      expect(builder.plotRect.bottom, 300 - 80);
      final layout = layoutDataZoomSlider(
        plotRect: builder.plotRect,
        chartRect: builder.chartRect,
        height: 20,
        bottom: 5,
      );
      expect(layout.trackRect.top, 275);
      final window =
          elementById(componentsOf(scene), 'dataZoom:0')! as PathElement;
      expect(window.path.getBounds(), layout.windowRect);
    });

    test('slider window follows the persistent zoom state', () {
      final builder = builderFor(
        categoryOption(
          dataZoom: <Map<String, dynamic>>[
            <String, dynamic>{'type': 'slider'},
          ],
        ),
        interaction: const ChartInteractionState(zoomStart: 50, zoomEnd: 100),
      );
      final scene = buildChart(builder);
      final window =
          elementById(componentsOf(scene), 'dataZoom:0')! as PathElement;
      expect(
        window.path.getBounds(),
        const Rect.fromLTWH(210, 260, 150, 30),
      );
    });
  });

  group('zoomed category in ChartBuilder', () {
    test('y inside interaction is exposed only for supported filter modes', () {
      Map<String, dynamic> option(String filterMode) => <String, dynamic>{
            'xAxis': <String, dynamic>{'type': 'value'},
            'yAxis': <String, dynamic>{
              'type': 'category',
              'data': <String>['a', 'b', 'c'],
            },
            'dataZoom': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'inside',
                'yAxisIndex': <int>[0],
                'filterMode': filterMode,
              },
            ],
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'bar',
                'data': <num>[1, 2, 3],
              },
            ],
          };

      final filtered = builderFor(option('filter'));
      expect(filtered.hasInsideZoomY, isTrue);
      expect(filtered.hasInsideZoomX, isFalse);

      final none = builderFor(option('none'));
      expect(none.hasInsideZoomY, isFalse);
    });

    test('category y keeps stacked bar indices aligned after filtering', () {
      final builder = builderFor(
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'value',
            'min': 0,
            'max': 100,
          },
          'yAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['r0', 'r1', 'r2', 'r3'],
          },
          'dataZoom': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'inside',
              'yAxisIndex': <int>[0]
            },
          ],
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'stack': 's',
              'data': <num>[10, 20, 30, 40],
            },
            <String, dynamic>{
              'type': 'bar',
              'stack': 's',
              'data': <num>[1, 2, 3, 4],
            },
          ],
        },
        interaction: const ChartInteractionState(zoomYStart: 25, zoomYEnd: 75),
      );
      final scene = buildChart(builder);
      expect(builder.cartesian!.yAxis.data, <String>['r1', 'r2']);

      Rect rectOf(int series, int item) => (elementById(
            scene.layerRoot(ChartLayer.series),
            'series:$series:item:$item',
          )! as PathElement)
              .path
              .getBounds();

      // The y window keeps r1 / r2; two stack series align by the same batch of dataIndex.
      final a0 = rectOf(0, 0);
      final a1 = rectOf(0, 1);
      final b0 = rectOf(1, 0);
      final b1 = rectOf(1, 1);
      expect(a0.center.dy, moreOrLessEquals(b0.center.dy, epsilon: 0.01));
      expect(a1.center.dy, moreOrLessEquals(b1.center.dy, epsilon: 0.01));
      expect(a0.center.dy, isNot(moreOrLessEquals(a1.center.dy)));
      expect(b0.left, moreOrLessEquals(a0.right, epsilon: 0.01));
      expect(b1.left, moreOrLessEquals(a1.right, epsilon: 0.01));
      for (final rect in <Rect>[a0, a1, b0, b1]) {
        expect(rect.left.isNaN || rect.top.isNaN, isFalse);
        expect(rect.width.isFinite && rect.height.isFinite, isTrue);
      }
    });

    test('axis labels and series data are filtered together', () {
      final builder = builderFor(
        categoryOption(
          series: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'name': 'A',
              'data': <num>[10, 20, 30, 40, 50],
            },
            <String, dynamic>{
              'type': 'bar',
              'name': 'B',
              'data': <num>[1, 2, 3, 4, 5],
            },
          ],
        ),
        interaction: const ChartInteractionState(zoomStart: 50, zoomEnd: 100),
      );
      final scene = buildChart(builder);

      expect(builder.model.xAxes.single.data, hasLength(5));
      expect(builder.cartesian!.xAxis.data, <String>['c', 'd', 'e']);
      expect((builder.cartesian!.xScale as CategoryScale).count, 3);
      expect(builder.cartesian!.yScale.max, 50);

      final ids = idsIn(scene.layerRoot(ChartLayer.series));
      expect(ids, containsAll(<String>['series:0', 'series:1:item:0']));
      expect(ids, contains('series:0:item:0'));
      expect(ids, contains('series:0:item:2'));
      expect(ids, isNot(contains('series:0:item:3')));
      expect(ids, isNot(contains('series:1:item:3')));
    });

    test('hidden series stays excluded after the zoom', () {
      final option = categoryOption(
        series: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'A',
            'data': <num>[1, 2, 3, 4, 5],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'B',
            'data': <num>[100, 200, 300, 400, 500],
          },
        ],
      );
      final builder = builderFor(
        option,
        interaction: const ChartInteractionState(
          hiddenSeries: <int>{1},
          zoomStart: 50,
          zoomEnd: 100,
        ),
      );
      final scene = buildChart(builder);

      // The range is computed only from A's visible range [3, 4, 5], still forcing inclusion of 0.
      expect(builder.cartesian!.yScale.max, 5);
      expect(builder.cartesian!.xAxis.data, <String>['c', 'd', 'e']);

      final ids = idsIn(scene.layerRoot(ChartLayer.series));
      expect(ids, contains('series:0'));
      expect(ids, isNot(contains('series:1')));
      expect(
        ids.where((String id) => id.startsWith('series:1:')),
        isEmpty,
      );
    });
  });

  group('touch hit targets', () {
    test('slider handles accept a finger offset of 10px', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 44,
          'right': 16,
          'top': 24,
          'bottom': 32
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>[for (var i = 0; i < 30; i++) 'D${i + 1}'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'dataZoom': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'slider'},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[for (var i = 0; i < 30; i++) i],
          },
        ],
      };
      final builder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        optionOverrides: option,
        grid: option['grid'],
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(328, 240));
      final layout = builder.dataZoomLayout!;
      final start = layout.startHandleRect.center;
      final end = layout.endHandleRect.center;
      expect(
        scene.hitTest(Offset(start.dx + 10, start.dy))?.id,
        'dataZoom:handle:start',
      );
      expect(
        scene.hitTest(Offset(end.dx - 10, end.dy))?.id,
        'dataZoom:handle:end',
      );
    });
  });

  group('drag math', () {
    const layout = DataZoomLayout(
      trackRect: Rect.fromLTWH(48, 260, 336, 30),
      windowRect: Rect.fromLTWH(48, 260, 336, 30),
      startHandleRect: Rect.fromLTWH(44, 260, 8, 30),
      endHandleRect: Rect.fromLTWH(380, 260, 8, 30),
    );

    test('start handle moves right / clamps at 0 and at end - 1', () {
      final moved = dragDataZoomHandle(
        layout: layout,
        isStart: true,
        dx: 33.6, // 10%
        start: 20,
        end: 80,
      );
      expect(moved.start, moreOrLessEquals(30));
      expect(moved.end, 80);

      final left = dragDataZoomHandle(
        layout: layout,
        isStart: true,
        dx: -1000,
        start: 20,
        end: 80,
      );
      expect(left.start, 0);
      expect(left.end, 80);

      final crossed = dragDataZoomHandle(
        layout: layout,
        isStart: true,
        dx: 1000,
        start: 20,
        end: 80,
      );
      expect(crossed.start, 79);
      expect(crossed.end, 80);
      expect(crossed.end - crossed.start, moreOrLessEquals(1));
    });

    test('end handle moves left / clamps at 100 and at start + 1', () {
      final moved = dragDataZoomHandle(
        layout: layout,
        isStart: false,
        dx: -33.6,
        start: 20,
        end: 80,
      );
      expect(moved.start, 20);
      expect(moved.end, moreOrLessEquals(70));

      final right = dragDataZoomHandle(
        layout: layout,
        isStart: false,
        dx: 1000,
        start: 20,
        end: 80,
      );
      expect(right.end, 100);
      expect(right.start, 20);

      final crossed = dragDataZoomHandle(
        layout: layout,
        isStart: false,
        dx: -1000,
        start: 20,
        end: 80,
      );
      expect(crossed.end, 21);
      expect(crossed.end - crossed.start, moreOrLessEquals(1));
    });

    test('window drag keeps width and clamps at both edges', () {
      final moved = dragDataZoomWindow(
        layout: layout,
        dx: 33.6,
        start: 20,
        end: 50,
      );
      expect(moved.start, moreOrLessEquals(30));
      expect(moved.end, moreOrLessEquals(60));

      final left = dragDataZoomWindow(
        layout: layout,
        dx: -1000,
        start: 5,
        end: 25,
      );
      expect(left.start, 0);
      expect(left.end, 20);

      final right = dragDataZoomWindow(
        layout: layout,
        dx: 1000,
        start: 80,
        end: 95,
      );
      expect(right.start, 85);
      expect(right.end, 100);

      final full = dragDataZoomWindow(
        layout: layout,
        dx: 100,
        start: 0,
        end: 100,
      );
      expect(full.start, 0);
      expect(full.end, 100);
    });

    test('move-window-to centers on x and clamps', () {
      final center = moveDataZoomWindowTo(
        layout: layout,
        x: layout.trackRect.center.dx,
        start: 20,
        end: 50,
      );
      expect(center.start, moreOrLessEquals(35));
      expect(center.end, moreOrLessEquals(65));

      final left = moveDataZoomWindowTo(
        layout: layout,
        x: layout.trackRect.left - 50,
        start: 20,
        end: 50,
      );
      expect(left.start, 0);
      expect(left.end, 30);

      final right = moveDataZoomWindowTo(
        layout: layout,
        x: layout.trackRect.right + 50,
        start: 20,
        end: 30,
      );
      expect(right.start, 90);
      expect(right.end, 100);

      // A 10% window at 25% -> 20..30.
      final quarter = moveDataZoomWindowTo(
        layout: layout,
        x: layout.trackRect.left + layout.trackRect.width * 0.25,
        start: 50,
        end: 60,
      );
      expect(quarter.start, moreOrLessEquals(20));
      expect(quarter.end, moreOrLessEquals(30));
    });

    test('zero-width track and invalid ranges do not produce NaN', () {
      const zero = DataZoomLayout(
        trackRect: Rect.fromLTWH(48, 260, 0, 30),
        windowRect: Rect.zero,
        startHandleRect: Rect.zero,
        endHandleRect: Rect.zero,
      );
      final handled = dragDataZoomHandle(
        layout: zero,
        isStart: true,
        dx: 50,
        start: 20,
        end: 80,
      );
      expect(handled.start, 20);
      expect(handled.end, 80);

      final moved = dragDataZoomWindow(
        layout: zero,
        dx: 50,
        start: 20,
        end: 80,
      );
      expect(moved.start, 20);
      expect(moved.end, 80);

      // An illegal range first falls back to full 0..100, then the right handle is dragged by dx: no NaN may appear,
      // and the minimum window of 1% still holds.
      final invalid = dragDataZoomHandle(
        layout: layout,
        isStart: false,
        dx: -1000,
        start: 90,
        end: 20,
      );
      expect(invalid.start, 0);
      expect(invalid.end, 1);
      expect(invalid.end.isNaN, isFalse);
    });
  });

  group('inside zoom math', () {
    const plotRect = Rect.fromLTWH(48, 20, 336, 248);
    final centerX = plotRect.left + plotRect.width / 2;

    test('zoom in keeps the axis value under the pointer at the same fraction',
        () {
      final pointerX = plotRect.left + plotRect.width * 0.25;
      final result = DataZoomInside.zoomAt(
        pointerX: pointerX,
        plotRect: plotRect,
        start: 0,
        end: 100,
        deltaY: -100,
      );

      const anchoredValue = 25.0;
      final span = result.end - result.start;
      expect(span, lessThan(100));
      expect(
        (anchoredValue - result.start) / span,
        moreOrLessEquals(0.25, epsilon: 1e-9),
      );
      // factor = pow(1.1, -1): a 100% window shrinks to 90.91%.
      expect(result.start, moreOrLessEquals(25 - 0.25 * 100 / 1.1));
      expect(result.end, moreOrLessEquals(result.start + 100 / 1.1));
    });

    test('wheel down zooms out from a 20% window; wheel up zooms back in', () {
      final out = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: 40,
        end: 60,
        deltaY: 100,
      );
      expect(out.start, moreOrLessEquals(39));
      expect(out.end, moreOrLessEquals(61));
      expect(out.end - out.start, moreOrLessEquals(22));

      final back = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: out.start,
        end: out.end,
        deltaY: -100,
      );
      expect(back.start, moreOrLessEquals(40));
      expect(back.end, moreOrLessEquals(60));

      final still = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: 40,
        end: 60,
        deltaY: 0,
      );
      expect(still.start, 40);
      expect(still.end, 60);
    });

    test('span is clamped to 1%..100%', () {
      final tiny = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: 0,
        end: 100,
        deltaY: -10000,
      );
      expect(tiny.end - tiny.start, moreOrLessEquals(1));
      expect(tiny.start, moreOrLessEquals(49.5));
      expect(tiny.end, moreOrLessEquals(50.5));

      final full = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: 99.5,
        end: 100,
        deltaY: 10000,
      );
      expect(full.start, 0);
      expect(full.end, 100);
    });

    test('pointer at 0% / 100% keeps that edge anchored', () {
      final left = DataZoomInside.zoomAt(
        pointerX: plotRect.left,
        plotRect: plotRect,
        start: 20,
        end: 60,
        deltaY: -100,
      );
      expect(left.start, 20);
      expect(left.end, moreOrLessEquals(20 + 40 / 1.1));

      final right = DataZoomInside.zoomAt(
        pointerX: plotRect.right,
        plotRect: plotRect,
        start: 40,
        end: 80,
        deltaY: -100,
      );
      expect(right.end, 80);
      expect(right.start, moreOrLessEquals(80 - 40 / 1.1));

      // Pointers outside the plot are clamped to 0% / 100%.
      final outsideLeft = DataZoomInside.zoomAt(
        pointerX: plotRect.left - 100,
        plotRect: plotRect,
        start: 20,
        end: 60,
        deltaY: -100,
      );
      expect(outsideLeft, left);

      final outsideRight = DataZoomInside.zoomAt(
        pointerX: plotRect.right + 100,
        plotRect: plotRect,
        start: 40,
        end: 80,
        deltaY: -100,
      );
      expect(outsideRight, right);
    });

    test('hitting 0 / 100 shifts the window instead of shrinking the span', () {
      final left = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: 0,
        end: 20,
        deltaY: 100,
      );
      expect(left.start, 0);
      expect(left.end, moreOrLessEquals(22));

      final right = DataZoomInside.zoomAt(
        pointerX: centerX,
        plotRect: plotRect,
        start: 80,
        end: 100,
        deltaY: 100,
      );
      expect(right.start, moreOrLessEquals(78));
      expect(right.end, 100);
    });

    test('pan counts dx against the window span and tracks the pointer', () {
      // 20% window (40..60): dragging 25% of the plot width moves the window 5 points.
      final tracked = DataZoomInside.panBy(
        dx: 84,
        plotRect: plotRect,
        start: 40,
        end: 60,
      );
      expect(tracked.start, moreOrLessEquals(35));
      expect(tracked.end, moreOrLessEquals(55));

      // Dragging right (dx > 0) moves the window left; span 30 moves 7.5 points.
      final left = DataZoomInside.panBy(
        dx: 84,
        plotRect: plotRect,
        start: 20,
        end: 50,
      );
      expect(left.start, moreOrLessEquals(12.5));
      expect(left.end, moreOrLessEquals(42.5));

      final moved = DataZoomInside.panBy(
        dx: -84,
        plotRect: plotRect,
        start: 50,
        end: 70,
      );
      expect(moved.start, moreOrLessEquals(55));
      expect(moved.end, moreOrLessEquals(75));

      // Left boundary: span 20, dx 50% of the width -> moves 10 points, clamped back to 0..20.
      final leftBound = DataZoomInside.panBy(
        dx: 168,
        plotRect: plotRect,
        start: 5,
        end: 25,
      );
      expect(leftBound.start, 0);
      expect(leftBound.end, moreOrLessEquals(20));

      // Right boundary: span 20, dx 75% of the width -> moves 15 points, clamped back to 80..100.
      final rightBound = DataZoomInside.panBy(
        dx: -252,
        plotRect: plotRect,
        start: 70,
        end: 90,
      );
      expect(rightBound.start, moreOrLessEquals(80));
      expect(rightBound.end, 100);

      final full = DataZoomInside.panBy(
        dx: 42,
        plotRect: plotRect,
        start: 0,
        end: 100,
      );
      expect(full.start, 0);
      expect(full.end, 100);
    });

    test('y zoom / pan follow the non-inverse axis direction', () {
      final centerY = plotRect.top + plotRect.height / 2;
      final zoomed = DataZoomInside.zoomAtY(
        pointerY: centerY,
        plotRect: plotRect,
        start: 40,
        end: 60,
        deltaY: 100,
      );
      expect(zoomed.start, moreOrLessEquals(39));
      expect(zoomed.end, moreOrLessEquals(61));

      // Non-inverse: 0% is at the bottom. The pointer is at the top 25% -> anchor ratio t = 0.75,
      // and after zooming, axis value 75 is still at 75% of the window.
      final anchored = DataZoomInside.zoomAtY(
        pointerY: plotRect.top + plotRect.height * 0.25,
        plotRect: plotRect,
        start: 0,
        end: 100,
        deltaY: -100,
      );
      const anchoredValue = 75.0;
      final span = anchored.end - anchored.start;
      expect(
        (anchoredValue - anchored.start) / span,
        moreOrLessEquals(0.75, epsilon: 1e-9),
      );

      // 20% window: dragging down 25% of the plot height increases the window start by 5 (showing later values).
      final panned = DataZoomInside.panByY(
        dy: plotRect.height * 0.25,
        plotRect: plotRect,
        start: 40,
        end: 60,
      );
      expect(panned.start, moreOrLessEquals(45));
      expect(panned.end, moreOrLessEquals(65));

      // Dragging up (dy < 0) decreases the window start.
      final pannedUp = DataZoomInside.panByY(
        dy: -plotRect.height * 0.25,
        plotRect: plotRect,
        start: 40,
        end: 60,
      );
      expect(pannedUp.start, moreOrLessEquals(35));
      expect(pannedUp.end, moreOrLessEquals(55));

      // An illegal height returns as-is, never producing NaN.
      const zeroHeight = Rect.fromLTWH(48, 20, 336, 0);
      expect(
        DataZoomInside.zoomAtY(
          pointerY: centerY,
          plotRect: zeroHeight,
          start: 25,
          end: 75,
          deltaY: -100,
        ),
        (start: 25.0, end: 75.0),
      );
      expect(
        DataZoomInside.panByY(
          dy: 50,
          plotRect: zeroHeight,
          start: 25,
          end: 75,
        ),
        (start: 25.0, end: 75.0),
      );
    });

    test('y inverse flips the anchor and drag direction', () {
      // inverse: 0% is at the top, same direction as x. The pointer is at the top 25% -> t = 0.25.
      final anchored = DataZoomInside.zoomAtY(
        pointerY: plotRect.top + plotRect.height * 0.25,
        plotRect: plotRect,
        start: 0,
        end: 100,
        deltaY: -100,
        inverse: true,
      );
      const anchoredValue = 25.0;
      final span = anchored.end - anchored.start;
      expect(
        (anchoredValue - anchored.start) / span,
        moreOrLessEquals(0.25, epsilon: 1e-9),
      );

      // Dragging down decreases the window start (consistent with x's panBy).
      final panned = DataZoomInside.panByY(
        dy: plotRect.height * 0.25,
        plotRect: plotRect,
        start: 40,
        end: 60,
        inverse: true,
      );
      expect(panned.start, moreOrLessEquals(35));
      expect(panned.end, moreOrLessEquals(55));

      final pannedUp = DataZoomInside.panByY(
        dy: -plotRect.height * 0.25,
        plotRect: plotRect,
        start: 40,
        end: 60,
        inverse: true,
      );
      expect(pannedUp.start, moreOrLessEquals(45));
      expect(pannedUp.end, moreOrLessEquals(65));
    });

    test('degenerate geometry or non-finite input returns the range unchanged',
        () {
      const zeroWidth = Rect.fromLTWH(48, 20, 0, 248);
      expect(
        DataZoomInside.zoomAt(
          pointerX: 100,
          plotRect: zeroWidth,
          start: 25,
          end: 75,
          deltaY: -100,
        ),
        (start: 25.0, end: 75.0),
      );
      expect(
        DataZoomInside.panBy(
          dx: 50,
          plotRect: zeroWidth,
          start: 25,
          end: 75,
        ),
        (start: 25.0, end: 75.0),
      );
      expect(
        DataZoomInside.zoomAt(
          pointerX: double.nan,
          plotRect: plotRect,
          start: 25,
          end: 75,
          deltaY: -100,
        ),
        (start: 25.0, end: 75.0),
      );
      expect(
        DataZoomInside.zoomAt(
          pointerX: 100,
          plotRect: plotRect,
          start: 25,
          end: 75,
          deltaY: double.nan,
        ),
        (start: 25.0, end: 75.0),
      );
      expect(
        DataZoomInside.panBy(
          dx: double.nan,
          plotRect: plotRect,
          start: 25,
          end: 75,
        ),
        (start: 25.0, end: 75.0),
      );
    });

    test('invalid ranges are returned unchanged', () {
      void expectUnchanged(double start, double end) {
        expect(
          DataZoomInside.zoomAt(
            pointerX: centerX,
            plotRect: plotRect,
            start: start,
            end: end,
            deltaY: -100,
          ),
          (start: start, end: end),
        );
        expect(
          DataZoomInside.panBy(
            dx: 84,
            plotRect: plotRect,
            start: start,
            end: end,
          ),
          (start: start, end: end),
        );
      }

      expectUnchanged(-10, 50);
      expectUnchanged(50, 120);
      expectUnchanged(70, 30);
      expectUnchanged(50, 50);

      // NaN cannot join a record's == comparison; assert fields separately.
      final nanRange = DataZoomInside.panBy(
        dx: 84,
        plotRect: plotRect,
        start: double.nan,
        end: 100,
      );
      expect(nanRange.start.isNaN, isTrue);
      expect(nanRange.end, 100);
    });
  });
}
