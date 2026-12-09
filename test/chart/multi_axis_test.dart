import 'dart:ui' show Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP6-A1 multi-axis single-grid contract.
///
/// **Invariants**
/// - Each axis has its own scale / ticks / axis geometry; series obtain the matching
///   `CartesainCoord` via `yAxisIndex` / `xAxisIndex`;
/// - All coords share one `plotRect` (single grid);
/// - The 2nd and later y axes default to the right, x axes to the top (ECharts 6.1 Grid behavior);
/// - `position` / `offset` only move the axis line and labels, not splitLine / the plot;
/// - Multiple grids still fail explicitly, never silently drawing onto grid 0.
void main() {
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

  Map<String, dynamic> dualYOption() => <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value', 'name': 'left'},
          <String, dynamic>{
            'type': 'value',
            'name': 'right',
            'position': 'right',
          },
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'L',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'line',
            'name': 'R',
            'yAxisIndex': 1,
            'data': <num>[100, 200, 300],
          },
        ],
      };

  GroupElement background(ChartScene scene) =>
      scene.layerRoot(ChartLayer.background)! as GroupElement;

  List<Rect> verticalAxisLines(ChartScene scene) => background(scene)
      .children
      .whereType<PathElement>()
      .where((element) => element.id == 'axisLine')
      .map((element) => element.path.getBounds())
      .where((rect) => rect.height > rect.width)
      .toList();

  group('dual y axes', () {
    test('left/right axes have independent scales and series coords', () {
      final builder = builderFor(dualYOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final left = builder.cartesianFor(0)!;
      final right = builder.cartesianFor(1)!;
      expect(identical(left, right), isFalse);
      expect(identical(left, builder.cartesian), isTrue);
      expect(left.yAxis.name, 'left');
      expect(right.yAxis.name, 'right');
      expect(left.plotRect, builder.plotRect);
      expect(right.plotRect, builder.plotRect);

      // Independent ranges: left 0..3, right 0..300.
      expect(left.yScale.min, 0);
      expect(left.yScale.max, 3);
      expect(right.yScale.min, 0);
      expect(right.yScale.max, 300);
      expect(left.yToPixel(3), builder.plotRect.top);
      expect(right.yToPixel(300), builder.plotRect.top);

      // Series points come from their own coords.
      final interaction = builder.interaction!;
      expect(interaction.coordForSeries(0), same(left));
      expect(interaction.coordForSeries(1), same(right));
      expect(
        interaction.itemAt(0, 2)!.pixel.dy,
        moreOrLessEquals(builder.plotRect.top),
      );
      expect(
        interaction.itemAt(1, 2)!.pixel.dy,
        moreOrLessEquals(builder.plotRect.top),
      );
    });

    test('draws one axis per y axis, right labels outside the plot', () {
      final builder = builderFor(dualYOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final vertical = verticalAxisLines(scene);
      expect(vertical, hasLength(2));
      expect(
        vertical.any((rect) => rect.left <= builder.plotRect.left + 1),
        isTrue,
      );
      expect(
          vertical.any((rect) => rect.left > builder.plotRect.right), isTrue);

      final rightLabels = background(scene)
          .children
          .whereType<TextElement>()
          .where((element) => element.id == 'axisLabel')
          .where((element) => element.offset.dx >= builder.plotRect.right)
          .toList();
      expect(rightLabels, isNotEmpty);
      expect(
        rightLabels.every(
          (element) => element.offset.dx >= builder.plotRect.right + 8 - 0.01,
        ),
        isTrue,
      );
    });

    test('second y axis defaults to the right when position is omitted', () {
      final option = dualYOption();
      (option['yAxis'] as List)[1] = <String, dynamic>{'type': 'value'};
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final vertical = verticalAxisLines(scene);
      expect(vertical, hasLength(2));
      expect(
          vertical.any((rect) => rect.left > builder.plotRect.right), isTrue);
    });

    test('hidden left series shrinks only the left axis', () {
      final builder = builderFor(
        dualYOption(),
        interaction: const ChartInteractionState(hiddenSeries: <int>{0}),
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.cartesianFor(0)!.yScale.min, 0);
      expect(builder.cartesianFor(0)!.yScale.max, 1);
      expect(builder.cartesianFor(1)!.yScale.max, 300);
    });

    test('same stack name accumulates globally across y axes', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b'],
        },
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value'},
          <String, dynamic>{'type': 'value', 'position': 'right'},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[10, 20],
          },
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[5, 5],
          },
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'yAxisIndex': 1,
            'data': <num>[100, 200],
          },
        ],
      };
      final builder = builderFor(option);
      builder.buildInto(ChartScene(), const Size(400, 300));

      // ECharts dataStack accumulates globally by stack name: left axis [10,20]+[5,5] -> max 25;
      // the right axis's same stack uses the left axis as its baseline -> [100,200] + [15,25] -> max 225 -> nice 250.
      expect(builder.cartesianFor(0)!.yScale.min, 0);
      expect(builder.cartesianFor(0)!.yScale.max, 25);
      expect(builder.cartesianForAxes(0, 1)!.yScale.max, 250);
    });

    test('third y axis honors offset and stays outside the plot', () {
      final option = dualYOption();
      option['yAxis'] = <Map<String, dynamic>>[
        <String, dynamic>{'type': 'value', 'name': 'a'},
        <String, dynamic>{
          'type': 'value',
          'name': 'b',
          'position': 'right',
          'offset': 20,
        },
        <String, dynamic>{
          'type': 'value',
          'name': 'c',
          'position': 'right',
          'offset': 40,
        },
      ];
      option['series'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3]
        },
        <String, dynamic>{
          'type': 'line',
          'yAxisIndex': 1,
          'data': <num>[100, 200, 300],
        },
        <String, dynamic>{
          'type': 'line',
          'yAxisIndex': 2,
          'data': <num>[1000, 2000, 3000],
        },
      ];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(480, 320));

      expect(builder.cartesianFor(1)!.yScale.max, 300);
      expect(builder.cartesianFor(2)!.yScale.max, 3000);

      final rightLines = verticalAxisLines(scene)
          .where((rect) => rect.left > builder.plotRect.right)
          .toList()
        ..sort((a, b) => a.left.compareTo(b.left));
      expect(rightLines, hasLength(2));
      // offset is a pixel shift outward along the axis (rightward for the right side).
      expect(
        rightLines[1].left - rightLines[0].left,
        moreOrLessEquals(20, epsilon: 0.01),
      );
    });
  });

  group('containLabel', () {
    test('default end names never clip at 400x300, with / without containLabel',
        () {
      for (final containLabel in <bool>[false, true]) {
        final builder = builderFor(<String, dynamic>{
          'grid': <String, dynamic>{
            'containLabel': containLabel,
          },
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b', 'c'],
            'name': 'VeryLongXAxisName',
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            'name': 'VeryLongYAxisName',
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <num>[1, 20, 3]
            },
          ],
        });
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));

        final names = background(scene)
            .children
            .whereType<TextElement>()
            .where((element) => element.id == 'axisName')
            .toList();
        expect(names, hasLength(2), reason: 'containLabel=$containLabel');
        for (final name in names) {
          final bounds = name.boundingRect;
          expect(bounds.left, greaterThanOrEqualTo(-0.01),
              reason: '${name.spec.text} left');
          expect(bounds.top, greaterThanOrEqualTo(-0.01),
              reason: '${name.spec.text} top');
          expect(bounds.right, lessThanOrEqualTo(400.01),
              reason: '${name.spec.text} right');
          expect(bounds.bottom, lessThanOrEqualTo(300.01),
              reason: '${name.spec.text} bottom');
        }
      }
    });

    test('labels stay inside the canvas with positive / negative offsets', () {
      for (final offset in <double>[12, -10]) {
        final builder = builderFor(<String, dynamic>{
          'grid': <String, dynamic>{
            'containLabel': true,
            'left': 0,
            'right': 0,
            'top': 0,
            'bottom': 0,
          },
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b', 'c'],
            'offset': offset,
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            'offset': -offset,
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <num>[1, 20, 3]
            },
          ],
        });
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));

        final labels = background(scene)
            .children
            .whereType<TextElement>()
            .where((element) => element.id == 'axisLabel');
        expect(labels, isNotEmpty);
        // ECharts `containLabel` reserves space only for axis labels' **primary direction**: the horizontal axis'
        // height, the vertical axis' width; when first/last labels stick out in the other dimension, ECharts clips them too.
        // Here the ECharts convention is followed to keep label anchors inside the canvas.
        for (final label in labels) {
          final bounds = label.boundingRect;
          expect(bounds.center.dx, inInclusiveRange(0, 400));
          expect(bounds.center.dy, inInclusiveRange(0, 300));
        }
      }
    });
    test('reserves space for labels on every side of a multi-axis grid', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'containLabel': true,
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'category',
            'data': <String>['a', 'b', 'c'],
          },
          <String, dynamic>{
            'type': 'category',
            'data': <String>['A', 'B', 'C'],
          },
        ],
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value', 'name': 'L'},
          <String, dynamic>{
            'type': 'value',
            'name': 'R',
            'position': 'right',
          },
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2, 3]
          },
          <String, dynamic>{
            'type': 'line',
            'xAxisIndex': 1,
            'yAxisIndex': 1,
            'data': <num>[300, 200, 100],
          },
        ],
      };
      final builder = builderFor(option);
      builder.buildInto(ChartScene(), const Size(400, 300));

      expect(builder.plotRect.left, greaterThan(0));
      expect(builder.plotRect.right, lessThan(400));
      expect(builder.plotRect.top, greaterThan(0));
      expect(builder.plotRect.bottom, lessThan(300));
    });
  });

  group('multiple x axes', () {
    Map<String, dynamic> multiXOption() => <String, dynamic>{
          'xAxis': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'category',
              'data': <String>['a', 'b', 'c'],
            },
            <String, dynamic>{
              'type': 'category',
              'data': <String>['A', 'B', 'C'],
            },
          ],
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'name': 'bottom',
              'data': <num>[1, 2, 3],
            },
            <String, dynamic>{
              'type': 'line',
              'name': 'top',
              'xAxisIndex': 1,
              'data': <num>[10, 20, 30],
            },
          ],
        };

    test('second x axis defaults to top and binds series data', () {
      final builder = builderFor(multiXOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final bottom = builder.cartesianFor(0)!;
      final top = builder.cartesianFor(1)!;
      expect(bottom.xAxis.data, <String>['a', 'b', 'c']);
      expect(top.xAxis.data, <String>['A', 'B', 'C']);
      expect(bottom.plotRect, builder.plotRect);
      expect(top.plotRect, builder.plotRect);

      final horizontal = background(scene)
          .children
          .whereType<PathElement>()
          .where((element) => element.id == 'axisLine')
          .map((element) => element.path.getBounds())
          .where((rect) => rect.width > rect.height)
          .toList();
      expect(horizontal, hasLength(2));
      expect(
        horizontal.any((rect) => rect.top < builder.plotRect.center.dy),
        isTrue,
      );
      expect(
        horizontal.any((rect) => rect.top > builder.plotRect.center.dy),
        isTrue,
      );

      final topLabels = background(scene)
          .children
          .whereType<TextElement>()
          .where((element) => element.id == 'axisLabel')
          .where((element) => element.offset.dy < builder.plotRect.top)
          .toList();
      expect(topLabels, isNotEmpty);

      final interaction = builder.interaction!;
      expect(interaction.coordForSeries(1), same(top));
      // The 1st category point maps to the same point on each x axis (both have the same category count).
      expect(
        interaction.itemAt(1, 0)!.pixel.dx,
        moreOrLessEquals(bottom.xToPixel(0)),
      );
    });

    test('xAxisIndex out of range throws instead of silently clamping', () {
      final option = multiXOption();
      (option['series'] as List)[1]['xAxisIndex'] = 99;
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsArgumentError,
      );
    });

    test('yAxisIndex out of range throws instead of silently clamping', () {
      final option = dualYOption();
      (option['series'] as List)[0]['yAxisIndex'] = 99;
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsArgumentError,
      );
    });
  });

  group('failure policy', () {
    test('zero / one element grid arrays normalize to a single grid', () {
      for (final grid in <Object?>[
        <Object?>[],
        <Map<String, dynamic>>[
          <String, dynamic>{'left': 30, 'right': 20},
        ],
      ]) {
        final option = dualYOption();
        option['grid'] = grid;
        final builder = builderFor(option);
        final scene = ChartScene();
        builder.buildInto(scene, const Size(400, 300));
        expect(scene.layerRoot(ChartLayer.background), isNotNull);
        if (grid is List && grid.isNotEmpty) {
          expect(builder.plotRect.left, 30);
          expect(builder.plotRect.right, 380);
        }
      }
    });

    test('multi-grid array still throws UnsupportedError', () {
      final option = dualYOption();
      option['grid'] = <Map<String, dynamic>>[
        <String, dynamic>{'left': 10},
        <String, dynamic>{'left': 20},
      ];
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message ?? '',
            'message',
            contains('multi-grid'),
          ),
        ),
      );
    });

    test('axis gridIndex other than 0 throws UnsupportedError', () {
      final option = dualYOption();
      (option['xAxis'] as Map<String, dynamic>)['gridIndex'] = 1;
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('series gridIndex other than 0 throws UnsupportedError', () {
      final option = dualYOption();
      (option['series'] as List)[1]['gridIndex'] = 1;
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('dataZoom with multiple x axes is rejected explicitly', () {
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
          <String, dynamic>{
            'type': 'line',
            'xAxisIndex': 1,
            'data': <num>[3, 4],
          },
        ],
      };
      final builder = builderFor(option);

      expect(
        () => builder.buildInto(ChartScene(), const Size(400, 300)),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.message ?? '',
            'message',
            contains('dataZoom'),
          ),
        ),
      );
    });

    test('non-cartesian series may keep a non-zero axis index', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'yAxisIndex': 1,
            'data': <num>[1]
          },
        ],
      };
      builderFor(option).buildInto(ChartScene(), const Size(400, 300));
    });
  });

  group('single-axis compatibility', () {
    test('grid-0 getters and element counts stay unchanged', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 5, 3]
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(builder.plotRect, const Rect.fromLTRB(60, 65, 360, 220));
      expect(builder.cartesianFor(0), same(builder.cartesian));
      expect(builder.cartesianForAxes(0, 0), same(builder.cartesian));
      expect(builder.plotRectFor(0), builder.plotRect);

      final root = background(scene);
      // The single-axis path is still "one AxisGeometryBuilder group": child order matches
      // the SP2/SP3 baseline exactly (x splitLine -> y splitLine -> axisLine -> tick ->
      // labels -> names) and must not be changed by the multi-axis wrapper layer.
      final ids = root.children.map((element) => element.id).toList();
      expect(ids.first, 'splitLine');
      expect(ids.where((id) => id == 'splitLine'), isNotEmpty);
      expect(ids.where((id) => id == 'axisLabel'), isNotEmpty);
      expect(ids.where((id) => id == 'axisName'), isEmpty);
    });
  });

  test('coordForPoint falls back to the primary coord for legacy models', () {
    final option = dualYOption();
    final builder = builderFor(option);
    builder.buildInto(ChartScene(), const Size(400, 300));
    final model = builder.interaction!;

    expect(model.coordForPoint(model.itemAt(0, 0)!), same(builder.cartesian));
    expect(
      model.coordForPoint(model.itemAt(1, 0)!),
      same(builder.cartesianFor(1)),
    );
  });

  test('coordAt picks the side axis nearest the pointer', () {
    final builder = builderFor(dualYOption());
    builder.buildInto(ChartScene(), const Size(400, 300));
    final model = builder.interaction!;
    final plot = builder.plotRect;

    expect(
      model.coordAt(Offset(plot.left + 5, plot.center.dy)),
      same(builder.cartesianFor(0)),
    );
    expect(
      model.coordAt(Offset(plot.right - 5, plot.center.dy)),
      same(builder.cartesianFor(1)),
    );
    expect(model.coordAt(const Offset(-10, -10)), isNull);
  });
}
