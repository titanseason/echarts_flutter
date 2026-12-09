import 'dart:ui' show Color, Locale, Offset, Paint, Path, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/interaction/axis_pointer.dart';
import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/interaction/interaction_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_overlay.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/interaction/tooltip_renderer.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/hit_index.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// tooltip (item + axis category) and axisPointer contract (SP4 Task 3).
///
/// **Invariants**
/// - Content is decided only by [InteractionModel] and the option: item takes series name / data name / value,
///   pie / funnel append a two-decimal percentage, candlestick takes four lines, radar one line per dimension;
/// - axis trigger only snaps to category centers, at most one line per visible cartesian series;
/// - On blank / unknown id / `tooltip.show == false`, the overlay is entirely empty;
/// - The overlay subtree never joins hit testing and never covers lower series;
/// - Primitive count and order are stable: axisPointer comes before tooltip.
void main() {
  const Size defaultSize = Size(400, 300);

  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
    );
  }

  ({ChartBuilder builder, ChartScene scene}) buildChart(
    Map<String, dynamic> option, {
    Size size = defaultSize,
  }) {
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return (builder: builder, scene: scene);
  }

  Map<String, dynamic> cartesianOption(
    List<Map<String, dynamic>> series, {
    List<Object?>? categories,
    Map<String, dynamic>? tooltip,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': categories ?? const <String>['Mon', 'Tue', 'Wed'],
      },
      'yAxis': <String, dynamic>{'type': 'value'},
      if (tooltip != null) 'tooltip': tooltip,
      'series': series,
    };
  }

  /// Numeric x + fixed domain + zero inset: `xToPixel(value) == value * 4` (400px wide).
  Map<String, dynamic> valueAxisOption(
    List<Map<String, dynamic>> series, {
    Map<String, dynamic>? tooltip,
    Map<String, dynamic>? xAxis,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'value',
        'min': 0,
        'max': 100,
        ...?xAxis,
      },
      'yAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 100},
      if (tooltip != null) 'tooltip': tooltip,
      'series': series,
    };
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

  List<Element> elementsById(Element? root, String id) {
    final found = <Element>[];
    void visit(Element node) {
      if (node.id == id) found.add(node);
      for (final child in node.children) {
        visit(child);
      }
    }

    if (root != null) visit(root);
    return found;
  }

  List<String> textsIn(Element? root) {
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

  double translationX(Element element) => element.transform.storage[12];

  double translationY(Element element) => element.transform.storage[13];

  group('item tooltip content', () {
    test('bar uses series name as title and the category as row name', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'name': 'Sales',
          'data': <Object?>[10, 20, 30],
        },
      ]);
      final chart = buildChart(option);
      final point = chart.builder.interaction!.itemAt(0, 1)!;

      final content = buildItemTooltip(
        model: chart.builder.interaction!,
        point: point,
        option: option,
      )!;

      expect(content.title, 'Sales');
      expect(content.rows, hasLength(1));
      expect(content.rows.single.name, 'Tue');
      expect(content.rows.single.value, '20');
      expect(content.rows.single.color, point.color);
    });

    test('pie appends a two-decimal share percent', () {
      final option = <String, dynamic>{
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'name': 'Share',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'a', 'value': 25},
              <String, dynamic>{'name': 'b', 'value': 75},
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final model = chart.builder.interaction!;
      final content = buildItemTooltip(
        model: model,
        point: model.itemAt(0, 0)!,
        option: option,
      )!;

      expect(content.title, 'Share');
      expect(content.rows, hasLength(1));
      expect(content.rows.single.name, 'a');
      expect(content.rows.single.value, '25 (25.00%)');
    });

    test('candlestick lists open / close / low / high', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'candlestick',
          'name': 'K',
          'data': <Object?>[
            <String, dynamic>{
              'name': 'd1',
              'value': <num>[1, 2, 0, 3],
            },
            <num>[2, 1, 0, 3],
          ],
        },
      ]);
      final chart = buildChart(option);
      final model = chart.builder.interaction!;
      final content = buildItemTooltip(
        model: model,
        point: model.itemAt(0, 0)!,
        option: option,
      )!;

      expect(content.title, 'K (d1)');
      expect(
        content.rows.map((TooltipRow row) => row.name),
        <String>['Open', 'Close', 'Low', 'High'],
      );
      expect(
        content.rows.map((TooltipRow row) => row.value),
        <String>['1', '2', '0', '3'],
      );
    });

    test('radar lists one row per dimension', () {
      final option = <String, dynamic>{
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'max': 10},
            <String, dynamic>{'name': 'B', 'max': 10},
            <String, dynamic>{'name': 'C', 'max': 10},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'name': 'R',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'row',
                'value': <num>[1, 2, 3],
              },
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final model = chart.builder.interaction!;
      final content = buildItemTooltip(
        model: model,
        point: model.itemAt(0, 0)!,
        option: option,
      )!;

      expect(content.title, 'R (row)');
      expect(
        content.rows.map((TooltipRow row) => row.name),
        <String>['A', 'B', 'C'],
      );
      expect(
        content.rows.map((TooltipRow row) => row.value),
        <String>['1', '2', '3'],
      );
    });
  });

  group('axis tooltip content', () {
    test('category title plus one row per visible series', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'name': 'A',
          'data': <Object?>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'name': 'B',
          'data': <Object?>[3, 4, 5],
        },
      ]);
      final chart = buildChart(option);

      final content = buildAxisTooltip(
        builder: chart.builder,
        categoryIndex: 1,
      )!;

      expect(content.title, 'Tue');
      expect(content.rows, hasLength(2));
      expect(content.rows[0].name, 'A');
      expect(content.rows[0].value, '2');
      expect(content.rows[1].name, 'B');
      expect(content.rows[1].value, '4');
    });

    test('returns null when no series has a point at the category', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'line',
          'data': <Object?>[null, 2, 3],
        },
      ]);
      final chart = buildChart(option);

      expect(
        buildAxisTooltip(builder: chart.builder, categoryIndex: 0),
        isNull,
      );
      expect(
        buildAxisTooltip(builder: chart.builder, categoryIndex: 9),
        isNull,
      );
    });
  });

  group('formatter', () {
    test('substitutes {a} {b} {c} {d} and keeps unknown placeholders', () {
      final option = <String, dynamic>{
        'tooltip': <String, dynamic>{
          'formatter': '{a} | {b} | {c} | {d} | {unknown}',
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'name': 'Share',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'a', 'value': 25},
              <String, dynamic>{'name': 'b', 'value': 75},
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final model = chart.builder.interaction!;

      final content = buildItemTooltip(
        model: model,
        point: model.itemAt(0, 0)!,
        option: option,
      )!;

      expect(content.title, 'Share | a | 25 | 25.00 | {unknown}');
      expect(content.rows, isEmpty);
    });

    test('non-string formatter is ignored', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'Sales',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{'formatter': null},
      );
      final chart = buildChart(option);
      final model = chart.builder.interaction!;

      final content = buildItemTooltip(
        model: model,
        point: model.itemAt(0, 1)!,
        option: option,
      )!;

      expect(content.title, 'Sales');
      expect(content.rows.single.value, '20');
    });

    test('axis trigger applies the formatter to each row', () {
      final option = valueAxisOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'S',
            'data': <Object?>[
              <String, dynamic>{
                'name': 'p1',
                'value': <num>[10, 20]
              },
              <String, dynamic>{
                'name': 'p2',
                'value': <num>[30, 50]
              },
              <String, dynamic>{
                'name': 'p3',
                'value': <num>[80, 60]
              },
            ],
          },
        ],
        tooltip: <String, dynamic>{
          'trigger': 'axis',
          'formatter': '{b}: {c}',
        },
      );
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );

      overlay.update(
        builder: chart.builder,
        position: Offset(coord.xToPixel(30), coord.plotRect.center.dy),
        interactionId: null,
      );

      expect(
        textsIn(chart.builder.overlay),
        containsAll(<String>['30', 'p2: 50']),
      );
      expect(textsIn(chart.builder.overlay), isNot(contains('S: 50')));
    });

    test('time axis title reuses the SP2 time formatter', () {
      const axis = AxisModel(type: AxisType.time, useUTC: true);
      final millis = DateTime.utc(2020, 3, 15).millisecondsSinceEpoch;

      expect(formatAxisValue(axis, millis), '03-15');
    });

    test('time axis tooltip title follows locale for named templates', () {
      const axis = AxisModel(type: AxisType.time, useUTC: true);
      final millis = DateTime.utc(2020, 3, 15).millisecondsSinceEpoch;

      expect(
        formatAxisValue(axis, millis, template: '{MMM}'),
        'Mar',
      );
      expect(
        formatAxisValue(
          axis,
          millis,
          template: '{MMM} {eeee}',
          locale: const Locale('zh'),
        ),
        '3月 星期日',
      );
    });

    test('axis tooltip keeps the localized time title', () {
      final min = DateTime.utc(2020, 3, 15).millisecondsSinceEpoch;
      final max = DateTime.utc(2020, 6, 15).millisecondsSinceEpoch;
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'time',
          'min': min,
          'max': max,
          'useUTC': true,
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <List<num>>[
              <num>[min, 1],
              <num>[max, 2],
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;
      final point = chart.builder.interaction!.itemAt(0, 1)!;

      for (final entry in <(Locale, String)>[
        (const Locale('en'), 'Jun'),
        (const Locale('zh'), '6月'),
      ]) {
        final title = formatAxisValue(
          coord.xAxis,
          max,
          template: '{MMM}',
          locale: entry.$1,
        );
        final content = buildAxisTooltip(
          builder: chart.builder,
          points: <SeriesPoint>[point],
          title: title,
          coord: coord,
          locale: entry.$1,
        )!;
        expect(content.title, entry.$2);
      }
    });

    test('large axis values keep their real fraction', () {
      const axis = AxisModel(type: AxisType.value);

      // Magnitude-relative tolerance would swallow .25 as tail error; a fixed 6 decimal places would not.
      expect(formatAxisValue(axis, 1700000000.25), '1700000000.25');
      expect(formatAxisValue(axis, 1700000000), '1700000000');
    });
  });

  group('value axis tooltip', () {
    test('uses the pointer x value as title and the nearest point per series',
        () {
      final option = valueAxisOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'S',
            'data': <Object?>[
              <num>[10, 20],
              <num>[30, 50],
              <num>[80, 60],
            ],
          },
        ],
        tooltip: <String, dynamic>{'trigger': 'axis'},
      );
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      // Hovering at 35, not data point 30: the title shows 30 if it takes the nearest point, and 35 only if it takes the pointer's axis value.
      final anchor = Offset(coord.xToPixel(35), coord.plotRect.center.dy);

      overlay.update(
        builder: chart.builder,
        position: anchor,
        interactionId: null,
      );

      final root = chart.builder.overlay!;
      expect(
        root.children.map((Element child) => child.id),
        <String>['axisPointer', 'tooltip'],
      );
      final title = elementById(root, 'tooltip-title')! as TextElement;
      expect(title.spec.text, '35');
      expect(textsIn(elementById(root, 'tooltip')), contains('S: 50'));

      // No pointer snapping: the vertical line is drawn at the pointer's x, not a data point's x.
      final line = elementById(root, 'axisPointer-line')! as PathElement;
      expect(line.path.getBounds().center.dx, moreOrLessEquals(anchor.dx));
      expect(
        line.path.getBounds().center.dx,
        isNot(moreOrLessEquals(coord.xToPixel(30))),
      );
    });

    test('inverse x axis converts the pointer pixel back to the axis value',
        () {
      final option = valueAxisOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'S',
            'data': <Object?>[
              <num>[30, 50],
            ],
          },
        ],
        tooltip: <String, dynamic>{'trigger': 'axis'},
        xAxis: <String, dynamic>{'inverse': true},
      );
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final anchor = Offset(coord.xToPixel(30), coord.plotRect.center.dy);

      overlay.update(
        builder: chart.builder,
        position: anchor,
        interactionId: null,
      );

      final root = chart.builder.overlay!;
      // Without the inverse flip, t=0.7 -> axis value 70, and the title becomes 70.
      final title = elementById(root, 'tooltip-title')! as TextElement;
      expect(title.spec.text, '30');
      final line = elementById(root, 'axisPointer-line')! as PathElement;
      expect(line.path.getBounds().center.dx, moreOrLessEquals(anchor.dx));
    });

    test('hides when no point is within the x tolerance', () {
      final option = valueAxisOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'S',
            'data': <Object?>[
              <num>[10, 20],
              <num>[30, 50],
              <num>[80, 60],
            ],
          },
        ],
        tooltip: <String, dynamic>{'trigger': 'axis'},
      );
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );

      // x ≈ 60: the nearest points 30 (120px) and 80 (80px) both exceed the 24px threshold.
      overlay.update(
        builder: chart.builder,
        position: Offset(coord.xToPixel(60), coord.plotRect.center.dy),
        interactionId: null,
      );

      expect(chart.builder.overlay!.children, isEmpty);
    });

    test('near the right edge the box stays inside chartRect', () {
      final option = valueAxisOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'S',
            'data': <Object?>[
              <num>[10, 20],
              <num>[98, 50],
            ],
          },
        ],
        tooltip: <String, dynamic>{'trigger': 'axis'},
      );
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );

      overlay.update(
        builder: chart.builder,
        position: Offset(coord.xToPixel(98), coord.plotRect.center.dy),
        interactionId: null,
      );

      final group = elementById(chart.builder.overlay, 'tooltip')!;
      final box = elementById(group, 'tooltip-box')! as PathElement;
      final boxSize = box.path.getBounds().size;
      final chartRect = chart.builder.chartRect;
      final left = translationX(group);
      final top = translationY(group);

      expect(left, greaterThanOrEqualTo(chartRect.left));
      expect(left + boxSize.width, lessThanOrEqualTo(chartRect.right));
      expect(top, greaterThanOrEqualTo(chartRect.top));
      expect(top + boxSize.height, lessThanOrEqualTo(chartRect.bottom));
    });
  });

  group('tooltip renderer', () {
    TooltipContent sampleContent() => const TooltipContent(
          title: 'Sales',
          rows: <TooltipRow>[
            TooltipRow(
              name: 'Tue',
              value: '20',
              color: Color(0xFF5470C6),
            ),
          ],
        );

    test('draws shadow, box, title, marker and row text', () {
      final group = buildTooltip(
        content: sampleContent(),
        anchor: const Offset(50, 50),
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
        option: const <String, dynamic>{},
      )..update();

      expect(group.id, 'tooltip');
      expect(elementById(group, 'tooltip-shadow'), isA<PathElement>());
      final box = elementById(group, 'tooltip-box')! as PathElement;
      expect(box.fill!.color, ThemeModel.light.tooltipBackground);
      expect(box.stroke?.color, ThemeModel.light.tooltipBorderColor);
      expect(textsIn(group), containsAll(<String>['Sales', 'Tue: 20']));

      final marker = elementById(group, 'tooltip-row-marker')! as PathElement;
      expect(marker.path.getBounds().size, const Size(8, 8));
      final text = elementById(group, 'tooltip-row-text')! as TextElement;
      expect(text.spec.style.fontSize, 14);
      expect(translationX(group), 60);
      expect(translationY(group), 60);
    });

    test('flips left / up when the box would overflow', () {
      const anchor = Offset(395, 295);
      final group = buildTooltip(
        content: sampleContent(),
        anchor: anchor,
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
        option: const <String, dynamic>{
          'tooltip': <String, dynamic>{'confine': false},
        },
      )..update();

      // With confine off, only flipping remains: the box should mirror to the anchor's top-left instead of being clamped to the edge.
      final box = elementById(group, 'tooltip-box')! as PathElement;
      final size = box.path.getBounds().size;
      expect(
        translationX(group),
        moreOrLessEquals(anchor.dx - 10 - size.width),
      );
      expect(
        translationY(group),
        moreOrLessEquals(anchor.dy - 10 - size.height),
      );
    });

    test('confine clamps the box inside chartRect', () {
      final group = buildTooltip(
        content: sampleContent(),
        anchor: const Offset(-40, -40),
        chartRect: const Rect.fromLTWH(0, 0, 400, 300),
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
        option: const <String, dynamic>{},
      )..update();

      expect(translationX(group), 0);
      expect(translationY(group), 0);
      expect(group.boundingRect.right, lessThanOrEqualTo(400));
    });
  });

  group('axis pointer', () {
    test('line spans the plot and is drawn below the tooltip', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[10, 20, 30],
        },
      ]);
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;

      final pointer = buildAxisPointer(
        builder: chart.builder,
        categoryIndex: 1,
        label: 'Tue',
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;

      final line = elementById(pointer, 'axisPointer-line')! as PathElement;
      final bounds = line.path.getBounds();
      expect(bounds.width, 0);
      expect(bounds.top, coord.plotRect.top);
      expect(bounds.bottom, coord.plotRect.bottom);
      expect(bounds.center.dx, moreOrLessEquals(coord.xToPixel(1)));
      expect(
          line.stroke!.color, ThemeModel.light.axisLineColor.withOpacity(0.6));

      expect(
        elementsById(pointer, 'axisPointer-line'),
        hasLength(1),
      );
      expect(
        elementsById(pointer, 'axisPointer-shadow'),
        isEmpty,
      );

      final labelText =
          elementById(pointer, 'axisPointer-label-text')! as TextElement;
      expect(labelText.spec.text, 'Tue');
      expect(labelText.spec.style.fontSize, 12);
      expect(labelText.spec.style.color, const Color(0xFFFFFFFF));
      final labelBg =
          elementById(pointer, 'axisPointer-label-bg')! as PathElement;
      expect(labelBg.fill!.color, const Color(0xFF6E7079));
      expect(
        labelBg.path.getBounds().top,
        greaterThanOrEqualTo(coord.plotRect.bottom),
      );
    });

    test('label stays inside chartRect when the bottom margin is small', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[10, 20, 30],
        },
      ])
        ..['grid'] = <String, dynamic>{'bottom': 8};
      final chart = buildChart(option);

      final pointer = buildAxisPointer(
        builder: chart.builder,
        categoryIndex: 1,
        label: 'Tue',
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;

      final labelBg =
          elementById(pointer, 'axisPointer-label-bg')! as PathElement;
      final bounds = labelBg.path.getBounds();
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.bottom, lessThanOrEqualTo(300));
    });

    test('shadow covers one category band', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{
          'axisPointer': <String, dynamic>{'type': 'shadow'},
        },
      );
      final chart = buildChart(option);
      final coord = chart.builder.cartesian!;

      final pointer = buildAxisPointer(
        builder: chart.builder,
        categoryIndex: 1,
        label: 'Tue',
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;

      expect(elementsById(pointer, 'axisPointer-line'), isEmpty);
      final shadow = elementById(pointer, 'axisPointer-shadow')! as PathElement;
      final bounds = shadow.path.getBounds();
      expect(bounds.width, moreOrLessEquals(coord.xBandWidth!));
      expect(bounds.height, moreOrLessEquals(coord.plotRect.height));
      expect(bounds.center.dx, moreOrLessEquals(coord.xToPixel(1)));
      expect(bounds.top, coord.plotRect.top);
    });

    test('type falls back to the top-level axisPointer, then line', () {
      final shadowOption = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <Object?>[10, 20, 30],
          },
        ],
      )..['axisPointer'] = <String, dynamic>{'type': 'shadow'};
      final shadowChart = buildChart(shadowOption);
      final shadowPointer = buildAxisPointer(
        builder: shadowChart.builder,
        categoryIndex: 1,
        label: 'Tue',
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;
      expect(elementsById(shadowPointer, 'axisPointer-shadow'), hasLength(1));

      final unknownOption = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{
          'axisPointer': <String, dynamic>{'type': 'bogus'},
        },
      );
      final unknownChart = buildChart(unknownOption);
      final unknownPointer = buildAxisPointer(
        builder: unknownChart.builder,
        categoryIndex: 1,
        label: 'Tue',
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;
      expect(elementsById(unknownPointer, 'axisPointer-line'), hasLength(1));
    });

    test('none draws nothing', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{
          'axisPointer': <String, dynamic>{'type': 'none'},
        },
      );
      final chart = buildChart(option);

      expect(
        buildAxisPointer(
          builder: chart.builder,
          categoryIndex: 1,
          label: 'Tue',
          measurer: TextMeasurer(),
          theme: ThemeModel.light,
        ),
        isNull,
      );
    });
  });

  group('overlay', () {
    test('builder always mounts a non-hittable overlay root', () {
      final chart = buildChart(cartesianOption(<Map<String, dynamic>>[]));
      final foreground = chart.scene.layerRoot(ChartLayer.foreground)!;
      expect(foreground.id, 'interaction-foreground');
      expect(foreground, isA<GroupElement>());
      expect(chart.builder.overlay!.id, 'interaction-overlay');
      expect(chart.builder.overlay!.hitTestEnabled, isFalse);
      expect(
        foreground.children.map((Element child) => child.id),
        <String>['interaction-components', 'interaction-overlay'],
      );
      expect(chart.builder.overlay!.children, isEmpty);
    });

    test('item id shows a tooltip; empty and unknown ids hide it', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'Sales',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{},
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 1)!;

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );
      expect(chart.builder.overlay!.children, hasLength(1));
      expect(chart.builder.overlay!.children.single.id, 'tooltip');
      expect(textsIn(chart.builder.overlay), contains('Tue: 20'));

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: null,
      );
      expect(chart.builder.overlay!.children, isEmpty);

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );
      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'legend:0',
      );
      expect(chart.builder.overlay!.children, isEmpty);

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:99',
      );
      expect(chart.builder.overlay!.children, isEmpty);
    });

    test('pie with trigger axis still falls back to an item tooltip', () {
      final option = <String, dynamic>{
        'tooltip': <String, dynamic>{'trigger': 'axis'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pie',
            'name': 'Share',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'name': 'a', 'value': 25},
              <String, dynamic>{'name': 'b', 'value': 75},
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 0)!;

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:0',
      );

      expect(chart.builder.overlay!.children, hasLength(1));
      expect(chart.builder.overlay!.children.single.id, 'tooltip');
      expect(textsIn(chart.builder.overlay), contains('Share'));
      expect(textsIn(chart.builder.overlay), contains('a: 25 (25.00%)'));
    });

    test('hide clears the overlay', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'Sales',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{},
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 1)!;

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );
      expect(chart.builder.overlay!.children, isNotEmpty);

      overlay.hide(chart.builder);
      expect(chart.builder.overlay!.children, isEmpty);
    });

    test('series-only id falls back to the nearest point by x', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'L',
            'data': <Object?>[1, 2, 3],
            'showSymbol': false,
          },
        ],
        tooltip: <String, dynamic>{},
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final coord = chart.builder.cartesian!;

      overlay.update(
        builder: chart.builder,
        position: Offset(coord.xToPixel(1) + 5, 100),
        interactionId: 'series:0',
      );

      expect(chart.builder.overlay!.children, hasLength(1));
      expect(
          textsIn(chart.builder.overlay), containsAll(<String>['L', 'Tue: 2']));
    });

    test('axis trigger adds the pointer before the tooltip', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'data': <Object?>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'bar',
            'name': 'B',
            'data': <Object?>[3, 4, 5],
          },
        ],
        tooltip: <String, dynamic>{
          'trigger': 'axis',
          'axisPointer': <String, dynamic>{'type': 'line'},
        },
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final coord = chart.builder.cartesian!;

      overlay.update(
        builder: chart.builder,
        position: Offset(coord.xToPixel(1) + 10, 120),
        interactionId: null,
      );

      final children = chart.builder.overlay!.children;
      expect(children, hasLength(2));
      expect(children[0].id, 'axisPointer');
      expect(children[1].id, 'tooltip');
      expect(
          textsIn(chart.builder.overlay),
          containsAll(<String>[
            'Tue',
            'A: 2',
            'B: 4',
          ]));
    });

    test('axis trigger only snaps inside the plot rect', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'data': <Object?>[1, 2, 3],
          },
        ],
        tooltip: <String, dynamic>{'trigger': 'axis'},
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final coord = chart.builder.cartesian!;
      final inside = Offset(
        coord.xToPixel(1),
        coord.plotRect.center.dy,
      );

      overlay.update(
        builder: chart.builder,
        position: inside,
        interactionId: null,
      );
      expect(chart.builder.overlay!.children, hasLength(2));

      // Same x, y below the plot (axis labels / margins): no snapping, no display.
      overlay.update(
        builder: chart.builder,
        position: Offset(inside.dx, coord.plotRect.bottom + 10),
        interactionId: null,
      );
      expect(chart.builder.overlay!.children, isEmpty);

      // x left of the plot (y-axis labels): likewise hidden.
      overlay.update(
        builder: chart.builder,
        position: Offset(coord.plotRect.left - 10, inside.dy),
        interactionId: null,
      );
      expect(chart.builder.overlay!.children, isEmpty);
    });

    test('radar item tooltip has one row per dimension', () {
      final option = <String, dynamic>{
        'tooltip': <String, dynamic>{},
        'radar': <String, dynamic>{
          'indicator': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'A', 'max': 10},
            <String, dynamic>{'name': 'B', 'max': 10},
            <String, dynamic>{'name': 'C', 'max': 10},
          ],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'radar',
            'name': 'R',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'row',
                'value': <num>[3, 4, 5],
              },
            ],
          },
        ],
      };
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 0)!;

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:0',
      );

      final rows = elementsById(chart.builder.overlay, 'tooltip-row-text')
          .cast<TextElement>();
      expect(
        rows.map((TextElement text) => text.spec.text),
        <String>['A: 3', 'B: 4', 'C: 5'],
      );
    });

    test('tooltip.show == false hides everything', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{'show': false, 'trigger': 'axis'},
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 1)!;

      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );
      expect(chart.builder.overlay!.children, isEmpty);
    });

    test('no tooltip key means no component and no tooltip', () {
      final option = cartesianOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Object?>[10, 20, 30],
        },
      ]);
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 1)!;

      // ECharts semantics: without a tooltip component there is no tooltip, even when a data item is hit.
      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );
      expect(chart.builder.overlay!.children, isEmpty);

      // An explicit null equals no component; a non-Map is likewise treated as unconfigured.
      option['tooltip'] = null;
      final nullTooltip = buildChart(option);
      overlay.update(
        builder: nullTooltip.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );
      expect(nullTooltip.builder.overlay!.children, isEmpty);
    });

    test('overlay subtree never blocks series hits', () {
      final option = cartesianOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'Sales',
            'data': <Object?>[10, 20, 30],
          },
        ],
        tooltip: <String, dynamic>{},
      );
      final chart = buildChart(option);
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      final point = chart.builder.interaction!.itemAt(0, 1)!;
      overlay.update(
        builder: chart.builder,
        position: point.pixel,
        interactionId: 'series:0:item:1',
      );

      // A foreground primitive unrelated to tooltip but covering a bar: it blocks the way when it joins hit testing by default.
      final blockerRect = Rect.fromCenter(
        center: point.pixel + const Offset(0, 8),
        width: 10,
        height: 10,
      );
      final blocker = PathElement(
        id: 'blocker',
        path: Path()..addRect(blockerRect),
        fill: Paint()..color = const Color(0xFF000000),
      );
      chart.builder.overlay!.add(blocker);
      chart.builder.overlay!.update();
      chart.scene.clearHitCache();

      final hit = chart.scene.hitTest(point.pixel + const Offset(0, 8));
      expect(hit, isNotNull);
      expect(nearestInteractionId(hit), 'series:0:item:1');

      // Hanging the same primitive under a hittable component group blocks the bar, proving the hit difference comes from
      // hitTestEnabled, not position or geometry.
      final enabledParent = chart.builder.overlay!.parent!;
      enabledParent.add(blocker);
      enabledParent.update();
      chart.scene.clearHitCache();
      expect(
          chart.scene.hitTest(point.pixel + const Offset(0, 8)), same(blocker));
    });
  });

  group('HitIndex', () {
    test('skips subtrees whose root disables hit testing', () {
      final root = GroupElement();
      final base = PathElement(
        id: 'base',
        path: Path()..addRect(const Rect.fromLTWH(0, 0, 10, 10)),
        fill: Paint()..color = const Color(0xFFFFFFFF),
      );
      final hidden = GroupElement()
        ..id = 'hidden'
        ..hitTestEnabled = false;
      hidden.add(PathElement(
        id: 'hidden-leaf',
        path: Path()..addRect(const Rect.fromLTWH(20, 20, 10, 10)),
        fill: Paint()..color = const Color(0xFF000000),
      ));
      root
        ..add(base)
        ..add(hidden)
        ..update();

      final index = HitIndex(root: root, size: const Size(100, 100));
      expect(index.hitTest(const Offset(5, 5)), same(base));
      expect(index.hitTest(const Offset(25, 25)), isNull);
    });
  });
}
