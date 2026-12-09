import 'dart:ui' as ui;
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/chart/series_context.dart';
import 'package:echarts_flutter/src/interaction/interaction_state.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/series/bar_series.dart';
import 'package:echarts_flutter/src/series/fill_style.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:echarts_flutter/src/theme/theme_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// Bar chart rendering contract (SP3 Task 4).
///
/// **Invariants**
/// - Bar width comes from the `CartesainCoord` category band width (`xBandWidth` / `yBandWidth`);
///   When the band is empty (`boundaryGap: false`) it degrades to the **distance between adjacent category points**
///   `|xToPixel(1) - xToPixel(0)|`;
/// - The default side-by-side convention matches ECharts: `barGap = '10%'` (`defaultBarGap`),
///   `barCategoryGap = max(35 - columnCount * 4, 15)%`;
/// - Only bars on the **same base axis** split into columns (vertical: xAxisIndex, horizontal:
///   yAxisIndex, matching ECharts `barGrid.ts`);
/// - Multiple series in one category are grouped side by side by `barGap` / `barCategoryGap`; series sharing a `stack`
///   share one column and stack up;
/// - A stacked bar's bottom edge equals the stacked top of the previous series;
/// - `itemStyle.borderRadius` only affects the shape, not the bounding box;
/// - Horizontal bars (x axis value / y axis category) move the band to the y direction;
/// - `colorBy: 'data'` picks from the palette by dataIndex, otherwise by seriesIndex.
///
/// **Where the expected values come from**: all measured against ECharts 6.1.0 (`.refs/echarts`
/// `calcBarWidthAndOffset` with bandWidth = 100), converted, e.g.
/// single series -> `69 = 0.69 * band`, two series -> `73 / 2.1`, three series -> `77 / 3.2`.
void main() {
  ChartBuilder builderFor(
    Map<String, dynamic> option, {
    Set<int> hiddenSeries = const <int>{},
  }) {
    return ChartBuilder(
      model: ChartModel.parse(option),
      theme: ThemeModel.light,
      grid: option['grid'],
      optionOverrides: option,
      interaction: ChartInteractionState(hiddenSeries: hiddenSeries),
    );
  }

  Map<String, dynamic> verticalOption(
    List<Map<String, dynamic>> series, {
    Map<String, dynamic>? xAxis,
  }) {
    return <String, dynamic>{
      'xAxis': xAxis ??
          <String, dynamic>{
            'type': 'category',
            'data': const <String>['a', 'b', 'c'],
          },
      'yAxis': <String, dynamic>{'type': 'value'},
      'series': series,
    };
  }

  GroupElement seriesRoot(ChartScene scene) =>
      scene.layerRoot(ChartLayer.series)! as GroupElement;

  /// Root of the series layer -> one group per series.
  GroupElement groupAt(ChartScene scene, int index) =>
      seriesRoot(scene).children[index] as GroupElement;

  /// Recursively collect all paths in the element tree (a bar = a filled path).
  List<PathElement> pathsIn(Element root) {
    final paths = <PathElement>[];
    if (root is PathElement) paths.add(root);
    for (final child in root.children) {
      paths.addAll(pathsIn(child));
    }
    return paths;
  }

  /// The bar rectangles of a series (in dataIndex order).
  List<Rect> barsOf(ChartScene scene, int seriesIndex) => <Rect>[
        for (final path in pathsIn(groupAt(scene, seriesIndex)))
          path.path.getBounds()
      ];

  /// Build + render, returning the scene and builder.
  ({ChartBuilder builder, ChartScene scene}) render(
    Map<String, dynamic> option, {
    Set<int> hiddenSeries = const <int>{},
  }) {
    final builder = builderFor(option, hiddenSeries: hiddenSeries);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(400, 300));
    return (builder: builder, scene: scene);
  }

  /// Paint a single [paint] onto a 400x300 canvas and read one pixel, to verify the shader color.
  Future<Color> samplePaint(
    ui.Paint paint,
    Rect rect,
    Offset point,
  ) async {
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

  group('grouped columns', () {
    test('2 series use default barGap 10% / barCategoryGap 27%', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
      ]));

      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      // ECharts: categoryGap = max(35 - 2 * 4, 15)% = 27%,
      // autoWidth = (band - 27%) / (2 + 1 * 10%) = 0.73 / 2.1 * band.
      final width = band * 0.73 / 2.1;

      final first = barsOf(r.scene, 0);
      final second = barsOf(r.scene, 1);
      expect(first, hasLength(3));
      expect(second, hasLength(3));

      for (var i = 0; i < 3; i++) {
        final a = first[i];
        final b = second[i];
        expect(a.width, closeTo(width, 0.01));
        expect(b.width, closeTo(width, 0.01));
        // Two columns symmetric around the category center: offset = half group width - half bar width (group width = 2 bars + 1 gap).
        final center = coord.xToPixel(i);
        final offset = (width * 2.1 - width) / 2;
        expect(a.center.dx, closeTo(center - offset, 0.01));
        expect(b.center.dx, closeTo(center + offset, 0.01));
        // Adjacent bars are exactly one 10%-of-bar-width gap apart, both inside the category band.
        expect(b.left - a.right, closeTo(width * 0.1, 0.01));
        expect(a.left, greaterThan(center - band / 2));
        expect(b.right, lessThan(center + band / 2));
      }

      // Vertical extent of a bar: from the 0 baseline to the data value.
      expect(first[0].bottom, closeTo(coord.yToPixel(0), 0.01));
      expect(first[0].top, closeTo(coord.yToPixel(1), 0.01));
    });

    test('single series keeps 69% of the band (categoryGap 31%)', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        },
      ]));
      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      final bars = barsOf(r.scene, 0);
      for (var i = 0; i < 3; i++) {
        // ECharts: max(35 - 1 * 4, 15)% = 31% -> autoWidth = 0.69 * band.
        expect(bars[i].width, closeTo(band * 0.69, 0.01));
        expect(bars[i].center.dx, closeTo(coord.xToPixel(i), 0.01));
      }
    });

    test('hidden grouped series does not reserve a layout column', () {
      final option = verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
      ]);
      final r = render(option, hiddenSeries: <int>{0});
      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      final bars = pathsIn(seriesRoot(r.scene));
      expect(bars, hasLength(3));

      for (var i = 0; i < 3; i++) {
        // Only one visible bar left: defaults to 0.69 * band as a single series, and returns to the category center.
        expect(bars[i].path.getBounds().width, closeTo(band * 0.69, 0.01));
        expect(
          bars[i].path.getBounds().center.dx,
          closeTo(coord.xToPixel(i), 0.01),
        );
      }
      // Raw indices unchanged: series 0 is hidden, the visible bar's id is still series:1.
      expect(
        bars.every((bar) => bar.id?.startsWith('series:1:item:') ?? false),
        isTrue,
      );
    });

    test('3 series shrink the category gap to 23% (77 / 3.2 of the band)', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[2, 2, 2],
        },
      ]));
      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      // ECharts: categoryGap = max(35 - 3 * 4, 15)% = 23%,
      // autoWidth = (band - 23%) / (3 + 2 * 10%) = 0.77 / 3.2 * band.
      final width = band * 0.77 / 3.2;

      final groups = <List<Rect>>[
        barsOf(r.scene, 0),
        barsOf(r.scene, 1),
        barsOf(r.scene, 2),
      ];
      for (var i = 0; i < 3; i++) {
        final center = coord.xToPixel(i);
        // Three centers equally spaced: spacing = bar width * 1.1, with the middle column exactly on the category center.
        final step = width * 1.1;
        expect(groups[0][i].width, closeTo(width, 0.01));
        expect(groups[1][i].width, closeTo(width, 0.01));
        expect(groups[2][i].width, closeTo(width, 0.01));
        expect(groups[1][i].center.dx, closeTo(center, 0.01));
        expect(groups[0][i].center.dx, closeTo(center - step, 0.01));
        expect(groups[2][i].center.dx, closeTo(center + step, 0.01));
      }
    });

    test('explicit barWidth overrides the auto width (number and percent)', () {
      final percent = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barWidth': '50%',
          'data': <num>[1, 2, 3],
        },
      ]));
      final band = percent.builder.cartesian!.xBandWidth!;
      expect(
        barsOf(percent.scene, 0).first.width,
        closeTo(band * 0.5, 0.01),
      );

      final pixels = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barWidth': 24,
          'data': <num>[1, 2, 3],
        },
      ]));
      expect(barsOf(pixels.scene, 0).first.width, closeTo(24, 0.01));
    });

    test('explicit barWidth also frees its barGap from the band', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barWidth': '30%',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
      ]));
      final band = r.builder.cartesian!.xBandWidth!;
      // ECharts: the explicit column yields width + 10% * width -> 67% remains;
      // Auto column = (67% - 27%) / 1 = 10% of band.
      expect(barsOf(r.scene, 0).first.width, closeTo(band * 0.3, 0.01));
      expect(barsOf(r.scene, 1).first.width, closeTo(band * 0.1, 0.01));
    });

    test('explicit barGap is honoured (73 / 2.2 of the band)', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barGap': '20%',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
      ]));
      final band = r.builder.cartesian!.xBandWidth!;
      final width = band * 0.73 / 2.2;
      expect(barsOf(r.scene, 0).first.width, closeTo(width, 0.01));
      expect(barsOf(r.scene, 1).first.width, closeTo(width, 0.01));
      expect(
        barsOf(r.scene, 1).first.left - barsOf(r.scene, 0).first.right,
        closeTo(width * 0.2, 0.01),
      );
    });

    test('explicit barCategoryGap is honoured (70 / 2.1 of the band)', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barCategoryGap': '30%',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
      ]));
      final band = r.builder.cartesian!.xBandWidth!;
      // ECharts: (band - 30%) / (2 + 1 * 10%) = 0.70 / 2.1 * band.
      final width = band * 0.70 / 2.1;
      expect(barsOf(r.scene, 0).first.width, closeTo(width, 0.01));
      expect(barsOf(r.scene, 1).first.width, closeTo(width, 0.01));
    });

    test('barMaxWidth clamps auto widths and re-splits the remainder', () {
      final single = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barMaxWidth': 20,
          'data': <num>[1, 2, 3],
        },
      ]));
      final singleBar = barsOf(single.scene, 0).first;
      expect(singleBar.width, closeTo(20, 0.01));
      expect(
        singleBar.center.dx,
        closeTo(single.builder.cartesian!.xToPixel(0), 0.01),
      );

      // Both columns are clamped to 20: in ECharts both become fixed width, and the gap stays 10% after centering.
      final pair = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'barMaxWidth': 20,
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'barMaxWidth': 20,
          'data': <num>[3, 2, 1],
        },
      ]));
      final coord = pair.builder.cartesian!;
      final a = barsOf(pair.scene, 0).first;
      final b = barsOf(pair.scene, 1).first;
      expect(a.width, closeTo(20, 0.01));
      expect(b.width, closeTo(20, 0.01));
      // Group width = 2 * 20 + 2 = 42, center offset ±(42 - 20) / 2 = ±11.
      expect(a.center.dx, closeTo(coord.xToPixel(0) - 11, 0.01));
      expect(b.center.dx, closeTo(coord.xToPixel(0) + 11, 0.01));
    });

    test(
        'band falls back to the adjacent category distance without boundaryGap',
        () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2, 3],
          },
        ],
        xAxis: <String, dynamic>{
          'type': 'category',
          'boundaryGap': false,
          'data': const <String>['a', 'b', 'c'],
        },
      ));

      final coord = r.builder.cartesian!;
      expect(coord.xBandWidth, isNull);
      // Category points fall on both ends of the plot: spacing = side length / (category count - 1), not side length / category count.
      final step = (coord.xToPixel(1) - coord.xToPixel(0)).abs();
      expect(step, closeTo(r.builder.plotRect.width / 2, 0.01));
      expect(barsOf(r.scene, 0).first.width, closeTo(step * 0.69, 0.01));
    });
  });

  group('axis isolation', () {
    test('only a different base axis or coordinate system is excluded', () {
      // For vertical bars the base axis is the x axis: bars on other y axes with the same xAxisIndex still split into columns,
      // bars with a different xAxisIndex / non-cartesian2d bars do not.
      final base = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        },
      ]));
      final coord = base.builder.cartesian!;
      final band = coord.xBandWidth!;

      const own = SeriesModel(
        type: 'bar',
        raw: <String, dynamic>{'type': 'bar'},
        data: <Object>[1, 2, 3],
      );
      const otherXAxis = SeriesModel(
        type: 'bar',
        raw: <String, dynamic>{'type': 'bar', 'xAxisIndex': 1},
        data: <Object>[1, 2, 3],
        xAxisIndex: 1,
      );
      const otherYAxis = SeriesModel(
        type: 'bar',
        raw: <String, dynamic>{'type': 'bar', 'yAxisIndex': 1},
        data: <Object>[1, 2, 3],
        yAxisIndex: 1,
      );
      const polar = SeriesModel(
        type: 'bar',
        raw: <String, dynamic>{'type': 'bar', 'coordinateSystem': 'polar'},
        data: <Object>[1, 2, 3],
      );

      final group = const BarSeriesRenderer().build(SeriesContext(
        model: own,
        theme: ThemeModel.light,
        resolved: resolveTheme(),
        measurer: TextMeasurer(),
        plotRect: base.builder.plotRect,
        cartesian: coord,
        allSeries: const <SeriesModel>[own, otherXAxis, otherYAxis, polar],
      ));

      final bars = <Rect>[
        for (final path in pathsIn(group)) path.path.getBounds(),
      ];
      expect(bars, hasLength(3));
      // own + otherYAxis, two columns: ECharts auto width for 2 columns = band * 0.73 / 2.1.
      for (var i = 0; i < 3; i++) {
        expect(bars[i].width, closeTo(band * 0.73 / 2.1, 0.01));
      }
      // own is the first column, centered left of the category center, no longer covering the full band.
      expect(bars[0].center.dx, lessThan(coord.xToPixel(0)));
    });

    test('vertical bars on different y axes are laid out side by side', () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
        'yAxis': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'value'},
          <String, dynamic>{'type': 'value', 'position': 'right'},
        ],
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[1, 2, 3]
          },
          <String, dynamic>{
            'type': 'bar',
            'yAxisIndex': 1,
            'data': <num>[10, 20, 30],
          },
        ],
      });

      final first = barsOf(r.scene, 0);
      final second = barsOf(r.scene, 1);
      expect(first, hasLength(3));
      expect(second, hasLength(3));
      for (var i = 0; i < 3; i++) {
        // Side by side without overlap: the first column is left of the category center, the second to the right.
        expect(first[i].right, lessThanOrEqualTo(second[i].left));
      }
      expect(first.first.width, closeTo(second.first.width, 0.01));
    });

    test('explicit cartesian2d or absent coordinateSystem still count as peers',
        () {
      final base = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
        },
      ]));
      final coord = base.builder.cartesian!;
      final band = coord.xBandWidth!;

      const own = SeriesModel(
        type: 'bar',
        raw: <String, dynamic>{'type': 'bar'},
        data: <Object>[1, 2, 3],
      );
      const peer = SeriesModel(
        type: 'bar',
        raw: <String, dynamic>{
          'type': 'bar',
          'coordinateSystem': 'cartesian2d',
        },
        data: <Object>[3, 2, 1],
      );

      final group = const BarSeriesRenderer().build(SeriesContext(
        model: own,
        theme: ThemeModel.light,
        resolved: resolveTheme(),
        measurer: TextMeasurer(),
        plotRect: base.builder.plotRect,
        cartesian: coord,
        allSeries: const <SeriesModel>[own, peer],
      ));

      // Two columns -> 0.73 / 2.1 * band.
      expect(
        pathsIn(group).first.path.getBounds().width,
        closeTo(band * 0.73 / 2.1, 0.01),
      );
    });
  });

  group('stack', () {
    test('stacked bars share a column and start at the previous top', () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[3],
          },
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[2],
          },
        ],
        xAxis: <String, dynamic>{
          'type': 'category',
          'data': const <String>['a'],
        },
      ));

      final coord = r.builder.cartesian!;
      final first = barsOf(r.scene, 0).single;
      final second = barsOf(r.scene, 1).single;

      expect(first.top, closeTo(coord.yToPixel(3), 0.01));
      expect(first.bottom, closeTo(coord.yToPixel(0), 0.01));
      expect(second.top, closeTo(coord.yToPixel(5), 0.01));
      // The second bar's bottom edge = the first bar's stacked top.
      expect(second.bottom, closeTo(first.top, 0.01));
      // Same stack merges into one column: left/right edges match.
      expect(second.left, closeTo(first.left, 0.01));
      expect(second.right, closeTo(first.right, 0.01));
      // Single column (1 stack group) -> 0.69 * band.
      expect(first.width, closeTo(coord.xBandWidth! * 0.69, 0.01));
    });

    test('stack + plain group mix splits the band by column count', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'stack': 'total',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'stack': 'total',
          'data': <num>[3, 2, 1],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[2, 2, 2],
        },
      ]));
      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      // 2 columns (1 stack group + 1 standalone series) -> 0.73 / 2.1 * band.
      final width = band * 0.73 / 2.1;

      final first = barsOf(r.scene, 0);
      final second = barsOf(r.scene, 1);
      final third = barsOf(r.scene, 2);
      for (var i = 0; i < 3; i++) {
        expect(first[i].width, closeTo(width, 0.01));
        expect(third[i].width, closeTo(width, 0.01));
        // A stacked pair shares one column.
        expect(second[i].left, closeTo(first[i].left, 0.01));
        expect(second[i].right, closeTo(first[i].right, 0.01));
        // The stacked pair sits beside the standalone series, centers one bar width + one gap apart.
        expect(
          third[i].center.dx - first[i].center.dx,
          closeTo(width * 1.1, 0.01),
        );
        // The stacked pair's top edge is the sum of the two series.
        expect(first[i].bottom, closeTo(coord.yToPixel(0), 0.01));
        expect(second[i].top, closeTo(coord.yToPixel(4), 0.01));
      }
    });
  });

  group('border radius', () {
    test('rounded path keeps the rect bounds and cuts the corner', () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[5],
            'itemStyle': <String, dynamic>{'borderRadius': 6},
          },
        ],
        xAxis: <String, dynamic>{
          'type': 'category',
          'data': const <String>['a'],
        },
      ));

      final coord = r.builder.cartesian!;
      final band = coord.xBandWidth!;
      final width = band * 0.69;
      final expected = Rect.fromLTRB(
        coord.xToPixel(0) - width / 2,
        coord.yToPixel(5),
        coord.xToPixel(0) + width / 2,
        coord.yToPixel(0),
      );

      final path = pathsIn(groupAt(r.scene, 0)).single.path;
      final bounds = path.getBounds();
      expect(bounds.left, closeTo(expected.left, 0.01));
      expect(bounds.top, closeTo(expected.top, 0.01));
      expect(bounds.right, closeTo(expected.right, 0.01));
      expect(bounds.bottom, closeTo(expected.bottom, 0.01));

      // Rounded corners cut off the right-angle vertex; the center is still filled.
      expect(path.contains(expected.topLeft + const Offset(0.5, 0.5)), isFalse);
      expect(path.contains(expected.center), isTrue);
    });

    test('data item borderRadius overrides the series and keeps corner order',
        () {
      final r = render(verticalOption(
        <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'itemStyle': <String, dynamic>{'borderRadius': 4},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': 5,
                'itemStyle': <String, dynamic>{
                  'borderRadius': <num>[20, 20, 0, 0],
                },
              },
            ],
          },
        ],
        xAxis: <String, dynamic>{
          'type': 'category',
          'data': const <String>['a'],
        },
      ));

      final path = pathsIn(groupAt(r.scene, 0)).single.path;
      final rect = path.getBounds();
      // Data item [tl, tr, br, bl] = [20, 20, 0, 0]: only the top two corners are rounded.
      expect(path.contains(rect.topLeft + const Offset(1, 1)), isFalse);
      expect(path.contains(rect.topRight + const Offset(-1, 1)), isFalse);
      expect(path.contains(rect.bottomLeft + const Offset(1, -1)), isTrue);
      expect(path.contains(rect.bottomRight + const Offset(-1, -1)), isTrue);
    });
  });

  group('horizontal', () {
    test('y band drives the bar thickness and x comes from the value', () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[10, 20, 30],
          },
        ],
      });

      final coord = r.builder.cartesian!;
      final band = coord.yBandWidth!;
      final bars = barsOf(r.scene, 0);
      expect(bars, hasLength(3));

      for (var i = 0; i < 3; i++) {
        final rect = bars[i];
        expect(rect.height, closeTo(band * 0.69, 0.01));
        expect(rect.center.dy, closeTo(coord.yToPixel(i), 0.01));
        expect(rect.left, closeTo(coord.xToPixel(0), 0.01));
        expect(rect.right, closeTo(coord.xToPixel(<num>[10, 20, 30][i]), 0.01));
      }
    });

    test('stacked horizontal bars keep the top segment inside the plot', () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['a', 'b', 'c'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[1, 2, 3],
          },
          <String, dynamic>{
            'type': 'bar',
            'stack': 'total',
            'data': <num>[4, 5, 6],
          },
        ],
      });

      final coord = r.builder.cartesian!;
      final plot = r.builder.plotRect;

      // Data range covers 3+6=9; the auto value axis follows ECharts calcNiceExtent
      // expanding outward to 10, so the rightmost tick is 10 and the stacked top of 9 stays inside the plot.
      expect(r.builder.model.xExtents.single.max, 9);
      expect(coord.xScale.max, 10);
      expect(coord.xToPixel(10), closeTo(plot.right, 0.01));
      expect(coord.xToPixel(9), lessThan(plot.right));

      // The upper bar starts at the right end of the first segment; the whole segment must not stick out of the plot.
      final bottom = barsOf(r.scene, 0);
      final top = barsOf(r.scene, 1);
      expect(top, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(top[i].left, closeTo(bottom[i].right, 0.01));
        expect(top[i].right, lessThanOrEqualTo(plot.right + 0.01));
        expect(top[i].left, greaterThanOrEqualTo(plot.left - 0.01));
      }
    });

    test('{b} reads the category name from the yAxis on horizontal bars', () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['ten', 'nine', 'eight'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'data': <num>[-0.07, -0.09, 0.2],
            'label': <String, dynamic>{
              'show': true,
              'formatter': '{b}',
            },
          },
        ],
      });

      List<TextElement> textsIn(Element root) {
        final texts = <TextElement>[];
        if (root is TextElement) texts.add(root);
        for (final child in root.children) {
          texts.addAll(textsIn(child));
        }
        return texts;
      }

      expect(
        textsIn(groupAt(r.scene, 0)).map((text) => text.spec.text).toList(),
        <String>['ten', 'nine', 'eight'],
      );
    });
  });

  group('colors', () {
    test('colorBy data takes the palette per item, otherwise per series', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'colorBy': 'data',
          'data': <num>[1, 2, 3],
        },
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[3, 2, 1],
        },
      ]));

      final byData = <Color>[
        for (final bar in pathsIn(groupAt(r.scene, 0))) bar.fill!.color,
      ];
      expect(byData, ThemeModel.light.colorPalette.take(3).toList());

      final bySeries = <Color>[
        for (final bar in pathsIn(groupAt(r.scene, 1))) bar.fill!.color,
      ];
      expect(bySeries, hasLength(3));
      for (final color in bySeries) {
        expect(color, ThemeModel.light.colorPalette[1]);
      }
    });
  });

  group('background', () {
    test('showBackground paints a band-wide bar over the full value extent',
        () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'showBackground': true,
          'data': <num>[1, 2, 3],
        },
      ]));

      const background = Color(0x33B4B4B4);
      final backgrounds = pathsIn(groupAt(r.scene, 0))
          .where((path) => path.fill!.color == background)
          .toList();
      final bars = pathsIn(groupAt(r.scene, 0))
          .where((path) => path.fill!.color != background)
          .toList();
      expect(backgrounds, hasLength(3));
      expect(bars, hasLength(3));

      final plot = r.builder.plotRect;
      for (var i = 0; i < 3; i++) {
        final rect = backgrounds[i].path.getBounds();
        expect(rect.top, closeTo(plot.top, 0.01));
        expect(rect.bottom, closeTo(plot.bottom, 0.01));
        expect(rect.width, closeTo(bars[i].path.getBounds().width, 0.01));
      }
    });
  });

  group('labels and marks', () {
    List<TextElement> textsIn(Element root) {
      final texts = <TextElement>[];
      if (root is TextElement) texts.add(root);
      for (final child in root.children) {
        texts.addAll(textsIn(child));
      }
      return texts;
    }

    test('label position top sits above each bar, count matches data', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
          'label': <String, dynamic>{'show': true, 'position': 'top'},
        },
      ]));

      final bars = barsOf(r.scene, 0);
      final texts = textsIn(groupAt(r.scene, 0));
      expect(texts, hasLength(3));
      expect(
        texts.map((element) => element.spec.text).toList(),
        <String>['1', '2', '3'],
      );
      for (var i = 0; i < 3; i++) {
        expect(
            texts[i].boundingRect.center.dx, closeTo(bars[i].center.dx, 0.01));
        // The `top` text sits entirely above the bar top.
        expect(texts[i].boundingRect.bottom, closeTo(bars[i].top - 5, 0.01));
        expect(texts[i].boundingRect.bottom, lessThan(bars[i].top));
      }
    });

    test('label inside centers the text on the bar', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'itemStyle': <String, dynamic>{'color': '#123456'},
          'data': <num>[30],
          'label': <String, dynamic>{'show': true, 'position': 'inside'},
        },
      ]));

      final bar = barsOf(r.scene, 0).single;
      final text = textsIn(groupAt(r.scene, 0)).single;
      expect(text.boundingRect.center.dx, closeTo(bar.center.dx, 0.01));
      expect(text.boundingRect.center.dy, closeTo(bar.center.dy, 0.01));
      // ECharts zrender: inside labels on dark bars (lum <= 0.2) use the #ccc contrast color.
      expect(text.spec.style.color, const Color(0xFFCCCCCC));
    });

    test('explicit label color beats the contrast default', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'itemStyle': <String, dynamic>{'color': '#123456'},
          'data': <num>[30],
          'label': <String, dynamic>{
            'show': true,
            'position': 'inside',
            'color': '#abcdef',
          },
        },
      ]));
      final text = textsIn(groupAt(r.scene, 0)).single;
      expect(text.spec.style.color, const Color(0xFFABCDEF));
    });

    test('inside label uses #eee for a mid-luminance bar', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'itemStyle': <String, dynamic>{'color': '#5070DD'},
          'data': <num>[30],
          'label': <String, dynamic>{'show': true, 'position': 'inside'},
        },
      ]));
      final text = textsIn(groupAt(r.scene, 0)).single;
      expect(text.spec.style.color, const Color(0xFFEEEEEE));
    });

    test('data item label.position:right draws outside in #333', () {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{'type': 'value'},
        'yAxis': <String, dynamic>{
          'type': 'category',
          'data': const <String>['one', 'two'],
        },
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'label': <String, dynamic>{'show': true, 'formatter': '{b}'},
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': -1,
                'label': <String, dynamic>{'position': 'right'},
              },
              <String, dynamic>{'value': 1},
            ],
          },
        ],
      });
      final bars = barsOf(r.scene, 0);
      final texts = textsIn(groupAt(r.scene, 0));
      expect(texts, hasLength(2));
      // Item-level position overrides the series default inside: the text lands outside the bar's right side.
      expect(texts[0].spec.text, 'one');
      expect(texts[0].boundingRect.left, closeTo(bars[0].right + 5, 0.01));
      expect(texts[0].spec.style.color, const Color(0xFF333333));
      // Series-default inside labels still automatically use the #eee contrast color.
      expect(texts[1].spec.text, 'two');
      expect(texts[1].spec.style.color, const Color(0xFFEEEEEE));
    });

    test('label.show false draws no text', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[1, 2, 3],
          'label': <String, dynamic>{'show': false, 'position': 'top'},
        },
      ]));
      expect(textsIn(groupAt(r.scene, 0)), isEmpty);
    });

    test('data item label.show true works without a series label', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <Map<String, dynamic>>[
            <String, dynamic>{'value': 10},
            <String, dynamic>{
              'value': 20,
              'label': <String, dynamic>{'show': true},
            },
            <String, dynamic>{'value': 30},
          ],
        },
      ]));
      final texts = textsIn(groupAt(r.scene, 0));
      expect(texts, hasLength(1));
      expect(texts.single.spec.text, '20');
    });

    test('markPoint draws a pin marker and label at the coord', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'data': <num>[10, 20, 30],
          'markPoint': <String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'coord': <num>[1, 20],
                'name': 'Peak',
              },
            ],
          },
        },
      ]));

      final coord = r.builder.cartesian!;
      final markers = pathsIn(groupAt(r.scene, 0)).where((path) {
        if (path.fill == null) return false;
        final bounds = path.path.getBounds();
        // Default pin (symbolSize 50) bounding box is about 30x43.6; the bar is wider / taller,
        // so it is excluded by bounding box.
        return bounds.height > 40 &&
            bounds.height < 60 &&
            bounds.width > 25 &&
            bounds.width < 45;
      }).toList();
      expect(markers, hasLength(1));
      final marker = markers.single.path.getBounds();
      final expected = coord.toPixel(1, 20);
      expect(marker.bottom, closeTo(expected.dy, 0.01));
      expect(expected.dx, inInclusiveRange(marker.left, marker.right));
      expect(
        textsIn(groupAt(r.scene, 0)).map((element) => element.spec.text),
        contains('Peak'),
      );
    });
  });

  group('gradient fill', () {
    Map<String, dynamic> gradientOption({bool global = false}) =>
        <String, dynamic>{
          'type': 'linear',
          'x': 0,
          'y': 0,
          'x2': 0,
          'y2': 1,
          'global': global,
          'colorStops': <Map<String, dynamic>>[
            <String, dynamic>{'offset': 0, 'color': '#14c8d4'},
            <String, dynamic>{'offset': 1, 'color': '#43eec6'},
          ],
        };

    test('linear itemStyle.color uses the official PICTO-01 stops', () {
      final fill = FillStyle.parse(gradientOption())!;
      expect(fill.isGradient, isTrue);
      expect(fill.gradient!.stops, <double>[0.0, 1.0]);
      expect(fill.gradient!.colors, <Color>[
        const Color(0xFF14C8D4),
        const Color(0xFF43EEC6),
      ]);
      // `global:false`: x / y / x2 / y2 are bounding-box ratios.
      const bounds = Rect.fromLTWH(10, 20, 20, 40);
      expect(
        fill.gradient!.startFor(bounds, const Rect.fromLTWH(0, 0, 400, 300)),
        const Offset(10, 20),
      );
      expect(
        fill.gradient!.endFor(bounds, const Rect.fromLTWH(0, 0, 400, 300)),
        const Offset(10, 60),
      );
    });

    test('global:true resolves to chart pixels, not the bar bbox', () {
      final fill = FillStyle.parse(<String, dynamic>{
        ...gradientOption(global: true),
        'x2': 0,
        'y2': 150,
      })!;
      const bounds = Rect.fromLTWH(10, 20, 20, 40);
      const chart = Rect.fromLTWH(0, 0, 400, 300);
      expect(fill.gradient!.startFor(bounds, chart), const Offset(0, 0));
      expect(fill.gradient!.endFor(bounds, chart), const Offset(0, 150));
    });

    test('radial / conic gradients fall back to the first stop, no throw', () {
      for (final type in <String>['radial', 'conic']) {
        final fill = FillStyle.parse(<String, dynamic>{
          ...gradientOption(),
          'type': type,
        });
        expect(fill, isNotNull);
        expect(fill!.isGradient, isFalse);
        expect(fill.color, const Color(0xFF14C8D4));
        expect(
          fill
              .paint(
                const Rect.fromLTWH(0, 0, 10, 10),
                chartRect: const Rect.fromLTWH(0, 0, 400, 300),
              )
              .shader,
          isNull,
        );
      }
    });

    test(
        'each bar gets its own bbox shader and the official top / bottom colors',
        () async {
      final r = render(<String, dynamic>{
        'xAxis': <String, dynamic>{
          'type': 'category',
          'data': <String>['a', 'b'],
        },
        'yAxis': <String, dynamic>{'type': 'value', 'max': 100},
        'series': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'bar',
            'barWidth': 20,
            'itemStyle': <String, dynamic>{'color': gradientOption()},
            'data': <num>[80, 40],
          },
        ],
      });

      final bars = pathsIn(groupAt(r.scene, 0))
          .where((path) => path.fill != null)
          .toList();
      expect(bars, hasLength(2));
      expect(bars.every((bar) => bar.fill!.shader != null), isTrue);
      // In ECharts every bar is an independent Path; zrender builds the gradient from each one's getBoundingRect().
      expect(identical(bars[0].fill!.shader, bars[1].fill!.shader), isFalse);

      for (final bar in bars) {
        final rect = bar.path.getBounds();
        final topColor = await samplePaint(
          bar.fill!,
          rect,
          Offset(rect.center.dx, rect.top + 3),
        );
        final bottomColor = await samplePaint(
          bar.fill!,
          rect,
          Offset(rect.center.dx, rect.bottom - 4),
        );
        expectColorClose(topColor, const Color(0xFF14C8D4));
        expectColorClose(bottomColor, const Color(0xFF43EEC6));
      }
    });

    test('solid itemStyle.color keeps a plain paint (no shader)', () {
      final r = render(verticalOption(<Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'bar',
          'itemStyle': <String, dynamic>{'color': '#123456'},
          'data': <num>[30],
        },
      ]));
      final bar = pathsIn(groupAt(r.scene, 0)).single;
      expect(bar.fill!.shader, isNull);
      expect(bar.fill!.color, const Color(0xFF123456));
    });
  });
}
