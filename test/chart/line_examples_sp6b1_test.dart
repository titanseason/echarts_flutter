import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Rect, Size;

import 'package:echarts_flutter/src/chart/chart_builder.dart';
import 'package:echarts_flutter/src/chart/chart_model.dart';
import 'package:echarts_flutter/src/render/chart_layer.dart';
import 'package:echarts_flutter/src/render/element.dart' show Element;
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/scene.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end contract for the official LINE-11 / LINE-19 fixtures (SP6-B1).
///
/// Asserts only "the geometry / colors actually drawn", not merely "nothing threw".
void main() {
  const green = Color(0xFF008000);
  const red = Color(0xFFFF0000);

  Map<String, dynamic> loadOption(String id) =>
      jsonDecode(File('test/fixtures/line/$id.json').readAsStringSync())
          as Map<String, dynamic>;

  ChartBuilder builderFor(Map<String, dynamic> option) => ChartBuilder(
        model: ChartModel.parse(option),
        theme: ThemeModel.light,
        optionOverrides: option,
        grid: option['grid'],
      );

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

  GroupElement groupById(Element root, String id) => flatten(root)
      .whereType<GroupElement>()
      .firstWhere((group) => group.id == id);

  List<GroupElement> seriesGroups(GroupElement root) =>
      root.children.whereType<GroupElement>().toList();

  test('LINE-11 renders typed markPoint / markLine geometry and labels', () {
    final option = loadOption('LINE-11');
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(600, 400));
    final coord = builder.cartesian!;
    final plot = builder.plotRect;
    final root = seriesRoot(scene);
    final groups = seriesGroups(root);
    expect(groups, hasLength(2));

    // Highest: max / min markPoint + average markLine.
    final highest = groups[0];
    final highestPoints = pathsIn(groupById(highest, 'markPoint'));
    expect(highestPoints, hasLength(2));
    final maxPoint = coord.toPixelByIndex(2, 13); // Wed, 13
    final minPoint = coord.toPixelByIndex(6, 9); // Sun, 9
    final maxBounds = highestPoints[0].path.getBounds();
    final minBounds = highestPoints[1].path.getBounds();
    expect(maxBounds.bottom, closeTo(maxPoint.dy, 0.01));
    expect(maxPoint.dx, inInclusiveRange(maxBounds.left, maxBounds.right));
    expect(minBounds.bottom, closeTo(minPoint.dy, 0.01));
    expect(minPoint.dx, inInclusiveRange(minBounds.left, minBounds.right));
    expect(
      textsIn(groupById(highest, 'markPoint')).map((text) => text.spec.text),
      <String>['13', '9'],
    );

    final highestLine = pathsIn(groupById(highest, 'markLine'))
        .firstWhere((path) => path.stroke != null);
    final highestBounds = highestLine.path.getBounds();
    expect(highestBounds.left, closeTo(plot.left, 0.01));
    expect(highestBounds.right, closeTo(plot.right, 0.01));
    // (10+11+13+11+12+12+9)/7 = 11.142857... -> markLine precision 2 = 11.14.
    expect(highestBounds.center.dy, closeTo(coord.yToPixel(11.14), 0.01));
    expect(
      textsIn(groupById(highest, 'markLine')).single.spec.text,
      '11.14',
    );

    // Lowest: explicit xAxis / yAxis points, an average line, and a two-point statistic line.
    final lowest = groups[1];
    final lowestPoint = pathsIn(groupById(lowest, 'markPoint')).single;
    final explicit = coord.toPixel(1, -1.5);
    final lowestBounds = lowestPoint.path.getBounds();
    expect(lowestBounds.bottom, closeTo(explicit.dy, 0.01));
    expect(
        explicit.dx, inInclusiveRange(lowestBounds.left, lowestBounds.right));
    expect(
      textsIn(groupById(lowest, 'markPoint')).single.spec.text,
      '-2',
    );

    final lowestMarkPaths = pathsIn(groupById(lowest, 'markLine'));
    final lowestLines =
        lowestMarkPaths.where((path) => path.stroke != null).toList();
    expect(lowestLines, hasLength(2));
    final averageBounds = lowestLines[0].path.getBounds();
    expect(averageBounds.left, closeTo(plot.left, 0.01));
    expect(averageBounds.right, closeTo(plot.right, 0.01));
    // (1-2+2+5+3+2+0)/7 = 1.5714... -> 1.57.
    expect(averageBounds.center.dy, closeTo(coord.yToPixel(1.57), 0.01));

    // Two-point line: start x = 90% * canvas width = 540, yAxis: 'max' -> 5;
    // end type: 'max' -> the 3rd data point (Thu, 5).
    final typedBounds = lowestLines[1].path.getBounds();
    final maxDataPoint = coord.toPixelByIndex(3, 5);
    expect(typedBounds.right, closeTo(540, 0.01));
    expect(typedBounds.left, closeTo(maxDataPoint.dx, 0.01));
    expect(typedBounds.center.dy, closeTo(maxDataPoint.dy, 0.01));
    final labels = textsIn(groupById(lowest, 'markLine'))
        .map((text) => text.spec.text)
        .toList();
    expect(labels, containsAll(<String>['1.57', 'Max']));
    final maxLabel = textsIn(groupById(lowest, 'markLine'))
        .firstWhere((t) => t.spec.text == 'Max');
    // label.position: 'start' is 5px right of the segment start (540); the start hugs the plot's right edge,
    // so the label is clamped back into plotRect (series layer clipping).
    expect(maxLabel.boundingRect.right, closeTo(plot.right, 0.01));
    expect(maxLabel.boundingRect.center.dy, closeTo(maxDataPoint.dy, 0.01));

    // Default markLine endpoint symbols also count as elements: an average line = segment + circle + arrow.
    expect(
      pathsIn(groupById(highest, 'markLine'))
          .where((path) => path.stroke != null),
      hasLength(1),
    );
    final averageSymbols = pathsIn(groupById(highest, 'markLine'))
        .where((path) => path.stroke == null && path.fill != null)
        .toList();
    expect(averageSymbols, hasLength(2));
    final averageCircle = averageSymbols.firstWhere((path) {
      final bounds = path.path.getBounds();
      return (bounds.width - bounds.height).abs() < 0.01;
    });
    // Default symbolSize [8, 16] is each endpoint's [w, h]: circle takes the short side, 8.
    expect(averageCircle.path.getBounds().width, closeTo(8, 0.01));
    expect(averageCircle.path.getBounds().height, closeTo(8, 0.01));
    final averageArrow = averageSymbols.firstWhere(
      (path) => !identical(path, averageCircle),
    );
    final arrowBounds = averageArrow.path.getBounds();
    // The ECharts arrow local path is 10.67x16 (`M0 0L5.3 16L0 12L-5.3 16L0 0Z`);
    // The average line is horizontal, so endpoints rotated by -90° get a 16x10.67 bounding box.
    expect(arrowBounds.longestSide, closeTo(16, 0.01));
    expect(arrowBounds.shortestSide, closeTo(16 * 2 / 3, 0.01));
    expect(pathsIn(groupById(highest, 'markPoint')), hasLength(2));
    expect(lowestLines, hasLength(2));
    // The end has an explicit `symbol: 'circle'` (start is `none`): an 8px circle is drawn at the max data point.
    final fills = lowestMarkPaths
        .where((path) => path.stroke == null && path.fill != null)
        .toList();
    final endSymbol = fills.reduce((a, b) {
      final da = (a.path.getBounds().center - maxDataPoint).distance;
      final db = (b.path.getBounds().center - maxDataPoint).distance;
      return da <= db ? a : b;
    });
    expect(
        endSymbol.path.getBounds().center.dx, closeTo(maxDataPoint.dx, 0.01));
    expect(
        endSymbol.path.getBounds().center.dy, closeTo(maxDataPoint.dy, 0.01));
    expect(endSymbol.path.getBounds().width, greaterThan(4));
    expect(pathsIn(groupById(lowest, 'markPoint')), hasLength(1));

    // LINE-11's yAxis.axisLabel.formatter: '{value} °C' must take part in drawing / measuring.
    final background = scene.layerRoot(ChartLayer.background)!;
    expect(
      textsIn(background).map((text) => text.spec.text),
      containsAll(<String>['-3 °C', '0 °C', '15 °C']),
    );
  });

  test('LINE-19 renders markArea rectangles and piecewise segment colors', () {
    final option = loadOption('LINE-19');
    final builder = builderFor(option);
    final scene = ChartScene();
    builder.buildInto(scene, const Size(600, 400));
    final coord = builder.cartesian!;
    final plot = builder.plotRect;
    final root = seriesRoot(scene);
    final seriesGroup = seriesGroups(root).single;

    // 2 peak regions: 07:30~10:00 (indices 6~8) and 17:30~21:15 (indices 14~17).
    final area = groupById(seriesGroup, 'markArea');
    final rectangles = area.children.whereType<PathElement>().toList();
    expect(rectangles, hasLength(2));
    Rect boundsOf(PathElement path) => path.path.getBounds();
    expect(boundsOf(rectangles[0]).left, closeTo(coord.xToPixel(6), 0.01));
    expect(boundsOf(rectangles[0]).right, closeTo(coord.xToPixel(8), 0.01));
    expect(boundsOf(rectangles[1]).left, closeTo(coord.xToPixel(14), 0.01));
    expect(boundsOf(rectangles[1]).right, closeTo(coord.xToPixel(17), 0.01));
    for (final rectangle in rectangles) {
      expect(boundsOf(rectangle).top, closeTo(plot.top, 0.01));
      expect(boundsOf(rectangle).bottom, closeTo(plot.bottom, 0.01));
      // rgba(255,173,177,0.4) -> alpha 0x66.
      expect(rectangle.fill!.color, const Color(0x66FFADB1));
    }
    // markArea is drawn before the line (below the data).
    expect(seriesGroup.children.first, area);
    expect(area.hitTestEnabled, isFalse);
    expect(
      textsIn(area).map((text) => text.spec.text),
      <String>['Morning Peak', 'Evening Peak'],
    );

    // 19 segments merge by color into 5 paths:
    // 0~5 green, 6~7 red, 8~13 green, 14~16 red, 17~18 green.
    final strokes = pathsIn(seriesGroup)
        .where((path) => path.stroke != null && path.id == 'series:0')
        .toList();
    expect(strokes, hasLength(5));
    expect(
      strokes.map((path) => path.stroke!.color).toList(),
      <Color>[green, red, green, red, green],
    );
    const starts = <int>[0, 6, 8, 14, 17];
    const ends = <int>[6, 8, 14, 17, 19];
    for (var i = 0; i < strokes.length; i++) {
      expect(
        strokes[i].path.getBounds().left,
        closeTo(coord.xToPixel(starts[i]), 0.01),
        reason: 'merged path $i starts at category ${starts[i]}',
      );
      expect(
        strokes[i].path.getBounds().right,
        closeTo(coord.xToPixel(ends[i]), 0.01),
        reason: 'merged path $i ends at category ${ends[i]}',
      );
    }

    // The 20 symbols are colored by the same segment colors.
    final symbols = pathsIn(seriesGroup)
        .where((path) => path.id?.contains(':item:') ?? false)
        .toList();
    expect(symbols, hasLength(20));
    expect(
      symbols.map((symbol) => symbol.stroke!.color).toList(),
      <Color>[
        green,
        green,
        green,
        green,
        green,
        green,
        green,
        red,
        red,
        green,
        green,
        green,
        green,
        green,
        green,
        red,
        red,
        red,
        green,
        green,
      ],
    );

    // markArea is not a data item: tooltip / emphasis see only the 20 real points.
    expect(builder.interaction!.points, hasLength(20));
    expect(
      builder.interaction!.points.map((point) => point.dataIndex),
      <int>[for (var i = 0; i < 20; i++) i],
    );
    // Line vertices still land on the original coordinates (segmentation does not change geometry).
    final first = builder.interaction!.points.first;
    expect(first.pixel, coord.toPixelByIndex(0, 300));

    // LINE-19's yAxis.axisLabel.formatter: '{value} W'.
    final background = scene.layerRoot(ChartLayer.background)!;
    expect(
      textsIn(background).map((text) => text.spec.text),
      containsAll(<String>['0 W', '400 W', '800 W']),
    );
  });
}
