import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/polar_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_id.dart';
import 'package:echarts_flutter/src/interaction/interaction_overlay.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/interaction/interaction_model.dart'
    show SeriesPoint;
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP6-B3 polar coordinates: parsing, mapping, line / bar / scatter integration, tooltip, hidden series.
///
/// **Invariants**
/// - The `polar` component defaults to `center: ['50%','50%']`, `radius: '80%'`;
/// - `angleAxis` defaults to `startAngle: 90`, `clockwise: true`, so
///   `inverse = inverse !== clockwise` is `true`, and growing angle data values look clockwise;
/// - Polar series must explicitly declare `coordinateSystem: 'polar'` and never fall back to cartesian;
/// - Multiple polars / non-0 axis indices / polar + dataZoom fail explicitly;
/// - line / scatter data is `[radius, angle]`; a bar's base axis is decided by the category axis.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    ChartInteractionState interaction = const ChartInteractionState(),
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      interaction: interaction,
    );
  }

  Map<String, dynamic> linePolarOption() => <String, dynamic>{
        'polar': <String, dynamic>{
          'center': <String>['50%', '50%'],
          'radius': '50%',
        },
        'angleAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 360,
          'startAngle': 0,
          'clockwise': true,
        },
        'radiusAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 100,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'name': 'L',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[50, 0],
              <num>[100, 90],
            ],
          },
        ],
      };

  Map<String, dynamic> radialBarOption() => <String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd'],
        },
        'radiusAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 4},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'coordinateSystem': 'polar',
            'data': <num>[1, 2, 3, 4],
          },
        ],
      };

  Map<String, dynamic> tangentialBarOption() => <String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 4},
        'radiusAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'coordinateSystem': 'polar',
            'data': <num>[1, 2, 3, 4],
          },
        ],
      };

  Map<String, dynamic> scatterPolarOption() => <String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['h0', 'h1', 'h2', 'h3'],
        },
        'radiusAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['d0', 'd1'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'scatter',
            'name': 'S',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[0, 0],
              <num>[1, 1],
            ],
          },
        ],
      };

  List<PathElement> pathsIn(Element? root) {
    if (root == null) return const <PathElement>[];
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  List<String> textsIn(Element? root) {
    if (root == null) return const <String>[];
    final texts = <String>[];
    if (root is TextElement) texts.add(root.spec.text);
    for (final child in root.children) {
      texts.addAll(textsIn(child));
    }
    return texts;
  }

  group('parser', () {
    test('polar defaults and axis defaults', () {
      final model = ChartModel.parse(<String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b'],
        },
        'radiusAxis': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'coordinateSystem': 'polar',
            'data': <num>[1, 2],
          },
        ],
      });

      expect(model.polars, hasLength(1));
      expect(model.polars.first.centerX, const PolarLength.percent(50));
      expect(model.polars.first.centerY, const PolarLength.percent(50));
      expect(model.polars.first.radius, const PolarLength.percent(80));
      expect(model.polars.first.innerRadius, const PolarLength.pixels(0));

      expect(model.angleAxes.single.type, AxisType.category);
      expect(model.angleAxes.single.startAngle, 90);
      expect(model.angleAxes.single.clockwise, isTrue);
      expect(model.radiusAxes.single.type, AxisType.value);
      expect(model.series.single.isPolar, isTrue);
      expect(model.series.single.isCartesian, isFalse);
    });

    test('explicit center / radius / startAngle / endAngle are parsed', () {
      final model = ChartModel.parse(<String, dynamic>{
        'polar': <String, dynamic>{
          'center': <Object>['54%', 120],
          'radius': <String>['10%', '70%'],
        },
        'angleAxis': <String, dynamic>{
          'type': 'value',
          'startAngle': 20,
          'endAngle': -160,
          'clockwise': false,
        },
        'radiusAxis': <String, dynamic>{'inverse': true},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'polarIndex': 0,
            'angleAxisIndex': 0,
            'radiusAxisIndex': 0,
            'data': <List<num>>[
              <num>[1, 2],
            ],
          },
        ],
      });
      expect(model.polars.single.centerX, const PolarLength.percent(54));
      expect(model.polars.single.centerY, const PolarLength.pixels(120));
      expect(model.polars.single.innerRadius, const PolarLength.percent(10));
      expect(model.polars.single.radius, const PolarLength.percent(70));
      expect(model.angleAxes.single.startAngle, 20);
      expect(model.angleAxes.single.endAngle, -160);
      expect(model.angleAxes.single.clockwise, isFalse);
      expect(model.radiusAxes.single.inverse, isTrue);
      expect(model.series.single.angleAxisIndex, 0);
      expect(model.series.single.radiusAxisIndex, 0);
    });

    test('polar series without polar component fails explicitly', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'angleAxis': <String, dynamic>{},
          'radiusAxis': <String, dynamic>{},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'coordinateSystem': 'polar',
              'data': <List<num>>[
                <num>[1, 2],
              ],
            },
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('unsupported coordinateSystem and non-polar series fail', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'coordinateSystem': 'geo',
              'data': <num>[1],
            },
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'polar': <String, dynamic>{},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'heatmap',
              'coordinateSystem': 'polar',
              'data': <List<num>>[
                <num>[1, 2, 3],
              ],
            },
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('builder scope', () {
    test('rejects multiple polars, non-zero indices and polar dataZoom', () {
      Map<String, dynamic> base(Map<String, dynamic> overrides) =>
          <String, dynamic>{
            'polar': <String, dynamic>{},
            'angleAxis': <String, dynamic>{'type': 'value'},
            'radiusAxis': <String, dynamic>{'type': 'value'},
            'series': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'line',
                'coordinateSystem': 'polar',
                'data': <List<num>>[
                  <num>[1, 2],
                ],
              },
            ],
            ...overrides,
          };

      final scene = ChartScene();
      void build(Map<String, dynamic> option) {
        builderFor(option).buildInto(scene, const Size(400, 300));
      }

      expect(
        () => build(base(<String, dynamic>{
          'polar': <Map<String, dynamic>>[
            <String, dynamic>{},
            <String, dynamic>{},
          ],
        })),
        throwsA(isA<UnsupportedError>()),
      );
      expect(
        () => build(base(<String, dynamic>{
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'line',
              'coordinateSystem': 'polar',
              'polarIndex': 1,
              'data': <List<num>>[
                <num>[1, 2],
              ],
            },
          ],
        })),
        throwsA(isA<UnsupportedError>()),
      );
      expect(
        () => build(base(<String, dynamic>{
          'dataZoom': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'inside'},
          ],
        })),
        throwsA(isA<UnsupportedError>()),
      );
      scene.dispose();
    });

    test('two-value polar stacking fails explicitly', () {
      final builder = builderFor(<String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{'type': 'value'},
        'radiusAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'stack': 'a',
            'data': <List<num>>[
              <num>[1, 2],
            ],
          },
        ],
      });
      final scene = ChartScene();
      expect(
        () => builder.buildInto(scene, const Size(400, 300)),
        throwsA(isA<UnsupportedError>()),
      );
      scene.dispose();
    });

    test('bar with two value axes fails explicitly', () {
      final builder = builderFor(<String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 4},
        'radiusAxis': <String, dynamic>{'type': 'value', 'min': 0, 'max': 4},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'coordinateSystem': 'polar',
            'data': <num>[1, 2],
          },
        ],
      });
      final scene = ChartScene();
      expect(
        () => builder.buildInto(scene, const Size(400, 300)),
        throwsA(isA<UnsupportedError>()),
      );
      scene.dispose();
    });
  });

  group('line on polar', () {
    test('maps [radius, angle] to pixels and registers points', () {
      // center (200,150), radius 0.5 * min(400,300)/2 = 75.
      final builder = builderFor(linePolarOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      expect(polar.center, const Offset(200, 150));
      expect(polar.radius, 75);
      expect(polar.startAngle, 0);
      expect(polar.endAngle, -360);

      final points = builder.interaction!.points;
      expect(points, hasLength(2));
      expect(points[0].pixel.dx, moreOrLessEquals(237.5));
      expect(points[0].pixel.dy, moreOrLessEquals(150));
      // clockwise: true -> angle value 90 lands straight below.
      expect(points[1].pixel.dx, moreOrLessEquals(200));
      expect(points[1].pixel.dy, moreOrLessEquals(225));
      expect(builder.polarFor(0), same(polar));
      scene.dispose();
    });
  });

  group('bar on polar', () {
    test('radial bars use angle category band and radius value', () {
      final builder = builderFor(radialBarOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      expect(polar.angleBandWidth, moreOrLessEquals(90));
      expect(polar.radiusBandWidth, isNull);

      final paths = pathsIn(scene.layerRoot(ChartLayer.series));
      expect(paths, isNotEmpty);
      // First bar: value 1 -> r = 30, angle center 45°.
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(point.pixel.dx,
          moreOrLessEquals(200 + 30 * 0.7071067811865476, epsilon: 1e-6));
      expect(point.pixel.dy,
          moreOrLessEquals(150 - 30 * 0.7071067811865476, epsilon: 1e-6));
      scene.dispose();
    });

    test('stacked radial bars start from the previous cumulative value', () {
      final option = radialBarOption();
      (option['series'] as List).add(<String, dynamic>{
        'type': 'bar',
        'name': 'B',
        'coordinateSystem': 'polar',
        'stack': 'a',
        'data': <num>[1, 1, 1, 1],
      });
      (option['series'] as List).first['stack'] = 'a';
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      // Second series dataIndex 0: base 1 + value 1 = 2 -> r = 60.
      final point = builder.interaction!.itemAt(1, 0)!;
      expect(point.pixel.dx,
          moreOrLessEquals(200 + 60 * 0.7071067811865476, epsilon: 1e-6));
      expect(point.pixel.dy,
          moreOrLessEquals(150 - 60 * 0.7071067811865476, epsilon: 1e-6));
      scene.dispose();
    });

    test('tangential bars use radius category band and angle value', () {
      final builder = builderFor(tangentialBarOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      expect(polar.radiusBandWidth, moreOrLessEquals(30));
      // dataIndex 0: radius band center 15px; default startAngle=90, clockwise=true,
      // an angle value of 1/4 turn -> 0° (straight right).
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(point.pixel.dx, moreOrLessEquals(215));
      expect(point.pixel.dy, moreOrLessEquals(150));
      scene.dispose();
    });

    test('polar bar label auto contrast and middle rotation', () {
      final option = radialBarOption();
      (option['series'] as List).first['label'] = <String, dynamic>{
        'show': true,
        'position': 'middle',
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      List<TextElement> texts(Element? root) {
        final result = <TextElement>[];
        if (root is TextElement) result.add(root);
        for (final child in root?.children ?? const <Element>[]) {
          result.addAll(texts(child));
        }
        return result;
      }

      final labels = texts(scene.layerRoot(ChartLayer.series));
      expect(labels, isNotEmpty);
      // Palette blue #5070DD (lum 0.45) -> zrender's LIGHTER_LABEL_COLOR.
      expect(labels.first.spec.style.color, const Color(0xFFEEEEEE));
      // position:middle centers on the sector mid-angle / mid-radius; the rotation axis is still the text center.
      final polar = builder.polar!;
      final anchor = polar.toPixel(0, 0.5);
      expect(labels.first.boundingRect.center.dx,
          moreOrLessEquals(anchor.dx, epsilon: 0.01));
      expect(labels.first.boundingRect.center.dy,
          moreOrLessEquals(anchor.dy, epsilon: 0.01));
      // The 1st sector (a) has a mathematical mid-angle of 45°. ECharts sectorLabel:
      // rotation = 1.5π + 45° = 315° (counterclockwise is positive); Flutter `rotateZ`
      // takes negative angles in y-down coordinates, so it is implemented as rotateZ(-315°) ≡ rotateZ(+45°).
      // Matrix storage is column-major: m00 / m01 / m10 / m11 = √½ / √½ / -√½ / √½.
      final m = labels.first.transform.storage;
      expect(m[0], closeTo(math.sqrt1_2, 1e-12));
      expect(m[1], closeTo(math.sqrt1_2, 1e-12));
      expect(m[4], closeTo(-math.sqrt1_2, 1e-12));
      expect(m[5], closeTo(math.sqrt1_2, 1e-12));
      // Solve back from the matrix for the rotateZ Flutter actually applies: +45°.
      final appliedRadians = math.atan2(m[1], m[0]);
      expect(appliedRadians, closeTo(math.pi / 4, 1e-12));
      // Convert back to ECharts convention: -45° ≡ 315° (counterclockwise is positive).
      final echartsRotation = ((-appliedRadians * 180 / math.pi) + 360) % 360;
      expect(echartsRotation, closeTo(315, 1e-9));
      scene.dispose();
    });
  });

  group('scatter on polar', () {
    test('two category axes map component 0 to radius and 1 to angle', () {
      final builder = builderFor(scatterPolarOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      final points = builder.interaction!.points;
      expect(points, hasLength(2));
      final p0 = points[0].pixel;
      final p1 = points[1].pixel;
      // radius axis has 2 categories: 30 / 90px; angle axis has 4 categories: 45 / -45°.
      expect(p0.dx,
          moreOrLessEquals(200 + 30 * 0.7071067811865476, epsilon: 1e-6));
      expect(p0.dy,
          moreOrLessEquals(150 - 30 * 0.7071067811865476, epsilon: 1e-6));
      expect(p1.dx,
          moreOrLessEquals(200 + 90 * 0.7071067811865476, epsilon: 1e-6));
      expect(p1.dy,
          moreOrLessEquals(150 + 90 * 0.7071067811865476, epsilon: 1e-6));
      expect(polar.contains(p0), isTrue);
      scene.dispose();
    });
  });

  group('hidden series', () {
    test('hidden polar series leaves the axis extents and points', () {
      final option = linePolarOption();
      (option['series'] as List).add(<String, dynamic>{
        'type': 'line',
        'name': 'B',
        'coordinateSystem': 'polar',
        'data': <List<num>>[
          <num>[10, 0],
          <num>[20, 180],
        ],
      });
      final builder = builderFor(
        option,
        interaction: const ChartInteractionState(hiddenSeries: <int>{1}),
      );
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      // Only radius 0..100 and angle 0..360 remain.
      expect(polar.radiusScale.max, 100);
      expect(polar.angleScale.max, 360);
      expect(builder.interaction!.points, hasLength(2));
      scene.dispose();
    });
  });

  group('clipping', () {
    test('line drops points outside the polar ring', () {
      final option = linePolarOption();
      (option['series'] as List).first['data'] = <List<num>>[
        <num>[50, 0],
        <num>[200, 90],
      ];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      expect(builder.interaction!.points, hasLength(1));
      scene.dispose();
    });

    test('scatter drops symbols outside the polar ring', () {
      final option = scatterPolarOption();
      (option['series'] as List).first['data'] = <List<num>>[
        <num>[0, 0],
        <num>[5, 1],
      ];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      // The radius axis is a category axis; component 0 = 5 is out of range, leaving only the 1st point.
      expect(builder.interaction!.points, hasLength(1));
      scene.dispose();
    });
  });

  group('tooltip', () {
    test('item tooltip uses the polar category label', () {
      final builder = builderFor(tangentialBarOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final point = builder.interaction!.itemAt(0, 0)!;
      final content = buildItemTooltip(
        model: builder.interaction!,
        point: point,
        option: tangentialBarOption(),
      );
      expect(content, isNotNull);
      expect(content!.title, 'A');
      expect(content.rows.single.name, 'a');
      scene.dispose();
    });

    test('axis tooltip gathers one point per polar series', () {
      final builder = builderFor(radialBarOption());
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final point = builder.interaction!.itemAt(0, 1)!;
      final content = buildAxisTooltip(
        builder: builder,
        points: <SeriesPoint>[point],
        title: 'b',
      );
      expect(content, isNotNull);
      expect(content!.title, 'b');
      expect(content.rows.single.name, 'A');
      scene.dispose();
    });

    test('overlay axis trigger on polar shows a tooltip without a pointer', () {
      final option = radialBarOption();
      option['tooltip'] = <String, dynamic>{'trigger': 'axis'};
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      // The 1st category center is 45°, radius value 2.
      overlay.update(
        builder: builder,
        position: builder.polar!.toPixel(0, 2),
        interactionId: null,
      );
      expect(builder.overlay!.children, isNotEmpty);
      scene.dispose();
    });

    test('overlay item id on polar uses the item tooltip path', () {
      final option = radialBarOption();
      option['tooltip'] = <String, dynamic>{};
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      overlay.update(
        builder: builder,
        position: builder.interaction!.itemAt(0, 0)!.pixel,
        interactionId: seriesItemId(0, 0),
      );
      expect(builder.overlay!.children, isNotEmpty);
      scene.dispose();
    });
  });

  group('polar regressions (SP6-B3 review)', () {
    test('angleAxis / radiusAxis value splitNumber defaults follow ECharts',
        () {
      final model = ChartModel.parse(<String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{},
        'radiusAxis': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[1, 0],
            ],
          },
        ],
      });
      expect(model.angleAxes.single.splitNumber, 12);
      expect(model.radiusAxes.single.splitNumber, 5);

      final explicit = ChartModel.parse(<String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{'splitNumber': 24},
        'radiusAxis': <String, dynamic>{'splitNumber': 3},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[1, 0],
            ],
          },
        ],
      });
      expect(explicit.angleAxes.single.splitNumber, 24);
      expect(explicit.radiusAxes.single.splitNumber, 3);

      final omitted = ChartModel.parse(<String, dynamic>{
        'polar': <String, dynamic>{},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[1, 0],
            ],
          },
        ],
      });
      expect(omitted.angleAxes.single.splitNumber, 12);
      expect(omitted.radiusAxes.single.splitNumber, 5);
    });

    test('negative polar.radius is clamped instead of crashing', () {
      final option = <String, dynamic>{
        'polar': <String, dynamic>{'radius': -50},
        'angleAxis': <String, dynamic>{'type': 'value'},
        'radiusAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'coordinateSystem': 'polar',
            'data': <List<num>>[
              <num>[1, 0],
            ],
          },
        ],
      };
      final model = ChartModel.parse(option);
      expect(model.polars.single.radius, const PolarLength.pixels(0));

      final builder = builderFor(option);
      final scene = ChartScene();
      expect(() => builder.buildInto(scene, const Size(400, 300)),
          returnsNormally);
      expect(builder.polar!.radius, 0);
      scene.dispose();
    });

    test('dataset + polar fails explicitly', () {
      expect(
        () => ChartModel.parse(<String, dynamic>{
          'polar': <String, dynamic>{},
          'dataset': <String, dynamic>{
            'source': <List<Object?>>[
              <String>['r', 'a'],
              <num>[1, 0],
            ],
          },
          'angleAxis': <String, dynamic>{'type': 'value'},
          'radiusAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'line', 'coordinateSystem': 'polar'},
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('radial bar with negative value keeps a nonzero sector', () {
      final option = radialBarOption();
      option['radiusAxis'] = <String, dynamic>{
        'type': 'value',
        'min': -10,
        'max': 10,
      };
      (option['series'] as List).first['data'] = <num>[-5, 0, 0, 0];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(
        (point.pixel - polar.center).distance,
        moreOrLessEquals(polar.radiusPixels(-5), epsilon: 1e-6),
      );
      // Sector thickness = |radiusPixels(0) - radiusPixels(-5)|; the old implementation passed
      // inner/outer swapped, producing a zero-thickness arc.
      final mid = polar.toPixel(0, -2.5);
      final sectors = pathsIn(scene.layerRoot(ChartLayer.series))
          .where((path) => path.path.contains(mid));
      expect(sectors, isNotEmpty);
      scene.dispose();
    });

    test('radial bar with radiusAxis.inverse keeps a nonzero sector', () {
      final option = radialBarOption();
      option['radiusAxis'] = <String, dynamic>{
        'type': 'value',
        'min': -10,
        'max': 10,
        'inverse': true,
      };
      (option['series'] as List).first['data'] = <num>[5, 0, 0, 0];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(
        (point.pixel - polar.center).distance,
        moreOrLessEquals(polar.radiusPixels(5), epsilon: 1e-6),
      );
      final mid = polar.toPixel(0, 2.5);
      expect(
        pathsIn(scene.layerRoot(ChartLayer.series))
            .where((path) => path.path.contains(mid)),
        isNotEmpty,
      );
      scene.dispose();
    });

    test('radial bars anchor at the absolute value, not axis min + value', () {
      final option = radialBarOption();
      option['radiusAxis'] = <String, dynamic>{
        'type': 'value',
        'min': 5,
        'max': 20,
      };
      (option['series'] as List).first['data'] = <num>[10, 15, 20, 5];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(
        (point.pixel - polar.center).distance,
        moreOrLessEquals(polar.radiusPixels(10), epsilon: 1e-6),
      );
      scene.dispose();
    });

    test('angle-category list data reads radius from component 0', () {
      final option = <String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['Mon', 'Tue'],
        },
        'radiusAxis': <String, dynamic>{
          'type': 'value',
          'min': 0,
          'max': 10,
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'name': 'A',
            'coordinateSystem': 'polar',
            'data': <List<Object>>[
              <Object>[5, 'Mon'],
              <Object>[2, 'Tue'],
            ],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(point.value, 5);
      expect(
        (point.pixel - polar.center).distance,
        moreOrLessEquals(polar.radiusPixels(5), epsilon: 1e-6),
      );
      // 'Mon' is the 0th angle category: startAngle 90, clockwise.
      expect(point.pixel.dx, moreOrLessEquals(260, epsilon: 1e-6));
      expect(point.pixel.dy, moreOrLessEquals(150, epsilon: 1e-6));

      final content = buildItemTooltip(
        model: builder.interaction!,
        point: point,
        option: option,
      );
      expect(content!.rows.single.name, 'Mon');
      scene.dispose();
    });

    test('two-value list data registers component 0 as the value and label',
        () {
      final option = linePolarOption();
      (option['series'] as List).first['data'] = <List<num>>[
        <num>[5, 0],
        <num>[8, 90],
      ];
      (option['series'] as List).first['label'] = <String, dynamic>{
        'show': true,
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      final point = builder.interaction!.itemAt(0, 0)!;
      expect(point.value, 5);
      expect(point.pixel.dx, moreOrLessEquals(200 + polar.radiusPixels(5)));
      expect(point.pixel.dy, moreOrLessEquals(150));
      expect(textsIn(scene.layerRoot(ChartLayer.series)), contains('5'));
      scene.dispose();
    });

    test('barMinHeight keeps zero-value radial bars visible', () {
      final option = <String, dynamic>{
        'polar': <String, dynamic>{},
        'angleAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
        },
        'radiusAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'coordinateSystem': 'polar',
            'barMinHeight': 10,
            'data': <Object>[1, 2, '-', 3, 0, 5, 7],
          },
        ],
      };
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      // The angle band center of the 4th category (value 0); 5px radially should land within the 10px minimum thickness.
      final center = polar.pointAt(9 / 14, 5 / polar.radius);
      expect(
        pathsIn(scene.layerRoot(ChartLayer.series))
            .where((path) => path.path.contains(center)),
        isNotEmpty,
      );
      scene.dispose();
    });

    test('barMinAngle keeps zero-value tangential bars visible', () {
      final option = tangentialBarOption();
      (option['series'] as List).first['barMinAngle'] = 5;
      (option['series'] as List).first['data'] = <num>[0, 0, 0, 0];
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final polar = builder.polar!;
      // Radius band 0 center 15px; the angle extends 5° from 90° toward -360°, take the midpoint 87.5°.
      final center = polar.pointAt(2.5 / 360, 15 / polar.radius);
      expect(
        pathsIn(scene.layerRoot(ChartLayer.series))
            .where((path) => path.path.contains(center)),
        isNotEmpty,
      );
      scene.dispose();
    });

    test('axis tooltip on tangential bars snaps the radius base axis', () {
      final option = tangentialBarOption();
      option['tooltip'] = <String, dynamic>{'trigger': 'axis'};
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final overlay = InteractionOverlay(
        measurer: TextMeasurer(),
        theme: ThemeModel.light,
      );
      // Radius band 1 center 45px, any angle; the base axis should be the radius category 'b'.
      overlay.update(
        builder: builder,
        position: builder.polar!.pointAt(0.3, 45 / builder.polar!.radius),
        interactionId: null,
      );
      final texts = textsIn(builder.overlay);
      expect(texts, contains('b'));
      expect(texts.any((text) => text.startsWith('A')), isTrue);
      scene.dispose();
    });

    test('cartesian line symbolSize callback still disables symbols', () {
      final builder = builderFor(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'line',
            'data': <num>[1, 2],
            'symbolSize': (Object? value) => 10,
          },
        ],
      });
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));
      // Cartesian series keep their existing behavior: the callback does not run -> only a line path, no symbols.
      expect(pathsIn(scene.layerRoot(ChartLayer.series)), hasLength(1));
      scene.dispose();
    });

    test('angleAxis.show: false hides angle labels only', () {
      final option = radialBarOption();
      (option['angleAxis'] as Map<String, dynamic>)['show'] = false;
      final builder = builderFor(option);
      final scene = ChartScene();
      builder.buildInto(scene, const Size(400, 300));

      final texts = textsIn(scene.layerRoot(ChartLayer.background));
      expect(texts, isNot(contains('a')));
      expect(texts, isNot(contains('b')));
      expect(texts, isNot(contains('c')));
      expect(texts, isNot(contains('d')));
      // The radius axis remains: at least one numeric tick label.
      expect(texts.any((text) => num.tryParse(text) != null), isTrue);
      scene.dispose();
    });
  });
}
