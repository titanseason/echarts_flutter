import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/gauge_series.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// gauge + funnel rendering contract (SP3 Task 11).
///
/// **gauge invariants**
/// - Pointer angle = `start + (value - min) / (max - min) * (end - start)`,
///   default `225 → -45`, 50% is exactly 90° (pointing straight up);
/// - Radius = `min(chartRect.width, chartRect.height) / 2 * 75%`;
/// - With no data the arc band and ticks are still drawn, just without pointer / value text;
/// - `splitNumber` major tick intervals (default 10 -> 11 tick lines and 11 tick values).
///
/// **funnel invariants**
/// - After sorting by value descending, layer widths decrease layer by layer: top edge width =
///   `linearMap(value, [min, max], [minSize, maxSize])`;
/// - Default `400 x 300` canvas inset 80/60/80/65 -> plot `240 x 175`,
///   with 3 layers the layer height is `175 / 3` and widths are `240 / 192 / 144`;
/// - One centered label per layer (`name value`).
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    ThemeModel theme = ThemeModel.light,
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: theme,
      optionOverrides: option,
    );
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  /// Recursively collect elements of the given type.
  List<T> elementsIn<T extends Element>(Element? root) {
    if (root == null) return <T>[];
    final elements = <T>[];
    if (root is T) elements.add(root);
    for (final child in root.children) {
      elements.addAll(elementsIn<T>(child));
    }
    return elements;
  }

  ChartScene sceneFor(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
    ThemeModel theme = ThemeModel.light,
  }) {
    final scene = ChartScene();
    builderFor(option, theme: theme).buildInto(scene, size);
    return scene;
  }

  Map<String, dynamic> gaugeOption(Map<String, dynamic> series) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'gauge', ...series},
      ],
    };
  }

  Map<String, dynamic> funnelOption(Map<String, dynamic> series) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'funnel', ...series},
      ],
    };
  }

  /// Default gauge canvas 400x300: center (200, 150), outer radius 112.5.
  Offset polar(double radius, double angleDegrees) {
    final radians = -angleDegrees * math.pi / 180;
    return const Offset(200, 150) +
        Offset(math.cos(radians), math.sin(radians)) * radius;
  }

  /// The progress arc is drawn after the pointer; it is the last filled element.
  PathElement progressFill(ChartScene scene) {
    return elementsIn<PathElement>(seriesRoot(scene))
        .where((path) => path.fill != null)
        .last;
  }

  group('gauge', () {
    test('50% maps to the mid angle (90°) of the default 225° → -45° arc', () {
      expect(
        GaugeSeriesRenderer.angleForValue(value: 50),
        closeTo(90, 1e-9),
      );
      expect(
        GaugeSeriesRenderer.angleForValue(value: 0),
        closeTo(225, 1e-9),
      );
      expect(
        GaugeSeriesRenderer.angleForValue(value: 100),
        closeTo(-45, 1e-9),
      );
      // Out-of-range values are clamped per ECharts linearMap(..., true).
      expect(
        GaugeSeriesRenderer.angleForValue(value: 150),
        closeTo(-45, 1e-9),
      );
    });

    test('draws the axis band, 11 major ticks and a needle pointing up', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final root = seriesRoot(scene);
      final paths = elementsIn<PathElement>(root);
      final fills = paths.where((path) => path.fill != null).toList();
      final strokes = paths.where((path) => path.stroke != null).toList();

      // 1 arc band + 1 pointer.
      expect(fills, hasLength(2));
      // The gauge axisLine defaults to neutral10 (not the global splitLineColor).
      expect(fills.first.fill!.color, const Color(0xFFE8EBF0));
      // Default splitNumber 10 -> 11 major ticks (width 3) + 4 minor ticks per axisTick segment
      // (width 1).
      final major = strokes.where((p) => p.strokeWidth == 3).toList();
      final minor = strokes.where((p) => p.strokeWidth == 1).toList();
      expect(major, hasLength(11));
      expect(minor, hasLength(40));

      // At 50% the pointer points straight up: its bounding box is horizontally centered, top edge around
      // 150 - 112.5 * 60% = 82.5.
      final needle = fills.last.path.getBounds();
      expect(needle.center.dx, closeTo(200, 1e-6));
      expect(needle.top, closeTo(82.5, 0.5));
      expect(needle.bottom, greaterThanOrEqualTo(148));

      // Arc band outer diameter = 150 * 75% = 112.5, inner diameter 102.5:
      // radius 110 lands on the band; the center and radius 120 do not.
      final band = fills.first.path;
      expect(band.contains(const Offset(200, 40)), isTrue);
      expect(band.contains(const Offset(200, 150)), isFalse);
      expect(band.contains(const Offset(200, 30)), isFalse);
    });

    test('explicit splitNumber 4 keeps GAUGE-03 unchanged', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'splitNumber': 4,
        'startAngle': 180,
        'endAngle': 0,
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 64, 'name': 'progress'},
        ],
      }));
      final strokes = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.stroke != null)
          .toList();
      // 5 major ticks + 4 segments x 4 minor ticks = 21.
      expect(strokes.where((p) => p.strokeWidth == 3), hasLength(5));
      expect(strokes.where((p) => p.strokeWidth == 1), hasLength(16));
      final labels = elementsIn<TextElement>(seriesRoot(scene))
          .map((element) => element.spec.text)
          .toList();
      expect(labels, containsAll(<String>['0', '25', '50', '75', '100']));
    });

    test('pointer.show:false drops the needle but keeps band and texts', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{'show': false},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50, 'name': 'CPU'},
        ],
      }));
      final root = seriesRoot(scene);
      final fills = elementsIn<PathElement>(root)
          .where((path) => path.fill != null)
          .toList();
      expect(fills, hasLength(1)); // Only the axisLine arc band.
      expect(
        elementsIn<TextElement>(root).map((e) => e.spec.text),
        containsAll(<String>['CPU', '50']),
      );
    });

    test('pointer width/length/offsetCenter/itemStyle.color follow the option',
        () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{
          'width': 10,
          'length': '50%',
          'offsetCenter': <Object>[0, '10%'],
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final pointer = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .last;
      expect(pointer.fill!.color, const Color(0xFFFF0000));
      final bounds = pointer.path.getBounds();
      // length 50% = 56.25, offsetCenter y 10% = 11.25 -> tip y = 105;
      // width 10 < length / 3 -> tail 2w = 20 -> bottom y = 181.25.
      expect(bounds.top, closeTo(105, 0.5));
      expect(bounds.bottom, closeTo(181.25, 0.5));
      expect(bounds.center.dx, closeTo(200, 0.5));
    });

    test('pointer.icon uses the symbol box instead of the default kite', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{
          'width': 20,
          'length': 60,
          'icon': 'circle',
          'itemStyle': <String, dynamic>{'color': '#00ff00'},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final pointer = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .last;
      final bounds = pointer.path.getBounds();
      // createSymbol's box is 20x60; circle takes the short-side diameter 20, centered at
      // offsetCenter.y - length / 2 = -30 -> screen y = 120.
      expect(bounds.width, closeTo(20, 0.01));
      expect(bounds.height, closeTo(20, 0.01));
      expect(bounds.center.dx, closeTo(200, 0.01));
      expect(bounds.center.dy, closeTo(120, 0.01));
    });

    test('anchor draws EX-gauge-progress white circle + blue border', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'anchor': <String, dynamic>{
          'show': true,
          'showAbove': true,
          'size': 25,
          'itemStyle': <String, dynamic>{'borderWidth': 10},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 70},
        ],
      }));
      final anchor = elementsIn<PathElement>(seriesRoot(scene)).firstWhere(
        (path) =>
            path.fill?.color == GaugeSeriesRenderer.defaultAnchorColor &&
            path.strokeWidth == 10,
      );
      expect(anchor.stroke!.color, ThemeModel.light.colorPalette.first);
      expect(anchor.path.getBounds().width, closeTo(25, 0.01));
      expect(anchor.path.getBounds().center.dx, closeTo(200, 0.01));
      expect(anchor.path.getBounds().center.dy, closeTo(150, 0.01));
    });

    test('splitLine/axisTick/axisLabel distances are read from the option', () {
      const double radius = 112.5;
      double tickOuterRadius(PathElement tick) {
        final metric = tick.path.computeMetrics().first;
        final start = metric.getTangentForOffset(0)!.position;
        return (start - const Offset(200, 150)).distance;
      }

      final defaults = sceneFor(gaugeOption(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final defaultMajor = elementsIn<PathElement>(seriesRoot(defaults))
          .firstWhere((path) => path.fill == null && path.strokeWidth == 3);
      final defaultMinor = elementsIn<PathElement>(seriesRoot(defaults))
          .firstWhere((path) => path.fill == null && path.strokeWidth == 1);
      // Outer edge = r - axisLineWidth - distance (default 10).
      expect(
        tickOuterRadius(defaultMajor),
        closeTo(radius - 10 - 10, 0.01),
      );
      expect(
        tickOuterRadius(defaultMinor),
        closeTo(radius - 10 - 10, 0.01),
      );

      final custom = sceneFor(gaugeOption(<String, dynamic>{
        'splitLine': <String, dynamic>{'distance': 20},
        'axisTick': <String, dynamic>{'distance': 5},
        'axisLabel': <String, dynamic>{'distance': 25},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final root = seriesRoot(custom)!;
      final major = elementsIn<PathElement>(root)
          .firstWhere((path) => path.fill == null && path.strokeWidth == 3);
      final minor = elementsIn<PathElement>(root)
          .firstWhere((path) => path.fill == null && path.strokeWidth == 1);
      expect(tickOuterRadius(major), closeTo(radius - 10 - 20, 0.01));
      expect(tickOuterRadius(minor), closeTo(radius - 10 - 5, 0.01));
      // Label radius = r - splitLine.length - (label.distance + splitLine.distance).
      // ECharts `_renderTicks` picks align / verticalAlign by tick direction when rotate == 0:
      // verticalAlign: at the 225° start, unitX < -0.4 -> left-aligned (text extends rightward from the anchor)
      // and unitY within ±0.8 -> vertically centered. So the anchor is "left edge + vertical center".
      final label = elementsIn<TextElement>(root)
          .firstWhere((element) => element.spec.text == '0');
      final labelAnchor = Offset(
        label.boundingRect.left,
        label.boundingRect.center.dy,
      );
      expect(
        (labelAnchor - const Offset(200, 150)).distance,
        closeTo(radius - 10 - (25 + 20), 0.5),
      );
    });

    test('axisLabel.formatter supports the {value} string template', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'splitNumber': 4,
        'axisLabel': <String, dynamic>{'formatter': '{value}%'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final labels = elementsIn<TextElement>(seriesRoot(scene))
          .map((element) => element.spec.text)
          .toList();
      expect(labels, containsAll(<String>['0%', '25%', '50%', '75%', '100%']));
    });

    test('title default color is tokens.color.secondary', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'name': 'CPU',
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final title = elementsIn<TextElement>(seriesRoot(scene))
          .firstWhere((element) => element.spec.text == 'CPU');
      expect(title.spec.style.color, ThemeModel.light.axisLabelColor);
      final detail = elementsIn<TextElement>(seriesRoot(scene)).firstWhere(
        (element) =>
            element.spec.text == '50' && element.spec.style.fontSize == 30,
      );
      expect(detail.spec.style.color, ThemeModel.light.textStyle.color);
    });

    test('dark theme uses ECharts dark neutral05 for the axis band', () {
      final scene = sceneFor(
        gaugeOption(<String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        }),
        theme: ThemeModel.dark,
      );
      final band = elementsIn<PathElement>(seriesRoot(scene))
          .firstWhere((path) => path.fill != null);
      // ECharts `theme/dark.ts` overrides the gauge axisLine to dark neutral05;
      // That token measures as rgba(4,8,16,1), matching the dark canvas background.
      expect(band.fill!.color, const Color(0xFF040810));
      expect(band.fill!.color, ThemeModel.dark.backgroundColor);
    });

    test('clockwise:false keeps the band under the ticks and pointer', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'clockwise': false,
        'splitNumber': 5,
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 0},
        ],
      }));
      final root = seriesRoot(scene);
      final paths = elementsIn<PathElement>(root);
      final band = paths.firstWhere((path) => path.fill != null).path;
      final ticks = paths.where((path) => path.stroke != null).toList();

      // Every major tick's direction must land inside the arc band: band and ticks share the same normalized
      // start/end angles, so `clockwise: false` no longer means "band one way, ticks the other".
      expect(ticks, hasLength(26));
      const center = Offset(200, 150);
      // Band mid-radius = outer diameter 112.5 - line width 10 / 2; ticks are drawn inside the band, so use
      // a probe point of "tick direction + band mid-radius" to judge whether angles overlap.
      const bandMidRadius = 112.5 - 5;
      for (var i = 1; i < ticks.length - 1; i++) {
        final metric = ticks[i].path.computeMetrics().first;
        final endpoint = metric.getTangentForOffset(0)!.position;
        final direction = endpoint - center;
        final probe = center + direction * (bandMidRadius / direction.distance);
        expect(
          band.contains(probe),
          isTrue,
          reason: 'probe $probe along tick $i should land inside the arc band',
        );
      }

      // Pointer and ticks share direction: value 0 lands on the swapped start -45° (bottom right).
      expect(
        GaugeSeriesRenderer.angleForValue(value: 0, clockwise: false),
        closeTo(-45, 1e-9),
      );
      expect(
        GaugeSeriesRenderer.angleForValue(value: 100, clockwise: false),
        closeTo(225, 1e-9),
      );
    });

    test('colorBy series reuses one palette color for every pointer', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'colorBy': 'series',
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 15},
          <String, dynamic>{'value': 65},
        ],
      }));
      final fills = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .toList();
      // Arc band + two pointers; both pointers take the same seriesIndex color.
      expect(fills, hasLength(3));
      expect(fills[1].fill!.color, fills[2].fill!.color);
      expect(fills[1].fill!.color, ThemeModel.light.colorPalette.first);
    });

    test('GAUGE-01 progress fills 225° → 90° with the palette color', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50, 'name': 'SCORE'},
        ],
      }));
      final progress = progressFill(scene);
      // With no progress color configured, the data visual color is used (first palette color).
      expect(progress.fill!.color, const Color(0xFF5070DD));
      // ECharts `GaugeView._renderPointer` calls `setCommonECData` for progress:
      // it carries the data item id, is hittable, and tooltip / emphasis belong to the same data item.
      expect(progress.hitTestEnabled, isTrue);
      expect(progress.id, 'series:0:item:0');
      final hit = scene.hitTest(polar(107.5, 135));
      expect(hit, isNotNull);
      expect(nearestInteractionId(hit), 'series:0:item:0');
      // Default progress.width 10: mid-radius 112.5 - 5 = 107.5.
      // 135° is inside the 225° -> 90° sweep; 45° has passed the end angle.
      expect(progress.path.contains(polar(107.5, 135)), isTrue);
      expect(progress.path.contains(polar(107.5, 45)), isFalse);
    });

    test('progress hit resolves to the item tooltip SeriesPoint', () {
      final builder = builderFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50, 'name': 'SCORE'},
        ],
      }));
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      // Same path as the widget layer: hit element -> nearest item id -> SeriesPoint.
      final id = nearestInteractionId(scene.hitTest(polar(107.5, 135)));
      final item = parseSeriesItem(id);
      expect(item, isNotNull);
      final point =
          builder.interaction!.itemAt(item!.seriesIndex, item.dataIndex);
      expect(point, isNotNull);
      expect(point!.value, 50);
      expect(point.dataName, 'SCORE');
    });

    test('EX-gauge-progress value 70 draws to 36° with width 18', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true, 'width': 18},
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{'width': 18},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 70},
        ],
      }));
      final progress = progressFill(scene);
      // 70% -> 225 + 0.7 * (-270) = 36°; mid-radius 112.5 - 9 = 103.5.
      expect(progress.path.contains(polar(103.5, 45)), isTrue);
      expect(progress.path.contains(polar(103.5, 30)), isFalse);
    });

    test('progress.width is independent from axisLine width', () {
      // axisLine 4 / progress 20: radius 100 lands inside progress; if the axisLine width were used by mistake,
      // progress would only span 108.5..112.5 and 100 would fall outside the ring.
      final wide = progressFill(sceneFor(gaugeOption(<String, dynamic>{
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{'width': 4},
        },
        'progress': <String, dynamic>{'show': true, 'width': 20},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      })));
      expect(wide.path.contains(polar(100, 135)), isTrue);

      // axisLine 30 / progress 5: radius 100 is inside the axisLine track but outside progress.
      final narrow = progressFill(sceneFor(gaugeOption(<String, dynamic>{
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{'width': 30},
        },
        'progress': <String, dynamic>{'show': true, 'width': 5},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      })));
      expect(narrow.path.contains(polar(100, 135)), isFalse);
      expect(narrow.path.contains(polar(110, 135)), isTrue);
    });

    test('progress color: item > series progress > series color > auto', () {
      Color progressColor(Map<String, dynamic> series) =>
          progressFill(sceneFor(gaugeOption(series))).fill!.color;

      // Item-level progress.itemStyle.color beats the series progress color.
      expect(
        progressColor(<String, dynamic>{
          'color': '#0000ff',
          'progress': <String, dynamic>{
            'show': true,
            'itemStyle': <String, dynamic>{'color': '#00ff00'},
          },
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'value': 50,
              'progress': <String, dynamic>{
                'itemStyle': <String, dynamic>{'color': '#ff0000'},
              },
            },
          ],
        }),
        const Color(0xFFFF0000),
      );
      // Series progress.itemStyle.color beats the series color.
      expect(
        progressColor(<String, dynamic>{
          'color': '#0000ff',
          'progress': <String, dynamic>{
            'show': true,
            'itemStyle': <String, dynamic>{'color': '#00ff00'},
          },
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        }),
        const Color(0xFF00FF00),
      );
      // With no progress color, fall back to the series color (_colorFor).
      expect(
        progressColor(<String, dynamic>{
          'color': '#0000ff',
          'progress': <String, dynamic>{'show': true},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        }),
        const Color(0xFF0000FF),
      );
      // color: 'auto' takes the axisLine color band.
      expect(
        progressColor(<String, dynamic>{
          'axisLine': <String, dynamic>{
            'lineStyle': <String, dynamic>{
              'color': <List<Object>>[
                <Object>[1, '#123456'],
              ],
            },
          },
          'progress': <String, dynamic>{
            'show': true,
            'itemStyle': <String, dynamic>{'color': 'auto'},
          },
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        }),
        const Color(0xFF123456),
      );
    });

    test('progress missing or show:false adds no fill elements', () {
      int fills(Map<String, dynamic> series) =>
          elementsIn<PathElement>(seriesRoot(sceneFor(gaugeOption(series))))
              .where((path) => path.fill != null)
              .length;

      final Map<String, dynamic> base = <String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      };
      // Arc band + pointer.
      expect(fills(base), 2);
      expect(
        fills(<String, dynamic>{
          ...base,
          'progress': <String, dynamic>{'show': false},
        }),
        2,
      );
      // An explicit show:true adds the progress arc.
      expect(
        fills(<String, dynamic>{
          ...base,
          'progress': <String, dynamic>{'show': true},
        }),
        3,
      );
    });

    test('progress.overlap:false assigns one concentric ring per item', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true, 'overlap': false},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 25},
          <String, dynamic>{'value': 75},
        ],
      }));
      final fills = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.id != null)
          .toList();
      expect(fills, hasLength(2));
      // axisLine.width 10 / 2 items -> 5px per ring: item 0 is 107.5..112.5,
      // item 1 is 102.5..107.5.
      expect(
        fills.any((path) => path.path.contains(polar(110, 180))),
        isTrue,
      );
      expect(
        fills.any((path) => path.path.contains(polar(105, 180))),
        isTrue,
      );
      expect(
        fills.every((path) => path.path.contains(polar(110, 180))),
        isFalse,
      );
    });

    test('progress.clip:false lets the arc pass the configured end angle', () {
      Map<String, dynamic> series(bool clip) => <String, dynamic>{
            'progress': <String, dynamic>{'show': true, 'clip': clip},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 150},
            ],
          };
      final clipped = progressFill(sceneFor(gaugeOption(series(true))));
      final unclipped = progressFill(sceneFor(gaugeOption(series(false))));
      // Default end angle -45°: with clip:true, -60° is already outside the arc; with clip:false it passes the whole ring.
      expect(clipped.path.contains(polar(107.5, -60)), isFalse);
      expect(unclipped.path.contains(polar(107.5, -60)), isTrue);
    });

    test('multi-pointer progress draws low values last (ECharts z2)', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 25},
          <String, dynamic>{'value': 75},
        ],
      }));
      final progress = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.id != null)
          .toList();
      // z2 = linearMap(value, [0, 100], [100, 0]): 75 -> z2 25 is drawn first,
      // 25 -> z2 75 is drawn later (on top).
      expect(progress, hasLength(2));
      expect(progress[0].id, 'series:0:item:1');
      expect(progress[1].id, 'series:0:item:0');
    });

    test('labels every major tick and the detail value', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'splitNumber': 5,
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final texts = elementsIn<TextElement>(seriesRoot(scene))
          .map((element) => element.spec.text)
          .toList();
      // Tick values 0 / 20 / 40 / 60 / 80 / 100 + value 50.
      expect(
        texts,
        containsAll(<String>['0', '20', '40', '60', '80', '100', '50']),
      );
      // 50 is the detail, with a larger font size than the tick labels.
      final detail = elementsIn<TextElement>(seriesRoot(scene))
          .firstWhere((element) => element.spec.text == '50');
      final tick = elementsIn<TextElement>(seriesRoot(scene))
          .firstWhere((element) => element.spec.text == '0');
      expect(
          detail.spec.style.fontSize, greaterThan(tick.spec.style.fontSize!));
      // detail defaults to the theme text color (tokens.color.primary), not palette blue.
      expect(detail.spec.style.color, const Color(0xFF3C3C41));
    });

    test('detail.color inherit follows the pointer / axisLine auto color', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'color': <Object?>[
              <Object?>[0.5, '#00ff00'],
              <Object?>[1, '#ff0000'],
            ],
          },
        },
        'pointer': <String, dynamic>{
          'itemStyle': <String, dynamic>{'color': 'auto'},
        },
        'detail': <String, dynamic>{'color': 'inherit'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 25},
        ],
      }));
      final detail = elementsIn<TextElement>(seriesRoot(scene))
          .firstWhere((element) => element.spec.text == '25');
      // 25% lands on the first axisLine segment (green); detail inherits the pointer's color.
      expect(detail.spec.style.color, const Color(0xFF00FF00));
    });

    test('without data still draws the band and ticks but no pointer', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{}));
      final root = seriesRoot(scene);
      final paths = elementsIn<PathElement>(root);
      expect(paths.where((path) => path.fill != null), hasLength(1));
      // Default splitNumber 10: 11 major ticks + 10 segments x 4 minor ticks = 51.
      expect(paths.where((path) => path.stroke != null), hasLength(51));
      // The default splitNumber 10 tick values include 50; with no data item there is no 30px detail.
      final details = elementsIn<TextElement>(root)
          .where((element) => element.spec.style.fontSize == 30)
          .toList();
      expect(details, isEmpty);
    });

    test('custom min/max and radius drive the multiplier', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'min': 0,
        'max': 200,
        'radius': '50%',
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 100},
        ],
      }));
      final fills = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .toList();
      // Radius 150 * 50% = 75, inner radius 65: radius 70 lands on the band.
      final band = fills.first.path;
      expect(band.contains(const Offset(200, 80)), isTrue);
      expect(band.contains(const Offset(200, 70)), isFalse);
      // 100/200 still land straight above.
      final needle = fills.last.path.getBounds();
      expect(needle.center.dx, closeTo(200, 1e-6));
      expect(needle.top, closeTo(150 - 75 * 0.6, 0.5));
    });

    test('renders one pointer, detail and title per data item', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{
            'value': 15,
            'name': 'CPU',
            'detail': <String, dynamic>{
              'offsetCenter': <Object>['-40%', '40%'],
            },
          },
          <String, dynamic>{
            'value': 65,
            'name': 'MEM',
            'detail': <String, dynamic>{
              'offsetCenter': <Object>['40%', '40%'],
            },
          },
        ],
      }));
      final root = seriesRoot(scene);
      final fills = elementsIn<PathElement>(root)
          .where((path) => path.fill != null)
          .toList();
      // Arc band + two pointers.
      expect(fills, hasLength(3));
      // 15% on the left, 65% on the right, with the two pointers in different palette colors.
      expect(fills[1].path.getBounds().center.dx, lessThan(190));
      expect(fills[2].path.getBounds().center.dx, greaterThan(210));
      expect(fills[1].fill!.color, isNot(fills[2].fill!.color));

      final texts = elementsIn<TextElement>(root);
      final labels = texts.map((element) => element.spec.text).toList();
      expect(labels, containsAll(<String>['CPU', 'MEM', '15', '65']));

      // Item-level `detail.offsetCenter` applies: the two values are offset ±45px left/right.
      final detail15 = texts.firstWhere((element) => element.spec.text == '15');
      final detail65 = texts.firstWhere((element) => element.spec.text == '65');
      expect(detail15.boundingRect.center.dx, closeTo(200 - 45, 0.5));
      expect(detail65.boundingRect.center.dx, closeTo(200 + 45, 0.5));
    });

    test('title prefers the item name and falls back to the series name', () {
      final fromItem = elementsIn<TextElement>(seriesRoot(sceneFor(
        gaugeOption(<String, dynamic>{
          'name': 'series',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50, 'name': 'CPU'},
          ],
        }),
      ))).map((element) => element.spec.text).toList();
      expect(fromItem, contains('CPU'));
      expect(fromItem, isNot(contains('series')));

      final fromSeries = elementsIn<TextElement>(seriesRoot(sceneFor(
        gaugeOption(<String, dynamic>{
          'name': 'series',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        }),
      ))).map((element) => element.spec.text).toList();
      expect(fromSeries, contains('series'));
    });

    test('title defaults below the center (+0.2r)', () {
      final title = elementsIn<TextElement>(seriesRoot(sceneFor(
        gaugeOption(<String, dynamic>{
          'name': 'CPU',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        }),
      ))).firstWhere((element) => element.spec.text == 'CPU');
      // Default radius 112.5 -> +0.2r = +22.5, landing below the center (200, 150).
      expect(title.boundingRect.center.dx, closeTo(200, 0.5));
      expect(title.boundingRect.center.dy, closeTo(150 + 22.5, 0.5));
    });
  });

  group('funnel', () {
    Map<String, dynamic> threeLayers() => funnelOption(<String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 100, 'name': 'A'},
            <String, dynamic>{'value': 80, 'name': 'B'},
            <String, dynamic>{'value': 60, 'name': 'C'},
          ],
        });

    test('3 layers narrow from 240 → 192 → 144 px', () {
      final scene = sceneFor(threeLayers());
      final layers = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .toList();
      expect(layers, hasLength(3));

      final widths =
          layers.map((layer) => layer.path.getBounds().width).toList();
      expect(widths[0], closeTo(240, 1e-3));
      expect(widths[1], closeTo(192, 1e-3));
      expect(widths[2], closeTo(144, 1e-3));
      expect(widths[0], greaterThan(widths[1]));
      expect(widths[1], greaterThan(widths[2]));

      // Layer heights split 175 / 3 evenly, stacked top to bottom.
      final bounds = layers.map((layer) => layer.path.getBounds()).toList();
      expect(bounds[0].height, closeTo(175 / 3, 0.01));
      expect(bounds[1].top, closeTo(bounds[0].bottom, 0.01));
      expect(bounds[2].top, closeTo(bounds[1].bottom, 0.01));
    });

    test('labels each layer with its name (ECharts default)', () {
      final scene = sceneFor(threeLayers());
      final texts = elementsIn<TextElement>(seriesRoot(scene))
          .map((element) => element.spec.text)
          .toList();
      expect(texts, containsAll(<String>['A', 'B', 'C']));
    });

    Map<String, dynamic> funnelFiveLayers({String position = 'inside'}) =>
        funnelOption(<String, dynamic>{
          'label': <String, dynamic>{'position': position},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 60, 'name': 'Visit'},
            <String, dynamic>{'value': 40, 'name': 'Inquiry'},
            <String, dynamic>{'value': 20, 'name': 'Order'},
            <String, dynamic>{'value': 80, 'name': 'Click'},
            <String, dynamic>{'value': 100, 'name': 'Show'},
          ],
        });

    Map<String, Color?> labelColors(ChartScene scene) => <String, Color?>{
          for (final element in elementsIn<TextElement>(seriesRoot(scene)))
            element.spec.text: element.spec.style.color,
        };

    test('inside labels choose contrast colors from the layer fill', () {
      final colors = labelColors(sceneFor(funnelFiveLayers()));
      // Palette luminance: Visit #5070DD / Order #505372 -> near-white #EEE;
      // Inquiry / Click / Show -> dark #333 (Show luminance ≈0.5005, still in the >0.5 bucket).
      expect(colors['Visit'], const Color(0xFFEEEEEE));
      expect(colors['Order'], const Color(0xFFEEEEEE));
      expect(colors['Inquiry'], const Color(0xFF333333));
      expect(colors['Click'], const Color(0xFF333333));
      expect(colors['Show'], const Color(0xFF333333));
    });

    test('inner belongs to the inside set and gets contrast colors', () {
      final colors = labelColors(
        sceneFor(funnelFiveLayers(position: 'inner')),
      );
      expect(colors['Visit'], const Color(0xFFEEEEEE));
      expect(colors['Show'], const Color(0xFF333333));
    });

    test('explicit label.color wins over the inside contrast color', () {
      final scene = sceneFor(funnelOption(<String, dynamic>{
        'label': <String, dynamic>{
          'position': 'inside',
          'color': '#123456',
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 100, 'name': 'A'},
          <String, dynamic>{'value': 60, 'name': 'B'},
        ],
      }));
      expect(
        labelColors(scene).values.toSet(),
        <Color>{const Color(0xFF123456)},
      );
    });

    test('dark theme keeps the global funnel label color', () {
      final colors = labelColors(
        sceneFor(funnelFiveLayers(), theme: ThemeModel.dark),
      );
      // The dark theme matches ECharts: inside labels use the global #CBCBCE, with no contrast-color derivation.
      expect(colors.values.toSet(), <Color>{const Color(0xFFCBCBCE)});
    });

    for (final position in <String>['insideLeft', 'insideRight']) {
      test('$position labels stay inside without a guide line', () {
        final scene = sceneFor(funnelFiveLayers(position: position));
        final root = seriesRoot(scene);
        final paths = elementsIn<PathElement>(root);
        expect(paths.where((path) => path.fill != null), hasLength(5));
        // A guide line is a PathElement with stroke only and no fill.
        expect(paths.where((path) => path.fill == null), isEmpty);
        expect(elementsIn<TextElement>(root), hasLength(5));
      });
    }

    test('gap shrinks layer heights without changing layer count', () {
      final scene = sceneFor(funnelOption(<String, dynamic>{
        'gap': 10,
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 100, 'name': 'A'},
          <String, dynamic>{'value': 80, 'name': 'B'},
          <String, dynamic>{'value': 60, 'name': 'C'},
        ],
      }));
      final layers = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .toList();
      expect(layers, hasLength(3));
      expect(
        layers.first.path.getBounds().height,
        closeTo((175 - 20) / 3, 0.01),
      );
    });

    test('sort: ascending reverses the width order', () {
      final scene = sceneFor(funnelOption(<String, dynamic>{
        'sort': 'ascending',
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 100, 'name': 'A'},
          <String, dynamic>{'value': 80, 'name': 'B'},
          <String, dynamic>{'value': 60, 'name': 'C'},
        ],
      }));
      final widths = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null)
          .map((path) => path.path.getBounds().width)
          .toList();
      expect(widths, hasLength(3));
      // ECharts ascending funnels take interface widths from adjacent values: top layer top width 0, bottom width 144 -> bounding box 144;
      // middle layer 144..192 -> 192; bottom layer 192..240 -> 240.
      expect(widths[0], closeTo(144, 1e-3));
      expect(widths[1], closeTo(192, 1e-3));
      expect(widths[2], closeTo(240, 1e-3));
      expect(widths[0], lessThan(widths[1]));
    });

    test('sort: none keeps the input order verbatim', () {
      final scene = sceneFor(funnelOption(<String, dynamic>{
        'sort': 'none',
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 60, 'name': 'C'},
          <String, dynamic>{'value': 100, 'name': 'A'},
          <String, dynamic>{'value': 80, 'name': 'B'},
        ],
      }));
      final texts = elementsIn<TextElement>(seriesRoot(scene))
          .map((element) => element.spec.text)
          .toList();
      // No sorting: label order matches the input (the default descending would order A/B/C).
      expect(texts, <String>['C', 'A', 'B']);
    });

    test('a single value renders one full-width layer without crashing', () {
      final scene = sceneFor(funnelOption(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 42, 'name': 'only'},
        ],
      }));
      final root = seriesRoot(scene);
      final layers = elementsIn<PathElement>(root)
          .where((path) => path.fill != null)
          .toList();
      expect(layers, hasLength(1));
      expect(layers.single.path.getBounds().width, closeTo(240, 1e-3));
      expect(
        elementsIn<TextElement>(root).map((e) => e.spec.text),
        contains('only'),
      );
    });

    test('empty data produces no images', () {
      final scene = sceneFor(funnelOption(<String, dynamic>{
        'data': <Object>[],
      }));
      expect(elementsIn<PathElement>(seriesRoot(scene)), isEmpty);
    });
  });
}
