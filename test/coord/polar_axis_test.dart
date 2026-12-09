import 'dart:math' as math;

import 'package:echarts_flutter/src/coord/axis_model.dart';
import 'package:echarts_flutter/src/coord/category_scale.dart';
import 'package:echarts_flutter/src/coord/linear_scale.dart';
import 'package:echarts_flutter/src/coord/polar_axis_geometry.dart';
import 'package:echarts_flutter/src/coord/polar_coord.dart';
import 'package:echarts_flutter/src/render/path_element.dart';
import 'package:echarts_flutter/src/render/text_element.dart';
import 'package:echarts_flutter/src/text/text_measurer.dart';
import 'package:echarts_flutter/src/theme/theme_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// SP6-B3 polar mapping and axis geometry.
///
/// **Invariants**
/// - `[startAngle, endAngle]` directly decides data value -> angle; ECharts defaults
///   `startAngle: 90`, `clockwise: true` are equivalent to `[90, -270]`;
/// - Category axis `boundaryGap` uses `(i + 0.5) / count`; the first category center is not at the axis start;
/// - The radius axis supports `innerRadius` and `inverse`;
/// - Axis geometry order: splitArea -> splitLine -> axisLine -> axisTick -> axisLabel,
///   with category angle-axis splitLines drawn on band boundaries (`count + 1` lines).
void main() {
  PolarCoord build({
    double startAngle = 0,
    double? endAngle,
    bool radiusInverse = false,
    double innerRadius = 0,
    bool angleCategory = false,
    bool radiusCategory = false,
    bool angleBoundaryGap = true,
    int count = 4,
  }) {
    return PolarCoord(
      center: Offset.zero,
      radius: 100,
      innerRadius: innerRadius,
      startAngle: startAngle,
      endAngle: endAngle,
      radiusInverse: radiusInverse,
      angleBoundaryGap: angleCategory && angleBoundaryGap,
      radiusBoundaryGap: radiusCategory,
      angleScale: angleCategory
          ? CategoryScale(data: List<Object?>.generate(count, (i) => i))
          : LinearScale(min: 0, max: count),
      radiusScale: radiusCategory
          ? CategoryScale(data: List<Object?>.generate(count, (i) => i))
          : LinearScale(min: 0, max: 10),
    );
  }

  group('PolarCoord', () {
    test('startAngle / endAngle map the whole domain to a sweep', () {
      final polar = build(startAngle: 90, endAngle: -270, count: 4);
      for (final entry in <int, Offset>{
        0: const Offset(0, -100),
        1: const Offset(100, 0),
        2: const Offset(0, 100),
        3: const Offset(-100, 0),
      }.entries) {
        final point = polar.toPixel(entry.key, 10);
        expect(point.dx, closeTo(entry.value.dx, 1e-6), reason: '${entry.key}');
        expect(point.dy, closeTo(entry.value.dy, 1e-6), reason: '${entry.key}');
      }
    });

    test('angle category boundary gap centers the first band', () {
      final polar = build(
        startAngle: 90,
        endAngle: -270,
        angleCategory: true,
      );
      final first = polar.toPixel(0, 10);
      expect(first.dx, closeTo(100 * math.sqrt1_2, 1e-6));
      expect(first.dy, closeTo(-100 * math.sqrt1_2, 1e-6));
      expect(polar.angleBandWidth, closeTo(90, 1e-9));

      final second = polar.toPixel(1, 10);
      expect(second.dx, closeTo(100 * math.sqrt1_2, 1e-6));
      expect(second.dy, closeTo(100 * math.sqrt1_2, 1e-6));
    });

    test('angle category without boundaryGap reserves the last band', () {
      final polar = build(
        startAngle: 90,
        endAngle: -270,
        angleCategory: true,
        angleBoundaryGap: false,
      );
      expect(polar.angleDegrees(0), closeTo(90, 1e-9));
      expect(polar.angleDegrees(3), closeTo(-180, 1e-9));
      // Solving back: -180° corresponds to the last category.
      final point = polar.toPixel(3, 10);
      expect(polar.angleValueOfPixel(point), 3);
    });

    test('radius category bands, inner radius and inverse', () {
      final polar = build(radiusCategory: true, innerRadius: 20);
      expect(polar.radiusPixels(0), closeTo(30, 1e-9));
      expect(polar.radiusPixels(1), closeTo(50, 1e-9));
      expect(polar.radiusBandWidth, closeTo(20, 1e-9));
      expect(polar.radiusPixelsAt(0), 20);
      expect(polar.radiusPixelsAt(1), 100);

      final inverse = build(radiusInverse: true);
      expect(inverse.radiusPixels(0), closeTo(100, 1e-9));
      expect(inverse.radiusPixels(10), closeTo(0, 1e-9));
    });

    test('containsPoint clips both ring and partial angle arc', () {
      final polar = build(startAngle: 90, endAngle: 0);
      // 45° is inside the 90..0 arc.
      expect(
        polar
            .containsPoint(const Offset(50 * math.sqrt1_2, -50 * math.sqrt1_2)),
        isTrue,
      );
      // -90° is outside the arc.
      expect(polar.containsPoint(const Offset(0, 50)), isFalse);
      // Radius too large.
      expect(polar.containsPoint(const Offset(0, -101)), isFalse);
      expect(polar.containsAngle(45), isTrue);
      expect(polar.containsAngle(270), isFalse);
    });

    test('angleOfPixel / angleValueOfPixel round-trip', () {
      final polar = build(startAngle: 90, endAngle: -270);
      final point = polar.toPixel(2, 10);
      expect(polar.angleOfPixel(point), closeTo(270, 1e-6));
      expect(polar.angleValueOfPixel(point), closeTo(2, 1e-6));
    });

    test('angleValueOfPixel resolves category bands with boundaryGap', () {
      final gap = build(
        startAngle: 90,
        endAngle: -270,
        angleCategory: true,
        count: 4,
      );
      for (var i = 0; i < 4; i++) {
        final center = gap.pointAt((i + 0.5) / 4, 1);
        expect(gap.angleValueOfPixel(center), i, reason: 'center $i');
      }
      // Near a boundary, floor assigns to the left category (the old implementation solved back with (n-1) and misaligned).
      expect(gap.angleValueOfPixel(gap.pointAt(0.2499, 1)), 0);
      expect(gap.angleValueOfPixel(gap.pointAt(0.9999, 1)), 3);

      final noGap = build(
        startAngle: 90,
        endAngle: -270,
        angleCategory: true,
        angleBoundaryGap: false,
        count: 4,
      );
      expect(noGap.angleValueOfPixel(noGap.pointAt(0.75, 1)), 3);
    });
  });

  group('PolarAxisGeometryBuilder', () {
    PolarCoord geometryCoord() => PolarCoord(
          center: const Offset(200, 150),
          radius: 100,
          startAngle: 90,
          endAngle: -270,
          angleScale: CategoryScale(data: const <String>['a', 'b', 'c', 'd']),
          radiusScale: LinearScale(min: 0, max: 4),
          angleBoundaryGap: true,
        );

    test('draws split areas, split lines, axis lines, ticks and labels', () {
      final group = PolarAxisGeometryBuilder(
        coord: geometryCoord(),
        angleAxis: const AxisModel(
          type: AxisType.category,
          data: <String>['a', 'b', 'c', 'd'],
        ),
        radiusAxis: const AxisModel(type: AxisType.value),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        showAngleSplitArea: true,
        showRadiusSplitArea: true,
      ).build();

      final ids = group.children.map((element) => element.id).toList();
      expect(ids, contains('splitArea'));
      expect(ids, contains('splitLine'));
      expect(ids, contains('axisLine'));
      expect(ids, contains('axisTick'));
      expect(ids, contains('axisLabel'));

      // Draw order: all splitArea before splitLine, then axisLine / tick / label.
      final firstLine = ids.indexOf('splitLine');
      final lastArea = ids.lastIndexOf('splitArea');
      final firstAxisLine = ids.indexOf('axisLine');
      expect(lastArea, lessThan(firstLine));
      expect(firstLine, lessThan(firstAxisLine));

      // Category angle axis with 4 categories -> 5 boundaries; radius axis 0..4 -> 5 value ticks,
      // of which the radius-0 splitLine coincides with the center and is skipped -> 4 lines.
      expect(ids.where((id) => id == 'splitLine').length, 9);
      expect(ids.where((id) => id == 'axisTick').length, 10);
      // 4 category angle-axis labels + 5 numeric radius-axis labels.
      expect(ids.where((id) => id == 'axisLabel').length, 9);
      // Angle-axis outer ring + radius-axis radial lines.
      expect(ids.where((id) => id == 'axisLine').length, 2);
      // 2 angle-axis + 2 radius-axis zebra stripes.
      expect(ids.where((id) => id == 'splitArea').length, 4);
    });

    test('outer circle and labels sit at the expected radius', () {
      final group = PolarAxisGeometryBuilder(
        coord: geometryCoord(),
        angleAxis: const AxisModel(
          type: AxisType.category,
          data: <String>['a', 'b', 'c', 'd'],
        ),
        radiusAxis: const AxisModel(type: AxisType.value),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        showAngleSplitLine: false,
        showRadiusSplitLine: false,
      ).build();

      final circle = group.children
          .whereType<PathElement>()
          .firstWhere((element) => element.id == 'axisLine');
      final bounds = circle.path.getBounds();
      expect(bounds.center.dx, closeTo(200, 1e-6));
      expect(bounds.center.dy, closeTo(150, 1e-6));
      expect(bounds.width, closeTo(200, 1e-6));
      expect(bounds.height, closeTo(200, 1e-6));

      // The first angle label is in the 45° direction (outer ring + tick + margin).
      final labels = group.children.whereType<TextElement>().toList();
      final angleLabels =
          labels.where((element) => element.id == 'axisLabel').take(4).toList();
      expect(angleLabels, hasLength(4));
      final firstCenter = angleLabels.first.boundingRect.center;
      expect(firstCenter.dx, greaterThan(200));
      expect(firstCenter.dy, lessThan(150));
    });

    test('honours axis-level show switches', () {
      final group = PolarAxisGeometryBuilder(
        coord: geometryCoord(),
        angleAxis: const AxisModel(type: AxisType.category),
        radiusAxis: const AxisModel(type: AxisType.value),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        showAngleAxis: false,
        showAngleSplitLine: false,
        showRadiusSplitLine: false,
      ).build();
      final ids = group.children.map((element) => element.id).toList();
      // Radius axis 0..4 -> 5 tick labels; all 4 angle-axis category labels hidden.
      expect(ids.where((id) => id == 'axisLabel').length, 5);
      // Angle-axis outer ring + radius-axis radial lines: only the radius axis remains.
      expect(ids.where((id) => id == 'axisLine').length, 1);
      expect(ids.where((id) => id == 'axisTick').length, 5);
    });

    test('axis names: angle at the axis end, radius rotated at startAngle', () {
      final group = PolarAxisGeometryBuilder(
        coord: PolarCoord(
          center: const Offset(200, 150),
          radius: 100,
          startAngle: 90,
          endAngle: 0,
          angleScale: LinearScale(min: 0, max: 4),
          radiusScale: LinearScale(min: 0, max: 4),
        ),
        angleAxis: const AxisModel(
          type: AxisType.value,
          name: 'angle',
        ),
        radiusAxis: const AxisModel(
          type: AxisType.value,
          name: 'radius',
        ),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
      ).build();

      final names = group.children
          .whereType<TextElement>()
          .where((element) => element.id == 'axisName')
          .toList();
      expect(names, hasLength(2));
      final angleName =
          names.firstWhere((element) => element.spec.text == 'angle');
      final radiusName =
          names.firstWhere((element) => element.spec.text == 'radius');
      // Angle-axis end at 0° (straight right); the name sits outside the radius.
      expect(angleName.boundingRect.center.dx, greaterThan(300));
      expect(angleName.boundingRect.center.dy, closeTo(150, 1));
      // The radius-axis name rotates along the 90° axis line instead of lying flat.
      expect(radiusName.transform.isIdentity(), isFalse);
    });

    test('honours axisLine / axisTick / axisLabel show switches', () {
      final group = PolarAxisGeometryBuilder(
        coord: geometryCoord(),
        angleAxis: const AxisModel(type: AxisType.category),
        radiusAxis: const AxisModel(type: AxisType.value),
        theme: ThemeModel.light,
        measurer: TextMeasurer(),
        showAngleAxisLine: false,
        showRadiusAxisLine: false,
        showAngleAxisTick: false,
        showRadiusAxisTick: false,
        showAngleLabel: false,
        showRadiusLabel: false,
        showAngleSplitLine: false,
        showRadiusSplitLine: false,
      ).build();
      expect(
        group.children
            .where((element) =>
                element.id == 'axisLine' ||
                element.id == 'axisTick' ||
                element.id == 'axisLabel' ||
                element.id == 'splitLine')
            .isEmpty,
        isTrue,
      );
    });
  });
}
