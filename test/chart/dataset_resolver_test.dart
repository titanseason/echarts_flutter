// ignore_for_file: prefer_const_literals_to_create_immutables

import 'dart:ui' show Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/dataset_resolver.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Contract tests for the `dataset` subset.
///
/// Official examples (from `example/assets/official/options/`):
/// - `dataset-simple0`: 2D array + header first row + default column assignment
/// - `dataset-simple1`: object array + dimensions
/// - `dataset-encode0`: explicit encode + horizontal bars (y category)
/// - `dataset-default`: pie default encode / explicit encode
/// - `dataset-series-layout-by`: seriesLayoutBy row / column
/// - `dataset-link`: one dataset consumed by both a row-layout line and a column-layout pie
/// - `data-transform-sort-bar`: sort transform
/// - `data-transform-filter`: id / fromDatasetId / filter transform
/// - `data-transform-multiple-pie`: multiple filter transforms split the flow
void main() {
  group('official dataset examples', () {
    test('dataset-simple0: 2D array + first-row header assigned by column', () {
      final option = _simple0Option();
      final model = ChartModel.parse(option);

      expect(model.xAxes.single.type, AxisType.category);
      expect(model.xAxes.single.data, <String>[
        'Matcha Latte',
        'Milk Tea',
        'Cheese Cocoa',
        'Walnut Brownie',
      ]);
      expect(model.series, hasLength(3));
      expect(model.series.map((item) => item.name), <String>[
        '2015',
        '2016',
        '2017',
      ]);
      expect(model.series[0].numericValues, <num>[43.3, 83.1, 86.4, 72.4]);
      expect(model.series[1].numericValues, <num>[85.8, 73.4, 65.2, 53.9]);
      expect(model.series[2].numericValues, <num>[93.7, 55.1, 82.5, 39.1]);
      expect(model.series[0].dataNameAt(0), 'Matcha Latte');
    });

    test('dataset-simple1: object array + dimensions', () {
      final model = ChartModel.parse(_simple1Option());

      expect(model.xAxes.single.data, hasLength(4));
      expect(model.series, hasLength(3));
      expect(model.series[0].numericValues, <num>[43.3, 83.1, 86.4, 72.4]);
      expect(model.series[1].numericValues, <num>[85.8, 73.4, 65.2, 53.9]);
      expect(model.series[2].numericValues, <num>[93.7, 55.1, 82.5, 39.1]);
      expect(model.series[0].dataNameAt(1), 'Milk Tea');
    });

    test('dataset-encode0: explicit encode drives horizontal bars and the category axis', () {
      final model = ChartModel.parse(_encode0Option());

      expect(model.xAxes.single.type, AxisType.value);
      expect(model.yAxes.single.type, AxisType.category);
      expect(model.yAxes.single.data, <String>[
        'Matcha Latte',
        'Milk Tea',
        'Cheese Cocoa',
        'Cheese Brownie',
        'Matcha Cocoa',
        'Tea',
        'Orange Juice',
        'Lemon Juice',
        'Walnut Brownie',
      ]);
      final series = model.series.single;
      expect(series.numericValues, <num>[
        58212,
        78254,
        41032,
        12755,
        20145,
        79146,
        91852,
        101852,
        20112,
      ]);
      expect(series.dataNameAt(0), 'Matcha Latte');
    });

    test('dataset-encode0: the source column referenced by visualMap stays in datasetValueAt', () {
      final model = ChartModel.parse(_encode0Option());
      final series = model.series.single;

      // `visualMap.dimension: 0` -> the `score` column: the materialized data has only
      // `[product, amount]`; source columns are read through internal metadata.
      expect(series.datasetMeta, isNotNull);
      expect(series.datasetDimensionIndex(0), 0);
      expect(series.datasetDimensionIndex('score'), 0);
      expect(series.datasetDimensionIndex('0'), 0);
      expect(series.datasetValueAt(0, 0), 89.3);
      expect(series.datasetValueAt(8, 0), 32.7);
      expect(series.datasetValueAt(0, 'score'), 89.3);

      // Non-numeric columns / out-of-range dimensions / out-of-range rows are all null, never throwing.
      expect(series.datasetValueAt(0, 'product'), isNull);
      expect(series.datasetValueAt(0, 99), isNull);
      expect(series.datasetValueAt(0, -1), isNull);
      expect(series.datasetValueAt(99, 0), isNull);
      expect(series.datasetDimensionIndex('missing'), isNull);
    });

    test('dataset without visualMap writes no internal metadata (zero overhead)', () {
      final model = ChartModel.parse(_simple0Option());
      final series = model.series.first;

      expect(series.datasetMeta, isNull);
      // Ordinary rows still yield components by position: component 1 of `[category, value]` is the value.
      expect(series.datasetValueAt(0, 1), 43.3);
      expect(series.datasetValueAt(0, 0), isNull);
      // The default dimension degrades to the row's trailing component.
      expect(series.datasetValueAt(0, null), 43.3);
    });

    test('dataset-default: pie default encode mixed with explicit encode', () {
      final model = ChartModel.parse(_defaultOption());

      expect(model.series, hasLength(4));
      expect(model.series[0].numericValues, <num>[86.5, 41.1, 24.1, 55.2]);
      expect(model.series[1].numericValues, <num>[92.1, 30.4, 67.2, 67.1]);
      expect(model.series[2].numericValues, <num>[85.7, 65.1, 79.5, 69.2]);
      expect(model.series[3].numericValues, <num>[83.1, 53.3, 86.4, 72.4]);
      expect(model.series[0].dataNameAt(0), 'Milk Tea');
      expect(model.series[1].dataNameAt(0), 'Milk Tea');
      expect(model.series[0].data.first, isA<Map>());
    });

    test('dataset-series-layout-by: one source consumed by row and by column at the same time', () {
      final model = ChartModel.parse(_layoutByOption());

      expect(model.series, hasLength(7));
      // First three: seriesLayoutBy: 'row', each row is one series.
      expect(model.series[0].name, 'Matcha Latte');
      expect(model.series[0].numericValues, <num>[41.1, 30.4, 65.1, 53.3]);
      expect(model.series[1].name, 'Milk Tea');
      expect(model.series[1].numericValues, <num>[86.5, 92.1, 85.7, 83.1]);
      expect(model.xAxes[0].data, <String>['2012', '2013', '2014', '2015']);
      // Last four: default column, the first column is the shared category axis.
      expect(model.series[3].name, '2012');
      expect(model.series[3].numericValues, <num>[41.1, 86.5, 24.1]);
      expect(model.xAxes[1].data, <String>[
        'Matcha Latte',
        'Milk Tea',
        'Cheese Cocoa',
      ]);
    });

    test('candlestick: default encode takes x + open/close/lowest/highest columns', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['date', 'open', 'close', 'lowest', 'highest'],
            <Object?>['d1', 10, 12, 9, 13],
            <Object?>['d2', 20, 18, 17, 22],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{'type': 'candlestick'},
        ],
      };

      final model = ChartModel.parse(option);
      final series = model.series.single;
      expect(model.xAxes.single.data, <String>['d1', 'd2']);
      expect(series.numericValues, <num>[12, 18]);
      expect(series.lowValues, <num>[9, 17]);
      expect(series.highValues, <num>[13, 22]);
      expect(series.dataNameAt(0), 'd1');
    });

    test('dataset-link: row line + column pie share a dataset', () {
      final model = ChartModel.parse(_linkOption());

      expect(model.series, hasLength(5));
      expect(model.series[0].name, 'Milk Tea');
      expect(
        model.series[0].numericValues,
        <num>[56.5, 82.1, 88.7, 70.1, 53.4, 85.1],
      );
      expect(model.series[3].name, 'Walnut Brownie');
      expect(
        model.series[3].numericValues,
        <num>[25.2, 37.1, 41.2, 18, 33.9, 49.1],
      );
      expect(model.xAxes[0].data, <String>[
        '2012',
        '2013',
        '2014',
        '2015',
        '2016',
        '2017',
      ]);
      final pie = model.series[4];
      expect(pie.numericValues, <num>[56.5, 51.1, 40.1, 25.2]);
      expect(pie.dataNameAt(0), 'Milk Tea');
    });
  });

  group('dataset transform', () {
    test('sort: descending by a numeric column, category axis reordered together', () {
      final model = ChartModel.parse(_sortOption());
      final series = model.series.single;

      expect(series.numericValues, <num?>[
        366,
        351,
        318,
        314,
        287,
        253,
        219,
        165,
        null,
      ]);
      expect(model.xAxes.single.data, <String>[
        'Han Meimei',
        'Zhao Qian',
        'Böhm Fuchs',
        'Hannah Krause',
        'Jasmin Krause ',
        'Karle Neumann',
        'Li Lei',
        'Mia Neumann',
        'Adrian Groß',
      ]);
      expect(series.dataNameAt(0), 'Han Meimei');
    });

    test('filter: and + gte/= conditions, dimension name lookup', () {
      final model = ChartModel.parse(_filterOption());
      final series = model.series.single;

      expect(series.numericValues, <num>[100, 200]);
      expect(model.xAxes.single.data, <num>[1950, 1960]);
      // Explicit encode without seriesName: ECharts generates no default encode and does not auto-name.
      expect(series.name, isNull);
    });

    test('fromDatasetIndex chained transforms: filter -> sort', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>['name', 'value'],
              <Object?>['a', 1],
              <Object?>['b', 3],
              <Object?>['c', 2],
            ],
          },
          <String, dynamic>{
            'fromDatasetIndex': 0,
            'transform': <String, dynamic>{
              'type': 'filter',
              'config': <String, dynamic>{'dimension': 'value', 'gte': 2},
            },
          },
          <String, dynamic>{
            'fromDatasetIndex': 1,
            'transform': <String, dynamic>{
              'type': 'sort',
              'config': <String, dynamic>{
                'dimension': 'value',
                'order': 'desc',
              },
            },
          },
        ],
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'datasetIndex': 2,
            'encode': <String, dynamic>{'x': 'name', 'y': 'value'},
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.numericValues, <num>[3, 2]);
      expect(model.xAxes.single.data, <String>['b', 'c']);
    });

    test('multiple filter datasets split into multiple pies', () {
      final model = ChartModel.parse(_multiplePieOption());

      expect(model.series, hasLength(3));
      expect(model.series[0].numericValues, <num>[123, 231, 235, 341, 122]);
      expect(model.series[1].numericValues, <num>[143, 201, 255, 241, 102]);
      expect(model.series[2].numericValues, <num>[153, 181, 395, 281, 92]);
      expect(model.series[0].dataNameAt(0), 'Cake');
    });

    test('sort / filter parser: trim / number', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'sourceHeader': false,
            'dimensions': <String>['name', 'value'],
            'source': <Object?>[
              <Object?>[' B ', ' 2 '],
              <Object?>[' a ', '10'],
              <Object?>[' C ', '1'],
            ],
          },
          <String, dynamic>{
            'transform': <Object?>[
              <String, dynamic>{
                'type': 'filter',
                'config': <String, dynamic>{
                  'dimension': 'value',
                  'parser': 'number',
                  'gte': 2,
                },
              },
              <String, dynamic>{
                'type': 'sort',
                'config': <String, dynamic>{
                  'dimension': 'value',
                  'order': 'desc',
                  'parser': 'number',
                },
              },
            ],
          },
        ],
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'datasetIndex': 1,
            'encode': <String, dynamic>{'x': 'name', 'y': 'value'},
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.numericValues, <num>[10, 2]);
      expect(model.xAxes.single.data, <String>[' a ', ' B ']);
    });

    test('an unreferenced unsupported transform does not affect dataset 0', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>[1, 2],
              <Object?>[3, 4],
            ],
          },
          <String, dynamic>{
            'transform': <String, dynamic>{'type': 'ecStat:histogram'},
          },
        ],
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter'},
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.numericValues, <num>[2, 4]);
    });
  });

  group('boundaries and errors', () {
    test('dataset explicitly rejects horizontal line / scatter (row order is [category, value])', () {
      // The dataset resolver's horizontal rows are fixed "category first, value last", while line /
      // scatter reads rows by [x, y] dimensions: category names become x values, numbers become category indices.
      // This is a known gap in the dataset subset; it now fails explicitly instead of drawing wrong (round 2).
      Map<String, dynamic> optionWith(String type) => <String, dynamic>{
            'dataset': <String, dynamic>{
              'source': <Object?>[
                <Object?>['product', 'amount'],
                <Object?>['A', 20],
                <Object?>['B', 10],
              ],
            },
            'xAxis': <String, dynamic>{},
            'yAxis': <String, dynamic>{'type': 'category'},
            'series': <Object?>[
              <String, dynamic>{'type': type},
            ],
          };

      for (final String type in <String>['line', 'scatter']) {
        expect(
          () => ChartModel.parse(optionWith(type)),
          throwsA(
            isA<UnsupportedError>().having(
              (UnsupportedError error) => error.message,
              'message',
              allOf(contains('horizontal'), contains('[value, category]')),
            ),
          ),
          reason: type,
        );
      }

      // Horizontal bar still works (row order matches its value convention).
      expect(
          ChartModel.parse(optionWith('bar')).series.single.data, isNotEmpty);

      // Series with their own series.data do not consume the dataset and are unaffected.
      final ownData = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['product', 'amount'],
            <Object?>['A', 20],
          ],
        },
        'xAxis': <String, dynamic>{},
        'yAxis': <String, dynamic>{'type': 'category'},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'line',
            'data': <Object?>[
              <num>[5, 0],
            ],
          },
        ],
      };
      expect(ChartModel.parse(ownData).series.single.data, hasLength(1));
    });

    test('an unsupported transform explicitly throws UnsupportedError', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>[1, 2],
            ],
          },
          <String, dynamic>{
            'transform': <String, dynamic>{'type': 'ecStat:histogram'},
          },
        ],
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter', 'datasetIndex': 1},
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message,
            'message',
            contains('ecStat:histogram'),
          ),
        ),
      );
    });

    test('fromTransformResult is explicitly rejected', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>[1, 2],
            ],
          },
          <String, dynamic>{'fromDatasetIndex': 0, 'fromTransformResult': 1},
        ],
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter', 'datasetIndex': 1},
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('transform + seriesLayoutBy: row throws UnsupportedError', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>['name', 'value'],
              <Object?>['a', 1],
            ],
          },
          <String, dynamic>{
            'transform': <String, dynamic>{
              'type': 'filter',
              'config': <String, dynamic>{'dimension': 'value', 'gte': 1},
            },
          },
        ],
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'datasetIndex': 1,
            'seriesLayoutBy': 'row',
          },
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('an unknown encode dimension throws ArgumentError', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['x', 'y'],
            <Object?>[1, 2],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'x': 'nope', 'y': 'y'},
          },
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('an invalid source (1D scalar array) throws ArgumentError', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[1, 2, 3],
        },
        'series': <Object?>[
          <String, dynamic>{'type': 'line'},
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('an out-of-range datasetIndex throws ArgumentError', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>[1, 2],
          ],
        },
        'series': <Object?>[
          <String, dynamic>{'type': 'line', 'datasetIndex': 3},
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('explicit series.data takes priority over dataset', () {
      final option = _simple0Option();
      option['series'] = <Object?>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[1, 2, 3],
        },
      ];

      final model = ChartModel.parse(option);
      expect(model.series.single.data, <Object?>[1, 2, 3]);
      expect(model.xAxes.single.data, isNull);
    });

    test('resolveDatasetOption does not modify the caller option', () {
      final option = _simple0Option();
      final resolved = resolveDatasetOption(option);

      expect(identical(resolved, option), isFalse);
      expect((option['series'] as List).first as Map, isNot(contains('data')));
      expect((option['xAxis'] as Map), isNot(contains('data')));
      expect((resolved['series'] as List).first as Map, contains('data'));
      expect((resolved['xAxis'] as Map)['data'], isNotNull);
    });

    test('sourceHeader: false treats the first row as data', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'sourceHeader': false,
          'source': <Object?>[
            <Object?>[1, 2],
            <Object?>[3, 4],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter'},
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.data, hasLength(2));
      expect(model.series.single.numericValues, <num>[2, 4]);
    });

    test('auto header: a first row containing numbers is not a header', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['x', 1],
            <Object?>[2, 3],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'scatter',
            'encode': <String, dynamic>{'x': 0, 'y': 1},
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.numericValues, <num?>[1, 3]);
      expect(model.series.single.data, hasLength(2));
    });

    test('an object array without dimensions infers dimensions from first-row keys', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <String, dynamic>{'x': 1, 'y': 2},
            <String, dynamic>{'x': 3, 'y': 4},
          ],
        },
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter'},
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.data, hasLength(2));
      expect(model.series.single.numericValues, <num>[2, 4]);
    });

    test('object rows missing a dimension value stay empty, no guessing from neighboring dimensions', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'dimensions': <String>['x', 'y'],
          'source': <Object?>[
            <String, dynamic>{'x': 1, 'y': 2},
            <String, dynamic>{'x': 3},
          ],
        },
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter'},
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series.single.numericValues, <num?>[2, null]);
    });
  });

  group('review regressions', () {
    test('name-based encode: a numeric string dimension is used as value', () {
      for (final type in <String>['pie', 'funnel', 'gauge']) {
        final model = ChartModel.parse(<String, dynamic>{
          'dataset': <String, dynamic>{
            'source': <Object?>[
              <Object?>['product', 'value'],
              <Object?>['A', '10'],
              <Object?>['B', '20'],
            ],
          },
          'series': <Object?>[
            <String, dynamic>{'type': type},
          ],
        });

        final series = model.series.single;
        expect(series.numericValues, <num>[10, 20], reason: type);
        expect(series.dataNameAt(0), 'A', reason: type);
      }
    });

    test('partial encode x-only horizontal bars do not repeat dimensions', () {
      final model = ChartModel.parse(<String, dynamic>{
        'dataset': <String, dynamic>{
          'sourceHeader': false,
          'dimensions': <String>['product', 'sales'],
          'source': <Object?>[
            <Object?>['A', 20],
            <Object?>['B', 10],
          ],
        },
        'xAxis': <String, dynamic>{},
        'yAxis': <String, dynamic>{'type': 'category'},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'x': 'sales'},
          },
        ],
      });

      final series = model.series.single;
      expect(model.xAxes.single.type, AxisType.value);
      expect(model.yAxes.single.data, <String>['A', 'B']);
      expect(series.numericValues, <num>[20, 10]);
      final first = series.data.first as Map;
      expect(first['value'], <Object?>['A', 20]);
    });

    test('partial encode y-only category x does not repeat dimensions', () {
      final model = ChartModel.parse(<String, dynamic>{
        'dataset': <String, dynamic>{
          'sourceHeader': false,
          'dimensions': <String>['product', 'sales'],
          'source': <Object?>[
            <Object?>['A', 20],
            <Object?>['B', 10],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'y': 'product'},
          },
        ],
      });

      final first = model.series.single.data.first as Map;
      expect(first['value'], <Object?>[20, 'A']);
    });

    test('partial encode throws when there is no unused dimension', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'sourceHeader': false,
          'dimensions': <String>['sales'],
          'source': <Object?>[
            <Object?>[20],
            <Object?>[10],
          ],
        },
        'xAxis': <String, dynamic>{},
        'yAxis': <String, dynamic>{'type': 'category'},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'x': 'sales'},
          },
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('an upstream dataset declaring seriesLayoutBy: row + transform throws', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'seriesLayoutBy': 'row',
            'source': <Object?>[
              <Object?>['name', 'v1', 'v2'],
              <Object?>['a', 1, 2],
              <Object?>['b', 3, 4],
            ],
          },
          <String, dynamic>{
            'fromDatasetIndex': 0,
            'transform': <String, dynamic>{
              'type': 'filter',
              'config': <String, dynamic>{'dimension': 0, 'value': 'a'},
            },
          },
        ],
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{'type': 'bar', 'datasetIndex': 1},
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message,
            'message',
            contains('seriesLayoutBy: "row"'),
          ),
        ),
      );
    });

    test('two datasets with inconsistent category domains throw', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>['cat', 'v'],
              <Object?>['A', 1],
              <Object?>['B', 2],
            ],
          },
          <String, dynamic>{
            'source': <Object?>[
              <Object?>['cat', 'v'],
              <Object?>['C', 3],
              <Object?>['D', 4],
            ],
          },
        ],
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'datasetIndex': 0,
            'encode': <String, dynamic>{'x': 'cat', 'y': 'v'},
          },
          <String, dynamic>{
            'type': 'bar',
            'datasetIndex': 1,
            'encode': <String, dynamic>{'x': 'cat', 'y': 'v'},
          },
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('explicit axis.data inconsistent with the dataset category domain throws', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['cat', 'v'],
            <Object?>['A', 1],
            <Object?>['B', 2],
          ],
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <Object?>['B', 'A'],
        },
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'x': 'cat', 'y': 'v'},
          },
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('sort: null and non-numeric strings sort by ECharts rules', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'sourceHeader': false,
            'dimensions': <String>['name', 'score'],
            'source': <Object?>[
              <Object?>['c', 'c'],
              <Object?>['n', null],
              <Object?>['a', 'a'],
              <Object?>['b', 'b'],
            ],
          },
          <String, dynamic>{
            'transform': <String, dynamic>{
              'type': 'sort',
              'config': <String, dynamic>{
                'dimension': 'score',
                'order': 'desc',
              },
            },
          },
        ],
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'datasetIndex': 1,
            'encode': <String, dynamic>{'x': 'name', 'y': 'score'},
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.xAxes.single.data, <String>['c', 'b', 'a', 'n']);
    });

    test('transform: [] throws ArgumentError', () {
      final option = <String, dynamic>{
        'dataset': <Object?>[
          <String, dynamic>{
            'source': <Object?>[
              <Object?>[1, 2],
            ],
          },
          <String, dynamic>{'transform': <Object?>[]},
        ],
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Object?>[
          <String, dynamic>{'type': 'scatter', 'datasetIndex': 1},
        ],
      };

      expect(
        () => ChartModel.parse(option),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('candlestick with too few dimensions / encode.y not 4-dimensional both throw', () {
      final defaultOption = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['date', 'open', 'close', 'low'],
            <Object?>['d1', 10, 12, 9],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{'type': 'candlestick'},
        ],
      };
      expect(
        () => ChartModel.parse(defaultOption),
        throwsA(isA<ArgumentError>()),
      );

      final explicitOption = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['date', 'open', 'close', 'low', 'high'],
            <Object?>['d1', 10, 12, 9, 13],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'candlestick',
            'encode': <String, dynamic>{
              'y': <int>[1, 2, 3],
            },
          },
        ],
      };
      expect(
        () => ChartModel.parse(explicitOption),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('explicit encode does not auto-name; only encode.seriesName names', () {
      final option = <String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <Object?>[
            <Object?>['product', '2015', '2016'],
            <Object?>['A', 1, 2],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{},
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'x': 'product', 'y': '2015'},
          },
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{'x': 'product', 'y': '2016'},
          },
          <String, dynamic>{
            'type': 'bar',
            'encode': <String, dynamic>{
              'x': 'product',
              'y': '2015',
              'seriesName': '2015',
            },
          },
        ],
      };

      final model = ChartModel.parse(option);
      expect(model.series[0].name, isNull);
      expect(model.series[1].name, isNull);
      expect(model.series[2].name, '2015');
    });

    test('multi-axis inference uses paired x / y axis indices', () {
      final model = ChartModel.parse(<String, dynamic>{
        'dataset': <String, dynamic>{
          'dimensions': <String>['product', 'sales'],
          'source': <Object?>[
            <Object?>['A', 10],
            <Object?>['B', 20],
          ],
        },
        'xAxis': <Object?>[
          <String, dynamic>{},
          <String, dynamic>{},
        ],
        'yAxis': <Object?>[
          <String, dynamic>{},
          <String, dynamic>{'type': 'category'},
        ],
        'series': <Object?>[
          <String, dynamic>{
            'type': 'bar',
            'xAxisIndex': 0,
            'yAxisIndex': 1,
            'encode': <String, dynamic>{'x': 'sales', 'y': 'product'},
          },
        ],
      });

      expect(model.xAxes[0].type, AxisType.value);
      expect(model.yAxes[1].type, AxisType.category);
      expect(model.yAxes[1].data, <String>['A', 'B']);
    });
  });

  group('render smoke', () {
    test('dataset-simple0 can build series elements', () {
      final option = _simple0Option();
      final scene = ChartScene();
      ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      ).buildInto(scene, const Size(400, 300));

      final root = scene.layerRoot(ChartLayer.series) as GroupElement?;
      expect(root, isNotNull);
      expect(root!.children, isNotEmpty);
      scene.dispose();
    });

    test('dataset-encode0 horizontal bars can build series elements', () {
      final option = _encode0Option();
      final scene = ChartScene();
      ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      ).buildInto(scene, const Size(500, 300));

      final root = scene.layerRoot(ChartLayer.series) as GroupElement?;
      expect(root, isNotNull);
      expect(root!.children, isNotEmpty);
      scene.dispose();
    });

    test('dataset-encode0 horizontal bar x range covers amount and bars stay inside the plot area', () {
      // Regression: dataset horizontal rows are `[category name, value]`; if the value axis took component 0 it would treat
      // the category name as a number, collapsing the range to 0..1 and clipping all bars outside the plot (blank chart).
      final option = _encode0Option();
      final model = ChartModel.parse(option);
      expect(model.xExtents.single.min, 0); // Value axis adds a 0 baseline with `scale: false`
      expect(model.xExtents.single.max, 101852);

      final scene = ChartScene();
      final builder = ChartBuilder(
        model: model,
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      )..buildInto(scene, const Size(500, 300));

      final root = scene.layerRoot(ChartLayer.series) as GroupElement?;
      final bars = _pathsIn(root);
      expect(bars, hasLength(9));
      final plot = builder.plotRect;
      for (final bar in bars) {
        final bounds = bar.path.getBounds();
        expect(bounds.width, greaterThan(0));
        expect(bounds.left, greaterThanOrEqualTo(plot.left - 1e-6));
        expect(bounds.right, lessThanOrEqualTo(plot.right + 1e-6));
      }
      scene.dispose();
    });
  });
}

/// Collect all [PathElement]s in one layer of the element tree.
List<PathElement> _pathsIn(GroupElement? root) {
  if (root == null) return const <PathElement>[];
  final paths = <PathElement>[];
  void visit(GroupElement group) {
    for (final child in group.children) {
      if (child is PathElement) paths.add(child);
      if (child is GroupElement) visit(child);
    }
  }

  visit(root);
  return paths;
}

// ---------------------------------------------------------------------------
// A replica fixture of an official option: keeps data / encode / transform / axis structure, omitting style, layout, and interaction keys unrelated to
// dataset parsing.
// ---------------------------------------------------------------------------

Map<String, dynamic> _simple0Option() => <String, dynamic>{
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

Map<String, dynamic> _simple1Option() => <String, dynamic>{
      'dataset': <String, dynamic>{
        'dimensions': <String>['product', '2015', '2016', '2017'],
        'source': <Object?>[
          <String, dynamic>{
            'product': 'Matcha Latte',
            '2015': 43.3,
            '2016': 85.8,
            '2017': 93.7,
          },
          <String, dynamic>{
            'product': 'Milk Tea',
            '2015': 83.1,
            '2016': 73.4,
            '2017': 55.1,
          },
          <String, dynamic>{
            'product': 'Cheese Cocoa',
            '2015': 86.4,
            '2016': 65.2,
            '2017': 82.5,
          },
          <String, dynamic>{
            'product': 'Walnut Brownie',
            '2015': 72.4,
            '2016': 53.9,
            '2017': 39.1,
          },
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

Map<String, dynamic> _encode0Option() => <String, dynamic>{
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
        'orient': 'horizontal',
        'left': 'center',
        'min': 10,
        'max': 100,
        'text': <String>['High Score', 'Low Score'],
        'dimension': 0,
        'inRange': <String, dynamic>{
          'color': <String>['#65B581', '#FFCE34', '#FD665F'],
        },
      },
      'series': <Object?>[
        <String, dynamic>{
          'type': 'bar',
          'encode': <String, dynamic>{'x': 'amount', 'y': 'product'},
        },
      ],
    };

Map<String, dynamic> _defaultOption() => <String, dynamic>{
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
          'encode': <String, dynamic>{'itemName': 'product', 'value': '2013'},
        },
        <String, dynamic>{
          'type': 'pie',
          'encode': <String, dynamic>{'itemName': 'product', 'value': '2014'},
        },
        <String, dynamic>{
          'type': 'pie',
          'encode': <String, dynamic>{'itemName': 'product', 'value': '2015'},
        },
      ],
    };

Map<String, dynamic> _layoutByOption() => <String, dynamic>{
      'dataset': <String, dynamic>{
        'source': <Object?>[
          <Object?>['product', '2012', '2013', '2014', '2015'],
          <Object?>['Matcha Latte', 41.1, 30.4, 65.1, 53.3],
          <Object?>['Milk Tea', 86.5, 92.1, 85.7, 83.1],
          <Object?>['Cheese Cocoa', 24.1, 67.2, 79.5, 86.4],
        ],
      },
      'xAxis': <Object?>[
        <String, dynamic>{'type': 'category'},
        <String, dynamic>{'type': 'category'},
      ],
      'yAxis': <Object?>[
        <String, dynamic>{},
        <String, dynamic>{},
      ],
      'series': <Object?>[
        <String, dynamic>{'type': 'bar', 'seriesLayoutBy': 'row'},
        <String, dynamic>{'type': 'bar', 'seriesLayoutBy': 'row'},
        <String, dynamic>{'type': 'bar', 'seriesLayoutBy': 'row'},
        <String, dynamic>{
          'type': 'bar',
          'xAxisIndex': 1,
          'yAxisIndex': 1,
        },
        <String, dynamic>{
          'type': 'bar',
          'xAxisIndex': 1,
          'yAxisIndex': 1,
        },
        <String, dynamic>{
          'type': 'bar',
          'xAxisIndex': 1,
          'yAxisIndex': 1,
        },
        <String, dynamic>{
          'type': 'bar',
          'xAxisIndex': 1,
          'yAxisIndex': 1,
        },
      ],
    };

Map<String, dynamic> _linkOption() => <String, dynamic>{
      'dataset': <String, dynamic>{
        'source': <Object?>[
          <Object?>['product', '2012', '2013', '2014', '2015', '2016', '2017'],
          <Object?>['Milk Tea', 56.5, 82.1, 88.7, 70.1, 53.4, 85.1],
          <Object?>['Matcha Latte', 51.1, 51.4, 55.1, 53.3, 73.8, 68.7],
          <Object?>['Cheese Cocoa', 40.1, 62.2, 69.5, 36.4, 45.2, 32.5],
          <Object?>['Walnut Brownie', 25.2, 37.1, 41.2, 18, 33.9, 49.1],
        ],
      },
      'xAxis': <String, dynamic>{'type': 'category'},
      'yAxis': <String, dynamic>{},
      'series': <Object?>[
        <String, dynamic>{'type': 'line', 'seriesLayoutBy': 'row'},
        <String, dynamic>{'type': 'line', 'seriesLayoutBy': 'row'},
        <String, dynamic>{'type': 'line', 'seriesLayoutBy': 'row'},
        <String, dynamic>{'type': 'line', 'seriesLayoutBy': 'row'},
        <String, dynamic>{
          'type': 'pie',
          'encode': <String, dynamic>{'itemName': 'product', 'value': '2012'},
        },
      ],
    };

Map<String, dynamic> _sortOption() => <String, dynamic>{
      'dataset': <Object?>[
        <String, dynamic>{
          'dimensions': <String>['name', 'age', 'profession', 'score', 'date'],
          'source': <Object?>[
            <Object?>['Hannah Krause', 41, 'Engineer', 314, '2011-02-12'],
            <Object?>['Zhao Qian', 20, 'Teacher', 351, '2011-03-01'],
            <Object?>['Jasmin Krause ', 52, 'Musician', 287, '2011-02-14'],
            <Object?>['Li Lei', 37, 'Teacher', 219, '2011-02-18'],
            <Object?>['Karle Neumann', 25, 'Engineer', 253, '2011-04-02'],
            <Object?>['Adrian Groß', 19, 'Teacher', '-', '2011-01-16'],
            <Object?>['Mia Neumann', 71, 'Engineer', 165, '2011-03-19'],
            <Object?>['Böhm Fuchs', 36, 'Musician', 318, '2011-02-24'],
            <Object?>['Han Meimei', 67, 'Engineer', 366, '2011-03-12'],
          ],
        },
        <String, dynamic>{
          'transform': <String, dynamic>{
            'type': 'sort',
            'config': <String, dynamic>{
              'dimension': 'score',
              'order': 'desc',
            },
          },
        },
      ],
      'xAxis': <String, dynamic>{'type': 'category'},
      'yAxis': <String, dynamic>{},
      'series': <Object?>[
        <String, dynamic>{
          'type': 'bar',
          'datasetIndex': 1,
          'encode': <String, dynamic>{'x': 'name', 'y': 'score'},
        },
      ],
    };

Map<String, dynamic> _filterOption() => <String, dynamic>{
      'dataset': <Object?>[
        <String, dynamic>{
          'id': 'raw',
          'source': <Object?>[
            <Object?>['Year', 'Country', 'Income'],
            <Object?>[1950, 'Germany', 100],
            <Object?>[1960, 'Germany', 200],
            <Object?>[1940, 'Germany', 50],
            <Object?>[1950, 'France', 90],
            <Object?>[1960, 'France', 180],
          ],
        },
        <String, dynamic>{
          'id': 'germany',
          'fromDatasetId': 'raw',
          'transform': <String, dynamic>{
            'type': 'filter',
            'config': <String, dynamic>{
              'and': <Object?>[
                <String, dynamic>{'dimension': 'Year', 'gte': 1950},
                <String, dynamic>{'dimension': 'Country', '=': 'Germany'},
              ],
            },
          },
        },
      ],
      'xAxis': <String, dynamic>{'type': 'category'},
      'yAxis': <String, dynamic>{},
      'series': <Object?>[
        <String, dynamic>{
          'type': 'line',
          'datasetId': 'germany',
          'encode': <String, dynamic>{
            'x': 'Year',
            'y': 'Income',
            'itemName': 'Year',
          },
        },
      ],
    };

Map<String, dynamic> _multiplePieOption() => <String, dynamic>{
      'dataset': <Object?>[
        <String, dynamic>{
          'source': <Object?>[
            <Object?>['Product', 'Sales', 'Price', 'Year'],
            <Object?>['Cake', 123, 32, 2011],
            <Object?>['Cereal', 231, 14, 2011],
            <Object?>['Tofu', 235, 5, 2011],
            <Object?>['Dumpling', 341, 25, 2011],
            <Object?>['Biscuit', 122, 29, 2011],
            <Object?>['Cake', 143, 30, 2012],
            <Object?>['Cereal', 201, 19, 2012],
            <Object?>['Tofu', 255, 7, 2012],
            <Object?>['Dumpling', 241, 27, 2012],
            <Object?>['Biscuit', 102, 34, 2012],
            <Object?>['Cake', 153, 28, 2013],
            <Object?>['Cereal', 181, 21, 2013],
            <Object?>['Tofu', 395, 4, 2013],
            <Object?>['Dumpling', 281, 31, 2013],
            <Object?>['Biscuit', 92, 39, 2013],
          ],
        },
        <String, dynamic>{
          'transform': <String, dynamic>{
            'type': 'filter',
            'config': <String, dynamic>{'dimension': 'Year', 'value': 2011},
          },
        },
        <String, dynamic>{
          'transform': <String, dynamic>{
            'type': 'filter',
            'config': <String, dynamic>{'dimension': 'Year', 'value': 2012},
          },
        },
        <String, dynamic>{
          'transform': <String, dynamic>{
            'type': 'filter',
            'config': <String, dynamic>{'dimension': 'Year', 'value': 2013},
          },
        },
      ],
      'series': <Object?>[
        <String, dynamic>{'type': 'pie', 'datasetIndex': 1},
        <String, dynamic>{'type': 'pie', 'datasetIndex': 2},
        <String, dynamic>{'type': 'pie', 'datasetIndex': 3},
      ],
    };
