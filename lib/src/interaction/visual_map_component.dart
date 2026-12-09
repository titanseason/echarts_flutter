import 'dart:math' as math;
import 'dart:ui'
    show
        Color,
        Gradient,
        Offset,
        Paint,
        PaintingStyle,
        Path,
        RRect,
        Radius,
        Rect,
        Size,
        TileMode;

import 'package:flutter/painting.dart' show HSLColor;

import '../chart/visual_map.dart'
    show
        PiecewiseVisualMap,
        VisualMap,
        VisualMapPiece,
        firstVisualMapForSeries,
        formatPieceLabel,
        isPiecewiseVisualMapOption,
        kVisualMapContentColor,
        kVisualMapControllerDefaultRamp,
        kVisualMapDefaultMax,
        kVisualMapDefaultMin,
        kVisualMapInactiveColor,
        visualMapOptionAt;
import '../render/group_element.dart';
import '../render/path_element.dart';
import '../render/text_element.dart';
import '../text/text_measurer.dart';
import '../text/text_spec.dart';
import '../theme/theme_model.dart';

/// Default width of a continuous visualMap color bar (px).
const double kVisualMapItemWidth = 20;

/// Default height of a continuous visualMap color bar (px).
const double kVisualMapItemHeight = 140;

/// Gap between the color bar and text (px).
const double kVisualMapTextGap = 10;

/// Default padding of the component from the canvas edge (px, aligned with ECharts `padding: 5`).
const double kVisualMapPadding = 15;

/// Handle width (px; for a vertical color bar, the handle is a horizontal short strip).
const double kVisualMapHandleWidth = 10;

/// Handle short-strip thickness (px).
const double kVisualMapHandleThickness = 6;

/// Handle touch hit side length (px): visually 10x12, with the hit area expanded to 28x28.
const double kVisualMapHandleHitSize = 28;

/// Handle height (px).
const double kVisualMapHandleHeight = 12;

/// The unified border color of the color bar / handles.
const Color kVisualMapBorderColor = Color(0xFFCCCCCC);

/// Handle base color.
const Color kVisualMapHandleColor = Color(0xFFFFFFFF);

/// Color-bar layout: drawing, hit testing, and y → value mapping share the same geometry.
///
/// [extent] is the **full value range** (data extremes / option `min`, `max`): the bar top corresponds to
/// `extent.max`, the bottom to `extent.min`, and the gradient always spans the whole value range.
///
/// [selected] is the currently selected range (the interaction state `visualRanges[i]` / legacy fields
/// `visualMin` / `visualMax` after clamping); the two handles are placed by its relative
/// position on the bar, so narrowing the range pulls the handles toward the middle instead of keeping them at the two ends.
/// `selected == extent` means not narrowed.
class VisualMapLayout {
  /// Creates the layout.
  const VisualMapLayout({
    required this.barRect,
    required this.minHandleRect,
    required this.maxHandleRect,
    required this.extent,
    required this.selected,
    this.horizontal = false,
    this.labelOnLeft = false,
  });

  /// The vertical gradient color bar.
  final Rect barRect;

  /// The lower-bound handle (the position corresponding to `selected.min`).
  ///
  /// Geometry is still computed without `calculable: true`, but [buildVisualMap] does not draw it.
  /// The handle center lands on the value position, so half of it sticks out of the bar at the edges — consistent with ECharts'
  /// drawing of handles centered on the value line.
  final Rect minHandleRect;

  /// The upper-bound handle (the position corresponding to `selected.max`).
  final Rect maxHandleRect;

  /// The full value range (option `min` / `max`; missing items are fixed at `0 / 200`).
  final ({double min, double max}) extent;

  /// The currently selected range; equals [extent] when default / illegal.
  final ({double min, double max}) selected;

  /// `orient: 'horizontal'`: the bar is horizontal, with `min` on the left and `max` on the right.
  final bool horizontal;

  /// When a vertical color bar is in the right half of the canvas, value labels are drawn on the bar's left (ECharts automatic alignment).
  final bool labelOnLeft;
}

/// The full build result of one continuous visualMap: declaration index + effective option + geometry +
/// target series set.
///
/// `ChartBuilder` produces one list per build: multiple visualMaps in the same option each draw one bar, and interaction hit ids are distinguished by [componentIndex];
/// [targets] being `null` means acting on all series
/// consistent with the [VisualMap.targetSeriesIndexes] convention).
class VisualMapControllerLayout {
  /// Creates the controller layout.
  const VisualMapControllerLayout({
    required this.componentIndex,
    required this.option,
    required this.layout,
    required this.targets,
  });

  /// The declaration index in the `option['visualMap']` array (0 for the single-object form).
  final int componentIndex;

  /// The option after merging the `seriesTargets` overrides for the series selected in [targets].
  final Map<String, dynamic> option;

  /// Color-bar / handle geometry; shared with drawing, hit testing, and y → value mapping.
  final VisualMapLayout layout;

  /// Target series indices; `null` = all series.
  final Set<int>? targets;
}

/// Computes a continuous visualMap layout; returns `null` when unconfigured / `show: false` / non-continuous.
///
/// [option] is the **full option** (reading `option['visualMap']`); when [componentIndex] is
/// missing, the first continuous hit in array order is taken (`piecewise` / unknown types are skipped);
/// when given explicitly, only the entry at that declaration index is parsed, consistent with [VisualMap.fromOption]'s
/// convention.
///
/// Value-range resolution (ECharts `VisualMapModel#resetExtent`):
/// 1. The option's `min` / `max`;
/// 2. Missing items are fixed at `0 / 200` ([kVisualMapDefaultMin] / [kVisualMapDefaultMax]),
///    **not auto-expanded by data extremes**; [dataMin] / [dataMax] are only kept for the shared layout signature.
///
/// [override] only affects [VisualMapLayout.selected] and **does not change**
/// [VisualMapLayout.extent]: reversed ranges are swapped first, and when only one end is overridden, the other end defaults to the corresponding
/// value-range endpoint; both ends are then clamped into the value range; when the clamped range is illegal (`min >= max`), it falls back to the
/// full value range as a whole.
///
/// The color bar hugs the **whole canvas**’s bottom-left (not `plotRect`):
/// `left = chartRect.left + 5 + left`, `bottom = chartRect.bottom - 5 - bottom`;
/// default size is 20×140. ECharts’ visualMap is a canvas-level component, defaulting to
/// `left: 0 / bottom: 0` plus `padding: 5`, so the bar sits left of the grid rather than inside the chart.
/// With `orient: 'horizontal'`, it likewise defaults to the bottom-left, with the bar's long side along x.
VisualMapLayout? layoutVisualMap({
  required Map<String, dynamic> option,
  required Rect chartRect,
  required num dataMin,
  required num dataMax,
  required ({num? min, num? max})? override,
  int? seriesIndex,
  int? componentIndex,
}) {
  final map = componentIndex == null
      ? drawnVisualMapOption(option, seriesIndex: seriesIndex)
      : drawnVisualMapOption(
          option,
          seriesIndex: seriesIndex,
          componentIndex: componentIndex,
        );
  if (map == null) return null;
  if (map['show'] == false) return null;
  if (isPiecewiseVisualMapOption(map)) return null;
  if (!chartRect.width.isFinite ||
      !chartRect.height.isFinite ||
      chartRect.width <= 0 ||
      chartRect.height <= 0) {
    return null;
  }

  final horizontal = map['orient'] == 'horizontal';
  final itemWidth = _positive(map['itemWidth']) ?? kVisualMapItemWidth;
  final itemHeight = _positive(map['itemHeight']) ?? kVisualMapItemHeight;
  // ECharts swaps itemWidth / itemHeight for horizontal: itemHeight is the bar length,
  // itemWidth is the bar thickness.
  final barWidth = horizontal ? itemHeight : itemWidth;
  final barHeight = horizontal ? itemWidth : itemHeight;
  final Rect barRect;
  if (horizontal) {
    // ECharts' `VisualMapModel.defaultOption` is `left: 0 / bottom: 0`:
    // a horizontal bar defaults to the **bottom-left** (bar length along x, thickness along y), not the top.
    final x = _positionOf(
      map['left'],
      map['right'],
      chartRect.left,
      chartRect.width,
      barWidth,
      alignEnd: 'right',
      defaultAtStart: true,
    );
    final y = _positionOf(
      map['top'],
      map['bottom'],
      chartRect.top,
      chartRect.height,
      barHeight,
      alignEnd: 'bottom',
    );
    barRect = Rect.fromLTWH(x, y, barWidth, barHeight);
  } else {
    final x = _positionOf(
      map['left'],
      map['right'],
      chartRect.left,
      chartRect.width,
      barWidth,
      alignEnd: 'right',
      defaultAtStart: true,
    );
    final y = _positionOf(
      map['top'],
      map['bottom'],
      chartRect.top,
      chartRect.height,
      barHeight,
      alignEnd: 'bottom',
    );
    barRect = Rect.fromLTWH(x, y, barWidth, barHeight);
  }

  final extent = _resolveExtent(
    optionMin: _finite(map['min']),
    optionMax: _finite(map['max']),
    dataMin: _finite(dataMin),
    dataMax: _finite(dataMax),
  );
  final selected = _resolveSelected(extent, override, map['range']);

  // ECharts 6.1 handles are rounded short strips attached to the bar ends: vertical bars use horizontal short caps,
  // horizontal bars use vertical short caps, colored by the gradient endpoint color.
  Rect handleAt(double value) {
    if (horizontal) {
      final width = math.min(kVisualMapHandleThickness, barWidth);
      return Rect.fromLTWH(
        _xForValue(value, barRect, extent) - width / 2,
        barRect.top,
        width,
        barHeight,
      );
    }
    final height = math.min(kVisualMapHandleThickness, barHeight);
    return Rect.fromLTWH(
      barRect.left,
      _yForValue(value, barRect, extent) - height / 2,
      barWidth,
      height,
    );
  }

  return VisualMapLayout(
    barRect: barRect,
    minHandleRect: handleAt(selected.min),
    maxHandleRect: handleAt(selected.max),
    extent: extent,
    selected: selected,
    horizontal: horizontal,
    labelOnLeft: !horizontal && barRect.center.dx > chartRect.center.dx,
  );
}

/// Computes layouts for each visible continuous visualMap in turn (in option declaration order).
///
/// [componentIndexes] limits the component indices to draw (the builder has already done the consumer gate / calendar-continuous skip);
/// `null` means scanning all entries. [targetSeriesIndex] gives each map's parse targets
/// (used to merge `seriesTargets` overrides and pick the value-range source),
/// `null` means no specific target.
///
/// [overrides] provide interaction-state ranges by **component index**; missing entries follow the option’s `range`.
/// The [VisualMapControllerLayout.option] in the returned list is already parsed by target series,
/// so the draw layer does not re-parse.
List<VisualMapControllerLayout> layoutVisualMaps({
  required Map<String, dynamic> option,
  required Rect chartRect,
  required num dataMin,
  required num dataMax,
  Map<int, ({num? min, num? max})> overrides =
      const <int, ({num? min, num? max})>{},
  Set<int>? componentIndexes,
  int? Function(int componentIndex)? targetSeriesIndex,
}) {
  final raw = option['visualMap'];
  if (raw == null) return const <VisualMapControllerLayout>[];
  final entries = raw is List ? raw : <Object?>[raw];
  final result = <VisualMapControllerLayout>[];
  for (var index = 0; index < entries.length; index++) {
    if (componentIndexes != null && !componentIndexes.contains(index)) {
      continue;
    }
    final entry = entries[index];
    if (entry is! Map) continue;
    if (entry['show'] == false) continue;
    final target = targetSeriesIndex?.call(index);
    final layout = layoutVisualMap(
      option: option,
      componentIndex: index,
      chartRect: chartRect,
      dataMin: dataMin,
      dataMax: dataMax,
      override: overrides[index],
      seriesIndex: target,
    );
    if (layout == null) continue;
    final resolved = drawnVisualMapOption(
      option,
      componentIndex: index,
      seriesIndex: target,
    );
    if (resolved == null) continue;
    result.add(VisualMapControllerLayout(
      componentIndex: index,
      option: resolved,
      layout: layout,
      targets: VisualMap.targetSeriesIndexes(
        resolved,
        series: option['series'],
      ),
    ));
  }
  return List<VisualMapControllerLayout>.unmodifiable(result);
}

/// Builds the color-bar element tree: outer id `visualMap`, with two optional handle child elements.
///
/// ECharts' continuous controller consists of **two layers** (`ContinuousView._createBarGroup`):
/// 1. Background track: the whole `barRect` in solid [kVisualMapInactiveColor]
///    (`outOfRange` / `inactiveColor`, default `#CFD2D7`);
/// 2. Active bar: overlaid on the track by the selected range, colored by
///    `controller.inRange.color` → `inRange.color` → default `inRange`’s theme
///    `gradientColor` → explicit `inRange` without color uses solid
///    [kVisualMapContentColor] (`contentColor`, default `#5070DD`).
///    Only a default `inRange` is a gradient; an explicit `inRange:{opacity:...}` is a solid color.
///
/// [palette] is only a fallback when the theme gradientColor is empty. Handles are only drawn when
/// `calculable: true`, with ids `visualMap:handle:min` /
/// `visualMap:handle:max` (see technical design §3.1).
///
/// `update()` is not called before returning; the foreground root refreshes uniformly (same as legend / slider).
GroupElement buildVisualMap({
  required VisualMapLayout layout,
  required Map<String, dynamic> option,
  required ThemeModel theme,
  required TextMeasurer measurer,
  List<Color>? palette,
  int? seriesIndex,
  int? componentIndex,
  Map<String, dynamic>? mapOption,
}) {
  final isFirst = componentIndex == null || componentIndex == 0;
  final prefix = isFirst ? 'visualMap' : 'visualMap:$componentIndex';
  final group = GroupElement(id: prefix);
  if (layout.barRect.isEmpty) return group;

  final map = mapOption ??
      (componentIndex == null
          ? drawnVisualMapOption(option, seriesIndex: seriesIndex)
          : drawnVisualMapOption(
              option,
              seriesIndex: seriesIndex,
              componentIndex: componentIndex,
            ));
  if (map == null || isPiecewiseVisualMapOption(map)) return group;
  final colors = _rampColors(map, theme, palette);
  final bar = layout.barRect;
  final radius = Radius.circular(math.min(3, bar.shortestSide / 2));
  // 1) Background track: the whole item's inactive color; the range not covered by the active bar shows it.
  group.add(PathElement(
    id: '$prefix:track',
    path: Path()..addRRect(RRect.fromRectAndRadius(bar, radius)),
    fill: Paint()..color = _trackColor(map),
  ));
  // 2) Active bar: covers the currently selected range (by default the full value range = full height).
  // The gradient always spans the **full value range** across the whole track before being clipped by the active area: dragging only changes the active area’s
  // range, not the color corresponding to any value (ECharts' `ContinuousView` likewise takes colors by the full
  // `getExtent()`; the selected range only decides the visible part).
  final activeRect = _activeBarRect(layout);
  final stroke = Paint()
    ..color = kVisualMapBorderColor
    ..style = PaintingStyle.stroke;
  if (!activeRect.isEmpty) {
    final activeRadius = Radius.circular(
      math.min(3, activeRect.shortestSide / 2),
    );
    group.add(PathElement(
      id: '$prefix:inRange',
      path: Path()..addRRect(RRect.fromRectAndRadius(activeRect, activeRadius)),
      fill: _gradientPaint(
        bar,
        colors,
        horizontal: layout.horizontal,
      ),
      stroke: stroke,
      strokeWidth: 1,
    ));
  }
  // The whole bar keeps a hit layer (ECharts keeps the inRange element's hover indicator even when not calculable): the middle can also drag the nearest handle;
  // whether dragging really starts is judged by the widget from `calculable`.
  // Index 0 reuses `visualMap:0`, the rest use `visualMap:{i}`.
  final barHitId = isFirst ? 'visualMap:0' : prefix;
  group.add(PathElement(
    id: barHitId,
    path: Path()..addRect(bar),
    fill: Paint()..color = const Color(0x00000000),
  ));

  if (map['calculable'] == true) {
    final span = layout.extent.max - layout.extent.min;
    Color handleColor(double value) {
      if (colors.isEmpty) return kVisualMapHandleColor;
      if (colors.length == 1 || !span.isFinite || span == 0) {
        return colors.first;
      }
      final t = ((value - layout.extent.min) / span).clamp(0.0, 1.0);
      final scaled = t * (colors.length - 1);
      final index = scaled.floor().clamp(0, colors.length - 2);
      return Color.lerp(colors[index], colors[index + 1], scaled - index) ??
          colors[index];
    }

    final minHandleId = isFirst ? 'visualMap:handle:min' : '$prefix:handle:min';
    final maxHandleId = isFirst ? 'visualMap:handle:max' : '$prefix:handle:max';
    final handleRadius = Radius.circular(
      math.min(3, layout.minHandleRect.shortestSide / 2),
    );
    group.add(PathElement(
      id: minHandleId,
      path: Path()
        ..addRRect(
          RRect.fromRectAndRadius(layout.minHandleRect, handleRadius),
        ),
      fill: Paint()..color = handleColor(layout.selected.min),
      stroke: stroke,
      strokeWidth: 1,
    ));
    group.add(PathElement(
      id: maxHandleId,
      path: Path()
        ..addRRect(
          RRect.fromRectAndRadius(layout.maxHandleRect, handleRadius),
        ),
      fill: Paint()..color = handleColor(layout.selected.max),
      stroke: stroke,
      strokeWidth: 1,
    ));
    // Transparent hit layer: a 10x12 handle is too small for touch, expanded to 28x28; visuals unchanged.
    group.add(_handleHitTarget(
      minHandleId,
      layout.minHandleRect,
    ));
    group.add(_handleHitTarget(
      maxHandleId,
      layout.maxHandleRect,
    ));
  }

  // ECharts 6.1 visualMap.textStyle.color defaults to tokens.color.secondary.
  final style = theme.textStyle.copyWith(color: theme.axisLabelColor);
  final texts = map['text'];
  final textLeft = layout.barRect.right + kVisualMapTextGap;
  if (layout.horizontal) {
    // ECharts horizontal controllers place the two label sets differently:
    // - `calculable`: values follow the handles; when the bar hugs the bottom (default), they are above, and when explicitly at the top,
    // below;
    // - Ordinary `text`: high / low values sit at the bar's **left and right ends** respectively, vertically centered
    // (the official dataset-encode0's Low Score / High Score), not above/below.
    if (map['calculable'] == true) {
      final minLabel = _formatValue(layout.selected.min);
      final maxLabel = _formatValue(layout.selected.max);
      final below = map['top'] != null && map['top'] != 'auto';
      final minSize = measurer.measure(TextSpec(text: minLabel, style: style));
      final maxSize = measurer.measure(TextSpec(text: maxLabel, style: style));
      final top = below
          ? layout.barRect.bottom + kVisualMapTextGap
          : layout.barRect.top -
              kVisualMapTextGap -
              math.max(minSize.height, maxSize.height);
      if (minLabel.isNotEmpty) {
        group.add(TextElement(
          measurer: measurer,
          spec: TextSpec(text: minLabel, style: style),
          offset: Offset(
            layout.minHandleRect.center.dx - minSize.width / 2,
            top,
          ),
        ));
      }
      if (maxLabel.isNotEmpty) {
        group.add(TextElement(
          measurer: measurer,
          spec: TextSpec(text: maxLabel, style: style),
          offset: Offset(
            layout.maxHandleRect.center.dx - maxSize.width / 2,
            top,
          ),
        ));
      }
      // calculable + text: ECharts renders the two end descriptions at the same time, so continue with the
      // `text` branch below instead of returning early.
    }
    if (texts is List && texts.isNotEmpty) {
      final maxLabel = _asText(texts[0]) ?? '';
      final minLabel = texts.length > 1 ? _asText(texts[1]) ?? '' : '';
      // With `inverse: true`, the high value is at the left end.
      final highOnRight = map['inverse'] != true;
      final maxSize = measurer.measure(TextSpec(text: maxLabel, style: style));
      final minSize = measurer.measure(TextSpec(text: minLabel, style: style));
      final maxLeft = highOnRight
          ? layout.barRect.right + kVisualMapTextGap
          : layout.barRect.left - kVisualMapTextGap - maxSize.width;
      final minLeft = highOnRight
          ? layout.barRect.left - kVisualMapTextGap - minSize.width
          : layout.barRect.right + kVisualMapTextGap;
      if (maxLabel.isNotEmpty) {
        group.add(TextElement(
          measurer: measurer,
          spec: TextSpec(text: maxLabel, style: style),
          offset: Offset(
            maxLeft,
            layout.barRect.center.dy - maxSize.height / 2,
          ),
        ));
      }
      if (minLabel.isNotEmpty) {
        group.add(TextElement(
          measurer: measurer,
          spec: TextSpec(text: minLabel, style: style),
          offset: Offset(
            minLeft,
            layout.barRect.center.dy - minSize.height / 2,
          ),
        ));
      }
    }
    return group;
  }
  double sideTextX(String text) {
    final width = measurer.measure(TextSpec(text: text, style: style)).width;
    return layout.labelOnLeft
        ? layout.barRect.left - kVisualMapTextGap - width
        : textLeft;
  }

  if (texts is List) {
    final maxLabel = texts.isNotEmpty ? _asText(texts[0]) ?? '' : '';
    final minLabel = texts.length > 1 ? _asText(texts[1]) ?? '' : '';
    // The `text` of a vertical bar is the description text at the bar's two ends: high value on top, low value below, horizontally centered.
    final maxSize = measurer.measure(TextSpec(text: maxLabel, style: style));
    final minSize = measurer.measure(TextSpec(text: minLabel, style: style));
    if (maxLabel.isNotEmpty) {
      group.add(TextElement(
        measurer: measurer,
        spec: TextSpec(text: maxLabel, style: style),
        offset: Offset(
          layout.barRect.center.dx - maxSize.width / 2,
          layout.barRect.top - kVisualMapTextGap - maxSize.height,
        ),
      ));
    }
    if (minLabel.isNotEmpty) {
      group.add(TextElement(
        measurer: measurer,
        spec: TextSpec(text: minLabel, style: style),
        offset: Offset(
          layout.barRect.center.dx - minSize.width / 2,
          layout.barRect.bottom + kVisualMapTextGap,
        ),
      ));
    }
  }
  if (map['calculable'] == true) {
    // In calculable mode, ECharts shows the currently selected max / min **beside the handles**, not
    // at the bar's ends; coexisting with the `text` description (the official AQI's 250 / 0).
    final maxLabel = _formatValue(layout.selected.max);
    final minLabel = _formatValue(layout.selected.min);
    final maxHeight =
        measurer.measure(TextSpec(text: maxLabel, style: style)).height;
    group
      ..add(TextElement(
        measurer: measurer,
        spec: TextSpec(text: maxLabel, style: style),
        offset: Offset(
          sideTextX(maxLabel),
          layout.maxHandleRect.center.dy - maxHeight / 2,
        ),
      ))
      ..add(TextElement(
        measurer: measurer,
        spec: TextSpec(text: minLabel, style: style),
        offset: Offset(
          sideTextX(minLabel),
          layout.minHandleRect.center.dy - maxHeight / 2,
        ),
      ));
  }
  return group;
}

/// One item of a piecewise legend: a color swatch + text.
///
/// Geometry / copy / colors are all computed once at layout time: the rectangles tests and callers get share the same source as the picture.
class PiecewiseVisualMapItemLayout {
  /// Creates one item.
  const PiecewiseVisualMapItemLayout({
    required this.piece,
    required this.swatchRect,
    required this.label,
    required this.color,
    required this.labelOffset,
  });

  /// The raw segment (sorted ascending by value).
  final VisualMapPiece piece;

  /// Swatch rectangle (global coordinates).
  final Rect swatchRect;

  /// Legend text.
  final String label;

  /// Swatch color.
  final Color color;

  /// The text's top-left corner (global coordinates); empty text still gets a position, which callers may ignore.
  final Offset labelOffset;
}

/// A piecewise visualMap legend layout.
///
/// Refer to `PiecewiseView.ts`: items default to 20×14, itemGap 10; vertical has high values on top,
/// horizontal has low values on the left. Positions support `left` / `right` / `top` / `bottom` (px / percentages /
/// `center` / `middle` / `left` / `right` keywords).
class PiecewiseVisualMapLayout {
  /// Creates the layout.
  const PiecewiseVisualMapLayout({
    required this.items,
    required this.horizontal,
    required this.labelOnLeft,
    required this.bounds,
  });

  /// Legend items in screen order (horizontal low→high, vertical high→low).
  final List<PiecewiseVisualMapItemLayout> items;

  /// `orient: 'horizontal'`.
  final bool horizontal;

  /// Whether text is on the swatch's left (ECharts automatic alignment for vertical right-side legends).
  final bool labelOnLeft;

  /// The whole legend's bounding box (global coordinates).
  final Rect bounds;
}

/// Computes a piecewise visualMap layout; returns `null` when not piecewise / `show:false` /
/// no usable segments.
///
/// Without explicit `pieces`, equal-width segments are generated from `splitNumber` (default 5) and the option's `min/max` (missing items use
/// [dataMin] / [dataMax]), sharing the segment coloring with heatmap / calendar via
/// [PiecewiseVisualMap.fromSplitNumber].
///
/// [fallbackColors] is the color band when `inRange.color` is missing (the builder passes the theme’s
/// `gradientColor`, keeping it consistent with calendar heatmap cells).
PiecewiseVisualMapLayout? layoutPiecewiseVisualMap({
  required Map<String, dynamic> option,
  required Rect chartRect,
  required num dataMin,
  required num dataMax,
  required TextMeasurer measurer,
  required ThemeModel theme,
  List<Color>? fallbackColors,
  int? seriesIndex,
  int? componentIndex,
}) {
  final raw = componentIndex == null
      ? drawnVisualMapOption(option, seriesIndex: seriesIndex)
      : drawnVisualMapOption(
          option,
          seriesIndex: seriesIndex,
          componentIndex: componentIndex,
        );
  if (raw == null || !isPiecewiseVisualMapOption(raw)) return null;
  if (raw['show'] == false) return null;
  if (!chartRect.width.isFinite ||
      !chartRect.height.isFinite ||
      chartRect.width <= 0 ||
      chartRect.height <= 0) {
    return null;
  }

  final rawPieces = raw['pieces'];
  final hasPieces = rawPieces is List && rawPieces.isNotEmpty;
  final PiecewiseVisualMap? map;
  if (hasPieces) {
    map = PiecewiseVisualMap.fromOption(
      raw,
      seriesIndex: seriesIndex,
      series: option['series'],
    );
  } else {
    final dataLo = _finite(dataMin) ?? 0;
    final dataHi = _finite(dataMax) ?? 1;
    map = PiecewiseVisualMap.fromSplitNumber(
      raw,
      min: dataLo,
      max: dataHi,
      fallbackColors: fallbackColors ?? const <Color>[],
    );
  }
  if (map == null || map.pieces.isEmpty) return null;

  final horizontal = raw['orient'] == 'horizontal';
  final inverse = raw['inverse'] == true;
  // ECharts `_getViewData`: horizontal non-inverse goes low→high; vertical non-inverse goes high→low.
  final reverse = horizontal ? inverse : !inverse;
  final pieces =
      reverse ? map.pieces.reversed.toList(growable: false) : map.pieces;

  final itemWidth = _positive(raw['itemWidth']) ?? 20;
  final itemHeight = _positive(raw['itemHeight']) ?? 14;
  final itemGap = _finite(raw['itemGap']) ?? 10;
  final textGap = _finite(raw['textGap']) ?? 10;
  final showLabel = raw['showLabel'] != false;
  final style = theme.textStyle.copyWith(color: theme.axisLabelColor);
  final labelOnLeft = _piecewiseLabelOnLeft(
    raw: raw,
    horizontal: horizontal,
    chartRect: chartRect,
    itemWidth: itemWidth,
  );

  final labels = <String>[
    for (final piece in pieces)
      showLabel ? formatPieceLabel(piece, precision: map.precision) : '',
  ];
  final sizes = <Size>[
    for (final label in labels)
      label.isEmpty
          ? Size.zero
          : measurer.measure(TextSpec(text: label, style: style)),
  ];
  final colors = <Color>[
    for (var i = 0; i < pieces.length; i++)
      _piecewiseColor(
        map,
        pieces[i],
        i,
        fallbackColors ?? theme.gradientColor,
        theme,
      ),
  ];

  final localItems = <_PiecewiseLocalItem>[];
  double localLeft = 0;
  double localTop = 0;
  double localRight = itemWidth;
  double localBottom = itemHeight;
  if (horizontal) {
    var cursor = 0.0;
    for (var i = 0; i < pieces.length; i++) {
      final textWidth = showLabel ? sizes[i].width : 0.0;
      final gap = showLabel && textWidth > 0 ? textGap : 0.0;
      final swatchX = cursor + (labelOnLeft ? textWidth + gap : 0);
      final labelX = cursor + (labelOnLeft ? 0 : itemWidth + gap);
      localItems.add(_PiecewiseLocalItem(
        swatchRect: Rect.fromLTWH(swatchX, 0, itemWidth, itemHeight),
        labelOffset: Offset(
          labelX,
          (itemHeight - sizes[i].height) / 2,
        ),
      ));
      cursor += itemWidth + gap + textWidth + itemGap;
    }
    localRight = cursor - itemGap;
    localBottom = itemHeight;
  } else {
    var maxTextWidth = 0.0;
    var cursor = 0.0;
    for (var i = 0; i < pieces.length; i++) {
      final hasText = showLabel && labels[i].isNotEmpty;
      final textWidth = hasText ? sizes[i].width : 0.0;
      final gap = hasText ? textGap : 0.0;
      if (textWidth > maxTextWidth) maxTextWidth = textWidth;
      final labelX = labelOnLeft ? -(gap + textWidth) : itemWidth + gap;
      localItems.add(_PiecewiseLocalItem(
        swatchRect: Rect.fromLTWH(0, cursor, itemWidth, itemHeight),
        labelOffset: Offset(
          labelX,
          cursor + (itemHeight - sizes[i].height) / 2,
        ),
      ));
      cursor += itemHeight + itemGap;
    }
    localBottom = cursor - itemGap;
    if (showLabel && maxTextWidth > 0) {
      if (labelOnLeft) {
        localLeft = -(textGap + maxTextWidth);
      } else {
        localRight = itemWidth + textGap + maxTextWidth;
      }
    }
  }

  final groupX = _piecewiseX(
    raw: raw,
    chartRect: chartRect,
    localLeft: localLeft,
    localRight: localRight,
  );
  final groupY = _piecewiseY(
    raw: raw,
    chartRect: chartRect,
    localTop: localTop,
    localBottom: localBottom,
  );

  final items = <PiecewiseVisualMapItemLayout>[
    for (var i = 0; i < pieces.length; i++)
      PiecewiseVisualMapItemLayout(
        piece: pieces[i],
        swatchRect: localItems[i].swatchRect.shift(Offset(groupX, groupY)),
        label: labels[i],
        color: colors[i],
        labelOffset: localItems[i].labelOffset + Offset(groupX, groupY),
      ),
  ];
  return PiecewiseVisualMapLayout(
    items: List<PiecewiseVisualMapItemLayout>.unmodifiable(items),
    horizontal: horizontal,
    labelOnLeft: labelOnLeft,
    bounds: Rect.fromLTRB(
      groupX + localLeft,
      groupY + localTop,
      groupX + localRight,
      groupY + localBottom,
    ),
  );
}

/// Builds the piecewise legend: one rounded swatch + text on the right / left per item.
///
/// Click filtering (`selectedMode`) is unimplemented: swatches only have stable ids `visualMap:piece:{i}`;
/// clicking changes nothing on the chart and throws no error. `update()` is not called before returning (same as the continuous bar).
GroupElement buildPiecewiseVisualMap({
  required PiecewiseVisualMapLayout layout,
  required ThemeModel theme,
  required TextMeasurer measurer,
}) {
  final group = GroupElement(id: 'visualMap');
  final style = theme.textStyle.copyWith(color: theme.axisLabelColor);
  for (var i = 0; i < layout.items.length; i++) {
    final item = layout.items[i];
    final radius = Radius.circular(
      math.min(2, item.swatchRect.shortestSide / 2),
    );
    group.add(PathElement(
      id: 'visualMap:piece:$i',
      path: Path()..addRRect(RRect.fromRectAndRadius(item.swatchRect, radius)),
      fill: Paint()
        ..color = item.color
        ..style = PaintingStyle.fill,
    ));
    if (item.label.isEmpty) continue;
    group.add(TextElement(
      measurer: measurer,
      spec: TextSpec(text: item.label, style: style),
      offset: item.labelOffset,
    ));
  }
  return group;
}

class _PiecewiseLocalItem {
  const _PiecewiseLocalItem({
    required this.swatchRect,
    required this.labelOffset,
  });

  final Rect swatchRect;
  final Offset labelOffset;
}

/// Text-side alignment: horizontal defaults to the swatch's right; vertical is auto-judged by ECharts' `getItemAlign`,
/// with text on the left when the legend is in the canvas' right half (the official heatmap-large-piecewise form).
bool _piecewiseLabelOnLeft({
  required Map<String, dynamic> raw,
  required bool horizontal,
  required Rect chartRect,
  required double itemWidth,
}) {
  final align = raw['align'];
  if (align == 'left') return false;
  if (align == 'right') return true;
  if (horizontal) return false;
  final right = raw['right'];
  if (right != null && right != 'auto') return true;
  final left = raw['left'];
  if (left == 'right') return true;
  if (left == 'center' || left == 'middle') return true;
  if (left == 'left') return false;
  final value = _length(left, chartRect.width) ?? 0;
  return chartRect.left + kVisualMapPadding + value + itemWidth / 2 >
      chartRect.center.dx;
}

double _piecewiseX({
  required Map<String, dynamic> raw,
  required Rect chartRect,
  required double localLeft,
  required double localRight,
}) {
  final left = raw['left'];
  final right = raw['right'];
  if (right != null && right != 'auto') {
    if (right == 'center' || right == 'middle') {
      return chartRect.center.dx - (localLeft + localRight) / 2;
    }
    final value = _length(right, chartRect.width) ?? 0;
    return chartRect.right - kVisualMapPadding - value - localRight;
  }
  if (left == 'right') {
    return chartRect.right - kVisualMapPadding - localRight;
  }
  if (left == 'center' || left == 'middle') {
    return chartRect.center.dx - (localLeft + localRight) / 2;
  }
  final value = _length(left, chartRect.width) ?? 0;
  return chartRect.left + kVisualMapPadding + value - localLeft;
}

double _piecewiseY({
  required Map<String, dynamic> raw,
  required Rect chartRect,
  required double localTop,
  required double localBottom,
}) {
  final top = raw['top'];
  final bottom = raw['bottom'];
  if (top != null && top != 'auto') {
    if (top == 'center' || top == 'middle') {
      return chartRect.center.dy - (localTop + localBottom) / 2;
    }
    if (top == 'bottom') {
      return chartRect.bottom - kVisualMapPadding - localBottom;
    }
    final value = _length(top, chartRect.height) ?? 0;
    return chartRect.top + kVisualMapPadding + value - localTop;
  }
  if (bottom != null && bottom != 'auto') {
    if (bottom == 'center' || bottom == 'middle') {
      return chartRect.center.dy - (localTop + localBottom) / 2;
    }
    if (bottom == 'top') {
      return chartRect.top + kVisualMapPadding - localTop;
    }
    final value = _length(bottom, chartRect.height) ?? 0;
    return chartRect.bottom - kVisualMapPadding - value - localBottom;
  }
  return chartRect.bottom - kVisualMapPadding - localBottom;
}

Color _piecewiseColor(
  PiecewiseVisualMap map,
  VisualMapPiece piece,
  int index,
  List<Color> fallback,
  ThemeModel theme,
) {
  final explicit = piece.color;
  if (explicit != null) return explicit;
  final value = _representValue(piece);
  final mapped = map.inRangeColorAt(value);
  if (mapped != null) return mapped;
  final colors = fallback.isNotEmpty ? fallback : theme.colorPalette;
  if (colors.isEmpty) return const Color(0xFF000000);
  if (colors.length == 1 || map.pieces.length <= 1) return colors.first;
  final modelIndex = map.pieceIndexAt(value) ?? index;
  return _rampColor(colors, modelIndex / (map.pieces.length - 1));
}

num _representValue(VisualMapPiece piece) {
  final min = piece.min;
  final max = piece.max;
  if (min != null && max != null) return (min + max) / 2;
  if (min != null) return min;
  if (max != null) return max;
  return 0;
}

Color _rampColor(List<Color> colors, double t) {
  if (colors.length == 1) return colors.first;
  final scaled = t.clamp(0.0, 1.0).toDouble() * (colors.length - 1);
  final index = scaled.floor().clamp(0, colors.length - 2);
  final local = (scaled - index).clamp(0.0, 1.0).toDouble();
  final a = colors[index];
  final b = colors[index + 1];
  int channel(int from, int to) => (from + (to - from) * local).round();
  return Color.fromARGB(
    channel(a.alpha, b.alpha),
    channel(a.red, b.red),
    channel(a.green, b.green),
    channel(a.blue, b.blue),
  );
}

/// Component position: choose one of `start` / `end` (`left/right`, `top/bottom`).
///
/// Supports numeric px, percentage strings, and `'center'` / `'middle'` keywords; ECharts also accepts
/// treating `left: 'right'` as right alignment.
/// When [defaultAtStart] is true, defaults to the start edge, otherwise to the end edge.
double _positionOf(
  Object? start,
  Object? end,
  double origin,
  double extent,
  double size, {
  required String alignEnd,
  bool defaultAtStart = false,
}) {
  final atEnd = end != null && end != 'auto';
  final raw = atEnd ? end : start;
  final keyword = raw is String ? raw : null;
  if (keyword == 'center' || keyword == 'middle') {
    return origin + (extent - size) / 2;
  }
  final anchoredEnd = atEnd ||
      keyword == alignEnd ||
      (!defaultAtStart && keyword == null && start == null && end == null);
  final value = _length(raw, extent) ?? 0;
  if (anchoredEnd) {
    return origin + extent - kVisualMapPadding - value - size;
  }
  return origin + kVisualMapPadding + value;
}

/// Numbers / percentages → px.
double? _length(Object? raw, double extent) {
  if (raw is num) {
    return raw.isFinite ? raw.toDouble() : null;
  }
  if (raw is! String) return null;
  final text = raw.trim();
  if (text.endsWith('%')) {
    final percent = double.tryParse(text.substring(0, text.length - 1).trim());
    if (percent == null || !percent.isFinite) return null;
    return percent / 100 * extent;
  }
  final px = double.tryParse(text);
  return px != null && px.isFinite ? px : null;
}

/// Horizontal bar: pixel `x` → value; the left end is `extent.min`, the right end `extent.max`.
num valueAtVisualMapX(double x, VisualMapLayout layout) {
  final bar = layout.barRect;
  final width = bar.width;
  if (!x.isFinite || !width.isFinite || width <= 0) {
    return layout.extent.min;
  }
  final t = ((x - bar.left) / width).clamp(0.0, 1.0).toDouble();
  return layout.extent.min + (layout.extent.max - layout.extent.min) * t;
}

/// Value labels: integers without `.0`, decimals kept to at most 3 places.
String _formatValue(num value) {
  if (!value.isFinite) return '';
  if (value == value.roundToDouble()) return value.round().toString();
  return value.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(
        RegExp(r'\.$'),
        '',
      );
}

/// The handle's transparent touch hit layer: expands around the visual handle to 28x28.
PathElement _handleHitTarget(String id, Rect handle) {
  final hitRect = Rect.fromCenter(
    center: handle.center,
    width: kVisualMapHandleHitSize,
    height: kVisualMapHandleHitSize,
  );
  return PathElement(
    id: id,
    path: Path()..addRect(hitRect),
    fill: Paint()..color = const Color(0x00000000),
  );
}

/// Value → pixel x on the horizontal bar (`min` on the left, `max` on the right).
double _xForValue(
  num value,
  Rect bar,
  ({double min, double max}) extent,
) {
  final span = extent.max - extent.min;
  if (!span.isFinite || span == 0) return bar.left;
  final t = ((value - extent.min) / span).clamp(0.0, 1.0).toDouble();
  return bar.left + t * bar.width;
}

/// Pixel `y` on the bar → value; the mapping is based on the **full value range** [VisualMapLayout.extent],
/// independent of the currently selected range [VisualMapLayout.selected]: while dragging a handle, the pointer position
/// always corresponds to the bar's scale and is not feedback-amplified by narrowing the range.
///
/// The top is `extent.max`, the bottom `extent.min`; values beyond the bar’s ends are clamped to the endpoint values.
/// When the bar height is illegal (non-finite / 0), it degrades to the lower bound, never producing NaN.
num valueAtVisualMapY(double y, VisualMapLayout layout) {
  final bar = layout.barRect;
  final height = bar.height;
  if (!y.isFinite || !height.isFinite || height <= 0) {
    return layout.extent.min;
  }
  final t = ((bar.bottom - y) / height).clamp(0.0, 1.0).toDouble();
  return layout.extent.min + (layout.extent.max - layout.extent.min) * t;
}

/// Takes the drawable continuous items in `option['visualMap']`; non-[Map] / all-non-continuous values return
/// `null`.
///
/// When [componentIndex] is missing, the first drawable item hitting [seriesIndex] is taken in array order
/// consistent with the consumption convention of [VisualMap.fromOption] / heatmap); when given explicitly, only the entry
/// at that declaration index is parsed, for multi-controller per-item layout.
Map<String, dynamic>? drawnVisualMapOption(
  Map<String, dynamic> option, {
  int? seriesIndex,
  int? componentIndex,
}) {
  // Exactly consistent with the heatmap / line / scatter consumption convention: first find by seriesIndex
  // the first hitting item, then judge whether it is drawable. Cannot just take “the first continuous one”, or
  // with visualMap:[{seriesIndex:1,...},{seriesIndex:0,...}], the bar and the cells
  // would each use a different configuration.
  final map = componentIndex == null
      ? firstVisualMapForSeries(
          option['visualMap'],
          seriesIndex: seriesIndex,
          series: option['series'],
        )
      : visualMapOptionAt(option['visualMap'], componentIndex);
  if (map == null) return null;
  final type = map['type'];
  if (type != null &&
      type != 'continuous' &&
      !isPiecewiseVisualMapOption(map)) {
    return null;
  }
  final targets = VisualMap.targetSeriesIndexes(map, series: option['series']);
  if (componentIndex != null &&
      seriesIndex != null &&
      targets != null &&
      !targets.contains(seriesIndex)) {
    return null;
  }
  // ECharts 6 `seriesTargets`: the controller and consumers read the same per-target overrides
  // (dimension / min / max / inRange / outOfRange).
  final resolved = VisualMap.resolveForSeries(
    map,
    seriesIndex: seriesIndex,
    series: option['series'],
  );
  // Both continuous / piecewise types are dispatched by the caller by type: `layoutVisualMap` only handles continuous entries,
  // `layoutPiecewiseVisualMap` handles piecewise legends. Unknown types were already filtered above.
  if (isPiecewiseVisualMapOption(resolved)) return resolved;
  final resolvedType = resolved['type'];
  if (resolvedType != null && resolvedType != 'continuous') return null;
  return resolved;
}

/// The full value range: explicit option `min/max`; missing items use ECharts' default `0 / 200`.
///
/// ECharts' `ContinuousModel` / `VisualMapModel#resetExtent` only reads the option's
/// `min` / `max` and **does not auto-expand by data extremes**. The old implementation used [dataMin] / [dataMax] to
/// fill in missing items, which would make the same option show different scales under different data; here it is unified with
/// `VisualMap.resolveExtent` as a fixed default. Parameters are kept for callers sharing the layout signature.
({double min, double max}) _resolveExtent({
  required double? optionMin,
  required double? optionMax,
  required double? dataMin,
  required double? dataMax,
}) {
  var lo = optionMin ?? kVisualMapDefaultMin;
  var hi = optionMax ?? kVisualMapDefaultMax;
  if (!lo.isFinite) lo = kVisualMapDefaultMin;
  if (!hi.isFinite) hi = kVisualMapDefaultMax;
  if (hi < lo) {
    final swap = lo;
    lo = hi;
    hi = swap;
  }
  return (min: lo, max: hi);
}

/// The currently selected range: runtime overrides are clamped into [extent], with missing ends taking the corresponding endpoints.
///
/// Aligned with ECharts' `ContinuousModel#getSelected`: both ends are first swapped into ascending order (allowing reversed configurations with
/// `visualMin > visualMax`), then clamped into [extent] each; when the clamped range is illegal
/// (`min >= max`), it falls back to the full value range as a whole, ensuring handles never cross. A zero-span value range likewise
/// returns [extent] directly.
({double min, double max}) _resolveSelected(
  ({double min, double max}) extent,
  ({num? min, num? max})? override,
  Object? optionRange,
) {
  if (override == null) {
    // Without an interaction override, follow the option's `range` (both array ends must be finite numbers;
    // `'auto'` / illegal values are handled as the whole value range). Overrides from dragging take priority over the option.
    final range =
        optionRange is List && optionRange.length >= 2 ? optionRange : null;
    final rawMin = _finite(range?[0]);
    final rawMax = _finite(range?[1]);
    if (rawMin == null || rawMax == null) return extent;
    final lo =
        math.min(rawMin, rawMax).clamp(extent.min, extent.max).toDouble();
    final hi =
        math.max(rawMin, rawMax).clamp(extent.min, extent.max).toDouble();
    if (!(lo < hi)) return extent;
    return (min: lo, max: hi);
  }
  var rawMin = _finite(override.min);
  var rawMax = _finite(override.max);
  if (rawMin == null && rawMax == null) return extent;

  final span = extent.max - extent.min;
  if (!span.isFinite || span <= 0) return extent;

  // Reversed overrides (e.g. [80, 20] from dragging / option seeding) are swapped first, then clamped by endpoint.
  if (rawMin != null && rawMax != null && rawMin > rawMax) {
    final swap = rawMin;
    rawMin = rawMax;
    rawMax = swap;
  }
  final min = (rawMin ?? extent.min).clamp(extent.min, extent.max).toDouble();
  final max = (rawMax ?? extent.max).clamp(extent.min, extent.max).toDouble();
  if (!(min < max)) return extent;
  return (min: min, max: max);
}

/// Value → pixel y on the bar: the bottom = `extent.min`, the top = `extent.max`.
double _yForValue(
  double value,
  Rect bar,
  ({double min, double max}) extent,
) {
  final span = extent.max - extent.min;
  if (!span.isFinite || span <= 0 || !bar.height.isFinite) {
    return bar.bottom;
  }
  final t = ((value - extent.min) / span).clamp(0.0, 1.0).toDouble();
  return bar.bottom - t * bar.height;
}

/// Gradient stops (ECharts controller's color resolution order):
/// 1. `controller.inRange.color` (e.g. AQI's red size bar);
/// 2. `inRange.color`；
/// 3. `inRange` missing as a whole → the theme's `gradientColor` (ECharts' injected default scale,
///    light `#D4DCF7 → #5070DD`);
/// 4. Explicit `inRange` but no `color` → **solid** `contentColor`
///    ([kVisualMapContentColor] / `#5070DD`), not a gradient.
///
/// [palette] is the builder's already-parsed palette; it is used for its first color as a fallback when the theme's `gradientColor` is empty.
/// Falls back to inactive → contentColor at both ends when no color can be parsed.
List<Color> _rampColors(
  Map<String, dynamic>? map,
  ThemeModel theme,
  List<Color>? palette,
) {
  // ECharts' `controller.inRange.color` only affects the bar / handle appearance (e.g. AQI's
  // red size bar); a data series' inRange may have no color.
  final controller = _asMap(map?['controller']);
  final controllerColors =
      _parseColors(_asMap(controller?['inRange'])?['color']);
  final inRange = _asMap(map?['inRange']);
  final parsed = _parseColors(inRange?['color']);
  final controllerLightness =
      _lightnessRange(_asMap(controller?['inRange'])?['colorLightness']);
  final inRangeLightness = _lightnessRange(inRange?['colorLightness']);
  final lightness = controllerLightness ?? inRangeLightness;
  if (lightness != null) {
    // `colorLightness` is not a linear scale (HSL lightness interpolation); ECharts’
    // `ContinuousView._makeColorGradient` samples 100 segments before generating the gradient. The base color takes
    // the explicit color from controller / inRange (the AQI light-dark bar = #c23531), defaulting to
    // contentColor. The array semantics are [low lightness, high lightness] (AQI [0.9, 0.5]: bright at the bottom,
    // dark at the top), with return order matching the bar's low → high.
    final base = controllerColors.isNotEmpty
        ? controllerColors.first
        : parsed.isNotEmpty
            ? parsed.first
            : parseColor(map?['contentColor']) ?? kVisualMapContentColor;
    const sampleNumber = 100;
    final hsl = HSLColor.fromColor(base);
    return <Color>[
      for (var i = 0; i <= sampleNumber; i++)
        hsl
            .withLightness(
              (lightness[0] +
                      (lightness[1] - lightness[0]) * (i / sampleNumber))
                  .clamp(0.0, 1.0)
                  .toDouble(),
            )
            .toColor(),
    ];
  }
  if (controllerColors.isNotEmpty) return controllerColors;
  if (parsed.isNotEmpty) return parsed;

  // With `inRange` missing as a whole: ECharts' `completeVisualOption` injects gradientColor.
  if (map == null || map['inRange'] == null) {
    if (theme.gradientColor.isNotEmpty) return theme.gradientColor;
    final candidates =
        palette != null && palette.isNotEmpty ? palette : theme.colorPalette;
    if (candidates.isNotEmpty) {
      return <Color>[candidates.first, candidates.first];
    }
    return kVisualMapControllerDefaultRamp;
  }

  // An explicit inRange (including one with only opacity) has no color: ECharts' controller draws the active bar with
  // `contentColor` — solid `#5070DD`, not an inactive gradient.
  final contentColor =
      parseColor(map['contentColor']) ?? kVisualMapContentColor;
  return <Color>[contentColor];
}

/// The `[low, high]` ends of `colorLightness`; illegal / missing items return `null`.
List<double>? _lightnessRange(Object? raw) {
  if (raw is! List || raw.length < 2) return null;
  final low = _finite(raw[0]);
  final high = _finite(raw[1]);
  if (low == null || high == null) return null;
  return <double>[low, high];
}

/// Background track color: `controller.outOfRange.color` → `outOfRange.color` →
/// `inactiveColor` → [kVisualMapInactiveColor] (ECharts default
/// `tokens.color.disabled`).
///
/// AQI's `outOfRange.color` is rgba(255,255,255,0.4) (a data channel),
/// while `controller.outOfRange.color` is #999 (the track appearance); controller configuration takes priority.
Color _trackColor(Map<String, dynamic>? map) {
  final controller = _asMap(map?['controller']);
  final outOfRange = _asMap(controller?['outOfRange']);
  final controllerColors = _parseColors(outOfRange?['color']);
  if (controllerColors.isNotEmpty) return controllerColors.first;
  final explicit = _parseColors(_asMap(map?['outOfRange'])?['color']);
  if (explicit.isNotEmpty) return explicit.first;
  return parseColor(map?['inactiveColor']) ?? kVisualMapInactiveColor;
}

/// The active bar's rectangle: the selected range's position on the full value range (default = the whole item).
Rect _activeBarRect(VisualMapLayout layout) {
  final bar = layout.barRect;
  if (layout.horizontal) {
    return Rect.fromLTRB(
      _xForValue(layout.selected.min, bar, layout.extent),
      bar.top,
      _xForValue(layout.selected.max, bar, layout.extent),
      bar.bottom,
    );
  }
  return Rect.fromLTRB(
    bar.left,
    _yForValue(layout.selected.max, bar, layout.extent),
    bar.right,
    _yForValue(layout.selected.min, bar, layout.extent),
  );
}

Paint _gradientPaint(Rect bar, List<Color> colors, {bool horizontal = false}) {
  final paint = Paint();
  if (colors.length < 2) {
    if (colors.isNotEmpty) paint.color = colors.first;
    return paint;
  }
  // Flutter only accepts >2 colors when stops are given explicitly; ECharts’ inRange
  // is often an 11-segment color band.
  final stops = colors.length == 2
      ? null
      : <double>[
          for (var i = 0; i < colors.length; i++) i / (colors.length - 1),
        ];
  paint.shader = horizontal
      ? Gradient.linear(
          bar.centerLeft,
          bar.centerRight,
          colors,
          stops,
          TileMode.clamp,
        )
      : Gradient.linear(
          bar.bottomCenter,
          bar.topCenter,
          colors,
          stops,
          TileMode.clamp,
        );
  return paint;
}

/// `color` accepts a single color string or an array; illegal items are discarded.
List<Color> _parseColors(Object? raw) {
  final values = raw is List ? raw : <Object?>[raw];
  final colors = <Color>[];
  for (final item in values) {
    final color = parseColor(item);
    if (color != null) colors.add(color);
  }
  return colors;
}

String? _asText(Object? value) {
  if (value is String) return value;
  if (value == null) return null;
  return value.toString();
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

double? _finite(Object? value) {
  num? parsed;
  if (value is num) {
    parsed = value;
  } else if (value is String) {
    parsed = num.tryParse(value.trim());
  }
  final number = parsed?.toDouble();
  if (number == null || !number.isFinite) return null;
  return number;
}

/// Positive-number parsing: negative / 0 / non-finite / non-numeric values return `null` (the caller falls back to the default).
double? _positive(Object? value) {
  if (value is! num) return null;
  final number = value.toDouble();
  return number.isFinite && number > 0 ? number : null;
}
