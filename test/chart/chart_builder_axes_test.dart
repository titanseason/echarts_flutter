import 'dart:convert';
import 'dart:io';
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

ChartBuilder _builder(Map<String, dynamic> option) => ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
      optionOverrides: option,
    );

List<String> _textsIn(Element? root) {
  final texts = <String>[];
  void visit(Element node) {
    if (node is TextElement) texts.add(node.spec.text);
    for (final child in node.children) {
      visit(child);
    }
  }

  if (root != null) visit(root);
  return texts;
}

List<PathElement> _pathsIn(Element? root) {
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

bool _isVertical(PathElement path) =>
    path.path.getBounds().height > 0 && path.path.getBounds().width < 0.01;

bool _isHorizontal(PathElement path) =>
    path.path.getBounds().width > 0 && path.path.getBounds().height < 0.01;

void main() {
  test('pie without explicit axes does not draw a cartesian background', () {
    final option = <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 1, 'name': 'A'},
          ],
        },
      ],
    };
    final scene = ChartScene();
    _builder(option).buildInto(scene, const Size(400, 300));
    expect(scene.layerRoot(ChartLayer.background), isNull);
  });

  test('pie with explicit axes keeps the cartesian background', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'category'},
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pie',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 1, 'name': 'A'},
          ],
        },
      ],
    };
    final scene = ChartScene();
    _builder(option).buildInto(scene, const Size(400, 300));
    expect(scene.layerRoot(ChartLayer.background), isNotNull);
  });

  group('axisLabel.show', () {
    Map<String, dynamic> chart({bool? xShow, bool? yShow}) => <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': const <String>['Mon', 'Tue'],
            if (xShow != null) 'axisLabel': <String, dynamic>{'show': xShow},
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            if (yShow != null) 'axisLabel': <String, dynamic>{'show': yShow},
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'data': const <num>[1, 2],
            },
          ],
        };

    test('labels are visible by default', () {
      final scene = ChartScene();
      _builder(chart()).buildInto(scene, const Size(400, 300));
      final texts = _textsIn(scene.layerRoot(ChartLayer.background));
      expect(texts, contains('Mon'));
      expect(texts, contains('Tue'));
      expect(texts, isNotEmpty);
    });

    test('yAxis.axisLabel.show:false hides only the y labels', () {
      final scene = ChartScene();
      _builder(chart(yShow: false)).buildInto(scene, const Size(400, 300));
      final texts = _textsIn(scene.layerRoot(ChartLayer.background));
      // x category labels stay; the value axis no longer draws 0 / 1 / 2.
      expect(texts, containsAll(<String>['Mon', 'Tue']));
      expect(texts, isNot(contains('0')));
      expect(texts, isNot(contains('1')));
      expect(texts, isNot(contains('2')));
    });

    test('xAxis.axisLabel.show:false hides only the x labels', () {
      final scene = ChartScene();
      _builder(chart(xShow: false)).buildInto(scene, const Size(400, 300));
      final texts = _textsIn(scene.layerRoot(ChartLayer.background));
      expect(texts, isNot(contains('Mon')));
      expect(texts, isNot(contains('Tue')));
      expect(texts, contains('0'));
    });

    test('EX-bar-negative2 hides y category labels but keeps the value axis',
        () {
      final option = jsonDecode(
        File('example/assets/options/EX-bar-negative2.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final scene = ChartScene();
      _builder(option).buildInto(scene, const Size(800, 520));
      final texts = _textsIn(scene.layerRoot(ChartLayer.background));

      for (final label in const <String>[
        'one',
        'two',
        'three',
        'four',
        'five',
        'six',
        'seven',
        'eight',
        'nine',
        'ten',
      ]) {
        expect(texts, isNot(contains(label)), reason: label);
      }
      // The x axis (a value axis with position: top) still draws the 0 / 0.2 / ... ticks.
      expect(
        texts.any((text) => text == '0' || text == '0.2'),
        isTrue,
        reason: '$texts',
      );

      // yAxis.axisLine.show / axisTick.show are also false: the left solid line and 9
      // ticks disappear; the x axis line / ticks stay. The y axis line is vertical, the y ticks horizontal.
      final paths = _pathsIn(scene.layerRoot(ChartLayer.background));
      final yAxisLines = paths
          .where((path) => path.id == 'axisLine' && _isVertical(path))
          .toList();
      final yTicks = paths
          .where((path) => path.id == 'axisTick' && _isHorizontal(path))
          .toList();
      expect(yAxisLines, isEmpty);
      expect(yTicks, isEmpty);
      expect(
        paths.where((path) => path.id == 'axisLine' && _isHorizontal(path)),
        hasLength(1),
        reason: 'the x axis line should be kept',
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isVertical(path)),
        isNotEmpty,
        reason: 'the x axis ticks should be kept',
      );
    });
  });

  group('axis.show', () {
    Map<String, dynamic> chart({bool? xShow, bool? yShow}) => <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': const <String>['Mon', 'Tue'],
            if (xShow != null) 'show': xShow,
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            if (yShow != null) 'show': yShow,
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'data': const <num>[1, 2],
            },
          ],
        };

    test('axes are visible by default', () {
      final scene = ChartScene();
      _builder(chart()).buildInto(scene, const Size(400, 300));
      final paths = _pathsIn(scene.layerRoot(ChartLayer.background));
      final texts = _textsIn(scene.layerRoot(ChartLayer.background));
      expect(paths.where((path) => path.id == 'axisLine'), hasLength(2));
      expect(texts, containsAll(<String>['Mon', 'Tue']));
    });

    test('yAxis.show:false hides line, ticks, splitLine and labels', () {
      final scene = ChartScene();
      _builder(chart(yShow: false)).buildInto(scene, const Size(400, 300));
      final root = scene.layerRoot(ChartLayer.background);
      final paths = _pathsIn(root);
      final texts = _textsIn(root);

      expect(
        paths.where((path) => path.id == 'axisLine' && _isVertical(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isHorizontal(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'splitLine' && _isHorizontal(path)),
        isEmpty,
      );
      expect(texts, isNot(contains('0')));
      expect(texts, containsAll(<String>['Mon', 'Tue']));
    });

    test('xAxis.show:false hides line, ticks, splitLine and labels', () {
      final scene = ChartScene();
      _builder(chart(xShow: false)).buildInto(scene, const Size(400, 300));
      final root = scene.layerRoot(ChartLayer.background);
      final paths = _pathsIn(root);
      final texts = _textsIn(root);

      expect(
        paths.where((path) => path.id == 'axisLine' && _isHorizontal(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isVertical(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'splitLine' && _isVertical(path)),
        isEmpty,
      );
      expect(texts, isNot(contains('Mon')));
      expect(texts, contains('0'));
    });

    test('multi-axis show:false applies per axisIndex', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['Mon', 'Tue'],
        },
        'yAxis': <Object?>[
          <String, dynamic>{
            'type': 'value',
            'show': false,
            'axisLabel': <String, dynamic>{'formatter': 'hidden-{value}'},
          },
          <String, dynamic>{
            'type': 'value',
            'position': 'right',
            'axisLabel': <String, dynamic>{'formatter': 'shown-{value}'},
          },
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': const <num>[1, 2],
          },
        ],
      };
      final scene = ChartScene();
      _builder(option).buildInto(scene, const Size(400, 300));
      final root = scene.layerRoot(ChartLayer.background);
      final paths = _pathsIn(root);
      final texts = _textsIn(root);

      expect(texts.any((text) => text.startsWith('hidden-')), isFalse);
      expect(texts.any((text) => text.startsWith('shown-')), isTrue);
      // Only one vertical line of the right axis remains; the hidden axis's ticks / grid disappear too.
      expect(
        paths.where((path) => path.id == 'axisLine' && _isVertical(path)),
        hasLength(1),
      );
    });

    test('containLabel ignores labels of hidden axes', () {
      Map<String, dynamic> option({required bool yShow}) => <String, dynamic>{
            'grid': <String, dynamic>{
              'left': 0,
              'top': 0,
              'right': 0,
              'bottom': 0,
              'containLabel': true,
            },
            'xAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['Mon', 'Tue'],
            },
            'yAxis': <String, dynamic>{
              'type': 'value',
              'show': yShow,
              'axisLabel': <String, dynamic>{
                'formatter': 'a-very-wide-y-label-{value}',
              },
            },
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'bar',
                'data': const <num>[1, 2],
              },
            ],
          };

      final visible = _builder(option(yShow: true));
      final visibleScene = ChartScene();
      visible.buildInto(visibleScene, const Size(400, 300));

      final hidden = _builder(option(yShow: false));
      final hiddenScene = ChartScene();
      hidden.buildInto(hiddenScene, const Size(400, 300));

      expect(hidden.plotRect.left, lessThan(visible.plotRect.left));
    });

    test('containLabel reserves room for varied-width y labels after shrink', () {
      // Reproduce C2: after shrinking, the category axis gets shorter and AxisLabelLayout's interval step grows,
      // so the actually drawn labels switch to another index subset, and wide labels missed during sampling get drawn
      // outside the canvas (seen before: plotRect.left=20 / label x=-108). Here 5 widths
      // x several category counts / canvas heights are used for regression, requiring every drawn y label to be
      // inside the canvas.
      List<String> labels(String pattern, int count) {
        String text(int i) {
          switch (pattern) {
            case 'sparse-wide':
              return i % 7 == 0 ? 'W' * 26 : 'n$i';
            case 'growing':
              return 'x' * (i % 24 + 1);
            case 'late-wide':
              return i > count - 120 && i % 3 == 0 ? 'LATE-WIDE-' * 2 : 'n$i';
            case 'step-shift':
              // Make wide labels land only in the "post-shrink" interval subset: 2000 categories /
              // at 800 height the pre-shrink step is 40 and post-shrink 41 (the bottom x-axis labels take
              // 20px); excluding multiples of 40 from the multiples of 41 hits the new subset.
              return i != 0 && i % 41 == 0 && i % 40 != 0
                  ? 'wide-label-42'
                  : 'n';
            case 'aligned-wide':
              return i % 11 == 0 ? 'aligned-wide-label' : 'n$i';
            default:
              return 'short';
          }
        }

        return <String>[for (var i = 0; i < count; i++) text(i)];
      }

      const patterns = <String>[
        'sparse-wide',
        'growing',
        'late-wide',
        'step-shift',
        'aligned-wide',
        'uniform',
      ];
      const heights = <double>[260, 400, 640, 900];

      for (final pattern in patterns) {
        for (final count in <int>[1200, 2000]) {
          for (final height in heights) {
            final names = labels(pattern, count);
            final option = <String, dynamic>{
              'grid': <String, dynamic>{
                'left': 0,
                'right': 0,
                'top': 0,
                'bottom': 0,
                'containLabel': true,
              },
              // x axis keeps its labels: the bottom reservation shortens the y axis, triggering the post-shrink
              // interval step change (a necessary condition for C2).
              'xAxis': <String, dynamic>{
                'type': 'category',
                'data': <String>[for (var i = 0; i < 10; i++) 'x$i'],
              },
              'yAxis': <String, dynamic>{
                'type': 'category',
                'data': names,
              },
              'series': <Map<String, dynamic>>[
                <String, dynamic>{
                  'type': 'line',
                  'data': <num>[for (var i = 0; i < count; i++) i % 10],
                },
              ],
            };
            final builder = _builder(option);
            final scene = ChartScene();
            builder.buildInto(scene, Size(400, height));

            final labelsInY = <TextElement>[];
            void visit(Element node) {
              // x-axis labels sit below the plot; only y-axis labels are collected (the trailing x-axis label sticking
              // out of the canvas is the existing ECharts legacy containLabel behavior).
              if (node is TextElement &&
                  node.id == 'axisLabel' &&
                  node.boundingRect.top < builder.plotRect.bottom) {
                labelsInY.add(node);
              }
              for (final child in node.children) {
                visit(child);
              }
            }

            final root = scene.layerRoot(ChartLayer.background);
            if (root != null) visit(root);

            expect(labelsInY, isNotEmpty,
                reason: '$pattern/$count/$height: no labels drawn');
            for (final label in labelsInY) {
              final reason = '$pattern/$count/$height "${label.spec.text}" '
                  'left=${label.boundingRect.left} '
                  'plotLeft=${builder.plotRect.left}';
              expect(label.boundingRect.left, greaterThanOrEqualTo(-0.01),
                  reason: reason);
              expect(label.boundingRect.right, lessThanOrEqualTo(400.01),
                  reason: reason);
            }
          }
        }
      }
    });

    test('containLabel measures only drawn labels on huge category axes', () {
      // 1000 categories: the old path measured every label on each build (1000+ TextPainter calls).
      // The new path measures only labels that AxisLabelLayout will draw after decimation (at most a few dozen).
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'containLabel': true,
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>[for (var i = 0; i < 1000; i++) 'c$i'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[for (var i = 0; i < 1000; i++) i % 17],
          },
        ],
      };
      final measurer = TextMeasurer();
      final builder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        measurer: measurer,
        optionOverrides: option,
        grid: option['grid'],
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      expect(measurer.misses, lessThan(120),
          reason: 'only the labels actually drawn should be measured, not all 1000 of them');

      final labels = <TextElement>[];
      void visit(Element node) {
        if (node is TextElement && node.id == 'axisLabel') labels.add(node);
        for (final child in node.children) {
          visit(child);
        }
      }

      final root = scene.layerRoot(ChartLayer.background);
      if (root != null) visit(root);
      expect(labels, isNotEmpty);
      // Space is still reserved for drawn labels after decimation: label anchors are not clipped by the canvas.
      for (final label in labels) {
        expect(label.boundingRect.center.dx, inInclusiveRange(0, 400));
        expect(label.boundingRect.center.dy, inInclusiveRange(0, 300));
      }
    });
  });

  group('axisLine.show / axisTick.show', () {
    Map<String, dynamic> chart({
      bool? xLine,
      bool? xTick,
      bool? yLine,
      bool? yTick,
    }) =>
        <String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': const <String>['Mon', 'Tue'],
            if (xLine != null) 'axisLine': <String, dynamic>{'show': xLine},
            if (xTick != null) 'axisTick': <String, dynamic>{'show': xTick},
          },
          'yAxis': <String, dynamic>{
            'type': 'value',
            if (yLine != null) 'axisLine': <String, dynamic>{'show': yLine},
            if (yTick != null) 'axisTick': <String, dynamic>{'show': yTick},
          },
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'data': const <num>[1, 2],
            },
          ],
        };

    test('axis lines and ticks are visible by default', () {
      final scene = ChartScene();
      _builder(chart()).buildInto(scene, const Size(400, 300));
      final paths = _pathsIn(scene.layerRoot(ChartLayer.background));
      expect(paths.where((path) => path.id == 'axisLine'), hasLength(2));
      expect(
        paths.where((path) => path.id == 'axisTick'),
        isNotEmpty,
      );
    });

    test('yAxis axisLine / axisTick show:false hides only the y axis', () {
      final scene = ChartScene();
      _builder(chart(yLine: false, yTick: false))
          .buildInto(scene, const Size(400, 300));
      final paths = _pathsIn(scene.layerRoot(ChartLayer.background));

      expect(
        paths.where((path) => path.id == 'axisLine' && _isVertical(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isHorizontal(path)),
        isEmpty,
      );
      // The x axis line / ticks are unaffected.
      expect(
        paths.where((path) => path.id == 'axisLine' && _isHorizontal(path)),
        hasLength(1),
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isVertical(path)),
        isNotEmpty,
      );
    });

    test('xAxis axisLine / axisTick show:false hides only the x axis', () {
      final scene = ChartScene();
      _builder(chart(xLine: false, xTick: false))
          .buildInto(scene, const Size(400, 300));
      final paths = _pathsIn(scene.layerRoot(ChartLayer.background));

      expect(
        paths.where((path) => path.id == 'axisLine' && _isHorizontal(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isVertical(path)),
        isEmpty,
      );
      expect(
        paths.where((path) => path.id == 'axisLine' && _isVertical(path)),
        hasLength(1),
      );
      expect(
        paths.where((path) => path.id == 'axisTick' && _isHorizontal(path)),
        isNotEmpty,
      );
    });

    test('splitLine / labels are unaffected by axisLine / axisTick switches',
        () {
      final scene = ChartScene();
      _builder(chart(yLine: false, yTick: false))
          .buildInto(scene, const Size(400, 300));
      final paths = _pathsIn(scene.layerRoot(ChartLayer.background));
      final texts = _textsIn(scene.layerRoot(ChartLayer.background));

      expect(
        paths.where((path) => path.id == 'splitLine'),
        isNotEmpty,
        reason: 'the value y axis splitLine should still be drawn',
      );
      expect(texts, containsAll(<String>['Mon', 'Tue']));
    });
  });
}
