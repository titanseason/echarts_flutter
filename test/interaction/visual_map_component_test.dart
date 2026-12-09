import 'dart:convert';
import 'dart:io';
import 'dart:ui'
    show Canvas, Color, ImageByteFormat, Offset, PictureRecorder, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/visual_map.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/interaction/visual_map_component.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// visualMap component contract (SP4 Task 8).
///
/// **Invariants**
/// - Only continuous types draw a color band (`type` default / `continuous`); array form takes the first continuous item,
///   `piecewise` / unknown types are skipped;
/// - A vertical color band defaults to 20×140, hugging the **canvas** `chartRect`'s bottom-left (leaving 15px padding);
///   top = the full domain's upper bound, bottom = the lower bound;
/// - With `calculable: true`, two 10×12 handles with stable ids (`visualMap:handle:*`);
///   handles are placed by the **selected range**'s relative position on the band, closing toward the middle when narrowed;
/// - `valueAtVisualMapY` always maps pixel y by the full domain, independent of the selected range;
/// - Interaction-state `visualMin/visualMax` narrow the **range** (the inRange/outOfRange selection),
///   without changing the full domain or color normalization: outside the range defaults to transparent, inside still colors by the full
///   `min..max`;
/// - Without a visualMap / override, heatmap still uses series colors (SP3 behavior unchanged).
void main() {
  Map<String, dynamic> continuousVisualMap({
    Object? type = 'continuous',
    num? min,
    num? max,
    Object? colors = const <String>['#000000', '#ffffff'],
    bool calculable = false,
    num itemWidth = 20,
    num itemHeight = 140,
    num left = 0,
    num bottom = 0,
    List<String>? text,
    Object? seriesIndex,
  }) {
    return <String, dynamic>{
      if (type != null) 'type': type,
      if (min != null) 'min': min,
      if (max != null) 'max': max,
      if (colors != null) 'inRange': <String, dynamic>{'color': colors},
      if (calculable) 'calculable': true,
      if (seriesIndex != null) 'seriesIndex': seriesIndex,
      'itemWidth': itemWidth,
      'itemHeight': itemHeight,
      'left': left,
      'bottom': bottom,
      if (text != null) 'text': text,
    };
  }

  Map<String, dynamic> optionWith(Map<String, dynamic> visualMap) =>
      <String, dynamic>{'visualMap': visualMap};

  VisualMapLayout layoutOf(
    Map<String, dynamic> visualMap, {
    Rect chartRect = const Rect.fromLTRB(48, 20, 368, 240),
    num dataMin = 0,
    num dataMax = 100,
    ({num? min, num? max})? override,
  }) {
    final layout = layoutVisualMap(
      option: optionWith(visualMap),
      chartRect: chartRect,
      dataMin: dataMin,
      dataMax: dataMax,
      override: override,
    );
    expect(layout, isNotNull);
    return layout!;
  }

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
    Size size = const Size(400, 300),
  }) {
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return scene;
  }

  /// 3×1 heatmap: category centers fixed at 1/6, 1/2, 5/6 of the width, colors read out in data order.
  Map<String, dynamic> heatmapChart({
    Object? visualMap,
    List<List<num>> data = const <List<num>>[
      <num>[0, 0, 0],
      <num>[1, 0, 50],
      <num>[2, 0, 100],
    ],
    String? seriesColor,
  }) {
    return <String, dynamic>{
      'grid': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
      },
      'xAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['a', 'b', 'c'],
      },
      'yAxis': <String, dynamic>{
        'type': 'category',
        'data': const <String>['r0'],
      },
      if (visualMap != null) 'visualMap': visualMap,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'heatmap',
          if (seriesColor != null)
            'itemStyle': <String, dynamic>{'color': seriesColor},
          'data': data,
        },
      ],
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

  List<PathElement> heatmapCells(ChartScene scene) {
    return pathsIn(scene.layerRoot(ChartLayer.series));
  }

  /// Paint the primitive tree to an offscreen canvas and take one pixel; used to assert a gradient's top/bottom endpoint colors.
  Future<Color> pixelAt(
    GroupElement root,
    Offset point, {
    Size size = const Size(400, 300),
  }) async {
    root.update();
    final recorder = PictureRecorder();
    root.paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final width = size.width.ceil();
    final height = size.height.ceil();
    final image = await picture.toImage(width, height);
    try {
      final data = await image.toByteData(format: ImageByteFormat.rawRgba);
      final bytes = data!.buffer.asUint8List();
      final index = (point.dy.floor() * width + point.dx.floor()) * 4;
      return Color.fromARGB(
        bytes[index + 3],
        bytes[index],
        bytes[index + 1],
        bytes[index + 2],
      );
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  group('VisualMap.fromOption range override', () {
    test('range override does not change the color extent', () {
      final raw = continuousVisualMap(min: 0, max: 100);

      final base = VisualMap.fromOption(raw)!;
      expect(base.min, 0);
      expect(base.max, 100);
      expect(base.range, isNull);

      final overridden = VisualMap.fromOption(
        raw,
        rangeMin: 25,
        rangeMax: 75,
      )!;
      // ECharts `ContinuousModel`: range only decides inRange/outOfRange,
      // colors always map by the option min/max.
      expect(overridden.min, 0);
      expect(overridden.max, 100);
      expect(overridden.range, (min: 25, max: 75));

      // When only one end is given, the other takes the full domain's endpoint.
      final partial = VisualMap.fromOption(raw, rangeMin: 25)!;
      expect(partial.min, 0);
      expect(partial.max, 100);
      expect(partial.range, (min: 25, max: 100));
    });

    test('range is clamped into the extent; reverse is swapped', () {
      final raw = continuousVisualMap(min: 0, max: 100);

      // ECharts `_resetRange`: reversed ranges are swapped first, then clamped into dataExtent.
      final inverted = VisualMap.fromOption(raw, rangeMin: 150, rangeMax: 50)!;
      expect(inverted.min, 0);
      expect(inverted.max, 100);
      expect(inverted.range, (min: 50, max: 100));

      // Non-finite values are discarded -> no valid range (the whole domain).
      final notFinite = VisualMap.fromOption(
        raw,
        rangeMin: double.nan,
        rangeMax: double.infinity,
      )!;
      expect(notFinite.min, 0);
      expect(notFinite.max, 100);
      expect(notFinite.range, isNull);
    });

    test('option range is parsed when no interaction override exists', () {
      final raw = continuousVisualMap(min: 0, max: 100)
        ..['range'] = const <num>[30, 70];
      final parsed = VisualMap.fromOption(raw)!;
      expect(parsed.min, 0);
      expect(parsed.max, 100);
      expect(parsed.range, (min: 30, max: 70));
      expect(parsed.stateAt(20), VisualMapState.outOfRange);
      expect(parsed.stateAt(30), VisualMapState.inRange);
      expect(parsed.stateAt(70), VisualMapState.inRange);
      expect(parsed.stateAt(80), VisualMapState.outOfRange);
    });

    test('null overrides keep the SP3 parsing behavior', () {
      final raw = continuousVisualMap(min: 10, max: 20);
      final parsed = VisualMap.fromOption(raw)!;
      expect(parsed.min, 10);
      expect(parsed.max, 20);
      expect(parsed.range, isNull);
      expect(parsed.inRangeColors, hasLength(2));
    });
  });

  group('layout', () {
    test('default bar is 20x140 at chartRect left / bottom', () {
      final layout = layoutOf(continuousVisualMap());

      // chartRect leaves 15px padding on the left/bottom; the color band hugs the canvas bottom-left.
      expect(
        layout.barRect,
        const Rect.fromLTWH(63, 85, 20, 140),
      );
      // ECharts continuous visualMap defaults to a fixed domain of 0..200, not derived from data extremes.
      expect(layout.extent, (min: 0, max: 200));
    });

    test('horizontal bar defaults to the bottom-left corner', () {
      Map<String, dynamic> horizontal({Object? top, Object? bottom}) =>
          <String, dynamic>{
            'type': 'continuous',
            'orient': 'horizontal',
            'min': 0,
            'max': 100,
            'itemWidth': 20,
            'itemHeight': 140,
            'inRange': <String, dynamic>{
              'color': const <String>['#000000', '#ffffff'],
            },
            if (top != null) 'top': top,
            if (bottom != null) 'bottom': bottom,
          };

      const chartRect = Rect.fromLTRB(48, 20, 368, 240);
      // ECharts `VisualMapModel.defaultOption`: left: 0 / bottom: 0.
      final defaults = layoutVisualMap(
        option: optionWith(horizontal()),
        chartRect: chartRect,
        dataMin: 0,
        dataMax: 100,
        override: null,
      )!;
      expect(defaults.horizontal, isTrue);
      expect(defaults.barRect.width, 140);
      expect(defaults.barRect.height, 20);
      expect(defaults.barRect.left, chartRect.left + kVisualMapPadding);
      expect(
        defaults.barRect.bottom,
        chartRect.bottom - kVisualMapPadding,
      );

      // Explicit top: hugs the top, labels move below.
      final top = layoutVisualMap(
        option: optionWith(horizontal(top: 10)),
        chartRect: chartRect,
        dataMin: 0,
        dataMax: 100,
        override: null,
      )!;
      expect(top.barRect.top, chartRect.top + kVisualMapPadding + 10);

      final group = buildVisualMap(
        layout: defaults,
        option: optionWith(
          <String, dynamic>{
            ...horizontal(),
            'text': const <String>['High', 'Low'],
          },
        ),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      )..update();
      final texts = group.children.whereType<TextElement>().toList();
      // Plain text sits at the left/right ends of a horizontal band, vertically centered (official dataset-encode0).
      final high = texts.firstWhere((text) => text.spec.text == 'High');
      final low = texts.firstWhere((text) => text.spec.text == 'Low');
      expect(
        high.offset.dx,
        defaults.barRect.right + kVisualMapTextGap,
      );
      expect(
        low.offset.dx + low.boundingRect.width,
        defaults.barRect.left - kVisualMapTextGap,
      );
      expect(
        high.offset.dy + high.boundingRect.height / 2,
        moreOrLessEquals(defaults.barRect.center.dy),
      );

      final calculable = buildVisualMap(
        layout: layoutVisualMap(
          option: optionWith(horizontal()..['calculable'] = true),
          chartRect: chartRect,
          dataMin: 0,
          dataMax: 100,
          override: null,
        )!,
        option: optionWith(horizontal()..['calculable'] = true),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      )..update();
      final valueTexts = calculable.children.whereType<TextElement>().toList();
      // calculable numeric labels sit above the band (when the band hugs the bottom).
      for (final text in valueTexts) {
        expect(text.offset.dy, lessThan(defaults.barRect.top));
      }
    });

    test('itemWidth / itemHeight / left / bottom move the bar', () {
      final layout = layoutOf(
        continuousVisualMap(
          itemWidth: 30,
          itemHeight: 100,
          left: 12,
          bottom: 8,
        ),
        chartRect: const Rect.fromLTRB(100, 50, 300, 200),
      );

      expect(
        layout.barRect,
        const Rect.fromLTWH(127, 77, 30, 100),
      );
      expect(layout.barRect.left, 127);
      expect(layout.barRect.bottom, 177);
    });

    test('handles sit at the bar ends when selected equals the extent', () {
      final layout = layoutOf(continuousVisualMap(calculable: true));
      final bar = layout.barRect;
      final min = layout.minHandleRect;
      final max = layout.maxHandleRect;

      expect(layout.selected, (min: 0, max: 200));
      // ECharts 6.1: a vertical band's handles are rounded short bars spanning the band width, 6px thick.
      expect(min.width, bar.width);
      expect(min.height, 6);
      expect(max.width, bar.width);
      expect(max.height, 6);
      expect(min.center.dx, moreOrLessEquals(bar.center.dx));
      expect(max.center.dx, moreOrLessEquals(bar.center.dx));
      // Handle centers land on domain endpoints: the lower bound hugs the bottom, the upper bound the top (each half sticking out of the band).
      expect(min.center.dy, moreOrLessEquals(bar.bottom));
      expect(max.center.dy, moreOrLessEquals(bar.top));
      expect(min.top, moreOrLessEquals(bar.bottom - 3));
      expect(max.bottom, moreOrLessEquals(bar.top + 3));
    });

    test('a narrowed selection moves the handles inward', () {
      final layout = layoutOf(
        continuousVisualMap(calculable: true, min: 0, max: 100),
        override: (min: 25, max: 75),
      );
      final bar = layout.barRect;

      // The full domain is unchanged; the selected range narrows to 25..75.
      expect(layout.extent, (min: 0, max: 100));
      expect(layout.selected, (min: 25, max: 75));

      // Lower bound t = 0.25 -> y = bottom - 35; upper bound t = 0.75 -> y = bottom - 105.
      expect(
        layout.minHandleRect.center.dy,
        moreOrLessEquals(bar.bottom - 35),
      );
      expect(
        layout.maxHandleRect.center.dy,
        moreOrLessEquals(bar.bottom - 105),
      );
      expect(layout.minHandleRect.center.dy, greaterThan(bar.top));
      expect(layout.maxHandleRect.center.dy, lessThan(bar.bottom));
    });

    test('single-ended override defaults the other end to the extent end', () {
      final onlyMax = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: null, max: 60),
      );
      expect(onlyMax.extent, (min: 0, max: 100));
      expect(onlyMax.selected, (min: 0, max: 60));
      expect(
        onlyMax.maxHandleRect.center.dy,
        moreOrLessEquals(onlyMax.barRect.bottom - 0.6 * 140),
      );

      final onlyMin = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: 20, max: null),
      );
      expect(onlyMin.extent, (min: 0, max: 100));
      expect(onlyMin.selected, (min: 20, max: 100));
      expect(
        onlyMin.minHandleRect.center.dy,
        moreOrLessEquals(onlyMin.barRect.bottom - 0.2 * 140),
      );

      // Out-of-range ends are clamped into the domain first; when the clamped result is still valid, it is kept.
      final clamped = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: null, max: 150),
      );
      expect(clamped.selected, (min: 0, max: 100));
    });

    test('option min / max win; missing ends default to 0 / 200', () {
      final defaults = layoutOf(
        continuousVisualMap(min: null, max: null),
        dataMin: 10,
        dataMax: 30,
      );
      expect(defaults.extent, (min: 0, max: 200));
      expect(defaults.selected, (min: 0, max: 200));

      final fromOption = layoutOf(
        continuousVisualMap(min: -5, max: 55),
        dataMin: 10,
        dataMax: 30,
      );
      expect(fromOption.extent, (min: -5, max: 55));
      expect(fromOption.selected, (min: -5, max: 55));

      // A single missing end also takes the ECharts default; data extremes do not fill it in.
      final onlyMin = layoutOf(
        continuousVisualMap(min: 10, max: null),
        dataMin: 0,
        dataMax: 30,
      );
      expect(onlyMin.extent, (min: 10, max: 200));
    });

    test('override only narrows selected, never the full extent', () {
      final layout = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: 25, max: 75),
      );
      expect(layout.extent, (min: 0, max: 100));
      expect(layout.selected, (min: 25, max: 75));

      // A reversed override matches ECharts `getSelected`: sort first, then clamp.
      final inverted = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: 90, max: 10),
      );
      expect(inverted.extent, (min: 0, max: 100));
      expect(inverted.selected, (min: 10, max: 90));

      // Only a degenerate clamp (min >= max) falls back to the full domain.
      final degenerate = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: 120, max: 130),
      );
      expect(degenerate.extent, (min: 0, max: 100));
      expect(degenerate.selected, (min: 0, max: 100));
    });

    test('piecewise / unknown / hidden / missing visualMap are ignored', () {
      VisualMapLayout? layoutFor(Map<String, dynamic> visualMap) =>
          layoutVisualMap(
            option: optionWith(visualMap),
            chartRect: const Rect.fromLTRB(0, 0, 400, 300),
            dataMin: 0,
            dataMax: 100,
            override: null,
          );

      expect(layoutFor(continuousVisualMap(type: 'piecewise')), isNull);
      expect(layoutFor(continuousVisualMap(type: 'unknown')), isNull);
      expect(
        layoutFor(continuousVisualMap()..['show'] = false),
        isNull,
      );
      expect(
        layoutVisualMap(
          option: const <String, dynamic>{},
          chartRect: const Rect.fromLTRB(0, 0, 400, 300),
          dataMin: 0,
          dataMax: 100,
          override: null,
        ),
        isNull,
      );
    });

    test('a list takes the first continuous entry, skipping piecewise', () {
      final firstContinuous = layoutVisualMap(
        option: <String, dynamic>{
          'visualMap': <Object?>[
            continuousVisualMap(min: 1, max: 9),
            continuousVisualMap(min: 0, max: 100),
          ],
        },
        chartRect: const Rect.fromLTRB(0, 0, 400, 300),
        dataMin: 0,
        dataMax: 100,
        override: null,
      )!;
      expect(firstContinuous.extent, (min: 1, max: 9));

      // The first hit item is piecewise -> later continuous bands are not drawn (consistent with heatmap's
      // "first visualMap wins").
      expect(
        layoutVisualMap(
          option: <String, dynamic>{
            'visualMap': <Object?>[
              continuousVisualMap(type: 'piecewise', min: 0, max: 1),
              continuousVisualMap(min: 2, max: 8),
            ],
          },
          chartRect: const Rect.fromLTRB(0, 0, 400, 300),
          dataMin: 0,
          dataMax: 100,
          override: null,
        ),
        isNull,
      );

      // When a continuous type comes first, it is drawn and later piecewise does not steal the controller.
      final firstContinuousThenPiecewise = layoutVisualMap(
        option: <String, dynamic>{
          'visualMap': <Object?>[
            continuousVisualMap(min: 2, max: 8),
            continuousVisualMap(type: 'piecewise', min: 0, max: 1),
          ],
        },
        chartRect: const Rect.fromLTRB(0, 0, 400, 300),
        dataMin: 0,
        dataMax: 100,
        override: null,
      )!;
      expect(firstContinuousThenPiecewise.extent, (min: 2, max: 8));
    });

    test('seriesIndex filters the controller entry', () {
      final option = <String, dynamic>{
        'visualMap': <Object?>[
          continuousVisualMap(
            seriesIndex: 1,
            min: 0,
            max: 1,
          ),
          continuousVisualMap(
            seriesIndex: 0,
            min: 0,
            max: 100,
          ),
        ],
      };
      final forSeries0 = layoutVisualMap(
        option: option,
        chartRect: const Rect.fromLTRB(0, 0, 400, 300),
        dataMin: 0,
        dataMax: 100,
        override: null,
        seriesIndex: 0,
      )!;
      expect(forSeries0.extent, (min: 0, max: 100));
      final forSeries1 = layoutVisualMap(
        option: option,
        chartRect: const Rect.fromLTRB(0, 0, 400, 300),
        dataMin: 0,
        dataMax: 100,
        override: null,
        seriesIndex: 1,
      )!;
      expect(forSeries1.extent, (min: 0, max: 1));
    });
  });

  group('valueAtVisualMapY', () {
    test('maps the bar bottom to min and the top to max, clamped', () {
      final layout = layoutOf(continuousVisualMap(min: 0, max: 100));

      expect(valueAtVisualMapY(layout.barRect.bottom, layout), 0);
      expect(valueAtVisualMapY(layout.barRect.top, layout), 100);
      expect(
        valueAtVisualMapY(layout.barRect.center.dy, layout),
        moreOrLessEquals(50),
      );
      // Clamping continues past both ends without producing out-of-range values.
      expect(
        valueAtVisualMapY(layout.barRect.bottom + 60, layout),
        0,
      );
      expect(
        valueAtVisualMapY(layout.barRect.top - 60, layout),
        100,
      );
    });

    test('always maps over the full extent even when selected is narrowed', () {
      final layout = layoutOf(
        continuousVisualMap(min: 0, max: 100),
        override: (min: 20, max: 80),
      );
      expect(valueAtVisualMapY(layout.barRect.bottom, layout), 0);
      expect(valueAtVisualMapY(layout.barRect.top, layout), 100);
      expect(
        valueAtVisualMapY(layout.barRect.center.dy, layout),
        moreOrLessEquals(50),
      );
    });
  });

  group('touch hit targets', () {
    test('visualMap handles accept a finger offset of 10px', () {
      final option = <String, dynamic>{
        'visualMap': <String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'calculable': true,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['A']
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['r']
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': <List<num>>[
              <num>[0, 0, 50],
            ],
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
      final layout = builder.visualMapLayout!;
      final min = layout.minHandleRect.center;
      final max = layout.maxHandleRect.center;
      expect(
        scene.hitTest(Offset(min.dx + 10, min.dy))?.id,
        'visualMap:handle:min',
      );
      expect(
        scene.hitTest(Offset(max.dx + 10, max.dy))?.id,
        'visualMap:handle:max',
      );
    });
  });

  group('build', () {
    test('draws a bordered gradient bar and the two texts', () {
      final option = optionWith(
        continuousVisualMap(
          calculable: true,
          text: const <String>['High', 'Low'],
        ),
      );
      final layout = layoutOf(
        continuousVisualMap(
          calculable: true,
          text: const <String>['High', 'Low'],
        ),
      );
      final group = buildVisualMap(
        layout: layout,
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      )..update();

      expect(group.id, 'visualMap');

      final track = elementById(group, 'visualMap:track')! as PathElement;
      final bar = elementById(group, 'visualMap:inRange')! as PathElement;
      expect(track.path.getBounds(), layout.barRect);
      expect(track.fill!.color, const Color(0xFFCFD2D7));
      expect(track.fill!.shader, isNull);
      expect(bar.path.getBounds(), layout.barRect);
      expect(bar.fill!.shader, isNotNull);
      expect(bar.stroke!.color, const Color(0xFFCCCCCC));
      expect(bar.strokeWidth, 1);

      final minHandle =
          elementById(group, 'visualMap:handle:min')! as PathElement;
      final maxHandle =
          elementById(group, 'visualMap:handle:max')! as PathElement;
      expect(minHandle.path.getBounds(), layout.minHandleRect);
      expect(maxHandle.path.getBounds(), layout.maxHandleRect);

      final texts = group.children.whereType<TextElement>().toList();
      // calculable + text: ECharts renders both the end captions and the readings beside the handles
      // (high value on top, low value below; default domain 0..200).
      expect(
        texts.map((TextElement item) => item.spec.text),
        <String>['High', 'Low', '200', '0'],
      );
      // A vertical band's text labels are horizontally centered, high value on top and low value below, each leaving 10px.
      expect(
        texts[0].offset.dx + texts[0].boundingRect.width / 2,
        moreOrLessEquals(layout.barRect.center.dx),
      );
      expect(
        texts[1].offset.dx + texts[1].boundingRect.width / 2,
        moreOrLessEquals(layout.barRect.center.dx),
      );
      expect(
        texts[0].offset.dy + texts[0].boundingRect.height,
        moreOrLessEquals(layout.barRect.top - 10),
      );
      expect(
        texts[1].offset.dy,
        moreOrLessEquals(layout.barRect.bottom + 10),
      );
    });

    test('calculable: false draws no handles', () {
      final option = optionWith(continuousVisualMap());
      final layout = layoutOf(continuousVisualMap());
      final group = buildVisualMap(
        layout: layout,
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      );

      expect(elementById(group, 'visualMap:handle:min'), isNull);
      expect(elementById(group, 'visualMap:handle:max'), isNull);
      expect(
        idsIn(group),
        <String>[
          'visualMap',
          'visualMap:track',
          'visualMap:inRange',
          'visualMap:0',
        ],
      );
    });

    test('gradient endpoints are the low and high colors', () async {
      final option = optionWith(
        continuousVisualMap(
          colors: const <String>['#000000', '#ffffff'],
          min: 0,
          max: 100,
        ),
      );
      final layout = layoutOf(
        continuousVisualMap(
          colors: const <String>['#000000', '#ffffff'],
          min: 0,
          max: 100,
        ),
      );
      final group = buildVisualMap(
        layout: layout,
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      );

      final bar = layout.barRect;
      final top = await pixelAt(
        group,
        Offset(bar.center.dx, bar.top + 2),
      );
      final bottom = await pixelAt(
        group,
        Offset(bar.center.dx, bar.bottom - 2),
      );

      // Top = extent.max = high-end color (white), bottom = extent.min = low-end color (black).
      expect(top.red, greaterThan(235));
      expect(top.green, greaterThan(235));
      expect(top.blue, greaterThan(235));
      expect(bottom.red, lessThan(20));
      expect(bottom.green, lessThan(20));
      expect(bottom.blue, lessThan(20));
    });

    test('dragging the range keeps gradient endpoints on the full extent',
        () async {
      final visualMap = continuousVisualMap(
        colors: const <String>['#000000', '#ffffff'],
        min: 0,
        max: 100,
      );
      final layout = layoutOf(
        visualMap,
        override: (min: 50, max: 100),
      );
      expect(layout.selected, (min: 50, max: 100));
      final group = buildVisualMap(
        layout: layout,
        option: optionWith(visualMap),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      );

      // The active band sits on the selected range 50..100; its bottom edge should be the gray at 50% of the full domain,
      // not the black after re-normalization.
      final active = elementById(group, 'visualMap:inRange')! as PathElement;
      final bottom = await pixelAt(
        group,
        Offset(layout.barRect.center.dx, active.path.getBounds().bottom - 2),
      );
      final top = await pixelAt(
        group,
        Offset(layout.barRect.center.dx, active.path.getBounds().top + 2),
      );
      expect(bottom.red, closeTo(127, 12));
      expect(bottom.green, closeTo(127, 12));
      expect(bottom.blue, closeTo(127, 12));
      expect(top.red, greaterThan(235));
    });

    test('missing inRange uses gradientColor; explicit inRange uses solid color',
        () async {
      Future<({Color top, Color bottom, GroupElement group})> pixelsFor(
        Map<String, dynamic> visualMap,
      ) async {
        final option = optionWith(visualMap);
        final layout = layoutOf(visualMap);
        final group = buildVisualMap(
          layout: layout,
          option: option,
          theme: ThemeModel.light,
          measurer: TextMeasurer(),
          palette: const <Color>[Color(0xFFFF0000), Color(0xFF0000FF)],
        );
        final bar = layout.barRect;
        return (
          top: await pixelAt(group, Offset(bar.center.dx, bar.top + 2)),
          bottom: await pixelAt(group, Offset(bar.center.dx, bar.bottom - 2)),
          group: group,
        );
      }

      // inRange entirely defaulted: the active band is theme.gradientColor
      // (#D4DCF7 -> #5070DD), and the background track is solid #CFD2D7.
      final gradient = await pixelsFor(continuousVisualMap(colors: null));
      expect(gradient.bottom.red, closeTo(212, 8));
      expect(gradient.bottom.green, closeTo(220, 8));
      expect(gradient.bottom.blue, closeTo(247, 8));
      expect(gradient.top.red, closeTo(80, 8));
      expect(gradient.top.green, closeTo(112, 8));
      expect(gradient.top.blue, closeTo(221, 8));
      final gradientBand =
          elementById(gradient.group, 'visualMap:inRange')! as PathElement;
      expect(gradientBand.fill!.shader, isNotNull);

      // Explicit inRange (opacity only) has no color: the active band is solid
      // contentColor #5070DD, not an inactive -> contentColor gradient.
      final explicit = await pixelsFor(<String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'opacity': const <double>[0.3, 1],
        },
        'itemWidth': 20,
        'itemHeight': 140,
        'left': 0,
        'bottom': 0,
      });
      for (final color in <Color>[
        explicit.top,
        explicit.bottom,
      ]) {
        expect(color.red, closeTo(80, 8));
        expect(color.green, closeTo(112, 8));
        expect(color.blue, closeTo(221, 8));
      }
      final explicitBand =
          elementById(explicit.group, 'visualMap:inRange')! as PathElement;
      expect(
        explicitBand.fill!.shader,
        isNull,
        reason: 'with an explicit inRange and no color, the active color band should be a solid color',
      );
      expect(explicitBand.fill!.color, const Color(0xFF5070DD));
      final explicitTrack =
          elementById(explicit.group, 'visualMap:track')! as PathElement;
      expect(explicitTrack.fill!.color, const Color(0xFFCFD2D7));
    });

    test('controller draws inactive track plus active band', () async {
      final option = optionWith(continuousVisualMap(colors: null));
      final layout = layoutOf(continuousVisualMap(colors: null));
      final group = buildVisualMap(
        layout: layout,
        option: option,
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      )..update();

      final track = elementById(group, 'visualMap:track')! as PathElement;
      final band = elementById(group, 'visualMap:inRange')! as PathElement;
      expect(track.id, 'visualMap:track');
      expect(track.fill!.color, const Color(0xFFCFD2D7));
      expect(track.fill!.shader, isNull);
      expect(track.stroke, isNull);
      expect(band.fill!.shader, isNotNull);
      // Both layers cover the whole item (the full domain is selected by default).
      expect(track.path.getBounds(), layout.barRect);
      expect(band.path.getBounds(), layout.barRect);
      // Draw order: track below, active band above.
      final order = group.children.map((child) => child.id).toList();
      expect(
          order.indexOf('visualMap:track'),
          lessThan(
            order.indexOf('visualMap:inRange'),
          ));
    });

    test('explicit inRange opacity band is solid at top, middle and bottom',
        () async {
      final visualMap = <String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'inRange': <String, dynamic>{
          'opacity': const <double>[0.3, 1],
        },
        'itemWidth': 20,
        'itemHeight': 140,
        'left': 0,
        'bottom': 0,
      };
      final layout = layoutOf(visualMap);
      final group = buildVisualMap(
        layout: layout,
        option: optionWith(visualMap),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      );
      final bar = layout.barRect;
      final samples = <Color>[
        await pixelAt(group, Offset(bar.center.dx, bar.top + 2)),
        await pixelAt(group, Offset(bar.center.dx, bar.center.dy)),
        await pixelAt(group, Offset(bar.center.dx, bar.bottom - 2)),
      ];
      for (final color in samples) {
        expect(color.red, closeTo(80, 8));
        expect(color.green, closeTo(112, 8));
        expect(color.blue, closeTo(221, 8));
      }
    });
  });

  group('builder integration', () {
    test('mounts the component under interaction-components', () {
      final scene = buildChart(builderFor(
        heatmapChart(visualMap: continuousVisualMap(min: 0, max: 100)),
      ));
      final components = componentsOf(scene);

      expect(components.id, 'interaction-components');
      expect(idsIn(components), contains('visualMap'));
    });

    test('no visualMap mounts nothing; piecewise mounts the static legend', () {
      List<String?> childIds(ChartScene scene) => <String?>[
            for (final child in componentsOf(scene).children) child.id,
          ];

      final plain =
          buildChart(builderFor(heatmapChart(seriesColor: '#ff0000')));
      expect(childIds(plain), isEmpty);
      expect(
        <Color>[for (final cell in heatmapCells(plain)) cell.fill!.color],
        everyElement(const Color(0xFFFF0000)),
      );

      final piecewise = buildChart(builderFor(heatmapChart(
        seriesColor: '#ff0000',
        visualMap: continuousVisualMap(type: 'piecewise'),
      )));
      // Piecewise legends are implemented (official calendar-heatmap / heatmap-large-piecewise);
      // without explicit pieces, buckets are split equally by splitNumber (ECharts 6.1).
      expect(childIds(piecewise), contains('visualMap'));
      final piecewiseColors = <Color>[
        for (final cell in heatmapCells(piecewise)) cell.fill!.color,
      ];
      expect(piecewiseColors, isNot(everyElement(const Color(0xFFFF0000))));
      expect(piecewiseColors.toSet().length, greaterThan(1));
    });

    test('controller and heatmap use the same seriesIndex-filtered entry', () {
      final option = heatmapChart(
        visualMap: <Object?>[
          continuousVisualMap(seriesIndex: 1, min: 0, max: 1),
          continuousVisualMap(
            seriesIndex: 0,
            min: 0,
            max: 100,
            colors: <String>['#ff0000', '#0000ff'],
          ),
        ],
      );
      final builder = builderFor(option);
      final scene = buildChart(builder);
      // The heatmap's seriesIndex is 0 -> the controller must also pick the second item.
      expect(builder.visualMapLayout!.extent, (min: 0, max: 100));
      final colors = <Color>[
        for (final cell in heatmapCells(scene)) cell.fill!.color,
      ];
      expect(colors[0], const Color(0xFFFF0000));
      expect(
        colors[1],
        Color.lerp(const Color(0xFFFF0000), const Color(0xFF0000FF), 0.5),
      );
      expect(colors[2], const Color(0xFF0000FF));
    });

    test('range marks out-of-range cells transparent, colors keep full extent',
        () {
      Map<String, dynamic> chart() => heatmapChart(
            visualMap: continuousVisualMap(min: 0, max: 100),
          );

      final normalColors = <Color>[
        for (final cell in heatmapCells(buildChart(builderFor(chart()))))
          cell.fill!.color,
      ];
      expect(normalColors[0], const Color(0xFF000000));
      expect(
        normalColors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5),
      );
      expect(normalColors[2], const Color(0xFFFFFFFF));

      final narrowedColors = <Color>[
        for (final cell in heatmapCells(buildChart(builderFor(
          chart(),
          interaction: const ChartInteractionState(
            visualMin: 50,
            visualMax: 100,
          ),
        ))))
          cell.fill!.color,
      ];
      // 0 falls outside the range -> default outOfRange transparent; 50 / 100 still color by the full domain
      // 0..100 (not by re-normalizing 50 to 0 -> black).
      expect(narrowedColors[0], const Color(0x00000000));
      expect(
        narrowedColors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5),
      );
      expect(narrowedColors[2], const Color(0xFFFFFFFF));
    });

    test('a single visualMax narrows selected without rescaling colors', () {
      final builder = builderFor(
        heatmapChart(visualMap: continuousVisualMap(min: 0, max: 100)),
        interaction: const ChartInteractionState(visualMax: 60),
      );
      final scene = buildChart(builder);
      final layout = builder.visualMapLayout!;
      expect(layout.extent, (min: 0, max: 100));
      expect(layout.selected, (min: 0, max: 60));

      final colors = <Color>[
        for (final cell in heatmapCells(scene)) cell.fill!.color,
      ];
      expect(colors[0], const Color(0xFF000000));
      // 50 is still 50% of the full domain, not 50/60.
      expect(
        colors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.5),
      );
      // 100 > range.max -> outOfRange default transparent.
      expect(colors[2], const Color(0x00000000));
    });

    test('builder default gradient derives from the resolved palette',
        () async {
      final option = heatmapChart(
        visualMap: continuousVisualMap(colors: null, min: 0, max: 100),
      )..['color'] = const <String>['#ff0000', '#0000ff'];
      final builder = builderFor(option);
      final scene = buildChart(builder);
      final layout = builder.visualMapLayout!;
      final foreground =
          scene.layerRoot(ChartLayer.foreground)! as GroupElement;

      final top = await pixelAt(
        foreground,
        Offset(layout.barRect.center.dx, layout.barRect.top + 2),
      );
      final bottom = await pixelAt(
        foreground,
        Offset(layout.barRect.center.dx, layout.barRect.bottom - 2),
      );

      // inRange defaulted -> theme.gradientColor (theme's first color #5070DD brightened),
      // ECharts' gradientColor follows the theme and is unaffected by option['color'].
      expect(bottom.red, closeTo(212, 8));
      expect(bottom.green, closeTo(220, 8));
      expect(bottom.blue, closeTo(247, 8));
      expect(top.red, closeTo(80, 8));
      expect(top.blue, greaterThan(200));
      expect(bottom.blue, greaterThan(top.blue + 10));
    });

    test('continuous extent uses fixed defaults, not data extremes', () {
      Map<String, dynamic> option() => <String, dynamic>{
            'grid': <String, dynamic>{
              'left': 0,
              'right': 0,
              'top': 0,
              'bottom': 0,
            },
            'xAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['a', 'b'],
            },
            'yAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['r0'],
            },
            'visualMap': continuousVisualMap(),
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'heatmap',
                'data': const <List<num>>[
                  <num>[0, 0, 0],
                  <num>[1, 0, 10],
                ],
              },
              <String, dynamic>{
                'type': 'heatmap',
                'data': const <List<num>>[
                  <num>[0, 0, 100],
                  <num>[1, 0, 200],
                ],
              },
            ],
          };

      final full = builderFor(option());
      buildChart(full);
      expect(full.visualMapLayout!.extent, (min: 0, max: 200));

      // Hiding a high-value series does not change the default domain (ECharts does not derive from data extremes).
      final hidden = builderFor(
        option(),
        interaction: const ChartInteractionState(hiddenSeries: <int>{1}),
      );
      buildChart(hidden);
      expect(hidden.visualMapLayout!.extent, (min: 0, max: 200));
    });

    test('visualMap seriesIndex limits color injection to that heatmap', () {
      Map<String, dynamic> option({Object? seriesIndex}) => <String, dynamic>{
            'grid': <String, dynamic>{
              'left': 0,
              'right': 0,
              'top': 0,
              'bottom': 0,
            },
            'xAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['a', 'b'],
            },
            'yAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['r0'],
            },
            'visualMap': continuousVisualMap(
              seriesIndex: seriesIndex,
              min: 0,
              max: 1000,
            ),
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'heatmap',
                'data': const <List<num>>[
                  <num>[0, 0, 0],
                  <num>[1, 0, 1000],
                ],
              },
              <String, dynamic>{
                'type': 'heatmap',
                'data': const <List<num>>[
                  <num>[0, 0, 0],
                  <num>[1, 0, 1],
                ],
              },
            ],
          };

      PathElement cell(ChartScene scene, int seriesIndex, int dataIndex) =>
          elementById(
            scene.layerRoot(ChartLayer.series),
            'series:$seriesIndex:item:$dataIndex',
          )! as PathElement;

      // Only points at series 1: series 0 receives no color mapping and keeps its own series color.
      final targeted = builderFor(option(seriesIndex: 1));
      final targetedScene = buildChart(targeted);
      expect(targeted.visualMapLayout!.extent, (min: 0, max: 1000));
      expect(targeted.visualMapLayout!.selected, (min: 0, max: 1000));
      expect(cell(targetedScene, 1, 0).fill!.color, const Color(0xFF000000));
      final ownColor = ThemeModel.light.colorPalette[0];
      expect(cell(targetedScene, 0, 0).fill!.color, ownColor);
      expect(cell(targetedScene, 0, 1).fill!.color, ownColor);

      // No seriesIndex: applies to all heatmaps, so series 0 also enters the 0..1000 gradient.
      final global = builderFor(option());
      final globalScene = buildChart(global);
      expect(global.visualMapLayout!.extent, (min: 0, max: 1000));
      expect(cell(globalScene, 0, 0).fill!.color, const Color(0xFF000000));
      expect(cell(globalScene, 1, 0).fill!.color, const Color(0xFF000000));
    });

    test('stale visual range is clamped to the option extent', () {
      Map<String, dynamic> option() => <String, dynamic>{
            'grid': <String, dynamic>{
              'left': 0,
              'right': 0,
              'top': 0,
              'bottom': 0,
            },
            'xAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['a', 'b'],
            },
            'yAxis': <String, dynamic>{
              'type': 'category',
              'data': const <String>['r0'],
            },
            'visualMap': continuousVisualMap(
              calculable: true,
              min: 0,
              max: 100,
            ),
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'heatmap',
                'data': const <List<num>>[
                  <num>[0, 0, 0],
                  <num>[1, 0, 20],
                ],
              },
            ],
          };

      // The lower bound drags to 50 (domain 0..100): the selected range is 50..100.
      final narrowed = builderFor(
        option(),
        interaction: const ChartInteractionState(
          visualMin: 50,
          visualMax: 100,
        ),
      );
      buildChart(narrowed);
      expect(narrowed.visualMapLayout!.extent, (min: 0, max: 100));
      expect(narrowed.visualMapLayout!.selected, (min: 50, max: 100));

      // The old selected range is entirely out of bounds (150..400): both ends clamp to endpoints and become illegal, so the whole domain is restored.
      final stale = builderFor(
        option(),
        interaction: const ChartInteractionState(
          visualMin: 150,
          visualMax: 400,
        ),
      );
      final scene = buildChart(stale);
      expect(stale.visualMapLayout!.extent, (min: 0, max: 100));
      expect(stale.visualMapLayout!.selected, (min: 0, max: 100));

      final colors = <Color>[
        for (final cell in heatmapCells(scene)) cell.fill!.color,
      ];
      expect(colors, hasLength(2));
      expect(colors[0], const Color(0xFF000000));
      expect(
        colors[1],
        Color.lerp(const Color(0xFF000000), const Color(0xFFFFFFFF), 0.2),
      );
    });

    test('option range seeds selected when no interaction override', () {
      final layout = layoutOf(<String, dynamic>{
        'type': 'continuous',
        'min': 0,
        'max': 100,
        'range': const <num>[20, 80],
        'inRange': <String, dynamic>{
          'color': const <String>['#000000', '#ffffff'],
        },
      });
      expect(layout.extent, (min: 0, max: 100));
      expect(layout.selected, (min: 20, max: 80));

      // Illegal / out-of-range / auto all fall back to the whole domain.
      for (final Object? range in <Object?>[
        'auto',
        const <Object?>[null, 50],
        const <num>[150, 400],
      ]) {
        final fallback = layoutOf(<String, dynamic>{
          'type': 'continuous',
          'min': 0,
          'max': 100,
          'range': range,
          'inRange': <String, dynamic>{
            'color': const <String>['#000000', '#ffffff'],
          },
        });
        expect(fallback.selected, (min: 0, max: 100), reason: '$range');
      }
    });

    test('continuous extent ignores the dataZoom-filtered data', () {
      final option = <String, dynamic>{
        'grid': <String, dynamic>{
          'left': 0,
          'right': 0,
          'top': 0,
          'bottom': 0,
        },
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c', 'd'],
        },
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['r0'],
        },
        'visualMap': continuousVisualMap(),
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'heatmap',
            'data': const <List<num>>[
              <num>[0, 0, 10],
              <num>[1, 0, 20],
              <num>[3, 0, 100],
            ],
          },
        ],
      };

      final full = builderFor(option);
      buildChart(full);
      expect(full.visualMapLayout!.extent, (min: 0, max: 200));

      // 0..67% keeps only x = 0..2; the default domain is still ECharts' 0..200.
      final zoomed = builderFor(
        option,
        interaction: const ChartInteractionState(zoomStart: 0, zoomEnd: 67),
      );
      buildChart(zoomed);
      expect(zoomed.visualMapLayout!.extent, (min: 0, max: 200));
    });

    test('EX-scatter-aqi-color: two visible maps draw two controllers', () {
      final option =
          jsonDecode(File('example/assets/options/EX-scatter-aqi-color.json')
                  .readAsStringSync())
              as Map<String, dynamic>;
      final builder = builderFor(option);
      final scene = buildChart(builder, size: const Size(800, 520));

      expect(builder.visualMapControllers, hasLength(2));
      expect(
        <int>[
          for (final controller in builder.visualMapControllers)
            controller.componentIndex,
        ],
        <int>[0, 1],
      );
      final first = builder.visualMapControllerFor(0)!;
      final second = builder.visualMapControllerFor(1)!;
      expect(first.option['calculable'], isTrue);
      expect(second.option['calculable'], isNull);
      // Both hug the right: the first is top 10%, the second bottom 5%, not overlapping.
      expect(first.layout.barRect.right, second.layout.barRect.right);
      expect(first.layout.barRect.overlaps(second.layout.barRect), isFalse);
      expect(first.layout.barRect.top, lessThan(second.layout.barRect.top));
      expect(second.layout.barRect.height, 120);

      final components = componentsOf(scene);
      final firstGroup = elementById(components, 'visualMap')! as GroupElement;
      final secondGroup =
          elementById(components, 'visualMap:1')! as GroupElement;
      // First: calculable + text has both caption and readings.
      expect(idsIn(firstGroup), contains('visualMap:handle:min'));
      expect(
        firstGroup.children
            .whereType<TextElement>()
            .map((TextElement item) => item.spec.text),
        containsAll(<String>['圆形大小：PM2.5', '250', '0']),
      );
      // Second: controller.outOfRange.color=#999 track, colorLightness gradient,
      // calculable defaulted -> no handles drawn.
      final track = elementById(secondGroup, 'visualMap:1:track')! as PathElement;
      expect(track.fill!.color, const Color(0xFF999999));
      final band =
          elementById(secondGroup, 'visualMap:1:inRange')! as PathElement;
      expect(band.fill!.shader, isNotNull);
      expect(elementById(secondGroup, 'visualMap:1:handle:min'), isNull);
      expect(elementById(secondGroup, 'visualMap:1:handle:max'), isNull);
      // Hit ids stay `visualMap:{i}` (not 0).
      final bar = secondGroup.children
          .whereType<PathElement>()
          .firstWhere((PathElement item) => item.id == 'visualMap:1');
      expect(scene.hitTest(bar.path.getBounds().center)?.id, 'visualMap:1');
    });

    test('two maps keep independent ranges in series colors', () {
      Map<String, dynamic> option() => <String, dynamic>{
            'xAxis': <String, dynamic>{'type': 'value'},
            'yAxis': <String, dynamic>{'type': 'value'},
            'visualMap': <Map<String, dynamic>>[
              <String, dynamic>{
                'seriesIndex': 0,
                'dimension': 1,
                'min': 0,
                'max': 100,
                'inRange': <String, dynamic>{
                  'color': const <String>['#000000', '#ffffff'],
                },
              },
              <String, dynamic>{
                'seriesIndex': 1,
                'dimension': 1,
                'min': 0,
                'max': 100,
                'inRange': <String, dynamic>{
                  'color': const <String>['#cf1322', '#cf1322'],
                },
              },
            ],
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'scatter',
                'data': const <List<num>>[
                  <num>[10, 25],
                ],
              },
              <String, dynamic>{
                'type': 'scatter',
                'data': const <List<num>>[
                  <num>[10, 25],
                ],
              },
            ],
          };

      Color seriesColor(ChartScene scene, int index) {
        final root = elementById(
          scene.layerRoot(ChartLayer.series),
          'series-root:$index',
        )!;
        return pathsIn(root).first.fill!.color;
      }

      final fullScene = buildChart(builderFor(option()));
      final firstFull = seriesColor(fullScene, 0);
      final secondFull = seriesColor(fullScene, 1);

      final narrowed = builderFor(
        option(),
        interaction: const ChartInteractionState(
          visualRanges: <int, VisualMapRange>{
            0: (min: 50, max: 100),
          },
        ),
      );
      final scene = buildChart(narrowed);
      expect(narrowed.visualMapControllerFor(0)!.layout.selected,
          (min: 50, max: 100));
      expect(narrowed.visualMapControllerFor(1)!.layout.selected,
          (min: 0, max: 100));
      // The first map's narrowed range puts series 0's 25 in outOfRange;
      // the second map is entirely unaffected.
      expect(seriesColor(scene, 0), isNot(firstFull));
      expect(seriesColor(scene, 1), secondFull);
    });

    test('LINE-20: two show:false maps mount no controller', () {
      // LINE-20 itself is dual-grid (not supported by the current subset); only its visualMap
      // config (both `show:false`) is hung on an equivalent single-grid line to verify no controller is drawn.
      final fixture =
          jsonDecode(File('example/assets/options/LINE-20.json').readAsStringSync())
              as Map<String, dynamic>;
      final option = <String, dynamic>{
        'visualMap': fixture['visualMap'],
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': const <List<num>>[
              <num>[0, 1],
              <num>[1, 2],
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = buildChart(builder);

      expect(builder.visualMapControllers, isEmpty);
      expect(builder.visualMapLayout, isNull);
      expect(
        componentsOf(scene)
            .children
            .where((child) => child.id?.startsWith('visualMap') ?? false),
        isEmpty,
      );
    });

    test('builder keeps the plot rect untouched by the visual map', () {
      final builder = builderFor(
        heatmapChart(visualMap: continuousVisualMap()),
      );
      buildChart(builder);
      expect(builder.plotRect, const Rect.fromLTRB(0, 0, 400, 300));
    });
  });

  group('piecewise legend', () {
    Map<String, dynamic> loadFixture(String id) =>
        jsonDecode(File('example/assets/options/$id.json').readAsStringSync())
            as Map<String, dynamic>;

    test('EX-heatmap-large-piecewise: 8 vertical items, high to low', () {
      final option = loadFixture('EX-heatmap-large-piecewise');
      final builder = builderFor(option);
      final scene = buildChart(builder, size: const Size(800, 520));
      final layout = builder.piecewiseVisualMapLayout;
      expect(layout, isNotNull);
      expect(layout!.horizontal, isFalse);
      expect(layout.labelOnLeft, isTrue);
      expect(layout.items, hasLength(8));

      expect(
        <String>[for (final item in layout.items) item.label],
        <String>[
          '0.875 - 1.000',
          '0.750 - 0.875',
          '0.625 - 0.750',
          '0.500 - 0.625',
          '0.375 - 0.500',
          '0.250 - 0.375',
          '0.125 - 0.250',
          '0.000 - 0.125',
        ],
      );
      expect(
        <Color>[for (final item in layout.items) item.color],
        const <Color>[
          Color(0xFFA50026),
          Color(0xFFE34A33),
          Color(0xFFFCA55D),
          Color(0xFFFEE99D),
          Color(0xFFE9F6E8),
          Color(0xFFA3D3E6),
          Color(0xFF598DC0),
          Color(0xFF313695),
        ],
      );
      // Right-side 20x14 color block, itemGap 10, vertically centered on the canvas as a whole.
      expect(
        layout.items.first.swatchRect,
        const Rect.fromLTWH(765, 169, 20, 14),
      );
      expect(layout.items.last.swatchRect.top, 337);
      // Click filtering is not implemented: hits / clicks do not crash and do not change the static picture.
      expect(
        () => scene.hitTest(layout.items.first.swatchRect.center),
        returnsNormally,
      );
    });

    test('EX-calendar-heatmap: 5 horizontal items centered at top 65', () {
      final option = loadFixture('EX-calendar-heatmap');
      final builder = builderFor(option);
      buildChart(builder, size: const Size(800, 520));
      final layout = builder.piecewiseVisualMapLayout;
      expect(layout, isNotNull);
      expect(layout!.horizontal, isTrue);
      expect(layout.items, hasLength(5));
      expect(
        <String>[for (final item in layout.items) item.label],
        <String>[
          '0 - 2000',
          '2000 - 4000',
          '4000 - 6000',
          '6000 - 8000',
          '8000 - 10000',
        ],
      );
      expect(layout.items.first.color, const Color(0xFFD4DCF7));
      expect(layout.items.last.color, const Color(0xFF5070DD));
      // top: 65 + ECharts padding 15 -> color block top edge 80; the whole group is horizontally centered.
      expect(layout.items.first.swatchRect.top, 80);
      expect(layout.items.first.swatchRect.height, 14);
      expect(layout.bounds.center.dx, closeTo(400, 0.5));
    });

    test('horizontal low-to-high, vertical high-to-low, inverse flips', () {
      final horizontal = <String, dynamic>{
        'visualMap': <String, dynamic>{
          'type': 'piecewise',
          'orient': 'horizontal',
          'left': 'center',
          'top': 0,
          'pieces': <Map<String, dynamic>>[
            <String, dynamic>{'lte': 0, 'color': '#111111'},
            <String, dynamic>{'gt': 0, 'color': '#222222'},
          ],
        },
      };
      final h = layoutPiecewiseVisualMap(
        option: horizontal,
        chartRect: const Rect.fromLTRB(0, 0, 400, 300),
        dataMin: 0,
        dataMax: 1,
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;
      expect(
        h.items.map((item) => item.label),
        <String>['< 0', '> 0'],
      );

      final vertical = <String, dynamic>{
        'visualMap': <String, dynamic>{
          ...(horizontal['visualMap'] as Map<String, dynamic>),
          'orient': 'vertical',
          'left': 0,
          'top': 0,
          'align': 'left',
        },
      };
      final v = layoutPiecewiseVisualMap(
        option: vertical,
        chartRect: const Rect.fromLTRB(0, 0, 400, 300),
        dataMin: 0,
        dataMax: 1,
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      )!;
      expect(v.items.first.label, '> 0');
      expect(v.labelOnLeft, isFalse);
    });
  });
}
