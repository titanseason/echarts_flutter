import 'dart:math' as math;
import 'dart:ui' as ui show Canvas, ImageByteFormat, Paint, PictureRecorder;
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/rich_text_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter_test/flutter_test.dart';

/// H10 gauge: roundCap / progress gradient / rich detail·title / axisLabel rotate /
/// tick `color:'auto'` / pointer border and shadow.
///
/// All expected values were measured with ECharts 6.1 SVG SSR (`tools/node_modules/echarts`),
/// key formulas:
/// - `Sausage.buildPath` (semicircles at both ends);
/// - `GaugeView._renderTicks` (radial: `-angle + 2π`, plus π again when > π/2);
/// - `GaugeView#getColor` (axisLine color band picked by percentage).
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      optionOverrides: option,
    );
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  List<T> elementsIn<T extends Element>(Element? root) {
    if (root == null) return <T>[];
    final elements = <T>[];
    if (root is T) elements.add(root);
    for (final child in root.children) {
      elements.addAll(elementsIn<T>(child));
    }
    return elements;
  }

  ChartScene sceneFor(Map<String, dynamic> option) {
    final scene = ChartScene();
    builderFor(option).buildInto(scene, const Size(400, 300));
    return scene;
  }

  Map<String, dynamic> gaugeOption(Map<String, dynamic> series) {
    return <String, dynamic>{
      'series': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'gauge', ...series},
      ],
    };
  }

  /// Default 400x300 gauge: center (200, 150), outer radius 112.5.
  Offset polar(double radius, double angleDegrees) {
    final radians = -angleDegrees * math.pi / 180;
    return const Offset(200, 150) +
        Offset(math.cos(radians), math.sin(radians)) * radius;
  }

  /// The on-screen orientation of an element's local +x axis (degrees; y-down is positive / clockwise is positive).
  double screenRotationOf(Element element) {
    final origin = MatrixUtils.transformPoint(element.transform, Offset.zero);
    final axis =
        MatrixUtils.transformPoint(element.transform, const Offset(1, 0));
    return math.atan2(axis.dy - origin.dy, axis.dx - origin.dx) * 180 / math.pi;
  }

  /// Paint a single paint onto a 400x300 canvas and read one pixel, to verify the shader.
  Future<Color> samplePaint(ui.Paint paint, Rect rect, Offset point) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(rect, paint);
    final image = await recorder.endRecording().toImage(400, 300);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final bytes = data!.buffer.asUint8List();
    final index = (point.dy.floor() * image.width + point.dx.floor()) * 4;
    final color = Color.fromARGB(
      bytes[index + 3],
      bytes[index],
      bytes[index + 1],
      bytes[index + 2],
    );
    image.dispose();
    return color;
  }

  void expectColorClose(Color actual, Color expected, {int tolerance = 6}) {
    expect(actual.red, closeTo(expected.red, tolerance));
    expect(actual.green, closeTo(expected.green, tolerance));
    expect(actual.blue, closeTo(expected.blue, tolerance));
    expect(actual.alpha, closeTo(expected.alpha, tolerance));
  }

  group('roundCap', () {
    test('axisLine.roundCap adds a semicircle at both arc ends', () {
      final flat = sceneFor(gaugeOption(<String, dynamic>{
        'startAngle': 180,
        'endAngle': 0,
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 0},
        ],
      }));
      final round = sceneFor(gaugeOption(<String, dynamic>{
        'startAngle': 180,
        'endAngle': 0,
        'axisLine': <String, dynamic>{'roundCap': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 0},
        ],
      }));
      PathElement band(ChartScene scene) =>
          elementsIn<PathElement>(seriesRoot(scene))
              .firstWhere((path) => path.fill != null);

      // Endpoints (200±107.5, 150): the semicircle bulges outward 5px (default line width 10 / 2).
      final flatBand = band(flat).path;
      final roundBand = band(round).path;
      for (final probe in <Offset>[
        const Offset(92.5, 155),
        const Offset(307.5, 155),
      ]) {
        expect(flatBand.contains(probe), isFalse, reason: '$probe outside the flat-ended arc band');
        expect(roundBand.contains(probe), isTrue, reason: '$probe inside the round-ended arc band');
      }
      // The arc band itself still exists: between the outer / inner edges, within the sweep.
      expect(roundBand.contains(const Offset(200, 42.5)), isTrue);
      expect(roundBand.contains(const Offset(200, 30)), isFalse);
    });

    test('progress.roundCap adds caps and value 0 still draws nothing', () {
      PathElement progressOf(ChartScene scene) =>
          elementsIn<PathElement>(seriesRoot(scene))
              .where((path) => path.id != null)
              .last;

      final flat = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 2},
        ],
      }));
      final round = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true, 'roundCap': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 2},
        ],
      }));
      // The round cap at the 225° start bulges toward the "anti-sweep direction": the probe is near 227.6°,
      // and 2% progress only sweeps to 219.6°, so the flat-cap arc does not contain that point.
      const probe = Offset(127, 229);
      expect(progressOf(flat).path.contains(probe), isFalse);
      expect(progressOf(round).path.contains(probe), isTrue);

      // ECharts Sausage is a zero-area path when start == end: no progress is drawn.
      final zero = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true, 'roundCap': true},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 0},
        ],
      }));
      expect(
        elementsIn<PathElement>(seriesRoot(zero)).where((p) => p.id != null),
        isEmpty,
      );
    });

    test('roundCap stays compatible with overlap:false and clip:false', () {
      final rings = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{
          'show': true,
          'overlap': false,
          'roundCap': true,
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 25},
          <String, dynamic>{'value': 75},
        ],
      }));
      final ringPaths = elementsIn<PathElement>(seriesRoot(rings))
          .where((path) => path.id != null)
          .toList();
      expect(ringPaths, hasLength(2));
      expect(
        ringPaths.any((path) => path.path.contains(polar(110, 180))),
        isTrue,
      );
      expect(
        ringPaths.any((path) => path.path.contains(polar(105, 180))),
        isTrue,
      );
      // Each progress covers only its own 5px track.
      expect(
        ringPaths.every((path) => path.path.contains(polar(110, 180))),
        isFalse,
      );

      final unclipped = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{
          'show': true,
          'clip': false,
          'roundCap': true,
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 150},
        ],
      }));
      final full = elementsIn<PathElement>(seriesRoot(unclipped))
          .firstWhere((path) => path.id != null)
          .path;
      // 150% -> a 405° sweep > 360°, so Sausage degenerates into a full ring: all four directions are inside the arc.
      for (final angle in <double>[0, 90, 180, 270]) {
        expect(full.contains(polar(107.5, angle)), isTrue, reason: '$angle');
      }
    });
  });

  group('progress gradient', () {
    Map<String, dynamic> gradient() => <String, dynamic>{
          'type': 'linear',
          'x': 0,
          'y': 0,
          'x2': 0,
          'y2': 1,
          'colorStops': <Map<String, dynamic>>[
            <String, dynamic>{'offset': 0, 'color': '#14c8d4'},
            <String, dynamic>{'offset': 1, 'color': '#43eec6'},
          ],
        };

    test('progress.itemStyle.color uses the arc bbox shader', () async {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{
          'show': true,
          'itemStyle': <String, dynamic>{'color': gradient()},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final progress = elementsIn<PathElement>(seriesRoot(scene))
          .where((p) => p.id != null)
          .single;
      expect(progress.fill!.shader, isNotNull);

      final bounds = progress.path.getBounds();
      // 225° -> 90°: the bbox top is the 90° arc segment, the bottom is the start round cap / inner edge.
      final top = await samplePaint(
        progress.fill!,
        bounds,
        Offset(bounds.center.dx, bounds.top + 5),
      );
      final bottom = await samplePaint(
        progress.fill!,
        bounds,
        Offset(bounds.center.dx, bounds.bottom - 5),
      );
      expectColorClose(top, const Color(0xFF14C8D4));
      expectColorClose(bottom, const Color(0xFF43EEC6));
    });

    test('solid progress color stays a plain paint', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{
          'show': true,
          'itemStyle': <String, dynamic>{'color': '#123456'},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final progress = elementsIn<PathElement>(seriesRoot(scene))
          .where((p) => p.id != null)
          .single;
      expect(progress.fill!.shader, isNull);
      expect(progress.fill!.color, const Color(0xFF123456));
    });

    test('each item gets its own shader; gradient + overlap:false works', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{
          'show': true,
          'overlap': false,
          'roundCap': true,
          'itemStyle': <String, dynamic>{'color': gradient()},
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 25},
          <String, dynamic>{'value': 75},
        ],
      }));
      final arcs = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.id != null)
          .toList();
      expect(arcs, hasLength(2));
      expect(arcs.every((arc) => arc.fill!.shader != null), isTrue);
      // zrender builds each element's gradient from its own bounding box; two data items cannot share a shader.
      expect(
        identical(arcs[0].fill!.shader, arcs[1].fill!.shader),
        isFalse,
      );
    });

    test('auto beats gradient only when explicitly configured first', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'color': <Object>[
              <Object>[1, '#abcdef'],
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
      }));
      final progress = elementsIn<PathElement>(seriesRoot(scene))
          .where((p) => p.id != null)
          .single;
      expect(progress.fill!.shader, isNull);
      expect(progress.fill!.color, const Color(0xFFABCDEF));
    });
  });

  group('rich detail / title', () {
    test('detail.formatter + rich produce styled spans', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'detail': <String, dynamic>{
          'formatter': '{v|{value}}{u|%}',
          'rich': <String, dynamic>{
            'v': <String, dynamic>{
              'color': '#112233',
              'fontSize': 40,
              'fontWeight': 'normal',
            },
            'u': <String, dynamic>{'color': '#445566', 'fontSize': 14},
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final rich = elementsIn<RichTextElement>(seriesRoot(scene)).single;
      expect(
        rich.spec.spans.map((span) => span.text).toList(),
        <String>['50', '%'],
      );
      expect(rich.spec.spans[0].style.color, const Color(0xFF112233));
      expect(rich.spec.spans[0].style.fontSize, 40);
      expect(rich.spec.spans[1].style.color, const Color(0xFF445566));
      expect(rich.spec.spans[1].style.fontSize, 14);
      // The default detail is bold; rich segments without a declared fontWeight inherit the base style.
      expect(rich.spec.spans[1].style.fontWeight, isNotNull);
    });

    test('detail.color wins over rich defaults; inherit stays on host', () {
      final explicit = sceneFor(gaugeOption(<String, dynamic>{
        'detail': <String, dynamic>{
          'color': '#123456',
          'formatter': '{v|{value}}',
          'rich': <String, dynamic>{
            'v': <String, dynamic>{'fontSize': 36},
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 7},
        ],
      }));
      final explicitRich =
          elementsIn<RichTextElement>(seriesRoot(explicit)).single;
      expect(
          explicitRich.spec.spans.single.style.color, const Color(0xFF123456));

      final inherit = sceneFor(gaugeOption(<String, dynamic>{
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'color': <Object>[
              <Object>[0.5, '#00ff00'],
              <Object>[1, '#ff0000'],
            ],
          },
        },
        'pointer': <String, dynamic>{
          'itemStyle': <String, dynamic>{'color': 'auto'},
        },
        'detail': <String, dynamic>{
          'color': 'inherit',
          'formatter': '{v|{value}}',
          'rich': <String, dynamic>{
            'v': <String, dynamic>{'fontSize': 36},
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 25},
        ],
      }));
      final inheritRich =
          elementsIn<RichTextElement>(seriesRoot(inherit)).single;
      expect(
          inheritRich.spec.spans.single.style.color, const Color(0xFF00FF00));
    });

    test('title.rich styles the data item name', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'title': <String, dynamic>{
          'rich': <String, dynamic>{
            'name': <String, dynamic>{'color': '#ff0000'},
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50, 'name': '{name|CPU}'},
        ],
      }));
      final rich = elementsIn<RichTextElement>(seriesRoot(scene)).single;
      expect(rich.spec.spans.single.text, 'CPU');
      expect(rich.spec.spans.single.style.color, const Color(0xFFFF0000));
    });

    test('without rich the detail stays a plain TextElement', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'detail': <String, dynamic>{'formatter': '{value}%'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      expect(elementsIn<RichTextElement>(seriesRoot(scene)), isEmpty);
      expect(
        elementsIn<TextElement>(seriesRoot(scene))
            .map((element) => element.spec.text),
        contains('50%'),
      );
    });
  });

  group('axisLabel.rotate / align', () {
    List<TextElement> labelsOf(ChartScene scene) => elementsIn<TextElement>(
          seriesRoot(scene),
        ).where((element) => element.spec.style.fontSize == 12).toList();

    test('radial rotates along the radius (ECharts formula)', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'startAngle': 200,
        'endAngle': -20,
        'splitNumber': 4,
        'axisLabel': <String, dynamic>{'rotate': 'radial'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 20},
        ],
      }));
      final labels = labelsOf(scene);
      expect(labels.map((e) => e.spec.text).toList(),
          <String>['0', '25', '50', '75', '100']);
      // ECharts SSR measurements: 200° -> -20°, radial visual angles = -20 / 35 / -90 / -35 / 20.
      final expected = <double>[-20, 35, -90, -35, 20];
      for (var i = 0; i < labels.length; i++) {
        expect(
          screenRotationOf(labels[i]),
          closeTo(expected[i], 0.01),
          reason: 'label ${labels[i].spec.text}',
        );
      }
    });

    test('tangential rotates along the tangent', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'startAngle': 200,
        'endAngle': -20,
        'splitNumber': 4,
        'axisLabel': <String, dynamic>{'rotate': 'tangential'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 20},
        ],
      }));
      final labels = labelsOf(scene);
      // ECharts SSR measurements (start 200 / end -20): -110 / -55 / 0 / 55 / 110.
      final expected = <double>[-110, -55, 0, 55, 110];
      for (var i = 0; i < labels.length; i++) {
        expect(
          screenRotationOf(labels[i]),
          closeTo(expected[i], 0.01),
          reason: 'label ${labels[i].spec.text}',
        );
      }
      // The top-center label does not rotate; it stays horizontal.
      expect(screenRotationOf(labels[2]), closeTo(0, 1e-9));
    });

    test('numeric rotate uses the zrender counter-clockwise angle', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'splitNumber': 4,
        'axisLabel': <String, dynamic>{'rotate': 45},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      for (final label in labelsOf(scene)) {
        expect(screenRotationOf(label), closeTo(-45, 0.01));
      }
    });

    test('rotate 0 aligns labels like ECharts _renderTicks', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'splitNumber': 4,
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      TextElement label(String text) =>
          labelsOf(scene).firstWhere((element) => element.spec.text == text);

      // Label radius = 112.5 - splitLine.length(10) - (distance(15) + 10) = 77.5.
      const labelRadius = 77.5;
      // Start 225° (bottom left): align left + vertical middle -> anchor = left edge / center y.
      final start = label('0');
      expect(
        start.boundingRect.left,
        closeTo(200 - labelRadius * math.cos(math.pi / 4), 0.5),
      );
      expect(
        start.boundingRect.center.dy,
        closeTo(150 + labelRadius * math.sin(math.pi / 4), 0.5),
      );

      // Top center 90°: align center + vertical top -> anchor = center x / top edge y.
      final top = label('50');
      expect(top.boundingRect.center.dx, closeTo(200, 0.5));
      expect(top.boundingRect.top, closeTo(150 - labelRadius, 0.5));

      // End -45° (bottom right): align right + vertical middle -> anchor = right edge / center y.
      final end = label('100');
      expect(
        end.boundingRect.right,
        closeTo(200 + labelRadius * math.cos(math.pi / 4), 0.5),
      );
      // -45° is at the bottom right of the screen: y-down is positive.
      expect(
        end.boundingRect.center.dy,
        closeTo(150 + labelRadius * math.sin(math.pi / 4), 0.5),
      );
    });
  });

  group('tick color auto', () {
    Map<String, dynamic> autoOption() => gaugeOption(<String, dynamic>{
          'splitNumber': 4,
          'axisLine': <String, dynamic>{
            'lineStyle': <String, dynamic>{
              'color': <Object>[
                <Object>[0.25, '#111111'],
                <Object>[0.5, '#222222'],
                <Object>[1, '#333333'],
              ],
            },
          },
          'splitLine': <String, dynamic>{
            'lineStyle': <String, dynamic>{'color': 'auto'},
          },
          'axisTick': <String, dynamic>{
            'lineStyle': <String, dynamic>{'color': 'auto'},
          },
          'axisLabel': <String, dynamic>{'color': 'auto'},
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 50},
          ],
        });

    test('splitLine and axisLabel take the axisLine band color', () {
      final scene = sceneFor(autoOption());
      final root = seriesRoot(scene);
      final majorTicks = elementsIn<PathElement>(root)
          .where((path) => path.fill == null && path.strokeWidth == 3)
          .toList();
      expect(
        majorTicks.map((path) => path.stroke!.color).toList(),
        <Color>[
          const Color(0xFF111111),
          const Color(0xFF111111),
          const Color(0xFF222222),
          const Color(0xFF333333),
          const Color(0xFF333333),
        ],
      );
      final labels = elementsIn<TextElement>(root)
          .where((element) => element.spec.style.fontSize == 12)
          .toList();
      expect(
        labels.map((element) => element.spec.style.color).toList(),
        <Color>[
          const Color(0xFF111111),
          const Color(0xFF111111),
          const Color(0xFF222222),
          const Color(0xFF333333),
          const Color(0xFF333333),
        ],
      );
    });

    test('axisTick minor ticks sample their own sub fractions', () {
      final scene = sceneFor(autoOption());
      final minor = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill == null && path.strokeWidth == 1)
          .toList();
      expect(minor, hasLength(16));
      final colors = minor.map((path) => path.stroke!.color).toList();
      // 4 per segment, t = (i + j/5) / 4:
      // i=0 -> 0.05..0.2 in the first segment; i=1 -> 0.3..0.45 in the second;
      // i=2 -> 0.55..0.7 in the third; i=3 -> 0.8..0.95 in the last.
      expect(colors.sublist(0, 4), everyElement(const Color(0xFF111111)));
      expect(colors.sublist(4, 8), everyElement(const Color(0xFF222222)));
      expect(colors.sublist(8, 12), everyElement(const Color(0xFF333333)));
      expect(colors.sublist(12, 16), everyElement(const Color(0xFF333333)));
    });

    test('explicit colors still win over auto', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'color': <Object>[
              <Object>[1, '#111111'],
            ],
          },
        },
        'splitLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{'color': '#abcdef'},
        },
        'axisTick': <String, dynamic>{
          'lineStyle': <String, dynamic>{'color': '#fedcba'},
        },
        'axisLabel': <String, dynamic>{'color': '#123123'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final root = seriesRoot(scene);
      final major = elementsIn<PathElement>(root)
          .where((path) => path.fill == null && path.strokeWidth == 3)
          .toList();
      expect(major, isNotEmpty);
      expect(major.every((p) => p.stroke!.color == const Color(0xFFABCDEF)),
          isTrue);
      final minor = elementsIn<PathElement>(root)
          .where((path) => path.fill == null && path.strokeWidth == 1)
          .toList();
      expect(minor.every((p) => p.stroke!.color == const Color(0xFFFEDCBA)),
          isTrue);
      final labels = elementsIn<TextElement>(root)
          .where((element) => element.spec.style.fontSize == 12);
      expect(
        labels.every(
          (element) => element.spec.style.color == const Color(0xFF123123),
        ),
        isTrue,
      );
    });
  });

  group('pointer itemStyle', () {
    test('borderColor / borderWidth / shadow are honored', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{
          'itemStyle': <String, dynamic>{
            'color': '#ff0000',
            'borderColor': '#00ff00',
            'borderWidth': 2,
            'shadowColor': 'rgba(0,0,0,0.5)',
            'shadowBlur': 8,
            'shadowOffsetX': 2,
            'shadowOffsetY': 3,
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final pointers = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill?.color == const Color(0xFFFF0000))
          .toList();
      expect(pointers, hasLength(1));
      final pointer = pointers.single;
      expect(pointer.stroke!.color, const Color(0xFF00FF00));
      expect(pointer.strokeWidth, 2);

      final shadow = elementsIn<PathElement>(seriesRoot(scene)).firstWhere(
        (path) => path.fill?.maskFilter != null,
      );
      expect(shadow.fill!.color.alpha, closeTo(128, 2));
      // The shadow is a copy of the same path shifted by shadowOffset.
      final delta =
          shadow.path.getBounds().topLeft - pointer.path.getBounds().topLeft;
      expect(delta.dx, closeTo(2, 0.01));
      expect(delta.dy, closeTo(3, 0.01));
    });

    test('borderColor without borderWidth defaults to 1px', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{
          'itemStyle': <String, dynamic>{
            'color': '#ff0000',
            'borderColor': '#00ff00',
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final pointer = elementsIn<PathElement>(seriesRoot(scene))
          .firstWhere((path) => path.fill?.color == const Color(0xFFFF0000));
      // zrender Path defaults to lineWidth = 1: writing only borderColor strokes at 1px.
      expect(pointer.stroke!.color, const Color(0xFF00FF00));
      expect(pointer.strokeWidth, 1);
    });

    test('image:// pointer icon still degrades to the default kite', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{'icon': 'image://pointer.png'},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      final pointer = elementsIn<PathElement>(seriesRoot(scene))
          .where((path) => path.fill != null && path.fill!.shader == null)
          .last;
      // Default PointerPath: 50% points straight up, tip y = 150 - 112.5 * 60%.
      expect(pointer.path.getBounds().top, closeTo(82.5, 0.5));
      expect(pointer.path.getBounds().center.dx, closeTo(200, 0.5));
    });

    test('shadow without blur stays off (ECharts default)', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'pointer': <String, dynamic>{
          'itemStyle': <String, dynamic>{
            'shadowColor': 'rgba(0,0,0,0.5)',
            'shadowOffsetX': 2,
          },
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50},
        ],
      }));
      expect(
        elementsIn<PathElement>(seriesRoot(scene))
            .where((path) => path.fill?.maskFilter != null),
        isEmpty,
      );
    });
  });

  group('official option equivalents', () {
    test('GAUGE-01 progress + detail formatter', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'name': 'Pressure',
        'progress': <String, dynamic>{'show': true},
        'detail': <String, dynamic>{
          'valueAnimation': true,
          'formatter': '{value}',
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 50, 'name': 'SCORE'},
        ],
      }));
      final root = seriesRoot(scene);
      final progress =
          elementsIn<PathElement>(root).where((p) => p.id != null).single;
      expect(progress.fill!.color, const Color(0xFF5070DD));
      expect(
        elementsIn<TextElement>(root).map((e) => e.spec.text),
        containsAll(<String>['SCORE', '50']),
      );
    });

    test('GAUGE-03 splitNumber 4 + 2-color band keeps its angles', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'name': 'Completion Rate',
        'splitNumber': 4,
        'startAngle': 180,
        'endAngle': 0,
        'radius': '82%',
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'width': 14,
            'color': <Object>[
              <Object>[0.5, '#91cc75'],
              <Object>[1, '#5470c6'],
            ],
          },
        },
        'detail': <String, dynamic>{'formatter': '{value}%', 'fontSize': 22},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 64, 'name': 'Progress'},
        ],
      }));
      final root = seriesRoot(scene);
      // Color band has 2 segments (pointers are also fills, but in different colors; filter by band color).
      final bands = elementsIn<PathElement>(root)
          .where((path) =>
              path.id == null &&
              (path.fill?.color == const Color(0xFF91CC75) ||
                  path.fill?.color == const Color(0xFF5470C6)))
          .toList();
      expect(bands, hasLength(2));
      // ECharts adds segment arcs to the group in reverse (the first color is drawn last, over the boundary); order does not matter.
      expect(
        bands.map((band) => band.fill!.color).toSet(),
        <Color>{const Color(0xFF91CC75), const Color(0xFF5470C6)},
      );
      final labels = elementsIn<TextElement>(root).map((e) => e.spec.text);
      expect(
          labels, containsAll(<String>['0', '25', '50', '75', '100', '64%']));
    });

    test('EX-gauge-progress anchor + width 18 progress', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'progress': <String, dynamic>{'show': true, 'width': 18},
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{'width': 18},
        },
        'axisTick': <String, dynamic>{'show': false},
        'splitLine': <String, dynamic>{
          'length': 15,
          'lineStyle': <String, dynamic>{'width': 2, 'color': '#999'},
        },
        'axisLabel': <String, dynamic>{
          'distance': 25,
          'color': '#999',
          'fontSize': 20,
        },
        'anchor': <String, dynamic>{
          'show': true,
          'showAbove': true,
          'size': 25,
          'itemStyle': <String, dynamic>{'borderWidth': 10},
        },
        'title': <String, dynamic>{'show': false},
        'detail': <String, dynamic>{
          'fontSize': 80,
          'offsetCenter': <Object>[0, '70%']
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 70},
        ],
      }));
      final root = seriesRoot(scene);
      final progress =
          elementsIn<PathElement>(root).where((p) => p.id != null).single;
      // 70% -> 225 + 0.7 * (-270) = 36°; progress mid-radius 112.5 - 9 = 103.5.
      expect(progress.path.contains(polar(103.5, 45)), isTrue);
      expect(progress.path.contains(polar(103.5, 30)), isFalse);
      // Label color / font size come from the option.
      final labels = elementsIn<TextElement>(root)
          .where((e) => e.spec.style.fontSize == 20);
      expect(labels.every((e) => e.spec.style.color == const Color(0xFF999999)),
          isTrue);
    });

    test('EX-gauge-grade auto ticks + tangential labels + inherit detail', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'startAngle': 180,
        'endAngle': 0,
        'center': <Object>['50%', '75%'],
        'radius': '90%',
        'min': 0,
        'max': 1,
        'splitNumber': 8,
        'axisLine': <String, dynamic>{
          'lineStyle': <String, dynamic>{
            'width': 6,
            'color': <Object>[
              <Object>[0.25, '#FF6E76'],
              <Object>[0.5, '#FDDD60'],
              <Object>[0.75, '#58D9F9'],
              <Object>[1, '#7CFFB2'],
            ],
          },
        },
        'pointer': <String, dynamic>{
          'icon': 'path://M12.8,0.7l12,40.1H0.7L12.8,0.7z',
          'length': '12%',
          'width': 20,
          'offsetCenter': <Object>[0, '-60%'],
          'itemStyle': <String, dynamic>{'color': 'auto'},
        },
        'axisTick': <String, dynamic>{
          'length': 12,
          'lineStyle': <String, dynamic>{'color': 'auto', 'width': 2},
        },
        'splitLine': <String, dynamic>{
          'length': 20,
          'lineStyle': <String, dynamic>{'color': 'auto', 'width': 5},
        },
        'axisLabel': <String, dynamic>{
          'color': '#464646',
          'fontSize': 20,
          'distance': -60,
          'rotate': 'tangential',
        },
        'title': <String, dynamic>{
          'offsetCenter': <Object>[0, '-10%'],
          'fontSize': 20,
        },
        'detail': <String, dynamic>{
          'fontSize': 30,
          'offsetCenter': <Object>[0, '-35%'],
          'color': 'inherit',
        },
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'value': 0.7, 'name': 'Grade Rating'},
        ],
      }));
      final root = seriesRoot(scene);
      // The 9 major tick lines take 4 segment band colors via auto.
      final major = elementsIn<PathElement>(root)
          .where((p) => p.fill == null && p.strokeWidth == 5)
          .toList();
      expect(major, hasLength(9));
      final tickColors = major.map((p) => p.stroke!.color).toList();
      expect(tickColors.first, const Color(0xFFFF6E76));
      expect(tickColors[4], const Color(0xFFFDDD60));
      expect(tickColors.last, const Color(0xFF7CFFB2));
      // tangential labels: 0° on the left -> visual -90° (vertical); 180° on the right -> +90°.
      final labels = elementsIn<TextElement>(root)
          .where((e) => e.spec.style.fontSize == 20 && e.spec.text.isNotEmpty)
          .toList();
      expect(labels, isNotEmpty);
      expect(screenRotationOf(labels.first), closeTo(-90, 0.01));
      // Pointer auto color = value 0.7 / max 1 -> segment 0.5..0.75 #58D9F9.
      final pointer = elementsIn<PathElement>(root).firstWhere(
        (p) => p.fill?.color == const Color(0xFF58D9F9),
      );
      expect(pointer.fill!.color, const Color(0xFF58D9F9));
      // detail.color inherit -> pointer auto color (segment 0.5..0.75 #58D9F9).
      final detail = elementsIn<TextElement>(root)
          .firstWhere((e) => e.spec.style.fontSize == 30);
      expect(detail.spec.style.color, const Color(0xFF58D9F9));
    });
  });

  group('regression', () {
    test('GAUGE-02 keeps splitNumber 5 / two pointers / per-item offsets', () {
      final scene = sceneFor(gaugeOption(<String, dynamic>{
        'name': 'Resources',
        'min': 0,
        'max': 100,
        'splitNumber': 5,
        'detail': <String, dynamic>{'formatter': '{value}%', 'fontSize': 18},
        'title': <String, dynamic>{'fontSize': 12},
        'data': <Map<String, dynamic>>[
          <String, dynamic>{
            'value': 40,
            'name': 'CPU',
            'title': <String, dynamic>{
              'offsetCenter': <Object>[-55, '-15%'],
            },
            'detail': <String, dynamic>{
              'offsetCenter': <Object>[-55, '-5%'],
            },
          },
          <String, dynamic>{
            'value': 70,
            'name': 'Memory',
            'title': <String, dynamic>{
              'offsetCenter': <Object>[55, '15%'],
            },
            'detail': <String, dynamic>{
              'offsetCenter': <Object>[55, '25%'],
            },
          },
        ],
      }));
      final root = seriesRoot(scene);
      final major = elementsIn<PathElement>(root)
          .where((p) => p.fill == null && p.strokeWidth == 3);
      expect(major, hasLength(6));
      final texts = elementsIn<TextElement>(root);
      expect(
        texts.map((e) => e.spec.text),
        containsAll(<String>['CPU', 'Memory', '40%', '70%']),
      );
      final detail40 = texts.firstWhere((e) => e.spec.text == '40%');
      final detail70 = texts.firstWhere((e) => e.spec.text == '70%');
      expect(detail40.boundingRect.center.dx, closeTo(200 - 55, 0.5));
      expect(detail70.boundingRect.center.dx, closeTo(200 + 55, 0.5));
    });

    test('anchor and pointer showAbove order is unchanged', () {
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
            path.fill?.color == const Color(0xFFFFFFFF) &&
            path.strokeWidth == 10,
      );
      expect(anchor.stroke!.color, ThemeModel.light.colorPalette.first);
    });
  });
}
