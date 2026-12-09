@Tags(<String>['golden'])
library;

import 'package:echarts_flutter/echarts_flutter.dart';
import 'package:flutter/material.dart' hide Element;
import 'package:flutter_test/flutter_test.dart';

/// SP2 axis geometry visual baseline: category x axis + one value y axis on each side.
///
/// The scene deliberately expresses dual y axes with "one plotRect, two `AxisGeometryBuilder`s"
/// (the right builder passes `yAxisOnRight: true`): the x axis and x grid are drawn by both builders,
/// but pixels coincide exactly, so the baseline shows no ghosting — only the two sets of y-axis labels, left and right.
///
/// The baseline locks the geometry and theme colors of the "coordinate system -> axis primitive tree -> Canvas" pipeline;
/// text measurement goes through `TextMeasurer` and is stable under `flutter_test`'s deterministic test font.
/// When changing host / Flutter version, use
/// `flutter test --update-goldens test/golden/axis_golden_test.dart` to rebuild and commit separately.
void main() {
  // Fixed scene size and plot area: any layout constant change breaks the baseline.
  const Size sceneSize = Size(400, 260);
  const Rect plotRect = Rect.fromLTWH(96, 24, 220, 170);

  testWidgets('cartesian axis golden: category x + two value y axes',
      (tester) async {
    final left = CartesainCoord(
      plotRect: plotRect,
      xAxis: const AxisModel(
        type: AxisType.category,
        data: <String>['a', 'b', 'c', 'd', 'e', 'f', 'g'],
      ),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 100),
      xMin: 0,
      xMax: 6,
      yMin: 0,
      yMax: 100,
    );
    final right = CartesainCoord(
      plotRect: plotRect,
      xAxis: left.xAxis,
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 1),
      xMin: 0,
      xMax: 6,
      yMin: 0,
      yMax: 1,
    );

    final measurer = TextMeasurer();
    final leftGroup = AxisGeometryBuilder(
      coord: left,
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'a',
      chartRect: const Rect.fromLTWH(0, 0, 400, 260),
      measurer: measurer,
    ).build(showSplitLine: true, showSplitArea: false);
    final rightGroup = AxisGeometryBuilder(
      coord: right,
      theme: ThemeModel.light,
      yName: 'b',
      yAxisOnRight: true,
      chartRect: const Rect.fromLTWH(0, 0, 400, 260),
      measurer: measurer,
    ).build(showSplitLine: true, showSplitArea: false);

    // —— Geometry assertions: without relying on pixel comparison, first pin down "what was drawn" ——
    expect(
      leftGroup.children.map((e) => e.id).toSet(),
      <String>{'splitLine', 'axisLine', 'axisTick', 'axisLabel', 'axisName'},
    );
    // splitLine = x-axis tick coordinates + y-axis ticks:
    // 7 categories -> 8 band boundaries (including both plot ends), 6 value ticks.
    final leftSplitLines =
        leftGroup.children.where((e) => e.id == 'splitLine').length;
    expect(leftSplitLines, 14);

    // Right-axis labels must all land right of the plotRect (the mirror of the left axis).
    final rightLabels = rightGroup.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel' && e.offset.dx >= plotRect.right)
        .toList();
    expect(rightLabels.length, greaterThanOrEqualTo(6));
    expect(
      rightLabels.every((e) => e.offset.dx >= plotRect.right + 8),
      isTrue,
      reason: 'right axis labels should sit outside the axis line (labelMargin)',
    );

    final scene = ChartScene();
    scene.setLayerRoot(
      ChartLayer.background,
      GroupElement()
        ..add(leftGroup)
        ..add(rightGroup),
    );

    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: sceneSize.width,
          height: sceneSize.height,
          child: RepaintBoundary(
            key: const ValueKey('axis-golden'),
            child: ChartView(scene: scene),
          ),
        ),
      ),
    ));
    await expectLater(
      find.byKey(const ValueKey('axis-golden')),
      matchesGoldenFile('goldens/axis.png'),
    );
    scene.dispose();
  });

  test('right-side y axis mirrors the left one', () {
    const rect = Rect.fromLTWH(10, 10, 100, 100);
    CartesainCoord coord(AxisModel yAxis) => CartesainCoord(
          plotRect: rect,
          xAxis: const AxisModel(
            type: AxisType.category,
            data: <String>['a', 'b', 'c'],
          ),
          yAxis: yAxis,
          xMin: 0,
          xMax: 2,
          yMin: 0,
          yMax: 10,
        );

    final left = AxisGeometryBuilder(
      coord: coord(const AxisModel(type: AxisType.value, min: 0, max: 10)),
      theme: ThemeModel.light,
      measurer: TextMeasurer(),
    ).build(showSplitLine: false, showSplitArea: false);
    final right = AxisGeometryBuilder(
      coord: coord(const AxisModel(type: AxisType.value, min: 0, max: 10)),
      theme: ThemeModel.light,
      yAxisOnRight: true,
      measurer: TextMeasurer(),
    ).build(showSplitLine: false, showSplitArea: false);

    List<TextElement> labels(GroupElement group) => group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        .toList();

    // Left axis: y labels' right edges hug the outside of the axis line (right-aligned); right axis: left edges hug the outside.
    final leftY = labels(left).where((e) => e.offset.dx < rect.left).toList();
    final rightY =
        labels(right).where((e) => e.offset.dx > rect.right).toList();
    expect(leftY, isNotEmpty);
    expect(rightY, isNotEmpty);
    for (final label in leftY) {
      expect(label.boundingRect.right, lessThanOrEqualTo(rect.left));
    }
    for (final label in rightY) {
      expect(label.offset.dx, greaterThanOrEqualTo(rect.right));
    }

    // Axis lines: the right axis's vertical line lands on the rect.right side, no longer on the left.
    // Only look at vertical lines (height > width): the bottom horizontal axis's left end is always rect.left;
    // use the path's raw bounds, not boundingRect (which expands 2.5px by the hit threshold).
    List<Rect> verticalAxisLines(GroupElement group) => group.children
        .whereType<PathElement>()
        .where((e) => e.id == 'axisLine')
        .map((e) => e.path.getBounds())
        .where((r) => r.height > r.width)
        .toList();

    final rightAxisLines = verticalAxisLines(right);
    expect(rightAxisLines, isNotEmpty);
    expect(
      rightAxisLines.every((r) => r.left > rect.center.dx),
      isTrue,
      reason: 'the right axis axisLine should sit at the right side of plotRect',
    );
    // Reference: the left axis is exactly the opposite.
    final leftAxisLines = verticalAxisLines(left);
    expect(leftAxisLines, isNotEmpty);
    expect(leftAxisLines.every((r) => r.left < rect.center.dx), isTrue);
  });
}
