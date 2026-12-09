import 'dart:ui' show Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/emphasis.dart';
import 'package:echarts_flutter/src/interaction/tooltip_content.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

/// themeRiver stacking / smoothing / legend / single-axis / interaction contract.
///
/// Where the expected values come from: `singleAxis` inset 0, canvas `400 x 300`, value axis `0..N`;
/// when the max stacked total height is `maxTotal`, `ky = 300 / maxTotal`, and each x's baseline is
/// `(maxTotal - totalAtX) / 2` (ECharts `computeBaseline`).
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    EmphasisTarget? emphasisTarget,
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      emphasisTarget: emphasisTarget,
    );
  }

  Map<String, dynamic> riverOption(
    List<Object?> data, {
    Map<String, dynamic>? legend,
    Map<String, dynamic>? singleAxis,
    Map<String, dynamic>? seriesExtra,
    String name = 'river',
  }) {
    return <String, dynamic>{
      'singleAxis': <String, dynamic>{
        'left': 0,
        'right': 0,
        'top': 0,
        'bottom': 0,
        'type': 'value',
        'min': 0,
        'max': 3,
        ...?singleAxis,
      },
      if (legend != null) 'legend': legend,
      'series': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'themeRiver',
          'name': name,
          'data': data,
          // Geometry cases turn off top/bottom padding by default, so assertions align directly with the single-axis rect;
          // boundaryGap's own behavior is covered by dedicated cases.
          'boundaryGap': <num>[0, 0],
          ...?seriesExtra,
        },
      ],
    };
  }

  GroupElement? seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series) as GroupElement?;

  GroupElement? backgroundRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.background) as GroupElement?;

  List<PathElement> pathsIn(Element? root) {
    if (root == null) return const <PathElement>[];
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  List<TextElement> textsIn(Element? root) {
    if (root == null) return const <TextElement>[];
    final texts = <TextElement>[];
    if (root is TextElement) texts.add(root);
    for (final child in root.children) {
      texts.addAll(textsIn(child));
    }
    return texts;
  }

  ChartBuilder build(
    Map<String, dynamic> option, {
    Size size = const Size(400, 300),
    EmphasisTarget? emphasisTarget,
  }) {
    final builder = builderFor(option, emphasisTarget: emphasisTarget);
    builder.buildInto(ChartScene(), size);
    return builder;
  }

  /// Ribbon paths have no interaction id; hit blocks have `series:{i}:item:{j}`.
  List<PathElement> bandPaths(ChartBuilder builder, ChartScene scene) =>
      <PathElement>[
        for (final path in pathsIn(seriesRoot(scene)))
          if (path.id == null) path,
      ];

  group('stacking and grouping', () {
    test('bands stack bottom-up and fill the axis rect', () {
      final option = riverOption(<Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[3, 1, 'A'],
        <Object?>[0, 2, 'B'],
        <Object?>[3, 2, 'B'],
      ]);
      final scene = ChartScene();
      final builder = builderFor(option)
        ..buildInto(scene, const Size(400, 300));

      final bands = bandPaths(builder, scene);
      expect(bands, hasLength(2));
      // maxTotal = 3 -> ky = 100; A takes 0..100, B takes 100..300.
      expect(bands[0].path.getBounds().top, closeTo(0, 1e-6));
      expect(bands[0].path.getBounds().bottom, closeTo(100, 1e-6));
      expect(bands[1].path.getBounds().top, closeTo(100, 1e-6));
      expect(bands[1].path.getBounds().bottom, closeTo(300, 1e-6));
    });

    test('category order follows first appearance, not data order', () {
      final option = riverOption(<Object?>[
        <Object?>[0, 1, 'B'],
        <Object?>[1, 1, 'B'],
        <Object?>[0, 1, 'A'],
        <Object?>[1, 1, 'A'],
      ]);
      final builder = build(option);
      final names = builder.interaction!.points
          .map((point) => point.dataName)
          .toSet()
          .toList();
      // Interaction point order = layer order: B appears first, A later.
      expect(names, <String>['B', 'A']);
      final points = builder.interaction!.points;
      expect(points.first.dataName, 'B');
      expect(points.first.dataIndex, 0);
    });

    test('river is vertically centered when totals are below the max', () {
      final option = riverOption(<Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[1, 1, 'A'],
        <Object?>[2, 1, 'A'],
        <Object?>[3, 1, 'A'],
        <Object?>[0, 1, 'B'],
        <Object?>[2, 1, 'B'],
        <Object?>[3, 1, 'B'],
      ]);
      final builder = build(option);
      final points = builder.interaction!.points;
      double yAt(int dataIndex) =>
          points.firstWhere((point) => point.dataIndex == dataIndex).pixel.dy;

      // x1 has only A: total = 1, maxTotal = 2 -> baseline 75, A takes 75..225, center 150.
      expect(yAt(1), closeTo(150, 1e-6));
      // x0 has both layers: A takes 0..150, center 75.
      expect(yAt(0), closeTo(75, 1e-6));
    });

    test('malformed / non-finite triples are skipped, not fatal', () {
      final option = riverOption(<Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[1, double.nan, 'A'],
        <Object?>[2, 1],
        <Object?>['bad', 1, 'A'],
        null,
        <Object?>[3, 1, 'B'],
        <Object?>[4, 1, 'A', 'extra'],
      ], singleAxis: <String, dynamic>{
        'max': 4
      });
      final messages = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) messages.add(message);
      };
      try {
        final builder = build(option);
        final points = builder.interaction!.points;
        expect(
          points.map((point) => point.dataIndex),
          unorderedEquals(<int>[0, 5, 6]),
        );
        expect(
          points.every(
            (point) => point.value is num && (point.value as num).isFinite,
          ),
          isTrue,
        );
        expect(
          messages.any((message) => message.contains('unparsable x value')),
          isTrue,
        );
      } finally {
        debugPrint = original;
      }
    });

    test('empty data renders no series primitives but keeps the coord', () {
      final scene = ChartScene();
      final builder = builderFor(riverOption(const <Object?>[]))
        ..buildInto(scene, const Size(400, 300));
      expect(pathsIn(seriesRoot(scene)), isEmpty);
      expect(builder.interaction!.points, isEmpty);
      expect(builder.singleAxis, isNotNull);
    });

    test('all-zero data does not divide by zero', () {
      final scene = ChartScene();
      builderFor(riverOption(<Object?>[
        <Object?>[0, 0, 'A'],
        <Object?>[1, 0, 'A'],
      ])).buildInto(scene, const Size(400, 300));
      expect(pathsIn(seriesRoot(scene)), isEmpty);
    });
  });

  group('smoothing', () {
    test('smooth is the default and differs from linear boundaries', () {
      final data = <Object?>[
        for (var i = 0; i <= 3; i++) <Object?>[i, i.isEven ? 1.0 : 3.0, 'A'],
      ];

      double length(Map<String, dynamic> extra) {
        final scene = ChartScene();
        final builder = builderFor(riverOption(data, seriesExtra: extra));
        builder.buildInto(scene, const Size(400, 300));
        final path = bandPaths(builder, scene).first;
        return path.path.computeMetrics().fold<double>(
              0,
              (sum, metric) => sum + metric.length,
            );
      }

      expect(
        length(const <String, dynamic>{}),
        isNot(closeTo(length(<String, dynamic>{'smooth': false}), 1e-6)),
      );
    });

    test('smooth boundaries stay inside the rect and never invert', () {
      final data = <Object?>[
        for (var i = 0; i <= 3; i++) <Object?>[i, i.isEven ? 1.0 : 3.0, 'A'],
        for (var i = 0; i <= 3; i++) <Object?>[i, i.isEven ? 2.0 : 1.0, 'B'],
      ];
      final scene = ChartScene();
      final builder = builderFor(riverOption(data))
        ..buildInto(scene, const Size(400, 300));
      final bands = bandPaths(builder, scene);
      expect(bands, hasLength(2));
      for (final band in bands) {
        final bounds = band.path.getBounds();
        expect(bounds.top, greaterThanOrEqualTo(-1e-6));
        expect(bounds.bottom, lessThanOrEqualTo(300 + 1e-6));
        expect(bounds.left, greaterThanOrEqualTo(-1e-6));
        expect(bounds.right, lessThanOrEqualTo(400 + 1e-6));
      }
      // Stack order is fixed: each layer's center strictly increases, and thickness is positive.
      final points = builder.interaction!.points;
      final a = points.where((point) => point.dataName == 'A').toList();
      final b = points.where((point) => point.dataName == 'B').toList();
      for (var i = 0; i < a.length; i++) {
        expect(a[i].pixel.dy, lessThan(b[i].pixel.dy));
      }
    });
  });

  group('legend and stacking', () {
    test('legend.selected false removes the category and re-stacks', () {
      final option = riverOption(
        <Object?>[
          <Object?>[0, 1, 'A'],
          <Object?>[3, 1, 'A'],
          <Object?>[0, 2, 'B'],
          <Object?>[3, 2, 'B'],
        ],
        legend: <String, dynamic>{
          'data': <String>['A', 'B'],
          'selected': <String, dynamic>{'A': false},
        },
      );
      final scene = ChartScene();
      final builder = builderFor(option)
        ..buildInto(scene, const Size(400, 300));
      final bands = bandPaths(builder, scene);
      // Only B remains; hiding A makes maxTotal = 2 -> B fills 0..300.
      expect(bands, hasLength(1));
      expect(bands.single.path.getBounds().top, closeTo(0, 1e-6));
      expect(bands.single.path.getBounds().bottom, closeTo(300, 1e-6));
      expect(
        builder.interaction!.points.every((point) => point.dataName == 'B'),
        isTrue,
      );

      final legend = builder.legendLayout!;
      expect(legend.items.map((item) => item.label), <String>['A', 'B']);
      expect(legend.items.first.selected, isFalse);
      expect(legend.items.last.selected, isTrue);
    });

    test('categories come from data when legend.data is omitted', () {
      final builder = build(
        riverOption(
          <Object?>[
            <Object?>[0, 1, 'A'],
            <Object?>[1, 1, 'B'],
          ],
          legend: <String, dynamic>{},
        ),
      );
      expect(
        builder.legendLayout!.items.map((item) => item.label),
        <String>['A', 'B'],
      );
    });
  });

  group('single axis integration', () {
    test('cartesian axes are not built for a themeRiver-only option', () {
      final scene = ChartScene();
      final builder = builderFor(riverOption(<Object?>[
        <Object?>['2015/11/08', 1, 'A'],
        <Object?>['2016/11/08', 1, 'A'],
      ], singleAxis: <String, dynamic>{
        'type': 'time',
        'min': '2015/11/08',
        'max': '2016/11/08',
      }))
        ..buildInto(scene, const Size(400, 300));

      final background = backgroundRoot(scene);
      final axisLines =
          pathsIn(background).where((path) => path.id == 'axisLine').toList();
      // The single axis draws only one horizontal axis line; wrongly building a cartesian axis would add a y-axis vertical line.
      expect(axisLines, hasLength(1));
      final axisBounds = axisLines.single.path.getBounds();
      expect(axisBounds.top, closeTo(axisBounds.bottom, 1e-6));
      expect(builder.singleAxis, isNotNull);
      expect(builder.singleAxis!.rect, const Rect.fromLTWH(0, 0, 400, 300));
      expect(textsIn(background).where((text) => text.spec.text.isNotEmpty),
          isNotEmpty);
      final band = bandPaths(builder, scene).single;
      final bandBounds = band.path.getBounds();
      expect(bandBounds.left, closeTo(0, 1e-6));
      expect(bandBounds.right, closeTo(400, 1e-6));
      expect(bandBounds.top, closeTo(0, 1e-6));
      expect(bandBounds.bottom, closeTo(300, 1e-6));
      final points = builder.interaction!.points;
      expect(points.first.pixel.dx, closeTo(0, 1e-6));
      expect(points.last.pixel.dx, closeTo(400, 1e-6));
    });

    test('singleAxis insets clip the river vertically', () {
      final scene = ChartScene();
      final builder = builderFor(riverOption(
        <Object?>[
          <Object?>[0, 1, 'A'],
          <Object?>[3, 1, 'A'],
        ],
        singleAxis: <String, dynamic>{'top': 40, 'bottom': 60},
      ))
        ..buildInto(scene, const Size(400, 300));
      expect(builder.singleAxis!.rect.top, closeTo(40, 1e-6));
      expect(builder.singleAxis!.rect.bottom, closeTo(240, 1e-6));
      final band = bandPaths(builder, scene).single;
      expect(band.path.getBounds().top, closeTo(40, 1e-6));
      expect(band.path.getBounds().bottom, closeTo(240, 1e-6));
    });

    test('category string x maps through singleAxis.data', () {
      final scene = ChartScene();
      final builder = builderFor(riverOption(
        <Object?>[
          <Object?>['a', 1, 'A'],
          <Object?>['b', 2, 'A'],
          <Object?>['b', 1, 'B'],
        ],
        singleAxis: <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c'],
        },
      ))
        ..buildInto(scene, const Size(400, 300));
      final points = builder.interaction!.points;
      expect(points, hasLength(3));
      // Category 0/1 centers: 400/6, 200.
      expect(
        points.firstWhere((point) => point.dataIndex == 0).pixel.dx,
        closeTo(400 / 6, 1e-6),
      );
      expect(
        points.firstWhere((point) => point.dataIndex == 1).pixel.dx,
        closeTo(200, 1e-6),
      );
      expect(bandPaths(builder, scene), isNotEmpty);
    });

    test('unknown category x is skipped, never mapped to 0', () {
      final builder = build(riverOption(
        <Object?>[
          <Object?>['unknown', 1, 'A'],
          <Object?>['a', 1, 'A'],
        ],
        singleAxis: <String, dynamic>{
          'type': 'category',
          'data': <String>['a'],
        },
      ));
      expect(builder.interaction!.points, hasLength(1));
      expect(builder.interaction!.points.single.dataIndex, 1);
    });

    test('narrow min/max keeps geometry clipped to rect.inflate(10)', () {
      final scene = ChartScene();
      final builder = builderFor(riverOption(
        <Object?>[
          for (var i = 0; i <= 3; i++) <Object?>[i, 1, 'A'],
        ],
        singleAxis: <String, dynamic>{'min': 0, 'max': 1},
      ))
        ..buildInto(scene, const Size(400, 300));
      final root = seriesRoot(scene)!;
      final rendered = root.children.single as GroupElement;
      // The river is clipped by the axis rect expanded by 10px, not by the whole canvas.
      expect(rendered.clipRect, const Rect.fromLTRB(-10, -10, 410, 310));
      final bounds = bandPaths(builder, scene).single.path.getBounds();
      // x=2/3 exceed the explicit max, but geometry still extends out and clipRect clips it away.
      expect(bounds.right, greaterThan(rendered.clipRect!.right));
    });

    test('singleAxis is absent for non-themeRiver series', () {
      final builder = ChartBuilder(
        model: ChartModel.parse(<String, dynamic>{
          'xAxis': <String, dynamic>{
            'type': 'category',
            'data': <String>['a']
          },
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'bar',
              'data': <num>[1],
            },
          ],
        }),
        theme: ThemeModel.light,
      )..buildInto(ChartScene(), const Size(200, 100));
      expect(builder.singleAxis, isNull);
    });
  });

  group('interaction', () {
    test('one SeriesPoint per sample with category / value / band center', () {
      final builder = build(riverOption(<Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[1, 2, 'A'],
        <Object?>[0, 3, 'B'],
        <Object?>[1, 4, 'B'],
      ]));
      final points = builder.interaction!.points;
      expect(points, hasLength(4));
      // x0: A(1) + B(3) = 4; global max total = 6 -> ky = 50, baseline (6-4)/2 = 1.
      // A takes 50..100 (center 75), B takes 100..250 (center 175).
      final a0 = points.first;
      expect(a0.seriesType, 'themeRiver');
      expect(a0.dataName, 'A');
      expect(a0.value, 1);
      expect(a0.pixel.dy, closeTo(75, 1e-6));
      final b0 = points[2];
      expect(b0.dataName, 'B');
      expect(b0.value, 3);
      expect(b0.pixel.dy, closeTo(175, 1e-6));
    });

    test('item tooltip uses category as the row name', () {
      final builder = build(riverOption(<Object?>[
        <Object?>[0, 7, 'A'],
      ]));
      final point = builder.interaction!.points.single;
      final content = buildItemTooltip(
        model: builder.interaction!,
        point: point,
        option: builder.option!,
      )!;
      expect(content.title, 'river');
      expect(content.rows.single.name, 'A');
      expect(content.rows.single.value, '7');
      expect(content.rows.single.color, isNotNull);
    });

    test('hover emphasis lifts the target band fill', () {
      final option = riverOption(<Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[3, 1, 'A'],
        <Object?>[0, 1, 'B'],
        <Object?>[3, 1, 'B'],
      ]);
      final plain = ChartScene();
      builderFor(option).buildInto(plain, const Size(400, 300));
      final baseColor = bandPaths(builderFor(option), plain).first.fill!.color;

      final emphasized = ChartScene();
      builderFor(option,
          emphasisTarget: EmphasisTarget.item(
            seriesIndex: 0,
            dataIndex: 0,
          )).buildInto(emphasized, const Size(400, 300));
      final emphasisColor = bandPaths(
        builderFor(option,
            emphasisTarget: EmphasisTarget.item(
              seriesIndex: 0,
              dataIndex: 0,
            )),
        emphasized,
      ).first.fill!.color;
      expect(emphasisColor, isNot(baseColor));
    });

    test('themeRiver item tooltip works even with tooltip.trigger axis', () {
      final option = riverOption(<Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[1, 1, 'A'],
      ]);
      option['tooltip'] = <String, dynamic>{'trigger': 'axis'};
      final builder = build(option);
      final point = builder.interaction!.points.first;
      final content = buildItemTooltip(
        model: builder.interaction!,
        point: point,
        option: builder.option!,
      );
      expect(content, isNotNull);
    });
  });

  group('labels', () {
    test('sparse category label anchors on the first real sample', () {
      final scene = ChartScene();
      final builder = builderFor(riverOption(<Object?>[
        <Object?>[0, 1, 'B'],
        <Object?>[3, 1, 'B'],
        <Object?>[2, 1, 'A'],
        <Object?>[3, 1, 'A'],
      ]))
        ..buildInto(scene, const Size(400, 300));
      final label = textsIn(seriesRoot(scene))
          .firstWhere((text) => text.spec.text == 'A');
      // x2 is A's first real sample; x0/x1 are zero-filled placeholder points.
      final anchorX = builder.singleAxis!.xToPixel(2);
      expect(label.offset.dx, closeTo(anchorX - 4, 1e-6));
      // Vertically centered on A's first real sample center at x2.
      final centerY = builder.interaction!.points
          .firstWhere((point) => point.dataIndex == 2)
          .pixel
          .dy;
      final height = label.measurer.measure(label.spec).height;
      expect(label.offset.dy, closeTo(centerY - height / 2, 1e-6));
    });
  });

  test('dataZoom with themeRiver warns and keeps full data', () {
    final messages = <String>[];
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) messages.add(message);
    };
    try {
      final option = riverOption(<Object?>[
        for (var i = 0; i <= 3; i++) <Object?>[i, 1, 'A'],
      ]);
      option['dataZoom'] = <Map<String, dynamic>>[
        <String, dynamic>{'type': 'slider', 'start': 0, 'end': 50},
      ];
      final builder = build(option);
      expect(builder.interaction!.points, hasLength(4));
      expect(
        messages.any(
          (message) => message.contains('singleAxis zoom is not implemented'),
        ),
        isTrue,
      );
    } finally {
      debugPrint = original;
    }
  });

  test('boundaryGap insets the river top and bottom', () {
    final scene = ChartScene();
    final builder = builderFor(riverOption(
      <Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[1, 1, 'A'],
      ],
      seriesExtra: <String, dynamic>{
        'boundaryGap': <String>['10%', '10%'],
      },
    ))
      ..buildInto(scene, const Size(400, 300));
    final band = bandPaths(builder, scene).single;
    // 300px high, 10% top and bottom -> the river takes 30..270.
    expect(band.path.getBounds().top, closeTo(30, 1e-6));
    expect(band.path.getBounds().bottom, closeTo(270, 1e-6));
  });

  test('boundaryGap defaults to 10% when omitted', () {
    final scene = ChartScene();
    final builder = builderFor(riverOption(
      <Object?>[
        <Object?>[0, 1, 'A'],
        <Object?>[1, 1, 'A'],
      ],
      seriesExtra: <String, dynamic>{'boundaryGap': null},
    ))
      ..buildInto(scene, const Size(400, 300));
    final band = bandPaths(builder, scene).single;
    expect(band.path.getBounds().top, closeTo(30, 1e-6));
    expect(band.path.getBounds().bottom, closeTo(270, 1e-6));
  });
}
