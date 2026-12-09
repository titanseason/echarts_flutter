import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Paint, PaintingStyle, Path, Rect, Size;

import 'package:flutter/painting.dart' show TextStyle;
import 'package:flutter/rendering.dart' show Matrix4;

import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';
import 'axis_label_layout.dart';
import 'axis_model.dart' show AxisModel, AxisType;
import 'cartesian_coord.dart';
import 'tick.dart';

/// `CartesainCoord` + `ThemeModel` → an axis element tree (SP1 `Element`).
///
/// Reference implementation (local gitignored copy in `.refs/echarts`):
/// - `src/component/axis/AxisBuilder.ts`（axisLine / axisTick / axisLabel / name）
/// - `src/component/axis/CartesianAxisView.ts`（splitLine）
/// - `src/component/axis/axisSplitHelper.ts#rectCoordAxisBuildSplitArea`（splitArea）
/// - `src/coord/Axis.ts#getTicksCoords` / `#fixOnBandTicksCoords` (band-boundary ticks)
///
/// **Invariants**
/// - Child paint order is fixed: splitArea → splitLine → axisLine → axisTick → labels → name.
///   Each element carries an id of the same name (`'splitArea'` / `'splitLine'` / `'axisLine'` /
///   `'axisTick'` / `'axisLabel'` / `'axisName'`), for debugging and order assertions.
/// - splitArea / splitLine / axisTick always take [`CartesainCoord.xTickCoords`] /
///   [`CartesainCoord.yTickCoords`]: category band axes draw on the **bandwidth boundaries** (including both plot ends,
///   `count + 1` lines in total), not at band centers.
/// - Labels sit at band **centers** (`xToPixel` / `yToPixel`), consistent with ECharts
///   `dataToCoord`; the half-bandwidth difference between boundaries and centers is intentional.
/// - For a 1px line width [lineWidth], the coordinate on one side perpendicular to the line is aligned to `.5`,
///   or a 1px line would be anti-aliased into a 2px gray edge (equivalent to zrender `subPixelOptimizeLine`).
/// - Colors come only from [ThemeModel]: axis lines / ticks use `axisLineColor`, tick text uses
///   `axisLabelColor` (in ECharts 6.1 both are neutral70), axis names use `textStyle`.
///   The theme has no dedicated splitArea color, so zebra stripes derive from `splitLineColor` with reduced opacity.
/// - Only reads `CartesainCoord` and modifies no input; all text sizes go through [TextMeasurer].
///
/// **Scope of this task**: a single grid; x axes can be drawn at the bottom / top, y axes at the left / right
/// (the four-value subset of ECharts `xAxis.position` / `yAxis.position`), with axis-direction
/// `offset` support. Label rotation / thinning / omission are passed in by the caller through [build]’s `labelLayout`
/// (see `axis_label_layout.dart`); by default this class only does basic placement.
class AxisGeometryBuilder {
  /// Creates an axis geometry builder.
  ///
  /// When [xName] / [yName] are non-empty, axis names are drawn as well (aligned with ECharts `nameLocation: 'end'`);
  /// when `null`, they fall back to `AxisModel.name` (i.e. `coord.xAxis.name` /
  /// `coord.yAxis.name`); nothing is drawn only when both are empty.
  /// When [yAxisOnRight] is `true`, the y axis is drawn on the right side of `plotRect`;
  /// when [xAxisOnTop] is `true`, the x axis is drawn at the top of `plotRect`; the defaults match
  /// ECharts' `yAxis.position: 'left'` / `xAxis.position: 'bottom'` respectively.
  /// [offset] is the pixel displacement of the axis line / ticks / labels along the outward direction of the axis (ECharts
  /// `axis.offset`): positive values always point outward, while splitLine / splitArea still hug `plotRect`.
  /// [xOffset] / [yOffset] can override the offset per axis; when empty they fall back to [offset].
  /// [chartRect] guards axis names against clipping (defaults to [CartesainCoord.plotRect]);
  /// axis names are clamped into that rectangle. For multi-axis assembly, `ChartBuilder` passes the whole canvas rectangle.
  /// [measurer] is optional: callers may share one measurer to reuse its LRU cache;
  /// when omitted, one is created internally.
  AxisGeometryBuilder({
    required this.coord,
    required this.theme,
    this.xName,
    this.yName,
    this.yAxisOnRight = false,
    this.xAxisOnTop = false,
    this.offset = 0,
    this.xOffset,
    this.yOffset,
    this.xLabelFormatter,
    this.yLabelFormatter,
    this.xLabelInside = false,
    this.yLabelInside = false,
    this.xTickInside = false,
    this.yTickInside = false,
    this.xLabelStyle,
    this.yLabelStyle,
    this.xLabelMargin = labelMargin,
    this.yLabelMargin = labelMargin,
    Rect? chartRect,
    TextMeasurer? measurer,
  })  : _chartRect = chartRect,
        measurer = measurer ?? TextMeasurer();

  /// The coordinate system (provides plotRect, scales, and data → pixel mapping).
  final CartesainCoord coord;

  /// The source of colors.
  final ThemeModel theme;

  /// x-axis name; null / an empty string means “no override”, falling back to `coord.xAxis.name`.
  final String? xName;

  /// y-axis name; null / an empty string means “no override”, falling back to `coord.yAxis.name`.
  final String? yName;

  /// Whether the y axis is drawn on the right side of `plotRect`; defaults to ECharts’ left side.
  final bool yAxisOnRight;

  /// Whether the x axis is drawn at the top of `plotRect`; defaults to ECharts’ bottom side.
  final bool xAxisOnTop;

  /// Pixel displacement of the axis line / ticks / labels along the outward direction of the axis (positive means outward).
  final double offset;

  /// x-axis offset override; when empty, [offset] is used.
  final double? xOffset;

  /// y-axis offset override; when empty, [offset] is used.
  final double? yOffset;

  /// String template of the x-axis `axisLabel.formatter`; `null` means display as-is.
  ///
  /// Only templates are supported (the `{value}` placeholder); function / callback forms are not executed; when no placeholder is present,
  /// the whole template is the label text (consistent with ECharts `formatTpl`).
  final String? xLabelFormatter;

  /// String template of the y-axis `axisLabel.formatter`; same semantics as [xLabelFormatter].
  final String? yLabelFormatter;

  /// `axisLabel.inside`: labels are drawn inside the plot area (ECharts flips labelDirection).
  final bool xLabelInside;
  final bool yLabelInside;

  /// `axisTick.inside`: tick marks extend toward the inside of the plot area.
  final bool xTickInside;
  final bool yTickInside;

  /// `axisLabel` text style / gap to the axis line (`axisLabel.margin`, default 8px).
  final TextStyle? xLabelStyle;
  final TextStyle? yLabelStyle;
  final double xLabelMargin;
  final double yLabelMargin;

  /// Anti-clipping bounds for axis names; when empty, falls back to `coord.plotRect`.
  final Rect? _chartRect;

  /// The canvas rectangle available to axis names; `coord.plotRect` when not explicitly passed.
  Rect get chartRect => _chartRect ?? coord.plotRect;

  /// Text measurement entry point; shared by labels and axis names.
  final TextMeasurer measurer;

  /// Axis line / tick / grid line width (px).
  static const double lineWidth = 1;

  /// Tick length (px, aligned with the ECharts `axisTick.length` default of 5).
  static const double tickLength = 5;

  /// Gap between labels and the axis line (px, aligned with the ECharts `axisLabel.margin` default of 8).
  static const double labelMargin = 8;

  /// Extra gap between the axis name and labels (px, aligned with the ECharts `nameGap` default of 15).
  static const double nameGap = 15;

  /// Opacity of splitArea zebra stripes: the theme has no standalone color, so it is derived.
  static const double splitAreaOpacity = 0.15;

  /// Builds the axis element tree; the caller mounts it onto `ChartLayer.background`.
  ///
  /// [showSplitLine] / [showSplitArea] are the **shared defaults** for both the x and y axes;
  /// to distinguish per axis, pass `showXSplitLine` / `showYSplitLine` /
  /// `showXSplitArea` / `showYSplitArea`; when `null` they fall back to the shared values.
  /// This parameter set is an **incremental extension** on the SP2 surface (4 optional parameters); omitting them behaves exactly as before
  /// (`showSplitLine` / `showSplitArea` still default to `true`).
  /// When [showLabels] is `false`, built-in labels are skipped together (axis names are still drawn);
  /// [showXLabels] / [showYLabels] override it per axis (`null` falls back to [showLabels]),
  /// corresponding to `xAxis.axisLabel.show` / `yAxis.axisLabel.show`.
  /// When [labelLayout] is non-empty, its `AxisLabelPlacement` (position / rotation / text) replaces the built-in label placement of the **matching axis**,
  /// while the other axis keeps built-in placement;
  /// [labelDirection] says which axis is being laid out: `left` / `right` → x axis,
  /// `up` / `down` → y axis, defaulting to the x axis (the horizontal axis).
  /// Text measurement on the layout path always uses `labelLayout.style` (the layouter computed overlap / thinning with it);
  /// using `theme.textStyle` instead would mismatch customized styles against boxes and positions.
  /// Rotation is applied through [`TextElement.transform`] (around the text bounding box center),
  /// without modifying `TextSpec`, so the measurement convention is fully consistent with [AxisLabelLayout].
  /// The returned group has not had `update()` called; the caller refreshes the bounding box.
  GroupElement build({
    bool showSplitLine = true,
    bool showSplitArea = true,
    bool? showXSplitLine,
    bool? showXSplitArea,
    bool? showYSplitLine,
    bool? showYSplitArea,
    bool? showXAxisLine,
    bool? showYAxisLine,
    bool? showXAxisTick,
    bool? showYAxisTick,
    bool showLabels = true,
    bool? showXLabels,
    bool? showYLabels,
    bool showXAxis = true,
    bool showYAxis = true,
    AxisLabelLayout? labelLayout,
    AxisDirection? labelDirection,
    AxisLabelLayout? xLabelLayout,
    AxisLabelLayout? yLabelLayout,
  }) {
    // Per-axis effective values: explicit values take priority, falling back to the shared switches (preserving old behavior).
    final xSplitLine = showXSplitLine ?? showSplitLine;
    final ySplitLine = showYSplitLine ?? showSplitLine;
    final xSplitArea = showXSplitArea ?? showSplitArea;
    final ySplitArea = showYSplitArea ?? showSplitArea;
    // axisLine / axisTick are visible by default (ECharts axis components default to show: true).
    final xAxisLine = showXAxisLine ?? true;
    final yAxisLine = showYAxisLine ?? true;
    final xAxisTick = showXAxisTick ?? true;
    final yAxisTick = showYAxisTick ?? true;

    final group = GroupElement();
    // Ticks are generated only once, shared by grid / ticks / labels / axis names, avoiding repeated computation.
    final xTicks = coord.xScale.ticks();
    final yTicks = coord.yScale.ticks();
    // A dedicated x/y layout takes priority; the old single layout + direction remains compatible.
    // Label layout runs before element computation (a pure function): titles / ticks / grid share the same step.
    final horizontalDirection = labelDirection == null ||
        labelDirection == AxisDirection.left ||
        labelDirection == AxisDirection.right;
    final resolvedXLayout = xLabelLayout ??
        (labelLayout != null && horizontalDirection ? labelLayout : null);
    final resolvedYLayout = yLabelLayout ??
        (labelLayout != null && !horizontalDirection ? labelLayout : null);
    final xPlacements = showXAxis && resolvedXLayout != null
        ? _computePlacements(resolvedXLayout, ticks: xTicks, horizontal: true)
        : null;
    final yPlacements = showYAxis && resolvedYLayout != null
        ? _computePlacements(resolvedYLayout, ticks: yTicks, horizontal: false)
        : null;
    // ECharts `makeCategoryTicks`: a category axis's axisTick / splitLine / splitArea
    // `interval` defaults to `'auto'`, reusing the axisLabel thinning result. Filter
    // bandwidth boundaries by the label step (first boundary + every step-th + last boundary), consistent with the official heatmap ticks.
    final xCoords = _filterCategoryCoords(
      coord.xTickCoords(ticks: xTicks),
      coord.xAxis.type == AxisType.category ? xPlacements?.step ?? 1 : 1,
    );
    final yCoords = _filterCategoryCoords(
      coord.yTickCoords(ticks: yTicks),
      coord.yAxis.type == AxisType.category ? yPlacements?.step ?? 1 : 1,
    );

    // Paint order keeps splitArea → splitLine: x first, then y, consistent with the old version.
    // With multiple axes, each axis builds its own builder and only paints its own dimension (showXAxis / showYAxis),
    // so the 2nd y axis does not repaint the x axis / x grid.
    if (showXAxis && xSplitArea) _addXSplitAreas(group, xCoords);
    if (showYAxis && ySplitArea) _addYSplitAreas(group, yCoords);
    if (showXAxis && xSplitLine) _addXSplitLines(group, xCoords);
    if (showYAxis && ySplitLine) _addYSplitLines(group, yCoords);
    if (showXAxis && xAxisLine) _addXAxisLine(group);
    if (showYAxis && yAxisLine) _addYAxisLine(group);
    if (showXAxis && xAxisTick) _addXAxisTicks(group, xCoords);
    if (showYAxis && yAxisTick) _addYAxisTicks(group, yCoords);
    if (showLabels) {
      _addLabels(
        group,
        resolvedXLayout,
        resolvedYLayout,
        xPlacements?.placements,
        yPlacements?.placements,
        xTicks: xTicks,
        yTicks: yTicks,
        showXAxis: showXAxis && (showXLabels ?? true),
        showYAxis: showYAxis && (showYLabels ?? true),
      );
    }
    _addNames(
      group,
      xTicks,
      yTicks,
      showXAxis: showXAxis,
      showYAxis: showYAxis,
    );
    return group;
  }

  /// splitArea (x axis): vertical zebra stripes, every other stripe painted.
  ///
  /// Consistent with ECharts: stripe boundaries are **tick coordinates** (band axes use bandwidth boundaries,
  /// including both plot ends), so the first and last stripes of a category axis hug the two sides of `plotRect`;
  /// a value axis only covers “first tick → last tick”.
  void _addXSplitAreas(GroupElement group, List<double> xCoords) {
    final rect = coord.plotRect;
    final color = theme.splitLineColor.withOpacity(splitAreaOpacity);

    for (var i = 0; i + 1 < xCoords.length; i += 2) {
      final left = math.min(xCoords[i], xCoords[i + 1]);
      final right = math.max(xCoords[i], xCoords[i + 1]);
      if (right <= left) continue;
      group.add(_filledRect(
        Rect.fromLTRB(left, rect.top, right, rect.bottom),
        color,
      ));
    }
  }

  /// splitArea (y axis): horizontal zebra stripes, every other stripe painted.
  void _addYSplitAreas(GroupElement group, List<double> yCoords) {
    final rect = coord.plotRect;
    final color = theme.splitLineColor.withOpacity(splitAreaOpacity);

    for (var i = 0; i + 1 < yCoords.length; i += 2) {
      // The y-axis pixel direction is opposite to the data direction: the later tick is above.
      final top = math.min(yCoords[i], yCoords[i + 1]);
      final bottom = math.max(yCoords[i], yCoords[i + 1]);
      if (bottom <= top) continue;
      group.add(_filledRect(
        Rect.fromLTRB(rect.left, top, rect.right, bottom),
        color,
      ));
    }
  }

  /// splitLine (x axis): one vertical line per x tick coordinate, spanning plotRect.
  void _addXSplitLines(GroupElement group, List<double> xCoords) {
    final rect = coord.plotRect;
    final color = theme.splitLineColor;

    for (final value in xCoords) {
      final x = _crisp(value);
      group.add(_line(
        Offset(x, rect.top),
        Offset(x, rect.bottom),
        color,
        'splitLine',
      ));
    }
  }

  /// splitLine (y axis): one horizontal line per y tick coordinate, spanning plotRect.
  void _addYSplitLines(GroupElement group, List<double> yCoords) {
    final rect = coord.plotRect;
    final color = theme.splitLineColor;

    for (final value in yCoords) {
      final y = _crisp(value);
      group.add(_line(
        Offset(rect.left, y),
        Offset(rect.right, y),
        color,
        'splitLine',
      ));
    }
  }

  /// The y pixel of the x-axis line (after the bottom-down / top-up offset).
  double get _xAxisY {
    final shift = xOffset ?? offset;
    return xAxisOnTop
        ? coord.plotRect.top - shift
        : coord.plotRect.bottom + shift;
  }

  /// The x pixel of the y-axis line (after the left-left / right-right offset).
  double get _yAxisX {
    final shift = yOffset ?? offset;
    return yAxisOnRight
        ? coord.plotRect.right + shift
        : coord.plotRect.left - shift;
  }

  /// x-axis axisLine: a bottom or top horizontal line.
  void _addXAxisLine(GroupElement group) {
    final rect = coord.plotRect;
    final color = theme.axisLineColor;
    final axisY = _crisp(_xAxisY);
    group.add(_line(
      Offset(rect.left, axisY),
      Offset(rect.right, axisY),
      color,
      'axisLine',
    ));
  }

  /// y-axis axisLine: a left or right vertical line.
  void _addYAxisLine(GroupElement group) {
    final rect = coord.plotRect;
    final color = theme.axisLineColor;
    final axisX = _crisp(_yAxisX);
    group.add(_line(
      Offset(axisX, rect.top),
      Offset(axisX, rect.bottom),
      color,
      'axisLine',
    ));
  }

  /// axisTick: x ticks extend outward from the axis; y ticks extend outward from the axis, with length [tickLength].
  void _addXAxisTicks(GroupElement group, List<double> xCoords) {
    final color = theme.axisLineColor;
    final axisY = _xAxisY;
    final direction = (xAxisOnTop ? -1.0 : 1.0) * (xTickInside ? -1.0 : 1.0);

    for (final value in xCoords) {
      final x = _crisp(value);
      group.add(_line(
        Offset(x, axisY),
        Offset(x, axisY + direction * tickLength),
        color,
        'axisTick',
      ));
    }
  }

  void _addYAxisTicks(GroupElement group, List<double> yCoords) {
    final color = theme.axisLineColor;
    final axisX = _yAxisX;
    final inside = yTickInside ? -1.0 : 1.0;
    final out = axisX + (yAxisOnRight ? 1.0 : -1.0) * inside * tickLength;
    for (final value in yCoords) {
      final y = _crisp(value);
      group.add(_line(
        Offset(out, y),
        Offset(axisX, y),
        color,
        'axisTick',
      ));
    }
  }

  /// axisLabel: default x labels are centered on their tick; y labels hug the outside of the axis line (right-aligned for a left axis,
  /// left-aligned for a right axis). When [xLayout] / [yLayout] is non-empty, the precomputed placement is used to place the
  /// matching axis, while the other axis keeps built-in placement.
  ///
  /// Empty labels (e.g. a `null` category) are skipped directly, producing no zero-size element.
  void _addLabels(
    GroupElement group,
    AxisLabelLayout? xLayout,
    AxisLabelLayout? yLayout,
    List<AxisLabelPlacement>? xPlacements,
    List<AxisLabelPlacement>? yPlacements, {
    required List<Tick> xTicks,
    required List<Tick> yTicks,
    bool showXAxis = true,
    bool showYAxis = true,
  }) {
    // x is added before y, preserving the existing paint order and id sequence.
    if (showXAxis) {
      if (xLayout != null && xPlacements != null) {
        _addLayoutLabels(
          group,
          xLayout,
          AxisDirection.right,
          xPlacements,
        );
      } else {
        _addBuiltInXLabels(group, xTicks);
      }
    }
    if (showYAxis) {
      if (yLayout != null && yPlacements != null) {
        _addLayoutLabels(
          group,
          yLayout,
          AxisDirection.up,
          yPlacements,
        );
      } else {
        _addBuiltInYLabels(group, yTicks);
      }
    }
  }

  /// Precomputes the label placements for one axis; layout only does pure geometry / text computation.
  ///
  /// [ticks] are the ticks this build already generated (the same ones as `coord.*Scale.ticks()`),
  /// passed in to avoid generating them again.
  ({List<AxisLabelPlacement> placements, int step}) _computePlacements(
    AxisLabelLayout layout, {
    required List<Tick> ticks,
    required bool horizontal,
  }) {
    final rect = coord.plotRect;
    final formatted = _formattedTicks(
      ticks,
      horizontal ? xLabelFormatter : yLabelFormatter,
    );
    final positions = <double>[
      for (final tick in formatted)
        horizontal ? coord.xToPixel(tick.value) : coord.yToPixel(tick.value),
    ];
    final axisLength = horizontal ? rect.width : rect.height;
    final placements = layout.layout(
      ticks: formatted,
      axisLength: axisLength,
      unitSpan: positions.length >= 2
          ? (positions[1] - positions[0]).abs()
          : axisLength,
      direction: horizontal ? AxisDirection.right : AxisDirection.up,
      positions: positions,
    );
    return (placements: placements, step: layout.effectiveCategoryStep);
  }

  /// Filters category-axis ticks down to the same step as the labels.
  ///
  /// For band axes (`boundaryGap: true`), `coords` are the `count + 1` bandwidth boundaries;
  /// ECharts `fixOnBandTicksCoords` keeps, when interval > 0,
  /// `0, step, 2 * step, …, count` (the last boundary is always kept), so splitArea’s zebra stripes
  /// come one per `step` categories. For non-band axes, `coords` are the positions of each category,
  /// likewise keeping `0, step, …` and the last category (ECharts' extent-boundary tick).
  /// Returns as-is when `step <= 1`.
  List<double> _filterCategoryCoords(List<double> coords, int step) {
    if (step <= 1 || coords.length < 2) return coords;
    final last = coords.length - 1;
    final filtered = <double>[
      for (var i = 0; i <= last; i += step) coords[i],
    ];
    // When the last tick (right boundary for band axes, last category for non-band axes) is not on the step grid, add it in.
    if (last % step != 0) filtered.add(coords[last]);
    return filtered;
  }

  /// Built-in x labels: centered on the band center, hugging the outside of the axis (below the bottom / above the top).
  void _addBuiltInXLabels(GroupElement group, List<Tick> ticks) {
    final axisY = _xAxisY;
    final margin = xLabelMargin;
    final style = _xLabelTextStyle;
    for (final tick in _formattedTicks(ticks, xLabelFormatter)) {
      if (tick.label.isEmpty) continue;
      final spec = TextSpec(text: tick.label, style: style);
      final size = measurer.measure(spec);
      final labelTop = xLabelInside
          ? (xAxisOnTop ? axisY + margin : axisY - margin - size.height)
          : (xAxisOnTop
              ? axisY - tickLength - margin - size.height
              : axisY + tickLength + margin);
      group.add(TextElement(
        id: 'axisLabel',
        measurer: measurer,
        spec: spec,
        offset: Offset(coord.xToPixel(tick.value) - size.width / 2, labelTop),
      ));
    }
  }

  /// Built-in y labels: hugging the outside of the axis line (right-aligned for a left axis, left-aligned for a right axis).
  void _addBuiltInYLabels(GroupElement group, List<Tick> ticks) {
    final axisX = _yAxisX;
    final margin = yLabelMargin;
    final leftEdge = axisX - margin;
    final rightEdge = axisX + margin;
    final style = _yLabelTextStyle;
    for (final tick in _formattedTicks(ticks, yLabelFormatter)) {
      if (tick.label.isEmpty) continue;
      final spec = TextSpec(text: tick.label, style: style);
      final size = measurer.measure(spec);
      group.add(TextElement(
        id: 'axisLabel',
        measurer: measurer,
        spec: spec,
        offset: Offset(
          yLabelInside
              ? (yAxisOnRight ? axisX - margin - size.width : axisX + margin)
              : (yAxisOnRight ? rightEdge : leftEdge - size.width),
          coord.yToPixel(tick.value) - size.height / 2,
        ),
      ));
    }
  }

  /// Layouter path: places one axis using the [AxisLabelPlacement] anchor / text / rotation.
  ///
  /// Measurement always uses `layout.style`: the layouter’s overlap / thinning decisions were computed with this style,
  /// and swapping in `theme.textStyle` would mismatch the actual box against the `placement` width.
  void _addLayoutLabels(
    GroupElement group,
    AxisLabelLayout layout,
    AxisDirection direction,
    List<AxisLabelPlacement> placements,
  ) {
    final axisY = _xAxisY;
    final axisX = _yAxisX;
    final horizontal =
        direction == AxisDirection.left || direction == AxisDirection.right;
    final margin = horizontal ? xLabelMargin : yLabelMargin;
    for (final placement in placements) {
      if (placement.text.isEmpty) continue;
      final spec = TextSpec(
        text: placement.text,
        style: layout.style,
        maxWidth: layout.maxWidth,
        overflow: layout.overflow,
      );
      // When rotation == 0, the placement’s width and height are the text box (already measured during layout),
      // so there is no need to go through measure-key construction + LRU lookup again.
      final size = placement.rotation == 0
          ? Size(placement.width, placement.height)
          : measurer.measure(spec);
      final topLeft = horizontal
          ? Offset(
              placement.offset - size.width / 2,
              xAxisOnTop ? axisY - margin - size.height : axisY + margin,
            )
          : Offset(
              yAxisOnRight ? axisX + margin : axisX - margin - size.width,
              placement.offset - size.height / 2,
            );
      group.add(_rotatedLabel(spec, topLeft, placement.rotation, size: size));
    }
  }

  /// Axis names: placed per ECharts `nameLocation`, defaulting to `end`.
  ///
  /// - x axis: `start` / `end` sit at the left / right ends of the axis line (swapped when `inverse`), `middle`
  ///   keeps the old behavior of “centered below / above the labels”;
  /// - y axis: `start` / `end` sit at the bottom / top ends of the axis, as horizontal text; `middle` is rotated 90°
  ///   and placed outside the widest label, vertically centered.
  ///
  /// Name source: a non-empty constructor argument takes priority; `null` / an empty string falls back to `AxisModel.name`.
  void _addNames(
    GroupElement group,
    List<Tick> xTicks,
    List<Tick> yTicks, {
    bool showXAxis = true,
    bool showYAxis = true,
  }) {
    if (showXAxis) _addXName(group, xTicks);
    if (showYAxis) _addYName(group, yTicks);
  }

  void _addXName(GroupElement group, List<Tick> xTicks) {
    final name = _resolveName(xName, coord.xAxis.name);
    if (name == null || name.isEmpty) return;
    final rect = coord.plotRect;
    final spec = _nameSpec(name);
    final size = measurer.measure(spec);
    final axisY = _xAxisY;
    final gap = coord.xAxis.nameGap;
    final location = _nameLocation(coord.xAxis);
    final inverse = coord.xAxis.inverse;

    switch (location) {
      case 'start':
        final atLeft = !inverse;
        group.add(TextElement(
          id: 'axisName',
          measurer: measurer,
          spec: spec,
          offset: _clampTopLeft(
            Offset(
              atLeft ? rect.left - gap - size.width : rect.right + gap,
              axisY - size.height / 2,
            ),
            size,
          ),
        ));
        return;
      case 'end':
        final atRight = !inverse;
        group.add(TextElement(
          id: 'axisName',
          measurer: measurer,
          spec: spec,
          offset: _clampTopLeft(
            Offset(
              atRight ? rect.right + gap : rect.left - gap - size.width,
              axisY - size.height / 2,
            ),
            size,
          ),
        ));
        return;
      case 'middle':
      default:
        var labelExtent = 0.0;
        for (final tick in xTicks) {
          if (tick.label.isEmpty) continue;
          labelExtent = math.max(
            labelExtent,
            measurer.measure(_xLabelSpec(tick.label)).height,
          );
        }
        group.add(TextElement(
          id: 'axisName',
          measurer: measurer,
          spec: spec,
          offset: _clampTopLeft(
            Offset(
              rect.center.dx - size.width / 2,
              xAxisOnTop
                  ? axisY -
                      tickLength -
                      labelMargin -
                      labelExtent -
                      gap -
                      size.height
                  : axisY + tickLength + labelMargin + labelExtent + gap,
            ),
            size,
          ),
        ));
    }
  }

  void _addYName(GroupElement group, List<Tick> yTicks) {
    final name = _resolveName(yName, coord.yAxis.name);
    if (name == null || name.isEmpty) return;
    final rect = coord.plotRect;
    final spec = _nameSpec(name);
    final size = measurer.measure(spec);
    final axisX = _yAxisX;
    final gap = coord.yAxis.nameGap;
    final location = _nameLocation(coord.yAxis);
    final inverse = coord.yAxis.inverse;

    if (location == 'start' || location == 'end') {
      // ECharts 6.1: y-axis start / end names are horizontal text, centered at the bottom / top ends of the axis.
      final atTop = location == 'end' ? !inverse : inverse;
      final top = atTop ? rect.top - gap - size.height : rect.bottom + gap;
      group.add(TextElement(
        id: 'axisName',
        measurer: measurer,
        spec: spec,
        offset: _clampTopLeft(
          Offset(axisX - size.width / 2, top),
          size,
        ),
      ));
      return;
    }

    // middle: rotate 90° along the y axis and place outside the widest tick label.
    var widest = 0.0;
    for (final tick in yTicks) {
      if (tick.label.isEmpty) continue;
      widest = math.max(
        widest,
        measurer.measure(_yLabelSpec(tick.label)).width,
      );
    }
    var centerX = yAxisOnRight
        ? axisX + tickLength + labelMargin + widest + gap + size.height / 2
        : axisX - tickLength - labelMargin - widest - gap - size.height / 2;
    var centerY = rect.center.dy;
    final chart = chartRect;
    if (chart.width.isFinite &&
        chart.height.isFinite &&
        chart.width > 0 &&
        chart.height > 0) {
      final rotatedWidth = size.height;
      final rotatedHeight = size.width;
      final minX = math.min(
        chart.left + rotatedWidth / 2,
        chart.right - rotatedWidth / 2,
      );
      final maxX = math.max(
        chart.left + rotatedWidth / 2,
        chart.right - rotatedWidth / 2,
      );
      final minY = math.min(
        chart.top + rotatedHeight / 2,
        chart.bottom - rotatedHeight / 2,
      );
      final maxY = math.max(
        chart.top + rotatedHeight / 2,
        chart.bottom - rotatedHeight / 2,
      );
      centerX = centerX.clamp(minX, maxX);
      centerY = centerY.clamp(minY, maxY);
    }
    group.add(_rotatedLabel(
      spec,
      Offset(centerX - size.width / 2, centerY - size.height / 2),
      90,
      id: 'axisName',
      size: size,
    ));
  }

  /// Clamps the unrotated text box into [chartRect]; returns as-is when the canvas is invalid.
  Offset _clampTopLeft(Offset topLeft, Size size) {
    final chart = chartRect;
    if (!chart.width.isFinite ||
        !chart.height.isFinite ||
        chart.width <= 0 ||
        chart.height <= 0) {
      return topLeft;
    }
    final maxX = math.max(chart.left, chart.right - size.width);
    final maxY = math.max(chart.top, chart.bottom - size.height);
    return Offset(
      topLeft.dx.clamp(chart.left, maxX),
      topLeft.dy.clamp(chart.top, maxY),
    );
  }

  /// ECharts defaults to `nameLocation: 'end'`; illegal / unconfigured values fall back to end.
  static String _nameLocation(AxisModel axis) => switch (axis.nameLocation) {
        'start' => 'start',
        'middle' => 'middle',
        'end' => 'end',
        _ => 'end',
      };

  /// Aligning a 1px line to the half pixel: `10.0 → 10.5`, `10.7 → 10.5`, `-3.2 → -3.5`.
  static double _crisp(double value) => value.floorToDouble() + 0.5;

  /// When the explicit axis name is empty (`null` or an empty string), fall back to `AxisModel.name`.
  static String? _resolveName(String? explicit, String? fallback) =>
      explicit == null || explicit.isEmpty ? fallback : explicit;

  /// Axis names use the global text style (ECharts `nameTextStyle` defaults to empty).
  TextSpec _nameSpec(String text) =>
      TextSpec(text: text, style: theme.textStyle);

  /// Tick text uses the axis-label color (in 6.1 the same as `axisLineColor`, neutral70).
  /// Applies the `axisLabel.formatter` template; only `{value}` is replaced.
  static List<Tick> _formattedTicks(List<Tick> ticks, String? formatter) {
    if (formatter == null || formatter.isEmpty) return ticks;
    return <Tick>[
      for (final tick in ticks)
        Tick(tick.value, formatter.replaceAll('{value}', tick.label)),
    ];
  }

  TextSpec _xLabelSpec(String text) =>
      TextSpec(text: text, style: _xLabelTextStyle);

  TextSpec _yLabelSpec(String text) =>
      TextSpec(text: text, style: _yLabelTextStyle);

  /// Resolved label style: an explicit `axisLabel` style takes priority, otherwise the theme text style + axis-label color.
  ///
  /// `copyWith` is only computed on first use; the old implementation called it for every label, and one build would
  /// allocate the same style object repeatedly for the whole axis.
  late final TextStyle _xLabelTextStyle =
      xLabelStyle ?? theme.textStyle.copyWith(color: theme.axisLabelColor);

  late final TextStyle _yLabelTextStyle =
      yLabelStyle ?? theme.textStyle.copyWith(color: theme.axisLabelColor);

  /// A label rotated by [rotation] (degrees) around the text bounding box center.
  ///
  /// [topLeft] is the top-left corner of the **unrotated** text; rotation only changes the bounding box orientation, not the measurement.
  /// [size] may take the caller-measured text box, saving one repeated measurement.
  TextElement _rotatedLabel(
    TextSpec spec,
    Offset topLeft,
    double rotation, {
    String id = 'axisLabel',
    Size? size,
  }) {
    final element = TextElement(
      id: id,
      measurer: measurer,
      spec: spec,
      offset: topLeft,
    );
    if (rotation == 0) return element;
    final box = size ?? measurer.measure(spec);
    final center = topLeft + Offset(box.width / 2, box.height / 2);
    element.transform = Matrix4.identity()
      ..translate(center.dx, center.dy)
      ..rotateZ(rotation * math.pi / 180)
      ..translate(-center.dx, -center.dy);
    return element;
  }

  static PathElement _line(
    Offset from,
    Offset to,
    Color color,
    String id,
  ) {
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
    return PathElement(
      id: id,
      path: path,
      stroke: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineWidth,
      strokeWidth: lineWidth,
    );
  }

  static PathElement _filledRect(Rect rect, Color color) {
    final path = Path()..addRect(rect);
    return PathElement(
      id: 'splitArea',
      path: path,
      fill: Paint()
        ..color = color
        ..style = PaintingStyle.fill,
      strokeWidth: lineWidth,
    );
  }
}
