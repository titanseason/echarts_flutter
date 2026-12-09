import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Geometry and label contract for typed markPoint / markLine / markArea (SP6-B1).
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) => ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      );

  Map<String, dynamic> optionWith(
    List<Map<String, dynamic>> series, {
    List<String> categories = const <String>['a', 'b', 'c', 'd'],
    Map<String, dynamic>? visualMap,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'boundaryGap': false,
        'data': categories,
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      if (visualMap != null) 'visualMap': visualMap,
      'series': series,
    };
  }

  GroupElement seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series)! as GroupElement;

  List<Element> flatten(Element root) => <Element>[
        root,
        for (final child in root.children) ...flatten(child),
      ];

  List<PathElement> pathsIn(Element root) =>
      flatten(root).whereType<PathElement>().toList();

  List<TextElement> textsIn(Element root) =>
      flatten(root).whereType<TextElement>().toList();

  GroupElement groupById(GroupElement root, String id) {
    for (final element in flatten(root)) {
      if (element is GroupElement && element.id == id) return element;
    }
    throw StateError('group "$id" not found');
  }

  /// Take only paths in the markLine / markPoint subgroups, avoiding lines and symbols.
  List<PathElement> markPaths(GroupElement root, String id) =>
      pathsIn(groupById(root, id));

  /// Segments in the markLine subgroup (excluding default endpoint symbols).
  List<PathElement> markLineStrokes(GroupElement root) =>
      markPaths(root, 'markLine').where((path) => path.stroke != null).toList();

  /// The rendered rectangle of the [dataIndex]-th bar of the [seriesIndex]-th series.
  ///
  /// Take geometry directly from the bar element's path bounding box, instead of deriving expected values from the markPoint implementation.
  Rect barItemRect(ChartScene scene, int seriesIndex, int dataIndex) {
    final seriesGroups =
        seriesRoot(scene).children.whereType<GroupElement>().toList();
    final id = 'series:$seriesIndex:item:$dataIndex';
    final path = flatten(seriesGroups[seriesIndex])
        .whereType<PathElement>()
        .firstWhere((element) => element.id == id);
    return path.path.getBounds();
  }

  group('typed markPoint', () {
    test('max / min land on the actual data points and label their values', () {
      const data = <num>[10, 11, 13, 11, 12, 12, 9];
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': data,
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'max', 'name': 'Max'},
              <String, dynamic>{'type': 'min', 'name': 'Min'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final paths = markPaths(seriesRoot(scene), 'markPoint');

      expect(paths, hasLength(2));
      final maxPoint = coord.toPixelByIndex(2, 13);
      final minPoint = coord.toPixelByIndex(6, 9);
      // The default pin's tip lands on the data point and its bounding-box center is on the bulb, so center cannot be asserted.
      final maxBounds = paths[0].path.getBounds();
      final minBounds = paths[1].path.getBounds();
      expect(maxBounds.bottom, closeTo(maxPoint.dy, 0.01));
      expect(maxPoint.dx, inInclusiveRange(maxBounds.left, maxBounds.right));
      expect(minBounds.bottom, closeTo(minPoint.dy, 0.01));
      expect(minPoint.dx, inInclusiveRange(minBounds.left, minBounds.right));
      // The ECharts markPoint default label is the data value, not the name.
      expect(
        textsIn(groupById(seriesRoot(scene), 'markPoint'))
            .map((text) => text.spec.text),
        <String>['13', '9'],
      );
    });

    test('average snaps to the data point closest to the mean', () {
      // Mean = 13/3 ≈ 4.33 -> the nearest is the value 2 at index 2.
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 10, 2],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'average'},
            ],
          },
        },
      ], categories: const <String>[
        'a',
        'b',
        'c'
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final path = markPaths(seriesRoot(scene), 'markPoint').single;
      final expected = coord.toPixelByIndex(2, 2);
      final bounds = path.path.getBounds();
      expect(bounds.bottom, closeTo(expected.dy, 0.01));
      expect(expected.dx, inInclusiveRange(bounds.left, bounds.right));
    });

    test('explicit xAxis / yAxis position works and value is the label', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, -2, 2, 5],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'Weekly Low',
                'value': -2,
                'xAxis': 1,
                'yAxis': -1.5,
              },
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final root = seriesRoot(scene);
      final path = markPaths(root, 'markPoint').single;
      final expected = coord.toPixel(1, -1.5);
      final bounds = path.path.getBounds();
      expect(bounds.bottom, closeTo(expected.dy, 0.01));
      expect(expected.dx, inInclusiveRange(bounds.left, bounds.right));
      expect(
        textsIn(groupById(root, 'markPoint')).single.spec.text,
        '-2',
      );
    });

    test('symbol / symbolSize / itemStyle are honored', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'coord': <num>[1, 2],
                'symbol': 'rect',
                'symbolSize': 12,
                'itemStyle': <String, dynamic>{
                  'color': '#ff0000',
                  'borderColor': '#00ff00',
                  'borderWidth': 2,
                },
              },
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final path = markPaths(seriesRoot(scene), 'markPoint').single;
      final bounds = path.path.getBounds();
      expect(bounds.width, closeTo(12, 0.01));
      expect(bounds.height, closeTo(12, 0.01));
      expect(path.fill!.color, const Color(0xFFFF0000));
      expect(path.stroke!.color, const Color(0xFF00FF00));
    });

    test('unsupported statistic type is skipped, not drawn at 0', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'median'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(markPaths(seriesRoot(scene), 'markPoint'), isEmpty);
    });
  });

  group('markPoint bar column offset', () {
    Map<String, dynamic> barOption(
      List<Map<String, dynamic>> series, {
      bool horizontal = false,
    }) {
      return <String, dynamic>{
        'xAxis': horizontal
            ? <String, dynamic>{'type': 'value'}
            : <String, dynamic>{
                'type': 'category',
                'data': <String>['a', 'b', 'c', 'd'],
              },
        'yAxis': horizontal
            ? <String, dynamic>{
                'type': 'category',
                'data': <String>['a', 'b', 'c', 'd'],
              }
            : <String, dynamic>{'type': 'value'},
        'series': series,
      };
    }

    Map<String, dynamic> seriesWithStats(
      List<num> data, {
      String type = 'bar',
    }) {
      return <String, dynamic>{
        'type': type,
        'data': data,
        'markPoint': <String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'max'},
            <String, dynamic>{'type': 'min'},
          ],
        },
      };
    }

    test('max / min pins sit on their own bar column, not the band center', () {
      final builder = builderFor(barOption(<Map<String, dynamic>>[
        seriesWithStats(<num>[10, 20, 30, 40]),
        seriesWithStats(<num>[5, 20, 30, 40]),
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final seriesGroups =
          seriesRoot(scene).children.whereType<GroupElement>().toList();

      for (final (dataIndex, markIndex, leftValue, rightValue)
          in <(int, int, num, num)>[
        (3, 0, 40, 40),
        (0, 1, 10, 5),
      ]) {
        // markPoint.data order is fixed as max / min, corresponding to dataIndex 3 / 0.
        final leftPin =
            markPaths(seriesGroups[0], 'markPoint')[markIndex].path.getBounds();
        final rightPin =
            markPaths(seriesGroups[1], 'markPoint')[markIndex].path.getBounds();
        final leftBar = barItemRect(scene, 0, dataIndex);
        final rightBar = barItemRect(scene, 1, dataIndex);
        // A pin's `Path.getBounds()` includes arc control points and is not fully symmetric left/right; the tip x is read from
        // the inside label center (the label anchor shares the tip's x).
        final leftLabels = textsIn(groupById(seriesGroups[0], 'markPoint'));
        final rightLabels = textsIn(groupById(seriesGroups[1], 'markPoint'));
        final leftX = leftLabels[markIndex].boundingRect.center.dx;
        final rightX = rightLabels[markIndex].boundingRect.center.dx;

        expect(leftX, closeTo(leftBar.center.dx, 0.01));
        expect(rightX, closeTo(rightBar.center.dx, 0.01));
        // Two bars split to either side of the category band center, and the pin must follow its bar.
        expect(leftBar.center.dx, lessThan(rightBar.center.dx));
        expect(leftX, isNot(closeTo(rightX, 0.01)));
        expect(leftX, isNot(closeTo(coord.xToPixel(dataIndex), 0.01)));
        // Tips still land on their own data points.
        expect(leftPin.bottom, closeTo(coord.yToPixel(leftValue), 0.01));
        expect(rightPin.bottom, closeTo(coord.yToPixel(rightValue), 0.01));
      }
    });

    test('horizontal bars shift the pin on y instead of x', () {
      final builder = builderFor(barOption(<Map<String, dynamic>>[
        seriesWithStats(<num>[10, 20, 30, 40]),
        seriesWithStats(<num>[5, 20, 30, 40]),
      ], horizontal: true));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final seriesGroups =
          seriesRoot(scene).children.whereType<GroupElement>().toList();

      for (final (dataIndex, markIndex, leftValue, rightValue)
          in <(int, int, num, num)>[
        (3, 0, 40, 40),
        (0, 1, 10, 5),
      ]) {
        final leftPin =
            markPaths(seriesGroups[0], 'markPoint')[markIndex].path.getBounds();
        final rightPin =
            markPaths(seriesGroups[1], 'markPoint')[markIndex].path.getBounds();
        final leftBar = barItemRect(scene, 0, dataIndex);
        final rightBar = barItemRect(scene, 1, dataIndex);
        final leftLabels = textsIn(groupById(seriesGroups[0], 'markPoint'));
        final rightLabels = textsIn(groupById(seriesGroups[1], 'markPoint'));

        // Pin tip = midpoint of the bounding box's bottom edge; for horizontal bars the column offset lands on y.
        expect(leftPin.bottom, closeTo(leftBar.center.dy, 0.01));
        expect(rightPin.bottom, closeTo(rightBar.center.dy, 0.01));
        expect(leftBar.center.dy, isNot(closeTo(rightBar.center.dy, 0.01)));
        expect(leftPin.bottom, isNot(closeTo(rightPin.bottom, 0.01)));
        // x still sits on the numeric endpoint, unpolluted by the column offset; the tip x is read from the label center.
        expect(
          leftLabels[markIndex].boundingRect.center.dx,
          closeTo(coord.xToPixel(leftValue), 0.01),
        );
        expect(
          rightLabels[markIndex].boundingRect.center.dx,
          closeTo(coord.xToPixel(rightValue), 0.01),
        );
      }
    });

    test('explicit xAxis / yAxis and coord forms also carry the offset', () {
      final builder = builderFor(barOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30, 40],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[5, 20, 30, 40],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': 40,
                'xAxis': 3,
                'yAxis': 40,
              },
              <String, dynamic>{
                'value': 40,
                'coord': <num>[3, 40],
              },
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final seriesGroups =
          seriesRoot(scene).children.whereType<GroupElement>().toList();
      final pins = markPaths(seriesGroups[1], 'markPoint');
      final labels = textsIn(groupById(seriesGroups[1], 'markPoint'));
      final bar = barItemRect(scene, 1, 3);

      expect(pins, hasLength(2));
      expect(labels, hasLength(2));
      for (var i = 0; i < pins.length; i++) {
        final bounds = pins[i].path.getBounds();
        expect(labels[i].boundingRect.center.dx, closeTo(bar.center.dx, 0.01));
        expect(bounds.bottom, closeTo(coord.yToPixel(40), 0.01));
        expect(labels[i].boundingRect.center.dx,
            isNot(closeTo(coord.xToPixel(3), 0.01)));
      }
    });

    test('line markPoint keeps the category center next to bar columns', () {
      final builder = builderFor(barOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30, 40],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[5, 20, 30, 40],
        },
        <String, dynamic>{
          'type': 'line',
          'data': <num>[10, 20, 30, 40],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'max'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final seriesGroups =
          seriesRoot(scene).children.whereType<GroupElement>().toList();
      final pin =
          markPaths(seriesGroups[2], 'markPoint').single.path.getBounds();
      final label =
          textsIn(groupById(seriesGroups[2], 'markPoint')).single.boundingRect;

      expect(label.center.dx, closeTo(coord.xToPixel(3), 0.01));
      expect(
        label.center.dx,
        isNot(closeTo(barItemRect(scene, 0, 3).center.dx, 0.01)),
      );
      expect(pin.bottom, closeTo(coord.yToPixel(40), 0.01));
    });

    test('scatter pin label may overflow plot.top and stays in the pin head',
        () {
      // Same shape as the EX-scatter-weight max point: 177.8 / 116.4 hug the top of the y axis.
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'value',
          'min': 150,
          'max': 185,
        },
        'yAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 120,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'data': <List<num>>[
              <num>[160, 50],
              <num>[177.8, 116.4],
              <num>[170, 60],
            ],
            'markPoint': <String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'max'},
              ],
            },
          },
        ],
      });
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final root = seriesRoot(scene);
      final pin = markPaths(root, 'markPoint').single.path.getBounds();
      final tip = coord.toPixel(177.8, 116.4);
      final label = textsIn(groupById(root, 'markPoint')).single.boundingRect;

      // The tip is still on the data point (the pin bounding box includes arc control points, so x is read from the label center).
      expect(label.center.dx, closeTo(tip.dx, 0.01));
      expect(pin.bottom, closeTo(tip.dy, 0.01));
      // ECharts `Symbol.calculateTextPosition()`: for pin + inside, the label center is at
      // 40% of the symbol bounding box's height. Default 50px pin: r = 0.3w,
      // dy = r² / (h - r), bounding box height h - dy, so the label is 0.6 * (h - dy) from the tip
      // = 26.1429, closer to the tip than the bulb center (28.5714).
      const tipOffset = 26.142857142857142;
      expect(label.center.dy, closeTo(tip.dy - tipOffset, 0.1));
      // The label center is still inside the pin head circle (r = 15, center 28.5714 from the tip).
      const headCenterOffset = 28.571428571428573;
      final headCenter = Offset(tip.dx, tip.dy - headCenterOffset);
      expect((label.center - headCenter).distance, lessThan(15));
      expect(pin.contains(label.center), isTrue);
      // ECharts allows markPoint labels to overflow the grid; they must not be clamped back to plot.top.
      expect(label.center.dy, lessThan(builder.plotRect.top));
      expect(label.top, lessThan(builder.plotRect.top));
    });
  });

  group('typed markLine', () {
    test('average / max / min draw full-width horizontal lines', () {
      const data = <num>[10, 11, 13, 11, 12, 12, 9];
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': data,
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'average', 'name': 'Avg'},
              <String, dynamic>{'type': 'max'},
              <String, dynamic>{'type': 'min'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final plot = builder.plotRect;
      final paths = markLineStrokes(seriesRoot(scene));
      expect(paths, hasLength(3));

      final expected = <double>[
        coord.yToPixel(11.14), // precision defaults to 2
        coord.yToPixel(13),
        coord.yToPixel(9),
      ];
      for (var i = 0; i < paths.length; i++) {
        final bounds = paths[i].path.getBounds();
        expect(bounds.left, closeTo(plot.left, 0.01));
        expect(bounds.right, closeTo(plot.right, 0.01));
        expect(bounds.center.dy, closeTo(expected[i], 0.01));
      }
      // precision defaults to 2: the average label is 11.14.
      expect(
        textsIn(groupById(seriesRoot(scene), 'markLine'))
            .map((text) => text.spec.text),
        containsAll(<String>['11.14', '13', '9']),
      );
    });

    test('top-level symbolSize array is [width, height] for both endpoints',
        () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'symbol': <String>['circle', 'arrow'],
            'symbolSize': <num>[8, 16],
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'xAxis': 1},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final marks = markPaths(seriesRoot(scene), 'markLine');
      final symbols = marks
          .where((path) => path.fill != null && path.stroke == null)
          .toList();
      expect(symbols, hasLength(2));

      // Vertical line endpoints cause no width/height swap: circle 8x8, arrow 10.67x16.
      final circle = symbols.firstWhere(
        (path) => path.path.getBounds().width == path.path.getBounds().height,
      );
      final circleBounds = circle.path.getBounds();
      expect(circleBounds.width, closeTo(8, 0.01));
      expect(circleBounds.height, closeTo(8, 0.01));

      final arrow = symbols.firstWhere((path) => !identical(path, circle));
      final arrowBounds = arrow.path.getBounds();
      expect(arrowBounds.width, closeTo(16 * 2 / 3, 0.01));
      expect(arrowBounds.height, closeTo(16, 0.01));
    });

    test('explicit symbolSize [10, 20] applies to both endpoints', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'symbolSize': <num>[10, 20],
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'xAxis': 1},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final symbols = markPaths(seriesRoot(scene), 'markLine')
          .where((path) => path.fill != null && path.stroke == null)
          .toList();
      expect(symbols, hasLength(2));
      final circle = symbols.firstWhere(
        (path) => path.path.getBounds().width == path.path.getBounds().height,
      );
      final circleBounds = circle.path.getBounds();
      // circle takes the short side 10 as its diameter; it must not become a 10x20 ellipse.
      expect(circleBounds.width, closeTo(10, 0.01));
      expect(circleBounds.height, closeTo(10, 0.01));
      final arrow = symbols.firstWhere((path) => !identical(path, circle));
      final arrowBounds = arrow.path.getBounds();
      expect(arrowBounds.width, closeTo(20 * 2 / 3, 0.01));
      expect(arrowBounds.height, closeTo(20, 0.01));
    });

    test('numeric symbolSize stays square for both endpoints', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'symbolSize': 12,
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'xAxis': 1},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final symbols = markPaths(seriesRoot(scene), 'markLine')
          .where((path) => path.fill != null && path.stroke == null)
          .toList();
      expect(symbols, hasLength(2));
      final circle = symbols.firstWhere(
        (path) => path.path.getBounds().width == path.path.getBounds().height,
      );
      expect(circle.path.getBounds().width, closeTo(12, 0.01));
      final arrow = symbols.firstWhere((path) => !identical(path, circle));
      expect(arrow.path.getBounds().width, closeTo(16, 0.01));
      expect(arrow.path.getBounds().height, closeTo(12, 0.01));
    });

    test('label position start / middle / end and {b} formatter', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[0.3, 1.4, 1.2, 1.0],
          'markLine': <String, dynamic>{
            'label': <String, dynamic>{
              'distance': <num>[20, 8],
            },
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'start',
                'yAxis': 1.3,
                'label': <String, dynamic>{
                  'formatter': '{b}',
                  'position': 'start',
                },
              },
              <String, dynamic>{
                'name': 'middle',
                'yAxis': 1.0,
                'label': <String, dynamic>{
                  'formatter': '{b}',
                  'position': 'middle',
                },
              },
              <String, dynamic>{
                'name': 'end',
                'yAxis': 0.5,
                'label': <String, dynamic>{
                  'formatter': '{b}',
                  'position': 'end',
                },
              },
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final plot = builder.plotRect;
      final texts = textsIn(groupById(seriesRoot(scene), 'markLine'));

      final start = texts.firstWhere((t) => t.spec.text == 'start');
      final middle = texts.firstWhere((t) => t.spec.text == 'middle');
      final end = texts.firstWhere((t) => t.spec.text == 'end');

      // start: should right-align to the line's left end - 20; when the label overflows the plot it is clamped back to plot.left.
      expect(start.boundingRect.left, closeTo(plot.left, 0.01));
      expect(
        start.boundingRect.center.dy,
        closeTo(coord.yToPixel(1.3), 0.01),
      );
      // middle: centered on the midpoint, text bottom edge at line - 8 (distance[1]).
      expect(middle.boundingRect.center.dx, closeTo(plot.center.dx, 0.5));
      expect(
        middle.boundingRect.bottom,
        closeTo(coord.yToPixel(1.0) - 8, 0.01),
      );
      // end: should left-align to the line's right end + 20; when it overflows the plot it is clamped back to plot.right.
      expect(end.boundingRect.right, closeTo(plot.right, 0.01));
      expect(end.boundingRect.center.dy, closeTo(coord.yToPixel(0.5), 0.01));
    });

    test('xAxis accepts a category name and draws a vertical line', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'xAxis': 'b'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final plot = builder.plotRect;
      final markPath = markLineStrokes(seriesRoot(scene)).single.path;
      // ECharts markLine defaults to dashed: the path is made of several solid segments.
      expect(markPath.computeMetrics().length, greaterThan(1));
      final bounds = markPath.getBounds();
      expect(bounds.top, closeTo(plot.top, 0.01));
      expect(bounds.bottom, closeTo(plot.bottom, 0.01));
      expect(bounds.center.dx, closeTo(coord.xToPixel(1), 0.01));
    });

    test('two-point segment resolves x percent + yAxis statistic', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, -2, 5, 2],
          'markLine': <String, dynamic>{
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'x': '90%', 'yAxis': 'max'},
                <String, dynamic>{
                  'type': 'max',
                  'label': <String, dynamic>{
                    'position': 'start',
                    'formatter': 'Max',
                  },
                },
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(600, 400));
      final coord = builder.cartesian!;
      const maxIndex = 2;
      final maxPoint = coord.toPixelByIndex(maxIndex, 5);
      final bounds = markLineStrokes(seriesRoot(scene)).single.path.getBounds();
      // x = 90% * chart width (not plot width).
      expect(bounds.right, closeTo(540, 0.01));
      expect(bounds.left, closeTo(maxPoint.dx, 0.01));
      expect(bounds.center.dy, closeTo(maxPoint.dy, 0.01));
      final debugTexts = textsIn(groupById(seriesRoot(scene), 'markLine'))
          .map((t) => t.spec.text)
          .toList();
      expect(debugTexts, <String>['Max']);
    });

    test('unknown category name is skipped, not mapped to a numeric index', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'xAxis': 'not-a-category'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(markPaths(seriesRoot(scene), 'markLine'), isEmpty);
    });

    test('unsupported markLine item is skipped', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markLine': <String, dynamic>{
            'data': <Object?>[
              <String, dynamic>{'name': 'nowhere'},
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(markPaths(seriesRoot(scene), 'markLine'), isEmpty);
    });
  });

  group('markArea', () {
    Map<String, dynamic> areaLine(bool withAreas) => optionWith(
          <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'data': <num>[1, 2, 3, 4],
              if (withAreas)
                'markArea': <String, dynamic>{
                  'itemStyle': <String, dynamic>{
                    'color': 'rgba(255, 173, 177, 0.4)',
                  },
                  'data': <Object?>[
                    <Object?>[
                      <String, dynamic>{'name': 'Peak', 'xAxis': 'b'},
                      <String, dynamic>{'xAxis': 'd'},
                    ],
                  ],
                },
            },
          ],
        );

    test('category x endpoints produce a full-height below-data rectangle', () {
      final builder = builderFor(areaLine(true));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final plot = builder.plotRect;
      final root = seriesRoot(scene);
      final area = groupById(root, 'markArea');
      final rect = area.children.whereType<PathElement>().single;
      final bounds = rect.path.getBounds();

      expect(bounds.left, closeTo(coord.xToPixel(1), 0.01));
      expect(bounds.right, closeTo(coord.xToPixel(3), 0.01));
      expect(bounds.top, closeTo(plot.top, 0.01));
      expect(bounds.bottom, closeTo(plot.bottom, 0.01));
      expect(rect.fill!.color, const Color(0x66FFADB1));

      // The area group must come before the line path (drawn first -> below the data). The line path is in the data subgroup.
      final seriesGroup = root.children.whereType<GroupElement>().single;
      final ordered = flatten(seriesGroup);
      final lineIndex = ordered.indexWhere(
        (child) => child is PathElement && child.stroke != null,
      );
      final areaIndex = ordered.indexWhere(
        (child) => child is GroupElement && child.id == 'markArea',
      );
      expect(areaIndex, greaterThanOrEqualTo(0));
      expect(areaIndex, lessThan(lineIndex));
    });

    test('itemStyle.opacity multiplies on top of rgba alpha', () {
      final option = areaLine(true);
      final series = (option['series'] as List).single as Map<String, dynamic>;
      final markArea = series['markArea'] as Map<String, dynamic>;
      (markArea['itemStyle'] as Map<String, dynamic>)['opacity'] = 0.5;
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final area = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      expect(area.opacity, closeTo(0.5, 1e-9));
    });

    test('explicit yAxis values produce a partial-height rectangle', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markArea': <String, dynamic>{
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'b', 'yAxis': 1},
                <String, dynamic>{'xAxis': 'd', 'yAxis': 3},
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final coord = builder.cartesian!;
      final bounds = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single
          .path
          .getBounds();
      expect(bounds.left, closeTo(coord.xToPixel(1), 0.01));
      expect(bounds.right, closeTo(coord.xToPixel(3), 0.01));
      expect(bounds.top, closeTo(coord.yToPixel(3), 0.01));
      expect(bounds.bottom, closeTo(coord.yToPixel(1), 0.01));
    });

    test('itemStyle border draws dashed stroke over transparent fill', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markArea': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'color': 'transparent',
              'borderColor': 'red',
              'borderWidth': 2,
              'borderType': 'dashed',
            },
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'a'},
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final rect = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      expect(rect.fill!.color, const Color(0x00000000));
      expect(rect.stroke, isNotNull);
      expect(rect.stroke!.color, const Color(0xFFFF0000));
      expect(rect.strokeWidth, 2);
      expect(rect.stroke!.strokeWidth, 2);
      expect(rect.dashPattern, <double>[8, 4]);
    });

    test('borderColor without borderWidth stays unstroked (default 0)', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markArea': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'color': 'transparent',
              'borderColor': 'red',
            },
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'a'},
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final rect = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      // ECharts `MarkAreaModel` defaults to borderWidth = 0: writing only borderColor
      // produces no visible border and does not fall back to 1px.
      expect(rect.stroke, isNull);
      expect(rect.strokeWidth, 0);
      expect(rect.fill!.color, const Color(0x00000000));
    });

    test('data item itemStyle overrides top-level border', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markArea': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'borderColor': 'blue',
              'borderWidth': 1,
              'borderType': 'solid',
            },
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{
                  'xAxis': 'a',
                  'itemStyle': <String, dynamic>{
                    'borderColor': 'red',
                    'borderWidth': 3,
                    'borderType': 'dotted',
                  },
                },
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final rect = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      expect(rect.stroke!.color, const Color(0xFFFF0000));
      expect(rect.strokeWidth, 3);
      expect(rect.dashPattern, <double>[3]);
    });

    test('border falls back to the series color without borderColor', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markArea': <String, dynamic>{
            'itemStyle': <String, dynamic>{
              'color': 'transparent',
              'borderWidth': 1,
              'borderType': 'dashed',
            },
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'a'},
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final rect = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      expect(rect.stroke!.color, ThemeModel.light.colorPalette.first);
      expect(rect.dashPattern, <double>[4, 2]);
    });

    test('no border options keeps the fill-only rectangle', () {
      final builder = builderFor(areaLine(true));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final rect = groupById(seriesRoot(scene), 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      expect(rect.stroke, isNull);
      expect(rect.dashPattern, isNull);
    });

    test('transparent markArea fill does not cover scatter symbols', () {
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'scale': true},
        'yAxis': <String, dynamic>{'type': 'value', 'scale': true},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'data': <Object?>[
              <num>[1, 2],
              <num>[2, 3],
              <num>[3, 4],
            ],
            'markArea': <String, dynamic>{
              'itemStyle': <String, dynamic>{
                'color': 'transparent',
                'borderWidth': 1,
                'borderType': 'dashed',
              },
              'data': <Object?>[
                <Object?>[
                  <String, dynamic>{'xAxis': 'min', 'yAxis': 'min'},
                  <String, dynamic>{'xAxis': 'max', 'yAxis': 'max'},
                ],
              ],
            },
          },
        ],
      });
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final seriesGroup =
          seriesRoot(scene).children.whereType<GroupElement>().single;
      final area = groupById(seriesRoot(scene), 'markArea');
      // The region is drawn first, the scatter after; transparent fill + visible dashed stroke.
      expect(seriesGroup.children.first, area);
      final rect = area.children.whereType<PathElement>().single;
      expect(rect.fill!.color.alpha, 0);
      expect(rect.stroke, isNotNull);
      expect(
        pathsIn(seriesGroup)
            .where((path) => path.id?.contains(':item:') ?? false),
        hasLength(3),
      );
    });

    test('markArea is not a data item for tooltip / emphasis', () {
      final builder = builderFor(areaLine(true));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(builder.interaction!.points, hasLength(4));
      expect(
        builder.interaction!.points.map((point) => point.dataIndex),
        <int>[0, 1, 2, 3],
      );
      expect(groupById(seriesRoot(scene), 'markArea').hitTestEnabled, isFalse);
      expect(textsIn(groupById(seriesRoot(scene), 'markArea')).single.spec.text,
          'Peak');
    });

    test('single-endpoint markArea is skipped', () {
      final builder = builderFor(optionWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <num>[1, 2, 3, 4],
          'markArea': <String, dynamic>{
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'b'},
              ],
            ],
          },
        },
      ]));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(
        flatten(seriesRoot(scene))
            .whereType<GroupElement>()
            .where((group) => group.id == 'markArea'),
        isEmpty,
      );
    });
  });

  test('horizontal bar typed marks use the value axis for x', () {
    final builder = builderFor(<String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'value'},
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'max'},
            ],
          },
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'average'},
            ],
          },
        },
      ],
    });
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final coord = builder.cartesian!;
    final plot = builder.plotRect;
    final root = seriesRoot(scene);

    // max = 30 -> x=30, y=index 2.
    final point = markPaths(root, 'markPoint').single.path.getBounds();
    final expected = coord.toPixel(30, 2);
    expect(point.bottom, closeTo(expected.dy, 0.01));
    expect(expected.dx, inInclusiveRange(point.left, point.right));
    expect(
      textsIn(groupById(root, 'markPoint')).single.spec.text,
      '30',
    );

    // average = 20 -> a vertical line at x=20, spanning the full plot height.
    final line = markLineStrokes(root).single.path.getBounds();
    expect(line.top, closeTo(plot.top, 0.01));
    expect(line.bottom, closeTo(plot.bottom, 0.01));
    expect(line.center.dx, closeTo(coord.xToPixel(20), 0.01));
    expect(
      textsIn(groupById(root, 'markLine')).single.spec.text,
      '20',
    );
  });

  test('stacked bar typed marks use stacked values for statistics', () {
    final builder = builderFor(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'stack': 't',
          'data': <num>[1, 2],
        },
        <String, dynamic>{
          'type': 'bar',
          'stack': 't',
          'data': <num>[3, 4],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'max'},
            ],
          },
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'average'},
            ],
          },
        },
      ],
    });
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final coord = builder.cartesian!;
    final root = seriesRoot(scene);

    // The second stack = [1+3, 2+4] = [4, 6]; max lands at index 1 with stacked value 6.
    final point = markPaths(root, 'markPoint').single.path.getBounds();
    final expected = coord.toPixelByIndex(1, 6);
    expect(point.bottom, closeTo(expected.dy, 0.01));
    expect(expected.dx, inInclusiveRange(point.left, point.right));
    // The label is still the raw value 4 (not the stacked value 6).
    expect(textsIn(groupById(root, 'markPoint')).single.spec.text, '4');
    // average = (4 + 6) / 2 = 5.
    expect(
      markLineStrokes(root).single.path.getBounds().center.dy,
      closeTo(coord.yToPixel(5), 0.01),
    );
  });

  test('top-level markPoint symbol / symbolSize are inherited', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markPoint': <String, dynamic>{
          'symbol': 'rect',
          'symbolSize': 12,
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'coord': <num>[1, 2]
            },
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final bounds =
        markPaths(seriesRoot(scene), 'markPoint').single.path.getBounds();
    expect(bounds.width, closeTo(12, 0.01));
    expect(bounds.height, closeTo(12, 0.01));
  });

  test('diagonal markLine end arrow points along the line (body behind end)',
      () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markLine': <String, dynamic>{
          'symbol': <String>['none', 'arrow'],
          'symbolSize': <num>[8, 8],
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{
                'coord': <num>[0, 0]
              },
              <String, dynamic>{
                'coord': <num>[3, 3]
              },
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final coord = builder.cartesian!;
    final paths = markPaths(seriesRoot(scene), 'markLine');
    final line = paths.firstWhere((path) => path.stroke != null);
    final arrow = paths.firstWhere((path) => path.fill != null);
    expect(line, isNotNull);
    final end = coord.toPixel(3, 3);
    final bounds = arrow.path.getBounds();
    // The segment points up-right; the arrow tip is at the end, and its shaft should lie behind the end (bottom left),
    // not ahead of it or mirrored to the bottom right.
    expect(bounds.center.dx, lessThan(end.dx));
    expect(bounds.center.dy, greaterThan(end.dy));
  });

  test('two-point markLine endpoint without both dimensions is skipped', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markLine': <String, dynamic>{
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{'yAxis': 2},
              <String, dynamic>{
                'coord': <num>[1, 3]
              },
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    expect(markPaths(seriesRoot(scene), 'markLine'), isEmpty);
  });

  test('markArea label prefers the end (right-bottom) name', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markArea': <String, dynamic>{
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{'name': 'start-name', 'xAxis': 'a'},
              <String, dynamic>{'name': 'end-name', 'xAxis': 'c'},
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    expect(
      textsIn(groupById(seriesRoot(scene), 'markArea')).single.spec.text,
      'end-name',
    );
  });

  test('markArea partial coord falls back to the missing boundary', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markArea': <String, dynamic>{
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{
                'coord': <Object?>[1, null]
              },
              <String, dynamic>{'xAxis': 3},
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final coord = builder.cartesian!;
    final plot = builder.plotRect;
    final bounds = groupById(seriesRoot(scene), 'markArea')
        .children
        .whereType<PathElement>()
        .single
        .path
        .getBounds();
    expect(bounds.left, closeTo(coord.xToPixel(1), 0.01));
    expect(bounds.right, closeTo(coord.xToPixel(3), 0.01));
    expect(bounds.top, closeTo(plot.top, 0.01));
    expect(bounds.bottom, closeTo(plot.bottom, 0.01));
  });

  test('existing explicit coord markLine still works', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markLine': <String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'coord': <List<num>>[
                <num>[0, 1],
                <num>[3, 4],
              ],
            },
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final coord = builder.cartesian!;
    final bounds = markLineStrokes(seriesRoot(scene)).single.path.getBounds();
    final from = coord.toPixel(0, 1);
    final to = coord.toPixel(3, 4);
    expect(bounds.left, closeTo(from.dx, 0.01));
    expect(bounds.top, closeTo(to.dy, 0.01));
    expect(bounds.right, closeTo(to.dx, 0.01));
    expect(bounds.bottom, closeTo(from.dy, 0.01));
  });

  test('markLine middle label rotates along a diagonal segment', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markLine': <String, dynamic>{
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{
                'coord': <num>[0, 0]
              },
              <String, dynamic>{
                'coord': <num>[3, 3]
              },
              <String, dynamic>{
                'label': <String, dynamic>{
                  'position': 'middle',
                  'formatter': 'diag',
                },
              },
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final label = textsIn(groupById(seriesRoot(scene), 'markLine'))
        .firstWhere((text) => text.spec.text == 'diag');
    // The rotation matrix is no longer unit-normalized (it is the identity matrix only for horizontal lines).
    expect(label.transform.isIdentity(), isFalse);
    // The segment points up-right, and ECharts' rotation is the mathematical positive angle (counterclockwise +45°);
    // Flutter rotateZ's positive angle is clockwise, so the sin component must be negative.
    expect(label.transform.storage[1], lessThan(0));
  });

  test('markArea on bar follows series blur', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
          'emphasis': <String, dynamic>{'focus': 'self'},
          'markArea': <String, dynamic>{
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'a'},
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ],
    };
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
      emphasisTarget: EmphasisTarget.series(seriesIndex: 0),
    );
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final area = groupById(seriesRoot(scene), 'markArea')
        .children
        .whereType<PathElement>()
        .single;
    expect(area.opacity, closeTo(0.1, 1e-9));
  });

  test('markArea on heatmap follows series blur', () {
    final option = <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['u', 'v'],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': <List<num>>[
            <num>[0, 0, 1],
            <num>[1, 0, 2],
          ],
          'emphasis': <String, dynamic>{'focus': 'self'},
          'markArea': <String, dynamic>{
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'a'},
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ],
    };
    final builder = ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
      emphasisTarget: EmphasisTarget.series(seriesIndex: 0),
    );
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final area = groupById(seriesRoot(scene), 'markArea')
        .children
        .whereType<PathElement>()
        .single;
    expect(area.opacity, closeTo(0.1, 1e-9));
  });

  test('markArea rect is clipped to the plot rect', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markArea': <String, dynamic>{
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{'xAxis': -5, 'yAxis': -100},
              <String, dynamic>{'xAxis': 99, 'yAxis': 100},
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final bounds = groupById(seriesRoot(scene), 'markArea')
        .children
        .whereType<PathElement>()
        .single
        .path
        .getBounds();
    expect(bounds, builder.plotRect);
  });

  test('markArea is wired for heatmap as well', () {
    final builder = builderFor(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['u', 'v'],
      },
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          'data': <List<num>>[
            <num>[0, 0, 1],
            <num>[1, 0, 2],
          ],
          'markArea': <String, dynamic>{
            'data': <Object?>[
              <Object?>[
                <String, dynamic>{'xAxis': 'b'},
                <String, dynamic>{'xAxis': 'c'},
              ],
            ],
          },
        },
      ],
    });
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final bounds = groupById(seriesRoot(scene), 'markArea')
        .children
        .whereType<PathElement>()
        .single
        .path
        .getBounds();
    expect(bounds.left, closeTo(builder.cartesian!.xToPixel(1), 0.01));
    expect(bounds.right, closeTo(builder.cartesian!.xToPixel(2), 0.01));
  });

  test('markPoint / markLine keep working on bar series', () {
    final builder = builderFor(<String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'max'},
            ],
          },
          'markLine': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'average'},
            ],
          },
        },
      ],
    });
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final root = seriesRoot(scene);
    final coord = builder.cartesian!;
    final point = markPaths(root, 'markPoint').single.path.getBounds();
    final expected = coord.toPixelByIndex(2, 30);
    expect(point.bottom, closeTo(expected.dy, 0.01));
    expect(expected.dx, inInclusiveRange(point.left, point.right));
    expect(markLineStrokes(root).single.path.getBounds().center.dy,
        closeTo(coord.yToPixel(20), 0.01));
  });

  test('markArea does not leak outside its owning series', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4]
      },
      <String, dynamic>{
        'type': 'line',
        'data': <num>[4, 3, 2, 1],
        'markArea': <String, dynamic>{
          'data': <Object?>[
            <Object?>[
              <String, dynamic>{'xAxis': 0},
              <String, dynamic>{'xAxis': 3},
            ],
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final root = seriesRoot(scene);
    final areaGroups = flatten(root)
        .whereType<GroupElement>()
        .where((group) => group.id == 'markArea')
        .toList();
    expect(areaGroups, hasLength(1));
    final seriesGroups = root.children.whereType<GroupElement>().toList();
    expect(seriesGroups, hasLength(2));
    expect(
      seriesGroups[0].children.whereType<GroupElement>().where(
            (group) => group.id == 'markArea',
          ),
      isEmpty,
    );
    expect(
      seriesGroups[1].children.whereType<GroupElement>().where(
            (group) => group.id == 'markArea',
          ),
      hasLength(1),
    );
  });

  test('markPoint symbol size does not change the legacy default circle', () {
    final builder = builderFor(optionWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'line',
        'data': <num>[1, 2, 3, 4],
        'markPoint': <String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'coord': <num>[1, 2]
            },
          ],
        },
      },
    ]));
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    final bounds =
        markPaths(seriesRoot(scene), 'markPoint').single.path.getBounds();
    // The ECharts MarkPoint default is a 50px pin: the local 2x2 bounding box is 1.742857 x 25
    // = 43.5714 high, 0.6 x 50 = 30 wide.
    expect(bounds.height, closeTo(43.5714, 0.1));
    expect(bounds.width, closeTo(30, 0.1));
  });

  test('EX-scatter-weight markArea ranges use series-color dashed borders', () {
    final option = jsonDecode(
      File('example/assets/options/EX-scatter-weight.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(800, 520));
    final groups =
        seriesRoot(scene).children.whereType<GroupElement>().toList();
    expect(groups, hasLength(2));
    for (var i = 0; i < groups.length; i++) {
      final rect = groupById(groups[i], 'markArea')
          .children
          .whereType<PathElement>()
          .single;
      // color: 'transparent' -> fill alpha 0; borderWidth 1 + dashed.
      expect(rect.fill!.color.alpha, 0);
      expect(rect.stroke, isNotNull);
      // With no borderColor written, fall back to the series color (ECharts MarkAreaView).
      expect(rect.stroke!.color, ThemeModel.light.colorPalette[i]);
      expect(rect.strokeWidth, 1);
      expect(rect.dashPattern, <double>[4, 2]);
    }
  });
}
