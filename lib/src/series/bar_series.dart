import 'dart:math' as math;
import 'dart:ui'
    show Color, Offset, Paint, PaintingStyle, Path, Radius, RRect, Rect;

import '../chart/chart_model.dart' show SeriesModel;
import '../chart/series_context.dart';
import '../chart/visual_map.dart';
import '../coord/axis_model.dart' show AxisType;
import '../coord/category_scale.dart' show CategoryScale;
import '../coord/polar_coord.dart';
import '../geometry/polar_path.dart';
import '../interaction/emphasis.dart';
import '../interaction/interaction_id.dart';
import '../interaction/interaction_model.dart';
import '../render/element.dart' show Element;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../theme/theme_model.dart' show parseColor;

import '../util/debug_warn.dart';
import 'bar_grid.dart';
import 'fill_style.dart';
import 'mark.dart';
import 'polar_data.dart';
import 'series_label.dart';

/// The `bar` series renderer: vertical / horizontal bars, side-by-side grouping, stacking, rounded corners, background slots.
///
/// Reference implementation (local gitignored copy `.refs/echarts`):
/// - `src/layout/barGrid.ts` (`calcBarWidthAndOffset`: category bandwidth → per-column bar width / offset)
/// - `src/chart/bar/BarView.ts` (`showBackground` full-axis background, `itemStyle.borderRadius`)
///
/// **Invariants**
/// - Bar width is derived only from category bandwidth: `xBandWidth` (vertical) / `yBandWidth` (horizontal); when both are empty (`boundaryGap: false`) it degrades to the **adjacent category pixel spacing** `|xToPixel(1) - xToPixel(0)|` (y for horizontal), i.e. the `plotRect` side length / `(category count - 1)`. Point spacing must be used, not `side length / category count`: the latter is a different quantity from category point geometry and makes bandwidth smaller by `(count - 1) / count`.
/// - `bar` series on the same base axis are grouped by `stack` into "columns": same-`stack` series share one column and stack upward, different `stack`s (including no stack) each get their own side-by-side column. Column count and neighbor info come from [SeriesContext.allSeries] (**visible series only**, legend-hidden items take no column); empty degrades to a single column.
/// - "Same base axis" aligns with ECharts `barGrid.ts#eachSeriesOnAxisOnKey(baseAxis)`: vertical bars only require the same `xAxisIndex`, horizontal bars only the same `yAxisIndex`; `coordinateSystem` (default `cartesian2d`) must also match. Vertical bars on multiple y axes therefore share the same x base axis and split into side-by-side columns instead of covering each other over the whole bandwidth.
/// - The within-category side-by-side rule matches the ECharts default: `barGap` takes `BaseBarSeries.defaultOption.defaultBarGap = '10%'` (of bar width), `barCategoryGap` takes `barGrid.ts`'s `max(35 - column count * 4, 15)%` (of bandwidth); an explicit `barWidth` wins, and `barMaxWidth` clamps both automatic and explicit widths.
/// - A stacked bar's start = [SeriesContext.stackBase]'s accumulated value at the same dataIndex (`null` counts as 0), end = start + this series' value; accumulation itself is `ChartBuilder`'s job, this class only reads.
/// - Vertical bars' height runs from 0 / stack baseline to the accumulated value; horizontal bars' length runs from 0 to the accumulated value.
/// - `showBackground` background slots span the whole `plotRect` along the numeric axis, drawn only within the category band of the same width / height as the bar (`BarView.createBackgroundShape`).
///
/// **Known deviations**
/// - When taking `barGap` / `barCategoryGap`, the **last declared** bar series wins (same as ECharts), but `defaultBarGap` and `barMinWidth` are unsupported.
/// - **Two numeric axes are unsupported**: when `x` / `y` are both `value` axes there is no category bandwidth; ECharts derives bandwidth from the minimum spacing of adjacent data (`calcBandWidth`), which this implementation does not support — it throws [UnsupportedError] directly (a release build will not silently draw an empty chart either).
/// - The normal state does not support `itemStyle.borderColor` / `borderWidth`, `barMinWidth`, or `large` mode; bars are fill-only. The emphasis state can add borders via SP5.
/// - Polar bars support `barMinHeight` (radial minimum thickness) and `barMinAngle` (circumferential minimum angle, degrees); cartesian bars' `barMinHeight` is still unimplemented (see `SUPPORT.md`).
/// - Labels support the main value / `label.formatter` single-line templates; with `label.rich` configured, the rich-text subset applies (`SUPPORT.md`), still without rotation, avoidance, or overflow truncation (positions in `SUPPORT.md` §7.6).
/// - `borderRadius` supports numbers and number arrays (`[uniform]` / `[tl, tr]` / `[tl, tr, br]` / four corners in CSS order), with corner radii clamped to `min(width, height) / 2`.
/// - `itemStyle.color` supports ECharts linear gradient objects (`type:'linear'`): `global:false` uses each bar's own bounding box (zrender `createLinearGradient` rule), `global:true` uses the whole canvas; radial / conic logs one line and falls back to the first color.
class BarSeriesRenderer extends SeriesRenderer {
  /// Creates the renderer; stateless, shareable across frames.
  const BarSeriesRenderer();

  /// The ECharts default bar gap: `BaseBarSeries.defaultOption.defaultBarGap = '10%'`
  /// (`barGrid.ts` uses it to initialize `barGapOption`), as a fraction of bar width.
  ///
  /// The shared implementation is in [BarGrid.defaultBarGapRatio] (`pictorialBar` reuses the same grid).
  static const double defaultBarGapRatio = BarGrid.defaultBarGapRatio;

  /// The ECharts default `barCategoryGap` index: `max(35 - column count * 4, 15)%`.
  static const double defaultBarCategoryGapBase =
      BarGrid.defaultBarCategoryGapBase;

  /// The percentage points the default `barCategoryGap` narrows by per extra column.
  static const double defaultBarCategoryGapStep =
      BarGrid.defaultBarCategoryGapStep;

  /// The lower bound of the default `barCategoryGap` (percentage points).
  static const double defaultBarCategoryGapMin =
      BarGrid.defaultBarCategoryGapMin;

  /// The polar bar default `barGap`: `barPolar.ts`'s `'30%'` (of bar width).
  static const double defaultPolarBarGapRatio = BarGrid.defaultPolarBarGapRatio;

  /// The polar bar default `barCategoryGap`: `barPolar.ts`'s `'20%'` (of bandwidth).
  static const double defaultPolarBarCategoryGapRatio =
      BarGrid.defaultPolarBarCategoryGapRatio;

  /// The ECharts `backgroundStyle.color` default `rgba(180, 180, 180, 0.2)`.
  static const Color defaultBackgroundColor = Color(0x33B4B4B4);

  @override
  GroupElement build(SeriesContext context) {
    final group = GroupElement();
    final polar = context.polar;
    if (polar != null) return _buildPolar(context, polar);

    final coord = context.cartesian;
    if (coord == null) return group;
    // Data geometry is clipped to the plot area; labels / marks are unclipped sibling nodes.
    final dataGroup = GroupElement()..clipRect = coord.plotRect;

    if (PiecewiseVisualMap.fromOption(
          context.option?['visualMap'],
          seriesIndex: context.seriesIndex,
          series: context.option?['series'],
        ) !=
        null) {
      debugWarn(
        'bar series does not implement piecewise visualMap coloring; '
        'bars keep their series / itemStyle colors.',
        key: 'bar.piecewise',
      );
    }
    // Continuous visualMap: per item, take the source value by its own `dimension` (default main value / last dimension); multiple maps' colors / opacities stack in declaration order (later declarations override the same channel), with higher priority than itemStyle (measured in ECharts: visualMap overrides itemStyle).
    final visualMap = VisualMapChannelResolver.forSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      series: context.option?['series'],
    );

    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final explicitFill = _explicitFill(context);
    final areaColor =
        explicitFill?.color ?? context.resolved.colorAt(context.paletteSlot);
    final areas = MarkBuilder.buildSeriesAreas(
      context: context,
      coord: coord,
      color: areaColor,
    );
    if (areas != null) {
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          areas,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(areas);
    }
    // markArea draws before bars; dataGroup hangs after it.
    group.add(dataGroup);

    // Known limitation (SP3): bar width can only be derived from category bandwidth. When x / y are both value axes, ECharts derives bandwidth from the minimum spacing of adjacent data (`calcBandWidth`), which this implementation does not support — it must fail explicitly and must not silently draw an empty chart that makes people think the data is wrong. Use `UnsupportedError` rather than `assert`: release builds strip asserts entirely, and a silent empty chart is the hardest to debug.
    if (coord.xAxis.type != AxisType.category &&
        coord.yAxis.type != AxisType.category) {
      throw UnsupportedError(
        'BarSeriesRenderer needs one category base axis; both value axes '
        '(x=${coord.xAxis.type}, y=${coord.yAxis.type}) are not supported '
        '(ECharts derives the band from data gaps, this renderer does not).',
      );
    }

    final horizontal = BarGrid.isHorizontal(coord);
    final bandWidth = BarGrid.bandWidth(context, coord, horizontal);
    if (bandWidth == null || bandWidth <= 0) return group;

    final column = BarGrid.columnLayout(context, bandWidth, horizontal);
    if (column.width <= 0) return group;

    final values = context.model.numericValues;
    final showBackground = context.model.raw['showBackground'] == true;
    final backgroundPaint = showBackground ? _backgroundPaint(context) : null;
    final radii = _borderRadii(context);

    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      if (value == null) continue;
      final start = BarGrid.stackStart(context, i);
      final end = start + value;

      final rect = horizontal
          ? BarGrid.horizontalRect(coord, column, i, start, end)
          : BarGrid.verticalRect(coord, column, i, start, end);

      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(1, progress) ?? 1.0);
      if (backgroundPaint != null) {
        dataGroup.add(
          PathElement(
            path: _roundedPath(_backgroundRect(context, horizontal, rect)),
            fill: backgroundPaint,
          )
            ..opacity = context.emphasisBlursDecorations
                ? (config?.blurOpacityAt(1, progress) ?? 1.0)
                : 1.0
            ..hitTestEnabled = false,
        );
      }

      final itemStyle = _itemStyleOf(context, i);
      final itemFill = FillStyle.parse(
        itemStyle?['color'],
        key: 'bar.itemStyle.color',
      );
      final visual = visualMap?.resolve(
        (map) => context.model.datasetValueAt(i, map.dimensionToken),
        fallbackColors: context.resolved.gradientColor,
        rounded: true,
      );
      // Continuous visualMap overrides itemStyle (the measured ECharts rule); gradient objects participate in tooltip / labels / marks by first color, while the bar body still uses the shader.
      final visualColor = visual?.color;
      final baseFill = visualColor != null
          ? FillStyle.solid(visualColor)
          : itemFill ??
              explicitFill ??
              FillStyle.solid(_paletteColor(context, i));
      final color = baseFill.color;
      final FillStyle drawFill;
      if (emph == null) {
        drawFill = baseFill;
      } else {
        drawFill =
            baseFill.mapColors((Color stop) => emph.fillAt(stop, progress));
      }
      final itemRadii = _itemBorderRadii(context, i) ?? radii;
      final strokeWidth = emph == null ? 0.0 : emph.borderWidthAt(0, progress);
      final stroke = emph?.borderColor != null && strokeWidth > 0
          ? (Paint()
            ..color = emph!.borderColor!.withOpacity(progress)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth)
          : null;
      dataGroup.add(
        PathElement(
          id: seriesItemId(context.seriesIndex, i),
          path: _roundedPath(rect, itemRadii),
          fill: drawFill.paint(rect, chartRect: context.chartRect),
          stroke: stroke,
          strokeWidth: strokeWidth,
        )..opacity = opacity * (visual?.opacity ?? 1.0),
      );
      // The tooltip marker always takes the normal color; emphasis only changes the paint.
      _registerPoint(
        context,
        dataIndex: i,
        rect: rect,
        horizontal: horizontal,
        value: value,
        color: color,
      );

      final label = _labelOf(context, i, rect, backgroundColor: color);
      if (label != null) {
        if (state == EmphasisState.blur) {
          label.opacity = config?.blurOpacityAt(1, progress) ?? 1.0;
        }
        // Data labels belong to data items: with `label.position: 'top'` etc. landing outside the bar, they can still be hovered.
        label.id = seriesItemId(context.seriesIndex, i);
        group.add(label);
      }
    }

    final marks = MarkBuilder.buildSeriesMarks(
      context: context,
      coord: coord,
      color:
          explicitFill?.color ?? context.resolved.colorAt(context.paletteSlot),
    );
    if (marks != null) {
      // markLine / markPoint have no item id; hit testing goes to the underlying primitives; blur follows the series.
      marks.hitTestEnabled = false;
      if (context.emphasisBlursDecorations) {
        MarkBuilder.applyBlur(
          marks,
          config?.blurOpacityAt(1, progress) ?? 1,
        );
      }
      group.add(marks);
    }
    return group;
  }

  /// Polar bars (SP6-B3).
  ///
  /// Two shapes (ECharts `barPolar.ts`):
  /// - Angle axis category + radius axis value: **radial bars**, extending inward/outward from the radius value end, with angles occupying one category bandwidth column;
  /// - Radius axis category + angle axis value: **circumferential bars**, sweeping angles within a fixed radius band.
  ///
  /// Two value axes / two category axes both fail explicitly: with no unique category base axis, bar width cannot be derived from bandwidth (same rule as the cartesian bar's `UnsupportedError`).
  GroupElement _buildPolar(SeriesContext context, PolarCoord polar) {
    final group = GroupElement();
    final angleCategory = polar.angleScale is CategoryScale;
    final radiusCategory = polar.radiusScale is CategoryScale;
    if (angleCategory == radiusCategory) {
      throw UnsupportedError(
        'BarSeriesRenderer on polar needs exactly one category axis '
        '(angleAxis or radiusAxis); got angle=${angleCategory ? 'category' : 'value'}, '
        'radius=${radiusCategory ? 'category' : 'value'}.',
      );
    }
    if (PiecewiseVisualMap.fromOption(
          context.option?['visualMap'],
          seriesIndex: context.seriesIndex,
          series: context.option?['series'],
        ) !=
        null) {
      debugWarn(
        'bar piecewise visualMap is not implemented on polar; bars keep the '
        'series / itemStyle color.',
        key: 'bar.polarPiecewise',
      );
    }
    // Continuous visualMap uses the same rule as cartesian bars (polar does not support dataset, so `dimension` only parses by row component); multiple maps stack in declaration order the same way.
    final visualMap = VisualMapChannelResolver.forSeries(
      context.option?['visualMap'],
      seriesIndex: context.seriesIndex,
      rangeAt: context.visualRangeAt,
      series: context.option?['series'],
    );
    final raw = context.model.raw;
    if (raw.containsKey('markPoint') ||
        raw.containsKey('markLine') ||
        raw.containsKey('markArea')) {
      debugWarn(
        'markPoint / markLine / markArea are not implemented on polar bars; '
        'the marks were skipped.',
        key: 'bar.polarMarks',
      );
    }
    if (_borderRadii(context).isNotEmpty || raw['roundCap'] == true) {
      debugWarn(
        'bar borderRadius / roundCap are not implemented on polar; sectors '
        'are drawn with sharp corners.',
        key: 'bar.polarRoundCap',
      );
    }

    final radial = angleCategory;
    final count = radial
        ? (polar.angleScale as CategoryScale).count
        : (polar.radiusScale as CategoryScale).count;
    if (count <= 0) return group;
    final bandWidth = radial
        ? (polar.angleBandWidth ?? polar.angleSpan.abs() / count)
        : (polar.radiusBandWidth ?? (polar.radius - polar.innerRadius) / count);
    if (!bandWidth.isFinite || bandWidth <= 0) return group;

    final bars = _polarBarSiblings(context, radial);
    final column = BarGrid.polarColumnLayout(context, bars, bandWidth);
    if (column.width <= 0) return group;
    if (context.model.data.length > count) {
      debugWarn(
        'polar bar data has ${context.model.data.length} items but the '
        'category axis has $count categories; extra items were not drawn.',
        key: 'bar.polarCategoryOverflow',
      );
    }

    final emphasis = context.emphasis;
    final config = emphasis?.config;
    final progress = emphasis?.t ?? 0;
    final explicitFill = _explicitFill(context);
    final showBackground = raw['showBackground'] == true;
    final backgroundPaint = showBackground ? _backgroundPaint(context) : null;
    final sign = polar.angleSpan.sign;
    final reader =
        PolarDataReader(context, polarAxisRoleOf(polar), coord: polar);
    final barMinHeight = _asDouble(raw['barMinHeight']) ?? 0;
    final barMinAngle = _asDouble(raw['barMinAngle']) ?? 0;

    for (var i = 0; i < reader.length; i++) {
      if (i >= count) break;
      final data = reader.at(i);
      if (data == null) continue;
      // ECharts bar draws from data 0 (or the stack baseline), then clamps to the axis range; it is not computed from the axis lower bound. A bar with `radiusAxis.min: 5` + value 10 has its top at radius(10).
      final start = (reader.stackBaseAt(i) ?? 0).toDouble();
      final value = data.value.toDouble();
      final end = start + value;
      final layout = radial
          ? _radialSector(
              polar,
              data.angle,
              start,
              end,
              column,
              sign,
              barMinHeight,
            )
          : _tangentialSector(
              polar,
              data.radius,
              start,
              end,
              column,
              barMinAngle,
            );
      if (layout == null) continue;

      final state = context.emphasisStateFor(i);
      final emph = state == EmphasisState.emphasis ? config : null;
      final opacity = state == EmphasisState.blur
          ? (config?.blurOpacityAt(1, progress) ?? 1.0)
          : (emph?.opacityAt(1, progress) ?? 1.0);
      if (backgroundPaint != null) {
        final bg = radial
            ? PolarPath.sector(
                center: polar.center,
                innerRadius: polar.innerRadius,
                radius: polar.radius,
                startDeg: layout.startAngle,
                endDeg: layout.endAngle,
              )
            : PolarPath.sector(
                center: polar.center,
                innerRadius: layout.r0,
                radius: layout.r,
                startDeg: polar.startAngle,
                endDeg: polar.endAngle,
              );
        if (!bg.getBounds().isEmpty) {
          group.add(
            PathElement(path: bg, fill: backgroundPaint)
              ..opacity = context.emphasisBlursDecorations
                  ? (config?.blurOpacityAt(1, progress) ?? 1.0)
                  : 1.0
              ..hitTestEnabled = false,
          );
        }
      }

      final itemStyle = _itemStyleOf(context, i);
      final itemFill = FillStyle.parse(
        itemStyle?['color'],
        key: 'bar.itemStyle.color',
      );
      final visual = visualMap?.resolve(
        (map) => context.model.datasetValueAt(i, map.dimensionToken),
        fallbackColors: context.resolved.gradientColor,
        rounded: true,
      );
      final visualColor = visual?.color;
      final baseFill = visualColor != null
          ? FillStyle.solid(visualColor)
          : itemFill ??
              explicitFill ??
              FillStyle.solid(_paletteColor(context, i));
      final color = baseFill.color;
      final FillStyle drawFill;
      if (emph == null) {
        drawFill = baseFill;
      } else {
        drawFill =
            baseFill.mapColors((Color stop) => emph.fillAt(stop, progress));
      }
      final strokeWidth = emph == null ? 0.0 : emph.borderWidthAt(0, progress);
      final stroke = emph?.borderColor != null && strokeWidth > 0
          ? (Paint()
            ..color = emph!.borderColor!.withOpacity(progress)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth)
          : null;
      final sectorPath = PolarPath.sector(
        center: polar.center,
        innerRadius: layout.r0,
        radius: layout.r,
        startDeg: layout.startAngle,
        endDeg: layout.endAngle,
      );
      group.add(
        PathElement(
          id: seriesItemId(context.seriesIndex, i),
          path: sectorPath,
          fill: drawFill.paint(
            sectorPath.getBounds(),
            chartRect: context.chartRect,
          ),
          stroke: stroke,
          strokeWidth: strokeWidth,
        )..opacity = opacity * (visual?.opacity ?? 1.0),
      );

      final anchor = polar.toPixel(
        layout.anchorAngleValue,
        layout.anchorRadiusValue,
      );
      _registerPointPolar(
        context,
        dataIndex: i,
        pixel: anchor,
        value: value,
        color: color,
      );
      final label = _polarLabel(context, i, polar, layout, value, color);
      if (label != null) {
        if (state == EmphasisState.blur) {
          label.opacity = config?.blurOpacityAt(1, progress) ?? 1.0;
        }
        label.id = seriesItemId(context.seriesIndex, i);
        group.add(label);
      }
    }
    return group;
  }

  /// Radial bars: a fixed angle band, radius from `start` to `end`.
  ///
  /// Radius pixels are sorted before being handed to [PolarPath.sector]: negative values / `radiusAxis.inverse` make `radiusPixels(end) < radiusPixels(start)`, while sectors require `innerRadius <= radius`. Sorting does not change the bar's direction semantics — direction is already encoded in the angle band and the axis's numeric mapping.
  _PolarBarLayout? _radialSector(
    PolarCoord polar,
    num angleValue,
    double start,
    double end,
    BarColumn column,
    double sign,
    double barMinHeight,
  ) {
    final centerAngle = polar.angleDegrees(angleValue);
    final startAngle =
        centerAngle + sign * (column.centerOffset - column.width / 2);
    final endAngle = startAngle + sign * column.width;
    final startPx = _clampRadius(polar, polar.radiusPixels(start));
    final endPx = _clampRadius(polar, polar.radiusPixels(end));
    final endIsOuter = endPx >= startPx;
    var inner = math.min(startPx, endPx);
    var outer = math.max(startPx, endPx);
    if (barMinHeight > 0 && outer - inner < barMinHeight) {
      // ECharts `barPolar.ts`: when span is insufficient, extend by direction to barMinHeight, then clamp back inside the ring.
      // Direction takes the **pixel** direction; with `radiusAxis.inverse`, the data end's pixel may be smaller.
      if (endIsOuter) {
        outer = math.min(polar.radius, inner + barMinHeight);
      } else {
        inner = math.max(polar.innerRadius, outer - barMinHeight);
      }
      if (outer - inner < barMinHeight) {
        inner = math.max(polar.innerRadius, outer - barMinHeight);
      }
    }
    if (outer - inner < 1e-9 || (endAngle - startAngle).abs() < 1e-9) {
      return null;
    }
    return _PolarBarLayout(
      startAngle: startAngle,
      endAngle: endAngle,
      r0: inner,
      r: outer,
      anchorAngleValue: angleValue,
      anchorRadiusValue: end,
    );
  }

  /// Circumferential bars: a fixed radius band, angles from `start` to `end`.
  _PolarBarLayout? _tangentialSector(
    PolarCoord polar,
    num radiusValue,
    double start,
    double end,
    BarColumn column,
    double barMinAngle,
  ) {
    final centerRadius = polar.radiusPixels(radiusValue);
    var inner = _clampRadius(
      polar,
      centerRadius + column.centerOffset - column.width / 2,
    );
    var outer = _clampRadius(polar, inner + column.width);
    if (inner > outer) {
      final swap = inner;
      inner = outer;
      outer = swap;
    }
    final scale = polar.angleScale;
    final lo = math.min(scale.min, scale.max).toDouble();
    final hi = math.max(scale.min, scale.max).toDouble();
    var a0 = polar.angleDegrees(start.clamp(lo, hi));
    var a1 = polar.angleDegrees(end.clamp(lo, hi));
    if (barMinAngle > 0 && (a1 - a0).abs() < barMinAngle) {
      // The angle growth direction follows the angle axis span; zero-value bars still occupy a minimum arc along the axis direction.
      final increasing = polar.angleSpan >= 0;
      final direction = end > start
          ? (increasing ? 1.0 : -1.0)
          : end < start
              ? (increasing ? -1.0 : 1.0)
              : (increasing ? 1.0 : -1.0);
      a1 = a0 + direction * barMinAngle;
    }
    if (outer - inner < 1e-9 || (a1 - a0).abs() < 1e-9) return null;
    return _PolarBarLayout(
      startAngle: a0,
      endAngle: a1,
      r0: inner,
      r: outer,
      anchorAngleValue: end,
      anchorRadiusValue: radiusValue,
    );
  }

  static double _clampRadius(PolarCoord polar, double value) =>
      value.clamp(polar.innerRadius, polar.radius).toDouble();

  /// `bar` series on the same polar coordinate and same base axis (in declaration order).
  static List<SeriesModel> _polarBarSiblings(
    SeriesContext context,
    bool radial,
  ) {
    final all = context.allSeries;
    if (all.isEmpty) return <SeriesModel>[context.model];
    final own = context.model;
    final bars = <SeriesModel>[
      for (final series in all)
        if (series.type == 'bar' &&
            series.isPolar &&
            series.polarIndex == own.polarIndex &&
            (radial
                ? series.angleAxisIndex == own.angleAxisIndex
                : series.radiusAxisIndex == own.radiusAxisIndex))
          series,
    ];
    if (!bars.any((series) => identical(series, own))) {
      bars.add(own);
    }
    return bars;
  }

  /// Polar bar labels: the anchor is the sector center, with the same position semantics as cartesian bars.
  ///
  /// With `position: 'middle'`, aligns with ECharts `setSectorTextRotation`: auto-rotate by the sector's middle angle (`1.5π + mathAngle`, flipping half a turn when it lands in 90°~270°), so radial / circumferential bar labels line up along the sector direction. An explicit user `label.rotate` wins.
  static Element? _polarLabel(
    SeriesContext context,
    int dataIndex,
    PolarCoord polar,
    _PolarBarLayout layout,
    num value,
    Color backgroundColor,
  ) {
    final label = SeriesLabel.labelOptionOf(context, dataIndex);
    final position = SeriesLabel.positionOf(
      context,
      fallback: 'inside',
      dataIndex: dataIndex,
    );
    final userRotate = label?['rotate'];
    final autoRotate = (userRotate == null || userRotate == 'auto') &&
        position.trim().toLowerCase() == 'middle';
    final rotation = autoRotate
        ? _sectorMiddleRotation((layout.startAngle + layout.endAngle) / 2)
        : null;

    final midAngle = (layout.startAngle + layout.endAngle) / 2;
    final midRadius = (layout.r0 + layout.r) / 2;
    final anchor = _polarPoint(polar, midAngle, midRadius);
    return SeriesLabel.buildForDataPoint(
      context: context,
      dataIndex: dataIndex,
      anchor: anchor,
      fallbackPosition: 'inside',
      value: value,
      hostColor: backgroundColor,
      rotateOverride: rotation,
    );
  }

  /// The `middle` branch of ECharts `sectorLabel.ts#setSectorTextRotation`.
  ///
  /// Input is this project's uniform math angle (degrees, counterclockwise positive); output is the ECharts angle (degrees, counterclockwise positive). A zrender sector's canvas angle = `-mathAngle`, so `rotation = 1.5π - canvasAngle = 1.5π + mathAngle`.
  static double _sectorMiddleRotation(double midMathAngleDegrees) {
    const full = 2 * math.pi;
    var rotation = (1.5 * math.pi + midMathAngleDegrees * math.pi / 180) % full;
    if (rotation < 0) rotation += full;
    if (rotation > math.pi / 2 && rotation < math.pi * 1.5) {
      rotation -= math.pi;
    }
    return rotation * 180 / math.pi;
  }

  static Offset _polarPoint(
    PolarCoord polar,
    double angleDegrees,
    double radius,
  ) {
    final radian = angleDegrees * math.pi / 180;
    return Offset(
      polar.center.dx + radius * math.cos(radian),
      polar.center.dy - radius * math.sin(radian),
    );
  }

  /// Polar interaction points: the anchor is the numeric end (radius end for radial, angle end for circumferential).
  static void _registerPointPolar(
    SeriesContext context, {
    required int dataIndex,
    required Offset pixel,
    required num value,
    required Color color,
  }) {
    final collector = context.collector;
    if (collector == null) return;
    if (!pixel.dx.isFinite || !pixel.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: context.model.dataNameAt(dataIndex),
      value: value,
      pixel: pixel,
      color: color,
    ));
  }

  /// Registers interaction points: the anchor is at the numeric end center.
  ///
  /// Vertical bars take the numeric tip (positive values `rect.top`, negative values `rect.bottom`); horizontal bars take the numeric-direction endpoint (positive right end, negative left end). So tooltips always hug the value vertex.
  static void _registerPoint(
    SeriesContext context, {
    required int dataIndex,
    required Rect rect,
    required bool horizontal,
    required num value,
    required Color color,
  }) {
    final collector = context.collector;
    if (collector == null) return;
    final positive = value >= 0;
    final pixel = horizontal
        ? Offset(positive ? rect.right : rect.left, rect.center.dy)
        : Offset(rect.center.dx, positive ? rect.top : rect.bottom);
    if (!pixel.dx.isFinite || !pixel.dy.isFinite) return;
    collector.add(SeriesPoint(
      seriesIndex: context.seriesIndex,
      dataIndex: dataIndex,
      seriesType: context.model.type,
      seriesName: context.model.name ?? '',
      dataName: context.model.dataNameAt(dataIndex),
      value: value,
      pixel: pixel,
      color: color,
    ));
  }

  /// Bar labels: the position decides the anchor (edge midpoint / center), default `inside` (the ECharts bar default).
  static Map<String, dynamic>? _itemStyleOf(
    SeriesContext context,
    int dataIndex,
  ) {
    if (dataIndex < 0 || dataIndex >= context.model.data.length) return null;
    final item = context.model.data[dataIndex];
    if (item is! Map) return null;
    final style = item['itemStyle'];
    return style is Map ? Map<String, dynamic>.from(style) : null;
  }

  static Element? _labelOf(
    SeriesContext context,
    int dataIndex,
    Rect bar, {
    required Color backgroundColor,
  }) {
    final position = SeriesLabel.positionOf(
      context,
      fallback: 'inside',
      dataIndex: dataIndex,
    );
    return SeriesLabel.buildForDataPoint(
      context: context,
      dataIndex: dataIndex,
      anchor: labelAnchor(bar, position),
      fallbackPosition: 'inside',
      hostColor: backgroundColor,
    );
  }

  /// Label position → anchor: `inside` / `center` use the rectangle center, others use the corresponding edge midpoint.
  ///
  /// `insideBottom` / `insideLeft` etc. take the ECharts `calculateTextPosition` reference points (rectangle edges), then [SeriesLabel] shrinks inward by `distance`.
  static Offset labelAnchor(Rect bar, String position) {
    switch (position.trim().toLowerCase()) {
      case 'bottom':
      case 'insidebottom':
        return Offset(bar.center.dx, bar.bottom);
      case 'left':
      case 'insideleft':
        return Offset(bar.left, bar.center.dy);
      case 'right':
      case 'insideright':
        return Offset(bar.right, bar.center.dy);
      case 'insidetop':
        return Offset(bar.center.dx, bar.top);
      case 'insidetopleft':
        return bar.topLeft;
      case 'insidetopright':
        return bar.topRight;
      case 'insidebottomleft':
        return bar.bottomLeft;
      case 'insidebottomright':
        return bar.bottomRight;
      case 'inside':
      case 'center':
        return bar.center;
      case 'top':
      default:
        return Offset(bar.center.dx, bar.top);
    }
  }

  /// Background slots: span `plotRect` along the numeric axis, same width / height as the bar along the category axis.
  static Rect _backgroundRect(
    SeriesContext context,
    bool horizontal,
    Rect bar,
  ) {
    final plot = context.plotRect;
    if (horizontal) {
      return Rect.fromLTRB(plot.left, bar.top, plot.right, bar.bottom);
    }
    return Rect.fromLTRB(bar.left, plot.top, bar.right, plot.bottom);
  }

  /// Explicit fill: `itemStyle.color > series.color`; when unconfigured, take colors from the palette.
  ///
  /// Supports ECharts linear gradient objects (`{type:'linear', x, y, x2, y2, colorStops, global}`), generating the shader from each bar's own bounding box when `global:false`.
  static FillStyle? _explicitFill(SeriesContext context) {
    final raw = context.model.raw;
    return FillStyle.parse(
          _asMap(raw['itemStyle'])?['color'],
          key: 'bar.seriesItemStyle.color',
        ) ??
        FillStyle.parse(raw['color'], key: 'bar.color');
  }

  /// Palette colors: `colorBy: 'data'` uses per-item scopes (shared across series / reused by same name),
  /// otherwise the global series slot.
  static Color _paletteColor(SeriesContext context, int dataIndex) {
    if (context.model.raw['colorBy'] == 'data') {
      return context.dataColors
              ?.colorForData(context.seriesIndex, dataIndex) ??
          context.resolved.colorAt(dataIndex);
    }
    return context.resolved.colorAt(context.paletteSlot);
  }

  /// Background slot fill: `backgroundStyle.color`, default `rgba(180, 180, 180, 0.2)`.
  static Paint _backgroundPaint(SeriesContext context) {
    final style = _asMap(context.model.raw['backgroundStyle']);
    return Paint()
      ..color = parseColor(style?['color']) ?? defaultBackgroundColor
      ..style = PaintingStyle.fill;
  }

  /// `itemStyle.borderRadius` normalized to `[tl, tr, br, bl]`; returns an empty table when unconfigured.
  static List<double> _borderRadii(SeriesContext context) => _parseBorderRadii(
      _asMap(context.model.raw['itemStyle'])?['borderRadius']);

  /// Data item `itemStyle.borderRadius`; returns null when unconfigured (keeps the series-level corner radius).
  static List<double>? _itemBorderRadii(
    SeriesContext context,
    int dataIndex,
  ) {
    final value = _itemStyleOf(context, dataIndex)?['borderRadius'];
    if (value == null) return null;
    return _parseBorderRadii(value);
  }

  /// ECharts/CSS `borderRadius` → `[tl, tr, br, bl]`; 1/2/3 values are padded per CSS.
  static List<double> _parseBorderRadii(Object? value) {
    if (value is num) {
      final radius = value.toDouble();
      return radius > 0 ? List<double>.filled(4, radius) : const <double>[];
    }
    if (value is! List) return const <double>[];
    final radii = <double>[
      for (final item in value) _asDouble(item) ?? 0,
    ];
    if (radii.isEmpty) return const <double>[];
    // CSS order padding: 1 → all four corners the same; 2 → diagonal copies; 3 → the fourth reuses the second.
    switch (radii.length) {
      case 1:
        return List<double>.filled(4, radii.first);
      case 2:
        return <double>[radii[0], radii[1], radii[0], radii[1]];
      case 3:
        return <double>[radii[0], radii[1], radii[2], radii[1]];
      default:
        return radii.sublist(0, 4);
    }
  }

  /// Rectangle / rounded rectangle path; degenerates to a plain rectangle when the radius is 0.
  static Path _roundedPath(Rect rect, [List<double> radii = const <double>[]]) {
    if (radii.isEmpty) return Path()..addRect(rect);
    final limit = math.min(rect.width, rect.height) / 2;
    if (limit <= 0) return Path()..addRect(rect);
    final clamped = <double>[
      for (final radius in radii) radius.clamp(0.0, limit).toDouble(),
    ];
    if (clamped.every((radius) => radius <= 0)) return Path()..addRect(rect);
    return Path()
      ..addRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: Radius.circular(clamped[0]),
          topRight: Radius.circular(clamped[1]),
          bottomRight: Radius.circular(clamped[2]),
          bottomLeft: Radius.circular(clamped[3]),
        ),
      );
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

/// The pixel layout of a polar sector.
class _PolarBarLayout {
  const _PolarBarLayout({
    required this.startAngle,
    required this.endAngle,
    required this.r0,
    required this.r,
    required this.anchorAngleValue,
    required this.anchorRadiusValue,
  });

  /// The start math angle (degrees).
  final double startAngle;

  /// The end math angle (degrees).
  final double endAngle;

  /// The inner radius (px).
  final double r0;

  /// The outer radius (px).
  final double r;

  /// The angle axis data value of the interaction anchor.
  final num anchorAngleValue;

  /// The radius axis data value of the interaction anchor.
  final num anchorRadiusValue;
}
