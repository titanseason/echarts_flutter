import 'dart:ui' as ui;
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/symbol.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// `pictorialBar` rendering contract (covers phase-2 C2b).
///
/// **Invariants**
/// - The bar grid reuses `bar`'s [BarGrid]: `pictorialBar` only splits columns with its own kind; by default
///   `barGap: '-100%'`; category band / column width / stack baseline all match bar exactly.
/// - `symbolRepeat: true` repeats by bar length and clips to the participating length; `'fixed'` repeats by
///   `symbolBoundingData` without truncating by bar length; a number means a fixed count.
/// - `symbolClip: true` clips glyphs along the value axis to the bar length.
/// - `symbolPosition` / `symbolOffset` decide the landing point and offset of the whole glyph group.
/// - One data item registers exactly one `SeriesPoint`; repeated glyphs do not register again.
void main() {
  ChartBuilder builderFor(Map<String, dynamic> option) => ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        grid: option['grid'],
        optionOverrides: option,
      );

  ({ChartBuilder builder, ChartScene scene}) render(
    Map<String, dynamic> option, {
    Size size = const Size(500, 400),
  }) {
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, size);
    return (builder: builder, scene: scene);
  }

  GroupElement seriesGroup(ChartScene scene, int index) {
    final root = scene.layerRoot(ChartLayer.series)! as GroupElement;
    return root.children[index] as GroupElement;
  }

  /// The `pictorialBar` series group: [0] is the glyph drawing group, the rest are labels.
  GroupElement drawGroup(ChartScene scene, int index) =>
      seriesGroup(scene, index).children.first as GroupElement;

  List<PathElement> glyphsIn(Element root) {
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(glyphsIn(child));
    }
    return paths;
  }

  List<TextElement> textsIn(Element root) {
    final texts = <TextElement>[];
    if (root is TextElement) texts.add(root);
    for (final child in root.children) {
      texts.addAll(textsIn(child));
    }
    return texts;
  }

  /// Each data item's glyph group (in dataIndex order; dropped data items skipped).
  List<GroupElement> itemGroups(ChartScene scene, int seriesIndex) =>
      drawGroup(scene, seriesIndex)
          .children
          .whereType<GroupElement>()
          .toList(growable: false);

  List<Rect> glyphRects(GroupElement item) => <Rect>[
        for (final path in glyphsIn(item)) path.path.getBounds(),
      ];

  /// Find a group by id (markLine / markPoint / markArea, etc.).
  GroupElement? groupById(Element root, String id) {
    if (root is GroupElement && root.id == id) return root;
    for (final child in root.children) {
      final found = groupById(child, id);
      if (found != null) return found;
    }
    return null;
  }

  /// Paint a single [paint] onto a 500x400 canvas and read one pixel, to verify the shader color.
  Future<Color> samplePaint(
    ui.Paint paint,
    Rect rect,
    Offset point,
  ) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(rect, paint);
    final image = await recorder.endRecording().toImage(500, 400);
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

  Map<String, dynamic> verticalOption(
    List<Map<String, dynamic>> series, {
    List<String> categories = const <String>['a'],
    Map<String, dynamic>? yAxis,
  }) {
    return <String, dynamic>{
      'xAxis': <String, dynamic>{'type': 'category', 'data': categories},
      'yAxis': yAxis ?? <String, dynamic>{'type': 'value', 'max': 100},
      'series': series,
    };
  }

  group('repeat layout', () {
    test('symbolRepeat: N + symbolBoundingData fills the bar span exactly', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 8],
          'symbolRepeat': 4,
          'symbolBoundingData': 100,
          'symbolMargin': 0,
          'data': <num>[100],
        },
      ]));
      final coord = r.builder.cartesian!;
      final groups = itemGroups(r.scene, 0);
      expect(groups, hasLength(1));

      final rects = glyphRects(groups.first);
      expect(rects, hasLength(4));
      // The whole glyph group spans from the 0 baseline to the data endpoint (bounding = value):
      // base = yToPixel(0), end = yToPixel(100).
      final base = coord.yToPixel(0);
      final end = coord.yToPixel(100);
      final top = rects.map((rect) => rect.top).reduce((a, b) => a < b ? a : b);
      final bottom =
          rects.map((rect) => rect.bottom).reduce((a, b) => a > b ? a : b);
      expect(top, closeTo(end, 1e-3));
      expect(bottom, closeTo(base, 1e-3));

      // Even spacing: gaps between adjacent glyphs are exactly equal (ECharts recomputes the margin to fill).
      final sorted = rects.toList()..sort((a, b) => a.top.compareTo(b.top));
      final gaps = <double>[
        for (var i = 1; i < sorted.length; i++)
          sorted[i].top - sorted[i - 1].bottom,
      ];
      for (final gap in gaps) {
        expect(gap, closeTo(gaps.first, 1e-3));
      }
    });

    test('symbolMargin with trailing "!" shrinks the pitch (no end gap)', () {
      List<Rect> rectsFor(Object margin) {
        final r = render(verticalOption(<Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[10, 8],
            'symbolRepeat': 5,
            'symbolBoundingData': 100,
            'symbolMargin': margin,
            'data': <num>[100],
          },
        ]));
        final rects = glyphRects(itemGroups(r.scene, 0).first);
        return rects.toList()..sort((a, b) => a.top.compareTo(b.top));
      }

      final plain = rectsFor(0);
      final endGap = rectsFor('0!');
      expect(plain, hasLength(5));
      expect(endGap, hasLength(5));
      final plainPitch = plain[1].center.dy - plain[0].center.dy;
      final endGapPitch = endGap[1].center.dy - endGap[0].center.dy;
      // `!` zeroes endFix, so the pitch is smaller for the same bounding length.
      expect(endGapPitch, lessThan(plainPitch));
      // The plain form (no `!`) leaves no end gap at either end, so the glyph group exactly fills the bounding;
      // the `!` form leaves one margin at each end, making the glyph group shorter.
      final coord = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'data': <num>[100]
        },
      ])).builder.cartesian!;
      final bounding = (coord.yToPixel(100) - coord.yToPixel(0)).abs();
      expect(
        plain.last.bottom - plain.first.top,
        closeTo(bounding, 1e-3),
      );
      expect(
        endGap.last.bottom - endGap.first.top,
        lessThan(plain.last.bottom - plain.first.top),
      );
    });

    test('symbolRepeat true cuts to the bar length; "fixed" keeps bounding',
        () {
      Map<String, dynamic> option(Object repeat) => verticalOption(
            <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'pictorialBar',
                'symbol': 'rect',
                'symbolSize': <num>[10, 10],
                'symbolRepeat': repeat,
                'symbolBoundingData': 100,
                'symbolMargin': 0,
                'data': <num>[25],
              },
            ],
          );

      final auto = render(option(true));
      final fixed = render(option('fixed'));
      final coord = auto.builder.cartesian!;
      final barLength = (coord.yToPixel(25) - coord.yToPixel(0)).abs();

      double spanOf(ChartScene scene) {
        final rects = glyphRects(itemGroups(scene, 0).first);
        final top =
            rects.map((rect) => rect.top).reduce((a, b) => a < b ? a : b);
        final bottom =
            rects.map((rect) => rect.bottom).reduce((a, b) => a > b ? a : b);
        return bottom - top;
      }

      // `true`: clipped by bar length, so the glyph group does not exceed the bar + one glyph of rounding error.
      expect(spanOf(auto.scene), closeTo(barLength, 10));
      // `'fixed'`: fills by symbolBoundingData, clearly longer than the bar.
      expect(spanOf(fixed.scene), greaterThan(barLength * 2));
    });

    test('horizontal symbols repeat along the x axis', () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'max': 100},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[8, 10],
            'symbolRepeat': 5,
            'symbolBoundingData': 100,
            'symbolMargin': 0,
            'data': <num>[100],
          },
        ],
      });
      final coord = r.builder.cartesian!;
      final rects = glyphRects(itemGroups(r.scene, 0).first);
      expect(rects, hasLength(5));
      // Fills along x from 0 to 100; width stays 10 on the category axis (thickness).
      final left =
          rects.map((rect) => rect.left).reduce((a, b) => a < b ? a : b);
      final right =
          rects.map((rect) => rect.right).reduce((a, b) => a > b ? a : b);
      expect(left, closeTo(coord.xToPixel(0), 1e-6));
      expect(right, closeTo(coord.xToPixel(100), 1e-6));
      for (final rect in rects) {
        expect(rect.width, closeTo(8, 1e-6));
        expect(rect.height, closeTo(10, 1e-6));
      }
    });
  });

  group('clip and bounding', () {
    test('symbolClip clips repeated glyphs to the data length', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'symbolRepeat': 'fixed',
          'symbolBoundingData': 100,
          'symbolClip': true,
          'symbolMargin': 0,
          'data': <num>[25],
        },
      ]));
      final coord = r.builder.cartesian!;
      final group = itemGroups(r.scene, 0).first;
      final clip = group.clipRect;
      expect(clip, isNotNull);
      final base = coord.yToPixel(0);
      final end = coord.yToPixel(25);
      expect(clip!.top, closeTo(end, 1e-6));
      expect(clip.bottom, closeTo(base, 1e-6));
      // Clipping only affects the value axis: the category direction exactly covers the whole canvas (not "containing" it).
      expect(clip.left, closeTo(r.builder.chartRect.left, 1e-6));
      expect(clip.right, closeTo(r.builder.chartRect.right, 1e-6));
    });

    test('symbolBoundingData on a data item overrides the series value', () {
      final option = verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'symbolRepeat': 'fixed',
          'symbolBoundingData': 100,
          'symbolClip': true,
          'symbolMargin': 0,
          'data': <Object?>[
            <String, dynamic>{'value': 25, 'symbolBoundingData': 50},
          ],
        },
      ]);
      final r = render(option);
      final coord = r.builder.cartesian!;
      final clip = itemGroups(r.scene, 0).first.clipRect!;
      // Item-level symbolBoundingData does not affect the clip length (clipping still uses the data value 25).
      expect(clip.top, closeTo(coord.yToPixel(25), 1e-6));
      // But the glyph group spreads by the item's bounding=50: its furthest extent exceeds the clip box.
      final rects = glyphRects(itemGroups(r.scene, 0).first);
      final top = rects.map((rect) => rect.top).reduce((a, b) => a < b ? a : b);
      expect(top, closeTo(coord.yToPixel(50), 1.0));
    });

    test('min/max array boundingData picks the end along the value direction',
        () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'symbolRepeat': 'fixed',
          'symbolBoundingData': <num>[-60, 40],
          'symbolMargin': 0,
          'data': <num>[20],
        },
      ]));
      final coord = r.builder.cartesian!;
      final rects = glyphRects(itemGroups(r.scene, 0).first);
      final top = rects.map((rect) => rect.top).reduce((a, b) => a < b ? a : b);
      // A positive bar expands in the positive direction: take the +40 endpoint.
      expect(top, closeTo(coord.yToPixel(40), 1.0));
    });
  });

  group('single symbol position and offset', () {
    Rect glyphFor(String position) {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': 20,
          'symbolPosition': position,
          'data': <num>[60],
        },
      ]));
      final rects = glyphRects(itemGroups(r.scene, 0).first);
      expect(rects, hasLength(1));
      return rects.first;
    }

    test('start / end / center anchor the single glyph inside the bar', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': 20,
          'data': <num>[60],
        },
      ]));
      final coord = r.builder.cartesian!;
      final base = coord.yToPixel(0);
      final end = coord.yToPixel(60);

      final start = glyphFor('start');
      // Default start: glyphs hug the baseline, fully inside the bar.
      expect(start.bottom, closeTo(base, 1e-6));
      expect(start.top, closeTo(base - 20, 1e-6));

      final endGlyph = glyphFor('end');
      expect(endGlyph.top, closeTo(end, 1e-6));
      expect(endGlyph.bottom, closeTo(end + 20, 1e-6));

      final center = glyphFor('center');
      expect(center.center.dy, closeTo((base + end) / 2, 1e-6));
    });

    test('symbolOffset percent is relative to the glyph size', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': 20,
          'symbolPosition': 'start',
          'symbolOffset': <Object>[0, '-50%'],
          'data': <num>[60],
        },
      ]));
      final base = r.builder.cartesian!.yToPixel(0);
      final rect = glyphRects(itemGroups(r.scene, 0).first).single;
      // With start, the glyph's bottom edge hugs the baseline; 20px high, -50% = shifted up 10px.
      expect(rect.bottom, closeTo(base - 10, 1e-6));
      expect(rect.top, closeTo(base - 30, 1e-6));
    });

    test('symbolSize supports percent relative to the column width', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <String>['80%', '50%'],
          'data': <num>[60],
        },
      ]));
      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      final rect = glyphRects(itemGroups(r.scene, 0).first).first;
      // A single-column pictorialBar takes 69% of the band; 80% / 50% are relative to bar width, and height is relative to
      // |boundingLength| (bar length) when not repeating; only width is verified here.
      expect(rect.width, closeTo(band * 0.69 * 0.8, 0.01));
    });
  });

  group('symbols and style', () {
    test('per-data-item symbol and itemStyle.color are honored', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[20, 10],
          'data': <Object?>[
            <String, dynamic>{
              'value': 20,
              'symbol': 'circle',
              'itemStyle': <String, dynamic>{'color': '#ff0000'},
            },
            <String, dynamic>{
              'value': 40,
              'symbol': 'rect',
            },
          ],
        },
      ]));
      final items = itemGroups(r.scene, 0);
      expect(items, hasLength(2));
      final first = glyphsIn(items[0]).single;
      final second = glyphsIn(items[1]).single;
      // circle takes the short side as its diameter (10px); rect fills 20x10.
      expect(first.path.getBounds().width, closeTo(10, 1e-6));
      expect(second.path.getBounds().width, closeTo(20, 1e-6));
      expect(first.fill!.color, const Color(0xFFFF0000));
      expect(second.fill!.color, isNot(const Color(0xFFFF0000)));
    });

    test('path:// symbol is parsed and normalized into the symbol box', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'path://M0,0 L20,0 L20,10 L0,10 Z',
          'symbolSize': <num>[40, 40],
          'data': <num>[60],
        },
      ]));
      final rect = glyphRects(itemGroups(r.scene, 0).first).single;
      // ECharts `createSymbol` defaults to keepAspect=false: x / y scale independently,
      // so a 20x10 path placed in 40x40 becomes 40x40 (non-uniform cover).
      expect(rect.width, closeTo(40, 1e-6));
      expect(rect.height, closeTo(40, 1e-6));
    });

    test('image:// symbols are skipped with a debug warning, not drawn', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'image://data:image/png;base64,AAAA',
          'symbolSize': 20,
          'data': <num>[60, 70],
        },
      ]));
      expect(drawGroup(r.scene, 0).children, isEmpty);
      // Data items still register tooltip points (same as bar: not drawable ≠ data absent).
      expect(r.builder.interaction!.points, hasLength(2));
    });

    test('built-in symbols still behave through SymbolPath', () {
      // Regression guard: the path:// branch must not change the geometry of the 8 built-in symbols.
      const center = Offset(50, 50);
      const size = Size(20, 10);
      expect(
        SymbolPath.build('circle', center: center, size: size)
            .getBounds()
            .width,
        closeTo(10, 1e-9),
      );
      expect(
        SymbolPath.build('rect', center: center, size: size).getBounds(),
        Rect.fromCenter(center: center, width: 20, height: 10),
      );
    });
  });

  group('clip variants and model scoping', () {
    test('negative values clip along the negative pixel direction', () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[10, 10],
            'symbolRepeat': 'fixed',
            'symbolBoundingData': -100,
            'symbolClip': true,
            'symbolMargin': 0,
            'data': <num>[-50],
          },
        ],
        yAxis: <String, dynamic>{'type': 'value', 'min': -100, 'max': 0},
      ));
      final coord = r.builder.cartesian!;
      final clip = itemGroups(r.scene, 0).first.clipRect!;
      final base = coord.yToPixel(0);
      final end = coord.yToPixel(-50);
      expect(clip.top, closeTo(base, 1e-6));
      expect(clip.bottom, closeTo(end, 1e-6));
      // Glyphs overflow the clip box (bounding = -100) but are still clipped within the group.
      final rects = glyphRects(itemGroups(r.scene, 0).first);
      final bottom =
          rects.map((rect) => rect.bottom).reduce((a, b) => a > b ? a : b);
      expect(bottom, greaterThan(clip.bottom));
    });

    test('series-level clip: true clips the glyph group to the plot rect', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'clip': true,
          'data': <num>[60],
        },
      ]));
      expect(drawGroup(r.scene, 0).clipRect, r.builder.plotRect);
    });

    test('clip defaults to false (glyphs may overflow the plot rect)', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'data': <num>[60],
        },
      ]));
      expect(drawGroup(r.scene, 0).clipRect, isNull);
    });

    test('data-item symbolClip clips only that item', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'symbolRepeat': 'fixed',
          'symbolBoundingData': 100,
          'data': <Object?>[
            <String, dynamic>{'value': 25, 'symbolClip': true},
            <String, dynamic>{'value': 25},
          ],
        },
      ]));
      expect(drawGroup(r.scene, 0).clipRect, isNull);
      final groups = itemGroups(r.scene, 0);
      expect(groups, hasLength(2));
      expect(groups[0].clipRect, isNotNull);
      expect(groups[1].clipRect, isNull);
    });

    test('dataZoom filters pictorialBar items like any cartesian series', () {
      final option = <String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b', 'c', 'd'],
        },
        'yAxis': <String, dynamic>{'type': 'value'},
        'dataZoom': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'slider', 'start': 0, 'end': 40},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[10, 10],
            'data': <num>[10, 20, 30, 40],
          },
        ],
      };
      final scene = ChartScene();
      final builder = ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        grid: option['grid'],
        optionOverrides: option,
        interaction: const ChartInteractionState(zoomStart: 0, zoomEnd: 40),
      );
      builder.buildInto(scene, const Size(500, 400));
      final points = builder.interaction!.points;
      expect(points, hasLength(2));
      expect(points.map((point) => point.value), <num>[10, 20]);
      final root = scene.layerRoot(ChartLayer.series)! as GroupElement;
      final seriesGroup = root.children.single as GroupElement;
      final glyphs = glyphsIn(seriesGroup.children.first as GroupElement);
      expect(glyphs, hasLength(2));
    });

    test('dataset materializes pictorialBar data through the resolver', () {
      final r = render(<String, dynamic>{
        'dataset': <String, dynamic>{
          'source': <List<Object?>>[
            <Object?>['cat', 'val'],
            <Object?>['a', 10],
            <Object?>['b', 20],
          ],
        },
        'xAxis': <String, dynamic>{'type': 'category'},
        'yAxis': <String, dynamic>{'type': 'value'},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[10, 10],
          },
        ],
      });
      final points = r.builder.interaction!.points;
      expect(points, hasLength(2));
      expect(points.map((point) => point.value), <num>[10, 20]);
      expect(itemGroups(r.scene, 0), hasLength(2));
    });
  });

  group('symbol offsets', () {
    Rect glyphRectFor(Object? offset, {Size size = const Size(50, 100)}) {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[size.width, size.height],
          'symbolPosition': 'start',
          if (offset != null) 'symbolOffset': offset,
          'data': <num>[60],
        },
      ]));
      return glyphRects(itemGroups(r.scene, 0).first).single;
    }

    test('a scalar number offsets both dimensions', () {
      final base = glyphRectFor(null);
      final offset = glyphRectFor(-20);
      expect(offset.center.dx - base.center.dx, closeTo(-20, 1e-6));
      expect(offset.center.dy - base.center.dy, closeTo(-20, 1e-6));
    });

    test('a single-element list duplicates x into y', () {
      final base = glyphRectFor(null);
      final offset = glyphRectFor(<Object>[-20]);
      expect(offset.center.dx - base.center.dx, closeTo(-20, 1e-6));
      expect(offset.center.dy - base.center.dy, closeTo(-20, 1e-6));
    });

    test('percent offsets resolve per dimension', () {
      final base = glyphRectFor(null);
      final offset = glyphRectFor(<Object>['10%', '20%']);
      // glyph 50x100: 10% width = 5, 20% height = 20.
      expect(offset.center.dx - base.center.dx, closeTo(5, 1e-6));
      expect(offset.center.dy - base.center.dy, closeTo(20, 1e-6));
    });
  });

  group('stack / malformed / interaction', () {
    test('stacked pictorialBar starts at the previous cumulative value', () {
      final option = verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'stack': 's',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'data': <num>[10],
        },
        <String, dynamic>{
          'type': 'pictorialBar',
          'stack': 's',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'data': <num>[20],
        },
      ]);
      final r = render(option);
      final coord = r.builder.cartesian!;
      final rect = glyphRects(itemGroups(r.scene, 1).first).single;
      // The second segment starts at 10 and expands toward 30; a single glyph's start edge hugs the pixel at 10.
      expect(rect.bottom, closeTo(coord.yToPixel(10), 1e-6));
    });

    test('malformed values skip only that item', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'data': <Object?>[10, '-', null, 40],
        },
      ]));
      expect(itemGroups(r.scene, 0), hasLength(2));
      final points = r.builder.interaction!.points;
      expect(points, hasLength(2));
      expect(points.map((point) => point.dataIndex), <int>[0, 3]);
    });

    test('one SeriesPoint per item, anchored at the value end', () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'name': 'dots',
            'symbol': 'rect',
            'symbolSize': <num>[6, 4],
            'symbolRepeat': true,
            'data': <num>[30, 60],
          },
        ],
        categories: <String>['a', 'b'],
      ));
      final coord = r.builder.cartesian!;
      final points = r.builder.interaction!.points;
      expect(points, hasLength(2));
      expect(points[0].seriesType, 'pictorialBar');
      expect(points[0].seriesName, 'dots');
      expect(points[0].value, 30);
      expect(points[0].pixel.dy, closeTo(coord.yToPixel(30), 1e-6));
      expect(points[1].pixel.dy, closeTo(coord.yToPixel(60), 1e-6));
      expect(points[0].pixel.dx, closeTo(coord.xToPixel(0), 1e-6));
    });

    test('repeat glyph count is capped and logged, not unbounded', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[5, 1],
          'symbolRepeat': 1500,
          'symbolBoundingData': 100,
          'data': <num>[100],
        },
      ]));
      expect(glyphRects(itemGroups(r.scene, 0).first), hasLength(1000));
    });

    test('labels are drawn next to the glyph group', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'label': <String, dynamic>{'show': true, 'position': 'top'},
          'data': <num>[60],
        },
      ]));
      final group = seriesGroup(r.scene, 0);
      expect(group.children, hasLength(2));
      expect(group.children[1], isA<TextElement>());
      // The top label sits above the glyph (smaller y).
      final glyph = glyphRects(itemGroups(r.scene, 0).first).single;
      expect((group.children[1] as TextElement).offset.dy, lessThan(glyph.top));
    });

    test('data item label.show true works without a series label', () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[10, 10],
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'value': 10},
              <String, dynamic>{
                'value': 20,
                'label': <String, dynamic>{'show': true},
              },
              <String, dynamic>{'value': 30},
            ],
          },
        ],
        categories: const <String>['a', 'b', 'c'],
      ));
      final texts =
          seriesGroup(r.scene, 0).children.whereType<TextElement>().toList();
      expect(texts, hasLength(1));
      expect(texts.single.spec.text, '20');
    });

    test('bar and pictorialBar stacks with the same name do not cross-sum', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'stack': 's',
          'data': <num>[10],
        },
        <String, dynamic>{
          'type': 'pictorialBar',
          'stack': 's',
          'symbol': 'rect',
          'symbolSize': <num>[10, 10],
          'data': <num>[20],
        },
      ]));
      // pictorialBar stack keys carry a type prefix: they do not accumulate with same-named bars.
      expect(r.builder.model.yExtents.first.max, 20);
      final coord = r.builder.cartesian!;
      final rect = glyphRects(itemGroups(r.scene, 1).first).single;
      // Drawn from 0, not from the bar's 10.
      expect(rect.bottom, closeTo(coord.yToPixel(0), 1e-6));
    });

    test('pictorialBar does not share the bar column grid', () {
      // ECharts runs barGrid.layout separately for bar / pictorialBar; pictorialBar
      // still takes 69% of the band in a single column, and is not split into two columns by a neighboring bar series.
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10]
        },
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <String>['100%', '20%'],
          'data': <num>[30],
        },
      ]));
      final band = r.builder.cartesian!.xBandWidth!;
      final rect = glyphRects(itemGroups(r.scene, 1).first).first;
      expect(rect.width, closeTo(band * 0.69, 0.01));
    });

    test('two value axes fail explicitly instead of drawing an empty chart',
        () {
      expect(
        () => render(<String, dynamic>{
          'xAxis': <String, dynamic>{'type': 'value'},
          'yAxis': <String, dynamic>{'type': 'value'},
          'series': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'pictorialBar',
              'data': <num>[10],
            },
          ],
        }),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('gradient fill', () {
    Map<String, dynamic> gradient() => <String, dynamic>{
          'type': 'linear',
          'x': 0,
          'y': 0,
          'x2': 0,
          'y2': 1,
          'global': false,
          'colorStops': <Map<String, dynamic>>[
            <String, dynamic>{'offset': 0, 'color': '#14c8d4'},
            <String, dynamic>{'offset': 1, 'color': '#43eec6'},
          ],
        };

    test('symbolRepeat: each glyph gets its own bbox gradient', () async {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[20, 20],
          'symbolRepeat': 3,
          'symbolBoundingData': 100,
          'symbolMargin': 0,
          'itemStyle': <String, dynamic>{'color': gradient()},
          'data': <num>[100],
        },
      ]));

      final glyphPaths = glyphsIn(itemGroups(r.scene, 0).first);
      expect(glyphPaths, hasLength(3));
      expect(glyphPaths.every((path) => path.fill!.shader != null), isTrue);
      // Each repeated glyph is an independent Path; shaders are not shared, so each is generated from its own bounding box.
      expect(
        glyphPaths.map((path) => path.fill!.shader).toSet(),
        hasLength(3),
      );

      for (final glyph in glyphPaths) {
        final rect = glyph.path.getBounds();
        final top = await samplePaint(
          glyph.fill!,
          rect,
          Offset(rect.center.dx, rect.top + 1),
        );
        final bottom = await samplePaint(
          glyph.fill!,
          rect,
          Offset(rect.center.dx, rect.bottom - 1),
        );
        // Every glyph's top is stop0, not one gradient shared by the whole bar.
        expectColorClose(top, const Color(0xFF14C8D4));
        expectColorClose(bottom, const Color(0xFF43EEC6));
      }
    });

    test('radial gradient falls back to the first stop without throwing', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[20, 20],
          'itemStyle': <String, dynamic>{
            'color': <String, dynamic>{...gradient(), 'type': 'radial'},
          },
          'data': <num>[60],
        },
      ]));
      final glyph = glyphsIn(itemGroups(r.scene, 0).first).single;
      expect(glyph.fill!.shader, isNull);
      expect(glyph.fill!.color, const Color(0xFF14C8D4));
    });

    test('solid itemStyle.color stays a plain paint', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'pictorialBar',
          'symbol': 'rect',
          'symbolSize': <num>[20, 10],
          'itemStyle': <String, dynamic>{'color': '#ff0000'},
          'data': <num>[60],
        },
      ]));
      final glyph = glyphsIn(itemGroups(r.scene, 0).first).single;
      expect(glyph.fill!.shader, isNull);
      expect(glyph.fill!.color, const Color(0xFFFF0000));
    });
  });

  group('marks', () {
    test('horizontal markPoint uses the pictorialBar column and value pixel',
        () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value', 'max': 100},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[10, 10],
            'data': <num>[60],
            'markPoint': <String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'max'},
              ],
            },
          },
        ],
      });

      final coord = r.builder.cartesian!;
      final markPoint = groupById(seriesGroup(r.scene, 0), 'markPoint')!;
      final pin = glyphsIn(markPoint)
          .firstWhere((path) => path.fill != null)
          .path
          .getBounds();
      // Horizontal bar: the value axis is x (endpoint 60), the category axis is y (single column centered).
      expect(pin.center.dx, closeTo(coord.xToPixel(60), 1e-4));
      expect(pin.bottom, closeTo(coord.yToPixel(0), 1e-4));
    });

    test('markLine max/min, markPoint and markArea are wired and unclipped',
        () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'pictorialBar',
            'symbol': 'rect',
            'symbolSize': <num>[12, 4],
            'clip': true,
            'itemStyle': <String, dynamic>{'color': '#5470c6'},
            'data': <num>[142, 34, 12],
            'markLine': <String, dynamic>{
              'symbol': 'none',
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'type': 'max',
                  'label': <String, dynamic>{'formatter': 'max: {c}'},
                },
                <String, dynamic>{
                  'type': 'min',
                  'label': <String, dynamic>{'formatter': 'min: {c}'},
                },
              ],
            },
            'markPoint': <String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'max'},
              ],
            },
            'markArea': <String, dynamic>{
              'data': <List<Map<String, dynamic>>>[
                <Map<String, dynamic>>[
                  <String, dynamic>{'xAxis': 'a'},
                  <String, dynamic>{'xAxis': 'b'},
                ],
              ],
            },
          },
        ],
        categories: const <String>['a', 'b', 'c'],
        yAxis: <String, dynamic>{'type': 'value', 'max': 150},
      ));

      final coord = r.builder.cartesian!;
      final series = seriesGroup(r.scene, 0);

      final markLine = groupById(series, 'markLine');
      expect(markLine, isNotNull);
      expect(markLine!.clipRect, isNull);
      final lines =
          glyphsIn(markLine).where((path) => path.stroke != null).toList();
      expect(lines, hasLength(2));
      final ys = <double>[
        for (final line in lines) line.path.getBounds().top,
      ]..sort();
      expect(ys[0], closeTo(coord.yToPixel(142), 1e-4));
      expect(ys[1], closeTo(coord.yToPixel(12), 1e-4));
      for (final line in lines) {
        final rect = line.path.getBounds();
        expect(rect.left, closeTo(coord.plotRect.left, 1e-4));
        expect(rect.right, closeTo(coord.plotRect.right, 1e-4));
      }
      expect(
        textsIn(markLine).map((text) => text.spec.text),
        containsAll(<String>['max: 142', 'min: 12']),
      );

      final markPoint = groupById(series, 'markPoint');
      expect(markPoint, isNotNull);
      expect(markPoint!.clipRect, isNull);
      expect(
        glyphsIn(markPoint).where((path) => path.fill != null),
        isNotEmpty,
      );

      final markArea = groupById(series, 'markArea');
      expect(markArea, isNotNull);
      final glyphGroup = series.children
          .whereType<GroupElement>()
          .firstWhere((group) => group.id == null);
      // An explicit clip:true only clips the glyph group; markArea / markLine / markPoint are unaffected.
      expect(glyphGroup.clipRect, coord.plotRect);
      expect(markArea!.clipRect, isNull);
      expect(markLine.clipRect, isNull);
      expect(markPoint.clipRect, isNull);
      // markArea is drawn first (below the bar) and, like markLine / markPoint, does not hang in
      // the glyph group that gets clipped.
      expect(
        series.children.indexOf(markArea),
        lessThan(series.children.indexOf(glyphGroup)),
      );
      expect(
        glyphGroup.children
            .whereType<GroupElement>()
            .where((group) => (group.id ?? '').startsWith('mark')),
        isEmpty,
      );
    });
  });
}
