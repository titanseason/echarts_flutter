import 'dart:ui' show Rect;

import 'package:echarts_flutter/src/coord/axis_geometry.dart';
import 'package:echarts_flutter/src/coord/axis_label_layout.dart';
import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/cartesian_coord.dart';
import 'package:echarts_flutter/src/render/group_element.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/text/text_spec.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter_test/flutter_test.dart';

/// Axis geometry construction: `CartesainCoord` + `ThemeModel` -> SP1 primitive tree.
///
/// References: `.refs/echarts/src/component/axis/AxisBuilder.ts` (axis line / ticks / labels /
/// axis name), `.refs/echarts/src/component/axis/axisSplitHelper.ts` (splitArea),
/// `.refs/echarts/src/component/axis/CartesianAxisView.ts` (splitLine).
///
/// **Invariants**: child draw order is fixed as splitArea -> splitLine -> axisLine -> axisTick
/// -> labels -> name; 1px lines align to `.5` pixels; all colors come from `ThemeModel`.
void main() {
  CartesainCoord makeCoord() => CartesainCoord(
        plotRect: const Rect.fromLTWH(10, 10, 100, 100),
        xAxis: const AxisModel(
          type: AxisType.category,
          data: <String>['a', 'b', 'c'],
        ),
        yAxis: const AxisModel(type: AxisType.value, min: 0, max: 100),
        xMin: 0,
        xMax: 2,
        yMin: 0,
        yMax: 100,
      );

  test('builds axis lines, ticks and split lines', () {
    final coord = makeCoord();
    final group = AxisGeometryBuilder(coord: coord, theme: ThemeModel.light)
        .build(showSplitLine: true, showSplitArea: true);
    group.update();
    expect(group.children, isNotEmpty);
    expect(group.boundingRect.width, greaterThan(0));

    final paths = group.children.whereType<PathElement>();
    expect(paths.length, greaterThanOrEqualTo(4));
    expect(paths.every((p) => p.fill != null || p.stroke != null), isTrue);
  });

  test('axis name is rendered as text', () {
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 10, 100, 100),
      xAxis: const AxisModel(type: AxisType.category, data: <String>['a', 'b']),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 10),
      xMin: 0,
      xMax: 1,
      yMin: 0,
      yMax: 10,
    );
    final group = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      xName: 'Time',
    ).build(showSplitLine: false, showSplitArea: false);
    expect(group.children.whereType<TextElement>(), isNotEmpty);

    // Category labels are TextElements themselves, so asserting "there is text" proves nothing about the axis name:
    // the axisName must be found by id and its content checked.
    final names = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisName');
    expect(names.map((e) => e.spec.text), <String>['Time']);
  });

  test('axis names default to nameLocation end', () {
    final coord = makeCoord();
    final group = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'y',
      chartRect: const Rect.fromLTWH(0, 0, 300, 300),
    ).build(showSplitLine: false, showSplitArea: false);

    TextElement nameOf(String text) => group.children
        .whereType<TextElement>()
        .firstWhere((e) => e.id == 'axisName' && e.spec.text == text);

    final xName = nameOf('x');
    expect(xName.offset.dx, greaterThan(coord.plotRect.right));
    expect(
      xName.offset.dy,
      closeTo(coord.plotRect.bottom - xName.boundingRect.height / 2, 2),
    );
    expect(xName.transform.isIdentity(), isTrue);

    // ECharts 6.1: a y-axis end name is horizontal text at the axis top, unrotated.
    final yName = nameOf('y');
    expect(yName.offset.dy, lessThan(coord.plotRect.top));
    expect(yName.transform.isIdentity(), isTrue);
  });

  test('nameLocation start / middle move names to the ECharts anchors', () {
    CartesainCoord withLocations(String location) => CartesainCoord(
          plotRect: const Rect.fromLTWH(10, 10, 100, 100),
          xAxis: AxisModel(
            type: AxisType.category,
            data: const <String>['a', 'b', 'c'],
            nameLocation: location,
          ),
          yAxis: AxisModel(
            type: AxisType.value,
            min: 0,
            max: 100,
            nameLocation: location,
          ),
          xMin: 0,
          xMax: 2,
          yMin: 0,
          yMax: 100,
        );

    final startCoord = withLocations('start');
    final start = AxisGeometryBuilder(
      coord: startCoord,
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'y',
      chartRect: const Rect.fromLTWH(0, 0, 300, 300),
    ).build(showSplitLine: false, showSplitArea: false);
    final startX = start.children
        .whereType<TextElement>()
        .firstWhere((e) => e.id == 'axisName' && e.spec.text == 'x');
    final startY = start.children
        .whereType<TextElement>()
        .firstWhere((e) => e.id == 'axisName' && e.spec.text == 'y');
    expect(startX.offset.dx, lessThanOrEqualTo(startCoord.plotRect.left));
    expect(startY.offset.dy, greaterThan(startCoord.plotRect.bottom));
    expect(startX.transform.isIdentity(), isTrue);
    expect(startY.transform.isIdentity(), isTrue);

    final middleCoord = withLocations('middle');
    final middle = AxisGeometryBuilder(
      coord: middleCoord,
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'y',
      chartRect: const Rect.fromLTWH(0, 0, 300, 300),
    ).build(showSplitLine: false, showSplitArea: false);
    final middleX = middle.children
        .whereType<TextElement>()
        .firstWhere((e) => e.id == 'axisName' && e.spec.text == 'x');
    final middleY = middle.children
        .whereType<TextElement>()
        .firstWhere((e) => e.id == 'axisName' && e.spec.text == 'y');
    expect(middleX.offset.dy, greaterThan(middleCoord.plotRect.bottom));
    expect(middleX.transform.isIdentity(), isTrue);
    expect(middleY.offset.dx, lessThan(middleCoord.plotRect.left));
    expect(middleY.transform.isIdentity(), isFalse);
  });

  test('axis names are clamped inside a 400x300 chart rect', () {
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(24, 24, 352, 220),
      xAxis: const AxisModel(
        type: AxisType.category,
        data: <String>['a', 'b'],
        name: 'VeryLongXAxisName',
        nameLocation: 'end',
      ),
      yAxis: const AxisModel(
        type: AxisType.value,
        min: 0,
        max: 10,
        name: 'VeryLongYAxisName',
        nameLocation: 'end',
      ),
      xMin: 0,
      xMax: 1,
      yMin: 0,
      yMax: 10,
    );
    final group = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      chartRect: const Rect.fromLTWH(0, 0, 400, 300),
    ).build(showSplitLine: false, showSplitArea: false);

    final names = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisName');
    expect(names, hasLength(2));
    for (final name in names) {
      final bounds = name.boundingRect;
      expect(bounds.left, greaterThanOrEqualTo(-0.01));
      expect(bounds.top, greaterThanOrEqualTo(-0.01));
      expect(bounds.right, lessThanOrEqualTo(400.01));
      expect(bounds.bottom, lessThanOrEqualTo(300.01));
    }
  });

  test('axis name gap is honoured', () {
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 10, 100, 100),
      xAxis: const AxisModel(
        type: AxisType.category,
        data: <String>['a', 'b'],
        nameGap: 30,
      ),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 10),
      xMin: 0,
      xMax: 1,
      yMin: 0,
      yMax: 10,
    );
    final group = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      xName: 'x',
      chartRect: const Rect.fromLTWH(0, 0, 400, 300),
    ).build(showSplitLine: false, showSplitArea: false);
    final xName = group.children
        .whereType<TextElement>()
        .firstWhere((e) => e.id == 'axisName');
    expect(xName.offset.dx, greaterThan(coord.plotRect.right + 29));
  });

  test('paint order is splitArea, splitLine, axisLine, axisTick, label, name',
      () {
    final group = AxisGeometryBuilder(
      coord: makeCoord(),
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'y',
    ).build(showSplitLine: true, showSplitArea: true);

    final ids = group.children.map((e) => e.id).toList();
    int indexOf(String id) => ids.indexOf(id);

    expect(indexOf('splitArea'), greaterThanOrEqualTo(0));
    expect(indexOf('splitArea'), lessThan(indexOf('splitLine')));
    expect(indexOf('splitLine'), lessThan(indexOf('axisLine')));
    expect(indexOf('axisLine'), lessThan(indexOf('axisTick')));
    expect(indexOf('axisTick'), lessThan(indexOf('axisLabel')));
    expect(indexOf('axisLabel'), lessThan(indexOf('axisName')));
  });

  test('splitLine and splitArea flags gate their elements independently', () {
    final builder =
        AxisGeometryBuilder(coord: makeCoord(), theme: ThemeModel.light);
    int count(String id,
            {required bool showSplitLine, required bool showSplitArea}) =>
        builder
            .build(showSplitLine: showSplitLine, showSplitArea: showSplitArea)
            .children
            .where((e) => e.id == id)
            .length;

    expect(
      count('splitLine', showSplitLine: true, showSplitArea: true),
      greaterThan(0),
    );
    // Only splitLine is off; splitArea stays on: proving the two switches do not interfere.
    expect(count('splitLine', showSplitLine: false, showSplitArea: true), 0);

    expect(
      count('splitArea', showSplitLine: true, showSplitArea: true),
      greaterThan(0),
    );
    expect(count('splitArea', showSplitLine: true, showSplitArea: false), 0);

    // Turning off the grid leaves axis lines / ticks / labels unaffected.
    expect(count('axisLine', showSplitLine: false, showSplitArea: false), 2);
    expect(
      count('axisTick', showSplitLine: false, showSplitArea: false),
      greaterThan(0),
    );
    expect(
      count('axisLabel', showSplitLine: false, showSplitArea: false),
      greaterThan(0),
    );
  });

  test('per-axis split flags override the shared flags independently', () {
    final builder =
        AxisGeometryBuilder(coord: makeCoord(), theme: ThemeModel.light);

    int vertical(String id, GroupElement group) => group.children
        .whereType<PathElement>()
        .where((p) => p.id == id)
        .where((p) => p.path.getBounds().width == 0)
        .length;
    int horizontal(String id, GroupElement group) => group.children
        .whereType<PathElement>()
        .where((p) => p.id == id)
        .where((p) => p.path.getBounds().height == 0)
        .length;

    // All parameters omitted: inherits the old behavior (splitLine / splitArea both on).
    final defaults = builder.build()..update();
    expect(vertical('splitLine', defaults), greaterThan(0));
    expect(horizontal('splitLine', defaults), greaterThan(0));
    expect(
      defaults.children.where((e) => e.id == 'splitArea'),
      isNotEmpty,
    );

    // The shared switch still works; per-axis switches have higher priority.
    final xOff = builder.build(
      showSplitLine: true,
      showXSplitLine: false,
      showSplitArea: false,
    );
    expect(vertical('splitLine', xOff), 0);
    expect(horizontal('splitLine', xOff), greaterThan(0));

    final yOff = builder.build(
      showSplitLine: true,
      showYSplitLine: false,
      showSplitArea: false,
    );
    expect(vertical('splitLine', yOff), greaterThan(0));
    expect(horizontal('splitLine', yOff), 0);

    // splitArea can likewise be turned off per axis: x band width is smaller than the plotRect width.
    final area = builder.build(
      showSplitLine: false,
      showSplitArea: true,
      showXSplitArea: false,
    );
    final strips = area.children
        .whereType<PathElement>()
        .where((p) => p.id == 'splitArea');
    expect(strips, isNotEmpty);
    expect(
      strips.every((p) => p.path.getBounds().width == 100),
      isTrue,
      reason: 'the x bands are off, leaving only y bands spanning the plot width',
    );
  });

  test('band axis puts split lines/ticks on band edges and labels on centers',
      () {
    // 3 categories, plot 10..110: after ECharts `fixOnBandTicksCoords` shifts by half a band,
    // the grid lands on 4 boundaries (10 / 43.33 / 76.67 / 110), and labels stay at band centers.
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 10, 100, 100),
      xAxis: const AxisModel(
        type: AxisType.category,
        data: <String>['a', 'b', 'c'],
      ),
      yAxis: const AxisModel(type: AxisType.value, min: 0, max: 100),
      xMin: 0,
      xMax: 2,
      yMin: 0,
      yMax: 100,
    );
    final group = AxisGeometryBuilder(coord: coord, theme: ThemeModel.light)
        .build(showSplitLine: true, showSplitArea: false);

    final splitX = group.children
        .whereType<PathElement>()
        .where((p) => p.id == 'splitLine')
        .map((p) => p.path.getBounds())
        .where((r) => r.width == 0 && r.height == 100)
        .map((r) => r.left)
        .toList();
    final expected = <double>[10, 10 + 100 / 3, 10 + 200 / 3, 110];
    expect(splitX, hasLength(expected.length));
    for (var i = 0; i < expected.length; i++) {
      // Geometry positions are band boundaries, crisped to .5 at draw time (so 1px lines are solid).
      expect(
        splitX[i],
        expected[i].floorToDouble() + 0.5,
        reason: 'vertical splitLine $i should land on the bandwidth boundary ${expected[i]}',
      );
    }

    final tickX = group.children
        .whereType<PathElement>()
        .where((p) => p.id == 'axisTick')
        .map((p) => p.path.getBounds())
        .where((r) => r.width == 0)
        .map((r) => r.left)
        .toList();
    expect(tickX, hasLength(expected.length));

    // Labels still anchor at band centers: the center = the midpoint of adjacent boundaries.
    final xLabels = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        .map((e) => e.boundingRect)
        .where((r) => r.center.dx > 10 && r.center.dx < 110)
        .toList();
    expect(xLabels, hasLength(3));
    for (var i = 0; i < 3; i++) {
      final center = (expected[i] + expected[i + 1]) / 2;
      expect(xLabels[i].center.dx, closeTo(center, 1e-9));
    }
  });

  test('y band axis puts 4 descending edges on a 100px vertical plot', () {
    // 3 categories, plot 10..110: y-axis boundaries from bottom to top are 110 / 76.67 / 43.33 / 10,
    // count + 1 = 4 in total, and the pixel direction is opposite to the data direction (decreasing).
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 10, 100, 100),
      xAxis: const AxisModel(type: AxisType.value, min: 0, max: 100),
      yAxis: const AxisModel(
        type: AxisType.category,
        data: <String>['a', 'b', 'c'],
      ),
      xMin: 0,
      xMax: 100,
      yMin: 0,
      yMax: 2,
    );
    final group = AxisGeometryBuilder(coord: coord, theme: ThemeModel.light)
        .build(showSplitLine: true, showSplitArea: false);

    final splitY = group.children
        .whereType<PathElement>()
        .where((p) => p.id == 'splitLine')
        .map((p) => p.path.getBounds())
        .where((r) => r.height == 0 && r.width == 100)
        .map((r) => r.top)
        .toList();
    final expected = <double>[110, 10 + 200 / 3, 10 + 100 / 3, 10];
    expect(splitY, hasLength(expected.length));
    for (var i = 0; i < expected.length; i++) {
      expect(
        splitY[i],
        expected[i].floorToDouble() + 0.5,
        reason: 'horizontal splitLine $i should land on the bandwidth boundary ${expected[i]} (decreasing bottom-up)',
      );
    }

    // Labels are still at band centers: the midpoint of adjacent boundaries.
    final yLabels = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        .map((e) => e.boundingRect)
        .where((r) => r.right <= coord.plotRect.left)
        .toList();
    expect(yLabels, hasLength(3));
    for (var i = 0; i < 3; i++) {
      final center = (expected[i] + expected[i + 1]) / 2;
      expect(yLabels[i].center.dy, closeTo(center, 1e-9));
    }
  });

  test('showLabels: false drops labels but keeps axis names', () {
    final group = AxisGeometryBuilder(
      coord: makeCoord(),
      theme: ThemeModel.light,
      xName: 'x',
      yName: 'y',
    ).build(showSplitLine: false, showSplitArea: false, showLabels: false);

    expect(group.children.where((e) => e.id == 'axisLabel'), isEmpty);
    expect(
      group.children.whereType<TextElement>().map((e) => e.spec.text),
      <String>['x', 'y'],
    );
  });

  test('labelLayout placements drive offset and rotation', () {
    final coord = makeCoord();
    final layout = AxisLabelLayout(
      axisType: AxisType.category,
      measurer: TextMeasurer(),
      style: ThemeModel.light.textStyle,
      rotate: 45,
    );
    final group =
        AxisGeometryBuilder(coord: coord, theme: ThemeModel.light).build(
      showSplitLine: false,
      showSplitArea: false,
      labelLayout: layout,
      labelDirection: AxisDirection.left,
    );

    final labels = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        .toList();
    // Layout only applies to the x axis: 3 rotated x labels + built-in y-axis labels (unrotated).
    expect(labels, hasLength(3 + coord.yScale.ticks().length));
    final laidOut = labels.where((e) => !e.transform.isIdentity()).toList();
    // The layouter does not thin out 3 categories on a 100px band: all 3 appear.
    expect(laidOut, hasLength(3));
    expect(
      laidOut.map((e) => e.spec.text),
      <String>['a', 'b', 'c'],
    );
    // Rotation is applied via transform (around the bounding-box center), not a fake rotation field.
    expect(laidOut.every((e) => !e.transform.isIdentity()), isTrue);
    // Positions are still band centers: '(a)' anchors at the first category center.
    expect(
      laidOut.first.boundingRect.center.dx,
      closeTo(coord.xToPixel(0), 1e-9),
    );
  });

  test('labelLayout on the y axis anchors on yToPixel positions', () {
    final coord = makeCoord();
    final layout = AxisLabelLayout(
      axisType: AxisType.value,
      measurer: TextMeasurer(),
      style: ThemeModel.light.textStyle,
    );
    final group =
        AxisGeometryBuilder(coord: coord, theme: ThemeModel.light).build(
      showSplitLine: false,
      showSplitArea: false,
      labelLayout: layout,
      labelDirection: AxisDirection.up,
    );

    final yLabels = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        .map((e) => e.boundingRect)
        .where((r) => r.right <= coord.plotRect.left)
        .toList();
    final ticks = coord.yScale.ticks();
    expect(yLabels, hasLength(ticks.length));
    for (var i = 0; i < ticks.length; i++) {
      expect(
        yLabels[i].center.dy,
        closeTo(coord.yToPixel(ticks[i].value), 1e-9),
      );
    }
  });

  test('labelLayout only replaces the matching axis, the other stays built-in',
      () {
    final coord = makeCoord();
    final yTicks = coord.yScale.ticks();
    AxisLabelLayout makeLayout() => AxisLabelLayout(
          // Value axes do not thin automatically, so label counts are only exactly assertable in dual-axis cases.
          // After a 90° rotation, the bounding box's axial size is the text width (12px), less than the 20px tick
          // spacing, so first/last auto-yield does not take effect; the 45° 25px-tall bounding box does trigger it.
          axisType: AxisType.value,
          measurer: TextMeasurer(),
          style: ThemeModel.light.textStyle,
          rotate: 90,
        );
    List<TextElement> labelsOf(GroupElement group) => group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        .toList();

    // x-axis layout: x labels are rotated, y labels use built-in placement (unrotated, hugging the left axis outside).
    final xGroup =
        AxisGeometryBuilder(coord: coord, theme: ThemeModel.light).build(
      showSplitLine: false,
      showSplitArea: false,
      labelLayout: makeLayout(),
      labelDirection: AxisDirection.left,
    );
    final xLabels = labelsOf(xGroup);
    expect(xLabels, hasLength(3 + yTicks.length));
    final rotatedX = xLabels.where((e) => !e.transform.isIdentity()).toList();
    expect(rotatedX.map((e) => e.spec.text), <String>['a', 'b', 'c']);
    final builtInY = xLabels.where((e) => e.transform.isIdentity()).toList();
    expect(builtInY, hasLength(yTicks.length));
    expect(
      builtInY.every((e) => e.boundingRect.right <= coord.plotRect.left),
      isTrue,
      reason: 'y axis built-in labels should sit outside the left axis',
    );

    // y-axis layout: y labels are rotated, x labels use built-in placement (unrotated, centered in the band).
    final yGroup =
        AxisGeometryBuilder(coord: coord, theme: ThemeModel.light).build(
      showSplitLine: false,
      showSplitArea: false,
      labelLayout: makeLayout(),
      labelDirection: AxisDirection.up,
    );
    final yLabels = labelsOf(yGroup);
    final yLayoutProbe = makeLayout();
    final yPositions = <double>[
      for (final tick in yTicks) coord.yToPixel(tick.value),
    ];
    final yPlacements = yLayoutProbe.layout(
      ticks: yTicks,
      axisLength: coord.plotRect.height,
      unitSpan: (yPositions[1] - yPositions[0]).abs(),
      direction: AxisDirection.up,
      positions: yPositions,
    );
    expect(yLabels, hasLength(3 + yPlacements.length));
    expect(
      yLabels.where((e) => !e.transform.isIdentity()),
      hasLength(yPlacements.length),
    );
    final builtInX = yLabels.where((e) => e.transform.isIdentity()).toList();
    expect(builtInX.map((e) => e.spec.text), <String>['a', 'b', 'c']);
    expect(
      builtInX.every(
        (e) =>
            e.boundingRect.center.dx > coord.plotRect.left &&
            e.boundingRect.center.dx < coord.plotRect.right,
      ),
      isTrue,
      reason: 'x axis built-in labels should center on the bandwidth center inside the plot',
    );
  });

  test('labelLayout measures with its own style, not theme.textStyle', () {
    final coord = makeCoord();
    final style = ThemeModel.light.textStyle.copyWith(fontSize: 24);
    final layout = AxisLabelLayout(
      axisType: AxisType.value,
      measurer: TextMeasurer(),
      style: style,
      rotate: 30,
    );
    final group =
        AxisGeometryBuilder(coord: coord, theme: ThemeModel.light).build(
      showSplitLine: false,
      showSplitArea: false,
      labelLayout: layout,
      labelDirection: AxisDirection.left,
    );

    final labels = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel')
        // Only take layout-path x labels; built-in y-axis labels use theme styles and do not join this assertion.
        .where((e) => !e.transform.isIdentity())
        .toList();
    expect(labels, hasLength(3));
    // Measure styles match the layouter: box sizes are computed at 24px, not the theme's 12px.
    expect(labels.every((e) => e.spec.style == style), isTrue);
    final measured = TextMeasurer().measure(
      TextSpec(text: 'a', style: style),
    );
    expect(labels.first.boundingRect.height, closeTo(measured.height, 1e-9));
    // The rotation center must land on the bounding-box center from the same measurement (re-measuring must not change the basis).
    for (final label in labels) {
      expect(
        MatrixUtils.transformPoint(label.transform, label.boundingRect.center),
        offsetMoreOrLessEquals(label.boundingRect.center),
      );
    }
  });

  test('axis name falls back to AxisModel.name', () {
    final coord = CartesainCoord(
      plotRect: const Rect.fromLTWH(10, 10, 100, 100),
      xAxis: const AxisModel(
        type: AxisType.category,
        name: 'Month',
        data: <String>['a', 'b'],
      ),
      yAxis: const AxisModel(type: AxisType.value, name: 'Value', min: 0, max: 10),
      xMin: 0,
      xMax: 1,
      yMin: 0,
      yMax: 10,
    );
    final group = AxisGeometryBuilder(coord: coord, theme: ThemeModel.light)
        .build(showSplitLine: false, showSplitArea: false);
    expect(
      group.children
          .whereType<TextElement>()
          .where((e) => e.id == 'axisName')
          .map((e) => e.spec.text),
      <String>['Month', 'Value'],
    );

    // Explicit parameters win over AxisModel.name.
    final overridden = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      xName: 'x',
    ).build(showSplitLine: false, showSplitArea: false);
    expect(
      overridden.children
          .whereType<TextElement>()
          .where((e) => e.id == 'axisName')
          .map((e) => e.spec.text),
      <String>['x', 'Value'],
    );

    // An empty string means the same as null: both fall back to AxisModel.name.
    final emptyNames = AxisGeometryBuilder(
      coord: coord,
      theme: ThemeModel.light,
      xName: '',
      yName: '',
    ).build(showSplitLine: false, showSplitArea: false);
    expect(
      emptyNames.children
          .whereType<TextElement>()
          .where((e) => e.id == 'axisName')
          .map((e) => e.spec.text),
      <String>['Month', 'Value'],
    );
  });

  test('line colors come from theme and 1px lines sit on half pixels', () {
    // Use the light theme: axisLineColor(0xFF54555A) and textStyle.color(0xFF3C3C41)
    // differ, so swapped colors are detectable.
    const theme = ThemeModel.light;
    final group = AxisGeometryBuilder(coord: makeCoord(), theme: theme)
        .build(showSplitLine: true, showSplitArea: false);

    final axisLines = group.children
        .whereType<PathElement>()
        .where((p) => p.id == 'axisLine');
    final splitLines = group.children
        .whereType<PathElement>()
        .where((p) => p.id == 'splitLine');
    final ticks = group.children
        .whereType<PathElement>()
        .where((p) => p.id == 'axisTick');

    expect(axisLines, isNotEmpty);
    expect(splitLines, isNotEmpty);
    expect(ticks, isNotEmpty);
    expect(
      axisLines.every((p) => p.stroke?.color == theme.axisLineColor),
      isTrue,
    );
    expect(
      splitLines.every((p) => p.stroke?.color == theme.splitLineColor),
      isTrue,
    );
    expect(
      ticks.every((p) => p.stroke?.color == theme.axisLineColor),
      isTrue,
    );
    // Beyond color, line width must also be pinned: 1px + half-pixel alignment is what makes a "crisp 1px line".
    expect(axisLines.every((p) => p.strokeWidth == 1), isTrue);
    expect(axisLines.every((p) => p.stroke?.strokeWidth == 1), isTrue);

    final labels = group.children
        .whereType<TextElement>()
        .where((e) => e.id == 'axisLabel');
    expect(labels, isNotEmpty);
    expect(
      labels.every(
        (e) =>
            e.spec.style ==
            theme.textStyle.copyWith(
              color: theme.axisLabelColor,
            ),
      ),
      isTrue,
    );

    for (final path in [...splitLines, ...ticks, ...axisLines]) {
      final bounds = path.path.getBounds();
      // A vertical line's x and a horizontal line's y must be .5, or anti-aliasing smears a 1px line into 2px.
      final aligned = bounds.width == 0 ? bounds.left : bounds.top;
      expect(aligned - aligned.floorToDouble(), closeTo(0.5, 1e-9));
    }
  });
}
