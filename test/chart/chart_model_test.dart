import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/cartesian_coord.dart';
import 'package:echarts_flutter/src/series/bar_grid.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:echarts_flutter/src/theme/theme_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// Parsing contract for option -> `ChartModel`.
///
/// References: `.refs/echarts/src/model/Series.ts` (`getInitialData`),
/// `.refs/echarts/src/coord/axisDefault.ts` (single axis / array normalization).
///
/// **Invariants**: the parsing phase only produces data models and never touches pixels; unknown series types must throw,
/// silently degrading to an empty chart is not allowed.
void main() {
  group('axes normalization', () {
    test('single axis object becomes one-element list', () {
      final model = ChartModel.parse({
        'xAxis': {
          'type': 'category',
          'data': ['a', 'b']
        },
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'line',
            'data': [1, 2]
          },
        ],
      });

      expect(model.xAxes, hasLength(1));
      expect(model.yAxes, hasLength(1));
      expect(model.xAxes.single.type, AxisType.category);
      expect(model.xAxes.single.data, ['a', 'b']);
      expect(model.yAxes.single.type, AxisType.value);
    });

    test('axis arrays are preserved in order', () {
      final model = ChartModel.parse({
        'xAxis': [
          {
            'type': 'category',
            'data': ['a', 'b']
          },
          {'type': 'value'},
        ],
        'yAxis': [
          {'type': 'value', 'name': 'left'},
          {'type': 'value', 'name': 'right'},
        ],
        'series': [
          {
            'type': 'bar',
            'data': [1],
            'yAxisIndex': 1
          },
        ],
      });

      expect(model.xAxes, hasLength(2));
      expect(model.yAxes, hasLength(2));
      expect(model.xAxes[1].type, AxisType.value);
      expect(model.yAxes[0].name, 'left');
      expect(model.yAxes[1].name, 'right');
      expect(model.series.single.yAxisIndex, 1);
    });

    test('axis position / offset / gridIndex are parsed', () {
      final model = ChartModel.parse({
        'xAxis': [
          {
            'type': 'category',
            'data': ['a', 'b']
          },
          {'type': 'category', 'position': 'top', 'offset': 12},
        ],
        'yAxis': [
          {'type': 'value'},
          {
            'type': 'value',
            'position': 'right',
            'offset': '24',
            'gridIndex': 0,
          },
        ],
        'series': [
          {
            'type': 'line',
            'data': [1, 2]
          },
        ],
      });

      expect(model.xAxes[0].position, isNull);
      expect(model.xAxes[1].position, 'top');
      expect(model.xAxes[1].offset, 12);
      expect(model.yAxes[1].position, 'right');
      expect(model.yAxes[1].offset, 24);
      expect(model.yAxes[1].gridIndex, 0);
    });

    test('axis nameLocation / nameGap are parsed and center normalizes', () {
      final model = ChartModel.parse({
        'xAxis': {
          'type': 'category',
          'name': 'x',
          'nameLocation': 'start',
          'nameGap': 20,
        },
        'yAxis': {
          'type': 'value',
          'name': 'y',
          'nameLocation': 'center',
        },
        'series': [
          {
            'type': 'line',
            'data': [1]
          },
        ],
      });

      expect(model.xAxes.single.nameLocation, 'start');
      expect(model.xAxes.single.nameGap, 20);
      expect(model.yAxes.single.nameLocation, 'middle');
      expect(model.yAxes.single.nameGap, 15);
    });

    test('invalid position values fall back to auto placement', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category', 'position': 'left'},
        'yAxis': {'type': 'value', 'position': 'top'},
        'series': [
          {
            'type': 'line',
            'data': [1]
          },
        ],
      });

      expect(model.xAxes.single.position, isNull);
      expect(model.yAxes.single.position, isNull);
    });

    test('series gridIndex is parsed for multi-grid failure policy', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'gridIndex': 1,
            'data': [1]
          },
        ],
      });

      expect(model.series.single.gridIndex, 1);
    });

    test('category axis data is inferred from [name, value] series rows', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <Object?>[
              <Object?>['2019-10-10', 200],
              <Object?>['2019-10-11', 560],
            ],
          },
        ],
      });
      expect(model.xAxes.single.data, <Object?>['2019-10-10', '2019-10-11']);
    });

    test('missing axes fall back to category x and value y', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [1]
          },
        ],
      });

      expect(model.xAxes.single.type, AxisType.category);
      expect(model.yAxes.single.type, AxisType.value);
    });
  });

  group('series parsing', () {
    test('series array is parsed with zero defaults and raw option', () {
      final option = {
        'series': [
          {
            'type': 'line',
            'name': 'A',
            'data': [1, 2]
          },
          {
            'type': 'bar',
            'data': [3],
            'xAxisIndex': 1,
            'stack': 'total'
          },
        ],
      };
      final model = ChartModel.parse(option);

      expect(model.series, hasLength(2));

      final line = model.series[0];
      expect(line.type, 'line');
      expect(line.name, 'A');
      expect(line.xAxisIndex, 0);
      expect(line.yAxisIndex, 0);
      expect(line.data, [1, 2]);
      expect(line.stack, isNull);
      expect(line.stackKey, isNull);
      expect(line.raw, same((option['series'] as List).first));

      final bar = model.series[1];
      expect(bar.xAxisIndex, 1);
      expect(bar.data, [3]);
      expect(bar.stack, 'total');
      expect(bar.stackKey, 'total');
    });

    test('missing data defaults to empty list', () {
      final model = ChartModel.parse({
        'series': [
          {'type': 'pie'},
        ],
      });
      expect(model.series.single.data, isEmpty);
      expect(model.series.single.numericValues, isEmpty);
    });

    test('unknown series type throws UnsupportedSeriesException', () {
      expect(
        () => ChartModel.parse({
          'series': [
            {'type': 'sunburst'},
          ],
        }),
        throwsA(
          isA<UnsupportedSeriesException>()
              .having((e) => e.type, 'type', 'sunburst'),
        ),
      );
    });

    test('missing series type throws ArgumentError', () {
      expect(
        () => ChartModel.parse({
          'series': [
            {
              'data': [1]
            },
          ],
        }),
        throwsArgumentError,
      );
    });

    test('a single-object series is accepted like ECharts', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <String, dynamic>{
          'type': 'line',
          'data': <num>[1],
        },
      });
      expect(model.series, hasLength(1));
      expect(model.series.single.type, 'line');
    });

    test('non-list / non-map series throws ArgumentError', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{'series': 'not-a-list'}),
        throwsArgumentError,
      );
    });
  });

  group('data unwrapping', () {
    test('num, [x, y], and Map value unwrap to y values', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'value'},
        'series': [
          {
            'type': 'scatter',
            'data': [
              5,
              [3, 120],
              {'value': 7, 'name': 'p'},
            ],
          },
        ],
      });

      expect(model.series.single.numericValues, [5, 120, 7]);
    });

    test('null and dash are missing values', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [
              1,
              null,
              '-',
              [2, 4],
            ],
          },
        ],
      });

      expect(model.series.single.numericValues, [1, null, null, 4]);
    });

    test('missing y in [x, null] stays null instead of falling back to x', () {
      final series = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [
              [2, null],
              [3, 9],
            ],
          },
        ],
      }).series.single;

      expect(series.numericValues, [null, 9]);
      expect(series.xValues, [2, 3]);
    });

    test('heatmap value is the third component', () {
      final series = ChartModel.parse({
        'series': [
          {
            'type': 'heatmap',
            'data': [
              [0, 1, 5],
              [1, 2, '-'],
            ],
          },
        ],
      }).series.single;

      // `[x, y, null]` is a hole; it must not fall back to y (2) or x (1).
      expect(series.numericValues, [5, null]);
      expect(series.valueIndex, 2);
    });

    test('candlestick exposes close for labels and low/high for extents', () {
      final series = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'candlestick',
            'data': [
              [10, 12, 8, 15],
              [12, 11, 9, 14],
            ],
          },
        ],
      }).series.single;

      expect(series.numericValues, [12, 11]);
      expect(series.valueAt(0), 12);
      expect(series.valueAt(9), isNull);
      expect(series.lowValues, [8, 9]);
      expect(series.highValues, [15, 14]);
    });

    test('Map value recurses into the item shape', () {
      final series = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [
              {
                'value': [1, 7],
              },
            ],
          },
        ],
      }).series.single;

      expect(series.numericValues, [7]);
    });
  });

  group('extents', () {
    test('empty series list yields [0, 1]', () {
      final model = ChartModel.parse({'series': <Object?>[]});

      expect(model.xExtents, [(min: 0, max: 1)]);
      expect(model.yExtents, [(min: 0, max: 1)]);
    });

    test('non-cartesian series do not contribute to extents', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'pie',
            'data': [
              {'value': 100, 'name': 'a'},
              {'value': 300, 'name': 'b'},
            ],
          },
        ],
      });

      expect(model.xExtents, [(min: 0, max: 1)]);
      expect(model.yExtents, [(min: 0, max: 1)]);
    });

    test('[x, y] feeds both x and y extents', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'value'},
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'scatter',
            'data': [
              [3, 120],
              [7, 200],
            ],
          },
        ],
      });

      // Two value axes: x takes component 0, y takes component 1; both are value axes, with a 0 baseline added.
      expect(model.xExtents.single, (min: 0, max: 7));
      expect(model.yExtents.single, (min: 0, max: 200));
    });

    test('category x extent is the index range', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'line',
            'data': [10, 20, 30],
          },
        ],
      });

      expect(model.xExtents.single, (min: 0, max: 2));
      expect(model.yExtents.single, (min: 0, max: 30));
    });

    test('horizontal bar puts the value on x and the category on y', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'value'},
        'yAxis': {
          'type': 'category',
          'data': ['a', 'b'],
        },
        'series': [
          {
            'type': 'bar',
            'data': [100, 200],
          },
        ],
      });

      // Horizontal bars: x is numeric (0..200), y is the category index (0..1).
      expect(model.xExtents.single, (min: 0, max: 200));
      expect(model.yExtents.single, (min: 0, max: 1));
    });

    test('horizontal stacked bars accumulate the stack on the x extent', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'value'},
        'yAxis': {
          'type': 'category',
          'data': ['a', 'b', 'c'],
        },
        'series': [
          {
            'type': 'bar',
            'stack': 'total',
            'data': [1, 2, 3],
          },
          {
            'type': 'bar',
            'stack': 'total',
            'data': [4, 5, 6],
          },
        ],
      });

      // The second segment's vertices are 1+4 / 2+5 / 3+6 = 5 / 7 / 9; the x range must cover 9,
      // computing from raw values only would give 6, and the rightmost bar segment would be drawn outside the plot.
      expect(model.xExtents.single, (min: 0, max: 9));
    });

    test('vertical bar keeps the category on x', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'bar',
            'data': [100],
          },
        ],
      });

      expect(model.xExtents.single, (min: 0, max: 0));
      expect(model.yExtents.single, (min: 0, max: 100));
    });

    test('value axis includes zero for positive data', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [40, 60],
          },
        ],
      });

      expect(model.yExtents.single, (min: 0, max: 60));
    });

    test('value axis with negative data still includes zero', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [-10, -4],
          },
        ],
      });

      expect(model.yExtents.single, (min: -10, max: 0));
    });

    test('log axis does not include zero', () {
      final model = ChartModel.parse({
        'yAxis': {'type': 'log'},
        'series': [
          {
            'type': 'line',
            'data': [10, 1000],
          },
        ],
      });

      expect(model.yExtents.single, (min: 10, max: 1000));
    });

    test('candlestick extent spans low..high, not the close', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'candlestick',
            'data': [
              [-1, -2, -5, -3],
            ],
          },
        ],
      });

      // The trailing value is -3 (high); taking close only would give -2, taking low gives -5.
      expect(model.yExtents.single, (min: -5, max: 0));
    });

    test('heatmap y axis reads the y component, not the cell value', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'heatmap',
            'data': [
              [0, 3, 5],
            ],
          },
        ],
      });

      // The axis role takes component 1 (y = 3); component 2 (color value 5) does not join the range.
      expect(model.yExtents.single, (min: 0, max: 3));
    });

    test('heatmap numeric axes cover the coordinate range, not the values', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'value'},
        'yAxis': {'type': 'value'},
        'series': [
          {
            'type': 'heatmap',
            'data': [
              [0, 10, 5],
              [1, 20, 7],
            ],
          },
        ],
      });

      // x = 0..1, y = 10..20 (value axes add a 0 baseline); color values 5 / 7 enter no axis.
      expect(model.xExtents.single, (min: 0, max: 1));
      expect(model.yExtents.single, (min: 0, max: 20));
    });

    test('stacked series accumulate per dataIndex', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'bar',
            'stack': 't',
            'data': [10, 20, 30]
          },
          {
            'type': 'bar',
            'stack': 't',
            'data': [5, 5, 5]
          },
          {
            'type': 'bar',
            'data': [100]
          },
        ],
      });

      // Stacked group 0..35; the non-stacked 100 also enters the same axis range.
      expect(model.yExtents.single, (min: 0, max: 100));
    });

    test('stacked totals include the zero baseline', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'bar',
            'stack': 't',
            'data': [10, 20, 30]
          },
          {
            'type': 'bar',
            'stack': 't',
            'data': [5, 5, 5]
          },
        ],
      });

      expect(model.yExtents.single, (min: 0, max: 35));
    });

    test('stacked totals dominate extents even when every series is small', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'line',
            'stack': 't',
            'data': [1, 2]
          },
          {
            'type': 'line',
            'stack': 't',
            'data': [3, 4]
          },
        ],
      });

      // Vertices peak at 6; taking only the single-series extreme (4) would draw the second segment outside the plot.
      expect(model.yExtents.single, (min: 0, max: 6));
    });

    test('samesign restarts the stack when the sign flips', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'line',
            'stack': 't',
            'data': [10]
          },
          {
            'type': 'line',
            'stack': 't',
            'data': [-5]
          },
          {
            'type': 'line',
            'stack': 't',
            'data': [20]
          },
        ],
      });

      // -5 starts a new negative segment; +20 stacks back onto +10 -> 30. Ignoring signs would give max 25.
      expect(model.yExtents.single, (min: -5, max: 30));
    });

    test('samesign keeps positive and negative stacks apart', () {
      final model = ChartModel.parse({
        'xAxis': {'type': 'category'},
        'series': [
          {
            'type': 'bar',
            'stack': 't',
            'data': [10, -20]
          },
          {
            'type': 'bar',
            'stack': 't',
            'data': [-5, -5]
          },
        ],
      });

      // dataIndex 0: +10 / -5; dataIndex 1: -20 / -5 -> -25.
      expect(model.yExtents.single, (min: -25, max: 10));
    });

    test('extents are per axis index', () {
      final model = ChartModel.parse({
        'yAxis': [
          {'type': 'value'},
          {'type': 'value'},
        ],
        'series': [
          {
            'type': 'line',
            'data': [1, 2]
          },
          {
            'type': 'line',
            'data': [100],
            'yAxisIndex': 1
          },
        ],
      });

      expect(model.yExtents, [
        (min: 0, max: 2),
        (min: 0, max: 100),
      ]);
    });

    test('same stack name accumulates globally across y axes', () {
      final model = ChartModel.parse({
        'xAxis': {
          'type': 'category',
          'data': ['a'],
        },
        'yAxis': [
          {'type': 'value'},
          {'type': 'value', 'position': 'right'},
        ],
        'series': [
          {
            'type': 'bar',
            'stack': 'total',
            'data': [10],
          },
          {
            'type': 'bar',
            'stack': 'total',
            'yAxisIndex': 1,
            'data': [5],
          },
        ],
      });

      // ECharts dataStack accumulates globally by stack name: the second series' baseline is the first series' 10.
      expect(model.yExtents, [
        (min: 0, max: 10),
        (min: 0, max: 15),
      ]);
    });

    test('missing values are ignored by extents', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [null, '-', 4],
          },
        ],
      });

      expect(model.yExtents.single, (min: 0, max: 4));
    });

    test('extents are cached instead of rescanned per access', () {
      final model = ChartModel.parse({
        'series': [
          {
            'type': 'line',
            'data': [1, 2],
          },
        ],
      });

      expect(identical(model.xExtents, model.xExtents), isTrue);
      expect(identical(model.yExtents, model.yExtents), isTrue);
    });
  });

  group('stack accumulator', () {
    test('baseFor returns the samesign predecessor totals', () {
      final stack = StackAccumulator('s');
      expect(stack.baseFor(<num?>[1, 2]), <num?>[null, null]);

      stack.push(<num?>[1, 2]);
      expect(stack.baseFor(<num?>[3, 4]), <num?>[1, 2]);

      stack.push(<num?>[3, 4]);
      expect(stack.positive, <num?>[4, 6]);
    });

    test('baseFor is an immutable copy', () {
      final stack = StackAccumulator('s')..push(<num?>[1]);
      final base = stack.baseFor(<num?>[2]);

      expect(base, <num?>[1]);
      expect(() => base[0] = 9, throwsUnsupportedError);
    });

    test('mixed signs keep one chain per sign', () {
      final stack = StackAccumulator('s')
        ..push(<num?>[10])
        ..push(<num?>[-5])
        ..push(<num?>[20]);

      expect(stack.positive, <num?>[30]);
      expect(stack.negative, <num?>[-5]);
    });

    test('null is a breakpoint and does not join the chain', () {
      final stack = StackAccumulator('s')..push(<num?>[null, 3]);

      expect(stack.baseFor(<num?>[1, 1]), <num?>[null, 3]);
      expect(stack.positive, <num?>[null, 3]);
    });
  });

  group('time axis defaults', () {
    ChartModel timeModel({
      Object? useUTC,
      Map<String, dynamic> xAxis = const <String, dynamic>{'type': 'time'},
    }) {
      return ChartModel.parse(<String, dynamic>{
        if (useUTC != null) 'useUTC': useUTC,
        'xAxis': xAxis,
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <Object?>[
              <Object?>['2015-01-02', 1],
              <Object?>['2015-01-03', 2],
            ],
          },
        ],
      });
    }

    test('splitNumber defaults to 6 and explicit value still wins', () {
      expect(timeModel().xAxes.single.splitNumber, 6);
      final explicit = timeModel(
        xAxis: <String, dynamic>{'type': 'time', 'splitNumber': 3},
      );
      expect(explicit.xAxes.single.splitNumber, 3);
    });

    test('useUTC defaults to false and parses loose dates in local time', () {
      final model = timeModel();
      expect(model.xAxes.single.useUTC, isFalse);
      final value = model.series.single
          .timeValues(useUTC: model.xAxes.single.useUTC)
          .first;
      expect(value, DateTime(2015, 1, 2).millisecondsSinceEpoch.toDouble());
    });

    test('top-level useUTC true parses loose dates as UTC', () {
      final model = timeModel(
        useUTC: true,
        xAxis: <String, dynamic>{
          'type': 'time',
          'min': '2015-01-01',
          'max': '2015-01-10',
        },
      );
      expect(model.xAxes.single.useUTC, isTrue);
      expect(
        model.xAxes.single.min,
        DateTime.utc(2015, 1, 1).millisecondsSinceEpoch.toDouble(),
      );
      expect(
        model.xAxes.single.max,
        DateTime.utc(2015, 1, 10).millisecondsSinceEpoch.toDouble(),
      );
      final value = model.series.single
          .timeValues(useUTC: model.xAxes.single.useUTC)
          .first;
      expect(value, DateTime.utc(2015, 1, 2).millisecondsSinceEpoch.toDouble());
    });

    test('axis-level useUTC overrides the top-level default', () {
      final localOverride = timeModel(
        useUTC: true,
        xAxis: <String, dynamic>{'type': 'time', 'useUTC': false},
      );
      expect(localOverride.xAxes.single.useUTC, isFalse);
      expect(
        localOverride.series.single
            .timeValues(useUTC: localOverride.xAxes.single.useUTC)
            .first,
        DateTime(2015, 1, 2).millisecondsSinceEpoch.toDouble(),
      );

      final utcOverride = timeModel(
        xAxis: <String, dynamic>{'type': 'time', 'useUTC': true},
      );
      expect(utcOverride.xAxes.single.useUTC, isTrue);
      expect(
        utcOverride.series.single
            .timeValues(useUTC: utcOverride.xAxes.single.useUTC)
            .first,
        DateTime.utc(2015, 1, 2).millisecondsSinceEpoch.toDouble(),
      );
    });

    test('reduced loose dates (year / year-month) respect useUTC', () {
      ChartModel reduced(Object? useUTC) => ChartModel.parse(<String, dynamic>{
            if (useUTC != null) 'useUTC': useUTC,
            'xAxis': <String, dynamic>{'type': 'time'},
            'yAxis': <String, dynamic>{'type': 'value'},
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'line',
                'data': <Object?>[
                  <Object?>['2015-01', 1],
                  <Object?>['2015', 2],
                ],
              },
            ],
          });

      final utc = reduced(true);
      expect(
        utc.series.single.timeValues(useUTC: true),
        <num?>[
          DateTime.utc(2015, 1, 1).millisecondsSinceEpoch.toDouble(),
          DateTime.utc(2015, 1, 1).millisecondsSinceEpoch.toDouble(),
        ],
      );
      final local = reduced(null);
      expect(
        local.series.single.timeValues(useUTC: false),
        <num?>[
          DateTime(2015, 1, 1).millisecondsSinceEpoch.toDouble(),
          DateTime(2015, 1, 1).millisecondsSinceEpoch.toDouble(),
        ],
      );
    });

    test('ISO strings with a zone are unaffected by useUTC', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'time'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <Object?>[
              <Object?>['2015-01-02T03:04:05Z', 1],
            ],
          },
        ],
      });
      expect(
        model.series.single.timeValues(useUTC: false).single,
        DateTime.utc(2015, 1, 2, 3, 4, 5).millisecondsSinceEpoch.toDouble(),
      );
      expect(
        model.series.single.timeValues(useUTC: true).single,
        DateTime.utc(2015, 1, 2, 3, 4, 5).millisecondsSinceEpoch.toDouble(),
      );
    });
  });

  group('axis type inference (ECharts getAxisType)', () {
    CartesainCoord coordOf(ChartModel model) => CartesainCoord(
          plotRect: const Rect.fromLTWH(0, 0, 100, 100),
          xAxis: model.xAxes.single,
          yAxis: model.yAxes.single,
          xMin: 0,
          xMax: 1,
          yMin: 0,
          yMax: 1,
        );

    test('yAxis.data without type becomes category and bars turn horizontal',
        () {
      // `.refs/echarts/src/coord/axisModelCreator.ts`:
      // `option.type || (option.data ? 'category' : 'value')`.
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{},
        'yAxis': <String, dynamic>{
          'data': <String>['reindeer', 'ship'],
        },
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[10, 20],
          },
        ],
      });

      expect(model.xAxes.single.type, AxisType.value);
      expect(model.yAxes.single.type, AxisType.category);
      expect(BarGrid.isHorizontal(coordOf(model)), isTrue);
      // For horizontal bars the numeric range lands on x; the category axis does not join the numeric extent.
      final extent = model.xExtents.single;
      expect(extent.min, 0);
      expect(extent.max, 20);
    });

    test('xAxis.data without type becomes category (declaration order intact)',
        () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'data': <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2],
          },
        ],
      });

      expect(model.xAxes.single.type, AxisType.category);
      expect(model.xAxes.single.data, <String>['a', 'b']);
      expect(model.yAxes.single.type, AxisType.value);
      expect(BarGrid.isHorizontal(coordOf(model)), isFalse);
    });

    test('declared axes without data default to value', () {
      // The ECharts 6.1 scatter example writes `xAxis: {}`, which actually lands as a value axis.
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'scatter',
            'data': <Object?>[
              <num>[1, 2],
            ],
          },
        ],
      });

      expect(model.xAxes.single.type, AxisType.value);
      expect(model.yAxes.single.type, AxisType.value);
    });

    test('explicit type: value wins over declared data', () {
      final model = ChartModel.parse(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'value',
          'data': <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'scatter',
            'data': <Object?>[
              <num>[1, 2],
            ],
          },
        ],
      });

      expect(model.xAxes.single.type, AxisType.value);
      expect(model.xAxes.single.data, <String>['a', 'b']);
    });

    test('EX-pictorialBar-vehicle: data-bearing yAxis is category, xAxis value',
        () {
      final raw = jsonDecode(
        File('example/assets/options/EX-pictorialBar-vehicle.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      final model = ChartModel.parse(raw);

      expect(model.yAxes.single.type, AxisType.category);
      expect(model.yAxes.single.data, hasLength(5));
      expect(model.xAxes.single.type, AxisType.value);
      expect(BarGrid.isHorizontal(coordOf(model)), isTrue);

      // Same family: a dataless xAxis in dataset / line examples must also be value.
      for (final id in <String>['EX-dataset-encode0', 'EX-line-function']) {
        final option = jsonDecode(
          File('example/assets/options/$id.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final parsed = ChartModel.parse(option);
        expect(
          parsed.xAxes.every((axis) => axis.type == AxisType.value),
          isTrue,
          reason: '$id xAxes should be value',
        );
      }
    });
  });

  group('series context', () {
    test('holds the frozen SP1/SP2 collaborators', () {
      final coord = CartesainCoord(
        plotRect: const Rect.fromLTWH(0, 0, 100, 100),
        xAxis: const AxisModel(type: AxisType.category, data: ['a']),
        yAxis: const AxisModel(type: AxisType.value),
        xMin: 0,
        xMax: 0,
        yMin: 0,
        yMax: 10,
      );
      final context = SeriesContext(
        model: ChartModel.parse({
          'series': [
            {
              'type': 'line',
              'data': [1]
            },
          ],
        }).series.single,
        cartesian: coord,
        theme: ThemeModel.light,
        resolved: resolveTheme(),
        measurer: TextMeasurer(),
        plotRect: coord.plotRect,
      );

      expect(context.model.type, 'line');
      expect(context.cartesian, same(coord));
      expect(context.polar, isNull);
      expect(context.radar, isNull);
      expect(context.plotRect, coord.plotRect);
    });
  });
}
